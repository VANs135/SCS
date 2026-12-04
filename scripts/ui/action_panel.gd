class_name ActionPanel
extends PanelContainer

signal action_pressed(action: String)
signal unit_pressed(uid: String)
signal select_all_pressed

const C_BG := Color(0.09, 0.075, 0.059, 0.97)
const C_PANEL := Color(0.118, 0.098, 0.075, 0.97)
const C_PANEL2 := Color(0.145, 0.12, 0.09, 0.98)
const C_LINE := Color(0.29, 0.23, 0.15, 1.0)
const C_TEXT := Color(0.93, 0.89, 0.82, 1.0)
const C_MUTED := Color(0.60, 0.55, 0.46, 1.0)
const C_DIM := Color(0.42, 0.38, 0.32, 1.0)
const C_AMBER := Color(0.847, 0.639, 0.290, 1.0)
const C_RED := Color(0.718, 0.263, 0.180, 1.0)
const C_SOVIET := Color(0.63, 0.29, 0.22, 1.0)
const C_AXIS := Color(0.42, 0.44, 0.35, 1.0)

var state
var selected_hex := ""
var selected_units: Array = []
var selected_unit := ""
var stack_expanded := false
var barrage_target := ""
var barrage_candidates: Array = []
var barrage_unit := ""
var mode := "normal"

var content: VBoxContainer


func setup(game_state) -> void:
	state = game_state
	var s := StyleBoxFlat.new()
	s.bg_color = C_BG
	s.border_width_left = 1
	s.border_width_right = 1
	s.border_width_top = 1
	s.border_width_bottom = 1
	s.border_color = C_LINE
	s.corner_radius_top_left = 6
	s.corner_radius_top_right = 6
	s.corner_radius_bottom_left = 6
	s.corner_radius_bottom_right = 6
	s.content_margin_left = 8
	s.content_margin_right = 8
	s.content_margin_top = 7
	s.content_margin_bottom = 7
	s.shadow_color = Color(0, 0, 0, 0.45)
	s.shadow_size = 8
	add_theme_stylebox_override("panel", s)
	mouse_filter = Control.MOUSE_FILTER_STOP

	content = VBoxContainer.new()
	content.add_theme_constant_override("separation", 5)
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(content)


func _clear() -> void:
	for c in content.get_children():
		content.remove_child(c)
		c.queue_free()


func _style(bg: Color, border: Color = C_LINE, radius: int = 4) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_width_left = 1
	s.border_width_right = 1
	s.border_width_top = 1
	s.border_width_bottom = 1
	s.border_color = border
	s.corner_radius_top_left = radius
	s.corner_radius_top_right = radius
	s.corner_radius_bottom_left = radius
	s.corner_radius_bottom_right = radius
	s.content_margin_left = 7
	s.content_margin_right = 7
	s.content_margin_top = 4
	s.content_margin_bottom = 4
	return s


func _label(text_value: String, size: int, color: Color, weight: String = "") -> Label:
	var l := Label.new()
	l.text = text_value
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.35))
	l.add_theme_constant_override("shadow_offset_x", 1)
	l.add_theme_constant_override("shadow_offset_y", 1)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if weight == "bold":
		l.add_theme_font_override("font", ThemeDB.fallback_font)
		l.add_theme_color_override("font_color", color)
	return l


func _header(title: String, subtitle: String) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 7)
	content.add_child(row)
	var accent := ColorRect.new()
	accent.color = C_RED
	accent.custom_minimum_size = Vector2(3, 30)
	row.add_child(accent)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 0)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(v)
	v.add_child(_label(title, 12, C_TEXT, "bold"))
	v.add_child(_label(subtitle, 9, C_MUTED))
	var close := Button.new()
	close.text = "×"
	close.focus_mode = Control.FOCUS_NONE
	close.flat = true
	close.custom_minimum_size = Vector2(22, 24)
	close.add_theme_font_size_override("font_size", 15)
	close.add_theme_color_override("font_color", C_MUTED)
	close.pressed.connect(func(): action_pressed.emit("cancel"))
	row.add_child(close)
	var line := ColorRect.new()
	line.color = C_LINE
	line.custom_minimum_size = Vector2(0, 1)
	content.add_child(line)


