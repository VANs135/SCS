extends SceneTree

## 联机盘面移动 UI 回归：
## - 客机点可达格必须把 move 交给裁判（而不是只改本地镜像）；
## - 裁判确认后客机回选落点，单机的新置灰/混堆自动选可动规则同样生效；
## - 再点自己或双击落点结束移动要提交 finish_move，双方 MP 状态一致。

const DirectMatchScript = preload("res://scripts/net/direct_match.gd")
const SessionScript = preload("res://scripts/net/match_session.gd")
const ViewMirror = preload("res://scripts/net/view_mirror.gd")

var fails := 0
var pass_n := 0


class FakeClient:
	extends RefCounted
	var seq := 1
	var last_error := ""
	var seat := "a"
	var side := "soviet"
	var view: Dictionary = {}
	var decision: Dictionary = {}

	func poll() -> void:
		pass


class FakeGuest:
	extends RefCounted
	var status := "ready"
	var seat := "a"
	var client = FakeClient.new()

	func poll() -> void:
		pass

	func submit(_kind: String, _payload: Dictionary) -> Dictionary:
		return {"ok": true}

	func answer(_kind: String, _choice: Dictionary) -> Dictionary:
		return {"ok": true}


func check(label: String, got, want) -> void:
	if got == want:
		pass_n += 1
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _find_movable(app) -> Dictionary:
	for raw in app.state.unit_state.keys():
		var uid := str(raw)
		if app.state.unit_side(uid) != app.state.active_side or not app.state.is_alive(uid):
			continue
		var origin := str(app.state.unit_state[uid].get("hex", ""))
		if origin == "" or app.state.movement_block_reason(uid) != "":
			continue
		var reach: Dictionary = app.state.reachable(uid)
		for hx in reach.keys():
			if str(hx) != origin:
				return {"uid": uid, "origin": origin, "target": str(hx)}
	return {}


func _run() -> void:
	await _test_live_click_move()
	await _test_host_click_move()
	await _test_mixed_stack_auto_select()
	print("\nNET MOVE UI  %s  (%d passed, %d fails)" % [
		"PASS" if fails == 0 else "FAIL", pass_n, fails])
	quit(0 if fails == 0 else 1)


func _test_host_click_move() -> void:
	var made: Dictionary = DirectMatchScript.create_host("rostov-41", "2.2", 23,
		{"a": "axis", "b": "soviet"}, 0, "b", "user://net_tests", "")
	check("房主侧直连裁判启动", bool(made.get("ok", false)), true)
	if not bool(made.get("ok", false)):
		return
	var host = made.get("host")
	var gres: Dictionary = DirectMatchScript.join_text(host.invite_text("a", "127.0.0.1"))
	check("房主侧客机拿到邀请", bool(gres.get("ok", false)), true)
	if not bool(gres.get("ok", false)):
		host.stop()
		return
	var guest = gres.get("guest")
	var host_app = load("res://main.tscn").instantiate()
	host_app.net_host = host
	host_app.game_mode = "NET"
	host_app.work_id = "rostov-41"
	host_app.scenario_id = "2.2"
	root.add_child(host_app)
	await process_frame
	await process_frame
	var guest_app = load("res://main.tscn").instantiate()
	guest_app.net_guest = guest
	guest_app.game_mode = "NET"
	guest_app.work_id = "rostov-41"
	guest_app.scenario_id = "2.2"
	root.add_child(guest_app)
	for i in 120:
		await process_frame
		if guest.status == "ready" and guest_app.state != null:
			break
	check("房主侧客机入席", guest.status, "ready")
	var pick := _find_movable(host_app)
	check("房主找到可移动苏军", str(pick.get("uid", "")) != "", true)
	if str(pick.get("uid", "")) == "":
		_cleanup(host, guest_app, host_app)
		return
	var mover := str(pick["uid"])
	var origin := str(pick["origin"])
	var target := str(pick["target"])
	host_app._select_hex(origin, false)
	var seq_before := int(host.session.seq)
	host_app._on_hex_clicked(target)
	check("房主点格移动提交裁判", int(host.session.seq), seq_before + 1)
	check("房主侧裁判单位到目标格",
		str((host.session.state.unit_state.get(mover, {}) as Dictionary).get("hex", "")), target)
	check("房主落点回选", host_app.selected_hex, target)
	for i in 90:
		await process_frame
		var gs: Dictionary = guest_app.state.unit_state.get(mover, {})
		if str(gs.get("hex", "")) == target:
			break
	check("房主移动同步到客机镜像",
		str((guest_app.state.unit_state.get(mover, {}) as Dictionary).get("hex", "")), target)
	_cleanup(host, guest_app, host_app)


