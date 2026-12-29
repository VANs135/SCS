extends RefCounted

## 移动阶段的防区计划。两翼相互投射控制区即可相接，不假定敌军一定停步。
const Screen = preload("res://scripts/ai/ai_line_screen.gd")
const Supply = preload("res://scripts/ai/ai_front_supply.gd")
const Elastic = preload("res://scripts/ai/ai_elastic_front.gd")
const LABELS := {"screen":"延伸战线","reserve":"机动预备","relieve":"接防","withdraw":"收缩防线",
		"depth":"纵深阻击","fallback":"主动收缩"}
var orders := {}
var sectors := []
var priorities := []
var _threats := {}
var _claimed := {}
var _anchors := {}
var _free := []
var _exposed := []
var _mobile := []
var _fields_left := 0
var _probes_left := 0
var _issued := ""
var cover := {}


func reset() -> void:
	_issued = ""
	orders.clear()
	sectors.clear()
	priorities.clear()
	_threats.clear()
	_claimed.clear()
	_anchors.clear()
	_free.clear()
	_exposed.clear()
	_mobile.clear()
	_fields_left = 24
	_probes_left = 12


## 用可见堆顶的印刷机动力试算接近路线。逐边考虑道路、地形和控制区。
## 限制展开量，不把敌方本轮已用的移动力当作下轮预算。
func _approach(s: GameState, u: String, dest: String, occupied: Dictionary) -> float:
	var origin: String = s.unit_state[u].hex
	var budget := float(s.printed_movement(u))
	var dist := {origin:0.0}
	var open := [[0.0,origin]]
	for i in 120:
		if open.is_empty():
			break
		var row := s._heap_pop(open)
		var h: String = row[1]
		if row[0]>dist[h]:
			continue
		if h==dest:
			return 1.0+budget-float(row[0])
		for n in s._nb_list.get(h,[]):
			if not s.hexes.has(n) or occupied.has(n) or s.is_exit_hex(n) or not s.hexes[n].get("on_map",true):
				continue
			if HexGrid.distance(n,dest)>HexGrid.distance(origin,dest)+1 or float(dist.get(n,INF))<=float(row[0]):
				continue
			var cost := float(row[0])+s.step_cost(u,h,n)
			if cost>budget or cost>=float(dist.get(n,INF)):
				continue
			if n!=dest and (s.ferry_key(h,n)!="" or s.is_full_hex_bridge(n) and s.bridge_blocks_move(h,n)):
				continue
			dist[n] = cost
			s._heap_push(open,[cost,n])
	return 0.0


func _danger(s: GameState, pair: Array, mid: String, occupied: Dictionary) -> Dictionary:
	var near := []
	for u in _threats:
		var h: String = _threats[u]
		var d := HexGrid.distance(h,mid)
		if d<1 or d>8 or absi(HexGrid.distance(h,pair[0])-HexGrid.distance(h,pair[1]))>2:
			continue
		near.append({"uid":u,"d":d})
	near.sort_custom(func(a,b):return a.d<b.d)
	for t in near.slice(0,2):
		if _probes_left<=0:
			break
		_probes_left-=1
		var margin := _approach(s,t.uid,mid,occupied)
		if margin>0.0:
			return {"from":_threats[t.uid],"margin":margin}
	return {}


## 两格之间必须有双方能控制的公共格。隔河不能投射控制区时不能算作连续。
func _linked(s: GameState, u: String, h: String, v: String, k: String) -> bool:
	var d := HexGrid.distance(h,k)
	if d==1:
		return Screen._projects(s,u,h,k) and Screen._projects(s,v,k,h)
	if d!=2:
		return false
	for n in s._nb_list[h]:
		if n in s._nb_list[k] and s.hexes.has(n) and not s.is_exit_hex(n) and s.enemy_units_at(n,s.unit_side(u)).is_empty() \
				and Screen._projects(s,u,h,n) and Screen._projects(s,v,k,n):
			return true
	return false


func _posts(s: GameState, a: String, b: String, occupied: Dictionary) -> Array:
	var cells := []
	var seen := {}
	for n in s._nb_list[a]:
		for h in s._nb_list.get(n,[]):
			if seen.has(h) or occupied.has(h) or not s.hexes.has(h) or HexGrid.distance(b,h)>2:
				continue
			seen[h] = true
			if s.is_exit_hex(h) or s.is_enclosed_hex(h) or s.is_full_hex_bridge(h) or not s.hex_units(h).is_empty():
				continue
			cells.append(h)
	return cells


func _trace_ok(s: GameState, side: String, u: String, h: String) -> bool:
	return not Supply.judged(s,side) or Supply.trace(s,side,u).has(h)


