extends SceneTree

## INS 2.4 + 5.5 Errata G2：黄鸭逐面记账，引擎按当前朝上那一面读 dukw_front/back。
##  - A/So 129：正面有黄鸭，背面图面漏印、勘误要求补上 → 减损翻面后仍按 DUKW；
##  - B/Hus 129：正面无、背面图面错印，勘误要求去掉 → 两面都不是 DUKW；
##  - 没给逐面值的单位回落到整单位 dukw_capable。
## 运行：godot --headless --path . --script tests/test_ins_dukw_faces.gd

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var s := GameState.new()
	check("ins state loads", s.load_work("it-never-snows", "5.4"), true)
	s.active_side = "allied"
	s.phase = GameState.Phase.MOVEMENT
	s.begin_phase()

	# ---- 逐面数据 --------------------------------------------------------
	var dukw_front := 0
	var faces := 0
	var face_mismatch := []
	for uid in s.unit_defs:
		var d: Dictionary = s.unit_defs[uid]
		if d.has("dukw_front") and d.has("dukw_back"):
			faces += 1
			if bool(d["dukw_front"]):
				dukw_front += 1
			if bool(d["dukw_front"]) != bool(d["dukw_back"]):
				face_mismatch.append(uid)
	check("37 units carry per-face dukw flags", faces, 37)
	check("36 of them are DUKW on both faces (G2 applied)", dukw_front, 36)
	check("no unit keeps printed front/back disagreement", face_mismatch.size(), 0)

	var also: Dictionary = s.unit_def("INS-0552")
	check("A/So 129 front has DUKW", also.get("dukw_front"), true)
	check("A/So 129 back has DUKW (G2)", also.get("dukw_back"), true)
	var bhus: Dictionary = s.unit_def("INS-0568")
	check("B/Hus 129 front has no DUKW", bhus.get("dukw_front"), false)
	check("B/Hus 129 back has no DUKW (G2)", bhus.get("dukw_back"), false)
	check("B/Hus 129 keeps no dukw capability tag",
		(bhus.get("capabilities", []) as Array).has("dukw_capable"), false)

	# ---- is_dukw 按面 ----------------------------------------------------
	var hx := ""
	for uid in s.unit_state:
		if s.is_alive(uid) and str(uid) == "INS-0552":
			hx = str(s.unit_state[uid]["hex"])
			break
	if hx == "":
		# 5.4 里 A/So 129 可能不在场，临时放一枚到陆格
		for cand in s.hexes:
			if s.hexes[cand].get("on_map", true) and not s.is_full_hex_water(str(cand)):
				hx = str(cand)
				break
		s._place_unit("INS-0552", hx, false)
	check("A/So 129 is on the map", hx != "", true)

	s.unit_state["INS-0552"]["step_loss"] = false
	check("A/So 129 front counts as DUKW", s.is_dukw("INS-0552"), true)
	s.unit_state["INS-0552"]["step_loss"] = true
	check("A/So 129 back still counts as DUKW (G2)", s.is_dukw("INS-0552"), true)

	if s.unit_state.has("INS-0568"):
		check("B/Hus 129 is not a DUKW on its front", s.is_dukw("INS-0568"), false)
		s.unit_state["INS-0568"]["step_loss"] = true
		check("B/Hus 129 is not a DUKW on its back (G2)", s.is_dukw("INS-0568"), false)
		s.unit_state["INS-0568"]["step_loss"] = false

	# 没有逐面值的单位回落整单位能力
	var plain := ""
	for uid in s.unit_state:
		if s.is_alive(uid) and not s.unit_def(uid).has("dukw_front"):
			plain = str(uid)
			break
	if plain != "":
		check("unit without per-face data falls back to capability",
			s.is_dukw(plain), (s.unit_def(plain).get("capabilities", []) as Array).has("dukw_capable"))

	# ---- profile 读面标记 ------------------------------------------------
	check("sea line + DUKW face = 3 MP",
		s.profile.edge_cost("sea_line", s.weather, {"dukw_capable": true, "_dukw_face": true}), 3.0)
	check("sea line + no DUKW face = prohibited",
		s.profile.edge_cost("sea_line", s.weather, {"dukw_capable": true, "_dukw_face": false}), s.profile.IMPASSABLE)
	check("river + DUKW face = 1 MP",
		s.profile.edge_cost("river", s.weather, {"dukw_capable": true, "_dukw_face": true}), 1.0)
	check("river + no DUKW face = 2 MP",
		s.profile.edge_cost("river", s.weather, {"dukw_capable": true, "_dukw_face": false}), 2.0)

	# ---- GameState.edge_cost 把当前面带给作品层 --------------------------
	# 找一条纯 sea line 的格边（一端陆地格），用合成单位验正/背面差异。
	var sea_from := ""
	var sea_to := ""
	for cand in s.hexes:
		var c := str(cand)
		if s.is_full_hex_water(c):
			continue
		for nb in s._nb_list.get(c, []):
			var n := str(nb)
			var k := s.edge_kind(c, n).to_lower()
			if k.contains("sea") and not k.contains("road") and not k.contains("rail") and not k.contains("bridge"):
				sea_from = c
				sea_to = n
				break
		if sea_from != "":
			break
	check("map has a bare sea line edge", sea_from != "" and sea_to != "", true)

	if sea_from != "" and sea_to != "":
		var synth: Dictionary = s.unit_def("INS-0552")
		var old_front = synth.get("dukw_front", null)
		var old_back = synth.get("dukw_back", null)
		synth["dukw_front"] = true
		synth["dukw_back"] = false
		s._place_unit("INS-0552", sea_from, false)
		check("sea line crossing allowed on the DUKW face",
			s.edge_cost(sea_from, sea_to, synth, "INS-0552"), 3.0)
		s.unit_state["INS-0552"]["step_loss"] = true
		check("sea line crossing prohibited on the plain face",
			s.edge_cost(sea_from, sea_to, synth, "INS-0552"), s.profile.IMPASSABLE)
		s.unit_state["INS-0552"]["step_loss"] = false
		synth["dukw_front"] = old_front
		synth["dukw_back"] = old_back

	# ---- B1：地形消耗也按当前面（Polder 看 MA，黄鸭看面） ---------------
	check("Polder + printed MA 8 pays 5",
		s.profile.terrain_mp(s.tec, "Polder", s.weather, false, {"movement": 8}), 5.0)
	check("Polder + MA 8 unit on its 6 face pays 2",
		s.profile.terrain_mp(s.tec, "Polder", s.weather, false,
			{"movement": 8, "_movement_face": 6}), 2.0)
	check("Polder + printed MA 6 pays 2",
		s.profile.terrain_mp(s.tec, "Polder", s.weather, false, {"movement": 6}), 2.0)
	check("Polder + MA 8 DUKW pays 2",
		s.profile.terrain_mp(s.tec, "Polder", s.weather, false,
			{"movement": 8, "dukw_capable": true}), 2.0)
	check("Polder + MA 8 unit on a non-DUKW face pays 5",
		s.profile.terrain_mp(s.tec, "Polder", s.weather, false,
			{"movement": 8, "dukw_capable": true, "_dukw_face": false}), 5.0)

	# GameState.terrain_mp_for 把当前面带给作品层（不再拿静态 movement 近似）。
	var polder_hx := ""
	for cand in s.hexes:
		var ts: Array = (s.hexes[cand] as Dictionary).get("terrains", [])
		if ts.has("Polder"):
			polder_hx = str(cand)
			break
	check("map has a Polder hex", polder_hx != "", true)
	if polder_hx != "":
		s.unit_defs["B1-SYNTH"] = {
			"id": "B1-SYNTH", "name": "synthetic", "side": "allied",
			"movement": 8, "back_movement": 6,
		}
		check("MA 8 unit on Polder pays 5 through the core",
			s.terrain_mp_for("B1-SYNTH", polder_hx), 5.0)
		s.unit_state["B1-SYNTH"] = {"hex": polder_hx, "step_loss": true}
		check("same unit flipped to its MA 6 face pays 2 through the core",
			s.terrain_mp_for("B1-SYNTH", polder_hx), 2.0)
		s.unit_state.erase("B1-SYNTH")
		s.unit_defs.erase("B1-SYNTH")

	print("FAILS=", fails)
	quit(1 if fails > 0 else 0)
