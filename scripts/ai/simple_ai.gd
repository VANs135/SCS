class_name SimpleAI
extends RefCounted

## A deliberately small PVE opponent. It only calls the same GameState methods
## the player's clicks reach — pick a gun and fire, walk one hex, attack, overrun,
## call an air strike — while dice, supply, DG/OOS, stacking and VP stay in the
## rules layer. Anything it cannot decide simply ends the phase.

const AiCampaignPlannerScript = preload("res://scripts/ai/ai_campaign_planner.gd")
const Frontage = preload("res://scripts/ai/ai_frontage.gd")

var state: GameState
## 侧别由外壳 setup() 传入，这里不预置任何作品 id。
var side := ""
var rng := RandomNumberGenerator.new()
## 战役计划层：三档 AI 共用（新兵也按计划目标/预留守备行动）。
var planner = null

## What the half-turn actually did, for the one-line report.
var counts := {"barrage": 0, "air": 0, "reinforcement": 0, "combat": 0, "overrun": 0, "move": 0}
var log_lines: Array[String] = []

var _plan: Array = []
var _plan_phase := -1
var _queue: Array = []
var _queue_idx := 0
var _queue_phase := -1
var _tried := {}
## 1.6e：已声明的目标要先把本格声明炮兵打完，不能因中途重排目标把已声明炮兵留空。
var _barrage_lock := ""

## 有棋盘时由外壳播算子移动动画：AI 只交出这一步的起落，执行完再继续。
var defer_moves := false
var pending_move: Dictionary = {}
var pending_combat: Dictionary = {}
## 编制级 AI：非空时只操作这些单位；空字典 = 原有的整方 AI。
var unit_scope: Dictionary = {}


func set_unit_scope(ids: Array) -> void:
	unit_scope.clear()
	for raw in ids:
		var uid := str(raw)
		if uid != "":
			unit_scope[uid] = true


func is_in_scope(uid: String) -> bool:
	return unit_scope.is_empty() or unit_scope.has(str(uid))


func _scope_ids(ids: Array) -> Array:
	if unit_scope.is_empty():
		return ids.duplicate()
	var out: Array = []
	for raw in ids:
		var uid := str(raw)
		if unit_scope.has(uid):
			out.append(uid)
	return out


## 外部（玩家/另一支编制 AI）改变了盘面：保留防重复的尝试记录，只丢弃
## 旧的移动队列与评分缓存，让下一步按新局面重排。
func refresh_plan() -> void:
	_plan.clear()
	_plan_phase = -1
	_queue.clear()
	_queue_idx = 0
	_queue_phase = -1
	if planner != null:
		planner.invalidate()


func setup(p_state: GameState, p_side: String) -> void:
	state = p_state
	side = p_side
	rng.seed = 19410726
	planner = AiCampaignPlannerScript.new()
	planner.setup(state, side, _planning_level())


func _planning_level() -> String:
	return "recruit"


## 多候选减损：先避免整支近卫被消灭，再按已减损、低防御、低攻击、低移动排序。
## 同值按候选原序，保证可重复。这里只决定“哪一枚吃这一步”，不碰规则结算。
func choose_step_loss(candidates: Array) -> String:
	var best := ""
	var best_priority := 0
	if planner != null:
		planner.ensure()
	var best_red := 0
	var best_def := 0
	var best_atk := 0
	var best_move := 0
	for i in candidates.size():
		var uid := str(candidates[i])
		if not state.is_alive(uid):
			continue
		var priority: int = planner.corridor.loss_priority(uid) if planner != null else 0
		if best != "" and priority > best_priority:
			continue
		var red := 1 if state.is_step_lost(uid) else 0
		var def := state.printed_defense(uid)
		var atk := state.printed_attack(uid)
		var mov := state.printed_movement(uid)
		var better: bool = best == "" or priority < best_priority \
			or red > best_red \
			or (red == best_red and def < best_def) \
			or (red == best_red and def == best_def and atk < best_atk) \
			or (red == best_red and def == best_def and atk == best_atk and mov < best_move)
		if better:
			best = uid
			best_priority = priority
			best_red = red
			best_def = def
			best_atk = atk
			best_move = mov
	return best


func begin_half_turn() -> void:
	counts = {"barrage": 0, "air": 0, "reinforcement": 0, "combat": 0, "overrun": 0, "move": 0}
	log_lines.clear()
	_plan.clear()
	_plan_phase = -1
	_queue.clear()
	_queue_idx = 0
	_queue_phase = -1
	_tried.clear()
	_barrage_lock = ""
	pending_move = {}
	pending_combat = {}


