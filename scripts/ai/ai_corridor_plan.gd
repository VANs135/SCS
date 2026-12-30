extends RefCounted

## 同时有控制环和指定撤出名单的作战任务。名单随主计划改变，逐步重算接防。
const Routes = preload("res://scripts/ai/ai_exit_routes.gd")
const Risk = preload("res://scripts/ai/ai_corridor_risk.gd")

var active := false
var required := {}
var orders := {}
var cuts := {}
var roads := {}
var timing := {}
var routes := Routes.new()
var history: Array = []
var _ring: Array = []
var _threat := {}
var _risk := {}
var _core: Array = []
var _guards: Array = []
var _available: Array = []
var _deadline := 0
var _s: GameState
var _side := ""
var _objective := ""
var _losses := {}
var _choice := ""
var _phase_key := ""
var _contact := {}
var _last_request := {}
var _screen_fields := {}
var _relays := {}
var expected_relief := {}
var _arrival_times := {}
var _candidates := []
var historical := false
var preference := {}
var _timed := false
var _scores := {}


func rebuild(s: GameState, side: String, primary: Dictionary, paths: Dictionary, reserves: Dictionary) -> void:
	active = false
	required.clear()
	orders = {}
	cuts.clear()
	roads = {}
	_screen_fields.clear()
	_arrival_times.clear()
	_ring = []
	var progress: Dictionary = paths.get(str(primary.get("progress_path", "")), {}).get("progress", {})
	if not progress.has("required_ids") or primary.get("owner", "") != side or not primary.get("feasible", true):
		return
	for pid in primary.get("requires", []):
		var p: Dictionary = paths.get(pid, {})
		if p.get("kind", "") == "control_ring":
			_ring = p.hexes
	if _ring.is_empty():
		return
	_s = s
	_side = side
	active = true
	_deadline = int(primary.latest_turn)
	_objective = str(primary.id)
	_losses = paths.get("loss_cap", {}).get("progress", {}).duplicate()
	_core = paths.get("exit_guards_minor", {}).get("progress", {}).get("required_ids", [])
	_guards = paths.get("exit_guards_major", {}).get("progress", {}).get("required_ids", [])
	for uid in progress.required_ids:
		required[uid] = true
	var key := "%s/%s/%s" % [s.turn, s.phase, _objective]
	if key != _phase_key:
		timing.clear()
		_timed = false
		_phase_key = key
	cuts = s.profile.ai_corridor_cuts(s, _ring, s.turn >= _deadline - 1)
	_available.clear()
	_contact.clear()
	_threat.clear()
	for h in _ring:
		_threat[h] = 0.0
	var contacts := s.observed_enemies(side)
	for uid in s.unit_state:
		if not s.is_on_map(uid):
			continue
		var pos := str(s.unit_state[uid].hex)
		if s.unit_side(uid) == side:
			_available.append(uid)
		else:
			_contact[pos] = true
			if not contacts.has(uid) or s.is_artillery(uid):
				continue
			var attack := s.effective_attack(uid) * (1.0 + 0.5 * (int(contacts[uid])-1))
			for h in _ring:
				var d := HexGrid.distance(pos, h)
				if d <= 3:
					_threat[h] += attack * (1.0 if d <= 1 else 0.5)
	_available.sort()
	# 临近截止时，再问一次“本站守军撤出后谁能抢占”。只对空地或全员待撤的点试算。
	var exposed := _ring.filter(func(h):
		if s.control_of(h) != side or _contact.has(h):
			return false
		var local := s.hex_units(h)
		return local.is_empty() or (s.turn >= _deadline-1 and local.all(func(u):return required.has(u))))
	_risk = Risk.assess(s, side, exposed, required.keys())
	routes.refresh(s,side)
	_assign(reserves)


func _assign(reserves: Dictionary) -> void:
	_choice = "split_and_advance"
	if _s.turn >= _deadline - 1:
		_choice = "rush_exit"
	elif cuts.values().has("clear") and _s.turn < _deadline - 2:
		_choice = "restore_corridor"
	orders = _allocate(_choice)
	# 移动开始时比较实际分兵代价。途中若路已打通，按新局面释放多余兵力。
	_candidates = []
	_scores = {}
	if _timed:
		_compare()
	_preview_arrivals()
	# 只保留最终采用的接防任务，避免比较备选方案时改变下一阶段分配。
	_relays.clear()
	for u in orders:
		if orders[u].role=="relieve":
			_relays[u] = orders[u].target
	# 重建本作预留。优先使用已经到位的非必撤单位，接防生效后原守军才离开。
	for uid in reserves.keys():
		if reserves[uid].hex in _ring or reserves[uid].get("corridor", false):
			reserves.erase(uid)
	for uid in orders:
		var job: Dictionary = orders[uid]
		if job.role == "hold":
			reserves[uid] = {"hex": job.target, "corridor": true, "reason": "控制区守备或等待接防",
				"release": "接防到位、威胁解除或到达最迟出发时限"}


