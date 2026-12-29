extends RefCounted

## 防区内的第二道阵地与局部收缩。沿用防区的移动场预算和落点预留。
const Screen = preload("res://scripts/ai/ai_line_screen.gd")
const Supply = preload("res://scripts/ai/ai_front_supply.gd")


static func _clear(s: GameState, side: String, h: String) -> bool:
	return s.hexes.has(h) and not s.is_exit_hex(h) and not s.is_full_hex_bridge(h) \
			and not s.is_enclosed_hex(h) and not s.is_enemy_zoc(h,side) and s.enemy_units_at(h,side).is_empty()


## 在突入方向的另一侧找第二道阵地。必须实际控制敌军可走的通路，并和至少一翼相接。
static func _depth(s: GameState, side: String, sector, screen, tip: String, pool: Array, walk: Callable) -> Dictionary:
	var breach: Dictionary = screen.breaches[tip]
	var visible := s.visible_defenders(tip,side)
	if visible.is_empty():
		return {}
	var gates := {}
	for n in s._nb_list[tip]:
		if not s.hexes.has(n) or s.is_exit_hex(n) or not s.hex_units(n).is_empty():
			continue
		if not s.can_enter_for_zoc(visible[0],tip,n):
			continue
		for h in s._nb_list[n]:
			if HexGrid.distance(h,tip)!=2 or sector._claimed.has(h) or not _clear(s,side,h):
				continue
			if breach.support.any(func(k):return HexGrid.distance(h,k)<=2):
				continue
			gates.get_or_add(h,[]).append(n)
	var best := {}
	for u in pool:
		if sector.orders.has(u):
			continue
		var start: String = s.unit_state[u].hex
		var reach := {}
		for h in gates:
			if breach.support.is_empty() and HexGrid.distance(start,h)>HexGrid.distance(start,tip):
				continue
			if HexGrid.distance(start,h)>4 or (h!=start and not s.hex_units(h).is_empty()):
				continue
			if not sector._trace_ok(s,side,u,h) or s.stack_room_at(h,side,[u])<=0:
				continue
			var links := 0
			for k in breach.wings:
				if sector._anchors.has(k) and sector._linked(s,u,h,sector._anchors[k],k):
					links+=1
			if links==0:
				continue
			var lanes: Array = gates[h].filter(func(n):return Screen._projects(s,u,h,n))
			if lanes.is_empty():
				continue
			if h!=start:
				if reach.is_empty():
					if sector._fields_left<=0:
						continue
					sector._fields_left-=1
					reach=walk.call(u).get("dist",{})
				if not reach.has(h):
					continue
			var roads := lanes.filter(func(n):return s.road_kind(tip,n)!="").size()
			var score := 2.0*links+lanes.size()+roads+float(not Screen._mobile(s,u)) \
					-float(s.defender_shift(h))-0.3*float(reach.get(h,0))-0.15*Screen._cost(s,u)
			if score>best.get("score",-INF):
				best={"uid":u,"target":h,"score":score,"lanes":lanes}
	return best


static func reinforce(s: GameState, side: String, sector, screen, front, walk: Callable, tip: String) -> void:
	var pool: Array = sector._free+sector._mobile
	var breach: Dictionary = screen.breaches[tip]
	if breach.support.is_empty() and screen.orders.values().any(func(job):return job.target==tip):
		return
	var best := _depth(s,side,sector,screen,tip,pool,walk)
	if best.is_empty():
		return
	sector._post(best,"depth")
	sector.orders[best.uid]["tip"]=tip
	sector.cover[best.uid]={"turn":s.turn,"mid":tip,"enemy":tip,"position":best.target,"depth":true}
	for k in breach.wings:
		if sector._anchors.has(k) and not screen.posts.has(sector._anchors[k]):
			front.guards[sector._anchors[k]]=k
	sector.sectors.append({"wings":breach.wings,"mid":tip,"enemy":tip,"unit":best.uid,
			"role":"depth","target":best.target,"lanes":best.lanes})


## 退出敌控格可能让友军失去抵消敌控区的补给通道。用独立局面检查原本通补的单位。
static func safe_pullback(s: GameState, side: String, u: String, target: String) -> bool:
	return not Supply.judged(s,side) or Supply.preserves(s,Supply.preview(s,u,target),side,u)


