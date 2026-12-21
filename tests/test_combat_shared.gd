extends SceneTree

## 战斗阶段多堆叠"共同进攻"：点 A 亮 A 能打的敌格，再点 B 只留 A∩B；
## 配不上的堆叠一个都不亮。点共同敌格进指派窗，窗里按堆叠一行一组。
## 运行：godot --headless --path . --script tests/test_combat_shared.gd

var fails := 0


func check(label: String, got, want) -> void:
	var ok: bool = got == want
	if ok:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var app = load("res://main.tscn").instantiate()
	app.scenario_id = "2.2"
	app.game_mode = "SOLO"
	root.add_child(app)
	for i in 10:
		await process_frame
	var s: GameState = app.state
	s.phase = GameState.Phase.COMBAT
	s.active_side = "axis"

	var pool: Array = []
	for uid in s.unit_state:
		if not s.is_alive(uid) or s.unit_side(uid) != "axis":
			continue
		if s.is_artillery(uid) or s.printed_attack(uid) <= 0:
			continue
		pool.append(str(uid))
		if pool.size() >= 8:
			break
	check("scenario has enough attackers", pool.size() >= 3, true)

	var orig := {}
	for uid in pool:
		orig[uid] = str(s.unit_state[uid]["hex"])
	s.invalidate_zoc()

	# 找一处有守军的苏军格，且至少三处邻居是德军步兵打得到的（临时试放再还原）。
	var target := ""
	var spots: Array = []
	var picks: Array = []
	for hx in s.hexes:
		var ehx := str(hx)
		if s.enemy_units_at(ehx, "axis").is_empty():
			continue
		var cand: Array = []
		var cand_uid: Array = []
		var used0: Array = []
		for nb in HexGrid.neighbors(ehx):
			var h := str(nb)
			if not s.hex_units_side(h, "soviet").is_empty():
				continue
			if s.hex_units_side(h, "axis").size() >= 3:
				continue
			for uid in pool:
				if used0.has(uid):
					continue
				var back := str(s.unit_state[uid]["hex"])
				s.unit_state[uid]["hex"] = h
				s.invalidate_zoc()
				var can: bool = not app._stack_attackers(h, ehx).is_empty()
				s.unit_state[uid]["hex"] = back
				if can:
					cand.append(h)
					cand_uid.append(uid)
					used0.append(uid)
					break
			if cand.size() >= 3:
				break
		s.invalidate_zoc()
		if cand.size() >= 3:
			target = ehx
			spots = cand
			picks = cand_uid
			break
	check("a defender hex has three attacking neighbours", target != "", true)
	if target == "":
		quit(1)
		return

	# 正式摆盘：三枚步兵各占一处相邻格。
	for i in 3:
		s.unit_state[str(picks[i])]["hex"] = str(spots[i])
	s.invalidate_zoc()

	var a: String = str(spots[0])
	var b: String = str(spots[1])
	var c: String = str(spots[2])

	app._on_hex_clicked(a)
	check("A alone lights the shared target", app._combat_targets.has(target), true)
	var only_a: Array = app._combat_targets.duplicate()

	app._on_hex_clicked(b)
	check("A+B keep the shared target", app._combat_targets.has(target), true)
	for hx in app._combat_targets:
		check("A+B light nothing else", only_a.has(hx), true)

	app._on_hex_clicked(c)
	check("A+B+C keep the shared target", app._combat_targets.has(target), true)

	# 只 A 能打到的敌格，A+B/C 时不应再亮。
	var lonely := ""
	for nb in HexGrid.neighbors(a):
		var h := str(nb)
		if h == target or s.enemy_units_at(h, "axis").is_empty():
			continue
		if app._stack_attackers(c, h).is_empty():
			lonely = h
			break
	if lonely != "":
		check("a target only A can reach drops out", app._combat_targets.has(lonely), false)

	# 点共同敌格：进指派窗，所有能参战的堆叠各一行（含周围可打目标的其他友军堆叠）。
	app._on_hex_clicked(target)
	await process_frame
	check("assign window opens", app.choice_card.visible, true)
	check("assign title names the acting side", app.choice_title.text,
		"%s · 指派进攻单位" % s.side_name(s.active_side))
	var rows := 0
	for n in app.choice_list.get_children():
		if n is PanelContainer:
			rows += 1
	var by_hex := {}
	for uid in app._assign_all:
		var h := str(s.unit_state[str(uid)]["hex"])
		by_hex[h] = int(by_hex.get(h, 0)) + 1
	check("assign offers at least the three adjacent stacks", by_hex.size() >= 3, true)
	check("assign shows one row per offered stack", rows, by_hex.size())
	for spot in spots:
		check("stack %s is offered for the attack" % spot, by_hex.has(spot), true)
	# 组标一次点选整堆加入/移出；指派阶段始终不显示预判。
	var rep_uid := str(app._assign_all[0])
	var rep_hx := str(s.unit_state[rep_uid]["hex"])
	var group_total := 0
	var group_picked := 0
	for uid in app._assign_all:
		if str(s.unit_state[str(uid)]["hex"]) == rep_hx:
			group_total += 1
			if app._assign_ids.has(str(uid)):
				group_picked += 1
	var expected_after := 0 if group_picked == group_total else group_total
	app._assign_toggle_stack(rep_uid)
	var group_after := 0
	for uid in app._assign_all:
		if str(s.unit_state[str(uid)]["hex"]) == rep_hx and app._assign_ids.has(str(uid)):
			group_after += 1
	check("group tag toggles the whole stack at once", group_after, expected_after)
	check("group toggle keeps preview hidden in assign", app._combat_previews.is_empty(), true)
	app._assign_toggle_stack(rep_uid)
	var group_back := 0
	for uid in app._assign_all:
		if str(s.unit_state[str(uid)]["hex"]) == rep_hx and app._assign_ids.has(str(uid)):
			group_back += 1
	check("group tag toggles the stack back", group_back, group_picked)

	if fails == 0:
		print("ALL COMBAT SHARED TESTS PASS")
		quit(0)
	else:
		quit(1)