func _unit_row(uid: String, selected: bool, disabled: bool = false) -> void:
	var b := PanelContainer.new()
	b.add_theme_stylebox_override("panel", _style(
		C_PANEL2 if selected else C_PANEL,
		Color(0.55, 0.41, 0.20) if selected else Color(0.18, 0.15, 0.11)))
	b.custom_minimum_size = Vector2(0, 40)
	b.mouse_filter = Control.MOUSE_FILTER_STOP
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if not disabled else Control.CURSOR_ARROW
	if not disabled:
		b.gui_input.connect(func(e):
			if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT and e.pressed:
				unit_pressed.emit(uid))
	content.add_child(b)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 7)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(h)
	var side := str(state.unit_side(uid))
	var badge := Label.new()
	badge.text = "%d-%d" % [state.printed_attack(uid), state.printed_defense(uid)]
	badge.custom_minimum_size = Vector2(30, 28)
	badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	badge.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	badge.add_theme_font_size_override("font_size", 9)
	badge.add_theme_color_override("font_color", Color(0.97, 0.91, 0.80))
	var bs := _style(C_SOVIET if side == "soviet" else C_AXIS, Color(0.72, 0.56, 0.35), 3)
	bs.content_margin_left = 2
	bs.content_margin_right = 2
	badge.add_theme_stylebox_override("normal", bs)
	h.add_child(badge)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 0)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(v)
	var nm := _label(state.unit_name(uid), 9, C_DIM if disabled else C_TEXT, "bold")
	nm.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	v.add_child(nm)
	var stats := "A%d  D%d  M%d  ·  %d 步" % [
		state.printed_attack(uid), state.printed_defense(uid),
		state.printed_movement(uid), state.unit_steps(uid)]
	if state.is_artillery(uid):
		stats += "  ·  B%d/R%d" % [
			state.effective_barrage(uid), int(state.unit_def(uid).get("range", 0))]
	if bool(state.unit_state.get(uid, {}).get("step_loss", false)):
		stats += "  ·  减损"
	if state.is_dg(uid):
		stats += "  ·  DG"
	if state.is_oos(uid):
		stats += "  ·  OOS"
	v.add_child(_label(stats, 8, C_DIM if disabled else C_MUTED))
	var mark := Label.new()
	mark.text = "✓" if selected else "○"
	mark.custom_minimum_size = Vector2(18, 28)
	mark.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	mark.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	mark.add_theme_font_size_override("font_size", 12)
	mark.add_theme_color_override("font_color", C_AMBER if selected else C_DIM)
	h.add_child(mark)
	for child in b.find_children("*", "Control", true, false):
		(child as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE


func _emit_action(action: String) -> void:
	action_pressed.emit(action)


func _action_row() -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	content.add_child(row)
	var phase: int = state.phase
	var friendly: bool = selected_unit != "" and state.unit_side(selected_unit) == state.active_side
	var defs := [
		["barrage", "炮击", false],
		["move", "移动", friendly and (phase == GameState.Phase.MOVEMENT or phase == GameState.Phase.EXPLOITATION)],
		["combat", "战斗", friendly and phase == GameState.Phase.COMBAT],
		["overrun", "突击", friendly],
		["air", "空袭", friendly],
	]
	for d in defs:
		var b := Button.new()
		b.text = str(d[1])
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = Vector2(0, 27)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_font_size_override("font_size", 9)
		b.add_theme_stylebox_override("normal", _style(Color(0.12, 0.10, 0.08), Color(0.24, 0.19, 0.13), 3))
		b.add_theme_stylebox_override("hover", _style(Color(0.18, 0.15, 0.11), C_AMBER, 3))
		b.add_theme_stylebox_override("pressed", _style(Color(0.24, 0.19, 0.12), C_AMBER, 3))
		b.add_theme_stylebox_override("disabled", _style(Color(0.08, 0.07, 0.06), Color(0.14, 0.12, 0.09), 3))
		b.add_theme_color_override("font_color", C_MUTED)
		b.add_theme_color_override("font_hover_color", C_TEXT)
		b.add_theme_color_override("font_disabled_color", C_DIM)
		var action := str(d[0])
		b.pressed.connect(_emit_action.bind(action))
		row.add_child(b)
		# Action enablement is intentionally conservative; the core still validates it.
		match action:
			"barrage":
				# Target-first flow: the primary button on the target card resolves it.
				b.disabled = true
			"move":
				if friendly and (phase == GameState.Phase.MOVEMENT or phase == GameState.Phase.EXPLOITATION):
					var ids := selected_units if not selected_units.is_empty() else [selected_unit]
					b.disabled = state.reachable_stack(ids).size() <= 1
				else:
					b.disabled = true
			"combat":
				b.disabled = not (friendly and phase == GameState.Phase.COMBAT and not state.combat_targets_for(selected_unit).is_empty())
			"overrun":
				b.disabled = not (friendly and not state.overrun_targets_for(selected_unit).is_empty())
			"air":
				b.disabled = not (friendly and not state.air_targets(state.active_side).is_empty())


func _primary(text_value: String, action: String, enabled: bool = true) -> Button:
	var b := Button.new()
	b.text = text_value
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 30)
	b.add_theme_font_size_override("font_size", 10)
	b.add_theme_stylebox_override("normal", _style(C_AMBER, C_AMBER, 4))
	b.add_theme_stylebox_override("hover", _style(Color(0.94, 0.73, 0.38), Color(0.94, 0.73, 0.38), 4))
	b.add_theme_stylebox_override("pressed", _style(Color(0.72, 0.52, 0.22), C_AMBER, 4))
	b.add_theme_color_override("font_color", Color(0.09, 0.07, 0.04))
	b.disabled = not enabled
	b.pressed.connect(func(): action_pressed.emit(action))
	content.add_child(b)
	return b


