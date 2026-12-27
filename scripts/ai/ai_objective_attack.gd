extends RefCounted

## 争夺多个格组成的要点。先选一处能实际接敌的突破口，再协调火力、增兵和迂回。
const Supply = preload("res://scripts/ai/ai_front_supply.gd")
const Screen = preload("res://scripts/ai/ai_line_screen.gd")
var focus := ""
var targets := {}
var openings := {}
var _stamp := []
var _checks := 0


func reset() -> void:
	focus = ""
	targets.clear()
	openings.clear()
	_stamp.clear()
	_checks = 0


## 只用堆顶和地图角标。要塞里弱堆顶不代表其余守军同样弱，另试算一道较厚的防线。
static func defense(s: GameState, side: String, h: String) -> float:
	var base := s.estimated_defense(h)
	var hidden := s.stack_count(h,s.other_side(side))-1
	if hidden<=0 or s.defender_shift(h)>=0:
		return base
	var visible := s.visible_defenders(h,side)
	if visible.is_empty():
		return base
	var top: String = visible[0]
	var each := 2.5
	if s.is_dg(top):
		each *= s.profile.dg_defense_multiplier()
	var high := s.effective_defense(top)+hidden*each
	if s.profile.has_method("defense_in_multiplier"):
		high *= s.profile.defense_in_multiplier(s,h)
	return maxf(base,high)


static func _adjusted(s: GameState, side: String, h: String, p: Dictionary) -> float:
	var normal := s.estimated_defense(h)
	var estimate := defense(s,side,h)
	var factor := estimate/normal if normal>0 else 1.0
	return float(p.defense)*factor


static func column(s: GameState, side: String, h: String, p: Dictionary) -> int:
	return int(s.attack_column(p.attack,_adjusted(s,side,h,p)).index)+int(p.shift)


func prepare(s: GameState, side: String, planner, held: Array) -> void:
	var key := [s.get_instance_id(),side,s.turn,s.phase]
	if _stamp==key and s.phase==GameState.Phase.MOVEMENT and (focus=="" or not s.enemy_units_at(focus,side).is_empty()):
		if focus!="":
			var group := s.attackers_for(focus,side).filter(func(u):return u not in held and not planner.corridor.has_task(u))
			var current := s.forecast_combat(focus,group)
			targets[focus].column = column(s,side,focus,current) if not current.is_empty() else -1
		return
	var prior := focus if _stamp.slice(0,3)==key.slice(0,3) else ""
	reset()
	_stamp = key
	if s.phase not in [GameState.Phase.PRE_BARRAGE,GameState.Phase.MOVEMENT,GameState.Phase.BARRAGE,GameState.Phase.COMBAT,GameState.Phase.EXPLOITATION]:
		return
	var goals: Dictionary = planner.goal_weights()
	var best := -INF
	for path in planner.victory.get("paths",[]):
		if not planner._is_holdable(path) or path.has("route") or path.get("met",false) or path.get("side")!=side:
			continue
		var cells: Array = path.hexes
		var foothold := cells.any(func(h):return s.control_of(h)==side and not s.hex_units_side(h,side).is_empty())
		for h in cells:
			if not goals.has(h) or not s.hexes.has(h) or s.is_exit_hex(h):
				continue
			if s.enemy_units_at(h,side).is_empty():
				if foothold and s.control_of(h)!=side and not s.is_full_hex_bridge(h):
					openings[h] = cells
				continue
			var ids := s.attackers_for(h,side).filter(func(u):return u not in held and not planner.corridor.has_task(u))
			if ids.is_empty() or (ids.size()<2 and not foothold):
				continue
			var p := s.forecast_combat(h,ids)
			if p.is_empty():
				continue
			var adjusted := _adjusted(s,side,h,p)
			var col := int(s.attack_column(p.attack,adjusted).index)+int(p.shift)
			# 同列中优先选择被压制后更容易突破的方向，避免按参战枚数摊开炮火。
			var support := float(p.attack)/maxf(0.5,adjusted)
			var score := float(goals[h])+minf(5.0,col)*2.0+minf(4.5,support)
			if foothold:
				score+=3.0
			if h==prior:
				score+=0.5
			if h in planner.emergency_hexes:
				score+=5.0
			targets[h] = {"cells":cells,"attackers":ids,"column":col}
			if score>best:
				best = score
				focus = h


