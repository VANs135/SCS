extends SceneTree

## INS Set Up Notes UI: setup panel, radius highlights, click-to-place, side
## handover and the PVE auto-setup for the AI side. Logic-level placement and
## final unit counts stay in test_ins_map.gd.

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

	check("INS opens the setup panel", app.setup_panel.visible, true)
	check("stack panel starts hidden during setup", app.panel.visible, false)
	check("setup panel lists the German cards", app.setup_panel.list.get_child_count(), 38)
	check("phase chip names setup and progress",
		app.phase_chip_label.text.begins_with("初设 · 德军"), true)
	check("no counter is selected before opening a stack", str(st.setup_selected_unit), "")
	check("no lime overlay before a counter is selected", app.board.setup_hexes.size(), 0)
	check("setup hint asks for a stack double-click",
		app.setup_panel.hint_label.text.contains("双击"), true)
	check("all 385 units are on the map at anchor hexes", st.unit_state.size(), 385)
	check("every German group is initially at its anchor",
		st.setup_remaining_groups("german"), 0)
	check("no German counter has moved yet", st.setup_moved_units("german"), 0)
	check("end button can confirm the printed anchor setup",
		app.end_button.disabled, false)
	check("end button names the German confirmation",
		app.end_button.text.contains("确认德军初设"), true)

	# Double-click the first anchor stack. It opens beside the setup panel and
	# lists counters; no counter is selected until a stack row is clicked.
	var group: Dictionary = st.setup_selected_group()
	var ids: Array = group.get("unit_ids", [])
	var anchor := str(group.get("anchor", ""))
	app._on_hex_double_clicked(anchor)
	await process_frame
	check("double-click opens the setup stack", app.panel.visible, true)
	check("setup stack lists its counters", app.panel.unit_rows().size() >= ids.size(), true)
	check("stack panel sits beside the setup panel",
		app.panel.position.x > app.setup_panel.position.x, true)
	check("opening the stack does not pick a counter", str(st.setup_selected_unit), "")

	var unit_id := str(ids[0])
	app._on_panel_unit(unit_id)
	await process_frame
	check("clicking a stack row selects its counter", str(st.setup_selected_unit), unit_id)
	check("selected counter is marked in the stack panel",
		app.panel.selected_unit, unit_id)
	check("selecting a counter shows its lime radius",
		app.board.setup_hexes.size(),
		st.setup_candidates(-1, unit_id).size())
	check("setup hint names the selected counter",
		app.setup_panel.hint_label.text.contains("已选"), true)

	# A lime-hex click moves only the selected counter, then keeps it selected so
	# it can be repositioned again immediately.
	var current: String = st.setup_selected_unit_hex()
	var target := ""
	for hx in st.setup_candidates(-1, unit_id):
		if str(hx) != current:
			target = str(hx)
			break
	check("selected counter has another legal hex", target != "", true)
	app._on_hex_clicked(target)
	await process_frame
	var at_target := 0
	for uid in ids:
		if str(st.unit_state[uid].get("hex", "")) == target:
			at_target += 1
	check("clicking a lime hex moves only the selected counter", at_target, 1)
	check("the selected counter is the one on the target",
		str(st.unit_state[unit_id].get("hex", "")), target)
	check("setup selection stays on the adjusted counter",
		str(st.setup_selected_unit), unit_id)
	check("stack panel closes after placing", app.panel.visible, false)
	check("selected counter keeps a lime radius for another move",
		app.board.setup_hexes.size(), st.setup_candidates(-1, unit_id).size())
	check("moved card is marked as adjusted", bool(group.get("moved", false)), true)
	check("the German side counts one moved counter", st.setup_moved_units("german"), 1)

	# Open the remaining anchor stack and move a second counter independently.
	var others: Array = ids.filter(func(u): return str(u) != unit_id)
	if not others.is_empty():
		app._on_hex_double_clicked(anchor)
		await process_frame
		check("second stack opens", app.panel.visible, true)
		var second_unit := str(others[0])
		app._on_panel_unit(second_unit)
		await process_frame
		var second_target := ""
		for hx in st.setup_candidates(-1, second_unit):
			if str(hx) != anchor and str(hx) != target:
				second_target = str(hx)
				break
		check("second counter has another legal hex", second_target != "", true)
		app._on_hex_clicked(second_target)
		await process_frame
		check("second counter moves on its own",
			str(st.unit_state[second_unit].get("hex", "")), second_target)
		check("first counter keeps its own hex",
			str(st.unit_state[unit_id].get("hex", "")), target)
		check("the German side counts two moved counters", st.setup_moved_units("german"), 2)

	# Clicking another group card clears the counter selection and the lime
	# overlay; the next stack double-click starts a fresh unit choice.
	var alt := -1
	for g in st.setup_groups:
		if str(g.get("side", "")) == "german" and int(g.get("index", -1)) != int(st.setup_selected):
			alt = int(g.get("index", -1))
			break
	if alt >= 0:
		app._on_setup_group(alt)
		check("clicking a card selects that group", st.setup_selected, alt)
		check("clicking a card clears the selected counter", str(st.setup_selected_unit), "")
		check("clicking a card clears the lime overlay", app.board.setup_hexes.size(), 0)
		var alt_group: Dictionary = st.setup_selected_group()
		var alt_anchor := str(alt_group.get("anchor", ""))
		app._on_hex_double_clicked(alt_anchor)
		await process_frame
		check("new group stack opens", app.panel.visible, true)
		check("new group stack lists counters", app.panel.unit_rows().size() > 0, true)
		var alt_ids: Array = alt_group.get("unit_ids", [])
		app._on_panel_unit(str(alt_ids[0]))
		await process_frame
		check("new group counter selects", str(st.setup_selected_unit), str(alt_ids[0]))

	app._auto_setup_side()
	await process_frame
	check("auto distributes every anchored German counter",
		st.setup_moved_units("german"), st.setup_unit_count("german"))
	check("auto closes the setup stack panel", app.panel.visible, false)
	check("German confirm button turns on", app.end_button.disabled, false)
	check("German confirm button names the side",
		app.end_button.text.contains("确认德军初设"), true)

	app._confirm_setup_side()
	await process_frame
	check("confirm hands setup to the Allies", st.setup_side, "allied")
	check("Allied cards are now listed", app.setup_panel.list.get_child_count(), 35)
	check("Allied phase chip", app.phase_chip_label.text.begins_with("初设 · 盟军"), true)
	check("Allied setup starts without a counter selected", str(st.setup_selected_unit), "")
	check("Allied setup starts without a lime overlay", app.board.setup_hexes.size(), 0)

	app._auto_setup_side()
	app._confirm_setup_side()
	await process_frame
	check("both confirmations end setup", st.setup_active, false)
	check("setup panel hides after setup", app.setup_panel.visible, false)
	check("lime overlay clears after setup", app.board.setup_hexes.size(), 0)
	check("first turn phase begins", st.phase_name(), "空降")
	check("end button returns to phase control",
		app.end_button.text.contains("结束"), true)
	check("all 385 units are placed", st.unit_state.size(), 385)

	# PVE: the AI (German) side sets up itself and hands the board to the human.
	app.queue_free()
	await process_frame
	var pve = load("res://main.tscn").instantiate()
	pve.work_id = "it-never-snows"
	pve.scenario_id = "5.4"
	pve.game_mode = "PVE"
	pve.player_side = "allied"
	root.add_child(pve)
	for i in 8:
		await process_frame
	var ps = pve.state
	check("PVE keeps setup open for the human side", ps.setup_active, true)
	check("PVE hands setup to the Allies", ps.setup_side, "allied")
	check("PVE AI already placed the German side", ps.setup_remaining_groups("german"), 0)
	check("PVE AI dispersed every German counter",
		ps.setup_moved_units("german"), ps.setup_unit_count("german"))
	check("PVE setup panel shows Allied cards", pve.setup_panel.list.get_child_count(), 35)

	print("INS SETUP ", "ALL PASS" if fails == 0 else "%d FAIL" % fails)
	quit()
