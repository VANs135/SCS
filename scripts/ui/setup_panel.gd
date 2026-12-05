class_name SetupPanel
extends PanelContainer

## SCS Set Up Notes panel. Mirrors the Smolensk setup drawer: every `w/i N`
## group starts on its printed anchor hex, the current side's groups are listed,
## and the map highlights the legal hexes for the selected counter. Counters are
## moved one at a time, never as a whole group.

signal group_selected(index: int)
signal unit_selected(uid: String)
signal confirm_pressed
signal auto_pressed

const C_BG := Color(0.098, 0.082, 0.063, 0.98)
const C_LINE := Color(0.267, 0.212, 0.133, 1.0)
const C_ACCENT := Color(0.486, 0.212, 0.137, 0.98)
const C_TEXT := Color(0.93, 0.89, 0.82, 1.0)
const C_MUTED := Color(0.60, 0.55, 0.46, 1.0)
const C_AMBER := Color(0.847, 0.639, 0.290, 1.0)
const C_LIME := Color(0.62, 0.90, 0.36, 1.0)
const C_PANEL := Color(0.129, 0.106, 0.082, 0.98)

var state
var title_label: Label
var hint_label: Label
var count_label: Label
var scroll: ScrollContainer
var list: VBoxContainer
var unit_picker: OptionButton
var auto_button: Button
var confirm_button: Button
var _row_buttons: Dictionary = {}


func setup(game_state) -> void:
	state = game_state
	name = "初设面板"
	custom_minimum_size = Vector2(336, 304)
	set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	position = Vector2(10, 52)
	mouse_filter = Control.MOUSE_FILTER_STOP

	var s := StyleBoxFlat.new()
	s.bg_color = C_BG
	s.border_width_left = 1
	s.border_width_right = 1
	s.border_width_top = 1
	s.border_width_bottom = 1
	s.border_color = C_LINE
	s.corner_radius_top_left = 7
	s.corner_radius_top_right = 7
	s.corner_radius_bottom_left = 7
	s.corner_radius_bottom_right = 7
	s.content_margin_left = 0
	s.content_margin_right = 0
	s.content_margin_top = 0
	s.content_margin_bottom = 0
	s.shadow_color = Color(0, 0, 0, 0.45)
	s.shadow_size = 8
	add_theme_stylebox_override("panel", s)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 0)
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(root)

	var header := PanelContainer.new()
	var hs := StyleBoxFlat.new()
	hs.bg_color = C_ACCENT
	hs.corner_radius_top_left = 7
	hs.corner_radius_top_right = 7
	hs.content_margin_left = 9
	hs.content_margin_right = 9
	hs.content_margin_top = 4
	hs.content_margin_bottom = 4
	header.add_theme_stylebox_override("panel", hs)
	root.add_child(header)

	var head_row := HBoxContainer.new()
	head_row.add_theme_constant_override("separation", 5)
	header.add_child(head_row)
	var star := _label("★", 11, C_AMBER)
	star.custom_minimum_size = Vector2(14, 0)
	head_row.add_child(star)
	title_label = _label("初设", 10, C_TEXT)
	head_row.add_child(title_label)
	count_label = _label("", 8, Color(0.96, 0.91, 0.82))
	count_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	head_row.add_child(count_label)

	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 4)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 8)
	margin.add_theme_constant_override("margin_right", 8)
	margin.add_theme_constant_override("margin_top", 5)
	margin.add_theme_constant_override("margin_bottom", 5)
	margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_child(body)
	root.add_child(margin)

	hint_label = _label("单位已在印刷锚格；点组 → 选单位 → 青柠格", 8, C_MUTED)
	body.add_child(hint_label)
	var note := _label("每个单位单独改放；不改也可确认", 8, C_LIME.darkened(0.15))
	body.add_child(note)

	scroll = ScrollContainer.new()
	scroll.name = "初设列表"
	scroll.custom_minimum_size = Vector2(0, 158)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.add_child(scroll)
	list = VBoxContainer.new()
	list.add_theme_constant_override("separation", 2)
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(list)

	var unit_row := HBoxContainer.new()
	unit_row.add_theme_constant_override("separation", 5)
	body.add_child(unit_row)
	var unit_label := _label("单位", 8, C_MUTED)
	unit_label.custom_minimum_size = Vector2(28, 0)
	unit_row.add_child(unit_label)
	unit_picker = OptionButton.new()
	unit_picker.name = "初设单位选择"
	unit_picker.custom_minimum_size = Vector2(0, 22)
	unit_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	unit_picker.add_theme_font_size_override("font_size", 8)
	unit_picker.add_theme_color_override("font_color", C_TEXT)
	unit_picker.add_theme_color_override("font_hover_color", C_AMBER)
	unit_picker.add_theme_color_override("font_disabled_color", C_MUTED)
	unit_row.add_child(unit_picker)
	unit_picker.item_selected.connect(func(i):
		if i >= 0:
			unit_selected.emit(str(unit_picker.get_item_metadata(i))))

	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 5)
	body.add_child(footer)
	auto_button = _button("自动散开本方", 24)
	auto_button.name = "自动初设按钮"
	auto_button.pressed.connect(func(): auto_pressed.emit())
	footer.add_child(auto_button)
	confirm_button = _button("确认初设  →", 24)
	confirm_button.name = "确认初设按钮"
	confirm_button.add_theme_stylebox_override("normal", _style(
		Color(0.18, 0.42, 0.24), Color(0.275, 0.573, 0.353), 5))
	confirm_button.add_theme_stylebox_override("hover", _style(
		Color(0.22, 0.52, 0.29), Color(0.32, 0.64, 0.40), 5))
	confirm_button.pressed.connect(func(): confirm_pressed.emit())
	footer.add_child(confirm_button)
	visible = false


