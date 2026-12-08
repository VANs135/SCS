extends SceneTree

## Guards that DG cleanup is a work hook, not an unconditional core rule.

var fails := 0


func check(label: String, got, want) -> void:
	var ok := str(got) == str(want)
	if ok:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	var s := GameState.new()
	check("load rostov", s.load_all(), true)
	var uid := ""
	for hx in s.hexes:
		var ids := s.hex_units_side(str(hx), "soviet")
		if ids.size() == 1:
			uid = str(ids[0])
			break
	check("found a lone soviet unit", uid != "", true)
	if uid != "":
		s.unit_state[uid]["dg"] = true
		s.cleanup("soviet")
		check("cleanup keeps the unit", s.is_alive(uid), true)
		check("rostov cleanup clears DG", s.is_dg(uid), false)

	var axis := ""
	for x in s.unit_state:
		if s.unit_side(x) == "axis" and s.is_alive(x):
			axis = x
			break
	if axis != "":
		s.unit_state[axis]["dg"] = true
		s.clear_dg("soviet")
		check("clear_dg is side-scoped", s.is_dg(axis), true)

	# SCS 4.0a：堆叠在阶段末查，不是只在 cleanup 查。罗斯托夫是整堆 DG、不消灭。
	var spot := ""
	for hx in s.hexes:
		if s.hex_units_side(str(hx), "soviet").is_empty():
			continue
		if not s.hex_units_side(str(hx), "axis").is_empty():
			continue
		spot = str(hx)
		break
	var limit: int = s._stack_limit_at(spot, "soviet")
	check("rostov stack limit is 3", limit, 3)
	var pool: Array = []
	for x in s.unit_state:
		if s.unit_side(x) == "soviet" and s.is_alive(x):
			pool.append(str(x))
		if pool.size() >= limit + 1:
			break
	check("enough soviet units for an overstack", pool.size() >= limit + 1, true)
	if spot != "" and pool.size() >= limit + 1:
		for x in pool:
			s.unit_state[x]["hex"] = spot
			s.unit_state[x]["dg"] = false
		s.clear_dg("axis")
		s.phase = GameState.Phase.REINFORCEMENT
		s.active_side = "soviet"
		s.end_phase()
		var alive := 0
		var dg := 0
		for x in pool:
			if s.is_alive(x):
				alive += 1
				if s.is_dg(x):
					dg += 1
		check("phase end does not destroy the overstack", alive, pool.size())
		# ROS-1.2a：只在回合结束与战斗/突袭瞬间查，阶段末不查。
		check("rostov reinforcement phase end leaves the stack alone", dg, 0)
		s.phase = GameState.Phase.CLEANUP
		s.end_phase()
		var dg2 := 0
		for x in pool:
			if s.is_alive(x) and s.is_dg(x):
				dg2 += 1
		check("rostov turn end DGs the whole stack", dg2, pool.size())

	print("ALL DG-CLEANUP TESTS PASS" if fails == 0 else "%d FAILURES" % fails)
	quit(1 if fails > 0 else 0)
