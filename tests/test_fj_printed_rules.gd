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
	_truck_and_prisoner_rules()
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
	check("AA choice carries current points", aa_pending.get("points", {}).get("9.20"), 0)
	air.confirm_choice("9.20")
	var guns_pending: Dictionary = air.controls()["pending"]
	check("air interception opens the same gun picker as airdrop AA",
		str(guns_pending.get("type", "")), "aaGuns")
	check("air interception gun picker has cards", guns_pending.get("options", []).size() > 0, true)
	air.commit_aa_guns("9.20", [guns_pending["options"][0]])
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
	var supply_before: Dictionary = g.profile._supply_trace(g, "axis", ["2.31"], 10.0)
	check("printed canal crossing carries a supply surcharge",
		float(supply_before.get("2.32", 99.0)) > 1.0, true)
	check("printed canal bridge construction can start", eng.start("C261", "2.32"), true)
	var marks: Array = eng.markers()
	check("construction marker rides the shared edge, not the hex centre",
		[marks.size(), str(marks[0].get("a", "")), str(marks[0].get("b", "")),
			str(marks[0].get("image", "")).get_file()],
		[1, "2.31", "2.32", "ge_bridge-const_b.png"])
	check("work in progress does not yet give a crossing", g.engineer_work_for("2.31", "2.32").is_empty(), true)
	_phase(g, GameState.Phase.MOVEMENT, "axis", 11)
	check("qualified engineer completes the next movement phase",
		g.engineer_work_for("2.31", "2.32").get("kind"), "bridge")
	check("completed bridge keeps its own counter image",
		str(g.engineer_work_for("2.31", "2.32").get("marker", "")).get_file(), "ge_bridge_f.png")
	check("completed bridge eliminates the canal penalty", g.step_cost("C261", "2.31", "2.32"), 1.0)
	var supply_after: Dictionary = g.profile._supply_trace(g, "axis", ["2.31"], 10.0)
	check("completed engineer bridge removes the canal supply surcharge",
		float(supply_after.get("2.32", 99.0)) < float(supply_before.get("2.32", 0.0)), true)
	g._place_unit("C236", "2.31", false)
	check("completed engineer bridge gives armor a bridge edge cost",
		g.edge_cost("2.31", "2.32", g.unit_def("C236"), "C236"), 0.0)
	check("completed engineer bridge permits armor overrun entry",
		g.overrun_entry_cost("C236", "2.32") < 10.0, true)
	check("completed engineer bridge removes the canal in-overrun modifier",
		g.attack_strength("C236", "2.32", true),
		g.effective_attack("C236") * g.profile.overrun_unit_multiplier(g.unit_def("C236")))

	# 2.9c: moving the engineer away before completion destroys the unfinished bridge.
	g = _isolated()
	g._place_unit("C261", "2.31", false)
	_phase(g, GameState.Phase.MOVEMENT, "axis", 10)
	eng = g.profile.engineers
	check("second bridge starts before cancellation", eng.start("C261", "2.32"), true)
	g.profile.on_unit_path_entered(g, "C261", ["2.31", "2.30"])
	check("leaving the work site removes the construction marker", eng.markers().size(), 0)
	_phase(g, GameState.Phase.MOVEMENT, "axis", 11)
	check("aborted bridge is not completed next turn", g.engineer_work_for("2.31", "2.32").is_empty(), true)
	check("spent bridge counter is not refunded after abort", eng.available(), 1)

	# 2.9b: an engineer in an enemy ZOC at phase start cannot begin a bridge.
	g = _isolated()
	g._place_unit("C261", "2.31", false)
	var zoc_nb := ""
	for hx in HexGrid.neighbors("2.31"):
		if g.hexes.has(hx) and str(hx) != "2.32" and g.profile.in_play_area(str(hx)):
			zoc_nb = str(hx)
			break
	if zoc_nb != "":
		g._place_unit("C106", zoc_nb, false)
	_phase(g, GameState.Phase.MOVEMENT, "axis", 10)
	check("engineer starting in an enemy ZOC cannot build a bridge",
		g.profile.engineers.canal_options("C261").size(), 0)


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
	var pow_badges: Dictionary = g.profile.carried_badges(g)
	check("the POW shrinks onto the guard counter", pow_badges.get("C290", []).map(
		func(item): return item["uid"]), ["C029"])
	g.eliminate_unit("C290")
	g.profile.on_player_turn_end(g, "axis")
	check("unguarded leader escapes at captor turn end", g.unit_side("C029"), "allied")

	# 1.10g：卡车不能当 Guard，战俘必须和它的护卫同车；单独装战俘不给入口。
	g = _isolated()
	g._place_unit("C220", "49.16", false)
	g._place_unit("C107", "49.16", false)
	g._place_unit("C229", "49.16", false)
	g.active_side = "allied"
	var m3 = g.profile.special_units
	m3.capture_in_advance("C107", "49.16")
	_phase(g, GameState.Phase.MOVEMENT, "allied", 3)
	check("the German leader is a POW under the guard", m3.guard_of("C229"), "C107")
	check("the truck does not offer the POW before its guard boards",
		m3.truck_actions("C220").map(func(a): return a.get("item")), ["C107"])
	check("the guard boards first", m3.change_truck_load(m3.truck_actions("C220")[0]), true)
	check("only then can the guarded POW board",
		m3.truck_actions("C220").map(func(a): return a.get("item")), ["C107", "C229"])
	check("the POW boards with its guard", m3.change_truck_load(m3.truck_actions("C220")[1]), true)
	check("the pair shares one truck load",
		m3.truck_load("C220"), ["C107", "C229"])
	check("the truck and POW badges both ride the visible guard counter",
		[g.profile.carried_badges(g).get("C107", []).map(func(item): return item["uid"])],
		[["C220", "C229"]])
	var pow_target := ""
	for hx in g.reachable("C220"):
		if hx != "49.16" and HexGrid.distance("49.16", hx) == 1:
			pow_target = hx
			break
	if pow_target != "":
		check("the truck moves the guarded POW", g.move_unit("C220", pow_target), true)
		check("the POW follows its guard", g.unit_state["C229"]["hex"], pow_target)
	var guard_unload: Dictionary = m3.truck_actions("C220")[0]
	check("unloading the guard also unloads the POW it guards",
		m3.change_truck_load(guard_unload), true)
	check("the POW is no longer riding", m3.truck_load("C220"), [])
	check("the POW is still guarded on the ground", m3.guard_of("C229"), "C107")

	g = _isolated()
	g._place_unit("C106", "32.18", false)
	g._place_unit("fj-gold", "32.18", false)
	_phase(g, GameState.Phase.MOVEMENT, "allied", 3)
	check("gold hex no longer stops a passing company", g.profile.movement_stops_at(g, "C106", "32.18"), false)
	check("full rifle company can load the gold marker", g.profile.special_units.toggle_gold_carrier("C106"), true)
	var gold_badges: Dictionary = g.profile.carried_badges(g)
	check("the gold shrinks onto its carrier", gold_badges.get("C106", []).map(
		func(item): return item["uid"]), ["fj-gold"])
	for hx in g.reachable("C106"):
		if hx == "32.18" or HexGrid.distance("32.18", hx) != 1:
			continue
		check("carrier moves through the normal map entry point", g.move_unit("C106", hx), true)
		check("gold follows the carrier", g.unit_state["fj-gold"]["hex"], hx)
		break
	check("gold has no independent move", g.effective_ma("fj-gold"), 0.0)
	g.unit_state["C106"]["hex"] = "56.32"
	g.unit_state["fj-gold"]["hex"] = "56.32"
	check("gold can be evacuated at the port", g.profile.can_evacuate(g, "fj-gold"), true)
	check("right-clicking the carrier offers the gold evacuation",
		g.profile.unit_rule_actions(g, "C106", "", []).any(
			func(a): return str(a.get("id", "")) == "evacuate"), true)

	# 3.5b：Gold 算两个步，满编卡车正好整车只运金；主操作单位仍是能动的卡车。
	g = _isolated()
	g._place_unit("C220", "32.18", false)
	g._place_unit("fj-gold", "32.18", false)
	_phase(g, GameState.Phase.MOVEMENT, "allied", 3)
	var m2 = g.profile.special_units
	check("a full truck can carry the gold marker", m2.can_handle_gold("C220"), true)
	check("the truck takes the gold", m2.toggle_gold_carrier("C220"), true)
	check("the gold badge rides on the truck", g.profile.carried_badges(g).get("C220", []).map(
		func(item): return item["uid"]), ["fj-gold"])
	var truck_target := ""
	for hx in g.reachable("C220"):
		if hx != "32.18" and HexGrid.distance("32.18", hx) == 1:
			truck_target = hx
			break
	check("the loaded truck has a destination", truck_target != "", true)
	if truck_target != "":
		check("the truck moves the gold", g.move_unit("C220", truck_target), true)
		check("gold followed the truck", g.unit_state["fj-gold"]["hex"], truck_target)

	# 3.6：装卸不耗 MP，只要求同格/途经；A 运到、放下，B 走进来捡起继续运。
	g = _isolated()
	g._place_unit("C106", "32.18", false)
	g._place_unit("fj-gold", "32.18", false)
	_phase(g, GameState.Phase.MOVEMENT, "allied", 3)
	m2 = g.profile.special_units
	check("the first carrier picks up the gold", m2.toggle_gold_carrier("C106"), true)
	var relay_hex := ""
	for hx in g.reachable("C106"):
		if hx != "32.18" and HexGrid.distance("32.18", hx) == 1:
			relay_hex = hx
			break
	check("the first carrier has a relay point", relay_hex != "", true)
	if relay_hex != "":
		check("the first carrier moves with the gold", g.move_unit("C106", relay_hex), true)
		check("the first carrier can hand the gold off without spending MP",
			m2.toggle_gold_carrier("C106"), true)
		check("the gold is now on the ground at the relay point",
			g.vp_ledger.get("goldCarrier", ""), "")
		g._place_unit("C105", relay_hex, false)
		m2.on_arrival("C105", relay_hex)
		check("a second full company walking in picks the gold up",
			g.vp_ledger.get("goldCarrier", ""), "C105")
		var second_hex := ""
		for hx in g.reachable("C105"):
			if hx != relay_hex and HexGrid.distance(relay_hex, hx) == 1:
				second_hex = hx
				break
		check("the relay carrier can continue moving", second_hex != "", true)
		if second_hex != "":
			check("the relay carrier moves", g.move_unit("C105", second_hex), true)
			check("the gold follows the relay carrier", g.unit_state["fj-gold"]["hex"], second_hex)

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
	_phase(g, GameState.Phase.REORGANIZATION, "allied", 2)
	check("Winkelmann has no reorganization before turn 3",
		g.profile.special_units.reorganization_actions("C024").size(), 0)
	_phase(g, GameState.Phase.REORGANIZATION, "allied", 3)
	var actions: Array = g.profile.special_units.reorganization_actions("C024")
	check("third-turn Winkelmann can restore a colocated reduced company", actions.size(), 1)
	if not actions.is_empty():
		check("Winkelmann restores its full counter", g.profile.special_units.reorganize(actions[0]), true)
	check("reorganization flips the unit back", g.is_step_lost("C106"), false)
	check("leader cannot reorganize a second time", g.profile.special_units.reorganization_actions("C024").size(), 0)

	g = _isolated()
	g._place_unit("C229", "9.20", false)
	g._place_unit("C291", "9.20", true)
	g._place_unit("C273", "9.20", true)
	_phase(g, GameState.Phase.REORGANIZATION, "axis", 3)
	actions = g.profile.special_units.reorganization_actions("C229")
	check("Sponeck reorganizes only a reduced 22 LL Div unit",
		actions.map(func(a): return a["item"]), ["C291"])
	if not actions.is_empty():
		check("Sponeck restores the 22 LL Div unit", g.profile.special_units.reorganize(actions[0]), true)
		check("Sponeck leaves non-22 LL units damaged", g.is_step_lost("C273"), true)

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

	# 1.10e+勘误11: Student has no turn-3 gate; a reduced new company may
	# arrive while an existing reduced Ad Hoc company is upgraded in the same turn.
	g = _isolated()
	g._place_unit("C230", "9.20", false)
	g._place_unit("C289", "9.20", true)
	for uid in ["C272", "C272-2", "C272-3", "C274", "C274-2"]:
		g._place_unit(uid, "10.22", false)
		g.eliminate_unit(uid)
	_phase(g, GameState.Phase.REORGANIZATION, "axis", 2)
	actions = g.profile.special_units.reorganization_actions("C230")
	check("Student can form an Ad Hoc company before turn 3",
		actions.any(func(a): return a["id"] == "adHoc"), true)
	var split_actions: Array = actions.filter(func(a): return a["id"] == "adHocSplit")
	check("errata allows reduced new company plus upgrading an existing one",
		split_actions.size(), 1)
	if not split_actions.is_empty():
		check("Student split action resolves", g.profile.special_units.reorganize(split_actions[0]), true)
		check("the new Ad Hoc company arrives reduced", g.is_step_lost("C289-2"), true)
		check("the existing reduced Ad Hoc company is restored", g.is_step_lost("C289"), false)
		check("the new company arrives with Student", g.unit_state["C289-2"]["hex"], "9.20")
		check("one organization locks Student for the turn",
			g.profile.special_units.reorganization_actions("C230").size(), 0)


