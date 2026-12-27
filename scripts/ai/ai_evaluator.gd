class_name AiEvaluator
extends RefCounted

const FrontSupply = preload("res://scripts/ai/ai_front_supply.gd")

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
##   - 战斗期望：forecast_combat() + CRT 全骰点分布（2d6）期望值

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
## 新 AI 方案（SCS-AI-战役意图与判胜对照）：作品判胜对照结果。
var victory: Dictionary = {}
var victory_source := "none"
var urgency := 1.0
var _path_w: Dictionary = {}

var _rev := -999999
var _turn := -999999
var _objective_w: Dictionary = {}
var _brief_w: Dictionary = {}
var _goal_w: Dictionary = {}
## 己方已达成、但还需要守住的胜利路径（桥/控制环等）：未达成目标清空后转为守备目标。
var _hold_w: Dictionary = {}
var _has_victory_paths := false
var _target_w: Dictionary = {}
var _targets: Array = []
var _supply: Dictionary = {}
var _unit_supply: Dictionary = {}
var _phase := -1
var _losses := -1
var _exits := -1
var _supply_ok := false
var _zoc: Dictionary = {}
var _threat: Dictionary = {}
var _enemy_adj: Dictionary = {}
var _enemy_hexes: Dictionary = {}
var _enemy_on_map: Array = []
var _ally_pos: Dictionary = {}
var _entry_hexes: Dictionary = {}
var _blocker_cache: Dictionary = {}
var _values: Dictionary = {}
var _step_values: Dictionary = {}
var _pull_cache: Dictionary = {}
var _pull_no_exit_cache: Dictionary = {}
var _prefer_exit := false
## 战役计划层（三档共用）：目标/守备权重、紧急补给、预留守备与最晚时点。
var planner = null
var _seal_scores: Dictionary = {}
var _seal_rev := -999999
var _seal_phase := -1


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


func set_planner(p_planner) -> void:
	planner = p_planner
	invalidate()


## 每次决策前调用：状态版本或回合变了才重建缓存。
func ensure() -> void:
	if state == null:
		return
	var rev := state.state_revision
	if rev == _rev and state.turn == _turn and state.phase == _phase \
			and state.eliminated.size() == _losses and state.exit_log.size() == _exits:
		return
	_rev = rev
	_turn = state.turn
	_phase = state.phase
	_losses = state.eliminated.size()
	_exits = state.exit_log.size()
	_valueless_clear()
	_reload_brief()
	_rebuild()


## 外部动作（移动/结算）后强制下一次 ensure() 重建；比等 state_revision 变化更稳。
func invalidate() -> void:
	_rev = -999999
	_turn = -999999


func _valueless_clear() -> void:
	_unit_supply.clear()
	_values.clear()
	_step_values.clear()
	_zoc.clear()
	_threat.clear()
	_enemy_adj.clear()
	_enemy_hexes.clear()
	_enemy_on_map.clear()
	_ally_pos.clear()
	_entry_hexes.clear()
	_blocker_cache.clear()


