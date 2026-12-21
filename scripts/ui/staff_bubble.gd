extends PanelContainer

## 参谋窗气泡卡片：面板、阴影和右侧尖角在同一个 CanvasItem 中绘制，
## 避免尖角由父节点另画一层而被面板或阴影盖住。

const INK := Color("#201c17")
const EDGE := Color("#ac8750")
const PAD := 10.0
const TAIL_LEN := 10.0
const TAIL_HALF := 7.0
const TAIL_DROP := 2.0
var _tail_from_bottom := 92.0
var _body := StyleBoxFlat.new()


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_force_pass_scroll_events = false
	var pad := StyleBoxEmpty.new()
	pad.content_margin_left = PAD
	pad.content_margin_right = PAD
	pad.content_margin_top = PAD
	pad.content_margin_bottom = PAD
	add_theme_stylebox_override("panel", pad)
	_body.bg_color = INK
	_body.border_color = EDGE
	_body.set_border_width_all(1)
	_body.set_corner_radius_all(9)
	_body.shadow_color = Color("#00000066")
	_body.shadow_size = 5
	_body.shadow_offset = Vector2(0, 2)
	resized.connect(queue_redraw)


## 尖角中心距卡片底边的高度；随立绘高度调整，指向人物上身。
func set_tail_from_bottom(value: float) -> void:
	var next := clampf(value, TAIL_HALF + 8.0, maxf(TAIL_HALF + 8.0, size.y - TAIL_HALF - 8.0))
	if is_equal_approx(next, _tail_from_bottom):
		return
	_tail_from_bottom = next
	queue_redraw()


func _draw() -> void:
	var w := size.x
	var h := size.y
	if w <= 0.0 or h <= 0.0:
		return
	var cy := clampf(h - _tail_from_bottom, TAIL_HALF + 4.0, maxf(TAIL_HALF + 4.0, h - TAIL_HALF - 4.0))
	# 尖角阴影与气泡统一向右下偏移，之后画整块面板及阴影。
	draw_colored_polygon(PackedVector2Array([
		Vector2(w - 2.0, cy - TAIL_HALF + TAIL_DROP),
		Vector2(w + TAIL_LEN + 1.0, cy + TAIL_DROP + TAIL_DROP),
		Vector2(w - 2.0, cy + TAIL_HALF + TAIL_DROP),
	]), Color("#00000040"))
	draw_style_box(_body, Rect2(Vector2.ZERO, size))
	var base_x := w - 2.0
	var edge_x := w - 0.5
	var tip := Vector2(w + TAIL_LEN, cy + TAIL_DROP)
	# 填充与面板同色，压住右侧描边开口；再沿上/尖端/下补一条描边。
	draw_colored_polygon(PackedVector2Array([
		Vector2(base_x, cy - TAIL_HALF),
		tip,
		Vector2(base_x, cy + TAIL_HALF - 1.0),
	]), INK)
	draw_polyline(PackedVector2Array([
		Vector2(edge_x, cy - TAIL_HALF),
		tip,
		Vector2(edge_x, cy + TAIL_HALF - 1.0),
	]), EDGE, 1.0, true)