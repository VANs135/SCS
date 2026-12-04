class_name ActionPanel
extends PanelContainer

signal action_pressed(action: String)

var state
var selected_hex := ""
var selected_unit := ""

var status_label: Label
var selection_label: Label
var log_label: RichTextLabel
var buttons := {}
var _refresh_timer := 0.0


func setup(game_state) -> void:
	state = game_state
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.09, 0.095, 0.105)
	style.border_width_left = 1
	style.border_color = Color(0.22, 0.23, 0.25)
	style.content_margin_left = 8
	style.content_margin_right = 8
	style.content_margin_top = 6
	style.content_margin_bottom = 6
	add_theme_stylebox_override("panel", style)

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 4)
	v.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(v)

	var title := Label.new()
	title.text = "SCS · 罗斯托夫 41"
	title.add_theme_font_size_override("font_size", 15)
	title.add_theme_color_override("font_color", Color(0.95, 0.86, 0.62))
	v.add_child(title)

	status_label = Label.new()
	status_label.add_theme_font_size_override("font_size", 11)
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_label.custom_minimum_size = Vector2(0, 32)
	v.add_child(status_label)

	selection_label = Label.new()
	selection_label.add_theme_font_size_override("font_size", 10)
	selection_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	selection_label.custom_minimum_size = Vector2(0, 48)
	selection_label.add_theme_color_override("font_color", Color(0.82, 0.84, 0.86))
	v.add_child(selection_label)

	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 6)
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_child(grid)

	for item in [
		["barrage", "炮击"], ["move", "移动"],
		["combat", "战斗"], ["overrun", "突击"],
		["air", "空袭"], ["end", "结束阶段"],
	]:
		var b := Button.new()
		b.text = item[1]
		b.custom_minimum_size = Vector2(0, 34)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_font_size_override("font_size", 13)
		b.add_theme_stylebox_override("normal", _button_style(Color(0.12, 0.13, 0.15), Color(0.27, 0.29, 0.33)))
		b.add_theme_stylebox_override("hover", _button_style(Color(0.17, 0.19, 0.22), Color(0.42, 0.45, 0.5)))
		b.add_theme_stylebox_override("pressed", _button_style(Color(0.22, 0.24, 0.27), Color(0.55, 0.5, 0.35)))
		b.add_theme_stylebox_override("disabled", _button_style(Color(0.09, 0.095, 0.105), Color(0.16, 0.17, 0.19)))
		b.add_theme_color_override("font_color", Color(0.88, 0.89, 0.9))
		b.add_theme_color_override("font_hover_color", Color(1, 1, 1))
		b.add_theme_color_override("font_disabled_color", Color(0.38, 0.4, 0.43))
		b.pressed.connect(func(): action_pressed.emit(item[0]))
		grid.add_child(b)
		buttons[item[0]] = b

	var log_title := Label.new()
	log_title.text = "战报"
	log_title.add_theme_font_size_override("font_size", 11)
	log_title.add_theme_color_override("font_color", Color(0.6, 0.62, 0.65))
	v.add_child(log_title)

	log_label = RichTextLabel.new()
	log_label.add_theme_font_size_override("normal_font_size", 9)
	log_label.scroll_following = true
	log_label.fit_content = false
	log_label.custom_minimum_size = Vector2(0, 96)
	log_label.size_flags_vertical = Control.SIZE_EXPAND_FILL
	log_label.selection_enabled = false
	v.add_child(log_label)


func _button_style(bg: Color, border: Color) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_width_left = 1
	s.border_width_right = 1
	s.border_width_top = 1
	s.border_width_bottom = 1
	s.border_color = border
	s.corner_radius_top_left = 4
	s.corner_radius_top_right = 4
	s.corner_radius_bottom_left = 4
	s.corner_radius_bottom_right = 4
	s.content_margin_left = 8
	s.content_margin_right = 8
	s.content_margin_top = 4
	s.content_margin_bottom = 4
	return s


func set_context(hx: String, uid: String) -> void:
	selected_hex = hx
	selected_unit = uid
	refresh()


