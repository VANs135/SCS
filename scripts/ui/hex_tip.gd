extends PanelContainer

## 盘面格号小窗：跟随鼠标，只显示 地名 + 格号 / 格号；不接收鼠标输入，不挡任何操作。

const FONT_SIZE := 10
const GAP := 5.0
const PAD_X := 8.0
const PAD_Y := 4.0
const BORDER := 1.0
const OFFSET := Vector2(12.0, 10.0)
const EDGE_MARGIN := 4.0

const BG_COLOR := Color(0.063, 0.102, 0.141, 0.96)
const BORDER_COLOR := Color(0.498, 0.639, 0.769, 0.92)
const NAME_COLOR := Color(0.949, 0.909, 0.835)
const COORD_COLOR := Color(0.949, 0.78, 0.361)

var _row: HBoxContainer
var _name_label: Label
var _coord_label: Label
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

	_row = HBoxContainer.new()
	_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_row.add_theme_constant_override("separation", int(GAP))
	add_child(_row)
	_name_label = _make_label(NAME_COLOR)
	_coord_label = _make_label(COORD_COLOR)
	_row.add_child(_name_label)
	_row.add_child(_coord_label)


func _make_label(color: Color) -> Label:
	var l := Label.new()
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_size_override("font_size", FONT_SIZE)
	l.add_theme_color_override("font_color", color)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	l.clip_text = false
	return l


func _refresh_size() -> void:
	var font := _coord_label.get_theme_font("font")
	var name_text := _name_label.text if _name_label.visible else ""
	var w_name := 0.0
	if name_text != "" and font != null:
		w_name = font.get_string_size(name_text, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE).x
	var w_coord := 0.0
	if font != null:
		w_coord = font.get_string_size(_coord_label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_SIZE).x
	var gap := GAP if name_text != "" else 0.0
	var line_h := 13.0
	if font != null:
		line_h = maxf(line_h, font.get_height(FONT_SIZE))
	_size_hint = Vector2(
		ceilf(w_name + gap + w_coord + PAD_X * 2.0 + BORDER * 2.0),
		ceilf(line_h + PAD_Y * 2.0 + BORDER * 2.0))
	custom_minimum_size = _size_hint
	size = _size_hint


## 设置小窗内容。place 为空时只显示格号。
func set_content(place: String, coord: String) -> void:
	_name_label.text = place
	_name_label.visible = place != ""
	_coord_label.text = coord
	_row.add_theme_constant_override("separation", int(GAP) if place != "" else 0)
	_refresh_size()


## 把小窗放到指针旁；靠右/靠下时翻到指针另一侧，始终留在屏幕内。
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