## INS 2.1b：AI 方在初设前完成 DZ/LZ 放置。二选一取自由方案（保留空投点），
## 再用历史格铺满；历史方案里的二选一（如波兰旅 A45.05/A39.11）取首个合法格。
## 返回 true 表示本次改动了 DZ 状态，调用方应刷新后视需要继续。
func resolve_dz() -> bool:
	if state == null or not state.dz_active or str(state.dz_side) != side \
			or not unit_scope.is_empty() or state.airdrop_mod == null:
		return false
	var log_from: int = state.log_lines.size()
	var mode_before := str(state.dz_mode)
	var placed_before: int = state.dz_placed_count()
	if str(state.dz_mode) == "choice":
		if not state.dz_choose("free"):
			return false
	if state.dz_active and str(state.dz_alt_marker) != "":
		var opts: Array = state.dz_alt_options
		if opts.is_empty():
			return false
		var res: Dictionary = state.dz_place(str(state.dz_alt_marker), str(opts[0]))
		if not bool(res.get("ok", false)):
			return false
	if state.dz_active and str(state.dz_mode) == "planned":
		state.dz_place_historical()
		if not state.dz_ready() or not state.dz_confirm():
			return false
	elif state.dz_active and str(state.dz_mode) == "historical":
		if not state.dz_ready() or not state.dz_confirm():
			return false
	return state.log_lines.size() != log_from \
		or state.dz_placed_count() != placed_before \
		or str(state.dz_mode) != mode_before \
		or not state.dz_active


## One atomic decision. "acted" means the caller should refresh and call again;
## false means this phase has nothing left, so the caller ends it.
func step() -> Dictionary:
	if state == null or state.game_over or state.active_side != side:
		return {"acted": false}
	var scoped := not unit_scope.is_empty()
	if not defer_moves and not scoped:
		var bridge := state.bridge_pending()
		if not bridge.is_empty():
			var result := state.resolve_bridge_decision(str(bridge["id"]), true)
			return {"acted": bool(result.get("ok", false))}
	var ph := state.phase
	# FJ 没有独立增援阶段，增援窗在移动阶段开头打开（1.0）；此时也要先落增援，
	# 否则 AI 会直接结束移动阶段，由 end_phase() 兜底放入，增援当回合再也动不了。
	if ph == GameState.Phase.REINFORCEMENT or state.reinforcement_hold_pending:
		if scoped:
			return {"acted": false}
		var reinf := _step_reinforcement()
		if not reinf.is_empty():
			return reinf
	if ph == GameState.Phase.PRE_BARRAGE or ph == GameState.Phase.BARRAGE:
		if not scoped:
			var planned := _step_planned_air()
			if not planned.is_empty():
				return planned
			# 作品自己接管了空中弹幕阶段，就不再叠加通用的 airStrikes。
			if _air_phase_owned():
				return {"acted": false}
			if _step_air():
				return {"acted": true}
		if _step_barrage():
			return {"acted": true}
		return {"acted": false}
	if ph == GameState.Phase.AIR_DROP:
		if scoped:
			return {"acted": false}
		var dropped := _step_airdrop()
		if not dropped.is_empty():
			return dropped
		return {"acted": false}
	if ph == GameState.Phase.ROAD_MARCH:
		# 只走道路行军的合法范围，普通移动阶段另排一次队。
		var acted := _step_move()
		if not acted:
			planner.corridor.finish_movement()
		return {"acted": acted}
	if ph == GameState.Phase.MOVEMENT or ph == GameState.Phase.EXPLOITATION:
		if _step_overrun():
			return {"acted": true}
		if _step_move():
			return {"acted": true}
		planner.corridor.finish_movement()
		return {"acted": false}
	if ph == GameState.Phase.COMBAT:
		if _step_combat():
			return {"acted": true}
		return {"acted": false}
	return {"acted": false}


func report() -> String:
	var parts: Array[String] = []
	for key in ["barrage", "air", "reinforcement", "combat", "overrun", "move"]:
		if int(counts.get(key, 0)) > 0:
			parts.append("%s %d" % [_label(key), int(counts[key])])
	return " · ".join(parts)


func _label(key: String) -> String:
	match key:
		"barrage": return "炮击"
		"air": return "空袭"
		"reinforcement": return "增援"
		"combat": return "战斗"
		"overrun": return "突袭"
		"move": return "移动"
	return key


# ------------------------------------------------------------------ reinforcement
## 多格入口先挑能容纳本组、接近前线的格。单格和需要拆分的批次仍由规则层分配。
func _deploy_group(index: int) -> bool:
	var entries := state.reinforcement_entry_hexes(index)
	if entries.size() < 2:
		return false
	var ids: Array = state.due_reinforcements[index]["units"].map(func(u): return str(u["unitId"]))
	if ids.any(func(uid): return state.unit_state.has(uid) or not state.unit_defs.has(uid)):
		return false
	var targets := _move_targets()
	var enemies := state.enemy_hex_set(side)
	var best := ""
	var best_score := INF
	for hx in entries:
		if not state.profile.in_play_area(hx) or state.stack_room_at(hx, side) < ids.size():
			continue
		if not ids.all(func(uid): return state.can_place_reinforcement(index, hx, uid).get("ok", false)):
			continue
		var d := HexGrid.distance(hx, _nearest(hx, targets)) if not targets.is_empty() else 0
		var score := d + state.stack_count(hx, side)
		# 距敌过近会失去道路行军资格。优先能从公路直接开出的入口。
		var radius := state.profile.road_march_enemy_distance()
		if radius > 0:
			if not enemies.is_empty() and d <= radius:
				score += radius + 1
			else:
				for nb in HexGrid.neighbors(hx):
					if state.road_kind(hx, nb) in ["Road", "Track"]:
						score -= 2
						break
		if score < best_score:
			best = hx
			best_score = score
	return best != "" and bool(state.place_reinforcement_units(index, best, ids).get("ok", false))


