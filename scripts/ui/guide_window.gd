extends Control

## Shared overlay for the operations guide and the detailed victory window.
## Sections can include links back to the board or a confirmation action.

signal closed

const Manual = preload("res://scripts/core/operation_manual.gd")
const Links = preload("res://scripts/ui/location_links.gd")
const LocationText = preload("res://scripts/ui/location_text.gd")

const C_TEXT := Color(0.93, 0.89, 0.82)
const C_MUTED := Color(0.60, 0.55, 0.46)
const C_DIM := Color(0.435, 0.392, 0.329)
const C_AMBER := Color(0.85, 0.64, 0.29)
const C_LINE := Color(0.267, 0.212, 0.133)

var _built := false
var _title_label: Label
var _subtitle_label: Label
var _body: VBoxContainer
var _scroll: ScrollContainer
var _close_button: Button
var _card: PanelContainer
var _fit_rev := 0
var _links := Links.new()
var _link_state: GameState
var _link_handler: Callable


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	z_index = 120
	set_process_unhandled_input(true)
	visible = false
	_build()


func _build() -> void:
	if _built:
		return
	_built = true

	var dim := ColorRect.new()
	dim.color = Color(0.020, 0.016, 0.012, 0.74)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.gui_input.connect(_on_dim_input)
	add_child(dim)

	var card := PanelContainer.new()
	card.anchor_left = 0.5
	card.anchor_right = 0.5
	card.anchor_top = 0.5
	card.anchor_bottom = 0.5
	card.offset_left = -380
	card.offset_right = 380
	card.offset_top = -176
	card.offset_bottom = 176
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	var card_style := StyleBoxFlat.new()
	card_style.bg_color = Color(0.082, 0.068, 0.052, 0.985)
	card_style.border_width_left = 1
	card_style.border_width_right = 1
	card_style.border_width_top = 1
	card_style.border_width_bottom = 1
	card_style.border_color = Color(0.38, 0.30, 0.20)
	card_style.corner_radius_top_left = 8
	card_style.corner_radius_top_right = 8
	card_style.corner_radius_bottom_left = 8
	card_style.corner_radius_bottom_right = 8
	card.add_theme_stylebox_override("panel", card_style)
	_card = card
	add_child(card)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 16)
	margin.add_theme_constant_override("margin_right", 16)
	margin.add_theme_constant_override("margin_top", 12)
	margin.add_theme_constant_override("margin_bottom", 12)
	card.add_child(margin)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 7)
	margin.add_child(root)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 8)
	root.add_child(head)

	var title_box := VBoxContainer.new()
	title_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_box.add_theme_constant_override("separation", 0)
	head.add_child(title_box)

	_title_label = Label.new()
	_title_label.add_theme_font_size_override("font_size", 14)
	_title_label.add_theme_color_override("font_color", C_AMBER)
	title_box.add_child(_title_label)

	_subtitle_label = Label.new()
	_subtitle_label.add_theme_font_size_override("font_size", 8.5)
	_subtitle_label.add_theme_color_override("font_color", C_MUTED)
	title_box.add_child(_subtitle_label)

	_close_button = Button.new()
	_close_button.text = "关闭"
	_close_button.focus_mode = Control.FOCUS_NONE
	_close_button.flat = true
	_close_button.custom_minimum_size = Vector2(44, 24)
	_close_button.add_theme_font_size_override("font_size", 9)
	_close_button.add_theme_color_override("font_color", C_TEXT)
	_close_button.add_theme_color_override("font_hover_color", Color(1.0, 0.96, 0.88))
	_close_button.pressed.connect(close)
	head.add_child(_close_button)

	var rule := ColorRect.new()
	rule.color = C_LINE
	rule.custom_minimum_size = Vector2(0, 1)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(rule)

	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_scroll.mouse_filter = Control.MOUSE_FILTER_PASS
	root.add_child(_scroll)

	_body = VBoxContainer.new()
	_body.custom_minimum_size = Vector2(716, 0)
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", 2)
	_scroll.add_child(_body)


func open_general() -> void:
	var g := Manual.general()
	open_sections(str(g.get("title", "操作说明")), str(g.get("subtitle", "")),
		g.get("sections", []), str(g.get("intro", "")))


func open_work(work_id: String, include_general: bool = true, fallback_name: String = "") -> void:
	var w := Manual.work(work_id)
	var name := Manual.work_title(work_id, fallback_name)
	var sections: Array = []
	var intro := ""
	if include_general:
		var g := Manual.general()
		intro = str(g.get("intro", ""))
		for s in g.get("sections", []):
			sections.append(s)
		if not w.is_empty():
			sections.append({"title": "本作操作 · " + name, "items": []})
	for s in w.get("sections", []):
		sections.append(s)
	var title := "操作说明"
	if name != "":
		title += " · " + name
	var subtitle := str(w.get("subtitle", ""))
	if subtitle == "":
		subtitle = "通用操作" + (" + 本作操作" if not w.is_empty() else "")
	open_sections(title, subtitle, sections, intro)


