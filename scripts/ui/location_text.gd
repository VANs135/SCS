extends VBoxContainer

## 像 Label 一样用 .text 读写纯文本，内部用 RichTextLabel 渲染参谋/AI 文本里的
## 格号、地名和单位番号链接；点击后把真实 hex ID 或 unit:<uid> 交给回调定位。
const Links = preload("res://scripts/ui/location_links.gd")

var _plain := ""
var _label: RichTextLabel
var _links: Links
var _state_provider: Callable
var _on_click: Callable


func _init() -> void:
	add_theme_constant_override("separation", 0)
	mouse_filter = Control.MOUSE_FILTER_PASS
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_label = RichTextLabel.new()
	_label.bbcode_enabled = true
	_label.fit_content = true
	_label.scroll_active = false
	_label.selection_enabled = false
	_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_label.mouse_filter = Control.MOUSE_FILTER_STOP
	_label.mouse_force_pass_scroll_events = true
	_label.meta_underlined = true
	_label.meta_clicked.connect(_clicked)
	_label.meta_hover_started.connect(func(_meta):
		_label.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND)
	_label.meta_hover_ended.connect(func(_meta):
		_label.mouse_default_cursor_shape = Control.CURSOR_ARROW)
	add_child(_label)


var text: String:
	get:
		return _plain
	set(value):
		_plain = value
		_apply()


func configure(links: Links, state_provider: Callable, tint: Color, point: int, on_click: Callable) -> void:
	_links = links
	_state_provider = state_provider
	_on_click = on_click
	for name in ["normal_font_size", "bold_font_size", "italics_font_size",
			"bold_italics_font_size", "mono_font_size"]:
		_label.add_theme_font_size_override(name, point)
	_label.add_theme_color_override("default_color", tint)
	_apply()


func _apply() -> void:
	if _label == null:
		return
	var s: GameState = null
	if _state_provider.is_valid():
		var got = _state_provider.call()
		if got is GameState:
			s = got
	if _links != null and s != null:
		_links.sync(s)
		var code := _links.bbcode(_plain)
		_label.text = code
		_label.tooltip_text = "点击带下划线的格号、地名或番号可定位" if "[url=" in code else ""
	else:
		_label.text = _plain.replace("[", "[lb]")
		_label.tooltip_text = ""


func _clicked(meta) -> void:
	var tag := str(meta)
	if tag.begins_with("hex:") and _on_click.is_valid():
		_on_click.call(tag.trim_prefix("hex:"))
	elif tag.begins_with("unit:") and _on_click.is_valid():
		_on_click.call(tag)