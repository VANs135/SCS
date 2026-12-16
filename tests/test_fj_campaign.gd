extends SceneTree
## 5-08 (2001) pp. 9, 11–13. Both routes start from the launcher and use the phase UI.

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
	_scoring()
	_special_units()
	await _play(true)
	await _play(false)
	print("FJ CAMPAIGN fails=", failures)
	quit(1 if failures else 0)


func _play(historical: bool) -> void:
	var home = load("res://home.tscn").instantiate()
	root.add_child(home)
	await process_frame
	home._enter_solo()
	home._select_work("fallschirmjaeger")
	var rows: VBoxContainer = home.page_root.find_children("*", "VBoxContainer", true, false)[0]
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	rows.get_child(2).gui_input.emit(click)
	await process_frame
	check("third scenario row selects full campaign", home.selected_scenario, "5.3")
	var bands: String = home._bands_text(WorkCatalog.entry("fallschirmjaeger")["scenarios"][2])
	check("menu gives all five VP bands", bands,
		"VP 阈值：≤0 荷军大胜 · 1–5 荷军小胜 · 6–9 平局 · 10–24 德军小胜 · ≥25 德军大胜")
	home._launch_solo()
	await process_frame
	var app = home.get_node_or_null("Main")
	if check("campaign launches", app != null, true):
		await _board(app, historical)
	home.queue_free()
	await process_frame
	await process_frame


func _board(app, historical: bool) -> void:
	var s: GameState = app.state
	s.set_seed(9)
	check("opening view is centred on the Rotterdam objective", app._start_hex(), "31.19")
	check("opening setup, arrival batches and live score",
		[s.unit_state.size(), s.scenario["reinforcements"].size(), app.vp_label.text], [142, 24, "净分 +1"])
	check("Gp Spui companies", ["C121", "C150", "C175", "C108", "C137", "C163", "C116", "C144", "C169"]
		.map(func(uid): return s.unit_state[uid]["hex"]),
		["16.35", "16.35", "16.35", "17.35", "20.27", "21.32", "28.29", "30.33", "34.31"])
	var previous := ""
	var paid := 0
	var arrivals := []
	for step in 275:
		if s.game_over:
			break
		var key := str([s.turn, s.active_side, s.phase_key()])
		if previous == key:
			check("advance from " + key, s.notice, "phase advanced")
			return
		previous = key
		if historical and s.turn == 1 and s.phase_key() == "airDrop":
			await process_frame
			await process_frame
			check("first roster fits without a selection", app.air_window.get_rect().end.y <= app.size.y, true)
			_drop(app)
		if s.phase_key() == "movement":
			if not historical and s.turn == 3 and s.active_side == "allied":
				for uid in ["C029", "C023"]:
					await _evacuate(app, uid)
			if s.active_side == "axis" and s.turn >= 10:
				var count := 0
				for group in s.reinforcement_choices:
					count += int(group["count"])
				arrivals.append(count)
			paid += _arrivals(app, historical)
			if s.turn == 8 and s.active_side == "allied":
				check("all three French counters entered", ["C223", "C224", "C228"].all(s.is_alive), true)
			if s.turn == 9 and s.active_side == "allied":
				var ports := s.reachable("C022")
				check("both munitions ports reachable", ports.has("8.28") and ports.has("15.35"), true)
				if historical:
					# §3.4a：弹药船第 9 回合直接进 8.28 或 15.35（不再从北海任意水格入场）。
					check("3.4a transport berths at a munitions port",
						["8.28", "15.35"].has(str(s.unit_state["C022"]["hex"])), true)
			if s.turn == 12 and s.active_side == "axis":
				check("train enters on a railway and has a legal move", s.reachable("C235").size() > 1, true)
		app._on_action("end")
		# Deliberately leave crowded entry areas in place. The owner chooses each loss.
		for i in 50:
			if app._oss_queue.is_empty():
				break
			var pick: Dictionary = app._oss_queue[0]
			if not check("overstack picker always refers to an on-map hex", s.hexes.has(pick["hex"]), true):
				return
			for uid in pick["ids"].slice(0, pick["excess"]):
				app._pick_overstack(uid)
			app._commit_overstack()
		if app.dialog.visible and not s.game_over:
			app.dialog_ok.pressed.emit()
		if step % 5 == 0:
			await process_frame
	check("German ground schedule including last half-turn", arrivals, [7, 10, 14, 11, 6, 0])
	check("VP cost for entered optional groups", paid, 9 if historical else 0)
	check("no phantom stacks for withdrawn units", s.hex_units(""), [])
	check("campaign ends after German turn 15", [s.game_over, s.turn, s.active_side], [true, 15, "axis"])
	check("net VP", s.compute_vp()["vp"], 19 if historical else 5)
	check("verdict", s.vp_summary().ends_with("德军小胜" if historical else "荷军小胜"), true)


