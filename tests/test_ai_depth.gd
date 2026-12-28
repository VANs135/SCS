extends SceneTree

const Screen = preload("res://scripts/ai/ai_line_screen.gd")
var failures := 0

func check(label: String, ok: bool) -> void:
	print("PASS " if ok else "FAIL ",label)
	failures+=int(not ok)


func _init() -> void:
	call_deferred("_run")


func _load(work: String, scenario: String, side: String) -> GameState:
	var s := GameState.new()
	check(work+" "+scenario,s.load_work(work,scenario,1944))
	s.setup_active=false
	s.dz_active=false
	s.active_side=side
	s.unit_state.clear()
	s.reinforcement_hold_pending=false
	s.due_reinforcements.clear()
	s.phase=GameState.Phase.MOVEMENT
	return s


func _ai(s: GameState, level := "veteran") -> TacticalAI:
	s.invalidate_zoc()
	s.begin_phase()
	var ai := TacticalAI.new(level)
	ai.setup(s,s.active_side)
	ai.begin_half_turn()
	ai.defer_moves=false
	return ai


func _case(work: String, scenario: String, side: String, mid: String, ids: Array, wing: int) -> void:
	var s := _load(work,scenario,side)
	var nb: Array = s._nb_list[mid]
	var a: String = nb[wing]
	var b: String = nb[(wing+3)%6]
	var neck: String = nb[(wing+1)%6]
	var rear := (wing+4)%6
	var post: String = s._nb_list[nb[rear]][rear]
	var start: String = s._nb_list[post][rear]
	var armor: String = ids[2]
	if work=="it-never-snows":
		s.turn=16
		s.released_divisions[s.unit_def(armor).division]=true
		s.profile.scenario.supply["allied_sources"]=[a,b,post,start]
	for mode in ["block","flank","scope"]:
		s.unit_state.clear()
		s.phase=GameState.Phase.MOVEMENT
		s._place_unit(ids[0],a,false)
		s._place_unit(ids[1],b,false)
		s._place_unit(ids[3],mid,false)
		s._place_unit(ids[4] if mode=="flank" else ids[5],neck,false)
		s._place_unit(armor,s._nb_list[a][wing] if mode=="flank" else start,false)
		var ai := _ai(s)
		if mode=="scope":
			ai.set_unit_scope([armor])
		ai.step()
		var plan := ai.front_sectors
		var job: Dictionary = plan.orders.get(armor,{})
		var label: String = work+" "+mode
		print("DEPTH ",label," ",[mid,a,b,neck,start]," ",ai.line_screen.breaches," ",ai.line_screen.flanks," ",ai.line_screen.orders," ",plan.sectors," ",ai.log_lines)
		check(label+" wings held",s.unit_state[ids[0]].hex==a and s.unit_state[ids[1]].hex==b)
		if mode=="scope":
			check(label+" no requisition",job.is_empty() and ai.line_screen.orders.is_empty())
		elif mode=="block" and work=="fallschirmjaeger" and wing==0:
			check("FJ no crossing to rear",not s.can_enter_for_zoc(ids[3],mid,nb[4]) and not s.can_enter_for_zoc(ids[3],mid,nb[5]))
			check("FJ no guard wasted on impassable approach",job.is_empty())
		elif mode=="block":
			check(label+" second line",job.get("role")=="depth" and s.unit_state[armor].hex==job.target)
			if job.is_empty():
				continue
			var h: String = job.target
			check(label+" behind penetration",HexGrid.distance(mid,h)==2 and HexGrid.distance(neck,h)>2)
			check(label+" guard approach",plan.sectors[0].lanes.any(func(n):return Screen._projects(s,armor,h,n)))
			check(label+" legal and safe",s.stack_count(h,side)==1 and not s.is_enemy_zoc(h,side) and plan._trace_ok(s,side,armor,h))
			s.phase=GameState.Phase.EXPLOITATION
			s.begin_phase()
			ai.step()
			check(label+" remains deployed",ai.field_front.guards.get(armor)==h and s.unit_state[armor].hex==h)
			s.unit_state.erase(ids[3])
			s.invalidate_zoc()
			ai.step()
			check(label+" release",not plan.cover.has(armor))
		else:
			check(label+" flank rather than tip",ai.line_screen.committed.get(armor)==neck and s.can_attack_from(armor,neck))
			s.phase=GameState.Phase.COMBAT
			s.begin_phase()
			for i in 3:
				if not ai.step().acted:
					break
			check(label+" fight",ai._tried.has("combat:"+neck))
	s.airdrop_mod=null
	s.bridges_mod=null


