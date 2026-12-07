extends SceneTree

var fails := 0


func check(label: String, got, want) -> void:
	var ok := false
	if got is float or want is float:
		ok = is_equal_approx(float(got), float(want))
	else:
		ok = got == want
	if ok:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	var s := GameState.new()
	s.load_all()
	s.phase = GameState.Phase.MOVEMENT
	var mover := ""
	var target := ""
	for uid in s.unit_state:
		if s.unit_side(uid) != "soviet" or not s.is_alive(uid):
			continue
		if s.printed_movement(uid) < 5 or s.is_artillery(uid):
			continue
		for ax in s.unit_state:
			if s.unit_side(ax) != "axis" or not s.is_alive(ax):
				continue
			if not s.overrun_allowed_hx(str(s.unit_state[ax]["hex"])):
				continue
			for nb in HexGrid.neighbors(str(s.unit_state[ax]["hex"])):
				if not s.hexes.has(nb) or not s.enemy_units_at(nb, "soviet").is_empty():
					continue
				if not s.hex_units(nb).is_empty():
					continue
				if s.terrain_mp_for(uid, nb) > 2.0:
					continue
				mover = uid
				target = str(s.unit_state[ax]["hex"])
				s.unit_state[uid]["hex"] = nb
				s.unit_state[uid]["mp_spent"] = 0.0
				s.unit_state[uid]["start_in_ezoc"] = false
				break
			if mover != "":
				break
		if mover != "":
			break
	check("found overrun setup", mover != "", true)
	if mover == "":
		quit(1)
		return
	var targets := s.overrun_targets_for(mover)
	check("target eligible", targets.has(target), true)
	var detail := s.resolve_overrun(mover, target)
	check("overrun resolved", bool(detail.get("ok", false)), true)
	if s.is_alive(mover):
		check("movement ends after overrun", s.unit_state[mover]["mp_spent"], s.effective_ma(mover))
	else:
		# 突袭有骰：这个设置下突袭方有小概率被打掉，此时移动点数无意义。
		print("SKIP  movement ends after overrun（该单位在突袭中被打掉）")
	if s.hex_units(target).is_empty() and s.is_alive(mover):
		check("moved into emptied target", s.unit_state[mover]["hex"], target)
	# 10.0 非 overrun：谁进由玩家在推进窗里点的那一枚决定；一枚都不点就是不推进。
	var s2 := GameState.new()
	s2.load_work("rostov-41", "2.1")
	var first := ""
	var second := ""
	var hole_a := ""
	var hole_b := ""
	for uid in s2.unit_state:
		if s2.unit_side(uid) != "axis" or not s2.is_alive(uid):
			continue
		var hx := str(s2.unit_state[uid]["hex"])
		var holes: Array = []
		for nb in HexGrid.neighbors(hx):
			if s2.hexes.has(nb) and s2.hex_units(nb).is_empty():
				holes.append(nb)
		if holes.size() < 2:
			continue
		first = str(uid)
		hole_a = str(holes[0])
		hole_b = str(holes[1])
		for other in s2.unit_state:
			if str(other) != first and s2.unit_side(other) == "axis" and s2.is_alive(other):
				second = str(other)
				break
		if second != "":
			break
	if first != "" and second != "":
		s2.unit_state[second]["hex"] = str(s2.unit_state[first]["hex"])
		s2.invalidate_zoc()
		var stay: String = str(s2.unit_state[first]["hex"])
		s2.advance_after_combat(hole_a, [second, first])
		check("first pick advances", s2.unit_state[second]["hex"], hole_a)
		# 10.0：不分非 overrun/overrun，能进的都进，上限由堆叠规则定。
		check("second pick advances too", s2.unit_state[first]["hex"], hole_a)
		s2.advance_after_combat(hole_b, [])
		check("an empty pick never advances", s2.hex_units(hole_b).is_empty(), true)
	else:
		print("SKIP no two axis counters with holes")
	# 10.0：炮兵不提供攻击力，不参战，也不随推进（INS 专规明写）。
	if first != "":
		var arty := ""
		for uid in s2.unit_state:
			if s2.unit_side(uid) == "axis" and s2.is_alive(uid) and s2.is_artillery(uid):
				arty = str(uid)
				break
		var hole_c := ""
		for nb in HexGrid.neighbors(str(s2.unit_state[first]["hex"])):
			if s2.hexes.has(nb) and s2.hex_units(nb).is_empty():
				hole_c = str(nb)
				break
		if arty != "" and hole_c != "":
			var stay2 := str(s2.unit_state[first]["hex"])
			s2.unit_state[arty]["hex"] = stay2
			s2.invalidate_zoc()
			s2.advance_after_combat(hole_c, [arty])
			check("artillery never advances", s2.unit_state[arty]["hex"], stay2)
			check("artillery pick leaves the hole empty", s2.hex_units(hole_c).is_empty(), true)
		else:
			print("SKIP no artillery / hole for advance test")
	if fails == 0:
		print("ALL OVERRUN TESTS PASS")
		quit(0)
	else:
		quit(1)

