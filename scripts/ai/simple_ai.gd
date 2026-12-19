class_name SimpleAI
extends RefCounted

## A deliberately small PVE opponent. It only calls the same GameState methods
## the player's clicks reach — pick a gun and fire, walk one hex, attack, overrun,
## call an air strike — while dice, supply, DG/OOS, stacking and VP stay in the
## rules layer. Anything it cannot decide simply ends the phase.

var state: GameState
## 侧别由外壳 setup() 传入，这里不预置任何作品 id。
var side := ""
var rng := RandomNumberGenerator.new()

## What the half-turn actually did, for the one-line report.
var counts := {"barrage": 0, "air": 0, "reinforcement": 0, "combat": 0, "overrun": 0, "move": 0}
var log_lines: Array[String] = []

var _plan: Array = []
var _plan_phase := -1
var _queue: Array = []
var _queue_idx := 0
var _queue_phase := -1
var _tried := {}

## 有棋盘时由外壳播算子移动动画：AI 只交出这一步的起落，执行完再继续。
var defer_moves := false
var pending_move: Dictionary = {}
var pending_combat: Dictionary = {}


func setup(p_state: GameState, p_side: String) -> void:
	state = p_state
	side = p_side
	rng.seed = 19410726


## 多候选减损：先弃已经掉过一步的，再弃防御低、攻击低、移动低的；
## 同值按候选原序，保证可重复。这里只决定“哪一枚吃这一步”，不碰规则结算。
func choose_step_loss(candidates: Array) -> String:
	var best := ""
	var best_red := 0
	var best_def := 0
	var best_atk := 0
	var best_move := 0
	for i in candidates.size():
		var uid := str(candidates[i])
		if not state.is_alive(uid):
			continue
		var red := 1 if state.is_step_lost(uid) else 0
		var def := state.printed_defense(uid)
		var atk := state.printed_attack(uid)
		var mov := state.printed_movement(uid)
		var better: bool = best == "" \
			or red > best_red \
			or (red == best_red and def < best_def) \
			or (red == best_red and def == best_def and atk < best_atk) \
			or (red == best_red and def == best_def and atk == best_atk and mov < best_move)
		if better:
			best = uid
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
	pending_move = {}
	pending_combat = {}


## One atomic decision. "acted" means the caller should refresh and call again;
## false means this phase has nothing left, so the caller ends it.
func step() -> Dictionary:
	if state == null or state.game_over or state.active_side != side:
		return {"acted": false}
	if not defer_moves:
		var bridge := state.bridge_pending()
		if not bridge.is_empty():
			var result := state.resolve_bridge_decision(str(bridge["id"]), true)
			return {"acted": bool(result.get("ok", false))}
	var ph := state.phase
	# FJ 没有独立增援阶段，增援窗在移动阶段开头打开（1.0）；此时也要先落增援，
	# 否则 AI 会直接结束移动阶段，由 end_phase() 兜底放入，增援当回合再也动不了。
	if ph == GameState.Phase.REINFORCEMENT or state.reinforcement_hold_pending:
		var reinf := _step_reinforcement()
		if not reinf.is_empty():
			return reinf
	if ph == GameState.Phase.PRE_BARRAGE or ph == GameState.Phase.BARRAGE:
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
		var dropped := _step_airdrop()
		if not dropped.is_empty():
			return dropped
		return {"acted": false}
	if ph == GameState.Phase.ROAD_MARCH:
		# 只走道路行军的合法范围，普通移动阶段另排一次队。
		return {"acted": _step_move()}
	if ph == GameState.Phase.MOVEMENT or ph == GameState.Phase.EXPLOITATION:
		if _step_overrun():
			return {"acted": true}
		if _step_move():
			return {"acted": true}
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
			if _deploy_group(gi):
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
		return state.defense_strength(str(a)) > state.defense_strength(str(b)))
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
		var hx := _air_target_hex()
		if hx == "":
			return {}
		var queued := 0
		for row in mod.airdrop_rows():
			for uid in row.get("units", []):
				if not bool(mod.airdrop_can_drop(str(uid)).get("ok", false)):
					continue
				if bool(mod.queue_order(str(uid), hx, "barrage").get("ok", false)):
					queued += 1
		if queued == 0:
			return {}
		counts["air"] += 1
		log_lines.append("空中弹幕 %s ×%d" % [hx, queued])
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


func _air_target_hex() -> String:
	var best := ""
	var best_def := -1.0
	for hx in state.hexes:
		var h := str(hx)
		if state.enemy_units_at(h, side).is_empty():
			continue
		var d := state.defense_strength(h)
		if d > best_def:
			best_def = d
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
		_plan.append({"hx": h, "d": state.defense_strength(h)})
	_plan.sort_custom(func(a, b): return float(a["d"]) > float(b["d"]))


func _step_barrage() -> bool:
	if _plan_phase != state.phase:
		_build_plan()
	for item in _plan:
		var hx := str(item["hx"])
		if state.enemy_units_at(hx, side).is_empty():
			continue
		var guns: Array = state.barrage_units_for_target(hx, side)
		if guns.is_empty():
			continue
		# 1.6e：一格的所有炮击要先全部交齐再结算，AI 也走同一道门。
		if state.profile.barrage_declaration_required():
			var declared: Array = state.barrage_declared(hx)
			if not declared.has(str(guns[0])):
				var cap := int(state.profile.barrage_max_per_target())
				var take: Array = guns.slice(0, cap) if cap > 0 else guns.duplicate()
				state.declare_barrage(hx, take)
				if not state.barrage_declared(hx).has(str(guns[0])):
					continue
		var d: Dictionary = state.resolve_barrage(str(guns[0]), hx)
		if bool(d.get("ok", false)):
			counts["barrage"] += 1
			log_lines.append("炮击 %s" % hx)
			return true
	return false


