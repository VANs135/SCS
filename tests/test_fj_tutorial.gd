extends SceneTree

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
	await _play_tutorial(9, "德军胜利", 4)
	await _play_tutorial(2713, "荷军胜利", 2)
	_check_printed_routes()
	_check_bridge_control()
	print("FJ TUTORIAL fails=", failures)
	quit(1 if failures else 0)


func _play_tutorial(seed: int, verdict: String, bridges: int) -> void:
	var home = load("res://home.tscn").instantiate()
	root.add_child(home)
	await process_frame
	home._enter_solo()
	home._select_work("fallschirmjaeger")
	home._launch_solo()
	await process_frame
	var app = home.get_node_or_null("Main")
	if check(verdict + " opens from the normal local menu", app != null, true):
		await _play_on_board(app, seed, verdict, bridges)
	if bridges == 4 and home.get_node_or_null("Main") == null:
		home._select_work("fallschirmjaeger")
		home._launch_solo()
		await process_frame
		_check_overstack_choice(home.get_node("Main"))
	home.queue_free()
	await process_frame
	await process_frame


func _play_on_board(app, seed: int, verdict: String, bridges: int) -> void:
	var state: GameState = app.state
	state.set_seed(seed)
	check(verdict + " uses the printed opening setup", [app.game_mode, state.turn, state.active_side, state.unit_state.size()],
		["SOLO", 1, "axis", 26])
	check("the opening HUD counts bridges", app.vp_label.text, "德控桥 0/4")
	if not _advance_to(app, 1, "axis", "preBarrage"):
		return
	app._air_open = true
	app._refresh()
	var strikes = state.profile.air_support
	strikes.airdrop_select("Ju-87b 1")
	app._refresh()
	app._on_hex_clicked("5.26")
	strikes.airdrop_select("Ju-87b 2")
	app._refresh()
	app._on_hex_clicked("14.19")
	check("two Stukas have orders for the first turn", strikes.controls()["planned"].size(), 2)
	app.air_plan_resolve.pressed.emit()
	_pass_aa(app, strikes)
	check("air barrage was resolved", strikes.end_phase_block(), "")
	if not _advance_to(app, 1, "axis", "airDrop"):
		return
	app._air_open = true
	app._refresh()
	app.air_plan_history.pressed.emit()
	app.air_plan_resolve.pressed.emit()
	_pass_aa(app, state.airdrop_mod)
	check("the opening drop placed 24 individual platoons", state.air_done.size(), 24)
	if not _advance_to(app, 1, "axis", "movement"):
		return
	await _move(app, "C286", "6.26")
	await _move(app, "C276", "13.19")
	check("a platoon halfway across a bridge has not scored", app.vp_label.text, "德控桥 0/4")
	if bridges == 2:
		if not _advance_to(app, 1, "axis", "combat"):
			return
		_resolve_railway_battle(app)
	if not _advance_to(app, 1, "allied", "movement"):
		return
	if bridges == 4:
		await _move(app, "C006", "4.26")
	await _move(app, "C010", "8.25")
	if not _advance_to(app, 2, "axis", "movement"):
		return
	# Railroad costs 1 MP per hex. Finish the crossing next turn.
	await _move(app, "C284", "6.25")
	await _move(app, "C286", "7.26")
	if bridges == 4:
		await _move(app, "C276", "14.19")
	if not _advance_to(app, 3, "axis", "airDrop"):
		return
	if bridges == 4:
		_drop_supply_head(app)
	if not _advance_to(app, 3, "axis", "movement"):
		return
	await _move(app, "C284", "7.25")
	check(verdict + " has the right bridge count on the board", app.vp_label.text,
		"德控桥 %d/4" % bridges)
	check("holding all the bridges early does not end the scenario", state.game_over, false)
	if not _advance_to(app, 3, "axis", "supply"):
		return
	if bridges == 4:
		check("the German supply phase counts the dropped supply head",
			state.unit_state["C286-2"]["oos"], false)
	if not _advance_to(app, 3, "allied", "movement"):
		return
	_place_bicycles(app)
	for i in 12:
		if state.game_over:
			break
		_end_phase(app)
	check(verdict + " is decided after the Dutch third turn",
		[state.game_over, state.turn, state.active_side], [true, 3, "allied"])
	check(verdict + " is displayed in the final dialog",
		app.dialog.visible and app.dialog_body.text.contains(verdict), true)
	if app.dialog.visible and state.game_over:
		var home: Node = app.get_parent()
		app.dialog_ok.pressed.emit()
		check("the final dialog returns to the menu", home.get_node_or_null("Main"), null)