func _secondary(text_value: String, action: String) -> Button:
	var b := Button.new()
	b.text = text_value
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 28)
	b.add_theme_font_size_override("font_size", 9)
	b.add_theme_stylebox_override("normal", _style(Color(0.12, 0.10, 0.08), Color(0.24, 0.19, 0.13), 4))
	b.add_theme_stylebox_override("hover", _style(Color(0.18, 0.15, 0.11), C_AMBER, 4))
	b.add_theme_color_override("font_color", C_MUTED)
	b.pressed.connect(func(): action_pressed.emit(action))
	content.add_child(b)
	return b


func _rebuild() -> void:
	if content == null:
		return
	_clear()
	if barrage_target != "":
		_rebuild_barrage()
		return
	if selected_hex == "":
		return

	var h = state.hexes.get(selected_hex, {})
	var terrain := "/".join(state.terrain_names(selected_hex))
	_header("堆叠 · %d" % selected_units.size(), "%s · %s" % [selected_hex, terrain])
	if selected_units.size() > 1:
		var tab := HBoxContainer.new()
		tab.add_theme_constant_override("separation", 8)
		content.add_child(tab)
		var n := _label("%d 个单位 · 整堆选中" % selected_units.size(), 8, C_AMBER, "bold")
		tab.add_child(n)
		var all := Button.new()
		all.text = "全选"
		all.focus_mode = Control.FOCUS_NONE
		all.flat = true
		all.custom_minimum_size = Vector2(30, 18)
		all.add_theme_font_size_override("font_size", 8)
		all.add_theme_color_override("font_color", C_MUTED)
		all.pressed.connect(func(): select_all_pressed.emit())
		tab.add_child(all)

	if not stack_expanded and selected_units.size() > 1:
		var strip := HBoxContainer.new()
		strip.add_theme_constant_override("separation", 4)
		content.add_child(strip)
		for uid in selected_units:
			var l := Label.new()
			l.text = "%d-%d" % [state.printed_attack(uid), state.printed_defense(uid)]
			l.custom_minimum_size = Vector2(34, 26)
			l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			l.add_theme_font_size_override("font_size", 8)
			l.add_theme_color_override("font_color", Color(0.96, 0.90, 0.80))
			var bs := _style(C_SOVIET if state.unit_side(uid) == "soviet" else C_AXIS,
				Color(0.57, 0.43, 0.26), 3)
			bs.content_margin_left = 2
			bs.content_margin_right = 2
			l.add_theme_stylebox_override("normal", bs)
			strip.add_child(l)
		var hint := _label("双击地图堆叠展开单兵 →", 8, C_DIM)
		hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		content.add_child(hint)
	else:
		for uid in selected_units:
			_unit_row(uid, selected_units.has(uid), false)

	var hint_text := _phase_hint()
	if hint_text != "":
		content.add_child(_label(hint_text, 8, C_DIM))

	_action_row()


