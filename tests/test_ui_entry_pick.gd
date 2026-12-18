extends SceneTree

## 道路行军/移动阶段 vs 入场选择：
## - 字母入场区在 ROAD_MARCH 开“入场单位窗口”，默认不选，一次只选一枚；
## - 道路行军不能整堆走，点哪一枚就动哪一枚；
## - 移动阶段的字母入场区仍开“入场单位窗口”，默认不选，但可多选后整堆移动；
## - 地图上的普通堆叠窗保持原样。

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

func _place(app, ids: Array, hx: String) -> void:
	for uid in ids:
		app.state.unit_state[uid]["hex"] = hx
		app.state.unit_state[uid]["mp_spent"] = 0.0
		app.state.unit_state[uid]["road_marched"] = false
		app.state.unit_state[uid]["no_move_turn"] = -1
		app.state.unit_state[uid]["dg"] = false
		app.state.unit_state[uid]["oos"] = false
		# 手动搬到字母入场区等同于本回合刚入场；1.12a 只豁免入场当回合。
		app.state.unit_state[uid]["entry_turn"] = app.state.turn

func _road_dest(app, uid: String, origin: String, side: String, forbidden: Array = []) -> String:
	var f: Dictionary = app.state._walk_field(uid)
	var dist: Dictionary = f.get("dist", {})
	for hx in dist:
		var k := str(hx)
		if k == origin or forbidden.has(k):
			continue
		if app.state.hex_units(k).is_empty():
			return k
	return ""

