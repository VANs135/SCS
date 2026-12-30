extends "res://scripts/ai/deepseek_staff.gd"

## 网页端只提交本站需要的结构化军情。模型配置、系统提示和认证都归服务端。
const SITE_PATH := "/api/staff"


func site_managed() -> bool:
	return true


func has_key() -> bool:
	return false


func _origin() -> String:
	if not OS.has_feature("web"):
		return ""
	var origin = JavaScriptBridge.eval("location.origin", true)
	return str(origin) if origin is String else ""


static func site_payload(events: Array, intent: String, context: Dictionary = {}) -> Dictionary:
	if not events.is_empty() and events[0].kind=="axes":
		return {"intent":intent.strip_edges().left(480),"events":[{"kind":"axes"}]}
	if not events.is_empty() and events[0].kind=="course":
		return {"intent":intent.strip_edges().left(480),"events":course_facts(events)}
	if not events.is_empty() and events[0].kind=="objective":
		return {"intent":intent.strip_edges().left(480),"events":[{"kind":"objective","previous":events[0].previous}]}
	var facts := []
	for event in events:
		var item := {}
		for k in ["kind", "at", "unit", "enemy", "via", "count", "empty", "isolated", "disordered", "aim", "destination", "caution","formation","tasks","duration","status"]:
			if event.has(k):
				item[k] = event[k]
		if item.get("kind")=="operation":
			for key in ["field","review"]:
				if not event.get(key) is Dictionary:
					continue
				var fields := ["present","oos","road","distance"] if key=="field" else ["current","original","contacts","damaged","place","incoming","attack"]
				var summary := {}
				for k in fields:
					if event[key].has(k):
						summary[k] = event[key][k]
				if key=="review":
					summary.options = []
					for option in event.review.get("options",[]):
						var clean := {}
						for k in ["posture","screen","clear","uncovered"]:
							if option.has(k):
								clean[k] = option[k]
						summary.options.append(clean)
				item[key] = summary
		facts.append(item)
	var payload := {"events": facts, "intent": intent.strip_edges().left(480 if not facts.is_empty() and facts[0].kind in ["operation","interpret"] else 160)}
	if not context.is_empty():
		payload["context"] = context
	return payload


func send_opponent(http: HTTPRequest, facts: Dictionary) -> Error:
	var origin:=_origin()
	if not origin.begins_with("https://") and not origin.begins_with("http://localhost:") and not origin.begins_with("http://127.0.0.1:"):
		return ERR_UNAVAILABLE
	http.accept_gzip=false
	return http.request(origin+SITE_PATH,PackedStringArray(["Content-Type: application/json"]),
		HTTPClient.METHOD_POST,JSON.stringify({"events":[facts]}))


func receive_opponent(body: PackedByteArray) -> Dictionary:
	return _object(body.get_string_from_utf8())


func send(http: HTTPRequest, entered: String, intent: String, events: Array) -> String:
	if entered != "" or "sk-" in intent.to_lower():
		return "请勿在意图中填写密钥。"
	if events.is_empty():
		return "暂无需要咨询的军情。"
	var origin := _origin()
	if not origin.begins_with("https://") and not origin.begins_with("http://localhost:") \
			and not origin.begins_with("http://127.0.0.1:"):
		return "请从本站的安全链接打开游戏。"
	http.timeout = 20.0
	http.body_size_limit = 8192
	http.accept_gzip = false
	var error := http.request(origin + SITE_PATH, PackedStringArray(["Content-Type: application/json"]),
		HTTPClient.METHOD_POST, JSON.stringify(site_payload(events, intent, _payload_context())))
	if error != OK:
		return "无法连接本站参谋服务，请先参考本地军情。"
	_note_sent(intent, events)
	return ""


func receive(result: int, status: int, body: PackedByteArray, events: Array) -> Dictionary:
	if result != HTTPRequest.RESULT_SUCCESS:
		return {"error": "未能连接本站参谋服务，请先参考本地军情。"}
	var response := _object(body.get_string_from_utf8())
	if status == 200:
		return _finish_request(events, checked_advice(response, events))
	if status == 429:
		if response.get("error") == "DAILY_LIMIT":
			return {"error": "本站今日咨询额度已用完，请先参考本地军情。"}
		return {"error": "参谋室繁忙，请稍后再试。"}
	if status == 400 or status == 413:
		return {"error": "请检查指挥意图，或重新打开参谋室。"}
	return {"error": "本站参谋服务暂不可用，本地军情、定位和预警仍可使用。"}
