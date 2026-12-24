extends RefCounted

## 火力计划只保留当前局面能组织的地面进攻。每次重新判读压制结果。
## 不假定邻接部队必定参战，同一支部队只作为一路的主攻候选。
static func prepare(s: GameState, side: String, intent: Dictionary = {}, reserved: Array = [],
		scope: Dictionary = {}) -> Dictionary:
	var contacts := s.enemy_hex_set(side)
	var fronts := {}
	var shared := []
	for u in s.unit_state:
		if not s.is_on_map(u) or s.unit_side(u) != side or u in reserved or s.effective_attack(u) <= 0:
			continue
		if not scope.is_empty() and not scope.has(u):
			continue
		var options := []
		for h in HexGrid.neighbors(s.unit_state[u].hex):
			if not contacts.has(h) or not s.can_attack_from(u,h):
				continue
			options.append(h)
		if options.size()==1:
			fronts.get_or_add(options[0],[]).append(u)
		elif not options.is_empty():
			shared.append({"uid":u,"options":options})
	# 独立方向先落位，共用兵力优先补足修正后尚不到 4:1 的攻点。
	for row in shared:
		var best := -INF
		var pick := ""
		for h in row.options:
			var group: Array = fronts.get(h,[])
			var value := float(intent.get(h,0.0)) + s.attack_strength(row.uid,h) + s.defender_shift(h)
			if not group.is_empty():
				var before := s.forecast_combat(h,group)
				if not before.is_empty() and before.column+before.shift>=5:
					value -= 8.0
			if value>best:
				best = value
				pick = h
		fronts.get_or_add(pick,[]).append(row.uid)
	var plan := {}
	for h in contacts:
		var priority := float(intent.get(h,0.0))
		var group: Array = fronts.get(h,[])
		if priority <= 0 and group.is_empty():
			continue
		var top := s.stack_top(s.enemy_units_at(h,side))
		var forecast := s.forecast_combat(h,group)
		var bonus := priority + (0.0 if forecast.is_empty() else 8.0)
		if not forecast.is_empty() and forecast.column + forecast.shift < 5:
			bonus += 3.0
		if s.is_dg(top):
			bonus *= 0.2
		plan[h] = {"support":bonus,"attackers":group}
	return plan


static func bonus(plan: Dictionary, h: String) -> float:
	return float(plan.get(h,{}).get("support",0.0))
