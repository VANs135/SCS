extends RefCounted

## 夺点后的近距离警戒。守军留在要点，余部向敌军能接近的方向展开。
const Screen = preload("res://scripts/ai/ai_line_screen.gd")
const Supply = preload("res://scripts/ai/ai_front_supply.gd")
const Points = preload("res://scripts/ai/ai_secondary_points.gd")
const MAX_FIELDS := 10
var orders := {}
var posts := {}
var _seen := {}
var _phase := -1
var _fields := 0
var _reserved := {}


func reset() -> void:
	posts.clear()
	_new_phase()


func _new_phase() -> void:
	orders.clear()
	_seen.clear()
	_reserved.clear()
	_phase = -1
	_fields = 0


## 按下次普通移动的完整预算估计能抵达的攻击阵位。重新寻路会考虑绕行、
## 地形、道路、渡口和各作移动例外。隐藏算子不参与敌军试走。
static func approaches(s: GameState, side: String, enemy: String, center: String,
		visible: Dictionary, unit: String, post: String) -> Dictionary:
	var view := Supply.preview(s,unit,post)
	view.active_side = s.unit_side(enemy)
	view.phase = GameState.Phase.MOVEMENT
	for u in view.unit_state.keys():
		if s.unit_side(u)!=side and not visible.has(u):
			view.unit_state.erase(u)
	view.unit_state[enemy] = s.unit_state[enemy].duplicate()
	view.unit_state[enemy].mp_spent = 0.0
	view.unit_state[enemy].moved = false
	var reach: Dictionary = view.walk_field(enemy).get("dist",{})
	var lanes := {}
	var low := INF
	for h in s._nb_list[center]:
		if not reach.has(h) or not view.profile.can_attack_across_edge(view.edge_kind(h,center),view.weather):
			continue
		if not view.profile.attack_entry_allowed(view,enemy,h,center):
			continue
		lanes[h] = reach[h]
		low = minf(low,reach[h])
	return {"lanes":lanes,"cost":low}


## 只考虑实际控制且已有守军的地点。出图、清场、补给路径和一次性奖励不设驻军。
static func centers(s: GameState, side: String, victory: Dictionary) -> Dictionary:
	var result := {}
	for p in victory.get("paths",[]):
		if p.kind not in ["location","vp","bridge","airfield","control_hexes","control_ring","campaign_occupied"]:
			continue
		if p.kind=="bridge" and not p.met:
			continue
		for h in p.hexes:
			if s.control_of(h)!=side or s.is_exit_hex(h) or not s.hex_units_side(h,side).any(func(u):return s.has_zoc(u) and not s.is_artillery(u)):
				continue
			result[h] = maxf(float(result.get(h,0)),p.weight)
	return result


func _spares(s: GameState, side: String, center: String, available: Array, planner, front, screen, sectors) -> Array:
	var pool := []
	for u in available:
		if orders.has(u) or front.guards.has(u) or sectors.cover.has(u) or not s.is_on_map(u):
			continue
		var start: String = s.unit_state[u].hex
		if HexGrid.distance(start,center)>2 or not Points._free(s,side,u,planner,front,screen,sectors):
			continue
		# 允许尚未跟进的二线步兵接应刚到的先头部队，保留其他支点和临敌前哨。
		var rear: bool = start!=center and not front.points.has(start) and not Screen._mobile(s,u) \
				and not s.enemy_hex_set(side).keys().any(func(n):return HexGrid.distance(n,start)<=3)
		if not rear and not s.hex_units_side(start,side).any(func(v):return v!=u and s.has_zoc(v) and not s.is_artillery(v) \
				and (front.guards.get(v)==start or planner.is_reserved(v) or screen.posts.get(v)==start)):
			continue
		if Supply.judged(s,side) and not Supply.supplied(s,side,u):
			continue
		pool.append(u)
	pool.sort_custom(func(a,b):
		if Screen._mobile(s,a)!=Screen._mobile(s,b):
			return not Screen._mobile(s,a)
		return Screen._cost(s,a)<Screen._cost(s,b))
	return pool


func _options(s: GameState, side: String, center: String, u: String, enemy: String, walk: Callable) -> Array:
	var origin: String = s.unit_state[enemy].hex
	var options := []
	var reach: Dictionary = walk.call(u).get("dist",{})
	var trace := Supply.trace(s,side,u) if Supply.judged(s,side) else {}
	for h in s._nb_list[center]:
		if not reach.has(h) or _reserved.has(h) or not Points._open(s,side,h):
			continue
		if Supply.judged(s,side) and not trace.has(h):
			continue
		if not Screen._projects(s,u,h,center):
			continue
		var fresh := 0
		for n in s._nb_list[h]:
			if s.hexes.has(n) and not s.zoc_hexes(side).has(n) and HexGrid.distance(origin,n)<HexGrid.distance(origin,center) and Screen._projects(s,u,h,n):
				fresh+=1
		if fresh>0:
			options.append({"target":h,"fresh":fresh,"rank":fresh+float(s._hex_has_road(h))-float(s.defender_shift(h))-0.15*float(reach[h])})
	options.sort_custom(func(a,b):return a.rank>b.rank)
	return options


