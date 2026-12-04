class_name ActionPanel
extends PanelContainer

signal action_pressed(action: String)
signal unit_pressed(uid: String)
signal fire_pressed

const C_BG := Color(0.098, 0.082, 0.063, 0.98)
const C_PANEL := Color(0.129, 0.106, 0.082, 0.98)
const C_PANEL2 := Color(0.110, 0.090, 0.070, 1.0)
const C_INSET := Color(0.070, 0.059, 0.043, 0.95)
const C_INSET_LINE := Color(0.231, 0.180, 0.133, 1.0)
const C_LINE := Color(0.267, 0.212, 0.133, 1.0)
const C_ACCENT := Color(0.486, 0.212, 0.137, 0.98)
const C_TEXT := Color(0.93, 0.89, 0.82, 1.0)
const C_MUTED := Color(0.60, 0.55, 0.46, 1.0)
const C_DIM := Color(0.42, 0.38, 0.32, 1.0)
const C_AMBER := Color(0.847, 0.639, 0.290, 1.0)
const C_RED := Color(0.718, 0.263, 0.180, 1.0)
const C_SOVIET := Color(0.63, 0.29, 0.22, 1.0)
const C_AXIS := Color(0.42, 0.44, 0.35, 1.0)

var state
var counter_textures: Dictionary = {}
var selected_hex := ""
var selected_units: Array = []
var selected_unit := ""
var stack_expanded := false
var barrage_target := ""
var barrage_candidates: Array = []
var barrage_unit := ""
var mode := "normal"
## 战斗阶段同时圈了几处堆叠；>1 时标题改成「N 处堆叠」。
var stack_groups := 1

var content: VBoxContainer
var body: VBoxContainer
var rows_box: VBoxContainer


func setup(game_state, counters: Dictionary = {}) -> void:
	state = game_state
	counter_textures = counters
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
	s.content_margin_left = 0
	s.content_margin_right = 0
	s.content_margin_top = 0
	s.content_margin_bottom = 6
	s.shadow_color = Color(0, 0, 0, 0.45)
	s.shadow_size = 8
	add_theme_stylebox_override("panel", s)
	mouse_filter = Control.MOUSE_FILTER_STOP

	content = VBoxContainer.new()
	content.add_theme_constant_override("separation", 0)
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(content)


func unit_rows() -> Array:
	var out := []
	if rows_box == null:
		return out
	for c in rows_box.get_children():
		if c is PanelContainer:
			out.append(c)
	return out


func _clear() -> void:
	for c in content.get_children():
		content.remove_child(c)
		c.queue_free()
	body = null
	rows_box = null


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
	var bar := PanelContainer.new()
	bar.name = "标题栏"
	var bs := StyleBoxFlat.new()
	bs.bg_color = C_ACCENT
	bs.corner_radius_top_left = 6
	bs.corner_radius_top_right = 6
	bs.content_margin_left = 9
	bs.content_margin_right = 4
	bs.content_margin_top = 3
	bs.content_margin_bottom = 3
	bar.add_theme_stylebox_override("panel", bs)
	content.add_child(bar)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 5)
	bar.add_child(row)
	var star := _label("★", 10, C_AMBER)
	star.custom_minimum_size = Vector2(13, 0)
	star.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	star.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	row.add_child(star)
	row.add_child(_label(title, 10, C_TEXT, "bold"))
	var close := Button.new()
	close.text = "×"
	close.focus_mode = Control.FOCUS_NONE
	close.flat = true
	close.custom_minimum_size = Vector2(18, 18)
	close.add_theme_font_size_override("font_size", 12)
	close.add_theme_color_override("font_color", Color(0.85, 0.78, 0.70))
	close.pressed.connect(func(): action_pressed.emit("cancel"))
	row.add_child(close)
	var line := ColorRect.new()
	line.color = C_LINE
	line.custom_minimum_size = Vector2(0, 1)
	content.add_child(line)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 8)
	margin.add_theme_constant_override("margin_right", 8)
	margin.add_theme_constant_override("margin_top", 6)
	margin.add_theme_constant_override("margin_bottom", 2)
	content.add_child(margin)
	body = VBoxContainer.new()
	body.add_theme_constant_override("separation", 5)
	margin.add_child(body)
	body.add_child(_label(subtitle, 8, C_MUTED))
	rows_box = null


