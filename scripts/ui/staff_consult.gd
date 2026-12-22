extends VBoxContainer

## 发送前展示全部备选军情。只在本人点击按钮后请求一次，不自动重试。
const Service = preload("res://scripts/ai/deepseek_staff.gd")
const Staff = preload("res://scripts/ai/ai_staff.gd")
const Links = preload("res://scripts/ui/location_links.gd")
const LocationText = preload("res://scripts/ui/location_text.gd")
const AMBER := Color("#ffcf71")
const MINT := Color("#97dbc1")
const SAND := Color("#ddc7a8")
var _service: Service
var _events: Array
var _current: Callable
var _locate: Callable
var _draft: Callable
var _plan: Button
var _http: HTTPRequest
var _intent: LineEdit
var _key: LineEdit
var _status: Label
var _answer: LocationText
var _links := Links.new()
var _state: GameState
var _send: Button
var _forget: Button
var _focus: Button
var _pick := -1
var _busy := false


func _line(text: String, tint: Color) -> Label:
	var line := Label.new()
	line.text = text
	line.add_theme_font_size_override("font_size", 10)
	line.add_theme_color_override("font_color", tint)
	line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(line)
	return line


func _link_line(text: String, tint: Color) -> LocationText:
	var line := LocationText.new()
	line.configure(_links, func(): return _state, tint, 10, _focus_from_text)
	line.text = text
	add_child(line)
	return line


func _focus_from_text(hex: String) -> void:
	if not _locate.is_valid():
		return
	if hex.begins_with("unit:"):
		_locate.call(hex.trim_prefix("unit:"), "")
	else:
		_locate.call("", hex)


func _input_field(prompt: String, secret := false) -> LineEdit:
	var field := LineEdit.new()
	field.placeholder_text = prompt
	field.secret = secret
	field.max_length = 256 if secret else 160
	field.add_theme_font_size_override("font_size", 11)
	field.custom_minimum_size.y = 24
	field.clear_button_enabled = true
	field.context_menu_enabled = not secret
	add_child(field)
	return field


func _button(row: HBoxContainer, text: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.add_theme_font_size_override("font_size", 10)
	b.add_theme_color_override("font_color", AMBER)
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(84, 24)
	b.pressed.connect(action)
	row.add_child(b)
	return b


func setup(service: Service, events: Array, current: Callable, locate: Callable, draft := Callable(), state: GameState = null) -> void:
	_service = service
	_events = events
	_current = current
	_locate = locate
	_draft = draft
	_state = state
	add_theme_constant_override("separation", 5)
	_http = HTTPRequest.new()
	add_child(_http)
	_http.request_completed.connect(_completed)
	if _service.site_managed():
		_line("点击发送后，本站将以下军情、您的意图和本局此前研判摘要交给 DeepSeek 研判。请勿填写个人信息或密钥。", AMBER)
	else:
		_line("仅在点击发送时，将以下军情、您的意图和本局此前研判摘要发往 DeepSeek 官方 API，按账户用量计费。", AMBER)
	for i in events.size():
		_link_line("%d.  %s" % [i + 1, Staff.reply(events[i])], SAND)
	_intent = _input_field("指挥官意图（选填）    例如  优先保全掷弹兵，哪件事最急？")
	if not _service.site_managed():
		_key = _input_field("DeepSeek API Key（仅本局使用，留空可读取 DEEPSEEK_API_KEY）", true)
	var row := HBoxContainer.new()
	add_child(row)
	_send = _button(row, "发送咨询", _request)
	if _key != null:
		_forget = _button(row, "清除本局密钥", _forget_key)
	_focus = _button(row, "定位建议目标", _show_target)
	_focus.hide()
	if _draft.is_valid():
		_plan = _button(row, "据此拟案", _show_plans)
		_plan.hide()
	_status = _line("", SAND)
	_answer = _link_line("", MINT)
	if _key != null:
		_forget_key(false)
	else:
		_status.text = "由站点提供咨询额度。您可以直接发送，也可以继续使用本地军情。"
	visibility_changed.connect(_on_visibility)


func _forget_key(clear := true) -> void:
	if clear:
		_service.clear_key()
	_key.clear()
	_key.visible = not _service.has_key()
	_forget.visible = _service.has_session_key()
	_status.text = "已使用本局密钥。" if _forget.visible else (
		"将使用%s。" % _service.key_source() if _service.has_key() else "密钥只用于身份验证，不写入存档和战报。")


func _on_visibility() -> void:
	if not is_visible_in_tree():
		_busy = false
		_http.cancel_request()
		if _key != null:
			_key.clear()
		_intent.clear()


func _request() -> void:
	if _busy or not is_visible_in_tree():
		return
	if not _current.call():
		_status.text = "局面已变化，请重新打开参谋室。"
		return
	_focus.hide()
	_pick = -1
	if _plan != null:
		_plan.hide()
	_answer.text = ""
	var error := _service.send(_http, _key.text if _key != null else "", _intent.text, _events)
	if error != "":
		_status.text = error
		return
	if _key != null:
		_key.clear()
		_key.hide()
	_busy = true
	_intent.editable = false
	_send.disabled = true
	if _forget != null:
		_forget.hide()
	_status.text = "参谋正在研判。关闭窗口可停止等待。"


func _completed(result: int, status: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	if not _busy or not is_visible_in_tree():
		return
	_busy = false
	_send.disabled = false
	_intent.editable = true
	if _forget != null:
		_forget.visible = _service.has_session_key()
	if not _current.call():
		_status.text = "局面已变化，本次建议已失效。"
		_send.disabled = true
		return
	var reply := _service.receive(result, status, body, _events)
	if reply.has("error"):
		if status == 401 and _key != null:
			_service.clear_key()
			_forget.hide()
			_key.show()
		_status.text = reply.error
		return
	_pick = reply.index
	_status.text = "参谋建议优先处理第 %d 项" % (_pick + 1)
	if reply.fallback:
		_status.text += "  ·  已使用本地军情表述"
	_answer.text = reply.brief
	_focus.show()
	if _plan != null:
		_plan.show()


func _show_plans() -> void:
	if _pick < 0 or not _current.call():
		_status.text = "局面已变化，请重新打开参谋室。"
		return
	_draft.call(_events[_pick])


func _show_target() -> void:
	if _pick >= 0 and _current.call():
		var e: Dictionary = _events[_pick]
		_locate.call(str(e.get("uid", "")), str(e.get("hex", "")))
