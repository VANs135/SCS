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
	var vp: Dictionary = st.compute_vp()
	check("5.8 scores nothing at the start", int(vp.get("vp", -1)), 0)
	check("5.8 marks the two streak objectives manual", int(vp.get("manual", -1)), 2)
	check("5.8 objective count in details", (vp.get("details", []) as Array).size(), 3)
	check("5.8 is provisional while manual objectives remain", bool(vp.get("provisional", false)), true)
	for hx in ["C.16.15", "C.17.15", "C.15.13", "C.16.12", "C.31.9", "C.12.23"]:
		# 控制格要求格内没有敌方单位：先把守桥的盟军清掉，再判德军控制。
		for uid in st.hex_units_side(hx, "allied"):
			st.eliminate_unit(uid)
		st.set_control(hx, "german")
	var vp2: Dictionary = st.compute_vp()
	check("5.8 German decisive fires on the four printed places",
		bool(vp2.get("german_win", false)), true)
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
	check("5.11 ring is already held at setup", int(v11.get("vp", -1)), 2)
	check("5.11 marks two objectives manual", int(v11.get("manual", -1)), 2)
	check("5.11 win line is 13 VP", int(a11.scenario["victory"].get("winAtVp", -1)), 13)
	var ring: Array = a11.profile._ring_of(a11, "E_Top.41.20", 1)
	check("5.11 ring is seven hexes", ring.size(), 7)

	var a10 = await _boot("5.10")
	var v10: Dictionary = a10.compute_vp()
	check("5.10 keeps two objectives",
		(a10.scenario["victory"].get("objectives", []) as Array).size(), 2)
	check("5.10 exit steps is automated", int(v10.get("manual", -1)), 0)
	var trace_ok := false
	for line in v10.get("details", []):
		if "C.48.7" in str(line) and "A.42.7" in str(line):
			trace_ok = true
	check("5.10 evaluates the C48.07→A42.07 trace", trace_ok, true)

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
	# 5.7：五个地名格全部可自动判。
	var a7 = await _boot("5.7")
	var v7: Dictionary = a7.compute_vp()
	check("5.7 five places unmet at start", bool(v7.get("allied_win", true)), false)
	check("5.7 has nothing left for manual judging", int(v7.get("manual", -1)), 0)
	# 5.9：安恒全桥格 + 河北相邻两格。
	var a9 = await _boot("5.9")
	var v9: Dictionary = a9.compute_vp()
	check("5.9 has two objectives",
		(a9.scenario["victory"].get("objectives", []) as Array).size(), 2)
	check("5.9 has nothing left for manual judging", int(v9.get("manual", -1)), 0)
	check("5.9 bridge hex is A.48.5",
		a9.scenario["victory"]["objectives"][0].get("hexes", []), ["A.48.5"])

	print("INS VICTORY ", "ALL PASS" if fails == 0 else "FAILS=%d" % fails)
	quit(0 if fails == 0 else 1)
