extends RefCounted

const Supply = preload("res://scripts/ai/ai_front_supply.gd")
var _supply_checks := 0
var prefer_infantry := false

## 面对可见快速部队，沿已有阵地找缺口。控制区只能增加穿插代价，不能当作实体守军。
var posts := {} # uid -> 负责守备的格
var counters := {} # 敌格 -> 反击优先级
var breaches := {} # 突入格 -> 两翼和支援方向
var flanks := {} # 敌侧翼格 -> 突入格
var orders := {} # 机动预备队 -> 反击阵位
var committed := {} # 已调动的机动单位 -> 敌格
# 只记实际宣攻的反击地点，不记敌方编制。下一次普通移动按当前可见态势重新找机会。
var battles := {}
var planned := {}
var followups := {}
var _stamp := []
var _garrisons := {}

func reset() -> void:
	posts.clear()
	_garrisons.clear()
	_supply_checks=0
	counters.clear()
	breaches.clear()
	flanks.clear()
	orders.clear()
	committed.clear()
	followups.clear()
	_stamp.clear()


static func _mobile(s: GameState, u: String) -> bool:
	return s.unit_def(u).get("exploit",false) or s.printed_movement(u)>=9


static func _cost(s: GameState, u: String) -> float:
	return s.effective_attack(u)*2.0 + s.printed_movement(u)*0.25 - minf(5.0,s.effective_defense(u))*0.35


static func _projects(s: GameState, u: String, h: String, n: String) -> bool:
	if not s.has_zoc(u):
		return false
	if s.profile.has_method("projects_zoc_into"):
		return s.profile.projects_zoc_into(s,u,h,n)
	return s.can_enter_for_zoc(u,h,n)


## 两翼之间至多隔一空格。排除相邻的两个友军，避免绕着同一堆部队填成一团。
static func _span(s: GameState, h: String, wings: Array, own: Dictionary) -> Array:
	for a in wings:
		for b in wings:
			if a!=b and HexGrid.distance(a,b)==2:
				if s._nb_list[a].any(func(n):return n!=h and own.has(n) and n in s._nb_list[b]):
					continue
				return [a,b]
	return []


## 出图、走廊、尚未解放的配属装甲和首批突破纵队不另领守线任务。
static func dedicated(s: GameState, u: String, planner, evaluator) -> bool:
	if planner.corridor.has_task(u) or evaluator.unit_may_exit(u) or s.is_bridging_unit(u):
		return true
	if s.profile.work_id!="it-never-snows":
		return false
	if not s.profile.unit_may_attack(s,u):
		return true
	var d := s.unit_def(u)
	if "assigned_to_us_airborne" in d.get("capabilities",[]) and not s.released_divisions.has(d.division):
		return true
	return s.turn==1 and s.scenario.get("scenarioId")=="5.12" and s.unit_side(u)=="allied" \
			and s.unit_state[u].get("entry_turn",0)==s.turn and s.profile.unit_bound_by_xxx_boundary(s,u)


static func gap_danger(s: GameState, h: String, pair: Array, own: Dictionary, threats: Array) -> float:
	var danger := 0.0
	for threat in threats:
		var d := HexGrid.distance(threat.hex,h)
		if d>threat.reach or d<1 or absi(HexGrid.distance(pair[0],threat.hex)-HexGrid.distance(pair[1],threat.hex))>1:
			continue
		# 来敌需能从防线的一侧进入；隔着不可通行的河岸不算缺口。
		var access := false
		for n in s._nb_list[h]:
			if not s.hexes.has(n) or own.has(n) or HexGrid.distance(n,threat.hex)>=d:
				continue
			if s.can_enter_for_zoc(threat.uid,n,h):
				access = true
				break
		if access:
			danger = maxf(danger,float(threat.reach-d+1)/threat.reach)
	return danger