func _step_reinforcement() -> Dictionary:
	if not unit_scope.is_empty():
		return {}
	if not state.reinforcement_hold_pending:
		return {}
	var choices: Array = state.reinforcement_choices_for(side)
	if not choices.is_empty():
		var idx := int(choices[0].get("index", -1))
		var before := state.reinforcement_seq
		if idx >= 0 and (_deploy_group(idx) or state.resolve_reinforcement(idx, "enter")):
			if state.reinforcement_seq != before:
				_reinf_note(int(state.last_reinforcement.get("count", 1)))
				if _reinforcement_all_placed():
					state.finish_reinforcement_decisions()
				return {"acted": true}
		# resolve_reinforcement 在无处落子时也可能返回 true，不能反复处理同一组。
	else:
		# 没有可平移方向（例如 5.12 只打 E 幅，邻区都在图外）时，仍然让 AI
		# 按战场态势挑入场格，而不是交给 core 按印刷顺序塞进第一格。
		for g in state.reinforcement_groups_for(side):
			var gi := int(g.get("index", -1))
			if gi < 0:
				continue
			var seq0 := state.reinforcement_seq
			# 可选增援带单格入场（如 INS 5.11 的 C31.09）时 _deploy_group 没有
			# 多格可挑，必须走规则层的「接受」路径，不能落到收尾被当作放弃。
			var single_optional := bool(g.get("optional", false)) \
				and int(g.get("entered", 0)) == 0 \
				and state.reinforcement_entry_hexes(gi).size() < 2
			if _deploy_group(gi) or (single_optional and state.resolve_reinforcement(gi, "enter")):
				if state.reinforcement_seq != seq0:
					_reinf_note(int(state.last_reinforcement.get("count", 1)))
					# 最后一组落完就收窗；否则 PVE 会多停一步才进下一阶段。
					if _reinforcement_all_placed():
						state.finish_reinforcement_decisions()
					return {"acted": true}
	var seq := int(state.reinforcement_seq)
	var placed := int(state.finish_reinforcement_decisions())
	if state.reinforcement_seq != seq or placed > 0:
		_reinf_note(placed)
		return {"acted": true}
	# 入场区被占满时 core 会把这批留到下回合；此时仍要放行阶段，
	# 否则 AI 会卡在增援窗里反复重试。
	return {"acted": true}


## 所有到场组都已摆完、只剩置灰贴图时，AI 不必等下一步再按确认。
func _reinforcement_all_placed() -> bool:
	for g in state.reinforcement_groups_for(side):
		if int(g.get("count", 0)) > 0:
			return false
	return true


func _reinf_note(n: int) -> void:
	counts["reinforcement"] += 1
	log_lines.append("增援 %d" % maxi(1, n))


func _step_air() -> bool:
	if state.air_remaining(side) <= 0:
		return false
	var targets: Array = state.air_targets(side)
	if targets.is_empty():
		return false
	targets.sort_custom(func(a, b):
		return state.estimated_defense(str(a)) > state.estimated_defense(str(b)))
	var hx := str(targets[0])
	var key := "air:" + hx
	if _tried.has(key):
		return false
	_tried[key] = true
	var d: Dictionary = state.resolve_air_strike(side, hx)
	if bool(d.get("ok", false)):
		counts["air"] += 1
		log_lines.append("空袭 %s" % hx)
		return true
	return false


## 作品自己的空中策划器（FJ 的空中弹幕 / 空降）。没有这种阶段时返回 null。
func _air_planner():
	if state == null or state.profile == null:
		return null
	if not state.profile.has_method("air_planner"):
		return null
	return state.profile.air_planner(state)


func _air_phase_owned() -> bool:
	var mod = _air_planner()
	if mod == null:
		return false
	return mod.controls().has("planning")


## 空中弹幕：AI 把所有还能出动的飞机压到敌情最重的一格，然后走作品自己的
## 防空/结算流程。防空归防守方；防守方是玩家时停在这里等玩家点盘面。
func _step_planned_air() -> Dictionary:
	if state.phase != GameState.Phase.PRE_BARRAGE:
		return {}
	var mod = _air_planner()
	if mod == null:
		return {}
	var info: Dictionary = mod.controls()
	if not info.has("planning"):
		return {}
	var pending: Dictionary = info.get("pending", {})
	if not pending.is_empty():
		return _answer_air_pending(pending, mod)
	if not bool(info.get("planning", false)):
		return {}
	var planned: Dictionary = info.get("planned", {})
	if planned.is_empty():
		var avail: Array = []
		for row in mod.airdrop_rows():
			for uid in row.get("units", []):
				if bool(mod.airdrop_can_drop(str(uid)).get("ok", false)):
					avail.append(str(uid))
		if avail.is_empty():
			return {}
		var pool: Array = _planned_air_target_pool()
		if pool.is_empty():
			return {}
		var queued := 0
		var assigned: Array = []
		for uid in avail:
			var hx := str(pool[queued % pool.size()])
			var res: Dictionary = mod.queue_order(str(uid), hx, "barrage")
			if not bool(res.get("ok", false)):
				break
			assigned.append(hx)
			queued += 1
		if queued == 0:
			return {}
		counts["air"] += 1
		log_lines.append("空中弹幕 %s ×%d" % [",".join(assigned), queued])
		return {"acted": true}
	if bool(mod.resolve_orders()):
		counts["air"] += 1
		log_lines.append("空中弹幕结算")
		return {"acted": true}
	return {}


