extends "res://tests/test_staff_auto.gd"

const Goal = preload("res://scripts/ai/staff_goal.gd")


func _ready_for(phase: int) -> void:
	s.phase = phase
	s.begin_phase()
	app._refresh()
	await _settle()
	if not dock.card.visible:
		dock.toggle()


func _check_target(work: String, scenario: String, side: String, text: String) -> void:
	await _mount_work(work,scenario,side)
	await _ready_for(GameState.Phase.COMBAT)
	var snap := [s.state_revision,s.rng.state]
	dock._shortcut(text)
	var valid: bool = not dock._plans.is_empty() and dock._plans[0].has("goal")
	check(work+" target from combat / preview only",valid and dock._goal_button.visible and not dock._confirm.visible and snap==[s.state_revision,s.rng.state])
	if not valid:
		print(dock.response.text)
		return
	var plan: Dictionary = dock._plans[0]
	if work=="it-never-snows":
		check("INS 5.12 seven control points",plan.goal.points.size()==7)
	var g := Goal.new()
	check(work+" valid objective",g.start(s,plan) and g.check(s)=="" and not g.remaining.is_empty())
	dock._approve_goal()
	check(work+" approval enters continuous command",app._staff_auto_running and dock._stop.visible)
	await process_frame
	dock._stop_auto()
	var rev := s.state_revision
	await _settle()
	check(work+" stop invalidates continuation",not app._staff_auto_running and app._staff_goal==null and rev==s.state_revision)


func _ros() -> void:
	await _mount_work("rostov-41","2.1","axis")
	await _ready_for(GameState.Phase.MOVEMENT)
	check("no widened authority",Goal.draft(s,"这支部队拿下罗斯托夫").is_empty() and Goal.draft(s,"不要拿下罗斯托夫").is_empty() and Goal.draft(s,"攻占罗斯托夫后撤退").has("error"))
	var arrival := Goal.draft(s,"向罗斯托夫推进")
	check("arrival is distinct from capture",arrival.get("goal",{}).get("verb","")=="抵达" and Goal.draft(s,"向前推进").is_empty())
	var limit := Goal.draft(s,"两回合内拿下罗斯托夫")
	check("deadline recognized",limit.get("expires",-1)==s.turn+1)
	var guard := Goal.new()
	check("goal starts before stalling",guard.start(s,limit) and guard.check(s)=="")
	var open := Goal.new()
	open.start(s,Goal.draft(s,"控制罗斯托夫"))
	open.check(s)
	s.turn+=2
	check("expiry differs from stalled operation","期限已到" in guard.check(s) and "未取得" in open.check(s))
	s.turn-=2
	var stale := limit.duplicate(true)
	stale.revision -= 1
	check("stale goal rejected",not app._start_staff_auto("goal",stale))
	var dest := ""
	for u in s.unit_state:
		if not s.is_on_map(u) or s.unit_side(u)!="axis" or s.effective_attack(u)<=0 or s.movement_block_reason(u)!="":
			continue
		for h in s.reachable(u):
			if s.hex_units_side(h,"axis").is_empty() and not s.is_exit_hex(h) and not s.is_enemy_zoc(h,"axis") and s.enemy_units_at(h,"axis").is_empty():
				dest = h
				break
		if dest!="":
			break
	check("reachable alternative point",dest!="")
	if dest!="":
		s.set_control(dest,"soviet")
		dock._shortcut("拿下"+Desk.location(dest))
		dock._approve_goal()
		await _wait_auto()
		await _settle()
		check("stops in movement upon genuine control",s.control_of(dest)=="axis" and s.phase==GameState.Phase.MOVEMENT and "目标已达成" in dock.response.text)
		print("goal result ",dest," ",s.control_of(dest)," ",dock.response.text)
	if not dock.card.visible:
		dock.toggle()
	dock._shortcut("本阶段拿下罗斯托夫")
	dock._approve_goal()
	await _wait_auto()
	await _settle()
	check("phase deadline without false success",s.active_side=="axis" and not app._staff_auto_running and ("期限已到" in dock.response.text or "目标已达成" in dock.response.text))


func _pve_goal(cancel: bool) -> void:
	await _mount_work("rostov-41","2.1","axis","PVE")
	# ROS 开局可能正在播放苏军行动，等动画交还控制再下令。
	for frame in 3000:
		if not app._ai_running:
			break
		await process_frame
	await _ready_for(GameState.Phase.EXPLOITATION)
	dock._shortcut("拿下罗斯托夫")
	check("PVE preview before delegation",dock._goal_button.is_visible_in_tree())
	dock._approve_goal()
	var seen := false
	var resumed := false
	var n := 0
	while app._staff_auto_running and n<3000:
		n+=1
		await process_frame
		if app._staff_waiting_enemy:
			seen = true
			if cancel:
				dock._stop_auto()
				check("enemy command remains active on cancellation",app._ai_running and not app._staff_auto_running)
				break
		elif seen and app._staff_auto_running and s.active_side=="axis":
			resumed = true
			dock._stop_auto()
			break
	print("PVE goal ",s.active_side," ",s.turn," ",dock.response.text)
	check("opponent runs independently",seen)
	if cancel:
		while app._ai_running and n<5000:
			n+=1
			await process_frame
		await _settle()
		check("cancel during enemy prevents resume",not app._ai_running and not app._staff_auto_running and app._staff_goal==null and s.active_side=="axis")
	else:
		check("automatic own-side resumption",resumed)


func _run() -> void:
	await _check_target("autumn-for-barbarossa","5.0","axis","夺取斯摩棱斯克")
	await _check_target("fallschirmjaeger","5.1","axis","占领穆尔代克铁路桥")
	await _check_target("it-never-snows","5.12","allied","拿下埃因霍温")
	dock._shortcut("三十军向埃因霍温推进，前进时务必扫清当面之敌")
	check("INS retains scoped approval alongside whole side",dock._confirm.visible and dock._goal_button.visible and not dock._plans.is_empty())
	dock._approve_goal()
	check("temporary goal does not leak to normal formation commands",app._staff_auto_running and not app.campaign.has_commands())
	dock._stop_auto()
	await _ros()
	await _ready_for(GameState.Phase.EXPLOITATION)
	dock._shortcut("推进至罗斯托夫")
	dock._approve_goal()
	await _wait_auto()
	check("SOLO never commands the opposing side",s.active_side=="soviet" and not app._ai_running and not app._staff_auto_running)
	await _pve_goal(false)
	await _pve_goal(true)
	app.queue_free()
	print("STAFF GOAL FAILURES ",fails)
	quit(1 if fails else 0)
