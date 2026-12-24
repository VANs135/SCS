extends SceneTree

## M3 无界面大厅入口。
## 用法：godot --headless --path <repo> --script res://server/lobby_main.gd -- --config=<json>
## 配置：{"port":7788,"infoPath":"user://lobby_info.json"}。
## 首版只做房间账本与 TLS/WSS 入口；单局裁判进程由 match_main.gd 另起，托管调度下一版接。

const LobbyNetScript = preload("res://scripts/net/lobby_net.gd")
const ServiceScript = preload("res://scripts/net/lobby_service.gd")
const Launcher = preload("res://scripts/net/match_launcher.gd")
const MatchLeaseScript = preload("res://scripts/net/match_lease.gd")

# 冷启动时裁判要载入作品与规则，3 秒不够；等邀请文件最多 15 秒。
const MATCH_INVITE_WAIT_MS := 15000

var net = null
var svc = null
var cfg := {}


func _init() -> void:
	call_deferred("_run")


func _launch_match(start: Dictionary) -> Dictionary:
	var mid := str(start.get("matchId", ""))
	if mid == "":
		return {"ok": false, "error": "start 结果缺少 matchId"}
	var base := str(cfg.get("saveDir", "user://net_lobby"))
	var match_dir := base.path_join(mid)
	var port := Launcher.pick_port(int(cfg.get("matchPortBase", 7800)))
	if port <= 0:
		return {"ok": false, "error": "没有可用的裁判端口"}
	var cfg_path := match_dir.path_join("match_config.json")
	var invite_path := match_dir.path_join("invite.json")
	var lease_path := match_dir.path_join("match_lease.json")
	var lease_token := MatchLeaseScript.new_token()
	var match_cfg: Dictionary = Launcher.config_for(start, port,
		Launcher.save_dir(base), invite_path, str(cfg.get("inviteHost", "127.0.0.1")),
		{"leasePath": lease_path, "leaseToken": lease_token,
			"lobbyPid": OS.get_process_id()})
	if not Launcher.write_config(cfg_path, match_cfg):
		return {"ok": false, "error": "裁判配置无法写入"}
	var engine := str(cfg.get("enginePath", ""))
	var project := str(cfg.get("projectPath", ""))
	var pid := 0
	var invites := {}
	if engine == "":
		return {"ok": false, "error": "未配置 enginePath，裁判进程未启动"}
	pid = Launcher.spawn(engine, project, cfg_path)
	if pid <= 0:
		return {"ok": false, "error": "裁判进程启动失败"}
	# 裁判进程先把邀请文件写出来，再开放监听；这里等它落盘后随开局回包发给两席。
	for i in int(MATCH_INVITE_WAIT_MS / 50):
		if FileAccess.file_exists(invite_path):
			break
		OS.delay_msec(50)
	var f := FileAccess.open(invite_path, FileAccess.READ)
	if f != null:
		var parsed = JSON.parse_string(f.get_as_text())
		f.close()
		if parsed is Dictionary:
			invites = parsed
	if not _invites_complete(invites, _seat_ids_of(start.get("seats", {}))):
		# 裁判已起但没交出全部人类席位的邀请时不能把子进程留在后台。
		if pid > 0:
			OS.kill(pid)
		return {"ok": false, "error": "裁判邀请未生成或缺少席位"}
	return {"port": port, "configPath": cfg_path, "invitePath": invite_path,
		"leasePath": lease_path, "leaseToken": lease_token,
		"pid": pid, "saveDir": Launcher.save_dir(base), "invites": invites}