func _reload_brief() -> void:
	brief = {}
	brief_source = "none"
	_prefer_exit = false
	if planner != null:
		planner.ensure()
		if planner.brief is Dictionary and not (planner.brief as Dictionary).is_empty():
			brief = planner.brief.duplicate(true)
			brief_source = "ai_brief"
		victory = planner.victory.duplicate(true) if planner.victory is Dictionary else {}
		victory_source = "ai_victory" if not victory.is_empty() else "none"
		if not brief.has("targets") or not (brief.get("targets") is Array):
			brief["targets"] = _fallback_targets()
		_prefer_exit = bool(brief.get("prefer_exit", false))
		if planner.exit_goal_reached():
			_prefer_exit = false
		urgency = 1.0
		var rem0 := int(victory.get("remaining_turns", 99))
		urgency = 1.6 if rem0 <= 2 else (1.25 if rem0 <= 4 else 1.0)
		return
	if state.profile != null and state.profile.has_method("ai_brief"):
		var b = state.profile.ai_brief(state, side)
		if b is Dictionary and not (b as Dictionary).is_empty():
			brief = b
			brief_source = "ai_brief"
	_prefer_exit = bool(brief.get("prefer_exit", false))
	if not brief.has("targets") or not (brief.get("targets") is Array):
		brief["targets"] = _fallback_targets()
	victory = {}
	victory_source = "none"
	urgency = 1.0
	if state.profile != null and state.profile.has_method("ai_victory"):
		var v = state.profile.ai_victory(state, side)
		if v is Dictionary and not (v as Dictionary).is_empty():
			victory = v
			victory_source = "ai_victory"
			var rem := int(victory.get("remaining_turns", 99))
			urgency = 1.6 if rem <= 2 else (1.25 if rem <= 4 else 1.0)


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
	_brief_w.clear()
	_goal_w.clear()
	_hold_w.clear()
	_has_victory_paths = false
	_target_w.clear()
	_targets.clear()
	_pull_cache.clear()
	_pull_no_exit_cache.clear()
	_path_w.clear()
	_seal_scores.clear()
	_seal_rev = -999999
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
		_brief_w[hx] = w
	# 判胜对照路径：未达成的胜利路径格按档位权重 × 紧迫度并入目标表；
	# 己方要守的对方路径仍是要点（权重略低，避免盲目送头）。
	for path in victory.get("paths", []):
		if not (path is Dictionary):
			continue
		var path_side := str(path.get("side", ""))
		var met := bool(path.get("met", false))
		var mult := 1.0 if path_side == side else 0.8
		if not met and path_side == side:
			mult *= urgency
		var dl := int(path.get("deadline_turn", 0))
		if dl > 0 and int(state.turn) >= dl:
			mult *= 1.3
		var pw := maxf(0.5, float(path.get("weight", 1.0))) * mult
		for hx in path.get("hexes", []):
			var h := str(hx)
			if h == "" or not (state.hexes.has(h) or state.is_exit_hex(h)):
				continue
			_has_victory_paths = true
			_path_w[h] = maxf(float(_path_w.get(h, 0.0)), pw)
			_objective_w[h] = maxf(float(_objective_w.get(h, 0.0)), pw)
			# 行军目标只用战役目标/胜利路径格；敌占格只作为 target_pull 的近距拉力，
			# 不再抢占“最近目标”让整支队伍去追散兵。
			# 己方已达成的路径不再吸引行军；对方路径即使对方已达成也保留为争夺/固守要点。
			if path_side == side and met:
				# 已达成的己方目标不再与未达成目标抢路；全部未达成目标清空后转为守备目标。
				_hold_w[h] = maxf(float(_hold_w.get(h, 0.0)), pw * 0.7)
				continue
			_goal_w[h] = maxf(float(_goal_w.get(h, 0.0)), pw)
	# 战役计划层：并入主计划/备选/对手路径的推进与守备权重（含 5.8 紧急恢复）。
	if planner != null:
		planner.ensure()
		var pg: Dictionary = planner.goal_weights()
		var ph: Dictionary = planner.hold_weights()
		# 紧急乘数已经乘进 planner 的目标/守备权重，这里不再叠加第二次，避免约 6× 过冲。
		for hx in pg:
			var h2 := str(hx)
			if h2 == "" or not (state.hexes.has(h2) or state.is_exit_hex(h2)):
				continue
			var w2 := float(pg[hx])
			_has_victory_paths = true
			_objective_w[h2] = maxf(float(_objective_w.get(h2, 0.0)), w2)
			_goal_w[h2] = maxf(float(_goal_w.get(h2, 0.0)), w2)
			_path_w[h2] = maxf(float(_path_w.get(h2, 0.0)), w2)
		for hx in ph:
			var h3 := str(hx)
			if h3 == "" or not state.hexes.has(h3) or state.is_exit_hex(h3):
				continue
			var wh := float(ph[hx])
			_has_victory_paths = true
			_objective_w[h3] = maxf(float(_objective_w.get(h3, 0.0)), wh)
			if not _goal_w.has(h3):
				_hold_w[h3] = maxf(float(_hold_w.get(h3, 0.0)), wh)
	for hx in _objective_w:
		_target_w[hx] = float(_objective_w[hx])
		_targets.append({"hex": hx, "weight": float(_objective_w[hx])})
	# 在场敌军也是“可接触目标”，但只在 target_pull 里用，不当作作品目标价值。
	var seen_enemy := {}
	var contacts := state.observed_enemies(side)
	for uid in contacts:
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
		var atk := float(state.printed_attack(u)) * (1.0 + 0.5 * (int(contacts[uid])-1))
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
	# 拦路判定用的“我方前哨”：在场友军格 + 本方入场区。只记位置，不参与结算。
	_ally_pos.clear()
	for uid in state.unit_state:
		var au := str(uid)
		if not state.is_alive(au) or state.unit_side(au) != side:
			continue
		var ahx := str(state.unit_state[au].get("hex", ""))
		if ahx != "" and state.hexes.has(ahx):
			_ally_pos[ahx] = true
	_entry_hexes.clear()
	if state.entry_areas is Dictionary:
		for letter in state.entry_areas:
			var area: Dictionary = state.entry_areas[letter] if state.entry_areas[letter] is Dictionary else {}
			if str(area.get("side", "")) != side:
				continue
			var area_hexes: Array = state.entry_area_hexes(str(letter)) \
				if state.has_method("entry_area_hexes") else area.get("hexes", [])
			for raw_hx in area_hexes:
				var eh := str(raw_hx)
				if eh != "" and state.hexes.has(eh):
					_entry_hexes[eh] = true
	# 补给可达图由核心/作品缓存（src 的 supply_map 已按版本缓存）。
	var sm = state.profile.ai_supply_map(state, side) if state.profile != null \
		and state.profile.has_method("ai_supply_map") else state.supply_map(side)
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