## 仅按本方已排定的当前和下一批次拟派接防。实际入场后仍需重查路线、状态与时限。
func _preview_arrivals() -> void:
	expected_relief.clear()
	var posts := []
	for uid in orders:
		if orders[uid].role=="hold" and required.has(uid):
			var h: String = orders[uid].target
			if h not in posts and _s.stack_room_at(h,_side)>0:
				posts.append(h)
	for job in orders.values():
		if job.role=="relieve":
			posts.erase(job.target)
	if posts.is_empty():
		return
	posts.sort_custom(func(a,b):return float(_threat.get(a,0))>float(_threat.get(b,0)))
	for i in _s.due_reinforcements.size():
		var batch: Dictionary = _s.due_reinforcements[i]
		var when := int(batch.get("turn",1))
		if batch.get("side")!=_side or when>mini(_deadline,_s.turn+1) or batch.get("optional",false) or batch.get("done",false):
			continue
		var entries := _s.reinforcement_entry_hexes(i)
		for row in batch.get("units",[]):
			if posts.is_empty():
				return
			var u := str(row.unitId)
			if required.has(u) or _s.unit_state.has(u) or not _s.unit_defs.has(u):
				continue
			var d := _s.unit_def(u)
			if _s.is_artillery(u) or _s.is_bridging_unit(u) or "assigned_to_us_airborne" in d.get("capabilities",[]):
				continue
			if float(d.get("movement",0))<=0 or float(d.get("defense",0))<=0 or entries.is_empty():
				continue
			expected_relief[u] = {"turn":when,"target":posts.pop_front()}


## 仅比较不同的分配。局部兵力比按 4:1 封顶，不能靠继续增派人手无限提高评分。
## 不假定攻点必胜；占领目标区比恢复后方道路更重要，时限越紧，改派纵队的代价越高。
func _compare() -> void:
	var best := -INF
	var initial := _choice
	for id in [initial, "split_and_advance", "restore_corridor", "rush_exit"]:
		if _scores.has(id):
			continue
		var jobs: Dictionary = orders if id == initial else _allocate(id)
		if _candidates.any(func(c): return c.orders == jobs):
			continue
		var delayed := []
		var attack := {}
		var screens := []
		var score := 0.0
		var diverted := 0
		for u in jobs:
			var role := str(jobs[u].role)
			var h := str(jobs[u].target)
			if required.has(u) and role != "exit":
				delayed.append(u)
				var slack := int(timing.get(u, {}).get("slack", _deadline - _s.turn))
				score -= (4.0 if slack <= 1 else 0.75) * (1.5 if u in _core else 1.0)
			if role in ["clear", "screen", "assault", "relieve", "observe"]:
				diverted += 1
				score -= 0.2
			if role == "screen":
				screens.append(h)
				score += 4.0 if _can_screen_now(u, h) else 0.5
			elif role == "relieve":
				score += 5.0 if _risk.grabs.has(h) else 2.0
			elif role in ["clear", "assault"]:
				if _contact.has(h):
					attack[h] = float(attack.get(h, 0.0)) + _s.effective_attack(u)
				else:
					score += 8.0
		var ratios := {}
		for h in attack:
			var defense := _s.estimated_defense(h)
			ratios[h] = float(attack[h]) / maxf(0.5, defense)
			var base := _s.attack_column(attack[h],defense)
			var effective := int(base.index) + _s.defender_shift(h)
			if not base.auto and effective >= 2:
				score += (3.0 + mini(3,effective-2)) * (2.0 if h in _ring else 1.0)
		# 史实近卫纵队以打通正面、继续北进为先。临近出图期限仍按余量调度。
		if historical and _s.turn < _deadline - 1:
			if id == "split_and_advance":
				score += 3.0
			elif id == "rush_exit" and _ring.any(func(h):return _s.control_of(h) != _side):
				score -= 6.0
		_candidates.append({"plan_id": id, "orders": jobs, "delayed": delayed,
			"commitments": diverted, "screens": screens, "attack_ratios": ratios})
		_scores[id] = score
		if score > best + 0.001:
			best = score
			_choice = id
			orders = jobs
	# 只从当前仍可分配的纵队方案中选择，控制环任务或阶段变化即失效。
	if preference.get("turn")==_s.turn and preference.objective==_objective and _s.phase==GameState.Phase.MOVEMENT:
		for option in _candidates:
			if option.plan_id==preference.id:
				_choice=option.plan_id
				orders=option.orders
				break


