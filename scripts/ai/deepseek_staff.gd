extends RefCounted

## 只供本机主动咨询。本局密钥、本机加密保存和环境变量按顺序取用。
const Store = preload("res://scripts/core/staff_key_store.gd")
var store := Store.new()
const Staff = preload("res://scripts/ai/ai_staff.gd")
const Persona = preload("res://scripts/ai/staff_persona.gd")
const Intent = preload("res://scripts/ai/staff_intent.gd")
const ENDPOINT := "https://api.deepseek.com/chat/completions"
const MODEL := "deepseek-flash"
## 统一从 data/ai/staff_persona.json 取词；保留这些名字供现有调用和测试核对。
static var INTERPRET: String = Persona.full("interpret")
static var OPERATION: String = Persona.full("operation")
static var INSTRUCTIONS: String = Persona.body("consult")
var _key := ""
var _context_key := ""
var _game_context: Dictionary = {}
var _history: Array = []
var _pending_intent := ""


func site_managed() -> bool:
	return false


func receive(result: int, status: int, body: PackedByteArray, events: Array) -> Dictionary:
	return _finish_request(events, decode(result, status, body, events))


## 按对局维护上下文：对局标识变化时清空此前交互；同一局内保留后续请求可用的摘要。
func set_context(context: Dictionary) -> void:
	if context.is_empty():
		return
	var key := str(context.get("key", ""))
	if key == "":
		key = "%s|%s|%s" % [str(context.get("work", "")), str(context.get("scenario", "")), str(context.get("side", ""))]
	if key != _context_key:
		_context_key = key
		_history.clear()
		_pending_intent = ""
	_game_context.clear()
	for field in ["work", "scenario", "side"]:
		var value := str(context.get(field, ""))
		if value != "":
			_game_context[field] = value


func _payload_context() -> Dictionary:
	if _game_context.is_empty() and _history.is_empty():
		return {}
	var context := _game_context.duplicate(true)
	if not _history.is_empty():
		context["history"] = _history.duplicate(true)
	return context


func _note_sent(intent: String, events: Array) -> void:
	_pending_intent = ""
	if events.is_empty():
		return
	var kind := str(events[0].get("kind", ""))
	if kind == "":
		return
	_pending_intent = intent.strip_edges().left(480)


func _finish_request(events: Array, reply: Dictionary) -> Dictionary:
	var intent := _pending_intent
	_pending_intent = ""
	if intent == "" or reply.has("error"):
		return reply
	var answer := ""
	if reply.get("drafts") is Array:
		var parts := PackedStringArray()
		for draft in reply.drafts:
			parts.append(str(draft))
		answer = "；".join(parts)
	elif reply.get("brief") is String:
		answer = str(reply.brief)
	answer = answer.strip_edges().left(480)
	if answer == "":
		return reply
	var kind := "consult"
	if not events.is_empty():
		var event_kind := str(events[0].get("kind", ""))
		if event_kind in ["march", "interpret", "operation"]:
			kind = event_kind
	_history.append({"kind": kind, "intent": intent, "answer": answer})
	_prune_history()
	return reply


func _prune_history() -> void:
	var limit := Persona.history_limit()
	while _history.size() > limit:
		_history.pop_front()
	var budget := Persona.history_chars()
	while not _history.is_empty() and _history_chars() > budget:
		_history.pop_front()


func _history_chars() -> int:
	var total := 0
	for item in _history:
		if item is Dictionary:
			total += str(item.get("intent", "")).length() + str(item.get("answer", "")).length()
	return total


static func _with_context(input: Dictionary, context: Dictionary) -> Dictionary:
	var model_context := Persona.model_context(context)
	if not model_context.is_empty():
		input["context"] = model_context
	return input


func has_key() -> bool:
	return not site_managed() and not OS.has_feature("web") and (_key != "" or store.has_saved() or OS.get_environment("DEEPSEEK_API_KEY").strip_edges() != "")


func key_source() -> String:
	if site_managed() or OS.has_feature("web"):
		return "站点额度"
	if has_session_key():
		return "本局密钥"
	if store.has_saved():
		return "本机保存的密钥"
	return "环境变量 DEEPSEEK_API_KEY" if has_key() else ""


func has_session_key() -> bool:
	return _key != ""


