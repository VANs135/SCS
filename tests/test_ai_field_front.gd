extends SceneTree

const Supply = preload("res://scripts/ai/ai_front_supply.gd")
var failures := 0

func check(label: String, ok: bool) -> void:
	print("PASS " if ok else "FAIL ",label)
	if not ok:
		failures+=1


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_case("autumn-for-barbarossa","5.0","axis","A.13.20",["C001","C002","C066","C075","C076","C077"])
	_case("fallschirmjaeger","5.3","allied","49.15",["C001","C002","C226","C269","C270","C271"])
	_case("it-never-snows","5.11","allied","C.25.14",["INS-0422","INS-0428","INS-0661","INS-0015","INS-0016","INS-0017"])
	print("Field front failures ",failures)
	quit(int(failures>0))


func _case(work: String, scenario: String, side: String, center: String, ids: Array) -> void:
	var s := GameState.new()
	check(work+" loads",s.load_work(work,scenario,1944))
	s.setup_active=false
	s.dz_active=false
	s.unit_state.clear()
	s.active_side=side
	s.phase=GameState.Phase.MOVEMENT
	s.reinforcement_hold_pending=false
	s.due_reinforcements.clear()
	var nb: Array = s._nb_list[center]
	var mobile: String = ids[2]
	var origin: String = s._nb_list[s._nb_list[nb[0]][0]][0]
	if work=="it-never-snows":
		s.turn=16
		s.released_divisions[s.unit_def(mobile).division]=true
		s.profile.scenario.supply["allied_sources"]=[origin]
	if work=="fallschirmjaeger":
		s.turn=2
		check("no supply judgment in FJ opening",not Supply.judged(s,side))
		s.turn=3
	s._place_unit(ids[0],center,false)
	s._place_unit(mobile,origin,false)
	for i in 3:
		s._place_unit(ids[3+i],nb[2*i+1],false)
	s.invalidate_zoc()
	s.begin_phase()
	check(work+" pocket cut",not Supply.supplied(s,side,ids[0]))
	var view := Supply.preview(s,mobile,nb[0])
	check(work+" independent preview",view.unit_state[mobile].hex==nb[0] and s.unit_state[mobile].hex==origin and not Supply.supplied(s,side,ids[0]))
	var ai := TacticalAI.new("veteran")
	ai.setup(s,side)
	ai.begin_half_turn()
	ai.defer_moves=false
	ai.step()
	print("LINE ",work," cut ",origin,nb,ai.log_lines,ai.field_front.exempt,ai.field_front.guards)
	check(work+" restore supply",Supply.supplied(s,side,ids[0]) and ai.field_front.guards.has(mobile))
	check(work+" helper supplied",Supply.supplied(s,side,mobile))
	# 一支步兵守住接触线，余兵可攻击。目标两侧没有形成反击夹角。
	s.unit_state.clear()
	s._place_unit(ids[0],nb[0],false)
	s._place_unit(ids[1],nb[1],false)
	s._place_unit(mobile,nb[1] if work=="fallschirmjaeger" else nb[0],false)
	s._place_unit(ids[3],center,false)
	s.invalidate_zoc()
	s.begin_phase()
	ai=TacticalAI.new("veteran")
	ai.setup(s,side)
	ai.begin_half_turn()
	ai.defer_moves=false
	for i in 4:
		if not ai.step().acted:
			break
	print("LINE ",work," chase ",ai.field_front.guards,ai.field_front.pursuit,ai.log_lines,ai.field_front.exempt)
	check(work+" hold front",ai.field_front.guards.has(ids[0]) and s.unit_state[ids[0]].hex==nb[0])
	if work=="fallschirmjaeger":
		check("FJ threatened objective kept",ai.planner.is_reserved(ids[0]))
		var uk: String = s.unit_defs.keys().filter(func(u):return s.unit_def(u).get("nation")=="uk")[0]
		check("FJ independent British trace",is_same(Supply.trace(s,side,uk),s.profile.supply_map_for(s,"uk")))
	check(work+" use surplus",not ai.field_front.guards.has(mobile) and ai.field_front.pursuit.has(center))
	ai.set_unit_scope([mobile])
	ai.step()
	check(work+" respect player scope",not ai.field_front.active and ai.field_front.guards.is_empty())
	s.airdrop_mod=null
	s.bridges_mod=null
