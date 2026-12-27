extends SceneTree

const Points = preload("res://scripts/ai/ai_secondary_points.gd")
var failures := 0


class NoDetachments extends "res://scripts/ai/ai_secondary_points.gd":
	func plan(_s: GameState, _side: String, _planner, _front, _screen, _sectors, _attack, _queue: Array, _held: Array, _walk: Callable) -> void:
		orders.clear()


func check(label: String, ok: bool) -> void:
	print("PASS " if ok else "FAIL ",label)
	failures+=int(not ok)


func _init() -> void:
	call_deferred("_run")


func _load(work: String, scenario: String, side: String) -> GameState:
	var s := GameState.new()
	check(work+" "+scenario,s.load_work(work,scenario,1944))
	s.active_side=side
	s.setup_active=false
	s.dz_active=false
	s.reinforcement_hold_pending=false
	s.due_reinforcements.clear()
	s.unit_state.clear()
	s.phase=GameState.Phase.MOVEMENT
	s.invalidate_zoc()
	return s


func _play(s: GameState, reserved := [], scoped := false) -> TacticalAI:
	s.invalidate_zoc()
	s.begin_phase()
	var ai := TacticalAI.new("veteran")
	ai.setup(s,s.active_side)
	ai.begin_half_turn()
	ai.defer_moves=false
	ai.staff_reserved=reserved
	if scoped:
		ai.unit_scope={"C014":true}
	for i in 30:
		if not ai.step().acted:
			break
	print("LINE ",s.profile.work_id," ",ai.secondary.orders," ",ai.log_lines)
	return ai


func _ros() -> void:
	var s := _load("rostov-41","2.1","axis")
	s.turn=4
	s.weather="clear"
	for h in ["29.24","39.18","25.22","54.13","45.08","46.09","47.09"]:
		s.set_control(h,"soviet")
	var layout := {"C014":"28.24","C002":"38.18","C022":"24.22","C003":"53.13","C012":"44.08","C013":"44.07","C134":"45.08"}
	for u in layout:
		s._place_unit(u,layout[u],false)
	var probe := TacticalAI.new("veteran")
	probe.setup(s,"axis")
	probe.begin_half_turn()
	probe.planner.ensure()
	var alternatives: Array = probe.planner.operations.alternatives
	print("LINE plans ",alternatives.map(func(r):return r.target))
	check("small sites considered beyond top eight",alternatives.any(func(r):return r.target in ["29.24","39.18","25.22"]))
	var before: int = s.profile.compute_vp(s).vp
	var ai := _play(s)
	check("independent detachments",ai.secondary.orders.size()>=2)
	check("assault group stays",ai.objective_attack.focus=="45.08" and not ai.secondary.orders.has("C012") and not ai.secondary.orders.has("C013"))
	check("peripheral gain",s.profile.compute_vp(s).vp>=before+7 and s.control_of("54.13")=="axis")
	for u in ai.secondary.orders:
		var h: String = ai.secondary.orders[u].dest
		check("safe "+h,s.control_of(h)=="axis" and s.supply_map("axis").has(h) and s.stack_count(h,"axis")==1)
	for h in ["46.06","47.07"]:
		s.set_control(h,"axis")
	s.set_control("47.07","soviet")
	var open := Points.sites(s,"axis",s.profile.ai_victory(s,"axis"))
	check("regain only 5-2",open.any(func(p):return p.id=="loc:Bataysk" and p.swing==3 and p.cells==["47.07"]))
	check("no entry bonus duplicated",open.all(func(p):return p.kind!="entry_only"))
	s.set_control("47.07","axis")
	var counter := Points.sites(s,"soviet",s.profile.ai_victory(s,"soviet"))
	check("break full control from one cell",counter.any(func(p):return p.id=="loc:Bataysk" and p.one and p.swing==3))
	for scoped in [false,true]:
		var guard := _load("rostov-41","2.1","axis")
		guard.set_control("29.24","soviet")
		guard._place_unit("C014","28.24",false)
		var test := _play(guard,[] if scoped else ["C014"],scoped)
		check("scope or hold "+str(scoped),test.secondary.orders.is_empty())


func _finish() -> void:
	for danger in [false,true]:
		var s := _load("rostov-41","2.1","axis")
		s.phase=GameState.Phase.EXPLOITATION
		s.set_control("7.30","soviet")
		s._place_unit("C006","7.29",false)
		if danger:
			s._place_unit("C134","7.27",false)
		var vp: int = s.profile.compute_vp(s).vp
		var ai := _play(s)
		if danger:
			check("threatened garrison stays",not ai.secondary.orders.has("C006") and s.unit_state.C006.hex=="7.29")
		else:
			check("secure both cells in exploitation",s.control_of("7.29")=="axis" and s.control_of("7.30")=="axis" and s.profile.compute_vp(s).vp==vp+3)
			check("guard tracks actual arrival",ai.field_front.guards.get("C006")=="7.30")


