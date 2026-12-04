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
	check("INS 5.4 places 69 units", st.unit_state.size(), 69)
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
	check("INS has no turn-track geometry yet", track.is_empty(), true)
	check("INS supply gate waits for entry areas", st.profile.supply_rules_ready(), false)
	st.compute_supply("allied")
	var oos := 0
	for uid in st.unit_state:
		if st.unit_side(uid) == "allied" and st.is_oos(uid):
			oos += 1
	check("uncalibrated supply does not mark everyone OOS", oos, 0)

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
