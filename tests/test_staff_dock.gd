extends SceneTree

const Desk = preload("res://scripts/ai/ai_command_desk.gd")
const Orders = preload("res://scripts/ai/ai_staff_orders.gd")
const Site = preload("res://scripts/ai/web_staff.gd")
const PARA := "INS-0448"
const START := "E_Top.43.20"
const GOAL := "E_Top.42.21"
var fails := 0
var app
var dock
var s: GameState
var left := false


class Offline extends Site:
	var calls := 0
	var body := {}

	func send(_http: HTTPRequest, entered: String, intent: String, events: Array) -> String:
		if entered != "":
			return "Unexpected credential"
		calls += 1
		body = site_payload(events, intent)
		return ""


class Actor extends Control:
	var speaking := false

	func set_speaking(value: bool) -> void:
		speaking = value


func _init() -> void:
	call_deferred("_run")


func check(label: String, ok: bool) -> void:
	print("PASS  " if ok else "FAIL  ", label)
	if not ok:
		fails += 1


func _work(wid: String, scenario: String, side: String) -> void:
	var state := GameState.new()
	if not state.load_work(wid, scenario, 1944):
		check(wid + " loads", false)
		return
	state.setup_auto_all()
	state.setup_active = false
	state.active_side = side
	state.phase = GameState.Phase.MOVEMENT
	state.reinforcement_hold_pending = false
	state.invalidate_zoc()
	var desk := Desk.new()
	var before := state.unit_state.duplicate(true)
	var rng := state.rng.state
	var offered := desk.draft(state, "", "请拟案")
	check(wid + " briefing and campaign suggestions", "司令" in desk.report(state, "") and not offered.plans.is_empty() and offered.plans.size() <= 3)
	for option in offered.plans:
		check(wid + " suggested paths are legal", option.moves.all(func(m):return state.unit_side(m.uid) == side and state.path_steps_passable(m.uid, m.path)))
	if wid == "it-never-snows":
		var gren := desk.draft(state, "", "掷弹兵北撤")
		check("honor named Guards formation", not gren.plans.is_empty() and gren.plans[0].moves.all(func(m):return "Gren" in state.unit_name(m.uid)))
	var plan := {}
	for uid in state.unit_state:
		if not Orders._ready_unit(state, uid):
			continue
		for h in state.walk_field(uid).get("dist", {}):
			if h == state.unit_state[uid].hex or state.is_exit_hex(h) or state.is_enclosed_hex(h) or state.stack_room_at(h, side) <= 0:
				continue
			var result := desk.draft(state, uid, "选中部队前往" + Desk.location(h))
			if not result.plans.is_empty():
				plan = result.plans[0]
				check(wid + " own named unit and exact destination", plan.moves.size() == 1 and plan.moves[0].uid == uid and plan.moves[0].to == h)
				break
		if not plan.is_empty():
			break
	check(wid + " read only until approved", not plan.is_empty() and state.unit_state == before and state.rng.state == rng)
	if not plan.is_empty():
		var m: Dictionary = plan.moves[0]
		var fact := Desk.fact(plan)
		check(wid + " minimal march fact", fact.kind == "march" and fact.size() == 6 and fact.destination == Desk.location(m.to))
		state.active_side = "wrong"
		check(wid + " side changed", Orders.execute(state, plan).done == 0)
		state.active_side = side
		check(wid + " approve once", Orders.execute(state, plan).done == 1 and state.unit_state[m.uid].hex == m.to and Orders.execute(state, plan).done == 0)
	state.airdrop_mod = null
	state.bridges_mod = null
	if wid == "autumn-for-barbarossa":
		state.profile._state = null


func _find_button(node: Node, caption: String) -> Button:
	for child in node.find_children("*", "Button", true, false):
		if child is Button and child.text == caption:
			return child as Button
	return null


func _click(control: Control) -> void:
	var pos := control.get_global_rect().get_center()
	var motion := InputEventMouseMotion.new()
	motion.position = pos
	root.push_input(motion, true)
	for down in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.position = pos
		ev.global_position = pos
		ev.pressed = down
		root.push_input(ev, true)


func _key(code: Key) -> void:
	for down in [true, false]:
		var ev := InputEventKey.new()
		ev.keycode = code
		ev.pressed = down
		root.push_input(ev, true)


func _reply(choice: int, brief: String) -> void:
	var bytes := JSON.stringify({"choice":choice, "brief":brief}).to_utf8_buffer()
	dock._http.request_completed.emit(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(), bytes)


func _settle() -> void:
	for i in 5:
		await process_frame


