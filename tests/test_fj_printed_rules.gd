extends SceneTree

var fails := 0


func _init() -> void:
	call_deferred("_run")


func check(label: String, actual: Variant, expected: Variant) -> void:
	if actual == expected:
		print("PASS ", label)
	else:
		fails += 1
		print("FAIL ", label, ": got ", actual, ", expected ", expected)


func _isolated(sid := "5.3") -> GameState:
	var g := GameState.new()
	check("load " + sid, g.load_work("fallschirmjaeger", sid, 3189), true)
	g.unit_state.clear()
	g.control.clear()
	g.invalidate_zoc()
	return g


func _phase(g: GameState, phase: int, side: String, turn: int) -> void:
	g.active_side = side
	g.phase = phase as GameState.Phase
	g.turn = turn
	g.begin_phase()


func _run() -> void:
	_air_barrage_and_shared_aa()
	_standing_barrage()
	_canal_bridge()
	_capture_and_gold()
	_reorganization()
	_truck_passengers()
	_train_and_artillery()
	_night_air_activities()
	print("FJ PRINTED RULES fails=", fails)
	quit(int(fails > 0))


func _air_barrage_and_shared_aa() -> void:
	var g := _isolated("5.1")
	_phase(g, GameState.Phase.PRE_BARRAGE, "axis", 1)
	var air = g.profile.air_support
	check("5.1 air support is two printed Stukas", air.airdrop_rows()[0]["units"], ["Ju-87b 1", "Ju-87b 2"])
	g._place_unit("C004", "9.22", false)
	g._place_unit("C100", "9.20", false)
	g._place_unit("C101", "9.21", false)
	check("place Stuka before AA fire", air.queue_order("Ju-87b 1", "9.20", "barrage")["ok"], true)
	g.end_phase()
	check("air support with queued missions cannot be skipped", g.phase, GameState.Phase.PRE_BARRAGE)
	check("air support proceeds to AA allocation", air.resolve_orders(), true)
	check("AA can shoot at planned Stuka", air.controls()["pending"]["options"].has("9.20"), true)
	var aa_pending: Dictionary = air.controls()["pending"]
	check("AA choice carries its rating and current points",
		[aa_pending.get("rating"), aa_pending.get("points", {}).get("9.20")], [3, 0])
	air.confirm_choice("9.20")
	check("voluntary air AA is spent for the whole turn", g.profile.fire_support.aa_fired("allied", "C004"), true)
	g.end_phase()
	check("air support precedes troop insertion", g.phase, GameState.Phase.AIR_DROP)
	check("same used AA applies at that landing hex", g.airdrop_mod.aa_rating("9.20"), 3)

	g = _isolated("5.1")
	_phase(g, GameState.Phase.PRE_BARRAGE, "axis", 1)
	air = g.profile.air_support
	g._place_unit("C100", "9.20", false)
	g._place_unit("C101", "9.21", false)
	g._place_unit("C029", "9.20", false)
	_seed_dice(g, func(dice): return dice[0] <= 4 and dice[1] <= 4 and dice[2] <= 2)
	air.queue_order("Ju-87b 1", "9.20", "barrage")
	air.resolve_orders()
	check("Stuka attacks its primary target at four", g.is_dg("C100"), true)
	check("Stuka next hex is DG without a loss roll", [g.is_dg("C101"), g.is_alive("C101")], [true, true])
	check("leaders ignore air barrage", g.is_dg("C029"), false)


func _standing_barrage() -> void:
	var g := _isolated()
	g._place_unit("C044", "10.18", false)
	g._place_unit("C272", "10.21", false)
	g._place_unit("C274", "10.21", false)
	_phase(g, GameState.Phase.BARRAGE, "allied", 3)
	var fire = g.profile.fire_support
	check("stationary Dutch artillery may use standing fire", fire.can_place_standing("C044", "10.21"), true)
	var shot: Dictionary = fire.place_standing("C044", "10.21")
	check("regular roll recorded independently for two counters", shot.get("targets", []).size(), 2)
	check("standing marker persists after the first shot", fire.has_standing("10.21"), true)
	check("standing barrage changes air landing by two", g.airdrop_mod.air_landing_modifier("10.21") <= -4, true)
	g.unit_state.erase("C272")
	g.unit_state.erase("C274")
	g._place_unit("C276", "10.22", false)
	_phase(g, GameState.Phase.MOVEMENT, "axis", 4)
	_seed_dice(g, func(dice): return dice[0] <= 2 and dice[1] <= 4)
	check("German movement enters the standing barrage", g.move_unit("C276", "10.21"), true)
	check("standing barrage attacks the entering unit", g.is_dg("C276"), true)
	_phase(g, GameState.Phase.MOVEMENT, "allied", 4)
	check("Dutch player can lift surviving standing marker", fire.remove_standing("C044"), true)
	check("lifted barrage no longer affects the hex", fire.has_standing("10.21"), false)
	var again: Array = fire.redeploy_hexes("C044")
	check("lifted marker can be placed elsewhere in a movement phase", not again.is_empty(), true)
	if not again.is_empty():
		check("re-placing a lifted marker does not reroll the first barrage",
			fire.place_standing("C044", str(again[0]))["ok"], true)
		check("re-placed marker is on the board again", fire.has_standing(str(again[0])), true)


