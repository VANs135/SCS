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
	check("INS loads",s.load_work("it-never-snows","5.11",-2043163447675098449))
	s.unit_state.clear()
	s.setup_active=false
	s.dz_active=false
	s.due_reinforcements.clear()
	s.active_side="allied"
	s.turn=14
	s.phase=GameState.Phase.MOVEMENT
	s.reinforcement_hold_pending=false
	s.released_divisions[s.unit_def("INS-0661").division]=true
	var positions := {"INS-0422":"C.24.13","INS-0428":"C.26.14","INS-0449":"C.24.13","INS-0661":"C.26.14","INS-0098":"C.25.19"}
	for u in positions:
		s._place_unit(u,positions[u],false)
	s.invalidate_zoc()
	s.begin_phase()
	var core:=TacticalAI.new("ace")
	core.setup(s,"allied")
	core.begin_half_turn()
	core.defer_moves=false
	check("acted",core.step().acted)
	check("AT fills gap",s.unit_state["INS-0449"].hex=="C.25.14")
	check("wings held",core.line_screen.posts.size()==3 and core.line_screen.posts.has("INS-0422") and core.line_screen.posts.has("INS-0428"))
	check("mobile remains free",not core._combat_reserved().has("INS-0661"))
	s.phase=GameState.Phase.COMBAT
	core.line_screen.prepare(s,"allied",core.planner,core.evaluator,core._walk_cached,[])
	check("screen stays in combat",core._combat_reserved().has("INS-0449"))
	check("no advance",core.choose_advance_units("C.25.15",["INS-0449"]).is_empty())
	core.set_unit_scope(["INS-0449"])
	core.step()
	check("player scope overrides",core.line_screen.posts.is_empty())
	s.unit_state.erase("INS-0098")
	s.invalidate_zoc()
	core.line_screen.prepare(s,"allied",core.planner,core.evaluator,core._walk_cached,[])
	check("no visible threat",core.line_screen.posts.is_empty())
	s.airdrop_mod=null
	s.bridges_mod=null
	for row in [["autumn-for-barbarossa","5.0","axis","A.13.20"],["rostov-41","2.1","axis","15.15"],["fallschirmjaeger","5.3","allied","49.15"]]:
		_case(row[0],row[1],row[2],row[3])
	quit(int(failures>0))


func _case(work: String, scenario: String, side: String, gap: String) -> void:
	var s := GameState.new()
	check(work+" loads",s.load_work(work,scenario,1944))
	s.setup_active=false
	s.unit_state.clear()
	s.active_side=side
	s.phase=GameState.Phase.MOVEMENT
	s.reinforcement_hold_pending=false
	var inf := []
	var fast := []
	for u in s.unit_defs:
		var d := s.unit_def(u)
		if d.get("attack",0)<=0 or d.get("movement",0)<=0 or s.is_artillery(u) or s.is_bridging_unit(u):
			continue
		if s.profile.has_method("counts_for_stacking") and not s.profile.counts_for_stacking(d):
			continue
		if d.side==side and not d.get("exploit",false) and d.movement<9:
			inf.append(u)
		if d.side!=side and (d.movement>=9 or d.get("exploit",false)):
			fast.append(u)
	check(work+" forces",inf.size()>=3 and not fast.is_empty())
	if inf.size()<3 or fast.is_empty():
		return
	var nb: Array=s._nb_list[gap]
	var enemy: String=nb[1]
	for i in 3:
		enemy=s._nb_list[enemy][1]
	s._place_unit(inf[0],nb[0],false)
	s._place_unit(inf[1],nb[3],false)
	s._place_unit(inf[2],nb[0],false)
	s._place_unit(fast[0],enemy,false)
	s.invalidate_zoc()
	var core:=TacticalAI.new("ace")
	core.setup(s,side)
	core.begin_half_turn()
	core.evaluator.ensure()
	core.line_screen.prepare(s,side,core.planner,core.evaluator,core._walk_cached,[])
	check(work+" gap",gap in core.line_screen.posts.values())
	core.defer_moves=false
	core.step()
	check(work+" deployed",s.hex_units_side(gap,side).size()==1)
