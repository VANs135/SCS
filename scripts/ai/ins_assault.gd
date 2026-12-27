extends RefCounted

## 第 30 军。以纵队中部确定接敌范围，将当面敌军记在命令中。
## 侦察车越过防线不会使目标消失。守军退出阵地两格后不再追往侧翼。
static func contact(s: GameState, ids: Array, job: Dictionary, advancing: bool, local_front := false) -> Array:
	var line := []
	if ids.is_empty():
		return line
	var marked: Dictionary = job.get("marked",{})
	# 堆顶阵亡或被掩盖后只跟踪仍在原阵地上公开可见的守军。
	var known := s.observed_enemies("allied")
	for u in marked.keys():
		if known.has(u):
			var h: String = s.unit_state[u].hex
			if (local_front or s.profile.xxx_corps_hex_allowed(s,h)) and s.profile.in_play_area(h) \
					and (job.get("destroy",false) or HexGrid.distance(h,marked[u]) <= 1):
				if h not in line:
					line.append(h)
				continue
		var old: String = marked[u]
		marked.erase(u)
		for replacement in s.visible_defenders(old,"allied"):
			marked[replacement] = old
			if old not in line:
				line.append(old)
	if not line.is_empty() or (not advancing and job.has("marked")):
		return line
	# 先解决已交战的梯队。下一次向前搜索留到下一行动阶段。
	var stamp := [s.turn,s.phase]
	if job.get("search",[]) == stamp:
		return line
	job.search = stamp
	var column := ids.map(func(u):return s.unit_state[u].hex)
	column.sort_custom(func(a,b):return s.hexes[a].cx < s.hexes[b].cx)
	var center: String = column[column.size() >> 1]
	var near := {}
	var closest := 99
	for h in s.enemy_hex_set("allied"):
		if not s.profile.in_play_area(h):
			continue
		if local_front:
			if column.any(func(pos):return HexGrid.distance(pos,h)<=2) and not s.visible_defenders(h,"allied").is_empty():
				near[h] = 0
			continue
		if not s.profile.xxx_corps_hex_allowed(s,h):
			continue
		var d := HexGrid.distance(center,h)
		if d > 8 or (d > 1 and s.hexes[h].cx < s.hexes[center].cx):
			continue
		near[h] = d
		closest = mini(closest,d)
	for h in near:
		if near[h] > closest + 2:
			continue
		for u in s.visible_defenders(h,"allied"):
			marked[u] = h
		line.append(h)
	if not marked.is_empty():
		job.marked = marked
	return line


## 只按公开接敌信息估算突破口。实际移动、突袭和战斗仍分别由规则层核验。
static func choose_breach(s: GameState, ids: Array, contacts: Array) -> String:
	var best := ""
	var score := -INF
	var fields := {}
	for h in contacts:
		var power := 0.0
		var distance := 99
		var slots := {}
		var candidates := []
		for u in ids:
			if not s.regular_combat_unit(u) or s.effective_attack(u)<=0 or not s.profile.unit_may_attack(s,u):
				continue
			var start: String = s.unit_state[u].hex
			var d := HexGrid.distance(start,h)
			if d==1 and s.can_attack_from(u,h):
				power += s.attack_strength(u,h)
				distance = 1
				continue
			if s.phase==GameState.Phase.COMBAT or d>int(s.effective_ma(u))*3+1:
				continue
			var approaches := []
			if s.phase==GameState.Phase.MOVEMENT and not fields.has(u):
				fields[u] = s.reachable(u)
			for n in HexGrid.neighbors(h):
				if not s.hexes.has(n) or not s.profile.in_play_area(n) or s.is_exit_hex(n) or not s.enemy_units_at(n,"allied").is_empty():
					continue
				if not s.profile.attack_entry_allowed(s,u,n,h) or not s.profile.can_attack_across_edge(s.edge_kind(n,h),s.weather):
					continue
				if fields.has(u) and not fields[u].has(n):
					continue
				if not fields.has(u) and HexGrid.distance(start,n)>s.effective_ma(u):
					continue
				if not slots.has(n):
					slots[n] = s.stack_room_at(n,"allied")
				if slots[n]>0:
					approaches.append(n)
			if not approaches.is_empty():
				candidates.append({"power":s.effective_attack(u),"d":d,"slots":approaches})
		candidates.sort_custom(func(a,b):return a.power>b.power)
		for row in candidates:
			for n in row.slots:
				if slots[n]>0:
					slots[n] -= 1
					power += row.power * s.profile.attack_across_edge_multiplier(s.edge_kind(n,h),s.weather)
					distance = mini(distance,row.d)
					break
		if power<=0:
			continue
		var col := int(s.attack_column(power,s.estimated_defense(h)).index)+s.defender_shift(h)
		var value := 4.0*col - 0.5*distance + (2.0 if not s.hexes[h].get("road_nb",[]).is_empty() else 0.0)
		if value>score:
			score = value
			best = h
	return best