## 空降：按剧本自带的历史方案整批安排，再逐条结算。飘散和地形损失由
## 进攻方选，AI 自己答；防空属于防守方，玩家防守时返回 waiting，交给盘面。
func _step_airdrop() -> Dictionary:
	var mod = _air_planner()
	if mod == null:
		# INS 的空降流程走作品自己的 airdrop_mod（不是 FJ 那套 planning 控制器）。
		return _step_ins_airdrop()
	var info: Dictionary = mod.controls()
	if not info.has("pending"):
		return {}
	var pending: Dictionary = info.get("pending", {})
	if not pending.is_empty():
		return _answer_air_pending(pending, mod)
	if not bool(info.get("planning", false)):
		return {}
	var planned: Dictionary = info.get("planned", {})
	if planned.is_empty():
		var made := int(mod.queue_historical())
		if made == 0:
			# 没有历史方案时退回逐格：每个还能出动的算子去它自己的落点。
			for row in mod.airdrop_rows():
				for uid in row.get("units", []):
					if not bool(mod.airdrop_can_drop(str(uid)).get("ok", false)):
						continue
					var hx := str(mod.airdrop_hex_for(str(uid)))
					if hx == "":
						continue
					var choices: Dictionary = mod.airdrop_choices(str(uid))
					var mode := str(choices.keys()[0]) if not choices.is_empty() else "paradrop"
					if bool(mod.queue_order(str(uid), hx, mode).get("ok", false)):
						made += 1
		if made == 0:
			return {}
		counts["air"] += 1
		log_lines.append("空降安排 %d" % made)
		return {"acted": true}
	if bool(mod.resolve_orders()):
		counts["air"] += 1
		log_lines.append("空降结算")
		return {"acted": true}
	return {}


## INS 空降：作品层按 2.1d 逐枚掷方向/距离/损失，滑翔机还会挂起等修正。
## AI 只调用玩家点盘面时走的那几个方法；一次只处理一枚，动画/刷新由外壳负责。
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
		var fixed: Dictionary = state.airdrop_confirm_adjust(str(options[0]))
		if bool(fixed.get("ok", false)):
			counts["air"] += 1
			log_lines.append("空降修正 %s → %s" % [
				state.unit_name(str(pending.get("uid", ""))), str(options[0])])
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
			pick = str(units[0]) if not units.is_empty() else ""
		"scatter":
			var options: Array = pending.get("options", [])
			pick = str(options[0]) if not options.is_empty() else ""
	var r: Dictionary = mod.confirm_choice(pick)
	if not bool(r.get("ok", false)) and pick != "":
		r = mod.confirm_choice("")
	if not bool(r.get("ok", false)):
		return {"acted": false, "waiting": true}
	counts["air"] += 1
	return {"acted": true}


## 防空只打一炮：优先压到已经积累点数最多的一格，尽量把 4 点堆满。
func _pick_aa_hex(pending: Dictionary) -> String:
	var options: Array = pending.get("options", [])
	var points: Dictionary = pending.get("points", {})
	var best := ""
	var best_points := -1
	for hx in options:
		var p := int(points.get(hx, 0))
		if p > best_points:
			best_points = p
			best = str(hx)
	return best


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
	var sv := 0.0
	for raw in ground:
		var u := str(raw)
		var v := float(state.printed_attack(u)) + float(state.printed_defense(u)) * 0.9
		if state.unit_class(u) == "engineer":
			v *= 0.5
		sv += v
	return sv


## 空中弹幕目标池：按得分排序，优先压最高价值格；若第二、第三目标与最佳
## 接近（≥62%），则轮换分配飞机，避免把全部架次堆在同一个高防堆叠上。
func _planned_air_target_pool() -> Array:
	var scored: Array = []
	for hx in state.hexes:
		var h := str(hx)
		var sc := _air_hex_score(h)
		if sc <= -1e20:
			continue
		scored.append({"hx": h, "score": sc})
	if scored.is_empty():
		return []
	scored.sort_custom(func(a, b):
		if float(a["score"]) != float(b["score"]):
			return float(a["score"]) > float(b["score"])
		return str(a["hx"]) < str(b["hx"]))
	var best := float(scored[0]["score"])
	var pool: Array = [str(scored[0]["hx"])]
	for i in range(1, mini(scored.size(), 4)):
		if float(scored[i]["score"]) >= best * 0.62:
			pool.append(str(scored[i]["hx"]))
		else:
			break
	return pool


func _air_target_hex() -> String:
	var best := ""
	var best_score := -INF
	for hx in state.hexes:
		var h := str(hx)
		var sc := _air_hex_score(h)
		if sc > best_score:
			best_score = sc
			best = h
	return best


