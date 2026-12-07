class_name WorkBarrageSystem
extends RefCounted

## Work-layer executor for barrage and air strikes.
##
## SCS 1.8 contains neither system. The work profile supplies the phases,
## limits, target restrictions and result tables; this service owns the
## per-turn counters and the shared execution order (validate, roll, apply
## DG/step loss, record usage). GameState only delegates to it.

const HexGridScript = preload("res://scripts/core/hexgrid.gd")

var counts: Dictionary = {}          # target hex -> barrages resolved this phase
var declarations: Dictionary = {}   # target hex -> declared firing unit ids
var barrages_turn: Dictionary = {}   # side -> barrages fired this turn
var artillery_cap: Dictionary = {}   # side -> allowed barrages this turn
var air_available: Dictionary = {}   # side -> scenario air strikes
var air_used: Dictionary = {}        # side -> air strikes used this turn
var air_targets_used: Dictionary = {}  # target hex -> true in the current air scope
var air_used_key: String = ""          # turn/side/phase the flags belong to


func snapshot() -> Dictionary:
	return {
		"counts": counts.duplicate(),
		"declarations": declarations.duplicate(true),
		"barrages_turn": barrages_turn.duplicate(),
		"artillery_cap": artillery_cap.duplicate(),
		"air_available": air_available.duplicate(),
		"air_used": air_used.duplicate(),
		"air_targets_used": air_targets_used.duplicate(),
		"air_used_key": air_used_key,
	}


func restore(snap: Dictionary) -> void:
	if snap.is_empty():
		return
	counts = (snap.get("counts", {}) as Dictionary).duplicate()
	declarations = (snap.get("declarations", {}) as Dictionary).duplicate(true)
	barrages_turn = (snap.get("barrages_turn", {}) as Dictionary).duplicate()
	artillery_cap = (snap.get("artillery_cap", {}) as Dictionary).duplicate()
	air_available = (snap.get("air_available", {}) as Dictionary).duplicate()
	air_used = (snap.get("air_used", {}) as Dictionary).duplicate()
	air_targets_used = (snap.get("air_targets_used", {}) as Dictionary).duplicate()
	air_used_key = str(snap.get("air_used_key", ""))


func reset_scenario(state) -> void:
	counts.clear()
	declarations.clear()
	barrages_turn.clear()
	artillery_cap.clear()
	air_available.clear()
	air_used.clear()
	air_targets_used.clear()
	air_used_key = ""
	var air: Dictionary = state.scenario.get("airStrikes", {})
	for side in state.profile.side_ids():
		var s := str(side)
		air_available[s] = int(air.get(s, 0))
		air_used[s] = 0
		barrages_turn[s] = 0
		artillery_cap[s] = 0


func begin_turn(state) -> void:
	counts.clear()
	declarations.clear()
	air_targets_used.clear()
	air_used_key = ""
	for side in state.profile.side_ids():
		var s := str(side)
		barrages_turn[s] = 0
		air_used[s] = 0
		var roll := 0
		if state.profile.artillery_cap_roll_needed(s, state.weather):
			roll = state.roll_d6()
		artillery_cap[s] = state.profile.artillery_cap(s, state.weather, roll)


func begin_phase(state) -> void:
	if str(state.phase_key()) in ["barrage", "preBarrage"]:
		counts.clear()
		declarations.clear()
	# 1.6d 的锁定按“回合/方/阶段”计；换阶段时由 _sync_air_scope 自动放开。
	_sync_air_scope(state)


func _air_scope_key(state) -> String:
	return "%s/%s/%s" % [str(state.get("turn")), str(state.get("active_side")),
		str(state.phase_key())]


## 1.6：只有声明了入场格免疫的作品才需要问 GameState 哪些格是入场格。
func _immune_entry(state, hx: String) -> bool:
	var p = state.profile
	if p == null or not p.has_method("entry_hexes_immune") or not bool(p.entry_hexes_immune()):
		return false
	return state.has_method("is_entry_hex") and state.is_entry_hex(hx)


func _sync_air_scope(state) -> void:
	var key := _air_scope_key(state)
	if key != air_used_key:
		air_used_key = key
		air_targets_used.clear()


func artillery_cap_for(side: String) -> int:
	return int(artillery_cap.get(side, 0))


func air_remaining(state, side: String) -> int:
	var available := int(air_available.get(side, 0))
	var limit := int(state.profile.air_strike_limit(side, state.weather))
	var cap := mini(available, limit)
	return maxi(0, cap - int(air_used.get(side, 0)))