func refresh() -> void:
	if state == null:
		return
	var status := "第 %d/%d 回合 · %s · %s · %s" % [
		state.turn, int(state.scenario.get("lastTurn", 14)),
		state.side_name(state.active_side), state.phase_name(), state.weather_name()]
	status += "\n空袭 剩余 %d · 炮击上限 %d · VP %d" % [
		maxi(0, int(state.air_strikes.get(state.active_side, 0)) - state.air_used),
		int(state.artillery_cap.get(state.active_side, 999)),
		int(state.compute_vp()["vp"])]
	status_label.text = status

	if selected_hex == "":
		selection_label.text = "点选盘面单位。当前行动：%s。" % _hint_for_phase()
	else:
		var h = state.hexes.get(selected_hex, {})
		var lines: Array[String] = []
		lines.append("%s · %s%s" % [selected_hex, str(h.get("terrain", "?")),
			(" (auto)" if str(h.get("terrain_source", "")) == "auto-v0" else "")])
		var shift: int = state.defender_shift(selected_hex)
		var bmod: int = state.terrain_barrage_mod(selected_hex)
		if shift != 0 or bmod != 0:
			lines.append("地形修正：战斗%d，炮击%d" % [shift, bmod])
		if state.hex_units(selected_hex).is_empty():
			lines.append("空六角格")
		else:
			for uid in state.hex_units(selected_hex):
				var marks: Array[String] = []
				if state.is_dg(uid): marks.append("DG")
				if state.is_oos(uid): marks.append("OOS")
				if bool(state.unit_state[uid].get("step_loss", false)): marks.append("减损")
				lines.append("%s %s [%d-%d-%d] %d步%s" % [
					("●" if state.unit_side(uid) == "axis" else "★"),
					state.unit_name(uid), state.printed_attack(uid), state.printed_defense(uid),
					state.printed_movement(uid), state.unit_steps(uid),
					(" " + ",".join(marks) if not marks.is_empty() else "")])
		selection_label.text = "\n".join(lines)

	if log_label != null:
		var lines2: Array = state.log_lines.slice(maxi(0, state.log_lines.size() - 8))
		log_label.text = "\n".join(lines2)

	var side: String = state.active_side
	var phase: int = state.phase
	var friendly: bool = selected_unit != "" and state.unit_side(selected_unit) == side
	buttons["barrage"].disabled = not (friendly and not state.barrage_targets(selected_unit).is_empty())
	buttons["move"].disabled = not (friendly and (phase == GameState.Phase.MOVEMENT or phase == GameState.Phase.EXPLOITATION)
		and state.effective_ma(selected_unit) > 0.0 and state.reachable(selected_unit).size() > 1)
	buttons["combat"].disabled = not (friendly and phase == GameState.Phase.COMBAT
		and not state.combat_targets_for(selected_unit).is_empty())
	buttons["overrun"].disabled = not (friendly and not state.overrun_targets_for(selected_unit).is_empty())
	buttons["air"].disabled = not (friendly and not state.air_targets(side).is_empty())
	buttons["end"].disabled = state.game_over


func _hint_for_phase() -> String:
	if state == null:
		return ""
	match state.phase:
		GameState.Phase.REINFORCEMENT:
			return "增援入场，点结束阶段继续"
		GameState.Phase.PRE_BARRAGE:
			return "选当前方炮兵，点炮击，再点目标"
		GameState.Phase.ROAD_MARCH:
			return "道路行军阶段，点结束阶段继续"
		GameState.Phase.AIR_DROP:
			return "空降阶段，点结束阶段继续"
		GameState.Phase.MOVEMENT:
			return "选单位 → 移动，或直接突击"
		GameState.Phase.BARRAGE:
			return "选炮兵/空袭，点目标"
		GameState.Phase.COMBAT:
			return "选单位 → 战斗，点相邻敌军"
		GameState.Phase.EXPLOITATION:
			return "仅可进击单位移动/突击"
		GameState.Phase.SUPPLY:
			return "自动检查补给，点结束阶段"
		GameState.Phase.DG_REMOVAL:
			return "自动清理 DG，点结束阶段"
		GameState.Phase.CLEANUP:
			return "自动清理 DG，点结束阶段"
	return ""


