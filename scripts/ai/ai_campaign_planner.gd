class_name AiCampaignPlanner
extends RefCounted

## 新 AI 方案（SCS-AI-战役意图与判胜对照）的战役计划层：
## - 从 profile.ai_brief / ai_victory 读取胜利条件与显式胜法 win_plans；
## - 维护当前计划、最晚行动时点、预留守备单位、改案理由与被放弃的最佳备选；
## - 只读 GameState（不结算、不掷骰、不消耗 state.rng），各档 AI 共用同一份计划。
##
## 计划字段由作品 profile 提供：
##   win_plans: [{id, owner, side, label, mode: all|count|score, requires, count,
##                negate, negate_plans, tier, latest_turn, no_losses,
##                stop_extra_exit, historical}]
##   paths: [{id, side, hexes, weight, met, win, kind, deadline_turn, ongoing,
##            exit_path, progress}]，其中 met 始终表示“path.side 达成该路径”。

var state: GameState
var side := ""
var difficulty := "veteran"
var brief: Dictionary = {}
var victory: Dictionary = {}
var plans: Array = []
var primary: Dictionary = {}
var opponent_primary: Dictionary = {}
var change_log: Array = []
var best_abandoned: Dictionary = {}
var reserves: Dictionary = {}
var latest_actions: Array = []
var emergency_mult := 1.0
var emergency_hexes: Array = []
var exit_goal_met := false
var historical := preload("res://scripts/ai/historical_plan.gd").new()
var corridor := preload("res://scripts/ai/ai_corridor_plan.gd").new()
var traffic := preload("res://scripts/ai/ai_road_analysis.gd").new()
var operations := preload("res://scripts/ai/ai_operations.gd").new()

var battlefield := preload("res://scripts/ai/ai_battlefield.gd").new()
var _active := ""
var _rev := -999999
var _turn := -999999
var _phase := -1
var _elim_n := -1
var _exit_n := -1
var _goal_w: Dictionary = {}
## 仅由本次参谋指挥实例设置，不改剧本控制或计分。
var staff_points := []
## 对手战役重点独立于玩家任务，只在己方本次行动生效。
var opponent := {}
var _hold_w: Dictionary = {}
var _paths_meta: Dictionary = {}
var _prev_primary_id := ""
var _prev_primary_label := ""
var _plan_meta: Dictionary = {}
var _opponent_emergency := false
var _latest_by_plan: Dictionary = {}


func setup(p_state: GameState, p_side: String, p_difficulty := "veteran") -> void:
	opponent={}
	operations = preload("res://scripts/ai/ai_operations.gd").new()
	corridor = preload("res://scripts/ai/ai_corridor_plan.gd").new()
	historical = preload("res://scripts/ai/historical_plan.gd").new()
	_prev_primary_id = ""
	_prev_primary_label = ""
	change_log.clear()
	best_abandoned = {}
	state = p_state
	side = p_side
	difficulty = p_difficulty
	_rev = -999999
	ensure()


func ensure() -> void:
	if state == null:
		return
	var sig_changed := state.state_revision != _rev or state.turn != _turn \
		or state.phase != _phase or state.eliminated.size() != _elim_n \
		or state.exit_log.size() != _exit_n
	if not sig_changed and _active==state.active_side:
		return
	_active = state.active_side
	_rev = state.state_revision
	_turn = int(state.turn)
	_phase = int(state.phase)
	_elim_n = state.eliminated.size()
	_exit_n = state.exit_log.size()
	_rebuild()


func invalidate() -> void:
	_rev = -999999


