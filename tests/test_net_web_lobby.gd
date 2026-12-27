extends SceneTree

## 网页大厅验收：房间账本 / 密码 / 玩家ID / 准备 / 开局 / 客席经中继入席。
## 需要本地先起一个中继服务：
##   PORT=8787 node web/relay_server.mjs
## 可用环境变量 SCS_RELAY_ORIGIN 覆盖地址（默认 http://127.0.0.1:8787）。

const DirectScript = preload("res://scripts/net/direct_match.gd")
const WebLobbyClientScript = preload("res://scripts/net/web_lobby_client.gd")

var pass_n := 0
var fail_n := 0
var origin := "http://127.0.0.1:8787"
var host_cli = null
var guest_cli = null
var host = null
var guest = null


func _init() -> void:
	call_deferred("_run")


func check(label: String, got, want) -> void:
	if got == want:
		pass_n += 1
		print("PASS  ", label)
	else:
		fail_n += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _await(cli, req_id: String, timeout_sec: float = 6.0) -> Dictionary:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(timeout_sec * 1000.0):
		for raw in cli.poll():
			if raw is Dictionary and str((raw as Dictionary).get("reqId", "")) == req_id:
				return raw
		await process_frame
	return {}


func _req(cli, method: String, args: Array, timeout_sec: float = 6.0) -> Dictionary:
	var req_id: String = cli.callv(method, args)
	if req_id == "":
		return {}
	return await _await(cli, req_id, timeout_sec)


func _drive(n: int = 1) -> void:
	for i in n:
		if host != null:
			host.poll()
		if guest != null:
			guest.poll()
		await process_frame


func _until(cond: Callable, timeout_sec: float = 8.0) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(timeout_sec * 1000.0):
		await _drive(1)
		if bool(cond.call()):
			return true
	return false