func open_sections(title: String, subtitle: String, sections: Array, intro: String = "",
		link_state: GameState = null, link_handler := Callable()) -> void:
	if not _built:
		_build()
	_link_state = link_state
	_link_handler = link_handler
	_title_label.text = title
	_subtitle_label.text = subtitle
	_clear_body()
	if intro != "":
		_add_wrapped(intro, 9.0, C_MUTED, 4)
	for section in sections:
		if not section is Dictionary:
			continue
		var sec_title := str(section.get("title", ""))
		var items = section.get("items", [])
		if sec_title != "":
			_add_heading(sec_title)
		if items is Array:
			for item in items:
				if str(item).strip_edges() != "":
					_add_wrapped("· " + str(item), 9.2, C_TEXT, 0)
		elif items is String and str(items).strip_edges() != "":
			_add_wrapped("· " + str(items), 9.2, C_TEXT, 0)
		if not section.get("actions", []).is_empty():
			_add_actions(section.actions)
		if section.get("content") is Control:
			_body.add_child(section.content)
	visible = true
	_scroll.scroll_vertical = 0
	call_deferred("_fit_height")
	call_deferred("_reset_scroll")


func _add_actions(actions: Array) -> void:
	var row := HFlowContainer.new()
	row.add_theme_constant_override("h_separation", 4)
	row.add_theme_constant_override("v_separation", 3)
	_body.add_child(row)
	for item in actions:
		var b := Button.new()
		b.text = item.text
		b.focus_mode = Control.FOCUS_NONE
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.add_theme_font_size_override("font_size", 10)
		var tint: Color = item.get("tint", C_TEXT)
		b.add_theme_color_override("font_color", tint)
		b.add_theme_color_override("font_hover_color", Color.WHITE)
		var style := StyleBoxFlat.new()
		style.bg_color = C_LINE
		style.border_color = Color(tint, 0.48)
		style.set_border_width_all(1)
		style.set_corner_radius_all(4)
		style.content_margin_left = 7
		style.content_margin_right = 7
		style.content_margin_top = 4
		style.content_margin_bottom = 4
		b.add_theme_stylebox_override("normal", style)
		var hover := style.duplicate() as StyleBoxFlat
		hover.bg_color = C_LINE.lightened(0.14)
		b.add_theme_stylebox_override("hover", hover)
		b.pressed.connect(_activate.bind(item.callback))
		row.add_child(b)


func _activate(callback: Callable) -> void:
	if not visible:
		return
	close()
	if callback.is_valid():
		callback.call()


func close() -> void:
	if not visible:
		return
	visible = false
	closed.emit()


func _reset_scroll() -> void:
	if _scroll != null:
		_scroll.scroll_vertical = 0


func _fit_height() -> void:
	## Short windows (a single victory condition) should not inherit the manual's
	## full 352px height and leave a blank slab over the map.
	_fit_rev += 1
	var rev := _fit_rev
	await get_tree().process_frame
	await get_tree().process_frame
	if rev != _fit_rev or not visible or _card == null:
		return
	var content_h := _body.get_combined_minimum_size().y
	var target := clampf(content_h + 86.0, 196.0, 352.0)
	_card.offset_top = -target * 0.5
	_card.offset_bottom = target * 0.5


func _clear_body() -> void:
	for c in _body.get_children():
		_body.remove_child(c)
		c.queue_free()


func _add_heading(text: String) -> void:
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, 3)
	_body.add_child(spacer)
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 11)
	label.add_theme_color_override("font_color", C_AMBER)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_child(label)


func _add_wrapped(text: String, font_size: float, color: Color, top_pad: int) -> void:
	if top_pad > 0:
		var pad := Control.new()
		pad.custom_minimum_size = Vector2(0, top_pad)
		_body.add_child(pad)
	if _link_state != null and _link_handler.is_valid():
		var linked := LocationText.new()
		linked.configure(_links, func(): return _link_state, color, int(round(font_size)), _link_clicked)
		linked.text = text
		_body.add_child(linked)
		return
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	label.add_theme_constant_override("line_spacing", 2)
	_body.add_child(label)


func has_location_links() -> bool:
	for child in _body.get_children():
		if child is LocationText and "[url=" in child._label.text:
			return true
	return false


func append_subtitle_hint(hint: String) -> void:
	if _subtitle_label == null or hint == "":
		return
	if not _subtitle_label.text.contains(hint):
		_subtitle_label.text += " · " + hint


func _link_clicked(hex: String) -> void:
	if not visible:
		return
	close()
	if _link_handler.is_valid():
		_link_handler.call(hex)


func _on_dim_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
			close()
			accept_event()


func _unhandled_input(event: InputEvent) -> void:
	if visible and event.is_action_pressed("ui_cancel"):
		close()
		get_viewport().set_input_as_handled()
