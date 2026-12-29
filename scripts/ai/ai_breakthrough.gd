extends RefCounted

## 野战突破。选定一处相互支援的敌阵，留一翼牵制，集中增援另一翼。
const Supply = preload("res://scripts/ai/ai_front_supply.gd")
const Screen = preload("res://scripts/ai/ai_line_screen.gd")
const Objective = preload("res://scripts/ai/ai_objective_attack.gd")
var attack := {}
var fought := ""
var sweep := {}
var _fields := {}


func reset() -> void:
	attack.clear()
	fought=""
	sweep.clear()
	_fields.clear()


func _reach(u: String, walk: Callable) -> Dictionary:
	if not _fields.has(u) and _fields.size()<8:
		_fields[u]=walk.call(u).get("dist",{})
	return _fields.get(u,{})


func _can_post(s: GameState, side: String, h: String) -> bool:
	return s.hexes.has(h) and s.hex_units(h).is_empty() and s.stack_room_at(h,side)>0 \
			and not s.is_exit_hex(h) and not s.is_full_hex_bridge(h) and not s.is_enclosed_hex(h)


func _pool(s: GameState, side: String, ai, queue: Array, held: Array) -> Array:
	var free := []
	for u in queue:
		if u in held or ai.field_front.exempt.has(u) or ai.field_front.guards.has(u) or ai.planner.is_reserved(u):
			continue
		if not s.is_on_map(u) or s.unit_phase_done(u) or s.is_oos(u) or s.is_dg(u) or s.is_artillery(u) or not s.has_zoc(u):
			continue
		var start: String = s.unit_state[u].hex
		if s.is_enemy_zoc(start,side) or s.stack_room_at(start,side,[u])<=0 or ai.field_front.points.has(start):
			continue
		if not s.regular_combat_unit(u) or s.effective_attack(u)<=0 or not s.profile.unit_may_attack(s,u):
			continue
		if Supply.judged(s,side) and not Supply.supplied(s,side,u):
			continue
		free.append(u)
	free.sort_custom(func(a,b):return s.effective_attack(a)>s.effective_attack(b))
	return free


func _column(s: GameState, side: String, h: String, ids: Array) -> int:
	var p := s.forecast_combat(h,ids)
	return Objective.column(s,side,h,p) if not p.is_empty() else -1


## 不消耗骰子，不把支援射击当成已经命中。用实际到位后的攻击格边试算。
func _rank(s: GameState, side: String, row: Dictionary, u: String, h: String, cost: float) -> Dictionary:
	var view := Supply.preview(s,u,h)
	if not view.can_attack_from(u,row.target):
		return {}
	var col := _column(view,side,row.target,row.group+[u])
	if col<4 or col<=row.before:
		return {}
	var rank := float(mini(5,col))*2.0+float(row.value)-0.25*cost
	if col>=5:
		rank+=2.0
	return {"uid":u,"hex":h,"target":row.target,"anchor":row.anchor,"base":row.base,
			"group":row.group,"before":row.before,"column":col,"rank":rank}


