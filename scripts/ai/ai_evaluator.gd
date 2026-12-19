class_name AiEvaluator
extends RefCounted

## P2 评分器（见 docs/PVE-AI-方案-2026-12-15.md 第五、七节）。
##
## 只读 GameState 与作品简报 profile.ai_brief(state, side)：不结算、不改状态、
## 不掷骰子、不消耗 state.rng。所有缓存按 state.state_revision（外加回合号）
## 失效，大图（INS 全图 11006 格）一次重建只做 O(敌我单位 × 6) 的邻格统计。
##
## 评估项：
##   - 目标价值：作品简报 targets（控制格/桥/VP 点）+ 在场敌军位置
##   - 补给风险：state.supply_map(side)（未判定/未就绪时为空表，不罚）
##   - 威胁图：复用 state.is_enemy_zoc() + 敌军相邻印刷火力
##   - 步数价值：unit_value()/step_value()（两步单位、炮兵加权）
##   - 战斗期望：preview_combat() + CRT 全骰点分布（2d6）期望值

## 目标价值权重（归一化后：简报格权重就是它自己的 VP/目标分）。
const ENEMY_TARGET_WEIGHT := 3.0
const W_TARGET_PULL := 5.0
const W_TARGET_PULL_STEP := 4.0
const W_TARGET_HOLD := 5.0
const W_TARGET_STAY := 2.0
const W_OOS := 9.0
const W_EZOC := 2.2
const W_THREAT := 0.45
const W_STACK := 1.2
const W_EXIT := 4.0
## 期望值里“击退”与“挺进/占点”的折算比例（启发式，不参与规则结算）。
const RETREAT_VALUE := 0.35
const ATTACKER_RETREAT_VALUE := 0.30
const ADVANCE_VALUE := 0.6

var state: GameState
var side := ""
var enemy_side := ""
var difficulty := "veteran"
var brief: Dictionary = {}
var brief_source := "none"

var _rev := -999999
var _turn := -999999
var _objective_w: Dictionary = {}
var _target_w: Dictionary = {}
var _targets: Array = []
var _supply: Dictionary = {}
var _supply_ok := false
var _zoc: Dictionary = {}
var _threat: Dictionary = {}
var _enemy_adj: Dictionary = {}
var _enemy_hexes: Dictionary = {}
var _enemy_on_map: Array = []
var _values: Dictionary = {}
var _step_values: Dictionary = {}
var _pull_cache: Dictionary = {}
var _prefer_exit := false


func setup(p_state: GameState, p_side: String, p_difficulty := "veteran") -> void:
	state = p_state
	side = p_side
	difficulty = p_difficulty
	enemy_side = p_state.other_side(p_side) if p_state != null else ""
	_rev = -999999
	_turn = -999999
	_values.clear()
	_step_values.clear()
	ensure()


## 每次决策前调用：状态版本或回合变了才重建缓存。
func ensure() -> void:
	if state == null:
		return
	var rev := state.state_revision
	if rev == _rev and state.turn == _turn:
		return
	_rev = rev
	_turn = state.turn
	_valueless_clear()
	_reload_brief()
	_rebuild()


## 外部动作（移动/结算）后强制下一次 ensure() 重建；比等 state_revision 变化更稳。
func invalidate() -> void:
	_rev = -999999
	_turn = -999999


func _valueless_clear() -> void:
	_values.clear()
	_step_values.clear()
	_zoc.clear()
	_threat.clear()
	_enemy_adj.clear()
	_enemy_hexes.clear()
	_enemy_on_map.clear()


func _reload_brief() -> void:
	brief = {}
	brief_source = "none"
	_prefer_exit = false
	if state.profile != null and state.profile.has_method("ai_brief"):
		var b = state.profile.ai_brief(state, side)
		if b is Dictionary and not (b as Dictionary).is_empty():
			brief = b
			brief_source = "ai_brief"
	_prefer_exit = bool(brief.get("prefer_exit", false))
	if not brief.has("targets") or not (brief.get("targets") is Array):
		brief["targets"] = _fallback_targets()


