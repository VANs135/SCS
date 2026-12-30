extends "res://tests/test_staff_intent.gd"

const Axes=Goal.Mission.Axes
const Archive=preload("res://scripts/ai/staff_archive.gd")


func _exercise(text: String, groups: Array, actions: Array) -> void:
	var before:=s.unit_state.duplicate(true)
	var side:=s.active_side
	var crowded:=s.overstack_owner_picks(side)
	dock._shortcut(text)
	print("order ",text," ",dock.response.text," ",dock._moves.text)
	check("local proposal "+text,dock._plans.size()==1 and dock._plans[0].get("intent",{}).has("axes"))
	if dock._plans.is_empty() or not dock._plans[0].get("intent",{}).has("axes"):return
	var plan: Dictionary=dock._plans[0]
	var axes: Array=plan.intent.axes
	check("formations "+side,axes.map(func(a):return a.groups)==groups)
	check("actions "+side,axes.map(func(a):return a.action)==actions)
	var orders:=[]
	for part in text.split("，"):
		orders.append({"text":part,"action":actions[orders.size()]})
	dock.input.text=text
	dock._interpret()
	dock._request()
	check("model split event",app._staff_client.sent==[{"kind":"axes"}])
	_reply({"orders":orders})
	check("model matches local before approval",dock._plans.size()==1 and dock._plans[0].get("interpreted",false) and dock._plans[0].intent==plan.intent and before==s.unit_state)
	dock._approve_goal()
	check("approved "+side,app._staff_auto_running)
	if not app._staff_auto_running:return
	var save:=Archive.restore(Archive.capture(app),s.profile.work_id,s.scenario.scenarioId)
	check("reload "+side,save.has("state") and save.goal.mission.spec.axes==axes)
	if save.has("state"):
		save.state.bridges_mod=null
		save.state.airdrop_mod=null
	await _wait_auto(500)
	if dock._issue.get("kind")=="supply":
		check("supply warning before further movement",s.phase==GameState.Phase.MOVEMENT and not app._staff_auto_running and "补给" in dock.response.text)
		dock._answer("continue")
		check("resume scoped order after approval",app._staff_auto_running)
		await _wait_auto(500)
	print("after ",s.phase," ",dock.response.text)
	for a in axes:
		var moved: Array=a.ids.filter(func(u):return s.unit_state[u].hex!=before[u].hex)
		print(a.groups," -> ",a.points," ",moved.map(func(u):return u+" "+s.unit_state[u].hex))
		check("moving "+str(a.groups),not moved.is_empty())
		if a.action=="advance":
			check("closing "+a.place,moved.any(func(u):return Axes._distance(s.unit_state[u].hex,a.points)<Axes._distance(before[u].hex,a.points)))
	check("no out-of-scope moves",before.keys().all(func(u):return s.unit_side(u)!=side or u in plan.goal.ids or before[u].hex==s.unit_state[u].hex))
	check("no new overstack "+side,s.overstack_owner_picks(side).all(func(p):return p in crowded))
	if not crowded.is_empty():
		check("hand back before overstack losses",s.phase==GameState.Phase.MOVEMENT and "堆叠上限" in dock.response.text
			and crowded[0].ids.all(func(u):return s.is_on_map(u)))