func _truck_and_prisoner_rules() -> void:
	var g := _isolated()
	var truck := "C220"
	var para := "C272"
	var target := "32.18"
	var nb := ""
	for hx in HexGrid.neighbors(target):
		if g.hexes.has(hx) and g.profile.in_play_area(str(hx)):
			nb = str(hx)
			break
	g._place_unit(truck, target, false)
	g._place_unit(para, nb, false)
	_phase(g, GameState.Phase.COMBAT, "axis", 4)
	check("a truck is not a regular defender", g.profile.unit_defends(g, truck), false)
	check("attacking a lone truck is blocked with 3.5c guidance",
		g.attack_block_reason(para, target).contains("3.5c"), true)
	check("a lone truck is not a regular combat target", g.can_attack_from(para, target), false)
	_phase(g, GameState.Phase.MOVEMENT, "axis", 4)
	check("German movement can enter the truck hex", g.move_unit(para, target), true)
	check("entering the truck hex destroys it automatically", g.is_alive(truck), false)
	check("the German unit occupies the truck hex", g.unit_state[para]["hex"], target)

	# 3.5c: a truck in a stack adds no defense and does not block capturing a leader.
	g = _isolated()
	g._place_unit(truck, target, false)
	g._place_unit("C106", target, false)
	g._place_unit(para, nb, false)
	_phase(g, GameState.Phase.COMBAT, "axis", 4)
	check("a truck itself contributes zero defense", g.effective_defense(truck), 0.0)
	check("a stacked truck contributes zero extra defense",
		g.defense_strength(target),
		g.effective_defense("C106") * g.profile.defense_in_multiplier(g, target))
	check("a stack with a real defender can still be attacked",
		g.can_attack_from(para, target), true)

	g = _isolated()
	g._place_unit(truck, target, false)
	g._place_unit("C024", target, false)
	g._place_unit("C290", nb, false)
	_phase(g, GameState.Phase.COMBAT, "axis", 4)
	_seed_dice(g, func(dice): return dice[0] + dice[1] >= 9)
	var truck_leader_result := g.roll_combat(target, ["C290"])
	check("leader plus truck can be attacked normally", truck_leader_result.get("ok"), true)
	g.apply_combat(truck_leader_result)
	check("advancing attacker captures the leader despite the truck",
		g.unit_side("C024"), "axis")
	check("the truck left in the captured hex is destroyed", g.is_alive(truck), false)

	# 1.10k: at Waalhaven only Queen + Government go to Germany; Winkelmann stays.
	g = _isolated("5.3")
	check("victory window carries POW and truck rules text",
		str(g.scenario.get("victory", {}).get("rulesText", "")).contains("3.5c")
		and str(g.scenario.get("victory", {}).get("rulesText", "")).contains("1.10k"), true)
	var victory_sections: Array = VictoryDetails.sections(g)
	check("victory details renders the 判定口径 section",
		victory_sections.any(func(section): return str(section.get("title", "")) == "判定口径" and str(section.get("items", [])).contains("3.5c")), true)
	for uid in ["C272", "C029", "C023", "C024"]:
		g._place_unit(uid, "30.24", false)
	g.active_side = "axis"
	var m = g.profile.special_units
	m.capture_in_advance("C272", "30.24")
	check("three Dutch leaders are captured by the guard",
		["C029", "C023", "C024"].all(func(uid): return m.guard_of(uid) == "C272"), true)
	g.notice = ""
	m.on_arrival("C272", "30.24")
	check("only Queen and Government leave the airfield",
		[g.unit_state["C029"].get("exited", false), g.unit_state["C023"].get("exited", false),
			g.unit_state["C024"].get("exited", false)], [true, true, false])
	check("Winkelmann remains a guarded POW", m.guard_of("C024"), "C272")
	check("airlift disposal notice names Waalhaven and 1.10k",
		str(g.notice).contains("Waalhaven") and str(g.notice).contains("送往德国"), true)
	check("remaining POW is told it cannot leave by airfield",
		str(g.notice).contains("温克尔曼") and str(g.notice).contains("1.10k"), true)

	# 1.10k + 4.0d: evacuated German generals no longer count as Dutch POW VP.
	g = _isolated("5.3")
	for uid in ["C106", "C229", "C230"]:
		g._place_unit(uid, "56.32", false)
	g.active_side = "allied"
	m = g.profile.special_units
	m.capture_in_advance("C106", "56.32")
	check("both German generals become POWs at the port",
		[m.guard_of("C229"), m.guard_of("C230")], ["C106", "C106"])
	g.notice = ""
	m.on_arrival("C106", "56.32")
	check("German generals are evacuated at Hoek van Holland",
		[g.unit_state["C229"].get("exited", false), g.unit_state["C230"].get("exited", false)],
		[true, true])
	check("evacuated generals are no longer POWs",
		[m.is_pow("C229"), m.is_pow("C230")], [false, false])
	check("evacuation notice names Hoek van Holland",
		str(g.notice).contains("撤离至英国") and str(g.notice).contains("Hoek van Holland"), true)
	g.game_over = true
	var vp: Dictionary = g.compute_vp()
	check("evacuated German generals earn no Dutch POW victory points",
		str(vp.get("details", [])).contains("施波内克") or str(vp.get("details", [])).contains("施图登特"), false)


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
	check("truck and passenger count as one stacking unit", g.stack_count("32.18", "allied"), 1)
	check("truck and passenger share one movement group",
		g.profile.movement_group(g, "C220") == g.profile.movement_group(g, "C106"), true)
	check("moving the passenger uses the truck as lead", g.profile.movement_leads(g, ["C106", "C220"]), ["C220"])
	check("stack panel toggles the whole truck group", g.profile.movement_bundle(g, "C106"), ["C220", "C106"])
	check("the passenger stays the visible counter", g.profile.movement_display(g, "C220"), "C106")
	var badges: Dictionary = g.profile.carried_badges(g)
	check("the truck shrinks onto the passenger counter", badges.get("C106", []).map(
		func(item): return item["uid"]), ["C220"])
	var checked := false
	for hx in g.reachable("C220"):
		if hx == "32.18" or HexGrid.distance("32.18", hx) != 1:
			continue
		check("truck can move its passengers on the map", g.move_unit("C220", hx), true)
		check("riding unit followed the truck", g.unit_state["C106"]["hex"], hx)
		var unload: Array = m.truck_actions("C220")
		check("passenger can unload at a stop", m.change_truck_load(unload[0]), true)
		check("unloaded passenger cannot move again in this phase", g.reachable("C106").size(), 0)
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