func _ui() -> void:
	var service := Offline.new()
	app = load("res://main.tscn").instantiate()
	app.work_id = "it-never-snows"
	app.scenario_id = "5.12"
	app.game_mode = "SOLO"
	app.player_side = "allied"
	app.game_seed = 1944
	app._staff_client = service
	app.exit_to_menu.connect(func(): left = true)
	root.add_child(app)
	await _settle()
	dock = app.staff_dock
	s = app.state
	s.setup_auto_all()
	s.setup_active = false
	s.unit_state.clear()
	s.active_side = "allied"
	s.turn = 6
	s.phase = GameState.Phase.MOVEMENT
	for h in s.profile.vp_map_hexes(s):
		s.set_control(h, "allied")
	s._place_unit("INS-0106", "E_Top.45.21", false)
	s._place_unit(PARA, START, false)
	s._place_unit("INS-0495", "E_Top.53.22", false)
	s._place_unit("INS-0507", "E_Top.60.27", false)
	s.invalidate_zoc()
	s.begin_phase()
	app._select_hex("", false)
	app._refresh()
	await _settle()
	var before := s.unit_state.duplicate(true)
	check("available and clear of end button", dock.visible and not dock.card.visible and not dock.portrait.get_global_rect().intersects(app.end_button.get_global_rect()))
	check("static portrait is full body", dock.portrait.portrait_id == "uk_tanker_1944"
		and dock.portrait.size.x >= 90 and dock.portrait.size.y >= 140)
	check("INS 5.12 allied portrait", dock.portrait.portrait_id == "uk_tanker_1944")
	_click(dock.portrait)
	await _settle()
	check("avatar opens briefing, site has no key field", dock.card.visible and dock.input.visible and dock._key == null and service.calls == 0)
	if not dock.card.visible:
		return
	dock.input.grab_focus()
	_key(KEY_ENTER)
	await _settle()
	check("enter proposes alternatives, no movement or API", dock._plans.size() == 3 and before == s.unit_state and service.calls == 0)
	if dock._plans.size() != 3:
		return
	dock._locate()
	dock._locate()
	check("cycle through unit routes in one proposal", app.board.victory_route == dock._plans[0].moves[1].path)
	_click(dock._next)
	check("cycle resets previous route", dock._index == 1 and app.board.victory_route.is_empty())
	dock._locate()
	check("route preview", not app.board.victory_route.is_empty() and before == s.unit_state)
	_key(KEY_ESCAPE)
	check("escape removes preview and preserves game", not left and not dock.card.visible and app.board.victory_route.is_empty() and before == s.unit_state)
	var actor := Actor.new()
	dock.portrait.install_actor(actor)
	await _settle()
	_click(dock.portrait)
	check("actor slot forwards clicks and speech", actor.speaking and dock.card.visible and dock.portrait.size.y >= 150)
	dock._shortcut("请拟案")
	dock._preview()
	await _settle()
	check("confirm payload before sending", service.calls == 0 and dock._review.visible and not dock._actions.visible and dock.card.position.y > 0)
	_click(dock._send)
	dock._request()
	check("explicit single request, no internal IDs", service.calls == 1 and dock._busy and not "INS-" in str(service.body) and not "path" in str(service.body))
	if not dock._busy:
		return
	var e: Dictionary = service.body.events[1]
	var text := "建议从 %s 前往 %s，注意掩护。" % [e.at, e.destination]
	_reply(2, text)
	check("model selects local option only", dock.response.text == text and dock._index == 1 and s.unit_state == before)
	dock._preview()
	dock._request()
	_reply(2, "已下令从 %s 到 %s。" % [e.at,e.destination])
	check("fake execution cannot replace local advice", dock._index == 1 and not "已下令" in dock.response.text)
	dock._preview()
	dock._request()
	var old = dock._http
	dock._back()
	old.request_completed.emit(0, 200, PackedStringArray(), PackedByteArray())
	check("cancel makes late reply harmless", not dock._busy and dock._http == null and dock._index == 1 and s.unit_state == before)
	dock.input.text_changed.emit("取消")
	check("editing revokes the last approval button", dock._plans.is_empty() and not dock._actions.visible)
	dock._shortcut("优先北撤")
	dock._preview()
	dock._request()
	s.invalidate_zoc()
	_reply(1, "无效")
	check("revision invalidates pending reply and stops actor", not dock.card.visible and not actor.speaking and s.unit_state == before)
	dock.portrait.install_actor(null)
	app._select_hex(START, false, [PARA])
	dock.toggle()
	var outside := InputEventScreenTouch.new()
	outside.position = Vector2(220, 175)
	outside.pressed = true
	root.push_input(outside, true)
	outside.pressed = false
	root.push_input(outside, true)
	await _settle()
	check("outside touch keeps dialog open without a map order", dock.card.visible and s.unit_state == before)
	app._select_hex("", false)
	await _settle()
	check("map selection keeps dialog open and usable", dock.card.visible and dock._current())
	_click(dock.portrait)
	await _settle()
	check("portrait click closes dialog", not dock.card.visible)
	dock.toggle()
	await _settle()
	var close_button := _find_button(dock.card, "×")
	_click(close_button)
	await _settle()
	check("close button closes dialog", not dock.card.visible)
	app._select_hex(START, false, [PARA])
	dock.toggle()
	await _settle()
	for cmd in ["不要去E42.21", "前往 E99.99", "进军 E42.21 再到 E41.21", "攻击 E42.21", "sk-test 北撤", "选中部队北撤"]:
		dock._shortcut(cmd)
		check("reject " + cmd, dock._plans.is_empty() and s.unit_state == before)
	dock._shortcut("选中部队前往 E.42.21")
	await _settle()
	check("point order", dock._plans.size() == 1 and dock._plans[0].moves[0].uid == PARA)
	_click(dock._confirm)
	check("explicit approval moves named unit only", s.unit_state[PARA].hex == GOAL and s.unit_phase_done(PARA) and s.exit_log.is_empty() and s.phase == GameState.Phase.MOVEMENT)
	s.phase = GameState.Phase.COMBAT
	dock.toggle()
	check("combat briefing only", dock.card.visible and not dock._compose.visible and not dock._actions.visible)
	# 自动结算阶段不显示参谋；其余玩家行动阶段均可显示。
	for p in [GameState.Phase.SUPPLY, GameState.Phase.DG_REMOVAL, GameState.Phase.CLEANUP]:
		check("auto phase %d hides staff" % p, not app._staff_phase_available(p))
	for p in [GameState.Phase.REINFORCEMENT, GameState.Phase.PRE_BARRAGE, GameState.Phase.ROAD_MARCH,
			GameState.Phase.AIR_DROP, GameState.Phase.MOVEMENT, GameState.Phase.BARRAGE,
			GameState.Phase.COMBAT, GameState.Phase.EXPLOITATION, GameState.Phase.REORGANIZATION]:
		check("action phase %d shows staff" % p, app._staff_phase_available(p))
	s.phase = GameState.Phase.DG_REMOVAL
	await _settle()
	check("DG removal closes and hides staff", not dock.visible and not dock.card.visible)
	s.phase = GameState.Phase.MOVEMENT
	await _settle()
	dock.toggle()
	await _settle()
	s.phase = GameState.Phase.SUPPLY
	await _settle()
	check("supply closes and hides staff", not dock.visible and not dock.card.visible)
	s.phase = GameState.Phase.CLEANUP
	await _settle()
	check("cleanup keeps staff hidden", not dock.visible and not dock.card.visible)
	s.phase = GameState.Phase.MOVEMENT
	await _settle()
	check("movement restores staff", dock.visible and not dock.card.visible)
	# 增援/空投/炮兵等阶段侧窗打开时参谋仍在场；只有全屏或居中弹窗让位。
	app.reinf_window.visible = true
	app.air_window.visible = true
	app.repl_window.visible = true
	check("phase side panels keep staff", app._staff_dock_available())
	app.reinf_window.visible = false
	app.air_window.visible = false
	app.repl_window.visible = false
	app.game_mode = "PVE"
	app.player_side = "german"
	await _settle()
	check("hidden during opponent's command", not dock.visible and not dock.card.visible)
	check("PVE german 1944 portrait", dock.portrait.portrait_id == "german_infantry_1944")
	app.game_mode = "SOLO"
	s.active_side = "allied"
	await _settle()
	check("SOLO side switch restores allied portrait", dock.portrait.portrait_id == "uk_tanker_1944")


func _run() -> void:
	for spec in [["rostov-41","2.1","axis"], ["autumn-for-barbarossa","5.0","axis"], ["fallschirmjaeger","5.2","allied"], ["it-never-snows","5.12","allied"]]:
		_work(spec[0], spec[1], spec[2])
	await _ui()
	# 释放剧本双向引用及尚未挂入场景的旧空军列表。
	s.airdrop_mod = null
	s.bridges_mod = null
	for list in [app.air_pick_list, app.air_split_list]:
		if is_instance_valid(list) and list.get_parent() == null:
			list.free()
	app.queue_free()
	await process_frame
	print("Staff dock failures ", fails)
	quit(int(fails > 0))
