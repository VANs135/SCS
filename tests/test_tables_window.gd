extends SceneTree

## 表格窗 + 战斗前修正清单：四作各按自己的 TEC 出表，CRT 同构；指派阶段出战雾卡。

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
	await _test_window_per_work()
	await _test_foreign_profile()
	await _test_app_entry()
	await _test_switch_stays_put()
	if fails == 0:
		print("ALL TABLES WINDOW TESTS PASS")
	else:
		print("FAILURES ", fails)
	quit()


func _test_window_per_work() -> void:
	var TablesWindow = load("res://scripts/ui/tables_window.gd")
	var WorkRegistry = load("res://scripts/core/work_registry.gd")
	var cases := {
		"afb": {"work": "autumn-for-barbarossa", "rows": 13, "tabs": 3,
			"header": ["地形类型", "苏军 MP", "德军 MP", "战斗", "炮击", "突袭"],
			"barrage_tab": "空袭表"},
		"fj": {"work": "fallschirmjaeger", "rows": 23, "tabs": 3,
			"header": ["地形类型", "移动", "战斗", "炮击", "备注"],
			"barrage_tab": "炮击表"},
		"ins": {"work": "it-never-snows", "rows": 13, "tabs": 3,
			"header": ["地形类型", "移动 MP", "对战斗的影响", "对弹幕的影响", "可突袭", "空降等级"],
			"barrage_tab": "炮击表"},
		"rostov": {"work": "rostov-41", "rows": 13, "tabs": 3,
			"header": ["地形类型", "移动", "泥泞移动", "战斗", "炮击", "突袭"],
			"barrage_tab": "炮击表"},
	}
	for work in cases:
		var want: Dictionary = cases[work]
		var w = TablesWindow.new()
		root.add_child(w)
		await process_frame
		var profile = WorkRegistry.create(str(want["work"]))
		profile.load_work(profile.data_dir)
		w.open("res://data/works/%s/" % work, work, profile)
		await process_frame
		# 每页只读这作自己的资源：来源路径、档案 workId、首行首格都对得上本作数据。
		var dir := "res://data/works/%s/" % work
		var own := _read_json(dir + "work.json")
		check(work + " profile belongs to this work", str(profile.work_id),
			str(own.get("workId", "")))
		check(work + " TEC page reads this work's tec.json", w.page_source(0), dir + "tec.json")
		check(work + " CRT page reads this work's crt.json", w.page_source(1), dir + "crt.json")
		var own_tec := _read_json(dir + "tec.json")
		var tec_rows: Array = w.page_table(0).get("rows", [])
		var first_terrain := _first_terrain_key(own_tec)
		check(work + " TEC first row is this work's first terrain",
			str((tec_rows[0] as Array)[0]) if not tec_rows.is_empty() else "",
			_terrain_zh(first_terrain))
		var own_crt := _read_json(dir + "crt.json")
		var crt_head: Array = w.page_table(1).get("header", [])
		check(work + " CRT column count matches this work's table",
			crt_head.size(), (own_crt.get("columns", []) as Array).size())
		check(work + " window opens", w.visible, true)
		check(work + " page count", w.page_count(), int(want["tabs"]))
		check(work + " first tab is the terrain chart", str(w.page_titles()[0]), "地形效果")
		var tec: Dictionary = w.page_table(0)
		check(work + " TEC header follows its own columns", tec.get("header", []), want["header"])
		# 窗要小到能一边看表一边点盘面：列宽按内容实测，四作都不许超过屏宽一半。
		var card_w: float = w._card.size.x
		check(work + " tables window stays narrow",
			card_w <= minf(420.0, w.get_viewport_rect().size.x * 0.5), true)
		check(work + " TEC prints every terrain row", (tec.get("rows", []) as Array).size(),
			int(want["rows"]))
		var notes: Array = tec.get("notes", [])
		check(work + " TEC page carries notes", notes.size() > 0, true)
		# 第二页是战斗表：四作同构（骰点 + 战力比列），结果串原样印。
		w.show_page(1)
		await process_frame
		check(work + " second tab is the CRT", str(w.page_titles()[1]), "战斗表")
		var crt: Dictionary = w.page_table(1)
		var head: Array = crt.get("header", [])
		check(work + " CRT starts with the die column", str(head[0]) if head.size() > 0 else "", "骰点")
		var crt_rows: Array = crt.get("rows", [])
		check(work + " CRT prints the printed rows", crt_rows.size() > 0, true)
		if not crt_rows.is_empty():
			var first_row: Array = crt_rows[0]
			check(work + " CRT first die is 2", str(first_row[0]), "2")
			check(work + " CRT cells stay verbatim",
				str(first_row[1]).length() > 0, true)
		if work == "afb":
			check("afb third tab is the air strike chart", str(w.page_titles()[2]), "空袭表")
		else:
			check(work + " third tab is the barrage chart", str(w.page_titles()[2]), "炮击表")
		# 炮击 / 空袭页：列 = 值 1–6，行 = 骰点 1–6，格内 DG / DG·步 / —。
		var bch: Dictionary = w.page_table(2)
		var bhead: Array = bch.get("header", [])
		check(work + " barrage header lists the ratings",
			bhead.size(), 7)
		check(work + " barrage header starts with the die column",
			str(bhead[0]) if bhead.size() > 0 else "", "骰点（含修正）")
		var brows: Array = bch.get("rows", [])
		check(work + " barrage prints rolls 1-6", brows.size(), 6)
		check(work + " barrage notes name the rule",
			(bch.get("notes", []) as Array).size() >= 2, true)
		# 该作专规的实际判定：同一条骰点，值越高越容易 DG。
		var top_row: Array = brows[0] if brows.size() > 0 else []
		var last_row: Array = brows[brows.size() - 1] if not brows.is_empty() else []
		check(work + " barrage low roll hits the top rating", str(top_row[6]) != "—", true)
		check(work + " barrage high roll misses the bottom rating", str(last_row[1]), "—")
		if work == "rostov":
			# 1.6：低 2 点额外掉一步。
			check("rostov barrage marks the step loss cell", str(top_row[3]), "DG·步")
		if work == "ins":
			# 1.10a：裸 1 必 DG，即使评值 1。
			check("ins barrage raw one always DG", str(top_row[1]), "DG")
		if work == "fj":
			# 1.7a：DG 只看阈值，损失是另一次掷骰，矩阵里不出现「步」。
			check("fj barrage matrix has no step loss", str(top_row[6]), "DG")
			check("fj barrage matrix never prints a step", str(brows[2][2]), "—")
		w.close()
		await process_frame
		check(work + " window closes", w.visible, false)
		w.queue_free()
		await process_frame


