extends SceneTree
## 5-08 (2001) pp. 10–11. Exercise the local game without AI or scripted phase changes.

var failures := 0


func _init() -> void:
	call_deferred("_run")


func check(label: String, actual: Variant, expected: Variant) -> bool:
	if actual == expected:
		print("PASS ", label)
		return true
	failures += 1
	print("FAIL ", label, ": got ", actual, ", expected ", expected)
	return false


func _run() -> void:
	await _play(true, true, "德军胜利")
	await _play(false, true, "荷军胜利")
	await _play(false, false, "德军胜利")
	_check_rules()
	print("FJ DEN HAAG fails=", failures)
	quit(1 if failures else 0)


func _play(drop: bool, evacuate: bool, verdict: String) -> void:
	var home = load("res://home.tscn").instantiate()
	root.add_child(home)
	await process_frame
	home._enter_solo()
	await process_frame
	var grid: GridContainer = home.page_root.find_children("*", "GridContainer", true, false)[0]
	check("all works fit in two columns", [grid.columns, grid.get_child_count()], [2, home._works.size()])
	var card: Control = grid.get_child(home._works.find(home._work_by_id("fallschirmjaeger")))
	check("FJ card is inside the launcher", card.get_global_rect().end.x <= 896, true)
	_click(card)
	await process_frame
	var rows: VBoxContainer = home.page_root.find_children("*", "VBoxContainer", true, false)[0]
	_click(rows.get_child(1))
	await process_frame
	check("scenario row selects 5.2", home.selected_scenario, "5.2")
	home._launch_solo()
	await process_frame
	var app = home.get_node_or_null("Main")
	if check("5.2 launches", app != null, true):
		await _play_on_board(app, drop, evacuate, verdict)
	home.queue_free()
	await process_frame
	await process_frame


func _click(control: Control) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = true
	control.gui_input.emit(event)


func _play_on_board(app, drop: bool, evacuate: bool, verdict: String) -> void:
	var s: GameState = app.state
	s.set_seed(9)
	check("printed opening", [s.turn, s.unit_state.size(), app.vp_label.text], [1, 71, "德控机场 0/3"])
	check("HvH marine is separate from the coastal battery",
		[s.unit_class("C217"), s.unit_state["C217"]["hex"], s.unit_state["C059"]["hex"]],
		["infantry", "55.32", "56.32"])
	if drop:
		_check_board(app.board)
	var previous := ""
	for step in 220:
		if s.game_over:
			break
		var phase := str([s.turn, s.active_side, s.phase_key()])
		if phase == previous:
			check("phase advances from " + phase, false, true)
			return
		previous = phase
		if s.phase_key() == "preBarrage" and s.turn == 1:
			var support: Dictionary = s.vp_ledger["fjAirSupport"]
			check(s.active_side + " support halved, rounded up", support["budget"],
				ceili(support["reserve"].size() / 2.0))
		if drop and s.phase_key() == "airDrop" and s.turn == 1:
			_historical_drop(app)
		if s.active_side == "allied" and s.phase_key() == "movement":
			if evacuate and s.turn == 3:
				await _move(app, "C029", "59.17")
				app._select_hex("59.17", false, ["C029"])
				check("evacuation is available at the Fishing Harbor", app.evacuate_button.visible, true)
				app.evacuate_button.pressed.emit()
				check("Queen evacuated", s.unit_state["C029"].get("exited", false), true)
			if s.turn in [4, 5, 6, 9]:
				_arrivals(app, drop)
			if s.turn == 9:
				# Zone E is already full. Move the Dutch company before ending Movement.
				await _move(app, "C127", "56.31")
		app._on_action("end")
		if app.dialog.visible and not s.game_over:
			app.dialog_ok.pressed.emit()
		if step % 8 == 0:
			await process_frame
	check("ends after Dutch turn ten", [s.game_over, s.turn, s.active_side], [true, 10, "allied"])
	var result := s.compute_vp()
	check("victory by airfields or both captures",
		[result["result"], result["airfields"], result["captured"]],
		[verdict, 2 if drop else 0, 1 if evacuate else 2])
	check("ending explains both objectives", app.dialog.visible and app.dialog_body.text.contains(verdict)
		and app.dialog_body.text.contains("德控机场") and app.dialog_body.text.contains("女王"), true)


func _check_board(board: BoardView) -> void:
	check("original map coordinates", board._logical_size(), Vector2(6800, 4400))
	var saved := board.zoom
	for zoom in [1.0, 3.2, 6.0]:
		board.zoom = zoom
		var h: Dictionary = board.state.hexes["49.16"]
		var point := Vector2(h["cx"], h["cy"]) + Vector2(38, 0)
		check("click off center at zoom " + str(zoom), board.pick_hex(board.map_to_screen(point)), "49.16")
	board.zoom = saved


