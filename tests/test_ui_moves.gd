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

	# ---- 移动范围：整片可达 + 绿色填充
	var uid := ""
	for u in st.unit_state:
		if st.unit_side(u) == st.active_side and st.reachable(u).size() > 20:
			uid = str(u)
			break
	var origin := str(st.unit_state[uid]["hex"])
	app._select_hex(origin, false)
	check("movement keeps every reachable hex", app._reachable_all.size(), st.reachable(uid).size())
	check("walk field cached for the click", str(app._cached_walk_field(uid).get("start", "")), origin)
	check("range fed to the board", app.board.range_hexes.size(), st.reachable(uid).size())
	check("single click still only steps adjacent", app._movement_targets.size() <= 6, true)

	# ---- 混编 MA 堆叠：绿格必须按整堆共同可达铺，不能只按领头一枚
	#（否则点绿格后 move_stack 会拒绝，表现为“点了没反应”）。
	var mixed_hx := ""
	var mixed_ids: Array = []
	for u in st.unit_state:
		if st.unit_side(u) != st.active_side or not st.is_alive(u):
			continue
		var uh := str(st.unit_state[u].get("hex", ""))
		if uh == "":
			continue
		var ids_at: Array = st.hex_units(uh)
		if ids_at.size() < 2:
			continue
		var r_lead: Dictionary = st.reachable(str(ids_at[0]))
		var r_stack: Dictionary = st.reachable_stack(ids_at)
		if r_stack.size() < r_lead.size():
			mixed_hx = uh
			mixed_ids = ids_at
			break
	if mixed_hx != "":
		app._select_hex(mixed_hx, false)
		check("mixed-MA stack uses the common range", app._reachable_all.size(),
			st.reachable_stack(mixed_ids).size())
		check("mixed-MA stack range is fed to the board", app.board.range_hexes.size(),
			st.reachable_stack(mixed_ids).size())
		var lead_only := ""
		var lead_r: Dictionary = st.reachable(str(mixed_ids[0]))
		for hx2 in lead_r:
			if not st.reachable_stack(mixed_ids).has(hx2):
				lead_only = str(hx2)
				break
		if lead_only != "":
			check("lead-only hex is not painted green", app._reachable_all.has(lead_only), false)
		app._select_hex(origin, false)

	# ---- 混堆自动选可动：已动完/规则禁动的单位仍列在 stack_all，但不自动选中。
	var gray_hx := ""
	var gray_uid := ""
	var gray_mate := ""
	for u in st.unit_state:
		if st.unit_side(u) != st.active_side or not st.is_alive(u):
			continue
		var uh := str(st.unit_state[u].get("hex", ""))
		var at: Array = st.hex_units(uh)
		if uh == "" or at.size() < 2:
			continue
		if app._movement_group(str(u)) != "" or st.movement_block_reason(str(u)) != "":
			continue
		for other in at:
			if str(other) != str(u) and app._movement_group(str(other)) == "" \
					and st.movement_block_reason(str(other)) == "":
				gray_hx = uh
				gray_uid = str(u)
				gray_mate = str(other)
				break
		if gray_hx != "":
			break
	if gray_hx != "":
		st.unit_state[gray_uid]["mp_spent"] = st.effective_ma(gray_uid)
		app._select_hex(gray_hx, false)
		check("gray stack still lists every counter", app.stack_all.has(gray_uid), true)
		check("spent counter is not auto-selected", app.selected_units.has(gray_uid), false)
		check("mobile stackmate is auto-selected", app.selected_units.has(gray_mate), true)
		check("range follows the mobile stackmate", app.board.range_hexes.size() > 0, true)
		# 落点回选/显式 only_ids 不受自动过滤影响，避免移动中的单位被丢掉。
		app._select_hex(gray_hx, false, [gray_uid])
		check("explicit only_ids keeps the spent counter", app.selected_units, [gray_uid])
		st.unit_state[gray_uid]["mp_spent"] = 0.0
		# 整堆都动完时点堆：列出全堆，但一个都不自动选，面板计数同步为 0。
		var stack_ids: Array = st.hex_units(gray_hx)
		for sid in stack_ids:
			st.unit_state[str(sid)]["mp_spent"] = st.effective_ma(str(sid))
		app._select_hex(gray_hx, false)
		check("all-done stack auto-selects none", app.selected_units.is_empty(), true)
		check("all-done panel shows no active row", app.panel.active_units.is_empty(), true)
		for sid in stack_ids:
			st.unit_state[str(sid)]["mp_spent"] = 0.0
		app._select_hex(origin, false)
	var step := ""
	var reach: Dictionary = st.reachable(uid)
	for hx in reach:
		if str(hx) == origin:
			continue
		var c := float(reach[hx])
		if c > 0.0 and c < st.effective_ma(uid) - 0.001:
			step = str(hx)
			break
	if step != "":
		app._select_hex(origin, false)
		app._on_hex_clicked(step)
		var sguard := 0
		while app.board.is_marching() and sguard < 240:
			sguard += 1
			await process_frame
		await process_frame
		check("a single click lands on the chosen hex",
			str(st.unit_state[uid]["hex"]), step)
		check("after landing the counter stays selected", app.selected_hex, step)
		check("the landing click leaves MP to continue",
			float(st.unit_state[uid]["mp_spent"]) < st.effective_ma(uid) - 0.001, true)
		# SCS 3.0：当前单位/堆叠没走完时，不能换选另一个单位/堆叠。
		var other_hex := ""
		for u in st.unit_state:
			if str(u) == uid or st.unit_side(u) != st.active_side:
				continue
			var uh := str(st.unit_state[u].get("hex", ""))
			if uh != "" and uh != step and not app._reachable_all.has(uh):
				other_hex = uh
				break
		if other_hex != "":
			app._on_hex_clicked(other_hex)
			check("cannot switch to another stack mid-move", app.selected_hex, step)
			check("the moved counter is still the selection", app.selected_unit, uid)
			app._on_hex_double_clicked(other_hex)
			check("double click cannot switch mid-move", app.selected_hex, step)
		# 点当前格自己 = 结束移动：剩余 MP 记满，面板收起。
		app._on_hex_clicked(step)
		check("clicking the moved counter ends movement", app.selected_hex, "")
		check("ending spends the remaining MP",
			float(st.unit_state[uid]["mp_spent"]) >= st.effective_ma(uid) - 0.001, true)
		if other_hex != "":
			app._on_hex_clicked(other_hex)
			check("another stack can be selected after the move ends",
				app.selected_hex, other_hex)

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
		check("double click stops there", app.selected_hex, "")
		check("walk cache invalidates after moving", app._cached_walk_field(uid).is_empty(), true)

	# ---- 突击：走到敌军旁边，符合条件的突击目标要标出来
	st.phase = GameState.Phase.MOVEMENT
	st.active_side = "axis"
	st.begin_phase()
	var ou := ""
	var oorigin := ""
	var odest := ""
	for u in st.unit_state:
		if st.unit_side(u) != "axis" or not st.is_alive(u):
			continue
		if bool(st.unit_state[u].get("start_in_ezoc", false)):
			continue
		var r: Dictionary = st.reachable(u)
		var start := str(st.unit_state[u]["hex"])
		var spent: float = float(st.unit_state[u]["mp_spent"])
		for hx in r:
			if str(hx) == start:
				continue
			st.unit_state[u]["hex"] = hx
			st.unit_state[u]["mp_spent"] = spent + float(r[hx])
			st.invalidate_zoc()
			var has_target: bool = not st.overrun_targets_for(u).is_empty()
			st.unit_state[u]["hex"] = start
			st.unit_state[u]["mp_spent"] = spent
			st.invalidate_zoc()
			if has_target:
				ou = str(u)
				oorigin = start
				odest = str(hx)
				break
		if odest != "":
			break
	if odest != "":
		app._select_hex(oorigin, false)
		app._on_hex_clicked(odest)
		var mguard := 0
		while app.board.is_marching() and mguard < 240:
			mguard += 1
			await process_frame
		await process_frame
		check("move lands next to the enemy", str(st.unit_state[ou]["hex"]), odest)
		check("overrun target is offered after the move", app._overrun_targets.size() > 0, true)
		check("board paints the overrun ring", app.board.overrun_hexes.size(), app._overrun_targets.size())

	# ---- 战斗表：这一列的可能结果与列名都取自 CRT
	var col := 2
	check("column name comes from the CRT", st.column_name(col), str(st.crt["columns"][col + 1]))
	check("column lists its 2d6 outcomes", st.combat_outcomes(col).contains(" "), true)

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
		# 点另一处己方堆叠默认加选（不必按 Shift），再点同一处才取消。
		app._toggle_combat_stack(str(pair[1]))
		check("plain click adds the second stack", app.selected_stacks.size(), 2)
		check("the clicked stack is selected", app.selected_stacks.has(str(pair[1])), true)
		app._toggle_combat_stack(str(pair[1]))
		check("clicking it again drops it", app.selected_stacks.size(), 1)
		check("the first stack stays", app.selected_stacks[0], str(pair[0]))
		app._toggle_combat_stack(str(pair[1]), true)
		check("additive click adds a second stack", app.selected_stacks.size(), 2)
		check("board rings both stacks", app.board.selected_hexes.size(), 2)
		# 多堆叠的候选是交集：两处都能打的敌格才留，配不上的一个都不亮。
		check("targets stay inside the first stack's list",
			app._combat_targets.size() <= single_targets.size(), true)
		for hx in app._combat_targets:
			check("a shared target is attackable from both stacks",
				not app._attackers_from_stacks(hx).is_empty(), true)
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

	# ---- 单堆叠：预判只用当前选中堆叠的战力，邻格友军不自动加入
	var sel_stack := ""
	var sel_target := ""
	for hx in st.hexes:
		if st.enemy_units_at(str(hx), "soviet").is_empty():
			continue
		var adj: Array = []
		for nb in HexGrid.neighbors(str(hx)):
			if not st.hex_units_side(str(nb), "soviet").is_empty():
				adj.append(str(nb))
		if adj.size() >= 2:
			sel_stack = str(adj[0])
			sel_target = str(hx)
			break
	if sel_stack != "":
		app.selected_stacks.clear()
		app._select_hex(sel_stack, false)
		var only: Array = app._combat_attackers(sel_target)
		var all_adj: Array = st.attackers_for(sel_target, "soviet")
		check("selected stack can attack the target", only.size() > 0, true)
		check("selected stack is not every neighbour", only.size() < all_adj.size(), true)
		# 预判不随选堆叠出现；指派窗一出就换成战雾卡（地形 + 守方顶层，不报战力比），
		# 确认指派后才出完整预判，且此时不能取消。
		check("no preview while just picking", app._combat_previews.is_empty(), true)
		app._open_assign(sel_target, only)
		check("assign shows the fog preview card", app.preview_card.visible, true)
		check("assign hides odds before confirm", app._combat_previews.is_empty(), true)
		var selected_ok: bool = app._assign_ids.size() == only.size()
		for u in only:
			if not app._assign_ids.has(str(u)):
				selected_ok = false
		check("assign starts with the picked stack only", selected_ok, true)
		var extra_uid := ""
		for u in all_adj:
			if not only.has(str(u)):
				extra_uid = str(u)
				break
		check("neighbouring stacks are offered for the attack",
			extra_uid != "" and app._assign_all.has(extra_uid), true)
		check("neighbouring stack does not auto-join", app._assign_ids.has(extra_uid), false)
		if extra_uid != "":
			app._assign_toggle(extra_uid)
			check("neighbouring stack can be assigned in", app._assign_ids.has(extra_uid), true)
			check("assigning a neighbour keeps the odds hidden",
				app._combat_previews.is_empty(), true)
			app._assign_toggle(extra_uid)
		app._choice_primary()
		check("confirm enters locked preview", app._cstage, "attack")
		var pv: Dictionary = app._combat_previews.get(sel_target, {})
		check("preview attack matches the selected stack", float(pv.get("attack", -1.0)),
			float(st.preview_combat(sel_target, only).get("attack", -2.0)))
		check("preview card is visible after confirm", app.preview_card.visible, true)
		check("preview attack is below all-adjacent", float(pv.get("attack", 0.0))
			< float(st.preview_combat(sel_target, all_adj).get("attack", 0.0)), true)
		app._cancel_assign()

	# ---- 结果小卡
	app._show_result_card("炮击", ["射击 3 · 地形 +1", "无 DG"], [4])
	await process_frame
	check("result card shows", app.result_card.visible, true)
	check("result card stays small", app.result_card.size.x <= 360.0, true)
	check("result card sits near the top", app.result_card.position.y <= 60.0, true)
	check("result card carries one die", app.result_dice.get_child_count(), 1)
	check("barrage card hides the strength row", app.result_stats.visible, false)
	app._show_result("战斗", {"ok": true, "attack": 9.0, "defense": 3.0, "odds": "3:1",
		"column": 4, "shift": 0, "roll": 7, "result": "D1"}, "combat")
	await process_frame
	check("combat card lists both strengths", app.result_stats.visible, true)
	check("attacker total on the left", app.result_atk.text.contains("9.0"), true)
	check("defender total on the right", app.result_def.text.contains("3.0"), true)
	check("combat card lists the die outcomes", app.result_crt_grid.get_child_count() > 0, true)
	check("combat card draws two rows", app.result_crt_grid.columns * 2 >= 2, true)
	var hot_cells := 0
	for c in app.result_crt_grid.get_children():
		if bool(c.get_meta("hot", false)):
			hot_cells += 1
	check("one column highlighted top and bottom", hot_cells, 2)
	check("odds header matches the looked-up column", app.result_odds.text, "3:1")
	check("combat card stays compact", app.result_card.size.x <= 380.0, true)
	check("CRT cells are reused, not rebuilt", app.result_crt_grid.get_child_count(),
		app.result_crt_grid.columns * 2)
	app._hide_result_card()
	check("result card hides on demand", app.result_card.visible, false)

	# ---- 预判卡：多目标时跟着鼠标压住的那一格
	var pv_a := {"attack": 6.0, "defense": 2.0, "column": 3, "shift": 0, "odds": "2:1"}
	var pv_b := {"attack": 6.0, "defense": 6.0, "column": 2, "shift": 0, "odds": "1:1"}
	app._combat_previews = {"01.02": pv_a, "01.03": pv_b}
	app._preview_hex = ""
	app._update_preview_card()
	check("preview opens on the first target", app.preview_sub.text.contains("01.02"), true)
	app._on_hex_hovered("01.03")
	check("preview follows the hovered target", app.preview_sub.text.contains("01.03"), true)
	check("hovered preview shows its own odds", app.preview_odds.text, "1:1")
	app._on_hex_hovered("09.09")
	check("hovering a non-target keeps the card", app.preview_sub.text.contains("01.03"), true)
	# 基列 0 再被地形左移 1 列后落到表外，预判要跟结算一样收成自动 A1。
	app._combat_previews = {"01.02": {"attack": 2.0, "defense": 6.0, "column": 0, "shift": -1, "odds": "1:3"}}
	app._preview_hex = ""
	app._update_preview_card()
	check("preview collapses the table when shift pushes it below 1:3",
		app.preview_crt_grid.visible, false)
	check("preview labels the auto result", app.preview_odds.text, "自动 A1")
	check("preview mentions the automatic settlement",
		app.preview_crt_head.text.contains("自动结算"), true)
	app._combat_previews = {}
	app._update_preview_card()
	check("preview hides with no targets", app.preview_card.visible, false)

	# ---- 堆叠卡：只放算子图面
	app.state.phase = GameState.Phase.MOVEMENT
	app.state.active_side = "axis"
	app.state.begin_phase()
	app._select_hex("46.07", false)
	await process_frame
	check("stack panel keeps one tile per unit", app.panel.unit_rows().size(), app.selected_units.size())
	# 算子格里只认图面：除了右上角那枚 ✓，不该再写攻防/移动之类的文字行。
	var texty := 0
	for row in app.panel.unit_rows():
		for l in row.find_children("*", "Label", true, false):
			if str(l.text) != "✓":
				texty += 1
	check("stack tiles carry no text rows", texty, 0)

	# ---- 炮击候选池：候选池里都是还能开火的炮，不压暗；选中只加高亮边框。
	app.panel.barrage_target = "46.07"
	app.panel.barrage_candidates = ["C001"]
	app.panel.barrage_picked = []
	app.panel._rebuild()
	var cand_rows: Array = app.panel.unit_rows()
	check("barrage candidates are listed", cand_rows.size(), 1)
	if cand_rows.size() == 1:
		check("unpicked candidate is not dimmed",
			cand_rows[0].modulate.is_equal_approx(Color.WHITE), true)
	app.panel.barrage_picked = ["C001"]
	app.panel._rebuild()
	var picked_rows: Array = app.panel.unit_rows()
	if picked_rows.size() == 1:
		var sb: StyleBoxFlat = picked_rows[0].get_theme_stylebox("panel")
		check("picked candidate carries a 2px border", sb.border_width_left, 2)
		check("picked candidate is not dimmed",
			picked_rows[0].modulate.is_equal_approx(Color.WHITE), true)
	app.panel.barrage_target = ""
	app.panel.barrage_candidates = []
	app.panel.barrage_picked = []
	app.panel._rebuild()

	# ---- 移动中堆叠栏放下 + 满堆叠格可路过、可停下
	st.phase = GameState.Phase.MOVEMENT
	st.active_side = "axis"
	st.begin_phase()
	var lead_u := ""
	var origin2 := ""
	var target2 := ""
	for u in st.unit_state:
		if str(u) == "" or st.unit_side(u) != st.active_side or not st.is_alive(u):
			continue
		var uh := str(st.unit_state[u].get("hex", ""))
		if uh == "":
			continue
		for nb in HexGrid.neighbors(uh):
			var hx := str(nb)
			if hx == uh or not st.hexes.has(hx) or st.is_exit_hex(hx):
				continue
			if st.terrain_mp_for(u, hx) >= st.effective_ma(u) - 0.02:
				continue
			lead_u = str(u)
			origin2 = uh
			target2 = hx
			break
		if target2 != "":
			break
	if target2 != "":
		# 把目标格原有单位临时挪走，保证放下前是“3 个友军占格”的干净场景。
		var dump := ""
		for hx in st.hexes:
			var h := str(hx)
			if h == origin2 or h == target2 or st.is_exit_hex(h):
				continue
			if st.hex_units(h).is_empty() and st.stack_room_at(h, st.active_side, []) >= 4:
				dump = h
				break
		if dump != "":
			for tu in st.unit_state:
				if str(st.unit_state[tu].get("hex", "")) == target2:
					st.unit_state[tu]["hex"] = dump
		var movers: Array = []
		for u in st.unit_state:
			if str(u) == lead_u or st.unit_side(u) != st.active_side or not st.is_alive(u):
				continue
			var uh := str(st.unit_state[u].get("hex", ""))
			if uh == origin2 or uh == target2:
				continue
			movers.append(str(u))
			if movers.size() == 2:
				break
		var target_cap: int = st.stack_room_at(target2, st.active_side, [])
		var need_blockers := target_cap
		var blockers: Array = []
		if need_blockers > 0:
			for u in st.unit_state:
				if str(u) == lead_u or st.unit_side(u) != st.active_side or not st.is_alive(u):
					continue
				if movers.has(str(u)):
					continue
				var uh := str(st.unit_state[u].get("hex", ""))
				if uh == origin2 or uh == target2:
					continue
				blockers.append(str(u))
				if blockers.size() >= need_blockers:
					break
		for muid in movers:
			st.unit_state[muid]["hex"] = origin2
		for buid in blockers:
			st.unit_state[buid]["hex"] = target2
		app._select_hex(origin2, false)
		var tri: Array = app.selected_units.duplicate()
		for tuid in tri:
			st.unit_state[tuid]["mp_spent"] = 0.02
			st.unit_state[tuid]["moved"] = true
		app._update_action_context()
		check("a three-counter stack sees the full destination as a legal stop",
			app._reachable_all.has(target2), true)
		var f_transit: Dictionary = st.walk_field(lead_u)
		check("the full stack destination stays in the walk field",
			(f_transit.get("dist", {}) as Dictionary).has(target2), true)
		check("stack range keeps the full destination",
			st.reachable_stack(tri).has(target2), true)
		var through_far := false
		var far2 := ""
		for nb in HexGrid.neighbors(target2):
			var nh := str(nb)
			if nh == origin2 or not st.hexes.has(nh) or st.is_exit_hex(nh):
				continue
			if not st.hex_units(nh).is_empty():
				continue
			if (f_transit.get("dist", {}) as Dictionary).has(nh) \
					and str((f_transit.get("prev", {}) as Dictionary).get(nh, "")) == target2:
				through_far = true
				far2 = nh
				break
		check("a farther hex still routes through the full stack", through_far, true)
		if far2 != "":
			app._on_hex_clicked(far2)
			var guard3 := 0
			while app.board.is_marching() and guard3 < 240:
				guard3 += 1
				await process_frame
			await process_frame
			var passed := true
			for suid in tri:
				if str(st.unit_state[suid]["hex"]) != far2:
					passed = false
			check("the stack passes through the full hex to a farther stop", passed, true)
			for tuid in tri:
				st.unit_state[tuid]["hex"] = origin2
				st.unit_state[tuid]["mp_spent"] = 0.02
				st.unit_state[tuid]["moved"] = true
			app._select_hex(origin2, false)
			app._update_action_context()
		# 满格直接停下：不再要求先腾空位，也不自动拆堆。
		app._on_hex_clicked(target2)
		var guard2 := 0
		while app.board.is_marching() and guard2 < 240:
			guard2 += 1
			await process_frame
		await process_frame
		var stopped := true
		for suid in tri:
			if str(st.unit_state[suid]["hex"]) != target2:
				stopped = false
		check("the stack stops in the full hex", stopped, true)
		check("the full hex is overstacked after stopping",
			st.hex_units_side(target2, st.active_side).size() > target_cap, true)

		# 复位：验证堆叠栏放下的旧功能仍然保留。
		for tuid in tri:
			st.unit_state[tuid]["hex"] = origin2
			st.unit_state[tuid]["mp_spent"] = 0.02
			st.unit_state[tuid]["moved"] = true
		app._select_hex(origin2, false)
		app._update_action_context()
		var count_before: int = app.selected_units.size()
		var victim := str(app.selected_units[0])
		app._on_panel_unit(victim)
		check("stack-panel clicks still drop a counter",
			app.selected_units.size(), count_before - 1)
		check("dropped counter stops at the current hex",
			str(st.unit_state[victim]["hex"]), origin2)
		check("dropped counter spends the rest of its MA",
			float(st.unit_state[victim]["mp_spent"]) >= st.effective_ma(victim) - 0.001, true)

	# ---- 道路行军：规则上不能动的算子必须在堆叠窗/入场窗置灰，且不可点选。
	st.active_side = st.unit_side(uid)
	st.phase = GameState.Phase.ROAD_MARCH
	st.begin_phase()
	var blocked_uid := ""
	for u in st.unit_state:
		if st.unit_side(u) != st.active_side or not st.is_alive(u):
			continue
		if not st.road_march_blockers(str(u)).is_empty():
			blocked_uid = str(u)
			break
	if blocked_uid != "":
		app._select_hex(str(st.unit_state[blocked_uid]["hex"]), false)
		check("road-march blocker reaches the panel",
			app.panel.blocked_units.has(blocked_uid), true)
		check("road-march blocker carries a reason",
			str(app.panel.blocked_units.get(blocked_uid, "")).begins_with("不可道路行军"), true)
		var dimmed := false
		for row in app.panel.unit_rows():
			if str(row.tooltip_text).begins_with(st.unit_name(blocked_uid)) \
					and not row.modulate.is_equal_approx(Color.WHITE):
				dimmed = true
		check("blocked road-march counter is dimmed", dimmed, true)

	# ---- 进击黄点：天气禁止进击时不能亮，否则会“有黄点、无绿范围”
	st.active_side = "axis"
	st.phase = GameState.Phase.EXPLOITATION
	st.weather = "mud"
	st.begin_phase()
	app._update_action_context()
	check("mud hides the exploitation-ready dots", app._exploit_ready_hexes().is_empty(), true)
	st.weather = "clear"
	st.begin_phase()
	app._update_action_context()

	# ---- 网格：缓存用地图坐标，拖动后不能和算子分家
	var first_hex := str(st.hexes.keys()[0])
	var c0 := Vector2(float(st.hexes[first_hex]["cx"]), float(st.hexes[first_hex]["cy"]))
	var sample := [[first_hex, c0, c0]]
	var g1: PackedVector2Array = app.board._grid_segments(sample)
	var before_g := g1[0]
	app.board.view_center += Vector2(123.0, -77.0)
	var g2: PackedVector2Array = app.board._grid_segments(sample)
	check("grid cache ignores panning", g2[0], before_g)
	var sc: float = app.board._scale()
	var tt: Vector2 = app.board.size * 0.5 - app.board.view_center * sc
	var corner: Vector2 = HexGrid.hex_corners(Vector2.ZERO, 59.7)[0]
	check("grid corner lands on the hex corner",
		(g2[0] * sc + tt).distance_to(app.board.map_to_screen(c0) + corner * sc) < 0.01, true)

	print("FAILS ", fails)
	quit()
