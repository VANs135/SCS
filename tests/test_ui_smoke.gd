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
	return panel.unit_rows().size()


func _counter_thumbs(panel) -> int:
	var n := 0
	for row in panel.unit_rows():
		n += row.find_children("*", "TextureRect", true, false).size()
	return n


func _fire_button(node: Node):
	for b in node.find_children("*", "Button", true, false):
		if b.name == "炮击按钮":
			return b
	return null


func _count_text_buttons(node: Node, texts: Array) -> int:
	var n := 0
	for b in node.find_children("*", "Button", true, false):
		if texts.has(str(b.text)):
			n += 1
	return n


func _run() -> void:
	var packed = load("res://main.tscn")
	var app = packed.instantiate()
	root.add_child(app)
	await process_frame
	await process_frame
	check("main scene has state", app.state != null, true)
	check("map board is full-bleed", app.board.offset_right, 0.0)
	check("right action panel removed", app.panel.position.x, 10.0)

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
		check("barrage fire button present", _fire_button(app.panel) != null, true)
		check("fire button disabled until a gun is picked", _fire_button(app.panel).disabled, true)
		var gun := str(app.barrage_candidates[0])
		var shots_before := int(app.state.barrage.counts.get(target, 0))
		app._on_panel_unit(gun)
		check("picking a gun does not fire", int(app.state.barrage.counts.get(target, 0)), shots_before)
		check("picking a gun arms the shot", app.barrage_unit, gun)
		check("fire button enabled after pick", _fire_button(app.panel).disabled, false)
		app._resolve_barrage()
		check("fire button resolves the barrage",
			int(app.state.barrage.counts.get(target, 0)) > shots_before, true)

	app._start_air_mode()
	check("air chip enters air mode", app._air_mode, true)
	check("air mode banner visible", app.mode_banner.visible, true)
	check("air targets available", app._air_targets.size() > 0, true)
	if not app._air_targets.is_empty():
		app._on_hex_clicked(str(app._air_targets[0]))
		check("air strike resolves without button", app._air_mode, false)
		check("air mode banner hides", app.mode_banner.visible, false)
		check("air result dialog shown", app.dialog.visible, true)

	# Floating chrome: no full-width strips, no zoom cluster, tool toggles instead.
	check("top bar floats", app.top_bar.position, Vector2(10, 8))
	check("top bar is a pill, not a strip", app.top_bar.size.x < 420.0, true)
	check("bottom strip is gone", app.find_children("*", "PanelContainer", true, false).filter(
		func(n): return n.offset_bottom == -38).size(), 0)
	check("no zoom buttons", _count_text_buttons(app, ["＋", "−"]), 0)
	check("tool bar sits bottom right", app.tool_bar.get_global_rect().position.x > 500.0, true)
	check("bottom status strip removed", app.get("status_label"), null)
	check("no barrage chip in the top bar", app.find_children("*", "Label", true, false).filter(
		func(l): return str(l.text).begins_with("◎")).size(), 0)
	check("air chip stays a button", app.air_chip_label.text.begins_with("✈"), true)
	check("weather chip carries the weather icon", app.weather_label.text, "❄")
	app._show_weather()
	check("weather card opens", app.weather_popup.visible, true)
	check("weather card lists the effect lines", app.weather_body.get_child_count() >= 3, true)
	app._hide_weather()
	check("weather card closes", app.weather_popup.visible, false)

	check("zoc overlay starts hidden", app.board.overlay_zoc.is_empty(), true)
	app._toggle_overlay("zoc")
	check("zoc toggle paints enemy zoc", app.board.overlay_zoc.size() > 0, true)
	check("zoc toggle keeps state", app.show_zoc, true)
	app._toggle_overlay("zoc")
	check("zoc toggle clears again", app.board.overlay_zoc.is_empty(), true)

	check("vp markers start visible", app.board.show_vp, true)
	app._toggle_overlay("vp")
	check("vp toggle hides markers", app.board.show_vp, false)
	app._toggle_overlay("vp")
	check("vp toggle restores markers", app.board.show_vp, true)

	app._toggle_overlay("supply")
	check("supply toggle produces an overlay", app.board.overlay_supply is Dictionary, true)
	check("supply toggle keeps state", app.show_supply, true)
	app._toggle_overlay("supply")
	check("supply toggle clears", app.board.overlay_supply.is_empty(), true)

	# Phone gestures: two fingers pinch, the zoom cluster is gone.
	var zoom_before: float = app.board.zoom
	var t1 := InputEventScreenTouch.new()
	t1.index = 0
	t1.position = Vector2(300, 200)
	t1.pressed = true
	app.board._gui_input(t1)
	var t2 := InputEventScreenTouch.new()
	t2.index = 1
	t2.position = Vector2(500, 200)
	t2.pressed = true
	app.board._gui_input(t2)
	var drag := InputEventScreenDrag.new()
	drag.index = 1
	drag.position = Vector2(620, 200)
	drag.relative = Vector2(120, 0)
	app.board._gui_input(drag)
	check("pinch zoom widens the board", app.board.zoom > zoom_before, true)
	var lift := InputEventScreenTouch.new()
	lift.index = 1
	lift.position = Vector2(620, 200)
	lift.pressed = false
	app.board._gui_input(lift)

	# Phase rail: the primary button follows the phase, and the supply phase
	# opens its own view. Every phase can be ended with the same button.
	app.show_supply = false
	app.state.phase = GameState.Phase.EXPLOITATION
	app._refresh()
	check("exploitation names itself on the button", app.end_button.text, "结束进击  →")
	app.state.phase = GameState.Phase.SUPPLY
	app._refresh()
	check("supply phase opens the supply view", app.show_supply, true)
	check("supply phase names itself on the button", app.end_button.text, "结束补给  →")
	check("phase chip names the side and the phase",
		app.phase_chip_label.text.contains("苏军") and app.phase_chip_label.text.contains("补给"), true)
	app._on_action("end")
	check("supply ends into cleanup", app.state.phase_key(), "cleanup")
	check("cleanup can still be ended", app.end_button.disabled, false)
	app.state.game_over = true
	app._refresh()
	check("a finished game closes the rail", [app.end_button.text, app.end_button.disabled],
		["游戏结束", true])
	app.state.game_over = false

	if fails == 0:
		print("ALL UI SMOKE TESTS PASS")
	else:
		print("FAILURES ", fails)
	quit()
