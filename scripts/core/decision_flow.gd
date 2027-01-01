class_name DecisionFlow
extends RefCounted

const Proto = preload("res://scripts/net/protocol.gd")

## 把 GameState 里散落的待选事项收成一份「谁选、能选什么、选完怎么继续」的描述。
##
## 独立于菜单、弹窗和场景树：裁判（MatchSession）只认这里的 kind/owner/options，
## 客户端按同一份描述画窗。首版覆盖罗斯托夫 2.2 实际会产出的待选：
##   战斗减损/撤退落点/撤退折损/推进、超堆叠、爆桥、增援取舍、炮击减损。
##
## 关键口径（方案 6.3）：行动方与选择方不是一回事。战斗仍属进攻方时，
## 守方可能要先选损失或撤退；本文件只给 owner，不替任何一席做决定。

const K_COMBAT_LOSS := "combat_loss"
const K_RETREAT_HOP := "retreat_hop"
const K_RETREAT_LOSS := "retreat_loss"
const K_ADVANCE := "advance"
const K_OVERSTACK := "overstack"
const K_BRIDGE := "bridge"
const K_REINFORCEMENT := "reinforcement"
const K_STEP_LOSS := "step_loss"

const ST_DEF_LOSS := "def_loss"
const ST_DEF_RETREAT := "def_retreat"
const ST_ATK_LOSS := "atk_loss"
const ST_ATK_RETREAT := "atk_retreat"
const ST_ADVANCE := "advance"
const ST_DONE := "done"


# ---------------------------------------------------------------- 战斗阶段推进

## 把不需要玩家选择的阶段直接走完，停在下一个待选或结束。
## combat = {"d": 掷骰结果, "stage": 阶段, "plan": 已定计划}
static func settle_combat(state, combat: Dictionary) -> void:
	if combat.is_empty() or not combat.has("d"):
		return
	var d: Dictionary = combat["d"]
	var guard := 0
	while guard < 8:
		guard += 1
		var stage := str(combat.get("stage", ST_DEF_LOSS))
		if stage == ST_DEF_LOSS:
			# 守方全是不可减损单位（如 FJ 1.10a 孤身将官/卡车等，容量为 0）时
			# 没有可答的减损待选；不能停在这里等一个永远不存在的窗口，直接记账进入下一段。
			if _loss_needed(d, "def") > 0 and not _loss_decision(state, d, "def").is_empty():
				return
			state.apply_combat_side(d, "def", _retreat_plan(combat, "def"))
			combat["stage"] = ST_DEF_RETREAT
			continue
		if stage == ST_DEF_RETREAT:
			if _retreat_busy(state):
				return
			if not d.has("def_steps_used"):
				state.apply_combat_side(d, "def", _retreat_plan(combat, "def"))
			if _retreat_busy(state):
				return
			combat["stage"] = ST_ATK_LOSS
			continue
		if stage == ST_ATK_LOSS:
			# 攻方同理：没有可承受减损的单位时不生成待选，直接进入下一段。
			if _loss_needed(d, "atk") > 0 and not _loss_decision(state, d, "atk").is_empty():
				return
			state.apply_combat_side(d, "atk", _retreat_plan(combat, "atk"))
			combat["stage"] = ST_ATK_RETREAT
			continue
		if stage == ST_ATK_RETREAT:
			if _retreat_busy(state):
				return
			if not d.has("atk_steps_used"):
				state.apply_combat_side(d, "atk", _retreat_plan(combat, "atk"))
			if _retreat_busy(state):
				return
			combat["stage"] = ST_ADVANCE
			continue
		if stage == ST_ADVANCE:
			# 突袭与单机一致：不弹推进选择窗，直接由裁判让全部参战单位推进 1 格。
			if bool(d.get("overrun", false)):
				state.finish_combat_advance(d, d.get("attacker_ids", []))
				combat["stage"] = ST_DONE
				return
			return
		combat["stage"] = ST_DONE
		return


## 当前战斗阶段的待选；没有待选返回空字典。
static func combat_decision(state, combat: Dictionary) -> Dictionary:
	if combat.is_empty() or not combat.has("d"):
		return {}
	var d: Dictionary = combat["d"]
	var stage := str(combat.get("stage", ""))
	if stage == ST_DEF_LOSS:
		return _loss_decision(state, d, "def")
	if stage == ST_ATK_LOSS:
		return _loss_decision(state, d, "atk")
	if stage == ST_ADVANCE:
		return _advance_decision(state, d, combat)
	return {}


