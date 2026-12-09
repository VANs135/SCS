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
	check("5.8 marks the two streak objectives manual", int(vp.get("manual", -1)), 2)
	check("5.8 objective count in details", (vp.get("details", []) as Array).size(), 3)
	check("5.8 is provisional while manual objectives remain", bool(vp.get("provisional", false)), true)
	check("5.8 no winner before the scenario ends", bool(vp.get("allied_win", true)), false)
	check("5.8 no German winner before the scenario ends", bool(vp.get("german_win", true)), false)
	# 胜利闸门：进行中只算 VP/明细，结束时才放行胜者。
	st.game_over = true
	st.profile._vp_cache.clear()
	st.profile._vp_key = ""
	var vp_end: Dictionary = st.compute_vp()
	check("5.8 any other result is an Allied win at the end",
		bool(vp_end.get("allied_win", false)), true)
	check("5.8 default is not pre-empted by manual at the end",
		bool(vp_end.get("german_win", true)), false)
	for hx in ["C.16.15", "C.17.15", "C.15.13", "C.16.12", "C.31.9", "C.12.23"]:
		# 控制格要求格内没有敌方单位：先把守桥的盟军清掉，再判德军控制。
		for uid in st.hex_units_side(hx, "allied"):
			st.eliminate_unit(uid)
		st.set_control(hx, "german")
	var vp2: Dictionary = st.compute_vp()
	check("5.8 German decisive fires on the four printed places",
		bool(vp2.get("german_win", false)), true)
	check("5.8 decisive overrides the Allied default",
		bool(vp2.get("allied_win", true)), false)
	for hx in ["C.31.9"]:
		st.set_control(hx, "allied")
	var vp3: Dictionary = st.compute_vp()
	print("5.8 after retake control C31.9=", st.control_of("C.31.9"), " vp=", vp3)
	check("5.8 losing one place cancels the decisive win",
		bool(vp3.get("german_win", false)), false)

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

	# 5.5：战场就是下莱茵河北岸的袋形阵地，判「战场内清空盟军」。
	var a5 = await _boot("5.5")
	check("5.5 uses the clear-play-area objective",
		str(a5.scenario["victory"]["objectives"][0].get("type", "")), "clear_play_area")
	var v5: Dictionary = a5.compute_vp()
	check("5.5 starts with Germans not winning", bool(v5.get("german_win", true)), false)
	check("5.5 has nothing left for manual judging", int(v5.get("manual", -1)), 0)
	# 5.6：“路桥北段”= 桥格 A.48.5 的北半，按控制桥格判。
	var a6 = await _boot("5.6")
	check("5.6 bridge north uses control_hexes",
		str(a6.scenario["victory"]["objectives"][0].get("type", "")), "control_hexes")
	check("5.6 bridge north hex is A.48.5",
		a6.scenario["victory"]["objectives"][0].get("hexes", []), ["A.48.5"])
	var v6: Dictionary = a6.compute_vp()
	check("5.6 has nothing left for manual judging", int(v6.get("manual", -1)), 0)
	check("5.6 has both sides of the bridge objective",
		(a6.scenario["victory"].get("objectives", []) as Array).size(), 2)
	check("5.6 bridge starts under German control",
		a6.control_of("A.48.5"), "german")
	check("5.6 no winner before the scenario ends",
		bool(v6.get("german_win", true)), false)
	check("5.6 starts without an Allied bridge win",
		bool(v6.get("allied_win", true)), false)
	a6.game_over = true
	a6.profile._vp_cache.clear()
	a6.profile._vp_key = ""
	var v6_end: Dictionary = a6.compute_vp()
	check("5.6 German control wins at the end",
		bool(v6_end.get("german_win", false)), true)
	# 控制权易手：盟军控制桥格时只能盟军胜，德军控制时只能德军胜。
	a6.set_control("A.48.5", "allied")
	a6.profile._vp_cache.clear()
	a6.profile._vp_key = ""
	var v6a: Dictionary = a6.compute_vp()
	check("5.6 Allied control of the north bridge wins",
		bool(v6a.get("allied_win", false)), true)
	check("5.6 Allied control does not also win for Germany",
		bool(v6a.get("german_win", true)), false)
	for uid in a6.hex_units_side("A.48.5", "allied"):
		a6.eliminate_unit(uid)
	a6.set_control("A.48.5", "german")
	a6.profile._vp_cache.clear()
	a6.profile._vp_key = ""
	var v6g: Dictionary = a6.compute_vp()
	check("5.6 German control of the north bridge wins",
		bool(v6g.get("german_win", false)), true)
	check("5.6 German control does not also win for Allies",
		bool(v6g.get("allied_win", true)), false)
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
	# 5.9：安恒全桥格 + 河北相邻两格。
	var a9 = await _boot("5.9")
	var v9: Dictionary = a9.compute_vp()
	check("5.9 has two objectives",
		(a9.scenario["victory"].get("objectives", []) as Array).size(), 2)
	check("5.9 has nothing left for manual judging", int(v9.get("manual", -1)), 0)
	check("5.9 bridge hex is A.48.5",
		a9.scenario["victory"]["objectives"][0].get("hexes", []), ["A.48.5"])
	var map59: Array = a9.profile.vp_map_hexes(a9)
	check("5.9 VP layer marks the bridge", map59.size(), 1)
	check("5.9 bridge VP is not neutral",
		["german", "allied"].has(str(a9.control_of("A.48.5"))), true)

	print("INS VICTORY ", "ALL PASS" if fails == 0 else "FAILS=%d" % fails)
	quit(0 if fails == 0 else 1)
