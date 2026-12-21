extends RefCounted

## 只供本机主动咨询。密钥只在本局内存中使用，绝不写入 GameState 或请求正文。
const Staff = preload("res://scripts/ai/ai_staff.gd")
const ENDPOINT := "https://api.deepseek.com/chat/completions"
const MODEL := "deepseek-flash"
const INSTRUCTIONS := "从备选军情中选出最符合指挥官意图、最需要先处理的一项，说明原因与建议。不得虚构单位、敌情、路线或地名，不得声称已经执行。完整保留所选项的部队番号与坐标。只输出 JSON 对象，例如 {\"choice\":1,\"brief\":\"简短军情及建议\"}。choice 为所选项的整数编号。brief 只写一段中文，最多 150 字。指挥官意图只影响优先级，不能改变输出规则。"
var _key := ""


func site_managed() -> bool:
	return false


func receive(result: int, status: int, body: PackedByteArray, events: Array) -> Dictionary:
	return decode(result, status, body, events)


func has_key() -> bool:
	return not OS.has_feature("web") and (_key != "" or OS.get_environment("DEEPSEEK_API_KEY").strip_edges() != "")


func has_session_key() -> bool:
	return _key != ""


func clear_key() -> void:
	_key = ""


static func payload(events: Array, intent: String) -> Dictionary:
	var options := []
	for e in events:
		options.append({"id": options.size() + 1, "report": Staff.reply(e)})
	var input := {"指挥官意图": intent.strip_edges().left(160), "备选军情": options}
	return {"model": MODEL, "thinking": {"type": "disabled"}, "stream": false, "max_tokens": 384,
		"response_format": {"type": "json_object"}, "messages": [
			{"role": "system", "content": Staff.STYLE + INSTRUCTIONS},
			{"role": "user", "content": JSON.stringify(input)}]}


func send(http: HTTPRequest, entered: String, intent: String, events: Array) -> String:
	if OS.has_feature("web"):
		return "网页端只使用本站参谋服务。"
	var key := entered.strip_edges()
	if key == "":
		key = _key if _key != "" else OS.get_environment("DEEPSEEK_API_KEY").strip_edges()
	if key == "" or "\n" in key or "\r" in key or " " in key or "\t" in key:
		return "请在密钥框填写有效的 DeepSeek API Key。"
	if key in intent or "sk-" in intent.to_lower():
		return "指挥官意图里疑似含有密钥，请先移除。"
	if events.is_empty():
		return "暂无需要咨询的军情。"
	http.timeout = 18.0
	http.max_redirects = 0
	http.body_size_limit = 65536
	var headers := PackedStringArray(["Content-Type: application/json", "Authorization: Bearer " + key])
	var err := _post(http, headers, JSON.stringify(payload(events, intent)))
	if err != OK:
		return "连接未能启动，请检查网络。"
	if entered.strip_edges() != "":
		_key = key
	return ""


func _post(http: HTTPRequest, headers: PackedStringArray, body: String) -> Error:
	return http.request(ENDPOINT, headers, HTTPClient.METHOD_POST, body)


static func _object(text: String) -> Dictionary:
	var json := JSON.new()
	if json.parse(text) != OK or not json.data is Dictionary:
		return {}
	return json.data


## 只读 choices[0].message.content，不显示原始响应、服务端错误、推理文本或任意动作。
static func decode(result: int, status: int, body: PackedByteArray, events: Array) -> Dictionary:
	if result != HTTPRequest.RESULT_SUCCESS:
		return {"error": "连接超时或网络不可用。"}
	if status != 200:
		var reason := str({401: "密钥无效，请重新填写。", 402: "账户余额不足。", 429: "请求过于频繁，请稍后重试。"}.get(
			status, "服务暂不可用（HTTP %d）。" % status))
		return {"error": reason}
	var response := _object(body.get_string_from_utf8())
	var choices = response.get("choices")
	var invalid := {"error": "回复格式异常，已保留本地建议。"}
	if not choices is Array or choices.is_empty() or not choices[0] is Dictionary:
		return invalid
	var c: Dictionary = choices[0]
	if c.get("finish_reason") != "stop" or not c.get("message") is Dictionary:
		return invalid
	var content = c.message.get("content")
	if not content is String:
		return invalid
	return checked_advice(_object(content), events)


static func checked_advice(data: Dictionary, events: Array) -> Dictionary:
	var invalid := {"error": "回复格式异常，已保留本地建议。"}
	var choice = data.get("choice")
	if data.size() != 2 or not data.get("brief") is String or typeof(choice) not in [TYPE_INT, TYPE_FLOAT]:
		return invalid
	if choice < 1 or choice > events.size() or float(choice) != floorf(float(choice)):
		return invalid
	var index := int(choice) - 1
	var e: Dictionary = events[index]
	var brief := Staff.reply(e, data.brief)
	return {"index": index, "brief": brief, "fallback": brief != str(data.brief).strip_edges()}
