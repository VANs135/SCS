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
		int(st.map["meta"]["terrain_counts"].get("Clear", 0)), 3448)
	check("INS terrain DB Polder count", int(st.map["meta"]["terrain_counts"].get("Polder", 0)), 5910)
	check("INS terrain DB Woods count", int(st.map["meta"]["terrain_counts"].get("Woods", 0)), 1648)
	check("INS settlement tokens follow settle_level/city_level",
		int(st.map["meta"]["terrain_settlements"].get("Village", 0)), 269)
	check("INS city tokens follow settle_level/city_level",
		int(st.map["meta"]["terrain_settlements"].get("City", 0)), 122)
	# 2026-12-13 user map-db update: B.22.33 is the added city hex.
	check("B.22.33 is City", str(st.hexes["B.22.33"].get("city_level", "")), "City")
	# 2026-12-19 源库改用 settle_level 的新写法后，E_Bot.24.15 等 44 格城市须进图。
	check("E_Bot.24.15 is City from settle_level",
		bool(st.hexes["E_Bot.24.15"].get("city_hex", false))
		and str(st.hexes["E_Bot.24.15"].get("city_level", "")) == "City", true)
	check("E_Bot.24.15 is City terrain", (st.terrain_names("E_Bot.24.15") as Array).has("City"), true)
	var b1227: Dictionary = st.hexes["B.12.27"].get("hexsides", {})
	var b1226: Dictionary = st.hexes["B.12.26"].get("hexsides", {})
	var b1327: Dictionary = st.hexes["B.13.27"].get("hexsides", {})
	check("B.12.27 has no road/rail sides", b1227.is_empty(), true)
	check("B.12.26 NE is road+rail", str(b1226.get("NE", "")), "road_secondary+railroad")
	check("B.13.27 SW is road+rail", str(b1327.get("SW", "")), "road_secondary+railroad")
	check("B.13.27 NW road removed", b1327.has("NW"), false)
	check("INS map records its edge contract",
		int(st.map["meta"]["terrain_db"].get("missing_directed_edges", -1)), 0)
	check("INS scenario starts on turn 6", st.turn, 6)
	check("INS stacking limit is four", st.profile.stacking_limit(), 4)
	check("INS default scenario is 5.4", st.profile.default_scenario_id, "5.4")

	# Set Up Notes: 5.4 opens in a real setup stage. The 66 fixed-hex units and
	# the 322 units in setup groups are all printed on the map at their anchor
	# hexes; the player may click a group and move it inside the radius.
	check("INS 5.4 opens in setup", st.setup_active, true)
	check("INS setup starts with the Germans", st.setup_side, "german")
	check("INS 5.4 setup has 76 merged groups", st.setup_group_count(), 76)
	# 数量按 12-14 校对过的源库 + B6 落地：66 枚固定格（含按原文补回的 INS-0605）
	# + 318 枚可调 + 4 个「随 1 CW Abn Div 摆放」的 AT 排 = 388（盟军 212 / 德军 176）。
	check("INS 5.4 setup has 322 player-adjustable units", st.setup_total_units, 322)
	check("INS 5.4 anchors all setup units on load", st.setup_placed_units, 322)
	check("INS 5.4 fixed plus anchored setup places 388 units", st.unit_state.size(), 388)
	check("INS 5.4 German setup groups", st.setup_group_count("german"), 38)
	check("INS 5.4 Allied setup groups", st.setup_group_count("allied"), 38)
	check("INS setup starts with every group still at its anchor",
		st.setup_remaining_groups("german"), 0)
	check("INS setup has not moved any unit yet", st.setup_moved_units("german"), 0)
	check("no counter is selected before opening a stack", str(st.setup_selected_unit), "")

	var first_group: Dictionary = st.setup_selected_group()
	check("a setup group is selected by default", first_group.is_empty(), false)
	var first_anchor := str(first_group.get("anchor", ""))
	var first_radius := int(first_group.get("radius", 0))
	var first_candidates: Array = st.setup_candidates()
	check("setup candidates are the anchor plus its rings", first_candidates.size(), 7)
	var outside := 0
	for hx in first_candidates:
		if HexGrid.distance(first_anchor, str(hx)) > first_radius:
			outside += 1
	check("all setup candidates stay inside w/i radius", outside, 0)
	check("anchor is a setup candidate", first_candidates.has(first_anchor), true)
	var first_ids: Array = first_group.get("unit_ids", [])
	var first_unit := str(first_ids[0])
	check("a counter cannot be placed before it is selected",
		bool(st.setup_place_selected(str(first_candidates[0])).get("ok", true)), false)
	check("selecting a counter works", st.setup_select_unit(first_unit), true)
	check("the selected counter has its own candidate set",
		st.setup_candidates(-1, first_unit).size(), first_candidates.size())
	var anchored := 0
	for uid in first_ids:
		if str(st.unit_state[uid].get("hex", "")) == first_anchor:
			anchored += 1
	check("a w/i group starts on its printed anchor", anchored, first_ids.size())

	# One printed entry gives alternatives (`B19.33, B20.31, or B22.30`);
	# the candidates must union all three radii, not just the first anchor.
	var multi: Dictionary = {}
	for g in st.setup_groups:
		if bool(g.get("with_formation", false)):
			continue
		if (g.get("anchors", []) as Array).size() > 1:
			multi = g
			break
	check("multi-anchor setup group exists", multi.is_empty(), false)
	if not multi.is_empty():
		check("multi-anchor group keeps three anchors",
			(multi.get("anchors", []) as Array).size(), 3)
		var multi_candidates: Array = st.setup_candidates(int(multi.get("index", -1)))
		var hit := 0
		for a in multi.get("anchors", []):
			if multi_candidates.has(str(a)):
				hit += 1
		check("highlight unions every anchor radius", hit, 3)

	# Printed `on road` entries may only use hexes the road enters, except the
	# printed anchor the group already occupies (it can be the reference hex and
	# is one-way: the group may leave it, not return).
	var road_group: Dictionary = {}
	for g in st.setup_groups:
		if bool(g.get("on_road", false)):
			road_group = g
			break
	check("on-road setup group exists", road_group.is_empty(), false)
	if not road_group.is_empty():
		var off_road := 0
		var road_anchor := str(road_group.get("hex", ""))
		for hx in st.setup_candidates(int(road_group.get("index", -1))):
			if str(hx) == road_anchor:
				continue
			if not st._hex_has_road(str(hx)):
				off_road += 1
		check("on-road candidates stay on the road except the printed anchor", off_road, 0)

	# Clicking a highlighted hex moves only the selected counter, even if that
	# overstacks the destination (the scenario accepts initial overstacking).
	# The rest of the group stays on the anchor.
	var move_target := ""
	for hx in st.setup_candidates(-1, first_unit):
		if str(hx) != first_anchor:
			move_target = str(hx)
			break
	check("a counter has a hex to move to", move_target != "", true)
	var moved_result: Dictionary = st.setup_place_selected(move_target)
	check("first setup counter moves", bool(moved_result.get("ok", false)), true)
	check("the moved counter is the selected one", str(moved_result.get("unit", "")), first_unit)
	check("the selected counter stays selected for another move",
		str(st.setup_selected_unit), first_unit)
	var same_hex := 0
	for uid in first_ids:
		if str(st.unit_state[uid].get("hex", "")) == move_target:
			same_hex += 1
	check("only the selected counter moves", same_hex, 1)
	check("the rest of the group stays on its anchor",
		str(st.unit_state[str(first_ids[1])].get("hex", "")), first_anchor)
	check("the group anchor does not move with the counter",
		str(first_group.get("hex", "")), first_anchor)
	check("the group counts one moved counter", st.setup_group_moved_units(first_group), 1)
	check("the side counts one moved counter", st.setup_moved_units("german"), 1)

	# A second counter can be selected and moved independently; this must not
	# drag the first one along.
	var second_unit := str(first_ids[1])
	check("second counter selects", st.setup_select_unit(second_unit), true)
	var second_target := ""
	for hx in st.setup_candidates(-1, second_unit):
		if str(hx) != first_anchor and str(hx) != move_target:
			second_target = str(hx)
			break
	check("second counter has a different hex", second_target != "", true)
	var second_result: Dictionary = st.setup_place_selected(second_target)
	check("second setup counter moves", bool(second_result.get("ok", false)), true)
	check("first counter keeps its own hex",
		str(st.unit_state[first_unit].get("hex", "")), move_target)
	check("second counter occupies its own hex",
		str(st.unit_state[second_unit].get("hex", "")), second_target)
	check("the group counts two moved counters", st.setup_group_moved_units(first_group), 2)
	check("anchor placement was already complete", st.setup_placed_units, 322)

	# Fill the rest deterministically, as the AI side and tests do. The two
	# adjusted counters are left alone; every other counter is spread off its
	# anchor.
	var auto_moved: int = st.setup_auto_all()
	check("setup auto-fill moves the remaining anchored units", auto_moved, 322 - 2)
	check("setup stage ends after both sides confirm", st.setup_active, false)
	check("INS first phase after setup is air drop", st.phase_name(), "空降")

	# Every setup unit lands on a real map hex; B16.35 is a printed edge hex
	# just outside the scanned sheet and must snap to B.16.34.
	var missing := 0
	for uid in st.unit_state:
		var hx := str(st.unit_state[uid].get("hex", ""))
		if not st.hexes.has(hx):
			missing += 1
	check("all INS setup units are on the map", missing, 0)
	check("INS 5.4 places 388 units", st.unit_state.size(), 388)
	check("INS 5.4 allied count", st.unit_state.keys().filter(func(u): return st.unit_side(u) == "allied").size(), 212)
	check("INS 5.4 german count", st.unit_state.keys().filter(func(u): return st.unit_side(u) == "german").size(), 176)
	check("INS 5.4 pending setup resolves", st.setup_total_units, 322)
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
	check("DUKW river costs one MP",
		st.profile.edge_cost("river", "clear", {"capabilities": ["dukw_capable"]}), 1.0)
	check("sea line is impassable", st.profile.edge_cost("sea_line", "clear") > 1000.0, true)
	check("DUKW sea line costs three MP",
		st.profile.edge_cost("sea_line", "clear", {"capabilities": ["dukw_capable"]}), 3.0)
	check("sea line along a road is passable",
		st.profile.edge_cost("sea_line+road_secondary", "clear"), 0.0)
	check("a light bridge blocks armor",
		st.profile.edge_cost("bridge+sea_line+light_bridge+road_secondary", "clear",
			{"class": "armor", "armor_oval": true}) > 1000.0, true)
	check("a light bridge passes armor-class without oval",
		st.profile.edge_cost("bridge+sea_line+light_bridge+road_secondary", "clear",
			{"class": "armor"}), 0.0)
	check("a light bridge passes infantry",
		st.profile.edge_cost("bridge+sea_line+light_bridge+road_secondary", "clear",
			{"class": "infantry"}), 0.0)
	check("a ferry crossing is free",
		st.profile.edge_cost("sea_line+ferry", "clear"), 0.0)
	check("a ferry cannot support an attack",
		st.profile.can_attack_across_edge("sea_line+ferry", "clear"), false)
	var sea_edges := 0
	var sea_bridges := 0
	var sea_ferries := 0
	var light_bridges := 0
	for hx in st.hexes:
		for kind in st.hexes[hx].get("hexsides", {}).values():
			var k := str(kind).to_lower()
			if k.contains("sea_line"):
				sea_edges += 1
				if k.contains("bridge"):
					sea_bridges += 1
				if k.contains("ferry"):
					sea_ferries += 1
				if k.contains("light_bridge"):
					light_bridges += 1
	check("map keeps sea-line hexsides", sea_edges > 0, true)
	check("map keeps bridges over sea lines", sea_bridges > 0, true)
	check("hexsides carry no ferry token", sea_ferries, 0)
	check("map keeps light bridges over sea lines", light_bridges > 0, true)
	check("the work data pack carries 13 ferry links",
		st.profile._ferry_records.size(), 13)
	var ferry_probe := str(st.unit_state.keys()[0])
	var old_phase: int = st.phase
	st.phase = GameState.Phase.MOVEMENT
	check("a two-hex-centre ferry link is recognised",
		st.profile.is_ferry_crossing(st, "A.18.21", "A.20.22"), true)
	check("a non-adjacent ferry crossing costs no MP",
		st.step_cost(ferry_probe, "A.18.21", "A.20.22"), 0.0)
	check("a non-adjacent ferry is offered as a movement link",
		st.profile.extra_movement_links(st, ferry_probe, "A.18.21").has("A.20.22"), true)
	st.phase = old_phase
	check("Polder costs a low-MA unit two MP",
		st.profile.terrain_mp(st.tec, "Polder", "clear", false, {"movement": 6}), 2.0)
	check("Polder costs a high-MA non-DUKW unit five MP",
		st.profile.terrain_mp(st.tec, "Polder", "clear", false, {"movement": 8}), 5.0)
	check("Polder costs a high-MA DUKW unit two MP",
		st.profile.terrain_mp(st.tec, "Polder", "clear", false,
			{"movement": 12, "capabilities": ["dukw_capable"]}), 2.0)
	var polder_air: Dictionary = st.profile._air_drop_levels(st, "E_Top.1.22")
	check("Polder uses air-drop level 1",
		int(polder_air.get("level", -1)), 1)
	var polder_woods_air: Dictionary = st.profile._air_drop_levels(st, "E_Top.3.17")
	check("Polder+Woods uses worst air-drop level 2",
		int(polder_woods_air.get("level", -1)), 2)
	check("Polder+Woods denies overrun",
		st.overrun_allowed_hx("E_Top.3.17"), false)
	check("Polder+Woods keeps Woods barrage -1",
		st.terrain_barrage_mod("E_Top.3.17"), -1)
	var village_air: Dictionary = st.profile._air_drop_levels(st, "E_Top.2.23")
	check("Village uses Village or Fort air-drop level 2",
		int(village_air.get("level", -1)), 2)
	var road_a := ""
	var road_b := ""
	var side: String = str(st.unit_side(first))
	for hx in st.hexes:
		for road_nb in st.hexes[hx].get("road_nb", []):
			var target := str(road_nb)
			if st.road_kind(str(hx), target) == "":
				continue
			if st.profile.edge_cost(str(st.edge_kind(str(hx), target)), "clear") > 0.0:
				continue
			if st.is_enemy_zoc(target, side):
				continue
			road_a = str(hx)
			road_b = target
			break
		if road_a != "":
			break
	check("a road edge exists", road_a != "", true)
	if road_a != "":
		check("a primary/secondary road step costs half MP",
			st.step_cost(first, road_a, road_b), 0.5)

	# A hexside carrying both a road and a railroad must still offer the road
	# rate: 1.3b says railroads are not roads.
	var dual_kind := ""
	for hx in st.hexes:
		for d in st.hexes[hx].get("hexsides", {}):
			var kind := str(st.hexes[hx]["hexsides"][d]).to_lower()
			if kind.contains("road_") and kind.contains("railroad"):
				var dirs := ["N", "NE", "SE", "S", "SW", "NW"]
				var idx := dirs.find(str(d))
				var edge_nb = st.hexes[hx].get("nb", [])
				if idx >= 0 and idx < edge_nb.size() and str(edge_nb[idx]) != "":
					dual_kind = st.road_kind(str(hx), str(edge_nb[idx]))
					break
		if dual_kind != "":
			break
	check("a shared road/rail edge is a road", dual_kind, "Road")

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
	check("INS has twelve calibrated entry areas", areas.size(), 12)
	check("Entry Area A is the Allied south edge", str(areas.get("A", {}).get("side", "")), "allied")
	check("Entry Areas C-L are German", str(areas.get("C", {}).get("side", "")), "german")
	check("Entry Area B is calibrated", areas.has("B"), true)
	check("Entry Area B uses the three user-marked hexes",
		areas.get("B", {}).get("hexes", []),
		["E_Top.49.37", "E_Top.51.37", "E_Top.53.37"])
	check("Entry Area B is no longer inferred",
		bool(areas.get("B", {}).get("inferred", false)), false)
	var bad_areas := 0
	for letter in areas:
		for hx in areas[letter].get("hexes", []):
			if not st.hexes.has(str(hx)):
				bad_areas += 1
	check("entry area hexes exist on the map", bad_areas, 0)
	check("INS Allied supply is calibrated", st.profile.supply_rules_ready("allied"), true)
	st.compute_supply("allied")
	var oos_1abn := 0
	var oos_other_air := 0
	var oos_wrong := 0
	for uid in st.unit_state:
		if st.unit_side(uid) == "allied" and st.is_oos(uid):
			if str(st.unit_def(uid).get("division", "")) == "1st British Airborne Division":
				oos_1abn += 1
			elif st.profile._is_airborne(st.unit_def(uid)):
				oos_other_air += 1
			else:
				oos_wrong += 1
	# 1.8：会师前空降师只能吃自家 DZ/LZ，所以被隔在 DZ 迹线之外的空降单位
	# 也该断补（5.4 开局是 82nd 那枚 A.22.1，马斯河以北、DZ 迹线被桥断着）。
	check("no non-airborne allied unit is out of supply at setup", oos_wrong, 0)
	check("only one extra airborne unit is cut off (82nd at A.22.1)", oos_other_air, 1)
	check("1st Airborne starts out of supply", oos_1abn > 0, true)
	check("Polish DZ supply reaches Arnhem", st.profile._airborne_map_for(st, ["A.45.5"]).has("A.49.6"), true)
	check("XXX Corps starts short of Arnhem", st.profile._xxx_corps_map(st).has("A.49.6"), false)
	check("German edge supply is calibrated", st.profile.supply_rules_ready("german"), true)
	check("German supply has edge sources", st.profile.supply_sources(st.hexes, "german").size() > 0, true)
	check("German ammo starts at thirty", st.ammo_points("AMMO-GER"), 30)
	check("1st Airborne ammo starts at eight", st.ammo_points("AMMO-1ABN"), 8)
	check("XXX Corps ammo is unlimited", st.ammo_points("AMMO-XXX-UNLIM"), -1)
	check("initial Arnhem VP is zero of one", int(st.compute_vp().get("vp", -1)), 0)
	if st.unit_state.has("INS-0045"):
		check("German yellow artillery can fire", st.ammo_can_fire("INS-0045"), true)
		check("firing spends one German ammo", st.consume_ammo("INS-0045"), true)
		check("German ammo after one shot", st.ammo_points("AMMO-GER"), 29)
	# 原文 5.4 盟军初设（INS_Rules_v1.1 第 9 页）：
	#   A49.06: 1 Para Bde (A/2 Abn Co)
	#   Setup with 1 CW Abn Div except A49.06: 1 CW Para Bde (1 CW AT Plt),
	#   4 CW Para Bde (1, 2 CW AT Plt), 1 Pol Abn Bde (AT Pol AT Co)
	# 即阿纳姆只印了 A/2 一枚；四个 AT 排随 1 CW Abn Div 摆放，并明确排除 A49.06。
	var arnhem_ids: Array = st.hex_units_side("A.49.6", "allied")
	check("5.4 Arnhem holds the single printed unit", arnhem_ids.size(), 1)
	check("the printed Arnhem unit is A/2 of 1 Para Bde",
		str(st.unit_state.get("INS-0622", {}).get("hex", "")), "A.49.6")
	for uid in ["INS-0617", "INS-0629", "INS-0630", "INS-0670"]:
		check("%s is not set up in Arnhem (except A49.06)" % uid,
			str(st.unit_state.get(uid, {}).get("hex", "")) != "A.49.6", true)
	var drop: Dictionary = st.resolve_air_drop("INS-0670", "A.45.5", 1, 2, 1)
	check("air drop resolves", drop.get("ok", false) == true, true)
	check("air drop scatters one hex", int(drop.get("steps", -1)), 1)
	check("air drop lands on the map", st.hexes.has(str(drop.get("landing", ""))), true)
	# 1.3a：空降取「Terrain Level 最差」的那一层。A.49.6 是 Clear+City（0 与 2），
	# 按旧逻辑读 cell["terrain"]="Clear" 就漏掉了城区的 2。
	drop = st.resolve_air_drop("INS-0670", "A.49.6", 1, 0, 1)
	check("city hex air drop uses the worst terrain level (2)",
		int(drop.get("terrain_level", -1)), 2)
	check("worst terrain level costs a step on a roll of 1",
		int(drop.get("step_losses", -1)), 2)  # 城区 1 步 + 开局 EZOC 1 步
	# 1.13：Enclosed 格（阿纳姆浮桥建成前的 A.49.7）里的空投单位直接消灭。
	if st.is_enclosed_hex("A.49.7"):
		drop = st.resolve_air_drop("INS-0670", "A.49.7", 1, 0, 6)
		check("air drop into an enclosed hex is destroyed",
			bool(drop.get("destroyed", false)), true)
		check("the enclosed drop unit is gone", st.is_alive("INS-0670"), false)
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
	check("camera keeps map under the left edge", tl.x <= b.size.x * 0.5, true)
	check("camera keeps map under the right edge", br.x >= b.size.x * 0.5, true)
	check("camera keeps map under the top edge", tl.y <= b.size.y * 0.5, true)
	check("camera keeps map under the bottom edge", br.y >= b.size.y * 0.5, true)

	# 4.0 is a live trace, not a static road map: with the German blockers
	# removed it must open, and an airborne unit in Arnhem then scores 1/1.
	for uid in st.unit_state:
		if st.unit_side(uid) == "german":
			st.unit_state[uid]["hex"] = ""
	st.invalidate_zoc()
	# 1.8a：桥还摆在 Prepared 面时，XXX 的指定路线不能跨它 —— 德军清空也不通。
	check("XXX trace still blocked by a prepared bridge",
		st.profile._xxx_trace_to(st, "A.49.6"), false)
	# 把 Prepared 标记拿掉（模拟桥上没有 Prepared 面可跨），同一条路线应当恢复。
	st.bridges.clear()
	check("XXX Corps trace opens when no prepared bridge sits on it",
		st.profile._xxx_trace_to(st, "A.49.6"), true)
	check("Arnhem objective scores when supplied",
		int(st.compute_vp().get("vp", 0)), 1)

	# APP9 注 (b)：Woods 的 -1 只给炮兵弹幕，空袭不扣；村/城的正修正照用。
	check("woods penalise artillery barrages", st.terrain_barrage_mod("A.52.13"), -1)
	check("1.3a neutral terrain does not override woods",
		st.profile.hex_barrage_mod(["Clear", "Woods", "Railroad"], st.tec), -1)
	check("1.3a village takes precedence over woods",
		st.profile.hex_barrage_mod(["Woods", "Village or Fort"], st.tec), 1)
	check("air strikes ignore the woods -1",
		int(st.profile.air_strike_barrage_mod("A.52.13", -1)), 0)
	check("air strikes keep the city +2",
		int(st.profile.air_strike_barrage_mod("A.49.6", 2)), 2)

	# 4.0 说的是「city of Arnhem」，城是 A.49.6 起沿城格连成的一片：空降单位站在
	# A.49.8 也算；全部撤出城区（A.50.6 以外的非城格）就不算。
	var arn_city: Array = st.profile._arnhem_city_hexes(st)
	check("Arnhem city is a multi-hex block", arn_city.size() >= 7, true)
	check("A.49.8 is inside Arnhem city", arn_city.has("A.49.8"), true)
	var arn_air := ""
	for uid in st.hex_units_side("A.49.6", "allied"):
		if st.profile._is_airborne(st.unit_def(uid)):
			arn_air = uid
			break
	if arn_air != "":
		st.unit_state[arn_air]["hex"] = "A.49.8"
		st.state_revision += 1
		check("an airborne unit elsewhere in Arnhem city still scores",
			int(st.compute_vp().get("vp", 0)), 1)
		for hx in arn_city:
			for uid in st.hex_units_side(str(hx), "allied"):
				if st.profile._is_airborne(st.unit_def(uid)):
					st.unit_state[uid]["hex"] = "A.54.20"
		st.state_revision += 1
		check("no airborne unit left in Arnhem city => no score",
			int(st.compute_vp().get("vp", 0)), 0)

	# INS 1.14: a Ferry crossing is free but the unit may not move again that
	# phase. The far bank is reachable, and `move_unit()` spends the remaining MA.
	var ferry_mover := ""
	for uid in st.unit_state:
		if st.unit_side(uid) == "allied" and not st.is_artillery(uid) \
				and st.printed_movement(uid) >= 4:
			ferry_mover = str(uid)
			break
	check("a ferry-capable unit exists", ferry_mover != "", true)
	if ferry_mover != "":
		st.unit_state[ferry_mover]["hex"] = "A.1.21"
		st.unit_state[ferry_mover]["mp_spent"] = 0.0
		st.unit_state[ferry_mover]["moved"] = false
		st.active_side = "allied"
		st.phase = GameState.Phase.MOVEMENT
		st.begin_phase()
		check("ferry far bank is reachable",
			st.reachable(ferry_mover).has("A.2.21"), true)
		check("ferry move succeeds", st.move_unit(ferry_mover, "A.2.21"), true)
		check("ferry ends movement at the far bank",
			st.unit_state[ferry_mover]["mp_spent"], st.effective_ma(ferry_mover))

		var ferry_second := ""
		for uid in st.unit_state:
			if str(uid) != ferry_mover and st.unit_side(uid) == "allied" \
					and not st.is_artillery(uid) and st.printed_movement(uid) >= 4:
				ferry_second = str(uid)
				break
		if ferry_second != "":
			st.unit_state[ferry_mover]["hex"] = "A.1.21"
			st.unit_state[ferry_second]["hex"] = "A.1.21"
			st.active_side = "allied"
			st.phase = GameState.Phase.MOVEMENT
			st.begin_phase()
			check("a stack can cross a ferry",
				st.move_stack([ferry_mover, ferry_second], "A.2.21"), true)
			check("ferry ends stack movement",
				st.unit_state[ferry_second]["mp_spent"], st.effective_ma(ferry_second))

	# INS 1.8a: a 5-MA unit out of supply moves at 3, not 2.5.
	st.unit_defs["TEST-ODD"] = {
		"id": "TEST-ODD", "name": "odd MA test", "side": "allied",
		"movement": 5, "attack": 1, "defense": 1, "class": "infantry",
	}
	st.unit_state["TEST-ODD"] = {
		"hex": "A.1.21", "mp_spent": 0.0, "moved": false,
		"dg": false, "oos": true, "eliminated": false,
	}
	check("OOS movement rounds normally", st.effective_ma("TEST-ODD"), 3.0)

	print("INS MAP ", "ALL PASS" if fails == 0 else "%d FAIL" % fails)
	quit()