func _run() -> void:
	var env_origin := OS.get_environment("SCS_RELAY_ORIGIN")
	if env_origin != "":
		origin = env_origin

	host_cli = WebLobbyClientScript.new()
	var ho: Dictionary = host_cli.open_lobby(origin, get_root())
	check("网页大厅客户端打开", bool(ho.get("ok", false)), true)
	check("客户端视为已连接", host_cli.opened, true)
	var hello: Dictionary = await _req(host_cli, "hello", [""])
	check("hello 成功", bool(hello.get("ok", false)), true)
	check("hello 带大厅名", str(hello.get("name", "")) != "", true)

	var r: Dictionary = await _req(host_cli, "create_room",
		["房主A", "rostov-41", "2.2", "digest-test-1", "soviet", "密码房", true, 0, 1, {}, "1234"])
	check("建房成功", bool(r.get("ok", false)), true)
	if not bool(r.get("ok", false)):
		print("  ", r.get("error", ""), " ", r.get("code", ""))
		_finish()
		return
	var room: Dictionary = r.get("room", {})
	var code := str(room.get("code", ""))
	var token_a := str(r.get("token", ""))
	check("房号六位", code.length(), 6)
	check("房主席位 a", str(r.get("seat", "")), "a")
	check("房间标记有密码", bool(room.get("hasPassword", false)), true)
	check("房主玩家ID", str((room.get("seats", {}) as Dictionary).get("a", {}).get("player", "")), "房主A")
	check("对手阵营自动配对", str(room.get("guestSide", "")), "axis")
	var rev := int(room.get("rev", 0))

	var listed: Dictionary = await _req(host_cli, "list_rooms", [""])
	var found := false
	for raw in listed.get("rooms", []):
		if str((raw as Dictionary).get("code", "")) == code:
			found = true
			check("列表标出需密码", bool((raw as Dictionary).get("hasPassword", false)), true)
			check("列表带房主ID", str(((raw as Dictionary).get("seats", {}) as Dictionary).get("a", {}).get("player", "")), "房主A")
	check("公开房出现在列表", found, true)

	guest_cli = WebLobbyClientScript.new()
	var go: Dictionary = guest_cli.open_lobby(origin, get_root())
	check("客机客户端打开", bool(go.get("ok", false)), true)

	var no_pw: Dictionary = await _req(guest_cli, "join_room", [code, "玩家B", "", ""])
	check("无密码被拒", str(no_pw.get("code", "")), "NEED_PASSWORD")
	var bad_pw: Dictionary = await _req(guest_cli, "join_room", [code, "玩家B", "0000", ""])
	check("错密码被拒", str(bad_pw.get("code", "")), "NEED_PASSWORD")
	var joined: Dictionary = await _req(guest_cli, "join_room", [code, "玩家B", "1234", ""])
	check("对密码入席", bool(joined.get("ok", false)), true)
	var token_b := str(joined.get("token", ""))
	check("客席 b", str(joined.get("seat", "")), "b")
	check("客机玩家ID", str(((joined.get("room", {}) as Dictionary).get("seats", {}) as Dictionary).get("b", {}).get("player", "")), "玩家B")
	rev = int((joined.get("room", {}) as Dictionary).get("rev", rev))

	var ra: Dictionary = await _req(host_cli, "set_ready", [token_a, true, rev])
	check("房主准备", bool(ra.get("ok", false)), true)
	var rb: Dictionary = await _req(guest_cli, "set_ready", [token_b, true, rev])
	check("客机准备", bool(rb.get("ok", false)), true)
	rev = int((rb.get("room", {}) as Dictionary).get("rev", rev))

	var dir := "user://net_matches_web_lobby_test"
	var mid := "m_weblobby_%d" % int(Time.get_ticks_msec())
	var hr: Dictionary = DirectScript.create_relay_host("rostov-41", "2.2", 23,
		{"a": "soviet", "b": "axis"}, "a", dir, mid, get_root(), origin)
	check("房主浏览器建中继房", bool(hr.get("ok", false)), true)
	host = hr.get("host")
	var invite: String = host.invite_text("b", "")
	check("客席邀请生成", invite.begins_with("SCS1:"), true)

	var started: Dictionary = await _req(host_cli, "start_match_with_invite", [token_a, invite])
	check("开局成功", bool(started.get("ok", false)), true)
	check("开局后房间对局中", str((started.get("room", {}) as Dictionary).get("state", "")), "playing")
	var match_id := str(started.get("matchId", ""))
	var again: Dictionary = await _req(host_cli, "start_match_with_invite", [token_a, invite])
	check("重复开局返回同一局", bool(again.get("duplicate", false)), true)
	check("重复开局同一 matchId", str(again.get("matchId", "")), match_id)

	var ri: Dictionary = await _req(guest_cli, "room_info", [code, token_b])
	check("客机看到对局中", str((ri.get("room", {}) as Dictionary).get("state", "")), "playing")
	var mi: Dictionary = await _req(guest_cli, "match_info", [token_b])
	check("客机取到本席邀请", str(mi.get("invite", "")), invite)
	check("客机本席席位", str(mi.get("seat", "")), "b")

	# 房主重试开局会带新邀请：duplicate 分支应把客席邀请更新为新值
	var upd: Dictionary = await _req(host_cli, "start_match_with_invite", [token_a, "SCS1:RETRY"])
	check("重复开局可更新邀请", bool(upd.get("duplicate", false)), true)
	var mi2: Dictionary = await _req(guest_cli, "match_info", [token_b])
	check("客机取到更新后的邀请", str(mi2.get("invite", "")), "SCS1:RETRY")
	var restore: Dictionary = await _req(host_cli, "start_match_with_invite", [token_a, invite])
	check("恢复原邀请", bool(restore.get("ok", false)), true)

	var jr: Dictionary = DirectScript.join_text(invite, "", "", {}, Callable(), get_root())
	check("客机凭邀请加入中继", bool(jr.get("ok", false)), true)
	guest = jr.get("guest")
	var ready := await _until(func(): return guest.status == "ready" and host.host.is_seat_online("b"))
	check("客机入席就绪", ready, true)
	check("房主看到对手在线", host.host.is_seat_online("b"), true)

	# 对局指令仍走中继：房主操作经裁判同步到客机
	host.client.last_result = {}
	host.submit("end_phase", {})
	var advanced := await _until(func(): return int(host.client.seq) == 1 and int(guest.client.seq) == 1)
	check("开局后指令同步", advanced, true)

	# 离开 / 回房：席位凭证保留
	var lv: Dictionary = await _req(guest_cli, "leave_room", [token_b])
	check("客机离开保留席位", bool(lv.get("kept", false)), true)
	var rj: Dictionary = await _req(guest_cli, "rejoin_room", [token_b])
	check("凭凭证回房", bool(rj.get("ok", false)), true)

	# 等待室配置：改阵营（无客席时直接生效，有客席时转提议）
	var k: Dictionary = await _req(host_cli, "kick_guest", [token_a])
	check("对局中不能清席", str(k.get("code", "")), "ROOM_CLOSED")

	# 房主关房：大厅直接删房，客席轮询拿 NO_ROOM 被请回大厅，不能再被误加
	var gclose: Dictionary = await _req(guest_cli, "close_room", [token_b])
	check("客席不能关闭房间", str(gclose.get("code", "")), "NOT_HOST")
	var hclose: Dictionary = await _req(host_cli, "close_room", [token_a])
	check("房主关闭房间", bool(hclose.get("ok", false)), true)
	check("关闭回执带房号", str(hclose.get("code", "")), code)
	var gone_ri: Dictionary = await _req(guest_cli, "room_info", [code, token_b])
	check("关房后客席查房得 NO_ROOM", str(gone_ri.get("code", "")), "NO_ROOM")
	var gone_rejoin: Dictionary = await _req(guest_cli, "rejoin_room", [token_b])
	check("关房后客席凭证失效", str(gone_rejoin.get("code", "")), "NOT_JOINED")
	var listed_after: Dictionary = await _req(host_cli, "list_rooms", [""])
	var still_listed := false
	for raw in listed_after.get("rooms", []):
		if str((raw as Dictionary).get("code", "")) == code:
			still_listed = true
	check("关房后公开房列表不再显示", still_listed, false)
	var late_join: Dictionary = await _req(guest_cli, "join_room", [code, "后来者", "1234", ""])
	check("关房后凭房号加入失败", str(late_join.get("code", "")), "NO_ROOM")

	# 房主停止（关页/退出盘面）：中继房一并关闭，客机立刻报错而不是卡在死局
	host.stop()
	var host_left := await _until(func(): return guest.status == "error")
	check("房主离开后客机报错", host_left, true)
	check("客机报错提示房主离开或房间关闭",
		guest.error.contains("房主") or guest.error.contains("房间"), true)

	guest.stop()
	await _drive(2)
	host_cli.close()
	guest_cli.close()
	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)


func _finish() -> void:
	if guest != null:
		guest.stop()
	if host != null:
		host.stop()
	if host_cli != null:
		host_cli.close()
	if guest_cli != null:
		guest_cli.close()
	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