func _advance_to(app, turn: int, side: String, phase: String) -> bool:
	var state: GameState = app.state
	for i in 60:
		if [state.turn, state.active_side, state.phase_key()] == [turn, side, phase]:
			return true
		if state.phase == GameState.Phase.PRE_BARRAGE and state.turn > 1:
			var planes: Array = state.profile.air_support.airdrop_rows()[0]["units"]
			check("%s turn %d has the fixed air allocation" % [state.active_side, state.turn],
				planes, ["Ju-87b 1", "Ju-87b 2"] if state.active_side == "axis" else [])
		var before := [state.turn, state.active_side, state.phase_key()]
		_end_phase(app)
		if state.game_over or before == [state.turn, state.active_side, state.phase_key()]:
			break
	return check("reaches %d %s %s" % [turn, side, phase],
		[state.turn, state.active_side, state.phase_key()], [turn, side, phase])


func _end_phase(app) -> void:
	app._on_action("end")
	if app.dialog.visible and not app.state.game_over:
		app.dialog_ok.pressed.emit()


func _pass_aa(app, planner) -> void:
	for i in 30:
		if planner.controls()["pending"].is_empty():
			return
		app.air_plan_pass.pressed.emit()
	check("all optional AA decisions were resolved", planner.controls()["pending"].is_empty(), true)


func _move(app, uid: String, target: String) -> void:
	var state: GameState = app.state
	if not check(uid + " may reach " + target, state.reachable(uid).has(target), true):
		return
	app._select_hex(state.unit_state[uid]["hex"], false, [uid])
	await app._walk_to(target, true)
	check(uid + " moved to " + target, state.unit_state[uid]["hex"], target)


func _place_bicycles(app) -> void:
	var state: GameState = app.state
	if not check("the Dutch reinforcement window opens in movement", app.reinf_window.visible, true):
		return
	var close_btn: Button = null
	for b in app.reinf_window.find_children("*", "Button", true, false):
		if str(b.text) == "×":
			close_btn = b
			break
	check("the reinforcement window has a close button", close_btn != null, true)
	if close_btn != null:
		close_btn.pressed.emit()
		check("X collapses the reinforcement window", app.reinf_window.visible, false)
		check("the collapsed reinforcement button appears", app.reinf_open_button.visible, true)
		check("the collapsed button says 增援单位", app.reinf_open_button.text, "增援单位")
		check("the collapsed button shares the airdrop slot",
			app.reinf_open_button.get_global_rect() == app.air_open_button.get_global_rect(), true)
		app.reinf_open_button.pressed.emit()
		check("the 增援单位 button reopens the same window", app.reinf_window.visible, true)
		check("the collapsed button hides after reopening", app.reinf_open_button.visible, false)
	check("the three bicycle companies enter through Area A",
		[state.reinforcement_choices[0]["count"], state.reinforcement_choices[0]["areas"]], [3, ["A"]])
	var used: Array = []
	for uid in ["C068", "C077", "C084"]:
		app._reinf_toggle_unit(0, uid)
		var allowed := state.reinforcement_place_hexes(0, [uid])
		var choices := allowed.filter(func(hx): return hx not in used)
		if choices.is_empty():
			choices = allowed
		if check(uid + " has an Area A entry", not choices.is_empty(), true):
			var hex = choices[0]
			app._on_hex_clicked(hex)
			check(uid + " was placed through the reinforcement UI", state.unit_state.get(uid, {}).get("hex"), hex)
			used.append(hex)