## 某 unit 能不能把“出图”当真：只有 brief 开了 prefer_exit 且该单位命中
## exit_filters（师别/名称/装甲）时才算；无过滤条件则本方可离图单位都算。
func unit_may_exit(uid: String) -> bool:
	ensure()
	if not _prefer_exit:
		return false
	if planner != null and planner.exit_goal_reached():
		return false
	if not state.is_alive(uid) or state.is_exited(uid):
		return false
	if str(state.exit_rule.get("side", "")) not in ["", side]:
		return false
	# 这里只决定 AI 是否主动撤出，规则层仍允许其他合法单位离图。
	if planner != null and planner.corridor.active:
		return planner.corridor.required.has(uid)
	var filters: Array = brief.get("exit_filters", [])
	if filters.is_empty():
		return true
	if not state.unit_defs.has(uid):
		return false
	var ud: Dictionary = state.unit_def(uid)
	var ud_name := str(ud.get("name", ""))
	for f in filters:
		if not (f is Dictionary):
			continue
		if bool(f.get("armor_only", false)) and str(ud.get("type", "")) != "armor":
			continue
		var divs: Array = f.get("divisions", [])
		if not divs.is_empty() and not divs.has(str(ud.get("division", ""))):
			continue
		var names: Array = f.get("name_match", [])
		if not names.is_empty():
			var hit := false
			for n in names:
				if ud_name.find(str(n)) >= 0:
					hit = true
					break
			if not hit:
				continue
		return true
	return false


## 目标拉力（区分单位）：不会离图的单位不把出图格当作目标拉力，
## 免得没出图任务的守军被整条北缘吸走；会离图的单位照常计入。
func target_pull_for(uid: String, hx: String) -> float:
	ensure()
	if hx == "":
		return 0.0
	if unit_may_exit(uid) or not _no_exit_targets():
		return target_pull(hx)
	if _pull_no_exit_cache.has(hx):
		return float(_pull_no_exit_cache[hx])
	var best := 0.0
	for t in _targets:
		var th := str(t["hex"])
		if state.is_exit_hex(th):
			continue
		var d := HexGrid.distance(hx, th)
		if d >= 9000:
			continue
		var v := float(t["weight"]) / (1.0 + float(d))
		if v > best:
			best = v
	_pull_no_exit_cache[hx] = best
	return best


func _no_exit_targets() -> bool:
	for t in _targets:
		if state.is_exit_hex(str(t["hex"])):
			return true
	return false


# ------------------------------------------------------------------ 判胜对照 / 增援
func remaining_turns() -> int:
	ensure()
	return int(victory.get("remaining_turns", 99))