func _can_screen_now(uid: String, h: String) -> bool:
	if _s.phase not in [GameState.Phase.MOVEMENT, GameState.Phase.EXPLOITATION]:
		return false
	if not _screen_fields.has(uid):
		_screen_fields[uid] = _s.walk_field(uid).get("dist", {})
	return _screen_fields[uid].has(h) and _s.stack_room_at(h, _side) > 0


## 只在规则允许自由选损时使用。减损与整支被消灭对撤出条件的影响不同。
func loss_priority(uid: String) -> int:
	if not active or uid not in _guards or _s.loss_capacity(uid) != 1:
		return 0
	return 2 if uid in _core else 1


func _urgent(uid: String) -> bool:
	if not required.has(uid):
		return false
	var t: Dictionary = timing.get(uid, {})
	return _s.turn >= _deadline or int(t.get("slack", 1)) <= 0 \
		or int(t.get("latest_turn", _deadline)) <= _s.turn


func _allocate(mode: String) -> Dictionary:
	var out := {}
	# 不因目标区仍有一格未夺就把所有人都吸进来。守军按邻近反击力分配。
	var relief := []
	var positions := _ring.duplicate()
	for h in cuts:
		if cuts[h] == "cover" and h not in positions:
			positions.append(h)
	for h in positions:
		var cover: bool = cuts.get(h, "") == "cover"
		if _contact.has(h) or (not cover and _s.control_of(h) != _side):
			continue
		var local: Array = _s.hex_units(h)
		local.sort_custom(func(a, b):
			if required.has(a) != required.has(b):
				return not required.has(a)
			if _core.has(a) != _core.has(b):
				return not _core.has(a)
			return _s.effective_defense(a) > _s.effective_defense(b))
		var pressure := float(_threat.get(h, 1.0))
		var vulnerable: bool = _s.turn >= _deadline-1 and h in _ring and _risk.grabs.has(h)
		if vulnerable:
			pressure = maxf(pressure,1.0)
		var covered := 0.0
		var needs_relief := false
		for uid in local:
			if _s.unit_side(uid) != _side or _s.is_exited(uid):
				continue
			# 道路行军在目标区边缘停下时，不能自动把过路的接防队改派成当地守军。
			var post: String = _relays.get(uid,"")
			if post!="" and post!=h and not cover and not _risk.grabs.has(h) and pressure<=1.0 \
					and _s.control_of(post)==_side and _s.stack_room_at(post,_side)>0 \
					and _s.hex_units_side(post,_side).any(func(u):return required.has(u)):
				continue
			# 两档都要求保住全环。优先派非必撤队接防，未到位先由非核心近卫掩护。
			var cover_last: bool = vulnerable and covered == 0 and uid not in _core
			if required.has(uid) and not cover_last and (pressure <= 0 or _urgent(uid)):
				needs_relief = true
				continue
			out[uid] = {"role": "hold", "target": h}
			needs_relief = needs_relief or required.has(uid)
			covered += _s.effective_defense(uid)
			if cover or covered >= pressure * 0.5 or covered >= 5:
				break
		if needs_relief or covered < pressure * 0.5 or (_risk.grabs.has(h) and covered <= 0):
			relief.append(h)
	# 每个失守点只派一支能接敌的分队，给其余纵队保留北上任务。
	for h in _ring:
		if _contact.has(h) or _s.control_of(h) != _side:
			var n := 1
			if _contact.has(h) and mode != "rush_exit":
				n = clampi(ceili(_s.estimated_defense(h) * 1.5), 2, 4)
			var before := out.size()
			_detail(out, h, "assault", n, 4)
			if before == out.size() and _contact.has(h):
				# 全员断补不能攻击。留一支部队监视，等火力清障后再接管该格。
				_detail(out, h, "observe", 1, 2)
	# 先补最近的空隙，不能按控制格的印刷顺序把最后一支预备队派远。
	var releases := {}
	for uid in out:
		if required.has(uid) and out[uid].role=="hold":
			releases[out[uid].target] = true
	relief.sort_custom(func(a, b):
		var da: int = _risk.grabs.get(a, {}).get("distance", 9999)
		var db: int = _risk.grabs.get(b, {}).get("distance", 9999)
		if da!=db:
			return da<db
		if releases.has(a)!=releases.has(b):
			return releases.has(a)
		return float(_threat.get(a,0))>float(_threat.get(b,0)))
	var waiting := []
	for h in relief:
		if _s.stack_room_at(h, _side) > 0:
			var before := out.size()
			_detail(out, h, "relieve", 1, 8)
			if out.size()==before:
				waiting.append(h)
	# 实占路口须清障，仅 ZOC 切路可在受控格派监视队。优先近处、非必撤单位。
	var cuts_order := cuts.keys()
	cuts_order.sort()
	for h in cuts_order:
		if cuts[h] == "cover":
			continue
		var n := 4 if mode == "restore_corridor" and cuts[h] == "clear" else 1
		_detail(out, h, str(cuts[h]), n, 7 if mode == "restore_corridor" else 4,
			mode == "restore_corridor" and _s.phase == GameState.Phase.MOVEMENT, mode == "rush_exit")
	# 近处接防与眼前的道路缺口优先，剩余增援可提前向远处守备点开进。
	for h in waiting:
		_send_relief(out,h)
	for uid in _available:
		if not out.has(uid):
			out[uid] = {"role": "exit" if required.has(uid) else "support", "target": ""}
	return out


