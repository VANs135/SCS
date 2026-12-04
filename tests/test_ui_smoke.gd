extends SceneTree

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


func _has_action_button(node: Node) -> bool:
	for c in node.get_children():
		if c is Button and str(c.text) in ["炮击", "移动", "战斗", "突击", "空袭", "全选"]:
			return true
		if _has_action_button(c):
			return true
	return false


func _unit_rows(panel) -> int:
	var n := 0
	for c in panel.content.get_children():
		if c is PanelContainer:
			n += 1
	return n


func _counter_thumbs(panel) -> int:
	var n := 0
	for c in panel.content.get_children():
		if c is PanelContainer:
			n += c.find_children("*", "TextureRect", true, false).size()
	return n


func _run() -> void:
	var packed = load("res://main.tscn")
	var app = packed.instantiate()
	root.add_child(app)
	await process_frame
	await process_frame
	check("main scene has state", app.state != null, true)
	check("map board is full-bleed", app.board.offset_right, 0.0)
	check("right action panel removed", app.panel.position.x, 8.0)

	app._on_hex_double_clicked("46.07")
	check("double click expands stack", app.stack_expanded, true)
	check("stack keeps all units selected", app.selected_units.size(), 3)
	check("expanded panel visible", app.panel.visible, true)
	check("no action buttons in stack panel", _has_action_button(app.panel), false)
	check("stack panel lists all units", _unit_rows(app.panel), 3)
	check("stack rows show counter art", _counter_thumbs(app.panel), 3)

	app.state.phase = GameState.Phase.COMBAT
	app.state.active_side = "soviet"
	app._select_hex("46.07", false)
	check("combat preview has targets", app._combat_previews.size() > 0, true)
	check("bottom bar shows combat odds", app.odds_label.text.contains("目标胜算"), true)

	app.state.phase = GameState.Phase.MOVEMENT
	app.state.active_side = "soviet"
	app._select_hex("46.07", false)
	check("movement highlights adjacent steps", app._movement_targets.size() > 0, true)
	if not app._movement_targets.is_empty():
		var dest := str(app._movement_targets[0])
		app._on_hex_clicked(dest)
		check("click moves stack one hex", app.selected_hex, dest)
		check("click keeps stack selected", app.selected_units.size(), 3)
		check("no action buttons after move", _has_action_button(app.panel), false)

	app.state.phase = GameState.Phase.BARRAGE
	app.state.active_side = "soviet"
	var target := ""
	for hx in app.state.hexes:
		if app.state.enemy_units_at(hx, "soviet").is_empty():
			continue
		if not app.state.barrage_units_for_target(hx, "soviet").is_empty():
			target = hx
			break
	check("target-first target exists", target != "", true)
	if target != "":
		app._select_barrage_target(target)
		check("barrage target selected", app.barrage_target, target)
		check("barrage candidate listed", app.barrage_candidates.size() > 0, true)
		check("barrage panel visible", app.panel.visible, true)
		check("no barrage confirm button", _has_action_button(app.panel), false)

	app._start_air_mode()
	check("air chip enters air mode", app._air_mode, true)
	check("air mode banner visible", app.mode_banner.visible, true)
	check("air targets available", app._air_targets.size() > 0, true)
	if not app._air_targets.is_empty():
		app._on_hex_clicked(str(app._air_targets[0]))
		check("air strike resolves without button", app._air_mode, false)
		check("air mode banner hides", app.mode_banner.visible, false)
		check("air result dialog shown", app.dialog.visible, true)

	if fails == 0:
		print("ALL UI SMOKE TESTS PASS")
	else:
		print("FAILURES ", fails)
	quit()