func band_rank(score: float) -> int:
	var bands: Array = victory.get("bands", [])
	if bands.is_empty():
		return 0
	for i in range(bands.size()):
		var b = bands[i]
		if b is Dictionary and score >= float(b.get("min", -9999)) and score <= float(b.get("max", 9999)):
			return i
	return 0 if score < float((bands[0] as Dictionary).get("min", 0)) else bands.size() - 1


func current_band() -> String:
	var bands: Array = victory.get("bands", [])
	if bands.is_empty():
		return ""
	var idx := band_rank(float(victory.get("score", 0)))
	if idx >= 0 and idx < bands.size():
		return str((bands[idx] as Dictionary).get("text", ""))
	return ""


## 有代价增援（FJ 5.2/5.3、INS 5.11）：扣分后掉档就放弃；不掉档才投入。
## 返回 {accept, reason}，供 TacticalAI 的增援步骤记录与决定。
func optional_reinforcement_decision(group: Dictionary) -> Dictionary:
	ensure()
	var cost := int(group.get("vpCost", 0))
	if cost <= 0:
		return {"accept": true, "reason": "无 VP 代价"}
	if victory.is_empty() or (victory.get("bands", []) as Array).is_empty():
		return {"accept": true, "reason": "无判胜档位数据"}
	var score := float(victory.get("score", 0))
	var before := band_rank(score)
	var after := band_rank(score - float(cost))
	if after >= before:
		return {"accept": true, "reason": "扣 %d 分后仍在该档（%s）" % [cost, current_band()]}
	return {"accept": false, "reason": "扣 %d 分会从「%s」掉到「%s」" % [
		cost, current_band(), str(((victory.get("bands", []) as Array)[after] as Dictionary).get("text", ""))]}


## 一行计划摘要（复盘/顶栏日志用）。
func plan_summary() -> String:
	ensure()
	if victory.is_empty():
		return "无判胜数据"
	var paths: Array = victory.get("paths", [])
	var open := 0
	for p in paths:
		if p is Dictionary and str(p.get("side", "")) == side and not bool(p.get("met", false)):
			open += 1
	var text := "余 %d 回合" % remaining_turns()
	var b := current_band()
	if b != "":
		text += " · %s" % b
	if open > 0:
		text += " · 待达 %d 项" % open
	if planner != null:
		var ps: String = str(planner.summary())
		if ps != "" and ps != "无战役计划":
			text += " · " + ps
	return text


func target_hexes() -> Array:
	ensure()
	var out: Array = []
	var exit_side := str(state.exit_rule.get("side", ""))
	for t in _targets:
		var hx := str(t["hex"])
		if not state.hexes.has(hx):
			continue
		if state.is_exit_hex(hx):
			if not _prefer_exit or exit_side not in ["", side]:
				continue
		out.append(hx)
	return out


## 单枚单位的行军目标格：优先用判胜对照里的战役目标/胜利路径（排除已达成的
## 己方路径），没有战役路径时才用作品简报目标。出图格只给符合编成条件的单位。
## 已达成但需守住的胜利路径格（供战后推进等场景判断守备点）。
func hold_hexes() -> Array:
	ensure()
	return _hold_w.keys()


func goal_hexes(uid := "") -> Array:
	ensure()
	var out: Array = []
	var src: Dictionary = _goal_w
	if src.is_empty() and not _hold_w.is_empty():
		src = _hold_w
	elif src.is_empty() and not _has_victory_paths:
		src = _brief_w
	var exit_side := str(state.exit_rule.get("side", ""))
	for hx in src:
		var h := str(hx)
		if h == "" or not (state.hexes.has(h) or state.is_exit_hex(h)):
			continue
		if state.is_exit_hex(h):
			if exit_side not in ["", side]:
				continue
			if uid != "" and not unit_may_exit(uid):
				continue
		out.append(h)
	if planner != null and uid != "":
		var relief: String = planner.operations.relief_target(uid)
		if relief != "" and _hold_w.has(relief) and relief not in out:
			out.append(relief)
	return out