func _relief_eligible(uid: String, h: String) -> bool:
	if required.has(uid) or _s.is_dg(uid) or _s.is_oos(uid) or _s.is_artillery(uid) or _s.is_bridging_unit(uid):
		return false
	if _s.effective_defense(uid)<=0 or not _s.ferry_owned_by(uid).is_empty():
		return false
	var d := _s.unit_def(uid)
	if "assigned_to_us_airborne" in d.get("capabilities",[]) and not _s.released_divisions.has(d.division):
		return false
	return _s.unit_state[uid].hex!=h and _s.profile.move_block_reason(_s,uid,h)==""


func _send_relief(out: Dictionary,h: String) -> void:
	var best := INF
	var selected := ""
	var eta := 0
	for uid in _available:
		if out.has(uid) or not _relief_eligible(uid,h):
			continue
		var pos: String = _s.unit_state[uid].hex
		if (pos in _ring and _relays.get(uid)!=h) or cuts.get(pos)=="cover":
			continue
		var key := str(uid)+"/"+h
		if not _arrival_times.has(key):
			_arrival_times[key] = routes.timing(_s,uid,_deadline,h)
		var t: Dictionary = _arrival_times[key]
		if not t.reachable or t.eta_turn>_deadline:
			continue
		var score := float(t.eta_turn)*100.0+float(t.mp)-minf(5.0,_s.effective_defense(uid))
		if _relays.get(uid)==h or expected_relief.get(uid,{}).get("target")==h:
			score -= 4.0
		if score<best:
			selected = uid
			best = score
			eta = t.eta_turn
	if selected!="":
		out[selected] = {"role":"relieve","target":h,"eta_turn":eta}