## 一线火力已经足够时，把能打第二个目标的单位留给下一战。
static func reserve_shared(s: GameState, target: String, ids: Array, before: Dictionary) -> Array:
	var use := ids.duplicate()
	for uid in ids:
		if use.size() <= 1 or s.combat_targets_for(uid).size() < 2:
			continue
		var rest := use.duplicate()
		rest.erase(uid)
		var p := s.forecast_combat(target,rest)
		if not p.is_empty() and not p.auto and p.column + p.shift >= before.column + before.shift \
				and p.roll_modifier >= before.roll_modifier:
			use = rest
	return use


## 战斗之后，留下邻接部队监视残敌。能进击的主力向下一处道路缺口展开，
## 先头部队不因侧后还有散兵而整队掉头。
static func exploit_goal(s: GameState, uid: String, info: Dictionary, cuts: Dictionary, occupied: Dictionary) -> String:
	var start: String = s.unit_state[uid].hex
	if cuts.get(start) == "cover" and occupied.get(start,0) <= 1:
		return start
	for h in info.line:
		if HexGrid.distance(start,h)!=1 or s.enemy_units_at(h,"allied").is_empty():
			continue
		# 已参战也能监视。优先留不能进击的部队，再留攻击力较低者。
		var screen := ""
		var cost := INF
		for nb in HexGrid.neighbors(h):
			for u in s.hex_units_side(nb,"allied"):
				if not s.is_on_map(u) or not s.regular_combat_unit(u) or s.is_dg(u) or s.is_bridging_unit(u):
					continue
				var value := s.effective_attack(u)
				if s.unit_def(u).get("exploit",false) and not s.cannot_exploit(u):
					value += 100.0
				if value<cost or (value==cost and str(u)<screen):
					cost = value
					screen = u
		if screen=="" or screen==uid:
			return start
	var next := ""
	var distance := 9999
	for h in cuts:
		if cuts[h] == "cover" or s.hexes[h].cx < s.hexes[start].cx or not s.profile.xxx_corps_hex_allowed(s,h):
			continue
		var d := HexGrid.distance(start,h)
		if d < distance:
			distance = d
			next = h
	if next != "":
		return next
	var goals: Array = info.targets.filter(func(t):return t not in info.line)
	for h in goals:
		var d := HexGrid.distance(start,h)
		if d < distance:
			distance = d
			next = h
	return next


## 路上仍有敌军就先消灭。只剩控制区时，沿路留兵监视并给其他部队开通补给。
static func cover(s: GameState, uid: String, reach: Dictionary, line: Array, cuts: Dictionary) -> Dictionary:
	if s.effective_attack(uid) <= 0.0 or not s.profile.unit_may_attack(s,uid):
		return {}
	var start: String = s.unit_state[uid].hex
	var best := {}
	var cost := INF
	for h in cuts:
		if cuts[h] != "screen" or not reach.has(h) or reach[h] >= cost or s.stack_room_at(h,"allied") <= 0:
			continue
		for target in line:
			if HexGrid.distance(h,target) == 1 and s.profile.attack_entry_allowed(s,uid,h,target) \
					and s.profile.can_attack_across_edge(s.edge_kind(h,target),s.weather) \
					and s.profile.attack_block_reason(s,uid,target) == "" and s.hexes[h].cx >= s.hexes[start].cx:
				cost = reach[h]
				best = {"hex":h,"target":target}
				break
	return best