## 进攻性行军评分：按目标权重与距离挑“该去的那个目标”，并降低已经被友军
## 占住的己控目标（控制环/多格目标由此自动铺开，不会全堆在同一格）。
func goal_priority(uid: String, from_hx: String, to_hx: String) -> float:
	ensure()
	if from_hx == "" or to_hx == "":
		return -INF
	var is_exit: bool = state.is_exit_hex(to_hx)
	if is_exit:
		if not unit_may_exit(uid):
			return -INF
	elif not (_goal_w.has(to_hx) or _hold_w.has(to_hx) \
			or (not _has_victory_paths and _brief_w.has(to_hx))):
		# 己方胜利路径已全部达成且没有可守目标时 _goal_w 为空，调用方会退回
		# 最近敌军/VP 格。这些兜底目标不在 _goal_w 里，不能一律判 -INF。
		if not (_has_victory_paths and _goal_w.is_empty() and _hold_w.is_empty()):
			return -INF
	var d := HexGrid.distance(from_hx, to_hx)
	if d >= 9000:
		return -INF
	var w: float = target_weight(to_hx)
	if w <= 0.0:
		w = 1.0
	var sc := w / (1.0 + float(d))
	if not is_exit and _goal_w.is_empty() and _hold_w.has(to_hx):
		# 守备模式：按该格受到的相邻敌军威胁与当前驻军余量重新加权，
		# 优先把兵力补到受威胁且空格/单薄的目标格，满堆目标不再吸引援兵。
		var threat := threat_at(to_hx)
		var stack := state.stack_count(to_hx, side)
		var room := state.stack_room_at(to_hx, side)
		sc *= 1.0 + minf(threat, 12.0) * 0.35
		if not state.enemy_units_at(to_hx, side).is_empty():
			sc *= 1.4
		if room <= 0:
			sc *= 0.45
		elif stack <= 1:
			sc *= 1.5
		if stack <= 0:
			sc *= 1.25
	elif not is_exit and state.control_of(to_hx) == side \
			and state.enemy_units_at(to_hx, side).is_empty() \
			and state.stack_count(to_hx, side) > 0:
		sc *= 0.2
	if planner != null and not is_exit:
		sc *= planner.operations.preference(uid, to_hx)
	return sc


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


func in_supply(hx: String, uid := "") -> bool:
	ensure()
	if state.is_exit_hex(hx):
		return true
	if uid != "" and state.profile != null and state.profile.has_unit_supply_override():
		if not _unit_supply.has(uid):
			if not FrontSupply.judged(state,side):
				return true
			_unit_supply[uid] = FrontSupply.trace(state,side,uid)
		return _unit_supply[uid].has(hx)
	return not _supply_ok or _supply.has(hx)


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


