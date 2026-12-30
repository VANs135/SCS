extends PanelContainer

## 盘面格号小窗：第一行 格号 + 地名，第二行 该格对攻方最不利的地形名；
## 点击格子弹出、倒计时收起；不接收鼠标输入，不挡任何操作。只显示文字，不写修正数值。

const FONT_SIZE := 10
const TERRAIN_FONT_SIZE := 9
const GAP := 4.0
const PAD_X := 6.0
const PAD_Y := 3.0
const ROW_GAP := 1
const BORDER := 1.0
const OFFSET := Vector2(12.0, 10.0)
const EDGE_MARGIN := 4.0

const BG_COLOR := Color(0.063, 0.102, 0.141, 0.96)
const BORDER_COLOR := Color(0.498, 0.639, 0.769, 0.92)
const NAME_COLOR := Color(0.949, 0.909, 0.835)
const COORD_COLOR := Color(0.949, 0.78, 0.361)
const TERRAIN_COLOR := Color(0.702, 0.769, 0.851)

var _box: VBoxContainer
var _row: HBoxContainer
var _coord_label: Label
var _name_label: Label
var _terrain_label: Label
var _size_hint := Vector2.ZERO


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	mouse_force_pass_scroll_events = false
	var sb := StyleBoxFlat.new()
	sb.bg_color = BG_COLOR
	sb.border_color = BORDER_COLOR
	sb.set_border_width_all(int(BORDER))
	sb.set_corner_radius_all(4)
	sb.content_margin_left = PAD_X - BORDER
	sb.content_margin_right = PAD_X - BORDER
	sb.content_margin_top = PAD_Y - BORDER
	sb.content_margin_bottom = PAD_Y - BORDER
	sb.shadow_color = Color(0.0, 0.0, 0.0, 0.38)
	sb.shadow_size = 2
	sb.shadow_offset = Vector2(0.0, 1.0)
	add_theme_stylebox_override("panel", sb)

	_box = VBoxContainer.new()
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.add_theme_constant_override("separation", ROW_GAP)
	add_child(_box)

	_row = HBoxContainer.new()
	_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_row.add_theme_constant_override("separation", int(GAP))
	_box.add_child(_row)
	_coord_label = _make_label(COORD_COLOR, FONT_SIZE)
	_name_label = _make_label(NAME_COLOR, FONT_SIZE)
	_row.add_child(_coord_label)
	_row.add_child(_name_label)
	_terrain_label = _make_label(TERRAIN_COLOR, TERRAIN_FONT_SIZE)
	_box.add_child(_terrain_label)


func _make_label(color: Color, size_px: int) -> Label:
	var l := Label.new()
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", size_px)
	l.add_theme_color_override("font_color", color)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	l.clip_text = false
	return l


func _refresh_size() -> void:
	var font := _coord_label.get_theme_font("font")
	var w_coord := 0.0
	var line_h := 13.0
	if font != null:
		w_coord = font.get_string_size(_coord_label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE).x
		line_h = maxf(line_h, font.get_height(FONT_SIZE))
	var name_text := _name_label.text if _name_label.visible else ""
	var w_line := w_coord
	if name_text != "" and font != null:
		w_line += GAP + font.get_string_size(name_text, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE).x
	var h := line_h
	if _terrain_label.visible:
		var terrain_h := 12.0
		if font != null:
			terrain_h = maxf(terrain_h, font.get_height(TERRAIN_FONT_SIZE))
			w_line = maxf(w_line, font.get_string_size(_terrain_label.text,
				HORIZONTAL_ALIGNMENT_LEFT, -1, TERRAIN_FONT_SIZE).x)
		h += ROW_GAP + terrain_h
	_size_hint = Vector2(
		ceilf(w_line + PAD_X * 2.0 + BORDER * 2.0),
		ceilf(h + PAD_Y * 2.0 + BORDER * 2.0))
	custom_minimum_size = _size_hint
	size = _size_hint


## 设置小窗内容：第一行 格号 + 地名（地名可为空），第二行 最不利地形名（可为空）。
func set_content(coord: String, place: String, terrain: String) -> void:
	_coord_label.text = coord
	_name_label.text = place
	_name_label.visible = place != ""
	_row.add_theme_constant_override("separation", int(GAP) if place != "" else 0)
	_terrain_label.text = terrain
	_terrain_label.visible = terrain != ""
	_refresh_size()


## 把小窗放到锚点旁；靠右/靠下时翻到锚点另一侧，始终留在屏幕内。
func place_near(anchor: Vector2, bounds: Vector2) -> void:
	var w := maxf(size.x, _size_hint.x)
	var h := maxf(size.y, _size_hint.y)
	if w <= 0.0 or h <= 0.0:
		w = _size_hint.x
		h = _size_hint.y
	var x := anchor.x + OFFSET.x
	var y := anchor.y + OFFSET.y
	if x + w > bounds.x - EDGE_MARGIN:
		x = anchor.x - OFFSET.x - w
	if y + h > bounds.y - EDGE_MARGIN:
		y = anchor.y - OFFSET.y - h
	x = clampf(x, EDGE_MARGIN, maxf(EDGE_MARGIN, bounds.x - w - EDGE_MARGIN))
	y = clampf(y, EDGE_MARGIN, maxf(EDGE_MARGIN, bounds.y - h - EDGE_MARGIN))
	position = Vector2(roundf(x), roundf(y))