## 战斗是否已经走完（推进也确认过）。
static func combat_done(combat: Dictionary) -> bool:
	return combat.is_empty() or str(combat.get("stage", "")) == ST_DONE


# ---------------------------------------------------------------- 棋盘待选

## GameState 自己挂着的待选。优先级：撤退折损/落点 > 超堆叠 > 爆桥 > 炮击减损 > 增援。
static func board_decision(state, step_pending: Dictionary = {}) -> Dictionary:
	# 撤退过程中的折损由拥有者自由指定承担单位（9.0b/d）
	if not state.retreat_loss_pending.is_empty():
		return _retreat_loss_decision(state)
	if not state.retreat_path_pending.is_empty():
		return _retreat_hop_decision(state)
	# 超堆叠：4.0a 只由拥有者选，不能让对手代选
	for side in ["axis", "soviet", "allied", "german"]:
		var entries: Array = state.overstack_entries(side)
		if not entries.is_empty():
			return _overstack_decision(state, entries[0], side)
	var bridge: Dictionary = state.bridge_pending()
	if not bridge.is_empty():
		return _bridge_decision(state, bridge)
	if not step_pending.is_empty():
		return step_loss_decision(step_pending)
	if state.reinforcement_hold_pending and not state.reinforcement_choices.is_empty():
		return _reinforcement_decision(state)
	return {}


static func needs_board_answer(state, step_pending: Dictionary = {}) -> bool:
	return not board_decision(state, step_pending).is_empty()


# ---------------------------------------------------------------- 战斗减损

static func _loss_needed(d: Dictionary, prefix: String) -> int:
	var loss := int(d.get("%s_loss" % prefix, 0))
	var retreat := int(d.get("%s_retreat" % prefix, 0))
	return loss + retreat


static func _loss_decision(state, d: Dictionary, prefix: String) -> Dictionary:
	if d.has("%s_steps_used" % prefix):
		return {}
	var loss := int(d.get("%s_loss" % prefix, 0))
	var retreat := int(d.get("%s_retreat" % prefix, 0))
	if loss + retreat <= 0:
		return {}
	var ids: Array = d.get("defender_ids" if prefix == "def" else "attacker_ids", [])
	var units: Array = []
	var capacity := 0
	for uid in ids:
		if not state.is_alive(str(uid)):
			continue
		var cap := int(state.loss_capacity(str(uid)))
		if cap <= 0:
			continue
		capacity += cap
		units.append({
			"uid": str(uid),
			"name": state.unit_name(str(uid)),
			"steps": int(state.unit_steps(str(uid))),
			"capacity": cap,
			"stepLost": bool(state.unit_state[str(uid)].get("step_loss", false)),
		})
	if units.is_empty():
		# 全是不可减损单位：只能按撤退处理
		return {}
	# 9.2：玩家可以把整段撤退改判成损失，因此步数上限就是撤退格数。
	var max_steps := retreat
	var min_units := maxi(0, loss + retreat - max_steps)
	var owner := _side_of_ids(state, ids, str(d.get("attack_side", "")))
	if prefix == "atk":
		owner = _side_of_ids(state, d.get("attacker_ids", []), owner)
	return {
		"kind": K_COMBAT_LOSS,
		"owner": owner,
		"stage": prefix,
		"options": {
			"loss": loss,
			"retreat": retreat,
			"units": units,
			"minUnits": min_units,
			"maxUnits": loss + retreat,
			"capacity": capacity,
			"target": str(d.get("target", "")),
		},
	}


# ---------------------------------------------------------------- 撤退

static func _retreat_busy(state) -> bool:
	return not state._retreat_resolution.is_empty() \
		or not state.retreat_loss_pending.is_empty() \
		or not state.retreat_path_pending.is_empty()


static func _retreat_hop_decision(state) -> Dictionary:
	var res: Dictionary = state._retreat_resolution
	var origin := str(res.get("origin", ""))
	var step := int(res.get("step", 0))
	var units: Array = []
	for raw in state.retreat_path_pending:
		var uid := str(raw)
		if not state.is_alive(uid):
			continue
		var cur := str(state.unit_state[uid]["hex"])
		var unit_origin: String = state.retreat_origin(uid)
		units.append({
			"uid": uid,
			"name": state.unit_name(uid),
			"from": cur,
			"origin": unit_origin,
			"hexes": state.retreat_next_hexes(uid, unit_origin, cur),
		})
	return {
		"kind": K_RETREAT_HOP,
		"owner": str(res.get("side", "")),
		"options": {"step": step, "steps": int(res.get("steps", 0)),
			"origin": origin, "units": units},
	}


