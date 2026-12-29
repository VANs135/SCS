extends RefCounted

const Supply = preload("res://scripts/ai/ai_front_supply.gd")

## 四作共用的正面与后路。守住一格所需的分队仍可参加相邻战斗，但不追出阵地。
var guards := {}
var points := {}
var exempt := {}
var _judged := false
var _chase_checks := 0
var active := false
var pursuit := {}
var _stamp := []
var _sources := {}
var _repair_checked := false


func reset() -> void:
	guards.clear()
	points.clear()
	exempt.clear()
	_chase_checks = 0
	pursuit.clear()
	_sources.clear()
	active = false
	_repair_checked = false
	_stamp.clear()


func prepare(s: GameState, side: String, planner, screen, evaluator, reserved: Array) -> void:
	var key := [s.get_instance_id(),side,s.turn,s.phase]
	if _stamp==key:
		return
	var keep_targets := _stamp.slice(0,3)==key.slice(0,3) and s.phase in [GameState.Phase.BARRAGE,GameState.Phase.COMBAT]
	var prior := pursuit.duplicate() if keep_targets else {}
	reset()
	pursuit = prior
	_stamp = key
	if s.phase not in [GameState.Phase.MOVEMENT,GameState.Phase.COMBAT,GameState.Phase.EXPLOITATION]:
		return
	active = true
	_judged = Supply.judged(s,side)
	planner.ensure()
	# 只把已由己方占据、可长期守备的目标当作支点，排除过境和出图条件。
	for path in planner.victory.get("paths",[]):
		# 桥权取决于完整通过。只站上己方桥头还不能转为守备。
		if path.get("kind")=="bridge" and not path.get("met",false):
			continue
		if not planner._is_holdable(path):
			continue
		for h in path.hexes:
			if s.hexes.has(h) and not s.is_exit_hex(h) and s.control_of(h)==side and not s.hex_units_side(h,side).is_empty():
				points[h] = true
	if s.profile.work_id=="rostov-41":
		for loc in s.scenario.victory.get("locations",[]):
			if loc.name=="Rostov":
				for h in loc.hexes:
					points[h] = true
	if not s.profile.has_unit_supply_override():
		for h in s.supply_sources(side):
			_sources[h] = true
	var friendly := {}
	for u in s.unit_state:
		if s.unit_side(u)!=side or not s.is_on_map(u) or not s.regular_combat_unit(u) or s.is_artillery(u):
			continue
		if screen.dedicated(s,u,planner,evaluator) or u in reserved or planner.operations.relief_target(u)!="":
			exempt[u] = true
			continue
		var h: String = s.unit_state[u].hex
		if s.has_zoc(u) and (not _judged or Supply.supplied(s,side,u)):
			friendly.get_or_add(h,[]).append(u)
	var enemy := s.enemy_hex_set(side).keys()
	for h in friendly:
		var near := friendly.keys().filter(func(n):return n!=h and HexGrid.distance(h,n)<=2)
		var exposed := enemy.any(func(n):return HexGrid.distance(n,h)<=3)
		# 前沿相接处留一枚，密集集团允许抽调；补给经过敌控区时保留抵消单位。
		var pin := s.is_enemy_zoc(h,side) and not near.is_empty()
		var forward: bool = near.size()>=2 and near.size()<=4 and enemy.any(func(n):return HexGrid.distance(n,h)==2) and not screen.counters.keys().any(func(n):return HexGrid.distance(n,h)<=5)
		if not pin and not points.has(h) and (not exposed or near.is_empty() or near.size()>6):
			continue
		var best := INF
		var keep := ""
		for u in friendly[h]:
			# 二线机动预备队留给反击。已经站在接触线或城内的最后一枚仍要守住。
			if not pin and not forward and not points.has(h) and (s.unit_def(u).get("exploit",false) or s.printed_movement(u)>=9):
				continue
			if screen.posts.get(u,h)!=h:
				continue
			var cost := s.effective_attack(u)+s.effective_ma(u)*0.35-s.effective_defense(u)*0.5
			if planner.is_reserved(u) or screen.posts.has(u):
				cost -= 100.0
			if cost<best:
				keep = u
				best = cost
		if keep!="":
			guards[keep] = h


