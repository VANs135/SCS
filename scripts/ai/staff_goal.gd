extends RefCounted

## 一次明确授权的整方指挥。独立于常驻编制令，终止后不再派发动作。
const Objective = preload("res://scripts/ai/staff_objective.gd")
const Campaign = preload("res://scripts/ai/staff_campaign.gd")
const Desk = preload("res://scripts/ai/ai_command_desk.gd")
const Mission = preload("res://scripts/ai/staff_mission.gd")
const Decisions = preload("res://scripts/ai/staff_decisions.gd")
var watch := {}
var question := {}
var mission: Mission
var orders := Campaign.new()
var job := {}
var title := ""
var side := ""
var remaining := []
var progress := ""
var until_phase := false
var expires := -1
var started_phase := ""
var _best := INF
var _last_gain := 0
var _turn := 0


static func _pending(s: GameState, goal: Dictionary) -> Array:
	if goal.verb=="抵达":
		# 途中入场的部队也可以担任先头。已在场的炮兵、标记不算作战部队抵达。
		goal.ids = s.unit_state.keys().filter(func(u):
			return s.is_on_map(u) and s.unit_side(u)==goal.side and not s.is_artillery(u) and s.printed_attack(u)>0)
	return Objective.pending(s,goal)


## 只接受完整的单目标令，不能吞掉编制、否定或附加条件。
static func draft(s: GameState, raw: String) -> Dictionary:
	var request:=Mission.Courses.Strategy.extract(raw)
	if request.has("error"):return request
	if not request.is_empty():
		return Mission.Courses.Strategy.attach(_draft(s,request.text),request)
	return _draft(s,raw)


static func _draft(s: GameState, raw: String) -> Dictionary:
	var compound := Mission.parse(s,raw)
	if not compound.is_empty():
		return compound
	var hit := RegEx.create_from_string("^(?:大肥鱼[，, ]*)?(?:请)?(本阶段|当前阶段|本回合|这回合|[一二两三四五六七八九十1-9]个?回合内)?[，, ]*(?:全军)?(推进至|推进到|向(?=.+推进[。！! ]*$)|控制(?!区)|夺取|拿下|占领|攻占|收复|夺回|攻取|抢占|夺占|进占)\\s*(.+?)[。！! ]*$").search(raw)
	if hit == null:
		return {}
	var arrival := hit.get_string(2) in ["向","推进至","推进到"]
	var place := hit.get_string(3).strip_edges()
	if hit.get_string(2)=="向":
		place = place.trim_suffix("推进").strip_edges()
		if place=="前":
			return {}
	var coord := Desk._coordinate(s,place)
	var goal := Objective.new().parse(s,("抵达" if arrival else "夺取")+place,coord)
	if goal.is_empty() or goal.has("error"):
		return {"error":goal.get("error","请核对目标地名。")}
	if coord=="" and str(Objective.ALIASES.get(place,place)).to_lower().replace("’","'")!=str(goal.name).to_lower():
		return {"error":"请单独写明目标地点，或点明受令编制和各部任务。"}
	if _pending(s,goal).is_empty():
		return {"error":Objective.report(s,goal)}
	return Mission.build(s,goal,hit.get_string(1),["target"],[])


static func supports(plan: Dictionary) -> bool:
	if plan.has("goal"):
		return true
	if not plan.has("directives") or plan.has("cancel_pending") or plan.has("post_base") or plan.has("base_order"):
		return false
	return not plan.directives.is_empty() and plan.directives.values().all(func(o):
		return not o.get("deferred",false) and not o.has("resume_stack") and not o.has("post"))


func start(s: GameState, plan: Dictionary) -> bool:
	if not supports(plan) or plan.side!=s.active_side or plan.turn!=s.turn or plan.phase!=s.phase or plan.revision!=s.state_revision:
		return false
	if plan.get("intent",{}).has("axes") and not Mission.Axes.valid_assignment(s,plan.goal,plan.intent.axes):
		return false
	if not Mission.Field.valid(s,plan.get("intent",{})):return false
	if plan.has("course") and not Mission.Courses.verify(s,plan):
		return false
	side = s.active_side
	_turn = s.turn
	_last_gain = s.turn
	started_phase = s.phase_key()
	if plan.has("goal"):
		job = plan.goal.duplicate(true)
		title = plan.title if job.verb=="分进" else Objective.title(job)
		until_phase = plan.phase_only
		expires = plan.expires
		s.log_event("参谋受令　全军"+title+" "+plan.timing)
		if plan.has("intent"):
			mission = Mission.new()
			mission.spec = plan.intent.duplicate(true)
			mission.points = job.points.duplicate()
			if plan.has("course"):
				mission.course = plan.course.duplicate(true)
				s.log_event("参谋选案　"+Mission.Courses.describe(s,mission.course).replace("\n"," / "))
			if plan.has("resume"):
				var prior: Mission = plan.resume.mission
				mission.original = prior.original.duplicate(true)
				mission.holding = prior.holding
				mission.cleared = prior.cleared
				mission.contacted = prior.contacted
				mission.phase = prior.phase
				mission.attempts = prior.attempts.duplicate(true)
				watch = plan.resume.watch.duplicate(true)
				_last_gain = plan.resume._last_gain
				_best = plan.resume._best
			Mission.Reaction.begin(s,self)
			s.log_event("参谋分工　"+Mission.describe(plan).replace("\n"," / "))
	else:
		if not orders.install(s,plan):
			return false
		title = "执行各部任务"
	return true


