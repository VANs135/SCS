extends SceneTree

## INS_test2 复盘四条：出图冻结、5.12 L 入口、出图步数、5.10 装甲认定，
## 以及离图虚拟格的点击命中权重。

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


func _boot(sid: String):
	var app = load("res://main.tscn").instantiate()
	app.work_id = "it-never-snows"
	app.scenario_id = sid
	app.game_mode = "SOLO"
	app.player_side = "allied"
	root.add_child(app)
	for i in 8:
		await process_frame
	return app.state


func _run() -> void:
	# 1. 出图后状态冻结：移动记录、DG、补给统计都不再动。
	var st = await _boot("5.12")
	var uid := "INS-0494"  # 2/1 Gren，两血，减损后只剩一步
	st._place_unit(uid, "E_Top.62.27", true)
	st.unit_state[uid]["dg"] = true
	st.unit_state[uid]["oos"] = false
	st.unit_state[uid]["mp_spent"] = 0.5
	st.unit_state[uid]["moved"] = true
	var exit_hex := ""
	for hx in st.exit_hexes:
		exit_hex = str(hx)
		break
	check("5.12 builds an exit hex", exit_hex != "", true)
	check("exit accepted", st._exit_unit(uid, exit_hex, 1.0), true)
	check("exit records current one step", int(st.exit_log[0].get("steps", 0)), 1)
	check("exited flag set", st.is_exited(uid), true)
	st.active_side = "allied"
	st.phase = GameState.Phase.EXPLOITATION
	st.begin_phase()
	check("phase reset leaves exited moved flag", bool(st.unit_state[uid].get("moved", false)), true)
	check("phase reset leaves exited mp spent", float(st.unit_state[uid].get("mp_spent", 0.0)), 1.5)
	st.compute_supply("allied")
	check("exited unit not marked out of supply", bool(st.unit_state[uid].get("oos", false)), false)
	st.clear_dg("allied")
	check("exited unit keeps DG", bool(st.unit_state[uid].get("dg", false)), true)
	st.cleanup("allied")
	check("cleanup does not clear exited DG", bool(st.unit_state[uid].get("dg", false)), true)

	# 2. 5.12 只打 E 幅：L 用源库的 E 幅南缘东端两格；图外 D.4.1 被 in_play_area 滤掉。
	check("5.12 L resolves into play area", st.entry_area_hexes("L"),
		["E_Bot.56.0", "E_Bot.61.0"])
	for hx in ["E_Bot.56.0", "E_Bot.61.0"]:
		check("5.12 L target is in play: %s" % hx, st.profile.in_play_area(hx), true)
	var pool: Array = st._entry_pool(["L"], [])
	check("5.12 L pool has both E hexes", pool, ["E_Bot.56.0", "E_Bot.61.0"])
	check("5.12 L pool drops D.4.1", pool.has("D.4.1"), false)
	var ger: Dictionary = st.supply_map("german")
	check("5.12 German supply starts at L entry", ger.has("E_Bot.56.0"), true)
	check("5.12 supply source follows L entry", st.supply_sources("german").has("E_Bot.56.0"), true)
	# 5.12 第 4 回合的 107 装甲旅 11 枚全从 L 进场，必须能沿路走出入口格。
	st.turn = 4
	st.active_side = "german"
	st.due_reinforcements = st.table_reinforcement_batches().filter(
		func(b): return b.side == "german" and int(b.turn) == 4)
	check("5.12 turn 4 L batch exists", st.due_reinforcements.size(), 1)
	var l_ids: Array = st.due_reinforcements[0].units.map(func(u): return str(u.unitId))
	# 两格分放，避免 11 枚全压在一格；入场阶段允许超堆叠，1.5 只在移动/进击阶段末查。
	var first: Array = l_ids.slice(0, 6)
	var second: Array = l_ids.slice(6)
	check("5.12 L batch first half places 6",
		int(st.place_reinforcement_units(0, "E_Bot.56.0", first).get("placed", 0)), 6)
	check("5.12 L batch second half places 5",
		int(st.place_reinforcement_units(0, "E_Bot.61.0", second).get("placed", 0)), 5)
	check("5.12 L batch places 11 units total",
		st.stack_count("E_Bot.56.0", "german") + st.stack_count("E_Bot.61.0", "german"), 11)
	st.phase = GameState.Phase.ROAD_MARCH
	st.begin_phase()
	var stuck: Array = []
	for lid in l_ids:
		if (st.walk_field(str(lid)).get("dist", {}) as Dictionary).size() <= 1:
			stuck.append(str(lid))
	check("5.12 all 107 Pz Bde units can leave L", stuck, [])
	var marched := 0
	for lid in l_ids:
		var f: Dictionary = st.walk_field(str(lid))
		var dist: Dictionary = f.get("dist", {})
		var start := str(st.unit_state[lid].get("hex", ""))
		var dest := ""
		var best_d := -1
		for h in dist:
			var hs := str(h)
			if hs == start or st.stack_count(hs, "german") > 0 or st.is_exit_hex(hs):
				continue
			var dd := HexGrid.distance(hs, start)
			if dd > best_d:
				best_d = dd
				dest = hs
		if dest != "" and st.move_unit(str(lid), dest, dist, f):
			marched += 1
	check("5.12 L column road-marches clear of the entry",
		marched >= 7
		and st.stack_count("E_Bot.56.0", "german") <= 4
		and st.stack_count("E_Bot.61.0", "german") <= 4, true)

	# 3/4. 5.10 减损出图按当前步数；Guards 装甲连按编制计入。
	st = await _boot("5.10")
	var armor_units := ["INS-0498", "INS-0499", "INS-0500", "INS-0507", "INS-0508"]
	for u in armor_units:
		st.unit_state[u] = {"hex": "A.42.7", "eliminated": false, "mp_spent": 0.0}
		st._exit_unit(str(u), "A.42.7", 1.0)
	var detail := ""
	for line in st.compute_vp().get("details", []):
		if str(line).find("出图") >= 0 and str(line).find("装甲") >= 0:
			detail = str(line)
	check("5.10 Guards arm co counts 10 steps",
		detail.begins_with("已达成") and detail.find("10 步") >= 0, true)
	# 减损后 9 步不能算达成
	st = await _boot("5.10")
	for i in armor_units.size():
		var u: String = armor_units[i]
		st.unit_state[u] = {"hex": "A.42.7", "eliminated": false, "mp_spent": 0.0,
			"step_loss": i == 0}
		st._exit_unit(u, "A.42.7", 1.0)
	var detail9 := ""
	for line in st.compute_vp().get("details", []):
		if str(line).find("出图") >= 0 and str(line).find("装甲") >= 0:
			detail9 = str(line)
	check("5.10 reduced armor exits 9/10", detail9.find("9/10") >= 0, true)

	# 离图虚拟格与图外图幅真格近同心时虚拟格胜出；战场内真格更近时仍归真格。
	check("exit hex beats off-play cell",
		BoardView.hex_pick_score(40.0, true) < BoardView.hex_pick_score(25.0, false, true), true)
	check("nearer in-play hex still wins",
		BoardView.hex_pick_score(2500.0, true) > BoardView.hex_pick_score(1600.0, false, false), true)

	print("RESULT fails=", fails)
	quit(1 if fails > 0 else 0)