static func clear_path(s: GameState, side: String, path: Array) -> bool:
	return path.size()>=2 and not path.any(func(n):return n!=path[0] and s.is_enemy_zoc(n,side))


## 尚未断补但两面受压，只剩一条安全退路。只收缩突出且非任务锁定的单独部队。
static func shorten(s: GameState, side: String, sector, planner, screen, front, queue: Array, protected_ids: Array, walk: Callable) -> void:
	var hostile := s.enemy_hex_set(side)
	var candidates := []
	var sources = null
	for u in queue:
		if u in protected_ids or sector.orders.has(u) or screen.posts.has(u) or screen.orders.has(u) \
				or planner.is_reserved(u) or front.exempt.has(u) or planner.corridor.has_task(u):
			continue
		if not s.is_on_map(u) or s.unit_phase_done(u) or s.is_dg(u) or s.is_oos(u) or s.is_artillery(u) or not s.has_zoc(u):
			continue
		var start: String = s.unit_state[u].hex
		if front.points.has(start) or s.stack_count(start,side)!=1 or not s.is_enemy_zoc(start,side) or s.is_full_hex_bridge(start):
			continue
		var nb: Array = s._nb_list[start]
		var contact := nb.filter(func(n):return hostile.has(n))
		if contact.size()<2 or contact.any(func(n):return screen.counters.has(n)) or nb.any(func(n):return sector._anchors.has(n)):
			continue
		if sources==null:
			sources=s.supply_sources(side)
		if start in sources:
			continue
		var attack := 0.0
		var faces := []
		for n in contact:
			var top := s.visible_defenders(n,side)
			if top.is_empty() or not s.can_attack_from(top[0],start):
				continue
			attack+=s.attack_strength(top[0],start)
			faces.append(n)
		if faces.size()<2 or attack<2.0*s.effective_defense(u) or not sector._trace_ok(s,side,u,start):
			continue
		candidates.append({"uid":u,"from":start,"danger":attack/maxf(1.0,s.effective_defense(u))})
	# 先接应危险最大的突出部。同一小段战线或共用一个接应阵地，只许撤一支。
	candidates.sort_custom(func(a,b):return a.danger>b.danger if a.danger!=b.danger else a.uid<b.uid)
	var selected := []
	var checks := 0
	for row in candidates:
		var u: String = row.uid
		var start: String = row.from
		if selected.any(func(p):return HexGrid.distance(p.from,start)<=3 or p.anchor==u):
			front.guards[u]=start
			continue
		if selected.size()>=2 or checks>=3 or sector._fields_left<=0:
			continue
		sector._fields_left-=1
		var field: Dictionary = walk.call(u)
		var paths := {}
		for h in field.get("dist",{}):
			if h==start or not _clear(s,side,h) or not s.hex_units(h).is_empty() or not sector._trace_ok(s,side,u,h):
				continue
			var path := s.move_path(u,h,field)
			if not clear_path(s,side,path):
				continue
			paths.get_or_add(path[1],[]).append(h)
		if paths.size()!=1:
			continue
		var best := {}
		for h in paths.values()[0]:
			if sector._claimed.has(h) or s.stack_room_at(h,side)<=0 or HexGrid.distance(h,start)>3:
				continue
			for k in sector._anchors:
				if k==start or HexGrid.distance(k,h)>2 or HexGrid.distance(k,h)>=HexGrid.distance(k,start):
					continue
				var anchor: String = sector._anchors[k]
				if s.unit_state[anchor].hex!=k or sector.orders.has(anchor) or not sector._linked(s,u,h,anchor,k):
					continue
				var rank := float(HexGrid.distance(k,start)-HexGrid.distance(k,h))-0.5*float(field.dist[h])-s.defender_shift(h)
				if rank>best.get("rank",-INF):
					best={"uid":u,"target":h,"anchor":anchor,"rank":rank}
		if best.is_empty():
			continue
		checks+=1
		# 已判定退路危险，不能在否决收缩或移动被中断后又改派它去抢分。
		front.guards[u]=start
		if selected.any(func(p):return p.anchor==best.anchor or HexGrid.distance(p.target,best.target)<=2):
			continue
		if safe_pullback(s,side,u,best.target):
			sector._post(best,"fallback")
			sector.orders[u]["anchor"]=best.anchor
			front.guards[best.anchor]=s.unit_state[best.anchor].hex
			sector._anchors.erase(start)
			best.from=start
			selected.append(best)
