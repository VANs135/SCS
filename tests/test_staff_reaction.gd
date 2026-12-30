extends "res://tests/test_staff_decisions.gd"

const Reaction=Goal.Mission.Reaction

func _line(flank: bool) -> Goal:
	s.unit_state.clear()
	s._place_unit("C066","A.10.20",false)
	if flank:s._place_unit("C043","A.12.20",false)
	else:s._place_unit("C156","A.12.20",false)
	for h in ["A.14.20","A.14.21"]:s.set_control(h,"soviet")
	s.invalidate_zoc()
	var g:=Goal.new()
	var plan:=Goal.draft(s,"两回合内夺取维捷布斯克")
	if flank:plan.intent.wing={"side":"north","edge":"A.12.20","ids":["C043"]}
	check("order accepted",g.start(s,plan) and g.check(s)=="")
	print("initial ",g.poll(s))
	return g


func _move_enemy(h: String) -> void:
	s._place_unit("C156",h,false)
	s.invalidate_zoc()


func _gap() -> void:
	var g:=_line(false)
	var original:=g.job.duplicate(true)
	var expiry:=g.expires
	check("no premature pursuit",g.mission.openings.is_empty())
	s.phase=GameState.Phase.COMBAT
	_move_enemy("A.16.21")
	g.check(s)
	g.poll(s)
	check("vacancy observed after combat","A.12.20" in g.mission.openings)
	var save:=Archive._goal(g)
	g=Archive.unpack_goal(s,save)
	check("restores contact memory",g!=null and g.watch.sector.open.has("A.12.20") and g.mission.openings.is_empty())
	if g==null:return
	save.watch.sector.open["NOT_A_CELL"]=s.turn
	check("bad saved contact rejected",Archive.unpack_goal(s,save)==null)
	s.phase=GameState.Phase.EXPLOITATION
	s.begin_phase()
	g.check(s)
	print("exploit ",g.poll(s)," vacancy ",g.mission.openings," block ",s.movement_block_reason("C066"))
	var ai:=TacticalAI.new()
	ai.setup(s,"axis")
	ai.staff_mission=g.mission
	var before:=s.unit_state.duplicate(true)
	g.mission.guards.append("C066")
	check("no guard poaching",not g.mission.prepare(ai) and before==s.unit_state)
	_move_enemy("A.12.20")
	g.check(s)
	g.poll(s)
	check("reoccupied cancels","A.12.20" not in g.mission.openings and not g.mission.prepare(ai))
	check("no overshoot",not Reaction._towards(s,"A.10.20","A.16.21",g.job.points))
	_move_enemy("A.16.21")
	g.check(s)
	g.poll(s)
	var field:=s.walk_field("C066")
	var cleared:=g.mission.openings.duplicate()
	check("road ZOC lifted","A.13.20" in cleared and not s.is_enemy_zoc("A.13.20",g.side))
	var ok:=g.mission.prepare(ai)
	print("actual position ",s.unit_state.C066.hex," applied ",ok)
	var dest: String=s.unit_state.C066.hex
	var path:=s.path_from(field,dest)
	print("verified route ",path)
	check("exploitation follows real vacancy",ok and path.any(func(h):return h in cleared) and Reaction._towards(s,"A.10.20",dest,g.job.points))
	check("supply and stacking",Decisions.Supply.supplied(s,g.side,"C066") and not s.has_overstack_pending(g.side))
	check("same objective and expiry",g.job==original and expiry==g.expires)
	g.check(s)
	check("reports reason and destination","通路打开" in g.progress and Decisions.Desk.location(dest) in g.progress)
	g.poll(s)
	check("single reaction",not g.mission.prepare(ai))


