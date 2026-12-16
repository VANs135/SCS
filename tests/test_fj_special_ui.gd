extends SceneTree
## 5-08 §§1.10, 3.3–3.7. Only private fixtures specify water or land.

var failures := 0
var app
var g: GameState


func _init() -> void:
	call_deferred("_run")


func check(label: String, actual: Variant, expected: Variant) -> void:
	if actual == expected:
		print("PASS ", label)
	else:
		failures += 1
		print("FAIL ", label, " got=", actual, " expected=", expected)


func _run() -> void:
	for sid in ["5.1", "5.2"]:
		var smaller := GameState.new()
		check("load " + sid, smaller.load_work("fallschirmjaeger", sid, 14), true)
		check(sid + " does not set up the reserve", smaller.unit_state.has("fj-gold"), false)
	var home = load("res://home.tscn").instantiate()
	root.add_child(home)
	await process_frame
	home.mode_name = "SOLO"
	home._start_game("fallschirmjaeger", "5.3")
	await process_frame
	app = home.get_node("Main")
	g = app.state
	g.active_side = "allied"
	g.phase = GameState.Phase.MOVEMENT
	g.begin_phase()
	_gold()
	await _fleet()
	_naval_arrivals()
	_captures()
	_shore_combat()
	home.queue_free()
	await process_frame
	await process_frame
	print("FJ SPECIAL UI fails=", failures)
	quit(int(failures > 0))


func _face(uid: String, back: bool) -> bool:
	var file := str(g.unit_def(uid)["back_image" if back else "image"]).get_file().get_basename()
	var tex = app.counters.get(file)
	return tex != null and app.board._unit_texture(uid) == tex \
		and app.panel._counter_texture(uid) == tex and app._counter_texture(uid) == tex


func _gold() -> void:
	var hx: String = g.unit_state["fj-gold"].hex
	check("gold in the Rotterdam bank", [hx, _face("fj-gold", false)], ["32.18", true])
	app._select_hex(hx, true)
	check("gold is visible without immobilizing the stack", [app.stack_all.has("fj-gold"),
		app.selected_units.has("fj-gold"), app.board.range_hexes.is_empty()], [true, false, false])
	var carrier: String = app.selected_unit
	var index: int = app._work_rule_actions.find_custom(func(a): return a.id == "gold")
	check("load action accessible on the initial company", index >= 0, true)
	if index < 0:
		return
	app._on_rule_action(index)
	check("loading focuses the carrier and leaves it mobile", [app.selected_units,
		g.profile.special_units.moves_gold(carrier), app.board.range_hexes.is_empty()], [[carrier], true, false])
	app._on_rule_action(app._work_rule_actions.find_custom(func(a): return a.id == "gold"))
	check("unloading is available", g.profile.special_units.moves_gold(carrier), false)


func _fleet() -> void:
	for uid in ["C034", "C025", "C026", "C028", "C027"]:
		var hx: String = g.unit_state[uid].hex
		app._select_hex(hx, true)
		check(uid + " remains in the tray beside ground troops", [app.stack_all.has(uid),
			app.selected_units.has(uid)], [true, false])
		app.panel.unit_pressed.emit(uid)
		var reach := g.reachable(uid)
		check(uid + " one click selects the full sailing range", [app.selected_units,
			app.board.range_hexes.size()], [[uid], reach.size()])
		var targets := reach.keys().filter(func(h): return h != hx)
		check(uid + " only sails to database water", targets.all(func(h):
			return g.profile._ship_water(g, h) and g.profile.in_play_area(h)), true)
		if not targets.is_empty():
			await app._walk_to(targets[0], true)
			check(uid + " moves from the panel via the board", g.unit_state[uid].hex, targets[0])
	g._step_loss_unit("C025")
	check("damaged ship shows its back", _face("C025", true), true)


