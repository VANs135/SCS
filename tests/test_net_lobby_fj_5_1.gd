extends SceneTree

## FJ 5.1 联机：两套菜单/盘面经真实大厅进入空降，轴心规划并结算一单，
## 随后裁判重启、盟军客机从大厅取新邀请热重连，核对账本、序号与席位。
##
## 与 INS 5.4 的 `air_drop` 历史落点分开：FJ 走 `air_plan` / `air_plan_resolve`，
## 规划窗只给轴心，盟军只看公开账本和轮到自己作答的防空待选。

const ServiceScript = preload("res://scripts/net/lobby_service.gd")
const NetScript = preload("res://scripts/net/lobby_net.gd")
const DirectMatchScript = preload("res://scripts/net/direct_match.gd")

const WORK := "fallschirmjaeger"
const SCEN := "5.1"

var fails := 0
var passes := 0
var probe_host = null
var probe_match_id := ""
var save_dir := ""


func check(label: String, got, want) -> void:
	if got == want:
		passes += 1
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _pump(net, homes: Array) -> void:
	net.poll()
	if probe_host != null:
		probe_host.poll()
	for home in homes:
		if home == null or not is_instance_valid(home):
			continue
		var nh = home.get("net_host")
		if nh != null:
			nh.poll()
		var ng = home.get("net_guest")
		if ng != null:
			ng.poll()
		var lc = home.get("lobby_client")
		if lc != null:
			home._lobby_poll()


func _wait(net, homes: Array, cond: Callable, timeout_ms: int = 10000) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < timeout_ms:
		_pump(net, homes)
		if bool(cond.call()):
			return true
		await process_frame
	return false


func _write_invites(path: String, host, match_id: String, port: int) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({
			"a": host.invite_text("a", "127.0.0.1"),
			"b": host.invite_text("b", "127.0.0.1"),
			"matchId": match_id, "port": port}, "  "))
		f.close()


func _wait_board(net, homes: Array, app, timeout_ms: int = 3000) -> bool:
	return await _wait(net, homes,
		func(): return app != null and int(app._net_last_seq) == int(app._net_client().seq),
		timeout_ms)


func _find_air_order(st) -> Dictionary:
	if st == null or st.airdrop_mod == null:
		return {}
	var c = st.airdrop_mod
	var planned: Dictionary = c.controls().get("planned", {})
	for raw in c.airdrop_roster():
		var uid := str(raw)
		if planned.has(uid):
			continue
		var choices: Dictionary = c.airdrop_choices(uid)
		if choices.is_empty():
			continue
		for mode in choices:
			var mode_id := str(mode)
			for raw_hex in st.hexes:
				var hx := str(raw_hex)
				var placed: Dictionary = c.placement(uid, hx,
					mode_id.trim_suffix("_reduced"), mode_id.ends_with("_reduced"))
				if bool(placed.get("ok", false)):
					return {"uid": uid, "hex": hx, "choice": mode_id}
	return {}