static func _retreat_loss_decision(state) -> Dictionary:
	var e: Dictionary = state.retreat_loss_pending[0]
	var ids: Array = e.get("ids", [])
	var units: Array = []
	var available := 0
	for uid in ids:
		if not state.is_alive(str(uid)):
			continue
		var cap := int(state.loss_capacity(str(uid)))
		if cap <= 0:
			continue
		available += cap
		units.append({"uid": str(uid), "name": state.unit_name(str(uid)),
			"capacity": cap, "hex": str(state.unit_state[str(uid)]["hex"])})
	var required := mini(available, int(e.get("count", 0)))
	return {
		"kind": K_RETREAT_LOSS,
		"owner": str(e.get("side", "")),
		"options": {"count": required, "rawCount": int(e.get("count", 0)),
			"units": units, "queue": 0},
	}


# ---------------------------------------------------------------- 推进

static func _advance_decision(state, d: Dictionary, combat: Dictionary) -> Dictionary:
	if bool(d.get("overrun", false)):
		return {}
	var target := str(d.get("target", ""))
	var attackers: Array = d.get("attacker_ids", [])
	var steps := int(d.get("def_retreat", 0))
	# 守方被消灭/无撤退格（def_retreat=0）或 FJ 孤身将官/仅货物守军时，
	# combat_allows_advance 仍允许推进（1.10a 推进入格即俘获，与单机 _commit_choice 同口径）。
	if not state.combat_allows_advance(target, attackers):
		return {}
	var candidates: Array = []
	for uid in attackers:
		if not state.is_alive(str(uid)) or not state.regular_combat_unit(str(uid)):
			continue
		var from := str(state.unit_state[uid]["hex"])
		if state._advance_ok(str(uid), from, target):
			candidates.append({"uid": str(uid), "name": state.unit_name(str(uid)),
				"from": from})
	if candidates.is_empty():
		return {}
	return {
		"kind": K_ADVANCE,
		"owner": _side_of_ids(state, attackers, ""),
		"options": {"target": target, "units": candidates,
			"steps": maxi(1, steps), "overrun": bool(d.get("overrun", false))},
	}


# ---------------------------------------------------------------- 超堆叠 / 爆桥 / 增援 / 炮击

static func _overstack_decision(state, entry: Dictionary, side: String) -> Dictionary:
	var ids: Array = entry.get("ids", [])
	var units: Array = []
	for uid in ids:
		if state.is_alive(str(uid)):
			units.append({"uid": str(uid), "name": state.unit_name(str(uid))})
	return {
		"kind": K_OVERSTACK,
		"owner": side,
		"options": {"hex": str(entry.get("hex", "")),
			"excess": int(entry.get("excess", 0)), "units": units,
			"context": str(entry.get("context", "phase")), "side": side},
	}


static func _bridge_decision(state, b: Dictionary) -> Dictionary:
	# 桥数据是否带 side 由作品决定：INS 3.2 的桥只记桥面，不记决定方，
	# 决定方住在 profile.bridge_blast_side()（德军）。联机待选必须落到真席位，
	# 否则 owner 为空时任何答复都会被判 NOT_JOINED，整局卡死。
	var owner := str(b.get("side", ""))
	if owner == "" and state != null and state.profile != null \
			and state.profile.has_method("bridge_blast_side"):
		owner = str(state.profile.bridge_blast_side())
	return {
		"kind": K_BRIDGE,
		"owner": owner,
		"options": {"id": str(b.get("id", "")), "name": str(b.get("name", "")),
			"hex": str(b.get("hex", "")), "roll": b.get("roll", [])},
	}


static func _reinforcement_decision(state) -> Dictionary:
	var groups: Array = []
	for g in state.reinforcement_choices:
		groups.append({
			"index": int(g.get("index", 0)),
			"formation": str(g.get("formation", "")),
			"count": int(g.get("count", 0)),
			"areas": g.get("areas", []),
			"shift": int(g.get("shift", 0)),
			"entered": int(g.get("entered", 0)),
			"optional": bool(g.get("optional", false)),
			"vpCost": int(g.get("vpCost", 0)),
			"shiftable": bool(g.get("shiftable", false)),
			"cw": g.get("cw", []),
			"ccw": g.get("ccw", []),
		})
	return {
		"kind": K_REINFORCEMENT,
		"owner": str(state.active_side),
		"options": {"groups": groups},
	}


