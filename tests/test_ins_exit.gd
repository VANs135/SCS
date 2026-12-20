extends SceneTree

## 出图机制：剧本声明 exit 格，进入即出图，不留算子不改控制。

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


func _first_unit(st, division: String, utype: String = "") -> String:
	for uid in st.unit_defs:
		var d: Dictionary = st.unit_def(str(uid))
		if str(d.get("division", "")) != division:
			continue
		if utype != "" and str(d.get("type", "")) != utype:
			continue
		# 5.10/5.11 的 Guards 是增援，开局 unit_state 里还没有，测试临时补一条。
		if not st.unit_state.has(str(uid)):
			st.unit_state[str(uid)] = {"hex": "", "eliminated": false, "mp_spent": 0.0}
		if st.is_alive(str(uid)):
			return str(uid)
	return ""


func _run() -> void:
	# 5.10：A42.07 是印刷格，进格即出图，10 步装甲目标可自动判。
	var st = await _boot("5.10")
	check("5.10 declares one exit hex", st.exit_hexes.size(), 1)
	check("5.10 exit hex is A.42.7", st.exit_hexes.has("A.42.7"), true)
	var uid := _first_unit(st, "43rd (Wessex) Infantry Division", "armor")
	check("5.10 has an armour unit", uid != "", true)
	if uid != "":
		var ok: bool = st._exit_unit(uid, "A.42.7", 1.0)
		check("exit unit accepted", ok, true)
		check("exit log has one entry", st.exit_log.size(), 1)
		check("exit steps counted", int(st.exit_steps.get("allied", 0)) > 0, true)
		check("exited unit leaves board", str(st.unit_state[uid].get("hex", "")), "")
		check("exited unit flagged", bool(st.unit_state[uid].get("exited", false)), true)
		st.compute_vp()
		var got := 0
		for line in st.compute_vp().get("details", []):
			if str(line).find("出图") >= 0:
				got += 1
		check("5.10 exit objective is not manual", got, 1)

	# 5.11：北 = col 增大，北缘外补一排虚拟格，进入即出图。
	st = await _boot("5.11")
	var virtuals := 0
	for hx in st.exit_hexes:
		if str(hx).begins_with("EXIT."):
			virtuals += 1
	check("5.11 builds a north exit row", virtuals > 0, true)
	var vid := ""
	for hx in st.exit_hexes:
		if str(hx).begins_with("EXIT."):
			vid = str(hx)
			break
	check("exit row cell stays on map data", st.hexes.has(vid), true)
	var back := ""
	var vnb: Array = st.hexes[vid]["nb"]
	for i in [4, 5]:
		if str(vnb[i]) != "":
			back = str(vnb[i])
	check("exit cell links back to edge", back != "" and st.hexes.has(back), true)
	check("exit cell is one hex from edge", HexGrid.distance(back, vid), 1)
	check("exit cell sits north of its edge hex",
		float(st.hexes[vid]["cx"]) > float(st.hexes[back]["cx"]), true)
	var gu := _first_unit(st, "Guards Armoured Division", "infantry")
	if gu == "":
		gu = _first_unit(st, "Guards Armoured Division")
	check("5.11 has a Guards unit", gu != "", true)
	if gu != "" and vid != "":
		check("exit cell is outside play area",
			st.profile.in_play_area(vid), false)
		st.active_side = st.unit_side(gu)
		st.phase = GameState.Phase.MOVEMENT
		st.unit_state[gu]["hex"] = back
		var reach: Dictionary = st.reachable(gu)
		check("exit cell reachable from edge", reach.has(vid), true)
		var moved: bool = st.move_unit(gu, vid, reach)
		check("move into exit row leaves the map", moved, true)
		check("exit row keeps no counter", str(st.unit_state[gu].get("hex", "")), "")
		check("exit row is not controlled", st.control.has(vid), false)
	# 5.11 的北界是战场范围的北界（C/D 的 col 31），不是 E 幅的图端。
	var edge11 := {}
	var parents11 := {}
	for hx in st.exit_hexes:
		var hs := str(hx)
		if not hs.begins_with("EXIT."):
			continue
		var sp := hs.split(".")
		if sp.size() < 5:
			continue
		edge11["%s.%s" % [sp[1], sp[2]]] = true
		parents11["%s.%s.%s" % [sp[1], sp[2], sp[3]]] = true
	check("5.11 exit row sits on play-area north boundary",
		edge11.has("C.31") and edge11.has("D.31"), true)
	check("5.11 exit row only has C.31/D.31", edge11.keys().size(), 2)
	check("5.11 exit row has 21 edge hexes within XXX boundary", parents11.size(), 21)
	check("5.11 virtual exit cells = 40 (boundary endpoints drop outside cell)", virtuals, 40)
	var bad_bnd11 := 0
	for p in parents11.keys():
		if not st.profile.hex_within_xxx_boundary(str(p)):
			bad_bnd11 += 1
	check("5.11 exit edge hexes all within XXX boundary", bad_bnd11, 0)
	check("5.11 C.31.14 outside-side cell excluded", st.exit_hexes.has("EXIT.C.31.14.NE"), false)
	check("5.11 C.31.14 inside-side cell kept", st.exit_hexes.has("EXIT.C.31.14.SE"), true)
	check("5.11 D.31.28 outside-side cell excluded", st.exit_hexes.has("EXIT.D.31.28.SE"), false)
	check("5.11 D.31.28 inside-side cell kept", st.exit_hexes.has("EXIT.D.31.28.NE"), true)
	check("5.11 has no spurious E_Bot.62.0 exit", parents11.has("E_Bot.62.0"), false)
	check("5.11 has no C.31.36 exit (outside four corners)", parents11.has("C.31.36"), false)
	check("5.11 C.31.2 included", parents11.has("C.31.2"), true)
	check("5.11 C.31.14 included (boundary line is legal)", parents11.has("C.31.14"), true)
	check("5.11 C.31.15 excluded (outside XXX boundary)", parents11.has("C.31.15"), false)
	check("5.11 C.31.35 excluded (outside XXX boundary)", parents11.has("C.31.35"), false)
	check("5.11 D.31.18 excluded (outside XXX boundary)", parents11.has("D.31.18"), false)
	check("5.11 D.31.27 excluded (outside XXX boundary)", parents11.has("D.31.27"), false)
	check("5.11 D.31.28 included (boundary line is legal)", parents11.has("D.31.28"), true)
	check("5.11 D.31.35 included", parents11.has("D.31.35"), true)

	# 5.11：第 5 回合前撤出 Irish Guards 与 HHC 给 2VP（按 exit_log 的回合回算）。
	st = await _boot("5.11")
	st.turn = 5
	var required: Array = []
	for u in st.unit_defs:
		var d: Dictionary = st.unit_def(str(u))
		if str(d.get("division", "")) != "Guards Armoured Division":
			continue
		var nm := str(d.get("name", ""))
		if nm.find("Irish") < 0 and nm.find("HHC") < 0:
			continue
		if not st.unit_state.has(str(u)):
			st.unit_state[str(u)] = {"hex": "", "eliminated": false, "mp_spent": 0.0}
		required.append(str(u))
	check("5.11 required exit group is non-empty", required.size() > 0, true)
	for u in required:
		st._exit_unit(str(u), "EXIT.C.31.2.NE", 1.0)
	var vp11: Dictionary = st.compute_vp()
	var exit_line := ""
	for line in vp11.get("details", []):
		if str(line).find("Irish") >= 0 or str(line).find("撤出") >= 0:
			exit_line = str(line)
	check("5.11 exit group scores by turn", exit_line.begins_with("已达成"), true)
	check("5.11 early exit is worth 2 VP", int(vp11.get("vp", 0)) >= 2, true)

	# 5.12：大胜/小胜两条都走 exit_units，Guards 损失上限单列。
	st = await _boot("5.12")
	var types12: Array = []
	for o in (st.scenario.get("victory", {}) as Dictionary).get("objectives", []):
		types12.append(str(o.get("type", "")))
	check("5.12 major uses exit_units", types12.has("exit_units"), true)
	check("5.12 loss cap is checkable", types12.has("loss_cap"), true)
	check("5.12 has a north exit row", st.exit_hexes.size() > 0, true)
	# 5.12 只打 E 幅，北缘就是 E 幅 col 62 那一条；虚拟格必须挂在这条边上。
	var edge_cols := {}
	var edge_panels := {}
	var parents12 := {}
	for hx in st.exit_hexes:
		var hxs := str(hx)
		if not hxs.begins_with("EXIT."):
			continue
		var src := hxs.split(".")
		if src.size() < 5:
			continue
		var parent := "%s.%s.%s" % [src[1], src[2], src[3]]
		edge_panels[src[1]] = true
		edge_cols[int(src[2])] = true
		parents12[parent] = true
	check("5.12 exit row only on E sheet cols 62", edge_cols.keys(), [62])
	check("5.12 exit row covers both E halves",
		edge_panels.has("E_Top") and edge_panels.has("E_Bot"), true)
	check("5.12 exit row has exactly 17 edge hexes", parents12.size(), 17)
	check("5.12 virtual exit cells = 34", st.exit_hexes.size(), 34)
	var bad_bnd12 := 0
	for p in parents12.keys():
		if not st.profile.hex_within_xxx_boundary(str(p)):
			bad_bnd12 += 1
	check("5.12 exit edge hexes all within XXX boundary", bad_bnd12, 0)
	check("5.12 includes E_Bot.62.17", parents12.has("E_Bot.62.17"), true)
	check("5.12 includes E_Top.62.18", parents12.has("E_Top.62.18"), true)
	check("5.12 includes E_Top.62.33", parents12.has("E_Top.62.33"), true)
	check("5.12 excludes boundary-line E_Bot.62.16", parents12.has("E_Bot.62.16"), false)
	check("5.12 excludes E_Top.62.34", parents12.has("E_Top.62.34"), false)
	var vp12: Dictionary = st.compute_vp()
	check("5.12 VP computes without manual exit", int(vp12.get("manual", 0)) <= 1, true)

	print("RESULT fails=", fails)
	quit(1 if fails > 0 else 0)
