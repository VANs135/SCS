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

const COMBAT_MIN_COL := 2          # 与 SimpleAI 一致：至少 1:1 列
const OVERRUN_MIN_COL := 4         # 与 SimpleAI 一致：突袭门槛
const ACE_DECISION_BUDGET_MS := 140
const ACE_LOOKAHEAD_TOP_K := 8
const ACE_LOOKAHEAD_WEIGHT := 1.0
const ACE_OBJECTIVE_BONUS := 0.8
const ACE_RESERVE_BONUS := 0.35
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


func setup(p_state: GameState, p_side: String) -> void:
	super.setup(p_state, p_side)
	evaluator = AiEvaluatorScript.new()
	evaluator.setup(p_state, p_side, difficulty)


func set_difficulty(p_difficulty: String) -> void:
	difficulty = p_difficulty
	if evaluator != null:
		evaluator.difficulty = p_difficulty


func begin_half_turn() -> void:
	super.begin_half_turn()
	_field_cache.clear()
	_field_rev = -999999
	_field_phase = -1
	ace_fallbacks = 0


func step() -> Dictionary:
	_ace_t0_ms = Time.get_ticks_msec()
	_ace_hit = false
	if evaluator != null:
		evaluator.ensure()
	var r: Dictionary = super.step()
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
func _move_targets() -> Array:
	var targets: Array = super._move_targets()
	if targets.is_empty() and evaluator != null:
		targets = evaluator.target_hexes()
	return targets


func _step_move() -> bool:
	evaluator.ensure()
	var targets: Array = _move_targets()
	if _queue_phase != state.phase:
		_build_queue(targets)
	var occupied := {}
	for id in state.unit_state:
		if state.unit_side(id) == side and state.is_alive(id):
			var pos := str(state.unit_state[id].get("hex", ""))
			if pos != "":
				occupied[pos] = int(occupied.get(pos, 0)) + 1
	while _queue_idx < _queue.size():
		var uid := str(_queue[_queue_idx])
		_queue_idx += 1
		if not state.is_alive(uid) or state.unit_side(uid) != side or state.is_exited(uid):
			continue
		var start := str(state.unit_state[uid].get("hex", ""))
		if start == "":
			continue
		var disperse: bool = int(occupied.get(start, 0)) > 1 and state.stack_room_at(start, side, [uid]) == 0
		var goal := _nearest(start, targets) if not targets.is_empty() else ""
		if goal == "" and not disperse:
			continue
		var goal_d := HexGrid.distance(start, goal) if goal != "" else 0
		var unit: Dictionary = state.unit_state[uid]
		var leave_entry: bool = state.phase == GameState.Phase.MOVEMENT and goal_d > 1 \
			and int(unit.get("entry_turn", -1)) == state.turn and not unit.get("road_marched", false)
		# 断补单位允许往任意可达格挪回补给网（补给风险是老兵评分器的一等项）。
		var escape_oos: bool = bool(unit.get("oos", false)) and evaluator.supply_known() \
			and not evaluator.in_supply(start)
		var field := _walk_cached(uid)
		var reach: Dictionary = field.get("dist", {})
		if reach.is_empty():
			continue
		var start_pull: float = evaluator.target_pull(start)
		var start_tw: float = evaluator.target_weight(start)
		var open_any: bool = disperse or escape_oos
		var cands: Array = []
		for hx in reach:
			var h := str(hx)
			if h == start or not state.hexes.has(h):
				continue
			# 虚拟出口也可能在另一方的搜索范围内，不能把它当作普通落脚格。
			if state.is_exit_hex(h) and str(state.exit_rule.get("side", "")) not in ["", side]:
				continue
			var d := HexGrid.distance(h, goal) if goal != "" else 0
			if not open_any:
				if goal == "":
					continue
				if d > goal_d or (d == goal_d and not leave_entry):
					continue
			# 可经过满堆叠，不可停在满堆叠。格内有友军才需要查该格的特殊上限。
			var stack := int(occupied.get(h, 0))
			if stack > 0 and state.stack_room_at(h, side) <= 0:
				continue
			var cost := float(reach[hx])
			var sc: float = evaluator.move_score(uid, start, h, stack, leave_entry, start_pull, start_tw)
			if goal != "" and not disperse:
				sc += float(goal_d - d) * GOAL_STEP_WEIGHT
			if escape_oos and evaluator.in_supply(h):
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
			if pick_score <= stay + 0.05:
				continue
		# 有棋盘时把这一步交给外壳：先播逐格动画，再真正落状态。
		if defer_moves:
			pending_move = {"uid": uid, "to": pick}
			counts["move"] += 1
			return true
		if state.move_unit(uid, pick, reach, field):
			counts["move"] += 1
			return true
		# 规则层拒绝时，记录该起落在本阶段不再重试同一候选会重复撞墙；
		# 直接把这一枚从队列跳过即可，下一次 step 会换下一枚。
	return false


