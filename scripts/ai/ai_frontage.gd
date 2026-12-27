extends RefCounted

## AFB、ROS、FJ 的局部正面。判断友军密度和侧翼时只用敌军所在格，不读堆内单位。
static func enabled(s: GameState) -> bool:
	return s.profile!=null and s.profile.work_id in ["autumn-for-barbarossa","rostov-41","fallschirmjaeger"]


var occupied := {}
var enemies := {}
var hostile := {}
var density := {}
var narrow := {}
var side := ""

func setup(s: GameState, team: String, counts: Dictionary) -> void:
	density.clear()
	narrow.clear()
	side = team
	occupied = counts
	if s.profile.has_method("counts_for_stacking"):
		occupied = {}
		for u in s.unit_state:
			if s.is_on_map(u) and s.unit_side(u)==team and s.profile.counts_for_stacking(s.unit_def(u)):
				var pos: String = s.unit_state[u].hex
				occupied[pos] = int(occupied.get(pos,0))+1
	enemies = s.enemy_hex_set(side)
	hostile = s.zoc_hexes(s.other_side(side))
	var retreaters := {}
	for u in s.unit_state:
		if s.is_on_map(u) and s.unit_side(u)==team and s.regular_combat_unit(u):
			var h: String = s.unit_state[u].hex
			if hostile.has(h) and not retreaters.has(h):
				retreaters[h] = u
	for h in occupied:
		for n in s._nb_list.get(h,[]):
			density[n] = int(density.get(n,0))+int(occupied[h])
		if not retreaters.has(h):
			continue
		# 不抢占前线友军仅有的安全后撤空间。此处按地形估算，实退再按 9.1 校验。
		var exits := []
		for n in s._nb_list.get(h,[]):
			if s.hexes.has(n) and not hostile.has(n) and not enemies.has(n) and not s.is_exit_hex(n) \
					and not s.is_enclosed_hex(n) and s.can_enter_for_zoc(retreaters[h],h,n):
				exits.append(n)
		if exits.size()<=2:
			for n in exits:
				narrow[n] = int(narrow.get(n,0))+int(occupied[h])


## 先扣除正在考虑的算子。满堆不等于有纵深，留出可接收撤退部队的空位。
func pressure(s: GameState, uid: String, start: String, h: String) -> float:
	if s.is_exit_hex(h):
		return 0.0
	var neighbors: Array = s._nb_list.get(h,[])
	var others := maxi(0,int(occupied.get(h,0))-int(start==h))
	var nearby := int(density.get(h,0))-int(start in neighbors)
	var crowded := maxi(0,nearby+others-5)
	var cost := minf(12.0,crowded*1.6)+maxi(0,others-1)*3.5
	if narrow.has(h) and others>0 and s.stack_room_at(h,side,[uid])<=narrow[h]:
		cost += 10.0
	if not hostile.has(h) and not neighbors.any(func(n):return enemies.has(n)):
		return cost
	var ways := 0
	var contact := 0
	for n in neighbors:
		if enemies.has(n):
			contact += 1
			continue
		if hostile.has(n) or s.is_exit_hex(n):
			continue
		if occupied.has(n) and s.stack_room_at(n,side,[uid])<=0:
			continue
		if s.can_enter_for_zoc(uid,h,n) and not s.is_enclosed_hex(n):
			ways += 1
	if ways==0:
		cost += 19.0
	elif ways==1:
		cost += 7.0
	if contact>=2:
		cost += (contact-1)*3.0
	if others>0 and s.stack_room_at(h,side,[uid])<=1:
		cost += 4.0
	return cost


## 逐步搜索规则层给出的合法撤退方向。在同等安全的完整路线中预留友军落脚位。
static func retreat_paths(s: GameState, ids: Array, steps: int) -> Dictionary:
	var paths := {}
	var booked := {}
	var crossings := {}
	var units := s.combat_retreat_units(ids).filter(func(u):return s.is_on_map(u))
	if units.is_empty() or steps<=0:
		return paths
	var team := s.unit_side(units[0])
	var first := {}
	for u in units:
		first[u] = s.retreat_next_hexes(u,s.unit_state[u].hex)
	units.sort_custom(func(a,b):return first[a].size()<first[b].size())
	for u in units:
		var origin: String = s.unit_state[u].hex
		var layer := {origin:{"path":[],"risk":0}}
		for i in steps:
			var next := {}
			for at in layer:
				var choices: Array = first[u] if i==0 else s.retreat_next_hexes(u,origin,at)
				for h in choices:
					var edge := [i,at,h]
					var risk := int(layer[at].risk)
					if s.is_enemy_zoc(h,team) and not crossings.has(edge):
						risk += 1
					if not next.has(h) or risk<next[h].risk:
						next[h] = {"path":layer[at].path+[h],"risk":risk}
			if next.is_empty():
				break
			layer = next
		var best := INF
		var dest := origin
		for h in layer:
			var load_count := int(booked.get(h,0))
			var room := s.stack_room_at(h,team,units)-load_count
			var cost := float(layer[h].risk)*1000.0 + (100.0 if room<=0 else 0.0) + load_count + s.stack_count(h,team)
			if cost<best:
				best = cost
				dest = h
		var path: Array = layer[dest].path
		paths[u] = path
		if not s.profile.has_method("counts_for_stacking") or s.profile.counts_for_stacking(s.unit_def(u)):
			booked[dest] = int(booked.get(dest,0))+1
		var prev := origin
		for i in path.size():
			crossings[[i,prev,path[i]]] = true
			prev = path[i]
	return paths


## 先由规则层扣除战损，再为幸存部队拟路。玩家选择和联机裁判不走该入口。
static func resolve_side(s: GameState, d: Dictionary, prefix: String, plan: Dictionary) -> void:
	var steps := int(d.get(prefix+"_retreat",0))
	if steps>0 and not d.has(prefix+"_steps_used") and s._retreat_resolution.is_empty():
		s.apply_combat_losses(d,prefix,plan)
		var ids: Array = d.get("defender_ids" if prefix=="def" else "attacker_ids",[])
		plan[prefix+"_paths"] = retreat_paths(s,ids,steps)
	s.apply_combat_side(d,prefix,plan)
