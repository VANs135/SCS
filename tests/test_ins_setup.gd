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
	check("normal action panel is hidden during setup", app.panel.visible, false)
	check("setup panel lists the German cards", app.setup_panel.list.get_child_count(), 38)
	check("phase chip names setup and progress",
		app.phase_chip_label.text.begins_with("初设 · 德军"), true)
	check("board highlights the selected counter's radius",
		app.board.setup_hexes.size(), st.setup_candidates(-1, str(st.setup_selected_unit)).size())
	check("first group has seven radius-one candidates",
		app.board.setup_hexes.size(), 7)
	check("the unit picker lists the selected group's counters",
		app.setup_panel.unit_picker.item_count, (st.setup_selected_group().get("unit_ids", []) as Array).size())
	check("all 385 units are on the map at anchor hexes", st.unit_state.size(), 385)
	check("every German group is initially at its anchor",
		st.setup_remaining_groups("german"), 0)
	check("no German counter has moved yet", st.setup_moved_units("german"), 0)
	check("end button can confirm the printed anchor setup",
		app.end_button.disabled, false)
	check("end button names the German confirmation",
		app.end_button.text.contains("确认德军初设"), true)

	# Click another German card: the selection and the lime overlay must follow it.
	var alt := -1
	for g in st.setup_groups:
		if str(g.get("side", "")) == "german" and int(g.get("index", -1)) != int(st.setup_selected):
			alt = int(g.get("index", -1))
			break
	if alt >= 0:
		app._on_setup_group(alt)
		check("clicking a card selects that group", st.setup_selected, alt)
		check("clicking a card refreshes the lime overlay",
			app.board.setup_hexes.size(), st.setup_candidates(-1, str(st.setup_selected_unit)).size())
		check("the unit picker follows the card",
			app.setup_panel.unit_picker.item_count, (st.setup_selected_group().get("unit_ids", []) as Array).size())
		await process_frame

	# Click a highlighted hex away from the selected counter's current hex: only
	# that counter moves. The rest of the group stays where it was.
	var group: Dictionary = st.setup_selected_group()
	var ids: Array = group.get("unit_ids", [])
	var unit_id := str(st.setup_selected_unit)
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
	var others: Array = ids.filter(func(u): return str(u) != unit_id)
	if not others.is_empty():
		check("the rest of the group stays behind",
			str(st.unit_state[str(others[0])].get("hex", "")), str(group.get("anchor", "")))
		app._on_setup_unit(str(others[0]))
		check("the panel can switch to another counter",
			str(st.setup_selected_unit), str(others[0]))
		check("switching counters refreshes the lime overlay",
			app.board.setup_hexes.size(),
			st.setup_candidates(-1, str(others[0])).size())
	check("moved card is marked as adjusted", bool(group.get("moved", false)), true)
	check("the German side counts one moved counter", st.setup_moved_units("german"), 1)
	check("setup selection stays on the adjusted card",
		st.setup_selected, int(group.get("index", -1)))

	app._auto_setup_side()
	await process_frame
	check("auto distributes every anchored German counter",
		st.setup_moved_units("german"), st.setup_unit_count("german"))
	check("German confirm button turns on", app.end_button.disabled, false)
	check("German confirm button names the side",
		app.end_button.text.contains("确认德军初设"), true)

	app._confirm_setup_side()
	await process_frame
	check("confirm hands setup to the Allies", st.setup_side, "allied")
	check("Allied cards are now listed", app.setup_panel.list.get_child_count(), 35)
	check("Allied phase chip", app.phase_chip_label.text.begins_with("初设 · 盟军"), true)
	check("Allied setup starts with a lime overlay",
		app.board.setup_hexes.size(), st.setup_candidates(-1, str(st.setup_selected_unit)).size())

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
