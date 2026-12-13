extends SceneTree

const HexGridScript = preload("res://scripts/core/hexgrid.gd")

## 罗斯托夫专规回归：1.1 逐回合先手骰、1.8 逐回合天气骰、1.6 入场格免疫、
## 1.6d 每阶段单目标空袭、1.5 补给源取印刷入场区、1.7 重建回 F–G。

var fails := 0


func check(label: String, got, want) -> void:
	var ok := false
	if got is float or want is float:
		ok = is_equal_approx(float(got), float(want))
	else:
		ok = got == want
	if ok:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _first_unit(gs, side: String) -> String:
	for uid in gs.unit_state:
		if gs.unit_side(uid) == side and gs.is_alive(uid):
			return str(uid)
	return ""


func _area_hexes(gs, letters: Array) -> Array:
	var out := []
	for letter in letters:
		var area: Dictionary = gs.entry_areas.get(letter, {})
		for hx in area.get("hexes", []):
			out.append(str(hx))
	return out


func _run() -> void:
	var gs = load("res://scripts/core/game_state.gd").new()
	check("rostov loads", gs.load_work("rostov-41", "2.1"), true)

	# ---------------------------------------------------------------- 1.1 profile
	check("rostov rolls initiative", gs.profile.rolls_initiative(), true)
	check("clear weather gives the german +1", gs.profile.initiative_german_bonus("clear"), 1)
	check("mud gives the german nothing", gs.profile.initiative_german_bonus("mud"), 0)
	check("air strike markers cap at three", gs.profile.initiative_air_max(), 3)

	# ---------------------------------------------------------------- 1.1 rolls
	gs.weather = "clear"
	gs.first_side = "soviet"
	var bad_winner := 0
	var bad_gap := 0
	var bad_flag := 0
	var axis_total := 0
	var ties := 0
	var tie_sides_kept := 0
	var tie_no_air := 0
	for seed in range(1, 401):
		gs.first_side = "soviet"
		gs.initiative_rng.seed = seed
		gs._roll_initiative()
		var a := int(gs.last_initiative.get("axis", 0))
		var s := int(gs.last_initiative.get("soviet", 0))
		axis_total += a
		if a < 2:
			bad_flag += 1
		if a == s:
			ties += 1
			if gs.first_side == "soviet":
				tie_sides_kept += 1
			if gs.barrage.air_available.get("axis", 0) == 0 \
					and gs.barrage.air_available.get("soviet", 0) == 0:
				tie_no_air += 1
			continue
		var winner := "axis" if a > s else "soviet"
		var gap := absi(a - s)
		var want_markers := mini(gap, 3)
		if gs.first_side != winner:
			bad_winner += 1
		if int(gs.barrage.air_available.get(winner, 0)) != want_markers:
			bad_gap += 1
		if int(gs.barrage.air_available.get(gs.other_side(winner), 0)) != 0:
			bad_gap += 1
	check("winner always becomes first side", bad_winner, 0)
	check("markers equal the capped difference", bad_gap, 0)
	check("the +1 always lands on the german die", bad_flag, 0)
	check("german die averages above the soviet one", axis_total / 400.0 > 3.2, true)
	check("ties happen and keep the previous first side", ties > 0 and tie_sides_kept == ties, true)
	check("ties hand out no markers", tie_no_air, ties)

	# ---------------------------------------------------------------- 1.8 rolls
	check("rostov rolls weather", gs.profile.rolls_weather(), true)
	check("turn 4 rolls mud 4-6", gs.profile.weather_roll_for(4), {"state": "mud", "min": 4, "max": 6})
	check("turn 8 rolls clear 4-6", gs.profile.weather_roll_for(8), {"state": "clear", "min": 4, "max": 6})
	check("turn 11 rolls freeze 4-6", gs.profile.weather_roll_for(11), {"state": "freeze", "min": 4, "max": 6})
	check("turn 3 has no roll", gs.profile.weather_roll_for(3), {})

	gs.weather = "clear"
	gs.turn = 4
	var mud := 0
	for seed in range(1, 201):
		gs.weather = "clear"
		gs.weather_rng.seed = seed
		gs._roll_weather()
		if gs.weather == "mud":
			mud += 1
	check("turn 4 turns muddy half the time", mud > 70 and mud < 130, true)

	gs.weather = "clear"
	gs.turn = 3
	for seed in range(1, 201):
		gs.weather = "clear"
		gs.weather_rng.seed = seed
		gs._roll_weather()
	check("turn 3 never changes the weather", gs.weather, "clear")

	gs.weather = "mud"
	gs.turn = 8
	for seed in range(1, 201):
		gs.weather = "mud"
		gs.weather_rng.seed = seed
		gs._roll_weather()
	check("turn 8 sometimes clears the mud", gs.weather, "clear")

	# ---------------------------------------------------------------- scenario data
	var s23 = load("res://scripts/core/game_state.gd").new()
	check("2.3 loads at turn 7", s23.load_work("rostov-41", "2.3"), true)
	check("2.3 starts on turn 7", s23.turn, 7)
	check("2.3 starts muddy per Turn Record Chart cell 7", s23.weather, "mud")
	var v21: Dictionary = gs.scenario.get("victory", {})
	check("2.1 keeps all six printed victory notes", (v21.get("rulesText", []) as Array).size(), 6)

	var s24 = load("res://scripts/core/game_state.gd").new()
	check("2.4 loads at turn 11", s24.load_work("rostov-41", "2.4"), true)
	check("2.4 starts frozen", s24.weather, "freeze")
	check("2.4 weather is automatic", bool(s24.scenario.get("weatherAutomatic", false)), true)
	s24.weather = "mud"
	s24.turn = 11
	s24._roll_weather()
	check("automatic weather is never rolled", s24.weather, "mud")

	# ---------------------------------------------------------------- 1.5 supply sources
	var axis_src: Array = gs.supply_sources("axis")
	var sov_src: Array = gs.supply_sources("soviet")
	var axis_areas := _area_hexes(gs, ["A", "B", "C"])
	var sov_areas := _area_hexes(gs, ["D", "E", "F", "G", "H"])
	check("axis supply comes from A-C", axis_src.size() > 0 and axis_areas.has(axis_src[0]), true)
	check("soviet supply comes from D-H", sov_src.size() > 0 and sov_areas.has(sov_src[0]), true)
	var leak := 0
	for hx in axis_src:
		if not axis_areas.has(hx):
			leak += 1
	check("axis supply stays inside the printed areas", leak, 0)
	leak = 0
	for hx in sov_src:
		if not sov_areas.has(hx):
			leak += 1
	check("soviet supply stays inside the printed areas", leak, 0)

	# ---------------------------------------------------------------- 1.6 entry immunity
	check("entry immunity is on", gs.profile.entry_hexes_immune(), true)
	check("A.1.06 is an entry hex", gs.is_entry_hex("1.06"), true)
	check("38.04 is not an entry hex", gs.is_entry_hex("38.04"), false)

	var axis_uid := _first_unit(gs, "axis")
	var sov_uid := _first_unit(gs, "soviet")
	check("both sides have a unit", axis_uid != "" and sov_uid != "", true)
	if sov_uid != "":
		# 把苏军单位摆进德军入场格：炮击与空袭都必须跳过该格。
		gs.unit_state[sov_uid]["hex"] = "1.06"
		var targets: Array = gs.air_targets("axis")
		check("no air strike on an entry hex", targets.has("1.06"), false)
	if axis_uid != "" and sov_uid != "":
		gs.unit_state[sov_uid]["hex"] = "1.06"
		gs.unit_state[axis_uid]["hex"] = "1.05"
		check("artillery cannot shell an entry hex",
			gs.barrage_targets(axis_uid).has("1.06"), false)

	# ---------------------------------------------------------------- 1.6d per phase air
	var g2 = load("res://scripts/core/game_state.gd").new()
	check("fresh game loads", g2.load_work("rostov-41", "2.1"), true)
	g2.weather = "clear"
	var au := _first_unit(g2, "axis")
	var su := _first_unit(g2, "soviet")
	check("two units for air strike", au != "" and su != "", true)
	if au != "" and su != "":
		# 把苏军单位搬到德军单位旁边，当作一个可空袭目标。
		var target := ""
		for nb in g2.hexes:
			if HexGridScript.distance(str(nb), g2.unit_state[au]["hex"]) == 1:
				target = str(nb)
				break
		check("a neighbouring hex exists", target != "", true)
		if target != "":
			g2.unit_state[su]["hex"] = target
			g2.barrage.air_available["axis"] = 3
			g2.barrage.air_used["axis"] = 0
			g2.barrage.air_targets_used.clear()
			g2.active_side = "axis"
			g2.phase = g2.Phase.BARRAGE
			g2.begin_phase()
			check("the target is offered", g2.air_targets("axis").has(target), true)
			g2.barrage.air_targets_used[target] = true
			check("the same target is spent within the phase",
				g2.air_targets("axis").has(target), false)
			# 换阶段（德军自己的进击阶段）后同一目标再次开放。
			g2.phase = g2.Phase.EXPLOITATION
			g2.begin_phase()
			check("a new phase reopens the target", g2.air_targets("axis").has(target), true)
			check("the phase lock is scoped by phase", g2.barrage.air_targets_used.is_empty(), true)
			g2.phase = g2.Phase.BARRAGE
			g2.begin_phase()
			check("a new barrage phase reopens the target",
				g2.air_targets("axis").has(target), true)

	# ---------------------------------------------------------------- 1.7 reconstruction
	check("german reconstruction areas", gs.profile.reconstruction_areas("axis"), ["A", "B", "C"])
	check("soviet reconstruction areas", gs.profile.reconstruction_areas("soviet"), ["F", "G"])
	if sov_uid != "":
		gs.unit_state[sov_uid]["hex"] = "38.04"
		var back: String = gs.place_returning_unit(sov_uid, "soviet", ["F", "G"])
		var fg := _area_hexes(gs, ["F", "G"])
		check("a returning soviet unit lands in F-G", fg.has(back), true)
		check("it is no longer in Rostov", gs.unit_state[sov_uid]["hex"] == back, true)
	if axis_uid != "":
		gs.unit_state[axis_uid]["hex"] = "38.04"
		var back2: String = gs.place_returning_unit(axis_uid, "axis", ["A", "B", "C"])
		var abc := _area_hexes(gs, ["A", "B", "C"])
		check("a returning german unit lands in A-C", abc.has(back2), true)

	# ------------------------------------------------ 1.7 消灭 → 掷骰 → 对应回合回场
	var gr = load("res://scripts/core/game_state.gd").new()
	check("1.7 probe loads", gr.load_work("rostov-41", "2.1"), true)
	var turn0: int = int(gr.turn)
	var returner := ""
	var due := -1
	for attempt in 40:
		var cand := ""
		for uid in gr.unit_state:
			if not gr.is_alive(uid):
				continue
			if gr.profile.is_reconstructable(gr.unit_def(uid)):
				cand = str(uid)
				break
		if cand == "":
			break
		gr.eliminate_unit(cand)
		if not gr.profile.reconstructions.is_empty():
			returner = cand
			due = int(gr.profile.reconstructions[0].get("turn", -1))
			break
	check("a 1-3 roll puts the unit on the track", returner != "", true)
	if returner != "":
		check("it comes back 1-3 turns later", due > turn0 and due <= turn0 + 3, true)
		gr.turn = due - 1
		gr.profile.on_turn_begin(gr)
		check("it waits one turn early", gr.is_alive(returner), false)
		gr.turn = due
		gr.profile.on_turn_begin(gr)
		check("it returns as a reinforcement", gr.is_alive(returner), true)
		check("it returns at full strength",
			bool(gr.unit_state[returner].get("step_loss", true)), false)
		var back_areas: Array = gr.profile.reconstruction_areas(gr.unit_side(returner))
		check("it lands in its own entry areas",
			_area_hexes(gr, back_areas).has(str(gr.unit_state[returner].get("hex", ""))), true)
	var dead = load("res://scripts/core/game_state.gd").new()
	check("permanent loss probe loads", dead.load_work("rostov-41", "2.1"), true)
	dead.profile.on_unit_eliminated(dead, "not-a-real-unit")
	check("an unknown unit never reaches the track", dead.profile.reconstructions.size(), 0)

	# ------------------------------------------------ 1.6a 每门炮一回合只打一次（跨两个阶段）
	var gb2 = load("res://scripts/core/game_state.gd").new()
	check("1.6a probe loads", gb2.load_work("rostov-41", "2.1"), true)
	gb2.weather = "clear"
	gb2.active_side = "axis"
	gb2.phase = gb2.Phase.PRE_BARRAGE
	gb2.barrage.begin_phase(gb2)
	var gun := ""
	var tgt2 := ""
	for uid in gb2.unit_state:
		if gb2.unit_side(uid) != "axis" or not gb2.is_artillery(uid) or not gb2.is_alive(uid):
			continue
		var ts: Array = gb2.barrage_targets(uid)
		if not ts.is_empty():
			gun = str(uid)
			tgt2 = str(ts[0])
			break
	check("1.6a finds a german gun on turn 1", gun != "", true)
	if gun != "" and tgt2 != "":
		gb2.declare_barrage(tgt2, [gun])
		check("1.6a the first shot resolves",
			bool(gb2.resolve_barrage(gun, tgt2).get("ok", false)), true)
		gb2.phase = gb2.Phase.MOVEMENT
		gb2.begin_phase()
		gb2.phase = gb2.Phase.BARRAGE
		gb2.begin_phase()
		check("1.6a the same gun is spent in the second phase",
			gb2.barrage_targets(gun).is_empty(), true)
		check("1.6a only one barrage counted", int(gb2.barrage.barrages_turn.get("axis", 0)), 1)

	# ------------------------------------------------ 11.0 进击阶段谁能动
	var ge = load("res://scripts/core/game_state.gd").new()
	check("exploitation probe loads", ge.load_work("rostov-41", "2.1"), true)
	ge.weather = "clear"
	ge.active_side = "axis"
	ge.phase = ge.Phase.EXPLOITATION
	ge.begin_phase()
	var mover := ""
	var stuck_in_ezoc := ""
	var non_exploit := ""
	for uid in ge.unit_state:
		if ge.unit_side(uid) != "axis" or not ge.is_alive(uid):
			continue
		var far_exploit := bool(ge.unit_def(uid).get("exploit", false))
		if not far_exploit:
			if non_exploit == "":
				non_exploit = str(uid)
			continue
		if bool(ge.unit_state[uid].get("start_in_ezoc", false)):
			if stuck_in_ezoc == "":
				stuck_in_ezoc = str(uid)
			continue
		if mover == "" and not ge.reachable(uid).is_empty():
			mover = str(uid)
	check("an exploit unit out of EZOC may move", mover != "", true)
	check("a non-exploit unit may not",
		non_exploit == "" or ge.reachable(non_exploit).is_empty(), true)
	check("a unit starting in an EZOC may not",
		stuck_in_ezoc == "" or ge.reachable(stuck_in_ezoc).is_empty(), true)
	if mover != "":
		ge.unit_state[mover]["dg"] = true
		check("a DG unit may not exploit", ge.reachable(mover).is_empty(), true)
		ge.unit_state[mover]["dg"] = false
	ge.weather = "mud"
	check("mud closes exploitation for everyone",
		mover == "" or ge.reachable(mover).is_empty(), true)

	# ------------------------------------------------ 增援阶段停下来自己放（2.2）
	var gn = load("res://scripts/core/game_state.gd").new()
	check("reinforcement probe loads", gn.load_work("rostov-41", "2.2"), true)
	check("rostov asks for the reinforcement window", gn.profile.reinforcement_window(), true)
	check("rostov has no 3.3 shift", gn.profile.reinforcement_shift_max(), 0)
	gn.turn = 2
	gn.active_side = "axis"
	gn.phase = gn.Phase.REINFORCEMENT
	gn._open_reinforcement()
	check("turn 2 holds the german phase", gn.reinforcement_hold_pending, true)
	check("both axis batches wait", gn.reinforcement_choices.size(), 2)
	var total := 0
	for g in gn.reinforcement_choices:
		total += int(g.get("count", 0))
	var alive_before: int = 0
	for uid in gn.unit_state:
		if gn.is_alive(uid):
			alive_before += 1
	if not gn.reinforcement_choices.is_empty():
		var first: Dictionary = gn.reinforcement_choices[0]
		var idx := int(first.get("index", 0))
		var count := int(first.get("count", 0))
		check("no shift arrows without 3.3", bool(first.get("shiftable", false)), false)
		var entry: Array = gn.reinforcement_entry_hexes(idx)
		check("the batch prints its entry hexes", entry.is_empty(), false)
		var uids: Array = []
		for u in gn.due_reinforcements[idx].get("units", []):
			uids.append(str(u.get("unitId", "")))
		check("nothing lights up before a counter is picked",
			gn.reinforcement_place_hexes(idx, []).size(), 0)
		var legal: Array = gn.reinforcement_place_hexes(idx, [uids[0]])
		check("the picked counter lights its own hexes", legal.is_empty(), false)
		check("a highlight never leaves the printed entry hexes",
			legal.size() <= entry.size(), true)
		var one: Dictionary = gn.place_reinforcement_units(idx, str(legal[0]), [uids[0]])
		check("one counter enters on a map click", int(one.get("placed", 0)), 1)
		check("the placed counter greys out in the batch",
			(gn.due_reinforcements[idx].get("placed_uids", []) as Array).size(), 1)
		check("the rest of the batch still waits",
			(gn.due_reinforcements[idx].get("units", []) as Array).size(), count - 1)
		check("placing does not close the window by itself",
			gn.reinforcement_hold_pending, true)
		# 点灰贴图回手：这一枚从图上收回，回到待放列表，能换格重放。
		var back: Dictionary = gn.unplace_reinforcement_unit(idx, uids[0])
		check("a grey counter goes back to hand", bool(back.get("ok", false)), true)
		check("the counter leaves the map", gn.unit_state.has(str(uids[0])), false)
		check("the batch takes it back",
			(gn.due_reinforcements[idx].get("units", []) as Array).size(), count)
		check("no grey counter stays behind",
			(gn.due_reinforcements[idx].get("placed_uids", []) as Array).size(), 0)
		check("a counter that is not placed cannot go back",
			bool(gn.unplace_reinforcement_unit(idx, str(uids[0])).get("ok", false)), false)
		var again: Dictionary = gn.place_reinforcement_units(idx, str(legal[0]), [uids[0]])
		check("it can be placed again after coming back", int(again.get("placed", 0)), 1)
	# 「确认」收尾：没摆的照常入场，阶段照常往下走。
	gn.finish_reinforcement_decisions()
	var alive_after: int = 0
	for uid in gn.unit_state:
		if gn.is_alive(uid):
			alive_after += 1
	check("confirm lands every counter of the turn", alive_after - alive_before, total)
	check("the german phase opens the barrage after confirm",
		gn.phase, gn.Phase.PRE_BARRAGE)
	var gq = load("res://scripts/core/game_state.gd").new()
	check("2.4 has no reinforcements", gq.load_work("rostov-41", "2.4"), true)
	gq.phase = gq.Phase.REINFORCEMENT
	gq._open_reinforcement()
	check("a turn without batches never holds", gq.reinforcement_hold_pending, false)

	# ---------------------------------------------------------------- full drive keeps rolling
	var game = load("res://scripts/core/game_state.gd").new()
	check("drive loads", game.load_work("rostov-41", "2.1"), true)
	var guard := 0
	var rolled_turns := {}
	while not game.game_over and guard < 400:
		guard += 1
		if not game.last_initiative.is_empty():
			rolled_turns[game.turn] = true
		game.end_phase()
	check("the drive finishes", game.game_over, true)
	check("initiative rolls on later turns", rolled_turns.size() > 5, true)

	# ---------------------------------------------------------------- 1.6e declaration gate
	var gb = load("res://scripts/core/game_state.gd").new()
	check("1.6e scenario loads", gb.load_work("rostov-41", "2.4"), true)
	check("1.6e requires a declaration", gb.profile.barrage_declaration_required(), true)
	check("1.6b lets the german interrupt", gb.profile.air_strike_interrupt_side(), "axis")
	check("1.6b covers the soviet movement phase",
		gb.profile.air_strike_phases("axis").has("movement"), true)

	# 1.6b：德军空袭可跨到苏军的炮击/移动/进击阶段，所以不能在自己的
	# 进击阶段结束时作废；到苏军进击阶段结束才作废。苏军自己的空袭只在
	# 共同炮击阶段，炮击一结束就作废。
	var gexp = load("res://scripts/core/game_state.gd").new()
	gexp.load_work("rostov-41", "2.1")
	gexp.setup_active = false
	gexp.weather = "clear"
	gexp.active_side = "axis"
	gexp.phase = gexp.Phase.EXPLOITATION
	gexp.begin_phase()
	gexp.barrage.air_available["axis"] = 2
	gexp.barrage.air_used["axis"] = 0
	gexp._expire_air_if_closed()
	check("German air survives his own Exploitation", gexp.air_remaining("axis") > 0, true)
	gexp.active_side = "soviet"
	gexp.phase = gexp.Phase.BARRAGE
	gexp.begin_phase()
	gexp.barrage.air_available["soviet"] = 2
	gexp.barrage.air_used["soviet"] = 0
	gexp._expire_air_if_closed()
	check("German air survives the Soviet Barrage", gexp.air_remaining("axis") > 0, true)
	check("Soviet air is lost after the common Barrage", gexp.air_remaining("soviet"), 0)
	gexp.phase = gexp.Phase.MOVEMENT
	gexp.begin_phase()
	gexp._expire_air_if_closed()
	check("German air survives Soviet Movement", gexp.air_remaining("axis") > 0, true)
	gexp.phase = gexp.Phase.EXPLOITATION
	gexp.begin_phase()
	gexp._expire_air_if_closed()
	check("German air is lost after Soviet Exploitation", gexp.air_remaining("axis"), 0)

	gb.phase = gb.Phase.BARRAGE
	gb.active_side = "soviet"
	gb.barrage.air_available["soviet"] = 2
	var air_hexes: Array = gb.air_targets("soviet")
	var tgt := ""
	var guns: Array = []
	for hx in gb.hexes:
		if not air_hexes.has(hx):
			continue
		var cand: Array = gb.barrage_units_for_target(str(hx), "soviet")
		if cand.size() >= 2:
			tgt = str(hx)
			guns = cand.duplicate()
			break
	check("1.6e finds a hex with two guns", tgt != "", true)
	if tgt != "":
		check("nothing spent before the first shot", gb.barrage_spent(tgt), false)
		var decl: Dictionary = gb.declare_barrage(tgt, [guns[0], guns[1]], "soviet")
		check("two guns and one air strike declare at once", bool(decl.get("ok", false)), true)
		check("both guns sit on the declaration", gb.barrage_declared(tgt).size(), 2)
		var again: Dictionary = gb.declare_barrage(tgt, [guns[0]])
		check("re-declaring a gun adds nothing", (again.get("added", []) as Array).is_empty(), true)
		check("the declaration list is unchanged", gb.barrage_declared(tgt).size(), 2)
		var first: Dictionary = gb.resolve_barrage(str(guns[0]), tgt)
		check("the first declared gun fires", bool(first.get("ok", false)), true)
		check("the hex is spent after the first shot", gb.barrage_spent(tgt), true)
		check("fresh declarations are locked once firing starts",
			bool(gb.declare_barrage(tgt, [], "soviet").get("ok", true)), false)
		check("the declared air strike may resolve between guns",
			bool(gb.resolve_air_strike("soviet", tgt).get("ok", false)), true)
		var second: Dictionary = gb.resolve_barrage(str(guns[1]), tgt)
		check("the second declared gun fires in order", bool(second.get("ok", false)), true)
		check("both shots land on the hex", int(gb.barrage.counts.get(tgt, 0)), 2)
		check("air strikes use their own limit", int(gb.barrage.air_used["soviet"]), 1)
		check("1.6e lets the firing side choose air strike losses",
			gb.profile.air_step_loss_chooser(), "firing")

	# ---------------------------------------------------------------- 2.2 / R7 west of the Krinka–Mius
	var gw = load("res://scripts/core/game_state.gd").new()
	check("2.2 scenario loads", gw.load_work("rostov-41", "2.1"), true)
	var gprof = gw.profile
	var river_line: Array = gprof._krinka_mius_line(gw.hexes)
	check("R7 river runs on hex edges", river_line.size(), 59)
	check("R7 river starts at the 14.32 north-east corner",
		river_line[0].distance_to(Vector2(1259.1, 259.5)) < 1.0, true)
	check("R7 river ends at the 27.10 north-east corner",
		river_line[river_line.size() - 1].distance_to(Vector2(2423.0, 2586.0)) < 1.0, true)
	check("R7 ignores the Krinka source row (xx.30 以南才算)",
		gprof.is_west_of_krinka_mius(gw, "14.32"), false)
	check("R7 puts 15.30 on the west bank", gprof.is_west_of_krinka_mius(gw, "15.30"), true)
	check("R7 puts 16.30 on the east bank", gprof.is_west_of_krinka_mius(gw, "16.30"), false)
	check("R7 puts 17.30 on the east bank", gprof.is_west_of_krinka_mius(gw, "17.30"), false)
	check("R7 keeps the Krinka lake west", gprof.is_west_of_krinka_mius(gw, "18.25"), true)
	check("R7 puts Uspenskaya east", gprof.is_west_of_krinka_mius(gw, "24.24"), false)
	check("R7 keeps 26.20 west of the Mius", gprof.is_west_of_krinka_mius(gw, "26.20"), true)
	check("R7 puts the confluence hex east", gprof.is_west_of_krinka_mius(gw, "27.20"), false)
	check("R7 puts 28.20 east", gprof.is_west_of_krinka_mius(gw, "28.20"), false)
	check("R7 puts the Mius mouth east", gprof.is_west_of_krinka_mius(gw, "27.10"), false)
	check("R7 puts 28.10 east", gprof.is_west_of_krinka_mius(gw, "28.10"), false)
	check("R7 needs a real hex", gprof.is_west_of_krinka_mius(gw, ""), false)
	var west_n: int = gprof.soviet_west_vp_penalty(gw)
	check("R7 counts the eight soviets the 2.1 setup leaves in the pocket", west_n, 8)
	check("R7 stays out of the running score", int(gw.compute_vp()["vp"]), 0)
	var west_uid := ""
	for uid in gw.unit_state:
		if gw.is_alive(uid) and gw.unit_side(uid) == "soviet" \
				and gprof.is_west_of_krinka_mius(gw, str(gw.unit_state[uid]["hex"])):
			west_uid = str(uid)
			break
	check("R7 finds a west unit", west_uid != "", true)
	if west_uid != "":
		gw.unit_state[west_uid]["oos"] = true
		check("R7 skips an unsupplied unit", gprof.soviet_west_vp_penalty(gw), west_n - 1)
		gw.unit_state[west_uid]["oos"] = false
	gw.game_over = true
	var fin: Dictionary = gw.compute_vp()
	check("R7 bites at game end", int(fin["vp"]), -west_n)
	check("R7 shows in the details", "Krinka/Mius" in " ".join(fin["details"]), true)

	# ---------------------------------------------------------------- 2.2 west penalty
	var gv2 = load("res://scripts/core/game_state.gd").new()
	check("2.2 loads", gv2.load_work("rostov-41", "2.2"), true)
	gv2.game_over = true
	var vp2: Dictionary = gv2.compute_vp()
	check("2.2 charges a flat -1 whatever the pocket holds",
		int(vp2["vp"]), -1)
	gv2.game_over = false

	# ---------------------------------------------------------------- 1.3c move through
	var gm = load("res://scripts/core/game_state.gd").new()
	gm.load_work("rostov-41", "2.1")
	gm.active_side = "axis"
	gm.phase = gm.Phase.MOVEMENT
	var muid := _first_unit(gm, "axis")
	var mfrom := str(gm.unit_state[muid]["hex"])
	var mfield: Dictionary = gm.walk_field(muid)
	var mdist: Dictionary = mfield.get("dist", {})
	var mto := ""
	var mmid := ""
	for hx in mdist:
		if not is_equal_approx(float(mdist[hx]), 2.0):
			continue
		var mp: Array = gm.path_from(mfield, str(hx))
		if mp.size() == 3 and str(mp[0]) == mfrom:
			mto = str(hx)
			mmid = str(mp[1])
			break
	check("1.3c finds a two-hex move", mto != "", true)
	if mto != "":
		gm.control[mmid] = "soviet"
		gm.entered["axis"].erase(mmid)
		check("1.3c start not yet controlled", gm.control_of(mmid), "soviet")
		gm.move_unit(muid, mto)
		check("1.3c moved through hex becomes controlled", gm.control_of(mmid), "axis")
		check("1.3c moved through hex counts as entered",
			gm.entered["axis"].has(mmid), true)

	# ---------------------------------------------------------------- TEC "P" retreat
	var gp = load("res://scripts/core/game_state.gd").new()
	gp.load_work("rostov-41", "2.1")
	var puid := _first_unit(gp, "axis")
	gp.unit_state[puid]["hex"] = "29.02"
	gp.retreat_unit(puid, "29.01", 1)
	check("TEC P destroys a unit forced to retreat across a major river",
		gp.is_alive(puid), false)

	# ------------------------------------------- 审查修正：标记面值 / 重建 / 天气 / 先手
	var ga = load("res://scripts/core/game_state.gd").new()
	ga.load_work("rostov-41", "2.1")
	check("air strike rating: German 4", ga.profile.air_strike_rating("axis"), 4)
	check("air strike rating: Soviet 3", ga.profile.air_strike_rating("soviet"), 3)
	check("default weather is Clear (2.4 overrides via scenario)",
		ga.profile.default_weather(), "clear")
	check("clear gives German initiative +1",
		ga.profile.initiative_german_bonus("clear", "axis"), 1)
	check("clear gives Soviet no initiative bonus",
		ga.profile.initiative_german_bonus("clear", "soviet"), 0)
	check("mud gives nobody a bonus",
		ga.profile.initiative_german_bonus("mud", "axis"), 0)
	check("Pio Btn (60) has no infantry cross: never reconstructs",
		ga.profile.is_reconstructable(ga.unit_def("C063")), false)
	check("AT Btn (521) has no infantry cross: never reconstructs",
		ga.profile.is_reconstructable(ga.unit_def("C145")), false)
	var rifle := ""
	for uid2 in ga.unit_state:
		var def2: Dictionary = ga.unit_def(uid2)
		if str(def2.get("type", "")) == "infantry" and not bool(def2.get("motorized", false)) \
				and int(def2.get("movement", 0)) == 4:
			rifle = str(uid2)
			break
	check("a leg rifle regiment does reconstruct", rifle != "" and ga.profile.is_reconstructable(ga.unit_def(rifle)), true)

	# ② DG 半值按 half-up：3 级炮掉 DG 是 2，不是 1。
	var gun3 := ""
	for uid3 in ga.unit_state:
		if ga.base_barrage(uid3) == 3 and ga.is_alive(uid3):
			gun3 = str(uid3)
			break
	check("found a 3-barrage artillery", gun3 != "", true)
	if gun3 != "":
		ga.unit_state[gun3]["dg"] = true
		check("DG halves a 3-barrage gun up to 2", ga.effective_barrage(gun3), 2)

	# ⑧ 带 road+railroad 的格边仍按公路价。
	check("road+railroad counts as road", ga._has_road_token("road+railroad"), true)
	check("railroad alone is not road", ga._has_road_token("railroad"), false)

	# ④ 2.2 不罚德军装甲/炮兵损失。
	gv2.game_over = true
	var vp2b: Dictionary = gv2.compute_vp()
	gv2.eliminated.append({"side": "axis", "class": "armor", "steps": 2,
		"recon": false, "artillery": false})
	check("2.2 has no German loss penalty",
		int(gv2.compute_vp()["vp"]), int(vp2b["vp"]))
	gv2.game_over = false

	# ⑦ 2.2 的河西罚不看补给，2.1 看。
	var gwest = load("res://scripts/core/game_state.gd").new()
	gwest.load_work("rostov-41", "2.2")
	var suid2 := ""
	for uid4 in gwest.unit_state:
		if gwest.is_alive(uid4) and gwest.unit_side(uid4) == "soviet" \
				and not gwest.profile.is_west_of_krinka_mius(gwest, str(gwest.unit_state[uid4]["hex"])):
			suid2 = str(uid4)
			break
	check("found a Soviet unit east of the rivers", suid2 != "", true)
	if suid2 != "":
		var any0: int = gwest.profile.soviet_west_vp_penalty(gwest, false)
		var sup0: int = gwest.profile.soviet_west_vp_penalty(gwest, true)
		gwest.unit_state[suid2]["hex"] = "7.29"
		gwest.unit_state[suid2]["oos"] = true
		check("2.2 counts an OOS Soviet west of the rivers",
			gwest.profile.soviet_west_vp_penalty(gwest, false), any0 + 1)
		check("2.1 model ignores an OOS Soviet west of the rivers",
			gwest.profile.soviet_west_vp_penalty(gwest, true), sup0)

	# ⑥ (B) 值：必须"同时控制"整座多格地点，单纯曾进入不算。
	ga.profile._coheld.clear()
	for hx5 in ["45.08", "45.09", "46.08", "46.09", "47.09"]:
		ga.set_control(hx5, "axis")
	check("2.1 (B) records holding all five Rostov hexes at once",
		bool(ga.profile._coheld.get("axis", {}).get("Rostov", false)), true)
	ga.set_control("47.09", "soviet")
	ga.game_over = false
	var vpc: Dictionary = ga.compute_vp()
	check("2.1 pays the (B) value after losing one Rostov hex",
		int(vpc["vp"]), 5 + 3)
	check("2.1 detail shows Rostov +5", "，".join(vpc["details"]).contains("Rostov +5"), true)

	# ---------------------------------------------------------------- 沼泽 ZOC / 攻击
	# 2.0b/2.1c：沼泽本身不是“不能打”。摩托化单位在非 Freeze 天气不能进入，
	# 因此沼泽不在其 ZOC 内，也不能攻击；Freeze 可进入，就能攻击。
	# 3.2b：有道路的沼泽可以沿路进入，ZOC/攻击判定必须和 step_cost 一样认道路。
	var gz = load("res://scripts/core/game_state.gd").new()
	gz.load_work("rostov-41", "2.1")
	gz.weather = "clear"
	gz.invalidate_zoc()
	var mot := "C001"
	check("swamp target has a Soviet defender", not gz.enemy_units_at("28.10", "axis").is_empty(), true)
	check("motorized cannot enter a roadless swamp in Clear",
		gz.step_cost(mot, "27.10", "28.10") >= gz.INF, true)
	check("motorized alone cannot enter a roadless swamp in Clear",
		gz.can_enter_for_zoc(mot, "27.10", "28.10"), false)
	check("motorized cannot attack a roadless swamp in Clear",
		gz.can_attack_from(mot, "28.10"), false)
	check("blocked attack explains the swamp",
		gz.attack_block_reason(mot, "28.10").contains("沼泽"), true)
	check("the bridge/track-side stack can attack the same swamp",
		gz.can_attack_from("C003", "28.10"), true)
	check("allowed attack has no block reason",
		gz.attack_block_reason("C003", "28.10"), "")

	gz.weather = "freeze"
	gz.invalidate_zoc()
	check("motorized can enter a roadless swamp in Deep Freeze",
		gz.step_cost(mot, "27.10", "28.10") < gz.INF, true)
	check("motorized projects ZOC into a roadless swamp in Deep Freeze",
		gz.zoc_hexes("axis").has("28.10"), true)
	check("motorized can attack a roadless swamp in Deep Freeze",
		gz.can_attack_from(mot, "28.10"), true)

	gz.weather = "clear"
	gz.invalidate_zoc()
	gz.unit_state[mot]["hex"] = "15.06"
	gz.invalidate_zoc()
	check("motorized can enter a road swamp along the road",
		gz.step_cost(mot, "15.06", "14.05") < gz.INF, true)
	check("road swamp is inside the motorized ZOC",
		gz.zoc_hexes("axis").has("14.05"), true)
	check("road swamp can be attacked from the road side",
		gz.can_attack_from(mot, "14.05"), true)

	# 非摩托化单位可以进入沼泽：左移 1 列，且不能突击。
	gz.unit_state["C123"]["hex"] = "27.10"
	gz.unit_state[mot]["hex"] = "28.10"
	check("leg infantry can attack into a swamp",
		gz.can_attack_from("C123", "28.10"), true)
	check("swamp gives the defender a left shift",
		gz.defender_shift("28.10"), -1)
	check("swamp cannot be overrun",
		gz.overrun_allowed_hx("28.10"), false)

	print("ALL ROSTOV SPECIAL TESTS PASS" if fails == 0 else "%d FAILURES" % fails)
	quit()
