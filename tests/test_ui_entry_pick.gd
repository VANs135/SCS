extends SceneTree

## 字母入场区道路行军：点入场区堆叠时开“入场单位窗口”，默认不选；
## 玩家可以单选或多选，入场是挑单位，不是普通堆叠的全选后逐个去掉。
## 地图上的普通堆叠窗保持原样。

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
	for uid in ids:
		app.state.unit_state[uid]["hex"] = entry
		app.state.unit_state[uid]["mp_spent"] = 0.0
		app.state.unit_state[uid]["road_marched"] = false
		app.state.unit_state[uid]["no_move_turn"] = -1
		app.state.unit_state[uid]["dg"] = false
		app.state.unit_state[uid]["oos"] = false

	app._select_hex(entry, false)
	check("entry stack opens the entry picker", app.entry_pick_open, true)
	check("entry picker starts with none selected", app.selected_units.size(), 0)
	check("entry picker lists the whole batch", app.stack_all.size() >= 2, true)
	check("entry picker is visible", app.panel.visible, true)
	for uid in ids:
		check("entry stack does not block road march: %s" % uid,
			app.state.road_march_blockers(uid).is_empty(), true)
		check("entry unit has a road-march field: %s" % uid,
			app.state._walk_field(uid).size() > 0, true)

	app._on_panel_unit(ids[0])
	check("picking one entry unit selects it", app.selected_units, [ids[0]])
	check("picked entry unit becomes primary", app.selected_unit, ids[0])
	app._on_panel_unit(ids[1])
	check("picking a second entry unit adds it", app.selected_units, [ids[0], ids[1]])
	check("last picked entry unit is primary", app.selected_unit, ids[1])
	app._on_panel_unit(ids[0])
	check("clicking a picked unit removes only it", app.selected_units, [ids[1]])
	app._on_panel_unit(ids[1])
	check("clicking the last picked unit clears the window", app.selected_units.size(), 0)

	# C 是德军字母入口，同样开入场单位窗口；不再按普通堆叠全选。
	var gids: Array = []
	for uid in app.state.unit_state:
		if app.state.unit_side(str(uid)) != "german" or not app.state.is_alive(str(uid)):
			continue
		gids.append(str(uid))
		if gids.size() >= 2:
			break
	check("C is a German entry area", app.state.is_entry_hex("C.10.35"), true)
	if gids.size() >= 2:
		for uid in gids:
			app.state.unit_state[uid]["hex"] = "C.10.35"
			app.state.unit_state[uid]["mp_spent"] = 0.0
			app.state.unit_state[uid]["road_marched"] = false
			app.state.unit_state[uid]["no_move_turn"] = -1
			app.state.unit_state[uid]["dg"] = false
			app.state.unit_state[uid]["oos"] = false
		app.state.active_side = "german"
		app._select_hex("C.10.35", false)
		check("German entry also opens the entry window", app.entry_pick_open, true)
		check("German entry starts with none selected", app.selected_units.size(), 0)
		check("German entry panel is entry mode", app.panel.entry_mode, true)
		check("German entry lists the whole batch", app.stack_all.size() >= 2, true)
		app._on_panel_unit(gids[0])
		app._on_panel_unit(gids[1])
		check("German entry supports multi-select", app.selected_units.size(), 2)
		check("German entry keeps the last pick primary", app.selected_unit, gids[1])
		var fields: Dictionary = {}
		var gdest := ""
		for uid in gids:
			var f: Dictionary = app.state._walk_field(str(uid))
			fields[str(uid)] = f.get("dist", {})
			if gdest == "":
				for hx in (f.get("dist", {}) as Dictionary):
					if str(hx) != "C.10.35" \
							and app.state.hex_units_side(str(hx), "german").is_empty():
						gdest = str(hx)
						break
		check("German entry units have a road-march field", gdest != "", true)
		var dists := {
			gids[0]: fields[gids[0]],
			gids[1]: fields[gids[1]],
		}
		check("German entry stack cannot road march as a stack",
			app.state.move_stack(gids, gdest, dists), false)
		if gdest != "":
			await app._walk_to(gdest, true)
			check("entry queue moves only the primary unit",
				str(app.state.unit_state[gids[1]]["hex"]), gdest)
			check("entry queue leaves the other unit in the entry area",
				str(app.state.unit_state[gids[0]]["hex"]), "C.10.35")
			check("entry queue keeps the remaining unit selected",
				app.selected_units, [gids[0]])
			check("entry queue keeps the entry window open", app.entry_pick_open, true)
			check("occupied road march target is not offered",
				app.board.range_hexes.has(gdest), false)
			check("entry queue flags the moved unit as road-marched",
				bool(app.state.unit_state[gids[1]]["road_marched"]), true)
			# 1.12a 末句：不能以堆叠结束道路行军。同一目标再送第二枚应被拒绝。
			await app._walk_to(gdest, true)
			check("road march refuses to end on a friendly stack",
				str(app.state.unit_state[gids[0]]["hex"]), "C.10.35")
			check("refused second unit does not overstack the target",
				app.state.hex_units_side(gdest, "german").size(), 1)
			check("refused second unit stays selected", app.selected_units, [gids[0]])

	# 地图上的普通堆叠仍全选，不因入场窗改动而变化。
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

	app.state.phase = GameState.Phase.COMBAT
	app._refresh()
	check("entry window closes when road march ends", app.entry_pick_open, false)

	print("RESULT fails=", fails)
	quit(0 if fails == 0 else 1)