func _rebuild_barrage() -> void:
	_header("炮击目标", "%s · %s" % [barrage_target, _target_label()])
	var tgt = state.hexes.get(barrage_target, {})
	var target_card := PanelContainer.new()
	target_card.add_theme_stylebox_override("panel", _style(C_PANEL2, C_LINE, 4))
	content.add_child(target_card)
	var tc := VBoxContainer.new()
	tc.add_theme_constant_override("separation", 1)
	target_card.add_child(tc)
	var defenders: Array = state.hex_units(barrage_target)
	tc.add_child(_label("%d 个单位 · D %.0f" % [defenders.size(), state.defense_strength(barrage_target)], 9, C_TEXT, "bold"))
	tc.add_child(_label("/".join(state.terrain_names(barrage_target)), 8, C_MUTED))
	content.add_child(_label("可炮击炮兵 · %d" % barrage_candidates.size(), 8, C_MUTED, "bold"))
	if barrage_candidates.is_empty():
		content.add_child(_label("没有可用的炮兵", 9, C_RED))
	else:
		for uid in barrage_candidates:
			_unit_row(uid, uid == barrage_unit, false)
		content.add_child(_label("选择炮兵，再按炮击结算", 8, C_DIM))
		_primary("炮击  →", "barrage", true)
		_secondary("取消", "cancel")


func _target_label() -> String:
	if state == null:
		return ""
	for uid in state.hex_units(barrage_target):
		if state.unit_side(uid) != state.active_side:
			return state.side_name(state.unit_side(uid))
	return "目标"


func _phase_hint() -> String:
	if state == null:
		return ""
	if state.phase == GameState.Phase.MOVEMENT or state.phase == GameState.Phase.EXPLOITATION:
		return "点移动 → 再点目标格；整堆会一起移动"
	if state.phase == GameState.Phase.BARRAGE or state.phase == GameState.Phase.PRE_BARRAGE:
		return "先点敌方目标，再选择可炮击炮兵"
	if state.phase == GameState.Phase.COMBAT:
		return "点战斗 → 再点相邻敌军"
	return ""


func set_context(hx: String, units: Array, primary: String, expanded: bool) -> void:
	selected_hex = hx
	selected_units = units.duplicate()
	selected_unit = primary
	stack_expanded = expanded
	barrage_target = ""
	barrage_candidates.clear()
	barrage_unit = ""
	_rebuild()


func set_barrage_target(target_hx: String, candidates: Array, chosen: String) -> void:
	barrage_target = target_hx
	barrage_candidates = candidates.duplicate()
	barrage_unit = chosen
	selected_hex = target_hx
	selected_units.clear()
	selected_unit = ""
	stack_expanded = false
	_rebuild()


func set_mode(value: String) -> void:
	mode = value


func refresh() -> void:
	_rebuild()