## 拦路敌军分：敌军 ZOC 压住我方入场区/在场友军附近的道路，或卡在补给边界上。
## 越高越该优先压制/清除（炮击、空袭、战斗、突袭共用）；无前线上下文时返回 0。
func blocker_score(hx: String) -> float:
	ensure()
	if _blocker_cache.has(hx):
		return float(_blocker_cache[hx])
	var score := 0.0
	if hx == "" or not state.hexes.has(hx) or state.enemy_units_at(hx, side).is_empty():
		_blocker_cache[hx] = 0.0
		return 0.0
	var force_d := 99
	for h in _ally_pos:
		var d := HexGrid.distance(hx, str(h))
		if d < force_d:
			force_d = d
	var entry_d := 99
	for h in _entry_hexes:
		var d2 := HexGrid.distance(hx, str(h))
		if d2 < entry_d:
			entry_d = d2
	if force_d > 8 and entry_d > 8:
		_blocker_cache[hx] = 0.0
		return 0.0
	var on_road := _hex_on_road(hx)
	var road_n := 1 if on_road else 0
	for nb in HexGrid.neighbors(hx):
		if state.hexes.has(nb) and _hex_on_road(str(nb)):
			road_n += 1
	var pressure := 0.0
	if road_n > 0:
		pressure += minf(4.0, float(road_n))
		if on_road:
			pressure += 0.8
	if _supply_ok:
		var sd := _supply_distance(hx)
		if sd <= 1:
			pressure += 2.0
		elif sd == 2:
			pressure += 1.2
	if road_n == 0:
		pressure *= 0.55
	# 入场区优先：后续增援从入场区接道路/补给，靠入场区近的拦路者权重最高；
	# 在场友军邻近提供次级权重（空军/空投场附近的道路守军也要顾及）。
	var entry_w := 1.0 + (maxf(0.0, float(8 - entry_d)) * 0.35 if not _entry_hexes.is_empty() else 0.0)
	var force_w := 1.0 + (maxf(0.0, float(8 - force_d)) * 0.15 if not _ally_pos.is_empty() else 0.0)
	score = pressure * entry_w * force_w
	# DG 单位不再投射 ZOC：已压乱的拦路堆叠只留补刀价值，把火力让给仍卡路口的敌格。
	var foes: Array = state.visible_defenders(hx, side)
	var all_dg := not foes.is_empty()
	for raw_u in foes:
		if not bool(state.unit_state.get(str(raw_u), {}).get("dg", false)):
			all_dg = false
			break
	if all_dg:
		score *= 0.2
	if planner != null and planner.corridor.active and planner.corridor.roads.has(hx):
		var info: Dictionary = planner.corridor.roads[hx]
		if info.action == "bypass":
			# 主干补给仍通，不为偏僻的次要阻击点牵走主力。仍保留火力压制价值。
			score *= 0.45
		elif info.action == "clear":
			score += float(info.value) * 0.35
	if planner != null and planner.corridor.cuts.get(hx, "") == "clear":
		# 炮火先压制仍投射 ZOC 的拦路者，地面战斗要拔掉仍实占道路的单位。
		score += 1.5 if state.phase in [GameState.Phase.BARRAGE, GameState.Phase.PRE_BARRAGE] else 6.0
	# 5.8 类紧急恢复补给：拦路敌军（掐断目标补给的那几格）优先级显著提高。
	if planner != null and planner.is_emergency():
		score *= 1.0 + (float(planner.supply_priority_mult()) - 1.0) * 0.5
	_blocker_cache[hx] = score
	return score


func _hex_on_road(hx: String) -> bool:
	var h: Dictionary = state.hexes.get(hx, {})
	if int(h.get("road_end", 0)) > 0:
		return true
	if not (h.get("road_nb", []) as Array).is_empty():
		return true
	var hs = h.get("hexsides", {})
	if hs is Dictionary:
		for k in hs:
			if "road" in str(hs[k]):
				return true
	return false


func _supply_distance(hx: String) -> int:
	if not _supply_ok:
		return 99
	if _supply.has(hx):
		return 0
	for nb in HexGrid.neighbors(hx):
		if _supply.has(nb):
			return 1
	for nb in HexGrid.neighbors(hx):
		for nb2 in HexGrid.neighbors(nb):
			if _supply.has(nb2):
				return 2
	return 3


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
	var sp := start_pull if start_pull >= 0.0 else target_pull_for(uid, start)
	var stw := start_tw if start_tw >= 0.0 else target_weight(start)
	var pull := target_pull_for(uid, hx)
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
	if not in_supply(hx, uid) and in_supply(start, uid):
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
	# 离图格：只有作品简报明确 prefer_exit、规则允许本方且该单位命中出图
	# 编成条件时才加权；其余人踩进去纯属白送。
	if state.is_exit_hex(hx):
		if unit_may_exit(uid):
			score += W_EXIT
		else:
			score -= 999.0
	# 战斗顺序（新文档 §六）：站到高价值目标守军的合法退路上，提高“封住退路”的价值。
	if _goal_w.has(hx):
		_ensure_seal_scores()
		if _seal_scores.has(hx):
			score += float(_seal_scores[hx]) * 3.0
	return score