## 裁判异常退出后按原 match_config 再拉起一次；match_main 会从最近检查点恢复。
## 新进程用新端口和新租约，旧席位凭证不变；成功后才把新邀请挂回房间。
func _restart_match(room: Dictionary) -> Dictionary:
	var mid := str(room.get("matchId", ""))
	var cfg_path := str(room.get("matchConfigPath", ""))
	if mid == "" or cfg_path == "" or not FileAccess.file_exists(cfg_path):
		return {"ok": false, "error": "没有可用的裁判配置"}
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(cfg_path))
	if not parsed is Dictionary:
		return {"ok": false, "error": "裁判配置损坏"}
	var match_cfg: Dictionary = parsed
	var port := Launcher.pick_port(int(cfg.get("matchPortBase", 7800)))
	if port <= 0:
		return {"ok": false, "error": "没有可用的裁判端口"}
	var match_dir := cfg_path.get_base_dir()
	var invite_path := match_dir.path_join("invite.json")
	var lease_path := match_dir.path_join("match_lease.json")
	var lease_token := MatchLeaseScript.new_token()
	match_cfg["port"] = port
	match_cfg["leasePath"] = lease_path
	match_cfg["leaseToken"] = lease_token
	match_cfg["leaseRefreshSec"] = int(cfg.get("leaseRefreshSec", 5))
	# 大厅重启后旧配置里记的是上一个大厅进程；必须换成当前 pid，
	# 否则新裁判一启动就会把已经消失的旧 pid 当成“大厅已退出”而自杀。
	match_cfg["lobbyPid"] = OS.get_process_id()
	if not Launcher.write_config(cfg_path, match_cfg):
		return {"ok": false, "error": "裁判配置无法写入"}
	# 原进程留下的是旧端口/旧 token 的邀请；不先删掉就会把旧邀请误当新裁判已就绪。
	if FileAccess.file_exists(invite_path):
		var removed := DirAccess.remove_absolute(invite_path)
		if removed != OK:
			return {"ok": false, "error": "旧邀请无法清理"}
	var engine := str(cfg.get("enginePath", ""))
	var project := str(cfg.get("projectPath", ""))
	if engine == "":
		return {"ok": false, "error": "未配置 enginePath"}
	var pid := Launcher.spawn(engine, project, cfg_path)
	if pid <= 0:
		return {"ok": false, "error": "裁判进程启动失败"}
	for i in int(MATCH_INVITE_WAIT_MS / 50):
		if FileAccess.file_exists(invite_path):
			break
		OS.delay_msec(50)
	var invites := {}
	var f := FileAccess.open(invite_path, FileAccess.READ)
	if f != null:
		var data = JSON.parse_string(f.get_as_text())
		f.close()
		if data is Dictionary:
			invites = data
	if not _invites_complete(invites, _occupied_room_seats(room)):
		if pid > 0:
			OS.kill(pid)
		return {"ok": false, "error": "裁判重启后没有生成邀请"}
	var attached: Dictionary = svc.attach_restarted(str(room.get("roomId", "")), mid,
		invites, port, pid, invite_path, cfg_path, lease_path, lease_token)
	if not bool(attached.get("ok", false)):
		if pid > 0:
			OS.kill(pid)
		return attached
	return {"ok": true, "port": port, "pid": pid}


## 每个入席的人类席位都要有自己的邀请；AI 方不进 seats，因此不要求邀请。
func _invites_complete(invites: Dictionary, seat_ids: Array) -> bool:
	if invites.is_empty() or not invites.has("a"):
		return false
	if seat_ids.is_empty():
		return invites.has("b")
	for seat in seat_ids:
		if not invites.has(str(seat)):
			return false
	return true


func _seat_ids_of(seats) -> Array:
	var out: Array = []
	if seats is Dictionary:
		for seat in (seats as Dictionary).keys():
			out.append(str(seat))
	return out


func _occupied_room_seats(room: Dictionary) -> Array:
	var out: Array = []
	var seats = room.get("seats", {})
	if seats is Dictionary:
		for seat in (seats as Dictionary).keys():
			var s = (seats as Dictionary)[seat]
			if s is Dictionary and not (s as Dictionary).is_empty():
				out.append(str(seat))
	return out


func _read_config() -> Dictionary:
	var all := OS.get_cmdline_args() + OS.get_cmdline_user_args()
	for arg in all:
		var text := str(arg)
		if text.begins_with("--config="):
			var path := text.substr("--config=".length())
			if FileAccess.file_exists(path):
				var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
				if parsed is Dictionary:
					return parsed
	return {}


