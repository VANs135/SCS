extends RefCounted

## 四作共用的战役方向与分工。只读各作已评估过的目标，不替代具体行动的规则校验。
## 对比当前与下一次机动可集中的兵力，按直线距离近似，绝不把估计当成可达格。
const LIMIT := 8
const HISTORY_LIMIT := 32
var focus := ""
var tasks := {}
var alternatives := []
var history := []
var _facts := {}
var _plan := ""
var holding := false
var _serial := 0
var _events := []


func snapshot() -> Dictionary:
	return {"revision": _serial, "plan": _plan, "focus": focus, "holding": holding,
		"events": _events.duplicate(), "tasks": tasks.duplicate(true),
		"alternatives": alternatives.duplicate(true), "history": history.duplicate(true)}


## 方向是偏好。出口资格、接防、守备、超堆疏散和真实可达性仍优先。
func preference(uid: String, h: String) -> float:
	var task: Dictionary = tasks.get(uid, {})
	if task.get("target", "") != h or h == "":
		return 1.0
	match task.role:
		"main": return 1.40
		"support": return 1.20
		"reinforce": return 1.35
		"relief": return 1.8
	return 1.0


func relief_target(uid: String) -> String:
	var task: Dictionary = tasks.get(uid, {})
	return str(task.target) if task.get("role") == "relief" else ""


func _changes(now: Dictionary) -> Array:
	if _facts.is_empty():
		return ["initial"]
	var events := []
	for k in now:
		if now[k] != _facts[k]:
			events.append(k)
	return events


func update(s: GameState, side: String, plan: Dictionary, paths: Dictionary,
		goals: Dictionary, hold: Dictionary, guards: Dictionary, corridor, emergency: Array) -> void:
	var options := {}
	for h in goals:
		if not s.is_exit_hex(h):
			options[h] = float(goals[h])
	holding = options.is_empty()
	if holding:
		for h in hold:
			if not s.is_exit_hex(h):
				options[h] = float(hold[h])
	var objectives := {}
	var important := {}
	for pid in plan.get("requires", []):
		for h in paths.get(pid, {}).get("hexes", []):
			important[h] = true
	for h in options:
		objectives[h] = s.control_of(h)
	for h in hold:
		objectives[h] = s.control_of(h)
	var friendly := []
	var enemy := s.observed_enemies(side)
	var oos := []
	var damaged := []
	var contacts := {}
	var defense := {}
	for uid in s.unit_state:
		if not s.is_on_map(uid):
			continue
		if s.unit_side(uid) != side:
			if not enemy.has(uid):
				continue
			var pos := str(s.unit_state[uid].hex)
			for h in s._nb_list.get(pos, []):
				if objectives.has(h):
					# 无攻击力的活动分队仍可能进入空地。
					contacts[h] = float(contacts.get(h, 0.0)) + maxf(1.0, s.effective_attack(uid))
			continue
		friendly.append(uid)
		var at := str(s.unit_state[uid].hex)
		if hold.has(at):
			defense[at] = float(defense.get(at, 0.0)) + s.effective_defense(uid)
		if s.is_oos(uid):
			oos.append(uid)
		if s.is_step_lost(uid):
			damaged.append(uid)
	var bridge_status := []
	for b in s.bridges:
		bridge_status.append([b.get("id", ""), b.get("status", "")])
	var facts := {"plan_changed": [plan.get("id", ""), plan.get("feasible", true), plan.get("met", false)],
		"objectives_changed": [objectives, holding, options.keys()], "bridge_changed": [bridge_status, hash(s.engineer_works)],
		"enemy_contact": contacts, "defense": defense,
		"supply_changed": [oos, corridor.cuts.duplicate()], "losses": [s.eliminated.size(), damaged],
		"formation_changed": friendly, "emergency": emergency.duplicate(), "weather": s.weather,
		"assignments": [hash(guards), hash(corridor.orders)],
		"turn": s.turn, "phase": s.phase}
	var events := _changes(facts)
	if events.is_empty():
		return
	_facts = facts
	var previous := focus
	var retain := not events.has("plan_changed") and not events.has("emergency") \
		and not events.has("supply_changed") and not events.has("bridge_changed") and not events.has("losses") \
		and not events.has("enemy_contact")
	_plan = str(plan.get("id", ""))
	var old := tasks
	tasks = {}
	var free := []
	for u in friendly:
		if guards.has(u):
			tasks[u] = {"role": "hold", "target": guards[u].hex}
		elif corridor.has_task(u):
			tasks[u] = corridor.orders[u].duplicate()
		elif s.regular_combat_unit(u) and s.effective_ma(u) > 0:
			free.append(u)
	# 专用走廊计划已有接防分配，不能重复派兵。
	if not corridor.active and not holding and not contacts.is_empty():
		_relief(s, side, hold, contacts, defense, free)
	var pool := options.keys()
	pool.sort_custom(func(a,b):
		if (a in emergency) != (b in emergency):
			return a in emergency
		if important.has(a) != important.has(b):
			return important.has(a)
		if options[a] != options[b]:
			return options[a] > options[b]
		return a < b)
	var shortlist := pool.slice(0, LIMIT)
	if not holding:
		_add_flanks(s,side,paths,options,shortlist,free)
	if previous != "" and options.has(previous) and previous not in shortlist:
		shortlist.append(previous)
	alternatives = []
	for h in shortlist:
		var weight := float(options[h]) * (1.5 if important.has(h) else 1.0)
		if h in emergency:
			weight *= 2.0
		alternatives.append(_estimate(s, h, weight, free, enemy))
	alternatives.sort_custom(func(a,b):
		return a.score > b.score if not is_equal_approx(a.score, b.score) else a.target < b.target)
	focus = "" if alternatives.is_empty() else str(alternatives[0].target)
	# 普通阶段切换不应让两支实力接近的纵队来回换方向。
	if retain and previous != "" and previous != focus:
		for row in alternatives:
			if row.target == previous and row.score >= float(alternatives[0].score) * 0.85:
				focus = previous
				break
	_assign(s, free, old if retain else {})
	if previous != focus or not retain or events.has("initial") or events.has("objectives_changed") \
			or events.has("turn") or events.has("weather") or events.has("formation_changed"):
		_serial += 1
		_events = events
		history.append({"revision": _serial, "turn": s.turn, "phase": s.phase, "plan": _plan,
			"from": previous, "to": focus, "events": events.duplicate()})
		if history.size() > HISTORY_LIMIT:
			history.pop_front()


