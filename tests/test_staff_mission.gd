extends "res://tests/test_staff_auto.gd"

const Goal = preload("res://scripts/ai/staff_goal.gd")
const RAW = "先用部队侦察维捷布斯克城外部队，然后空袭削弱，再用装甲单位突袭，务必在本回合打下维捷布斯克，别的方向也要拿装甲部队打突破，然后步兵去维持战线完整"


func _open(work: String, scenario: String, side: String) -> void:
	await _mount_work(work,scenario,side)
	s.phase = GameState.Phase.MOVEMENT
	s.begin_phase()
	app._refresh()
	await _settle()
	dock.toggle()


func _afb() -> void:
	await _open("autumn-for-barbarossa","5.0","axis")
	var before := [s.state_revision,s.rng.state,s.air_remaining("axis"),s.unit_state.duplicate(true)]
	dock._shortcut(RAW)
	check("original command preview only",before==[s.state_revision,s.rng.state,s.air_remaining("axis"),s.unit_state])
	check("one whole-side approval",dock._plans.size()==1 and dock._goal_button.visible and not dock._confirm.visible)
	if dock._plans.is_empty():
		print(dock.response.text)
		return
	var plan: Dictionary = dock._plans[0]
	check("ordered compound tasks",plan.intent.tasks==["scout","air","armor","target","breakthrough","line"])
	check("deadline in mid sentence",plan.expires==s.turn and plan.goal.points.size()==2 and "A.14.21" in plan.goal.points)
	check("visible risk summary, no hidden roster",plan.intent.risk.has("gaps") and not plan.intent.has("forces"))
	check("review before dispatch","空袭" in dock._moves.text and "步兵" in dock._moves.text and "全军" in dock._note.text)
	check("reject negation, different place and mixed deadlines",Goal.draft(s,"不要打下维捷布斯克").has("error")
		and Goal.draft(s,RAW.replace("侦察维捷布斯克","侦察斯摩棱斯克")).has("error")
		and Goal.draft(s,"本阶段"+RAW).has("error"))
	var named:=Goal.draft(s,"第17装甲师打下维捷布斯克")
	check("do not broaden a division order",named.has("goal") and named.goal.verb=="分进" and named.goal.ids.size()==3
		and named.goal.ids.all(func(u):return s.unit_def(u).formation=="17 Pz Div"))
	check("coordinate objective",Goal.draft(s,"打下A14.21").get("goal",{}).get("points",[])==["A.14.21"])
	dock._approve_goal()
	var commander = app._staff_auto_brain
	await _wait_auto()
	await _settle()
	check("assembly not interrupted while armor closes",dock._issue.is_empty())
	var lines := "\n".join(s.all_log_lines)
	print("AFB ",commander.counts," ",dock._receipts.get("axis","")," ",commander.brain.log_lines.filter(func(t):return "突袭" in t))
	check("visible contact before strike",lines.find("参谋侦察")>=0 and lines.find("参谋侦察")<lines.find("空袭 A.") and commander.counts.air>0)
	check("approach and overrun after air",lines.find("准备突袭")>lines.find("空袭 A.") and commander.counts.overrun>0)
	check("armor and line instructions reach executor",commander.brain.line_screen.prefer_infantry and commander.brain.staff_mission.has("breakthrough"))
	var secured := Goal.Objective.pending(s,plan.goal).is_empty()
	check("stop on control or honest deadline",not app._staff_auto_running and app._staff_goal==null and s.turn==plan.turn
		and (("目标已达成" in lines and secured) or ("期限已到" in lines and not secured)))
	check("air and stacking settled",s.air_pending_hexes().is_empty() and not s.has_overstack_pending("axis"))


