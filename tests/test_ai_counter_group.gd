extends SceneTree

var failures := 0
var difficulty := "ace"

func check(label: String, ok: bool) -> void:
	print("PASS " if ok else "FAIL ",label)
	if not ok:
		failures += 1


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	for level in ["veteran","ace","historical"]:
		difficulty = level
		_both_sides()
	print("Group counterattack failures ",failures)
	quit(int(failures>0))


func _both_sides() -> void:
	_case("autumn-for-barbarossa","5.0","axis","A.13.20",["C001","C002","C029","C030","C175"])
	_case("rostov-41","2.1","axis","15.15",["C041","C042","C001","C037","C142"])
	_case("fallschirmjaeger","5.3","allied","49.15",["C001","C002","C037","C225","C231"])
	_case("it-never-snows","5.11","allied","C.25.14",["INS-0422","INS-0428","INS-0478","INS-0479","INS-0015"])
	_case("it-never-snows","5.12","german","E_Top.42.21",["INS-0107","INS-0108","INS-0102","INS-0103","INS-0416"])
	_case("autumn-for-barbarossa","5.0","soviet","A.13.20",["C075","C076","C149","C150","C037"])
	_case("rostov-41","2.1","soviet","15.15",["C067","C068","C137","C138","C001"])
	_case("fallschirmjaeger","5.3","axis","49.15",["C269","C270","C232","C264","C002"])


func _case(work: String, scenario: String, side: String, target: String, ids: Array) -> void:
	# ids 按两翼守军、两支预备队、敌方目标的顺序排列。
	var modes := ["solo","pair"]
	if scenario=="5.12":
		modes.push_front("reserved")
	if work=="autumn-for-barbarossa" and side=="axis":
		modes.push_front("river")
	if work=="rostov-41" and side=="axis":
		modes.append("interrupted")
	for mode in modes:
		_position(work,scenario,side,target,ids,mode)


# 每个局面单独载入。过桥决定、控制权和战斗记录不可沿用上一例。
func _position(work: String, scenario: String, side: String, target: String, ids: Array, mode: String) -> void:
	var s := GameState.new()
	check(work+" loads",s.load_work(work,scenario,1944))
	s.setup_active=false
	s.dz_active=false
	s.unit_state.clear()
	s.active_side=side
	s.phase=GameState.Phase.MOVEMENT
	s.reinforcement_hold_pending=false
	s.due_reinforcements.clear()
	var nb: Array=s._nb_list[target]
	var a: String=nb[0]
	var b: String=nb[3]
	if work=="autumn-for-barbarossa":
		a=nb[1]
		b=nb[4]
	if work=="it-never-snows":
		a=nb[4]
		b=nb[1]
		s.turn=16 if scenario=="5.11" else 6
		if side=="allied":
			s.profile.scenario.supply["allied_sources"]=["C.24.11","C.26.16"]
	var label := difficulty+" "+work+" "+scenario+" "+side
	if mode=="river":
		a=nb[0]
		b=nb[3]
	s._place_unit(ids[0],a,false)
	s._place_unit(ids[1],b,false)
	s._place_unit(ids[4],target,false)
	var origin: String = s._nb_list[a][nb.find(a)]
	if scenario=="5.12":
		origin = "E_Top.40.20" if mode=="reserved" else "E_Top.42.19"
	s._place_unit(ids[2],origin,false)
	if mode!="solo":
		s._place_unit(ids[3],s._nb_list[b][nb.find(b)],false)
	if work=="autumn-for-barbarossa" and side=="soviet":
		s.unit_state[ids[4]].dg=true
	s.invalidate_zoc()
	s.begin_phase()
	var core:=TacticalAI.new(difficulty)
	core.setup(s,side)
	core.begin_half_turn()
	core.defer_moves=mode=="interrupted"
	core.step()
	if mode=="interrupted":
		# 模拟动画移动被中断，第一支部队尚在出发格。
		var lead: String = core.pending_move.get("uid","")
		var wing: String = core.line_screen.orders.get(lead,{}).get("partner","")
		check(label+" lead pending",wing!="" and not s.can_attack_from(lead,target))
		core.pending_move.clear()
		core.step()
		check(label+" no isolated follow-up",not core.line_screen.committed.has(wing))
	elif mode=="river":
		check(label+" crossing too costly",core.line_screen.counters.has(target) and core.line_screen.orders.is_empty())
	elif mode=="reserved":
		check(label+" keeps objective",core.planner.is_reserved(ids[2]) and s.unit_state[ids[2]].hex=="E_Top.40.20" and core.line_screen.orders.is_empty())
	elif mode=="solo":
		check(label+" no solo order",core.line_screen.counters.has(target) and core.line_screen.orders.is_empty())
	else:
		core.step()
		check(label+" committed both",core.line_screen.committed.get(ids[2])==target and core.line_screen.committed.get(ids[3])==target)
		check(label+" two approaches",s.unit_state[ids[2]].hex!=s.unit_state[ids[3]].hex and s.can_attack_from(ids[2],target) and s.can_attack_from(ids[3],target))
		check(label+" anchors",s.unit_state[ids[0]].hex==a and s.unit_state[ids[1]].hex==b)
		var forecast := s.forecast_combat(target,ids.slice(2,4))
		check(label+" adjusted odds",int(forecast.column)+int(forecast.shift)>=4)
		s.phase=GameState.Phase.COMBAT
		s.begin_phase()
		core.defer_moves=true
		core.step()
		var attackers: Array = core.pending_combat.get("attacker_ids",[])
		check(label+" attackers",ids[2] in attackers and ids[3] in attackers)
		check(label+" combat",core.counts.combat==1 and core._tried.has("combat:"+target))
	s.airdrop_mod=null
	s.bridges_mod=null
