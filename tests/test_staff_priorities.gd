extends "res://tests/test_staff_courses.gd"

const Intent=preload("res://scripts/ai/staff_intent.gd")
const Archive=preload("res://scripts/ai/staff_archive.gd")
const PIN:="优先考虑分兵牵制，拿下维捷布斯克"


func _ready_plan() -> void:
	for i in 300:
		if not dock._busy:return
		await process_frame


func _comparison() -> void:
	await _open("autumn-for-barbarossa","5.0","axis")
	var before:=_snap()
	var base:=Goal.draft(s,"拿下维捷布斯克")
	for bad in ["不要尽快拿下维捷布斯克","保存兵力优先，速度优先，夺取维捷布斯克","优先考虑分兵牵制，夺取陌生城","保存兵力优先，取消夺取维捷布斯克"]:
		check("unsafe "+bad,not Goal.draft(s,bad).has("goal"))
	var mode:=Intent.compile_order(s,"两回合内尽快拿下维捷布斯克",{"action":"capture","target":"维捷布斯克","tasks":[],"limit":"两回合内"},null)
	check("model preserves deadline and priority",mode.has("goal") and mode.expires==s.turn+1 and mode.intent.priority=="speed" and mode.goal.points==base.goal.points)
	var plans:={}
	for line in ["尽快拿下维捷布斯克","夺取维捷布斯克，保存兵力优先","补给优先，拿下维捷布斯克","拿下维捷布斯克，以歼敌为主",PIN]:
		dock._shortcut(line)
		await _ready_plan()
		if dock._plans.is_empty() or not dock._plans[0].has("course"):
			print("unavailable ",line," ",dock.response.text)
			check("auto comparison "+line,false)
			return
		var best: Dictionary=dock._plans[0]
		var key: String=best.intent.priority
		plans[key]=best
		print(key," ",best.course.style," ",best.course.recommendation," ",best.course.facts.trial)
		check("ranked valid options "+key,dock._plans.size()==3 and dock._plans.all(func(p):return p.goal.points==base.goal.points and Courses.verify(s,p) and p.expires==base.expires and Courses.Strategy.score(best.course.facts,key)>=Courses.Strategy.score(p.course.facts,key)))
		check("preview only "+key,"本地推荐" in dock._moves.text and _snap()==before and app._staff_client.calls==0 and not app._staff_auto_running)
		for p in dock._plans:
			var r: Dictionary=p.course.facts.trial
			if r.take>=0:
				check("weighted losses within bounds",r.ownMean>=r.ownMin*100 and r.ownMean<=r.ownMax*100 and r.enemyMean>=r.enemyMin*100 and r.enemyMean<=r.enemyMax*100)
			else:check("no fight means unknown losses",r.ownMean==-1 and r.enemyMean==-1)
	check("distinct meaningful recommendations",plans.speed.course.facts.distance<plans.preserve.course.facts.distance and plans.speed.course.facts.exposed>plans.preserve.course.facts.exposed)
	check("supply first",plans.supply.course.facts.trial.cut==0 and not plans.supply.course.facts.trial.flank)
	check("attrition uses weighted estimate",plans.attrition.course.facts.trial.enemyMean>0 and "敌损" in plans.attrition.course.recommendation)
	check("pin chosen",plans.pin.course.style=="pin")
	if plans.pin.course.style!="pin":return
	var pin: Dictionary=plans.pin.course
	var lead: Dictionary=pin.rows[0]
	var detachment: Dictionary=pin.rows[1]
	check("pin actually reduces reach",pin.facts.trial.denied>0 and pin.target.is_empty() and pin.facts.trial.take==-1 and not s.is_armor(detachment.uid))
	var wrong: Dictionary=plans.pin.duplicate(true)
	wrong.course.pin.denied+=1
	check("recheck effect",not Courses.verify(s,wrong))
	var events: Array=dock._facts()
	var sent: String=Local.payload(events,PIN).messages[1].content
	var web:=Web.site_payload(events,PIN)
	check("web whitelist preserves all aggregates",web.events==events)
	check("same serialized aggregates",sent==JSON.stringify({"intent":PIN,"courses":web.events}))
	check("no unit identifiers or positions in request",not pin.pin.hex in sent and not detachment.uid in sent)
	dock._approve_goal()
	var g=app._staff_goal
	check("approve verified pin",g!=null)
	if g==null:return
	for n in 60:
		if g.mission.cursor>=2 or not app._staff_auto_running:break
		await process_frame
	print("deployed ",g.mission.cursor," ",g.mission.blocked," ",s.unit_state[lead.uid].hex," ",s.unit_state[detachment.uid].hex)
	check("deployed both",g.mission.cursor==2 and s.unit_state[lead.uid].hex==lead.to and s.unit_state[detachment.uid].hex==detachment.to)
	if app._staff_auto_running:app._stop_staff_auto(false)
	g.check(s)
	check("pin held",detachment.uid in g.mission.guards and g.mission.on_station(s,detachment.uid))
	var restored:=Archive.unpack_goal(s,Archive._goal(g))
	check("archive preserves pin",restored!=null and restored.mission.on_station(s,detachment.uid))
	var resume:=Intent.local(s,"主力继续",g)
	check("continue retains detachment",resume.has("goal") and resume.intent.has("pin_post") and resume.intent.priority=="pin")
	s.turn+=1
	check("pin expires",not g.mission.on_station(s,detachment.uid))


func _run() -> void:
	create_timer(220).timeout.connect(func():quit(2))
	await _comparison()
	app.queue_free()
	await _settle()
	print("Priority failures ",fails)
	quit(int(fails>0))