func _arrivals(app, accept: bool) -> int:
	var s: GameState = app.state
	var paid := 0
	if s.turn == 6 and s.active_side == "allied":
		var pages: Array = app._reinf_pages()
		check("both D batches share a tab and keep separate decisions",
			pages.map(func(p): return [p.key, p.items.size()]), [["B", 1], ["D", 2], ["C", 1]])
		app.reinf_tabs.get_child(1).pressed.emit()
		check("D tab shows the two separate grids", app.reinf_list.get_children().filter(
			func(c): return c is GridContainer).size(), 2)
		var batches := s.due_reinforcements
		var groups := s.reinforcement_choices
		s.due_reinforcements = [{"hexes": ["31.19"]}, {"hexes": ["31.19"]}, {"hexes": ["31.20"]}]
		s.reinforcement_choices = [{"index": 0, "formation": "a"}, {"index": 1, "formation": "b"},
			{"index": 2, "formation": "b"}]
		check("specific entry hex takes priority over the formation name",
			app._reinf_pages().map(func(p): return [p.key, p.items.size()]), [["31.19", 2], ["31.20", 1]])
		s.due_reinforcements = batches
		s.reinforcement_choices = groups
	for i in 8:
		if s.reinforcement_choices.is_empty():
			break
		var group: Dictionary = s.reinforcement_choices[0]
		var before: int = s.compute_vp()["axis"]
		var decline: bool = group["optional"] and not accept
		app._reinf_decide(group["index"], "decline" if decline else "enter")
		if group["optional"]:
			var cost := 0 if decline else int(group["vpCost"])
			check("optional VP charged immediately and only once", s.compute_vp()["axis"] - before, cost)
			paid += cost
	return paid


func _evacuate(app, uid: String) -> void:
	var s: GameState = app.state
	var port := "59.17"
	if check(uid + " can reach the Fishing Harbor", s.reachable(uid).has(port), true):
		app._select_hex(s.unit_state[uid]["hex"], false, [uid])
		await app._walk_to(port, true)
		app._select_hex(port, false, [uid])
		app.evacuate_button.pressed.emit()
		check(uid + " evacuated", s.unit_state[uid].get("exited", false), true)


