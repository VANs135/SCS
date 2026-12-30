extends "res://tests/test_staff_intent.gd"

const Axes=Goal.Mission.Axes
const Cases=preload("res://tools/check_staff_deepseek.gd").CASES
const Plain:="1GEB师、198步接防斯大林诺，13装、14装合围前方敌军然后歼灭，16装向罗斯托夫推进"

func _compare(raw: String, standard: String, orders: Array=[]) -> void:
	var plan:=Goal.draft(s,raw) if orders.is_empty() else Goal.Mission.split_order(s,raw,{"orders":orders})
	var expected:=Goal.draft(s,standard)
	print("case ",raw," ",plan.get("error","")," expected ",expected.get("error",""))
	check("recognize "+raw,plan.has("goal") and expected.has("goal"))
	if not plan.has("goal") or not expected.has("goal"):return
	check("same assignment "+raw,plan.goal==expected.goal and plan.expires==expected.expires)
	var axes: Array=plan.intent.axes
	var semantics:=func(a):return [a.groups,a.action,a.points,a.get("reduce",false),a.get("follow",{}).get("action","")]
	check("same intent "+raw,axes.map(semantics)==expected.intent.axes.map(semantics))
	check("passes validation "+raw,Goal.Mission.Axes.valid_assignment(s,plan.goal,axes))


func _free_ros() -> void:
	await _open("rostov-41","2.3","axis")
	var raw: String=Cases.free[3]
	print("numbered ",Axes.FreeOrder.numbers(raw))
	check("routed",Axes.handles(s,raw))
	_compare(raw,Plain)
	var parts:=[{"text":"大肥鱼，斯大林诺这边，交给第一山地师和198步接防","action":"relieve"},
		{"text":"十三、十四装把眼前这股苏军围起来","action":"encircle"},
		{"text":"收口后吃掉他们","action":"reduce"},{"text":"十六装直奔罗斯托夫","action":"advance"}]
	_compare(raw,Plain,parts)
	_compare("十三、十四装围歼眼前这股苏军","13装、14装合围前方苏军，然后歼灭")
	var seal:=Goal.draft(s,"十三、十四装把眼前这股苏军围起来")
	check("encircle alone does not order reduction",seal.has("goal") and not seal.intent.axes[0].get("reduce",false))
	check("wrong precondition",Goal.draft(s,"16装推进到斯大林诺，收口后向罗斯托夫挺进").has("error"))
	_compare("参谋长，罗斯托夫这个方向让第十三和第十四装甲师一起推进","13装、14装向罗斯托夫推进")
	_compare("16装，你们往斯大林诺那边靠一靠","16装向斯大林诺推进",[{"text":"16装，你们往斯大林诺那边靠一靠","action":"advance","verb":"靠一靠"}])
	_compare("罗斯托夫这边，交给十六装去啃下来","16装夺取罗斯托夫",[{"text":"罗斯托夫这边，交给十六装去啃下来","action":"capture","verb":"啃下来"}])
	for bad in ["罗斯托夫和斯大林诺都让13装拿下","别让13装去罗斯托夫","取消13装夺取罗斯托夫","改让99装和13装夺取罗斯托夫","等13装到了再让14装拿下罗斯托夫","13装绕开罗斯托夫","只派13装一部拿下罗斯托夫"]:
		check("do not infer "+bad,Goal.Mission.split_order(s,bad,{"orders":[{"text":bad,"action":"capture"}]}).has("error"))
	check("incomplete",Goal.Mission.split_order(s,raw,{"orders":parts.slice(1)}).has("error"))
	parts[0].action="capture"
	check("no change from relief to capture",Goal.Mission.split_order(s,raw,{"orders":parts}).has("error"))


func _other_works() -> void:
	await _open("autumn-for-barbarossa","5.0","axis")
	_compare(Cases.free_afb[3],"7装、20装夺取维捷布斯克，得手后向斯摩棱斯克挺进，10摩接防奥尔沙")
	_compare("A12.8这边交给第七装甲师清理","7装清理A12.8")
	_compare("七装跟二十装这回合给我把维捷布斯克拿下来","本回合7装、20装夺取维捷布斯克")
	var timed:="让七装在两回合内把维捷布斯克拿下来"
	_compare(timed,"两回合内7装夺取维捷布斯克",[{"action":"capture","text":timed}])
	check("unclear shared limit",Goal.draft(s,"7装本回合夺取维捷布斯克，10摩向奥尔沙推进").has("error"))
	await _open("fallschirmjaeger","5.1","allied")
	_compare("穆尔代克铁路桥，交给GpKil拿下来","GpKil夺取穆尔代克铁路桥")
	await _open("it-never-snows","5.12","german")
	_compare("埃因霍温这边让第十八伞兵团过去接防","18伞团接防埃因霍温")
	check("no risk to campaign routes",not Axes.handles(s,"请拟案"))


func _amend() -> void:
	await _open("rostov-41","2.1","axis")
	var raw:="两回合内13装、14装合围前方苏军，16装向斯大林诺挺进"
	dock._shortcut(raw)
	dock._approve_goal()
	check("order started",app._staff_auto_running)
	if not app._staff_auto_running:return
	dock._pause_goal()
	var g: Goal=dock._paused
	check("order paused",g!=null and not app._staff_auto_running)
	if g==null:return
	var prev:=g.mission.spec.duplicate(true)
	var before:=s.unit_state.duplicate(true)
	var line:="十六装改往塔甘罗格，其他照旧"
	var changed:=Intent.local(s,line,g)
	print("amend ",changed.get("error",""))
	check("target only",changed.get("amended",false) and changed.goal.ids==g.job.ids and changed.intent.axes[0]==prev.axes[0]
		and changed.intent.axes[1].place=="塔甘罗格" and changed.expires==g.expires)
	check("resume unchanged",Intent.local(s,"各部继续",g).get("intent",{}).get("axes")==prev.axes)
	for bad in ["改往塔甘罗格，其他照旧","13装改去罗斯托夫，其余不变","16装改去塔甘罗格，其他照旧，两回合内","维京师改去罗斯托夫，其他照旧"]:
		check("reject amendment "+bad,Intent.local(s,bad,g).has("error"))
	dock.input.text=line
	dock._interpret()
	check("local amendment preview",dock._plans.size()==1 and dock._plans[0].get("amended",false) and dock._goal_button.visible
		and not app._staff_auto_running and app._staff_client.sent.is_empty())
	check("no mutation before approval",g.mission.spec==prev and before==s.unit_state)
	dock._approve_goal()
	check("accept amendment",app._staff_auto_running and app._staff_goal.mission.spec.axes[1].place=="塔甘罗格" and app._staff_goal.expires==g.expires)
	if app._staff_auto_running:app._stop_staff_auto(false)
	s.turn+=1
	check("expired pause not reused",Intent.local(s,line,g).has("error"))


func _run() -> void:
	create_timer(180).timeout.connect(func():quit(2))
	await _free_ros()
	await _other_works()
	await _amend()
	app.queue_free()
	await _settle()
	print("Free failures ",fails)
	quit(int(fails>0))
