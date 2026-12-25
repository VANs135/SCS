extends SceneTree

## 5.5–5.12 胜利条件结构化后：能自动判的 obj 要真判，判不了的显式记人工。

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
	var st = await _boot("5.8")
	check("5.8 victory is structured", typeof(st.scenario.get("victory")), TYPE_DICTIONARY)
	check("5.8 keeps the printed text",
		(st.scenario["victory"].get("text", []) as Array).size(), 5)
	check("5.8 has three objectives",
		(st.scenario["victory"].get("objectives", []) as Array).size(), 3)
	var map58: Array = st.profile.vp_map_hexes(st)
	check("5.8 exposes six VP hexes on the map", map58.size(), 6)
	var neutral58 := 0
	for hx in map58:
		if not ["german", "allied"].has(str(st.control_of(hx))):
			neutral58 += 1
	check("5.8 VP hexes are never neutral", neutral58, 0)
	var vp: Dictionary = st.compute_vp()
	check("5.8 scores nothing at the start", int(vp.get("vp", -1)), 0)
	check("5.8 evaluates all three objectives", int(vp.get("manual", -1)), 0)
	check("5.8 objective count in details", (vp.get("details", []) as Array).size(), 3)
	check("5.8 outcome is computed without manual objectives", bool(vp.get("provisional", true)), false)
	check("5.8 no winner before the scenario ends", bool(vp.get("allied_win", true)), false)
	check("5.8 no German winner before the scenario ends", bool(vp.get("german_win", true)), false)
	check("5.8 Turn 10 starts with the Germans", st.active_side, "german")
	check("5.8 Allied source is C1.13", st.supply_sources("allied"), ["C.1.13"])
	check("5.8 German supply includes C18.01", st.supply_sources("german").has("C.18.1"), true)
	var opening_turn: int = st.turn
	st._end_player_turn()
	check("5.8 skips the Allied half of Turn 10", st.turn, opening_turn + 1)
	check("5.8 Allies act first on Turn 11", st.active_side, "allied")

	# Isolate the route from setup occupancy and unbuilt bridges.
	for uid in st.unit_state:
		st.unit_state[uid]["hex"] = ""
	st.bridges.clear()
	st.invalidate_zoc()
	check("5.8 the clear route can supply Uden", st.supply_map("allied").has("C.31.9"), true)
	st.game_over = true
	var vp_end: Dictionary = st.compute_vp()
	check("5.8 any other result is an Allied win at the end", vp_end["allied_win"], true)
	check("5.8 final summary names the Allied winner", st.vp_summary().contains("盟军胜利"), true)
	var german := ""
	for uid in st.unit_defs:
		if str(st.unit_def(uid).get("side", "")) == "german":
			german = uid
			break
	check("5.8 finds a German unit to cut the trace", german != "", true)
	if german != "":
		st._place_unit(german, "C.1.13", false)
		st.invalidate_zoc()
		check("5.8 cutting the trace on the last turn gives the German win",
			st.compute_vp()["german_win"], true)
		check("5.8 final summary names the German winner", st.vp_summary().contains("德军胜利"), true)
		st.vp_ledger.clear()
		for k in range(11, 15):
			st.turn = k
			st.profile.on_player_turn_end(st, "german")
		st.unit_state[german]["hex"] = ""
		st.invalidate_zoc()
		check("5.8 four consecutive cuts still win after supply is restored",
			st.compute_vp()["german_win"], true)
		st.vp_ledger.erase("ins_blocked_supply:minor:12")
		st.invalidate_zoc()
		check("5.8 a break in the streak prevents the minor win",
			st.compute_vp()["german_win"], false)

	for hx in ["C.16.15", "C.17.15", "C.15.13", "C.16.12", "C.31.9", "C.12.23"]:
		st.set_control(hx, "german")
	var vp2: Dictionary = st.compute_vp()
	check("5.8 German decisive fires on the four printed places", vp2["german_win"], true)
	st.set_control("C.31.9", "allied")
	check("5.8 losing one place cancels the decisive win", st.compute_vp()["german_win"], false)

	var a11 = await _boot("5.11")
	var v11: Dictionary = a11.compute_vp()
	check("5.11 keeps four objectives",
		(a11.scenario["victory"].get("objectives", []) as Array).size(), 4)
	check("5.11 starts with no empty-set exit VP", int(v11.get("vp", -1)), 0)
	check("5.11 marks no objectives manual", int(v11.get("manual", -1)), 0)
	check("5.11 win line is 13 VP", int(a11.scenario["victory"].get("winAtVp", -1)), 13)
	check("5.11 max includes the 15 per-turn supply VP", int(v11.get("max", 0)), 19)
	var ring: Array = a11.profile._ring_of(a11, "E_Top.41.20", 1)
	check("5.11 ring is seven hexes", ring.size(), 7)
	var map511: Array = a11.profile.vp_map_hexes(a11)
	check("5.11 VP layer covers the whole ring", map511.size(), 7)
	var neutral511 := 0
	for hx in map511:
		if not ["german", "allied"].has(str(a11.control_of(hx))):
			neutral511 += 1
	check("5.11 VP hexes are never neutral", neutral511, 0)
	_check_end_turn_supply_vp()
	# 5.11 逐回合补给/forfeit 账本：3 个补给回合 + 第 13 回合 2 组 forfeit。
	for t in [3, 4, 5]:
		a11.vp_ledger["ins_supply:supply_per_turn:%d" % t] = 1
	a11.reinforcement_log.append({"side": "allied", "turn": 13, "count": 2, "groups": 2})
	a11.profile._vp_cache.clear()
	a11.profile._vp_key = ""
	var v11b: Dictionary = a11.compute_vp()
	check("5.11 per-turn supply and forfeit are scored",
		int(v11b.get("vp", 0)), -1)

	var a12 = await _boot("5.12")
	var v12: Dictionary = a12.compute_vp()
	check("5.12 Guards exit does not fire with zero Guards on map",
		bool(v12.get("allied_win", true)), false)
	check("5.12 no winner before the scenario ends",
		bool(v12.get("german_win", true)), false)
	a12.game_over = true
	a12.profile._vp_cache.clear()
	a12.profile._vp_key = ""
	var v12_end: Dictionary = a12.compute_vp()
	check("5.12 no ring/exit falls through to German default at the end",
		bool(v12_end.get("german_win", false)), true)
	check("5.12 has a German default", str(a12.scenario["victory"].get("defaultWinner", "")), "german")

	var a10 = await _boot("5.10")
	var v10: Dictionary = a10.compute_vp()
	check("5.10 keeps two objectives",
		(a10.scenario["victory"].get("objectives", []) as Array).size(), 2)
	check("5.10 exit steps is automated", int(v10.get("manual", -1)), 0)
	check("5.10 no winner before the scenario ends",
		bool(v10.get("german_win", true)), false)
	a10.game_over = true
	a10.profile._vp_cache.clear()
	a10.profile._vp_key = ""
	var v10_end: Dictionary = a10.compute_vp()
	check("5.10 starts with the German default at the end",
		bool(v10_end.get("german_win", false)), true)
	var trace_ok := false
	for line in v10_end.get("details", []):
		if "XXX 补给线" in str(line) and "A.42.7" in str(line):
			trace_ok = true
	check("5.10 evaluates the C48.07→A42.07 trace", trace_ok, true)
	# 10 步装甲出图但补给线未通：exit 目标本身达成，但 requires 不满足，
	# 不得单独判盟军胜；应落到 defaultWinner=german。
	for uid in ["INS-0567", "INS-0568", "INS-0569", "INS-0601", "INS-0602"]:
		var ud10: Dictionary = a10.unit_def(uid)
		a10.exit_log.append({"side": "allied", "uid": uid,
			"division": str(ud10.get("division", "")),
			"steps": int(ud10.get("steps", 1)), "turn": 17, "hex": "A.42.7"})
	a10.profile._vp_cache.clear()
	a10.profile._vp_key = ""
	var v10b: Dictionary = a10.compute_vp()
	check("5.10 10-step exit without trace does not win",
		bool(v10b.get("allied_win", true)), false)
	check("5.10 no trace falls through to German default",
		bool(v10b.get("german_win", false)), true)

	# 5.5：只清点「下莱茵河北岸」的盟军；A.43.13 是南岸（Driel 侧）。
	var a5 = await _boot("5.5")
	check("5.5 uses the clear-play-area objective",
		str(a5.scenario["victory"]["objectives"][0].get("type", "")), "clear_play_area")
	var v5: Dictionary = a5.compute_vp()
	check("5.5 starts with Germans not winning", bool(v5.get("german_win", true)), false)
	check("5.5 has nothing left for manual judging", int(v5.get("manual", -1)), 0)
	# 复现日志终局：所有北岸盟军清空，仅剩一支盟军在南岸 A.43.13。
	a5.game_over = true
	var keep_uid := ""
	for uid in a5.unit_state.keys():
		if not a5.is_alive(uid) or a5.unit_side(uid) != "allied":
			continue
		if keep_uid == "":
			keep_uid = str(uid)
		else:
			a5.eliminate_unit(str(uid))
	check("5.5 keeps one Allied unit for bank check", keep_uid != "", true)
	a5._place_unit(keep_uid, "A.43.13", false)
	a5.profile._vp_cache.clear()
	a5.profile._vp_key = ""
	var v5_south: Dictionary = a5.compute_vp()
	check("5.5 lone ally on south bank A.43.13 does not block German win",
		bool(v5_south.get("german_win", false)), true)
	check("5.5 lone ally on south bank is not an Allied win",
		bool(v5_south.get("allied_win", true)), false)
	# 同一支盟军放到北岸 A.45.14（Oosterbeek）则应继续阻止德军胜利。
	a5._place_unit(keep_uid, "A.45.14", false)
	a5.profile._vp_cache.clear()
	a5.profile._vp_key = ""
	var v5_north: Dictionary = a5.compute_vp()
	check("5.5 ally on north bank A.45.14 blocks German win",
		bool(v5_north.get("german_win", true)), false)
	check("5.5 unmet clear objective falls through to Allied default",
		bool(v5_north.get("allied_win", false)), true)
	# 5.6：“路桥北段”= 桥北桥头 A.49.6（红魔据守处），不是桥格本身。
	var a6 = await _boot("5.6")
	check("5.6 bridge north uses control_hexes",
		str(a6.scenario["victory"]["objectives"][0].get("type", "")), "control_hexes")
	check("5.6 bridge north hex is A.49.6",
		a6.scenario["victory"]["objectives"][0].get("hexes", []), ["A.49.6"])
	var v6: Dictionary = a6.compute_vp()
	check("5.6 has nothing left for manual judging", int(v6.get("manual", -1)), 0)
	check("5.6 has both sides of the bridge objective",
		(a6.scenario["victory"].get("objectives", []) as Array).size(), 2)
	check("5.6 bridge starts under Allied control",
		a6.control_of("A.49.6"), "allied")
	check("5.6 Frost's 1 Para Bde holds A.49.6",
		a6.hex_units_side("A.49.6", "allied").size() > 0, true)
	check("5.6 no winner before the scenario ends",
		bool(v6.get("allied_win", true)), false)
	check("5.6 starts without a German bridge win",
		bool(v6.get("german_win", true)), false)
	a6.game_over = true
	a6.profile._vp_cache.clear()
	a6.profile._vp_key = ""
	var v6_end: Dictionary = a6.compute_vp()
	check("5.6 Allied control wins at the end",
		bool(v6_end.get("allied_win", false)), true)
	# 控制权易手：德军控制桥头时只能德军胜，盟军控制时只能盟军胜。
	for uid in a6.hex_units_side("A.49.6", "allied"):
		a6.eliminate_unit(uid)
	a6.set_control("A.49.6", "german")
	a6.profile._vp_cache.clear()
	a6.profile._vp_key = ""
	var v6g: Dictionary = a6.compute_vp()
	check("5.6 German control of the north bridge wins",
		bool(v6g.get("german_win", false)), true)
	check("5.6 German control does not also win for Allies",
		bool(v6g.get("allied_win", true)), false)
	a6.set_control("A.49.6", "allied")
	a6.profile._vp_cache.clear()
	a6.profile._vp_key = ""
	var v6a: Dictionary = a6.compute_vp()
	check("5.6 Allied control of the north bridge wins",
		bool(v6a.get("allied_win", false)), true)
	check("5.6 Allied control does not also win for Germany",
		bool(v6a.get("german_win", true)), false)
	# 5.7：五个地名格全部可自动判。
	var a7 = await _boot("5.7")
	var v7: Dictionary = a7.compute_vp()
	check("5.7 five places unmet at start", bool(v7.get("allied_win", true)), false)
	check("5.7 has nothing left for manual judging", int(v7.get("manual", -1)), 0)
	var map57: Array = a7.profile.vp_map_hexes(a7)
	check("5.7 VP layer covers five places", map57.size(), 5)
	var neutral57 := 0
	for hx in map57:
		if not ["german", "allied"].has(str(a7.control_of(hx))):
			neutral57 += 1
	check("5.7 VP hexes are never neutral", neutral57, 0)
	# 5.9：与 5.6 一致，安恒路桥北侧桥头 + 河北相邻两格。
	var a9 = await _boot("5.9")
	var v9: Dictionary = a9.compute_vp()
	check("5.9 has two objectives",
		(a9.scenario["victory"].get("objectives", []) as Array).size(), 2)
	check("5.9 has nothing left for manual judging", int(v9.get("manual", -1)), 0)
	check("5.9 north bridgehead is A.49.6",
		a9.scenario["victory"]["objectives"][0].get("hexes", []), ["A.49.6"])
	var map59: Array = a9.profile.vp_map_hexes(a9)
	check("5.9 VP layer marks the north bridgehead", map59, ["A.49.6"])
	check("5.9 bridgehead VP is not neutral",
		["german", "allied"].has(str(a9.control_of("A.49.6"))), true)
	# 5.9 次要胜利同样只认下莱茵河北岸：南岸相邻两格不算，北岸相邻两格才算。
	var minor59: Dictionary = a9.scenario["victory"]["objectives"][1]
	var pair_uid: Array = []
	for uid in a9.unit_defs.keys():
		if a9.unit_side(str(uid)) == "allied":
			pair_uid.append(str(uid))
			if pair_uid.size() == 2:
				break
	check("5.9 keeps two Allied units for Rhine bank check", pair_uid.size(), 2)
	if pair_uid.size() == 2:
		a9._place_unit(pair_uid[0], "A.43.13", false)
		a9._place_unit(pair_uid[1], "A.43.12", false)
		var minor59_south: Dictionary = a9.profile._eval_objective(a9, minor59)
		check("5.9 south-bank adjacent pair does not meet minor victory",
			bool(minor59_south.get("met", true)), false)
		a9._place_unit(pair_uid[0], "A.45.14", false)
		a9._place_unit(pair_uid[1], "A.45.13", false)
		var minor59_north: Dictionary = a9.profile._eval_objective(a9, minor59)
		check("5.9 north-bank adjacent pair meets minor victory",
			bool(minor59_north.get("met", false)), true)

	print("INS VICTORY ", "ALL PASS" if fails == 0 else "FAILS=%d" % fails)
	quit(0 if fails == 0 else 1)


func _check_end_turn_supply_vp() -> void:
	var s := GameState.new()
	s.load_work("it-never-snows", "5.11")
	s.turn = 3
	s.phase = GameState.Phase.DG_REMOVAL
	s.active_side = "allied"
	s.unit_state.clear()
	s.bridges.clear()
	s.invalidate_zoc()
	var source := "E_Bot.36.17"
	var key := "ins_supply:supply_per_turn:3"
	check("5.11 printed source connects to Uden on a clear board",
		s.profile._xxx_trace_to(s, "C.31.9", [source]), true)
	s.cleanup("allied")
	s._end_player_turn()
	check("5.11 no VP is booked in the Allied player turn", s.vp_ledger.has(key), false)
	for uid in s.unit_defs:
		if s.unit_side(uid) == "german":
			s._place_unit(uid, source, false)
			break
	s.invalidate_zoc()
	s._end_player_turn()
	check("5.11 a cut on the German player turn prevents the VP", s.vp_ledger.get(key), 0)
	s.unit_state.clear()
	s.active_side = "german"
	s.invalidate_zoc()
	s._end_player_turn()
	check("5.11 an open route scores at the end of the full turn",
		s.vp_ledger.get("ins_supply:supply_per_turn:4"), 1)