func _ensure_seal_scores() -> void:
	if _seal_rev == state.state_revision and _seal_phase == state.phase:
		return
	_seal_rev = state.state_revision
	_seal_phase = state.phase
	_seal_scores.clear()
	if _goal_w.is_empty():
		return
	for raw in _enemy_on_map:
		var eu := str(raw)
		var ehx := str(state.unit_state.get(eu, {}).get("hex", ""))
		if ehx == "" or state.is_exit_hex(ehx) or not state.hexes.has(ehx):
			continue
		# 敌军占据目标格或紧邻目标格时，其退路才影响关键目标夺控。
		var best_w := float(_goal_w.get(ehx, 0.0))
		for nb in HexGrid.neighbors(ehx):
			var n := str(nb)
			if _goal_w.has(n):
				best_w = maxf(best_w, float(_goal_w[n]))
		if best_w <= 0.0:
			continue
		var opts: Array = state.retreat_next_hexes(eu, ehx)
		# 只剩一个或没有合法退路：已经是死地/半死地，不再重复给封路加分。
		if opts.size() <= 1:
			continue
		var gain := best_w * 0.5 + unit_value(eu) * 0.15
		for d in opts:
			var dh := str(d)
			if not state.hexes.has(dh) or state.is_exit_hex(dh):
				continue
			_seal_scores[dh] = float(_seal_scores.get(dh, 0.0)) + gain


## 单格能封住多少关键目标守军的退路（只读估算，不掷骰）。
func seal_setup_score(hx: String) -> float:
	ensure()
	if _goal_w.is_empty():
		return 0.0
	_ensure_seal_scores()
	return float(_seal_scores.get(hx, 0.0))


## 战斗顺序建议：关键目标守军还有退路、且不赶最后夺控时点时，先封退路再主攻；
## 反之（最后回合/本回合必须夺控）主攻优先，不用侧翼折损换封路。
func seal_decision(target_hx: String, attacker_ids: Array) -> Dictionary:
	ensure()
	var ex: Dictionary = combat_expected(target_hx, attacker_ids)
	if ex.is_empty():
		return {"seal_first": false, "reason": "无战斗期望数据"}
	var esc := int(ex.get("escapes", 0))
	if esc <= 0:
		return {"seal_first": false, "escapes": 0, "reason": "守军已无合法退路"}
	if target_weight(target_hx) <= 0.0:
		return {"seal_first": false, "escapes": esc, "reason": "非关键目标，主攻优先"}
	var dl := 0
	for path in victory.get("paths", []):
		if not (path is Dictionary) or str(path.get("side", "")) != side or bool(path.get("met", false)):
			continue
		if (path.get("hexes", []) as Array).has(target_hx):
			var d := int(path.get("deadline_turn", 0))
			if d > 0 and (dl == 0 or d < dl):
				dl = d
	if dl > 0 and int(state.turn) >= dl:
		return {"seal_first": false, "escapes": esc, "deadline": dl,
			"reason": "本回合是夺控最晚时点，额外折损会耽误夺控，主攻优先"}
	if remaining_turns() <= 1:
		return {"seal_first": false, "escapes": esc,
			"reason": "最后回合必须直接夺控，主攻优先"}
	return {"seal_first": true, "escapes": esc, "deadline": dl,
		"reason": "关键目标守军尚有 %d 条退路，先封退路再主攻" % esc}


## 王牌前瞻：从 uid 站到 hx 后，下一战斗阶段能打出的最佳相邻一档的收益估算。
## 只用印刷攻防 + CRT 列（attack_column 纯数值，不结算、不掷骰），
## 多单位合攻的精确值仍留给真正的 forecast_combat()。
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
		var def := state.estimated_defense(ehx)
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
## 按 8.0 的首损和轮流减损规则估算整组承担的累计价值。与默认结算一样，
## 在合法候选中先选印刷战力最高者；玩家主动选择同档单位时实际损失可能不同。
func combat_loss_values(ids: Array, kind: String, count: int) -> Array:
	var values := [0.0]
	var assigned := {}
	for i in count:
		var legal := state.loss_candidates(ids, kind, assigned)
		if legal.is_empty():
			break
		var pick := str(legal[0])
		for u in legal:
			if state._loss_rank(u, kind) > state._loss_rank(pick, kind):
				pick = u
		assigned[pick] = int(assigned.get(pick, 0)) + 1
		values.append(float(values.back()) + step_value(pick))
	return values