func barrage_targets(state, uid: String) -> Array:
	var out: Array = []
	if state.profile == null or not state.is_artillery(uid) or state.is_oos(uid):
		return out
	if state.effective_barrage(uid) <= 0:
		return out
	if not state.unit_state.has(uid):
		return out
	var st: Dictionary = state.unit_state[uid]
	if int(st.get("barraged_turn", -1)) == int(state.turn):
		return out
	var side := str(state.unit_side(uid))
	if not state.profile.barrage_phases(side).has(state.phase_key()):
		return out
	if state.has_method("ammo_can_fire") and not state.ammo_can_fire(uid):
		return out
	if int(barrages_turn.get(side, 0)) >= int(artillery_cap.get(side, 0)):
		return out
	var from := str(st.get("hex", ""))
	var range_hexes := int(state.unit_def(uid).get("range", 0))
	if state.has_method("printed_range"):
		range_hexes = int(state.printed_range(uid))
	var max_per_target := int(state.profile.barrage_max_per_target())
	for hx in state.hexes:
		var target := str(hx)
		if int(counts.get(target, 0)) >= max_per_target:
			continue
		if HexGridScript.distance(from, target) > range_hexes:
			continue
		if state.enemy_units_at(target, side).is_empty():
			continue
		if state.is_enemy_zoc(from, side) and HexGridScript.distance(from, target) > 1:
			continue
		if _immune_entry(state, target):
			continue
		if state.profile.barrage_requires_spotter(side) \
				and not _has_friendly_adjacent(state, target, side):
			continue
		out.append(target)
	return out


func declare_barrage(state, target_hx: String, uids: Array) -> Dictionary:
	if state.profile == null or not state.profile.barrage_declaration_required():
		return {"ok": true, "required": false, "uids": uids.duplicate()}
	if int(counts.get(target_hx, 0)) > 0:
		return {"ok": false, "reason": "目标已开始结算，不能再声明"}
	var declared: Array = declarations.get(target_hx, []).duplicate()
	var added: Array = []
	for raw_uid in uids:
		var uid := str(raw_uid)
		if declared.has(uid):
			continue
		for other_target in declarations:
			if str(other_target) != target_hx and declarations[other_target].has(uid):
				return {"ok": false, "reason": "单位已声明其他目标"}
		if not barrage_targets(state, uid).has(target_hx):
			return {"ok": false, "reason": "单位无法炮击该目标"}
		declared.append(uid)
		added.append(uid)
	declarations[target_hx] = declared
	return {"ok": true, "required": true, "uids": declared, "added": added}


func resolve_barrage(state, uid: String, target_hx: String) -> Dictionary:
	if not barrage_targets(state, uid).has(target_hx):
		return {"ok": false, "reason": "目标无效"}
	if state.profile.barrage_declaration_required() \
			and not declarations.get(target_hx, []).has(uid):
		return {"ok": false, "reason": "未在结算前声明"}
	if state.has_method("consume_ammo") and not state.consume_ammo(uid):
		return {"ok": false, "reason": "弹药耗尽，黄色炮兵不能射击"}
	var side := str(state.unit_side(uid))
	var rating := int(state.effective_barrage(uid))
	var roll: int = state.roll_d6()
	var mod := int(state.terrain_barrage_mod(target_hx))
	var result: Dictionary = state.profile.barrage_result(state.unit_def(uid), rating, roll, mod)
	var modified := int(result.get("modified", roll + mod))
	var dg := bool(result.get("dg", false))
	var step := bool(result.get("step", false))
	var kill: Dictionary = {}
	if dg:
		_apply_dg(state, target_hx, side)
		kill = _resolve_kill(state, target_hx, state.profile.barrage_kill_rule(state.unit_def(uid)), "炮击")
	if step:
		_apply_step_loss(state, target_hx)
	state.unit_state[uid]["barraged_turn"] = int(state.turn)
	counts[target_hx] = int(counts.get(target_hx, 0)) + 1
	barrages_turn[side] = int(barrages_turn.get(side, 0)) + 1
	state.log_event("炮击 %s：%s 射 %d，骰 %d+%d=%d → %s%s" % [
		target_hx, state.unit_name(uid), rating, roll, mod, modified,
		("DG" if dg else "无效果"), (" + 减损" if step else "")])
	return {"ok": true, "roll": roll, "mod": mod, "modified": modified,
		"rating": rating, "dg": dg, "step": step, "kill": kill}


func air_targets(state, side: String) -> Array:
	var out: Array = []
	_sync_air_scope(state)
	if state.profile == null or air_remaining(state, side) <= 0:
		return out
	if not state.profile.air_strike_phases(side).has(state.phase_key()):
		return out
	for hx in state.hexes:
		var target := str(hx)
		if air_targets_used.has(target):
			continue
		if state.enemy_units_at(target, side).is_empty():
			continue
		if _immune_entry(state, target):
			continue
		if not state.profile.air_strike_allowed(side, target):
			continue
		if state.profile.air_strike_requires_spotter(side) \
				and not _friendly_within(state, target, side,
					state.profile.air_strike_spotter_radius(side)):
			continue
		out.append(target)
	return out


