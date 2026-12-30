class_name TacticalAI
extends SimpleAI

## P2/P4 决策脑：老兵 / 王牌（新兵仍直接用 SimpleAI 基线）。
##
## 与 SimpleAI 共用全部规则入口与动作流程（step 分派、增援/空中/炮击/移动/战斗/
## 突袭的合法命令都落到同一个 GameState 公开接口），只在“选哪一个”的地方换成
## AiEvaluator 的评分；不改规则、不掷额外骰子、不消耗 state.rng。
##
## 老兵（veteran）：目标价值 + 补给风险 + 威胁图 + 步数价值；炮击/空袭按价值与
## 守备强度排序，战斗/突袭按 CRT 期望值挑目标；不失误（无随机次优）。
## 王牌（ace）：在老兵评分上做有限前瞻——移动候选取老兵分前 K 格，再叠加
## “走到该格后下一战斗阶段可打出的最佳相邻攻击收益”（2 拍）；并守住本方
## 控制中的高价值目标（预备队/留后手）。单决策设时间上限（ACE_DECISION_BUDGET_MS），
## 超预算立刻降级为老兵评分（ace_fallbacks 计数）。

const AiEvaluatorScript = preload("res://scripts/ai/ai_evaluator.gd")
const CombatOrder = preload("res://scripts/ai/ai_combat_order.gd")
const Campaign = preload("res://scripts/ai/staff_campaign.gd")
const Assault = preload("res://scripts/ai/ins_assault.gd")
const Fire = preload("res://scripts/ai/ai_fire_support.gd")
var _fire := {}
var staff_campaign: Campaign
const Mission = preload("res://scripts/ai/staff_mission.gd")
var staff_mission: Mission
var staff_reserved := []
var _staff_lead := []
var line_screen := preload("res://scripts/ai/ai_line_screen.gd").new()
var breakthrough := preload("res://scripts/ai/ai_breakthrough.gd").new()
var ring := preload("res://scripts/ai/ai_encirclement.gd").new()
var fj_bridge := preload("res://scripts/ai/ai_fj_bridge.gd").new()
var field_front := preload("res://scripts/ai/ai_field_front.gd").new()
var front_sectors := preload("res://scripts/ai/ai_front_sectors.gd").new()
var objective_attack := preload("res://scripts/ai/ai_objective_attack.gd").new()
var secondary := preload("res://scripts/ai/ai_secondary_points.gd").new()
var defense := preload("res://scripts/ai/ai_point_defense.gd").new()
var _opening := {}
var _opening_ids := []
var _committed := {}

const COMBAT_MIN_COL := 2          # 与 SimpleAI 一致：至少 1:1 列
const OVERRUN_MIN_COL := 4         # 与 SimpleAI 一致：突袭门槛
const ACE_DECISION_BUDGET_MS := 140
const ACE_LOOKAHEAD_TOP_K := 8
const ACE_LOOKAHEAD_WEIGHT := 1.0
const ACE_OBJECTIVE_BONUS := 0.8
const ACE_RESERVE_BONUS := 0.35
const COMBAT_OBJECTIVE_WEIGHT := 0.5
const OVERRUN_OBJECTIVE_WEIGHT := 0.5
## 向当前目标格推进的主项：每近 1 格 +8；同距离的落点再由评估器按
## 补给/威胁/目标价值/堆叠细分（与 SimpleAI 的“最小距离”方向一致，不跑偏）。
const GOAL_STEP_WEIGHT := 8.0

var difficulty := "veteran"
var evaluator = null
## 王牌档因预算/测试开关降级到老兵评分的次数（只读观测用）。
var ace_fallbacks := 0
## 测试用：强制王牌前瞻走“超预算降级”，不依赖真实耗时。
var force_budget_fallback := false

var _ace_t0_ms := 0
var _ace_hit := false
var _field_cache: Dictionary = {}
var _field_rev := -999999
var _field_phase := -1


func _init(p_difficulty: String = "veteran") -> void:
	difficulty = p_difficulty


func _planning_level() -> String:
	return difficulty


func setup(p_state: GameState, p_side: String) -> void:
	super.setup(p_state, p_side)
	ring.reset()
	breakthrough.reset()
	line_screen.battles.clear()
	line_screen.planned.clear()
	line_screen.reset()
	fj_bridge.reset()
	field_front.reset()
	front_sectors.reset()
	front_sectors.cover.clear()
	objective_attack.reset()
	secondary.orders.clear()
	defense.reset()
	evaluator = AiEvaluatorScript.new()
	evaluator.setup(p_state, p_side, difficulty)
	if planner != null:
		evaluator.set_planner(planner)


func set_difficulty(p_difficulty: String) -> void:
	difficulty = p_difficulty
	if planner != null:
		planner.difficulty = p_difficulty
		planner.invalidate()
	if evaluator != null:
		evaluator.difficulty = p_difficulty


func begin_half_turn() -> void:
	super.begin_half_turn()
	ring.reset()
	breakthrough.reset()
	line_screen.reset()
	fj_bridge.reset()
	field_front.reset()
	front_sectors.reset()
	front_sectors.cover.clear()
	objective_attack.reset()
	secondary.orders.clear()
	defense.reset()
	_fire.clear()
	_opening.clear()
	_opening_ids.clear()
	_committed.clear()
	_field_cache.clear()
	_field_rev = -999999
	_field_phase = -1
	ace_fallbacks = 0
	if planner != null:
		planner.invalidate()
	if evaluator != null:
		evaluator.invalidate()


func refresh_plan() -> void:
	super.refresh_plan()
	if evaluator != null:
		evaluator.invalidate()


func step() -> Dictionary:
	if staff_campaign!=null and not unit_scope.is_empty() and unit_scope.keys().all(func(u):return staff_campaign.task(u).get("stationary",false)):
		return {"acted":false}
	_ace_t0_ms = Time.get_ticks_msec()
	_ace_hit = false
	if evaluator != null:
		evaluator.ensure()
	if state!=null and state.active_side==side and unit_scope.is_empty() and staff_campaign==null and not state.setup_active and not state.reinforcement_hold_pending and not state.game_over:
		fj_bridge.update(state,side,evaluator.victory)
		if fj_bridge.last and not fj_bridge.secured:
			line_screen.reset()
		else:
			line_screen.prepare(state,side,planner,evaluator,_walk_cached,staff_reserved+fj_bridge.guards)
		if fj_bridge.last:
			ring.reset()
			field_front.reset()
			objective_attack.reset()
		else:
			field_front.prepare(state,side,planner,line_screen,evaluator,staff_reserved+fj_bridge.guards)
			objective_attack.prepare(state,side,planner,staff_reserved+fj_bridge.guards)
			if state.phase==GameState.Phase.COMBAT and breakthrough.supported(state,side):
				field_front.guards[breakthrough.attack.anchor]=breakthrough.attack.base
			ring.prepare(state,side,self)
			ring.reconcile(state,side,self,true)
	else:
		ring.reset()
		breakthrough.reset()
		objective_attack.reset()
		field_front.reset()
		fj_bridge.reset()
		line_screen.reset()
	if not field_front.active or _queue_phase!=state.phase:
		secondary.orders.clear()
	if not field_front.active or state.phase!=GameState.Phase.MOVEMENT:
		front_sectors.reset()
	else:
		front_sectors.reconcile(state,field_front,true)
	if field_front.active and state.phase==GameState.Phase.EXPLOITATION:
		front_sectors.exploitation(state,side,field_front,line_screen)
	defense.reconcile(state,side,field_front)
	var r: Dictionary = super.step()
	ring.reconcile(state,side,self)
	defense.reconcile(state,side,field_front)
	secondary.reconcile(state,field_front)
	if not front_sectors.orders.is_empty():
		front_sectors.reconcile(state,field_front)
	if bool(r.get("acted", false)) and evaluator != null:
		# 一步动作后状态/控制区/ZOC 都会变，下一次决策重新评估。
		evaluator.invalidate()
		_field_cache.clear()
	return r


func _ace_budget_hit() -> bool:
	if difficulty != "ace":
		return false
	if _ace_hit:
		return true
	if force_budget_fallback:
		_ace_hit = true
		ace_fallbacks += 1
		return true
	if Time.get_ticks_msec() - _ace_t0_ms > ACE_DECISION_BUDGET_MS:
		_ace_hit = true
		ace_fallbacks += 1
		return true
	return false