func _flank() -> void:
	s.phase=GameState.Phase.MOVEMENT
	s.begin_phase()
	var g:=_line(true)
	_move_enemy("A.13.20")
	var before:=[s.unit_state.duplicate(true),s.rng.state]
	g.check(s)
	var q:=g.poll(s)
	print("flank ",q)
	check("new flank contact asks",q.get("kind")=="flank")
	if q.get("kind")!="flank":return
	var restored:=Archive.unpack_goal(s,Archive._goal(g))
	check("unanswered flank issue survives",restored!=null and restored.question==q)
	g.acknowledge(s)
	g.check(s)
	check("accepted once",g.poll(s).is_empty() and before==[s.unit_state,s.rng.state])
	_move_enemy("A.16.21")
	g.check(s)
	g.poll(s)
	_move_enemy("A.13.20")
	g.check(s)
	check("fresh contact rearmed",g.poll(s)==q)
	dock.ask(g,q)
	print("cover ",dock._reserve)
	check("offers suitable reserve",dock._reserve.get("uid")=="C066" and dock._option_button.visible and before==[s.unit_state,s.rng.state])
	if dock._reserve.is_empty():return
	var dest: String=dock._reserve.to
	s.invalidate_zoc()
	dock._answer("support")
	check("stale consent cannot move reserve",before==[s.unit_state,s.rng.state])
	dock.close()
	dock.ask(g,q)
	dock._answer("support")
	check("support executes only after approval",s.unit_state.C066.hex==dest and s.unit_state.C043.hex=="A.12.20" and g.mission.on_station(s,"C066"))
	if app._staff_auto_running:app._stop_staff_auto(false)
	g.check(s)
	check("both protected","C066" in g.mission.guards and "C043" in g.mission.guards)
	var loaded:=Archive.unpack_goal(s,Archive._goal(g))
	check("approved cover survives",loaded!=null and loaded.mission.on_station(s,"C066"))
	s.turn+=1
	check("cover duty expires",not g.mission.on_station(s,"C066"))


## 在真实地图上布置小范围的接触与脱离。只比较己方观察记录，不依赖敌军堆叠数值。
func _maps() -> void:
	for info in [["rostov-41","2.3","axis"],["it-never-snows","5.12","german"],["fallschirmjaeger","5.1","allied"]]:
		await _open(info[0],info[1],info[2])
		var friendly: Array=s.unit_state.keys().filter(func(u):return s.is_on_map(u) and s.unit_side(u)==s.active_side and s.regular_combat_unit(u) and not s.is_artillery(u))
		var opposing: Array=s.unit_defs.keys().filter(func(u):return s.unit_side(u)==s.other_side(s.active_side))
		var site:=""
		var other:=""
		var guard:=""
		for u in friendly:
			site=s.unit_state[u].hex
			for h in s._nb_list[site]:
				if s.hexes.has(h) and not s.is_exit_hex(h) and s.can_enter_for_zoc("",h,site,s.other_side(s.active_side)):
					other=h
					guard=u
					break
			if other!="":break
		check(info[0]+" placement",guard!="" and not opposing.is_empty())
		if guard=="" or opposing.is_empty():continue
		s.unit_state.clear()
		s._place_unit(guard,site,false)
		s.invalidate_zoc()
		var job:={"name":other,"verb":"抵达","points":[other],"ids":[],"side":s.active_side,"site":{}}
		var plan:=Goal.Mission.build(s,job,"本回合",["target"],[])
		plan.intent.post={"role":"road","hex":site,"uid":guard,"name":s.unit_name(guard)}
		var g:=Goal.new()
		check(info[0]+" assigned",g.start(s,plan) and g.check(s)=="")
		s._place_unit(opposing[0],other,false)
		s.invalidate_zoc()
		var contact:=Reaction.observe(s,g)
		check(info[0]+" detects road danger",contact.size()==1 and contact[0].hex==other and contact[0].name=="后路")
		var baseline:=Goal.new()
		baseline.start(s,Goal.Mission.build(s,job,"本回合",["target"],[]))
		baseline.mission.spec.post=plan.intent.post
		baseline.watch.clear()
		Reaction.begin(s,baseline)
		check(info[0]+" existing contact silent",Reaction.observe(s,baseline).is_empty())
		s.unit_state.erase(opposing[0])
		s.invalidate_zoc()
		check(info[0]+" passage reopens",Reaction.observe(s,g).is_empty() and other in g.mission.openings)
		s.turn+=2
		Reaction.observe(s,g)
		check(info[0]+" opening expires",g.mission.openings.is_empty())


func _run() -> void:
	create_timer(140).timeout.connect(func():quit(2))
	await _open("autumn-for-barbarossa","5.0","axis")
	_gap()
	_flank()
	await _maps()
	app.queue_free()
	await _settle()
	print("Reaction failures ",fails)
	quit(int(fails>0))