func _test_foreign_profile() -> void:
	# 防串作：拿别作的档案开这作的表，炮击页宁可不画，也不借别作专规。
	var TablesWindow = load("res://scripts/ui/tables_window.gd")
	var WorkRegistry = load("res://scripts/core/work_registry.gd")
	var w = TablesWindow.new()
	root.add_child(w)
	await process_frame
	var rostov = WorkRegistry.create("rostov-41")
	rostov.load_work(rostov.data_dir)
	w.open("res://data/works/afb/", "afb", rostov)
	await process_frame
	check("foreign profile is refused", w.page_count(), 2)
	check("TEC page still reads afb", w.page_source(0), "res://data/works/afb/tec.json")
	check("CRT page still reads afb", w.page_source(1), "res://data/works/afb/crt.json")
	w.queue_free()
	await process_frame


func _test_app_entry() -> void:
	var app = load("res://main.tscn").instantiate()
	app.game_mode = "SOLO"
	root.add_child(app)
	for i in 8:
		await process_frame
	var st = app.state
	check("game state loaded", st != null and not st.hexes.is_empty(), true)
	# 底栏「表格」键进表格窗（右上菜单里已经没有这一项）：非模态（根控件不吃输入），窗只由玩家关。
	check("tables button is in the bottom bar",
		app.tables_button != null and app.tables_button.get_parent() == app.tool_bar.get_child(0), true)
	app.tables_button.pressed.emit()
	for i in 4:
		await process_frame
	var win = app.tables_window
	check("tables button opens the tables window", win != null and win.visible, true)
	check("tables window is non-modal", win.mouse_filter, Control.MOUSE_FILTER_IGNORE)
	check("tables window starts on the terrain chart", str(win.page_titles()[0]), "地形效果")
	check("tables window sits in the top-right", win.card_position().x > 400.0, true)
	app._unhandled_input(_esc_event())
	await process_frame
	check("esc closes the tables window", win.visible, false)

	# 战斗前修正清单：指派阶段出战雾卡，整列 CRT 画齐。
	var target := ""
	var attackers: Array = []
	for uid in st.unit_state:
		if st.unit_side(uid) != st.active_side or not st.is_alive(uid):
			continue
		for hx in st.combat_targets_for(uid):
			var ids: Array = st.attackers_for(str(hx), st.active_side)
			if not ids.is_empty():
				target = str(hx)
				attackers = ids
				break
		if target != "":
			break
	if target == "":
		check("there is a combat to inspect", false, true)
		return
	st.phase = GameState.Phase.COMBAT
	app.selected_stacks = [str(st.unit_state[attackers[0]]["hex"])]
	app._open_assign(target, attackers)
	await process_frame
	check("assign shows the fog card", app.preview_card.visible, true)
	check("fog card keeps the odds hidden", app.preview_odds.text, "战雾")
	check("fog card hides the result grid", app.preview_crt_grid.visible, false)
	var body := str(app.preview_body.text)
	check("fog card lists the attacker strength", body.contains("攻方战力"), true)
	check("fog card names the defender top", body.contains("守方顶层"), true)
	var shift: int = int(st.defender_shift(target))
	if shift != 0:
		check("fog card explains the hex terrain shift", body.contains("格内地形"), true)
		check("fog card spells the shift", body.contains("左移") or body.contains("右移"), true)
	# 修正后战力：印刷值之和与 preview 的最终值不同时才写「修正后」。
	var printed := 0
	for uid in app._assign_ids:
		printed += int(st.printed_attack(str(uid)))
	var pv: Dictionary = st.preview_combat(target, app._assign_ids)
	if absf(float(printed) - float(pv.get("attack", 0.0))) > 0.05:
		check("fog card shows the adjusted strength", body.contains("修正后"), true)
	# 整列 CRT：full_column 出齐印刷行，默认仍只出本次能掷到的骰段。
	var col := int(pv.get("column", -1))
	if col >= 0:
		var full: Array = st.combat_outcome_spans(col, 0, true)
		var reachable: Array = st.combat_outcome_spans(col, 0)
		check("full column starts at the first printed die", int(full[0]["from"]), 2)
		var rows_n: int = (st.crt.get("rows", []) as Array).size()
		check("full column ends at the last printed die", int(full[full.size() - 1]["to"]),
			rows_n + 1)
		check("full column is at least as long as the reachable one",
			full.size() >= reachable.size(), true)
	# 确认指派后卡片回到完整预判：列出修正后列。
	app._choice_primary()
	await process_frame
	if app._cstage == "attack":
		check("locked preview shows the full odds", app.preview_odds.text != "战雾", true)
		var locked := str(app.preview_body.text)
		check("locked preview lists the modifiers", locked.contains("攻方战力"), true)
		check("locked preview keeps the grid", app.preview_crt_grid.visible, true)
	app.queue_free()
	await process_frame


