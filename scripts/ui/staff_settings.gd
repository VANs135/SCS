extends VBoxContainer

const Service = preload("res://scripts/ai/deepseek_staff.gd")
const EXAMPLE := [{"kind":"march", "aim":"advance", "at":"E40.20", "destination":"E41.20", "count":1, "caution":false}]
const GOLD := Color("#efcb85")
const MINT := Color("#a3dbbc")
const WARN := Color("#ffb390")
var client: Service
var field := LineEdit.new()
var summary := Label.new()
var status := Label.new()
var save_button: Button
var delete_button: Button
var test_button: Button
var _http: HTTPRequest
var _deleting := false


static func open(window, service := Service.new()) -> void:
	if service.site_managed() or not Service.Store.supported():
		return
	var panel := new()
	panel.setup(service)
	window.open_sections("参谋 API 设置", "本机  ·  DeepSeek Flash  ·  api.deepseek.com", [{"content": panel}])


func _label(line: Label, text: String, color: Color) -> void:
	line.text = text
	line.add_theme_font_size_override("font_size", 11)
	line.add_theme_color_override("font_color", color)
	line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(line)


func _button(row: Control, title: String, cb: Callable, color: Color) -> Button:
	var b := Button.new()
	b.text = title
	b.custom_minimum_size = Vector2(105, 28)
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.add_theme_font_size_override("font_size", 11)
	b.add_theme_color_override("font_color", color)
	b.pressed.connect(cb)
	row.add_child(b)
	return b


func setup(service: Service) -> void:
	name = "StaffSettings"
	client = service
	add_theme_constant_override("separation", 9)
	_label(summary, "", GOLD)
	field.placeholder_text = "粘贴 DeepSeek API Key，再点保存"
	field.secret = true
	field.max_length = 512
	field.context_menu_enabled = false
	field.custom_minimum_size.y = 30
	field.add_theme_font_size_override("font_size", 12)
	add_child(field)
	_label(Label.new(), "密钥由当前 Windows 用户加密保存，四作共用。保存不会联网。测试会向 DeepSeek 发送一条虚构行军指令，按账户用量计费。", Color("#deceb7"))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	add_child(row)
	save_button = _button(row, "保存到本机", _save, MINT)
	test_button = _button(row, "测试连接", _test, GOLD)
	delete_button = _button(row, "删除本机密钥", _delete, WARN)
	_label(status, "", MINT)
	field.text_changed.connect(func(_v): _reset_buttons())
	visibility_changed.connect(_on_visibility)
	_reset_buttons()


func _reset_buttons() -> void:
	_deleting = false
	delete_button.text = "删除本机密钥"
	var source := client.key_source()
	summary.text = "DeepSeek API Key  ·  " + ("尚未配置" if source == "" else "当前使用" + source)
	field.editable = _http == null
	save_button.disabled = _http != null or field.text.strip_edges().is_empty()
	test_button.disabled = _http != null or not client.has_key() or field.text != ""
	delete_button.disabled = _http != null or not client.store.has_saved()
	status.text = ""


func _message(line: String, error := false) -> void:
	status.add_theme_color_override("font_color", WARN if error else MINT)
	status.text = line


func _save() -> void:
	if _http != null or not is_visible_in_tree():
		return
	var error := client.store.save(field.text)
	field.text = ""
	if error == "":
		client.clear_key()
	_reset_buttons()
	_message("已加密保存，重启后仍可使用。可点测试连接验证。" if error == "" else error, error != "")


func _delete() -> void:
	if _http != null or not is_visible_in_tree():
		return
	if not _deleting:
		_deleting = true
		delete_button.text = "确认删除"
		_message("再点一次确认删除本机保存的密钥。此操作不会注销服务商处的密钥。", true)
		return
	var ok := client.store.forget()
	field.text = ""
	_reset_buttons()
	_message("已删除本机密钥。" if ok else "删除失败，请检查文件权限。", not ok)


func _test() -> void:
	if _http != null or not is_visible_in_tree() or field.text != "" or not client.has_key():
		return
	_http = HTTPRequest.new()
	add_child(_http)
	_http.request_completed.connect(_complete.bind(_http))
	_reset_buttons()
	var error := client.send(_http, "", "请判断示例部队的推进方向。", EXAMPLE)
	if error != "":
		_cancel()
		_message(error, true)
		return
	_message("正在验证连接和参谋回复格式…")


func _complete(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray, source: HTTPRequest) -> void:
	if _http != source or not is_visible_in_tree():
		return
	var answer := client.receive(result, code, body, EXAMPLE)
	_cancel()
	if answer.has("error"):
		_message(answer.error, true)
	elif answer.fallback:
		_message("已连通 DeepSeek。示例简报未通过内容检查，将使用本地措辞。", true)
	else:
		_message("连接成功，DeepSeek 已按参谋格式回复。")


func _cancel() -> void:
	if _http != null:
		_http.cancel_request()
		_http.queue_free()
		_http = null
	_reset_buttons()


func _on_visibility() -> void:
	if not is_visible_in_tree():
		field.text = ""
		_cancel()
