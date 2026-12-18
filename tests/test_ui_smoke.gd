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


func _enemy_hex(app) -> String:
	for hx in app.state.hexes:
		if not app.state.enemy_units_at(hx, app.state.active_side).is_empty():
			return str(hx)
	return ""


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
	check("stack title shows the work limit", app.panel.stack_limit_text,
		"上限 %d" % app.state.stacking_limit())

	app.state.phase = GameState.Phase.COMBAT
	app.state.active_side = "soviet"
	app._select_hex("46.07", false)
	# 选堆叠只亮目标格；战力比与战果列要等点开指派进攻单位窗才出现。
	check("combat stack lights its targets", app._combat_targets.size() > 0, true)
	check("no preview before picking a target", app._combat_previews.is_empty(), true)
	check("bottom bar stays quiet before assigning", app.odds_label.text.contains("目标胜算"), false)

	app.state.phase = GameState.Phase.MOVEMENT
	app.state.active_side = "soviet"
	app._select_hex("46.07", false)
	check("movement highlights adjacent steps", app._movement_targets.size() > 0, true)
	if not app._movement_targets.is_empty():
		var moved_ids: Array = app.selected_units.duplicate()
		# 挑一个能容纳整堆的邻格；满堆叠格也允许落点，这里仍选空位避免后续步骤超堆叠。
		var dest := ""
		for hx in app._movement_targets:
			if app.state.stack_room_at(str(hx), "soviet", moved_ids) >= moved_ids.size():
				dest = str(hx)
				break
		check("a full neighbour is not offered as a step", dest != "", true)
		app._on_hex_clicked(dest)
		var guard := 0
		while app.board.is_marching() and guard < 240:
			guard += 1
			await process_frame
		await process_frame
		var landed: bool = not moved_ids.is_empty()
		for u in moved_ids:
			if str(app.state.unit_state[u]["hex"]) != dest:
				landed = false
		check("click moves stack one hex", landed, true)
		var mp_left: bool = app.state.reachable_stack(moved_ids).size() > 1
		var dimmed := false
		for u in moved_ids:
			if app.board.done_units.has(str(u)):
				dimmed = true
		check("a single move does not finish the stack", dimmed, false)
		check("click keeps stack selected while MP lasts", app.selected_units.size(),
			moved_ids.size() if mp_left else 0)
		if mp_left:
			# Desktop/touch double-click may land on the hex the first click
			# already reached; that must end the move instead of re-selecting.
			app._on_hex_double_clicked(dest)
			await process_frame
			check("double-click on the reached hex ends movement", app.selected_units.size(), 0)
			var finished := true
			for u in moved_ids:
				if not app.board.done_units.has(str(u)):
					finished = false
			check("finished stack dims after double-click", finished, true)
		check("no action buttons after move", _has_action_button(app.panel), false)

	app.state.phase = GameState.Phase.BARRAGE
	app.state.active_side = "soviet"
	app._refresh()
	check("a new phase clears the movement dim", app.board.done_units.is_empty(), true)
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
		check("picking a gun arms the shot", app.barrage_picked.has(gun), true)
		check("picking a gun focuses its stack", app.board.choice_focus_hex,
			str(app.state.unit_state.get(gun, {}).get("hex", "")))
		check("fire button enabled after pick", _fire_button(app.panel).disabled, false)
		app._resolve_barrage()
		check("fire button resolves the barrage",
			int(app.state.barrage.counts.get(target, 0)) > shots_before, true)
		check("barrage fire clears the stack focus", app.board.choice_focus_hex, "")
		check("fired gun dims in the barrage phase", app.board.done_units.has(gun), true)
		# 1.6e：这一格本阶段已结算过，再点不该重新进入炮击目标模式。
		app._select_barrage_target(target)
		check("a spent hex refuses another barrage", app.barrage_target, "")
		var multi := ""
		for hx in app.state.hexes:
			if str(hx) == target or app.state.barrage_spent(str(hx)):
				continue
			if app.state.enemy_units_at(hx, "soviet").is_empty():
				continue
			if app.state.barrage_units_for_target(hx, "soviet").size() >= 2:
				multi = str(hx)
				break
		check("a second hex offers two guns", multi != "", true)
		if multi != "":
			app._select_barrage_target(multi)
			var pair: Array = app.barrage_candidates.duplicate()
			app._on_panel_unit(str(pair[0]))
			app._on_panel_unit(str(pair[1]))
			check("two guns stay picked at once", app.barrage_picked.size(), 2)
			check("confirm button counts the picks", str(_fire_button(app.panel).text).contains("×2"), true)
			app._on_panel_unit(str(pair[1]))
			check("clicking a picked gun drops it", app.barrage_picked.size(), 1)
			app._end_mode()
			app._refresh()

	# 前一次空袭可能已经用掉本回合标记；这里先补一枚，专门验证入口本身。
	# 该用例在默认 PVE 席位上跑，苏军不属于本机；切回同机双人再验入口。
	app.game_mode = ""
	app.state.barrage.air_available["soviet"] = 1
	app.state.barrage.air_used["soviet"] = 0
	app.state.barrage.air_targets_used.clear()
	# 罗斯托夫把行动方空军并进炮击窗（1.6e），顶栏本就没有独立入口；
	# 这里直接按苏军一侧打开空袭模式，验证模式、提示条和目标集合。
	app._start_air_mode("soviet")
	check("air chip enters air mode", app._air_mode, true)
	check("air mode banner visible", app.mode_banner.visible, true)
	check("air mode banner bottom-left x", app.mode_banner.position.x, 10.0)
	check("air mode banner bottom-left y", app.mode_banner.position.y,
		app.get_viewport_rect().size.y - 46.0)
	check("air mode banner lets board clicks through",
		app.mode_banner.mouse_filter, Control.MOUSE_FILTER_IGNORE)
	check("air targets available", app._air_targets.size() > 0, true)
	if not app._air_targets.is_empty():
		var air_hex := str(app._air_targets[0])
		# 1.9：点目标格先点名，点数窗口出现，掷骰要等点名之后。
		app._on_hex_clicked(air_hex)
		check("air pick window opens before rolling", app.air_pick_window.visible, true)
		check("air pick records the target hex", app._air_pick_hex, air_hex)
		app._declare_air_pick(1, false)
		check("air strike resolves after naming", app._air_mode, false)
		check("air mode banner hides", app.mode_banner.visible, false)
		check("air result card shown", app.result_card.visible, true)
		check("air result card is compact", app.result_card.size.x < 420.0, true)

	# 1.6b：苏军阶段里德军还有标记时，空袭入口交给德军，点一下就插进苏军行动。
	app.state.barrage.air_available["soviet"] = 1
	app.state.barrage.air_used["soviet"] = 1
	app.state.barrage.air_available["axis"] = 1
	app.state.barrage.air_used["axis"] = 0
	app.state.barrage.air_targets_used.clear()
	app.state.active_side = "soviet"
	app.state.phase = GameState.Phase.MOVEMENT
	app.state.begin_phase()
	var pick_hex := ""
	for hx in app.state.hexes:
		if not app.state.enemy_units_at(str(hx), "soviet").is_empty():
			pick_hex = str(hx)
			break
	app._select_hex(pick_hex, false)
	var pick_before: int = app.selected_units.size()
	app._refresh()
	check("the german owns the air chip in the soviet half", app._air_side(), "axis")
	check("the chip says the strike interrupts", str(app.air_chip.tooltip_text).contains("插入"), true)
	app._start_air_mode()
	check("the interrupting strike opens for the german", app._air_for, "axis")
	check("the soviet pick is kept for later",
		int((app._air_resume.get("units", []) as Array).size()), pick_before)
	app._exit_air_mode()
	check("an abandoned strike leaves no resume state", app._air_for, "")

	# Floating chrome: no full-width strips, no zoom cluster, tool toggles instead.
	check("top bar floats", app.top_bar.position, Vector2(8, 8))
	check("top bar is a pill, not a strip", app.top_bar.size.x < 420.0, true)
	check("bottom strip is gone", app.find_children("*", "PanelContainer", true, false).filter(
		func(n): return n.offset_bottom == -38).size(), 0)
	check("no zoom buttons", _count_text_buttons(app, ["＋", "−"]), 0)
	check("tool bar sits bottom right", app.tool_bar.get_global_rect().position.x > 500.0, true)
	check("bottom status strip removed", app.get("status_label"), null)
	check("no barrage chip in the top bar", app.find_children("*", "Label", true, false).filter(
		func(l): return str(l.text).begins_with("◎")).size(), 0)
	var air_holder: String = app._air_side()
	if air_holder == "":
		air_holder = str(app.state.active_side)
	check("air chip holds one mark per strike", app.air_marks.get_child_count(),
		app.state.air_remaining(air_holder))
	check("air chip tooltip counts the strikes left", str(app.air_chip.tooltip_text).contains("空袭"), true)
	check("weather chip uses an original weather texture", app.weather_icon.texture != null, true)
	check("weather texture is shown instead of a glyph", app.weather_icon.visible, true)
	check("weather glyph label stays as fallback only", app.weather_label.visible, false)
	check("three original weather textures loaded", app.weather_textures.size(), 3)
	var initial_weather: String = app.state.weather
	var initial_tex: Texture2D = app.weather_icon.texture
	app.state.weather = "freeze"
	app._refresh_weather_icon()
	check("freeze maps to the Freeze texture", app.weather_icon.texture, app.weather_textures["freeze"])
	app.state.weather = "mud"
	app._refresh_weather_icon()
	check("mud maps to the Mud texture", app.weather_icon.texture, app.weather_textures["mud"])
	app.state.weather = "clear"
	app._refresh_weather_icon()
	check("clear maps to the Clear texture", app.weather_icon.texture, app.weather_textures["clear"])
	app.state.weather = initial_weather
	app._refresh_weather_icon()
	check("weather texture restores with the scenario weather", app.weather_icon.texture, initial_tex)
	app._show_weather()
	check("weather card opens", app.weather_popup.visible, true)
	check("weather card lists the effect lines", app.weather_body.get_child_count() >= 3, true)
	app._hide_weather()
	check("weather card closes", app.weather_popup.visible, false)

	check("grid defaults to the printed map grid", app.board.show_grid, false)
	var grid_pts: PackedVector2Array = app.board._grid_segments([
		["a", Vector2.ZERO, Vector2(100, 100)],
		["b", Vector2.ZERO, Vector2(200, 100)],
	])
	check("grid draws only the visible hexes (12 points each)", grid_pts.size(), 24)
	check("empty viewport draws no grid", app.board._grid_segments([]).size(), 0)

	check("zoc overlay starts hidden", app.board.overlay_zoc.is_empty(), true)
	check("zoc alt overlay starts hidden", app.board.overlay_zoc_alt.is_empty(), true)
	app._toggle_overlay("zoc")
	check("zoc toggle paints axis control area", app.board.overlay_zoc.size() > 0, true)
	check("zoc toggle paints soviet control area", app.board.overlay_zoc_alt.size() > 0, true)
	check("control areas are separate layers",
		app.board.overlay_zoc != app.board.overlay_zoc_alt, true)
	# 控制区是算出来的：DG 的单位不再投送控制区，撤掉 DG 又回来。
	var axis_before: int = app.state.zoc_hexes("axis").size()
	var axis_dged: Array = []
	var axis_dg_before: Dictionary = {}
	for uid in app.state.unit_state:
		if app.state.unit_side(str(uid)) == "axis" and app.state.is_alive(str(uid)):
			axis_dg_before[uid] = bool(app.state.unit_state[uid].get("dg", false))
			app.state.unit_state[uid]["dg"] = true
			axis_dged.append(uid)
	app._refresh()
	var axis_after: int = app.state.zoc_hexes("axis").size()
	check("DG strips the axis control area", axis_after < axis_before, true)
	check("DG redraws the axis layer", app.board.overlay_zoc.size() < axis_before, true)
	# 前面的炮击/空袭可能已经给某单位挂过 DG；这里恢复原值，不能一律清零，
	# 否则会把既有 DG 也“治好”，控制区比 axis_before 多一格。
	for uid in axis_dged:
		app.state.unit_state[uid]["dg"] = bool(axis_dg_before.get(uid, false))
	app._refresh()
	check("clearing DG gives the control area back",
		app.state.zoc_hexes("axis").size(), axis_before)
	check("zoc toggle keeps state", app.show_zoc, true)
	app._toggle_overlay("zoc")
	check("zoc toggle clears again", app.board.overlay_zoc.is_empty(), true)
	check("zoc alt toggle clears again", app.board.overlay_zoc_alt.is_empty(), true)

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

	check("no candidate bridge toggle", app.get("toggle_bridge_candidates") == null, true)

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

	# Phase UI isolation: an enemy stack never opens a detail card, in any mode
	# except SOLO, where one person plays both sides.
	app.state.phase = GameState.Phase.MOVEMENT
	app.state.active_side = "soviet"
	app.game_mode = "PVP"
	var foe := _enemy_hex(app)
	check("an enemy stack exists to probe", foe != "", true)
	if foe != "":
		app._select_hex(foe, true)
		check("enemy stack opens no card", app.panel.visible, false)
		check("enemy stack selects no units", app.selected_units.size(), 0)
		check("enemy hex stays a bare target", app.board.selected_hex, foe)
		# 点地图会先收起桌上的结算卡，这里照同一入口语义先收卡再看堆。
		app._hide_result_card()
		app.game_mode = "SOLO"
		app._select_hex(foe, true)
		check("solo may inspect the other side", app.panel.visible, true)
		check("solo card lists those units", app.selected_units.size(),
			app.state.hex_units(foe).size())

	# SOLO handover window; every other mode just switches sides.
	app.game_mode = "PVP"
	app.state.active_side = "soviet"
	app.state.phase = GameState.Phase.CLEANUP
	app.dialog.visible = false
	app._on_action("end")
	check("pvp passes the turn silently", app.state.active_side, "axis")
	check("no handover window outside solo", app.dialog.visible, false)
	app.game_mode = "SOLO"
	app.state.active_side = "axis"
	app.state.phase = GameState.Phase.CLEANUP
	app.dialog.visible = false
	app._on_action("end")
	check("solo shows the phase banner", app.phase_banner.visible, true)
	check("handover names the next side",
		app.phase_banner_label.text.contains(app.state.side_name(app.state.active_side)), true)
	check("handover banner has no button",
		app.phase_banner.find_children("*", "Button", true, false).size(), 0)
	check("handover keeps the old dialog closed", app.dialog.visible, false)
	app.phase_banner_timer.stop()
	app.phase_banner.visible = false
	app.game_mode = ""
	app.state.active_side = "soviet"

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