func _walk_cached(uid: String) -> Dictionary:
	if state.state_revision != _field_rev or state.phase != _field_phase:
		_field_cache.clear()
		_field_rev = state.state_revision
		_field_phase = state.phase
	if _field_cache.has(uid):
		return _field_cache[uid]
	var f: Dictionary = state.walk_field(uid)
	_field_cache[uid] = f
	return f


# ------------------------------------------------------------------ 移动
func _step_reinforcement() -> Dictionary:
	if not unit_scope.is_empty():
		return {}
	if not state.reinforcement_hold_pending:
		return {}
	evaluator.ensure()
	# 新方案：有代价的增援先过判胜档位，扣分掉档就放弃并记账。
	for g in state.reinforcement_groups_for(side):
		if not bool(g.get("optional", false)) or int(g.get("vpCost", 0)) <= 0:
			continue
		if int(g.get("entered", 0)) != 0:
			continue
		var idx := int(g.get("index", -1))
		if idx < 0:
			continue
		var decision: Dictionary = evaluator.optional_reinforcement_decision(g)
		if not bool(decision.get("accept", true)):
			if state.resolve_reinforcement(idx, "decline"):
				log_lines.append("放弃增援 %s：%s" % [str(g.get("formation", "")), str(decision.get("reason", ""))])
				if _reinforcement_all_placed():
					state.finish_reinforcement_decisions()
				return {"acted": true}
	return super._step_reinforcement()


func _move_targets() -> Array:
	if evaluator == null:
		return super._move_targets()
	evaluator.ensure()
	# 判胜对照层：行军目标只取战役目标/胜利路径（不再把散兵当最近目标）；
	# 没有战役目标时才退回“追最近的敌人”。
	var targets: Array = evaluator.goal_hexes("")
	if targets.is_empty():
		targets = super._move_targets()
	return targets


## 按目标权重/距离挑该单位要去的具体目标格，而不是只看几何最近。
func _best_goal(uid: String, start: String, targets: Array) -> String:
	var best := ""
	var best_score := -INF
	var best_d := 9999
	for t in targets:
		var h := str(t)
		var sc: float = evaluator.goal_priority(uid, start, h)
		if sc <= -1e20:
			continue
		var d := HexGrid.distance(start, h)
		if sc > best_score + 1e-9 or (absf(sc - best_score) <= 1e-9 and d < best_d):
			best_score = sc
			best_d = d
			best = h
	return best


func _corridor_lookahead(uid: String, h: String) -> float:
	if _ace_budget_hit():
		return 0.0
	return minf(2.0, evaluator.attack_potential_at(uid, h) * ACE_LOOKAHEAD_WEIGHT)


## 无具体原令的 5.12 首批纵队也要先打开出口。
func _assault_queue() -> void:
	_committed.clear()
	if side != "allied" or state.profile.work_id != "it-never-snows" or state.phase != GameState.Phase.MOVEMENT:
		return
	var priority := {}
	for uid in _queue:
		if uid in staff_reserved or not state.is_on_map(uid):
			continue
		var info := staff_campaign.task(uid) if staff_campaign != null else {}
		if info.is_empty() and state.turn == 1 and state.scenario.get("scenarioId") == "5.12" \
				and state.profile.unit_bound_by_xxx_boundary(state,uid) and state.unit_state[uid].entry_turn == state.turn:
			if uid not in _opening_ids:
				_opening_ids.append(uid)
		elif info.get("line",[]).is_empty():
			continue
		priority[uid] = state.effective_attack(uid)
	if not priority.is_empty():
		# 不重排其他编制，也不改变原来各编制之间的行动次序。
		var attackers := _queue.filter(func(u):return priority.has(u))
		attackers.sort_custom(func(a,b):return priority[a] > priority[b])
		var k := 0
		for i in _queue.size():
			if priority.has(_queue[i]):
				_queue[i] = attackers[k]
				k += 1


## 为总司令指定的要点挑选先头。余部保留战线、反击和守备分工。
func _staff_spearhead() -> void:
	_staff_lead.clear()
	if planner.staff_points.is_empty():
		var lead: String=planner.opponent.get("lead","")
		if lead!="" and state.phase==GameState.Phase.MOVEMENT and lead in _queue and lead not in fj_bridge.guards \
				and lead not in _opening_ids and not planner.is_reserved(lead) and not line_screen.posts.has(lead) \
				and not field_front.guards.has(lead) and not line_screen.orders.has(lead) and not planner.corridor.has_task(lead):
			_staff_lead.append(lead)
		return
	var ranked := []
	for u in _queue:
		if u in staff_reserved or u in fj_bridge.guards or line_screen.posts.has(u) or field_front.guards.has(u) \
				or not state.is_on_map(u) or state.is_artillery(u) or state.effective_attack(u)<=0 \
				or planner.is_reserved(u) or state.movement_block_reason(u)!="":
			continue
		var start: String = state.unit_state[u].hex
		var d := HexGrid.distance(start,_nearest(start,planner.staff_points))
		if staff_mission!=null and staff_mission.spec.get("push",{}).get("lead")==u:d-=4
		if staff_mission!=null and staff_mission.has("armor") and state.is_armor(u) and d<=7:
			d -= 3
		ranked.append({"uid":u,"rank":d-0.15*minf(10.0,state.effective_ma(u))-0.1*minf(8.0,state.effective_attack(u))})
	ranked.sort_custom(func(a,b):return a.rank<b.rank)
	for row in ranked.slice(0,mini(5,2+planner.staff_points.size())):
		_staff_lead.append(row.uid)