func _counter_texture(uid: String) -> Texture2D:
	if state == null or state.unit_def(uid).is_empty():
		return null
	var def: Dictionary = state.unit_def(uid)
	if bool(state.unit_state.get(uid, {}).get("step_loss", false)):
		var back := str(def.get("back_image", "")).get_basename()
		if back != "" and counter_textures.has(back):
			return counter_textures[back] as Texture2D
	var front := str(def.get("image", "")).get_basename()
	return counter_textures.get(front, null) as Texture2D


func _add_counter_thumb(h: HBoxContainer, uid: String, side: String, selected: bool = false) -> void:
	var tex := _counter_texture(uid)
	if tex == null:
		var badge := Label.new()
		badge.text = "%d-%d" % [state.printed_attack(uid), state.printed_defense(uid)]
		badge.custom_minimum_size = Vector2(36, 36)
		badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		badge.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		badge.add_theme_font_size_override("font_size", 9)
		badge.add_theme_color_override("font_color", Color(0.97, 0.91, 0.80))
		var bs := _style(C_SOVIET if side == "soviet" else C_AXIS, Color(0.72, 0.56, 0.35), 3)
		bs.content_margin_left = 2
		bs.content_margin_right = 2
		badge.add_theme_stylebox_override("normal", bs)
		h.add_child(badge)
		return
	var frame := PanelContainer.new()
	frame.custom_minimum_size = Vector2(36, 36)
	frame.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var fs := _style(Color(0.06, 0.05, 0.04, 0.95), C_AMBER if selected else C_INSET_LINE, 3)
	fs.content_margin_left = 1
	fs.content_margin_right = 1
	fs.content_margin_top = 1
	fs.content_margin_bottom = 1
	frame.add_theme_stylebox_override("panel", fs)
	var pic := TextureRect.new()
	pic.texture = tex
	pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	pic.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.add_child(pic)
	h.add_child(frame)


func _ensure_inset() -> void:
	if rows_box != null:
		return
	var box := PanelContainer.new()
	box.name = "算子区"
	var s := StyleBoxFlat.new()
	s.bg_color = C_INSET
	s.border_width_left = 1
	s.border_width_right = 1
	s.border_width_top = 1
	s.border_width_bottom = 1
	s.border_color = C_INSET_LINE
	s.corner_radius_top_left = 5
	s.corner_radius_top_right = 5
	s.corner_radius_bottom_left = 5
	s.corner_radius_bottom_right = 5
	s.content_margin_left = 4
	s.content_margin_right = 4
	s.content_margin_top = 4
	s.content_margin_bottom = 4
	box.add_theme_stylebox_override("panel", s)
	body.add_child(box)
	rows_box = VBoxContainer.new()
	rows_box.add_theme_constant_override("separation", 2)
	box.add_child(rows_box)


func _row_style(selected: bool) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = Color(0.129, 0.106, 0.082, 0.98) if selected else Color(0.098, 0.082, 0.063, 0.90)
	if selected:
		s.border_width_left = 2
		s.border_color = C_AMBER
	s.corner_radius_top_left = 4
	s.corner_radius_top_right = 4
	s.corner_radius_bottom_left = 4
	s.corner_radius_bottom_right = 4
	s.content_margin_left = 4
	s.content_margin_right = 6
	s.content_margin_top = 2
	s.content_margin_bottom = 2
	return s