func prepare(s: GameState, side: String, planner, evaluator, field: Callable, reserved: Array) -> void:
	var stamp := [s.get_instance_id(),s.turn,s.phase,side]
	if _stamp==stamp:
		return
	reset()
	_stamp = stamp
	for h in battles.keys():
		if s.turn-battles[h] not in [0,1]:
			battles.erase(h)
	for h in planned.keys():
		if planned[h]!=s.turn:
			planned.erase(h)
	if s.phase not in [GameState.Phase.ROAD_MARCH,GameState.Phase.MOVEMENT,GameState.Phase.COMBAT,GameState.Phase.EXPLOITATION]:
		return
	planner.ensure()
	var threats: Array = planner.battlefield.moving_threats(s)
	if threats.is_empty() and s.phase not in [GameState.Phase.MOVEMENT,GameState.Phase.COMBAT]:
		return
	var own := {}
	var secondary := {}
	for u in s.unit_state:
		if not s.is_on_map(u) or s.unit_side(u)!=side or not s.regular_combat_unit(u) or s.is_artillery(u) or s.is_bridging_unit(u):
			continue
		if not s.has_zoc(u) or s.is_dg(u) or s.is_oos(u) or s.effective_defense(u)<=0:
			continue
		var h: String = s.unit_state[u].hex
		own.get_or_add(h,[]).append(u)
		if _mobile(s,u) or u in reserved or planner.is_reserved(u) or dedicated(s,u,planner,evaluator):
			continue
		secondary.get_or_add(h,[]).append(u)
	if secondary.is_empty() and planner.hold_weights().is_empty():
		return
	for h in secondary:
		secondary[h].sort_custom(func(a,b):return _cost(s,a)<_cost(s,b))
	var anchors := {}
	var spans := {}
	for h in own:
		for n in s._nb_list.get(h,[]):
			if not s.hexes.has(n) or s.is_exit_hex(n):
				continue
			if own[h].any(func(u):return _projects(s,u,h,n)):
				spans.get_or_add(n,[]).append(h)
	var gaps := []
	var blocked := s.enemy_hex_set(side)
	var hold: Dictionary = planner.hold_weights()
	# 预留的据点守军也能掩护反击，从相邻格展开，不必挤回城内。
	for u in planner.reserves:
		var h: String = planner.reserves[u].hex
		if u in own.get(h,[]):
			_garrisons[u]=h
	var goals: Dictionary = planner.goal_weights()
	for h in spans:
		if blocked.has(h) and s.phase in [GameState.Phase.MOVEMENT,GameState.Phase.COMBAT]:
			var wings: Array = spans[h].filter(func(n):return secondary.has(n) or hold.has(n))
			var pressure: bool = wings.any(func(n):return hold.has(n))
			if wings.size()<2 and not pressure:
				continue
			var pair := _span(s,h,wings,own)
			var breach := not pair.is_empty()
			var shaken := s.visible_defenders(h,side).any(func(u):return s.is_dg(u))
			var key: bool = goals.has(h) or pressure or evaluator.target_weight(h)>0.0
			var supported: bool = s._nb_list[h].any(func(n):return blocked.has(n))
			if not breach and not shaken and not key:
				continue
			if breach:
				for wing in wings:
					anchors[wing] = true
				var support: Array = s._nb_list[h].filter(func(n):return blocked.has(n))
				breaches[h] = {"wings":pair,"support":support}
				# 突出部只有一个相邻支援格，比较地形修正后的可见防御。
				# 优先切入薄弱侧翼，仍须通过攻击阵位、补给和战力比检查。
				if support.size()==1 and not shaken:
					var k: String = support[0]
					var tip := s.estimated_defense(h)*pow(1.5,-s.defender_shift(h))
					var flank := s.estimated_defense(k)*pow(1.5,-s.defender_shift(k))
					if flank<tip and s._nb_list[k].filter(func(n):return blocked.has(n)).size()<=2:
						flanks[k]=h
						counters[k]=maxf(4.0,float(counters.get(k,0)))
			if supported and not shaken and not key:
				continue
			var urgent: bool = h in planner.emergency_hexes or wings.any(func(n):return n in planner.emergency_hexes)
			counters[h] = maxf(float(counters.get(h,0)),1.0 + float(breach) + float(shaken) + float(key) + 2.0*float(pressure) + 3.0*float(urgent))
			continue
		if spans[h].size()<2 or blocked.has(h):
			continue
		var pair := _span(s,h,spans[h],own)
		if pair.is_empty():
			continue
		var danger := gap_danger(s,h,pair,own,threats)
		if danger<=0:
			continue
		if own.has(h):
			anchors[h] = true
			for wing in pair:
				anchors[wing] = true
			continue
		if s.phase!=GameState.Phase.MOVEMENT or s.stack_room_at(h,side)<=0 or s.is_enclosed_hex(h):
			continue
		if not s.hex_units_side(h,side).is_empty():
			continue
		var road: bool = not s.hexes[h].get("road_nb",[]).is_empty()
		gaps.append({"hex":h,"pair":pair,"score":danger+float(road)})
	# 先守已有的线，只留一枚次要单位，同格机动主力仍可离开。
	for h in anchors:
		var keep: Array = secondary.get(h,[])
		if keep.is_empty():
			continue
		posts[keep[0]] = h
	gaps.sort_custom(func(a,b):return a.score>b.score)
	var taken := {}
	var endpoints := {}
	for gap in gaps:
		var dest: String = gap.hex
		if gap.pair.any(func(h):return int(taken.get(h,0))>=own[h].size()):
			continue
		var winner := ""
		var best := INF
		for h in secondary:
			var distance := HexGrid.distance(h,dest)
			if distance>4 or s.is_enemy_zoc(h,side):
				continue
			var remaining: int = own[h].size()-int(taken.get(h,0))
			# 同格的机动部队可能立即转用，不能把它当作留下来的守军。
			if h in gap.pair or endpoints.has(h) or anchors.has(h) or spans.has(h):
				if secondary[h].size()-int(taken.get(h,0))<=1 and not own[h].any(func(u):return planner.is_reserved(u)):
					continue
			if remaining<=0:
				continue
			for u in secondary[h]:
				if posts.has(u) or s.unit_phase_done(u):
					continue
				var cost := _cost(s,u)+distance+(0.0 if remaining>1 else 3.0)
				if prefer_infantry and s.unit_class(u)=="infantry":
					cost -= 4.0
				if cost>=best or not _projects(s,u,dest,gap.pair[0]) or not _projects(s,u,dest,gap.pair[1]):
					continue
				if evaluator.supply_known() and evaluator.in_supply(h,u) and not evaluator.in_supply(dest,u):
					continue
				var reach: Dictionary = field.call(u).get("dist",{})
				if not reach.has(dest):
					continue
				winner = u
				best = cost
		if winner=="":
			continue
		posts[winner] = dest
		var source: String = s.unit_state[winner].hex
		taken[source] = int(taken.get(source,0))+1
		for h in gap.pair:
			endpoints[h] = true
			if not secondary.has(h) or own[h].any(func(u):return posts.get(u,"")==h):
				continue
			for u in secondary[h]:
				if not posts.has(u):
					posts[u] = h
					break