## 用 forecast_combat() 的列/修正 + CRT 2d6 全分布算期望净收益。
## ev > 0 表示这次进攻长期划算；win 是守方被迫后退/吃退的概率。
## 只在有完整 CRT 数据时给出 ev；否则返回空字典由调用方退回列高比较。
func combat_expected(target_hx: String, attacker_ids: Array, is_overrun := false) -> Dictionary:
	ensure()
	var p: Dictionary = state.forecast_combat(target_hx, attacker_ids, is_overrun)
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
	var def_ids: Array = state.visible_defenders(target_hx, side)
	var unknown := maxi(0, state.stack_count(target_hx, enemy_side)-1)
	var atk_cost := combat_loss_values(attacker_ids, "attack", 1)
	var def_cost := combat_loss_values(def_ids, "defense", 1)
	var atk_step := float(atk_cost.back())
	var def_step := float(def_cost.back())
	var def_full := 0.0
	var capacity := unknown
	var mobile := state.combat_retreat_units(def_ids)
	var can_fall_back := not state.combat_retreat_units(attacker_ids).is_empty()
	var retreat_cases := {}
	var advance_chance := 0.0
	for uid in def_ids:
		def_full += unit_value(str(uid))
		capacity += state.loss_capacity(uid)
	def_full += unknown * def_step
	var tw := target_weight(target_hx)
	# 守军退路（新文档 §六 战斗顺序）：逐一检查守军有没有合法撤退格；
	# 全部被封死时“退却”结果实际转为步损/歼灭，期望值更高。
	var escape_total := 0
	var trapped_n := 0
	var trapped_bonus := 0.0
	for raw_def in def_ids:
		var du := str(raw_def)
		var opts: Array = state.retreat_next_hexes(du, target_hx)
		escape_total += opts.size()
		if opts.is_empty():
			trapped_n += 1
	var trapped_ratio := 0.0 if def_ids.is_empty() else float(trapped_n) / float(def_ids.size())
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
			if atk_retreat > 0:
				atk_retreat = state.profile.retreat_steps(state.weather, atk_retreat) if can_fall_back else 0
			if def_retreat > 0:
				def_retreat = 0 if mobile.is_empty() else state.profile.retreat_steps(state.weather, def_retreat)
			# 只把仍有存活守军的退却计入额外折损。同一格边共担一次折损。
			if def_retreat > 0 and def_loss < capacity:
				var key := Vector2i(def_retreat, capacity - def_loss)
				retreat_cases[key] = float(retreat_cases.get(key, 0.0)) + w
			if atk_loss == 0 and atk_retreat == 0 and capacity > 0 \
					and (def_loss >= capacity or (def_retreat > 0 and mobile.size() == def_ids.size())):
				advance_chance += w
			if atk_loss >= atk_cost.size():
				atk_cost = combat_loss_values(attacker_ids, "attack", atk_loss)
			if def_loss >= def_cost.size() and def_cost.size() <= capacity:
				def_cost = combat_loss_values(def_ids, "defense", def_loss)
			var one := -float(atk_cost[mini(atk_loss, atk_cost.size() - 1)])
			if atk_retreat > 0:
				one -= atk_step * ATTACKER_RETREAT_VALUE * float(atk_retreat)
			var lost := float(def_cost[mini(def_loss, def_cost.size() - 1)])
			lost += mini(unknown,maxi(0,def_loss - def_cost.size() + 1)) * def_step
			one += lost
			if def_retreat > 0 and def_loss < capacity:
				var esc_part := 1.0 - trapped_ratio
				var retreat_val := (def_full - lost) * RETREAT_VALUE + tw * ADVANCE_VALUE
				var trapped_val := def_step * 0.9 + tw * ADVANCE_VALUE * 0.5
				one += esc_part * retreat_val + trapped_ratio * trapped_val
				win += w * (1.0 - trapped_ratio * 0.5)
				trapped_bonus += w * trapped_ratio * def_step * 0.9
			ev += w * one
	return {
		"ev": ev,
		"win": win,
		"column": int(p.get("column", -1)),
		"col": index,
		"shift": int(p.get("shift", 0)),
		"auto": auto,
		"odds": str(p.get("odds", "")),
		"escapes": escape_total,
		"defenders": def_ids.size() + unknown,
		"trapped": trapped_ratio,
		"trapped_bonus": trapped_bonus,
		"advance_chance": advance_chance,
		"retreat_cases": retreat_cases,
	}
