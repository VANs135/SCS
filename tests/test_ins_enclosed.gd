extends SceneTree

## INS 1.13 / 1.5 / 2.1e：
##  - 六边全 sea_line 的格分两类：地库标 Full Hex Bridge 的是全格桥（可进、堆叠 1），
##    其余是 Enclosed（只有 DUKW 能进，且不得停在里面）；
##  - 落进 Enclosed 的空投销毁；A49.07 浮桥未建成前按 Enclosed 算；
##  - 落进 Polder 的单位当回合不能移动、也不能道路行军。
## 运行：godot --headless --path . --script tests/test_ins_enclosed.gd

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

	# ---- 1.13：全格桥 / Enclosed 判定 ------------------------------------
	check("A48.5 is fully sea-lined", s.is_full_hex_water("A.48.5"), true)
	check("A48.5 has a bridge -> full hex bridge", s.is_full_hex_bridge("A.48.5"), true)
	check("A48.5 is not enclosed", s.is_enclosed_hex("A.48.5"), false)
	check("A48.5 stacks only one", s._stack_limit_at("A.48.5", "allied"), 1)
	check("five sea-line sides + one land side is not full-hex water",
		s.is_full_hex_water("A.18.26"), false)
	check("A18.26 is not enclosed", s.is_enclosed_hex("A.18.26"), false)
	# 2026-12-17 地图库更新后 A.19.4 北侧补成 sea_line，六边齐全按全水/Enclosed 处理。
	check("A19.4 is full-hex water after map DB update", s.is_full_hex_water("A.19.4"), true)
	check("A19.4 is enclosed after map DB update", s.is_enclosed_hex("A.19.4"), true)
	check("five sea-line sides + off-map edge is still full-hex water",
		s.is_full_hex_water("B.62.27"), true)
	check("ordinary clear hex is not full-hex water", s.is_full_hex_water("A.47.14"), false)
	check("ordinary hex keeps normal stacking", s._stack_limit_at("A.47.14", "allied"), 4)

	var enc := ""
	for hx in s.hexes:
		var hxs := str(hx)
		if not s.is_full_hex_water(hxs):
			continue
		if s.is_enclosed_hex(hxs):
			# 需要一个陆岸邻格来放测试单位
			enc = hxs
			break
	check("map has an enclosed hex", enc != "", true)

	# ---- 1.13：Arnhem 浮桥未建成前按 Enclosed -----------------------------
	check("pontoon hex is known", s.pontoon_hex != "", true)
	if s.pontoon_hex != "":
		s.pontoon_ready = false
		check("A49.07 enclosed before pontoon", s.is_enclosed_hex(s.pontoon_hex), true)
		s.pontoon_ready = true
		check("A49.07 full hex bridge after pontoon", s.is_enclosed_hex(s.pontoon_hex), false)
		check("A49.07 stacks one after pontoon", s._stack_limit_at(s.pontoon_hex, "allied"), 1)
		s.pontoon_ready = false

	# ---- 1.13：只有 DUKW 能进水，且不能停 --------------------------------
	var dukw := ""
	var foot := ""
	for uid in s.unit_state:
		if not s.is_alive(uid) or s.unit_side(uid) != "allied":
			continue
		if s.is_dukw(uid) and dukw == "":
			dukw = str(uid)
		elif not s.is_dukw(uid) and foot == "":
			foot = str(uid)
	check("map has a DUKW unit", dukw != "", true)
	check("map has a non-DUKW unit", foot != "", true)

	if enc != "" and dukw != "" and foot != "":
		# 1.13 是「全格水 + 只有 DUKW 能过」的水文规则，与 2.2 的军分界无关。
		# 这张图上每个 Enclosed 格都恰好骑在 XXX Corps 边界上（对岸有一半在界外），
		# 而测试里挑到的 DUKW 是第 30 军单位，会被 2.2 拦在岸边。所以这里先临时
		# 摘掉两支测试单位的 xxx_corps_boundary 能力，验完 1.13 再装回去；
		# 2.2 本身的门禁由 tests/test_ins_xxx_boundary.gd 单独断言。
		var caps_dukw: Array = s.unit_def(dukw).get("capabilities", [])
		var caps_foot: Array = s.unit_def(foot).get("capabilities", [])
		var had_dukw := caps_dukw.has("xxx_corps_boundary")
		var had_foot := caps_foot.has("xxx_corps_boundary")
		caps_dukw.erase("xxx_corps_boundary")
		caps_foot.erase("xxx_corps_boundary")
		var shore := ""
		for nb in s._nb_list.get(enc, []):
			if s.hexes.has(nb) and bool(s.hexes[nb].get("on_map", true)) and not s.is_full_hex_water(str(nb)):
				shore = str(nb)
				break
		check("enclosed hex touches a land hex", shore != "", true)
		if shore != "":
			# 非 DUKW：进不去
			s.unit_state[foot]["hex"] = shore
			s.unit_state[foot]["mp_spent"] = 0.0
			var df: Dictionary = s.walk_field(foot).get("dist", {})
			check("foot unit cannot enter enclosed", df.has(enc), false)
			check("foot unit still walks its own hex", df.has(shore), true)
			# DUKW：能把它当路过格，但不能停
			s.unit_state[dukw]["hex"] = shore
			s.unit_state[dukw]["mp_spent"] = 0.0
			var dd: Dictionary = s.walk_field(dukw)
			check("dukw passes into enclosed", dd.get("dist", {}).has(enc), false)
			var beyond := false
			for nb in s._nb_list.get(enc, []):
				if str(nb) != shore and s.hexes.has(nb) and dd.get("dist", {}).has(str(nb)):
					beyond = true
					break
			check("dukw reaches the far side", beyond, true)
			check("dukw cannot stop in enclosed",
				s.move_unit(dukw, enc, dd.get("dist", {}), dd), false)
		if had_dukw:
			caps_dukw.append("xxx_corps_boundary")
		if had_foot:
			caps_foot.append("xxx_corps_boundary")

	# ---- 2.1e：落进 Polder 的单位当回合不能动 ------------------------------
	check("profile: polder landing blocks move", s.profile.landing_no_move({"terrains": ["Polder"]}), true)
	check("profile: clear landing is fine", s.profile.landing_no_move({"terrains": ["Clear"]}), false)
	if foot != "":
		var hx := str(s.unit_state[foot]["hex"])
		s.unit_state[foot]["no_move_turn"] = s.turn
		check("polder landing unit cannot move", s.walk_field(foot).get("dist", {}).size(), 0)
		check("polder landing unit cannot road march", s.road_march_blockers(foot).has("landed_no_move"), true)
		s.unit_state[foot]["no_move_turn"] = -1
		s.unit_state[foot]["hex"] = hx
		check("next turn it moves again", s.walk_field(foot).get("dist", {}).size() > 0, true)

	print("FAILS=", fails)
	quit(1 if fails > 0 else 0)