func _choose(s: GameState, side: String, pool: Array, cells: Array, field: Callable, pair: Array = []) -> Dictionary:
	var best := {}
	for u in pool:
		if orders.has(u):
			continue
		var start: String = s.unit_state[u].hex
		var reach := {}
		for h in cells:
			if _claimed.has(h) or HexGrid.distance(start,h)>5 or s.is_enemy_zoc(h,side):
				continue
			if h!=start and (s.stack_room_at(h,side)<=0 or not _trace_ok(s,side,u,h)):
				continue
			if pair.any(func(k):return not _linked(s,u,h,_anchors[k],k)):
				continue
			if reach.is_empty():
				if _fields_left<=0:
					break
				_fields_left-=1
				reach = field.call(u).get("dist",{})
			if not reach.has(h) and h!=start:
				continue
			var score := -float(reach.get(h,0.0))-0.4*Screen._cost(s,u)
			score+=float(s._hex_has_road(h))-float(s.defender_shift(h))
			if score>best.get("score",-INF):
				best = {"uid":u,"target":h,"score":score}
	return best


func _post(pick: Dictionary, role: String, replaces := "") -> void:
	orders[pick.uid] = {"role":role,"target":pick.target,"replaces":replaces}
	_claimed[pick.target] = true


## 没有步兵能补齐时，从威胁的另一侧选一个可通补的二线位置。
func _reserve(s: GameState, side: String, sector: Dictionary, field: Callable) -> Dictionary:
	var cells := []
	var mid: String = sector.mid
	for h in s._nb_list[mid]:
		if not s.hexes.has(h) or s.is_exit_hex(h) or s.is_enclosed_hex(h) or s.is_full_hex_bridge(h):
			continue
		if HexGrid.distance(h,sector.enemy)<=HexGrid.distance(mid,sector.enemy) or not s.enemy_units_at(h,side).is_empty():
			continue
		if not s.hex_units_side(h,side).is_empty() and not _mobile.any(func(u):return s.unit_state[u].hex==h):
			continue
		cells.append(h)
	return _choose(s,side,_mobile,cells,field)


func _collect(s: GameState, side: String, planner, front, screen, queue: Array, protected_ids: Array) -> Dictionary:
	var occupied := {}
	for u in s.observed_enemies(side):
		if Screen._mobile(s,u) and s.printed_attack(u)>0 and not s.is_artillery(u):
			_threats[u] = s.unit_state[u].hex
	for u in s.unit_state:
		if not s.is_on_map(u) or s.unit_side(u)!=side:
			continue
		var h: String = s.unit_state[u].hex
		occupied[h] = true
		if front.exempt.has(u) or u in protected_ids or screen.orders.has(u) or planner.corridor.has_task(u):
			continue
		if not s.regular_combat_unit(u) or not s.has_zoc(u) or s.is_artillery(u) or s.is_dg(u) or s.effective_defense(u)<=0:
			continue
		if screen.posts.has(u) or front.guards.has(u) or planner.is_reserved(u):
			var post: String = screen.posts.get(u,h)
			if not _anchors.has(post) or Screen._cost(s,u)<Screen._cost(s,_anchors[post]):
				_anchors[post] = u
			occupied[post] = true
			continue
		if u not in queue or s.unit_phase_done(u) or s.stack_room_at(h,side,[u])<=0:
			continue
		var trace := _trace_ok(s,side,u,h)
		if s.is_oos(u) or not trace:
			if not trace and not front.points.has(h):
				_exposed.append(u)
			continue
		if s.is_enemy_zoc(h,side):
			continue
		if Screen._mobile(s,u):
			_mobile.append(u)
		else:
			_free.append(u)
	# 前沿两翼可能尚未相接。只借用同格多余的步兵，单独的前哨先保留。
	for u in _free.duplicate():
		var h: String = s.unit_state[u].hex
		if _anchors.has(h) or not _threats.values().any(func(k):return HexGrid.distance(h,k)<=5):
			continue
		_anchors[h] = u
		_free.erase(u)
	return occupied


