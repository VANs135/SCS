extends "res://tests/test_staff_auto.gd"

const Commander = preload("res://scripts/ai/ai_commander.gd")
const OBJ := "E_Top.42.21"


func _both(work: String, scenario: String, first: String) -> void:
	var board := GameState.new()
	check("load "+work+scenario,board.load_work(work,scenario,1944))
	board.setup_auto_all()
	board.setup_active = false
	board.phase = GameState.Phase.MOVEMENT
	board.active_side = first
	board.invalidate_zoc()
	var desk := Desk.new()
	for side in [first,board.other_side(first)]:
		var label := work+scenario+" "+str(side)
		var ai := Commander.new()
		ai.setup(board,side,"veteran")
		var old := [board.rng.state,board.state_revision,board.phase,board.active_side,
			board.unit_state.duplicate(true),board.control.duplicate(true),board.turn]
		var pic := ai.battlefield_snapshot()
		var own := board.unit_state.keys().filter(func(u):return board.is_on_map(u) and board.unit_side(u)==side)
		check(label+" correct observer and force totals",pic.side==side and pic.work==work and pic.forces.count==own.size()
			and pic.contacts.size()==board.observed_enemies(side).size())
		check(label+" paths preserved",pic.objectives.paths.size()==ai.brain.planner.victory.get("paths",[]).size())
		if work=="fallschirmjaeger":
			check(label+" supply suspended",not pic.forces.supply.judged and pic.forces.supply.untraced.is_empty())
		check(label+" all active units detailed",pic.forces.units.keys()==own)
		check(label+" junctions",not pic.roads.junctions.is_empty() and pic.roads.junctions.values().all(func(j):return j.connections>=3))
		if work=="it-never-snows" and scenario=="5.12":
			var ring: Array = board.profile.vp_map_hexes(board)
			check(label+" seven sites and conditional victory",ring.size()==7 and ring.all(func(h):return pic.objectives.sites.has(h))
				and pic.objectives.paths.any(func(p):return p.get("id")=="exit_guards_major"))
		if work=="fallschirmjaeger" and scenario=="5.1":
			check(label+" multihex crossing retained",pic.objectives.paths.any(func(p):return p.get("kind")=="bridge" and p.get("route",[]).size()>=3))
		if side==first:
			check(label+" player and commander agree",desk.battlefield_snapshot(board)==pic)
			check(label+" local report","兵力" in desk.battlefield_report(board))
		check(label+" no mutation",old==[board.rng.state,board.state_revision,board.phase,board.active_side,
			board.unit_state,board.control,board.turn])
		pic.forces.count = -1
		pic.contacts.clear()
		var again := ai.battlefield_snapshot()
		check(label+" isolated copy",again.forces.count==own.size() and again.contacts.size()==board.observed_enemies(side).size())
		print(label," sites ",pic.objectives.sites.size()," junctions ",pic.roads.junctions.size()," gaps ",pic.front.gaps.size())
	if work=="fallschirmjaeger":
		board.turn = 3
		board.invalidate_zoc()
		var current := desk.battlefield_snapshot(board)
		check("FJ supply tracing activated",current.forces.supply.judged)
		check("FJ per-unit supply follows rules",current.forces.units.keys().all(func(u):return (u in current.forces.supply.untraced)==(not board.profile.unit_in_supply(board,u))))
	board.airdrop_mod = null
	board.bridges_mod = null


