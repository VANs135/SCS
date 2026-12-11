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
	check("Swamp is all MP for the Germans", gs.profile.terrain_mp(gs.tec, "Swamp",
		"clear", false, {"side": "axis"}) >= 1.0e8, true)
	check("Overrun allowed on Light Woods", gs.profile.overrun_state("Light Woods", gs.tec), 1)
	check("Overrun forbidden in Heavy Woods", gs.profile.overrun_state("Heavy Woods", gs.tec), 0)
	check("Overrun allowed on Open", gs.profile.overrun_state("Open", gs.tec), 1)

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

	# --- 2.1 Hitler Withdrawal ------------------------------------------------
	var gh = GameState.new()
	gh.load_work("autumn-for-barbarossa", "5.0")
	gh.turn = 8
	gh.profile.on_turn_begin(gh)
	var hres: Dictionary = gh.profile.apply_hitler_if_due(gh)
	check("withdrawal fires automatically on turn 8", bool(hres.get("fired", false)), true)
	check("all Exploit units are pulled off the map",
		(hres.get("removed", []) as Array).size() > 0, true)
	check("eight keepers come back", (hres.get("returned", []) as Array).size(), 8)
	check("no second withdrawal", bool(gh.profile.apply_hitler_if_due(gh).get("fired", true)), false)
	var keep_exploit := 0
	for uid in gh.unit_state:
		if gh.is_alive(str(uid)) and gh.unit_side(str(uid)) == "axis" \
				and bool(gh.unit_def(str(uid)).get("exploit", false)):
			keep_exploit += 1
	check("only the eight keepers still exploit", keep_exploit, 8)

	if fails == 0:
		print("AFB WORK  PASS")
	else:
		print("AFB WORK  FAIL  fails=", fails)
	quit(0 if fails == 0 else 1)
