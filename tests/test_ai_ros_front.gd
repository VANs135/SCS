extends SceneTree

var failures := 0

func check(label: String, ok: bool) -> void:
	print("PASS " if ok else "FAIL ",label)
	if not ok:
		failures+=1

func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_reopen()
	_pursue()
	_report_line()
	_arrival()
	if "--local" in OS.get_cmdline_user_args():
		quit(int(failures>0))
		return
	for sc in ["2.3","2.4"]:
		for side in ["axis","soviet"]:
			_opening(sc,side)
	quit(int(failures>0))


func _load(sc: String, side: String) -> GameState:
	var s := GameState.new()
	check("load "+sc,s.load_work("rostov-41",sc,-2031736158312065883))
	s.active_side=side
	s.setup_active=false
	s.reinforcement_hold_pending=false
	s.due_reinforcements.clear()
	s.phase=GameState.Phase.MOVEMENT
	return s


func _stats(s: GameState, side: String) -> Dictionary:
	var front := {}
	var occupied := {}
	var near := 0
	var unsupplied := 0
	var enemies := s.enemy_hex_set(side)
	var supply := s.supply_map(side)
	for u in s.unit_state:
		if s.unit_side(u)!=side or not s.is_on_map(u) or not s.has_zoc(u) or s.is_artillery(u):
			continue
		var h: String=s.unit_state[u].hex
		occupied[h]=true
		if enemies.keys().any(func(n):return HexGrid.distance(n,h)<=3):
			front[h]=true
		if HexGrid.distance("46.09",h)<=2:
			near+=1
		if not supply.has(h):
			unsupplied+=1
	return {"front":front.size(),"hexes":occupied.size(),"city":near,"cut":unsupplied}


func _opening(sc: String, side: String) -> void:
	var s:=_load(sc,side)
	s.begin_phase()
	var before:=_stats(s,side)
	var ai:=TacticalAI.new("ace")
	ai.setup(s,side)
	ai.begin_half_turn()
	var steps:=0
	while steps<130 and ai.step().acted:
		steps+=1
	var after:=_stats(s,side)
	print("LINE ",sc,side," ",before," -> ",after," ",ai.counts)
	check("ends movement",steps<130)
	check("no new pockets",after.cut<=before.cut)
	check("retain frontage",after.front>=before.front-2)
	check("still maneuver",ai.counts.move>=5)
	if sc=="2.4" and side=="axis":
		check("avoid concentrating in Rostov",after.city<=15)
		check("keep deployed area",after.hexes>=before.hexes-3)


func _reopen() -> void:
	var s:=_load("2.1","axis")
	s.unit_state.clear()
	var nb: Array=s._nb_list["15.15"]
	for i in 3:
		s._place_unit(["C067","C068","C069"][i],nb[i*2+1],false)
	s._place_unit("C041","15.15",false)
	s._place_unit("C021","15.18",false)
	s.invalidate_zoc()
	s.begin_phase()
	check("isolated pocket",not s.supply_map("axis").has("15.15"))
	var ai:=TacticalAI.new("ace")
	ai.setup(s,"axis")
	ai.begin_half_turn()
	ai.step()
	print("LINE reopen ",ai.log_lines,s.unit_state["C021"].hex,ai.field_front.guards)
	check("restore trace",s.supply_map("axis").has("15.15"))
	check("cover cut",ai.field_front.guards.has("C021") and s.is_enemy_zoc(s.unit_state["C021"].hex,"axis"))
	ai.step()
	check("trace remains open",s.supply_map("axis").has(s.unit_state["C041"].hex) and s.unit_state["C021"].hex=="15.16")


func _pursue() -> void:
	var s:=_load("2.1","axis")
	s.unit_state.clear()
	var city:=["45.08","45.09","46.08","46.09","47.09"]
	for i in city.size():
		s.set_control(city[i],"axis")
		s._place_unit(["C051","C052","C042","C043","C047"][i],city[i],false)
	s._place_unit("C021","45.09",false)
	s._place_unit("C028","45.09",false)
	s._place_unit("C142","43.10",false)
	s.invalidate_zoc()
	s.begin_phase()
	var ai:=TacticalAI.new("ace")
	ai.setup(s,"axis")
	ai.begin_half_turn()
	for i in 8:
		if not ai.step().acted:
			break
	print("LINE chase ",ai.log_lines,ai.field_front.pursuit,ai.counts)
	check("retain garrisons",city.all(func(h):return s.stack_count(h,"axis")>=1))
	check("pursue weak stack",ai.field_front.pursuit.has("43.10"))
	check("no overstack",_legal_stacks(s,"axis"))
	s.phase=GameState.Phase.COMBAT
	s.begin_phase()
	ai.step()
	check("fight pursuers' target",ai.counts.overrun>0 or ai._tried.has("combat:43.10"))


# su_S1_win 第十轮苏军行动落点。德军为构造的对手，不推断未记录的全盘位置。
func _report_line() -> void:
	var s:=_load("2.1","soviet")
	s.turn=10
	s.weather="mud"
	s.unit_state.clear()
	var line := {"C135":"36.09","C070":"38.10","C072":"40.10","C110":"42.10","C162":"44.11","C142":"45.13"}
	var other := {"C021":"36.07","C028":"39.08","C029":"41.08","C042":"43.09","C043":"45.09"}
	for u in line:
		s._place_unit(u,line[u],false)
	for u in other:
		s._place_unit(u,other[u],false)
	s.invalidate_zoc()
	s.begin_phase()
	var ai:=TacticalAI.new("ace")
	ai.setup(s,"soviet")
	ai.begin_half_turn()
	var cover := ["37.10","39.10","41.10","43.11"]
	var before := cover.filter(func(h):return s.zoc_hexes("soviet").has(h))
	for i in 12:
		if not ai.step().acted:
			break
	var after := before.filter(func(h):return s.zoc_hexes("soviet").has(h) or s.stack_count(h,"soviet")>0)
	print("LINE report ",before,after,ai.field_front.guards,ai.log_lines)
	check("retain observed sectors",before.size()>=3 and after.size()==before.size())
	check("line in supply",line.keys().all(func(u):return s.supply_map("soviet").has(s.unit_state[u].hex)))


func _arrival() -> void:
	var s:=_load("2.1","axis")
	s.turn=10
	s.weather="mud"
	s.unit_state.clear()
	var group: Dictionary=s.scenario.reinforcements.filter(func(r):return r.turn==10 and r.side=="axis")[0]
	for unit in group.units:
		s._place_unit(unit.unitId,"1.06",false)
		s.unit_state[unit.unitId].entry_turn=10
	s.invalidate_zoc()
	s.begin_phase()
	check("arrival overstack",not _legal_stacks(s,"axis"))
	var ai:=TacticalAI.new("ace")
	ai.setup(s,"axis")
	ai.begin_half_turn()
	for i in 6:
		if not ai.step().acted:
			break
	check("clear arrival in mud",ai.counts.move>0 and _legal_stacks(s,"axis"))


func _legal_stacks(s: GameState, side: String) -> bool:
	for h in s._occupied_stacks(side):
		if s.stack_count(h,side)>s._stack_limit_at(h,side):
			return false
	return true