func _concentrate(s: GameState, side: String, ai, free: Array, held: Array, walk: Callable) -> void:
	var enemy := s.enemy_hex_set(side)
	var goals: Dictionary = ai.planner.goal_weights()
	var axis: String = ai.planner.operations.focus
	if free.is_empty() or goals.is_empty() or ai.planner.operations.holding:
		return
	var rows := []
	for target in enemy:
		if ai.ring.mode=="contain" and target in ai.ring.targets:
			continue
		if ai.line_screen.counters.has(target) or not s._nb_list[target].any(func(n):return enemy.has(n)):
			continue
		var group := s.attackers_for(target,side).filter(func(u):return u not in held and not ai.field_front.exempt.has(u) \
				and not ai.planner.is_reserved(u) and not s.is_dg(u) and not s.is_oos(u) and s.attack_strength(u,target)>0)
		if group.is_empty():
			continue
		var before := _column(s,side,target,group)
		if before>=5:
			continue
		var value := -INF
		for g in goals:
			if not s.hexes.has(g) or s.is_exit_hex(g):
				continue
			var distance := HexGrid.distance(target,g)
			if distance>8:
				continue
			value=maxf(value,3.0*float(g==axis)+float(s._hex_has_road(target))-0.45*distance)
		if value==-INF:
			continue
		for anchor in group:
			var base: String = s.unit_state[anchor].hex
			if not s.has_zoc(anchor) or not s._nb_list[base].any(func(n):return n!=target and enemy.has(n) and Screen._projects(s,anchor,base,n)):
				continue
			if Supply.judged(s,side) and not Supply.supplied(s,side,anchor):
				continue
			rows.append({"target":target,"group":group,"anchor":anchor,"base":base,"before":before,"value":value})
			break
	var other_axis: bool = ai.staff_mission!=null and ai.staff_mission.has("breakthrough")
	if other_axis:
		rows = rows.filter(func(row):return not ai.staff_mission.near(row.target))
	rows.sort_custom(func(a,b):return a.value>b.value)
	var bids := []
	for row in rows.slice(0,5):
		for u in free:
			var start: String = s.unit_state[u].hex
			if u in row.group or HexGrid.distance(start,row.target)>5:
				continue
			var reach := _reach(u,walk)
			for h in s._nb_list[row.target]:
				if not reach.has(h) or not _can_post(s,side,h) or h not in s._nb_list[row.base]:
					continue
				if not Screen._projects(s,row.anchor,row.base,h) or s._nb_list[h].any(func(n):return n!=row.target and enemy.has(n)):
					continue
				var bid := _rank(s,side,row,u,h,reach[h])
				if not bid.is_empty():
					if other_axis and s.is_armor(u):
						bid.rank += 4.0
					bids.append(bid)
	bids.sort_custom(func(a,b):return a.rank>b.rank)
	for bid in bids.slice(0,3):
		if Supply.judged(s,side) and not Supply.preserves(s,Supply.preview(s,bid.uid,bid.hex),side,bid.uid):
			continue
		attack=bid
		ai.field_front.guards[bid.anchor]=bid.base
		return


func ready(s: GameState, side: String, job: Dictionary) -> bool:
	return s.is_on_map(job.anchor) and s.unit_state[job.anchor].hex==job.base and not s.is_dg(job.anchor) \
			and Screen._projects(s,job.anchor,job.base,job.hex) and _can_post(s,side,job.hex)


func supported(s: GameState, side: String) -> bool:
	if attack.is_empty() or not s.is_on_map(attack.uid) or s.unit_state[attack.uid].hex!=attack.hex \
			or not s.is_on_map(attack.anchor) or s.unit_state[attack.anchor].hex!=attack.base:
		return false
	var ids := s.attackers_for(attack.target,side)
	return attack.uid in ids and attack.anchor in ids and not s.enemy_units_at(attack.target,side).is_empty()


## 突破后只看原交战格两格内的可见敌军。逐个比较新封住的撤路和新增的断补。
func _effect(s: GameState, side: String, job: Dictionary) -> Dictionary:
	var enemy := s.other_side(side)
	var view := Supply.preview(s,job.uid,job.hex)
	if not Supply.preserves(s,view,side,job.uid):
		return {}
	var cuts := []
	var blocked := {}
	var zoc := s.zoc_hexes(side)
	var after := view.zoc_hexes(side)
	for u in s.observed_enemies(side):
		var h: String = s.unit_state[u].hex
		if HexGrid.distance(fought,h)>2 or HexGrid.distance(h,job.hex)>2:
			continue
		if Supply.judged(s,enemy) and not (s.profile.has_method("unit_supply_exempt") and s.profile.unit_supply_exempt(s,u)) \
				and Supply.supplied(s,enemy,u) and not Supply.supplied(view,enemy,u):
			cuts.append(h)
		for n in s.retreat_next_hexes(u,h):
			if not zoc.has(n) and (n==job.hex or after.has(n)):
				blocked[n]=true
	if cuts.is_empty() and blocked.is_empty():
		return {}
	return {"cuts":cuts,"blocked":blocked.keys()}


