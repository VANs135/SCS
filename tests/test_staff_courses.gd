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
	if index==0:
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
		var site := Web.site_payload(events,RAW,{"history":["hidden"]})
		var request := Local.payload(events,RAW,{"history":["hidden"]})
		var sent := JSON.stringify([site,request])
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
		return
	check(work+" legal",dock._plans[0].has("course") and dock._plans.all(func(p):return Courses.verify(s,p)))
	if work=="it-never-snows":
		check("INS all seven control points",dock._plans[0].goal.points.size()==7)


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