## 反击后敌人让出交战格，且原阵地仍能掩护下一击，才考虑继续出击。
func opportunities(s: GameState, side: String, anchors: Dictionary) -> void:
	if battles.is_empty() or s.phase!=GameState.Phase.MOVEMENT:
		return
	var enemy := s.enemy_hex_set(side)
	for old in battles:
		if battles[old]!=s.turn-1 or enemy.has(old) or breaches.keys().any(func(h):return HexGrid.distance(h,old)<=2):
			continue
		var best := {}
		for h in enemy:
			if counters.has(h) or HexGrid.distance(old,h)>2 or s._nb_list[h].any(func(n):return enemy.has(n)):
				continue
			var score := s.estimated_defense(h)*pow(1.5,-s.defender_shift(h))
			if score>=best.get("score",INF):
				continue
			for k in anchors:
				var guard: String = anchors[k]
				if HexGrid.distance(k,old)>2 or HexGrid.distance(k,h)>2 or s.unit_state[guard].hex!=k:
					continue
				if s.is_dg(guard) or s.is_oos(guard) or (Supply.judged(s,side) and not Supply.supplied(s,side,guard)):
					continue
				if s._nb_list[h].any(func(n):return n in s._nb_list[k] and _projects(s,guard,k,n)):
					best={"target":h,"origin":old,"guard":guard,"anchor":k,"score":score}
					break
		if not best.is_empty():
			followups[best.target]=best
			counters[best.target]=1.5


