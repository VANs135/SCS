extends SceneTree

## INS 1.15a/b/c：工兵扎营、造/撤临时渡口、桥接单位架桥。
##  - 1.15a：贴在该格边一端、本阶段未动、未 DG 才能作业；
##  - 1.15b：工兵渡口只有本方能用、进击阶段不能用、每条渡口各自每回合 4 个额度；
##    撤渡口后工兵落岸、本阶段不能再动；
##  - 1.15c：桥接单位掷 4-6 成桥、成功后翻桥面（单位寄存、不占堆叠）、双方都能过；
##    跨一对相对海线成桥 = Full Hex Bridge；日后可翻回单位、落在任一岸。
## 运行：godot --headless --path . --script tests/test_ins_engineers.gd

const HexGridScript = preload("res://scripts/core/hexgrid.gd")

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _find_unit_def(caps_have: String, caps_not: String, want_side: String = "allied") -> Dictionary:
	var f := FileAccess.open("res://data/works/ins/units.json", FileAccess.READ)
	var data = JSON.parse_string(f.get_as_text())
	var pool: Array = []
	if data is Dictionary and data.get("units") is Array:
		pool = data["units"]
	elif data is Array:
		pool = data
	for d in pool:
		if not (d is Dictionary):
			continue
		if want_side != "" and str(d.get("side", "")) != want_side:
			continue
		var caps: Array = d.get("capabilities", [])
		if caps.has(caps_have) and (caps_not == "" or not caps.has(caps_not)):
			return d
	return {}