func clear_key() -> void:
	_key = ""


## 本机与网站共用白名单。方案内部的参战名单、攻序、坐标、路线不得外发。
static func course_facts(events: Array) -> Array:
	var courses := []
	for e in events:
		var option := {}
		for k in ["kind","style","units","armor","distance","gain","exposed","supply","column","estimated","raid"]:
			option[k] = e.get(k)
		if e.has("trial"):
			var trial := {}
			for k in ["take","hold","goal","counter","ownMin","ownMax","enemyMin","enemyMax","flank","cut","orderGain"]:
				trial[k] = e.trial.get(k)
			for k in ["ownMean","enemyMean","denied","pinCounter"]:
				if e.trial.has(k):trial[k]=e.trial[k]
			option.trial = trial
		courses.append(option)
	return courses


static func payload(events: Array, intent: String, context: Dictionary = {}) -> Dictionary:
	if not events.is_empty() and events[0].kind=="axes":
		return {"model":MODEL,"thinking":{"type":"disabled"},"stream":false,
			"response_format":{"type":"json_object"},"messages":[{"role":"system","content":Persona.body("axes")},
			{"role":"user","content":JSON.stringify({"intent":intent.left(480)})}]}
	if not events.is_empty() and events[0].kind=="course":
		return {"model":MODEL,"thinking":{"type":"disabled"},"stream":false,
			"response_format":{"type":"json_object"},"messages":[{"role":"system","content":Persona.full("course")},
			{"role":"user","content":JSON.stringify({"intent":intent.left(480),"courses":course_facts(events)})}]}
	if not events.is_empty() and events[0].kind=="objective":
		var order := {"intent":intent.left(480),"previous":events[0].previous}
		return {"model":MODEL,"thinking":{"type":"disabled"},"stream":false,
			"response_format":{"type":"json_object"},"messages":[{"role":"system","content":Persona.full("objective")},
			{"role":"user","content":JSON.stringify(order)}]}
	if not events.is_empty() and events[0].kind == "interpret":
		return {"model":MODEL,"thinking":{"type":"disabled"},"stream":false,
			"response_format":{"type":"json_object"},"messages":[{"role":"system","content":INTERPRET},
			{"role":"user","content":JSON.stringify(_with_context({"intent":intent.left(480)}, context))}]}
	if not events.is_empty() and events[0].kind == "operation":
		return {"model":MODEL,"thinking":{"type":"disabled"},"stream":false,
			"response_format":{"type":"json_object"},"messages":[{"role":"system","content":OPERATION},
			{"role":"user","content":JSON.stringify(_with_context({"intent":intent.left(480),"orders":events}, context))}]}
	var options := []
	for e in events:
		options.append({"id": options.size() + 1, "report": Staff.reply(e)})
	var input := _with_context({"指挥官意图": intent.strip_edges().left(160), "备选军情": options}, context)
	return {"model": MODEL, "thinking": {"type": "disabled"}, "stream": false,
		"response_format": {"type": "json_object"}, "messages": [
			{"role": "system", "content": Persona.full("consult")},
			{"role": "user", "content": JSON.stringify(input)}]}


func send(http: HTTPRequest, entered: String, intent: String, events: Array) -> String:
	if OS.has_feature("web"):
		return "网页端只使用本站参谋服务。"
	var key := _resolve_key(entered)
	if key=="" and store.has_saved():
		return "无法解密已保存的密钥，请在设置中重新保存。"
	return _send_staff(http,entered,intent,events,key)


func _resolve_key(entered: String) -> String:
	var key := entered.strip_edges()
	if key == "":
		key = _key
		if key == "" and store.has_saved():
			key = store.read()
			if key == "":
				return ""
		if key == "":
			key = OS.get_environment("DEEPSEEK_API_KEY").strip_edges()
	return key


## 独立的战役请求，不读取参谋的对话、上下文和待提交命令。
func send_opponent(http: HTTPRequest, facts: Dictionary) -> Error:
	if OS.has_feature("web"):
		return ERR_UNAVAILABLE
	var key:=_resolve_key("")
	if key.is_empty() or key.contains(" ") or key.contains("\n") or key.contains("\r") or key.contains("\t"):
		return ERR_UNCONFIGURED
	var payload_data:={"model":MODEL,"thinking":{"type":"disabled"},"stream":false,
		"response_format":{"type":"json_object"},"messages":[{"role":"system","content":Persona.body("opponent")},
			{"role":"user","content":JSON.stringify(facts)}]}
	return _post(http,PackedStringArray(["Content-Type: application/json","Authorization: Bearer "+key]),JSON.stringify(payload_data))


