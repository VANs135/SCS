extends SceneTree

## SCS 9.0b / 9.0d / 2.1d：撤退损失是「整堆每格 1 点」，不是「每单位每格 1 点」。
## 两条都用同一个 3 枚两血单位的堆叠验证：
##  A 全六邻格被敌军占住 → 1 格撤不动 → 整堆 1 点（当前实现曾按单位累加成 3 点）
##  B 只有 1 个可撤格、且该格在 EZOC 里 → 撤进去 1 格 → 整堆 1 点
## 运行：godot --headless --path . --script tests/test_retreat_stack_loss.gd

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _count_lost(s, ids: Array) -> int:
	var n := 0
	for uid in ids:
		if not s.is_alive(str(uid)) or s.is_step_lost(str(uid)):
			n += 1
	return n


func _setup(s, hx: String, allies: Array, germans: Array, slots: Array) -> Array:
	var ids: Array = []
	for i in 3:
		var uid := str(allies[i])
		s.unit_state[uid]["hex"] = hx
		s.unit_state[uid]["step_loss"] = false
		ids.append(uid)
	for i in slots.size():
		s.unit_state[str(germans[i])]["hex"] = str(slots[i])
	s.invalidate_zoc()
	return ids


func _run() -> void:
	var s = GameState.new()
	s.load_work("it-never-snows", "5.3")
	var allied: Array = []
	var german: Array = []
	for uid in s.unit_state:
		if not s.is_alive(uid):
			continue
		if s.unit_steps(uid) < 2:
			continue
		if s.unit_side(uid) == "allied":
			allied.append(uid)
		elif s.unit_side(uid) == "german":
			german.append(uid)
	if allied.size() < 3 or german.size() < 6:
		print("SKIP  两血单位不足")
		quit(0)
		return

	# ---------- A：六邻格全被敌军占住，撤退格数为 0 能完成 ----------
	var hx_a := ""
	var nb_a: Array = []
	for h in s.hexes:
		var c: Array = []
		for nb in HexGrid.neighbors(str(h)):
			if s.hexes.has(nb):
				c.append(nb)
		if c.size() == 6:
			hx_a = str(h)
			nb_a = c
			break
	if hx_a == "":
		print("SKIP  找不到六邻格齐全的格")
		quit(0)
		return
	var ids_a := _setup(s, hx_a, allied, german, nb_a)
	s.retreat_group(ids_a, hx_a, 1, "defense")
	check("9.0b 三单位堆叠撤不动 1 格，整堆只损 1 点", _count_lost(s, ids_a), 1)
	check("9.0b 撤退格数不按单位累加", _count_lost(s, ids_a) < 3, true)

	# ---------- B：只剩一个可撤格，且它落在 EZOC 里 ----------
	var s2 = GameState.new()
	s2.load_work("it-never-snows", "5.3")
	var allied2: Array = []
	var german2: Array = []
	for uid in s2.unit_state:
		if not s2.is_alive(uid) or s2.unit_steps(uid) < 2:
			continue
		if s2.unit_side(uid) == "allied":
			allied2.append(uid)
		elif s2.unit_side(uid) == "german":
			german2.append(uid)
	var hx_b := ""
	var occupied: Array = []
	var open_nb := ""
	for h in s2.hexes:
		var nbs: Array = []
		for nb in HexGrid.neighbors(str(h)):
			if s2.hexes.has(nb):
				nbs.append(nb)
		if nbs.size() != 6:
			continue
		# 取前 5 格当敌军占位，留第 6 格可撤；该格要离 h 两格处有敌军 → 在 EZOC 里。
		var cand_open := str(nbs[5])
		var zoc_from := ""
		for n2 in HexGrid.neighbors(cand_open):
			if s2.hexes.has(n2) and HexGrid.distance(n2, str(h)) == 2:
				zoc_from = n2
				break
		if zoc_from == "":
			continue
		hx_b = str(h)
		open_nb = cand_open
		occupied = [nbs[0], nbs[1], nbs[2], nbs[3], nbs[4], zoc_from]
		break
	if hx_b == "":
		print("SKIP  找不到「一出口且在 EZOC」的格")
		quit(0)
		return
	var ids_b := _setup(s2, hx_b, allied2, german2, occupied)
	s2.retreat_group(ids_b, hx_b, 1, "defense")
	check("2.1d 三单位整堆撤进 1 个 EZOC 格，只损 1 点", _count_lost(s2, ids_b), 1)
	var moved_into_open := 0
	for uid in ids_b:
		if s2.is_alive(str(uid)) and str(s2.unit_state[str(uid)]["hex"]) == open_nb:
			moved_into_open += 1
	check("整堆撤到同一个格", moved_into_open, 3)

	# ---------- C：8.0c 拥有者指定承担者，撤退折损不再由程序挑最强 ----------
	var s3 = GameState.new()
	s3.load_work("it-never-snows", "5.3")
	var allied3: Array = []
	var german3: Array = []
	for uid in s3.unit_state:
		if not s3.is_alive(uid) or s3.unit_steps(uid) < 2:
			continue
		if s3.unit_side(uid) == "allied":
			allied3.append(uid)
		elif s3.unit_side(uid) == "german":
			german3.append(uid)
	var hx_c := ""
	var nb_c: Array = []
	for h in s3.hexes:
		var c3: Array = []
		for nb in HexGrid.neighbors(str(h)):
			if s3.hexes.has(nb):
				c3.append(nb)
		if c3.size() == 6:
			hx_c = str(h)
			nb_c = c3
			break
	if hx_c == "":
		print("SKIP  找不到六邻格齐全的格")
		quit(0)
		return
	var ids_c := _setup(s3, hx_c, allied3, german3, nb_c)
	var weak := str(ids_c[0])
	var strongest := str(ids_c[0])
	for uid in ids_c:
		if s3.printed_defense(str(uid)) < s3.printed_defense(weak):
			weak = str(uid)
		if s3.printed_defense(str(uid)) > s3.printed_defense(strongest):
			strongest = str(uid)
	if s3.printed_defense(weak) == s3.printed_defense(strongest):
		# 三枚防御力相同就换一组不同防御力的三单位堆叠。
		var pick: Array = []
		var seen := {}
		for uid in allied3:
			var dv := s3.printed_defense(str(uid))
			if seen.has(dv):
				continue
			seen[dv] = true
			pick.append(str(uid))
			if pick.size() == 3:
				break
		if pick.size() < 3:
			print("SKIP  找不到防御力互不相同的三枚单位")
			quit(0)
			return
		ids_c = _setup(s3, hx_c, pick, german3, nb_c)
		weak = str(ids_c[0])
		strongest = str(ids_c[0])
		for uid in ids_c:
			if s3.printed_defense(str(uid)) < s3.printed_defense(weak):
				weak = str(uid)
			if s3.printed_defense(str(uid)) > s3.printed_defense(strongest):
				strongest = str(uid)
	# 9.0b：两点均可指派给同一个有两步的单位。
	s3.retreat_group(ids_c, hx_c, 2, "defense", {}, [weak, weak])
	check("9.0b 可由指定单位承担两点撤退折损", s3.is_alive(weak), false)
	check("9.0b 不强制由最强单位承担首点", s3.is_step_lost(strongest), false)

	# ---------- D：人类玩家撤退折损不能由内核自动补派，先挂起再按指定落账 ----------
	var s4 = GameState.new()
	s4.load_work("it-never-snows", "5.3")
	var allied4: Array = []
	var german4: Array = []
	for uid in s4.unit_state:
		if not s4.is_alive(uid) or s4.unit_steps(uid) < 2:
			continue
		if s4.unit_side(uid) == "allied":
			allied4.append(uid)
		elif s4.unit_side(uid) == "german":
			german4.append(uid)
	var hx_d := hx_c
	var nb_d: Array = []
	for nb in HexGrid.neighbors(hx_d):
		if s4.hexes.has(str(nb)):
			nb_d.append(str(nb))
	var ids_d := _setup(s4, hx_d, allied4, german4, nb_d)
	var weak_d := str(ids_d[0])
	var strongest_d := str(ids_d[0])
	for uid in ids_d:
		if s4.printed_defense(str(uid)) < s4.printed_defense(weak_d):
			weak_d = str(uid)
		if s4.printed_defense(str(uid)) > s4.printed_defense(strongest_d):
			strongest_d = str(uid)
	if weak_d == strongest_d:
		weak_d = str(ids_d[1])
	s4._retreat_group_to(ids_d, hx_d, 2, {}, [], true)
	check("9.0b 人类玩家折损先挂起，不自动落账", s4.retreat_loss_pending.size(), 1)
	var pending_count := int(s4.retreat_loss_pending[0].get("count", 0)) if not s4.retreat_loss_pending.is_empty() else 0
	check("9.0b 挂起的是 2 点整堆折损", pending_count, 2)
	check("9.0b 挂起时还没有单位吃损失",
		s4.is_step_lost(weak_d) or s4.is_step_lost(strongest_d), false)
	check("9.0b 未派满时不能确认", s4.apply_retreat_loss([weak_d]), false)
	check("9.0b 可按拥有者指定结算", s4.apply_retreat_loss([weak_d, weak_d]), true)
	check("9.0b 指定的弱单位损两步", s4.is_alive(weak_d), false)
	check("9.0b 最强单位未被改派折损", s4.is_step_lost(strongest_d), false)
	check("9.0b 指定后挂起清空", s4.retreat_loss_pending.size(), 0)

	_check_ezoc_stops_retreat()
	print("RETREAT STACK LOSS  ", "PASS" if fails == 0 else "FAIL", "  fails=", fails)
	quit(0 if fails == 0 else 1)


