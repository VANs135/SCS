extends SceneTree

const Defense = preload("res://scripts/ai/ai_point_defense.gd")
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


func _ai(s: GameState) -> TacticalAI:
	s.invalidate_zoc()
	s.begin_phase()
	var ai := TacticalAI.new("veteran")
	ai.setup(s,s.active_side)
	ai.begin_half_turn()
	ai.defer_moves=false
	return ai


func _case(work: String, scenario: String, side: String, center: String, ids: Array, enemy: String) -> void:
	var s := _load(work,scenario,side)
	if work=="it-never-snows":
		s.turn=16
		s.profile.scenario.supply["allied_sources"]=[center]
	s._place_unit(ids[0],center,false)
	s._place_unit(ids[1],center,false)
	s._place_unit(ids[2],enemy,false)
	var ai := _ai(s)
	var before := s.unit_state.duplicate(true)
	var rev := s.state_revision
	var rng := s.rng.state
	var initial := Defense.approaches(s,side,ids[2],center,s.observed_enemies(side),ids[1],center)
	check("no state writes",rng==s.rng.state and rev==s.state_revision and before==s.unit_state)
	ai.step()
	print("DEFENSE ",work," ",center," ",enemy," ",initial," ",ai.defense.orders," ",ai.log_lines)
	if ai.defense.orders.is_empty():
		print("DEFENSE guards ",ai.field_front.guards," posts ",ai.line_screen.posts," other ",ai.field_front.exempt," ",ai.planner.reserves," ",ai.front_sectors.orders)
	check(work+" expanded",ai.defense.orders.size()==1)
	for u in ai.defense.orders:
		var post: Dictionary = ai.defense.orders[u]
		check(work+" hold",s.control_of(center)==side and s.hex_units_side(center,side).size()==1)
		check(work+" arrived",s.unit_state[u].hex==post.target and ai.field_front.guards.get(u)==post.target)
		check(work+" delay",post.after<0 or post.after>post.before or post.lanes_after<post.lanes_before)
		check(work+" coverage",s.zoc_hexes(side).has(center) and s.stack_count(post.target,side)==1)
		var enemy_field := s.walk_field(ids[2])
		var arrivals: Array = initial.lanes.keys().filter(func(h):return enemy_field.get("dist",{}).has(h))
		check(work+" actual approach cost",arrivals.size()==post.lanes_after and arrivals.all(func(h):return enemy_field.dist[h]>=post.after))
	s.airdrop_mod=null
	s.bridges_mod=null


func _counter(weak: bool) -> void:
	var s := _load("rostov-41","2.1","axis")
	s._place_unit("C041","39.18",false)
	s._place_unit("C021","38.17",false)
	s._place_unit("C142" if weak else "C067","40.18",false)
	var ai := _ai(s)
	ai.step()
	print("DEFENSE response ",ai.line_screen.counters,ai.line_screen.orders,ai.log_lines)
	check("hold center against incursion",s.unit_state.C041.hex=="39.18")
	if weak:
		check("reserve responds",ai.line_screen.committed.get("C021")=="40.18" or ai.counts.overrun>0)
		check("counterattack supplied",s.supply_map("axis").has(s.unit_state.C021.hex))
		s.phase=GameState.Phase.COMBAT
		s.begin_phase()
		ai.step()
		check("attack resolves",ai.counts.combat>0 or ai.counts.overrun>0)
	else:
		check("reserve stays",s.unit_state.C021.hex=="38.17" and not ai.secondary.orders.has("C021"))


func _capture() -> void:
	var s := _load("rostov-41","2.1","axis")
	# 巴泰斯克已经占领，右翼先取本地目标，后续梯队仍有足够移动力。
	for h in ["46.06","47.07"]:
		s.set_control(h,"axis")
	s.set_control("39.18","soviet")
	s._place_unit("C041","39.17",false)
	s._place_unit("C042","39.16",false)
	s._place_unit("C134","39.22",false)
	var ai := _ai(s)
	ai.step()
	check("capture first",s.control_of("39.18")=="axis")
	ai.step()
	print("DEFENSE capture ",ai.log_lines,ai.defense.orders)
	check("second echelon",s.stack_count("39.18","axis")==1 and not ai.defense.posts.is_empty())


func _guardrails() -> void:
	for mode in ["scope","alone","deferred","quiet","fog"]:
		var s := _load("rostov-41","2.1","axis")
		s._place_unit("C041","39.18",false)
		if mode!="alone":
			s._place_unit("C042","39.18",false)
		if mode!="quiet":
			s._place_unit("C134","39.22",false)
		var ai := _ai(s)
		if mode=="scope":
			ai.set_unit_scope(["C041"])
		ai.defer_moves=mode=="deferred"
		if mode=="fog":
			var hidden := "C142"
			s._place_unit(hidden,"39.22",false)
			s.invalidate_zoc()
			var top: String = s.visible_defenders("39.22","axis")[0]
			hidden = "C134" if top==hidden else hidden
			var a := Defense.approaches(s,"axis",top,"39.18",s.observed_enemies("axis"),"C041","39.19")
			s.unit_state[hidden].mp_spent=5.0
			s.unit_state[hidden].step_loss=true
			var b := Defense.approaches(s,"axis",top,"39.18",s.observed_enemies("axis"),"C041","39.19")
			check("hidden status ignored",a==b)
			continue
		ai.step()
		if mode=="deferred":
			var u: String = ai.pending_move.get("uid","")
			check("pending guard not counted",ai.defense.orders.has(u) and ai.defense.posts.is_empty())
			ai.pending_move.clear()
			ai.step()
			check("interrupted move never becomes guard",ai.defense.posts.is_empty())
		else:
			check(mode+" no detachment",ai.defense.orders.is_empty())
			if mode=="alone":
				check("last garrison stays",s.unit_state.C041.hex=="39.18")


func _run() -> void:
	_case("rostov-41","2.1","axis","39.18",["C041","C042","C134"],"39.22")
	_case("autumn-for-barbarossa","5.0","axis","A.14.21",["C001","C002","C149"],"A.18.21")
	_case("fallschirmjaeger","5.3","allied","13.19",["C001","C002","C232"],"13.23")
	_case("it-never-snows","5.11","allied","E_Top.41.20",["INS-0422","INS-0428","INS-0098"],"E_Top.41.24")
	_capture()
	_guardrails()
	_counter(true)
	_counter(false)
	print("Defense failures ",failures)
	quit(int(failures>0))
