extends RefCounted

## 仅用地图和敌方堆顶估计来路。绕行是局部道路比较，不代表敌军实际计划或断补。
const Roads = preload("res://scripts/ai/ai_road_analysis.gd")
const RADIUS := 16

static func _graph(s: GameState, center: String) -> Dictionary:
	var graph := {}
	var p = s.profile
	p._ensure_edge_caches(s)
	for h in s.hexes:
		if HexGrid.distance(center,h)>RADIUS or not p.in_play_area(h) or s.is_exit_hex(h):
			continue
		if not p._road_nbs_cached(s,h).is_empty():
			graph[h] = []
	for h in graph:
		for n in p._road_nbs_cached(s,h):
			if graph.has(n) and s.road_kind(h,n) in ["Road","Track"] and not s.bridge_blocks_move(h,n) and not s.prepared_bridge_at_edge(h,n):
				graph[h].append(n)
	return graph


static func _entry(graph: Dictionary, h: String) -> Array:
	if graph.has(h):
		return [h]
	return Array(HexGrid.neighbors(h)).filter(func(n):return graph.has(n))


static func _center(s: GameState, ids: Array) -> String:
	var best := ""
	var cost := INF
	for u in ids:
		var pos: String = s.unit_state[u].hex
		var total := 0
		for other in ids:
			total += HexGrid.distance(pos,s.unit_state[other].hex)
		if total<cost:
			cost = total
			best = pos
	return best


static func _posts(s: GameState, graph: Dictionary, center: String, focus: Array) -> Dictionary:
	var goals := {}
	for h in focus:
		for n in _entry(graph,h):
			goals[n] = true
	if focus.is_empty():
		var closest := 5
		for n in graph:
			var d := HexGrid.distance(n,center)
			if d<closest:
				closest = d
				goals.clear()
			if d==closest:
				goals[n] = true
	if goals.is_empty():
		return {}
	var blocked := {}
	for h in graph:
		if not goals.has(h) and not s.hex_units_side(h,"allied").is_empty():
			blocked[h] = true

	var options := {}
	for u in s.observed_enemies("allied"):
		var origin: String = s.unit_state[u].hex
		if HexGrid.distance(origin,center)>RADIUS:
			continue
		var sources := _entry(graph,origin)
		var route := Roads.path(graph,sources,goals,blocked)
		if route.size()<5:
			continue
		for i in range(2,route.size()-1):
			var h: String = route[i]
			if s.is_enemy_zoc(h,"allied") or not s.enemy_units_at(h,"allied").is_empty() or s.stack_room_at(h,"allied")<=0:
				continue
			var denied := blocked.duplicate()
			denied[h] = true
			var detour := Roads.path(graph,sources,goals,denied)
			var extra := detour.size()-route.size()
			if not detour.is_empty() and extra<=0:
				continue
			var value := (7.0 if detour.is_empty() else minf(6.0,extra)) + minf(2.0,graph[h].size()-2)
			var opt: Dictionary = options.get_or_add(h,{"value":0.0,"routes":0,"degree":graph[h].size()})
			opt.routes += 1
			if value>opt.value:
				opt.value = value
				opt.origin = origin
				opt.extra = extra
				opt.cut = detour.is_empty()
	return options


static func propose(s: GameState, ids: Array, available: Array, focus: Array) -> Array:
	if ids.size()<2 or available.is_empty():
		return []
	var center := _center(s,ids)
	var graph := _graph(s,center)
	var options := _posts(s,graph,center,focus)
	# 目标附近的截击点可能本次无法到达，同时比较能掩护本部的阵位。
	for opt in options.values():
		opt.objective = not focus.is_empty()
	if not focus.is_empty():
		options.merge(_posts(s,graph,center,[]))
	if options.is_empty():
		return []
	var best := {}
	for u in available:
		var start: String = s.unit_state[u].hex
		if start in focus or s.is_enemy_zoc(start,"allied") or s.is_dg(u) or s.is_oos(u) or s.unit_phase_done(u) \
				or not s.regular_combat_unit(u) or s.is_artillery(u) or s.is_bridging_unit(u) or not s.ferry_owned_by(u).is_empty():
			continue
		var reach := s.reachable(u)
		for h in options:
			if not reach.has(h) or h in focus:
				continue
			var opt: Dictionary = options[h]
			var score := float(opt.value)+minf(3.0,opt.routes-1)-0.45*float(reach[h])-0.65*s.effective_attack(u)
			if opt.get("objective",false):
				score += 3.0
			if best.has(h) and score<=best[h].score:
				continue
			var effect := "局部路网内未找到替代道路" if opt.cut else "局部最短道路需多走%d格" % opt.extra
			var goal := "原定目标" if opt.get("objective",false) else "本部附近道路"
			var reason := "若 %s 的可见敌军沿路接近%s，此处有%d条道路相连。%s" % [opt.origin,goal,opt.degree,effect]
			best[h] = {"uid":u,"point":h,"score":score,"reason":reason}
	var choices := best.values()
	choices.sort_custom(func(a,b):return a.score>b.score)
	return choices.slice(0,2)