func _step_move() -> bool:
	evaluator.ensure()
	var targets: Array = _move_targets()
	if _queue_phase != state.phase:
		_build_queue(targets)
		_assault_queue()
		_staff_spearhead()
		if staff_mission!=null and staff_mission.spec.has("axes"):
			_staff_lead.assign(staff_mission.assignments.keys())
		var protected_ids := staff_reserved+fj_bridge.guards+_opening_ids+_staff_lead
		var assault_group: Array = objective_attack.targets.get(objective_attack.focus,{}).get("attackers",[])
		front_sectors.plan(state,side,planner,field_front,line_screen,_queue,protected_ids+assault_group,_walk_cached,
				evaluator,protected_ids+field_front.guards.keys())
		objective_attack.prioritize(state,side,_queue,planner,field_front,line_screen,front_sectors)
		var held := protected_ids+assault_group
		defense.plan(state,side,planner,field_front,line_screen,front_sectors,objective_attack,_queue,held,_walk_cached)
		var dedicated := held+defense.orders.keys()
		var protect := dedicated+front_sectors.orders.keys()+line_screen.posts.keys()+line_screen.orders.keys()
		var finish := not field_front.active or state.phase==GameState.Phase.EXPLOITATION or int(planner.victory.get("remaining_turns",0))<=1 \
				or not secondary.band_targets(state,side,planner.victory).is_empty()
		if finish:
			secondary.plan(state,side,planner,field_front,line_screen,front_sectors,objective_attack,_queue,dedicated,_walk_cached)
			protect.append_array(secondary.orders.keys())
		ring.plan(state,side,self,_queue,protect,_walk_cached)
		protect.append_array(ring.orders.keys())
		protect.append_array(ring.guards.keys())
		if ring.mode!="closing":
			breakthrough.plan(state,side,self,_queue,protect,_walk_cached)
		var bid := breakthrough.sweep if state.phase==GameState.Phase.EXPLOITATION else breakthrough.attack
		if not finish:
			secondary.plan(state,side,planner,field_front,line_screen,front_sectors,objective_attack,_queue,
					dedicated+ring.orders.keys()+ring.guards.keys()+[bid.get("uid",""),bid.get("anchor","")],_walk_cached)
		if not bid.is_empty() and bid.uid in _queue:
			_queue.erase(bid.uid)
			_queue.push_front(bid.uid)
		var wings := ring.orders.keys()
		wings.reverse()
		for u in wings:
			_queue.erase(u)
			_queue.push_front(u)
		# 按威胁优先级执行，先让守军填补缺口。
		var responders := line_screen.orders.keys()
		responders.reverse()
		for u in responders:
			_queue.erase(u)
			_queue.push_front(u)
		var assignments := front_sectors.orders.keys()
		assignments.reverse()
		for u in assignments:
			_queue.erase(u)
			_queue.push_front(u)
		for u in line_screen.posts:
			if line_screen.posts[u]!=state.unit_state[u].hex and u in _queue:
				_queue.erase(u)
				_queue.push_front(u)
		# 先让已批准的阻援分队通过，避免主力先占其行军路线。
		if staff_campaign!=null and not unit_scope.is_empty():
			var post_idx := _queue.find_custom(func(u):return staff_campaign.task(u).get("sector","")=="interdict")
			if post_idx>0:
				_queue.push_front(_queue.pop_at(post_idx))
	elif field_front.active and _queue_idx<_queue.size():
		# 移动中刚拿下的要点，也可以由尚未行动的梯队展开警戒。
		defense.plan(state,side,planner,field_front,line_screen,front_sectors,objective_attack,_queue.slice(_queue_idx),
				staff_reserved+fj_bridge.guards+_opening_ids+_staff_lead+secondary.orders.keys()+ring.orders.keys()+ring.guards.keys()+
				[breakthrough.attack.get("uid",""),breakthrough.sweep.get("uid","")],_walk_cached)
	var opening_line := []
	if not _opening_ids.is_empty() and state.phase == GameState.Phase.MOVEMENT:
		opening_line = Assault.contact(state,_opening_ids.filter(func(u):return state.is_on_map(u)),_opening,false)
	var scoped := not unit_scope.is_empty()
	var occupied := {}
	for id in state.unit_state:
		if state.unit_side(id) == side and state.is_on_map(id):
			var pos := str(state.unit_state[id].get("hex", ""))
			if pos != "":
				occupied[pos] = int(occupied.get(pos, 0)) + 1
	# INS 也评估自主部队的落点密度。过桥、出图和走廊专责单位按原任务行军。
	var front := Frontage.new() if not scoped and (Frontage.enabled(state) or field_front.active) else null
	if front!=null:
		front.setup(state,side,occupied)
	while _queue_idx < _queue.size():
		var uid := str(_queue[_queue_idx])
		_queue_idx += 1
		if not state.is_alive(uid) or state.unit_side(uid) != side or state.is_exited(uid):
			continue
		if not is_in_scope(uid):
			continue
		var start := str(state.unit_state[uid].get("hex", ""))
		if start == "":
			continue
		if staff_mission!=null and staff_mission.on_station(state,uid):
			continue
		var disperse: bool = int(occupied.get(start, 0)) > 1 and state.stack_room_at(start, side, [uid]) == 0
		if defense.orders.has(uid) and not disperse:
			var post: Dictionary = defense.orders[uid]
			if defense.valid(state,side,uid,planner,field_front,line_screen,front_sectors):
				var route := _walk_cached(uid)
				if route.get("dist",{}).has(post.target) and _apply_move(uid,post.target,route.dist,route):
					log_lines.append("展开警戒 %s → %s，掩护 %s" % [state.unit_name(uid),post.target,post.center])
					return true
			defense.orders.erase(uid)
		if secondary.orders.has(uid) and not disperse:
			var transfer: bool = secondary.orders[uid].transfer
			if (transfer or not field_front.guards.has(uid)) and uid not in staff_reserved and uid not in fj_bridge.guards \
					and not planner.is_reserved(uid) and not planner.corridor.has_task(uid) and planner.operations.relief_target(uid)=="":
				var point_field := _walk_cached(uid)
				var point := secondary.destination(state,side,uid,planner.victory,point_field)
				if point!="" and _apply_move(uid,point,point_field.dist,point_field):
					log_lines.append("分兵夺点 %s → %s（%s）" % [state.unit_name(uid),point,secondary.orders[uid].label])
					return true
			secondary.orders.erase(uid)
		var fallback: bool = front_sectors.orders.get(uid,{}).get("role")=="fallback"
		if (uid in staff_reserved or uid in fj_bridge.guards or (field_front.guards.get(uid)==start and not fallback)) and not disperse:
			continue
		if ring.orders.has(uid):
			var dest: String = ring.orders[uid].hex
			if not disperse and ring.valid(state,side,self,uid):
				var route := _walk_cached(uid)
				if _apply_move(uid,dest,route.dist,route):
					ring.issued(uid)
					log_lines.append("迂回封口 %s → %s" % [state.unit_name(uid),dest])
					return true
			ring.cancel()
		if front_sectors.orders.has(uid):
			var job: Dictionary = front_sectors.orders[uid]
			if not disperse and start==job.target:
				continue
			if not disperse and front_sectors.valid(state,side,uid):
				var route := _walk_cached(uid)
				if route.get("dist",{}).has(job.target) \
						and (not fallback or front_sectors.Elastic.clear_path(state,side,state.move_path(uid,job.target,route))) \
						and _apply_move(uid,job.target,route.dist,route):
					front_sectors.issued(uid)
					log_lines.append("%s %s → %s" % [front_sectors.LABELS[job.role],state.unit_name(uid),job.target])
					return true
			front_sectors.cancel(uid)
			if fallback and not disperse:
				continue
		if line_screen.posts.has(uid) and not disperse:
			var dest: String = line_screen.posts[uid]
			if start==dest:
				continue
			var route := _walk_cached(uid)
			if route.get("dist",{}).has(dest) and state.hex_units_side(dest,side).is_empty() and state.stack_room_at(dest,side)>0 and state.enemy_units_at(dest,side).is_empty():
				if _apply_move(uid,dest,route.dist,route):
					return true
			line_screen.posts.erase(uid)
		var directive := staff_campaign.task(uid) if staff_campaign != null else {}
		if staff_mission!=null and staff_mission.spec.has("axes"):
			directive=Mission.Axes.directive(state,staff_mission,uid)
			if directive.is_empty():
				continue
		elif uid in _staff_lead and not planner.staff_points.is_empty():
			directive = {"primary":planner.staff_points,"targets":planner.staff_points,"guards":[],
				"hold":false,"supplied":true,"posture":"press","line":[]}
		elif uid in _staff_lead and planner.opponent.get("lead")==uid and not planner.is_reserved(uid):
			var points := [planner.opponent.hex]
			var defend: bool=planner.opponent.action in ["hold","seal"]
			directive={"primary":points,"targets":points,"guards":[],"hold":false,
				"supplied":true,"posture":"secure" if defend else "press","line":[]}
		if directive.get("sector","")=="interdict":
			var post: String = directive.primary[0]
			if start!=post and state.stack_room_at(post,side,[uid])>0 and state.enemy_units_at(post,side).is_empty():
				var post_field := _walk_cached(uid)
				if post_field.get("dist",{}).has(post) and _apply_move(uid,post,post_field.dist,post_field):
					return true
			continue
		if scoped and directive.is_empty() and side == "allied" and state.profile.work_id == "it-never-snows":
			var dz := Campaign.assigned_zones(state,uid)
			if not dz.is_empty():
				directive = {"targets":dz,"primary":dz,"guards":[],"line":[],"hold":false,"posture":"secure","supplied":true}
		var line: Array = directive.get("line",opening_line if uid in _opening_ids else [])
		var corridor = planner.corridor if planner != null else null
		var on_axis: bool = corridor != null and corridor.active and side=="allied" and state.profile.work_id=="it-never-snows"
		if on_axis and not scoped and directive.is_empty() and line.is_empty() and state.phase == GameState.Phase.MOVEMENT \
				and corridor.orders.get(uid,{}).get("role","") in ["assault","clear"]:
			var objective: String = corridor.target(uid)
			if not state.enemy_units_at(objective,side).is_empty():
				line = [objective]
		if not line.is_empty() and state.phase == GameState.Phase.MOVEMENT:
			var concentrating: bool = directive.get("breach",false) and line.size()==1
			if concentrating and not disperse:
				var deployed := _committed.keys().filter(func(u):return _committed[u]==line[0] and state.is_on_map(u) and state.can_attack_from(u,line[0]))
				var estimate := state.forecast_combat(line[0],deployed)
				if not estimate.is_empty() and estimate.column+estimate.shift>=5 and not state.is_enemy_zoc(start,side):
					# 已能组织修正后约 4:1 的攻击，留后续梯队待战果明朗。
					continue
			var assault_field := _walk_cached(uid)
			var assault_reach: Dictionary = assault_field.get("dist",{})
			var point := Assault.approach(state,uid,line,assault_reach,_committed,occupied)
			if on_axis and not concentrating and not point.get("rush",false) and (uid in _opening_ids or directive.get("advance",false)):
				var post := Assault.cover(state,uid,assault_reach,line,corridor.cuts)
				if not post.is_empty():
					point = post
				elif _committed.size() >= line.size() and not line.any(func(h):return corridor.cuts.get(h)=="clear"):
					var deep := Assault.spearhead(state,uid,assault_reach,line,_committed,occupied)
					if not deep.is_empty():
						point = deep
			if not point.is_empty() and (not disperse or point.hex != start):
				if point.hex == start:
					_committed[uid] = point.target
					continue
				if _apply_move(uid,point.hex,assault_reach,assault_field):
					_committed[uid] = point.target
					if directive.get("advance",false) and point.target not in line:
						directive.vanguard[point.target] = true
					return true
		if directive.is_empty() and not scoped and planner != null and planner.corridor.has_task(uid):
			if planner.is_reserved(uid) and not disperse:
				continue
			var task_field := _walk_cached(uid)
			var task_reach: Dictionary = task_field.get("dist", {})
			var ahead := _corridor_lookahead if difficulty == "ace" else Callable()
			var dest: String = planner.corridor.destination(uid, start, task_reach, occupied, disperse, evaluator, ahead)
			if _apply_move(uid, dest, task_reach, task_field):
				return true
			continue
		var may_exit: bool = evaluator.unit_may_exit(uid)
		if uid not in _staff_lead and line_screen.orders.has(uid) and not disperse and not may_exit and not planner.is_reserved(uid):
			var response_field := _walk_cached(uid)
			var response := line_screen.response(state,uid,evaluator,response_field.get("dist",{}))
			if not response.is_empty():
				if response.hex==start or _apply_move(uid,response.hex,response_field.dist,response_field):
					line_screen.committed[uid] = response.target
					line_screen.planned[response.target]=state.turn
					var action := "侧翼反击" if line_screen.flanks.has(response.target) else "局部反击"
					if line_screen.followups.has(response.target):
						action="连续反击"
						field_front.pursuit[response.target]=1
					log_lines.append("%s %s 依托 %s 指向 %s" % [action,state.unit_name(uid),response.hex,response.target])
					if response.hex==start:
						continue
					return true
		if uid not in _staff_lead and field_front.active and not disperse and not may_exit and not field_front.exempt.has(uid) and not planner.is_reserved(uid) and planner.operations.relief_target(uid)=="":
			var chase_field := _walk_cached(uid)
			var gun := objective_attack.battery(state,side,uid,chase_field.get("dist",{}))
			if gun==start:
				continue
			if gun!="" and _apply_move(uid,gun,chase_field.dist,chase_field):
				log_lines.append("炮兵支援 %s → %s" % [state.unit_name(uid),gun])
				return true
			var attack := objective_attack.approach(state,side,uid,chase_field.get("dist",{}),occupied)
			if not attack.is_empty():
				if attack.hex==start:
					continue
				if _apply_move(uid,attack.hex,chase_field.dist,chase_field):
					if attack.hex==attack.target:
						log_lines.append("扩大突破 %s → %s" % [state.unit_name(uid),attack.hex])
					else:
						log_lines.append("主攻 %s 展开至 %s 指向 %s" % [state.unit_name(uid),attack.hex,attack.target])
					return true
			var bid := breakthrough.sweep if state.phase==GameState.Phase.EXPLOITATION else breakthrough.attack
			if bid.get("uid","")==uid and chase_field.get("dist",{}).has(bid.hex) and breakthrough.validate(state,side,bid):
				if _apply_move(uid,bid.hex,chase_field.dist,chase_field):
					if bid.has("cuts"):
						var label := "穿插断补" if not bid.cuts.is_empty() else "控制退路"
						log_lines.append("%s %s → %s，掩护阵地 %s" % [label,state.unit_name(uid),bid.hex,bid.base])
					else:
						log_lines.append("集中突破 %s → %s，依托 %s 进攻 %s" % [state.unit_name(uid),bid.hex,bid.base,bid.target])
					return true
			var chase := field_front.pursue(state,side,uid,chase_field.get("dist",{}),evaluator,occupied,
					ring.targets if ring.mode=="contain" else [])
			if not chase.is_empty() and (chase.hex==start or _apply_move(uid,chase.hex,chase_field.dist,chase_field)):
				field_front.pursuit[chase.target] = int(field_front.pursuit.get(chase.target,0))+1
				if chase.hex==start:
					continue
				log_lines.append("追击 %s 从 %s 接敌 %s" % [state.unit_name(uid),chase.hex,chase.target])
				return true
		var unit_targets: Array = evaluator.goal_hexes(uid)
		if unit_targets.is_empty():
			unit_targets = targets.filter(func(h):
				if not state.is_exit_hex(str(h)):
					return true
				return may_exit and str(state.exit_rule.get("side", "")) in ["", side])
		var goal := _best_goal(uid, start, unit_targets) if not unit_targets.is_empty() else ""
		var exploiting: bool = state.phase == GameState.Phase.EXPLOITATION and directive.get("advance",false) \
				and side=="allied" and state.profile.work_id=="it-never-snows" and directive.get("fid","")=="xxx_corps"
		var opening_exploit: bool = on_axis and scoped and directive.is_empty() and state.turn == 1 \
				and state.phase == GameState.Phase.EXPLOITATION and state.profile.unit_bound_by_xxx_boundary(state,uid)
		if not directive.is_empty():
			may_exit = false
			goal = Campaign.target(state,uid,directive,occupied)
		if exploiting or opening_exploit:
			var job := directive if exploiting else {"line":[],"targets":[]}
			var gaps: Dictionary = corridor.cuts if on_axis else directive.get("route",{})
			var next := Assault.exploit_goal(state,uid,job,gaps,occupied)
			if next != "":
				goal = next
		if not directive.is_empty() or opening_exploit:
			if goal == start and not disperse:
				continue
		if goal == "" and not disperse:
			continue
		var goal_d := HexGrid.distance(start, goal) if goal != "" else 0
		var unit: Dictionary = state.unit_state[uid]
		var leave_entry: bool = state.phase == GameState.Phase.MOVEMENT and goal_d > 1 \
			and int(unit.get("entry_turn", -1)) == state.turn and not unit.get("road_marched", false)
		# 断补单位允许往任意可达格挪回补给网（补给风险是老兵评分器的一等项）。
		var escape_oos: bool = bool(unit.get("oos", false)) and evaluator.supply_known() \
			and not evaluator.in_supply(start, uid)
		# 战役计划层预留：已达成目标的守备单位留在原地（超堆叠疏散/断补回网例外）。
		if directive.is_empty() and not scoped and planner != null and planner.is_reserved(uid) and not disperse and not escape_oos:
			continue
		var crossing := false
		# 整桥/跨格桥判控制要求“跨过整座桥”（FJ 4.0a）：途径带 route 的
		# 未达成胜利路径时，踩在桥面上就向另一端穿过去，而不是停在桥中。
		if not disperse and not escape_oos and evaluator != null:
			var cross_goal := ""
			for p in evaluator.victory.get("paths", []):
				if not (p is Dictionary) or str(p.get("side", "")) != side \
						or bool(p.get("met", false)) or not (p.get("route") is Array):
					continue
				var route: Array = p.get("route", [])
				if directive.has("axis_route") and directive.axis_route!=route:
					continue
				if route.size() < 2:
					continue
				var ridx := route.find(start)
				if ridx < 0:
					continue
				if state.profile != null and state.profile.has_method("ai_cross_goal"):
					cross_goal = str(state.profile.ai_cross_goal(state, uid, route))
				elif ridx == 0:
					cross_goal = str(route[route.size() - 1])
				elif ridx == route.size() - 1 or ridx > 0:
					cross_goal = str(route[0])
				break
			if cross_goal != "" and state.hexes.has(cross_goal):
				crossing = true
				goal = cross_goal
				goal_d = HexGrid.distance(start, goal)
		var field := _walk_cached(uid)
		var reach: Dictionary = field.get("dist", {})
		if reach.is_empty():
			continue
		if directive.is_empty() and not scoped and planner != null and not disperse and not escape_oos and not leave_entry:
			var post: String = planner.traffic.interdict(state, uid, start, reach, occupied)
			if post == start:
				continue
			if post != "" and _apply_move(uid, post, reach, field):
				log_lines.append("道路阻击 %s → %s" % [state.unit_name(uid), post])
				return true
		var historic_goal := ""
		if difficulty == "historical" and not scoped and directive.is_empty() and not disperse and not escape_oos \
				and not state.is_exit_hex(goal) and not crossing:
			var points: Array = planner.historical.targets(state,side,uid)
			historic_goal = _nearest(start,points)
			if historic_goal != "" and historic_goal != start:
				var distance := HexGrid.distance(start,historic_goal)
				if distance < 9000 and reach.keys().any(func(h):
					return state.hexes.has(h) and state.stack_room_at(h,side) > 0 and HexGrid.distance(h,historic_goal) < distance):
					goal = historic_goal
					goal_d = distance
		var start_pull: float = evaluator.target_pull_for(uid, start)
		var start_tw: float = evaluator.target_weight(start)
		var check_density: bool = front!=null and (state.profile.work_id!="it-never-snows" or (not crossing and not may_exit and not field_front.exempt.has(uid)))
		var pressure := front.pressure(state,uid,start,start) if check_density else 0.0
		var spread := pressure>=4.0 and not crossing and not state.is_exit_hex(goal)
		var unfold: bool = spread and pressure>=12.0 and int(occupied.get(start,0))>1
		var open_any: bool = disperse or escape_oos
		var stay_supplied: bool = (exploiting or opening_exploit) and not open_any \
				and evaluator.supply_known() and evaluator.in_supply(start,uid)
		var cands: Array = []
		for hx in reach:
			var h := str(hx)
			if h == start or not state.hexes.has(h):
				continue
			if field_front.active and not may_exit and not field_front.exempt.has(uid) and field_front.points.has(h) and int(occupied.get(h,0))>=1+int(state.is_enemy_zoc(h,side)) and not open_any:
				continue
			var is_exit_hit: bool = state.is_exit_hex(h)
			# 出图格只给符合出图任务的本方单位；其余人当作不可落脚格。
			if is_exit_hit and not may_exit:
				continue
			if stay_supplied and corridor.cuts.get(h) != "screen" and not evaluator.in_supply(h,uid):
				continue
			var d := HexGrid.distance(h, goal) if goal != "" else 0
			if not is_exit_hit:
				if not open_any:
					if goal == "":
						continue
					if d > goal_d or (d == goal_d and not leave_entry):
						if not spread or d>goal_d+(2 if unfold else 1) or (d>goal_d and pressure<12.0):
							continue
						if evaluator.in_supply(start,uid) and not evaluator.in_supply(h,uid):
							continue
			# 可经过满堆叠，不可停在满堆叠。格内有友军才需要查该格的特殊上限。
			var stack := int(occupied.get(h, 0))
			if stack > 0 and state.stack_room_at(h, side) <= 0:
				continue
			if staff_mission!=null and staff_mission.spec.has("axes") and not open_any:
				# 分进时优先占不同的封口位置，不在同一格堆满几个营。
				if stack>=2 or (stack>0 and not state.is_enemy_zoc(h,side) and h!=goal):
					continue
			var cost := float(reach[hx])
			var sc: float = evaluator.move_score(uid, start, h, stack, leave_entry, start_pull, start_tw)
			if check_density and not is_exit_hit:
				var risk := front.pressure(state,uid,start,h)
				if not open_any and not leave_entry and d>=goal_d and risk>=pressure:
					continue
				sc -= risk
				# 主动横向展开时，保住通补的退路比继续挤进同一格更重要。
				if spread and risk<pressure and stack==0 and evaluator.in_supply(h,uid):
					sc += minf(5.0,pressure-risk)
			if historic_goal != "" and goal == historic_goal and not is_exit_hit:
				sc += 2.5 * float(goal_d - d)
			if not directive.is_empty() and not is_exit_hit:
				if staff_mission!=null and staff_mission.spec.has("axes"):
					sc-=12.0*stack
				if not directive.get("flank",[]).is_empty():
					sc+=14.0*Mission.Axes.cover(state,uid,h,directive.flank)
				sc += float(goal_d - d) * (5.5 if directive.posture == "press" else 3.8)
				if h == goal:
					sc += 9.0
				if directive.posture == "hold" and state.is_enemy_zoc(h,side) and d > 1:
					sc -= 5.0
				if not directive.supplied and evaluator.supply_known() and evaluator.in_supply(h,uid):
					sc += 5.0
			if goal != "" and not disperse:
				var progress := goal_d-d
				if unfold and progress<0 and HexGrid.distance(h,start)<=2:
					progress = -1
				sc += float(progress) * GOAL_STEP_WEIGHT
			if escape_oos and evaluator.in_supply(h, uid):
				sc += 3.0
			cands.append({"hx": h, "score": sc, "cost": cost})
		if cands.is_empty():
			continue
		cands.sort_custom(func(a, b):
			var sa := float(a["score"])
			var sb := float(b["score"])
			if absf(sa - sb) > 1e-9:
				return sa > sb
			if float(a["cost"]) != float(b["cost"]):
				return float(a["cost"]) < float(b["cost"])
			return str(a["hx"]) < str(b["hx"]))
		# 前出单位本身可抵消敌控。用试走后的补给网比较前几处落点，避免按旧补给图否决封口。
		if directive.has("axis_route") and not open_any and Mission.Supply.judged(state,side) and Mission.Supply.supplied(state,side,uid):
			var protect: bool=staff_mission.supply_first()
			var safe:=[]
			for i in mini(5,cands.size()):
				var trial:=Mission.Supply.preview(state,uid,cands[i].hx)
				if protect:
					if Mission.Supply.preserves(state,trial,side,uid):safe.append(cands[i])
				elif Mission.Supply.supplied(trial,side,uid):
					if i>0:
						cands.push_front(cands.pop_at(i))
					break
			if protect:
				if safe.is_empty():continue
				cands.assign(safe)
		var pick := ""
		var pick_score := -INF
		var top_n := mini(cands.size(), ACE_LOOKAHEAD_TOP_K) if difficulty == "ace" else 1
		for i in top_n:
			var c: Dictionary = cands[i]
			var h := str(c["hx"])
			var sc := float(c["score"])
			if difficulty == "ace" and not _ace_budget_hit():
				# 2 拍前瞻：下一步走到这里后能打到的最优相邻目标。
				sc += evaluator.attack_potential_at(uid, h) * ACE_LOOKAHEAD_WEIGHT
				# 预备队：王牌不在本方控制的目标上随便抽走守备（留后手）。
				if start_tw > 0.0 and state.control_of(start) != state.other_side(side) \
						and evaluator.target_weight(h) <= 0.0:
					sc -= start_tw * ACE_RESERVE_BONUS
			if sc > pick_score:
				pick_score = sc
				pick = h
		if pick == "":
			continue
		# 不为了挪位而白走一步：留在原地更好就不动（超堆叠疏散/离开入场区/回补给除外）。
		if not disperse and not escape_oos and not leave_entry:
			var stay: float = evaluator.move_score(uid, start, start, int(occupied.get(start, 0)) - 1,
				false, start_pull, start_tw)
			stay -= pressure
			if pick_score <= stay + 0.05:
				continue
		if _apply_move(uid, pick, reach, field):
			if historic_goal != "" and goal == historic_goal:
				planner.historical.history.append({"type":"historical_move","turn":state.turn,
					"phase":state.phase_name(),"side":side,"unit":uid,"from":start,"to":pick,"target":goal})
			return true
		# 规则层拒绝时，记录该起落在本阶段不再重试同一候选会重复撞墙；
		# 直接把这一枚从队列跳过即可，下一次 step 会换下一枚。
	return false