func _expand(s: GameState, side: String, center: String, enemy: String, visible: Dictionary, pool: Array, walk: Callable) -> Dictionary:
	var best := {}
	for u in pool.slice(0,3):
		var options := _options(s,side,center,u,enemy,walk)
		if options.is_empty() or _fields+2>MAX_FIELDS:
			continue
		var before := approaches(s,side,enemy,center,visible,u,s.unit_state[u].hex)
		_fields+=1
		if before.lanes.is_empty():
			break
		for c in options.slice(0,4):
			if _fields>=MAX_FIELDS:
				break
			var after := approaches(s,side,enemy,center,visible,u,c.target)
			_fields+=1
			var closed: int = before.lanes.size()-after.lanes.size()
			if after.cost<before.cost or closed<0 or (after.cost==before.cost and closed==0):
				continue
			var delay := minf(6.0,after.cost-before.cost)
			var rank: float = delay*3.0+closed*2.0+c.rank
			if rank>best.get("rank",-INF):
				best = {"uid":u,"center":center,"enemy":s.unit_state[enemy].hex,"target":c.target,
						"rank":rank,"before":before.cost,"after":after.cost if not after.lanes.is_empty() else -1,
						"lanes_before":before.lanes.size(),"lanes_after":after.lanes.size()}
		if not best.is_empty():
			break
	return best


func plan(s: GameState, side: String, planner, front, screen, sectors, attack, available: Array, protected_ids: Array, walk: Callable) -> void:
	if not front.active or s.phase not in [GameState.Phase.MOVEMENT,GameState.Phase.EXPLOITATION]:
		return
	if _phase!=s.phase:
		_new_phase()
		_phase=s.phase
	if _fields>=MAX_FIELDS or orders.size()>=2:
		return
	var held := centers(s,side,planner.victory)
	for h in held:
		front.points[h]=true
	var fresh := held.keys().filter(func(h):return not _seen.has(h))
	if fresh.is_empty():
		return
	var visible := s.observed_enemies(side)
	var free := available.filter(func(u):return u not in protected_ids)
	var risks := []
	for h in fresh:
		_seen[h]=true
		if attack.focus!="" and HexGrid.distance(attack.focus,h)<=5:
			continue
		if not s.hex_units_side(h,side).any(func(u):return front.guards.get(u)==h or planner.is_reserved(u) or screen.posts.get(u)==h):
			continue
		var pool := _spares(s,side,h,free,planner,front,screen,sectors)
		if pool.is_empty():
			continue
		for e in visible:
			var d := HexGrid.distance(s.unit_state[e].hex,h)
			if d<3 or d>6 or s.printed_attack(e)<=0 or s.is_artillery(e) or s.printed_movement(e)<=0:
				continue
			var rank := float(held[h])+float(Screen._mobile(s,e))*2.0-d
			risks.append({"h":h,"e":e,"pool":pool,"rank":rank})
	risks.sort_custom(func(a,b):return a.rank>b.rank)
	var served := {}
	for risk in risks:
		if orders.size()>=2 or _fields>=MAX_FIELDS:
			break
		if served.has(risk.h) or served.has(risk.e):
			continue
		var pool: Array = risk.pool.filter(func(u):return not orders.has(u))
		var best := _expand(s,side,risk.h,risk.e,visible,pool,walk)
		if best.is_empty():
			continue
		orders[best.uid]=best
		_reserved[best.target]=true
		served[risk.h]=true
		served[risk.e]=true


## 界面确认落子之后才留守。若敌军消失、要点失守或断补，恢复普通决策。
func reconcile(s: GameState, side: String, front) -> void:
	if not front.active:
		orders.clear()
		return
	if _phase!=s.phase:
		_new_phase()
		_phase=s.phase
	for u in orders:
		if s.is_on_map(u) and s.unit_state[u].hex==orders[u].target:
			posts[u]=orders[u]
	for u in posts.keys():
		var job: Dictionary = posts[u]
		if not s.is_on_map(u) or s.unit_state[u].hex!=job.target or s.control_of(job.center)!=side \
				or s.enemy_units_at(job.enemy,side).is_empty() or front.exempt.has(u) or s.is_oos(u):
			if job.get("added_guard",false) and front.guards.get(u)==job.target:
				front.guards.erase(u)
			posts.erase(u)
		elif not front.guards.has(u):
			front.guards[u]=job.target
			job.added_guard=true


func valid(s: GameState, side: String, u: String, planner, front, screen, sectors) -> bool:
	var job: Dictionary = orders[u]
	if not Points._free(s,side,u,planner,front,screen,sectors) or front.guards.has(u):
		return false
	if s.enemy_units_at(job.enemy,side).is_empty() or s.control_of(job.center)!=side or s.hex_units_side(job.center,side).is_empty():
		return false
	return Points._open(s,side,job.target) and Points._safe(s,side,u,job.target)