func _check_ezoc_stops_retreat() -> void:
	var s := GameState.new()
	s.load_work("rostov-41", "2.1")
	s.phase = GameState.Phase.COMBAT
	var defender := "C067"
	var enemy := "C001"
	var origin := "30.01"
	var ezoc := "31.02"
	var last := "32.02"
	s.unit_state.clear()
	s._place_unit(defender, origin, false)
	s._place_unit(enemy, "31.01", false)
	s.entered["soviet"].erase(last)
	s.invalidate_zoc()
	check("9.0d 第一格在 EZOC，第二格在 EZOC 外",
		[s.is_enemy_zoc(ezoc, "soviet"), s.is_enemy_zoc(last, "soviet")], [true, false])
	s._retreat_group_to([defender], origin, 2, {defender: [ezoc, last]}, [], true)
	check("9.0d 等待指派时停在第一格", s.unit_state[defender]["hex"], ezoc)
	check("9.0d 确认第一格折损", s.apply_retreat_loss([defender]), true)
	check("9.0d 一步单位在第一格消灭", s.is_alive(defender), false)
	check("9.0d 被消灭的单位未控制第二格", s.entered["soviet"].has(last), false)
	s.unit_defs[defender]["steps"] = 2
	s._place_unit(defender, origin, false)
	s._retreat_group_to([defender], origin, 2, {defender: [ezoc, last]}, [], true)
	check("9.0d 两步单位也要先确认折损", s.unit_state[defender]["hex"], ezoc)
	check("9.0d 两步单位折损后可继续已选路径", s.apply_retreat_loss([defender]), true)
	check("9.0d 幸存单位继续撤到第二格", s.unit_state[defender]["hex"], last)
	s._place_unit(defender, origin, false)
	s._retreat_group_to([defender], origin, 2, {defender: [ezoc]}, [], true)
	check("9.0d 下一步需要重新选路时先结算首格折损", s.apply_retreat_loss([defender]), true)
	check("9.1a 幸存单位在有合法下一步时等待玩家补选",
		[s.retreat_path_pending, s.retreat_remaining_steps()], [[defender], 1])
	s.resume_retreat({defender: [last]})
	check("9.1a 补选路径从暂停格继续", s.unit_state[defender]["hex"], last)