func _historical_drop(app) -> void:
	var s: GameState = app.state
	check("AA points text adds and caps at four",
		app._aa_points_line({"type": "aa", "options": ["9.20"], "rating": 2, "points": {"9.20": 3}}),
		"防空点数可相加，每格有效上限 4；超过 4 的部分无效。9.20 现有 3/4，选炮最多再加 2")
	var air = s.airdrop_mod
	check("opening reserve and Ju-52", [air.reserve.size(), air.heads.size(),
		air.airdrop_available_points("airDrop")], [51, 5, 36])
	var first: String = air.scenario["paradrop"][0]["unitId"]
	var cell: Control = app._air_cells[first]
	_click(cell)
	check("selection keeps roster nodes", [s.drop_selected, app._air_cells[first]], [first, cell])
	app.air_plan_history.pressed.emit()
	var totals := {}
	for order in air.controls()["planned"].values():
		totals[order["hex"]] = totals.get(order["hex"], 0) + 1
	check("historical platoons per hex", totals,
		{"48.16": 4, "49.14": 4, "50.16": 4, "50.15": 3, "57.04": 2, "58.21": 1})
	app.air_plan_review.button_pressed = true
	app.air_plan_review.pressed.emit()
	check("review lists all cancellable orders", app.air_list.get_child_count(), 18)
	app.air_plan_review.button_pressed = false
	app.air_plan_review.pressed.emit()
	app.air_plan_resolve.pressed.emit()
	for i in 40:
		var pending: Dictionary = air.controls()["pending"]
		if pending.is_empty():
			break
		if pending["type"] == "terrainLoss":
			app.air_list.get_child(0).pressed.emit()
		else:
			var options: Array = pending["options"]
			check("pending hex choices are not listed as buttons", app.air_list.get_child_count(), 0)
			check("every pending hex choice is highlighted on the board",
				options.all(func(hx): return app.board.highlights.has(hx)), true)
			var color_word := "红色" if pending["type"] == "aa" else "蓝色"
			if pending["type"] == "aa":
				check("air window yields to the defender's AA window",
					[app.air_window.visible, app.air_aa_window.visible], [false, true])
				check("AA window names the defending side and the action",
					app.air_aa_title.text.begins_with(s.side_name(str(pending.get("side", "")))) \
					and app.air_aa_title.text.contains("防空"), true)
				check("AA window points at red board hexes",
					app.board.highlights.has(options[0]), true)
				check("AA window has no point/hex explanation text",
					[app.air_aa_text.visible, app.air_aa_text.text], [false, ""])
				check("AA window does not leak the air sortie budget",
					app.air_aa_text.text.contains("可派") or app.air_aa_text.text.contains("已安排"), false)
				check("AA board choices are red", app.board.highlights[options[0]],
					Color(0.94, 0.16, 0.13, 0.55))
				check("AA window stays on the left",
					app.air_aa_window.position.x <= 12.0, true)
				check("AA takeover clears the attacker's last toast", app.toast.visible, false)
				check("attacker phase button is removed while the defender answers AA",
					app.end_button.visible, false)
				check("attacker undo is removed while the defender answers AA",
					app.undo_button.visible, false)
				check("attacker airlift chip is removed while the defender answers AA",
					app._lift_chip.visible, false)
				check("phase chip hands the top bar to the defender",
					app._phase_chip_text().begins_with(s.side_name(str(pending.get("side", "")))) \
					and app._phase_chip_text().contains("防空"), true)
			else:
				check("pending prompt points the player at the blue board hexes",
					app.air_pending_label.text.contains("点盘面%s高亮格" % color_word), true)
			check("no hex-number button remains in any FJ window",
				app.find_children("*", "Button", true, false).filter(
					func(b): return _is_hex_label(str(b.text))), [])
			if pending["type"] == "aa":
				app.air_aa_pass.pressed.emit()
			else:
				app.air_plan_pass.pressed.emit()
	check("all historical drops resolved", [s.air_done.size(), app.vp_label.text], [18, "德控机场 2/3"])
	check("map shows the three actual owners", app.board.objective_sides,
		{"49.16": "allied", "57.04": "axis", "58.21": "axis"})


func _move(app, uid: String, target: String) -> void:
	var s: GameState = app.state
	if check(uid + " can reach " + target, s.reachable(uid).has(target), true):
		app._select_hex(s.unit_state[uid]["hex"], false, [uid])
		await app._walk_to(target, true)
		check(uid + " arrived", s.unit_state[uid]["hex"], target)


