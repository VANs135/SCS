extends SceneTree

const DeepSeek = preload("res://scripts/ai/deepseek_staff.gd")
const Persona = preload("res://scripts/ai/staff_persona.gd")
const MARCH := {"kind":"march", "aim":"advance", "at":"45.08", "destination":"45.09", "count":1, "caution":false}
const BRIEF := "建议从 45.08 派兵前往 45.09 接防。"
var fails := 0


class Capture extends DeepSeek:
	var sent := ""

	func _post(_http: HTTPRequest, _headers: PackedStringArray, body: String) -> Error:
		sent = body
		return OK


func _init() -> void:
	call_deferred("_run")


func check(label: String, ok: bool) -> void:
	print("PASS  " if ok else "FAIL  ", label)
	if not ok:
		fails += 1


func _response(data: Dictionary) -> PackedByteArray:
	return JSON.stringify({"choices":[{"finish_reason":"stop", "message":{"content":JSON.stringify(data)}}]}).to_utf8_buffer()


func _user(request: Dictionary) -> Dictionary:
	return JSON.parse_string(str(request.messages[1].content))


func _run() -> void:
	check("shared persona loaded",
		Persona.body("consult") != "" and Persona.body("interpret") != "" and Persona.body("operation") != "")
	check("both routes use the same prompts",
		DeepSeek.INTERPRET == Persona.full("interpret") and DeepSeek.OPERATION == Persona.full("operation")
		and "大肥鱼" in DeepSeek.INTERPRET and "大肥鱼" in DeepSeek.OPERATION
		and "大肥鱼" in Persona.full("consult") and "polish" in DeepSeek.OPERATION)
	var context := {"work":"it-never-snows", "scenario":"5.12", "side":"allied",
		"history":[{"kind":"march", "intent":"先接防桥头", "answer":"建议从 45.08 派兵前往 45.09 接防。"}]}
	var with_context := _user(DeepSeek.payload([MARCH], "照计划推进", context))
	check("context translated for the model", with_context.context["作品"] == "不下雪"
		and with_context.context["剧本"] == "5.12" and with_context.context["指挥方"] == "盟军"
		and with_context.context["此前对话"][0]["事项"] == "行军")
	var no_context := _user(DeepSeek.payload([MARCH], "照计划推进"))
	check("empty context omitted", not no_context.has("context"))

	var service := Capture.new()
	var http := HTTPRequest.new()
	service.set_context({"key":"ins|5.12|allied", "work":"it-never-snows", "scenario":"5.12", "side":"allied"})
	var error := service.send(http, "offline-key", "先接防桥头", [MARCH])
	check("first request accepted", error == "")
	var first := _user(JSON.parse_string(service.sent))
	check("first request carries match but no history", first.context["作品"] == "不下雪"
		and first.context["指挥方"] == "盟军" and not first.context.has("此前对话"))
	var reply := service.receive(HTTPRequest.RESULT_SUCCESS, 200, _response({"choice":1, "brief":BRIEF}), [MARCH])
	check("valid reply accepted", reply.get("index", -1) == 0 and reply.get("brief", "") == BRIEF)
	var http2 := HTTPRequest.new()
	check("same match follow-up accepted", service.send(http2, "offline-key", "接着说明", [MARCH]) == "")
	var second := _user(JSON.parse_string(service.sent))
	check("same match keeps prior exchange", second.context["此前对话"].size() == 1
		and second.context["此前对话"][0]["指挥官意图"] == "先接防桥头"
		and second.context["此前对话"][0]["参谋意见"] == BRIEF)

	var http3 := HTTPRequest.new()
	service.set_context({"key":"fj|5.1|axis", "work":"fallschirmjaeger", "scenario":"5.1", "side":"axis"})
	check("next match accepted", service.send(http3, "offline-key", "换一局", [MARCH]) == "")
	var third := _user(JSON.parse_string(service.sent))
	check("new match reset history", third.context["作品"] == "空降猎兵"
		and third.context["指挥方"] == "轴心" and not third.context.has("此前对话"))

	var http4 := HTTPRequest.new()
	service.set_context({"key":"ins|5.12|allied", "work":"it-never-snows", "scenario":"5.12", "side":"allied"})
	service.send(http4, "offline-key", "失败不记", [MARCH])
	service.receive(HTTPRequest.RESULT_SUCCESS, 500, PackedByteArray(), [MARCH])
	var http5 := HTTPRequest.new()
	service.send(http5, "offline-key", "再试一次", [MARCH])
	var fifth := _user(JSON.parse_string(service.sent))
	check("failed reply not stored", not fifth.context.has("此前对话"))
	print("Staff context failures %d" % fails)
	quit(1 if fails > 0 else 0)