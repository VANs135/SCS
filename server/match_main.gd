extends SceneTree

## 单局裁判的无界面入口（好友直连/托管共用）。
##
## 用法：
##   Godot --headless --path <工程> --script res://server/match_main.gd -- \
##     --config=user://match_config.json
##
## 配置：
## {
##   "workId": "rostov-41", "scenarioId": "2.2", "seed": 23,
##   "matchId": "m_direct_1", "port": 7777,
##   "seats": {"a": "soviet", "b": "axis"},
##   "inviteHost": "127.0.0.1", "saveDir": "user://net_matches",
##   "invitePath": "user://direct_invites.json",
##   "inviteRefreshSec": 300,
##   "leasePath": "user://net_matches/m_1/match_lease.json",
##   "leaseToken": "<大厅生成的随机 token>", "leaseRefreshSec": 5
## }
##
## 进程只做三件事：装配作品、把 MatchSession 挂到 DirectHost、持续轮询。
## 裁判会定期刷新邀请文件，让大厅重启后只凭文件路径就能重新挂回旧局；
## 大厅/房间列表属于 server/lobby_main.gd，首版不与本进程合并。

const SessionScript = preload("res://scripts/net/match_session.gd")
const StoreScript = preload("res://scripts/net/match_store.gd")
const HostScript = preload("res://scripts/net/direct_host.gd")
const Proto = preload("res://scripts/net/protocol.gd")
const LeaseScript = preload("res://scripts/net/match_lease.gd")
const ProcessAlive = preload("res://scripts/net/process_alive.gd")

var host = null
var session = null
var store = null
var config := {}
var invite_path := ""
var invite_host := "127.0.0.1"
var invite_ttl := 1800
var invite_refresh_ms := 300000
var _next_invite_refresh := 0
var lease_path := ""
var lease_token := ""
var lease_refresh_ms := 5000
var _next_lease_ms := 0
## 大厅拉起的裁判要盯着大厅进程；大厅被强杀时子进程无人回收，
## 会一直占着端口和存档锁。直连裁判的 lobbyPid 为 0，不做这项检查。
var lobby_pid := 0
var _next_lobby_ms := 0
var store_refresh_ms := 5000
var _next_store_ms := 0
var stopped := false


func _init() -> void:
	call_deferred("_run")


func _arg_config() -> String:
	for a in OS.get_cmdline_user_args():
		var text := str(a)
		if text.begins_with("--config="):
			return text.substr("--config=".length())
	return ""


func _run() -> void:
	var path := _arg_config()
	if path == "":
		_fail("缺少 --config=<json 路径>")
		return
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		_fail("配置无法读取：%s" % path)
		return
	var parsed = JSON.parse_string(f.get_as_text())
	f.close()
	if not parsed is Dictionary:
		_fail("配置不是 JSON 对象")
		return
	config = parsed
	lease_path = str(config.get("leasePath", ""))
	lease_token = str(config.get("leaseToken", ""))
	if (lease_path == "") != (lease_token == ""):
		_fail("裁判租约配置不完整")
		return
	lease_refresh_ms = maxi(1000,
		int(config.get("leaseRefreshSec", 5)) * 1000)
	lobby_pid = maxi(0, int(config.get("lobbyPid", 0)))
	store_refresh_ms = maxi(1000,
		int(config.get("storeRefreshSec", 5)) * 1000)
	var work := str(config.get("workId", ""))
	var scenario := str(config.get("scenarioId", ""))
	if work == "":
		_fail("配置缺少 workId")
		return
	var seats = config.get("seats", {"a": "soviet", "b": "axis"})
	if not seats is Dictionary:
		_fail("seats 必须是 {席位: 阵营}")
		return
	# 联机 PVE：AI 方={阵营: 难度}，不进 seats（不生成邀请、不算掉线）。
	var raw_ai = config.get("aiSides", {})
	if not raw_ai is Dictionary:
		_fail("aiSides 必须是 {阵营: 难度}")
		return
	var ai_sides := {}
	for raw_side in (raw_ai as Dictionary).keys():
		var ai_side := str(raw_side)
		var difficulty := str((raw_ai as Dictionary)[raw_side])
		if ai_side == "" or difficulty == "":
			_fail("aiSides 条目缺少阵营或难度")
			return
		if (seats as Dictionary).values().has(ai_side):
			_fail("AI 方不能同时有人类席位：%s" % ai_side)
			return
		ai_sides[ai_side] = difficulty
	var mid := str(config.get("matchId", ""))
	if mid == "":
		mid = "m_%d" % int(Time.get_ticks_msec())
	store = StoreScript.new()
	store.setup(str(config.get("saveDir", "user://net_matches")), mid)
	var store_lock: Dictionary = store.acquire_lock()
	if not bool(store_lock.get("ok", false)):
		_fail(str(store_lock.get("error", "存档目录已被占用")))
		return

	# 先看有没有可恢复存档。裁判进程被重启时不能从 seq 0 重新开局，
	# 否则旧 log.jsonl 仍在，新的 seq 0 会与旧记录冲突并覆盖局面。
	var loaded: Dictionary = store.load_latest()
	var has_save := bool(loaded.get("ok", false)) and not (loaded.get("snapshot", {}) as Dictionary).is_empty()
	if has_save:
		var resumed: Dictionary = SessionScript.resume(store, mid)
		if not bool(resumed.get("ok", false)):
			_fail("存档恢复失败：%s" % str(resumed.get("error", "")))
			return
		session = resumed.session
		if session.work_id != work or session.scenario_id != scenario:
			_fail("存档作品/剧本与配置不符：%s / %s" % [session.work_id, session.scenario_id])
			return
		if session.seats != seats:
			_fail("存档席位与配置不符")
			return
		if session.ai_sides != ai_sides:
			_fail("存档 AI 方配置与配置不符")
			return
	else:
		# 没有检查点但日志非空：这是半截存档，不能当新局覆盖。
		var log_len := 0
		if FileAccess.file_exists(store.log_path()):
			var logf := FileAccess.open(store.log_path(), FileAccess.READ)
			if logf != null:
				log_len = logf.get_length()
				logf.close()
		if log_len > 0:
			_fail("存档不完整：缺少 checkpoint.json")
			return
		var game := GameState.new()
		if not game.load_work(work, scenario, int(config.get("seed", 0))):
			_fail("作品或剧本无法载入：%s / %s" % [work, scenario])
			return
		session = SessionScript.new()
		var r: Dictionary = session.setup_new(game, seats, store, work, scenario, ai_sides)
		if not bool(r.get("ok", false)):
			_fail("开局快照写入失败：%s" % str(r.get("error", "")))
			return
	host = HostScript.new()
	var hs: Dictionary = host.start(session, int(config.get("port", 7777)))
	if not bool(hs.get("ok", false)):
		_fail(str(hs.get("error", "房主监听失败")))
		return
	if lease_path != "":
		if not LeaseScript.write(lease_path, mid, OS.get_process_id(), lease_token):
			_fail("裁判租约无法写入：%s" % lease_path)
			return
	invite_host = str(config.get("inviteHost", "127.0.0.1"))
	invite_ttl = maxi(60, int(config.get("inviteTtl", 1800)))
	invite_refresh_ms = maxi(1, int(config.get("inviteRefreshSec", 300))) * 1000
	invite_path = str(config.get("invitePath", "user://direct_invites.json"))
	if not _write_invites():
		_fail("邀请文件无法写入：%s" % invite_path)
		return
	print("[match] ready ", JSON.stringify({"matchId": mid, "port": int(host.port),
		"seq": int(session.seq), "invitePath": invite_path, "leasePath": lease_path,
		"workId": work, "scenarioId": scenario, "aiSides": ai_sides}))
	await _serve()