func _afb() -> void:
	var s := _load("autumn-for-barbarossa","5.0","axis")
	s.set_control("A.14.21","soviet")
	s._place_unit("C001","A.13.21",false)
	var vp: int = s.profile.compute_vp(s).vp
	var ai := _play(s)
	check("deny Soviet VP",ai.secondary.orders.get("C001",{}).get("gain")==2 and s.profile.compute_vp(s).vp==vp-2)
	var v: Dictionary = s.profile.ai_victory(s,"axis")
	check("draw to victory",Points._next_band(v,-22)==1)
	v.score=-22
	var critical := Points.band_targets(s,"axis",v)
	check("one point can break draw",critical.values().has(1) and not critical.has("A.14.21"))
	v.score=-23
	check("one point can draw",Points.band_targets(s,"axis",v).values().has(1))
	v.score=-24
	check("one point no longer enough",not Points.band_targets(s,"axis",v).values().has(1))
	check("Soviet draw to victory",Points._next_band(s.profile.ai_victory(s,"soviet"),22)==1)


func _fj() -> void:
	var s := _load("fallschirmjaeger","5.1","axis")
	s._place_unit("C232","5.26",false)
	var ai := _play(s)
	check("one crossing counted once",ai.secondary.orders.size()==1)
	check("cross bridge",ai.secondary.orders.get("C232",{}).get("dest")=="7.25" and s.profile.compute_vp(s).bridges>0)
	var field := _load("fallschirmjaeger","5.2","axis")
	var v: Dictionary = field.profile.ai_victory(field,"axis")
	for p in v.paths:
		if p.kind=="airfield":
			p.aa_blockers=["blocked"]
	check("AA covered airfield excluded",Points.sites(field,"axis",v).is_empty())


func _ins() -> void:
	for number in range(1,13):
		var side := "german" if number==8 else "allied"
		var s := _load("it-never-snows","5."+str(number),side)
		var v: Dictionary = s.profile.ai_victory(s,side)
		for path in v.paths:
			if path.kind in ["control_hexes","control_ring"] and path.side==side:
				for h in path.hexes:
					s.set_control(h,s.other_side(side))
		v=s.profile.ai_victory(s,side)
		var options := Points.sites(s,side,v)
		print("LINE INS ",number," ",options.map(func(p):return [p.id,p.cells.size(),p.swing]))
		if number in [6,7,8,9,11,12]:
			check("actual territory only "+str(number),options.size()==1 and options[0].swing==(2 if number==11 else 0))
		else:
			check("no generic points "+str(number),options.is_empty())
		if number in [7,8,11,12]:
			check("whole group required",not options.is_empty() and not options[0].one and options[0].cells.size()>1)


func _rhine() -> void:
	var s := _load("it-never-snows","5.9","allied")
	var h := "A.45.14"
	s._place_unit("INS-0619",h,false)
	s._place_unit("INS-0620",h,false)
	var v: Dictionary = s.profile.ai_victory(s,"allied")
	var pair: Array = Points.sites(s,"allied",v).filter(func(o):return o.kind=="adjacent_occupied")
	check("two in same hex do not qualify",pair.size()==1 and not pair[0].cells.is_empty())
	if pair.is_empty() or pair[0].cells.is_empty():
		return
	check("north bank only",pair[0].cells.all(func(n):return s.profile.hex_north_of_rhine(n) and n!=h))
	var n: String = pair[0].cells[0]
	s._place_unit("INS-0620",n,false)
	s._place_unit("INS-0617","A.49.6",false)
	v=s.profile.ai_victory(s,"allied")
	check("only one pair held",v.paths.any(func(p):return p.kind=="adjacent_occupied" and p.met and p.hexes.size()==2))


## 同一部署只开关分兵指令，双方仍使用相同的作战方向候选表。
func _opening(scenario: String, detach: bool) -> void:
	var s := GameState.new()
	check(scenario,s.load_work("rostov-41",scenario,1944))
	s.setup_auto_all()
	s.setup_active=false
	s.active_side="axis"
	s.phase=GameState.Phase.MOVEMENT
	s.reinforcement_hold_pending=false
	s.due_reinforcements.clear()
	s.begin_phase()
	var ai := TacticalAI.new("veteran")
	if not detach:
		ai.secondary=NoDetachments.new()
	ai.setup(s,"axis")
	ai.begin_half_turn()
	ai.defer_moves=false
	var before: int = s.profile.compute_vp(s).vp
	for step in 130:
		if not ai.step().acted:
			break
	var supply := s.supply_map("axis")
	var cut := s.unit_state.keys().filter(func(u):return s.is_on_map(u) and s.unit_side(u)=="axis" and not supply.has(s.unit_state[u].hex))
	print("LINE opening ",scenario," detach ",detach," VP ",before," -> ",s.profile.compute_vp(s).vp," cut ",cut.size()," ",ai.secondary.orders)
	if scenario=="2.1":
		for phase in [GameState.Phase.BARRAGE,GameState.Phase.COMBAT,GameState.Phase.EXPLOITATION]:
			s.phase=phase
			s.begin_phase()
			for step in 100:
				if not ai.step().acted:
					break
		print("LINE exploit ",detach," VP ",s.profile.compute_vp(s)," ",ai.secondary.orders," C006 ",s.unit_state.C006.hex," guard ",ai.field_front.guards.get("C006")," hold ",ai.planner.reserves.get("C006"))


func _run() -> void:
	if "--openings" in OS.get_cmdline_user_args():
		for sc in ["2.1","2.3","2.4"]:
			for detach in [false,true]:
				_opening(sc,detach)
		quit(int(failures>0))
		return
	_ros()
	_finish()
	_afb()
	_fj()
	_ins()
	_rhine()
	print("secondary failures ",failures)
	quit(int(failures>0))
