extends "res://tests/test_ai_depth.gd"

const Supply = preload("res://scripts/ai/ai_front_supply.gd")

func _case_attack(work: String, scenario: String, side: String, mid: String, ids: Array, wing: int, mode := "attack") -> void:
	var s := _load(work,scenario,side)
	var nb: Array = s._nb_list[mid]
	var base: String = nb[wing]
	var second: String = nb[(wing+1)%6]
	var rear: String = s._nb_list[base][wing]
	var goal: String = s._nb_list[nb[(wing+3)%6]][(wing+3)%6]
	if work=="it-never-snows":
		s.turn=16
		s.released_divisions[s.unit_def(ids[1]).division]=true
		s.profile.scenario.supply["allied_sources"]=[base,rear]
	s._place_unit(ids[0],base,false)
	s._place_unit(ids[1],rear,false)
	s._place_unit(ids[2],mid,false)
	s._place_unit(ids[3],second,false)
	var ai := _ai(s)
	ai.evaluator.ensure()
	ai.planner.ensure()
	# 目标与局部供给人为指定，战力、通行、预览、战斗仍取各作正式数据。
	ai.planner._goal_w[goal]=5.0
	ai.planner.operations.holding=false
	ai.planner.operations.focus=goal
	if mode=="scope":
		ai.set_unit_scope([ids[1]])
	if mode=="reserved":
		ai.staff_reserved=[ids[1]]
	if mode=="cancel":
		ai.defer_moves=true
	ai.step()
	var bid := ai.breakthrough.attack
	print("FRONT ",work," ",mode,bid,ai.log_lines)
	if mode in ["reserved","scope"]:
		check(mode+" not reassigned",bid.is_empty())
	elif mode=="cancel":
		check("only planned",not bid.is_empty() and ai.pending_move.get("uid")==ids[1])
		ai.pending_move.clear()
		check("not applied",not ai.breakthrough.supported(s,side))
		ai._prepare_fire()
		check("no bonus for missing unit",ai._fire.get(mid,{}).get("support",0.0)<18.0)
	else:
		check(work+" selected weaker approach",bid.get("target")==mid)
		if not bid.is_empty():
			check(work+" same base",bid.anchor==ids[0] and s.unit_state[ids[0]].hex==base)
			check(work+" real concentration",ai.breakthrough.supported(s,side) and bid.before<bid.column and bid.column>=4)
			check(work+" two faces",s.unit_state[ids[1]].hex!=base and s.stack_count(bid.hex,side)==1)
			check(work+" did not claim early breakthrough",ai.breakthrough.fought=="")
			s.phase=GameState.Phase.BARRAGE
			s.begin_phase()
			ai._prepare_fire()
			check(work+" fire support",ai._fire.get(mid,{}).get("support",0.0)>=18.0)
			s.phase=GameState.Phase.COMBAT
			s.begin_phase()
			ai.step()
			print("FRONT combat ",work,ai.breakthrough.fought,ai.log_lines)
			check(work+" battle",ai._tried.has("combat:"+mid) and ai.breakthrough.fought==mid)
			check(work+" flank retained",s.unit_state[ids[0]].hex==base)
	s.airdrop_mod=null
	s.bridges_mod=null


func _sweep() -> void:
	for mode in ["cut","zoc","already_cut","closed","no_battle","open_route"]:
		var src := str({"zoc":"15.13","already_cut":"16.14","open_route":"17.16"}.get(mode,"17.14"))
		var s := _load("rostov-41","2.1","axis")
		s.phase=GameState.Phase.EXPLOITATION
		s.profile.entry_areas={"D":{"side":"soviet","hexes":[src]},"A":{"side":"axis","hexes":["15.17"]}}
		s._place_unit("C041","15.15",false)
		s._place_unit("C021","15.17",false)
		s._place_unit("C134","16.15",false)
		var ai := _ai(s)
		if mode!="no_battle":
			ai.breakthrough.fought="15.15"
		if mode=="closed":
			s.unit_state.C041.hex="15.16"
			s._place_unit("C135","15.15",false)
			s.invalidate_zoc()
		var old := Supply.supplied(s,"soviet","C134")
		ai.step()
		var after := Supply.supplied(s,"soviet","C134")
		var job := ai.breakthrough.sweep
		print("FRONT sweep ",mode," ",old," ",after,job,ai.log_lines)
		if mode=="cut":
			check("cuts actual supply",old and not after and job.get("cuts",[])==["16.15"])
			check("own line intact",Supply.supplied(s,"axis","C021") and Supply.supplied(s,"axis","C041"))
			check("no early supply settlement",not s.is_oos("C134"))
		elif mode in ["zoc","already_cut"]:
			check(mode+" only retreat pressure",old==after and job.get("cuts",[]).is_empty() and not job.get("blocked",[]).is_empty())
		else:
			check(mode+" no encirclement",job.is_empty())


func _run() -> void:
	_sweep()
	for mode in ["scope","reserved","cancel"]:
		_case_attack("rostov-41","2.1","axis","15.15",["C041","C021","C143","C134"],2,mode)
	_case_attack("rostov-41","2.1","axis","15.15",["C041","C021","C143","C134"],2)
	_case_attack("autumn-for-barbarossa","5.0","axis","A.13.20",["C001","C066","C175","C149"],1)
	_case_attack("fallschirmjaeger","5.3","allied","49.15",["C001","C226","C231","C238"],1)
	_case_attack("it-never-snows","5.11","allied","C.25.14",["INS-0422","INS-0661","INS-0015","INS-0098"],1)
	print("Breakthrough failures ",failures)
	quit(int(failures>0))
