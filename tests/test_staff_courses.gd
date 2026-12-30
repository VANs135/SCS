extends "res://tests/test_staff_auto.gd"
const Courses = preload("res://scripts/ai/staff_courses.gd")
const Goal = preload("res://scripts/ai/staff_goal.gd")
const RAW = "先用部队侦察维捷布斯克城外部队，然后空袭削弱，再用装甲单位突袭，务必在本回合打下维捷布斯克，别的方向也要拿装甲部队打突破，然后步兵去维持战线完整"

const Local = preload("res://scripts/ai/deepseek_staff.gd")
const Web = preload("res://scripts/ai/web_staff.gd")


class Offline extends "res://scripts/ai/web_staff.gd":
	var calls := 0
	func send(_http: HTTPRequest, _entered: String, _intent: String, _events: Array) -> String:
		calls+=1
		return ""


func _open(work: String, scenario: String, side: String) -> void:
	await _mount_work(work,scenario,side)
	app._staff_client = Offline.new()
	s.phase = GameState.Phase.MOVEMENT
	s.begin_phase()
	app._refresh()
	await _settle()
	dock.toggle()


func _snap() -> Array:
	return [s.turn,s.phase,s.state_revision,s.rng.state,s.unit_state.duplicate(true),s.control.duplicate(),s.log_total,s.bridges.duplicate(true)]