## 在已接通的道路末端派装甲车成对攻击薄弱火力点。其余部队仍有各自的正面任务。
static func spearhead(s: GameState, uid: String, reach: Dictionary, line: Array,
		committed: Dictionary, occupied: Dictionary) -> Dictionary:
	if s.effective_ma(uid) < 14 or s.effective_attack(uid) < 3 or s.effective_attack(uid) > 4:
		return {}
	var slots := 0
	for h in committed.values():
		if h not in line and not s.enemy_units_at(h,"allied").is_empty():
			slots += 1
	if slots >= 4:
		return {}
	var road: Dictionary = s.profile._xxx_road_map(s)
	var start: String = s.unit_state[uid].hex
	var best := {}
	var value := -INF
	for target in s.enemy_hex_set("allied"):
		if target in line or s.hexes[target].cx <= s.hexes[start].cx or s.estimated_defense(target)>1.5 \
				or not s.visible_defenders(target,"allied").all(func(u):return s.effective_attack(u)<=0):
			continue
		var n := committed.values().count(target)
		if n >= 2:
			continue
		var options := {}
		for h in HexGrid.neighbors(target):
			if not reach.has(h):
				continue
			if road.has(h) or Array(HexGrid.neighbors(h)).any(func(nb):return road.has(nb)):
				options[h] = reach[h]
		if options.is_empty():
			continue
		var p := approach(s,uid,[target],options,committed,occupied)
		if p.is_empty() or p.hex==start:
			continue
		var score := 40.0*n + HexGrid.distance(start,target)
		if score > value:
			best = p
			value = score
	return best


## 估计攻击出发格，真正发起时仍使用 overrun_targets_for 和基于可见情报的预估。
## 高攻装甲优先争取最高战斗列。对不可突袭的目标分配独立攻击兵力。
static func approach(s: GameState, uid: String, line: Array, reach: Dictionary,
		committed: Dictionary, occupied: Dictionary) -> Dictionary:
	var best := {}
	var score := -INF
	var start: String = s.unit_state[uid].hex
	var power := s.effective_attack(uid)
	if power <= 0 or not s.regular_combat_unit(uid) or not s.profile.unit_may_attack(s,uid):
		return best
	var left := s.effective_ma(uid) - float(s.unit_state[uid].mp_spent)
	var mobile: bool = bool(s.unit_def(uid).get("exploit",false)) and not s.cannot_exploit(uid) \
			and not s.unit_state[uid].get("start_in_ezoc",false) and s.profile.overrun_allowed_in_weather(s.weather)
	for target in line:
		if s.profile.attack_block_reason(s,uid,target) != "" or s.enemy_units_at(target,"allied").is_empty():
			continue
		var def := maxf(0.5,s.estimated_defense(target))
		var assigned := 0.0
		for u in committed:
			if committed[u] == target and s.is_on_map(u) and s.can_attack_from(u,target):
				assigned += s.attack_strength(u,target)
		var can_rush: bool = mobile and s.overrun_allowed_hx(target) and not s.overrun_targets.has(target)
		var stack := s.enemy_units_at(target,"allied").size() > 1
		var mult: float = s.profile.overrun_attack_multiplier(s.terrain_names(target),s.tec)
		var threshold := 4 if s.visible_defenders(target,"allied").any(func(u):return s.is_dg(u)) else 6
		var road: bool = not s.hexes[target].get("road_nb",[]).is_empty()
		for h in HexGrid.neighbors(target):
			if h != start and (not reach.has(h) or s.stack_room_at(h,"allied") <= 0 or s.is_exit_hex(h)):
				continue
			if not s.profile.attack_entry_allowed(s,uid,h,target) \
					or not s.profile.can_attack_across_edge(s.edge_kind(h,target),s.weather):
				continue
			var cost := 0.0 if h == start else float(reach[h])
			var rush: bool = can_rush and left - cost >= s.overrun_total_cost(uid,target) \
					and s.profile.overrun_approach_allowed(s,h,target)
			var strength := power
			if rush and stack:
				for u in s.hex_units_side(h,"allied"):
					if u != uid and committed.get(u,"")==target and s.overrun_targets_for(u).has(target):
						strength += s.attack_strength(u,target,true)
			rush = rush and s.attack_column(strength*mult,def).index + s.defender_shift(target) >= threshold
			# 各目标凑够高比值就留给下一路。优先抢通道路并从空侧翼压缩退路。
			var value := (120.0 if rush else 0.0) + (18.0 if road else 0.0)
			value -= 7.0 * assigned / def + 1.8 * int(occupied.get(h,0)) + cost * 0.3
			if assigned >= def * 4.5:
				value -= 50.0
			if not s.hex_units_side(h,"allied").is_empty() and h != start:
				value -= 2.0
			if h == start:
				value += 3.0
			if value > score:
				best = {"hex":h,"target":target,"rush":rush}
				score = value
	return best