func _rebuild() -> void:
	brief = {}
	victory = {}
	if state.profile != null:
		if state.profile.has_method("ai_brief"):
			var b = state.profile.ai_brief(state, side)
			if b is Dictionary:
				brief = b
		if state.profile.has_method("ai_victory"):
			var v = state.profile.ai_victory(state, side)
			if v is Dictionary:
				victory = v
	_paths_meta.clear()
	for p in victory.get("paths", []):
		if p is Dictionary and str(p.get("id", "")) != "":
			_paths_meta[str(p.get("id", ""))] = p
	if difficulty == "historical":
		historical.rebuild(state, side, _paths_meta)
	_compile_plans()
	_goal_w.clear()
	_hold_w.clear()
	reserves.clear()
	latest_actions.clear()
	emergency_mult = 1.0
	emergency_hexes.clear()
	exit_goal_met = false
	_opponent_emergency = false
	# 1) 评估每个计划的达成/可行性
	for plan in plans:
		_evaluate_plan(plan)
	# 2) 选本方主计划（必要时改案并记录被放弃的最佳备选）
	var own: Array = []
	for plan in plans:
		if str(plan.get("owner", "")) == side:
			own.append(plan)
	own.sort_custom(func(a, b): return float(a.get("_priority", 0.0)) > float(b.get("_priority", 0.0)))
	var chosen: Dictionary = {}
	if not own.is_empty():
		chosen = own[0]
		for cand in own:
			if bool(cand.get("feasible", true)) and not bool(chosen.get("feasible", true)):
				chosen = cand
		var cid := str(chosen.get("id", ""))
		if _prev_primary_id != "" and cid != _prev_primary_id:
			var reason := _change_reason(_plan_meta.get(_prev_primary_id, {}), chosen)
			var abandoned := {"id": _prev_primary_id,
				"label": _prev_primary_label, "reason": reason,
				"turn": int(state.turn)}
			best_abandoned = abandoned
			change_log.append({"turn": int(state.turn),
				"from": _prev_primary_id, "to": cid, "reason": reason,
				"best_abandoned": abandoned.duplicate(true)})
		_prev_primary_id = cid
		_prev_primary_label = str(chosen.get("label", ""))
	_plan_meta.clear()
	for plan in plans:
		_plan_meta[str(plan.get("id", ""))] = plan.duplicate(true)
	primary = chosen.duplicate(true)
	# 3) 对手主计划（用于防守方对连续断补等的临界反应）
	var opp: Array = []
	for plan in plans:
		if str(plan.get("owner", "")) != side:
			opp.append(plan)
	opp.sort_custom(func(a, b): return float(a.get("_priority", 0.0)) > float(b.get("_priority", 0.0)))
	opponent_primary = opp[0].duplicate(true) if not opp.is_empty() else {}
	_scan_emergency(opp)
	# 4) 生成目标/守备权重、最晚行动时点、预留单位
	_build_goals()
	if not opponent.is_empty():
		var h: String=opponent.hex
		var held: bool=state.control_of(h)==side and state.enemy_units_at(h,side).is_empty()
		if opponent.turn!=state.turn or state.active_side!=side or (opponent.action=="counter" and state.enemy_units_at(h,side).is_empty()):
			opponent={}
		elif held and (opponent.action=="advance" or (state.stack_count(h,side)>0 and (opponent.action=="seal" or not state.is_enemy_zoc(h,side)))):
			_hold_w[h]=maxf(4.0,_hold_w.get(h,0.0))
			opponent.lead=""
		else:
			_goal_w[h]=maxf(6.0,_goal_w.get(h,0.0)*1.6)
	for h in staff_points:
		_goal_w[h] = maxf(8.0,float(_goal_w.get(h,0.0)))
	_build_latest_actions()
	_build_reserves()
	traffic.rebuild(state)
	corridor.historical = difficulty == "historical"
	corridor.rebuild(state, side, primary, _paths_meta, reserves)
	if corridor.active:
		corridor.roads = traffic.assess(state, corridor.cuts)
	battlefield.scan(state,side)
	update_operations()


func update_operations() -> void:
	operations.update(state, side, primary, _paths_meta, _goal_w, _hold_w, reserves, corridor, emergency_hexes, battlefield)


func battlefield_snapshot() -> Dictionary:
	if state==null:
		return {}
	ensure()
	return battlefield.snapshot(state,side,victory,reserves,corridor,staff_points)