## 集中已接敌的部队，避免追逐次要目标。看不到的守军只影响战前风险判断。
func risky(s: GameState, side: String, h: String, p: Dictionary, ids: Array) -> bool:
	if not targets.has(h) or s.turn>=int(s.scenario.get("lastTurn",s.turn)):
		return false
	var nominal := int(p.column)+int(p.shift)
	var lower := column(s,side,h,p)
	if lower>=3 or lower>=nominal:
		return false
	# 四个方向已经合围且保守估计仍有两倍兵力时，允许按正常战斗收益承担风险。
	# 支援单位按实际参战格计，不能用一个大堆虚增方向数。
	if h==focus and lower>=2 and nominal>=4 and p.attack>=2.0*_adjusted(s,side,h,p):
		var faces := {}
		for u in ids:
			if s.attack_strength(u,h)>0:
				faces[s.unit_state[u].hex] = true
		if faces.size()>=4:
			return false
	return true


## 同一突破口争用有限堆叠位置时，先安排较强的增援。只互换普通增援的队列位置。
func prioritize(s: GameState, side: String, queue: Array, planner, front, screen, sectors) -> void:
	if focus=="" or s.phase!=GameState.Phase.MOVEMENT or planner.corridor.active:
		return
	var slots := []
	var troops := []
	for i in queue.size():
		var u: String = queue[i]
		if front.guards.has(u) or front.exempt.has(u) or screen.posts.has(u) or screen.orders.has(u) or sectors.orders.has(u):
			continue
		if not s.is_on_map(u) or s.is_artillery(u) or s.is_oos(u) or s.is_dg(u) or s.effective_attack(u)<=0:
			continue
		var start: String = s.unit_state[u].hex
		if s.is_enemy_zoc(start,side) or HexGrid.distance(start,focus)>5 or s.stack_room_at(start,side,[u])<=0:
			continue
		slots.append(i)
		troops.append(u)
	troops.sort_custom(func(a,b):return s.effective_attack(a)>s.effective_attack(b))
	for i in slots.size():
		queue[slots[i]]=troops[i]


func _safe(s: GameState, side: String, u: String, h: String) -> bool:
	if not Supply.judged(s,side) or Supply.trace(s,side,u).has(h):
		return true
	if _checks>=5:
		return false
	_checks+=1
	return Supply.supplied(Supply.preview(s,u,h),side,u)


## 敌控区内的炮兵只能打相邻格。让支援炮兵在射程内找有掩护的后方阵地，
## 既腾出近战堆叠空间，也保留向另一个攻点转移火力的机会。
func battery(s: GameState, side: String, u: String, reach: Dictionary) -> String:
	if focus=="" or s.phase!=GameState.Phase.MOVEMENT or not s.is_artillery(u) or s.is_dg(u) or s.is_oos(u):
		return ""
	var start: String = s.unit_state[u].hex
	var radius := s.printed_range(u)
	if radius<2 or HexGrid.distance(start,focus)>radius+3:
		return ""
	var best := ""
	var score := -INF
	for h in reach:
		if not s.hexes.has(h) or s.is_exit_hex(h) or s.is_full_hex_bridge(h) or s.is_enemy_zoc(h,side):
			continue
		var d := HexGrid.distance(h,focus)
		if d>radius or d<2 or (h!=start and (s.stack_room_at(h,side)<=0 or not s.hex_units(h).is_empty())):
			continue
		if not s._nb_list[h].any(func(n):return s.hex_units_side(n,side).any(func(v):return v!=u and s.has_zoc(v))):
			continue
		if Supply.judged(s,side) and not Supply.trace(s,side,u).has(h):
			continue
		var covers := targets.keys().filter(func(t):return HexGrid.distance(h,t)<=radius).size()
		var rating := covers*2.0-0.3*float(reach[h])+float(h==start)
		if rating>score:
			best=h
			score=rating
	return best


