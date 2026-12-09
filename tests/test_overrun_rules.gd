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
	# 7.2e/10.0：印刷攻击力为 0 的单位可以随推进。罗斯托夫没有专规排除炮兵，
	# 所以炮兵也应进入；只有 INS 的 profile 额外声明“炮兵不随推进”。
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
			check("Rostov artillery advances under 7.2e/10.0", s2.unit_state[arty]["hex"], hole_c)
			check("artillery pick fills the hole", s2.hex_units(hole_c).is_empty(), false)
		else:
			print("SKIP no artillery / hole for advance test")
	# SCS 6.0b：目标格只有一个单位时只出一个攻击单位；目标格本身就是堆叠时
	# 才允许整叠一起突袭（6.0：多个单位必须在开始时就已堆叠）。
	var s4 := GameState.new()
	s4.load_all()
	s4.phase = GameState.Phase.MOVEMENT
	var atk := ""
	var tgt := ""
	for uid in s4.unit_state:
		if s4.unit_side(uid) != "soviet" or not s4.is_alive(uid) or s4.is_artillery(uid):
			continue
		if s4.effective_ma(uid) < 2.0:
			continue
		# 6.0：同格整叠在开始时就已堆叠；本段还要再塞一个同伴，发起格必须还有空位，
		# 否则加进去就是超堆叠（4.0 另有惩罚）。
		if s4.stack_count(str(s4.unit_state[uid]["hex"]), "soviet") \
				>= s4._stack_limit_at(str(s4.unit_state[uid]["hex"]), "soviet"):
			continue
		s4.unit_state[uid]["start_in_ezoc"] = false
		for nb in HexGrid.neighbors(str(s4.unit_state[uid]["hex"])):
			if not s4.hexes.has(nb) or s4.hex_units(nb).size() != 1:
				continue
			if s4.unit_side(str(s4.hex_units(nb)[0])) == "soviet":
				continue
			if s4.terrain_mp_for(uid, nb) > 2.0:
				continue
			# 目标格若在别的敌人 ZOC 里，6.0 还要再付进入 ZOC 的 2MP；
			# 本段只验 6.0b 的“只出一个攻击单位”，挑个不在 EZOC 的目标。
			if s4.is_enemy_zoc(nb, "soviet"):
				continue
			atk = str(uid)
			tgt = str(nb)
			break
		if atk != "":
			break
	check("6.0b found a lone defender", atk != "", true)
	# SCS 6.0：突袭成本＝地形 + 进入 EZOC（若有）+ 2MP，6.0c 只封顶地形那一段。
	var zoc_pair := ["", ""]
	for uid in s4.unit_state:
		if s4.unit_side(uid) != "soviet" or not s4.is_alive(uid) or s4.is_artillery(uid):
			continue
		for nb in HexGrid.neighbors(str(s4.unit_state[uid]["hex"])):
			if not s4.hexes.has(nb) or s4.hex_units(nb).is_empty():
				continue
			if s4.unit_side(str(s4.hex_units(nb)[0])) == "soviet":
				continue
			if s4.is_enemy_zoc(nb, "soviet"):
				zoc_pair = [str(uid), str(nb)]
				break
		if zoc_pair[0] != "":
			break
	if zoc_pair[0] != "":
		var c := s4.overrun_entry_cost(zoc_pair[0], zoc_pair[1])
		var no_zoc := s4.terrain_mp_for(zoc_pair[0], zoc_pair[1]) \
			+ s4.edge_cost(str(s4.unit_state[zoc_pair[0]]["hex"]), zoc_pair[1], \
				s4.unit_def(zoc_pair[0]), zoc_pair[0])
		check("6.0 overrun cost adds entering EZOC", c - no_zoc, 2.0)
	else:
		print("SKIP no EZOC target for 6.0 cost check")
	if atk == "":
		quit(1)
		return
	var buddy := ""
	for uid in s4.unit_state:
		if str(uid) != atk and s4.unit_side(uid) == "soviet" and s4.is_alive(uid) and not s4.is_artillery(uid):
			buddy = str(uid)
			break
	check("6.0b found a stackmate", buddy != "", true)
	if buddy != "":
		s4.unit_state[buddy]["hex"] = str(s4.unit_state[atk]["hex"])
		s4.unit_state[buddy]["mp_spent"] = 0.0
		s4.unit_state[buddy]["start_in_ezoc"] = false
		s4.invalidate_zoc()
		check("6.0b lone defender accepts the target", s4.overrun_targets_for(atk).has(tgt), true)
		check("6.0b only the moving unit attacks", s4.overrun_attackers(atk, tgt).size(), 1)
		var detail2 := s4.resolve_overrun(atk, tgt)
		check("6.0b overrun resolved", bool(detail2.get("ok", false)), true)
		check("6.0b single attacker recorded", (detail2.get("attacker_ids", []) as Array).size(), 1)
		check("6.0b idle stackmate keeps its MP", float(s4.unit_state[buddy]["mp_spent"]), 0.0)
		var def2 := ""
		for uid in s4.unit_state:
			if s4.unit_side(uid) == "axis" and s4.is_alive(uid) and str(s4.unit_state[uid]["hex"]) != tgt:
				def2 = str(uid)
				break
		if def2 != "":
			s4.unit_state[def2]["hex"] = tgt
			var stack_n := s4.hex_units_side(str(s4.unit_state[atk]["hex"]), "soviet").size()
			check("6.0b stacked defender allows the stack",
				s4.overrun_attackers(atk, tgt).size(), stack_n)
		else:
			print("SKIP no second axis counter for stacked-defender check")
	if fails == 0:
		print("ALL OVERRUN TESTS PASS")
		quit(0)
	else:
		quit(1)