func _envelop(s: GameState, side: String, ai, free: Array, held: Array, walk: Callable) -> void:
	if fought=="" or not s.enemy_units_at(fought,side).is_empty():
		return
	var enemy := s.enemy_hex_set(side)
	var remnant := enemy.keys().filter(func(h):return HexGrid.distance(h,fought)<=2)
	if remnant.is_empty():
		return
	var bids := []
	for u in free:
		var start: String = s.unit_state[u].hex
		if not Screen._mobile(s,u) or HexGrid.distance(start,fought)>5 or start==fought:
			continue
		var reach := _reach(u,walk)
		for h in reach:
			if HexGrid.distance(h,fought)>2 or h==fought or not _can_post(s,side,h):
				continue
			if s._nb_list[h].filter(func(n):return enemy.has(n)).size()>1:
				continue
			var lanes := {}
			for k in remnant:
				for n in s._nb_list[k]:
					if n==h or (n in s._nb_list[h] and Screen._projects(s,u,h,n) and not s.zoc_hexes(side).has(n)):
						lanes[n]=true
			if lanes.is_empty():
				continue
			for base in s._nb_list[h]:
				if base!=fought and base not in s._nb_list[fought]:
					continue
				var anchors := s.hex_units_side(base,side).filter(func(v):return v!=u and v not in held and not ai.field_front.exempt.has(v) \
						and not s.is_dg(v) and not s.is_oos(v) and Screen._projects(s,v,base,h))
				if not anchors.is_empty():
					bids.append({"uid":u,"hex":h,"anchor":anchors[0],"base":base,"rank":lanes.size()-float(reach[h])*0.15})
					break
	bids.sort_custom(func(a,b):return a.rank>b.rank)
	var best := -INF
	for bid in bids.slice(0,3):
		var effect := _effect(s,side,bid)
		if effect.is_empty():
			continue
		var score: float = effect.cuts.size()*10.0+effect.blocked.size()+0.1*bid.rank
		if score>best:
			best=score
			sweep=bid
			sweep.merge(effect)
	if not sweep.is_empty():
		ai.field_front.guards[sweep.anchor]=sweep.base


func plan(s: GameState, side: String, ai, queue: Array, held: Array, walk: Callable) -> void:
	_fields.clear()
	if not ai.field_front.active or ai.staff_campaign!=null or not ai.unit_scope.is_empty() or ai.planner.corridor.active:
		return
	if s.phase==GameState.Phase.MOVEMENT:
		reset()
		if ai.objective_attack.focus!="":
			return
		_concentrate(s,side,ai,_pool(s,side,ai,queue,held),held,walk)
	elif s.phase==GameState.Phase.EXPLOITATION and fought!="":
		sweep.clear()
		_envelop(s,side,ai,_pool(s,side,ai,queue,held),held,walk)
	_fields.clear()


func validate(s: GameState, side: String, job: Dictionary) -> bool:
	if not ready(s,side,job) or s.unit_phase_done(job.uid) or s.is_dg(job.uid) or s.is_oos(job.uid):
		return false
	if s.phase==GameState.Phase.EXPLOITATION:
		if not s.enemy_units_at(fought,side).is_empty():
			return false
		var effect := _effect(s,side,job)
		if effect.is_empty():
			return false
		job.merge(effect,true)
		return true
	var group := s.attackers_for(job.target,side).filter(func(u):return u in job.group)
	if job.anchor not in group or s.enemy_units_at(job.target,side).is_empty() or _column(s,side,job.target,group)>=5:
		return false
	var view := Supply.preview(s,job.uid,job.hex)
	return view.can_attack_from(job.uid,job.target) and _column(view,side,job.target,group+[job.uid])>=4 \
			and Supply.preserves(s,view,side,job.uid)