# ------------------------------------------------------------------ 炮击 / 空袭
func _prepare_fire() -> void:
	var intent := {}
	for h in field_front.pursuit:
		if state.attackers_for(h,side).any(func(u):return u not in staff_reserved):
			intent[h] = 4.0
	var reserved := _combat_reserved()
	if planner != null:
		planner.ensure()
		reserved.append_array(planner.reserves.keys())
		for job in planner.corridor.orders.values():
			if job.role in ["assault","clear"]:
				intent[job.target] = 4.0
	if staff_campaign != null:
		staff_campaign.refresh(state)
		var ids: Array = unit_scope.keys() if not unit_scope.is_empty() else staff_campaign._own.keys()
		for h in state.enemy_hex_set(side):
			var weight := staff_campaign.weight(state,h,ids)
			if weight > 0:
				intent[h] = 4.0 * weight
	if ring.mode=="reduce" and ring.focus!="":
		intent[ring.focus]=9.0
	var focus := objective_attack.focus
	if field_front.active or (state.phase==GameState.Phase.BARRAGE and staff_campaign==null and unit_scope.is_empty()):
		if breakthrough.supported(state,side):
			intent[breakthrough.attack.target]=10.0
	if focus!="" and state.attackers_for(focus,side).any(func(u):return u not in staff_reserved):
		# 偏向未压制的主攻点，仍由作品决定炮击声明、每格上限和可用炮兵。
		if not state.visible_defenders(focus,side).any(func(u):return state.is_dg(u)):
			intent[focus] = 16.0
	for h in planner.staff_points:
		if not state.attackers_for(h,side).is_empty():
			intent[h] = 20.0
	_fire = Fire.prepare(state,side,intent,reserved,unit_scope)
	if ring.mode=="contain":
		for h in ring.targets:
			_fire.erase(h)


