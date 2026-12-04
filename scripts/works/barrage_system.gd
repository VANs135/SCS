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
var barrages_turn: Dictionary = {}   # side -> barrages fired this turn
var artillery_cap: Dictionary = {}   # side -> allowed barrages this turn
var air_available: Dictionary = {}   # side -> scenario air strikes
var air_used: Dictionary = {}        # side -> air strikes used this turn
var air_targets_used: Dictionary = {}  # target hex -> true this turn


func reset_scenario(state) -> void:
	counts.clear()
	barrages_turn.clear()
	artillery_cap.clear()
	air_available.clear()
	air_used.clear()
	air_targets_used.clear()
	var air: Dictionary = state.scenario.get("airStrikes", {})
	for side in state.profile.side_ids():
		var s := str(side)
		air_available[s] = int(air.get(s, 0))
		air_used[s] = 0
		barrages_turn[s] = 0
		artillery_cap[s] = 0


func begin_turn(state) -> void:
	counts.clear()
	air_targets_used.clear()
	for side in state.profile.side_ids():
		var s := str(side)
		barrages_turn[s] = 0
		air_used[s] = 0
		var roll := 0
		if state.profile.artillery_cap_roll_needed(s, state.weather):
			roll = state.rng.randi_range(1, 6)
		artillery_cap[s] = state.profile.artillery_cap(s, state.weather, roll)


func begin_phase(state) -> void:
	if str(state.phase_key()) in ["barrage", "preBarrage"]:
		counts.clear()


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
	if int(barrages_turn.get(side, 0)) >= int(artillery_cap.get(side, 0)):
		return out
	var from := str(st.get("hex", ""))
	var range_hexes := int(state.unit_def(uid).get("range", 0))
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
		if state.profile.barrage_requires_spotter(side) \
				and not _has_friendly_adjacent(state, target, side):
			continue
		out.append(target)
	return out


func resolve_barrage(state, uid: String, target_hx: String) -> Dictionary:
	if not barrage_targets(state, uid).has(target_hx):
		return {"ok": false, "reason": "目标无效"}
	var side := str(state.unit_side(uid))
	var rating := int(state.effective_barrage(uid))
	var roll: int = state.rng.randi_range(1, 6)
	var mod := int(state.terrain_barrage_mod(target_hx))
	var result: Dictionary = state.profile.barrage_result(state.unit_def(uid), rating, roll, mod)
	var modified := int(result.get("modified", roll + mod))
	var dg := bool(result.get("dg", false))
	var step := bool(result.get("step", false))
	if dg:
		_apply_dg(state, target_hx, side)
	if step:
		_apply_step_loss(state, target_hx)
	state.unit_state[uid]["barraged_turn"] = int(state.turn)
	counts[target_hx] = int(counts.get(target_hx, 0)) + 1
	barrages_turn[side] = int(barrages_turn.get(side, 0)) + 1
	state.log_event("炮击 %s：%s 射 %d，骰 %d+%d=%d → %s%s" % [
		target_hx, state.unit_name(uid), rating, roll, mod, modified,
		("DG" if dg else "无效果"), (" + 减损" if step else "")])
	return {"ok": true, "roll": roll, "mod": mod, "modified": modified,
		"rating": rating, "dg": dg, "step": step}


func air_targets(state, side: String) -> Array:
	var out: Array = []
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
	var roll: int = state.rng.randi_range(1, 6)
	var mod := int(state.terrain_barrage_mod(target_hx))
	var result: Dictionary = state.profile.air_strike_result(side, rating, roll, mod)
	var modified := int(result.get("modified", roll + mod))
	var dg := bool(result.get("dg", false))
	var step := bool(result.get("step", false))
	if dg:
		_apply_dg(state, target_hx, side)
	if step:
		_apply_step_loss(state, target_hx)
	air_used[side] = int(air_used.get(side, 0)) + 1
	air_targets_used[target_hx] = true
	state.log_event("空袭 %s：骰 %d+%d=%d → %s%s" % [
		target_hx, roll, mod, modified,
		("DG" if dg else "无效果"), (" + 减损" if step else "")])
	return {"ok": true, "roll": roll, "mod": mod, "modified": modified,
		"rating": rating, "dg": dg, "step": step}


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
	for uid in state.enemy_units_at(hx, side):
		state.unit_state[uid]["dg"] = true


func _apply_step_loss(state, hx: String) -> void:
	for uid in state.hex_units(hx):
		if state.unit_steps(uid) > 1 and not bool(state.unit_state[uid].get("step_loss", false)):
			state.unit_state[uid]["step_loss"] = true
			state.log_event("炮击使 %s 减损" % state.unit_name(uid))
			return