## 没有作品简报时的通用兜底：剧本 victory.locations 里的目标格（各作通用形状）。
func _fallback_targets() -> Array:
	var out: Array = []
	var victory = state.scenario.get("victory", {})
	if victory is Dictionary:
		for loc in victory.get("locations", []):
			if not (loc is Dictionary):
				continue
			var w := maxf(1.0, float(loc.get("vp", 1)))
			for hx in loc.get("hexes", []):
				if state.hexes.has(hx):
					out.append({"hex": str(hx), "weight": w})
	if out.is_empty() and state.profile != null and state.profile.has_method("vp_map_hexes"):
		# 作品自己摊平的胜利点图（INS 的 control_ring/control_hexes）；纯通用钩子探测。
		for hx in state.profile.vp_map_hexes(state):
			if state.hexes.has(str(hx)):
				out.append({"hex": str(hx), "weight": 1.0})
	return out


func _rebuild() -> void:
	_objective_w.clear()
	_target_w.clear()
	_targets.clear()
	_pull_cache.clear()
	var raw_targets: Array = brief.get("targets", [])
	for item in raw_targets:
		if not (item is Dictionary):
			continue
		var hx := str(item.get("hex", ""))
		if hx == "" or not (state.hexes.has(hx) or state.is_exit_hex(hx)):
			continue
		var w := float(item.get("weight", 1.0))
		if w <= 0.0:
			w = 1.0
		if _objective_w.has(hx):
			w = maxf(float(_objective_w[hx]), w)
		_objective_w[hx] = w
	for hx in _objective_w:
		_target_w[hx] = float(_objective_w[hx])
		_targets.append({"hex": hx, "weight": float(_objective_w[hx])})
	# 在场敌军也是“可接触目标”，但只在 target_pull 里用，不当作作品目标价值。
	var seen_enemy := {}
	for uid in state.unit_state:
		var u := str(uid)
		if not state.is_alive(u) or state.unit_side(u) != enemy_side:
			continue
		var hx := str(state.unit_state[u].get("hex", ""))
		if hx == "" or state.is_exit_hex(hx) or not state.hexes.has(hx):
			continue
		if not bool(state.hexes[hx].get("on_map", true)):
			continue
		_enemy_hexes[hx] = true
		_enemy_on_map.append(u)
		seen_enemy[hx] = true
	for hx in seen_enemy:
		if _target_w.has(hx):
			_target_w[hx] = float(_target_w[hx]) + ENEMY_TARGET_WEIGHT
		else:
			_target_w[hx] = ENEMY_TARGET_WEIGHT
		_targets.append({"hex": hx, "weight": ENEMY_TARGET_WEIGHT})
	_targets.sort_custom(func(a, b):
		if float(a["weight"]) != float(b["weight"]):
			return float(a["weight"]) > float(b["weight"])
		return str(a["hex"]) < str(b["hex"]))
	# 威胁图：每枚能进攻的敌军把印刷攻击力摊到它的相邻格。
	for uid in _enemy_on_map:
		var u := str(uid)
		if state.is_artillery(u):
			continue
		if state.profile != null and state.profile.has_method("unit_may_attack") \
				and not state.profile.unit_may_attack(state, u):
			continue
		var atk := float(state.printed_attack(u))
		if atk <= 0.0:
			atk = 1.0
		var ehx := str(state.unit_state[u].get("hex", ""))
		for nb in HexGrid.neighbors(ehx):
			var n := str(nb)
			if not state.hexes.has(n) or state.is_exit_hex(n):
				continue
			_threat[n] = float(_threat.get(n, 0.0)) + atk
			if not _enemy_adj.has(n):
				_enemy_adj[n] = []
			(_enemy_adj[n] as Array).append(u)
	# 补给可达图由核心/作品缓存（src 的 supply_map 已按版本缓存）。
	var sm = state.supply_map(side)
	if sm is Dictionary:
		_supply = sm
	else:
		_supply = {}
	_supply_ok = not _supply.is_empty()


# ------------------------------------------------------------------ 目标
func target_weight(hx: String) -> float:
	ensure()
	return float(_objective_w.get(hx, 0.0))


## 目标+敌军的距离拉力：格越靠近高价值目标/敌军，分数越高。
func target_pull(hx: String) -> float:
	ensure()
	if hx == "":
		return 0.0
	if _pull_cache.has(hx):
		return float(_pull_cache[hx])
	var best := 0.0
	for t in _targets:
		var d := HexGrid.distance(hx, str(t["hex"]))
		if d >= 9000:
			continue
		var v := float(t["weight"]) / (1.0 + float(d))
		if v > best:
			best = v
	_pull_cache[hx] = best
	return best


func target_hexes() -> Array:
	ensure()
	var out: Array = []
	for t in _targets:
		var hx := str(t["hex"])
		if state.hexes.has(hx) and not state.is_exit_hex(hx):
			out.append(hx)
	return out