func _naval_arrivals() -> void:
	g.unit_state.clear()
	g.invalidate_zoc()
	for batch in g.due_reinforcements:
		if not batch.has("entryZone"):
			continue
		g.turn = batch.turn
		var index := g.due_reinforcements.find(batch)
		var ids: Array = batch.units.map(func(row): return row.unitId)
		var entries := g.reinforcement_place_hexes(index, ids)
		check("ship entry options come from current North Sea water on turn %d" % g.turn,
			not entries.is_empty() and entries.all(func(h): return g.profile._ship_water(g, h)), true)
		if entries.is_empty():
			continue
		if ids == ["C022"]:
			# §3.4a：弹药船第 9 回合只能进 8.28 或 15.35。
			check("3.4a the munitions ship may only berth at 8.28 or 15.35", entries, ["8.28", "15.35"])
		var entry: String = entries[0]
		check("every ship in the batch arrives on turn %d" % g.turn,
			g.place_reinforcement_units(index, entry, ids).placed, ids.size())
		check("ships do not consume stacking capacity", g.stack_count(entry, "allied"), 0)
		for id in ids:
			check(id + " can sail and is supplied", g.reachable(id).size() > 1 and g.profile.unit_in_supply(g, id), true)
	g.turn = 10
	g._place_unit("C022", g.scenario.resupplyShip.ports[0], false)
	g.profile.special_units.unload_resupply_ship()
	check("off-loaded ship flips without damage and remains in port",
		[_face("C022", true), g.is_step_lost("C022"), g.effective_ma("C022")], [true, false, 0.0])
	# §3.3c: pick a removal roll and a survival roll for two ships still in play.
	g.unit_state.clear()
	g._place_unit("C025", "55.32", false)
	g._place_unit("C026", "55.32", false)
	var probe := RandomNumberGenerator.new()
	for n in range(1, 100):
		probe.seed = n
		if probe.randi_range(1, 6) <= 2 and probe.randi_range(1, 6) > 2:
			g.set_seed(n)
			break
	g.turn = 2
	g.profile.special_units.ship_withdrawals()
	check("no ship withdrawal before turn 3", g.unit_state.C025.hex, "55.32")
	g.turn = 3
	g.profile.special_units.ship_withdrawals()
	var after_roll := g.rng.state
	g.profile.special_units.ship_withdrawals()
	check("one withdrawal check per ship and turn", [g.unit_state.C025.hex, g.unit_state.C026.hex,
		g.rng.state], ["", "55.32", after_roll])


func _captures() -> void:
	for uid in ["C023", "C024", "C029", "C229", "C230"]:
		g.unit_state.clear()
		var guard := "C290" if g.unit_side(uid) == "allied" else "C106"
		g.active_side = g.unit_side(guard)
		g._place_unit(uid, "9.21", false)
		g._place_unit(guard, "9.21", false)
		g.profile.special_units.capture_in_advance(guard, "9.21")
		check(uid + " displays POW side without losing a step", [_face(uid, true),
			g.is_step_lost(uid), g.unit_side(uid)], [true, false, g.active_side])
		app._select_hex("9.21", true)
		check(uid + " does not block guard movement", [app.stack_all.has(uid), app.selected_units], [true, [guard]])
		g.eliminate_unit(guard)
		g.profile.on_player_turn_end(g, g.active_side)
		check(uid + " returns to front on escape", [_face(uid, false), g.profile.special_units.is_pow(uid)],
			[true, false])


func _shore_combat() -> void:
	g.unit_state.clear()
	g.hexes = g.hexes.duplicate()
	for hx in ["9.20", "9.21", "9.22"]:
		g.hexes[hx] = g.hexes[hx].duplicate()
		g.hexes[hx].merge({"terrains": ["Open"], "hexsides": {}, "partial_water": true}, true)
	g.hexes["9.21"].merge({"hexsides": {"N": "major_river"}}, true)
	g.hexes["9.22"].merge({"hexsides": {"S": "major_river"}}, true)
	g.active_side = "axis"
	g.phase = GameState.Phase.COMBAT
	g._place_unit("C290", "9.20", false)
	g._place_unit("C100", "9.21", false)
	var ground := g.defense_strength("9.21")
	g._place_unit("C222", "9.21", false)
	g.invalidate_zoc()
	check("ships neither defend nor absorb ground losses nor retreat",
		[g.defense_strength("9.21"), g.loss_capacity("C222"), g.combat_retreat_units(["C100", "C222"])],
		[ground, 0, ["C100"]])
	g.unit_state.erase("C100")
	g.defended_hexes["9.21"] = true
	check("remaining ship is not a target and cannot prevent ground advance",
		[g.can_attack_from("C290", "9.21"), g.combat_allows_advance("9.21", ["C290"])], [false, true])
	g.active_side = "allied"
	g.phase = GameState.Phase.MOVEMENT
	g.unit_state.C222.dg = true
	g.invalidate_zoc()
	check("disorganized ship can still sail", g.move_unit("C222", "9.22"), true)
	check("disorganized ship has neither AA nor barrage",
		[g.profile.fire_support.aa_units("allied").has("C222"), g.effective_barrage("C222")], [false, 0])
	g.phase = GameState.Phase.EXPLOITATION
	check("ships cannot sail in exploitation", g.reachable("C222"), {})
	g.unit_state.C222.dg = false
	g.phase = GameState.Phase.BARRAGE
	g.begin_phase()
	var fire = g.profile.fire_support
	check("ship can allocate AA at printed range", fire.aa_units("allied").has("C222") \
		and fire.aa_reaches("C222", "9.20"), true)
	check("restored naval gun can fire", g.resolve_barrage("C222", "9.20").get("ok"), true)
	g._place_unit("C044", "9.20", false)
	check("ground barrage does not offer a ship-only hex", g.barrage_targets("C044").has("9.22"), false)
	fire.barrage_hex("axis", 6, "9.22", false)
	check("ground barrage cannot hit ship", g.is_dg("C222"), false)
	fire.barrage_hex("axis", 6, "9.22", true)
	check("air barrage can hit ship", g.is_dg("C222"), true)
