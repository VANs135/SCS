extends SceneTree

const Screen = preload("res://scripts/ai/ai_line_screen.gd")
var failures := 0

func check(label: String, ok: bool) -> void:
	print("PASS " if ok else "FAIL ",label)
	if not ok:
		failures+=1


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_case("autumn-for-barbarossa","5.0","axis","A.13.20")
	_case("rostov-41","2.1","axis","15.15")
	_case("fallschirmjaeger","5.3","allied","49.15")
	_case("it-never-snows","5.11","allied","C.25.14")
	_handover()
	_withdraw()
	print("Sector failures ",failures)
	quit(int(failures>0))


func _ai(s: GameState) -> TacticalAI:
	var ai := TacticalAI.new("veteran")
	s.invalidate_zoc()
	s.begin_phase()
	ai.setup(s,s.active_side)
	ai.begin_half_turn()
	ai.defer_moves=false
	return ai


func _case(work: String, scenario: String, side: String, mid: String) -> void:
	var s := GameState.new()
	check(work+" loads",s.load_work(work,scenario,1944))
	s.setup_active=false
	s.dz_active=false
	s.unit_state.clear()
	s.active_side=side
	s.phase=GameState.Phase.MOVEMENT
	s.reinforcement_hold_pending=false
	s.due_reinforcements.clear()
	var nb: Array = s._nb_list[mid]
	var a: String = s._nb_list[nb[0]][0]
	var b: String = s._nb_list[nb[3]][3]
	var enemy: String = s._nb_list[s._nb_list[nb[1]][1]][2]
	var inf := []
	var fast := ""
	var mobile := ""
	for u in s.unit_defs:
		var d := s.unit_def(u)
		if d.get("attack",0)<=0 or d.get("movement",0)<=0 or s.is_artillery(u) or s.is_bridging_unit(u):
			continue
		if s.profile.has_method("counts_for_stacking") and not s.profile.counts_for_stacking(d):
			continue
		if d.side==side and not Screen._mobile(s,u):
			inf.append(u)
		if d.side!=side and Screen._mobile(s,u) and fast=="":
			fast=u
		if d.side==side and Screen._mobile(s,u) and mobile=="":
			mobile=u
	if work=="it-never-snows":
		s.turn=16
		inf=["INS-0422","INS-0428","INS-0449"]
		fast="INS-0098"
		mobile="INS-0661"
		s.released_divisions[s.unit_def(mobile).division]=true
		s.profile.scenario.supply["allied_sources"]=[a,b]
	for mode in ["foot","reserve","scope","quiet"]:
		s.unit_state.clear()
		s._place_unit(inf[0],a,false)
		s._place_unit(inf[1],b,false)
		var spare: String = mobile if mode=="reserve" else inf[2]
		s._place_unit(spare,a,false)
		if mode!="quiet":
			s._place_unit(fast,enemy,false)
		var ai := _ai(s)
		if mode=="scope":
			ai.set_unit_scope([spare])
		ai.step()
		var plan := ai.front_sectors
		print("LINE ",work,mode,[a,b,enemy,fast,spare],plan.sectors,ai.log_lines)
		if mode in ["quiet","scope"]:
			check(work+" "+mode+" no requisition",plan.orders.is_empty())
			continue
		check(work+" "+mode+" keep both wings",s.hex_units_side(a,side).size()>=1 and s.hex_units_side(b,side).size()>=1)
		if mode=="foot":
			check(work+" extend",not plan.sectors.is_empty() and plan.sectors[0].role=="screen" and s.hex_units_side(mid,side).size()==1)
		else:
			check(work+" depth",plan.orders.get(mobile,{}).get("role")=="reserve" and s.unit_state[mobile].hex==plan.orders[mobile].target)
			var post: String = s.unit_state[mobile].hex
			s.phase=GameState.Phase.EXPLOITATION
			s.begin_phase()
			ai.step()
			check(work+" reserve still covers",ai.field_front.guards.get(mobile)==post and s.unit_state[mobile].hex==post)
			s.unit_state.erase(fast)
			s.invalidate_zoc()
			ai.step()
			check(work+" release after threat gone",not ai.front_sectors.cover.has(mobile))
	s.airdrop_mod=null
	s.bridges_mod=null


func _handover() -> void:
	var s:=GameState.new()
	check("handover loads",s.load_work("rostov-41","2.1",1944))
	s.setup_active=false
	s.active_side="axis"
	s.phase=GameState.Phase.MOVEMENT
	s.reinforcement_hold_pending=false
	s.due_reinforcements.clear()
	var mid:="15.15"
	var nb: Array=s._nb_list[mid]
	for interrupted in [false,true]:
		s.unit_state.clear()
		s._place_unit("C021",mid,false)
		s._place_unit("C041",nb[0],false)
		s._place_unit("C042",nb[3],false)
		s._place_unit("C043",nb[0],false)
		s._place_unit("C067",s._nb_list[nb[1]][2],false)
		var ai:=_ai(s)
		ai.defer_moves=interrupted
		ai.step()
		print("LINE change ",ai.front_sectors.orders,ai.log_lines,ai.field_front.guards,ai.pending_move)
		check("relief assigned",ai.front_sectors.orders.values().any(func(row):return row.replaces=="C021"))
		if interrupted:
			check("pending move",ai.pending_move.get("to")==mid)
			ai.pending_move.clear()
			ai.step()
			check("original guard stays",ai.field_front.guards.has("C021") and s.unit_state["C021"].hex==mid)
		else:
			check("arrival before release",s.hex_units_side(mid,"axis").size()==2 and not ai.field_front.guards.has("C021"))


func _withdraw() -> void:
	var s:=GameState.new()
	check("withdraw loads",s.load_work("rostov-41","2.1",1944))
	s.setup_active=false
	s.active_side="axis"
	s.phase=GameState.Phase.MOVEMENT
	s.reinforcement_hold_pending=false
	s.due_reinforcements.clear()
	s.unit_state.clear()
	var mid:="15.15"
	var nb: Array=s._nb_list[mid]
	for i in 3:
		s._place_unit(["C067","C068","C069"][i],nb[i*2+1],false)
	s._place_unit("C021",mid,false)
	s._place_unit("C041","15.18",false)
	s._place_unit("C042","15.19",false)
	var ai:=_ai(s)
	# 后方守军固定，无法先派人打通封锁。
	for u in ["C041","C042"]:
		s.unit_state[u].no_move_turn=s.turn
	check("withdrawal isolated",not s.supply_map("axis").has(mid))
	ai.step()
	var pos: String = s.unit_state["C021"].hex
	print("LINE withdrawal ",ai.front_sectors.orders,ai.log_lines,ai.field_front.guards,pos)
	check("withdraw into supply",ai.front_sectors.orders.get("C021",{}).get("role")=="withdraw" and s.supply_map("axis").has(pos) and not s.is_enemy_zoc(pos,"axis"))