func _unit_row(uid: String, selected: bool, disabled: bool = false) -> void:
	_ensure_inset()
	var b := PanelContainer.new()
	b.name = "行"
	b.add_theme_stylebox_override("panel", _row_style(selected))
	b.custom_minimum_size = Vector2(0, 42)
	b.mouse_filter = Control.MOUSE_FILTER_STOP
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if not disabled else Control.CURSOR_ARROW
	if not disabled:
		b.gui_input.connect(func(e):
			if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT and e.pressed:
				unit_pressed.emit(uid))
	rows_box.add_child(b)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 7)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(h)
	var side := str(state.unit_side(uid))
	_add_counter_thumb(h, uid, side, selected)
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
	if stack_groups > 1:
		_header("%d 处堆叠 · %d" % [stack_groups, selected_units.size()], "共同相邻目标")
	else:
		_header("堆叠 · %d" % selected_units.size(), "%s · %s" % [selected_hex, terrain])
	for uid in selected_units:
		_unit_row(uid, selected_units.has(uid), false)
	reset_size()


func _rebuild_barrage() -> void:
	_header("炮击目标", "%s · %s" % [barrage_target, _target_label()])
	var tgt = state.hexes.get(barrage_target, {})
	var target_card := PanelContainer.new()
	target_card.add_theme_stylebox_override("panel", _style(C_PANEL, C_LINE, 4))
	body.add_child(target_card)
	var tc := VBoxContainer.new()
	tc.add_theme_constant_override("separation", 1)
	target_card.add_child(tc)
	var defenders: Array = state.hex_units(barrage_target)
	tc.add_child(_label("%d 个单位 · D %.0f" % [defenders.size(), state.defense_strength(barrage_target)], 9, C_TEXT, "bold"))
	tc.add_child(_label("/".join(state.terrain_names(barrage_target)), 8, C_MUTED))
	body.add_child(_label("可炮击炮兵 · %d" % barrage_candidates.size(), 8, C_MUTED, "bold"))
	if barrage_candidates.is_empty():
		body.add_child(_label("没有可用的炮兵", 9, C_RED))
	else:
		for uid in barrage_candidates:
			_unit_row(uid, uid == barrage_unit, false)
	_fire_button(barrage_unit != "")
	reset_size()


## The selected artillery only arms the shot; this button fires it. Keeping the
## two steps apart lets a stack fire several guns at the same target in a row.
func _fire_button(enabled: bool) -> void:
	var b := Button.new()
	b.name = "炮击按钮"
	b.text = "炮击  →" if enabled else "先选炮兵"
	b.disabled = not enabled
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 28)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_theme_font_size_override("font_size", 9)
	b.add_theme_stylebox_override("normal", _style(C_ACCENT, Color(0.694, 0.329, 0.227), 6))
	b.add_theme_stylebox_override("hover", _style(Color(0.56, 0.25, 0.16), Color(0.76, 0.38, 0.26), 6))
	b.add_theme_stylebox_override("pressed", _style(Color(0.40, 0.17, 0.11), Color(0.694, 0.329, 0.227), 6))
	b.add_theme_stylebox_override("disabled", _style(Color(0.14, 0.12, 0.10), C_INSET_LINE, 6))
	b.add_theme_color_override("font_color", Color(0.95, 0.91, 0.85))
	b.add_theme_color_override("font_disabled_color", C_DIM)
	b.pressed.connect(func(): fire_pressed.emit())
	body.add_child(b)


func _target_label() -> String:
	if state == null:
		return ""
	for uid in state.hex_units(barrage_target):
		if state.unit_side(uid) != state.active_side:
			return state.side_name(state.unit_side(uid))
	return "目标"


func set_context(hx: String, units: Array, primary: String, expanded: bool, groups := 1) -> void:
	selected_hex = hx
	selected_units = units.duplicate()
	selected_unit = primary
	stack_expanded = expanded
	stack_groups = maxi(1, groups)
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