## 裁判自己刷新邀请文件：大厅只记路径不记明文，重启后读同一文件恢复旧局；
## 原子替换，避免大厅正好读到半份 JSON。消耗过的一次性邀请会换新 token。
func _write_invites() -> bool:
	var invites := {}
	for seat in session.seats.keys():
		# 大厅要把邀请原样转给各席；统一用与 DirectMatch 相同的 SCS1: 文本，
		# 否则 JSON 里的字典会被 UI 当成“无法识别的邀请”。
		var inv: Dictionary = host.make_invite(str(seat), invite_host, invite_ttl)
		if bool(inv.get("ok", true)):
			invites[str(seat)] = "SCS1:" + Marshalls.utf8_to_base64(JSON.stringify(inv))
	invites["matchId"] = str(session.match_id)
	invites["port"] = int(host.port)
	invites["workId"] = str(session.work_id)
	invites["scenarioId"] = str(session.scenario_id)
	DirAccess.make_dir_recursive_absolute(invite_path.get_base_dir())
	var tmp := invite_path + ".tmp"
	var out := FileAccess.open(tmp, FileAccess.WRITE)
	if out == null:
		return false
	out.store_string(JSON.stringify(invites, "  "))
	out.close()
	return DirAccess.rename_absolute(tmp, invite_path) == OK


func _serve() -> void:
	_next_invite_refresh = Time.get_ticks_msec() + invite_refresh_ms
	_next_lease_ms = Time.get_ticks_msec() + lease_refresh_ms
	_next_store_ms = Time.get_ticks_msec() + store_refresh_ms
	_next_lobby_ms = Time.get_ticks_msec() + 1000
	var lobby_gone := false
	while not stopped:
		host.poll()
		var now := Time.get_ticks_msec()
		if lobby_pid > 0 and now >= _next_lobby_ms:
			_next_lobby_ms = now + 1000
			if not ProcessAlive.is_alive(lobby_pid):
				# 不在这里直接 quit：走正常收尾，确保监听端口和存档锁都释放。
				print("[match] lobby process gone: ", lobby_pid)
				lobby_gone = true
				stopped = true
				break
		if lease_path != "" and now >= _next_lease_ms:
			_next_lease_ms = now + lease_refresh_ms
			if not LeaseScript.touch(lease_path, session.match_id, lease_token):
				store.release_lock()
				print("[match] lease refresh failed: ", lease_path)
				quit(1)
				return
		if now >= _next_store_ms:
			_next_store_ms = now + store_refresh_ms
			if not store.touch_lock():
				store.release_lock()
				print("[match] store lock refresh failed: ", store.lock_path())
				quit(1)
				return
		if now >= _next_invite_refresh:
			_next_invite_refresh = now + invite_refresh_ms
			if not _write_invites():
				print("[match] invite refresh failed: ", invite_path)
		await create_timer(0.02).timeout
	if host != null:
		host.stop()
	if store != null:
		store.release_lock()
	if lobby_gone and lease_path != "":
		# 先放存档锁再清租约：新大厅看到租约失效会立刻重拉裁判，
		# 此时旧锁必须已经释放。租约是“裁判还活着”的权威，不能留到 TTL 过期。
		if not LeaseScript.clear(lease_path):
			print("[match] lease clear failed: ", lease_path)
	quit(0)


func _fail(text: String) -> void:
	if store != null:
		store.release_lock()
	print("[match] failed ", text)
	quit(1)