func _build_plan() -> void:
	evaluator.ensure()
	_prepare_fire()
	_plan = []
	_plan_phase = state.phase
	for raw_hx in state.enemy_hex_set(side):
		var h := str(raw_hx)
		if not state.hexes.has(h) or not bool(state.hexes[h].get("on_map", true)):
			continue
		var foes: Array = state.visible_defenders(h, side)
		if foes.is_empty():
			continue
		var d := state.estimated_defense(h)
		var sc: float = d + evaluator.target_weight(h) * 3.0 \
			+ evaluator.stack_value(foes) * 0.4 \
			+ evaluator.blocker_score(h) * 2.5
		sc += Fire.bonus(_fire,h)
		_plan.append({"hx": h, "d": sc})
	_plan.sort_custom(func(a, b):
		if float(a["d"]) != float(b["d"]):
			return float(a["d"]) > float(b["d"])
		return str(a["hx"]) < str(b["hx"]))


## 炮击目标随每发后的 DG/消灭重排：先压乱未 DG 的拦路堆叠，再补刀。
func _step_barrage() -> bool:
	_plan_phase = -1
	return super._step_barrage()


func _air_hex_score(h: String) -> float:
	var foes: Array = state.visible_defenders(h, side)
	var ground: Array = []
	for raw in foes:
		var u := str(raw)
		if state.unit_class(u) in ["ship", "leader", "marker"]:
			continue
		ground.append(u)
	if ground.is_empty():
		return -INF
	evaluator.ensure()
	# 对己方胜利路径/关键目标构成直接威胁的敌军格优先压制：桥头/接近路守军。
	var near := 9999
	for path in evaluator.victory.get("paths", []):
		if not (path is Dictionary) or str(path.get("side", "")) != side:
			continue
		for ph in path.get("hexes", []):
			var p := str(ph)
			if not state.hexes.has(p):
				continue
			var d := HexGrid.distance(h, p)
			if d < near:
				near = d
	var sv := 0.0
	for raw in ground:
		var u := str(raw)
		var uv: float = float(evaluator.unit_value(u))
		if state.unit_class(u) == "engineer" and near > 1:
			uv *= 0.5
		sv += uv
	# 空中弹幕按格内可压制单位价值与数量取分，不用地形防御倍率，
	# 避免工兵/城市守军的地形加成压过真正的桥头战斗堆叠。
	var sc: float = sv + evaluator.target_weight(h) * 2.0
	# 紧邻己方胜利路径/桥头的敌军堆叠按自身价值加权：大堆叠直接威胁桥头；
	# 单个弱守军（如桥面上的单车）加分有限，不抢高价值堆叠的架次。
	if near <= 1:
		sc += minf(8.0, sv * 0.35)
	elif near <= 4:
		sc += float(5 - near) * 0.8
	# 已 DG/已损失步的堆叠是补刀目标，空中弹幕收尾价值更高。
	var dg_n := 0
	var red_n := 0
	for raw in ground:
		var u := str(raw)
		var st: Dictionary = state.unit_state.get(u, {})
		if bool(st.get("dg", false)):
			dg_n += 1
		if state.is_step_lost(u):
			red_n += 1
	sc += float(dg_n) * 0.4 + float(red_n) * 0.25
	# 卡住我方入场/补给通道的敌军先炸：断补前先压制或清掉拦路单位。
	sc += evaluator.blocker_score(h) * 2.0 + Fire.bonus(_fire,h)
	return sc