func resolve_air_strike(state, side: String, target_hx: String) -> Dictionary:
	if not air_targets(state, side).has(target_hx):
		return {"ok": false, "reason": "目标无效"}
	var rating := int(state.profile.air_strike_rating(side))
	var roll: int = state.roll_d6()
	var mod := int(state.terrain_barrage_mod(target_hx))
	var result: Dictionary = state.profile.air_strike_result(side, rating, roll, mod)
	var modified := int(result.get("modified", roll + mod))
	var dg := bool(result.get("dg", false))
	var step := bool(result.get("step", false))
	var kill: Dictionary = {}
	if dg:
		_apply_dg(state, target_hx, side)
		kill = _resolve_kill(state, target_hx, state.profile.air_strike_kill_rule(side), "空袭")
	if step:
		_apply_step_loss(state, target_hx, "target", "空袭")
	air_used[side] = int(air_used.get(side, 0)) + 1
	air_targets_used[target_hx] = true
	state.log_event("空袭 %s：骰 %d+%d=%d → %s%s" % [
		target_hx, roll, mod, modified,
		("DG" if dg else "无效果"), (" + 减损" if step else "")])
	return {"ok": true, "roll": roll, "mod": mod, "modified": modified,
		"rating": rating, "dg": dg, "step": step, "kill": kill}


## 离图炮兵（INS-2.5）沿用同一套 DG / 减损 / Kill Roll，把三步开成公开方法，
## 免得两处各写一份结果结算。
func apply_dg(state, hx: String, side: String) -> void:
	_apply_dg(state, hx, side)


func apply_step_loss(state, hx: String, chooser: String = "target",
		label: String = "炮击", eliminate_last: bool = false) -> String:
	return _apply_step_loss(state, hx, chooser, label, eliminate_last)


func resolve_kill(state, hx: String, rule: Dictionary, label: String) -> Dictionary:
	return _resolve_kill(state, hx, rule, label)


func _has_friendly_adjacent(state, hx: String, side: String) -> bool:
	for nb in HexGridScript.neighbors(hx):
		if not state.hex_units_side(nb, side).is_empty():
			return true
	return false


func _friendly_within(state, hx: String, side: String, radius: int) -> bool:
	var seen := {hx: true}
	var frontier: Array = [hx]
	for _depth in radius:
		var nxt: Array = []
		for cur in frontier:
			for nb in HexGridScript.neighbors(cur):
				if seen.has(nb) or not state.hexes.has(nb):
					continue
				if not state.hex_units_side(nb, side).is_empty():
					return true
				seen[nb] = true
				nxt.append(nb)
		frontier = nxt
	return false


func _apply_dg(state, hx: String, side: String) -> void:
	var hit := false
	for uid in state.enemy_units_at(hx, side):
		state.unit_state[uid]["dg"] = true
		hit = true
	# DG units drop their control area, so the ZOC view has to be recomputed.
	if hit and state.has_method("invalidate_zoc"):
		state.invalidate_zoc()


func _resolve_kill(state, hx: String, rule: Dictionary, label: String) -> Dictionary:
	if rule.is_empty():
		return {}
	var success: Array = rule.get("success", [])
	var chooser := str(rule.get("chooser", "target"))
	var roll: int = state.roll_d6()
	var hit := false
	for value in success:
		if int(value) == roll:
			hit = true
			break
	var killed := ""
	if hit:
		killed = _apply_step_loss(state, hx, chooser, label,
			state.profile.barrage_can_eliminate_last_step())
	return {"roll": roll, "hit": hit, "chooser": chooser, "unit": killed}


func _apply_step_loss(state, hx: String, chooser: String = "target",
		label: String = "炮击", eliminate_last: bool = false) -> String:
	var candidates: Array = []
	for uid in state.hex_units(hx):
		if eliminate_last or (state.unit_steps(uid) > 1 \
				and not bool(state.unit_state[uid].get("step_loss", false))):
			candidates.append(uid)
	if candidates.is_empty():
		return ""
	var pick := str(candidates[0])
	if chooser == "firing":
		var best := -1.0
		for uid in candidates:
			var defense := float(state.printed_defense(str(uid)))
			if defense > best:
				best = defense
				pick = str(uid)
	if state.unit_steps(pick) <= 1 or bool(state.unit_state[pick].get("step_loss", false)):
		state.eliminate_unit(pick)
	else:
		state.unit_state[pick]["step_loss"] = true
		state.log_event("%s使 %s 减损" % [label, state.unit_name(pick)])
	return pick