func approach(s: GameState, side: String, u: String, reach: Dictionary, occupied: Dictionary) -> Dictionary:
	if (focus=="" and openings.is_empty()) or s.phase not in [GameState.Phase.MOVEMENT,GameState.Phase.EXPLOITATION]:
		return {}
	var start: String = s.unit_state[u].hex
	if s.is_artillery(u) or s.effective_attack(u)<=0 or s.is_oos(u) or s.is_dg(u):
		return {}
	if not s.regular_combat_unit(u) or not s.profile.unit_may_attack(s,u):
		return {}
	# 敌人撤出目标后，先从已有阵地向空格扩张。不能借此撤走原支点的最后一枚。
	for h in openings:
		if not reach.has(h) or s.control_of(h)==side or not s.hex_units(h).is_empty() or s.stack_room_at(h,side)<=0:
			continue
		var linked := false
		for n in s._nb_list[h]:
			if n in openings[h] and s.hex_units_side(n,side).any(func(v):return v!=u and s.has_zoc(v) and Screen._projects(s,v,n,h)):
				linked = true
				break
		if not linked or (start in openings[h] and not s.hex_units_side(start,side).any(func(v):return v!=u and s.has_zoc(v))):
			continue
		if _safe(s,side,u,h):
			return {"hex":h,"target":h}
	if focus=="" or HexGrid.distance(start,focus)>5 or s.profile.attack_block_reason(s,u,focus)!="":
		return {}
	var cells: Array = targets[focus].cells
	var ready := s.can_attack_from(u,focus)
	var supporting := targets.keys().any(func(h):return h in cells and s.can_attack_from(u,h))
	var keep := {"hex":start,"target":focus} if supporting else {}
	if start in cells and not s.hex_units_side(start,side).any(func(v):return v!=u and s.has_zoc(v)):
		return keep
	var need := int(targets[focus].column)<5
	var neighbors: Array = s._nb_list[focus]
	var enemies := s.enemy_hex_set(side)
	var best := {}
	var own_zoc := s.zoc_hexes(side)
	var routes := []
	for h in neighbors:
		if not reach.has(h) or h==start or enemies.has(h) or s.is_exit_hex(h) or s.is_full_hex_bridge(h) or s.stack_room_at(h,side)<=0:
			continue
		var capture: bool = h in cells and s.control_of(h)!=side and not occupied.has(h)
		if ready and not capture:
			continue
		# 已在本方手中的突出部能同时支援相邻战斗，必要时允许依规则补满。
		var hinge: bool = h in cells and s.control_of(h)==side and occupied.has(h)
		if not capture and (not need or s.is_enemy_zoc(start,side) or (int(occupied.get(h,0))>=2 and not hinge)):
			continue
		if not s.profile.attack_entry_allowed(s,u,h,focus) or not s.profile.can_attack_across_edge(s.edge_kind(h,focus),s.weather):
			continue
		# 必须有友军依托，且不能把原阵地的最后一枚守军算作接应。
		var support: int = s._nb_list[h].filter(func(n):return int(occupied.get(n,0))>int(n==start)).size()
		if support==0 and not occupied.has(h):
			continue
		var exposed: int = s._nb_list[h].filter(func(n):return enemies.has(n)).size()
		if exposed>2 and support<2:
			continue
		var power := s.effective_attack(u)*s.profile.attack_across_edge_multiplier(s.edge_kind(h,focus),s.weather)
		if power<=0:
			continue
		var score := power+minf(2.0,support)-exposed-0.25*float(reach[h])-float(occupied.get(h,0))
		# 从侧面封住尚未控制的相邻退路，不把单纯靠近目标当成包围。
		if routes.is_empty():
			for v in s.visible_defenders(focus,side):
				routes = s.retreat_next_hexes(v,focus)
		for n in routes:
			if not own_zoc.has(n) and (n==h or (n in s._nb_list[h] and Screen._projects(s,u,h,n))):
				score+=1.5
		if hinge and support>=2:
			# 一个支点可从原地参加两战中的任一战，结算时再分配兵力。
			score+=minf(2.0,exposed)*2.0
		if capture:
			score+=12.0
		if score>best.get("score",-INF):
			best = {"hex":h,"target":focus,"score":score}
	if best.is_empty() or not _safe(s,side,u,best.hex):
		return keep
	return best