## Targets worth shelling, strongest defence first; each step re-reads the legal
## gun list so per-turn, per-target and per-work caps come from the rules.
func _build_plan() -> void:
	_plan = []
	_plan_phase = state.phase
	for hx in state.hexes:
		var h := str(hx)
		if not bool(state.hexes[hx].get("on_map", true)):
			continue
		if state.enemy_units_at(h, side).is_empty():
			continue
		_plan.append({"hx": h, "d": state.estimated_defense(h)})
	_plan.sort_custom(func(a, b): return float(a["d"]) > float(b["d"]))


func _step_barrage() -> bool:
	_refresh_barrage_lock()
	if _plan_phase != state.phase:
		_build_plan()
	if _barrage_lock != "":
		for i in _plan.size():
			if str(_plan[i].get("hx", "")) == _barrage_lock:
				var locked: Dictionary = _plan[i]
				_plan.remove_at(i)
				_plan.push_front(locked)
				break
	var scoped := not unit_scope.is_empty()
	for item in _plan:
		var hx := str(item["hx"])
		if state.enemy_units_at(hx, side).is_empty():
			continue
		var guns: Array = _scope_ids(state.barrage_units_for_target(hx, side))
		if scoped:
			# 玩家已为这一格点名的炮兵不归编制 AI 调度，整格留给玩家。
			var declared_other: Array = state.barrage_declared(hx)
			if not declared_other.is_empty() \
					and declared_other.any(func(raw): return not is_in_scope(str(raw))):
				continue
		if not guns.is_empty():
			# 1.6e：一格的所有炮击要先全部交齐再结算，AI 也走同一道门。
			var can_fire := true
			if state.profile.barrage_declaration_required():
				var declared: Array = state.barrage_declared(hx)
				if not declared.has(str(guns[0])):
					var cap := int(state.profile.barrage_max_per_target())
					var take: Array = guns.slice(0, cap) if cap > 0 else guns.duplicate()
					state.declare_barrage(hx, take)
					if not state.barrage_declared(hx).has(str(guns[0])):
						can_fire = false
			if can_fire:
				var d: Dictionary = state.resolve_barrage(str(guns[0]), hx)
				if bool(d.get("ok", false)):
					_ai_finish_barrage_result(d)
					if state.profile.barrage_declaration_required():
						_barrage_lock = hx
					counts["barrage"] += 1
					log_lines.append("炮击 %s" % hx)
					return true
		if scoped:
			continue
		# INS 2.5：盘上没炮时也要会用离图炮兵；能打该格的炮台按规则层列出的为准。
		var off_guns: Array = state.offmap_units_for_target(hx, side)
		if not off_guns.is_empty():
			var off_d: Dictionary = state.offmap_fire(str(off_guns[0]), hx)
			if bool(off_d.get("ok", false)):
				_ai_finish_barrage_result(off_d)
				counts["barrage"] += 1
				log_lines.append("离图炮击 %s" % hx)
				return true
	return false


func _refresh_barrage_lock() -> void:
	if _barrage_lock == "":
		return
	if not state.profile.barrage_declaration_required() \
			or state.enemy_units_at(_barrage_lock, side).is_empty():
		_barrage_lock = ""
		return
	var declared: Array = state.barrage_declared(_barrage_lock)
	var guns: Array = state.barrage_units_for_target(_barrage_lock, side)
	var pending := false
	for raw_uid in guns:
		if declared.has(str(raw_uid)):
			pending = true
			break
	if not pending:
		_barrage_lock = ""


## AI 无界面路径遇到同格多候选减损时立即按 choose_step_loss 选掉，
## 否则炮击/离图炮击会把 pending 留在盘面上，下一步什么也做不了。
func _ai_finish_barrage_result(d: Dictionary) -> void:
	var kill: Dictionary = d.get("kill", {}) if d.get("kill", {}) is Dictionary else {}
	var kc: Dictionary = kill.get("choice", {}) if kill.get("choice", {}) is Dictionary else {}
	if not kc.is_empty():
		_ai_finish_loss_pending(kc)
	var sc: Dictionary = d.get("step_choice", {}) if d.get("step_choice", {}) is Dictionary else {}
	if not sc.is_empty():
		_ai_finish_loss_pending(sc)


func _ai_finish_loss_pending(pending: Dictionary) -> void:
	var cands: Array = pending.get("candidates", [])
	if cands.is_empty():
		return
	var pick := choose_step_loss(cands)
	if pick == "":
		pick = str(cands[0])
	state.finish_step_loss(pending, pick)