func _fog() -> void:
	var board := GameState.new()
	board.load_work("it-never-snows","5.12",1944)
	board.setup_auto_all()
	board.setup_active = false
	board.active_side = "allied"
	board.phase = GameState.Phase.COMBAT
	board.turn = 4
	board.unit_state.clear()
	board._place_unit("INS-0098",OBJ,false)
	board._place_unit("INS-0507","E_Top.42.20",false)
	board.invalidate_zoc()
	var desk := Desk.new()
	var single := desk.battlefield_snapshot(board)
	check("single defender exact",not single.contacts[OBJ].estimated and single.contacts[OBJ].defense==board.defense_strength(OBJ))
	var previous := {}
	for back in ["INS-0064","INS-0102"]:
		board._place_unit(back,OBJ,false)
		board.invalidate_zoc()
		var result := desk.battlefield_snapshot(board)
		var contact: Dictionary = result.contacts[OBJ]
		check("hidden defender omitted "+back,contact.estimated and contact.count==2 and not JSON.stringify(result).contains(back))
		if not previous.is_empty():
			check("same visible stack gives same analysis",previous.contacts==result.contacts and previous.front==result.front and previous.roads==result.roads)
		previous = result
		board.unit_state.erase(back)
	board.unit_state["INS-0507"].exited = true
	board.unit_state["INS-0507"].oos = true
	board.invalidate_zoc()
	var left_map := desk.battlefield_snapshot(board)
	check("exited token excluded even with stale marker",left_map.forces.count==0 and left_map.forces.supply.marked.is_empty() and left_map.forces.supply.untraced.is_empty())
	board.airdrop_mod = null
	board.bridges_mod = null


func _line() -> void:
	var board := GameState.new()
	board.load_work("it-never-snows","5.11",1944)
	board.unit_state.clear()
	board.setup_active=false
	board.dz_active=false
	board.active_side="allied"
	board.turn=14
	board.phase=GameState.Phase.MOVEMENT
	var positions := {"INS-0422":"C.24.13","INS-0428":"C.26.14","INS-0449":"C.24.13","INS-0661":"C.26.14","INS-0098":"C.25.19"}
	for u in positions:
		board._place_unit(u,positions[u],false)
	board.invalidate_zoc()
	var desk := Desk.new()
	var gap := "C.25.14"
	var before := desk.battlefield_snapshot(board)
	check("INS visible threat in gap despite ZOC",before.front.gaps.get(gap,{}).get("covered",false))
	board.unit_state["INS-0098"].hex=gap
	board.invalidate_zoc()
	var after := desk.battlefield_snapshot(board)
	check("threat becomes penetration",after.front.penetrations.has(gap) and not after.front.gaps.has(gap))
	check("counter group uses legal attackers",after.front.counter_candidates.get(gap,{}).get("attackers",[])==board.attackers_for(gap,"allied"))
	board.unit_state.erase("INS-0098")
	board.invalidate_zoc()
	var quiet := desk.battlefield_snapshot(board)
	check("lost contact clears warning",quiet.front.gaps.is_empty() and quiet.front.penetrations.is_empty())
	board.airdrop_mod = null
	board.bridges_mod = null


func _run() -> void:
	create_timer(180.0).timeout.connect(func():quit(2))
	_both("rostov-41","2.1","axis")
	_both("rostov-41","2.3","soviet")
	_both("rostov-41","2.4","soviet")
	_both("it-never-snows","5.12","allied")
	_both("fallschirmjaeger","5.1","axis")
	_both("fallschirmjaeger","5.3","allied")
	_both("autumn-for-barbarossa","5.0","axis")
	_fog()
	_line()
	await _mount_work("rostov-41","2.1","axis")
	s.phase=GameState.Phase.MOVEMENT
	s.begin_phase()
	app._refresh()
	await _settle()
	dock.toggle()
	var rev := s.state_revision
	dock._situation.pressed.emit()
	check("dock has local report",dock._moves.visible and "补给" in dock._moves.text and not dock._review.visible)
	dock._shortcut("战场态势")
	check("report grants no command",dock._plans.is_empty() and "兵力" in dock._moves.text and not app._staff_auto_running and s.state_revision==rev)
	dock._shortcut("拿下罗斯托夫")
	check("can command after report",dock._goal_button.is_visible_in_tree())
	app.queue_free()
	await _settle()
	print("Battlefield failures ",fails)
	quit(1 if fails else 0)