func _compile_plans() -> void:
	plans.clear()
	var raw: Array = victory.get("win_plans", [])
	for p in raw:
		if p is Dictionary and str(p.get("id", "")) != "":
			plans.append(_normalize_plan(p.duplicate(true)))
	var has_own := false
	for p in plans:
		if str(p.get("owner", "")) == side:
			has_own = true
			break
	# 没有显式胜法时：从己方 win 路径合成 all 计划；没有己方 win 路径则合成
	# “阻止对手所有胜法”的 negate_plans 计划。
	if not has_own:
		var own_win: Array = []
		var opp_win_plans: Array = []
		for p in _paths_meta.values():
			if bool(p.get("win", false)) and str(p.get("side", "")) == side:
				own_win.append(str(p.get("id", "")))
		for p in plans:
			if str(p.get("owner", "")) != side:
				opp_win_plans.append(str(p.get("id", "")))
		if not own_win.is_empty():
			plans.append(_normalize_plan({"id": "auto_win", "owner": side, "side": side,
				"label": "达成己方全部胜利条件", "mode": "all", "requires": own_win,
				"tier": 2, "latest_turn": int(victory.get("last_turn", state.turn))}))
		elif not opp_win_plans.is_empty():
			plans.append(_normalize_plan({"id": "deny_opponent", "owner": side, "side": side,
				"label": "阻止对手达成任一胜法", "mode": "all", "negate_plans": opp_win_plans,
				"tier": 2, "latest_turn": int(victory.get("last_turn", state.turn))}))
		else:
			var opp_win_paths: Array = []
			for p in _paths_meta.values():
				if bool(p.get("win", false)) and str(p.get("side", "")) != side:
					opp_win_paths.append(str(p.get("id", "")))
			if not opp_win_paths.is_empty():
				plans.append(_normalize_plan({"id": "deny_opponent", "owner": side, "side": side,
					"label": "阻止对手达成全部胜利条件", "mode": "all", "negate": true,
					"requires": opp_win_paths, "tier": 2,
					"latest_turn": int(victory.get("last_turn", state.turn))}))
	# 数值判胜（bands 非空）且没有本方 score 计划时补一个 score 主计划。
	var bands: Array = victory.get("bands", [])
	var has_score := false
	for p in plans:
		if str(p.get("owner", "")) == side and str(p.get("mode", "")) == "score":
			has_score = true
	if not bands.is_empty() and not has_score:
		# 兜底分档计划：显式胜法（含 auto_win / deny_opponent）未达成时优先，
		# 不得因通用 +10 分压过剧本自己的胜法（如 5.12 大胜→小胜改案）。
		plans.append(_normalize_plan({"id": "score_primary", "owner": side, "side": side,
			"label": "按净分档位争胜", "mode": "score", "tier": 0,
			"latest_turn": int(victory.get("last_turn", state.turn))}))


func _normalize_plan(p: Dictionary) -> Dictionary:
	p["owner"] = str(p.get("owner", p.get("side", side)))
	p["side"] = str(p.get("side", p.get("owner", side)))
	p["mode"] = str(p.get("mode", "all"))
	if not (p.get("requires") is Array):
		p["requires"] = []
	if not (p.get("negate_plans") is Array):
		p["negate_plans"] = []
	p["count"] = int(p.get("count", 0))
	p["tier"] = int(p.get("tier", 1))
	p["latest_turn"] = int(p.get("latest_turn", victory.get("last_turn", state.turn)))
	return p


func _path_met_for(owner: String, path: Dictionary) -> bool:
	var pside := str(path.get("side", ""))
	var met := bool(path.get("met", false))
	if owner == pside:
		return met
	return not met


func _req_met(plan: Dictionary, path: Dictionary) -> bool:
	return _path_met_for(str(plan.get("owner", "")), path)