# ------------------------------------------------------------------ 炮击 / 空袭
func _build_plan() -> void:
	evaluator.ensure()
	_plan = []
	_plan_phase = state.phase
	for hx in state.hexes:
		var h := str(hx)
		if not bool(state.hexes[hx].get("on_map", true)):
			continue
		var foes: Array = state.enemy_units_at(h, side)
		if foes.is_empty():
			continue
		var d := state.defense_strength(h)
		var sc: float = d + evaluator.target_weight(h) * 3.0 + evaluator.stack_value(foes) * 0.4
		_plan.append({"hx": h, "d": sc})
	_plan.sort_custom(func(a, b):
		if float(a["d"]) != float(b["d"]):
			return float(a["d"]) > float(b["d"])
		return str(a["hx"]) < str(b["hx"]))


func _air_hex_score(h: String) -> float:
	var foes: Array = state.enemy_units_at(h, side)
	if foes.is_empty():
		return -INF
	return state.defense_strength(h) + evaluator.target_weight(h) * 2.0 + evaluator.stack_value(foes) * 0.35


func _step_air() -> bool:
	if state.air_remaining(side) <= 0:
		return false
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


func _air_target_hex() -> String:
	evaluator.ensure()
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
func _pick_drop_option(options: Array) -> String:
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
		var pick := _pick_drop_option(options)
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
	var best := ""
	var best_score := -INF
	for hx in entries:
		if not state.profile.in_play_area(hx) or state.stack_room_at(hx, side) < ids.size():
			continue
		if not ids.all(func(uid): return state.can_place_reinforcement(index, hx, uid).get("ok", false)):
			continue
		var sc: float = evaluator.target_pull(str(hx)) * 5.0 + evaluator.target_weight(str(hx)) * 2.0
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
		if sc > best_score:
			best_score = sc
			best = hx
	return best != "" and bool(state.place_reinforcement_units(index, best, ids).get("ok", false))


# ------------------------------------------------------------------ 战斗 / 突袭
func _step_combat() -> bool:
	evaluator.ensure()
	var best := ""
	var best_score := -INF
	var best_ids: Array = []
	for hx in state.hexes:
		var h := str(hx)
		if state.enemy_units_at(h, side).is_empty():
			continue
		if _tried.has("combat:" + h):
			continue
		var ids: Array = state.attackers_for(h, side)
		if ids.is_empty():
			continue
		var p: Dictionary = state.preview_combat(h, ids)
		if p.is_empty():
			continue
		var col := int(p.get("column", -1)) + int(p.get("shift", 0))
		if col < COMBAT_MIN_COL:
			continue
		var ex: Dictionary = evaluator.combat_expected(h, ids)
		var sc := 0.0
		if ex.is_empty():
			sc = float(col) + evaluator.target_weight(h) * 0.5
		else:
			var ev := float(ex.get("ev", 0.0))
			sc = ev + evaluator.target_weight(h) * 0.5
			if difficulty == "ace":
				if ev <= 0.0:
					# 王牌不做负期望的进攻。
					continue
				sc += evaluator.target_weight(h) * ACE_OBJECTIVE_BONUS
		if sc > best_score:
			best_score = sc
			best = h
			best_ids = ids
	if best == "":
		return false
	_tried["combat:" + best] = true
	var d: Dictionary = state.roll_combat(best, best_ids) if defer_moves \
		else state.resolve_combat(best, best_ids)
	if bool(d.get("ok", false)):
		if defer_moves:
			pending_combat = d
		counts["combat"] += 1
		log_lines.append("战斗 %s %s" % [best, str(d.get("result", ""))])
		return true
	return false


func _step_overrun() -> bool:
	evaluator.ensure()
	var best_uid := ""
	var best_hex := ""
	var best_score := -INF
	for uid in state.unit_state:
		var u := str(uid)
		if state.unit_side(u) != side or not state.is_alive(u):
			continue
		for hx in state.overrun_targets_for(u):
			var h := str(hx)
			var key := "ov:%s:%s" % [u, h]
			if _tried.has(key):
				continue
			var p: Dictionary = state.preview_combat(h, [u], true)
			if p.is_empty() or int(p.get("column", -1)) + int(p.get("shift", 0)) < OVERRUN_MIN_COL:
				continue
			var ex: Dictionary = evaluator.combat_expected(h, [u], true)
			var sc := 0.0
			if ex.is_empty():
				sc = float(int(p.get("column", -1)) + int(p.get("shift", 0)))
			else:
				sc = float(ex.get("ev", 0.0))
				if difficulty == "ace" and sc <= 0.0:
					continue
			sc += evaluator.target_weight(h) * (ACE_OBJECTIVE_BONUS if difficulty == "ace" else 0.5)
			if sc > best_score:
				best_score = sc
				best_uid = u
				best_hex = h
	if best_uid == "":
		return false
	_tried["ov:%s:%s" % [best_uid, best_hex]] = true
	var d: Dictionary = state.resolve_overrun(best_uid, best_hex, defer_moves)
	if bool(d.get("ok", false)):
		if defer_moves:
			pending_combat = d
		counts["overrun"] += 1
		log_lines.append("突袭 %s" % best_hex)
		return true
	return false