func _sequence() -> void:
	await _open("autumn-for-barbarossa","5.0","axis")
	var line := Goal.draft(s,"本阶段步兵维持战线完整")
	var screen := Goal.new()
	check("no named point necessary",screen.start(s,line) and screen.check(s)=="" and screen.remaining.is_empty())
	dock._shortcut("本阶段步兵维持战线完整")
	check("no empty locator",not dock._locate_button.visible)
	dock._locate()
	dock._approve_goal()
	await process_frame
	dock._stop_auto()
	var rev := s.state_revision
	await _settle()
	check("cancel stops all support tasks",not app._staff_auto_running and app._staff_goal==null and s.state_revision==rev)
	s.unit_state.clear()
	s._place_unit("C066","A.12.20",false)
	s._place_unit("C156","A.13.20",false)
	s.set_control("A.14.20","soviet")
	s.set_control("A.14.21","soviet")
	s.invalidate_zoc()
	var clear := Goal.new()
	var chain := Goal.new()
	check("clear initial contacts only",clear.start(s,Goal.draft(s,"扫清当面之敌")) and clear.check(s)=="" and clear.remaining==["A.13.20"])
	check("clear before capture",chain.start(s,Goal.draft(s,"先扫清当面之敌，再打下维捷布斯克")) and chain.check(s)=="" and chain.remaining==["A.13.20"])
	s.unit_state.erase("C156")
	s.invalidate_zoc()
	check("clear success", "目标已达成" in clear.check(s))
	check("handoff to named objective",chain.check(s)=="" and chain.remaining.size()==2)
	var g := Goal.new()
	var order := Goal.draft(s,"打下维捷布斯克后坚守至友军接防")
	check("capture then hold",g.start(s,order) and g.check(s)=="" and not g.mission.holding)
	s._place_unit("C066","A.14.20",false)
	s._place_unit("C067","A.14.21",false)
	s.invalidate_zoc()
	check("reserve actual garrisons",g.check(s)=="" and g.mission.holding and g.mission.guards.size()==2)
	s.set_control("A.14.20","soviet")
	check("loss reopens goal",g.check(s)=="" and not g.mission.holding and g.remaining==["A.14.20"])
	s.set_control("A.14.20","axis")
	g.check(s)
	s._place_unit("C057","A.14.20",false)
	s.invalidate_zoc()
	check("partial relief insufficient",g.check(s)=="" and g.remaining==["A.14.21"])
	s._place_unit("C058","A.14.21",false)
	s.invalidate_zoc()
	check("actual relief, every point","目标已达成" in g.check(s))
	var h := Goal.new()
	check("timed guard survives stall",h.start(s,Goal.draft(s,"三回合内守住维捷布斯克")) and h.check(s)=="")
	s.turn+=2
	check("timed guard completes at handover",h.check(s)=="" and h.remaining.is_empty() and "守至期限" in h.handover())
	s.turn-=2
	s.unit_state.clear()
	s._place_unit("C066","A.12.20",false)
	s._place_unit("C067","A.12.19",false)
	s.invalidate_zoc()
	var relief := Goal.new()
	var relief_plan := Goal.draft(s,"守住A12.20，直到友军接防")
	check("single-hex hold",relief.start(s,relief_plan) and relief.check(s)=="" and relief.mission.holding)
	var brain := AiCommander.new()
	brain.setup(s,"axis","veteran")
	brain.begin_half_turn()
	brain.brain.staff_mission = relief.mission
	brain.brain.staff_reserved = relief.mission.guards.duplicate()
	brain.step()
	check("send relief unit without pulling guard",s.unit_state.C066.hex=="A.12.20" and s.unit_state.C067.hex=="A.12.20" and "目标已达成" in relief.check(s))


func _run() -> void:
	create_timer(240).timeout.connect(func():quit(2))
	await _afb()
	await _sequence()
	for item in [["rostov-41","2.1","axis","罗斯托夫"],["fallschirmjaeger","5.1","axis","穆尔代克铁路桥"],["it-never-snows","5.12","allied","埃因霍温"]]:
		await _open(item[0],item[1],item[2])
		dock._shortcut("本回合打下"+item[3]+"，步兵守线")
		var plan: Dictionary = dock._plans[0] if not dock._plans.is_empty() else {}
		check(item[0]+" shared deadline and screen",plan.has("intent") and plan.intent.tasks==["target","line"] and plan.expires==s.turn)
		if not plan.has("intent"):
			print(dock.response.text)
		elif item[0]=="it-never-snows":
			check("INS special control points",plan.goal.points.size()==7)
	app.queue_free()
	await _settle()
	print("STAFF MISSION FAILURES ",fails)
	quit(1 if fails else 0)