func receive_opponent(body: PackedByteArray) -> Dictionary:
	var envelope:=_object(body.get_string_from_utf8())
	var choices=envelope.get("choices")
	if not choices is Array or choices.size()!=1 or not choices[0] is Dictionary:
		return {}
	var c: Dictionary=choices[0]
	if c.get("finish_reason")!="stop" or not c.get("message") is Dictionary or not c.message.get("content") is String:
		return {}
	return _object(c.message.content)


func _send_staff(http: HTTPRequest, entered: String, intent: String, events: Array, key: String) -> String:
	if key == "" or "\n" in key or "\r" in key or " " in key or "\t" in key:
		return "请在密钥框填写有效的 DeepSeek API Key。"
	if key in intent or "sk-" in intent.to_lower():
		return "指挥官意图里疑似含有密钥，请先移除。"
	if events.is_empty():
		return "暂无需要咨询的军情。"
	http.timeout = 45.0
	http.max_redirects = 0
	http.body_size_limit = 65536
	var headers := PackedStringArray(["Content-Type: application/json", "Authorization: Bearer " + key])
	var err := _post(http, headers, JSON.stringify(payload(events, intent, _payload_context())))
	if err != OK:
		return "连接未能启动，请检查网络。"
	_note_sent(intent, events)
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
	if not events.is_empty() and events[0].kind=="axes":
		return {"axes":data} if Intent.Mission.Axes.valid(data) else {"error":"分进令格式不符，请重新拟案。"}
	var invalid := {"error": "回复格式异常，已保留本地建议。"}
	if not events.is_empty() and events[0].kind=="objective":
		return {"objective":data} if Intent.valid(data) else invalid
	if not events.is_empty() and events[0].kind == "interpret":
		if data.size()!=1 or not data.get("drafts") is Array or data.drafts.is_empty() or data.drafts.size()>2:
			return {"error":"没有收到可核对的拟令，请保留原令并尝试分开表述。"}
		for draft in data.drafts:
			if not draft is String or draft.strip_edges()=="" or draft.length()>480 or "sk-" in draft.to_lower() \
					or RegEx.create_from_string("(?i)https?:|[<>\\x00-\\x1f]|已执行|已下令").search(draft):
				return invalid
		return {"drafts":data.drafts}
	if not events.is_empty() and events[0].kind == "operation":
		if data.size() != 2 or not data.get("brief") is String or not data.get("orders") is Array or data.orders.size() != events.size():
			return invalid
		var seen := {}
		for item in data.orders:
			if not item is Dictionary or item.size()!=3 or not item.get("formation") is String or seen.has(item.formation) \
					or item.get("posture") not in ["press","secure","hold"] or typeof(item.get("first")) not in [TYPE_INT,TYPE_FLOAT]:
				return invalid
			var match_id := events.find_custom(func(e):return e.formation == item.formation)
			if match_id < 0 or item.first < 1 or item.first > events[match_id].tasks.size() or float(item.first) != floorf(float(item.first)):
				return invalid
			if events[match_id].has("review") and not events[match_id].review.options.any(func(o):return o.posture==item.posture):
				return invalid
			seen[item.formation] = true
		var suggestion := Staff.reply({"kind":"operation"},data.brief)
		return {"orders":data.orders,"index":0,"brief":suggestion,"fallback":suggestion != data.brief.strip_edges()}
	var choice = data.get("choice")
	if data.size() != 2 or not data.get("brief") is String or typeof(choice) not in [TYPE_INT, TYPE_FLOAT]:
		return invalid
	if choice < 1 or choice > events.size() or float(choice) != floorf(float(choice)):
		return invalid
	var index := int(choice) - 1
	var e: Dictionary = events[index]
	var brief := Staff.reply(e, data.brief)
	return {"index": index, "brief": brief, "fallback": brief != str(data.brief).strip_edges()}
