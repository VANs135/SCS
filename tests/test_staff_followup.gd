extends "res://tests/test_staff_intent.gd"

const Axes=Goal.Mission.Axes
const Archive=preload("res://scripts/ai/staff_archive.gd")
const RAW_GEB:="1GEB师\\步兵师接防斯大林诺，装甲部队合围各部前方苏军然后歼灭"
const CHAIN:="13装、14装合围当面敌军，完成合围后留下步兵监视，装甲部队立即向罗斯托夫推进。如果补给线受到威胁，优先恢复交通。"


func _geb(id: String) -> void:
	await _open("rostov-41",id,"axis")
	var before:=s.unit_state.duplicate(true)
	dock._shortcut(RAW_GEB)
	print("proposal ",id," ",dock._moves.text)
	check(id+" offline proposal",dock._plans.size()==1 and dock._plans[0].has("goal"))
	if dock._plans.is_empty():return
	var plan: Dictionary=dock._plans[0]
	var axes: Array=plan.intent.axes
	check(id+" commands",axes.size()==4 and axes[0].groups==["1mtn","198inf"] and axes[0].action=="relieve"
		and axes[0].points.size()==2 and axes.slice(1).all(func(a):return a.action=="encircle" and a.reduce and a.groups.size()==1))
	var targets:=[]
	for a in axes.slice(1):targets.append(a.points[0])
	check(id+" local pockets",targets.size()==3 and targets[0]!=targets[1] and targets[1]!=targets[2] and targets[0]!=targets[2])
	var orders:=[{"action":"relieve","text":"1GEB师\\步兵师接防斯大林诺"},{"action":"encircle","text":"装甲部队合围各部前方苏军"},{"action":"reduce","text":"然后歼灭"}]
	dock.input.text=RAW_GEB
	dock._interpret()
	dock._request()
	_reply({"orders":orders})
	check("approved meaning identical",dock._plans.size()==1 and dock._plans[0].get("interpreted",false) and dock._plans[0].intent==plan.intent and s.unit_state==before)
	var wrong:=orders.duplicate(true)
	wrong[0].action="advance"
	check("cannot replace relief with movement",Goal.Mission.split_order(s,RAW_GEB,{"orders":wrong}).has("error"))
	check("cannot omit second action",Goal.Mission.split_order(s,RAW_GEB,{"orders":orders.slice(0,2)}).has("error"))
	var slang:="第1Geb师去顶班斯大林诺"
	var mapped:=Goal.Mission.split_order(s,slang,{"orders":[{"text":slang,"action":"relieve","verb":"去顶班"}]})
	check("model can interpret new wording",mapped.has("goal") and mapped.intent.axes[0].groups==["1mtn"] and "去顶班" in Goal.Mission.describe(mapped))
	for hint in ["","顶班","去顶班"]:
		var first:={"text":slang,"action":"relieve"}
		if hint!="":first.verb=hint
		var rows:=[first,{"text":"13装、14装兜住当面苏军","action":"encircle"},{"text":"然后全歼","action":"reduce"}]
		var flex:=Goal.Mission.split_order(s,slang+"，13装、14装兜住当面苏军然后全歼",{"orders":rows})
		check("unfamiliar wording with optional verb "+hint,flex.has("goal") and flex.intent.axes[0].groups==["1mtn"] and flex.intent.axes[1].reduce)
	for word in ["别去","绕开","不许","取消","暂缓","放弃"]:
		var line: String="1GEB师"+word+"斯大林诺"
		check("model cannot reword "+word,Goal.Mission.split_order(s,line,{"orders":[{"text":line,"action":"relieve"}]}).has("error"))
	for bad in ["1GEB师不要接防斯大林诺","1GEB师接防斯大林诺，随后向陌生城推进","13装合围前方敌军，得手后16装向罗斯托夫推进"]:
		check("reject "+bad,Goal.draft(s,bad).has("error"))
	if id=="2.4":return
	dock._approve_goal()
	check("approved starts",app._staff_auto_running)
	if not app._staff_auto_running:return
	for i in 500:
		if not app._staff_auto_running or s.phase!=GameState.Phase.MOVEMENT:break
		await process_frame
	print("handover ",s.phase," ",dock.response.text)
	for a in axes:
		var moved: Array=a.ids.filter(func(u):return before[u].hex!=s.unit_state[u].hex)
		print(a.groups," move count ",moved.size()," target ",a.points)
		check("units moved "+str(a.groups),not moved.is_empty())
		if a.action=="relieve":
			check("relief troops moving west",moved.any(func(u):return Axes._distance(s.unit_state[u].hex,a.points)<Axes._distance(before[u].hex,a.points)))
	check("other formations kept",before.keys().all(func(u):return s.unit_side(u)!="axis" or u in plan.goal.ids or before[u].hex==s.unit_state[u].hex))
	check("no overstack",s.overstack_owner_picks("axis").is_empty())
	if app._staff_auto_running:app._stop_staff_auto(false)