## 对空的敌控格，按 1.5 及通规测试友军进驻后能否从上一格接入补给。
func _connected(s: GameState, side: String, h: String, supply: Dictionary) -> bool:
	if supply.has(h) or _sources.has(h):
		return true
	for n in s._nb_list.get(h,[]):
		if supply.has(n) and s.can_enter_for_zoc("",n,h,side):
			return true
	return false


## 从失联部队向外追溯，寻找一枚友军就能接通的缺口，按受益人数排序。
func _breaks(s: GameState, side: String, supply: Dictionary) -> Dictionary:
	var enemy := s.enemy_hex_set(side)
	var hostile := s.zoc_hexes(s.other_side(side))
	var lost := {}
	var own := {}
	for u in s.unit_state:
		if s.is_on_map(u) and s.unit_side(u)==side:
			var h: String = s.unit_state[u].hex
			own[h] = true
			if not supply.has(h):
				lost[h] = int(lost.get(h,0))+1
	var seen := {}
	var cuts := {}
	for root in lost:
		if seen.has(root):
			continue
		var queue := [root]
		seen[root] = true
		var gaps := {}
		var count := 0
		var i := 0
		while i<queue.size():
			var at: String = queue[i]
			i+=1
			count+=int(lost.get(at,0))
			for n in s._nb_list[at]:
				if seen.has(n) or not s.hexes.has(n) or enemy.has(n) or supply.has(n) or not s.can_enter_for_zoc("",n,at,side):
					continue
				if hostile.has(n) and not own.has(n):
					if _connected(s,side,n,supply):
						gaps[n] = true
					continue
				seen[n] = true
				queue.append(n)
		for n in gaps:
			cuts[n] = int(cuts.get(n,0))+count
	return cuts


func repair(s: GameState, side: String, field: Callable, held: Array) -> Dictionary:
	if not active or not _judged or _repair_checked or s.phase==GameState.Phase.COMBAT:
		return {}
	_repair_checked = true
	var lost := []
	var custom := s.profile.has_unit_supply_override()
	if custom:
		for u in s.unit_state:
			if s.is_on_map(u) and s.unit_side(u)==side and not Supply.supplied(s,side,u):
				lost.append(u)
	var gaps := Supply.candidates(s,side,lost) if custom else _breaks(s,side,s.supply_map(side))
	if gaps.is_empty():
		return {}
	var best := {}
	var choices := {}
	for u in s.unit_state:
		if not s.is_on_map(u) or s.unit_side(u)!=side or u in held or exempt.has(u) or guards.has(u) or s.unit_phase_done(u):
			continue
		if s.is_artillery(u) or not s.regular_combat_unit(u) or s.is_dg(u) or s.effective_defense(u)<=0:
			continue
		var start: String = s.unit_state[u].hex
		if s.is_enemy_zoc(start,side) or u in lost:
			continue
		for h in gaps:
			if s.is_exit_hex(h) or HexGrid.distance(start,h)>s.effective_ma(u)+1 or s.stack_room_at(h,side)<=0:
				continue
			var reach: Dictionary = field.call(u).get("dist",{})
			if not reach.has(h):
				continue
			var score := float(gaps[h])*10.0 + s.effective_defense(u)-s.effective_attack(u)*0.4-float(reach[h])
			if score>choices.get(h,{}).get("score",-INF):
				choices[h] = {"uid":u,"dest":h,"score":score}
	var ranked := choices.values()
	ranked.sort_custom(func(a,b):return a.score>b.score)
	if not custom:
		return ranked.front() if not ranked.is_empty() else {}
	# 有道路、空降头距离或编制限制时，不靠几何相邻推断接通。
	var gain := 0
	for move in ranked.slice(0,4):
		var view := Supply.preview(s,move.uid,move.dest)
		if not Supply.supplied(view,side,move.uid):
			continue
		var checked := 0
		for u in lost:
			if u!=move.uid and Supply.supplied(view,side,u):
				checked+=1
		if checked>gain:
			gain = checked
			best = move
			if gain==lost.size():
				break
	return best


