extends SceneTree

## 网页大厅多人同方 + 联机 PVE 验收：真实站点中继（web/relay_server.mjs）+
## Node 大厅账本（web/relay_lobby.mjs）+ 房主浏览器中继裁定（DirectHost 多客席）。
## 需要本地先起中继服务：PORT=8787 node web/relay_server.mjs
## 可用环境变量 SCS_RELAY_ORIGIN 覆盖地址（默认 http://127.0.0.1:8787）。

const DirectScript = preload("res://scripts/net/direct_match.gd")
const WebLobbyClientScript = preload("res://scripts/net/web_lobby_client.gd")

var pass_n := 0
var fail_n := 0
var origin := "http://127.0.0.1:8787"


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


func _drive(host_seat, guests: Array) -> void:
	if host_seat != null:
		host_seat.poll()
	for g in guests:
		if g != null:
			g.poll()
	await process_frame


func _until(host_seat, guests: Array, cond: Callable, timeout_sec: float = 10.0) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(timeout_sec * 1000.0):
		await _drive(host_seat, guests)
		if bool(cond.call()):
			return true
	return false


func _run() -> void:
	var env_origin := OS.get_environment("SCS_RELAY_ORIGIN")
	if env_origin != "":
		origin = env_origin
	await _test_2v2_relay()
	await _test_pve_relay()
	await _test_pve_two_humans()
	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)


func _test_2v2_relay() -> void:
	var clis: Array = []
	for i in 4:
		var c = WebLobbyClientScript.new()
		var op: Dictionary = c.open_lobby(origin, get_root())
		check("网页大厅客户端 %d 打开" % i, bool(op.get("ok", false)), true)
		clis.append(c)
	var host_cli = clis[0]
	var g1_cli = clis[1]
	var g2_cli = clis[2]
	var g3_cli = clis[3]

	var made: Dictionary = await _req(host_cli, "create_room",
		["房主", "rostov-41", "2.2", "digest-m1", "soviet", "网页2V2", true, 0, 2, {}, ""])
	check("2V2 建房成功", bool(made.get("ok", false)), true)
	var room: Dictionary = made.get("room", {})
	var code := str(room.get("code", ""))
	var token_a := str(made.get("token", ""))
	check("建房返回 maxPerSide=2", int(room.get("maxPerSide", 0)), 2)
	check("2V2 四个席位槽", (room.get("seats", {}) as Dictionary).keys().size(), 4)

	var j1: Dictionary = await _req(g1_cli, "join_room", [code, "对手1", "", "digest-m1"])
	check("第一人落对手席 b", str(j1.get("seat", "")), "b")
	var j2: Dictionary = await _req(g2_cli, "join_room", [code, "队友", "", "digest-m1"])
	check("第二人按自动平衡补同方 a2", str(j2.get("seat", "")), "a2")
	var j3: Dictionary = await _req(g3_cli, "join_room", [code, "对手2", "", "digest-m1", "axis"])
	check("指定对手阵营落 b2", str(j3.get("seat", "")), "b2")
	var tokens := {
		"a": token_a,
		"b": str(j1.get("token", "")),
		"a2": str(j2.get("token", "")),
		"b2": str(j3.get("token", "")),
	}
	var rev := int((j3.get("room", {}) as Dictionary).get("rev", 0))

	var ready_a: Dictionary = await _req(host_cli, "set_ready", [tokens["a"], true, rev])
	check("房主准备", bool(ready_a.get("ok", false)), true)
	var ready_b: Dictionary = await _req(g1_cli, "set_ready", [tokens["b"], true, rev])
	check("对手 b 准备", bool(ready_b.get("ok", false)), true)
	var ready_a2: Dictionary = await _req(g2_cli, "set_ready", [tokens["a2"], true, rev])
	check("队友 a2 准备", bool(ready_a2.get("ok", false)), true)
	var ready_b2: Dictionary = await _req(g3_cli, "set_ready", [tokens["b2"], true, rev])
	check("对手 b2 准备", bool(ready_b2.get("ok", false)), true)

	var dir := "user://net_matches_web_multi"
	var mid := "m_webmulti_%d" % int(Time.get_ticks_msec())
	var seats := {"a": "soviet", "a2": "soviet", "b": "axis", "b2": "axis"}
	var hr: Dictionary = DirectScript.create_relay_host("rostov-41", "2.2", 23,
		seats, "a", dir, mid, get_root(), origin, {})
	check("房主浏览器建 2V2 中继房", bool(hr.get("ok", false)), true)
	var host_seat = hr.get("host")
	var invites := {
		"b": host_seat.invite_text("b", ""),
		"a2": host_seat.invite_text("a2", ""),
		"b2": host_seat.invite_text("b2", ""),
	}
	check("三张中继邀请各自生成", invites["b"] != "" and invites["a2"] != "" and invites["b2"] != "", true)
	check("各席中继 key 不同", str(DirectScript.parse_text(invites["b"]).get("relayKey", "")) \
		!= str(DirectScript.parse_text(invites["a2"]).get("relayKey", "")), true)

	var started: Dictionary = await _req(host_cli, "start_match_with_invites", [token_a, invites])
	check("2V2 开局成功", bool(started.get("ok", false)), true)
	check("开局返回四席", started.get("seats", {}), seats)

	var guests: Array = []
	for sid in ["b", "a2", "b2"]:
		var jr: Dictionary = DirectScript.join_text(str(invites[sid]), "", "", {}, Callable(), get_root())
		check("客席 %s 开始加入中继" % sid, bool(jr.get("ok", false)), true)
		guests.append(jr.get("guest"))
	check("三席拿到各自本席邀请",
		str(DirectScript.parse_text(str(invites["b2"])).get("seat", "")), "b2")

	var joined := await _until(host_seat, guests, func():
		var all_ready := true
		for g in guests:
			if g.status != "ready":
				all_ready = false
		for sid in ["b", "a2", "b2"]:
			if not host_seat.host.is_seat_online(sid):
				all_ready = false
		return all_ready, 15.0)
	check("三个远端席位全部入席并认证", joined, true)
	var peers_ok := await _until(host_seat, guests, func():
		return host_seat.host.is_peer_online("b") and host_seat.host.is_peer_online("a2") \
			and host_seat.host.is_peer_online("b2"), 6.0)
	check("房主中继按席统计在线", peers_ok, true)

	# 每个客席各发一次 resync：验证 客席 key→房主伪连接→回复目标席 key 的往返路由。
	for i in guests.size():
		var g = guests[i]
		var before := int(g.client.welcome_count)
		g.client.request_resync()
		var replied := await _until(host_seat, guests,
			func(): return int(g.client.welcome_count) > before, 6.0)
		check("客席 %d 上行经中继并收到本席欢迎" % i, replied, true)

	# 房主提交结束阶段：多人同方只锁定本席，所有远端席位都收到同一序号与锁定进度。
	for g in guests:
		g.client.logs_delta.clear()
	host_seat.client.last_result = {}
	host_seat.submit("end_phase", {})
	var synced := await _until(host_seat, guests, func():
		for g in guests:
			if int(g.client.seq) != 1:
				return false
		return true, 6.0)
	check("房主操作同步到全部客席", synced, true)
	var got_locks := true
	for g in guests:
		var locks: Dictionary = g.client.view.get("phaseLocks", {})
		if int(locks.get("need", 0)) != 2 or not (locks.get("seats", []) as Array).has("a"):
			got_locks = false
	check("三客席都收到锁定进度", got_locks, true)
	check("三客席各自视角正确", [str(guests[0].client.side), str(guests[1].client.side),
		str(guests[2].client.side)], ["axis", "soviet", "axis"])

	for g in guests:
		g.stop()
	host_seat.stop()
	await _drive(null, [])
	for c in clis:
		c.close()