func _run() -> void:
	var packed = load("res://main.tscn")
	var app = packed.instantiate()
	app.work_id = "it-never-snows"
	app.scenario_id = "5.4"
	root.add_child(app)
	await process_frame
	await process_frame
	var entry := "E_Bot.1.13"
	check("5.4 has the allied entry", app.state.is_entry_hex(entry), true)

	app.state.setup_active = false
	app.state.phase = GameState.Phase.ROAD_MARCH
	app.state.active_side = "allied"
	var ids: Array = []
	for uid in app.state.unit_state:
		if app.state.unit_side(str(uid)) != "allied" or not app.state.is_alive(str(uid)):
			continue
		ids.append(str(uid))
		if ids.size() >= 2:
			break
	check("two allied units for the entry stack", ids.size(), 2)
	if ids.size() < 2:
		print("RESULT fails=", fails)
		quit(1)
		return
	_place(app, ids, entry)

	app._select_hex(entry, false)
	check("entry stack opens the entry picker", app.entry_pick_open, true)
	check("entry picker starts with none selected", app.selected_units.size(), 0)
	check("entry picker lists the whole batch", app.stack_all.size() >= 2, true)
	check("entry picker is visible", app.panel.visible, true)
	check("entry picker shows no active unit by default", app.panel.active_units.size(), 0)

	app._on_panel_unit(ids[0])
	check("picking one entry unit selects it", app.selected_units, [ids[0]])
	check("picked entry unit becomes primary", app.selected_unit, ids[0])
	check("picked entry unit is highlighted in the panel", app.panel.active_units, [ids[0]])
	app._on_panel_unit(ids[1])
	check("picking another entry unit replaces the first", app.selected_units, [ids[1]])
	check("new pick becomes primary", app.selected_unit, ids[1])
	check("new pick is highlighted in the panel", app.panel.active_units, [ids[1]])
	app._on_panel_unit(ids[1])
	check("picking the same unit clears the entry selection", app.selected_units.size(), 0)
	check("cleared entry selection has no primary", app.selected_unit, "")
	check("cleared entry selection clears the panel highlight", app.panel.active_units.size(), 0)

	# 道路行军：单枚可以走，另一枚留在入场区。
	app._on_panel_unit(ids[0])
	var dest := _road_dest(app, ids[0], entry, "allied")
	check("allied entry unit has a road-march destination", dest != "", true)
	if dest != "":
		await app._walk_to(dest, true)
		check("selected entry unit road-marches alone",
			str(app.state.unit_state[ids[0]]["hex"]), dest)
		check("other entry unit stays in the entry area",
			str(app.state.unit_state[ids[1]]["hex"]), entry)
		check("entry window closes after the unit leaves", app.entry_pick_open, false)
		check("road-marched unit is flagged", bool(app.state.unit_state[ids[0]]["road_marched"]), true)

	# 回入场区挑第二枚；两枚不能在同一目标叠堆结束道路行军。
	app._select_hex(entry, false)
	check("returning to the entry stack opens the picker again", app.entry_pick_open, true)
	check("returning starts with none selected", app.selected_units.size(), 0)
	app._on_panel_unit(ids[1])
	var dest2 := _road_dest(app, ids[1], entry, "allied", [dest])
	if dest2 != "":
		check("road march refuses to end on a friendly stack",
			app.state.move_unit(ids[1], dest, app.state._walk_field(ids[1]).get("dist", {}),
				app.state._walk_field(ids[1])), false)
		await app._walk_to(dest2, true)
		check("second unit leaves the entry area",
			str(app.state.unit_state[ids[1]]["hex"]), dest2)
		check("first unit remains at its own destination",
			str(app.state.unit_state[ids[0]]["hex"]), dest)
	else:
		# 该剧本这枚单位的道路可达空格里没有第二个落点；同格叠堆仍由 move_unit 守。
		check("road march refuses to end on a friendly stack",
			app.state.move_unit(ids[1], dest, app.state._walk_field(ids[1]).get("dist", {}),
				app.state._walk_field(ids[1])), false)

	# 防守：即使调用方把 selected_units 设成多选，道路行军也不整堆放行。
	_place(app, ids, entry)
	app._select_hex(entry, false)
	app.selected_units = [ids[0], ids[1]]
	app.selected_unit = ids[1]
	var multi_dest := _road_dest(app, ids[1], entry, "allied")
	if multi_dest != "":
		await app._walk_to(multi_dest, true)
		check("road march rejects a multi-unit selection",
			str(app.state.unit_state[ids[0]]["hex"]), entry)
		check("the second unit also stays put",
			str(app.state.unit_state[ids[1]]["hex"]), entry)
		check("multi-unit failure is not road-marched",
			bool(app.state.unit_state[ids[0]]["road_marched"]), false)

	# 移动阶段：字母入场区仍不是普通堆叠，默认不选，但可以自己多选。
	app.state.active_side = "allied"
	app.state.phase = GameState.Phase.MOVEMENT
	_place(app, ids, entry)
	# 前面多选道路行军被拒时会弹提示卡；提示卡在盘上时堆叠窗会让位，
	# 测面板高亮前先收掉，模拟玩家正常点选。
	if app.result_card != null:
		app.result_card.visible = false
	app._refresh()
	app._select_hex(entry, false)
	check("movement entry opens the entry window", app.entry_pick_open, true)
	check("movement entry is not single-pick", app.entry_single_pick, false)
	check("movement entry starts with none selected", app.selected_units.size(), 0)
	check("movement entry with none selected paints no range", app.board.range_hexes.size(), 0)
	check("movement entry panel is entry mode", app.panel.entry_mode, true)
	check("movement entry panel shows no active unit by default", app.panel.active_units.size(), 0)
	app._on_panel_unit(ids[0])
	check("movement entry first pick selects one", app.selected_units, [ids[0]])
	check("movement entry first pick is highlighted in the panel", app.panel.active_units, [ids[0]])
	app._on_panel_unit(ids[1])
	check("movement entry second pick adds, not replaces",
		app.selected_units, [ids[0], ids[1]])
	check("movement entry both picks are highlighted in the panel",
		app.panel.active_units, [ids[0], ids[1]])
	check("movement entry last pick is primary", app.selected_unit, ids[1])
	app._on_panel_unit(ids[0])
	check("movement entry clicking again removes that unit",
		app.selected_units, [ids[1]])
	check("movement entry panel highlight follows the remaining pick",
		app.panel.active_units, [ids[1]])
	# 只选中的那一枚移动，没选的那枚留在入场区。
	var mdest1 := ""
	for hx2 in app.board.range_hexes:
		if str(hx2) != entry and app.state.hex_units(str(hx2)).is_empty():
			mdest1 = str(hx2)
			break
	check("movement entry single pick paints a range", mdest1 != "", true)
	if mdest1 != "":
		await app._walk_to(mdest1, true)
		check("movement entry moves only the picked unit",
			str(app.state.unit_state[ids[1]]["hex"]), mdest1)
		check("movement entry unpicked unit stays in the entry area",
			str(app.state.unit_state[ids[0]]["hex"]), entry)
	# 两枚都勾上：整批一起移动。
	_place(app, ids, entry)
	app._select_hex(entry, false)
	app._on_panel_unit(ids[0])
	app._on_panel_unit(ids[1])
	check("movement entry can select both units", app.selected_units.size(), 2)
	var mdest2 := ""
	for hx2 in app.board.range_hexes:
		if str(hx2) != entry and app.state.hex_units(str(hx2)).is_empty():
			mdest2 = str(hx2)
			break
	check("movement entry multi pick paints a range", mdest2 != "", true)
	if mdest2 != "":
		await app._walk_to(mdest2, true)
		check("movement entry moves both picked units together",
			[str(app.state.unit_state[ids[0]]["hex"]), str(app.state.unit_state[ids[1]]["hex"])],
			[mdest2, mdest2])

	# C 是德军字母入口，同样开入场单位窗口；一次只选一枚。
	var gids: Array = []
	for uid in app.state.unit_state:
		if app.state.unit_side(str(uid)) != "german" or not app.state.is_alive(str(uid)):
			continue
		gids.append(str(uid))
		if gids.size() >= 2:
			break
	check("C is a German entry area", app.state.is_entry_hex("C.10.35"), true)
	if gids.size() >= 2:
		_place(app, gids, "C.10.35")
		app.state.active_side = "german"
		app.state.phase = GameState.Phase.ROAD_MARCH
		app._select_hex("C.10.35", false)
		check("German entry also opens the entry window", app.entry_pick_open, true)
		check("German entry starts with none selected", app.selected_units.size(), 0)
		check("German entry panel is entry mode", app.panel.entry_mode, true)
		check("German entry lists the whole batch", app.stack_all.size() >= 2, true)
		app._on_panel_unit(gids[0])
		check("German first pick selects one", app.selected_units, [gids[0]])
		app._on_panel_unit(gids[1])
		check("German second pick replaces, not adds", app.selected_units, [gids[1]])
		check("German last pick is primary", app.selected_unit, gids[1])
		var gdest := _road_dest(app, gids[1], "C.10.35", "german")
		check("German entry unit has a road-march destination", gdest != "", true)
		if gdest != "":
			await app._walk_to(gdest, true)
			check("German pick moves only itself",
				str(app.state.unit_state[gids[1]]["hex"]), gdest)
			check("German other unit stays in the entry area",
				str(app.state.unit_state[gids[0]]["hex"]), "C.10.35")
			check("German moved unit is road-marched",
				bool(app.state.unit_state[gids[1]]["road_marched"]), true)
			# 已占终点不再铺进绿色道路行军范围。
			app._select_hex("C.10.35", false)
			app._on_panel_unit(gids[0])
			check("occupied road march target is not offered",
				app.board.range_hexes.has(gdest), false)
			var gdest2 := _road_dest(app, gids[0], "C.10.35", "german", [gdest])
			check("German second unit has a different destination", gdest2 != "", true)
			if gdest2 != "":
				await app._walk_to(gdest2, true)
				check("German second unit leaves the entry area",
					str(app.state.unit_state[gids[0]]["hex"]), gdest2)

	# 地图上的普通堆叠仍全选；移动阶段才多选整堆走。
	app.state.active_side = "german"
	app.state.phase = GameState.Phase.ROAD_MARCH
	var map_stack := ""
	for uid in app.state.unit_state:
		if app.state.unit_side(str(uid)) != "german" or not app.state.is_alive(str(uid)):
			continue
		var hx := str(app.state.unit_state[uid]["hex"])
		if not app.state.is_entry_hex(hx) and app.state.hex_units_side(hx, "german").size() >= 2:
			map_stack = hx
			break
	check("a normal German map stack exists", map_stack != "", true)
	if map_stack != "":
		if app.result_card != null:
			app.result_card.visible = false
		app._refresh()
		app._select_hex(map_stack, false)
		check("normal map stack does not open the entry window", app.entry_pick_open, false)
		check("normal map stack still selects the whole stack",
			app.selected_units.size(), app.state.hex_units_side(map_stack, "german").size())
		check("normal map stack panel is not entry mode", app.panel.entry_mode, false)
		check("multi-select road march paints no range", app.board.range_hexes.size(), 0)
		app.state.phase = GameState.Phase.MOVEMENT
		app._refresh()
		app._select_hex(map_stack, false)
		check("movement phase keeps the normal stack window", app.entry_pick_open, false)
		var ids_at: Array = app.state.hex_units_side(map_stack, "german")
		check("movement phase selects the whole stack",
			app.selected_units.size(), ids_at.size())
		var mdest := ""
		for hx2 in app.state.reachable_stack(ids_at):
			if str(hx2) == map_stack:
				continue
			if app.state.hex_units(str(hx2)).is_empty():
				mdest = str(hx2)
				break
		if mdest != "":
			check("movement phase multi-select moves as a stack",
				app.state.move_stack(ids_at, mdest), true)

	app.state.phase = GameState.Phase.COMBAT
	app._refresh()
	check("entry window closes when road march ends", app.entry_pick_open, false)

	print("RESULT fails=", fails)
	quit(0 if fails == 0 else 1)