static func step_loss_decision(pending: Dictionary) -> Dictionary:
	var cands: Array = pending.get("candidates", [])
	var units: Array = []
	for u in cands:
		units.append({"uid": str(u), "name": str(u)})
	return {
		"kind": K_STEP_LOSS,
		"owner": "",   # 由 session 按 chooser 补
		"pending": pending,
		"options": {"hex": str(pending.get("hx", "")),
			"label": str(pending.get("label", "炮击")),
			"chooser": str(pending.get("chooser", "target")),
			"units": units},
	}


# ---------------------------------------------------------------- 校验与执行

## 校验一个答复并落账。返回 {ok, error, stage}；不合法时不改任何状态、不消耗骰子。
static func apply_answer(state, combat: Dictionary, decision: Dictionary,
		choice: Dictionary) -> Dictionary:
	var kind := str(decision.get("kind", ""))
	var options: Dictionary = decision.get("options", {})
	match kind:
		K_COMBAT_LOSS:
			return _apply_combat_loss(state, combat, decision, options, choice)
		K_RETREAT_HOP:
			return _apply_retreat_hop(state, options, choice)
		K_RETREAT_LOSS:
			return _apply_retreat_loss(state, options, choice)
		K_ADVANCE:
			return _apply_advance(state, combat, options, choice)
		K_OVERSTACK:
			return _apply_overstack(state, options, choice)
		K_BRIDGE:
			return _apply_bridge(state, options, choice)
		K_REINFORCEMENT:
			return _apply_reinforcement(state, options, choice)
		K_STEP_LOSS:
			return _apply_step_loss(state, decision, options, choice)
	return {"ok": false, "error": Proto.ERR_UNKNOWN_KIND}


static func _apply_combat_loss(state, combat: Dictionary, decision: Dictionary,
		options: Dictionary, choice: Dictionary) -> Dictionary:
	var stage := str(decision.get("stage", ""))
	var d: Dictionary = combat.get("d", {})
	if d.is_empty():
		return {"ok": false, "error": Proto.ERR_BAD_DECISION}
	var retreat := int(options.get("retreat", 0))
	var steps := int(choice.get("steps", retreat))
	if steps < 0 or steps > retreat:
		return {"ok": false, "error": Proto.ERR_BAD_DECISION}
	var required := int(options.get("loss", 0)) + retreat - steps
	# 8.0c：超出承受能力的损失忽略。客机按可承受步数确认，裁判端也按同一容量封顶；
	# 否则 D3r2 打 2 步守军（需 3 点、容量 2）会把合法的 2 点答复判成 BAD_DECISION。
	var capacity := int(options.get("capacity", 0))
	if not options.has("capacity"):
		for u in options.get("units", []):
			if u is Dictionary:
				capacity += int((u as Dictionary).get("capacity", 0))
	required = mini(required, maxi(0, capacity))
	var units: Array = choice.get("units", [])
	if not units is Array:
		return {"ok": false, "error": Proto.ERR_BAD_DECISION}
	if units.size() != required:
		return {"ok": false, "error": Proto.ERR_BAD_DECISION}
	var ids: Array = d.get("defender_ids" if stage == "def" else "attacker_ids", [])
	for raw in units:
		var uid := str(raw)
		if not ids.has(uid) or not state.is_alive(uid):
			return {"ok": false, "error": Proto.ERR_BAD_DECISION}
		if int(state.loss_capacity(uid)) <= 0:
			return {"ok": false, "error": Proto.ERR_BAD_DECISION}
	# 同一点数不能超过该单位的剩余步数（两步单位可以被同一次战斗连扣两点）。
	var per_unit := {}
	var stage_ids: Array = []
	for u in options.get("units", []):
		stage_ids.append(str((u as Dictionary).get("uid", "")))
	var assigned := {}
	var kind := "defense" if stage == "def" else "attack"
	for raw in units:
		var uid := str(raw)
		per_unit[uid] = int(per_unit.get(uid, 0)) + 1
		if int(per_unit[uid]) > int(state.loss_capacity(uid)):
			return {"ok": false, "error": Proto.ERR_BAD_DECISION}
		# 8.0a/8.0b：首点取印刷战力最高；之后先让还没损过的单位各吃一点。
		var legal: Array = state.loss_candidates(stage_ids, kind, assigned)
		if not legal.has(uid):
			return {"ok": false, "error": Proto.ERR_BAD_DECISION}
		assigned[uid] = int(assigned.get(uid, 0)) + 1
	var plan: Dictionary = combat.get("plan", {})
	plan["%s_steps" % stage] = steps
	plan["%s_loss_units" % stage] = units
	combat["plan"] = plan
	state.apply_combat_side(d, stage, _retreat_plan(combat, stage))
	combat["stage"] = ST_DEF_RETREAT if stage == "def" else ST_ATK_RETREAT
	return {"ok": true, "stage": str(combat["stage"])}