func _gaps(s: GameState, occupied: Dictionary, interests: Dictionary) -> Array:
	var pairs := []
	var sites := _anchors.keys()
	var stakes := {}
	for h in sites:
		stakes[h]=_stakes(h,interests)
	for i in sites.size():
		var a: String = sites[i]
		for j in range(i+1,sites.size()):
			var b: String = sites[j]
			if HexGrid.distance(a,b) not in [3,4]:
				continue
			# 已有部队连住两翼时不再在旁边构筑第二排。
			if sites.any(func(k):return k!=a and k!=b and HexGrid.distance(a,k)<=2 and HexGrid.distance(b,k)<=2 \
					and _linked(s,_anchors[k],k,_anchors[a],a) and _linked(s,_anchors[k],k,_anchors[b],b)):
				continue
			var cells := _posts(s,a,b,occupied)
			if cells.is_empty():
				continue
			var priority := maxf(stakes[a],stakes[b])
			for h in cells:
				if s._hex_has_road(h):
					priority+=1.0
					cells.erase(h)
					cells.push_front(h)
					break
			pairs.append({"wings":[a,b],"cells":cells,"score":priority})
	pairs.sort_custom(func(a,b):return a.score>b.score)
	var result := []
	for gap in pairs:
		if _probes_left<=0:
			break
		for h in gap.cells:
			var risk := _danger(s,gap.wings,h,occupied)
			if not risk.is_empty():
				result.append({"wings":gap.wings,"mid":h,"enemy":risk.from,"cells":gap.cells,
						"score":gap.score+minf(2.0,float(risk.margin)/4.0)})
				break
	return result


## 失联而且正被夹击的孤立分队，就近退到仍有补给的友军旁。没有安全落点时交回原决策。
func _withdraw(s: GameState, side: String, field: Callable) -> void:
	var enemy := s.enemy_hex_set(side)
	for u in _exposed:
		var start: String = s.unit_state[u].hex
		var nb: Array = s._nb_list[start]
		if nb.filter(func(n):return enemy.has(n)).size()<2 or nb.any(func(n):return _anchors.has(n)):
			continue
		var cells := []
		for k in _anchors:
			if HexGrid.distance(k,start)>5:
				continue
			for h in s._nb_list[k]:
				if not s.hexes.has(h) or s.is_exit_hex(h) or s.is_full_hex_bridge(h) or not s.hex_units(h).is_empty():
					continue
				if _linked(s,u,h,_anchors[k],k):
					cells.append(h)
		var pick := _choose(s,side,[u],cells,field)
		if not pick.is_empty():
			_post(pick,"withdraw")


## 同一批预备队按各防区的风险调度。相邻的多个城市格不重复累计。
func _stakes(h: String, interests: Dictionary) -> float:
	var value := 0.0
	for k in interests:
		var d := HexGrid.distance(h,k)
		if d<=2:
			value=maxf(value,float(interests[k])-1.5*maxi(0,d-1))
	return value


func _allocate(s: GameState, side: String, planner, front, screen, occupied: Dictionary, field: Callable, evaluator, pool: Array) -> void:
	var interests := {}
	for h in front.points.keys()+planner.hold_weights().keys():
		if not s.hex_units_side(h,side).is_empty():
			interests[h]=4.0
	if Supply.judged(s,side):
		for h in s.supply_sources(side):
			if s.hexes.has(h):
				interests[h]=6.0
	for h in planner.emergency_hexes:
		if s.hexes.has(h):
			interests[h]=7.0
	var requests := []
	for h in screen.counters:
		var mid: String = screen.flanks.get(h,h)
		requests.append({"kind":"counter","mid":mid,"target":h,"score":2.0+float(screen.counters[h])+_stakes(mid,interests)})
	for h in screen.breaches:
		var support: Array = screen.breaches[h].support
		requests.append({"kind":"depth","mid":h,"score":3.0+minf(2.0,support.size())+_stakes(h,interests)})
	if not _threats.is_empty() and (not _free.is_empty() or not _mobile.is_empty()):
		for gap in _gaps(s,occupied,interests):
			gap.kind="gap"
			requests.append(gap)
	requests.sort_custom(func(a,b):return a.score>b.score if a.score!=b.score else a.mid<b.mid)
	var targets := []
	var depth_checks := 0
	for row in requests:
		priorities.append({"kind":row.kind,"mid":row.mid,"target":row.get("target",row.mid),"score":row.score})
		if row.kind=="counter":
			targets.append(row.target)
			if targets.size()<=6:
				var available := pool.filter(func(u):return not orders.has(u) and not front.guards.has(u))
				screen.assign_counter(s,evaluator,field,available,row.target)
				for u in screen.orders:
					_mobile.erase(u)
			continue
		if sectors.any(func(seg):return HexGrid.distance(seg.mid,row.mid)<=2):
			continue
		if row.kind=="depth":
			if depth_checks<4:
				depth_checks+=1
				Elastic.reinforce(s,side,self,screen,front,field,row.mid)
			continue
		var gap: Dictionary = row
		var pick := _choose(s,side,_free,gap.cells,field,gap.wings)
		var role := "screen"
		if pick.is_empty():
			role = "reserve"
			pick = _reserve(s,side,gap,field)
		if pick.is_empty():
			continue
		_post(pick,role)
		if role=="reserve":
			cover[pick.uid] = {"turn":s.turn,"mid":gap.mid,"enemy":gap.enemy,"position":pick.target}
		for h in gap.wings:
			var u: String = _anchors[h]
			if not screen.posts.has(u):
				front.guards[u] = h
		sectors.append({"wings":gap.wings,"mid":gap.mid,"enemy":gap.enemy,"unit":pick.uid,"role":role,"target":pick.target})
	screen.standby(s,evaluator,pool.filter(func(u):return not orders.has(u) and not front.guards.has(u)),targets)