func _test_live_click_move() -> void:
	var made: Dictionary = DirectMatchScript.create_host("rostov-41", "2.2", 23,
		{"a": "soviet", "b": "axis"}, 0, "b", "user://net_tests", "")
	check("直连裁判启动", bool(made.get("ok", false)), true)
	if not bool(made.get("ok", false)):
		return
	var host = made.get("host")
	var gres: Dictionary = DirectMatchScript.join_text(host.invite_text("a", "127.0.0.1"))
	check("客机拿到邀请", bool(gres.get("ok", false)), true)
	if not bool(gres.get("ok", false)):
		host.stop()
		return
	var guest = gres.get("guest")

	var host_app = load("res://main.tscn").instantiate()
	host_app.net_host = host
	host_app.game_mode = "NET"
	host_app.work_id = "rostov-41"
	host_app.scenario_id = "2.2"
	root.add_child(host_app)
	await process_frame
	await process_frame

	var guest_app = load("res://main.tscn").instantiate()
	guest_app.net_guest = guest
	guest_app.game_mode = "NET"
	guest_app.work_id = "rostov-41"
	guest_app.scenario_id = "2.2"
	root.add_child(guest_app)
	for i in 120:
		await process_frame
		if guest.status == "ready" and guest_app.state != null:
			break
	check("客机入席", guest.status, "ready")

	var pick := _find_movable(guest_app)
	check("找到可移动苏军", str(pick.get("uid", "")) != "", true)
	if str(pick.get("uid", "")) == "":
		_cleanup(host, guest_app, host_app)
		return
	var mover := str(pick["uid"])
	var origin := str(pick["origin"])
	var target := str(pick["target"])

	guest_app._select_hex(origin, false)
	check("客机选中可动单位", guest_app.selected_units.has(mover), true)
	var seq_before := int(host.session.seq)
	guest_app._on_hex_clicked(target)
	for i in 90:
		await process_frame
		var hs: Dictionary = host.session.state.unit_state.get(mover, {})
		var gs: Dictionary = guest_app.state.unit_state.get(mover, {})
		if str(hs.get("hex", "")) == target and str(gs.get("hex", "")) == target:
			break
	var hs2: Dictionary = host.session.state.unit_state.get(mover, {})
	var gs2: Dictionary = guest_app.state.unit_state.get(mover, {})
	check("客机点格移动提交裁判", int(host.session.seq), seq_before + 1)
	check("裁判单位到目标格", str(hs2.get("hex", "")), target)
	check("客机镜像单位到目标格", str(gs2.get("hex", "")), target)
	check("客机落点回选", guest_app.selected_hex, target)
	check("客机选中移动到位的单位", guest_app.selected_units.has(mover), true)

	# 再点自己 = 结束移动（SCS 3.0），必须提交 finish_move，不能只改本地 MP。
	var seq_before_stop := int(host.session.seq)
	guest_app._on_hex_clicked(target)
	for i in 90:
		await process_frame
		if int(host.session.seq) >= seq_before_stop + 1 and guest_app.selected_hex == "":
			break
	var hs3: Dictionary = host.session.state.unit_state.get(mover, {})
	var gs3: Dictionary = guest_app.state.unit_state.get(mover, {})
	check("客机点自己结束移动提交裁判", int(host.session.seq), seq_before_stop + 1)
	check("裁判侧移动力记满", float(hs3.get("mp_spent", 0.0)),
		host.session.state.effective_ma(mover))
	check("客机侧移动力记满", float(gs3.get("mp_spent", 0.0)),
		guest_app.state.effective_ma(mover))
	check("结束移动后收起选择", guest_app.selected_hex, "")

	# 双击落点 = 走到并收队：move 后应自动补 finish_move。
	var pick2 := _find_movable(guest_app)
	check("找到第二支可移动苏军", str(pick2.get("uid", "")) != "", true)
	if str(pick2.get("uid", "")) != "":
		var mover2 := str(pick2["uid"])
		var origin2 := str(pick2["origin"])
		var target2 := str(pick2["target"])
		guest_app._select_hex(origin2, false)
		var seq2 := int(host.session.seq)
		guest_app._walk_to(target2, true, false)
		for i in 120:
			await process_frame
			if int(host.session.seq) >= seq2 + 2 and guest_app.selected_hex == "":
				break
		var hs4: Dictionary = host.session.state.unit_state.get(mover2, {})
		check("双击移动提交 move", str(hs4.get("hex", "")), target2)
		check("双击移动后自动提交 finish_move", int(host.session.seq), seq2 + 2)
		check("双击移动后裁判侧移动力记满", float(hs4.get("mp_spent", 0.0)),
			host.session.state.effective_ma(mover2))
		check("双击收队后无选择", guest_app.selected_hex, "")
	_cleanup(host, guest_app, host_app)