func _step_air() -> bool:
	if state.air_remaining(side) <= 0:
		return false
	_prepare_fire()
	var targets: Array = state.air_targets(side)
	if targets.is_empty():
		return false
	var scored: Array = []
	for t in targets:
		var h := str(t)
		var key := "air:" + h
		if _tried.has(key):
			continue
		scored.append({"hx": h, "score": _air_hex_score(h)})
	if scored.is_empty():
		return false
	scored.sort_custom(func(a, b):
		if float(a["score"]) != float(b["score"]):
			return float(a["score"]) > float(b["score"])
		return str(a["hx"]) < str(b["hx"]))
	var hx := str(scored[0]["hx"])
	_tried["air:" + hx] = true
	var d: Dictionary = state.resolve_air_strike(side, hx)
	if bool(d.get("ok", false)):
		counts["air"] += 1
		log_lines.append("空袭 %s" % hx)
		return true
	return false


func _planned_air_target_pool() -> Array:
	_prepare_fire()
	return super._planned_air_target_pool()


func _air_target_hex() -> String:
	evaluator.ensure()
	_prepare_fire()
	var best := ""
	var best_score := -INF
	for hx in state.hexes:
		var h := str(hx)
		if state.enemy_units_at(h, side).is_empty():
			continue
		var sc := _air_hex_score(h)
		if sc > best_score:
			best_score = sc
			best = h
	return best


# ------------------------------------------------------------------ 空中流程答选
func _answer_air_pending(pending: Dictionary, mod) -> Dictionary:
	var owner := str(pending.get("side", ""))
	if owner != "" and owner != side:
		return {"acted": false, "waiting": true}
	var pick := ""
	match str(pending.get("type", "")):
		"aa":
			pick = _pick_aa_hex(pending)
		"terrainLoss":
			var units: Array = pending.get("units", [])
			pick = _pick_terrain_loss_unit(units)
		"scatter":
			var options: Array = pending.get("options", [])
			pick = _pick_drop_option(options)
	var r: Dictionary = mod.confirm_choice(pick)
	if not bool(r.get("ok", false)) and pick != "":
		r = mod.confirm_choice("")
	if not bool(r.get("ok", false)):
		return {"acted": false, "waiting": true}
	counts["air"] += 1
	return {"acted": true}


## 地形损失：先选已经掉过一步的/最不值钱的，保住满血主力（步数价值）。
func _pick_terrain_loss_unit(units: Array) -> String:
	if units.is_empty():
		return ""
	evaluator.ensure()
	var best := str(units[0])
	var best_score := -INF
	for u in units:
		var uid := str(u)
		var sc: float = -evaluator.step_value(uid)
		if state.is_step_lost(uid):
			sc += 100.0
		if sc > best_score:
			best_score = sc
			best = uid
	return best


## 飘散/空投修正落点：避敌、避 ZOC、保补给、靠近目标。
func _pick_drop_option(options: Array, uid := "") -> String:
	if options.is_empty():
		return ""
	evaluator.ensure()
	var best := ""
	var best_score := -INF
	for o in options:
		var h := str(o)
		if h == "" or not state.hexes.has(h):
			continue
		var sc: float = evaluator.target_pull(h) - evaluator.threat_at(h) * 0.5
		if difficulty == "historical":
			var point := _nearest(h,planner.historical.targets(state,side,uid))
			if point != "":
				sc += 4.0 / (1.0 + HexGrid.distance(h,point))
		if evaluator.is_zoc(h):
			sc -= 2.0
		if evaluator.supply_known() and not evaluator.in_supply(h):
			sc -= 2.5
		if sc > best_score:
			best_score = sc
			best = h
	return best if best != "" else str(options[0])


