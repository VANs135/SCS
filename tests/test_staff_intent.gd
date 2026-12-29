extends "res://tests/test_staff_auto.gd"

const Intent = preload("res://scripts/ai/staff_intent.gd")
const Goal = preload("res://scripts/ai/staff_goal.gd")
const Local = preload("res://scripts/ai/deepseek_staff.gd")
const Web = preload("res://scripts/ai/web_staff.gd")
const RAW := "先用部队侦察维捷布斯克城外部队，然后空袭削弱，再用装甲单位突袭，务必在本回合打下维捷布斯克，别的方向也要拿装甲部队打突破，然后步兵去维持战线完整"


class Offline extends "res://scripts/ai/web_staff.gd":
	var sent := []
	func send(_http: HTTPRequest, _entered: String, _intent: String, events: Array) -> String:
		sent = events
		return ""


func _reply(result: Dictionary) -> void:
	if dock._http:
		dock._http.request_completed.emit(0,200,PackedStringArray(),JSON.stringify(result).to_utf8_buffer())


func _open(work: String, id: String, side: String) -> void:
	await _mount_work(work,id,side)
	s.phase = GameState.Phase.MOVEMENT
	s.begin_phase()
	app._staff_client = Offline.new()
	app._refresh()
	await _settle()
	dock.toggle()


func _order(action: String, place: String, tasks := [], limit := "") -> Dictionary:
	return {"action":action,"target":place,"limit":limit,"tasks":tasks}


func _afb() -> void:
	await _open("autumn-for-barbarossa","5.0","axis")
	var before := [s.state_revision,s.rng.state,s.unit_state.duplicate(true)]
	dock.input.text = RAW
	dock._interpret()
	check("AI prepare explicit and private",dock._interpret_button.visible and dock._review.visible and app._staff_client.sent.is_empty())
	dock._request()
	var events: Array = app._staff_client.sent
	check("minimal event",events==[{"kind":"objective","previous":""}])
	var local := Local.payload(events,RAW,{"history":[{"kind":"march","answer":"private","intent":"hidden"}]})
	check("no prior draft leakage",JSON.parse_string(local.messages[1].content)=={"intent":RAW,"previous":""} and "capture" in local.messages[0].content)
	var site := Web.site_payload(events,RAW,{"history":["private"]})
	check("web equivalent",site=={"events":events,"intent":RAW})
	var data := _order("capture","维捷布斯克",["scout","air","armor","breakthrough","line"],"本回合")
	for key in ["action","target","tasks","limit"]:
		var bad := data.duplicate(true)
		bad.erase(key)
		check("required "+key,Local.checked_advice(bad,events).has("error"))
	var provider := {"choices":[{"finish_reason":"stop","message":{"content":JSON.stringify(data)}}]}
	check("DeepSeek structured envelope",Local.decode(0,200,JSON.stringify(provider).to_utf8_buffer(),events).get("objective",{})==data)
	check("no extra fields",not Intent.valid({"action":"capture","target":"维捷布斯克","limit":"","tasks":[],"move":"A14.21"}))
	check("no reversed prep order",Intent.compile_order(s,"先装甲突袭，然后空袭，打下维捷布斯克",_order("capture","维捷布斯克",["armor","air"]),null).has("error"))
	check("no late clear",Intent.compile_order(s,"打下维捷布斯克后扫清当面之敌",_order("capture","维捷布斯克",["clear"]),null).has("error"))
	check("no detachment command elevated",Intent.compile_order(s,"装甲师啃下维捷布斯克",_order("capture","维捷布斯克"),null).has("error"))
	_reply(data)
	if not dock._goal_button.visible:
		print("AFB reject ",dock._status.text)
	check("AFB local materialization",dock._goal_button.visible and dock._plans[0].intent.tasks==["scout","air","armor","target","breakthrough","line"] and dock._plans[0].expires==s.turn)
	check("proposals read only",before==[s.state_revision,s.rng.state,s.unit_state] and not app._staff_auto_running)
	for key in ["否定","更换","期限","编制","删减","附加","地名","动作","预约","指代"]:
		var proposed := data.duplicate(true)
		var source := RAW
		match key:
			"否定": source = "不要"+RAW
			"更换": proposed.target = "斯摩棱斯克"
			"期限": proposed.limit = "两回合内"
			"编制": source = "第17装甲师"+RAW
			"删减": proposed.tasks.pop_back()
			"附加": proposed.tasks.append("road")
			"地名": source += "，顺便夺取斯摩棱斯克"
			"动作": proposed.action = "reach"
			"预约": source = "下回合"+RAW
			"指代": source = "这支部队"+RAW
		check("reject "+key,Intent.compile_order(s,source,proposed,null).has("error"))
	dock._approve_goal()
	check("pause exposed",app._staff_auto_running and dock._amend.visible)
	dock._pause_goal()
	check("pause removes authorization",not app._staff_auto_running and dock._paused!=null)
	dock._shortcut("主力继续")
	check("local continuation retains all tasks",dock._goal_button.visible and dock._plans[0].expires==s.turn and dock._plans[0].intent.tasks.size()==6)
	check("model cannot extend prior limit",Intent.compile_order(s,"主力继续两回合内",_order("continue","",[],"两回合内"),dock._paused).has("error"))
	check("no fabricated context",Intent.compile_order(s,"主力继续",_order("continue",""),null).has("error"))
	dock.input.text = "主力继续，留一部护路"
	dock._interpret()
	dock._request()
	check("follow-up carries approved reference","Vitebsk" in app._staff_client.sent[0].get("previous",""))
	_reply(_order("continue","",["road"]))
	if not dock._goal_button.visible:
		print("post error ",dock._status.text)
	check("one road detachment",dock._goal_button.visible and dock._plans[0].intent.post.role=="road" and dock._plans[0].expires==s.turn)
	if dock._goal_button.visible:
		var post: Dictionary = dock._plans[0].intent.post
		print("post ",post)
		dock._approve_goal()
		await process_frame
		await process_frame
		check("guard actually posted and reserved",s.unit_state[post.uid].hex==post.hex and post.uid in app._staff_goal.mission.guards)
		dock._stop_auto()
	dock.close()
	dock.toggle()
	dock._shortcut("主力继续")
	check("no resurrection",dock._plans.is_empty() and dock._paused==null)
	dock.input.text = RAW
	dock._interpret()
	dock._request()
	s.invalidate_zoc()
	_reply(data)
	check("stale callback discarded",not dock.card.visible and not app._staff_auto_running)