func _evaluate_plan(plan: Dictionary) -> void:
	var reqs: Array = plan.get("requires", [])
	var negate := bool(plan.get("negate", false))
	var negate_plans: Array = plan.get("negate_plans", [])
	var mode := str(plan.get("mode", "all"))
	var owner := str(plan.get("owner", ""))
	var req_details: Array = []
	var met := false
	var failed: Array = []
	if not negate_plans.is_empty():
		met = true
		for other_id in negate_plans:
			var other := _find_plan(str(other_id))
			if other.is_empty():
				continue
			var other_met := _plan_met_raw(other)
			req_details.append({"path": str(other_id), "met": not other_met, "kind": "deny_plan"})
			if other_met:
				met = false
				failed.append("对手计划「%s」已达成" % str(other.get("label", other_id)))
	elif mode == "score":
		var bands: Array = victory.get("bands", [])
		var score := float(victory.get("score", 0.0))
		# victory.score/bands 以查询方 side 为正向；评估对手计划时取反并镜像档位，
		# 不能把本方档位直接套到对手计划上。
		if str(plan.get("owner", "")) != side:
			score = -score
			bands = _mirror_bands(bands)
		var rank := _band_rank(score, bands)
		met = bands.is_empty() or rank >= bands.size() - 1
		plan["_band_rank"] = rank
		plan["_band_text"] = str((bands[rank] as Dictionary).get("text", "")) if not bands.is_empty() else ""
	elif negate:
		# 否定计划：requires 是“对手要同时满足的条件”，全部成立则对手达成；本计划求反。
		# 任一需求已被本方满足（对手条件被破坏）即达成。
		met = false
		var seen_req := 0
		var opp_held: Array = []
		for rid in reqs:
			var path: Dictionary = _paths_meta.get(str(rid), {})
			if path.is_empty():
				continue
			seen_req += 1
			var owner_ok := _req_met(plan, path)
			req_details.append({"path": str(rid), "met": owner_ok, "kind": "negate"})
			if owner_ok:
				met = true
			else:
				opp_held.append(str(path.get("label", rid)))
		if seen_req == 0:
			met = true
		elif not met:
			failed.append_array(opp_held)
	elif mode == "count":
		var got := 0
		for rid in reqs:
			var path2: Dictionary = _paths_meta.get(str(rid), {})
			if path2.is_empty():
				continue
			var pm2 := _req_met(plan, path2)
			if pm2:
				got += 1
			else:
				failed.append(str(path2.get("label", rid)))
			req_details.append({"path": str(rid), "met": pm2, "kind": "req"})
		plan["_count_got"] = got
		met = got >= int(plan.get("count", 1))
	else:
		met = true
		for rid in reqs:
			var path3: Dictionary = _paths_meta.get(str(rid), {})
			if path3.is_empty():
				continue
			var pm3 := _req_met(plan, path3)
			if not pm3:
				met = false
				failed.append(str(path3.get("label", rid)))
			req_details.append({"path": str(rid), "met": pm3, "kind": "req"})
	plan["met"] = met
	plan["requirements"] = req_details
	plan["failed"] = failed
	var feasible := true
	if not met and int(plan.get("latest_turn", 0)) > 0 and int(state.turn) > int(plan.get("latest_turn", 0)):
		feasible = false
		failed.append("已过最晚时点（第 %d 回合）" % int(plan.get("latest_turn", 0)))
	# 仅接受剧本显式声明的无损约束。INS 5.12 的两档目标都使用同一损失上限。
	if bool(plan.get("no_losses", false)):
		var loss := _loss_for_plan(plan)
		if loss > 0:
			met = false
			plan["met"] = false
			feasible = false
			failed.append("项目目标要求无损，已损失 %d 枚" % loss)
	# 连续断补短胜：剩余回合不够凑满连续回合则视为不可行。
	if str(plan.get("id", "")) == "minor_streak" and not met:
		var pp := _progress_for_path(str(plan.get("progress_path", "minor")))
		var need := int(pp.get("need", 4))
		var streak := int(pp.get("streak", 0))
		var rem := int(victory.get("remaining_turns", 99))
		if streak < need and rem < need - streak:
			feasible = false
			failed.append("剩余 %d 回合不足以凑满连续 %d 回合断补" % [rem, need])
	if "loss_cap" in reqs and not negate and mode == "all":
		var lost2 := _loss_for_plan(plan)
		var cap2 := _loss_cap_for_plan(plan)
		if cap2 > 0 and lost2 > cap2:
			feasible = false
			plan["met"] = false
			met = false
			failed.append("累计损失 %d 超过上限 %d" % [lost2, cap2])
	plan["feasible"] = feasible
	var priority := float(int(plan.get("tier", 1)) * 100)
	if bool(plan.get("historical", false)):
		priority += 350.0 if difficulty == "historical" and plan.get("owner") == side and feasible else 2.0
	var pp3 := _progress_for_path(str(plan.get("progress_path", "")))
	if not pp3.is_empty():
		var need3 := int(pp3.get("need", 0))
		var streak3 := int(pp3.get("streak", 0))
		if need3 > 0 and streak3 >= need3 - 1 and not met:
			# 第 4 回合末仍断补即胜：先保这一回合末，优先级高于改打终局目标。
			priority += 260.0
	if mode == "score":
		# 分数计划始终有活干；只有最后回合仍未达最高档才不可行。
		if not met and int(state.turn) >= int(plan.get("latest_turn", state.turn)):
			feasible = false
		if not met and str(plan.get("owner", "")) == side:
			priority += 10.0
	if not feasible:
		priority -= 500.0
	if met and str(plan.get("id", "")) != "score_primary" and mode != "score":
		priority -= 20.0
	plan["_priority"] = priority


func _mirror_bands(bands: Array) -> Array:
	var out: Array = []
	for b in bands:
		if b is Dictionary:
			out.append({"min": -float(b.get("max", 9999.0)),
				"max": -float(b.get("min", -9999.0)),
				"text": str(b.get("text", ""))})
	out.sort_custom(func(a, b): return float(a.get("min", 0.0)) < float(b.get("min", 0.0)))
	return out


func _plan_met_raw(plan: Dictionary) -> bool:
	if plan.has("met"):
		return bool(plan.get("met", false))
	# 尚未评估的引用计划：临时按 mode 计算（negate_plans 场景不应成环）。
	var snapshot := plan.duplicate(true)
	_evaluate_plan(snapshot)
	return bool(snapshot.get("met", false))