func _run() -> void:
	cfg = _read_config()
	svc = ServiceScript.new()
	svc.restart_fn = _restart_match
	var base := str(cfg.get("saveDir", "user://net_lobby"))
	var index_path := str(cfg.get("indexPath", base.path_join("lobby_index.json")))
	var lease: Dictionary = ServiceScript.acquire_index_lease(index_path)
	if not bool(lease.get("ok", false)):
		print("LOBBY_FAIL ", JSON.stringify(lease))
		quit(1)
		return
	var lease_token := str(lease.get("token", ""))
	var old: Dictionary = ServiceScript.load_from(index_path)
	if not old.is_empty():
		svc.import_state(old)
		print("LOBBY_RESTORE ", JSON.stringify({"rooms": (old.get("rooms", {}) as Dictionary).size()}))
	net = LobbyNetScript.new()
	net.starter = _launch_match
	var plain_ws := bool(cfg.get("plainWs", false))
	var public_name := str(cfg.get("publicCommonName", ""))
	var start_opts := {
		"plainWs": plain_ws,
		"bindHost": str(cfg.get("bindHost", "127.0.0.1" if plain_ws else "0.0.0.0")),
		# TLS 直连时证书固定是自签 CN；只有反向代理终止 TLS 才使用外部域名。
		"commonName": public_name if plain_ws else "SCS Lobby",
	}
	var r: Dictionary = net.start(svc, int(cfg.get("port", 7788)), start_opts)
	if not bool(r.get("ok", false)):
		ServiceScript.release_index_lease(index_path, lease_token)
		print("LOBBY_FAIL ", JSON.stringify(r))
		quit(1)
		return
	var public_cert := ""
	if plain_ws:
		var cert_path := str(cfg.get("publicCertPath", ""))
		if cert_path == "" or not FileAccess.file_exists(cert_path):
			net.stop()
			ServiceScript.release_index_lease(index_path, lease_token)
			print("LOBBY_FAIL ", JSON.stringify({"code": "NO_PUBLIC_CERT",
				"error": "plainWs 需要 publicCertPath 指向反向代理证书"}))
			quit(1)
			return
		public_cert = FileAccess.get_file_as_string(cert_path)
		if public_cert.strip_edges() == "":
			net.stop()
			ServiceScript.release_index_lease(index_path, lease_token)
			print("LOBBY_FAIL ", JSON.stringify({"code": "BAD_PUBLIC_CERT",
				"error": "反向代理证书为空"}))
			quit(1)
			return
		var probe := X509Certificate.new()
		if probe.load_from_string(public_cert) != OK:
			net.stop()
			ServiceScript.release_index_lease(index_path, lease_token)
			print("LOBBY_FAIL ", JSON.stringify({"code": "BAD_PUBLIC_CERT",
				"error": "反向代理证书无法解析"}))
			quit(1)
			return
		if public_name.strip_edges() == "":
			net.stop()
			ServiceScript.release_index_lease(index_path, lease_token)
			print("LOBBY_FAIL ", JSON.stringify({"code": "BAD_PUBLIC_NAME",
				"error": "plainWs 需要 publicCommonName"}))
			quit(1)
			return
	var public_port := int(cfg.get("publicPort", 0))
	if public_port <= 0:
		public_port = int(net.port)
	var info := {"port": public_port, "certPem": public_cert if plain_ws else str(net.cert_pem),
		"commonName": (public_name if plain_ws else "SCS Lobby"),
		"protocol": 1}
	var info_path := str(cfg.get("infoPath", ""))
	if info_path != "":
		DirAccess.make_dir_recursive_absolute(info_path.get_base_dir())
		var f := FileAccess.open(info_path, FileAccess.WRITE)
		if f != null:
			f.store_string(JSON.stringify(info, "  "))
			f.close()
	print("LOBBY_READY ", JSON.stringify({"port": public_port, "listenPort": int(net.port)}))
	var base2 := str(cfg.get("saveDir", "user://net_lobby"))
	var index_path2 := str(cfg.get("indexPath", base2.path_join("lobby_index.json")))
	var last_save := 0
	var last_expire := 0
	while true:
		net.poll()
		var now := Time.get_ticks_msec()
		if now - last_expire > 15000:
			last_expire = now
			# 两席都退出的房间不能一直占着房号与裁判端口。
			var swept: Dictionary = svc.expire_idle()
			var closed_rooms: Array = swept.get("closed", [])
			if not closed_rooms.is_empty():
				print("LOBBY_EXPIRE ", JSON.stringify({"rooms": closed_rooms.size(),
					"pids": (swept.get("pids", []) as Array).size()}))
			for pid in swept.get("pids", []):
				if int(pid) > 0 and not OS.is_process_running(int(pid)):
					continue
				if int(pid) > 0:
					OS.kill(int(pid))
		if now - last_save > 2000:
			last_save = now
			svc.save_to(index_path2)
			if not ServiceScript.touch_index_lease(index_path2, lease_token):
				ServiceScript.release_index_lease(index_path2, lease_token)
				print("LOBBY_FAIL ", JSON.stringify({"code": "LEASE_LOST",
					"error": "索引租约已失效"}))
				quit(1)
				return
		OS.delay_msec(10)
