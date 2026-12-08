extends SceneTree

## SCS 4.0a：超堆叠要消灭哪几个「由拥有者玩家自行选择」。这里把 limit+1 枚友军
## 放进同一格，指定其中一枚承担，断言被消灭的是它而不是程序自己挑的那个。
## 运行：godot --headless --path . --script tests/test_overstack_choice.gd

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
	var s = GameState.new()
	s.load_work("it-never-snows", "5.3")
	var hx := ""
	for h in s.hexes:
		if s.hex_units(str(h)).is_empty():
			hx = str(h)
			break
	if hx == "":
		print("SKIP  找不到空格")
		quit(0)
		return
	var limit: int = s._stack_limit_at(hx, "allied")
	var ids: Array = []
	for uid in s.unit_state:
		if s.unit_side(uid) != "allied" or not s.is_alive(uid):
			continue
		if s.is_artillery(uid):
			continue
		ids.append(str(uid))
		if ids.size() >= limit + 1:
			break
	if ids.size() < limit + 1:
		print("SKIP  友军单位不足以填满一个超堆叠格")
		quit(0)
		return
	for uid in ids:
		s.unit_state[uid]["hex"] = hx
	s.invalidate_zoc()
	check("4.0a 起始超堆叠", s.stack_count(hx, "allied"), limit + 1)
	var pick := str(ids[ids.size() - 1])
	s.apply_overstack("allied", "phase", [pick])
	check("4.0a 被指定承担的单位被消灭", s.is_alive(pick), false)
	var left := 0
	for uid in ids:
		if s.is_alive(str(uid)):
			left += 1
	check("4.0a 其余单位留在格内", left, limit)
	check("4.0a 消灭后不再超堆叠", s.stack_count(hx, "allied"), limit)

	# 4.0a：没给选择时不替拥有者决定。只登记待选，阶段也停住。
	var hx2 := ""
	for h in s.hexes:
		if h != hx and s.hex_units(str(h)).is_empty():
			hx2 = str(h)
			break
	var ids2: Array = []
	for uid in s.unit_state:
		if s.unit_side(uid) != "allied" or not s.is_alive(uid):
			continue
		ids2.append(str(uid))
		if ids2.size() >= limit + 1:
			break
	check("第二格有足够单位", ids2.size(), limit + 1)
	for uid in ids2:
		s.unit_state[uid]["hex"] = hx2
	s.invalidate_zoc()
	var r_none: Dictionary = s.apply_overstack("allied", "phase")
	check("未给选择时一格都不消灭", s.stack_count(hx2, "allied"), limit + 1)
	check("未给选择时登记待选", s.has_overstack_pending("allied"), true)
	var entry2: Dictionary = {}
	for e in s.overstack_entries("allied"):
		if str(e.get("hex", "")) == hx2:
			entry2 = e
	check("待选记录指向该格", entry2.is_empty(), false)
	# 剧本初设自带的其它超堆叠格也进了待选队列：先由“拥有者”把它们各选掉，
	# 让本用例只剩 hx2 一格、便于验证阶段是否被待选挡住。
	for e in s.overstack_entries("allied"):
		if str(e.get("hex", "")) == hx2:
			continue
		var other: Array = []
		for uid in e.get("ids", []):
			if other.size() >= int(e.get("excess", 0)):
				break
			other.append(str(uid))
		s.resolve_overstack_choice(str(e.get("hex", "")), "allied", other)
	check("其它格选完后只剩本用例的待选", s.overstack_entries("allied").size(), 1)
	var r_empty: Dictionary = s.resolve_overstack_choice(hx2, "allied", [])
	check("空选择被拒", bool(r_empty.get("ok", true)), false)
	check("空选择不消灭单位", s.stack_count(hx2, "allied"), limit + 1)

	s.phase = GameState.Phase.MOVEMENT
	s.active_side = "allied"
	var phase_before: int = s.phase
	s.end_phase()
	check("待选未清时阶段不推进", s.phase, phase_before)
	check("待选未清时仍待选", s.has_overstack_pending("allied"), true)

	var pick2 := str(ids2[0])
	var r_ok: Dictionary = s.resolve_overstack_choice(hx2, "allied", [pick2])
	check("选后消灭指定单位", s.is_alive(pick2), false)
	check("选后不再超堆叠", s.stack_count(hx2, "allied"), limit)
	check("选后待选清空", s.has_overstack_pending("allied"), false)
	s.end_phase()
	check("选后阶段可推进", s.phase != phase_before, true)

	# 4.0a 时点由作品声明：INS 只在移动/进击末查，战斗末不扫也不弹窗。
	var hx4 := ""
	for h in s.hexes:
		if h != hx and h != hx2 and s.hex_units(str(h)).is_empty():
			hx4 = str(h)
			break
	var ids4: Array = []
	for uid in s.unit_state:
		if s.unit_side(uid) != "allied" or not s.is_alive(uid):
			continue
		ids4.append(str(uid))
		if ids4.size() >= limit + 1:
			break
	if hx4 != "" and ids4.size() >= limit + 1:
		for uid in ids4:
			s.unit_state[uid]["hex"] = hx4
		s.invalidate_zoc()
		s.active_side = "allied"
		s.phase = GameState.Phase.MOVEMENT
		check("作品声明的移动末会扫超堆叠", s.overstack_owner_picks("allied").size() > 0, true)
		s.phase = GameState.Phase.COMBAT
		check("战斗末不在作品时点，不扫", s.overstack_owner_picks("allied").size(), 0)
		s.phase = GameState.Phase.SUPPLY
		check("补给末不在作品时点，不扫", s.overstack_owner_picks("allied").size(), 0)
	else:
		print("SKIP  第四格或单位不足，跳过时点用例")

	# 换剧本：待选是上一本的运行态，重开时不能留着闸住新剧本的 end_phase。
	var hx3 := ""
	for h in s.hexes:
		if h != hx and h != hx2 and s.hex_units(str(h)).is_empty():
			hx3 = str(h)
			break
	var ids3: Array = []
	for uid in s.unit_state:
		if s.unit_side(uid) != "allied" or not s.is_alive(uid):
			continue
		ids3.append(str(uid))
		if ids3.size() >= limit + 1:
			break
	if hx3 != "" and ids3.size() >= limit + 1:
		for uid in ids3:
			s.unit_state[uid]["hex"] = hx3
		s.invalidate_zoc()
		s.apply_overstack("allied", "phase")
		check("重开前留下待选", s.has_overstack_pending("allied"), true)
		check("重开剧本", s.load_work("it-never-snows", "5.3"), true)
		check("重开后不继承上一本的待选", s.has_overstack_pending("allied"), false)
		check("重开后待选条目为空", s.overstack_entries("allied").size(), 0)
	else:
		print("SKIP  第三格或单位不足，跳过换剧本用例")

	print("OVERSTACK CHOICE  ", "PASS" if fails == 0 else "FAIL", "  fails=", fails)
	quit(0 if fails == 0 else 1)