func _run() -> void:
	create_timer(300).timeout.connect(func():quit(2))
	await _open("autumn-for-barbarossa","5.0","axis")
	check("preserve combined arms",not Axes.handles(s,RAW))
	for bad in ["10师夺取奥尔沙","19装向维捷布斯克挺进","17坦清理前方敌军","7装向米乌斯河方向挺进","10摩向未知城挺进","7装、7装合围前方敌军"]:
		check("reject "+bad,Goal.draft(s,bad).has("error"))
	var auto_plan:=Goal.draft(s,"维捷布斯克方向挺进，奥尔沙方向推进")
	check("auto split",auto_plan.has("goal") and auto_plan.intent.axes[0].inferred and auto_plan.intent.axes[0].groups!=auto_plan.intent.axes[1].groups)
	await _exercise("本阶段7装、20装合围前方敌军，10摩向奥尔沙方向挺进",[["7","20"],["10mot"]],["encircle","advance"])
	await _open("autumn-for-barbarossa","5.0","soviet")
	var sov:=Goal.draft(s,"17坦清理A12.8附近敌军，17步向维捷布斯克挺进")
	check("tank vs infantry",sov.has("goal") and sov.intent.axes[0].points==["A.12.8"] and sov.intent.axes[0].groups==["17tk"] and sov.intent.axes[1].groups==["17inf"])
	await _open("fallschirmjaeger","5.1","allied")
	var bridge:=Goal.draft(s,"GpKil夺取穆尔代克铁路桥")
	check("bridge recognized",bridge.has("goal") and bridge.intent.axes[0].site.kind=="bridge")
	if bridge.has("goal"):
		var g:=Goal.new()
		check("allied ownership",g.start(s,bridge) and "已控制" in g.check(s))
		s.vp_ledger.get_or_add("bridgeControl",{})["5.26|6.25|7.25"]="axis"
		check("enemy bridge not complete",g.check(s)=="" and not g.remaining.is_empty())
		s.vp_ledger.bridgeControl.clear()
		var wrong:=bridge.duplicate(true)
		wrong.intent.axes[0].site.path=["5.26"]
		check("reject forged path",not Goal.new().start(s,wrong))
	await _exercise("本阶段GpKil向多德雷赫特桥挺进，Spui战斗群向穆尔代克公路桥挺进",[["gpkil"],["gpspui"]],["advance","advance"])
	await _open("fallschirmjaeger","5.1","axis")
	check("no paratroops before landing",Goal.draft(s,"1伞团夺取穆尔代克铁路桥").has("error"))
	var para:=s.unit_defs.keys().filter(func(u):return s.unit_def(u).get("formation")=="1FJR" and not s.is_artillery(u))
	s._place_unit(para[0],"7.25",false)
	s.invalidate_zoc()
	var crossing:=Goal.draft(s,"1伞团夺取穆尔代克铁路桥")
	var bridge_goal:=Goal.new()
	check("axis bridge requires crossing",crossing.has("goal") and bridge_goal.start(s,crossing) and bridge_goal.check(s)==""
		and Axes.directive(s,bridge_goal.mission,para[0]).targets==["5.26"])
	await _open("it-never-snows","5.12","german")
	await _exercise("本阶段18伞团向埃因霍温挺进，海因克战斗群清理E4.14附近敌军",[["18fj"],["heinkekg"]],["advance","clear"])
	await _open("it-never-snows","5.12","allied")
	check("preserve corridor",not Axes.handles(s,"82师一部占领son桥，另一部向best前进迟滞德军增援部队。三十军向埃因霍温推进，前进时务必扫清当面之敌"))
	check("no implicit Guards",Goal.draft(s,"埃因霍温方向挺进").has("error"))
	check("explicit Guards",Goal.draft(s,"近卫装甲师向埃因霍温方向挺进").has("goal"))
	check("absent airborne",Goal.draft(s,"82师合围前方敌军").has("error"))
	var armor:=s.unit_defs.keys().filter(func(u):return s.unit_def(u).get("division")=="attached to 82nd US Airborne Division")
	if not armor.is_empty():
		var uid: String=armor[0]
		check("no locked attached armor",Axes.formation(s,uid)=="")
		s.released_divisions[s.unit_def(uid).division]=true
		check("released armor belongs to 82nd",Axes.formation(s,uid)=="82abn")
	else:
		check("missing attached armor definition",false)
	await _open("rostov-41","2.1","soviet")
	var rifle:=Goal.draft(s,"30步清理9.10附近敌军，339师合围当面之敌")
	check("Rifle and Rifle Div share one group",rifle.has("goal") and rifle.intent.axes[0].ids.size()==3 and rifle.intent.axes[1].ids.size()==3)
	app.queue_free()
	await _settle()
	print("Four axes failures ",fails)
	quit(int(fails>0))