func _find_plan(pid: String) -> Dictionary:
	for p in plans:
		if str(p.get("id", "")) == pid:
			return p
	return {}


func _band_rank(score: float, bands: Array) -> int:
	if bands.is_empty():
		return 0
	for i in range(bands.size()):
		var b = bands[i]
		if b is Dictionary and score >= float(b.get("min", -9999)) and score <= float(b.get("max", 9999)):
			return i
	return 0 if score < float((bands[0] as Dictionary).get("min", 0)) else bands.size() - 1


func _loss_for_plan(plan: Dictionary) -> int:
	var fallback := 0
	for rid in plan.get("requires", []):
		var path: Dictionary = _paths_meta.get(str(rid), {})
		if path.is_empty():
			continue
		var prog = path.get("progress", {})
		if not (prog is Dictionary) or not prog.has("lost"):
			continue
		var lost := int(prog.get("lost", 0))
		fallback = maxi(fallback, lost)
		# 5.12：exit_guards_minor 的 lost 只数 Irish/Gren；整组上限以 loss_cap 路径为准。
		if int(prog.get("cap", 0)) > 0:
			return lost
	return fallback


func _loss_cap_for_plan(plan: Dictionary) -> int:
	for rid in plan.get("requires", []):
		var path: Dictionary = _paths_meta.get(str(rid), {})
		if path.is_empty():
			continue
		var prog = path.get("progress", {})
		if prog is Dictionary and int(prog.get("cap", 0)) > 0:
			return int(prog.get("cap", 0))
	return 0


func _progress_for_path(pid: String) -> Dictionary:
	if pid == "":
		return {}
	var path: Dictionary = _paths_meta.get(pid, {})
	if path.is_empty():
		return {}
	var prog = path.get("progress", {})
	return prog if prog is Dictionary else {}


func _change_reason(old: Dictionary, new: Dictionary) -> String:
	if old.is_empty():
		return "初始计划"
	var why: Array = []
	if not bool(old.get("feasible", true)):
		why.append("原计划不可行：" + "；".join(old.get("failed", [])))
	if bool(new.get("met", false)) and not bool(old.get("met", false)):
		why.append("新计划当前已满足")
	if why.is_empty():
		why.append("条件变化重算")
	return "；".join(why)


func _scan_emergency(opp: Array) -> void:
	_opponent_emergency = false
	_plan_meta.clear()
	for plan in plans:
		_plan_meta[str(plan.get("id", ""))] = plan.duplicate(true)
	for plan in opp:
		var pid := str(plan.get("id", ""))
		if pid == "minor_streak" and str(plan.get("owner", "")) != side:
			var prog := _progress_for_path(str(plan.get("progress_path", "minor")))
			var need := int(prog.get("need", 4))
			var streak := int(prog.get("streak", 0))
			if need > 0 and streak >= maxi(1, need - 1):
				_opponent_emergency = true
				# 对手已连续断补 3 回合：本回合末必须恢复，优先级显著提高。
				emergency_mult = 3.0 if streak >= need - 1 else 1.8
				for path in _paths_meta.values():
					var kind := str(path.get("kind", ""))
					if kind == "blocked_supply" or kind == "blocked_supply_streak":
						for hx in path.get("hexes", []):
							if not emergency_hexes.has(str(hx)):
								emergency_hexes.append(str(hx))
		elif pid == "two_airfields" and str(plan.get("owner", "")) != side:
			# FJ 5.2 荷军防守：对方机场有效性变化由 evaluator 的路径权重处理；
			# 若有荷军 AA 覆盖削弱，保持常规权重。
			pass