func _other() -> void:
	for entry in [["rostov-41","2.1","axis","罗斯托夫"],["it-never-snows","5.12","allied","埃因霍温"],["fallschirmjaeger","5.1","axis","穆尔代克铁路桥"]]:
		await _open(entry[0],entry[1],entry[2])
		dock.input.text = "大肥鱼，给我在两回合内啃下"+entry[3]+"，步兵稳住战线"
		dock._interpret()
		dock._request()
		_reply(_order("capture",entry[3],["line"],"两回合内"))
		if not dock._goal_button.visible:
			print("error ",dock._status.text," ",dock.response.text)
		check(entry[0]+" free wording",dock._goal_button.visible and dock._plans[0].expires==s.turn+1 and dock._plans[0].intent.tasks==["target","line"])
		if not dock._goal_button.visible:
			continue
		var goal := Goal.new()
		goal.start(s,dock._plans[0])
		s.turn+=1
		goal.check(s)
		var next := Intent.local(s,"主力继续推进",goal)
		check("no deadline refresh "+entry[0],next.has("resume") and next.expires==s.turn)
		check("no change of target "+entry[0],Intent.compile_order(s,"主力继续，改攻"+entry[3],_order("continue",""),goal).has("error"))
		s.turn+=1
		check("expired context "+entry[0],Intent.local(s,"主力继续",goal).has("error"))


func _gap() -> void:
	await _open("it-never-snows","5.11","allied")
	s.unit_state.clear()
	s.dz_active=false
	s.turn=14
	var positions := {"INS-0422":"C.24.13","INS-0428":"C.26.14","INS-0449":"C.24.13","INS-0661":"C.26.14","INS-0098":"C.25.19"}
	for u in positions:
		s._place_unit(u,positions[u],false)
	s.invalidate_zoc()
	var goal := Goal.new()
	var order := Goal.draft(s,"本阶段打下C25.19")
	check("fixture start",goal.start(s,order))
	s.dz_markers.clear()
	s.invalidate_zoc()
	check("no unsupported detachment without airborne supply",Intent.local(s,"主力继续，留一部堵缺口",goal).has("error"))
	s.dz_markers.append({"division":"101st US Airborne Division","kind":"LZ/DZ","hex":"C.24.13"})
	s.invalidate_zoc()
	var next := Intent.local(s,"主力继续推进，抽一部回去堵缺口",goal)
	print("gap ",next.get("error",next.get("intent",{}).get("post",{})))
	check("gap chosen from P1",next.has("resume") and next.phase_only and next.intent.post.hex=="C.25.14")
	if next.has("resume"):
		var renewed := Goal.new()
		var post: Dictionary = next.intent.post
		check("recheck approved disposition",renewed.start(s,next) and renewed.check(s)=="" and post.uid in renewed.mission.guards)
		var ai := AiCommander.new()
		ai.setup(s,s.active_side,"veteran")
		ai.begin_half_turn()
		ai.brain.staff_mission = renewed.mission
		ai.brain.staff_reserved = renewed.mission.guards
		ai.step()
		check("gap physically covered",s.unit_state[post.uid].hex=="C.25.14" and not s.has_overstack_pending("allied"))
		s._place_unit(post.uid,positions[post.uid],false)
	s.unit_state.erase("INS-0098")
	s.invalidate_zoc()
	check("no invented gap",Intent.local(s,"主力继续，留一部堵缺口",goal).has("error"))


func _run() -> void:
	create_timer(180).timeout.connect(func():quit(2))
	await _afb()
	await _other()
	await _gap()
	app.queue_free()
	await _settle()
	print("STAFF INTENT FAILURES ",fails)
	quit(1 if fails else 0)