func _resolve_railway_battle(app) -> void:
	var state: GameState = app.state
	check("ordinary attack across the unbridged major river is legal at reduced strength",
		state.attackers_for("5.26", "axis").has("C286") and
		is_equal_approx(state.attack_strength("C286", "5.26"), state.effective_attack("C286") / 16.0), true)
	for uid in ["C286-2", "C284"]:
		app._on_hex_clicked(state.unit_state[uid]["hex"])
	app._on_hex_clicked("5.26")
	if not check("the railway battle opens attacker assignment", app._cstage, "assign"):
		return
	app.choice_ok.pressed.emit()
	if not check("confirming assignment shows the battle preview", app._cstage, "attack"):
		return
	check("preview card is shown before the dice roll", app.preview_card.visible, true)
	check("result card waits for the dice roll", app.result_card.visible, false)
	app.choice_ok.pressed.emit()
	if not check("the result card shows the railway battle", app.result_card.visible, true):
		return
	check("the seeded attack uses the printed CRT", app._pending_choice.get("result"), "D1")
	app._hide_result_card()
	if app._cstage == "loss":
		app._assign_loss("C006")
		app.choice_ok.pressed.emit()
	if app._cstage == "advance":
		app.choice_ok.pressed.emit()
	check("the defender is removed after the owner's loss decision", state.is_alive("C006"), false)
	check("the battle choices are finished", app.choice_card.visible, false)


func _drop_supply_head(app) -> void:
	var state: GameState = app.state
	var air = state.airdrop_mod
	var uid := "para-supply-1"
	var hex := "5.27"
	app._air_open = true
	air.airdrop_select(uid)
	app._refresh()
	var available: int = air.airdrop_available_points("airDrop")
	app._on_hex_clicked(hex)
	check("a full paradrop supply head reserves five Ju-52 points",
		air.airdrop_available_points("airDrop"), available - 5)
	app.air_plan_resolve.pressed.emit()
	_pass_aa(app, air)
	check("the supply head lands in its selected hex",
		air.active_heads().get(uid, {}).get("hex"), hex)


func _check_overstack_choice(app) -> void:
	var state: GameState = app.state
	if not _advance_to(app, 1, "axis", "movement"):
		return
	var platoons := ["C272", "C273", "C274", "C275", "C276"]
	for uid in platoons:
		state._place_unit(uid, "9.20", false)
	state.invalidate_zoc()
	app._on_action("end")
	if not check("oversized stacks stop the normal end-phase action",
			[app._cstage, state.phase_key(), state.stack_count("9.20", "axis")],
			["overstack", "movement", 5]):
		return
	app._pick_overstack("C274")
	app.choice_ok.pressed.emit()
	check("only the owner's selected platoon is removed", state.hex_units("9.20").size(), 4)
	check("the owner's choice removes the selected platoon", state.is_alive("C274"), false)
	check("the phase advances after the overstack choice", state.phase_key(), "barrage")