func _test_pve_relay() -> void:
	var host_cli = WebLobbyClientScript.new()
	var op: Dictionary = host_cli.open_lobby(origin, get_root())
	check("PVE 大厅客户端打开", bool(op.get("ok", false)), true)
	var made: Dictionary = await _req(host_cli, "create_room",
		["房主", "rostov-41", "2.2", "digest-pve", "axis", "网页PVE", true, 0, 1,
		{"soviet": "recruit"}, ""])
	check("PVE 建房成功", bool(made.get("ok", false)), true)
	var room: Dictionary = made.get("room", {})
	var token_a := str(made.get("token", ""))
	check("PVE 房间记录 AI 阵营", (room.get("aiSides", {}) as Dictionary).get("soviet", ""), "recruit")
	check("PVE 只显示房主席", (room.get("seats", {}) as Dictionary).has("b"), false)
	var rev := int(room.get("rev", 0))
	var ready: Dictionary = await _req(host_cli, "set_ready", [token_a, true, rev])
	check("PVE 房主准备", bool(ready.get("ok", false)), true)

	var dir := "user://net_matches_web_multi"
	var mid := "m_webpve_%d" % int(Time.get_ticks_msec())
	var ai_map := {"soviet": "recruit"}
	var hr: Dictionary = DirectScript.create_relay_host("rostov-41", "2.2", 23,
		{"a": "axis"}, "a", dir, mid, get_root(), origin, ai_map)
	check("PVE 房主浏览器建中继房", bool(hr.get("ok", false)), true)
	var host_seat = hr.get("host")
	check("PVE 裁判核登记 AI 方", host_seat.session.has_ai_side(), true)
	check("PVE AI 方不占人类席位", host_seat.session.seats.has("soviet")
		or host_seat.session.seats.has("b"), false)

	var started: Dictionary = await _req(host_cli, "start_match_with_invites", [token_a, {}])
	check("PVE 仅房主可无邀请开局", bool(started.get("ok", false)), true)
	check("PVE 开局返回 AI 配置", started.get("aiSides", {}), ai_map)
	check("PVE 开局返回人类席位", started.get("seats", {}), {"a": "axis"})

	# AI 推进背压：远端待发/在途文本达到阈值时先停一拍，队列消化后再继续，
	# 否则房主每 90ms 一拍、远端每拍一条 POST 会越落越远。
	var bp_seq := int(host_seat.session.seq)
	host_seat.host._relay_outbox = [{"seat": "a", "text": "x".repeat(300000)}]
	host_seat.host._ai_last_beat_ms = 0
	host_seat.host._pump_ai()
	check("AI 在远端中继积压超阈值时暂停一拍", int(host_seat.session.seq), bp_seq)
	host_seat.host._relay_outbox = []
	host_seat.host._pump_ai()
	check("积压清空后 AI 立即恢复推进", int(host_seat.session.seq) > bp_seq, true)

	# 房主浏览器拍 AI：不推进本地代打，由 DirectHost._pump_ai 经同一套提交/广播链路推进。
	var moved := false
	var stalled_text := ""
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 15000:
		host_seat.poll()
		await process_frame
		if str(host_seat.host.last_error).contains("AI 停表"):
			stalled_text = str(host_seat.host.last_error)
			break
		if int(host_seat.client.seq) > 0 and str(host_seat.session.state.active_side) != "soviet":
			moved = true
			break
	check("PVE AI 方在房主浏览器内推进并交还行动权", moved, true)
	check("PVE 无停表错误", stalled_text, "")
	check("PVE 房主客户端拿到广播序号", int(host_seat.client.seq) > 0, true)
	host_seat.stop()
	await _drive(null, [])
	host_cli.close()


