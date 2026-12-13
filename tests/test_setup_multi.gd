extends SceneTree

## 初设堆叠窗多选：同一堆叠里勾多枚，点一个共同绿格整批改放；再点一枚可
## 取消。窗口标题右侧写本作品的堆叠上限。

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
	app.work_id = "it-never-snows"
	app.scenario_id = "5.4"
	app.game_mode = "SOLO"
	app.player_side = "allied"
	root.add_child(app)
	for i in 8:
		await process_frame
	var st = app.state

	var group: Dictionary = st.setup_selected_group()
	var ids: Array = group.get("unit_ids", [])
	var anchor := str(group.get("anchor", ""))
	check("first setup group has at least two counters", ids.size() >= 2, true)
	app._on_hex_double_clicked(anchor)
	await process_frame
	check("setup stack opens", app.panel.visible, true)
	check("stack title shows the work limit", app.panel.stack_limit_text, "上限 4")
	var title_bar = app.panel.find_child("标题栏", true, false)
	var limit_on_title := false
	if title_bar != null:
		for node in title_bar.find_children("*", "Label", true, false):
			if str(node.text) == "上限 4":
				limit_on_title = true
	check("the limit sits on the title bar itself", limit_on_title, true)
	check("no counter is picked on open", st.setup_selected_units.size(), 0)

	var a := str(ids[0])
	var b := str(ids[1])
	app._on_panel_unit(a)
	await process_frame
	app._on_panel_unit(b)
	await process_frame
	check("two counters are picked", st.setup_selected_units.size(), 2)
	check("panel marks both", app.panel.active_units.size(), 2)
	check("board selects both", app.board.selected_units.size(), 2)
	check("the primary counter is one of the two", st.setup_selected_unit in [a, b], true)
	var common: Array = st.setup_selected_candidates()
	check("lime overlay is the shared candidate set", app.board.setup_hexes.size(), common.size())
	check("the two counters share a legal hex beyond the anchor",
		common.filter(func(hx): return str(hx) != anchor).size() > 0, true)

	# A hex legal for one but not the other must refuse the whole batch.
	var one_only := ""
	for hx in st.setup_candidates(st.setup_group_index_for_unit(a), a):
		if not common.has(hx):
			one_only = str(hx)
			break
	if one_only != "":
		app._on_hex_clicked(one_only)
		await process_frame
		check("a non-shared hex leaves the batch in place",
			str(st.unit_state[a].get("hex", "")), anchor)
		check("the second counter also stays", str(st.unit_state[b].get("hex", "")), anchor)
	else:
		print("SKIP  no hex legal for only one counter")

	var target := ""
	for hx in common:
		if str(hx) != anchor:
			target = str(hx)
			break
	check("a shared destination exists", target != "", true)
	app._on_hex_clicked(target)
	await process_frame
	check("first counter reaches the shared hex", str(st.unit_state[a].get("hex", "")), target)
	check("second counter reaches the same hex", str(st.unit_state[b].get("hex", "")), target)
	check("both counters count as moved", st.setup_moved_units("german") >= 2, true)
	check("the batch stays selected after placing", st.setup_selected_units.size(), 2)
	check("the stack panel closes after placing", app.panel.visible, false)

	# Toggling one selected row off leaves the other selected.
	app._on_hex_double_clicked(target)
	await process_frame
	if app.panel.visible:
		app._on_panel_unit(a)
		app._on_panel_unit(b)
		await process_frame
		check("two counters picked again", st.setup_selected_units.size(), 2)
		app._on_panel_unit(b)
		await process_frame
		check("clicking a picked row removes it", st.setup_selected_units.size(), 1)
		check("the other counter remains", st.setup_selected_units.has(a), true)

	# The limit is the work's own, not a shared constant. Other works have their
	# own profile values; the panel asks GameState, never a hardcoded 4.
	check("INS stack limit", st.stacking_limit(), 4)
	check("the title text comes from the work", app.panel.stack_limit_text, "上限 4")

	print("SETUP MULTI FAILS=", fails)
	if fails > 0:
		quit(1)
	quit()
