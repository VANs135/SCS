extends SceneTree

## Autumn for Barbarossa work acceptance: the data pack must load, the printed
## TEC/CRT/Air/Victory numbers must survive the trip, and the German entry
## areas G-L must be enterable at road/rail/track cost on the turn of arrival.
## 运行：godot --headless --path . --script tests/test_afb_work.gd

const WORK_ID := "autumn-for-barbarossa"

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func check_near(label: String, got: float, want: float) -> void:
	if absf(got - want) <= 0.001:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _has_unit_at(gs, hx: String) -> bool:
	for uid in gs.unit_state:
		if gs.is_alive(str(uid)) and str(gs.unit_state[uid].get("hex", "")) == hx:
			return true
	return false


func _find_roadless_swamp_pair(gs) -> Array:
	for hx in gs.hexes:
		if not "Swamp" in gs.terrain_names(str(hx)):
			continue
		if not bool((gs.hexes[hx] as Dictionary).get("on_map", true)):
			continue
		if gs.profile.has_method("in_play_area") and not gs.profile.in_play_area(str(hx)):
			continue
		if _has_unit_at(gs, str(hx)):
			continue
		for nb in gs._nb_list.get(hx, []):
			if nb == "" or not gs.hexes.has(nb):
				continue
			if not bool((gs.hexes[nb] as Dictionary).get("on_map", true)):
				continue
			if gs.profile.has_method("in_play_area") and not gs.profile.in_play_area(str(nb)):
				continue
			if _has_unit_at(gs, str(nb)):
				continue
			if gs.road_kind(str(nb), str(hx)) != "" or gs.road_kind(str(hx), str(nb)) != "":
				continue
			var edge: String = gs.edge_kind(str(nb), str(hx))
			if edge.contains("river") or edge.contains("lake") or edge.contains("sea") \
					or edge.contains("bridge") or edge.contains("ferry"):
				continue
			return [str(nb), str(hx)]
	return []


func _find_bridge_lake_track_edge(gs) -> Array:
	for hx in gs.hexes:
		for nb in gs._nb_list.get(hx, []):
			if nb == "" or not gs.hexes.has(nb):
				continue
			var edge: String = gs.edge_kind(str(hx), str(nb))
			if edge.contains("bridge") and edge.contains("lake") and edge.contains("track"):
				return [str(hx), str(nb), edge]
	return []


func _find_road_swamp_pair(gs) -> Array:
	for hx in gs.hexes:
		if not "Swamp" in gs.terrain_names(str(hx)):
			continue
		if not bool((gs.hexes[hx] as Dictionary).get("on_map", true)):
			continue
		if gs.profile.has_method("in_play_area") and not gs.profile.in_play_area(str(hx)):
			continue
		if _has_unit_at(gs, str(hx)):
			continue
		for nb in gs._nb_list.get(hx, []):
			if nb == "" or not gs.hexes.has(nb):
				continue
			if _has_unit_at(gs, str(nb)):
				continue
			var rk: String = gs.road_kind(str(nb), str(hx))
			if rk == "":
				continue
			var edge: String = gs.edge_kind(str(nb), str(hx))
			if edge.contains("river") or edge.contains("lake") or edge.contains("bridge") \
					or edge.contains("ferry"):
				continue
			return [str(nb), str(hx), rk]
	return []


func _advance_phase(gs, side: String) -> void:
	var before := str(gs.phase_key())
	for i in range(40):
		_clear_overstack(gs, side)
		gs.end_phase()
		if str(gs.phase_key()) != before:
			return


func _first_axis_unit(gs) -> String:
	for uid in gs.unit_state:
		if gs.is_alive(str(uid)) and gs.unit_side(str(uid)) == "axis" \
				and gs.effective_ma(str(uid)) >= 2.0:
			return str(uid)
	return ""


