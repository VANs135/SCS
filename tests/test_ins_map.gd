extends SceneTree

## INS 地图/地形数据库接入：图幅 hex_id、跨图幅邻接、初设落位、地形与格边。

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


func _run() -> void:
	var app = load("res://main.tscn").instantiate()
	app.work_id = "it-never-snows"
	app.scenario_id = "5.4"
	app.game_mode = "SOLO"
	app.player_side = "allied"
	root.add_child(app)
	for i in 8:
		await process_frame
	var st = app.state

	check("INS map has 11006 hexes", st.hexes.size(), 11006)
	check("INS terrain DB keeps three terrain types",
		int(st.map["meta"]["terrain_counts"].get("Clear", 0)), 4146)
	check("INS map records its edge contract",
		int(st.map["meta"]["terrain_db"].get("missing_directed_edges", -1)), 0)
	check("INS scenario starts on turn 6", st.turn, 6)
	check("INS first phase is air drop", st.phase_name(), "空降")
	check("INS stacking limit is four", st.profile.stacking_limit(), 4)
	check("INS default scenario is 5.4", st.profile.default_scenario_id, "5.4")

	# Every setup unit lands on a real map hex; B16.35 is a printed edge hex
	# just outside the scanned sheet and must snap to B.16.34.
	var missing := 0
	for uid in st.unit_state:
		var hx := str(st.unit_state[uid].get("hex", ""))
		if not st.hexes.has(hx):
			missing += 1
	check("all INS setup units are on the map", missing, 0)
	check("INS 5.4 places 385 units", st.unit_state.size(), 385)
	check("INS 5.4 allied count", st.unit_state.keys().filter(func(u): return st.unit_side(u) == "allied").size(), 210)
	check("INS 5.4 german count", st.unit_state.keys().filter(func(u): return st.unit_side(u) == "german").size(), 175)
	check("INS 5.4 pending setup resolves", st.unit_state.size() > 69, true)
	var snapped: String = st.profile.normalize_hex("B16.35", st.hexes)
	check("edge hex snaps inside its panel",
		st.hexes.has(snapped) and snapped.begins_with("B."), true)

	# Cross-panel neighbour table and pixel distance replace the col.row formula.
	var nb := HexGrid.neighbors("A.49.6")
	check("panel hex has six neighbours", nb.size(), 6)
	check("neighbour distance is one", HexGrid.distance("A.49.6", str(nb[0])), 1)
	check("neighbour table is directional",
		HexGrid.direction_between("A.49.6", str(nb[0])) != "", true)
	var ring1 := HexGrid.ring("A.49.6", 1)
	check("panel ring returns six hexes", ring1.size(), 6)
	check("panel ring is one hex away", HexGrid.distance("A.49.6", ring1[0]), 1)
	var ring2 := HexGrid.ring("A.49.6", 2)
	check("panel ring two has twelve hexes", ring2.size(), 12)
	check("panel ring two is two hexes away", HexGrid.distance("A.49.6", ring2[0]), 2)

	# A real unit can move: reachable set is built from the edge database.
	var first := ""
	for uid in st.unit_state:
		if st.unit_side(uid) == "allied":
			first = str(uid)
			break
	check("an allied unit exists", first != "", true)
	check("allied unit has movement", st.reachable(first).size() > 0, true)
	check("river costs two MP", st.profile.edge_cost("river", "clear"), 2.0)
	check("sea line is impassable", st.profile.edge_cost("sea_line", "clear") > 1000.0, true)
	check("sea line along a road is passable",
		st.profile.edge_cost("sea_line+road_secondary", "clear"), 0.0)

	var track: Dictionary = st.profile.turn_track()
	check("INS turn track has seventeen turns", int(track.get("turns", 0)), 17)
	check("INS turn track is two rows", int(track.get("rows", 0)), 2)
	check("INS turn track has nine columns", int(track.get("cols", 0)), 9)
	check("INS turn track sits above the map bottom",
		float(track.get("y", 0.0)) + float(track.get("step_y", 0.0)) + float(track.get("cell_h", 0.0)) < 7394.0, true)
	check("INS turn track does not cover printed cells", bool(track.get("reinf_band", true)), false)
	check("track pick finds the first turn",
		BoardView.track_turn_at(track, Vector2(6831.0, 6864.0)), 1)
	check("track pick finds the last turn in row one",
		BoardView.track_turn_at(track, Vector2(8163.0, 6864.0)), 9)
	check("track pick finds the first turn in row two",
		BoardView.track_turn_at(track, Vector2(6831.0, 6994.0)), 10)
	check("track pick finds the last turn",
		BoardView.track_turn_at(track, Vector2(7996.5, 6994.0)), 17)
	check("track pick ignores the printed gap",
		BoardView.track_turn_at(track, Vector2(6914.0, 6864.0)), 0)

	var areas: Dictionary = st.entry_areas
	check("INS has eleven calibrated entry areas", areas.size(), 11)
	check("Entry Area A is the Allied south edge", str(areas.get("A", {}).get("side", "")), "allied")
	check("Entry Areas C-L are German", str(areas.get("C", {}).get("side", "")), "german")
	check("Entry Area B is still missing", areas.has("B"), false)
	var bad_areas := 0
	for letter in areas:
		for hx in areas[letter].get("hexes", []):
			if not st.hexes.has(str(hx)):
				bad_areas += 1
	check("entry area hexes exist on the map", bad_areas, 0)
	check("INS supply gate waits for entry areas", st.profile.supply_rules_ready("allied"), false)
	st.compute_supply("allied")
	var oos := 0
	for uid in st.unit_state:
		if st.unit_side(uid) == "allied" and st.is_oos(uid):
			oos += 1
	check("uncalibrated supply does not mark everyone OOS", oos, 0)
	check("German edge supply is calibrated", st.profile.supply_rules_ready("german"), true)
	check("German supply has edge sources", st.profile.supply_sources(st.hexes, "german").size() > 0, true)
	check("full hex bridge stacks one", st._stack_limit_at("A.49.7", "german"), 1)
	check("normal hex stacks four", st._stack_limit_at("A.49.6", "german"), 4)
	check("Entry Area A exempts Allied stacking", st._stack_limit_at("E_Bot.1.13", "allied"), 999)
	check("Entry Area A does not exempt Germans", st._stack_limit_at("E_Bot.1.13", "german"), 4)
	st.compute_supply("german")
	var german_oos := 0
	for uid in st.unit_state:
		if st.unit_side(uid) == "german" and st.is_oos(uid):
			german_oos += 1
	print("INFO  German OOS at setup: ", german_oos, " / ", st.hex_units_side("A.49.6", "german").size())
	# Cleanup overstack must tolerate empty hexes; scanning all 11k cells used
	# to index ids[0] before checking the array was empty.
	st.apply_overstack("allied", "cleanup")
	check("cleanup overstack tolerates empty hexes", true, true)

	# Camera clamp: focusing a bridge near the map edge must not expose a dead
	# band beyond the map. The map should cover the whole board rectangle.
	var b: BoardView = app.board
	b.size = Vector2(896, 414)
	b._recalc_fit()
	b.zoom = 3.2
	b.focus_hex("A.49.6")
	var tl: Vector2 = b.map_to_screen(Vector2.ZERO)
	var br: Vector2 = b.map_to_screen(b._logical_size())
	check("camera keeps map under the left edge", tl.x <= 1.0, true)
	check("camera keeps map under the right edge", br.x >= b.size.x - 1.0, true)
	check("camera keeps map under the top edge", tl.y <= 1.0, true)
	check("camera keeps map under the bottom edge", br.y >= b.size.y - 1.0, true)

	print("INS MAP ", "ALL PASS" if fails == 0 else "%d FAIL" % fails)
	quit()