func _canal_bridge() -> void:
	var g := _isolated()
	g._place_unit("C261", "2.31", false)
	_phase(g, GameState.Phase.MOVEMENT, "axis", 10)
	var eng = g.profile.engineers
	check("source canal classifications survive map import", g.edge_kind("2.31", "2.32").contains("canal"), true)
	check("the turn-10 bridge counter becomes available", eng.available(), 1)
	check("printed canal bridge construction can start", eng.start("C261", "2.32"), true)
	check("work in progress does not yet give a crossing", g.engineer_work_for("2.31", "2.32").is_empty(), true)
	_phase(g, GameState.Phase.MOVEMENT, "axis", 11)
	check("qualified engineer completes the next movement phase",
		g.engineer_work_for("2.31", "2.32").get("kind"), "bridge")
	check("completed bridge eliminates the canal penalty", g.step_cost("C261", "2.31", "2.32"), 1.0)


func _capture_and_gold() -> void:
	var g := _isolated()
	g._place_unit("C290", "9.20", false)
	g._place_unit("C029", "9.21", false)
	_phase(g, GameState.Phase.COMBAT, "axis", 4)
	check("lone leader defends at one", g.defense_strength("9.21"), 1.0)
	check("leader is immune to combat step loss", g.loss_capacity("C029"), 0)
	_seed_dice(g, func(dice): return dice[0] + dice[1] >= 9)
	var result := g.roll_combat("9.21", ["C290"])
	check("lone leader does not retreat", result.get("def_retreat"), 0)
	g.apply_combat(result)
	check("advancing attacker captures the leader", g.unit_side("C029"), "axis")
	check("captured leader flips to POW side", g.unit_state["C029"].get("face_back"), true)
	g.eliminate_unit("C290")
	g.profile.on_player_turn_end(g, "axis")
	check("unguarded leader escapes at captor turn end", g.unit_side("C029"), "allied")

	g = _isolated()
	g._place_unit("C106", "32.18", false)
	g._place_unit("fj-gold", "32.18", false)
	_phase(g, GameState.Phase.MOVEMENT, "allied", 3)
	check("gold hex no longer stops a passing company", g.profile.movement_stops_at(g, "C106", "32.18"), false)
	check("full rifle company can load the gold marker", g.profile.special_units.toggle_gold_carrier("C106"), true)
	for hx in g.reachable("C106"):
		if hx == "32.18" or HexGrid.distance("32.18", hx) != 1:
			continue
		check("carrier moves through the normal map entry point", g.move_unit("C106", hx), true)
		check("gold follows the carrier", g.unit_state["fj-gold"]["hex"], hx)
		break
	check("gold has no independent move", g.effective_ma("fj-gold"), 0.0)

	g = _isolated()
	g._place_unit("C106", "32.18", false)
	g._place_unit("fj-gold", "32.18", false)
	_phase(g, GameState.Phase.MOVEMENT, "allied", 3)
	g.profile.special_units.on_arrival("C106", "32.18")
	check("passing full company picks up the gold automatically",
		g.vp_ledger.get("goldCarrier", ""), "C106")


func _reorganization() -> void:
	var g := _isolated()
	g._place_unit("C024", "49.16", false)
	g._place_unit("C106", "49.16", true)
	_phase(g, GameState.Phase.REORGANIZATION, "allied", 3)
	var actions: Array = g.profile.special_units.reorganization_actions("C024")
	check("third-turn Winkelmann can restore a colocated reduced company", actions.size(), 1)
	if not actions.is_empty():
		check("Winkelmann restores its full counter", g.profile.special_units.reorganize(actions[0]), true)
	check("reorganization flips the unit back", g.is_step_lost("C106"), false)
	check("leader cannot reorganize a second time", g.profile.special_units.reorganization_actions("C024").size(), 0)

	g = _isolated()
	g._place_unit("C230", "9.20", false)
	for uid in ["C272", "C272-2", "C272-3", "C274", "C274-2"]:
		g._place_unit(uid, "10.22", false)
		g.eliminate_unit(uid)
	_phase(g, GameState.Phase.REORGANIZATION, "axis", 3)
	actions = g.profile.special_units.reorganization_actions("C230")
	check("five lost platoons award Student one Ad Hoc company", actions.size(), 1)
	if not actions.is_empty():
		check("Student may form the company in his hex", g.profile.special_units.reorganize(actions[0]), true)
		check("new company is placed with Student", g.unit_state[actions[0]["item"]]["hex"], "9.20")