# ------------------------------------------------------------------ movement
func _move_targets() -> Array:
	if planner != null:
		planner.ensure()
		var pg: Dictionary = planner.goal_weights()
		var ph: Dictionary = planner.hold_weights()
		if not pg.is_empty() or not ph.is_empty():
			var plan_targets: Array = []
			var keys: Array = pg.keys()
			keys.sort_custom(func(a, b):
				var wa := float(pg.get(a, 0.0))
				var wb := float(pg.get(b, 0.0))
				if wa != wb:
					return wa > wb
				return str(a) < str(b))
			for k in keys:
				if state.hexes.has(str(k)):
					plan_targets.append(str(k))
			for k in ph:
				if state.hexes.has(str(k)) and not plan_targets.has(str(k)):
					plan_targets.append(str(k))
			if not plan_targets.is_empty():
				return plan_targets
	var enemies := state.enemy_hex_set(side).keys()
	if not enemies.is_empty():
		return enemies
	# 暂无敌军在场时，向剧本中的控制目标集结。
	if state.profile.has_method("vp_map_hexes"):
		return state.profile.vp_map_hexes(state)
	var targets: Array = []
	var victory = state.scenario.get("victory", {})
	if victory is Dictionary:
		for loc in victory.get("locations", []):
			if loc is Dictionary and not loc.get("entryOnly", false):
				for hx in loc.get("hexes", []):
					if state.hexes.has(hx):
						targets.append(hx)
	return targets


func _nearest(from_hx: String, havens: Array, uid := "") -> String:
	var best := ""
	var best_d := 999.0
	for hx in havens:
		var d := float(HexGrid.distance(from_hx, str(hx)))
		if uid != "" and planner != null:
			d /= planner.operations.preference(uid, str(hx))
		if d < best_d:
			best_d = d
			best = str(hx)
	return best


## 道路行军先让前车开走。普通移动优先疏散超限格，行动力低的先选附近落点。
func _build_queue(targets: Array) -> void:
	_queue = []
	_queue_idx = 0
	_queue_phase = state.phase
	if planner != null:
		planner.ensure()
		planner.corridor.prepare_movement(planner.reserves, planner.difficulty)
		if planner.corridor.active:
			planner.update_operations()
	var scoped := not unit_scope.is_empty()
	var split: bool = planner != null and planner.corridor.active and not scoped
	var rows: Array = []
	for uid in state.unit_state:
		var u := str(uid)
		if state.unit_side(u) != side or not state.is_alive(u):
			continue
		if not is_in_scope(u):
			continue
		var hx := str(state.unit_state[uid].get("hex", ""))
		if hx == "":
			continue
		var d: float = HexGrid.distance(hx, _nearest(hx, targets)) if not targets.is_empty() else 0
		var crowded := state.phase != GameState.Phase.ROAD_MARCH and state.stack_room_at(hx, side, [u]) == 0
		# 预留单位守已达成目标；超堆叠疏散时解除。编制级 AI 不做全方预留，
		# 避免兄弟编制的任务/守备把本编制单位锁在原地。
		if not scoped and not split and planner != null and planner.is_reserved(u) and not crowded:
			continue
		var rank: int = planner.corridor.priority(u) if split else 0
		if split and planner.corridor.is_column(u):
			d = float(planner.corridor.timing.get(u, {}).get("mp", 9999))
		rows.append({"uid": u, "d": d, "rank": rank, "crowded": crowded, "ma": state.effective_ma(u)})
	rows.sort_custom(func(a, b):
		if a.crowded != b.crowded:
			return a.crowded
		if a.crowded and a.ma != b.ma:
			return a.ma < b.ma
		if a.rank != b.rank:
			return a.rank < b.rank
		return a.d < b.d)
	for r in rows:
		_queue.append(str(r["uid"]))


func _apply_move(uid: String, pick: String, reach: Dictionary, field: Dictionary) -> bool:
	if pick == "":
		return false
	if defer_moves:
		pending_move = {"uid": uid, "to": pick}
	elif not state.move_unit(uid, pick, reach, field):
		return false
	if planner != null:
		planner.corridor.record_move(uid, pick)
	counts["move"] += 1
	return true


