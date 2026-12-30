extends "res://tests/test_staff_auto.gd"

const Goal = preload("res://scripts/ai/staff_goal.gd")
const Decisions = preload("res://scripts/ai/staff_decisions.gd")
const Archive = preload("res://scripts/ai/staff_archive.gd")


func _open(work: String, scenario: String, side: String) -> void:
	await _mount_work(work,scenario,side)
	s.dz_active=false
	s.phase=GameState.Phase.MOVEMENT
	s.begin_phase()
	app._refresh()
	await _settle()
	dock.toggle()


func _permissions() -> void:
	await _open("rostov-41","2.1","axis")
	dock._set_limit(0)
	var old := [s.state_revision,s.rng.state,s.unit_state.duplicate(true)]
	dock._shortcut("夺取罗斯托夫")
	check("advice still offers plans",dock._plans.size()==1 and dock._goal_button.disabled)
	dock._approve_goal()
	check("advice prevents all delegation",not app._staff_auto_running and not app._start_staff_auto("phase") and not app._toggle_formation_ai("any"))
	dock._set_limit(1)
	dock._approve_goal()
	check("limited authority cannot run side",not app._staff_auto_running and not app._start_staff_auto("turn"))
	check("permission changes never act",old==[s.state_revision,s.rng.state,s.unit_state])
	var snap := Archive.capture(app)
	check("scope archived",snap.staff.limits.axis==1)
	dock._set_limit(2)
	check("expanded limit still needs approval",not app._staff_auto_running and not dock._goal_button.disabled)


func _afb() -> void:
	await _open("autumn-for-barbarossa","5.0","axis")
	s.unit_state.clear()
	s._place_unit("C043","A.12.20",false)
	s._place_unit("C156","A.13.20",false)
	s._place_unit("C066","A.10.20",false)
	s.set_control("A.13.20","soviet")
	s.invalidate_zoc()
	var plan := Goal.draft(s,"扫清当面之敌")
	var g:=Goal.new()
	check("front order",g.start(s,plan) and g.check(s)=="")
	var before:=[s.unit_state.duplicate(true),s.control.duplicate(),s.rng.state]
	var risk:=g.poll(s)
	print("AFB risk ",risk)
	check("weak attack without hidden strength",risk.get("kind")=="weak")
	if risk.get("kind")!="weak":
		return
	check("start authorized goal",app._start_staff_auto("goal",{},g))
	await _settle(4)
	check("interrupt before first action",not app._staff_auto_running and dock._issue==risk and dock.card.visible and before==[s.unit_state,s.control,s.rng.state])
	print("offer ",dock._reserve)
	check("concrete mobile reserve offered",dock._reserve.get("uid")=="C066")
	var stored := Archive.capture(app)
	var decoded := Archive.restore(stored,"autumn-for-barbarossa","5.0")
	check("unanswered request persisted",decoded.has("state") and decoded.goal.question==risk)
	if decoded.has("state"):
		dock.close()
		dock.review_archive(decoded)
		dock._resume_archive()
		check("restoring is not approval",dock._issue==risk and not app._staff_auto_running and before==[s.unit_state,s.control,s.rng.state])
		decoded.state.airdrop_mod=null
		decoded.state.bridges_mod=null
	s.invalidate_zoc()
	dock._answer("support")
	check("stale consent cannot act",before==[s.unit_state,s.control,s.rng.state])
	dock.close()
	dock.ask(g,risk)
	if not dock._reserve.is_empty():
		var dest: String=dock._reserve.to
		dock._answer("support")
		check("approval sends only the named reserve",s.unit_state.C066.hex==dest and s.unit_state.C043.hex=="A.12.20" and app._staff_auto_running)
		check("reserve holds its approved staging point",g.mission.on_station(s,"C066"))
		app._stop_staff_auto(false)
	dock.close()
	s.unit_state.clear()
	for pos in ["A.14.20","A.14.21"]:
		s.set_control(pos,"axis")
	s._place_unit("C066","A.14.20",false)
	s._place_unit("C067","A.14.21",false)
	s.invalidate_zoc()
	var guard:=Goal.new()
	check("hold order",guard.start(s,Goal.draft(s,"三回合内守住维捷布斯克")) and guard.check(s)=="")
	guard.poll(s)
	s.set_control("A.14.20","soviet")
	guard.check(s)
	check("point lost",guard.poll(s).get("kind")=="lost")
	if guard.question.is_empty():
		return
	guard.acknowledge(s)
	guard.check(s)
	check("same loss does not repeat",guard.poll(s).get("kind")!="lost")
	s.set_control("A.14.20","axis")
	guard.check(s)
	guard.poll(s)
	s.set_control("A.14.20","soviet")
	guard.check(s)
	check("fresh loss rearmed",guard.poll(s).get("kind")=="lost")