func _drop(app) -> void:
	var s: GameState = app.state
	var air = s.airdrop_mod
	check("one tab per entry method", app.air_tabs.get_children().map(
		func(tab): return tab.text.get_slice(" · ", 0)), ["伞降", "空运", "水上飞机"])
	check("parachute page includes support but no air landing infantry",
		[app._air_cells.has("C267"), app._air_cells.has("C291")], [true, false])
	s.airdrop_select("C272")
	app._refresh()
	app.air_tabs.get_child(1).pressed.emit()
	check("changing tabs clears the map selection and replaces the visible counters",
		[s.drop_selected, app._air_cells.has("C272"), app._air_cells.has("C291")], ["", false, true])
	app.air_tabs.get_child(2).pressed.emit()
	check("the one-row seaplane page shrinks", app.air_window.size.y < 200, true)
	check("all three seaplane counters share their own page", app._air_cells.keys(),
		["C299", "C299-2", "C299-3"])
	app.air_plan_history.pressed.emit()
	check("an exhausted page falls back to a populated tab", [app.air_tabs.get_child_count(),
		app._air_cells.is_empty(), app._air_cells.has("C299")], [2, false, false])
	var plan: Dictionary = air.controls()["planned"]
	check("54 parachute platoons and 3 seaplane platoons", [plan.size(),
		plan.values().filter(func(o): return o["hex"] == "31.19").size(),
		air.airdrop_available_points("airDrop")], [57, 3, 18])
	app.air_plan_resolve.pressed.emit()
	for i in 120:
		var pending: Dictionary = air.controls()["pending"]
		if pending.is_empty():
			break
		if pending["type"] == "terrainLoss":
			app.air_list.get_child(0).pressed.emit()
		else:
			app.air_plan_pass.pressed.emit()
	check("seaplane landing is not a crossing of Rotterdam", [s.air_done.size(),
		s.control_of("31.19"), app.vp_label.text], [57, "axis", "净分 +5"])
	check("overlay keeps an uncrossed bridge with its initial owner", app.board.objective_sides["31.19"], "allied")


func _isolated() -> GameState:
	var s := GameState.new()
	check("campaign loads", s.load_work("fallschirmjaeger", "5.3", 9), true)
	s.unit_state.clear()
	s.control.clear()
	s.invalidate_zoc()
	return s


func _scoring() -> void:
	var s := _isolated()
	var p = s.profile
	s._place_unit("C299", "30.18", false)
	s.phase = GameState.Phase.MOVEMENT
	s.begin_phase()
	check("entering the bridge", s.move_unit("C299", "31.19"), true)
	check("bridge hex alone gives no VP", s.compute_vp()["vp"], 1)
	check("crossing to the other bank", s.move_unit("C299", "32.18"), true)
	check("Rotterdam awarded once across both spans", s.compute_vp()["vp"], 6)
	s._place_unit("C173", "32.18", false)
	p.on_unit_path_entered(s, "C173", ["32.18", "31.19", "30.18"])
	check("a Dutch crossing retakes the bridge", s.compute_vp()["vp"], 1)
	var route: Array = s.scenario["victory"]["communications"]
	s._place_unit("C223", "1.28", false)
	s._place_unit("C173", "5.26", false)
	check("count through the first adjacent Dutch block", p._cleared_communications(s, route), 4)
	s._exit_unit("C173", "5.26", 0.0)
	check("a French platoon does not count as Dutch", p._cleared_communications(s, route), route.size())
	s._place_unit("C230", "15.35", false)
	s.unit_state["C230"]["controller"] = "allied"
	s.vp_ledger["pow"] = {"C230": {"disposed": false}}
	s.vp_ledger["airlift"]["lost"] = 3
	for entry in s.airdrop_mod.scenario["paradrop"].slice(0, 5):
		s.eliminated.append({"id": entry["unitId"]})
	check("no premature POW, communications or partial losses", s.compute_vp()["vp"], 1)
	s.game_over = true
	var r := s.compute_vp()
	check("full route, three missed evacuations and refinery", r["axis"], 10 + 6 + 1)
	check("Student and separately rounded transport and platoon losses", r["allied"], 2 + 1 + 1)
	# Vary only the reinforcement award and exercise the actual end-game formatter.
	s.scenario["victory"]["reinforcementCosts"] = [{"units": ["C223"], "vp": 0, "name": "test"}]
	s.vp_ledger["airlift"]["lost"] = 70
	for entry in s.airdrop_mod.scenario["paradrop"].slice(5, 15):
		s.eliminated.append({"id": entry["unitId"]})
	var bands := {-1: "荷军大胜", 0: "荷军大胜", 1: "荷军小胜", 5: "荷军小胜", 6: "平局",
		9: "平局", 10: "德军小胜", 24: "德军小胜", 25: "德军大胜"}
	for target in bands:
		s.scenario["victory"]["reinforcementCosts"][0]["vp"] = target + 1
		check("VP boundary %d" % target, [s.compute_vp()["vp"], s.vp_summary().ends_with(bands[target])], [target, true])


