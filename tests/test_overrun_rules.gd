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
	# 6.1b：参战单位本阶段只能突袭一次；锁到单位，不是只锁组合键。
	s.overrun_units[mover] = true
	check("unit lock blocks its own target", s.overrun_targets_for(mover).has(target), false)
	s.overrun_units.erase(mover)
	check("unit lock releases after clear", s.overrun_targets_for(mover).has(target), true)
	var detail := s.resolve_overrun(mover, target)
	check("overrun resolved", bool(detail.get("ok", false)), true)
	check("overrun records participating unit lock", s.overrun_units.has(mover), true)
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
			if s2.hexes.has(nb) and s2.hex_units(nb).is_empty() and s2._advance_ok(uid, hx, nb):
				holes.append(nb)
		if holes.size() < 2:
			continue
		first = str(uid)
		hole_a = str(holes[0])
		hole_b = str(holes[1])
		for other in s2.unit_state:
			if str(other) != first and s2.unit_side(other) == "axis" and s2.is_alive(other) \
					and not s2.is_artillery(other) and s2.can_enter_for_zoc(other, hx, hole_a):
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
	# 7.2e：炮兵没有印刷攻击力，不能参战，也就不能随推进；这条通规对
	# 罗斯托夫和 INS 同样成立，不需要按作品另设开关。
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
	# 混编堆叠：目标格是堆叠时整叠突袭，但炮兵/不能攻击的单位不参战，
	# 必须留在发起格；只锁真正参战的单位（6.0b / 6.1b / 7.2e）。
	var s5 := GameState.new()
	s5.load_all()
	s5.phase = GameState.Phase.MOVEMENT
	var mi := ""
	var mt := ""
	for uid in s5.unit_state:
		if s5.unit_side(uid) != "soviet" or not s5.is_alive(uid) or s5.is_artillery(uid):
			continue
		var hx := str(s5.unit_state[uid]["hex"])
		if s5._stack_limit_at(hx, "soviet") < 3:
			continue
		if s5.stack_count(hx, "soviet") + 2 > s5._stack_limit_at(hx, "soviet"):
			continue
		if s5.effective_ma(uid) < 4.0:
			continue
		for nb in HexGrid.neighbors(hx):
			if not s5.hexes.has(nb):
				continue
			if s5.enemy_units_at(nb, "soviet").size() != 1:
				continue
			if s5.terrain_mp_for(uid, nb) > 2.0:
				continue
			if s5._stack_limit_at(nb, "axis") < 2:
				continue
			if s5.effective_ma(uid) < s5.overrun_total_cost(uid, nb):
				continue
			mi = str(uid)
			mt = str(nb)
			break
		if mi != "":
			break
	if mi != "":
		var origin := str(s5.unit_state[mi]["hex"])
		var buddy5 := ""
		for uid in s5.unit_state:
			if str(uid) == mi or s5.unit_side(uid) != "soviet" or not s5.is_alive(uid):
				continue
			if s5.is_artillery(uid):
				continue
			if s5.effective_ma(uid) >= s5.overrun_total_cost(mi, mt):
				buddy5 = str(uid)
				break
		var arty5 := ""
		for uid in s5.unit_state:
			if s5.unit_side(uid) == "soviet" and s5.is_alive(uid) and s5.is_artillery(uid):
				arty5 = str(uid)
				break
		var ax2 := ""
		if buddy5 != "" and arty5 != "":
			for uid in s5.unit_state:
				if s5.unit_side(uid) == "axis" and s5.is_alive(uid) \
						and str(s5.unit_state[uid]["hex"]) != mt:
					ax2 = str(uid)
					break
		if buddy5 != "" and arty5 != "" and ax2 != "":
			s5.unit_state[buddy5]["hex"] = origin
			s5.unit_state[arty5]["hex"] = origin
			s5.unit_state[ax2]["hex"] = mt
			for x in [mi, buddy5, arty5]:
				s5.unit_state[x]["mp_spent"] = 0.0
				s5.unit_state[x]["start_in_ezoc"] = false
			s5.invalidate_zoc()
			check("mixed stack accepts stacked target", s5.overrun_targets_for(mi).has(mt), true)
			var atk_ids := s5.overrun_attackers(mi, mt)
			check("mixed stack attackers", atk_ids.size(), 2)
			check("mixed stack excludes artillery", atk_ids.has(arty5), false)
			var detail3 := s5.resolve_overrun(mi, mt)
			check("mixed stack overrun resolved", bool(detail3.get("ok", false)), true)
			check("mixed stack recorded attackers",
				(detail3.get("attacker_ids", []) as Array).has(arty5), false)
			check("artillery stays in launch hex", s5.unit_state[arty5]["hex"], origin)
			check("artillery pays no overrun MP", float(s5.unit_state[arty5]["mp_spent"]), 0.0)
			check("only participants are locked",
				s5.overrun_stacks.has(s5.overrun_stack_key(mi, [mi, buddy5])), true)
			check("participants locked per unit",
				[s5.overrun_units.has(mi), s5.overrun_units.has(buddy5), s5.overrun_units.has(arty5)],
				[true, true, false])
			check("artillery is not locked",
				s5.overrun_stacks.has(s5.overrun_stack_key(mi, [mi, buddy5, arty5])), false)
		else:
			print("SKIP mixed stack setup")
	else:
		print("SKIP no mixed-stack overrun setup")
	if fails == 0:
		print("ALL OVERRUN TESTS PASS")
		quit(0)
	else:
		quit(1)

