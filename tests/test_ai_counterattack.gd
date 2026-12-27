extends SceneTree

var failures := 0

func check(label: String, ok: bool) -> void:
	print("PASS " if ok else "FAIL ",label)
	if not ok:
		failures += 1

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var s := GameState.new()
	check("INS loads",s.load_work("it-never-snows","5.11",511))
	s.setup_active=false
	s.dz_active=false
	s.due_reinforcements.clear()
	s.active_side="allied"
	s.turn=16
	s.reinforcement_hold_pending=false
	var tank := "INS-0661"
	s.released_divisions[s.unit_def(tank).division]=true
	var target := "C.25.14"
	# 局部阵地测试只保留装甲分队后方的补给入口。
	s.profile.scenario.supply["allied_sources"]=["C.24.11"]
	for mode in ["weak","strong","supported","dg","oos","scope","cut"]:
		if mode=="cut":
			s.profile.scenario.supply.erase("allied_sources")
		s.unit_state.clear()
		s.phase=GameState.Phase.MOVEMENT
		s._place_unit("INS-0422","C.24.13",false)
		s._place_unit("INS-0428","C.26.14",false)
		s._place_unit(tank,"C.24.11",false)
		s._place_unit("INS-0098" if mode=="strong" else "INS-0015",target,false)
		if mode in ["supported","dg"]:
			s._place_unit("INS-0016","C.25.15",false)
		s.invalidate_zoc()
		s.begin_phase()
		if mode=="dg":
			s.unit_state["INS-0015"].dg=true
		if mode=="oos":
			s.unit_state[tank].oos=true
		var core:=TacticalAI.new("ace")
		core.setup(s,"allied")
		core.begin_half_turn()
		core.defer_moves=false
		if mode=="scope":
			core.set_unit_scope([tank])
		core.step()
		if mode=="cut":
			check("no XXX trace at launch point",not core.evaluator.in_supply("C.24.13",tank))
		if mode in ["weak","dg"]:
			check(mode+" commits",core.line_screen.committed.get(tank)==target)
			check(mode+" legal attack",s.can_attack_from(tank,target))
			check(mode+" wings hold",s.unit_state["INS-0422"].hex=="C.24.13" and s.unit_state["INS-0428"].hex=="C.26.14")
			s.phase=GameState.Phase.COMBAT
			s.begin_phase()
			core.step()
			check(mode+" combat resolved",core.counts.combat==1)
		else:
			check(mode+" no counter order",core.line_screen.committed.is_empty())
	s.airdrop_mod=null
	s.bridges_mod=null
	_contact("autumn-for-barbarossa","5.0","axis","A.13.20","C001","C002","C066","C175")
	_contact("rostov-41","2.1","axis","15.15","C041","C042","C021","C142")
	_contact("fallschirmjaeger","5.3","allied","49.15","C001","C002","C226","C231")
	quit(int(failures>0))


func _contact(work: String, scenario: String, side: String, target: String, left: String, right: String, reserve: String, enemy: String) -> void:
	var s := GameState.new()
	check(work+" loads",s.load_work(work,scenario,1944))
	s.setup_active=false
	s.unit_state.clear()
	s.active_side=side
	s.phase=GameState.Phase.MOVEMENT
	s.reinforcement_hold_pending=false
	var nb: Array=s._nb_list[target]
	s._place_unit(left,nb[0],false)
	s._place_unit(right,nb[3],false)
	s._place_unit(reserve,nb[0],false)
	s._place_unit(enemy,target,false)
	s.unit_state[enemy].dg=true
	s.invalidate_zoc()
	var core:=TacticalAI.new("ace")
	core.setup(s,side)
	core.begin_half_turn()
	core.defer_moves=false
	core.step()
	print("LINE ",work,core.counts,core.log_lines)
	check(work+" recognized",core.line_screen.counters.has(target))
	s.phase=GameState.Phase.COMBAT
	core.step()
	check(work+" fought",core.counts.combat+core.counts.overrun>=1)