func _special_units() -> void:
	var s := _isolated()
	var p = s.profile
	s.turn = 5
	s.airdrop_mod.active_heads()["para-supply-1"] = {"hex": "30.18", "reduced": false}
	p.on_cleanup(s, "axis")
	check("night heads removed before Dutch turn", s.airdrop_mod.active_heads().is_empty(), true)
	s.turn = 12
	s.phase = GameState.Phase.MOVEMENT
	for uid in ["C261", "C257", "C258", "C259", "C260"]:
		s._place_unit(uid, "2.31", false)
	s.begin_phase()
	var builders := []
	for uid in s.unit_state:
		if p.engineers.canal_options(uid).has("2.32"):
			builders.append(uid)
	check("9 Pz engineer platoons, excluding companies", builders, ["C261", "C257", "C258"])
	check("bridge pool is cumulative", p.engineers.available(), 3)
	s.turn = 13
	check("last two bridge counters", p.engineers.available(), 5)
	var acts: Array = p.unit_rule_actions(s, "C261", "", [])
	var canal_acts: Array = acts.filter(func(a): return str(a.get("id", "")) == "engineerCanal")
	check("canal bridge is one right-click action", canal_acts.size(), 1)
	check("the action does not list target hexes", str(canal_acts[0].get("label", "")), "运河架桥")
	check("the action carries the right-clicked engineer uid", str(canal_acts[0].get("uid", "")), "C261")
	var cands: Array = p.engineer_candidates(s, "C261", "canal_bridge")
	check("canal bridge highlights the map edge", cands.has({"hex": "2.32", "spans": [["2.31", "2.32"]]}), true)
	var res: Dictionary = p.engineer_apply(s, "C261", cands[0]["spans"], "canal_bridge")
	check("canal bridge action reaches the local rule", [bool(res.get("handled", false)), bool(res.get("ok", false))], [true, true])
	s = _isolated()
	p = s.profile
	s.turn = 10
	s.active_side = "allied"
	s._place_unit("C022", "8.28", false)
	s._place_unit("C044", "8.28", false)
	s._place_unit("C209", "7.25", false)
	s.phase = GameState.Phase.REORGANIZATION
	# Choose a legal non-withdrawal roll for the single ship.
	var probe := RandomNumberGenerator.new()
	for n in range(1, 50):
		probe.seed = n
		if probe.randi_range(1, 6) >= 3:
			s.set_seed(n)
			break
	s.begin_phase()
	check("unload and flip", [s.vp_ledger.get("unloadedMunitions"), s.unit_state["C022"].get("face_back")],
		["8.28", true])
	s.phase = GameState.Phase.MOVEMENT
	check("off-loaded marker stays in port", s.effective_ma("C022"), 0.0)
	p.on_phase_begin(s, "allied", "supply")
	check("traced artillery survives", s.unit_state["C044"]["hex"], "8.28")
	p.on_player_turn_end(s, "allied")
	check("off-loaded ship removed at end of turn 10", s.unit_state["C022"]["hex"], "")
	s.vp_ledger.erase("unloadedMunitions")
	p.on_phase_begin(s, "allied", "supply")
	check("failure removes only artillery, not mortars", [s.unit_state["C044"]["hex"],
		s.unit_state["C209"]["hex"]], ["", "7.25"])
	s._place_unit("fj-gold", "59.17", false)
	s._place_unit("C106", "59.17", false)
	check("load gold at harbor", p.special_units.toggle_gold_carrier("C106"), true)
	check("evacuate gold", p.evacuate(s, "fj-gold"), true)
	p.special_units.on_arrival("C106", "58.17")
	check("evacuated gold cannot return with carrier", [s.unit_state["fj-gold"]["hex"],
		p.special_units.moves_gold("C106")], ["", false])