## 比较单独和协同出击时，使用同一套通行、补给、敌情和格边检查。
func _approaches(s: GameState, u: String, evaluator, reach: Dictionary, target: String) -> Array:
	var choices := []
	if s.is_dg(u) or s.is_oos(u) or s.is_artillery(u) or s.is_bridging_unit(u) or s.unit_phase_done(u):
		return choices
	if not s.regular_combat_unit(u) or not s.profile.unit_may_attack(s,u) or s.effective_attack(u)<=0:
		return choices
	var side := s.unit_side(u)
	var start: String = s.unit_state[u].hex
	var enemies := s.enemy_hex_set(side)
	if not enemies.has(target) or HexGrid.distance(start,target)>5:
		return choices
	if s.profile.attack_block_reason(s,u,target)!="":
		return choices
	if s.is_enemy_zoc(start,side) and not s.can_attack_from(u,target):
		return choices
	for h in s._nb_list[target]:
		if not s.hexes.has(h) or s.is_exit_hex(h) or enemies.has(h):
			continue
		if h!=start and (not reach.has(h) or s.stack_room_at(h,side)<=0 or s.is_full_hex_bridge(h)):
			continue
		if not s.profile.attack_entry_allowed(s,u,h,target):
			continue
		var edge := s.edge_kind(h,target)
		if not s.profile.can_attack_across_edge(edge,s.weather):
			continue
		if s._nb_list[h].any(func(n):return n!=target and enemies.has(n)):
			continue
		var covered := _garrisons.keys().any(func(id):return s.is_on_map(id) and s.unit_state[id].hex==_garrisons[id] \
				and h in s._nb_list[_garrisons[id]] and _projects(s,id,_garrisons[id],h))
		if followups.has(target):
			var post: Dictionary = followups[target]
			if u==post.guard or not s.is_on_map(post.guard) or s.unit_state[post.guard].hex!=post.anchor \
					or s.is_dg(post.guard) or s.is_oos(post.guard) or h not in s._nb_list[post.anchor] \
					or enemies.has(post.origin) or (Supply.judged(s,side) and not Supply.supplied(s,side,post.guard)) \
					or not _projects(s,post.guard,post.anchor,h) or s._nb_list[target].any(func(n):return enemies.has(n)):
				continue
			covered=true
		if flanks.has(target):
			# 侧翼进攻必须实际得到留守翼端的掩护。不能从突入部队正面穿过去。
			var pair: Array = breaches[flanks[target]].wings
			covered = pair.any(func(k):return h in s._nb_list[k] and s.hex_units_side(k,side).any(func(id):
				return id!=u and (posts.get(id)==k or _garrisons.get(id)==k) and _projects(s,id,k,h)))
			if not covered:
				continue
		if not covered and not posts.keys().any(func(id):return s.is_on_map(id) and HexGrid.distance(s.unit_state[id].hex,h)<=1) and not s.hex_units_side(h,side).any(func(id):return id!=u and s.has_zoc(id)):
			continue
		if evaluator.supply_known() and not evaluator.in_supply(h,u):
			# 空的敌控格在当前补给网外，进驻后可以抵消敌控区的补给阻断。
			if not covered or not s.is_enemy_zoc(h,side) or s.is_enemy_zoc(start,side):
				continue
			if s.profile.has_unit_supply_override():
				if _supply_checks>=4 and not orders.has(u):
					continue
				_supply_checks+=1
				if not Supply.supplied(Supply.preview(s,u,h),side,u):
					continue
			elif not s._nb_list[h].any(func(n):return evaluator.in_supply(n,u) and s.can_enter_for_zoc("",n,h,side)):
				continue
		var strength := s.attack_strength(u,target) if h==start else s.effective_attack(u)*s.profile.attack_across_edge_multiplier(edge,s.weather)
		if strength>0:
			var cost := float(reach.get(h,0))*0.25 + s.stack_count(h,side)*0.5
			choices.append({"uid":u,"hex":h,"target":target,"power":strength,"cost":cost})
	return choices