func _run() -> void:
	var svc = ServiceScript.new()
	svc.is_pid_alive_fn = func(_pid: int) -> bool: return true
	var net = NetScript.new()
	var started: Dictionary = net.start(svc, 0)
	check("大厅监听", bool(started.get("ok", false)), true)
	if not bool(started.get("ok", false)):
		quit(1)
		return
	var port := int(started.get("port", 0))
	var cert := str(started.get("certPem", ""))

	var a = load("res://home.tscn").instantiate()
	root.add_child(a)
	await process_frame
	a._goto("net_server")
	a.lobby_server_host = "127.0.0.1"
	a.lobby_server_port = str(port)
	a.lobby_server_cert = cert
	a.lobby_server_cn = "SCS Lobby"
	a._lobby_connect()
	check("房主连上大厅", await _wait(net, [a],
		func(): return a.lobby_client != null and a.lobby_client.opened), true)
	await _wait(net, [a], func(): return a.lobby_server_welcomed)

	a.lobby_create_work = WORK
	a.lobby_create_scenario = SCEN
	a.lobby_create_side = "axis"
	a.lobby_create_name = "FJ 5.1 双端"
	a.lobby_create_public = true
	a._lobby_create_room()
	check("房主建房进入等待室", await _wait(net, [a],
		func(): return not a.lobby_room_data.is_empty()), true)
	var code := str(a.lobby_room_data.get("code", ""))
	var room_id := str(a.lobby_room_data.get("roomId", ""))
	check("房号六位", code.length(), 6)
	check("房间作品 FJ", str(a.lobby_room_data.get("workId", "")), WORK)
	check("房间剧本 5.1", str(a.lobby_room_data.get("scenarioId", "")), SCEN)
	check("房主执轴心", str(a.lobby_room_data.get("hostSide", "")), "axis")
	var bad_side: Dictionary = svc.create_room("不合格", WORK, SCEN, "digest", "soviet",
		"坏阵营", true)
	check("FJ 拒绝苏军阵营", str(bad_side.get("code", "")), "BAD_SIDE")

	var b = load("res://home.tscn").instantiate()
	root.add_child(b)
	await process_frame
	b._goto("net_server")
	b.lobby_server_host = "127.0.0.1"
	b.lobby_server_port = str(port)
	b.lobby_server_cert = cert
	b.lobby_server_cn = "SCS Lobby"
	b._lobby_connect()
	check("客机连上大厅", await _wait(net, [a, b],
		func(): return b.lobby_client != null and b.lobby_client.opened), true)
	await _wait(net, [a, b], func(): return b.lobby_server_welcomed)
	b._lobby_join_code(code)
	check("客机入席等待室", await _wait(net, [a, b],
		func(): return not b.lobby_room_data.is_empty()), true)
	check("客席 b", b.lobby_match_seat, "b")
	check("客机执盟军", str(b.lobby_room_data.get("guestSide", "")), "allied")

	a._lobby_set_ready(true)
	b._lobby_set_ready(true)
	await _wait(net, [a, b], func():
		var sa: Dictionary = a.lobby_room_data.get("seats", {})
		var sb: Dictionary = b.lobby_room_data.get("seats", {})
		return bool((sa.get("a", {}) as Dictionary).get("ready", false)) \
			and bool((sa.get("b", {}) as Dictionary).get("ready", false)) \
			and bool((sb.get("a", {}) as Dictionary).get("ready", false)) \
			and bool((sb.get("b", {}) as Dictionary).get("ready", false)))
	check("双方已准备", bool((a.lobby_room_data.get("seats", {}).get("b", {}) as Dictionary).get("ready", false)), true)

	save_dir = "user://net_tests/lobby_fj_5_1_%d" % Time.get_ticks_msec()
	net.starter = func(start: Dictionary) -> Dictionary:
		probe_match_id = str(start.get("matchId", ""))
		var res: Dictionary = DirectMatchScript.create_host(
			str(start.get("workId", "")), str(start.get("scenarioId", "")),
			int(start.get("seed", 0)), start.get("seats", {}), 0, "a",
			save_dir, probe_match_id)
		if not bool(res.get("ok", false)):
			return res
		probe_host = res.get("host")
		var invite_path := save_dir.path_join("invites.json")
		_write_invites(invite_path, probe_host, probe_match_id, int(res.get("port", 0)))
		return {"port": int(res.get("port", 0)),
			"invites": {"a": probe_host.invite_text("a", "127.0.0.1"),
				"b": probe_host.invite_text("b", "127.0.0.1")}, "pid": 4242,
			"invitePath": invite_path}
	a._lobby_start_match()

	check("房主拿到本席邀请", await _wait(net, [a, b],
		func(): return a.net_guest != null and a.net_guest.status == "ready"), true)
	check("客机拿到本席邀请", await _wait(net, [a, b],
		func(): return b.net_guest != null and b.net_guest.status == "ready"), true)
	var app_a = a.get_node_or_null("Main")
	var app_b = b.get_node_or_null("Main")
	check("房主进入盘面", app_a != null, true)
	check("客机进入盘面", app_b != null, true)
	if app_a == null or app_b == null:
		print("\n%d passed, %d failed" % [passes, fails])
		quit(1)
		return
	check("房主本地轴心", str(app_a.local_side), "axis")
	check("客机本地盟军", str(app_b.local_side), "allied")
	check("客机阵营属于 FJ", app_b.state.profile.side_ids().has(app_b.local_side), true)
	# FJ 5.1 从上一夜重整开始，推进到第 1 回合空降阶段。
	var advanced := 0
	while advanced < 20 and int(app_a.state.phase) != GameState.Phase.AIR_DROP \
			and not bool(app_a.state.game_over):
		var side := str(app_a.state.active_side)
		var seq0 := int(a.net_guest.client.seq)
		if side == "axis":
			app_a._net_submit("end_phase", {})
		else:
			app_b._net_submit("end_phase", {})
		var ok := await _wait(net, [a, b],
			func(): return int(a.net_guest.client.seq) > seq0, 5000)
		if ok:
			# `_pump` 先轮询传输层，盘面的 `_net_poll` 下一帧才把视图写进 state；
			# 不等这一步会把空降阶段整段推过去。
			ok = await _wait(net, [a, b], func():
				return int(app_a.state.phase) == int(app_a.net_guest.client.view.get("phase", -1)), 3000)
		check("推进阶段 %d（%s）" % [advanced + 1, side], ok, true)
		if not ok:
			break
		advanced += 1
	check("FJ 处于空降阶段", int(app_a.state.phase), GameState.Phase.AIR_DROP)
	await _wait(net, [a, b], func(): return app_a.air_window.visible)
	check("轴心规划窗打开", app_a.air_window.visible, true)
	check("盟军看不到轴心规划窗", app_b.air_window.visible, false)

	var order := _find_air_order(app_a.state)
	check("找到可安排的空运单", not order.is_empty(), true)
	if order.is_empty():
		print("\n%d passed, %d failed" % [passes, fails])
		quit(1)
		return
	var uid := str(order.get("uid", ""))
	var hx := str(order.get("hex", ""))
	var choice := str(order.get("choice", ""))
	app_a.state.drop_selected = uid
	app_a.air_plan_mode.clear()
	app_a.air_plan_mode.add_item(choice)
	app_a.air_plan_mode.set_item_metadata(0, choice)
	app_a.air_plan_mode.select(0)
	var seq_before_order := int(a.net_guest.client.seq)
	app_a._on_drop_hex(hx)
	var order_ok := await _wait(net, [a, b],
		func(): return int(a.net_guest.client.seq) > seq_before_order)
	if not order_ok:
		print("  order=", order, " toast=", app_a.toast_label.text if app_a.toast_label != null else "")
	check("安排空运被裁判接受", order_ok, true)
	await _wait_board(net, [a, b], app_a)
	check("裁判账本记下单", app_a.state.vp_ledger.get("airlift", {}).get("orders", {}).has(uid), true)
	check("安排后自动选中下一枚", str(app_a.state.drop_selected) != "", true)

	# 连续安排第二单：不重新点轴心名册，直接用自动选中的算子再点落点。
	var order2 := _find_air_order(app_a.state)
	check("找到第二单", not order2.is_empty(), true)
	if not order2.is_empty():
		var uid2 := str(order2.get("uid", ""))
		var hx2 := str(order2.get("hex", ""))
		var choice2 := str(order2.get("choice", ""))
		app_a.state.drop_selected = uid2
		app_a.air_plan_mode.clear()
		app_a.air_plan_mode.add_item(choice2)
		app_a.air_plan_mode.set_item_metadata(0, choice2)
		app_a.air_plan_mode.select(0)
		var seq_before_order2 := int(a.net_guest.client.seq)
		app_a._on_drop_hex(hx2)
		check("第二单被裁判接受", await _wait(net, [a, b],
			func(): return int(a.net_guest.client.seq) > seq_before_order2), true)
		await _wait_board(net, [a, b], app_a)
		check("裁判账本记下第二单",
			app_a.state.vp_ledger.get("airlift", {}).get("orders", {}).has(uid2), true)

	var seq_before_resolve := int(a.net_guest.client.seq)
	app_a.air_plan_resolve.pressed.emit()
	check("空运结算被裁判接受", await _wait(net, [a, b],
		func(): return int(a.net_guest.client.seq) > seq_before_resolve), true)
	await _wait_board(net, [a, b], app_a)
	await _wait_board(net, [a, b], app_b)
	var pending: Dictionary = app_a.state.airdrop_mod.controls().get("pending", {})
	var pending_b: Dictionary = app_b.state.airdrop_mod.controls().get("pending", {})
	# 轴心账本只留轴心自己的散射/地形损失；盟军防空待选只给盟军席。
	check("轴心不夹带盟军防空待选", pending.is_empty() or str(pending.get("side", "")) == "axis", true)
	if not pending_b.is_empty():
		await process_frame
		await process_frame
		check("盟军客机防空窗打开", app_b.air_aa_window.visible, true)
	else:
		check("盟军无本方待选不露防空窗", app_b.air_aa_window.visible, false)

	var seq_after := int(b.net_guest.client.seq)
	var guest_ledger_before := JSON.stringify(app_b.state.vp_ledger.get("airlift", {}))
	var host_pending_before := pending.duplicate(true)

	# 裁判崩溃后从同一存档恢复；大厅换新邀请，盟军客机自动回原席。
	probe_host.stop()
	probe_host = null
	check("客机发现断线", await _wait(net, [a, b],
		func(): return b.net_guest.status == "reconnecting" or b.net_guest.status == "error", 5000), true)
	var resumed: Dictionary = DirectMatchScript.resume_host(save_dir, probe_match_id, 0, "a")
	check("裁判从同一存档恢复", bool(resumed.get("ok", false)), true)
	if not bool(resumed.get("ok", false)):
		print("  resume error=", resumed.get("error", ""))
		print("\n%d passed, %d failed" % [passes, fails])
		quit(1)
		return
	probe_host = resumed.get("host")
	var invite_path2 := save_dir.path_join("invites_restart.json")
	_write_invites(invite_path2, probe_host, probe_match_id, int(resumed.get("port", 0)))
	var restarted: Dictionary = svc.attach_restarted(room_id, probe_match_id,
		{"a": probe_host.invite_text("a", "127.0.0.1"),
		 "b": probe_host.invite_text("b", "127.0.0.1")},
		int(resumed.get("port", 0)), 4242, invite_path2)
	check("大厅换上重启后邀请", bool(restarted.get("ok", false)), true)
	check("客机自动恢复就绪", await _wait(net, [a, b],
		func(): return b.net_guest.status == "ready", 8000), true)
	check("恢复后仍为客席", str(b.net_guest.invite.get("seat", "")), "b")
	check("恢复后仍为原序号", int(b.net_guest.client.seq), seq_after)
	check("恢复后盟军账本一致", JSON.stringify(app_b.state.vp_ledger.get("airlift", {})),
		guest_ledger_before)
	check("恢复后轴心待选不丢", app_a.state.airdrop_mod.controls().get("pending", {}),
		host_pending_before)
	check("恢复后无错误", str(b.net_guest.error), "")

	a._on_back_to_menu()
	b._on_back_to_menu()
	await process_frame
	if probe_host != null:
		probe_host.stop()
	net.stop()
	print("\n%d passed, %d failed" % [passes, fails])
	quit(0 if fails == 0 else 1)