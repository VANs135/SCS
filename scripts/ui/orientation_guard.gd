extends Control

## 竖屏遮罩：网页/触屏设备竖着拿时，896×414 的固定布局会被 expand 拉伸成
## “顶部一小条 + 下方大片背景”。这里盖一层全屏提示请玩家横屏；横屏后自动
## 隐藏，不参与任何规则与输入逻辑。

const C_BG := Color(0.043, 0.035, 0.027, 0.985)
const C_TEXT := Color(0.93, 0.89, 0.82)
const C_AMBER := Color(0.85, 0.64, 0.29)

var _title: Label
var _hint: Label


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	z_index = 1000
	visible = false

	var bg := ColorRect.new()
	bg.color = C_BG
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)

	_title = Label.new()
	_title.text = "请将设备横屏游玩"
	_title.add_theme_font_size_override("font_size", 48)
	_title.add_theme_color_override("font_color", C_TEXT)
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_title)

	_hint = Label.new()
	_hint.text = "本作按 896×414 横屏设计，旋转设备后即可继续"
	_hint.add_theme_font_size_override("font_size", 22)
	_hint.add_theme_color_override("font_color", C_AMBER)
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_hint)

	get_viewport().size_changed.connect(_update)
	_update()


func _update() -> void:
	var vp := get_viewport()
	if vp == null:
		return
	var sz := vp.get_visible_rect().size
	var touch_or_web := OS.has_feature("web") or DisplayServer.is_touchscreen_available()
	visible = touch_or_web and sz.x > 0.0 and sz.y > 0.0 and sz.x < sz.y
	if not visible:
		return
	var mid := sz.y * 0.5
	_title.position = Vector2(0.0, maxf(0.0, mid - 56.0))
	_title.size = Vector2(sz.x, 56.0)
	_hint.position = Vector2(0.0, maxf(0.0, mid + 8.0))
	_hint.size = Vector2(sz.x, 32.0)