func _clear_overstack(gs, side: String) -> void:
	# 验收脚本直接把 5.0 初设压成“已落位”，个别入场格会暂时超过 3 枚；
	# 先按拥有者口径清掉超出的单位，让阶段能继续推进。
	var guard := 0
	while gs.has_overstack_pending(side) and guard < 30:
		guard += 1
		var entries: Array = gs.overstack_entries(side)
		if entries.is_empty():
			break
		var e: Dictionary = entries[0]
		var ids: Array = e.get("ids", [])
		var excess := int(e.get("excess", 0))
		var chosen: Array = ids.slice(0, excess)
		gs.resolve_overstack_choice(str(e.get("hex", "")), side, chosen)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var gs = load("res://scripts/core/game_state.gd").new()
	var ok: bool = gs.load_work(WORK_ID, "5.0", 12345)
	check("work loads", ok, true)
	check("hex count", gs.hexes.size(), 1219)
	check("fixed + pending setup units", gs.unit_state.size(), 96)
	check("stacking limit", gs.profile.stacking_limit(), 3)
	check("phase order", gs.profile.phase_order("axis"),
		["reinforcement", "movement", "combat", "exploitation", "supply"])
	check("no separate road-march phase",
		(gs.profile.phase_order("axis") as Array).has("roadMarch"), false)

	# --- German reinforcements enter through the printed entry areas ---------
	var batch: Dictionary = gs.due_reinforcements[0] if not gs.due_reinforcements.is_empty() else {}
	var areas: Array = batch.get("areas", [])
	check("first German batch has an entry area", areas.size(), 1)
	var area_id := str(areas[0]) if not areas.is_empty() else ""
	var area_hexes: Array = (gs.entry_areas.get(area_id, {}) as Dictionary).get("hexes", [])
	check("entry area %s has map hexes" % area_id, area_hexes.size() > 0, true)
	var first_id := ""
	var units: Array = batch.get("units", [])
	if not units.is_empty():
		first_id = str((units[0] as Dictionary).get("unitId", ""))
	check("batch lists a unit", first_id != "", true)
	check("unit may be placed in its own entry area",
		bool(gs.can_place_reinforcement(0, str(area_hexes[0]), first_id).get("ok", false)), true)
	check("unit may not be placed outside the entry area",
		bool(gs.can_place_reinforcement(0, "A.20.20", first_id).get("ok", true)), false)
	check("placing the unit succeeds",
		bool(gs.place_reinforcement_units(0, str(area_hexes[0]), [first_id]).get("ok", false)), true)
	check("placed unit sits on the entry hex",
		str(gs.unit_state[first_id].get("hex", "")), str(area_hexes[0]))

	# --- TEC: the printed per-side movement costs ---------------------------
	check_near("Open MP (German)", gs.profile.terrain_mp(gs.tec, "Open", "clear", false,
		{"side": "axis"}), 1.0)
	check_near("Light Woods MP (Soviet)", gs.profile.terrain_mp(gs.tec, "Light Woods",
		"clear", false, {"side": "soviet"}), 2.0)
	check_near("Light Woods MP (German)", gs.profile.terrain_mp(gs.tec, "Light Woods",
		"clear", false, {"side": "axis"}), 3.0)
	check_near("Heavy Woods MP (German)", gs.profile.terrain_mp(gs.tec, "Heavy Woods",
		"clear", false, {"side": "axis"}), 4.0)
	check_near("Village MP falls back to Open", gs.profile.terrain_mp(gs.tec, "Village",
		"clear", false, {"side": "axis"}), 1.0)
	check("Swamp is enterable for the Germans, not P",
		gs.profile.terrain_mp(gs.tec, "Swamp", "clear", false, {"side": "axis"}) < 1.0e8, true)
	check("Swamp uses the All sentinel, not another printed number",
		gs.profile.terrain_mp(gs.tec, "Swamp", "clear", false, {"side": "axis"}), 999.0)
	# 1.3a/TEC: the two river costs are per side, not a single printed value.
	check_near("Minor River MP (German)", gs.profile.edge_cost("minor_river", "clear",
		{"side": "axis"}), 2.0)
	check_near("Minor River MP (Soviet)", gs.profile.edge_cost("minor_river", "clear",
		{"side": "soviet"}), 1.0)
	check_near("Major River MP (German)", gs.profile.edge_cost("major_river", "clear",
		{"side": "axis"}), 3.0)
	check_near("Major River MP (Soviet)", gs.profile.edge_cost("major_river", "clear",
		{"side": "soviet"}), 2.0)
	check_near("Bridge over lake is crossable", gs.profile.edge_cost("bridge+lake+track",
		"clear", {"side": "axis"}), 0.0)
	check("Bridge over lake allows attack across", gs.profile.can_attack_across_edge(
		"bridge+lake+track", "clear"), true)
	check_near("A lake without a bridge stays impassable", gs.profile.edge_cost("lake",
		"clear", {"side": "axis"}), 1.0e9)
	check("A lake without a bridge forbids attack across", gs.profile.can_attack_across_edge(
		"lake", "clear"), false)
	check("Overrun allowed on Light Woods", gs.profile.overrun_state("Light Woods", gs.tec), 1)
	check("Overrun forbidden in Heavy Woods", gs.profile.overrun_state("Heavy Woods", gs.tec), 0)
	check("Overrun allowed on Open", gs.profile.overrun_state("Open", gs.tec), 1)

	# --- Real map: German "All" Swamp and bridge-over-lake egress -----------
	var swamp_pair := _find_roadless_swamp_pair(gs)
	check("map has a roadless Swamp with an empty neighbouring hex", swamp_pair.size(), 2)
	if swamp_pair.size() == 2:
		var uid := _first_axis_unit(gs)
		check("a German unit exists for the Swamp test", uid != "", true)
		if uid != "":
			var old_hex := str(gs.unit_state[uid].get("hex", ""))
			var old_spent := float(gs.unit_state[uid].get("mp_spent", 0.0))
			gs.unit_state[uid]["hex"] = swamp_pair[0]
			gs.unit_state[uid]["mp_spent"] = 0.0
			var ma: float = gs.effective_ma(uid)
			var cost: float = gs.step_cost(uid, str(swamp_pair[0]), str(swamp_pair[1]))
			check_near("German roadless Swamp spends all remaining MA", cost, ma)
			check("German roadless Swamp is in reachable()", gs.reachable(uid).has(swamp_pair[1]), true)
			gs.unit_state[uid]["hex"] = old_hex
			gs.unit_state[uid]["mp_spent"] = old_spent

	var road_swamp := _find_road_swamp_pair(gs)
	check("map has a Swamp entered along a road/track", road_swamp.size(), 3)
	if road_swamp.size() == 3:
		var uid2 := _first_axis_unit(gs)
		check("a German unit exists for the road Swamp test", uid2 != "", true)
		if uid2 != "":
			var old_hex2 := str(gs.unit_state[uid2].get("hex", ""))
			var old_spent2 := float(gs.unit_state[uid2].get("mp_spent", 0.0))
			gs.unit_state[uid2]["hex"] = road_swamp[0]
			gs.unit_state[uid2]["mp_spent"] = 0.0
			var road_cost: float = gs.profile.road_mp(gs.tec, str(road_swamp[2]),
				gs.weather, gs.is_motorized(uid2))
			var want: float = road_cost
			if gs.is_enemy_zoc(str(road_swamp[1]), gs.unit_side(uid2)):
				want += gs.series.zoc_mp_cost()
			check_near("German enters road Swamp at road cost, not All",
				gs.step_cost(uid2, str(road_swamp[0]), str(road_swamp[1])), want)
			gs.unit_state[uid2]["hex"] = old_hex2
			gs.unit_state[uid2]["mp_spent"] = old_spent2

	var bridge_lake := _find_bridge_lake_track_edge(gs)
	check("map has a bridge+lake+track hexside", bridge_lake.size(), 3)
	if bridge_lake.size() == 3:
		var edge: String = str(bridge_lake[2])
		check("found edge is bridge+lake+track", edge.contains("bridge") \
			and edge.contains("lake") and edge.contains("track"), true)
		check_near("bridge+lake+track is crossable", gs.edge_cost(str(bridge_lake[0]),
			str(bridge_lake[1]), {"side": "axis"}), 0.0)
		check("attack is allowed across bridge+lake+track",
			gs.profile.can_attack_across_edge(edge, "clear"), true)


	# --- CRT: AFB prints 6:1+ as the top column -----------------------------
	var col: Dictionary = gs.attack_column(12.0, 2.0)
	check("12:2 land on 6:1+", str(col.get("odds", "")), "6:1+")

	# --- Air / replacements / Hitler come from the turn schedule -----------
	check("air dice T1 German", gs.profile.air_strike_dice("axis"), 2)
	check("air dice T1 Soviet", gs.profile.air_strike_dice("soviet"), 0)
	check("replacements T1 German", gs.profile.replacements_for_turn("axis"), 0)
	gs.turn = 2
	gs.profile.on_turn_begin(gs)
	check("replacements T2 German", gs.profile.replacements_for_turn("axis"), 1)
	check("replacements T2 Soviet", gs.profile.replacements_for_turn("soviet"), 3)
	gs.turn = 5
	gs.profile.on_turn_begin(gs)
	check("air dice T5 Soviet", gs.profile.air_strike_dice("soviet"), 1)
	gs.turn = 6
	gs.profile.on_turn_begin(gs)
	check("Hitler trigger printed T6", str(gs.profile.hitler_trigger("axis").get("trigger", "")),
		"1d6 ≤ 2")
	gs.turn = 8
	gs.profile.on_turn_begin(gs)
	check("Hitler is automatic on T8", str(gs.profile.hitler_trigger("axis").get("trigger", "")) != "",
		true)

	# --- German entry areas must be walkable at road cost -------------------
	check("G entry key on map", gs.hexes.has("A.1.2"), true)
	check("H entry key on map", gs.hexes.has("A.1.5"), true)
	check("I entry key on map", gs.hexes.has("A.1.9"), true)
	check("J entry key on map", gs.hexes.has("A.1.14"), true)
	check("K entry key on map", gs.hexes.has("A.1.19"), true)
	check("L entry key on map", gs.hexes.has("A.15.26"), true)

	var german := "C024"
	var probes := [
		["G", "A.1.2", "A.2.1", 0.25],
		["G", "A.1.2", "A.2.2", 0.25],
		["H", "A.1.5", "A.2.5", 0.5],
		["I", "A.1.9", "A.2.8", 0.25],
		["J", "A.1.14", "A.2.13", 0.25],
		["K", "A.1.19", "A.2.18", 0.25],
	]
	for p in probes:
		var from_hx: String = p[1]
		var to_hx: String = p[2]
		var kind: String = gs.road_kind(from_hx, to_hx)
		check("entry %s -> %s has a road line" % [p[0], to_hx], kind != "", true)
		check_near("entry %s -> %s road cost" % [p[0], to_hx],
			gs.step_cost(german, from_hx, to_hx), float(p[3]))
	check("L entry has road/rail or track out", gs.road_kind("A.15.26", "A.14.25") != ""
		or gs.road_kind("A.15.26", "A.16.25") != "", true)

	# --- DG / OOS / supply --------------------------------------------------
	check_near("DG attack half", gs.profile.dg_attack_multiplier(), 0.5)
	check_near("DG defence half", gs.profile.dg_defense_multiplier(), 0.5)
	check("DG has no ZOC", gs.profile.dg_has_zoc(), false)
	check("DG cannot exploit", gs.profile.dg_can_exploit(), false)

	# --- Victory ------------------------------------------------------------
	check("Soviet-controlled VP at start", int(gs.compute_vp().get("vp", -1)), 40)

	# --- 1.10 Garrison units ------------------------------------------------
	var gg = GameState.new()
	gg.load_work("autumn-for-barbarossa", "5.0")
	gg.phase = GameState.Phase.MOVEMENT
	var gparent := "C071"
	check("garrison pool starts with ten per side", gg.profile.garrison_ids(gg, "axis").size(), 10)
	var gchk: Dictionary = gg.profile.can_create_garrison(gg, gparent)
	check("a two-step unit may detach a step", bool(gchk.get("ok", false)), true)
	var gres: Dictionary = gg.profile.create_garrison(gg, gparent)
	check("garrison is created", bool(gres.get("ok", false)), true)
	check("parent lost one step", bool(gg.unit_state[gparent].get("step_loss", false)), true)
	var gid := str(gres.get("garrison", ""))
	check("garrison sits in the parent hex",
		str(gg.unit_state[gid].get("hex", "")), str(gg.unit_state[gparent].get("hex", "")))
	check("garrison cannot attack", gg.profile.unit_may_attack(gg, gid), false)
	check("garrison cannot move", gg.profile.move_block_reason(gg, gid, "A.8.2") != "", true)
	gg.eliminate_unit(gid)
	check("destroyed garrison leaves the cup", gg.eliminated.size(), 0)
	check("destroyed garrison is reusable",
		gg.profile.available_garrison_id(gg, "axis"), gid)
	check("garrison phase gate", bool(gg.profile.can_create_garrison(gg, gparent).get("ok", true)),
		true)

	# --- 1.11 Replacements ---------------------------------------------------
	var gr = GameState.new()
	gr.load_work("autumn-for-barbarossa", "5.0")
	gr.turn = 2
	gr.profile.on_turn_begin(gr)
	var dead_id := "C071"
	gr.eliminate_unit(dead_id)
	var rres: Dictionary = gr.profile.apply_replacements(gr, "axis")
	check("T2 German replacement is used", int(rres.get("used", 0)), 1)
	check("dead unit returns at full strength", gr.is_alive(dead_id), true)
	check("returning unit is not reduced", bool(gr.unit_state[dead_id].get("step_loss", true)), false)

	# --- 1.9 Air Strikes: name the whole batch before the first roll ----------
	var ga = GameState.new()
	ga.load_work(WORK_ID, "5.0", 2024)
	ga.setup_active = false
	ga.active_side = "axis"
	# 1.9 的空袭额度在自己的增援阶段掷骰，所以先走一遍增援阶段再进移动。
	ga.phase = GameState.Phase.REINFORCEMENT
	ga.begin_phase()
	ga.phase = GameState.Phase.MOVEMENT
	ga.begin_phase()
	check("air limit is not pinned at zero",
		int(ga.profile.air_strike_limit("axis", ga.weather)) > 0, true)
	check("turn 1 gives the Germans air", ga.air_remaining("axis") > 0, true)
	check("breakdown rating is the printed 2",
		int(ga.profile.air_strike_breakdown_rating("axis")), 2)
	check("breakdown cap is the printed 6",
		int(ga.profile.air_breakdown_limit("axis")), 6)
	var air_tg: Array = ga.air_targets("axis")
	check("air targets exist", air_tg.size() > 0, true)
	if not air_tg.is_empty():
		var air_hex := str(air_tg[0])
		var used_before := int(ga.barrage.air_used.get("axis", 0))
		var decl: Dictionary = ga.declare_air_strike("axis", air_hex, 2)
		check("two strikes can be named on one hex", bool(decl.get("ok", false)), true)
		check("both strikes are held for the hex", ga.air_committed_left(air_hex), 2)
		check("a named hex is no longer offered again", ga.air_targets("axis").has(air_hex), false)
		check("naming twice is refused",
			bool(ga.declare_air_strike("axis", air_hex, 1).get("ok", true)), false)
		var first: Dictionary = ga.resolve_air_strike("axis", air_hex)
		check("first named strike resolves", bool(first.get("ok", false)), true)
		check("one strike still pending after the first", ga.air_committed_left(air_hex), 1)
		var second: Dictionary = ga.resolve_air_strike("axis", air_hex)
		check("second named strike resolves or the hex is empty",
			bool(second.get("ok", false)) or str(second.get("reason", "")) == "目标无效", true)
		check("batch is closed out", ga.air_committed_left(air_hex), 0)
		check("both strikes came out of the allowance",
			int(ga.barrage.air_used.get("axis", 0)) - used_before, 2)
		check("the hex is spent for this phase", ga.air_targets("axis").has(air_hex), false)

	# --- 1.9 phase windows: German Movement+Exploitation, Soviet Movement only -----
	var gph = GameState.new()
	gph.load_work(WORK_ID, "5.0", 2024)
	gph.setup_active = false
	gph.turn = 1
	gph.active_side = "axis"
	gph.phase = GameState.Phase.REINFORCEMENT
	gph.begin_phase()
	check("German air is rolled in Reinforcement, not used there",
		gph.air_targets("axis").size(), 0)
	check("German has air after the roll", gph.air_remaining("axis") > 0, true)
	_clear_overstack(gph, "axis")
	_advance_phase(gph, "axis")
	check("German air opens in Movement", gph.phase_key(), "movement")
	check("German can strike in Movement", gph.air_targets("axis").size() > 0, true)
	_clear_overstack(gph, "axis")
	_advance_phase(gph, "axis")
	check("German reaches Combat", gph.phase_key(), "combat")
	check("German cannot strike in Combat", gph.air_targets("axis").size(), 0)
	check("German keeps air for Exploitation", gph.air_remaining("axis") > 0, true)
	_clear_overstack(gph, "axis")
	_advance_phase(gph, "axis")
	check("German reaches Exploitation", gph.phase_key(), "exploitation")
	check("German can strike in Exploitation", gph.air_targets("axis").size() > 0, true)
	_clear_overstack(gph, "axis")
	_advance_phase(gph, "axis")
	check("German unused air is removed after Exploitation", gph.air_remaining("axis"), 0)

	var sph = GameState.new()
	sph.load_work(WORK_ID, "5.0", 2024)
	sph.setup_active = false
	sph.turn = 5
	sph.profile.on_turn_begin(sph)
	sph.active_side = "soviet"
	sph.phase = GameState.Phase.REINFORCEMENT
	sph.begin_phase()
	check("Soviet air is rolled in Reinforcement", sph.air_remaining("soviet") > 0, true)
	check("Soviet cannot use air in Reinforcement", sph.air_targets("soviet").size(), 0)
	_clear_overstack(sph, "soviet")
	_advance_phase(sph, "soviet")
	check("Soviet air opens in Movement", sph.phase_key(), "movement")
	check("Soviet can strike in Movement", sph.air_targets("soviet").size() > 0, true)
	_clear_overstack(sph, "soviet")
	_advance_phase(sph, "soviet")
	check("Soviet reaches Combat", sph.phase_key(), "combat")
	check("Soviet air is removed after Movement", sph.air_remaining("soviet"), 0)
	check("Soviet cannot strike in Combat", sph.air_targets("soviet").size(), 0)
	_clear_overstack(sph, "soviet")
	_advance_phase(sph, "soviet")
	check("Soviet reaches Exploitation", sph.phase_key(), "exploitation")
	check("Soviet cannot strike in Exploitation", sph.air_targets("soviet").size(), 0)

	# 1.9b: the split is decided at the air-strike roll; each split strike makes
	# two breakdown counters with their own rating, each striking alone.
	var gb = GameState.new()
	gb.load_work(WORK_ID, "5.0", 3031)
	gb.setup_active = false
	gb.active_side = "axis"
	gb.phase = GameState.Phase.MOVEMENT
	gb.begin_phase()
	var gx = GameState.new()
	gx.load_work(WORK_ID, "5.0", 3031)
	gx.setup_active = false
	gx.active_side = "axis"
	gx.phase = GameState.Phase.MOVEMENT
	gx.begin_phase()
	var gx_tg: Array = gx.air_targets("axis")
	if not gx_tg.is_empty():
		check("without a split no breakdown counter exists",
			bool(gx.declare_air_strike("axis", str(gx_tg[0]), 1, true).get("ok", true)), false)
	gb.phase = GameState.Phase.REINFORCEMENT
	gb.begin_phase()
	var split: Dictionary = gb.declare_air_split("axis", 1)
	check("one regular strike can be split at the roll", bool(split.get("ok", false)), true)
	check("one split strike makes two breakdown counters",
		gb.air_breakdown_remaining("axis"), 2)
	check("splitting more than the cap is refused",
		bool(gb.declare_air_split("axis", 99).get("ok", true)), false)
	gb.phase = GameState.Phase.MOVEMENT
	gb.begin_phase()
	var bd_tg: Array = gb.air_targets("axis")
	if not bd_tg.is_empty():
		var bd_hex := str(bd_tg[0])
		var reg_before := gb.air_regular_left("axis")
		var bd_decl: Dictionary = gb.declare_air_strike("axis", bd_hex, 1, true)
		check("a breakdown can be named alone", bool(bd_decl.get("ok", false)), true)
		check("the breakdown is flagged on the hex", gb.air_committed_breakdown(bd_hex), true)
		check("naming two breakdowns at once is refused",
			bool(gb.declare_air_strike("axis", bd_hex, 2, true).get("ok", true)), false)
		var bd_res: Dictionary = gb.resolve_air_strike("axis", bd_hex)
		check("breakdown strike resolves", bool(bd_res.get("ok", false)), true)
		check("breakdown rating is the printed 2", int(bd_res.get("rating", 0)), 2)
		check("one breakdown counter was spent", gb.air_breakdown_remaining("axis"), 1)
		check("a breakdown does not touch the regular counters",
			gb.air_regular_left("axis"), reg_before)

	# --- 1.11 Replacements: the owner picks where and how ---------------------
	var gp = GameState.new()
	gp.load_work(WORK_ID, "5.0", 909)
	gp.turn = 2
	gp.profile.on_turn_begin(gp)
	gp.profile.begin_replacements(gp, "axis")
	gp.eliminate_unit("C071")
	check("T2 German replacement is waiting", gp.profile.replacement_left(gp, "axis"), 1)
	check("the player is asked before anything is placed",
		gp.profile.replacement_need_choice(gp, "axis"), true)
	var opts: Dictionary = gp.profile.replacement_choices(gp, "axis")
	check("the dead pile offers a draw", (opts.get("dead", []) as Array).size(), 1)
	check("legal landing hexes are offered", (opts.get("hexes", []) as Array).size() > 0, true)
	check("an illegal hex is refused",
		bool(gp.profile.replacement_draw(gp, "axis", "A.99.99").get("ok", true)), false)
	var land := str((opts.get("hexes", []) as Array)[0])
	var draw: Dictionary = gp.profile.replacement_draw(gp, "axis", land)
	check("drawing the cup lands on the chosen hex", bool(draw.get("ok", false)), true)
	check("the drawn unit is back at full strength",
		(gp.is_alive("C071") and not bool(gp.unit_state["C071"].get("step_loss", true))), true)
	check("the hex chosen by the player is the landing hex",
		str(gp.unit_state["C071"].get("hex", "")), land)
	check("the allowance is used up", gp.profile.replacement_left(gp, "axis"), 0)
	check("no more prompts once the allowance is empty",
		gp.profile.replacement_need_choice(gp, "axis"), false)

	# 1.11: unused Replacements are banked only when nothing can take them.
	var gsaved = GameState.new()
	gsaved.load_work(WORK_ID, "5.0", 707)
	gsaved.turn = 2
	gsaved.profile.on_turn_begin(gsaved)
	gsaved.profile.begin_replacements(gsaved, "axis")
	gsaved.profile._repl_left["axis"] = 2   # 模拟本回合没有可用的死杯/减损
	gsaved.profile.on_player_turn_end(gsaved, "axis")
	check("unusable replacements are banked", int(gsaved.profile._repl_saved.get("axis", 0)), 2)
	gsaved.turn = 3
	gsaved.profile.on_turn_begin(gsaved)
	gsaved.profile.begin_replacements(gsaved, "axis")
	check("banked replacements join the next quota",
		int(gsaved.profile.replacement_left(gsaved, "axis")),
		2 + int(gsaved.profile.replacements_for_turn("axis")))
	check("the carry is shown to the player",
		int(gsaved.profile.replacement_choices(gsaved, "axis").get("carry", 0)), 2)

	# A Reduced unit on the map can be flipped instead; it needs supply only.
	var gf = GameState.new()
	gf.load_work(WORK_ID, "5.0", 611)
	gf.turn = 3
	gf.profile.on_turn_begin(gf)
	gf.profile.begin_replacements(gf, "axis")
	var supply_axis: Dictionary = gf.supply_map("axis")
	var flip_id := ""
	for uid in gf.unit_state:
		if not gf.is_alive(str(uid)) or gf.unit_side(str(uid)) != "axis":
			continue
		if gf.unit_steps(str(uid)) < 2:
			continue
		var hx := str(gf.unit_state[uid].get("hex", ""))
		if hx != "" and supply_axis.has(hx):
			flip_id = str(uid)
			break
	if flip_id == "":
		check("a reduced unit can be found for the flip test", false, true)
	else:
		gf.unit_state[flip_id]["step_loss"] = true
		check("a reduced unit is offered for the flip",
			(gf.profile.replacement_choices(gf, "axis").get("reduced", []) as Array).size() > 0, true)
		var flip: Dictionary = gf.profile.replacement_flip(gf, "axis", flip_id)
		check("flipping a reduced unit works", bool(flip.get("ok", false)), true)
		check("the flipped unit is back at full strength",
			bool(gf.unit_state[flip_id].get("step_loss", true)), false)

	# --- 2.1 Hitler Withdrawal ------------------------------------------------
	var gh = GameState.new()
	gh.load_work("autumn-for-barbarossa", "5.0", 1941)
	# 2.1b 死杯中的单位不参与撤编。撤回的单位也不能作为战损补回。
	gh.eliminate_unit("C069")
	var original_cup: Array = gh.eliminated.duplicate(true)
	var anchors := {}
	for uid in gh.unit_state:
		if gh.is_alive(uid) and gh.unit_side(uid) == "axis" and not gh.unit_def(uid).get("exploit", false):
			for nb in gh._nb_list.get(gh.unit_state[uid]["hex"], []):
				anchors[nb] = true
	gh.turn = 8
	gh.profile.on_turn_begin(gh)
	var hres: Dictionary = gh.profile.apply_hitler_if_due(gh)
	check("withdrawal fires automatically on turn 8", bool(hres.get("fired", false)), true)
	check("all Exploit units are pulled off the map",
		(hres.get("removed", []) as Array).size() > 0, true)
	check("eight keepers come back", (hres.get("returned", []) as Array).size(), 8)
	check("withdrawal leaves the dead cup intact", gh.eliminated == original_cup, true)
	for keeper in hres["returned"]:
		var dest: String = gh.unit_state[keeper]["hex"]
		check(keeper + " returned from the withdrawn force", hres["removed"].has(keeper), true)
		check(keeper + " next to a remaining German unit", anchors.has(dest), true)
		check(keeper + " does not land on a Soviet unit", gh.enemy_units_at(dest, "axis").is_empty(), true)
	var reloaded := GameState.new()
	reloaded.load_work(WORK_ID, "5.0")
	reloaded._restore_state(gh._capture_state())
	check("loading turn eight restores turn-dependent rules", reloaded.profile.air_strike_dice("axis"), 1)
	reloaded.profile.on_turn_begin(reloaded)
	check("loading after withdrawal cannot fire it again", reloaded.profile.apply_hitler_if_due(reloaded)["fired"], false)
	var legacy: Dictionary = gh._capture_state()
	legacy["work_state"].erase("hitler_done")
	reloaded._restore_state(legacy)
	check("old save with a completed withdrawal log cannot fire twice", reloaded.profile.apply_hitler_if_due(reloaded)["fired"], false)
	check("no second withdrawal", bool(gh.profile.apply_hitler_if_due(gh).get("fired", true)), false)
	var keep_exploit := 0
	for uid in gh.unit_state:
		if gh.is_alive(str(uid)) and gh.unit_side(str(uid)) == "axis" \
				and bool(gh.unit_def(str(uid)).get("exploit", false)):
			keep_exploit += 1
	check("only the eight keepers still exploit", keep_exploit, 8)

	# --- 2.1 一回合只掷一次：重进增援阶段、在此读档都不得重掷 --------------
	var hroll_state = GameState.new()
	hroll_state.load_work(WORK_ID, "5.0")
	hroll_state.turn = 6
	hroll_state.profile.on_turn_begin(hroll_state)
	var hroll_first: Dictionary = hroll_state.profile.apply_hitler_if_due(hroll_state)
	var hroll_count := func(g): return (g.log_lines as Array).filter(
		func(l): return str(l).contains("希特勒撤编：掷")).size()
	check("turn 6 rolls the die exactly once", hroll_count.call(hroll_state), 1)
	if not bool(hroll_first.get("fired", false)):
		check("re-entering the phase cannot reroll",
			str(hroll_state.profile.apply_hitler_if_due(hroll_state).get("reason", "")), "本回合已掷过")
	for hroll_i in 6:
		hroll_state.profile.apply_hitler_if_due(hroll_state)
	check("repeated phase entries never add a roll", hroll_count.call(hroll_state), 1)
	var greload = GameState.new()
	greload.load_work(WORK_ID, "5.0")
	greload._restore_state(hroll_state._capture_state())
	greload.profile.on_turn_begin(greload)
	check("reloading the phase cannot reroll",
		bool(greload.profile.apply_hitler_if_due(greload).get("fired", true)), false)
	check("reload keeps the single roll", hroll_count.call(greload), 1)

	if fails == 0:
		print("AFB WORK  PASS")
	else:
		print("AFB WORK  FAIL  fails=", fails)
	quit(0 if fails == 0 else 1)
