extends SceneTree

## 入场区道路行军：点入场区堆叠时开“入场单位窗口”，默认不选；
## 一次只选一枚，不把整批当普通堆叠一起走。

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
	check("picking one entry unit selects only it", app.selected_units, [ids[0]])
	check("picked entry unit becomes primary", app.selected_unit, ids[0])
	app._on_panel_unit(ids[1])
	check("picking another entry unit replaces the pick", app.selected_units, [ids[1]])
	app._on_panel_unit(ids[1])
	check("clicking the picked unit clears it again", app.selected_units.size(), 0)

	# 只有 A 入口是入场单位窗口；德军 B–L 入口仍按普通堆叠选中。
	var gids: Array = []
	for uid in app.state.unit_state:
		if app.state.unit_side(str(uid)) != "german" or not app.state.is_alive(str(uid)):
			continue
		gids.append(str(uid))
		if gids.size() >= 2:
			break
	check("C is a German entry area", app.state.entry_area_has_hex("C", "C.10.35"), true)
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
		check("non-A entry stays a normal stack window", app.entry_pick_open, false)
		check("non-A entry selects the whole stack",
			app.selected_units.has(gids[0]) and app.selected_units.has(gids[1]), true)
		check("non-A entry panel is not entry mode", app.panel.entry_mode, false)
		# 德军入口仍能道路行军入场，但 1.12a 要求逐枚离开：先确认整堆走被拦，
		# 再在普通堆叠窗里只留一枚，验证它能正常起步。
		var fields: Dictionary = {}
		var gdest := ""
		for uid in gids:
			var f: Dictionary = app.state._walk_field(str(uid))
			fields[str(uid)] = f.get("dist", {})
			if gdest == "":
				for hx in (f.get("dist", {}) as Dictionary):
					if str(hx) != "C.10.35":
						gdest = str(hx)
						break
		check("German entry units have a road-march field", gdest != "", true)
		var dists := {
			gids[0]: fields[gids[0]],
			gids[1]: fields[gids[1]],
		}
		check("German entry stack cannot road march as a stack",
			app.state.move_stack(gids, gdest, dists), false)
		app._on_panel_unit(gids[1])
		check("dropping one leaves a single entry unit", app.selected_units.size(), 1)
		if gdest != "":
			check("German entry unit can road march",
				app.state.move_unit(gids[0], gdest, fields[gids[0]], app.state._walk_field(gids[0])), true)
			check("German entry unit is marked road-marched",
				bool(app.state.unit_state[gids[0]]["road_marched"]), true)
	app.state.phase = GameState.Phase.COMBAT
	app._refresh()
	check("entry window closes when road march ends", app.entry_pick_open, false)

	print("RESULT fails=", fails)
	quit(0 if fails == 0 else 1)