func nearest_target_distance(hx: String) -> int:
	ensure()
	var best := 9999
	for t in _targets:
		var d := HexGrid.distance(hx, str(t["hex"]))
		if d < best:
			best = d
	return best


# ------------------------------------------------------------------ 补给 / 威胁
func supply_known() -> bool:
	ensure()
	return _supply_ok


func in_supply(hx: String) -> bool:
	ensure()
	if not _supply_ok:
		return true
	if state.is_exit_hex(hx):
		return true
	return _supply.has(hx)


func threat_at(hx: String) -> float:
	ensure()
	return float(_threat.get(hx, 0.0))


func enemy_adjacent(hx: String) -> Array:
	ensure()
	return _enemy_adj.get(hx, [])


func is_zoc(hx: String) -> bool:
	ensure()
	if _zoc.has(hx):
		return bool(_zoc[hx])
	var v: bool = state.is_enemy_zoc(hx, side)
	_zoc[hx] = v
	return v


# ------------------------------------------------------------------ 单位价值
func unit_value(uid: String) -> float:
	ensure()
	if _values.has(uid):
		return float(_values[uid])
	if not state.unit_defs.has(uid):
		_values[uid] = 0.0
		return 0.0
	var steps := maxi(1, state.unit_steps(uid))
	var atk := float(state.printed_attack(uid))
	var dfn := float(state.printed_defense(uid))
	var mov := float(state.printed_movement(uid))
	var v := atk * 1.0 + dfn * 0.9 + mov * 0.12 + float(steps) * 2.0
	if state.is_artillery(uid):
		v += float(state.base_barrage(uid)) * 0.6 + 1.0
	var rem := state.loss_capacity(uid)
	if steps >= 2 and rem <= 1:
		# 已掉一步的两步单位只剩一步价值，别当满血主力用。
		v *= 0.72
	_values[uid] = v
	return v


func stack_value(ids: Array) -> float:
	var v := 0.0
	for uid in ids:
		v += unit_value(str(uid))
	return v


## 一点步损的折算价值（用于期望值里比较攻守双方损失）。
func step_value(uid: String) -> float:
	ensure()
	if _step_values.has(uid):
		return float(_step_values[uid])
	var cap := maxi(1, state.loss_capacity(uid))
	var v := unit_value(uid) / float(cap)
	_step_values[uid] = v
	return v


# ------------------------------------------------------------------ 移动评分
## 单格落点评分（越高越好）。只读；合法性仍由 walk_field / move_unit 决定。
## `start_pull` / `start_tw` 由调用方按起点预算一次，避免逐格重算。
func move_score(uid: String, start: String, hx: String, own_count: int,
		leave_entry := false, start_pull := -1.0, start_tw := -1.0) -> float:
	ensure()
	var sp := start_pull if start_pull >= 0.0 else target_pull(start)
	var stw := start_tw if start_tw >= 0.0 else target_weight(start)
	var pull := target_pull(hx)
	var tw := target_weight(hx)
	var score := pull * W_TARGET_PULL
	# 推进奖励：比起点更接近目标再加一档；远离目标只保留距离拉力本身。
	if pull > sp:
		score += (pull - sp) * W_TARGET_PULL_STEP
	# 停在/进入本方想守的高价值格（控制格或未丢的目标格）。
	if tw > 0.0 and state.control_of(hx) != enemy_side:
		score += tw * W_TARGET_HOLD
	if tw > 0.0 and hx == start and tw > stw:
		score += tw * W_TARGET_STAY
	if leave_entry and tw <= 0.0:
		score += 0.5
	# 补给风险：从有补给走进断补格才罚（已断补单位不重复惊慌）。
	if _supply_ok and not in_supply(hx) and in_supply(start):
		score -= W_OOS
	# 敌方 ZOC 与相邻反击力：步数价值越高的单位越不该送进炮口。
	if is_zoc(hx):
		score -= W_EZOC
	var th := threat_at(hx)
	score -= th * W_THREAT
	if th > 0.0:
		score -= th * (unit_value(uid) / 10.0) * 0.10
	# 落点友军数量：只在超堆叠疏散时当罚分（其他地方由候选过滤决定）。
	if own_count > 0:
		score -= float(own_count) * W_STACK
	# 离图格：只有作品简报明确 prefer_exit 且规则允许本方时才加权。
	if state.is_exit_hex(hx):
		var allowed := str(state.exit_rule.get("side", "")) in ["", side]
		if allowed and _prefer_exit:
			score += W_EXIT
		elif not allowed:
			score -= 999.0
	return score