func _afb(index: int) -> void:
	await _open("autumn-for-barbarossa","5.0","axis")
	var before := _snap()
	dock._shortcut(RAW)
	check("original command remains a single default",dock._plans.size()==1 and dock._review_button.visible and dock._review_button.text=="比较部署")
	if index==0:
		dock._preview()
		await process_frame
		dock.close()
		await _settle()
		check("cancel during route search",not dock._busy and dock._plans.is_empty() and not dock.card.visible and before==_snap())
		dock.toggle()
		dock._shortcut(RAW)
	await dock._preview()
	var choices: Array = dock._plans
	check("three deployments",choices.size()==3 and dock._next.visible and dock._goal_button.visible)
	if choices.size()<3:
		print("ERR ",dock.response.text)
		return
	var seen := []
	for p in choices:
		var rows: Array = p.course.rows
		var cells: Array = rows.map(func(r):return r.to)
		cells.sort()
		check("unique validated positions",cells not in seen and Courses.verify(s,p) and p.goal==choices[0].goal and p.expires==s.turn)
		seen.append(cells)
		print(Courses.describe(s,p.course))
	check("direct armor and bypass",choices.map(func(p):return p.course.style)==["armor","direct","flank"])
	check("cover before releasing armor",choices[0].course.rows[0].get("relief",false) and choices[0].course.rows[0].to==choices[0].course.rows[1].origin)
	var armor: Dictionary = choices[0].course.facts.trial
	var direct: Dictionary = choices[1].course.facts.trial
	var bypass: Dictionary = choices[2].course.facts.trial
	check("weighted CRT and conditional counter",armor.take==83 and armor.counter==42 and armor.hold==49 and armor.ownMax==2 and armor.enemyMin==1)
	check("no false city claim",choices.all(func(p):return p.course.facts.trial.goal==-1))
	check("bypass has flank exposure but no invented battle",bypass.take==-1 and bypass.hold==-1 and bypass.ownMax==0 and bypass.flank)
	check("independent follow-up changes retreat exposure",direct.take==42 and direct.orderGain==13 and choices[1].course.get("order",{})=={"first":"A.14.21","second":"A.13.21"})
	if index==0:
		var trial := Courses.Trial.new()
		var sample: Dictionary = choices[0].duplicate(true)
		var view := s
		for r in sample.course.rows:
			view=Courses._after(view,r)
		var picture := Desk.new().battlefield_snapshot(s)
		sample.goal.points=[sample.course.target.hex]
		trial.run(view,picture,{}, {},sample)
		check("a reachable one-hex objective counts only clean advances",sample.course.facts.trial.goal==armor.take)
		var short: Dictionary = choices[1].duplicate(true)
		short.phase_only=true
		view=s
		for r in short.course.rows:
			view=Courses._after(view,r)
		trial.run(view,picture,{}, {},short)
		check("movement deadline excludes later combat",short.course.facts.trial.take==-1 and not short.course.has("order") and short.course.facts.trial.ownMax==0)
		var bad: Dictionary = choices[0].duplicate(true)
		bad.course.rows[0].path.clear()
		check("invalid route rejected before approval",not Goal.new().start(s,bad))
		bad = choices[0].duplicate(true)
		bad.revision-=1
		check("stale rejected",not Goal.new().start(s,bad))
		var row: Dictionary = choices[0].course.rows[0].duplicate(true)
		row.cost -= 0.5
		check("cost increase requires review",Courses.check_step(s,row,null,true).is_empty())
		row.cost += 1.0
		check("cheaper same route only at runtime",Courses.check_step(s,row).is_empty() and not Courses.check_step(s,row,null,true).is_empty())
		for option in choices:
			var base := s
			for m in option.course.rows:
				var v := Courses._after(base,m)
				check("full supply trace confirms course",Courses.Supply.preserves(base,v,s.active_side,m.uid))
				base = v
		dock._locate()
		check("route visible",app.board.victory_route==choices[0].course.rows[0].path)
		dock._cycle()
		check("route cleared when switching",app.board.victory_route.is_empty())
		dock._cycle()
		dock._cycle()
	elif index==1:
		await dock._preview()
		var events: Array = dock._facts()
		check("compare explicit opt-in",dock._review.visible and app._staff_client.calls==0 and "正面推进" in dock._moves.text)
		events=events.duplicate(true)
		events[0].trial.uid="hidden"
		events[0].ids=["hidden"]
		var site := Web.site_payload(events,RAW,{"history":["hidden"]})
		var request := Local.payload(events,RAW,{"history":["hidden"]})
		var sent := JSON.stringify([site,request])
		check("same bounded trials sent by both clients",site.events[0].trial==armor and site.events[1].trial==direct and site.events==dock._facts() and "orderGain" in request.messages[1].content)
		check("no internal identifiers, history or positions",not "C057" in sent and not "hidden" in sent and not "A.13.19" in sent and "courses" in sent)
		check("invalid model selection rejected",Local.checked_advice({"choice":4,"brief":"越界"},events).has("error"))
		dock._request()
		if dock._http:
			dock._http.request_completed.emit(0,200,PackedStringArray(),JSON.stringify({"choice":2,"brief":"司令，建议集中兵力接敌。"}).to_utf8_buffer())
		check("recommendation does not execute",dock._index==1 and dock._goal_button.visible and not app._staff_auto_running and app._staff_client.calls==1)
	else:
		dock._cycle()
		dock._cycle()
	check("read-only selection",before==_snap() and dock._index==index)
	var selected: Dictionary = choices[index].course
	dock._approve_goal()
	var active = app._staff_goal
	check("approved",active!=null)
	if active==null:
		return
	for n in 50:
		if active.mission.cursor>=selected.rows.size() or not app._staff_auto_running:
			break
		await process_frame
	var actual := []
	for m in selected.rows:
		actual.append(s.unit_state[m.uid].hex)
	print("actual ",actual," ",active.mission.blocked)
	check("approved deployment executed",active.mission.cursor==selected.rows.size() and selected.rows.all(func(m):return s.unit_state[m.uid].hex==m.to))
	check("stack and prep",not s.has_overstack_pending("axis") and s.all_log_lines.any(func(l):return "参谋侦察" in l))
	if app._staff_auto_running:
		dock._stop_auto()
	await _settle()