## 联机双方都是真人：撤退逐格由该方玩家选，不走自动选路。
static func _retreat_plan(combat: Dictionary, prefix: String) -> Dictionary:
	var plan: Dictionary = (combat.get("plan", {}) as Dictionary).duplicate(true)
	plan["%s_retreat_choice" % prefix] = true
	return plan


static func _apply_retreat_hop(state, options: Dictionary, choice: Dictionary) -> Dictionary:
	var paths = choice.get("paths", {})
	if not paths is Dictionary:
		return {"ok": false, "error": Proto.ERR_BAD_DECISION}
	var wanted: Array = []
	for unit in options.get("units", []):
		wanted.append(str(unit.get("uid", "")))
	if (paths as Dictionary).size() != wanted.size():
		return {"ok": false, "error": Proto.ERR_BAD_DECISION}
	var max_hops := maxi(1, int(options.get("steps", 1)) - int(options.get("step", 0)))
	var clean := {}
	for unit in options.get("units", []):
		var uid := str((unit as Dictionary).get("uid", ""))
		if not (paths as Dictionary).has(uid):
			return {"ok": false, "error": Proto.ERR_BAD_DECISION}
		var raw_route = (paths as Dictionary)[uid]
		var route: Array = []
		if raw_route is String:
			# 兼容旧客户端逐格答复：一格当成一条单步路径。
			if str(raw_route) != "":
				route.append(str(raw_route))
		elif raw_route is Array:
			if (raw_route as Array).size() > max_hops:
				return {"ok": false, "error": Proto.ERR_BAD_DECISION}
			for raw_hx in raw_route:
				route.append(str(raw_hx))
		else:
			return {"ok": false, "error": Proto.ERR_BAD_DECISION}
		if not state.is_alive(uid):
			return {"ok": false, "error": Proto.ERR_BAD_DECISION}
		var origin := str((unit as Dictionary).get("origin", ""))
		if origin == "":
			origin = str(state.retreat_origin(uid))
		var cur := str((unit as Dictionary).get("from", ""))
		if cur == "":
			cur = str((state.unit_state.get(uid, {}) as Dictionary).get("hex", ""))
		for hx in route:
			var legal: Array = state.retreat_next_hexes(uid, origin, cur)
			if not legal.has(hx):
				return {"ok": false, "error": Proto.ERR_BAD_DECISION}
			cur = hx
		clean[uid] = route
	state.resume_retreat(clean)
	return {"ok": true}


static func _apply_retreat_loss(state, options: Dictionary, choice: Dictionary) -> Dictionary:
	var order = choice.get("order", [])
	if not order is Array:
		return {"ok": false, "error": Proto.ERR_BAD_DECISION}
	var required := int(options.get("count", 0))
	if (order as Array).size() != required:
		return {"ok": false, "error": Proto.ERR_BAD_DECISION}
	var remaining := {}
	for unit in options.get("units", []):
		remaining[str(unit.get("uid", ""))] = int(unit.get("capacity", 0))
	for raw in order:
		var uid := str(raw)
		if not remaining.has(uid) or int(remaining[uid]) <= 0:
			return {"ok": false, "error": Proto.ERR_BAD_DECISION}
		remaining[uid] = int(remaining[uid]) - 1
	if not state.apply_retreat_loss(order):
		return {"ok": false, "error": Proto.ERR_ILLEGAL}
	return {"ok": true}