func _check_printed_routes() -> void:
	var state := GameState.new()
	check("5.1 loads for route checks", state.load_work("fallschirmjaeger", "5.1", 9), true)
	state.unit_state.clear()
	state.turn = 3
	state.active_side = "allied"
	state.phase = GameState.Phase.MOVEMENT
	# Private fixtures. The editor can add, remove or relabel any printed crossing.
	state.hexes = state.hexes.duplicate()
	for hx in ["9.20", "9.21", "9.25", "9.26", "9.27"]:
		state.hexes[hx] = {"terrains": ["Open"], "hexsides": {}}
	state.hexes["9.20"]["hexsides"]["N"] = "bridge+major_river"
	state.hexes["9.21"]["hexsides"]["S"] = "bridge+major_river"
	state.profile._bind_ferries(state, [
		{"hex_a": "9.20", "hex_b": "9.25", "kind": "river", "mp": 3, "ferry_id": "x"},
		{"hex_a": "9.20", "hex_b": "9.26", "kind": "river", "mp": 2, "ferry_id": "x"},
		{"hex_a": "9.20", "hex_b": "9.27", "kind": "other", "mp": 1},
		{"hex_a": "9.20", "hex_b": "9.21", "kind": "river", "mp": 2},
	])
	state._place_unit("C068", "9.20", false)
	state.begin_phase()
	check("editor rows normalize without altering crossing cost", state.profile._editor_hex("9.3"), "9.03")
	check("TEC ** adds river ferry cost to destination terrain",
		[state.step_cost("C068", "9.20", "9.26"), state.step_cost("C068", "9.20", "9.25")], [3.0, 4.0])
	check("other ferries add one point to the destination terrain",
		state.step_cost("C068", "9.20", "9.27"), 2.0)
	check("a bridge beside a ferry carries movement and supply at the ordinary cost",
		[state.step_cost("C068", "9.20", "9.21"),
		state.profile._supply_trace(state, "allied", ["9.20"], 1).get("9.21")], [1.0, 1.0])
	check("ferry links only its endpoints", state.move_path("C068", "9.25"), ["9.20", "9.25"])
	check("the return ferry crossing is available", state.step_cost("C068", "9.25", "9.20"), 4.0)
	state._place_unit("C284", "9.25", false)
	state.invalidate_zoc()
	check("an occupied far bank blocks the ferry", state.step_cost("C068", "9.20", "9.25"), GameState.INF)
	state.unit_state.erase("C284")
	state.turn = 1
	state.unit_defs["C068"]["movement"] = 4
	state.begin_phase()
	check("2 MP cannot use a 3 MP ferry as a free first move", state.reachable("C068").has("9.25"), false)
	state.profile._bind_ferries(state, [])
	check("an empty export clears both directions", state.profile._ferries.is_empty(), true)


func _check_bridge_control() -> void:
	var state := GameState.new()
	check("5.1 loads for bridge control checks", state.load_work("fallschirmjaeger", "5.1", 9), true)
	state.unit_state.clear()
	state.active_side = "axis"
	state.turn = 3
	state.phase = GameState.Phase.MOVEMENT
	state._place_unit("C284", "5.26", false)
	state._place_unit("C284-2", "7.25", false)
	state.begin_phase()
	check("one platoon can reach the railway span", state.move_unit("C284", "6.25"), true)
	check("a second platoon can enter the span from the opposite bank",
		state.move_unit("C284-2", "6.25"), true)
	check("returning to its original bank does not claim the bridge",
		state.move_unit("C284-2", "7.25"), true)
	check("two platoons on separate spans do not earn a bridge", state.compute_vp()["bridges"], 0)
	check("the first platoon can reach the opposite bank", state.move_unit("C284", "7.25"), true)
	check("the same platoon completing the crossing earns a bridge", state.compute_vp()["bridges"], 1)
	check("undo restores the earlier bridge count", state.undo() and state.compute_vp()["bridges"] == 0, true)

	state._place_unit("C276", "13.19", false)
	state.begin_phase()
	check("one crossing controls both printed Dordrecht bridges", state.move_unit("C276", "14.19")
		and state.compute_vp()["bridges"] == 2, true)
	state._place_unit("C001", "13.19", false)
	check("opposing units occupying both banks suspend the Dordrecht score", state.compute_vp()["bridges"], 0)
	state.active_side = "allied"
	state._place_unit("C276", "15.20", false)
	state.begin_phase()
	check("recent control counts again after one bank is empty", state.compute_vp()["bridges"], 2)
	check("a Dutch crossing takes back both bridges", state.move_unit("C001", "14.19")
		and state.compute_vp()["bridges"] == 0, true)