func _bend() -> void:
	var s := _load("rostov-41","2.1","axis")
	var mid := "15.15"
	var nb: Array = s._nb_list[mid]
	for mode in ["pull","quiet","orders","cancel","supply"]:
		s.unit_state.clear()
		s._place_unit("C041",mid,false)
		s._place_unit("C042","15.12",false)
		s._place_unit("C137",nb[1],false)
		if mode!="quiet":
			s._place_unit("C138",nb[5],false)
		if mode=="supply":
			# 火炮被隔在前面，原格守军是它穿过敌控区的唯一补给通路。
			s._place_unit("C005",nb[0],false)
			s.unit_state.C005.no_move_turn=s.turn
			s._place_unit("C139","15.18",false)
		var ai := _ai(s)
		if mode=="supply":
			check("guns supplied through guard",s.supply_map("axis").has(nb[0]))
			check("pullback would cut guns",not ai.front_sectors.Elastic.safe_pullback(s,"axis","C041","15.13"))
		if mode=="orders":
			ai.staff_reserved=["C041"]
		if mode=="cancel":
			ai.defer_moves=true
		check("still supplied before "+mode,s.supply_map("axis").has(mid))
		ai.step()
		var dest: String = s.unit_state.C041.hex
		print("DEPTH bend ",mode," ",dest," ",ai.front_sectors.orders," ",ai.field_front.guards," ",ai.log_lines)
		if mode=="pull":
			check("pull before cut",ai.front_sectors.orders.get("C041",{}).get("role")=="fallback" and dest!=mid)
			check("linked and supplied",s.supply_map("axis").has(dest) and not s.is_enemy_zoc(dest,"axis") and HexGrid.distance(dest,"15.12")<=2)
		elif mode=="cancel":
			check("not there until arrived",ai.pending_move.get("uid")=="C041" and dest==mid)
			ai.pending_move.clear()
			ai.step()
			check("interruption",not ai.front_sectors.orders.has("C041") and s.unit_state.C041.hex==mid)
		else:
			check(mode+" no fallback",not ai.front_sectors.orders.has("C041"))
			if mode=="supply":
				check("supply corridor kept",s.unit_state.C041.hex==mid and s.supply_map("axis").has(nb[0]))


func _combined(level: String) -> void:
	var s := _load("rostov-41","2.1","axis")
	var layout := {"C041":"15.16","C042":"15.14","C134":"15.15","C142":"16.15","C021":"15.17","C028":"12.13"}
	for u in layout:
		s._place_unit(u,layout[u],false)
	var ai := _ai(s,level)
	for i in 6:
		if not ai.step().acted:
			break
	print("DEPTH combined ",level," ",ai.line_screen.committed,ai.front_sectors.orders,ai.log_lines)
	check("separate counter and depth",ai.line_screen.committed.get("C021")=="16.15" and ai.front_sectors.orders.get("C028",{}).get("role")=="depth")
	check("both wings held",s.unit_state.C041.hex=="15.16" and s.unit_state.C042.hex=="15.14")
	s.phase=GameState.Phase.COMBAT
	s.begin_phase()
	ai.step()
	check("flank battle",ai._tried.has("combat:16.15"))


func _run() -> void:
	for level in ["veteran","ace","historical"]:
		_combined(level)
	_case("rostov-41","2.1","axis","15.15",["C041","C042","C021","C134","C142","C135"],0)
	_case("autumn-for-barbarossa","5.0","axis","A.13.20",["C001","C002","C066","C149","C175","C150"],1)
	for w in [0,2,3,4]:
		_case("fallschirmjaeger","5.3","allied","49.15",["C001","C002","C226","C238","C231","C259"],w)
	_case("it-never-snows","5.11","allied","C.25.14",["INS-0422","INS-0428","INS-0661","INS-0098","INS-0015","INS-0099"],4)
	_bend()
	print("Depth failures ",failures)
	quit(int(failures>0))