func _ins() -> void:
	await _open("it-never-snows","5.12","allied")
	s.unit_state.clear()
	s.turn=3
	s._place_unit("INS-0263","E_Bot.5.15",false)
	s._place_unit("INS-0495","E_Top.41.20",false)
	s._place_unit("INS-0491","E_Bot.4.14",false)
	s.invalidate_zoc()
	var g:=Goal.new()
	check("XXX approved",g.start(s,Goal.draft(s,"拿下埃因霍温")))
	g.mission.guards=["INS-0495"]
	var watch:=Decisions.assess(s,g)
	check("real ZOC severs lead supply",watch.get("kind")=="supply")
	if not watch.is_empty():
		Decisions.accept(g.watch,watch)
		check("accepted supply risk stays silent",Decisions.assess(s,g).is_empty())
		s._place_unit("INS-0491","E_Bot.5.14",false)
		s.invalidate_zoc()
		check("screen clears risk",Decisions.assess(s,g).is_empty() and g.watch.accepted.is_empty())
		s.unit_state.erase("INS-0491")
		s.invalidate_zoc()
		check("new cut asks again",Decisions.assess(s,g).get("kind")=="supply")
	s.unit_state.clear()
	s._place_unit("INS-0526","E_Top.52.23",false)
	s._place_unit("INS-0507","E_Top.38.21",false)
	s._place_unit("INS-0448","E_Top.50.23",false)
	s.bridge_by_id("E55.25").status="blown"
	s.invalidate_bridge_index()
	s.invalidate_zoc()
	dock._set_limit(1)
	var command: Dictionary=app.campaign.parse(s,"101师夺取松镇桥。三十军向埃因霍温推进。")
	check("formation-only approval",app.campaign.install(s,command))
	app._sync_commands()
	var q:=Decisions.campaign(s,app.campaign)
	check("bridge asks for affected formation only",q.get("kind")=="bridge" and q.get("fid")=="101abn")
	dock.close()
	check("proactive bridge request",dock.ask_formation() and dock._issue==q)
	dock.close()
	check("dismiss never grants consent or repeats",not dock.ask_formation() and Decisions.campaign(s,app.campaign)==q)
	var restored := Archive.restore(Archive.capture(app),"it-never-snows","5.12")
	check("formation watch persisted",restored.has("state"))
	if restored.has("state"):
		dock.review_archive(restored)
		dock._resume_archive()
		check("formation restore requests consent again",dock._issue==q and not app._staff_auto_running)
		restored.state.airdrop_mod=null
		restored.state.bridges_mod=null
	else:
		dock.toggle()
	dock._answer("continue")
	check("no widening to full command",not app._staff_auto_running and Decisions.campaign(s,app.campaign).is_empty())
	app.campaign.clear()
	app._sync_commands()


func _fj() -> void:
	await _open("fallschirmjaeger","5.1","axis")
	var g:=Goal.new()
	check("FJ approved",g.start(s,Goal.draft(s,"占领穆尔代克铁路桥")))
	g.check(s)
	check("no premature supply alert",g.poll(s).get("kind")!="supply")
	g.mission.blocked="部署路线已失效"
	check("route cannot silently change",g.check(s)!="" and g.question.kind=="route")
	dock.ask(g,g.question)
	var restored := Archive.restore(Archive.capture(app),"fallschirmjaeger","5.1")
	if restored.has("state"):
		dock.close()
		dock.review_archive(restored)
		dock._resume_archive()
		check("route question remains actionable",dock._issue==g.question and not app._staff_auto_running)
		restored.state.airdrop_mod=null
		restored.state.bridges_mod=null
	else:
		check("route question saved",false)
	dock.close()
	var expiry := g.expires
	g.mission.course={"rows":[{"uid":"A"},{"uid":"B"}],"target":{"hex":"old"}}
	g.mission.cursor=1
	g.acknowledge(s)
	check("route revision keeps deadline",g.expires==expiry and g.mission.blocked=="")
	check("only executed deployment remains",g.mission.course.rows==[{"uid":"A"}] and g.mission.cursor==1 and g.mission.course.target.is_empty())
	g.mission.course={}
	s.turn+=2
	check("stall asks",g.check(s)!="" and g.question.get("kind")=="stall")
	if not g.question.is_empty():
		g.acknowledge(s)
		check("limited retry",g.check(s)=="" and g.expires==expiry)


func _run() -> void:
	create_timer(150).timeout.connect(func():quit(2))
	await _permissions()
	await _afb()
	await _ins()
	await _fj()
	app.queue_free()
	await _settle()
	print("Decision failures ",fails)
	quit(int(fails>0))