func _step_move() -> bool:
	var targets := _move_targets()
	if _queue_phase != state.phase:
		_build_queue(targets)
	var scoped := not unit_scope.is_empty()
	# 同一步只扫描一次友军位置。每次动画落子后重新取值，不跨步缓存。
	var occupied := {}
	for id in state.unit_state:
		if state.unit_side(id) == side and state.is_alive(id):
			var pos: String = state.unit_state[id].hex
			occupied[pos] = int(occupied.get(pos, 0)) + 1
	var front := Frontage.new() if Frontage.enabled(state) and not scoped else null
	if front!=null:
		front.setup(state,side,occupied)
	while _queue_idx < _queue.size():
		var uid := str(_queue[_queue_idx])
		_queue_idx += 1
		if not state.is_alive(uid) or state.unit_side(uid) != side:
			continue
		if not is_in_scope(uid):
			continue
		var start := str(state.unit_state[uid].get("hex", ""))
		if start == "":
			continue
		var disperse := int(occupied.get(start, 0)) > 1 and state.stack_room_at(start, side, [uid]) == 0
		if not scoped and planner != null and planner.is_reserved(uid) and not disperse:
			continue
		var goal := _nearest(start, planner.corridor.support_targets() if planner != null \
			and planner.corridor.active and not scoped else targets, uid)
		if goal == "" and not disperse:
			continue
		var goal_d := HexGrid.distance(start, goal) if goal != "" else 0
		var unit: Dictionary = state.unit_state[uid]
		var leave_entry: bool = state.phase == GameState.Phase.MOVEMENT and goal_d > 1 \
			and int(unit.get("entry_turn", -1)) == state.turn and not unit.get("road_marched", false)
		var field := state.walk_field(uid)
		var reach: Dictionary = field.get("dist", {})
		if not scoped and planner != null and planner.corridor.has_task(uid):
			var dest: String = planner.corridor.destination(uid, start, reach, occupied, disperse)
			if _apply_move(uid, dest, reach, field):
				return true
			continue
		var pick := ""
		var pressure := front.pressure(state,uid,start,start) if front!=null else 0.0
		var pick_d := INF if front==null or disperse or leave_entry else goal_d + pressure/8.0
		var pick_stack := 0
		var pick_cost := INF
		for hx in reach:
			var h := str(hx)
			if h == start:
				continue
			# 虚拟出口也可能在另一方的搜索范围内，不能把它当作普通落脚格。
			if state.is_exit_hex(h) and (str(state.exit_rule.get("side", "")) not in ["", side] \
					or (planner != null and planner.corridor.active)):
				continue
			var d := HexGrid.distance(h, goal) if goal != "" else 0
			if not disperse and (d>goal_d or (d==goal_d and not leave_entry and pressure<4.0)):
				continue
			var rank := float(d)
			if front!=null and not state.is_exit_hex(h):
				rank += front.pressure(state,uid,start,h)/8.0
			if rank>pick_d or (rank==pick_d and pick==""):
				continue
			# 可经过满堆叠，不可停在满堆叠。格内有友军才需要查该格的特殊上限。
			var stack := int(occupied.get(h, 0))
			if stack > 0 and state.stack_room_at(h, side) <= 0:
				continue
			var cost := float(reach[hx])
			if rank < pick_d or stack < pick_stack or (stack == pick_stack and cost < pick_cost):
				pick = h
				pick_d = rank
				pick_stack = stack
				pick_cost = cost
		if _apply_move(uid, pick, reach, field):
			return true
	return false


## 调用时目标已经宣布，不能根据真实防御取消或改攻别处。
## 只向已投入方向增派能改善战斗列的本部兵力。
func _declared_force(h: String, chosen: Array, reserved: Array = []) -> Array:
	if state.enemy_units_at(h,side).size() < 2:
		return chosen
	var available := _scope_ids(state.attackers_for(h,side)).filter(func(u):return u not in reserved)
	if available.size() <= chosen.size():
		return chosen
	var before := state.preview_combat(h,chosen)
	var full := state.preview_combat(h,available)
	if full.is_empty() or before.is_empty() or full.column + full.shift <= before.column + before.shift:
		return chosen
	for u in available.duplicate():
		if u in chosen:
			continue
		var rest := available.duplicate()
		rest.erase(u)
		var p := state.preview_combat(h,rest)
		if not p.is_empty() and p.column + p.shift >= full.column + full.shift and p.roll_modifier >= full.roll_modifier:
			available = rest
	return available


func _step_combat() -> bool:
	var best := ""
	var best_col := 1
	var best_ids: Array = []
	for hx in state.enemy_hex_set(side):
		var h := str(hx)
		if _tried.has("combat:" + h):
			continue
		var ids: Array = _scope_ids(state.attackers_for(h, side))
		if ids.is_empty():
			continue
		var p: Dictionary = state.forecast_combat(h, ids)
		if p.is_empty():
			continue
		var col := int(p.get("column", -1)) + int(p.get("shift", 0))
		if col < 2:
			continue
		if col > best_col:
			best = h
			best_col = col
			best_ids = ids
	if best == "":
		return false
	_tried["combat:" + best] = true
	best_ids = _declared_force(best,best_ids)
	var d: Dictionary = state.roll_combat(best, best_ids) if defer_moves \
		else _resolve_ai_combat(best, best_ids)
	if bool(d.get("ok", false)):
		if defer_moves:
			pending_combat = d
		counts["combat"] += 1
		log_lines.append("战斗 %s %s" % [best, str(d.get("result", ""))])
		return true
	return false


func _resolve_ai_combat(target_hx: String, attacker_ids: Array, is_overrun: bool = false) -> Dictionary:
	var d: Dictionary = state.roll_combat(target_hx, attacker_ids, is_overrun)
	if not bool(d.get("ok", false)):
		return d
	if Frontage.enabled(state):
		Frontage.resolve_side(state,d,"def",{})
		if state._retreat_resolution.is_empty():
			Frontage.resolve_side(state,d,"atk",{})
	else:
		state.apply_combat(d, {"skip_advance": true})
	if state.retreat_path_pending.is_empty() and state.retreat_loss_pending.is_empty():
		state.finish_combat_advance(d, _choose_advance_units(target_hx, attacker_ids))
	return d


## 战后推进不把关键目标格上的最后一个守军抽空：桥对岸被占/空出后会被敌方
## 反向占格并悬置桥的归属。优先留一个守军，其他攻击单位照常推进。
func choose_advance_units(target_hx: String, attacker_ids: Array) -> Array:
	return _choose_advance_units(target_hx, attacker_ids)