## 王牌前瞻：从 uid 站到 hx 后，下一战斗阶段能打出的最佳相邻一档的收益估算。
## 只用印刷攻防 + CRT 列（attack_column 纯数值，不结算、不掷骰），
## 多单位合攻的精确值仍留给真正的 preview_combat()。
func attack_potential_at(uid: String, hx: String) -> float:
	ensure()
	var atk := float(state.printed_attack(uid))
	if atk <= 0.0:
		return 0.0
	var best := 0.0
	for e in enemy_adjacent(hx):
		var eu := str(e)
		var ehx := str(state.unit_state.get(eu, {}).get("hex", ""))
		if ehx == "":
			continue
		var def := state.defense_strength(ehx)
		var col: Dictionary = state.attack_column(atk, def)
		if bool(col.get("auto", false)):
			continue
		var idx := int(col.get("index", -1)) + state.defender_shift(ehx)
		if idx < 2:
			continue
		var pot := 2.0 + target_weight(ehx) * 2.0 + unit_value(eu) * 0.25
		if pot > best:
			best = pot
	return best


# ------------------------------------------------------------------ 战斗期望
## 用 preview_combat() 的列/修正 + CRT 2d6 全分布算期望净收益。
## ev > 0 表示这次进攻长期划算；win 是守方被迫后退/吃退的概率。
## 只在有完整 CRT 数据时给出 ev；否则返回空字典由调用方退回列高比较。
func combat_expected(target_hx: String, attacker_ids: Array, is_overrun := false) -> Dictionary:
	ensure()
	var p: Dictionary = state.preview_combat(target_hx, attacker_ids, is_overrun)
	if p.is_empty():
		return {}
	if not (state.crt is Dictionary):
		return {}
	var cols: Array = state.crt.get("columns", [])
	var rows: Array = state.crt.get("rows", [])
	if cols.is_empty() or rows.is_empty():
		return {}
	var index := int(p.get("column", -1)) + int(p.get("shift", 0))
	var auto := bool(p.get("auto", false))
	if not auto:
		index = clampi(index, -1, maxi(0, cols.size() - 2))
		if index < 0:
			auto = true
	var col_key := str(cols[index + 1]) if index >= 0 else ""
	var modifier := 0 if auto else int(p.get("roll_modifier", 0))
	var alternate := bool(p.get("alternate", false))
	var atk_step := 0.0
	for uid in attacker_ids:
		atk_step += step_value(str(uid))
	var def_ids: Array = state.enemy_units_at(target_hx, side)
	var def_step := 0.0
	var def_full := 0.0
	for uid in def_ids:
		def_step += step_value(str(uid))
		def_full += unit_value(str(uid))
	var tw := target_weight(target_hx)
	var ev := 0.0
	var win := 0.0
	var dice_weights := [1, 2, 3, 4, 5, 6, 5, 4, 3, 2, 1]
	if auto:
		# 赔率低于表底或没有攻击力：表定自动 A1（攻方掉一步）。
		ev -= atk_step
	elif col_key != "":
		for si in 11:
			var sum_num := si + 2
			var ri := clampi(sum_num - 2 + modifier, 0, rows.size() - 1)
			var row = rows[ri]
			if not (row is Dictionary):
				continue
			var result := str((row as Dictionary).get(col_key, "-"))
			var parsed: Dictionary = state.parse_combat_result(result, alternate)
			var w := float(dice_weights[si]) / 36.0
			var def_loss := int(parsed.get("def_loss", 0))
			var def_retreat := int(parsed.get("def_retreat", 0))
			var atk_loss := int(parsed.get("atk_loss", 0))
			var atk_retreat := int(parsed.get("atk_retreat", 0))
			var one := -float(atk_loss) * atk_step
			if atk_retreat > 0:
				one -= atk_step * ATTACKER_RETREAT_VALUE * float(atk_retreat)
			one += float(def_loss) * def_step
			if def_retreat > 0 and not def_ids.is_empty():
				one += def_full * RETREAT_VALUE + tw * ADVANCE_VALUE
				win += w
			ev += w * one
	return {
		"ev": ev,
		"win": win,
		"column": int(p.get("column", -1)),
		"col": index,
		"shift": int(p.get("shift", 0)),
		"auto": auto,
		"odds": str(p.get("odds", "")),
	}