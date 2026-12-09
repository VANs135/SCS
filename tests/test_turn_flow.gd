extends SceneTree

## Rostov '41 turn flow: the phase rails of both sides, the special rules that
## gate each phase, and a full drive from turn 11 to the end of the scenario.
## This is the regression net for "a turn can actually be played through".

var fails := 0


func check(label: String, got, want) -> void:
	var ok: bool = got == want
	if ok:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _keys(gs, seq: Array) -> Array:
	var out := []
	for p in seq:
		out.append(str(gs.PHASE_TO_ID.get(int(p), "?")))
	return out


func _find_edge(gs, needle: String) -> Array:
	for hx in gs.hexes:
		var sides: Dictionary = gs.hexes[hx].get("hexsides", {})
		for dir in sides:
			if str(sides[dir]).to_lower().contains(needle):
				return [str(hx), str(dir), str(sides[dir])]
	return []


func _first_unit(gs, side: String, klass: String = "") -> String:
	for uid in gs.unit_state:
		if gs.unit_side(uid) != side or not gs.is_alive(uid):
			continue
		if klass == "" or gs.unit_class(uid) == klass:
			return str(uid)
	return ""


func _run() -> void:
	var gs = load("res://scripts/core/game_state.gd").new()
	check("rostov loads", gs.load_work("rostov-41", "2.4"), true)
	check("roster is real", gs.unit_state.size() > 100, true)

	# ---- the two phase rails
	check("soviet rail", _keys(gs, gs.phase_sequence("soviet")),
		["reinforcement", "movement", "barrage", "combat", "exploitation", "supply", "cleanup"])
	check("axis rail adds the german pre-barrage", _keys(gs, gs.phase_sequence("axis")),
		["reinforcement", "preBarrage", "movement", "barrage", "combat",
			"exploitation", "supply", "cleanup"])

	# ---- deep freeze
	check("scenario weather is deep freeze", gs.weather_name(), "严寒")
	check("axis barrage cap needs a roll", gs.profile.artillery_cap_roll_needed("axis", "freeze"), true)
	check("soviet barrage cap needs no roll", gs.profile.artillery_cap_roll_needed("soviet", "freeze"), false)
	check("axis cap halves the roll upwards", gs.profile.artillery_cap("axis", "freeze", 5), 3)
	check("soviet cap is unlimited", gs.profile.artillery_cap("soviet", "freeze", 5), 999)
	check("barrage per target is three", gs.profile.barrage_max_per_target(), 3)
	check("barrage needs a spotter", gs.profile.barrage_requires_spotter("soviet"), true)

	var edge := _find_edge(gs, "major_river")
	check("the map has a major river hexside", edge.size(), 3)
	if edge.size() == 3:
		check("freeze opens the major river at 2 MP", gs.profile.edge_cost(str(edge[2]), "freeze"), 2.0)
		check("clear weather closes it", gs.profile.edge_cost(str(edge[2]), "clear") >= 1.0e9, true)

	var armor := _first_unit(gs, "axis", "armor")
	var sov := _first_unit(gs, "soviet", "infantry")
	check("axis armor exists", armor != "", true)
	check("soviet infantry exists", sov != "", true)
	if armor != "" and sov != "":
		check("freeze halves axis armor attack",
			gs.profile.attack_multiplier(gs.unit_def(armor), "axis", "freeze"), 0.5)
		check("freeze halves axis armor defense",
			gs.profile.defense_multiplier(gs.unit_def(armor), "axis", "freeze"), 0.5)
		check("freeze leaves soviet infantry alone",
			gs.profile.attack_multiplier(gs.unit_def(sov), "soviet", "freeze"), 1.0)

	# ---- mud flips the same rails
	gs.weather = "mud"
	check("mud drops the exploitation phase",
		_keys(gs, gs.phase_sequence("soviet")).has("exploitation"), false)
	check("mud forbids overrun", gs.profile.overrun_allowed_in_weather("mud"), false)
	check("mud makes a minor river cost 2", gs.profile.edge_cost("minor_river", "mud"), 2.0)
	check("mud allows only one air strike", gs.profile.air_strike_limit("soviet", "mud"), 1)
	check("mud halves motorized attack", _motorized_attack(gs), 0.5)
	gs.weather = "freeze"
	check("freeze restores exploitation",
		_keys(gs, gs.phase_sequence("soviet")).has("exploitation"), true)

	# ---- DG (the Rostov overstack / barrage result)
	gs.weather = "clear"
	if armor != "":
		gs.unit_state[armor]["dg"] = true
		check("DG halves the attack", gs.effective_attack(armor), gs.printed_attack(armor) * 0.5)
		check("DG halves the movement", gs.effective_ma(armor), gs.printed_movement(armor) * 0.5)
		check("DG removes ZOC", gs.has_zoc(armor), false)
		gs.unit_state[armor]["dg"] = false
	gs.weather = "freeze"

	# ---- supply phase: the trace flags every unit of the active side
	gs.active_side = "soviet"
	gs.phase = gs.Phase.SUPPLY
	gs.begin_phase()
	check("supply trace runs over the map", gs.supply_map("soviet").size() > 500, true)
	var flagged := true
	for uid in gs.unit_state:
		if gs.is_alive(uid) and gs.unit_side(uid) == "soviet" \
				and not gs.unit_state[uid].has("oos"):
			flagged = false
	check("supply phase flags supply state", flagged, true)

	# ---- cleanup clears DG for the side that just finished
	if sov != "":
		gs.unit_state[sov]["dg"] = true
		gs.active_side = "soviet"
		gs.phase = gs.Phase.CLEANUP
		gs.begin_phase()
		check("cleanup clears DG", gs.is_dg(sov), false)

	# ---- VP is the german scoreboard: holding Rostov scores, losing it drops
	var score: Dictionary = gs.compute_vp()
	var vp_before := int(score["vp"])
	check("the axis starts scoring Rostov", "Rostov +" in " ".join(score["details"]), true)
	if sov != "":
		for hx in ["45.08", "45.09", "46.08", "46.09", "47.09"]:
			gs.set_control(hx, "soviet")
		var after_vp := int(gs.compute_vp()["vp"])
		check("a soviet capture cuts the axis score", after_vp < vp_before, true)
		check("the detail follows the capture",
			"Rostov +18" in " ".join(gs.compute_vp()["details"]), false)

	# ---- a full game drive: both sides, every phase, until the last turn
	var game = load("res://scripts/core/game_state.gd").new()
	check("second game loads", game.load_work("rostov-41", "2.4"), true)
	var seen := {}
	var turns_seen := {}
	var guard := 0
	while not game.game_over and guard < 300:
		guard += 1
		seen["%s/%s" % [game.active_side, game.phase_key()]] = true
		turns_seen[game.turn] = true
		match game.phase:
			game.Phase.MOVEMENT, game.Phase.EXPLOITATION:
				_play_move(game)
			game.Phase.BARRAGE, game.Phase.PRE_BARRAGE:
				_play_barrage(game)
			game.Phase.COMBAT:
				_play_combat(game)
		game.end_phase()
	check("the game reaches its last turn", game.game_over, true)
	check("the game stops after turn 14", game.turn, 15)
	check("no phase loops forever", guard < 300, true)
	check("both sides move", seen.has("soviet/movement") and seen.has("axis/movement"), true)
	check("both sides fight", seen.has("soviet/combat") and seen.has("axis/combat"), true)
	check("the german pre-barrage is reachable", seen.has("axis/preBarrage"), true)
	check("supply and cleanup run for both sides",
		seen.has("soviet/supply") and seen.has("axis/cleanup"), true)
	check("all four turns are played", [turns_seen.has(11), turns_seen.has(14)], [true, true])
	check("the scenario ends with a verdict", game.vp_summary().begins_with("VP"), true)
	check("turn start is in the full log", game.log_text(true).contains("第 11 回合开始"), true)
	check("last turn start is in the full log", game.log_text(true).contains("第 14 回合开始"), true)
	check("full log outlives the 200-line display",
		game.all_log_lines.size() >= game.log_lines.size(), true)

	print("ALL TURN-FLOW TESTS PASS" if fails == 0 else "%d FAILURES" % fails)
	quit()


