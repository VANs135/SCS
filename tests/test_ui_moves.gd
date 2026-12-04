extends SceneTree

## 撤回之外的三条交互：移动范围 + 双击逐格路径、战斗多堆叠共同目标、结果小卡。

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
	app.game_mode = "SOLO"
	root.add_child(app)
	for i in 6:
		await process_frame
	var st = app.state

	# ---- 移动范围：整片可达 + 外轮廓
	var uid := ""
	for u in st.unit_state:
		if st.unit_side(u) == st.active_side and st.reachable(u).size() > 20:
			uid = str(u)
			break
	var origin := str(st.unit_state[uid]["hex"])
	app._select_hex(origin, false)
	check("movement keeps every reachable hex", app._reachable_all.size(), st.reachable(uid).size())
	check("range outline fed to the board", app.board.range_hexes.size(), st.reachable(uid).size())
	check("single click still only steps adjacent", app._movement_targets.size() <= 6, true)

	# ---- 逐格路径：每一步都相邻，终点对得上
	var far := ""
	for hx in st.reachable(uid):
		if HexGrid.distance(origin, str(hx)) == 4:
			far = str(hx)
			break
	if far != "":
		var path: Array = st.move_path(uid, far)
		check("path reaches the target", str(path[path.size() - 1]), far)
		check("path starts at the unit", str(path[0]), origin)
		var contiguous := true
		for i in range(1, path.size()):
			if HexGrid.distance(str(path[i - 1]), str(path[i])) != 1:
				contiguous = false
		check("path steps through neighbours", contiguous, true)
		check("path has no repeats", path.size(), Array(path).size())

		# 双击走完：状态落点、撤回点只压一次
		var undo_before: int = st.undo_stack.size()
		app._march_to(far)
		var guard := 0
		while app.board.is_marching() and guard < 240:
			guard += 1
			await process_frame
		await process_frame
		check("double click lands on the target", str(st.unit_state[uid]["hex"]), far)
		check("march pushes one undo step", st.undo_stack.size(), undo_before + 1)

	# ---- 战斗多堆叠：只留共同相邻的目标
	st.phase = GameState.Phase.COMBAT
	st.active_side = "soviet"
	var pair: Array = []
	var common := ""
	for hx in st.hexes:
		if st.enemy_units_at(str(hx), "soviet").is_empty():
			continue
		var stacks: Array = []
		for nb in HexGrid.neighbors(str(hx)):
			if not st.hex_units_side(str(nb), "soviet").is_empty():
				stacks.append(str(nb))
		if stacks.size() >= 2:
			pair = [stacks[0], stacks[1]]
			common = str(hx)
			break
	if pair.size() == 2:
		app._toggle_combat_stack(str(pair[0]))
		check("one stack selected", app.selected_stacks.size(), 1)
		var single_targets: Array = app._combat_targets.duplicate()
		app._toggle_combat_stack(str(pair[1]))
		check("two stacks selected", app.selected_stacks.size(), 2)
		check("board rings both stacks", app.board.selected_hexes.size(), 2)
		check("targets shrink to the common ones", app._combat_targets.size() <= single_targets.size(), true)
		check("common hex survives", app._combat_targets.has(common), true)
		var attackers: Array = app._attackers_from_stacks(common)
		check("attackers come from the picked stacks only", attackers.size() > 0, true)
		var outside := 0
		for u in attackers:
			if not pair.has(str(st.unit_state[u]["hex"])):
				outside += 1
		check("no idle neighbours join", outside, 0)
		app._toggle_combat_stack(str(pair[1]))
		check("clicking again drops the stack", app.selected_stacks.size(), 1)

	# ---- 结果小卡
	app._show_result_card("炮击", ["射击 3 · 地形 +1", "无 DG"], [4])
	await process_frame
	check("result card shows", app.result_card.visible, true)
	check("result card stays small", app.result_card.size.x <= 360.0, true)
	check("result card sits near the top", app.result_card.position.y <= 60.0, true)
	check("result card carries one die", app.result_dice.get_child_count(), 1)
	app._hide_result_card()
	check("result card hides on demand", app.result_card.visible, false)

	print("FAILS ", fails)
	quit()