func _seed_dice(g: GameState, match_rolls: Callable) -> void:
	var probe := RandomNumberGenerator.new()
	for seed in range(1, 10000):
		probe.seed = seed
		var dice := [probe.randi_range(1, 6), probe.randi_range(1, 6), probe.randi_range(1, 6)]
		if match_rolls.call(dice):
			g.rng.seed = seed
			return


func _truck_passengers() -> void:
	var g := _isolated()
	g._place_unit("C220", "32.18", false)
	g._place_unit("C106", "32.18", false)
	_phase(g, GameState.Phase.MOVEMENT, "allied", 4)
	var m = g.profile.special_units
	var actions: Array = m.truck_actions("C220")
	check("full truck can load two steps stacked at phase start", actions.size(), 1)
	if actions.is_empty():
		return
	check("the printed truck can load its passenger", m.change_truck_load(actions[0]), true)
	var checked := false
	for hx in g.reachable("C220"):
		if hx == "32.18" or HexGrid.distance("32.18", hx) != 1:
			continue
		check("truck can move its passengers on the map", g.move_unit("C220", hx), true)
		check("riding unit followed the truck", g.unit_state["C106"]["hex"], hx)
		var unload: Array = m.truck_actions("C220")
		check("passenger can unload at a stop", m.change_truck_load(unload[0]), true)
		check("unloaded passenger cannot move again in this phase", g.reachable("C106").size(), 1)
		checked = true
		break
	check("the truck had a reachable map destination", checked, true)


func _train_and_artillery() -> void:
	var g := _isolated()
	g._place_unit("C235", "5.26", false)
	g._place_unit("C029", "6.25", false)
	_phase(g, GameState.Phase.MOVEMENT, "axis", 12)
	check("armored train does not consume ground stacking", g.stack_count("5.26", "axis"), 0)
	check("train has railroad access to the printed bridge", g.can_enter_for_zoc("C235", "5.26", "6.25"), true)
	check("train cannot leave the railroad", g.can_enter_for_zoc("C235", "5.26", "5.27"), false)
	check("armored train can overrun on a rail bridge", g.overrun_targets_for("C235").has("6.25"), true)
	var result := g.resolve_overrun("C235", "6.25", true)
	check("overrun uses the normal combat entry point", result.get("ok"), true)
	check("the first rail overrun counts against the per-turn limit",
		g.unit_state["C235"].get("trainOverrunCount"), 1)
	check("the first rail overrun leaves movement available",
		float(g.unit_state["C235"]["mp_spent"]) < g.effective_ma("C235"), true)
	for i in 3:
		g.profile.record_repeated_overrun(g, "C235")
	_phase(g, GameState.Phase.EXPLOITATION, "axis", 12)
	check("the same turn cannot provide a fifth rail overrun", g.profile.unit_overrun_allowed(g, "C235"), false)

	g = _isolated()
	g._place_unit("C044", "9.20", false)
	g._place_unit("C272", "9.21", false)
	_phase(g, GameState.Phase.COMBAT, "allied", 3)
	check("FJ artillery can take part in regular combat", g.can_attack_from("C044", "9.21"), true)
	check("FJ artillery cannot use the overrun attack entry", g.roll_combat("9.21", ["C044"], true)["ok"], false)
	g.unit_state["C044"]["barraged_turn"] = g.turn
	check("a unit that already barraged cannot attack that turn", g.can_attack_from("C044", "9.21"), false)


func _night_air_activities() -> void:
	# 回合轨上 5/8/11/14 是深蓝夜间回合，印着 “No Air Activities”：不出动飞机。
	var g := _isolated()
	for turn in [5, 8, 11, 14]:
		_phase(g, GameState.Phase.PRE_BARRAGE, "axis", turn)
		var l: Dictionary = g.vp_ledger[g.profile.air_support.LEDGER]
		check("night turn %d flies no aircraft" % turn,
			[(l.get("reserve", {}) as Dictionary).size(), int(l.get("budget", -1))], [0, 0])
		check("night turn %d leaves the air phase empty" % turn,
			g.profile.air_support.has_work(), false)
	_phase(g, GameState.Phase.PRE_BARRAGE, "axis", 6)
	var day: Dictionary = g.vp_ledger[g.profile.air_support.LEDGER]
	check("day turn 6 flies aircraft again", (day.get("reserve", {}) as Dictionary).size() > 0, true)