# ------------------------------------------------------------------ movement
func _move_targets() -> Array:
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


func _nearest(from_hx: String, havens: Array) -> String:
	var best := ""
	var best_d := 999
	for hx in havens:
		var d := HexGrid.distance(from_hx, str(hx))
		if d < best_d:
			best_d = d
			best = str(hx)
	return best


## 道路行军先让前车开走。普通移动优先疏散超限格，行动力低的先选附近落点。
func _build_queue(targets: Array) -> void:
	_queue = []
	_queue_idx = 0
	_queue_phase = state.phase
	var rows: Array = []
	for uid in state.unit_state:
		var u := str(uid)
		if state.unit_side(u) != side or not state.is_alive(u):
			continue
		var hx := str(state.unit_state[uid].get("hex", ""))
		if hx == "":
			continue
		var d := HexGrid.distance(hx, _nearest(hx, targets)) if not targets.is_empty() else 0
		var crowded := state.phase != GameState.Phase.ROAD_MARCH and state.stack_room_at(hx, side, [u]) == 0
		rows.append({"uid": u, "d": d, "crowded": crowded, "ma": state.effective_ma(u)})
	rows.sort_custom(func(a, b):
		if a.crowded != b.crowded:
			return a.crowded
		if a.crowded and a.ma != b.ma:
			return a.ma < b.ma
		return a.d < b.d)
	for r in rows:
		_queue.append(str(r["uid"]))


func _step_move() -> bool:
	var targets := _move_targets()
	if _queue_phase != state.phase:
		_build_queue(targets)
	# 同一步只扫描一次友军位置。每次动画落子后重新取值，不跨步缓存。
	var occupied := {}
	for id in state.unit_state:
		if state.unit_side(id) == side and state.is_alive(id):
			var pos: String = state.unit_state[id].hex
			occupied[pos] = int(occupied.get(pos, 0)) + 1
	while _queue_idx < _queue.size():
		var uid := str(_queue[_queue_idx])
		_queue_idx += 1
		if not state.is_alive(uid) or state.unit_side(uid) != side:
			continue
		var start := str(state.unit_state[uid].get("hex", ""))
		if start == "":
			continue
		var disperse := int(occupied.get(start, 0)) > 1 and state.stack_room_at(start, side, [uid]) == 0
		var goal := _nearest(start, targets)
		if goal == "" and not disperse:
			continue
		var goal_d := HexGrid.distance(start, goal) if goal != "" else 0
		var unit: Dictionary = state.unit_state[uid]
		var leave_entry: bool = state.phase == GameState.Phase.MOVEMENT and goal_d > 1 \
			and int(unit.get("entry_turn", -1)) == state.turn and not unit.get("road_marched", false)
		var field := state.walk_field(uid)
		var reach: Dictionary = field.get("dist", {})
		var pick := ""
		var pick_d := 9999
		var pick_stack := 0
		var pick_cost := INF
		for hx in reach:
			var h := str(hx)
			if h == start:
				continue
			# 虚拟出口也可能在另一方的搜索范围内，不能把它当作普通落脚格。
			if state.is_exit_hex(h) and str(state.exit_rule.get("side", "")) not in ["", side]:
				continue
			var d := HexGrid.distance(h, goal) if goal != "" else 0
			if d > pick_d or (not disperse and (d > goal_d or (d == goal_d and not leave_entry))):
				continue
			# 可经过满堆叠，不可停在满堆叠。格内有友军才需要查该格的特殊上限。
			var stack := int(occupied.get(h, 0))
			if stack > 0 and state.stack_room_at(h, side) <= 0:
				continue
			var cost := float(reach[hx])
			if d < pick_d or stack < pick_stack or (stack == pick_stack and cost < pick_cost):
				pick = h
				pick_d = d
				pick_stack = stack
				pick_cost = cost
		if pick == "":
			continue
		# 有棋盘时把这一步交给外壳：先播逐格动画，再真正落状态。
		if defer_moves:
			pending_move = {"uid": uid, "to": pick}
			counts["move"] += 1
			return true
		if state.move_unit(uid, pick, reach, field):
			counts["move"] += 1
			return true
	return false


func _step_combat() -> bool:
	var best := ""
	var best_col := 1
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
		if col < 2:
			continue
		if col > best_col:
			best = h
			best_col = col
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


## Overrun only when the defender is clearly weaker: it is a manual decision the
## AI is allowed to skip.
func _step_overrun() -> bool:
	for uid in state.unit_state:
		var u := str(uid)
		if state.unit_side(u) != side or not state.is_alive(u):
			continue
		for hx in state.overrun_targets_for(u):
			var h := str(hx)
			var key := "ov:%s:%s" % [u, h]
			if _tried.has(key):
				continue
			var p: Dictionary = state.preview_combat(h, [u])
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