## 开窗不许在左上角闪一下再跳右上角；换页不许挪页签（挪了就会点到别处、表现为「页签点不动」）。
func _test_switch_stays_put() -> void:
	for wid in ["rostov-41", "autumn-for-barbarossa", "fallschirmjaeger", "it-never-snows"]:
		var app = load("res://main.tscn").instantiate()
		app.game_mode = "SOLO"
		app.work_id = wid
		root.add_child(app)
		for i in 10:
			await process_frame
		app.tables_button.pressed.emit()
		var win = app.tables_window
		check(wid + " no flash before first fit", win._card.modulate.a < 0.01, true)
		await process_frame
		check(wid + " still hidden while pending", win._card.modulate.a < 0.01, true)
		for i in 3:
			await process_frame
		check(wid + " shown once settled", win._card.modulate.a > 0.99, true)
		check(wid + " opens in the top-right", win.card_position().x > 400.0, true)
		check(wid + " opens at the top edge", win.card_position().y, 52.0)
		var rects: Array = []
		var targets: Array = []
		for b in win._tab_buttons:
			rects.append((b as Button).get_global_rect())
			targets.append((b as Button).get_global_rect().get_center())
		var left_x: float = win.card_position().x
		var moved := false
		var missed: Array = []
		for t in [1, 2, 0, 2, 1, 0]:
			await _click(targets[t])
			await process_frame
			await process_frame
			if win.current_page() != t:
				missed.append("%d->%d" % [t, win.current_page()])
			if win.card_position().x != left_x:
				moved = true
			for i in win._tab_buttons.size():
				if (win._tab_buttons[i] as Button).get_global_rect() != rects[i]:
					moved = true
		check(wid + " tabs do not shift on page switch", moved, false)
		check(wid + " every tab click lands on its page", missed.is_empty(), true)
		app.queue_free()
		for i in 2:
			await process_frame


func _click(pos: Vector2) -> void:
	var mv := InputEventMouseMotion.new()
	mv.position = pos
	mv.global_position = pos
	root.push_input(mv, true)
	await process_frame
	var down := InputEventMouseButton.new()
	down.button_index = MOUSE_BUTTON_LEFT
	down.pressed = true
	down.position = pos
	down.global_position = pos
	root.push_input(down, true)
	await process_frame
	var up := InputEventMouseButton.new()
	up.button_index = MOUSE_BUTTON_LEFT
	up.pressed = false
	up.position = pos
	up.global_position = pos
	root.push_input(up, true)
	await process_frame


func _read_json(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var parsed = JSON.parse_string(f.get_as_text())
	f.close()
	return parsed if parsed is Dictionary else {}


## 该作 TEC 的第一条地形原文：rows[] 型取 rows[0].terrain，terrains{} 型取第一个键的 terrain。
func _first_terrain_key(tec: Dictionary) -> String:
	var rows: Array = tec.get("rows", [])
	if not rows.is_empty():
		return str((rows[0] as Dictionary).get("terrain", ""))
	for key in tec.get("terrains", {}):
		return str((tec["terrains"][key] as Dictionary).get("terrain", key))
	return ""


func _terrain_zh(raw: String) -> String:
	var TerrainNames = load("res://scripts/core/terrain_names.gd")
	return TerrainNames.zh(raw)


func _esc_event() -> InputEventAction:
	var ev := InputEventAction.new()
	ev.action = "ui_cancel"
	ev.pressed = true
	return ev