func _detail(out: Dictionary, h: String, role: String, count: int, radius: int, deep := false,
		spare_columns := false) -> void:
	var ranked := []
	var combat := role == "clear" or (role == "assault" and _contact.has(h))
	for uid in _available:
		if role=="relieve" and not _relief_eligible(uid,h):
			continue
		if out.has(uid) or _urgent(uid) or (spare_columns and required.has(uid)):
			continue
		var pos := str(_s.unit_state[uid].hex)
		var d := HexGrid.distance(pos, h)
		var mobile := _s.effective_ma(uid) - float(_s.unit_state[uid].get("mp_spent", 0))
		var reach := int(mobile * 2.0) + 1
		if d > radius and not (deep and role == "clear" and d <= reach):
			continue
		if (role == "clear" and d > reach) or (required.has(uid) and role == "relieve"):
			continue
		if required.has(uid):
			# 已经过了路障的先头部队不回头，清障交给后队。
			if role in ["clear", "screen"] and int(_s.hexes[pos].col) > int(_s.hexes[h].col) + 1:
				continue
		var strength := _s.effective_attack(uid) if combat else _s.effective_defense(uid)
		if combat and (not _s.profile.unit_may_attack(_s, uid) or _s.unit_state[uid].get("attacked", false)):
			continue
		# 接敌可原地参战，监视控制区和填补空地却必须真能进入目标格。
		if _s.is_artillery(uid) or strength <= 0 or ((d > 1 or (not combat and role != "observe")) \
				and _s.movement_block_reason(uid) != ""):
			continue
		var score := strength - d * 2.0 - (4.0 if required.has(uid) else 0.0)
		if role=="relieve" and _relays.get(uid)==h:
			score += 4.0
		if role == "screen":
			score = -d - _s.effective_attack(uid) * 0.75 - (12.0 if required.has(uid) else 0.0)
		if deep and d > radius:
			# 需要穿过第一道封锁线后继续接敌的任务优先派高机动部队。
			score += mobile * 1.5
		ranked.append({"uid": uid, "score": score})
	ranked.sort_custom(func(a,b):
		if a.score == b.score:
			return a.uid < b.uid
		return a.score > b.score)
	if role == "screen":
		# 优先选能直接进入受控格的次要分队。无人能赶到时仍保留靠近缺口的任务。
		for row in ranked:
			if _can_screen_now(row.uid, h):
				out[row.uid] = {"role": role, "target": h}
				return
	# 一般力争修正后 4:1。地形左移时先凑满表顶，剩余兵力留给别处。
	var ratio := clampf(4.0 - _s.defender_shift(h),1.0,5.0)
	var needed := (ratio - 0.5) * _s.estimated_defense(h) if combat else 0.0
	for i in mini(count, ranked.size()):
		var u: String = ranked[i].uid
		out[u] = {"role": role, "target": h}
		needed -= _s.effective_attack(u)
		if needed <= 0:
			break


func priority(uid: String) -> int:
	match orders.get(uid, {}).get("role", ""):
		"relieve", "screen", "clear": return 0
		"assault", "observe": return 1
		"exit":
			# 同等紧迫下，先疏散仍在敌火下的核心纵队，再走其余近卫。
			var rank := 2 if _urgent(uid) else 6
			if not _core.has(uid):
				rank += 2
			if not _risk.fire.has(_s.unit_state[uid].hex):
				rank += 1
			return rank
		"hold": return 11
	return 10


func is_column(uid: String) -> bool:
	return active and orders.get(uid, {}).get("role", "") == "exit"


func support_targets() -> Array:
	return _ring


func target(uid: String) -> String:
	return str(orders.get(uid, {}).get("target", ""))


## 玩家拟案也需核对出发时限，不能为每次查看创建一条 AI 决策记录。
func update_timing(reserves: Dictionary) -> void:
	if not active:
		return
	routes.refresh(_s, _side)
	timing.clear()
	for uid in _available:
		if required.has(uid):
			timing[uid] = routes.timing(_s, uid, _deadline)
	_timed = true
	_assign(reserves)


func prepare_movement(reserves: Dictionary, difficulty: String) -> void:
	if not active:
		return
	update_timing(reserves)
	var supply := {}
	var positions := {}
	var maps := {}
	for uid in _available:
		var hx := str(_s.unit_state[uid].hex)
		positions[uid] = hx
		var div := str(_s.unit_def(uid).get("division", ""))
		if not maps.has(div):
			maps[div] = _s.profile.ai_supply_map(_s, _side, uid)
		supply[uid] = {"oos": _s.is_oos(uid), "trace": maps[div].has(hx)}
	var candidates := _candidates.duplicate(true)
	# 候选顺序与本地选择无关，避免观察者通过第一项猜出本地答案。
	candidates.sort_custom(func(a, b): return a.plan_id < b.plan_id)
	var rev := _s.state_revision
	var request_id := "%s/%s/%s/%s/%s" % [_side, _phase_key, rev, history.size(), hash([positions, cuts, supply])]
	var held := _ring.filter(func(h): return _s.control_of(h) == _side and not _contact.has(h))
	_last_request = {"request_id": request_id, "state_revision": rev, "turn": _s.turn,
		"phase": _s.phase_name(), "side": _side, "difficulty": difficulty, "objective": _objective,
		"scenario": _s.scenario.get("scenarioId", ""), "weather": _s.weather, "losses": _losses,
		"deadline": _deadline, "required": required.keys(), "time_estimates": timing.duplicate(true),
		"positions": positions, "supply": supply, "road_blocks": cuts.duplicate(),
		"road_assessment": roads.duplicate(true), "expected_relief":expected_relief.duplicate(true),
		"ring_held": held, "ring_threat": _threat.duplicate(), "candidates": candidates,
		"occupation_risk": _risk.grabs.duplicate(true), "barrage_risk": _risk.fire.duplicate(true),
		"local_choice": _choice, "local_scores": _scores.duplicate(), "moves": []}
	history.append(_last_request)