func _build_goals() -> void:
	var covered_paths := {}
	var primary_id := str(primary.get("id", ""))
	# 先把本方主计划的所有需求路径按“未达成→推进、已达成→守备”入表。
	for plan in plans:
		if str(plan.get("owner", "")) != side:
			continue
		var is_primary := str(plan.get("id", "")) == primary_id
		var factor := 1.0 if is_primary else 0.4
		if not bool(plan.get("feasible", true)):
			factor *= 0.2
		if str(plan.get("mode", "")) == "score":
			_add_score_goals(factor)
			continue
		var req_ids: Array = plan.get("requires", [])
		var neg_plans: Array = plan.get("negate_plans", [])
		if not neg_plans.is_empty():
			for oid in neg_plans:
				var op := _find_plan(str(oid))
				var op_owner := str(op.get("owner", ""))
				if op_owner == "":
					op_owner = _other_side(side)
				for rid in op.get("requires", []):
					var path: Dictionary = _paths_meta.get(str(rid), {})
					if path.is_empty():
						continue
					covered_paths[str(rid)] = true
					_add_deny_path(path, factor, op_owner)
			continue
		for rid in req_ids:
			var path2: Dictionary = _paths_meta.get(str(rid), {})
			if path2.is_empty():
				continue
			covered_paths[str(rid)] = true
			if bool(plan.get("negate", false)):
				var plan_owner := str(plan.get("owner", side))
				_add_deny_path(path2, factor, _other_side(plan_owner))
				continue
			var ok := _req_met(plan, path2)
			if ok:
				if _is_holdable(path2):
					_add_hold(path2, factor * (1.0 if not bool(path2.get("ongoing", false)) else 1.2))
				if is_primary and (bool(path2.get("exit_path", false)) or str(path2.get("kind", "")) == "exit_steps"):
					exit_goal_met = true
			else:
				_add_goal(path2, factor * (1.2 if not bool(path2.get("ongoing", false)) else 1.6))
	# 对手路径（尤其 score 计划没有显式需求）：
	for pid in _paths_meta:
		if covered_paths.has(pid):
			continue
		var path3: Dictionary = _paths_meta[pid]
		if bool(path3.get("penalty", false)):
			continue
		var pid_side := str(path3.get("side", ""))
		if pid_side == side:
			# 己方路径且未在显式计划里：met→守，不 met→推进（只对 win/高权路径）。
			var base_w := maxf(0.5, float(path3.get("weight", 1.0))) * 0.65
			if bool(path3.get("met", false)):
				if _is_holdable(path3):
					_add_hold(path3, base_w)
			elif bool(path3.get("win", false)) or bool(path3.get("ongoing", false)):
				_add_goal(path3, base_w)
		else:
			# 对手路径：对手已达成→必须破坏（高优先）；未达成→轻量守备/阻挡。
			var bw := maxf(0.5, float(path3.get("weight", 1.0)))
			if bool(path3.get("met", false)):
				_add_goal(path3, bw * (0.9 if bool(path3.get("win", false)) else 0.55))
			elif bool(path3.get("win", false)) or bool(path3.get("ongoing", false)):
				_add_goal(path3, bw * 0.35)
	# 紧急补给恢复：放大目标格权重。
	if _opponent_emergency:
		for hx in emergency_hexes:
			if _goal_w.has(hx):
				_goal_w[hx] = float(_goal_w[hx]) * emergency_mult
			if _hold_w.has(hx):
				_hold_w[hx] = float(_hold_w[hx]) * emergency_mult
	# 预留的守备格不重复作为推进目标（目标已达成且只要守住）。
	for hx in _hold_w:
		if _goal_w.has(hx) and _hold_w[hx] > _goal_w[hx]:
			_goal_w.erase(hx)


func _add_score_goals(factor: float) -> void:
	for path in _paths_meta.values():
		if bool(path.get("penalty", false)) or str(path.get("kind", "")) == "west_penalty":
			continue
		var pside := str(path.get("side", ""))
		var w := maxf(0.5, float(path.get("weight", 1.0))) * factor
		if pside == side:
			if bool(path.get("met", false)):
				if _is_holdable(path):
					_add_hold(path, w)
			else:
				_add_goal(path, w * 1.3)
		else:
			if bool(path.get("met", false)):
				_add_goal(path, w * 1.1)
			elif bool(path.get("ongoing", false)) or bool(path.get("win", false)):
				_add_goal(path, w * 0.5)


func _other_side(owner: String) -> String:
	if state != null and state.profile != null and state.profile.has_method("side_ids"):
		for s in state.profile.side_ids():
			var ss := str(s)
			if ss != "" and ss != owner:
				return ss
	if owner != side:
		return side
	return ""


func _add_deny_path(path: Dictionary, factor: float, opponent: String) -> void:
	var w := maxf(0.5, float(path.get("weight", 1.0))) * factor
	if opponent == "":
		opponent = _other_side(side)
	if _path_met_for(opponent, path):
		# 对手正在达成/已达成：这是必须破坏的目标。
		_add_goal(path, w * 1.25)
	else:
		_add_hold(path, w * 0.65)


func _is_holdable(path: Dictionary) -> bool:
	if bool(path.get("exit_path", false)) or str(path.get("kind", "")) == "exit_steps":
		return false
	if str(path.get("kind", "")) in ["entry_only", "evac", "capture", "west_penalty", "win_all", "win_count"]:
		return false
	if str(path.get("kind", "")) == "blocked_supply_streak" or str(path.get("kind", "")) == "blocked_supply":
		return false
	return not (path.get("hexes", []) as Array).is_empty()