## 主力仍在前进时，优先从附近分出一支机动部队接防最危险的已占目标。
## 不为保持预备队而强迫单位原地等候。目标脱险或已有守备时自动解除调动。
func _relief(s: GameState, side: String, hold: Dictionary, contacts: Dictionary,
		defense: Dictionary, free: Array) -> void:
	var target := ""
	var pick := ""
	var best := 0.0
	for h in contacts:
		if not hold.has(h) or s.control_of(h) != side or s.stack_room_at(h, side) <= 0:
			continue
		var gap := float(contacts[h]) - float(defense.get(h, 0.0)) * 2.0
		if gap <= 0:
			continue
		for u in free:
			if s.is_dg(u) or s.is_oos(u) or s.is_artillery(u) or s.effective_defense(u) <= 0:
				continue
			var pos := str(s.unit_state[u].hex)
			var d := HexGrid.distance(pos, h)
			if hold.has(pos) or d > s.effective_ma(u) or d <= 0:
				continue
			var rating := gap * float(hold[h]) * minf(gap, s.effective_defense(u)) / (1.0 + d)
			if rating > best:
				best = rating
				target = h
				pick = u
	if pick != "":
		tasks[pick] = {"role": "relief", "target": target}
		free.erase(pick)


## 高分城市的数个格会占满候选表。ROS、AFB 另保留最多四个独立地点，
## 包括暂时够不到或仍有守军、值得下一阶段组织进攻的方向。
func _add_flanks(s: GameState, side: String, paths: Dictionary, options: Dictionary, shortlist: Array, free: Array) -> void:
	var extra := []
	for p in paths.values():
		if p.get("kind") not in ["vp","location"] or p.get("met",false) or p.get("side")!=side:
			continue
		if p.hexes.any(func(h):return h in shortlist and s.control_of(h)!=side):
			continue
		var best := ""
		var nearest := 9999
		for h in p.hexes:
			if not options.has(h) or s.control_of(h)==side:
				continue
			for u in free:
				if s.is_artillery(u) or s.is_oos(u):
					continue
				var d := HexGrid.distance(s.unit_state[u].hex,h)
				if d<nearest:
					best=h
					nearest=d
		if best!="" and nearest<9000:
			extra.append({"h":best,"rank":float(p.get("swing",p.get("vp",0)))/(1.0+nearest)})
	extra.sort_custom(func(a,b):return a.rank>b.rank)
	for row in extra.slice(0,4):
		shortlist.append(row.h)


func _estimate(s: GameState, h: String, weight: float, free: Array, enemy: Dictionary) -> Dictionary:
	var now := 0.0
	var later := 0.0
	var opposition := 0.0
	var nearest := 9999
	for u in free:
		var d := HexGrid.distance(s.unit_state[u].hex, h)
		nearest = mini(nearest, d)
		var ma := s.effective_ma(u)
		var power := s.effective_defense(u) if holding else s.effective_attack(u)
		if d <= ma + 1:
			now += power
		elif d <= ma * 2 + 1:
			later += power
	for u in enemy:
		var d := HexGrid.distance(s.unit_state[u].hex, h)
		if d > 3:
			continue
		var power := (s.effective_attack(u) if holding else s.effective_defense(u)) * (1.0 + 0.5 * (int(enemy[u])-1))
		opposition += power / (1.0 + d)
	var support := now + 0.5 * later
	var factor := 1.0 + minf(1.0, opposition / 8.0) if holding \
		else 0.65 + 0.7 * (support + 1.0) / (support + opposition + 2.0)
	var score := weight * factor / (1.0 + minf(60.0, nearest) * 0.07)
	return {"target": h, "weight": weight, "immediate": now, "follow_up": later,
		"opposition": opposition, "score": score}


func _assign(s: GameState, free: Array, old: Dictionary) -> void:
	if focus == "":
		return
	for uid in free:
		var start := str(s.unit_state[uid].hex)
		var best := -INF
		var goal := ""
		for row in alternatives:
			var d := HexGrid.distance(start, row.target)
			if d >= 9000:
				continue
			var score := float(row.score) / (1.0 + float(d))
			if row.target == focus:
				score *= 1.25
			if old.get(uid, {}).get("target") == row.target:
				score *= 1.2
			if score > best:
				best = score
				goal = row.target
		if goal != "":
			var role := "reinforce" if holding else ("main" if goal == focus else "support")
			tasks[uid] = {"role": role, "target": goal}