func _cleanup(host, guest_app, host_app) -> void:
	root.remove_child(guest_app)
	guest_app.queue_free()
	root.remove_child(host_app)
	host_app.queue_free()
	host.stop()


func _test_mixed_stack_auto_select() -> void:
	var st := GameState.new()
	check("ROS 2.2 镜像载入", st.load_work("rostov-41", "2.2", 2202), true)
	var seats: Array = st.profile.side_ids()
	var s = SessionScript.new()
	var started: Dictionary = s.setup_new(st, {"a": str(seats[0]), "b": str(seats[1])},
		null, "rostov-41", "2.2")
	check("ROS 2.2 联机开局", bool(started.get("ok", false)), true)
	if not bool(started.get("ok", false)):
		return
	var active_side := str(s.state.active_side)
	var uid_a := ""
	var uid_b := ""
	for raw in s.state.unit_state.keys():
		var uid := str(raw)
		if s.state.unit_side(uid) == active_side and s.state.is_alive(uid):
			if uid_a == "":
				uid_a = uid
			else:
				uid_b = uid
				break
	check("找到两枚行动方单位", uid_a != "" and uid_b != "", true)
	if uid_a == "" or uid_b == "":
		return
	var hx := str(s.state.unit_state[uid_a].get("hex", ""))
	check("有可用的堆叠格", hx != "", true)
	if hx == "":
		return
	# 把第二枚放到同格，第一枚记满 MP；客机镜像后普通点堆应只自动选可动的第二枚。
	s.state.unit_state[uid_b]["hex"] = hx
	s.state.unit_state[uid_b]["mp_spent"] = 0.0
	s.state.unit_state[uid_b]["no_move_turn"] = -1
	s.state.unit_state[uid_a]["mp_spent"] = s.state.effective_ma(uid_a)
	s.state.unit_state[uid_a]["no_move_turn"] = -1

	var guest = GameState.new()
	check("ROS 2.2 客机载入", guest.load_work("rostov-41", "2.2", 2202), true)
	ViewMirror.apply(guest, s.view_for("a"))
	check("镜像保留同格两枚", guest.hex_units(hx).size() >= 2, true)
	check("镜像保留记满的 MP", float(guest.unit_state[uid_a].get("mp_spent", 0.0)),
		guest.effective_ma(uid_a))
	check("镜像保留 noMoveTurn", int(guest.unit_state[uid_a].get("no_move_turn", -1)), -1)

	var app = load("res://main.tscn").instantiate()
	var fake = FakeGuest.new()
	fake.client.seat = "a"
	fake.client.side = active_side
	fake.client.view = s.view_for("a")
	app.work_id = "rostov-41"
	app.scenario_id = "2.2"
	app.game_mode = "NET"
	app.net_guest = fake
	root.add_child(app)
	await process_frame
	await process_frame
	await process_frame
	check("联机客机载入镜像", app.state != null, true)
	if app.state != null:
		app._select_hex(hx, false)
		check("混堆仍列出已动单位", app.stack_all.has(uid_a), true)
		check("混堆不自动选已动单位", app.selected_units.has(uid_a), false)
		check("混堆自动选可动单位", app.selected_units.has(uid_b), true)
		check("盘面置灰已动单位", app.board.done_units.has(uid_a), true)
		check("盘面不置灰可动单位", app.board.done_units.has(uid_b), false)
		# 全部动完的堆：列出全堆但一个都不自动选，面板同步为 0。
		app.state.unit_state[uid_b]["mp_spent"] = app.state.effective_ma(uid_b)
		app._select_hex(hx, false)
		check("全动完的堆不自动选", app.selected_units.is_empty(), true)
		check("全动完面板无勾选行", app.panel.active_units.is_empty(), true)
	app.queue_free()
	await process_frame