func refresh() -> void:
	if state == null:
		return
	visible = bool(state.setup_active)
	if not visible:
		return
	title_label.text = "初设 · %s" % state.side_name(state.setup_side)
	var side := str(state.setup_side)
	var total: int = state.setup_group_count(side)
	var total_units: int = state.setup_unit_count(side)
	var moved_units: int = state.setup_moved_units(side)
	var left: int = state.setup_remaining_groups(side)
	count_label.text = "已调 %d/%d 单位" % [moved_units, total_units]
	if left > 0:
		hint_label.text = "%d 组锚格不可落，点组后选青柠格" % left
	else:
		var selected_uid := str(state.setup_selected_unit)
		var pick_count: int = state.setup_candidates(-1, selected_uid).size()
		hint_label.text = "点组 → 选单位 → 青柠格改放（%d 格）" % pick_count
	var keep_scroll := scroll.scroll_vertical
	for c in list.get_children():
		list.remove_child(c)
		c.queue_free()
	_row_buttons.clear()
	var first := true
	for group in state.setup_groups:
		if str(group.get("side", "")) != side:
			continue
		var idx := int(group.get("index", -1))
		var b := _button("", 24)
		b.name = "初设行_%d" % idx
		b.custom_minimum_size = Vector2(0, 24)
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		b.text = _row_text(group)
		b.tooltip_text = "锚格 %s，半径 %d；已在锚格的组可点选后在地图青柠色格改放" % [
			str(group.get("anchor_label", group.get("anchor_raw", ""))), int(group.get("radius", 0))]
		b.pressed.connect(func(): group_selected.emit(idx))
		if idx == int(state.setup_selected):
			b.add_theme_stylebox_override("normal", _style(
				Color(0.28, 0.24, 0.12, 1.0), C_AMBER, 4))
			b.add_theme_color_override("font_color", C_AMBER)
			if first:
				scroll.scroll_vertical = 0
		else:
			b.add_theme_stylebox_override("normal", _style(C_PANEL, C_LINE, 4))
			b.add_theme_color_override("font_color", C_TEXT)
		list.add_child(b)
		_row_buttons[idx] = b
		first = false
	if list.get_child_count() == 0:
		var done := _label("本方没有 w/i N 初设组。", 8, C_MUTED)
		list.add_child(done)
	scroll.scroll_vertical = keep_scroll
	_refresh_unit_picker()
	auto_button.disabled = total == 0
	confirm_button.disabled = left > 0
	confirm_button.text = "确认%s初设  →" % state.side_name(side) if left == 0 \
		else "还有 %d 组" % left


func _refresh_unit_picker() -> void:
	unit_picker.clear()
	var group: Dictionary = state.setup_selected_group()
	if group.is_empty():
		unit_picker.disabled = true
		return
	var ids: Array = group.get("unit_ids", [])
	var selected := str(state.setup_selected_unit)
	var selected_index := -1
	for i in ids.size():
		var uid := str(ids[i])
		unit_picker.add_item("%d/%d · %s" % [i + 1, ids.size(), state.unit_name(uid)])
		unit_picker.set_item_metadata(i, uid)
		unit_picker.set_item_tooltip(i, "%s · %s" % [uid, state.unit_name(uid)])
		if uid == selected:
			selected_index = i
	unit_picker.disabled = ids.is_empty()
	if selected_index >= 0:
		unit_picker.select(selected_index)


func _row_text(group: Dictionary) -> String:
	var n := int((group.get("unit_ids", []) as Array).size())
	var radius := int(group.get("radius", 0))
	var road := " · 沿路" if bool(group.get("on_road", false)) else ""
	var moved: int = state.setup_group_moved_units(group)
	var status := "锚格" if moved == 0 else "%d/%d 调" % [moved, n]
	return "%s · %s ±%d%s · %s" % [
		str(group.get("formation", "")),
		str(group.get("anchor_label", group.get("anchor_raw", ""))), radius, road, status]


func _label(text_value: String, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text_value
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.35))
	l.add_theme_constant_override("shadow_offset_x", 1)
	l.add_theme_constant_override("shadow_offset_y", 1)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return l


func _button(text_value: String, height: float) -> Button:
	var b := Button.new()
	b.text = text_value
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, height)
	b.add_theme_font_size_override("font_size", 8)
	b.add_theme_stylebox_override("normal", _style(C_PANEL, C_LINE, 5))
	b.add_theme_stylebox_override("hover", _style(
		Color(0.20, 0.16, 0.10, 1.0), C_AMBER, 5))
	b.add_theme_stylebox_override("pressed", _style(
		Color(0.15, 0.12, 0.08, 1.0), C_AMBER, 5))
	b.add_theme_stylebox_override("disabled", _style(
		Color(0.055, 0.047, 0.035, 0.72), Color(0.157, 0.129, 0.098, 1.0), 5))
	b.add_theme_color_override("font_color", C_TEXT)
	b.add_theme_color_override("font_disabled_color", Color(0.33, 0.30, 0.25))
	return b


func _style(bg: Color, border: Color, radius: int) -> StyleBoxFlat:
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
	s.content_margin_right = 5
	s.content_margin_top = 3
	s.content_margin_bottom = 3
	return s
