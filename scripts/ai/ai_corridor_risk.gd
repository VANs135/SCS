extends RefCounted

## 只读预警。炮火、抢占空地和正面攻击分开，零攻击力不代表不能抢占。
## 向目标逐格接近，按现有道路、桥梁、敌占格和控制区估价。
## 只找直接威胁，不推演绕行、战斗开路或敌军未来的补给变化。
static func _approach(s: GameState, uid: String, start: String, target: String,
		blocked: Dictionary, budget: float) -> float:
	var pos := start
	var cost := 0.0
	var d := HexGrid.distance(pos, target)
	while d > 0:
		var next := ""
		var best := GameState.INF
		for nb in s._nb_list.get(pos, []):
			if nb == "" or (blocked.has(nb) and nb != target) or s.is_exit_hex(nb) or HexGrid.distance(nb, target) >= d:
				continue
			if not s.profile.move_step_allowed(s, uid, pos, nb) or s._is_ferry_crossing(pos, nb):
				continue
			var step := s.step_cost(uid, pos, nb)
			if step < best:
				best = step
				next = nb
		if next == "" or cost + best > budget:
			return INF
		cost += best
		pos = next
		d = HexGrid.distance(pos, target)
	return cost


static func assess(s: GameState, side: String, open_hexes: Array, watched: Array) -> Dictionary:
	var grabs := {}
	var fire := {}
	var blocked := {}
	var enemies := s.observed_enemies(side).keys()
	for uid in s.unit_state:
		if not s.is_on_map(uid):
			continue
		if s.unit_side(uid) == side and s.unit_blocks_movement(uid):
			blocked[s.unit_state[uid].hex] = true
	for uid in enemies:
		var pos := str(s.unit_state[uid].hex)
		var power := s.effective_barrage(uid)
		if power > 0:
			for u in watched:
				if not s.is_on_map(u):
					continue
				var hx := str(s.unit_state[u].hex)
				if HexGrid.distance(pos, hx) <= s.printed_range(uid) and power > int(fire.get(hx, {}).get("power", 0)):
					fire[hx] = {"uid": uid, "power": power}
		var ma := s.effective_ma(uid)
		if ma <= 0:
			continue
		var can_exploit := bool(s.unit_def(uid).get("exploit", false)) and not s.cannot_exploit(uid) \
			and s.profile.exploitation_allowed(s.weather)
		var budget := ma * (2 if can_exploit else 1)
		for h in open_hexes:
			var dist := HexGrid.distance(pos, h)
			if dist == 0 or dist > 2 * budget or dist >= int(grabs.get(h, {}).get("distance", 9999)):
				continue
			var cost := _approach(s, uid, pos, h, blocked, budget)
			if cost != INF:
				grabs[h] = {"uid": uid, "distance": dist, "cost": cost, "exploit": can_exploit}
	return {"grabs": grabs, "fire": fire}