func plan(s: GameState, side: String, planner, front, screen, queue: Array, protected_ids: Array, field: Callable, evaluator, counter_protected: Array) -> void:
	reset()
	if not front.active or s.phase!=GameState.Phase.MOVEMENT:
		return
	var occupied := _collect(s,side,planner,front,screen,queue,protected_ids)
	screen.opportunities(s,side,_anchors)
	var pool: Array = screen.counter_pool(s,planner,evaluator,queue,counter_protected)
	_withdraw(s,side,field)
	_allocate(s,side,planner,front,screen,occupied,field,evaluator,pool)
	Elastic.shorten(s,side,self,planner,screen,front,queue,protected_ids,field)
	# 仅轮换非接敌、非任务锁定的机动守军。接防抵达前旧守军仍归 guards 管理。
	for u in front.guards:
		var h: String = front.guards[u]
		if not Screen._mobile(s,u) or u not in queue or s.is_enemy_zoc(h,side) or s.unit_phase_done(u):
			continue
		if planner.is_reserved(u) or screen.posts.has(u) or s.stack_room_at(h,side)<=0 or s.is_full_hex_bridge(h):
			continue
		if not s.enemy_hex_set(side).keys().any(func(n):return HexGrid.distance(n,h)<=4):
			continue
		var pick := _choose(s,side,_free,[h],field)
		if not pick.is_empty() and Screen._cost(s,pick.uid)<Screen._cost(s,u):
			_post(pick,"relieve",u)


func issued(u: String) -> void:
	_issued = u


## 只保留实际到位并仍受威胁的预备队。空缺消失、敌军被歼或改领专责时解除。
func exploitation(s: GameState, side: String, front, screen) -> void:
	for u in cover.keys():
		var post: Dictionary = cover[u]
		if post.turn!=s.turn or not s.is_on_map(u) or s.unit_state[u].hex!=post.position \
				or front.exempt.has(u) or screen.posts.has(u) or s.is_enemy_zoc(post.position,side) \
				or (not post.get("depth",false) and not s.hex_units(post.mid).is_empty()) or s.enemy_units_at(post.enemy,side).is_empty() \
				or not _trace_ok(s,side,u,post.position):
			if post.get("added_guard",false) and front.guards.get(u)==post.position:
				front.guards.erase(u)
			cover.erase(u)
		elif not front.guards.has(u):
			post["added_guard"] = true
			front.guards[u] = post.position


func reconcile(s: GameState, front, before_step := false) -> void:
	# 动画交给界面后被取消，不能把未到达的接防当作已完成。
	if before_step and _issued!="":
		if orders.has(_issued) and (not s.is_on_map(_issued) or s.unit_state[_issued].hex!=orders[_issued].target):
			cancel(_issued)
		_issued = ""
	for u in orders:
		var job: Dictionary = orders[u]
		if not s.is_on_map(u) or s.unit_state[u].hex!=job.target:
			continue
		front.guards[u] = job.target
		if job.replaces!="" and front.guards.get(job.replaces)==job.target and not s.is_dg(u):
			front.guards.erase(job.replaces)


func cancel(u: String) -> void:
	orders.erase(u)
	cover.erase(u)
	sectors = sectors.filter(func(seg):return seg.unit!=u)


func valid(s: GameState, side: String, u: String) -> bool:
	var job: Dictionary = orders[u]
	var h: String = job.target
	if s.unit_phase_done(u) or not s.enemy_units_at(h,side).is_empty() or s.stack_room_at(h,side)<=0:
		return false
	if s.is_enemy_zoc(h,side) or not _trace_ok(s,side,u,h):
		return false
	if job.role=="depth" and s.enemy_units_at(job.tip,side).is_empty():
		return false
	if job.role=="fallback" and (not s.is_on_map(job.anchor) or not _linked(s,u,h,job.anchor,s.unit_state[job.anchor].hex) \
			or not Elastic.safe_pullback(s,side,u,h)):
		return false
	if job.replaces!="":
		return s.is_on_map(job.replaces) and s.unit_state[job.replaces].hex==h
	return s.hex_units_side(h,side).is_empty()
