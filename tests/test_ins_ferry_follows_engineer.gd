extends SceneTree

## INS 1.15b：临时渡口是工兵「就位」的作业，不是摆在地上的设施。
##  - 工兵在维持渡口期间不能自己走开（撤渡口是唯一离开方式）；
##  - 工兵不在锚点格 / 不在场（被消灭）→ 渡口随之消失，格边重新关闭。
## 运行：godot --headless --path . --script tests/test_ins_ferry_follows_engineer.gd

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


func _find_engineer() -> Dictionary:
	var f := FileAccess.open("res://data/works/ins/units.json", FileAccess.READ)
	var data = JSON.parse_string(f.get_as_text())
	var pool: Array = data.get("units", []) if data is Dictionary else data
	for d in pool:
		if not (d is Dictionary) or str(d.get("side", "")) != "allied":
			continue
		var caps: Array = d.get("capabilities", [])
		if caps.has("engineer_emplace") and not caps.has("bridging_unit"):
			return d
	return {}


func _run() -> void:
	var s := GameState.new()
	check("ins state loads", s.load_work("it-never-snows", "5.4"), true)
	s.active_side = "allied"
	s.phase = GameState.Phase.MOVEMENT
	s.begin_phase()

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

	var eng_def := _find_engineer()
	check("data has an engineer", not eng_def.is_empty(), true)
	if sea_a == "" or eng_def.is_empty():
		print("FAILS=", fails)
		quit(1)
		return
	s.unit_defs["T-ENG"] = eng_def
	s._place_unit("T-ENG", sea_a, false)
	s.unit_state["T-ENG"]["mp_spent"] = 0.0
	s.unit_state["T-ENG"]["moved"] = false

	var made: Dictionary = s.create_ferry("T-ENG", [[sea_a, sea_b]])
	check("ferry is created", made.get("ok"), true)
	check("own side crosses the engineer ferry", s.step_cost("T-ENG", sea_a, sea_b), 0.0)
	# 1.15b：只有本方能用——敌方不能走，也不能拿它当补给线。
	var ger_def: Dictionary = eng_def.duplicate(true)
	ger_def["side"] = "german"
	s.unit_defs["T-GER"] = ger_def
	check("enemy cannot cross the single-edge engineer ferry",
		s.step_cost("T-GER", sea_b, sea_a) >= GameState.INF, true)
	check("enemy supply cannot use the single-edge engineer ferry",
		s.profile._bfs_supply(s, "german", [sea_b], false).has(sea_a), false)

	# 工兵不能自己走开：走法场为空，move_unit 也进不去
	check("the ferry engineer has no walk field", s.walk_field("T-ENG").get("dist", {}).size(), 0)
	check("move_unit refuses to walk the ferry engineer away",
		s.move_unit("T-ENG", sea_b), false)
	check("engineer stays on the anchor hex", str(s.unit_state["T-ENG"]["hex"]), sea_a)
	check("ferry still open after the refused move", s._edge_is_ferry(sea_a, sea_b), true)

	# 别的工兵不能替它撤渡口（渡口是这名工兵的作业）
	s.unit_defs["T-ENG2"] = eng_def
	s._place_unit("T-ENG2", sea_b, false)
	var idx := s.engineer_work_index(sea_a, sea_b)
	check("another engineer cannot take this ferry down",
		s.take_down_ferry(idx, sea_b, "T-ENG2"), false)
	check("ferry survives the refused take-down", s._edge_is_ferry(sea_a, sea_b), true)

	# 工兵被消灭：渡口跟着消失，格边重新关闭
	s.eliminate_unit("T-ENG")
	check("ferry work is dropped with the engineer", s.engineer_works.size(), 0)
	check("edge is no longer a ferry", s._edge_is_ferry(sea_a, sea_b), false)
	check("crossing becomes impossible", s.step_cost("T-ENG", sea_a, sea_b) >= GameState.INF, true)

	# ---- 1.15b：跨整格的工兵渡口 -----------------------------------------
	# 原文：「If the Ferry is to cross a full hex (i.e. two opposite hexsides),
	# place the engineer in the hex itself.」——工兵下水站在水格里，
	# 两岸由这条整格渡口直连，跟印刷渡口一样不经过水格本身。
	var water := ""
	var bank_a := ""
	var bank_b := ""
	for hx in s.hexes:
		if not s.is_full_hex_water(str(hx)):
			continue
		var dirs: Dictionary = s._dir_of.get(str(hx), {})
		for to in dirs.keys():
			var d := str(dirs[str(to)])
			var opp := str(HexGridScript.OPPOSITE.get(d, ""))
			if opp == "":
				continue
			for to2 in dirs.keys():
				if str(to2) == str(to) or str(dirs[str(to2)]) != opp:
					continue
				if not str(s.edge_kind(str(hx), str(to))).to_lower().contains("sea_line"):
					continue
				if not str(s.edge_kind(str(hx), str(to2))).to_lower().contains("sea_line"):
					continue
				if s.is_full_hex_water(str(to)) or s.is_full_hex_water(str(to2)):
					continue
				water = str(hx)
				bank_a = str(to)
				bank_b = str(to2)
				break
			if water != "":
				break
		if water != "":
			break
	check("map has a full hex water with opposite banks", water != "", true)
	if water != "":
		s.unit_defs["T-ENG3"] = eng_def
		s._place_unit("T-ENG3", bank_a, false)
		s.unit_state["T-ENG3"]["mp_spent"] = 0.0
		s.unit_state["T-ENG3"]["moved"] = false
		var rf: Dictionary = s.create_ferry("T-ENG3",
			[[water, bank_a], [water, bank_b]])
		check("full hex ferry is created", rf.get("ok"), true)
		check("the engineer steps into the hex itself",
			str(s.unit_state["T-ENG3"]["hex"]), water)
		check("the two banks are linked directly",
			s._is_ferry_crossing(bank_a, bank_b), true)
		check("own side crosses bank to bank", s.step_cost("T-ENG3", bank_a, bank_b), 0.0)
		check("enemy cannot cross the full hex engineer ferry",
			s.step_cost("T-GER", bank_a, bank_b) >= GameState.INF, true)
		check("the full hex ferry counts as a ferry link",
			s.engineer_ferry_links(bank_a).has(bank_b), true)
		# 1.15b：只有架渡口的一方能用，补给迹线同样要走这条直连
		check("enemy side does not get the ferry link",
			s.engineer_ferry_links(bank_a, "german").has(bank_b), false)
		var sup: Dictionary = s.profile._bfs_supply(s, "allied", [bank_a], false)
		check("full hex ferry is in the friendly supply trace", sup.has(bank_b), true)
		var sup_enemy: Dictionary = s.profile._bfs_supply(s, "german", [bank_a], false)
		check("full hex ferry is not in the enemy supply trace", sup_enemy.has(bank_b), false)
		# 友军从这岸出发，可达里直接有对岸
		s.unit_defs["T-INF"] = eng_def
		s._place_unit("T-INF", bank_a, false)
		s.unit_state["T-INF"]["mp_spent"] = 0.0
		check("a friendly unit on the bank can reach the far bank",
			s.reachable("T-INF").has(bank_b), true)
		# 工兵不能自己划走
		check("the full hex engineer cannot walk off",
			s.walk_field("T-ENG3").get("dist", {}).size(), 0)
		# 撤渡口：工兵落岸，两岸直连消失
		var fidx := s.engineer_work_index(water, bank_a)
		check("full hex ferry work is registered", fidx >= 0, true)
		check("cannot land the full hex ferry inside the water hex",
			s.take_down_ferry(fidx, water, "T-ENG3"), false)
		check("take the full hex ferry down",
			s.take_down_ferry(fidx, bank_b, "T-ENG3"), true)
		check("the engineer lands on the chosen bank",
			str(s.unit_state["T-ENG3"]["hex"]), bank_b)
		check("the bank link is gone", s._is_ferry_crossing(bank_a, bank_b), false)
		# 1.15b：撤渡口后工兵落岸、当阶段不能再动；下一个移动阶段可以原地重建。
		s.unit_state["T-ENG3"]["moved"] = false
		s.unit_state["T-ENG3"]["mp_spent"] = 0.0
		var again: Dictionary = s.create_ferry("T-ENG3",
			[[water, bank_a], [water, bank_b]])
		check("the ferry can be rebuilt from the bank", again.get("ok"), true)
		check("rebuild puts the engineer back in the water hex",
			str(s.unit_state["T-ENG3"]["hex"]), water)
		# 一名工兵同一时间只能维持一处渡口：再造新渡口会顶掉旧渡口。
		var replaced: Dictionary = s.create_ferry("T-ENG3",
			[[water, bank_a], [water, bank_b]])
		check("a second ferry replaces the old one", replaced.get("ok"), true)
		var own_ferries := 0
		for w in s.engineer_works:
			if str(w.get("kind", "")) == "ferry" and str(w.get("uid", "")) == "T-ENG3":
				own_ferries += 1
		check("the engineer keeps exactly one ferry", own_ferries, 1)

	# 1.14：本回合渡口配额（按渡口分键）必须进撤回/联机快照
	s.ferry_crossings = {"allied|map:demo": 2}
	var snap: Dictionary = s._capture_state()
	s.ferry_crossings = {"allied|map:demo": 0}
	s._restore_state(snap)
	check("ferry crossings survive undo/snapshot", int(s.ferry_crossings.get("allied|map:demo", 0)), 2)

	print("FAILS=", fails)
	quit(1 if fails > 0 else 0)