func _distance(s: GameState, ids: Array, points: Array) -> int:
	var nearest := 9999
	for u in ids:
		if not s.is_on_map(u) or s.unit_side(u)!=side or s.is_artillery(u) or s.effective_attack(u)<=0:
			continue
		for h in points:
			nearest = mini(nearest,HexGrid.distance(s.unit_state[u].hex,h))
	return nearest


## 只依据真实控制、编制任务回执和己方位置判定。相邻、接敌或进入城内一格均不等于夺取整座城。
func check(s: GameState) -> String:
	question={}
	if s.active_side!=side:
		return ""
	var cost := 0.0
	if not job.is_empty():
		remaining = [] if job.verb in ["整顿","扫清","分进"] else _pending(s,job)
		if mission!=null:
			if mission.blocked!="":
				if (until_phase and s.phase_key()!=started_phase) or (expires>=0 and s.turn>expires):
					return _deadline("期限已到，请复核部署。")
				question=Decisions._issue("route","deployment",mission.blocked)
				return mission.blocked
			remaining = mission.update(s,job,remaining)
			if not mission.course.is_empty() and mission.course.turn==s.turn:
				for row in mission.course.rows:
					var pin:=mission.course.has("pin") and is_same(row,mission.course.rows.back())
					if mission.deploying(s) or ((row.has("relief") or pin) and s.is_on_map(row.uid) and s.unit_state[row.uid].hex==row.to):
						mission.guards.append(row.uid)
			if mission.spec.has("post"):
				var post: Dictionary = mission.spec.post
				if not s.is_on_map(post.uid) or s.unit_side(post.uid)!=side or not s.enemy_units_at(post.hex,side).is_empty():
					return "分遣队或阵位已失效，请重新部署。"
				if s.unit_state[post.uid].hex!=post.hex:
					if s.phase not in [GameState.Phase.MOVEMENT,GameState.Phase.EXPLOITATION] or s.stack_room_at(post.hex,side)<=0 \
							or not s.walk_field(post.uid).get("dist",{}).has(post.hex):
						return "分遣队无法就位，请重新部署。"
				mission.guards.append(post.uid)
		if remaining.is_empty() and (mission==null or mission.status==""):
			if mission!=null and mission.spec.has("push"):
				return "主力已在 %s 方向展开，前压任务完成。"%mission.spec.push.label
			if job.verb=="分进":
				progress=mission.axis_report
				return progress+"。"
			return title+"，目标已达成。"
		if job.verb=="分进" and remaining.is_empty():
			return mission.status
		var distance := mission.axis_distance if job.verb=="分进" else _distance(s,s.unit_state.keys(),remaining)
		progress = "%s，尚有 %d 处待控制" % [title,remaining.size()] if job.verb=="夺取" else title+"，先头尚未抵达"
		if mission!=null and mission.status!="":
			progress = mission.status
		if job.verb!="分进" and distance>0 and distance<9000:
			progress += "，最近部队相距 %d 格" % distance
		if mission!=null and mission.attempts.get("follow_window")==[s.turn,s.phase]:
			progress+="\n"+str(mission.attempts.get("follow_note",""))
		if (until_phase and s.phase_key()!=started_phase) or (expires>=0 and s.turn>expires):
			return _deadline(progress+"，期限已到。")
		cost = remaining.size()*10000.0+distance
	else:
		orders.refresh(s)
		for note in orders.notes:
			if "到期" in note or "限时任务结束" in note:
				return note+"，请复核部署。"
		if not orders.has_commands():
			return "各部任务已达成。"
		var holding := true
		for info in orders._current.values():
			if not info.secured:
				holding = false
			cost += (1+info.targets.size())*10000.0+_distance(s,info.ids,info.targets)
		progress = orders.report()
		if holding:
			return "各部已就位，后续守备请指示。"
	if cost<_best:
		_best = cost
		_last_gain = s.turn
	_turn = s.turn
	if mission!=null and mission.holding and not mission.spec.relief:
		_last_gain = s.turn
	if s.turn-_last_gain>=2:
		var reason := "连续两次行动未取得进一步进展，请调整部署。"
		question=Decisions._issue("stall","progress",reason)
		return reason
	return ""


func poll(s: GameState) -> Dictionary:
	if question.is_empty() and side==s.active_side:
		question=Decisions.assess(s,self)
	return question


func acknowledge(s: GameState) -> void:
	if question.kind=="stall":
		_last_gain=s.turn
	elif question.kind=="route":
		# 仅放弃未完成的初始部署，已完成的接防仍受保护。
		if mission.cursor==0:
			mission.course={}
		else:
			mission.course.rows=mission.course.rows.slice(0,mission.cursor)
			mission.course.target={}
			mission.course.facts={}
		mission.blocked=""
	elif mission!=null:
		Decisions.accept(watch,question)
	else:
		Decisions.accept(orders.orders[question.fid].back().watch,question)
	question={}


func _deadline(fallback: String) -> String:
	if mission!=null:
		if job.verb=="整顿":
			return "部署时限已到，请复核战线。"
		if mission.holding and not mission.spec.relief:
			return "已按令守至期限，请复核守备。"
	return fallback


func handover() -> String:
	if job.get("verb")=="分进" and (until_phase or (expires>=0 and _turn>=expires)):
		return "期限已到。"+mission.axis_report+"。"
	if until_phase or (expires>=0 and _turn>=expires):
		return _deadline("期限已到，目标尚未达成。")
	for stack in orders.orders.values():
		var o: Dictionary = stack.back()
		if o.get("single_phase",false) or (o.expires>=0 and _turn>=o.expires):
			return "限时任务结束，请复核各部进展。"
	return ""