## 优先处理威胁守备目标的突出部。同一方向够用即止，避免所有预备队挤在一格。
func counter_pool(s: GameState, planner, evaluator, queue: Array, protected_ids: Array) -> Array:
	orders.clear()
	if counters.is_empty() or s.phase!=GameState.Phase.MOVEMENT:
		return []
	var pool := []
	for u in queue:
		if u in protected_ids or posts.has(u) or not s.is_on_map(u) or not _mobile(s,u):
			continue
		if planner.is_reserved(u) or dedicated(s,u,planner,evaluator) or planner.operations.relief_target(u)!="":
			continue
		var start: String = s.unit_state[u].hex
		if s.stack_room_at(start,s.unit_side(u),[u])<=0:
			continue
		pool.append(u)
	return pool


func assign_counter(s: GameState, evaluator, field: Callable, pool: Array, target: String) -> void:
	var nearby := pool.filter(func(u):return not orders.has(u) and HexGrid.distance(s.unit_state[u].hex,target)<=5)
	nearby.sort_custom(func(a,b):return s.effective_attack(a)>s.effective_attack(b))
	var choices := []
	for u in nearby.slice(0,8):
		choices.append_array(_approaches(s,u,evaluator,field.call(u).get("dist",{}),target))
	var defense := s.estimated_defense(target)
	var shift := s.defender_shift(target)
	var best := []
	var cost := INF
	for a in choices:
		if a.cost<cost and int(s.attack_column(a.power,defense).index)+shift>=4:
			best = [a]
			cost = a.cost
	if best.is_empty():
		for i in choices.size():
			var a: Dictionary = choices[i]
			for j in range(i):
				var b: Dictionary = choices[j]
				if a.uid==b.uid or a.hex==b.hex or a.cost+b.cost>=cost:
					continue
				if int(s.attack_column(a.power+b.power,defense).index)+shift>=4:
					best = [a,b]
					cost = a.cost+b.cost
	for pick in best:
		if best.size()==2:
			pick.follow = pick.uid==best[1].uid
			pick.partner = best[0].uid if pick.follow else best[1].uid
		if flanks.has(target):
			pick.flank_of=flanks[target]
		if followups.has(target):
			var post: Dictionary = followups[target]
			pick.origin=post.origin
			posts[post.guard]=post.anchor
		orders[pick.uid] = pick


func standby(s: GameState, evaluator, pool: Array, targets: Array) -> void:
	# 敌军已贴近要点且没有合适的反击战力比，保留一枚邻近的机动预备队。
	# 所有反击任务都分配完以后再留人，避免先到的威胁抢走可参加合击的部队。
	var side: String = s.active_side
	for target in targets:
		if orders.values().any(func(p):return p.target==target):
			continue
		for h in _garrisons.values():
			if target not in s._nb_list[h]:
				continue
			for u in pool:
				var start: String = s.unit_state[u].hex
				if orders.has(u) or posts.has(u) or start not in s._nb_list[h] or s.is_enemy_zoc(start,side):
					continue
				if s.is_dg(u) or s.is_oos(u) or s.is_artillery(u) or not s.has_zoc(u) or not _projects(s,u,start,h):
					continue
				if evaluator.supply_known() and not evaluator.in_supply(start,u):
					continue
				posts[u]=start
				break
			break


func response(s: GameState, u: String, evaluator, reach: Dictionary) -> Dictionary:
	var pick: Dictionary = orders.get(u,{})
	if pick.is_empty():
		return {}
	if pick.has("flank_of") and s.enemy_units_at(pick.flank_of,s.unit_side(u)).is_empty():
		return {}
	if pick.has("partner"):
		var partner: String = pick.partner
		if not s.is_on_map(partner) or s.is_dg(partner) or s.is_oos(partner):
			return {}
		# 先手因场上变化未能到位，后手不能再按合击战力独自出动。
		if pick.follow and (committed.get(partner)!=pick.target or not s.can_attack_from(partner,pick.target)):
			return {}
	for option in _approaches(s,u,evaluator,reach,pick.target):
		if option.hex==pick.hex:
			return option
	return {}