## 支点已有驻军后，把多余兵力投向附近的敌军。优先切断后路的敌人和孤立目标。
func pursue(s: GameState, side: String, u: String, reach: Dictionary, evaluator, occupied: Dictionary, bypass: Array = []) -> Dictionary:
	if not active or exempt.has(u) or guards.has(u) or s.is_artillery(u) or not s.regular_combat_unit(u) or s.is_dg(u) or s.is_oos(u):
		return {}
	var start: String = s.unit_state[u].hex
	# 支点附近可出击，其他地段只从同格有余兵的阵地抽调。
	var near_point := points.keys().any(func(h):return occupied.has(h) and HexGrid.distance(start,h)<=2)
	var river_front := s.profile.work_id=="rostov-41" and side=="axis"
	if not near_point and int(occupied.get(start,0))<2:
		return {}
	if s.effective_attack(u)<=0 or not s.profile.unit_may_attack(s,u):
		return {}
	var supply := Supply.trace(s,side,u) if _judged else {}
	if _judged and not supply.has(start):
		return {}
	var enemy := s.enemy_hex_set(side)
	var best := {}
	for target in enemy:
		var dist := HexGrid.distance(start,target)
		if target in bypass or dist>7 or int(pursuit.get(target,0))>=3:
			continue
		var west: bool = river_front and s.profile.is_west_of_krinka_mius(s,target)
		if s.profile.attack_block_reason(s,u,target)!="" or (not near_point and dist>4 and not west):
			continue
		var isolated: bool = not s._nb_list[target].any(func(n):return enemy.has(n))
		var defense := maxf(0.5,s.estimated_defense(target))
		var threat := 0
		for n in s._nb_list[target]:
			if supply.has(n) and occupied.has(n):
				threat+=1
		for h in s._nb_list[target]:
			if not s.hexes.has(h) or enemy.has(h) or (h!=start and not reach.has(h)):
				continue
			if h!=start and (s.stack_room_at(h,side)<=0 or (points.has(h) and occupied.has(h)) or int(occupied.get(h,0))>=2):
				continue
			if not s.profile.attack_entry_allowed(s,u,h,target) or not s.profile.can_attack_across_edge(s.edge_kind(h,target),s.weather):
				continue
			if s.is_exit_hex(h) or (h!=start and s.is_full_hex_bridge(h)):
				continue
			if _judged and not supply.has(h) and not s.profile.has_unit_supply_override() and not _connected(s,side,h,supply):
				continue
			var friends: int = s._nb_list[h].filter(func(n):return int(occupied.get(n,0))>int(n==start)).size()
			var contacts: int = s._nb_list[h].filter(func(n):return enemy.has(n)).size()
			if contacts>2 or (friends==0 and not occupied.has(h)):
				continue
			var power := s.effective_attack(u)*s.profile.attack_across_edge_multiplier(s.edge_kind(h,target),s.weather)
			if power<defense and (threat==0 or friends<2):
				continue
			var score := minf(5.0,power/defense)+float(isolated)*3.0 + minf(3.0,threat) - contacts - float(reach.get(h,0))*0.2
			score -= 2.0*(int(occupied.get(h,0))-int(h==start)) + float(pursuit.get(target,0))
			if west:
				score+=2.0
			if points.has(target) or evaluator.target_weight(target)>0.0:
				score+=2.0
			if score>best.get("score",0.0):
				best = {"hex":h,"target":target,"score":score}
	if not best.is_empty() and _judged and s.profile.has_unit_supply_override() and not supply.has(best.hex):
		if _chase_checks>=4:
			return {}
		_chase_checks+=1
		if not Supply.supplied(Supply.preview(s,u,best.hex),side,u):
			return {}
	return best
