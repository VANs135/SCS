extends SceneTree

const Front = preload("res://scripts/ai/ai_frontage.gd")
var failures := 0

# 固定全队目标，检验评分脑是否愿意为保留退路横向机动。
class LineTest extends TacticalAI:
	var center := ""
	func _best_goal(_uid: String, _start: String, _targets: Array) -> String:
		return center
	func _move_targets() -> Array:
		return [center]

func check(label: String, ok: bool) -> void:
	print("PASS " if ok else "FAIL ",label)
	if not ok:
		failures += 1

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	for row in [["autumn-for-barbarossa","5.0","axis","A.13.20"],["rostov-41","2.1","axis","15.15"],["fallschirmjaeger","5.3","allied","49.15"]]:
		_case(row[0],row[1],row[2],row[3])
	quit(int(failures>0))


func _case(work: String, scenario: String, side: String, near: String) -> void:
	var s := GameState.new()
	check(work+" loads",s.load_work(work,scenario,1944))
	s.setup_active = false
	s.unit_state.clear()
	s.active_side = side
	s.phase = GameState.Phase.MOVEMENT
	s.reinforcement_hold_pending = false
	var ids := s.unit_defs.keys().filter(func(u):
		var d := s.unit_def(u)
		return d.side==side and d.get("attack",0)>0 and d.get("movement",0)>0 and not s.is_artillery(u) and (not s.profile.has_method("counts_for_stacking") or s.profile.counts_for_stacking(d)))
	var origin := ""
	var choices := []
	var sites := s.hexes.keys()
	sites.sort_custom(func(a,b):return HexGrid.distance(a,near)<HexGrid.distance(b,near))
	for h in sites:
		if s.is_exit_hex(h) or (s.profile.has_method("in_play_area") and not s.profile.in_play_area(h)) or "City" in s.terrain_names(h) or s.is_enclosed_hex(h):
			continue
		s._place_unit(ids[0],h,false)
		s.invalidate_zoc()
		choices = s.retreat_next_hexes(ids[0],h)
		if choices.size()>=2 and s.stack_room_at(choices[0],side) in [2,3,4] and s.stack_room_at(choices[1],side)>=2:
			origin = h
			break
	check(work+" two legal exits",origin!="")
	if origin=="":
		return
	var full: String = choices[0]
	var room := s.stack_room_at(full,side)
	for i in room:
		s._place_unit(ids[i+2],full,false)
	s._place_unit(ids[1],origin,false)
	s.invalidate_zoc()
	var pair := ids.slice(0,2)
	var paths := Front.retreat_paths(s,pair,1)
	check(work+" avoids full first exit",pair.all(func(u):return paths.has(u) and paths[u].size()==1 and paths[u][0]!=full and paths[u][0] in s.retreat_next_hexes(u,origin)))
	var combat := {"defender_ids":pair,"def_retreat":1,"target":origin}
	Front.resolve_side(s,combat,"def",{})
	check(work+" resolves retreat without overstack",pair.all(func(u):return s.unit_state[u].hex!=origin and s.unit_state[u].hex!=full) and s.stack_count(full,side)==room)
	s.unit_state.clear()
	for u in pair:
		s._place_unit(u,origin,false)
	s.invalidate_zoc()
	var spread := Front.retreat_paths(s,pair,1)
	check(work+" split equal routes",spread[pair[0]]!=spread[pair[1]])
	var long_paths := Front.retreat_paths(s,pair,2)
	check(work+" two step retreat",pair.all(func(u):
		var path: Array = long_paths[u]
		return path.size()==2 and path[0] in s.retreat_next_hexes(u,origin) and path[1] in s.retreat_next_hexes(u,origin,path[0])))
	# 放置实际敌军，使一条合法退路受控、另一条安全。
	var enemy := ""
	var tested := false
	for u in s.unit_defs:
		if s.unit_side(u)==s.other_side(side) and s.printed_attack(u)>=2 and s.printed_movement(u)>0:
			enemy = u
			break
	for n in s._nb_list[full]:
		if n==origin or n in choices or not s.hexes.has(n) or s.is_exit_hex(n) or s.is_enclosed_hex(n):
			continue
		s._place_unit(enemy,n,false)
		s.invalidate_zoc()
		var legal := s.retreat_next_hexes(ids[0],origin)
		if not legal.has(full) or not s.is_enemy_zoc(full,side) or not legal.any(func(h):return not s.is_enemy_zoc(h,side)):
			continue
		var safe := Front.retreat_paths(s,[ids[0]],1)
		tested = not s.is_enemy_zoc(safe[ids[0]][0],side)
		break
	check(work+" avoids enemy control",tested)
	s.unit_state.erase(enemy)
	s.invalidate_zoc()
	var front := Front.new()
	var neighbors: Array = s._nb_list[origin]
	var counts := {origin:2}
	var placed := 2
	for n in neighbors:
		if n!="" and s.hexes.has(n) and not s.is_exit_hex(n) and not s.is_enclosed_hex(n) and s.can_enter_for_zoc(ids[0],origin,n):
			var count := mini(3,s.stack_room_at(n,side))
			for j in count:
				s._place_unit(ids[placed],n,false)
				placed += 1
			counts[n] = count
	s.invalidate_zoc()
	front.setup(s,side,counts)
	var packed := front.pressure(s,ids[0],origin,origin)
	var brain := LineTest.new("veteran")
	brain.center = origin
	s.begin_phase()
	brain.setup(s,side)
	brain.begin_half_turn()
	brain.defer_moves = false
	brain._queue_phase = s.phase
	brain._queue = pair.duplicate()
	var acted := brain._step_move()
	check(work+" moves out of concentration",acted and pair.any(func(u):return s.unit_state[u].hex!=origin))
	s.unit_state.clear()
	for u in pair:
		s._place_unit(u,origin,false)
	s.invalidate_zoc()
	front.setup(s,side,{origin:2})
	check(work+" dense zone costs more",packed>front.pressure(s,ids[0],origin,origin)+8)
	var core := TacticalAI.new("ace")
	core.setup(s,side)
	core.begin_half_turn()
	core.defer_moves = false
	s.begin_phase()
	var choice := core.choose_advance_units(full,pair)
	check(work+" limited advance",choice.size()==1)
	for i in 4:
		if not core.step().get("acted",false):
			break
	check(work+" movement respects stacking",s.overstack_owner_picks(side).is_empty())
	s.airdrop_mod = null
	s.bridges_mod = null