func _add_goal(path: Dictionary, w: float) -> void:
	if w <= 0.0:
		return
	# FJ 5.2：机场仍在荷军防空射程内时不能直接算控制，先压低抢机场权重，
	# 让解除防空/第三机场/另一胜法（政治目标）参与比较。
	if str(path.get("kind", "")) == "airfield":
		var blockers = path.get("aa_blockers", [])
		if blockers is Array and not blockers.is_empty():
			w *= 0.7
	for hx in path.get("hexes", []):
		var h := str(hx)
		if h == "" or not (state.hexes.has(h) or state.is_exit_hex(h)):
			continue
		_goal_w[h] = maxf(float(_goal_w.get(h, 0.0)), w)


func _add_hold(path: Dictionary, w: float) -> void:
	if w <= 0.0:
		return
	for hx in path.get("hexes", []):
		var h := str(hx)
		if h == "" or not state.hexes.has(h) or state.is_exit_hex(h):
			continue
		_hold_w[h] = maxf(float(_hold_w.get(h, 0.0)), w)


func _build_latest_actions() -> void:
	latest_actions.clear()
	if primary.is_empty():
		return
	if str(primary.get("mode", "")) == "score":
		# score：剩余回合本身就是最晚时点，再挑未达成的己方路径/对手 ongoing 路径。
		latest_actions.append({"action": "终局前达成分档目标", "path": "",
			"latest_turn": int(victory.get("last_turn", state.turn)),
			"reason": str(primary.get("label", ""))})
		for pid in _paths_meta:
			var path: Dictionary = _paths_meta[pid]
			if bool(path.get("ongoing", false)) and _is_active_path(path):
				latest_actions.append({"action": str(path.get("label", pid)),
					"path": pid, "latest_turn": int(state.turn),
					"reason": "逐回合目标，本回合末前必须%s" % (
						"达成" if str(path.get("side", "")) == side else "阻止")})
		return
	var src_plans: Array = [primary]
	var neg_ids: Array = primary.get("negate_plans", [])
	if not neg_ids.is_empty():
		src_plans.clear()
		for oid in neg_ids:
			var op := _find_plan(str(oid))
			if not op.is_empty():
				src_plans.append(op)
	var seen_req := {}
	for src in src_plans:
		var req_ids: Array = src.get("requires", [])
		for rid in req_ids:
			if seen_req.has(str(rid)):
				continue
			seen_req[str(rid)] = true
			var path2: Dictionary = _paths_meta.get(str(rid), {})
			if path2.is_empty():
				continue
			var done := _req_met(primary, path2)
			var kind := str(path2.get("kind", ""))
			if kind == "supply_trace_per_turn" and not done:
				latest_actions.append({"action": str(path2.get("label", rid)), "path": str(rid),
					"latest_turn": int(state.turn), "reason": "逐回合补给，本回合末前%s" % ("达成" if str(src.get("owner", "")) == side else "破坏")})
			elif kind == "blocked_supply_streak":
				var prog: Dictionary = path2.get("progress", {})
				var need := int(prog.get("need", 4))
				var streak := int(prog.get("streak", 0))
				var latest := int(state.turn) if streak >= need - 1 else int(state.turn) + maxi(0, need - 1 - streak)
				latest_actions.append({"action": str(path2.get("label", rid)), "path": str(rid),
					"latest_turn": latest,
					"reason": "连续断补 %d/%d，须保持本回合末仍断补" % [streak, need]})
			elif not done:
				var dl := int(path2.get("deadline_turn", 0))
				if dl <= 0:
					dl = int(primary.get("latest_turn", victory.get("last_turn", state.turn)))
				latest_actions.append({"action": str(path2.get("label", rid)), "path": str(rid),
					"latest_turn": dl,
					"reason": "未达成：%s" % ("；".join(primary.get("failed", [])) if kind == "" else "需在时点前完成")})
	latest_actions.sort_custom(func(a, b): return int(a.get("latest_turn", 999)) < int(b.get("latest_turn", 999)))


func _is_active_path(path: Dictionary) -> bool:
	var pside := str(path.get("side", ""))
	var met := bool(path.get("met", false))
	return (pside == side and not met) or (pside != side and met)


