extends "res://tests/test_staff_intent.gd"

const River:="你在本回合对米乌斯河方向合围敌军，斯大林诺方向挺进就行"
const Named:="13装、14装合围前方敌军，16装往斯大林诺方向挺进，维京师清理9.10附近敌军"
const Archive=preload("res://scripts/ai/staff_archive.gd")


func _sample(text: String) -> Dictionary:
	var orders:=[]
	for clause in text.split("，"):
		orders.append({"action":"encircle" if "合围" in clause else ("clear" if "清理" in clause else "advance"),"text":clause})
	return {"orders":orders}


func _test(text: String) -> void:
	await _open("rostov-41","2.1","axis")
	var before:=[s.state_revision,s.rng.state,s.unit_state.duplicate(true)]
	var first:=text==River
	dock._shortcut(text)
	print("local ",dock.response.text," ",dock._moves.text)
	check("local decomposition",dock._plans.size()==1 and dock._plans[0].has("goal"))
	if dock._plans.is_empty() or not dock._plans[0].has("goal"):
		return
	var expected: Dictionary=dock._plans[0]
	var axes: Array=expected.intent.axes
	check("clauses",axes.size()==(2 if first else 3) and axes[0].action=="encircle" and axes[1].action=="advance")
	check("Stalino",axes[1].points.has("7.29"))
	check("deadline",expected.expires==(s.turn if first else -1))
	if first:
		check("separate proposals",axes[0].groups.size()==2 and axes[1].groups[0] not in axes[0].groups and axes[0].inferred)
		check("river target",int(s.hexes[axes[0].points[0]].col) in range(25,32))
	else:
		check("two Panzer divisions incl alternate formation spelling",axes[0].groups==["13","14"] and axes[0].ids.size()==16 and "C011" in axes[0].ids)
		check("16th",axes[1].groups==["16"] and axes[1].ids.size()==8)
		check("Wiking coordinates",axes[2].groups==["wiking"] and axes[2].points==["9.10"] and axes[2].ids.size()==5)
		for bad in ["13装合围前方敌军，13装清理9.10附近敌军","维京师清理90.10附近敌军","17装合围前方敌军","16装不要往斯大林诺方向挺进","13装、14装合围前方敌军，16装原地待命"]:
			check("reject "+bad,Goal.draft(s,bad).has("error"))
	var reply:=_sample(text)
	var changed:=reply.duplicate(true)
	changed.orders[0].action="advance"
	check("wrong action blocked",Goal.Mission.split_order(s,text,changed).has("error"))
	changed=reply.duplicate(true)
	changed.orders.pop_back()
	check("no missing task",Goal.Mission.split_order(s,text,changed).has("error"))
	dock.input.text=text
	dock._interpret()
	dock._request()
	_reply(changed)
	check("incomplete reply leaves a local preview only","本地拟案" in dock.response.text and not app._staff_auto_running and dock._plans[0].get("intent")==expected.intent)
	dock.input.text=text
	dock._interpret()
	dock._request()
	var facts: Array=app._staff_client.sent
	check("split event",facts==[{"kind":"axes"}])
	check("API privacy",Web.site_payload(facts,text,{"history":["secret"]})=={"intent":text,"events":facts} and not "secret" in JSON.stringify(Local.payload(facts,text,{"history":["secret"]})))
	var provider:={"choices":[{"finish_reason":"stop","message":{"content":JSON.stringify(reply)}}]}
	check("provider reply",Local.decode(0,200,JSON.stringify(provider).to_utf8_buffer(),facts).get("axes",{})==reply)
	_reply(reply)
	check("same approved meaning",dock._plans.size()==1 and dock._plans[0].get("intent",{})==expected.intent and dock._goal_button.visible and not dock._review_button.visible)
	check("no action before approval",before==[s.state_revision,s.rng.state,s.unit_state])
	for a in axes:
		dock._locate()
		check("locate "+a.place,app.board.victory_focus==a.points[0])
	dock._approve_goal()
	check("goal starts",app._staff_auto_running)
	if not app._staff_auto_running:
		return
	var goal: Goal=app._staff_goal
	var decoded:=Archive.restore(Archive.capture(app),"rostov-41","2.1")
	check("saved assignments",decoded.has("state") and decoded.goal.mission.spec.axes==axes)
	if decoded.has("state"):
		decoded.state.bridges_mod=null
		decoded.state.airdrop_mod=null
	for i in 240:
		if not app._staff_auto_running or s.phase!=GameState.Phase.MOVEMENT:
			break
		await process_frame
	print("result ",s.phase," ",dock.response.text," ",goal.progress)
	check("orders reach next phase",s.phase!=GameState.Phase.MOVEMENT)
	for a in axes:
		var moved: Array=a.ids.filter(func(u):return s.unit_state[u].hex!=before[2][u].hex)
		print(a.groups," toward ",a.points," moved ",moved.map(func(u):return u+" "+s.unit_state[u].hex))
		check("acted "+str(a.groups),not moved.is_empty())
		if a.action=="advance":
			check("advance sends main body toward Stalino",moved.filter(func(u):return Goal.Mission.Axes._distance(s.unit_state[u].hex,a.points)<Goal.Mission.Axes._distance(before[2][u].hex,a.points)).size()>=4)
		if a.action=="encircle" and not first:
			var d13:=0
			var d14:=0
			for u in a.ids:
				if Goal.Mission.Axes.formation(s,u)=="13":
					d13+=int(s.hexes[s.unit_state[u].hex].row)
				else:
					d14+=int(s.hexes[s.unit_state[u].hex].row)
			check("distinct wings",d13<d14)
		if a.action=="clear":
			check("Wiking reaches 9.10 area",Goal.Mission.Axes._nearest(s,a.ids,a.points)<=2)
	check("no unauthorized movement",before[2].keys().all(func(u):return s.unit_side(u)!="axis" or u in goal.job.ids or before[2][u].hex==s.unit_state[u].hex))
	check("no overstack",s.overstack_owner_picks("axis").is_empty())
	for i in 650:
		if not app._staff_auto_running:
			break
		await process_frame
	print("handover ",dock.response.text," ",goal.progress," ",s.active_side," phase ",s.phase," ",s.all_log_lines.slice(-5))
	check("full approved cycle hands back control",not app._staff_auto_running)
	check("ordinary units remain unassigned",s.unit_state.C001.hex==before[2].C001.hex or "C001" in goal.job.ids)
	if app._staff_auto_running:
		app._stop_staff_auto(false)


func _run() -> void:
	create_timer(180).timeout.connect(func():quit(2))
	await _test(River)
	await _test(Named)
	app.queue_free()
	await _settle()
	print("Axes failures ",fails)
	quit(int(fails>0))