func _sequence() -> void:
	await _open("rostov-41","2.1","axis")
	check("absent regiment cannot be borrowed",Goal.draft(s,RAW_GEB).has("error"))
	var plan:=Goal.draft(s,CHAIN)
	check("conditional handoff",plan.has("goal") and plan.intent.axes[0].follow.armor and plan.intent.axes[0].follow.screen)
	if not plan.has("goal"):return
	var g:=Goal.new()
	check("start ring",g.start(s,plan) and g.check(s)=="" and g.mission.supply_first())
	var a: Dictionary=g.mission.spec.axes[0]
	check("no early transfer",not a.has("released") and g.mission.assignments.values().all(func(t):return t.action=="encircle"))
	var center: String=a.points[0]
	var enemy:=s.enemy_units_at(center,"axis")[0] as String
	var nb: Array=s._nb_list[center]
	s.unit_state.clear()
	s._place_unit(enemy,center,false)
	var i:=0
	for u in a.ids:
		if i<nb.size() and not s.is_artillery(u):
			s._place_unit(u,nb[i],false)
			i+=1
		else:s._place_unit(u,"25.11",false)
	s.invalidate_zoc()
	var kill:=Goal.new()
	var finish:=Goal.draft(s,"13装、14装合围当面苏军然后歼灭")
	check("pocket closed does not imply destruction",kill.start(s,finish) and kill.check(s)=="" and kill.mission.assignments.values().all(func(t):return t.action=="reduce"))
	check("armor released only with infantry present",g.check(s)=="" and a.get("released",false) and not g.mission.assignments.is_empty()
		and g.mission.assignments.keys().all(func(u):return s.is_armor(u) and g.mission.assignments[u].cells==a.follow.points)
		and g.mission.guards.has("C011"))
	var stored:=Archive._goal(g)
	var restored=Archive.unpack_goal(s,stored)
	check("keep followup after reload",restored!=null and restored.check(s)=="" and restored.mission.spec.axes[0].released)
	stored.mission.spec.axes[0].follow.ids.append("C011")
	check("tampered followup refused",Archive.unpack_goal(s,stored)==null)
	s.unit_state.erase(enemy)
	s.invalidate_zoc()
	check("clear report does not claim kills","未见余敌" in kill.check(s))

func _traffic() -> void:
	await _open("autumn-for-barbarossa","5.0","axis")
	var center:="A.13.20"
	var nb: Array=s._nb_list[center]
	var origin: String=s._nb_list[s._nb_list[nb[0]][0]][0]
	s.unit_state.clear()
	s._place_unit("C049",center,false)
	s._place_unit("C066",origin,false)
	for i in 3:s._place_unit(["C075","C076","C077"][i],nb[2*i+1],false)
	s.invalidate_zoc()
	s.begin_phase()
	var g:=Goal.new()
	var raw:="7装、20装向斯摩棱斯克推进，如果补给线受到威胁，优先恢复交通"
	var plan:=Goal.draft(s,raw)
	check("supply order",g.start(s,plan) and g.check(s)=="" and not Goal.Mission.Supply.supplied(s,"axis","C049"))
	var risk:=g.poll(s)
	check("find scoped supply link",risk.is_empty() and g.mission.repair.get("uid")=="C066")
	var ai:=TacticalAI.new("veteran")
	ai.setup(s,"axis")
	ai.begin_half_turn()
	ai.set_unit_scope(plan.goal.ids)
	ai.staff_mission=g.mission
	ai.defer_moves=false
	ai.step()
	check("link restored before advance",Goal.Mission.Supply.supplied(s,"axis","C049") and Goal.Mission.Supply.supplied(s,"axis","C066"))


func _run() -> void:
	create_timer(180).timeout.connect(func():quit(2))
	check("desktop leaves model output budget unset",not Local.payload([{"kind":"axes"}],RAW_GEB).has("max_tokens"))
	await _geb("2.3")
	await _geb("2.4")
	await _sequence()
	await _traffic()
	app.queue_free()
	await _settle()
	print("Followup failures ",fails)
	quit(int(fails>0))
