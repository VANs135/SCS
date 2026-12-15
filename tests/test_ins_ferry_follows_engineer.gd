extends SceneTree

## INS 1.15b：临时渡口是工兵「就位」的作业，不是摆在地上的设施。
##  - 工兵在维持渡口期间不能自己走开（撤渡口是唯一离开方式）；
##  - 工兵不在锚点格 / 不在场（被消灭）→ 渡口随之消失，格边重新关闭。
## 运行：godot --headless --path . --script tests/test_ins_ferry_follows_engineer.gd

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

	print("FAILS=", fails)
	quit(1 if fails > 0 else 0)