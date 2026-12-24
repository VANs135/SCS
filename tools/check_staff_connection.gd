extends SceneTree

## 手动运行一次付费测试。只用本机已保存的凭据，禁止输出原始响应和认证信息。
const Client = preload("res://scripts/ai/deepseek_staff.gd")
const SettingsPanel = preload("res://scripts/ui/staff_settings.gd")
var service := Client.new()
var http := HTTPRequest.new()
var facts: Array = SettingsPanel.EXAMPLE


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	if not service.store.has_saved():
		print("STAFF_TEST missing_saved_key")
		http.free()
		quit(2)
		return
	root.add_child(http)
	http.request_completed.connect(_completed)
	var intent := "请判断示例部队的推进方向。"
	if "--operation" in OS.get_cmdline_user_args():
		var s := GameState.new()
		s.load_work("it-never-snows","5.1",1944)
		s.active_side = "allied"
		var plan := preload("res://scripts/ai/staff_campaign.gd").new()
		intent = "第1空降师夺取安恒桥并守住着陆区待援，82师抢占马斯河桥梁及奈梅亨大桥，101师控制沿线桥梁接应30军，三十军本回合扫清敌军，确保补给线畅通，与82师会合。"
		var parsed := plan.parse(s,intent)
		if not parsed.has("directives") or parsed.directives.size()!=4:
			print("STAFF_TEST plan_error")
			quit(2)
			return
		facts = plan.facts(parsed)
		s.airdrop_mod = null
		s.bridges_mod = null
	var error := service.send(http, "", intent, facts)
	if error != "":
		print("STAFF_TEST local_error")
		quit(2)


func _completed(result: int, status: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	var data := service.receive(result,status,body,facts)
	if data.has("orders"):
		print("STAFF_TEST validated_formations=%d" % data.orders.size())
	print("STAFF_TEST transport=%d status=%d valid=%s fallback=%s" % [result,status,data.has("index"),data.get("fallback",false)])
	quit(0 if data.has("index") else 1)