func request_snapshot() -> Dictionary:
	return blind_snapshot(_last_request)


static func blind_snapshot(frame: Dictionary) -> Dictionary:
	# 外部观察者只看作出选择当时的局面，避免把本地答案或执行结果泄露给模型。
	var snap := frame.duplicate(true)
	for k in ["moves", "local_choice", "local_scores", "shadow_choice", "outcome"]:
		snap.erase(k)
	return snap


func record_move(uid: String, dest: String) -> void:
	if not active or _last_request.is_empty():
		return
	_last_request.moves.append({"uid": uid, "to": dest,
		"role": orders.get(uid, {}).get("role", ""), "target": target(uid)})


func finish_movement() -> void:
	if not active or _last_request.is_empty() or _last_request.has("outcome"):
		return
	var left := 0
	var exited := 0
	for u in _last_request.required:
		if _s.is_exited(u):
			exited += 1
		elif _s.is_on_map(u):
			left += 1
	_last_request.outcome = {"on_map": left, "exited_this_phase": exited,
		"ring_held": _ring.filter(func(h): return _s.control_of(h) == _side)}


func has_task(uid: String) -> bool:
	return active and orders.has(uid) and orders[uid].role != "support"


## 返回当前合法范围中的终点。守备已由预留表处理；超堆时任何任务都要让位。
func destination(uid: String, start: String, reach: Dictionary, occupied: Dictionary,
		disperse: bool, evaluator = null, lookahead := Callable()) -> String:
	if reach.is_empty() or not has_task(uid):
		return ""
	var column := is_column(uid)
	var goal := target(uid)
	var remaining := {}
	if column:
		# 可立即撤出的纵队直接兑现目标，不能被靠近另一个虚拟出口的加分盖过。
		for h in reach:
			if _s.is_exit_hex(h) and str(_s.exit_rule.get("side", "")) in ["", _side]:
				return h
		routes.refresh(_s, _side)
		remaining = routes.field(_s, uid, "" if disperse else start)
		if not remaining.has(start):
			# 敌军完全封锁时沿真实可走的路靠近缺口，避免原地等待。
			var nearest := 99999
			for h in _s.exit_hexes:
				var d := HexGrid.distance(start, h)
				if d < nearest:
					nearest = d
					goal = h
	elif orders[uid].role=="relieve":
		remaining = routes.field(_s,uid,start,goal)
	var by_mp := remaining.has(start)
	var origin := float(remaining[start]) if by_mp else float(HexGrid.distance(start, goal))
	var pick := ""
	var best := -INF if disperse else 0.0
	var start_ok: bool = evaluator != null and evaluator.in_supply(start, uid)
	for h in reach:
		if h == start or _s.is_exit_hex(h):
			continue
		var stack := int(occupied.get(h, 0))
		if stack > 0 and _s.stack_room_at(h, _side) <= 0:
			continue
		if _s.profile.move_block_reason(_s, uid, h) != "":
			continue
		if by_mp and not remaining.has(h) and not disperse:
			continue
		var left := float(remaining.get(h, origin + 10)) if by_mp else float(HexGrid.distance(h, goal))
		var gain := origin - left
		var score := gain * 8.0 - 0.6 * stack
		if not column and h == goal:
			score += 12.0
		if evaluator != null and column:
			score -= minf(12.0, evaluator.threat_at(h) * 0.8)
			if evaluator.is_zoc(h):
				score -= 3.0
			if start_ok and not evaluator.in_supply(h, uid):
				score -= 6.0
		if lookahead.is_valid() and score >= best and score > 0:
			score += float(lookahead.call(uid, h))
		if score > best or (score == best and pick != "" and reach[h] < reach[pick]):
			best = score
			pick = h
	return pick
