extends RefCounted

## INS 5.12 按任务方向做道路中断试算。补给与道路行军分开，避免把延误等同于断补。
## 只在桥梁状态变化时重建。棋盘上的实时补给、移动资格仍由规则层判定。
var points := {}
var current := {}
var _signature := []
var _ring := []
var _goals := {}
var _road := {}
var _supply := {}
var _starts := []


func rebuild(s: GameState) -> void:
	current.clear()
	if s.profile == null or s.profile.work_id != "it-never-snows" or s.scenario.get("scenarioId", "") != "5.12":
		points.clear()
		_signature.clear()
		return
	var p = s.profile
	var sig := [s.get_instance_id(), p._bridge_state_sig(s)]
	if sig != _signature:
		_signature = sig
		_build(s)
	var ctx: Dictionary = p._xxx_context(s)
	for h in points:
		var status := "open"
		if ctx.blocked.has(h):
			status = "occupied"
		elif ctx.ezoc.has(h):
			status = "screened" if ctx.friendly.has(h) else "exposed"
		elif ctx.friendly.has(h):
			status = "guarded"
		current[h] = status


func _build(s: GameState) -> void:
	points.clear()
	_road.clear()
	_supply.clear()
	_goals.clear()
	var p = s.profile
	p._ensure_edge_caches(s)
	_starts = p._xxx_seed_hexes(s.hexes)
	_ring = p.vp_map_hexes(s)
	var inside := {}
	for h in s.hexes:
		if not s.is_exit_hex(h) and p.in_play_area(h) and not p._road_nbs_cached(s, h).is_empty():
			_supply[h] = []
			if p.hex_within_xxx_boundary(h):
				inside[h] = true
				_road[h] = []
	for h in _supply:
		for n in p._road_nbs_cached(s, h):
			if not _supply.has(n):
				continue
			if not p._xxx_edge_blocked_cached(s, h, n):
				_supply[h].append(n)
			if inside.has(h) and inside.has(n) and s.road_kind(h, n) in ["Road", "Track"] \
					and not s.prepared_bridge_at_edge(h, n) and not s.bridge_blocks_move(h, n):
				_road[h].append(n)
	for h in _ring:
		_goals[h] = true
	var exits := {}
	for h in s.exit_hexes:
		for parent in s._nb_list.get(h, []):
			if _road.has(parent):
				exits[parent] = true
	_measure(s, _supply, _starts, _goals, "supply")
	_measure(s, _road, _starts, _goals, "south")
	_measure(s, _road, _ring, exits, "north")


## 多源最短路，所有合法出口一起比较。封闭非最短路上的节点不会增加最短距离。
static func path(graph: Dictionary, starts: Array, goals: Dictionary, denied: Dictionary) -> Array:
	var prev := {}
	var queue := []
	for h in starts:
		if graph.has(h) and not denied.has(h):
			prev[h] = ""
			queue.append(h)
	var i := 0
	while i < queue.size():
		var cur: String = queue[i]
		i += 1
		if goals.has(cur):
			var out := []
			while cur != "":
				out.append(cur)
				cur = prev[cur]
			out.reverse()
			return out
		for n in graph[cur]:
			if not prev.has(n) and not denied.has(n):
				prev[n] = cur
				queue.append(n)
	return []


func _measure(s: GameState, graph: Dictionary, starts: Array, goals: Dictionary, kind: String) -> void:
	var base := path(graph, starts, goals, {})
	if base.is_empty():
		return
	var candidates := {}
	for h in base:
		candidates[h] = true
		# 道路行军不能穿过邻敌格，偏在主干道旁的岔路同样可能有效。
		if kind != "supply":
			for n in s._nb_list.get(h, []):
				if graph.has(n) and graph[n].size() >= 3:
					candidates[n] = true
	for h in candidates:
		if h in starts or goals.has(h) or h in _ring:
			continue
		var denied := {h: true}
		if kind != "supply":
			for n in s._nb_list.get(h, []):
				denied[n] = true
		var alt := path(graph, starts, goals, denied)
		var delta := alt.size() - base.size()
		if not alt.is_empty() and delta <= 0:
			continue
		var entry: Dictionary = points.get_or_add(h, {"degree": graph[h].size(), "value": 0.0})
		entry[kind] = {"cut": alt.is_empty(), "detour": maxi(0, delta)}
		var gain := 8.0 if alt.is_empty() else minf(6.0, delta * 0.75)
		entry.value += gain * (0.75 if kind == "supply" else 1.0)


func value(h: String) -> float:
	var point: Dictionary = points.get(h, {})
	if point.is_empty():
		return 0.0
	return float(point.value) + minf(2.0, maxf(0.0, float(point.degree) - 2.0))


## 是否真正通补由作品的实时追溯图决定。静态道路绕行长度只表示地形代价。
func assess(s: GameState, cuts: Dictionary) -> Dictionary:
	if points.is_empty():
		return {}
	var trace: Dictionary = s.profile._xxx_corps_map(s)
	var linked := _ring.any(func(h): return trace.has(h))
	var out := {}
	for h in current:
		var kind := str(current[h])
		if kind in ["open", "guarded"] and not cuts.has(h):
			continue
		var action := str(cuts.get(h, "bypass" if linked else "observe"))
		out[h] = {"action": action, "status": kind, "linked": linked, "value": value(h),
			"effects": points[h].duplicate(true)}
	return out


## 只派弱小、确能到达的分队。临近结束时不再抽人南下，避免把最后守军调离要地。
func interdict(s: GameState, uid: String, start: String, reach: Dictionary, occupied: Dictionary) -> String:
	if points.is_empty() or s.unit_side(uid) != "german" \
			or s.turn >= int(s.scenario.lastTurn) or s.printed_attack(uid) > 3 or s.is_artillery(uid) \
			or s.is_dg(uid) or s.is_oos(uid) or start in _ring or reach.is_empty():
		return ""
	var column := []
	var posts := []
	var visible := s.observed_enemies("german")
	for u in s.unit_state:
		if not s.is_on_map(u):
			continue
		var h := str(s.unit_state[u].hex)
		if visible.has(u) and s.unit_def(u).get("division") == "Guards Armoured Division":
			column.append(h)
		elif u != uid and s.unit_side(u) == "german" and value(h) >= 6.0:
			posts.append(h)
	if column.is_empty() or posts.size() >= 2:
		return ""
	var best := ""
	var score := -INF
	for h in points:
		# 已就位的阻击队不因道路行军又离开。另派新部队仍限正常移动或进击。
		if s.phase == GameState.Phase.ROAD_MARCH and h != start:
			continue
		if not reach.has(h) or value(h) < 6.0 or HexGrid.distance(h, start) > 6:
			continue
		if h != start and (int(occupied.get(h, 0)) > 0 or s.stack_room_at(h, "german") <= 0):
			continue
		if posts.any(func(p): return HexGrid.distance(p, h) < 5):
			continue
		var d := 999
		for pos in column:
			if int(s.hexes[pos].col) <= int(s.hexes[h].col) + 2:
				d = mini(d, HexGrid.distance(pos, h))
		if d > 12:
			continue
		var sc := value(h) - 0.25 * float(reach[h]) - 0.25 * d + (1.5 if start == h else 0.0)
		if sc > score:
			score = sc
			best = h
	return best