static func _apply_advance(state, combat: Dictionary, options: Dictionary,
		choice: Dictionary) -> Dictionary:
	var d: Dictionary = combat.get("d", {})
	var allowed: Array = []
	for unit in options.get("units", []):
		allowed.append(str(unit.get("uid", "")))
	var picked = choice.get("units", [])
	if not picked is Array:
		return {"ok": false, "error": Proto.ERR_BAD_DECISION}
	var chosen := {}
	for raw in picked:
		var uid := str(raw)
		if not allowed.has(uid):
			return {"ok": false, "error": Proto.ERR_BAD_DECISION}
		chosen[uid] = true
	var paths = choice.get("paths", {})
	if not paths is Dictionary:
		return {"ok": false, "error": Proto.ERR_BAD_DECISION}
	for raw_uid in (paths as Dictionary).keys():
		if not chosen.has(str(raw_uid)):
			return {"ok": false, "error": Proto.ERR_BAD_DECISION}
	var max_extra := maxi(0, int(options.get("steps", 1)) - 1)
	var target := str(options.get("target", ""))
	for raw in picked:
		var uid := str(raw)
		var route = (paths as Dictionary).get(uid, [])
		if not route is Array:
			return {"ok": false, "error": Proto.ERR_BAD_DECISION}
		if (route as Array).size() > max_extra:
			return {"ok": false, "error": Proto.ERR_BAD_DECISION}
		if not (route as Array).is_empty() and not state.can_advance_multiple(uid):
			return {"ok": false, "error": Proto.ERR_BAD_DECISION}
		var cur := target
		for raw_hx in route:
			var hx := str(raw_hx)
			if not state._advance_ok(uid, cur, hx):
				return {"ok": false, "error": Proto.ERR_BAD_DECISION}
			cur = hx
	state.finish_combat_advance(d, picked, paths)
	combat["stage"] = ST_DONE
	return {"ok": true}


static func _apply_overstack(state, options: Dictionary, choice: Dictionary) -> Dictionary:
	var picked = choice.get("units", [])
	if not picked is Array:
		return {"ok": false, "error": Proto.ERR_BAD_DECISION}
	if (picked as Array).size() != int(options.get("excess", 0)):
		return {"ok": false, "error": Proto.ERR_BAD_DECISION}
	var result: Dictionary = state.resolve_overstack_choice(str(options.get("hex", "")),
		str(options.get("side", "")), picked)
	if not bool(result.get("ok", false)):
		return {"ok": false, "error": Proto.ERR_BAD_DECISION,
			"detail": str(result.get("reason", ""))}
	return {"ok": true}


static func _apply_bridge(state, options: Dictionary, choice: Dictionary) -> Dictionary:
	if not choice.has("blow") or not (choice.get("blow") is bool):
		return {"ok": false, "error": Proto.ERR_BAD_DECISION}
	var result: Dictionary = state.resolve_bridge_decision(str(options.get("id", "")),
		bool(choice.get("blow", false)))
	if result.is_empty() or not bool(result.get("ok", false)):
		return {"ok": false, "error": Proto.ERR_ILLEGAL}
	return {"ok": true}