func _arrivals(app, accept: bool) -> void:
	var s: GameState = app.state
	var expected := {4: [[12, 2]], 5: [[1, 0], [2, 0], [10, 2]], 6: [[1, 0], [18, 3], [5, 1]], 9: [[1, 0]]}
	check("turn %d groups" % s.turn,
		s.reinforcement_choices.map(func(g): return [g["count"], g["vpCost"]]), expected[s.turn])
	if s.turn == 5:
		var zones: Array = app._reinf_pages().map(func(page): return page["key"])
		check("sea entry has its own tab", zones, ["C", "北海舰艇", "D"])
	for i in 4:
		if s.reinforcement_choices.is_empty():
			break
		var group: Dictionary = s.reinforcement_choices[0]
		var entries := s.reinforcement_entry_hexes(group["index"])
		check("all arrivals on playable map", entries.all(s.profile.in_play_area), true)
		if group["areas"].is_empty():
			check("sea entry excludes inland river", entries.has("61.07") and not entries.has("38.29"), true)
		var action := "decline" if group["optional"] and not accept else "enter"
		app._reinf_decide(group["index"], action)
	match s.turn:
		4: check("fourth regiment follows choice", s.unit_state.has("C105"), accept)
		5: check("both ships arrive", s.is_alive("C033") and s.is_alive("C222"), true)
		6: check("motorcycle arrives for free", s.is_alive("C188") and not s.is_armor("C188"), true)
		9: check("British marine arrives at E", s.unit_state["C358"]["hex"], "56.32")


func _check_rules() -> void:
	var s := GameState.new()
	s.load_work("fallschirmjaeger", "5.2", 9)
	var air = s.airdrop_mod
	for i in 24:
		if s.active_side == "allied" and s.phase_key() == "movement":
			break
		s.end_phase()
	check("3.3b a ship can reach the far side of the printed charts", s.move_unit("C034", "61.07"), true)
	check("3.3b sea and river connection works both ways", s.reachable("C034").has("55.32"), true)
	# FJ-1.1b：红色（封锁）格边之所以画出来就是因为那一边有大江/海，所以红边在数据层
	# 一律带海/大江属性、对舰艇算水网；运河与普通河仍然不算（§3.3a）。
	check("3.3a a red bank side is water for ships, a canal-only hex is not",
		[s.profile._ship_water(s, "31.21"), s.profile._ship_water(s, "62.01")], [true, false])
	check("3.3a the Maas bank chain through Rotterdam is navigable",
		[s.profile._ship_water(s, "31.19"), s.profile._ship_water(s, "31.20"),
			s.profile._ship_water(s, "32.22")], [true, true, true])
	check("3.3a a bridge does not block the ship, the water under it still counts",
		[s.profile._ship_water(s, "6.25"), s.profile._ship_water(s, "6.26"),
			s.profile._ship_water(s, "31.19")], [true, true, true])
	check("3.3a a canal hexside is not a ship route",
		[s.profile._ship_side(s, "33.22", "S"), s.profile._ship_side(s, "33.22", "SE")], [false, false])
	check("3.3a a red major-river bank hexside is a ship route",
		s.profile._ship_side(s, "33.22", "NW"), true)
	check("3.3a a ship can leave a printed canal-side mooring toward the major river",
		s.profile.move_step_allowed(s, "C028", "33.22", "32.22"), true)
	check("3.3a a ship follows the navigable shared hexside",
		s.profile.move_step_allowed(s, "C034", "55.32", "55.33"), true)
	check("3.3a a ship cannot cross a land hexside between two river-bank hexes",
		s.profile.move_step_allowed(s, "C034", "55.32", "56.32"), false)
	check("3.3a the river mouth opens into full water",
		s.profile.move_step_allowed(s, "C034", "55.32", "54.32"), true)
	s.turn = 3
	check("Germany has no substitute edge supply", s.supply_map("axis").is_empty(), true)
	s._place_unit("C358", "56.32", false)
	check("British trace to Hoek van Holland", s.profile.unit_in_supply(s, "C358"), true)
	s.set_control("55.32", "axis")
	check("loss of British source invalidates cached trace",
		[s.profile.unit_in_supply(s, "C358"), s.profile.unit_in_supply(s, "C127")], [false, true])
	check("British radius", s.profile.move_step_allowed(s, "C358", "56.32", "59.17"), false)
	s.set_control("49.16", "axis")
	check("AA coverage denies Ypenburg", air.field_controlled("49.16"), false)
	check("AA coverage also denies the objective on the map", s.compute_vp()["objectiveSides"]["49.16"], "")
	for uid in s.profile.fire_support.aa_units("allied"):
		s.unit_state[uid]["eliminated"] = true
	check("Ypenburg clear", air.field_controlled("49.16"), true)
	air._unlock_conditional()
	check("72nd waits for original troops", air.airdrop_roster().has("C249"), false)
	for uid in air.reserve:
		s._place_unit(uid, "49.16", false)
	air._unlock_conditional()
	check("72nd released after all original troops arrive", air.airdrop_roster().has("C249"), true)


func _is_hex_label(text: String) -> bool:
	var s := text.strip_edges()
	var dot := s.find(".")
	return dot > 0 and s.substr(0, dot).is_valid_int() and s.substr(dot + 1).is_valid_int()