func _step_ins_airdrop() -> Dictionary:
	if state == null or state.phase != GameState.Phase.AIR_DROP:
		return {}
	if state.airdrop_mod == null:
		return {}
	var pending: Dictionary = state.airdrop_pending()
	if not pending.is_empty():
		var options: Array = pending.get("options", [])
		if options.is_empty():
			return {}
		var pick := _pick_drop_option(options,str(pending.get("uid","")))
		var fixed: Dictionary = state.airdrop_confirm_adjust(pick)
		if not bool(fixed.get("ok", false)) and pick != str(options[0]):
			pick = str(options[0])
			fixed = state.airdrop_confirm_adjust(pick)
		if bool(fixed.get("ok", false)):
			counts["air"] += 1
			log_lines.append("空降修正 %s → %s" % [
				state.unit_name(str(pending.get("uid", ""))), pick])
			return {"acted": true}
		return {}
	for row in state.airdrop_rows():
		for uid in row.get("units", []):
			var can: Dictionary = state.airdrop_can_drop(str(uid))
			if not bool(can.get("ok", false)):
				continue
			var res: Dictionary = state.airdrop_drop(str(uid))
			if bool(res.get("ok", false)):
				counts["air"] += 1
				log_lines.append("空降 %s" % state.unit_name(str(uid)))
				return {"acted": true}
	return {}


# ------------------------------------------------------------------ 增援落点
## 多格入口：用目标拉力 + 行军营（远离敌军且接公路）挑能容纳整组的入场格。
func _deploy_group(index: int) -> bool:
	var entries := state.reinforcement_entry_hexes(index)
	if entries.size() < 2:
		return false
	var ids: Array = state.due_reinforcements[index]["units"].map(func(u): return str(u["unitId"]))
	if ids.any(func(uid): return state.unit_state.has(uid) or not state.unit_defs.has(uid)):
		return false
	evaluator.ensure()
	var enemies: Array = state.enemy_hex_set(side).keys()
	var axis := []
	if difficulty == "historical" and not ids.is_empty():
		axis = planner.historical.targets(state,side,str(ids[0]))
	if ids.is_empty():
		return false
	var sites := []
	var options := {}
	var inbound: Dictionary = planner.corridor.expected_relief if planner.corridor.active else {}
	for hx in entries:
		var room := state.stack_room_at(hx,side)
		if not state.profile.in_play_area(hx) or room<=0:
			continue
		var legal := ids.filter(func(uid):return state.can_place_reinforcement(index,hx,uid).get("ok",false))
		if legal.is_empty():
			continue
		for uid in legal:
			options[uid] = int(options.get(uid,0))+1
		var sc: float = evaluator.target_pull(str(hx)) * 5.0 + evaluator.target_weight(str(hx)) * 2.0
		for uid in legal:
			if inbound.has(uid):
				sc += 10.0/(1.0+0.2*HexGrid.distance(hx,inbound[uid].target))
		if not axis.is_empty():
			var nearest := _nearest(hx,axis)
			if nearest != "":
				sc += 12.0 / (1.0 + 0.2 * HexGrid.distance(hx,nearest))
		sc -= float(state.stack_count(hx, side)) * 1.5
		var radius := state.profile.road_march_enemy_distance()
		if radius > 0:
			var near_enemy := false
			for e in enemies:
				var ehx := str(e)
				if HexGrid.distance(hx, ehx) <= radius:
					near_enemy = true
					break
			if near_enemy:
				sc -= 2.0
			else:
				for nb in HexGrid.neighbors(hx):
					if state.road_kind(hx, nb) in ["Road", "Track"]:
						sc += 2.0
						break
		sites.append({"hex":hx,"score":sc,"room":room,"legal":legal})
	if sites.is_empty():
		return false
	sites.sort_custom(func(a,b):return a.score>b.score)
	# 能整组入场时保持编制。否则先放入口选择最少的单位，每批落子后重读余量。
	for site in sites:
		if site.room>=ids.size() and site.legal.size()==ids.size():
			return state.place_reinforcement_units(index,site.hex,ids).get("ok",false)
	var priority := options.keys()
	priority.sort_custom(func(a,b):return options[a]<options[b])
	for site in sites:
		if priority[0] not in site.legal:
			continue
		var group := priority.filter(func(u):return u in site.legal).slice(0,site.room)
		return state.place_reinforcement_units(index,site.hex,group).get("ok",false)
	return false


# ------------------------------------------------------------------ 战斗 / 突袭
func _choose_advance_units(target_hx: String, attacker_ids: Array) -> Array:
	return super._choose_advance_units(target_hx,attacker_ids.filter(func(u):return not line_screen.posts.has(u) and not field_front.guards.has(u)))


func _combat_reserved() -> Array:
	var held := staff_reserved.duplicate()
	held.append_array(line_screen.posts.keys())
	held.append_array(fj_bridge.guards)
	if staff_campaign != null:
		for u in staff_campaign._own:
			var job := staff_campaign.task(u)
			if job.get("sector","") in ["engineering","interdict","bridge_guard"] or (job.get("sector","")=="road" and job.line.is_empty()):
				held.append(u)
	return held


func combat_choice() -> Dictionary:
	if fj_bridge.last and fj_bridge.secured:
		return {}
	evaluator.ensure()
	var held := _combat_reserved()
	var options := []
	var decisive_options := []
	var gains := secondary.band_targets(state,side,planner.victory) if field_front.active else {}
	for hx in state.enemy_hex_set(side):
		var h := str(hx)
		if _tried.has("combat:" + h) or (ring.mode=="contain" and h in ring.targets):
			continue
		var strongpoint := objective_attack.targets.has(h) or (ring.mode=="reduce" and h==ring.focus)
		# 守线单位可以从原地支援要点作战，战后推进仍排除它们。
		var ids: Array = _scope_ids(state.attackers_for(h, side)).filter(func(u):
			return u not in held or (strongpoint and line_screen.posts.has(u) and u not in staff_reserved and u not in fj_bridge.guards))
		if staff_mission!=null and staff_mission.spec.has("axes"):
			ids=ids.filter(func(u):return Mission.Axes.attack_allowed(state,staff_mission,u,h))
		if ids.is_empty():
			continue
		var p: Dictionary = state.forecast_combat(h, ids)
		if p.is_empty():
			continue
		var available := ids.duplicate()
		if side == "allied" and state.profile.work_id == "it-never-snows" and ids.size() > 1:
			ids = Assault.reserve_shared(state,h,ids,p)
			p = state.forecast_combat(h,ids)
		var col := int(p.get("column", -1)) + int(p.get("shift", 0))
		if col < COMBAT_MIN_COL:
			continue
		var decisive := fj_bridge.last and fj_bridge.decisive(state,h,_choose_advance_units(h,ids))
		if not decisive and h not in planner.emergency_hexes and objective_attack.risky(state,side,h,p,ids):
			continue
		var tw_c: float = evaluator.target_weight(h)
		if staff_mission!=null and staff_mission.spec.has("axes") and ids.any(func(u):return h in staff_mission.assignments[u].cells):
			tw_c+=5.0
		if staff_mission!=null and h==staff_mission.focus(state):
			tw_c+=4.0
		if staff_mission!=null and staff_mission.has("armor") and staff_mission.near(h):
			tw_c += 1.5
		if difficulty == "historical" and h in planner.historical.focus:
			tw_c += 2.0
		if staff_campaign != null:
			if col<5 and ids.all(func(u):return staff_campaign.task(u).get("defensive",false)):
				continue
			var priority := staff_campaign.weight(state,h,ids)
			if priority == 0.0 and ids.all(func(u):return not staff_campaign.task(u).is_empty()):
				continue
			tw_c += priority
		var blk: float = evaluator.blocker_score(h)
		var is_blocker: bool = blk > 0.5
		# 非目标格的低 odds 进攻只会白送步数：FJ 1:1 列在低骰仍是 A2，
		# 目标格（桥头/胜利路径/拦路敌）才允许 1:1 强攻，其余至少 2:1。
		if not decisive and tw_c <= 0.0 and not is_blocker and col < 3:
			continue
		var ex: Dictionary = evaluator.combat_expected(h, ids)
		decisive = decisive and float(ex.get("advance_chance",0.0))>0.0
		var sc := 0.0
		if ex.is_empty():
			sc = float(col) + tw_c * COMBAT_OBJECTIVE_WEIGHT + blk * 0.9
		else:
			var ev := float(ex.get("ev", 0.0))
			if not decisive and tw_c <= 0.0 and not is_blocker and ev <= 0.0:
				continue
			sc = ev + tw_c * COMBAT_OBJECTIVE_WEIGHT + blk * 0.9
			if difficulty == "ace":
				if ev <= 0.0 and not decisive:
					# 终局能翻盘的夺桥战允许承担损失。
					continue
				sc += tw_c * ACE_OBJECTIVE_BONUS
		if gains.has(h) and float(ex.get("ev",0.0))>0 and float(ex.get("advance_chance",0.0))>0 \
				and not _choose_advance_units(h,ids).is_empty():
			sc += 3.0*float(ex.advance_chance)
		if h==breakthrough.attack.get("target","") and field_front.active and col>=4 and float(ex.get("ev",0.0))>0.0 \
				and breakthrough.supported(state,side) and breakthrough.attack.uid in ids:
			sc+=3.0
		if h==ring.focus and col>=4 and float(ex.get("ev",0.0))>0.0:
			sc+=2.5
		if h==planner.opponent.get("hex","") and float(ex.get("ev",0.0))>0.0:
			sc+=2.0
		if h==objective_attack.focus and float(ex.get("ev",0.0))>0.0:
			sc+=3.0
		if field_front.pursuit.has(h) and float(ex.get("ev",0.0))>0.0:
			sc += 2.0
		if col>=4 and float(ex.get("ev",0.0))>0.0:
			sc += float(line_screen.counters.get(h,0.0))
		options.append({"h": h, "ids": ids, "score": sc, "ex": ex, "weight": tw_c,
			"modifier": p.get("roll_modifier", 0), "available":available})
		if decisive:
			decisive_options.append(options.back())
	if not decisive_options.is_empty():
		options = decisive_options
	return CombatOrder.new().choose(state, side, evaluator, options, _choose_advance_units,
		_ace_budget_hit if difficulty == "ace" else Callable())


