extends RefCounted

## INS 近卫撤出用的反向最短路。以所有出口共同为终点，按正向进入目的格计费。
## 仅用于排序和估计，当前阶段能走的终点始终由 walk_field 决定。
var _signature: Array = []
var _fields := {}
var _blocked := {}


func refresh(s: GameState, side: String) -> void:
	var enemies := {}
	for uid in s.unit_state:
		if s.is_on_map(uid) and s.unit_side(uid) != side and s.unit_blocks_movement(uid):
			enemies[s.unit_state[uid].hex] = true
	var sig := [s.get_instance_id(), side, s.weather, hash(s.bridges), hash(s.engineer_works), hash(enemies),
		hash(s.zoc_hexes(s.other_side(side))), hash(s.exit_hexes)]
	if sig != _signature:
		_fields.clear()
		_signature = sig
		_blocked = enemies


func field(s: GameState, uid: String, until := "", destination := "") -> Dictionary:
	# INS 高 MA 的圩田费用、装甲轻桥限制和 DUKW 通行资格按当前面分组。
	var bound: bool = s.profile.unit_bound_by_xxx_boundary(s, uid)
	# 从界内出发的部队不可能进入界外再绕回来。被迫退到界外的部队另建完整场。
	var inside: bool = bound and s.profile.hex_within_xxx_boundary(s.unit_state[uid].hex)
	var key := str([s.printed_movement(uid) >= 8, s.is_dukw(uid),
		s.profile._is_armor(s.unit_def(uid)), s.is_motorized(uid), bound, inside, destination])
	if not _fields.has(key):
		var heap := []
		var dist := {}
		var goals: Array = s.exit_hexes.keys() if destination=="" else [destination]
		for h in goals:
			dist[h] = 0.0
			s._heap_push(heap, [0.0, h])
		_fields[key] = {"heap": heap, "dist": dist, "settled": {}}
	var search: Dictionary = _fields[key]
	if until == "" or not search.settled.has(until):
		_reverse(s, uid, search, until, inside)
	return search.settled


## 只扩展到已求出起点的最短路。保留堆，下支纵队可以从同一前沿继续搜索。
## 已定距的格子包含所有比起点更靠近出口的落点，未定距的估值决不向外提供。
func _reverse(s: GameState, uid: String, search: Dictionary, until: String, inside: bool) -> void:
	var dist: Dictionary = search.dist
	var heap: Array = search.heap
	var duck := s.is_dukw(uid)
	while not heap.is_empty():
		var node := s._heap_pop(heap)
		var to_hx := str(node[1])
		var base := float(node[0])
		if base > float(dist[to_hx]):
			continue
		search.settled[to_hx] = base
		for from_hx in s._nb_list.get(to_hx, []):
			if from_hx == "" or _blocked.has(from_hx) or float(dist.get(from_hx, INF)) <= base:
				continue
			if not bool(s.hexes.get(from_hx, {}).get("on_map", false)) or not s.profile.in_play_area(from_hx):
				continue
			if inside and not s.profile.hex_within_xxx_boundary(from_hx):
				continue
			if not duck and s.is_enclosed_hex(from_hx):
				continue
			# 不预支下阶段的渡口额度。当前阶段实际能渡时，仍会评估彼岸落点。
			if s._is_ferry_crossing(from_hx, to_hx):
				continue
			var edge := s.step_cost(uid, from_hx, to_hx)
			if edge >= GameState.INF or not s.profile.move_step_allowed(s, uid, from_hx, to_hx):
				continue
			var d := base + edge
			if d < float(dist.get(from_hx, INF)):
				dist[from_hx] = d
				s._heap_push(heap, [d, from_hx])
		if to_hx == until:
			break


## 以当前面、补给状态和天气估计常规移动/进击的时限。不预支道路行军。
func timing(s: GameState, uid: String, deadline: int, destination := "") -> Dictionary:
	var start: String = s.unit_state[uid].hex
	var mp := float(field(s, uid, start, destination).get(start, INF))
	var ma := s.effective_ma(uid)
	if mp == INF or ma <= 0:
		return {"reachable": false}
	var exploit := bool(s.unit_def(uid).get("exploit", false)) and not s.cannot_exploit(uid) \
		and s.profile.exploitation_allowed(s.weather)
	var windows := 2 if exploit else 1
	var available := 0.0
	if s.phase != GameState.Phase.EXPLOITATION and int(s.unit_state[uid].get("no_move_turn", -1)) != s.turn:
		available = ma if s.phase == GameState.Phase.ROAD_MARCH else maxf(0, ma - float(s.unit_state[uid].get("mp_spent", 0)))
	if exploit and int(s.unit_state[uid].get("no_move_turn", -1)) != s.turn:
		if s.phase != GameState.Phase.EXPLOITATION:
			available += ma
		elif s.movement_block_reason(uid) == "":
			available = maxf(0, ma - float(s.unit_state[uid].get("mp_spent", 0)))
	var eta := s.turn + ceili(maxf(0, mp - available) / (windows * ma))
	var phases := maxi(1, ceili(mp / ma))
	var latest := deadline - floori(float(phases - 1) / windows)
	return {"reachable": true, "mp": mp, "eta_turn": eta, "latest_turn": latest,
		"latest_phase": "exploitation" if exploit and phases % 2 == 1 else "movement",
		"slack": deadline - eta}