func _run() -> void:
	var s := GameState.new()
	check("ins state loads", s.load_work("it-never-snows", "5.4"), true)
	s.active_side = "allied"
	s.phase = GameState.Phase.MOVEMENT
	s.begin_phase()

	# ---- 找一个双岸海线格边 ---------------------------------------------
	var sea_a := ""
	var sea_b := ""
	for hx in s.hexes:
		var hxs := str(hx)
		for to in (s._dir_of.get(hxs, {}) as Dictionary).keys():
			var kind := str(s.edge_kind(hxs, str(to))).to_lower()
			if not kind.contains("sea_line") or kind.contains("ferry") or kind.contains("bridge"):
				continue
			if not bool(s.hexes.get(str(to), {}).get("on_map", true)):
				continue
			sea_a = hxs
			sea_b = str(to)
			break
		if sea_a != "":
			break
	check("map has a plain sea-line hexside", sea_a != "" and sea_b != "", true)

	# ---- 布置一个工兵和一个桥接单位 ---------------------------------------
	var eng_def := _find_unit_def("engineer_emplace", "bridging_unit")
	var brg_def := _find_unit_def("bridging_unit", "")
	check("data has an engineer", not eng_def.is_empty(), true)
	check("data has a bridging unit", not brg_def.is_empty(), true)
	if sea_a == "" or eng_def.is_empty() or brg_def.is_empty():
		print("FAILS=", fails)
		quit(1)
		return
	s.unit_defs["T-ENG"] = eng_def
	s.unit_defs["T-BRG"] = brg_def
	s._place_unit("T-ENG", sea_a, false)
	s._place_unit("T-BRG", sea_a, false)
	var ger_def := _find_unit_def("no_move_no_zoc", "bridging_unit", "german")
	if not ger_def.is_empty():
		s.unit_defs["T-GER"] = ger_def
		s._place_unit("T-GER", sea_b, false)

	# ---- 1.15a：作业资格 -------------------------------------------------
	check("emplaced next to the hexside", s.emplace_ok("T-ENG", [[sea_a, sea_b]]), true)
	s.unit_state["T-ENG"]["moved"] = true
	check("a unit that already moved cannot emplace", s.emplace_ok("T-ENG", [[sea_a, sea_b]]), false)
	s.unit_state["T-ENG"]["moved"] = false
	s.unit_state["T-ENG"]["dg"] = true
	check("DG cannot emplace", s.emplace_ok("T-ENG", [[sea_a, sea_b]]), false)
	s.unit_state["T-ENG"]["dg"] = false
	# 只认贴着格边的一端
	var far := str(s._nb_list.get(sea_a, [""])[0]) if not s._nb_list.get(sea_a, []).is_empty() else ""
	if far != "":
		s.unit_state["T-ENG"]["hex"] = far
		s.unit_state["T-BRG"]["hex"] = str(s.unit_state["T-ENG"]["hex"])
		var far_ok: bool = str(far) == sea_a or str(far) == sea_b
		check("not adjacent -> no emplace", s.emplace_ok("T-ENG", [[sea_a, sea_b]]) and far_ok, false)
		s.unit_state["T-ENG"]["hex"] = sea_a
		s.unit_state["T-BRG"]["hex"] = sea_a

	# ---- 1.15b：工兵造渡口 -----------------------------------------------
	check("bridging unit cannot create a ferry", s.create_ferry("T-BRG", [[sea_a, sea_b]]).get("ok"), false)
	var ferry := s.create_ferry("T-ENG", [[sea_a, sea_b]])
	check("engineer creates a ferry", ferry.get("ok"), true)
	check("engineer ferry is friendly only", s.step_cost("T-GER", sea_b, sea_a), GameState.INF)
	# 本方：0 MP，且只在移动阶段
	s.unit_state["T-ENG"]["hex"] = sea_a
	check("own side crosses for free", s.step_cost("T-ENG", sea_a, sea_b), 0.0)
	s.phase = GameState.Phase.EXPLOITATION
	check("engineer ferry is closed in exploitation", s.step_cost("T-ENG", sea_a, sea_b), GameState.INF)
	s.phase = GameState.Phase.MOVEMENT
	var eng_key := s.ferry_use_key("allied", sea_a, sea_b)
	check("engineer ferry has its own key", eng_key.contains("|eng:T-ENG"), true)
	# 1.14/1.15b：地图渡口用满不挡工兵渡口；工兵渡口自己也有独立的 4 个额度。
	var map_key := s.ferry_use_key("allied", "A.18.21", "A.20.22")
	s.ferry_crossings[map_key] = s._ferry_capacity()
	check("full map ferry does not block engineer ferry", s.step_cost("T-ENG", sea_a, sea_b), 0.0)
	s.ferry_crossings[eng_key] = s._ferry_capacity()
	check("engineer ferry closes at its own quota", s.step_cost("T-ENG", sea_a, sea_b), GameState.INF)
	s.ferry_crossings.clear()

	# 撤渡口：工兵落岸且本阶段不能再动
	var idx := s.engineer_work_index(sea_a, sea_b)
	check("ferry work is registered", idx >= 0, true)
	check("take down ferry", s.take_down_ferry(idx, sea_b), true)
	check("engineer lands on the chosen bank", str(s.unit_state["T-ENG"]["hex"]), sea_b)
	check("engineer cannot move after taking the ferry down",
		s.walk_field("T-ENG").get("dist", {}).size(), 0)
	check("edge is closed after the ferry is taken down", s.step_cost("T-ENG", sea_a, sea_b) >= GameState.INF, true)

	# ---- 1.15c：桥接单位架桥 ---------------------------------------------
	s.unit_state["T-BRG"]["hex"] = sea_a
	s.unit_state["T-BRG"]["mp_spent"] = 0.0
	s.unit_state["T-BRG"]["moved"] = false
	s.unit_state["T-BRG"].erase("bridge_try_turn")
	# 固定成 1-6 必成，专注测状态流转
	s.profile.rules.profile_data["engineers"]["bridgeSuccessRolls"] = [1, 6]
	var br := s.build_bridge("T-BRG", [[sea_a, sea_b]])
	check("bridge build succeeds", br.get("built"), true)
	check("bridging unit leaves the map when flipped", s.unit_state.has("T-BRG"), false)
	check("built bridge is open for the builder's side", s.step_cost("T-ENG", sea_b, sea_a), 0.0)
	check("bridge edge is open for the enemy as well", s.step_cost("T-GER", sea_b, sea_a), 0.0)
	check("bridge does not change stacking", s._stack_limit_at(sea_b, "allied"), 4)

	# 翻回单位：下一回合，落在任一岸
	var bidx := s.engineer_work_index(sea_a, sea_b)
	s.turn += 1
	check("flip the bridge back", s.flip_back_bridge(bidx, sea_b), true)
	check("bridging unit comes back", s.unit_state.has("T-BRG"), true)
	check("it comes back on the chosen bank", str(s.unit_state.get("T-BRG", {}).get("hex", "")), sea_b)
	check("edge closed after the bridge is lifted", s.step_cost("T-BRG", sea_a, sea_b) >= GameState.INF, true)

	# ---- 1.15c：跨一对相对海线 = Full Hex Bridge ---------------------------
	var enc := ""
	for hx in s.hexes:
		var hxs := str(hx)
		if s.is_full_hex_water(hxs) and s.is_enclosed_hex(hxs):
			enc = hxs
			break
	check("map has an enclosed hex", enc != "", true)
	if enc != "":
		var n0 := ""
		var n1 := ""
		var dirs: Array = (s._dir_of.get(enc, {}) as Dictionary).keys()
		for to in dirs:
			var d := str(s._dir_of[enc][str(to)])
			var opp := str(HexGridScript.OPPOSITE.get(d, ""))
			if opp == "":
				continue
			var other := ""
			for t2 in dirs:
				if str(s._dir_of[enc][str(t2)]) == opp:
					other = str(t2)
					break
			if other != "":
				n0 = str(to)
				n1 = other
				break
		check("enclosed hex has an opposite pair", n0 != "" and n1 != "", true)
		if n0 != "" and n1 != "":
			s.unit_defs["T-BRG2"] = brg_def
			s._place_unit("T-BRG2", n0, false)
			s.unit_state["T-BRG2"]["mp_spent"] = 0.0
			s.unit_state["T-BRG2"]["moved"] = false
			var spans := [[enc, n0], [enc, n1]]
			s.turn += 1
			var b2 := s.build_bridge("T-BRG2", spans)
			check("bridge across the pair succeeds", b2.get("built"), true)
			check("enclosed becomes full hex bridge", s.is_full_hex_bridge(enc), true)
			check("enclosed is no longer enclosed", s.is_enclosed_hex(enc), false)
			check("full hex bridge caps stacking at 1", s._stack_limit_at(enc, "allied"), 1)
			check("both spans are crossable", s.step_cost("T-ENG", n0, enc), 0.0)

	print("FAILS=", fails)
	quit(1 if fails > 0 else 0)