func _motorized_attack(gs) -> float:
	for uid in gs.unit_state:
		if gs.is_motorized(uid):
			return gs.profile.attack_multiplier(gs.unit_def(uid), gs.unit_side(uid), "mud")
	return -1.0


func _play_move(gs) -> void:
	for uid in gs.unit_state.keys():
		if gs.unit_side(uid) != gs.active_side or not gs.is_alive(uid):
			continue
		for hx in gs.reachable(uid):
			if gs.move_unit(uid, str(hx)):
				return


func _play_barrage(gs) -> void:
	for uid in gs.unit_state.keys():
		if gs.unit_side(uid) != gs.active_side or not gs.is_alive(uid) or not gs.is_artillery(uid):
			continue
		for hx in gs.barrage_targets(uid):
			if bool(gs.resolve_barrage(uid, str(hx)).get("ok", false)):
				return


func _play_combat(gs) -> void:
	for uid in gs.unit_state.keys():
		if gs.unit_side(uid) != gs.active_side or not gs.is_alive(uid):
			continue
		for hx in gs.combat_targets_for(uid):
			var attackers: Array = gs.attackers_for(str(hx), gs.active_side)
			if not attackers.is_empty():
				if bool(gs.resolve_combat(str(hx), attackers).get("ok", false)):
					return