func _step_combat() -> bool:
	var choice := combat_choice()
	if choice.is_empty():
		return false
	var best := str(choice.h)
	var best_ids: Array = choice.ids
	_tried["combat:" + best] = true
	# 宣攻后按实际防御补兵，保留另一战预定的部队。
	var held := _combat_reserved()
	held.append_array(choice.get("follow_ids",[]))
	best_ids = _declared_force(best,best_ids,held)
	var d: Dictionary = state.roll_combat(best, best_ids) if defer_moves \
		else _resolve_ai_combat(best, best_ids)
	if bool(d.get("ok", false)):
		if defer_moves:
			pending_combat = d
		counts["combat"] += 1
		if field_front.active and (best==objective_attack.focus or (best==breakthrough.attack.get("target","") \
				and breakthrough.attack.uid in best_ids)):
			breakthrough.fought=best
		if field_front.active and (line_screen.planned.has(best) or line_screen.counters.has(best)):
			line_screen.battles[best]=state.turn
		if choice.has("follow"):
			log_lines.append("战斗顺序 %s → %s，预计撤退折损变化 %+.2f 步，留给后战 %d 枚" % [
				best, choice.follow, choice.extra_steps, choice.reserved_attackers])
		log_lines.append("战斗 %s %s" % [best, str(d.get("result", ""))])
		return true
	return false


func _step_overrun() -> bool:
	evaluator.ensure()
	if staff_mission!=null and (staff_mission.prepare(self) or staff_mission.deploy(self)):
		return true
	if fj_bridge.last and fj_bridge.secured:
		return false
	var rescue := fj_bridge.rescue(state,_walk_cached,staff_reserved)
	if not rescue.is_empty():
		var field := _walk_cached(rescue.uid)
		if _apply_move(rescue.uid,rescue.dest,field.dist,field):
			log_lines.append("%s %s → %s" % ["隔岸阻断" if rescue.block else "完整过桥",state.unit_name(rescue.uid),rescue.dest])
			return true
	var held := _combat_reserved()
	held.append_array(field_front.guards.keys())
	held.append_array(front_sectors.orders.keys())
	held.append_array(ring.orders.keys())
	var repair := field_front.repair(state,side,_walk_cached,held+planner.reserves.keys())
	if not repair.is_empty():
		var route := _walk_cached(repair.uid)
		if _apply_move(repair.uid,repair.dest,route.dist,route):
			field_front.guards[repair.uid] = repair.dest
			log_lines.append("恢复补给 %s → %s" % [state.unit_name(repair.uid),repair.dest])
			return true
	var bid := breakthrough.sweep if state.phase==GameState.Phase.EXPLOITATION else breakthrough.attack
	if not bid.is_empty():
		held.append_array([bid.uid,bid.anchor])
	held.append_array(secondary.orders.keys())
	held.append_array(defense.orders.keys())
	# 合击分队已经按两个方向展开，避免其中一支提前单独突袭。
	for u in line_screen.orders:
		if line_screen.orders[u].has("partner") or line_screen.orders[u].has("flank_of") or line_screen.orders[u].has("origin"):
			held.append(u)
	var best_uid := ""
	var best_hex := ""
	var best_score := -INF
	for uid in state.unit_state:
		var u := str(uid)
		if state.unit_side(u) != side or not state.is_alive(u):
			continue
		if not is_in_scope(u) or u in held:
			continue
		for hx in _overrun_options(u):
			var h := str(hx)
			if ring.mode=="contain" and h in ring.targets:
				continue
			if staff_campaign != null and not staff_campaign.task(u).is_empty() and staff_campaign.weight(state,h,[u]) == 0:
				continue
			var key := "ov:%s:%s" % [u, h]
			if _tried.has(key):
				continue
			var force := state.overrun_attackers(u,h)
			if force.is_empty() or force.any(func(x):return not is_in_scope(x) or x in held):
				continue
			if staff_mission!=null and staff_mission.spec.has("axes") and force.any(func(x):return not Mission.Axes.attack_allowed(state,staff_mission,x,h)):
				continue
			var p: Dictionary = state.forecast_combat(h, force, true)
			if p.is_empty() or int(p.get("column", -1)) + int(p.get("shift", 0)) < OVERRUN_MIN_COL:
				continue
			var ex: Dictionary = evaluator.combat_expected(h, force, true)
			var sc := 0.0
			if ex.is_empty():
				sc = float(int(p.get("column", -1)) + int(p.get("shift", 0)))
			else:
				sc = float(ex.get("ev", 0.0))
				if difficulty == "ace" and sc <= 0.0:
					continue
			sc += evaluator.target_weight(h) * OVERRUN_OBJECTIVE_WEIGHT
			if staff_mission!=null and h==staff_mission.focus(state):
				sc += 6.0
			if staff_mission!=null and force.any(func(x):return state.is_armor(x)):
				if staff_mission.near(h) and staff_mission.has("armor"):
					sc += 7.0
				elif staff_mission.has("breakthrough"):
					sc += 3.0
			if staff_campaign != null:
				sc += staff_campaign.weight(state,h,force) * OVERRUN_OBJECTIVE_WEIGHT
			# 按当前可见压制状态重排，不能把火力计划当作命中结果。
			if state.visible_defenders(h,side).any(func(v):return state.is_dg(v)):
				sc += 1.0
			if _committed.get(u,"") == h:
				sc += 3.0
			sc += evaluator.blocker_score(h) * 0.6
			if difficulty == "ace":
				sc += evaluator.target_weight(h) * ACE_OBJECTIVE_BONUS
			if sc > best_score:
				best_score = sc
				best_uid = u
				best_hex = h
	if best_uid == "":
		return staff_mission!=null and staff_mission.stage_armor(self,held,OVERRUN_MIN_COL)
	_tried["ov:%s:%s" % [best_uid, best_hex]] = true
	var d: Dictionary = state.resolve_overrun(best_uid, best_hex, defer_moves)
	if bool(d.get("ok", false)):
		if defer_moves:
			pending_combat = d
		counts["overrun"] += 1
		log_lines.append("突袭 %s" % best_hex)
		return true
	return false