func _choose_advance_units(target_hx: String, attacker_ids: Array) -> Array:
	var eligible := _advance_candidates(target_hx,attacker_ids)
	if not Frontage.enabled(state) or eligible.is_empty():
		return eligible
	var room := state.stack_room_at(target_hx,side)
	var supported := []
	var exposed := []
	for u in eligible:
		var origin: String = state.unit_state[u].hex
		if not state.can_advance_if_clear(u,origin,target_hx):
			continue
		if state.stack_count(origin,side)>1:
			supported.append(u)
		else:
			exposed.append(u)
	# 从有纵深的位置优先推进，避免各路兵力同时挤入同一格。
	var limit := 2 if state.is_enemy_zoc(target_hx,side) else 1
	return (supported+exposed).slice(0,mini(room,limit))


func _advance_candidates(target_hx: String, attacker_ids: Array) -> Array:
	var candidates: Array = []
	for raw in attacker_ids:
		var u := str(raw)
		if state.is_alive(u) and state.regular_combat_unit(u):
			candidates.append(u)
	if candidates.is_empty():
		return []
	var guard: Dictionary = {}
	var victory: Dictionary = {}
	if state.profile != null and state.profile.has_method("ai_victory"):
		victory = state.profile.ai_victory(state, side)
	for path in victory.get("paths", []):
		if not (path is Dictionary) or str(path.get("side", "")) != side:
			continue
		var hs: Array = path.get("hexes", [])
		# 4.0a 整格桥（两格）两端都要有守军，否则对岸被占会悬置归属。
		if hs.size() == 2:
			for hx in hs:
				guard[str(hx)] = true
		# 已达成的目标在未达成目标清空后转为守备目标，别把最后一个守军抽走。
		if bool(path.get("met", false)):
			for hx in hs:
				guard[str(hx)] = true
	if planner != null:
		planner.ensure()
		# 战役计划层：已达成且需守备的目标格不抽空最后守军；预留单位不推进。
		for hx in planner.hold_weights():
			if state.hexes.has(str(hx)):
				guard[str(hx)] = true
		for hx in planner.reserved_hexes():
			guard[str(hx)] = true
	if guard.is_empty():
		return candidates
	var by_origin: Dictionary = {}
	for u in candidates:
		var o := str(state.unit_state[u]["hex"])
		by_origin.get_or_add(o, []).append(u)
	var keep: Dictionary = {}
	var kept_origins: Dictionary = {}
	# 从守备格向非守备格进攻（如桥头出击桥外侧敌人）时整堆不推进：
	# 守桥堆叠一旦被抽薄，对方下一手就能反扑占桥并悬置整桥归属。
	if not guard.has(target_hx):
		for o in by_origin:
			if guard.has(str(o)):
				kept_origins[str(o)] = true
				for uid in by_origin[o]:
					keep[str(uid)] = true
	for o in by_origin:
		if kept_origins.has(str(o)):
			continue
		if not guard.has(str(o)):
			continue
		var here := 0
		for uid in state.hex_units(str(o)):
			if state.unit_side(uid) == side and state.is_alive(uid):
				here += 1
		if here <= (by_origin[o] as Array).size():
			var keep_uid := str((by_origin[o] as Array)[0])
			var best_def := -INF
			for raw in by_origin[o]:
				var dv := state.effective_defense(str(raw))
				if dv > best_def:
					best_def = dv
					keep_uid = str(raw)
			keep[keep_uid] = true
	var out: Array = []
	for u in candidates:
		if not keep.has(str(u)):
			out.append(str(u))
	return out


## Overrun only when the defender is clearly weaker: it is a manual decision the
## AI is allowed to skip.
func _overrun_options(uid: String) -> Array:
	var options := state.overrun_targets_for(uid)
	if options.is_empty() or planner == null or not unit_scope.is_empty():
		return options
	planner.ensure()
	if not planner.corridor.active:
		return options
	if planner.is_reserved(uid):
		return []
	if planner.corridor.is_column(uid):
		# 突袭先于移动调用。能直接出图的纵队不为一次可选突袭花掉最后的 MP。
		var reach: Dictionary = state.walk_field(uid).get("dist", {})
		for h in state.exit_hexes:
			if reach.has(h):
				return []
	return options


func _step_overrun() -> bool:
	for uid in state.unit_state:
		var u := str(uid)
		if state.unit_side(u) != side or not state.is_alive(u):
			continue
		if not is_in_scope(u):
			continue
		for hx in _overrun_options(u):
			var h := str(hx)
			var key := "ov:%s:%s" % [u, h]
			if _tried.has(key):
				continue
			var force := state.overrun_attackers(u,h)
			if force.is_empty() or force.any(func(id):return not is_in_scope(id)):
				continue
			var p: Dictionary = state.forecast_combat(h, force, true)
			if p.is_empty() or int(p.get("column", -1)) + int(p.get("shift", 0)) < 4:
				continue
			_tried[key] = true
			var d: Dictionary = state.resolve_overrun(u, h, defer_moves)
			if bool(d.get("ok", false)):
				if defer_moves:
					pending_combat = d
				counts["overrun"] += 1
				log_lines.append("突袭 %s" % h)
				return true
	return false