static func _apply_reinforcement(state, options: Dictionary, choice: Dictionary) -> Dictionary:
	var action := str(choice.get("action", ""))
	var side := str(state.active_side)
	if not bool(state.reinforcement_hold_pending):
		return {"ok": false, "error": Proto.ERR_BAD_DECISION}
	match action:
		"place":
			var index := int(choice.get("index", -1))
			var hx := str(choice.get("hex", ""))
			var uids = choice.get("uids", [])
			if hx == "" or not (uids is Array) or (uids as Array).is_empty():
				return {"ok": false, "error": Proto.ERR_BAD_DECISION}
			var batch: Dictionary = state._batch_at(index)
			if batch.is_empty() or str(batch.get("side", "")) != side:
				return {"ok": false, "error": Proto.ERR_BAD_DECISION}
			var clean: Array = []
			for raw in uids:
				var uid := str(raw)
				if uid == "" or clean.has(uid):
					return {"ok": false, "error": Proto.ERR_BAD_DECISION}
				clean.append(uid)
			var placed: Dictionary = state.place_reinforcement_units(index, hx, clean)
			if not bool(placed.get("ok", false)):
				return {"ok": false, "error": Proto.ERR_ILLEGAL,
					"detail": str(placed.get("reason", ""))}
			_refresh_reinforcement_choices(state)
			# 与单人 _on_reinf_pick_hex 相同：有 3.3 移区的作品整组落完就走；
			# 没有移区的作品停在窗里等玩家按「确认」。
			if state.reinforcement_choices.is_empty() and state.profile != null \
					and state.profile.reinforcement_shift_max() > 0:
				state.finish_reinforcement_decisions()
			return {"ok": true}
		"unplace":
			var index := int(choice.get("index", -1))
			var uid := str(choice.get("uid", ""))
			var batch: Dictionary = state._batch_at(index)
			if uid == "" or batch.is_empty() or str(batch.get("side", "")) != side:
				return {"ok": false, "error": Proto.ERR_BAD_DECISION}
			var back: Dictionary = state.unplace_reinforcement_unit(index, uid)
			if not bool(back.get("ok", false)):
				return {"ok": false, "error": Proto.ERR_ILLEGAL,
					"detail": str(back.get("reason", ""))}
			_refresh_reinforcement_choices(state)
			return {"ok": true}
		"confirm":
			state.finish_reinforcement_decisions()
			return {"ok": true}
	var index := int(choice.get("index", -1))
	if action not in ["enter", "cw", "ccw", "decline"]:
		return {"ok": false, "error": Proto.ERR_BAD_DECISION}
	# 「自动入场」一次铺开当前入场区的多组编制：按索引从后往前逐个落位，
	# 避免删除批次后索引前移；可选增援必须逐组决定，不能搭车。
	if action == "enter" and choice.has("indices"):
		var raw_indices = choice.get("indices", [])
		if not (raw_indices is Array) or (raw_indices as Array).is_empty():
			return {"ok": false, "error": Proto.ERR_BAD_DECISION}
		var indices: Array = []
		for raw in raw_indices:
			var idx := int(raw)
			if idx < 0 or indices.has(idx):
				return {"ok": false, "error": Proto.ERR_BAD_DECISION}
			var b: Dictionary = state._batch_at(idx)
			if b.is_empty() or str(b.get("side", "")) != side:
				return {"ok": false, "error": Proto.ERR_BAD_DECISION}
			if bool(b.get("optional", false)) and int(b.get("entered", 0)) == 0:
				return {"ok": false, "error": Proto.ERR_BAD_DECISION}
			indices.append(idx)
		indices.sort()
		indices.reverse()
		for idx in indices:
			if not state.resolve_reinforcement(int(idx), "enter"):
				return {"ok": false, "error": Proto.ERR_ILLEGAL}
		_refresh_reinforcement_choices(state)
		if state.reinforcement_choices.is_empty():
			state.finish_reinforcement_decisions()
		return {"ok": true}
	var batch: Dictionary = state._batch_at(index)
	if batch.is_empty() or str(batch.get("side", "")) != side:
		return {"ok": false, "error": Proto.ERR_BAD_DECISION}
	if not state.resolve_reinforcement(index, action):
		return {"ok": false, "error": Proto.ERR_ILLEGAL}
	# 已答复的组（入场、移区或放弃）必须从待选集合里消失；否则下一次
	# 决策仍会拿同一索引重复列出，房主/客机点完一组后还会看到旧组。
	_refresh_reinforcement_choices(state)
	if state.reinforcement_choices.is_empty():
		state.finish_reinforcement_decisions()
	return {"ok": true}


static func _refresh_reinforcement_choices(state) -> void:
	state.reinforcement_choices = state.reinforcement_groups_for(str(state.active_side))


static func _apply_step_loss(state, decision: Dictionary, options: Dictionary,
		choice: Dictionary) -> Dictionary:
	var uid := str(choice.get("unit", ""))
	var allowed := false
	for unit in options.get("units", []):
		if str(unit.get("uid", "")) == uid:
			allowed = true
			break
	if not allowed:
		return {"ok": false, "error": Proto.ERR_BAD_DECISION}
	var pending: Dictionary = decision.get("pending", {})
	if pending.is_empty() or not state.is_alive(uid):
		return {"ok": false, "error": Proto.ERR_BAD_DECISION}
	if state.finish_step_loss(pending, uid) == "":
		return {"ok": false, "error": Proto.ERR_ILLEGAL}
	return {"ok": true}


# ---------------------------------------------------------------- 工具

static func _side_of_ids(state, ids: Array, fallback: String) -> String:
	for uid in ids:
		if state.is_alive(str(uid)):
			return str(state.unit_side(str(uid)))
	if not ids.is_empty() and state.unit_state.has(str(ids[0])):
		return str(state.unit_side(str(ids[0])))
	return fallback