func _other(work: String, scenario: String, command: String) -> void:
	await _open(work,scenario,"allied" if work=="it-never-snows" else "axis")
	dock._shortcut(command)
	var before := _snap()
	var t := Time.get_ticks_msec()
	await dock._preview()
	print(work," ms ",Time.get_ticks_msec()-t," plans ",dock._plans.size()," ",dock.response.text)
	check(work+" read only",before==_snap())
	if work=="fallschirmjaeger":
		check("no airborne units yet, no fake proposals",not dock._plans[0].has("course") and dock._goal_button.visible)
		s.unit_state.clear()
		s._place_unit("C231","13.17",false)
		s._place_unit("C233","13.16",false)
		s.invalidate_zoc()
		var c := Courses.new()
		var orders := c.generate(s,Goal.draft(s,"推进至13.19"))
		print("FJ ready ",orders.size()," ",c.message)
		check("FJ after arrival",not orders.is_empty() and Courses.verify(s,orders[0]))
		check("FJ no early supply judgement",orders[0].course.facts.trial.cut==-1)
		return
	check(work+" legal",dock._plans[0].has("course") and dock._plans.all(func(p):return Courses.verify(s,p)))
	check(work+" calculated a trial",dock._plans.all(func(p):return p.course.facts.has("trial")))
	if work=="it-never-snows":
		check("INS all seven control points",dock._plans[0].goal.points.size()==7 and dock._plans[0].course.facts.trial.goal==-1)
		_fog()
		_supply_branch()
		s.unit_state.clear()
		var start := "E_Top.55.24"
		var dest := "E_Top.54.24"
		var uid := "INS-0359"
		s._place_unit(uid,start,false)
		s.bridge_by_id("E55.25").status="intact"
		s.invalidate_bridge_index()
		s.invalidate_zoc()
		var field := s.walk_field(uid)
		check("open crossing",Courses._path(s,uid,dest,field)==[start,dest])
		s.bridge_by_id("E55.25").status="blown"
		s.invalidate_bridge_index()
		check("blown bridge rejects cached route",Courses._path(s,uid,dest,field).is_empty())
		s.engineer_works.append({"kind":"bridge","side":"","hex":start,"spans":[[start,dest]],"turn":1,"uid":"TEST","unit":{}})
		check("replacement span reopens crossing",Courses._path(s,uid,dest,s.walk_field(uid))==[start,dest])


func _supply_branch() -> void:
	s.unit_state.clear()
	s.turn=3
	var tip := "INS-0495"
	var guard_uid := "INS-0491"
	s._place_unit("INS-0263","E_Bot.5.15",false)
	s._place_unit(tip,"E_Top.41.20",false)
	s._place_unit(guard_uid,"E_Bot.4.14",false)
	s.invalidate_zoc()
	var before := _snap()
	var row := {"origin":"E_Top.40.20","path":["E_Top.40.20","E_Top.41.20"]}
	var danger := {"cut":0,"flank":false}
	var safe := danger.duplicate()
	var picture := Desk.new().battlefield_snapshot(s)
	var board := Courses.Trial._public_board(s,picture,tip)
	Courses.Trial._probe(board,picture,row,tip,danger)
	var covered := Courses.Supply.preview(board,guard_uid,"E_Bot.5.14")
	Courses.Trial._probe(covered,picture,row,tip,safe)
	check("INS uncovered ZOC cuts supply",danger.cut==1)
	check("INS guard neutralizes the same ZOC on branch only",safe.cut==0 and before==_snap())


func _fog() -> void:
	s.unit_state.clear()
	s.turn=4
	var h := "E_Top.42.21"
	var tip := "E_Top.42.20"
	var u := "INS-0507"
	s._place_unit("INS-0098",h,false)
	s._place_unit(u,tip,false)
	var previous := {}
	for back in ["INS-0064","INS-0102"]:
		s._place_unit(back,h,false)
		s.invalidate_zoc()
		var before := _snap()
		var pic := Desk.new().battlefield_snapshot(s)
		var p := s.forecast_combat(h,[u])
		var plan := {"course":{"rows":[{"uid":u,"origin":tip,"to":tip,"path":[tip]}],"facts":{"supply":true},
			"target":{"hex":h,"ids":[u],"raid":false,"column":Courses.Attack.column(s,s.active_side,h,p)}},
			"goal":{"verb":"夺取","points":[h],"side":"allied","site":{}}}
		var board := Courses.Trial._public_board(s,pic,u)
		check("only top survives in branch "+back,board.hex_units(h)==["INS-0098"] and not board.unit_state.has(back))
		Courses.Trial.new().run(s,pic,{}, {},plan)
		check("simulation never alters original "+back,before==_snap())
		if not previous.is_empty():
			check("hidden replacement leaves trial unchanged",previous==plan.course.facts.trial)
		previous=plan.course.facts.trial
		s.unit_state.erase(back)


func _run() -> void:
	create_timer(240).timeout.connect(func():quit(2))
	for i in 3:
		await _afb(i)
	await _other("rostov-41","2.1","拿下罗斯托夫")
	await _other("fallschirmjaeger","5.1","占领穆尔代克铁路桥")
	await _other("it-never-snows","5.12","拿下埃因霍温")
	app.queue_free()
	await _settle()
	print("STAFF COURSES FAILURES ",fails)
	quit(1 if fails else 0)