func _build_reserves() -> void:
	var keys: Array = _hold_w.keys()
	keys.sort_custom(func(a, b): return float(_hold_w[a]) > float(_hold_w[b]))
	for hx in keys:
		var h := str(hx)
		if not state.hexes.has(h) or state.is_exit_hex(h):
			continue
		var alive_units: Array = []
		for uid in state.unit_state:
			var u := str(uid)
			if state.is_on_map(u) and state.unit_side(u) == side \
					and str(state.unit_state[u].get("hex", "")) == h:
				alive_units.append(u)
		if alive_units.is_empty():
			continue
		alive_units.sort_custom(func(a, b): return state.printed_defense(a) > state.printed_defense(b))
		var need := 2 if state.is_enemy_zoc(h, side) else 1
		# 非接触目标，防御相近时优先让步兵驻守，避免整支快速主力坐在后方。
		if need==1 and difficulty!="recruit" and alive_units.size()>1:
			var strongest: String = alive_units[0]
			if state.printed_movement(strongest)>=9 or state.unit_def(strongest).get("exploit",false):
				for u in alive_units:
					if state.printed_movement(u)>=9 or state.unit_def(u).get("exploit",false) or state.is_oos(u) or state.is_dg(u):
						continue
					if not state.has_zoc(u) or state.is_artillery(u) or not state.regular_combat_unit(u) or state.is_bridging_unit(u):
						continue
					if state.effective_defense(u)>=maxf(1.0,0.7*state.effective_defense(strongest)):
						alive_units.erase(u)
						alive_units.push_front(u)
						break
		need = mini(need, alive_units.size())
		for i in need:
			var uid2 := str(alive_units[i])
			reserves[uid2] = {"hex": h, "need": need,
				"reason": "守住已达成目标 %s" % h,
				"release": "目标不再需要守备、失守或评估重算时解除"}


# ------------------------------------------------------------------ 对外接口
func goal_weights() -> Dictionary:
	ensure()
	return _goal_w


func hold_weights() -> Dictionary:
	ensure()
	return _hold_w


func is_reserved(uid: String) -> bool:
	ensure()
	return reserves.has(str(uid))


func reserve_reason(uid: String) -> String:
	ensure()
	var r = reserves.get(str(uid), {})
	return str(r.get("reason", "")) if r is Dictionary else ""


func reserved_hexes() -> Array:
	ensure()
	var out: Array = []
	for uid in reserves:
		var h := str((reserves[uid] as Dictionary).get("hex", ""))
		if h != "" and not out.has(h):
			out.append(h)
	return out


func exit_goal_reached() -> bool:
	ensure()
	return exit_goal_met


func is_emergency() -> bool:
	ensure()
	return _opponent_emergency


func supply_priority_mult() -> float:
	ensure()
	return emergency_mult if _opponent_emergency else 1.0


func primary_plan() -> Dictionary:
	ensure()
	return primary


func opponent_primary_plan() -> Dictionary:
	ensure()
	return opponent_primary


func change_log_entries() -> Array:
	ensure()
	return change_log


func best_abandoned_plan() -> Dictionary:
	ensure()
	return best_abandoned


func latest_action_turns() -> Array:
	ensure()
	return latest_actions


func plan_state() -> Dictionary:
	ensure()
	return {
		"operations": operations.snapshot(),
		"required_exit": corridor.required.keys(),
		"expected_relief": corridor.expected_relief.duplicate(true) if corridor.active else {},
		"roads": corridor.roads.duplicate(true),
		"road_points": traffic.points.duplicate(true),
		"orders": corridor.orders.duplicate(true),
		"exit_timing": corridor.timing.duplicate(true) if corridor.active else {},
		"primary": primary.duplicate(true),
		"opponent_primary": opponent_primary.duplicate(true),
		"latest_actions": latest_actions.duplicate(true),
		"reserves": reserves.duplicate(true),
		"change_log": change_log.duplicate(true),
		"best_abandoned": best_abandoned.duplicate(true),
		"emergency": _opponent_emergency,
		"exit_goal_met": exit_goal_met,
	}


func summary() -> String:
	ensure()
	if primary.is_empty():
		return "无战役计划"
	var text := "计划：%s" % str(primary.get("label", primary.get("id", "")))
	if operations.focus != "":
		text += " · %s %s" % ["重点守备" if operations.holding else "主要方向", operations.focus]
	if not latest_actions.is_empty():
		var first: Dictionary = latest_actions[0]
		text += " · 最晚 第 %d 回合：%s" % [int(first.get("latest_turn", 0)),
			str(first.get("action", ""))]
	if not reserves.is_empty():
		text += " · 预留 %d 枚" % reserves.size()
	if _opponent_emergency:
		text += " · 紧急恢复补给（×%.1f）" % emergency_mult
	if not best_abandoned.is_empty():
		text += " · 已放弃备选：%s" % str(best_abandoned.get("label", best_abandoned.get("id", "")))
	return text