## 2 人 PVE：房主 + 同方队友两席人类，对手方 AI；AI 连拍广播经中继同步到队友。
func _test_pve_two_humans() -> void:
	var host_cli = WebLobbyClientScript.new()
	var mate_cli = WebLobbyClientScript.new()
	check("2人PVE 大厅客户端打开", bool(host_cli.open_lobby(origin, get_root()).get("ok", false)), true)
	check("2人PVE 队友大厅客户端打开", bool(mate_cli.open_lobby(origin, get_root()).get("ok", false)), true)
	var made: Dictionary = await _req(host_cli, "create_room",
		["房主", "rostov-41", "2.2", "digest-pve2", "axis", "网页2人PVE", true, 0, 2,
		{"soviet": "recruit"}, ""])
	check("2人PVE 建房成功", bool(made.get("ok", false)), true)
	var room: Dictionary = made.get("room", {})
	var code := str(room.get("code", ""))
	var token_a := str(made.get("token", ""))
	check("2人PVE 对手方 AI 隐藏 b 席", (room.get("seats", {}) as Dictionary).has("b"), false)
	var joined: Dictionary = await _req(mate_cli, "join_room",
		[code, "队友", "", "digest-pve2"])
	check("2人PVE 队友落到同方 a2", str(joined.get("seat", "")), "a2")
	var token_a2 := str(joined.get("token", ""))
	var rev := int((joined.get("room", {}) as Dictionary).get("rev", 0))
	await _req(host_cli, "set_ready", [token_a, true, rev])
	var mate_ready: Dictionary = await _req(mate_cli, "set_ready", [token_a2, true, rev])
	check("2人PVE 双方准备", bool(mate_ready.get("ok", false)), true)

	var dir := "user://net_matches_web_multi"
	var mid := "m_webpve2_%d" % int(Time.get_ticks_msec())
	var ai_map := {"soviet": "recruit"}
	var hr: Dictionary = DirectScript.create_relay_host("rostov-41", "2.2", 23,
		{"a": "axis", "a2": "axis"}, "a", dir, mid, get_root(), origin, ai_map)
	check("2人PVE 房主浏览器建中继房", bool(hr.get("ok", false)), true)
	var host_seat = hr.get("host")
	var invite_a2: String = host_seat.invite_text("a2", "")
	var started: Dictionary = await _req(host_cli, "start_match_with_invites",
		[token_a, {"a2": invite_a2}])
	check("2人PVE 开局成功", bool(started.get("ok", false)), true)
	check("2人PVE 开局返回同方双席", started.get("seats", {}), {"a": "axis", "a2": "axis"})
	var jr: Dictionary = DirectScript.join_text(invite_a2, "", "", {}, Callable(), get_root())
	check("2人PVE 队友加入中继", bool(jr.get("ok", false)), true)
	var guest = jr.get("guest")
	var entered := await _until(host_seat, [guest], func():
		return guest.status == "ready" and host_seat.host.is_seat_online("a2"), 15.0)
	check("2人PVE 队友入席并认证", entered, true)

	# AI 连续行动整手结束后，房主与队友必须收到同一序号（不积压、不落后）。
	var synced := await _until(host_seat, [guest], func():
		return str(host_seat.session.state.active_side) != "soviet" \
			and int(host_seat.client.seq) > 0 \
			and int(guest.client.seq) == int(host_seat.session.seq), 30000.0)
	check("2人PVE AI 一手结束后房主与队友同步", synced, true)
	check("2人PVE 队友收到 AI 广播", int(guest.client.seq) > 0, true)
	check("2人PVE 无 AI 停表", str(host_seat.host.last_error).contains("AI 停表"), false)
	guest.stop()
	host_seat.stop()
	await _drive(null, [])
	host_cli.close()
	mate_cli.close()
