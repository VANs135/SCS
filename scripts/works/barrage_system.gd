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
var declared_air: Dictionary = {}   # target hex -> side committing an air strike
var barrages_turn: Dictionary = {}   # side -> barrages fired this turn
var artillery_cap: Dictionary = {}   # side -> allowed barrages this turn
var air_available: Dictionary = {}   # side -> scenario air strikes
var air_split: Dictionary = {}       # side -> regular strikes split into breakdowns
var air_split_set: Dictionary = {}   # side -> true once the split decision is made
var air_used: Dictionary = {}        # side -> air strikes used this turn (both kinds)
var air_breakdown_used: Dictionary = {}  # side -> breakdown counters used this turn
var air_targets_used: Dictionary = {}  # target hex -> true in the current air scope
var air_committed: Dictionary = {}     # target hex -> {left, breakdown, side}
var air_used_key: String = ""          # turn/side/phase the flags belong to


func snapshot() -> Dictionary:
	return {
		"counts": counts.duplicate(),
		"declarations": declarations.duplicate(true),
		"declared_air": declared_air.duplicate(),
		"barrages_turn": barrages_turn.duplicate(),
		"artillery_cap": artillery_cap.duplicate(),
		"air_available": air_available.duplicate(),
		"air_split": air_split.duplicate(),
		"air_split_set": air_split_set.duplicate(),
		"air_used": air_used.duplicate(),
		"air_breakdown_used": air_breakdown_used.duplicate(),
		"air_targets_used": air_targets_used.duplicate(),
		"air_committed": air_committed.duplicate(true),
		"air_used_key": air_used_key,
	}


func restore(snap: Dictionary) -> void:
	if snap.is_empty():
		return
	counts = (snap.get("counts", {}) as Dictionary).duplicate()
	declarations = (snap.get("declarations", {}) as Dictionary).duplicate(true)
	declared_air = (snap.get("declared_air", {}) as Dictionary).duplicate()
	barrages_turn = (snap.get("barrages_turn", {}) as Dictionary).duplicate()
	artillery_cap = (snap.get("artillery_cap", {}) as Dictionary).duplicate()
	air_available = (snap.get("air_available", {}) as Dictionary).duplicate()
	air_split = (snap.get("air_split", {}) as Dictionary).duplicate()
	air_split_set = (snap.get("air_split_set", {}) as Dictionary).duplicate()
	air_used = (snap.get("air_used", {}) as Dictionary).duplicate()
	air_breakdown_used = (snap.get("air_breakdown_used", {}) as Dictionary).duplicate()
	air_targets_used = (snap.get("air_targets_used", {}) as Dictionary).duplicate()
	air_committed = (snap.get("air_committed", {}) as Dictionary).duplicate(true)
	air_used_key = str(snap.get("air_used_key", ""))


func reset_scenario(state) -> void:
	counts.clear()
	declarations.clear()
	declared_air.clear()
	barrages_turn.clear()
	artillery_cap.clear()
	air_available.clear()
	air_split.clear()
	air_split_set.clear()
	air_used.clear()
	air_breakdown_used.clear()
	air_targets_used.clear()
	air_committed.clear()
	air_used_key = ""
	var air: Dictionary = state.scenario.get("airStrikes", {})
	for side in state.profile.side_ids():
		var s := str(side)
		air_available[s] = int(air.get(s, 0))
		air_split[s] = 0
		air_split_set[s] = false
		air_used[s] = 0
		barrages_turn[s] = 0
		artillery_cap[s] = 0


func begin_turn(state) -> void:
	counts.clear()
	declarations.clear()
	declared_air.clear()
	air_targets_used.clear()
	air_committed.clear()
	air_used_key = ""
	for side in state.profile.side_ids():
		var s := str(side)
		barrages_turn[s] = 0
		air_split[s] = 0
		air_split_set[s] = false
		air_used[s] = 0
		air_breakdown_used[s] = 0
		var roll := 0
		if state.profile.artillery_cap_roll_needed(s, state.weather):
			roll = state.roll_d6()
		artillery_cap[s] = state.profile.artillery_cap(s, state.weather, roll)


func begin_phase(state) -> void:
	if str(state.phase_key()) in ["barrage", "preBarrage"]:
		counts.clear()
		declarations.clear()
		declared_air.clear()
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
		air_committed.clear()


func artillery_cap_for(side: String) -> int:
	return int(artillery_cap.get(side, 0))


## 1.9b breakdowns: a work declares how many breakdown counters it may create
## per turn (AFB: 6 German / 4 Soviet).  Base 0 = the work has no breakdowns.
func air_breakdown_limit(state, side: String) -> int:
	var p = state.profile
	if p == null or not p.has_method("air_breakdown_limit"):
		return 0
	return int(p.air_breakdown_limit(side))


## 1.9b: the player decides at the air-strike roll how many regular Air Strikes
## to split; each split strike yields two breakdown counters.
func air_split_of(side: String) -> int:
	return int(air_split.get(side, 0))


func air_split_max(state, side: String) -> int:
	if state.profile == null:
		return 0
	var available := mini(int(air_available.get(side, 0)),
		int(state.profile.air_strike_limit(side, state.weather)))
	return maxi(0, mini(available, int(air_breakdown_limit(state, side) / 2)))


func declare_air_split(state, side: String, count: int) -> Dictionary:
	_sync_air_scope(state)
	if state.phase_key() != "reinforcement":
		return {"ok": false, "reason": "拆分只能在增援阶段掷空袭骰时决定（1.9b）"}
	if int(air_used.get(side, 0)) != 0:
		return {"ok": false, "reason": "空袭已经开始使用，不能再拆分（1.9b）"}
	if bool(air_split_set.get(side, false)):
		return {"ok": false, "reason": "本回合的拆分已经决定，不能再改（1.9b）"}
	var top := air_split_max(state, side)
	if count < 0 or count > top:
		return {"ok": false, "reason": "本回合最多拆 %d 枚" % top}
	air_split[side] = count
	air_split_set[side] = true
	state.log_event("%s 空袭拆分：%d 枚正牌拆成 %d 枚拆分子（1.9b）" % [
		state.side_name(side), count, 2 * count])
	return {"ok": true, "split": count, "breakdowns": 2 * count}


func air_breakdowns_made(state, side: String) -> int:
	return mini(2 * air_split_of(side), air_breakdown_limit(state, side))


## Regular counters still unspent, before counting strikes already named.
func _air_regular_base(state, side: String) -> int:
	if state.profile == null:
		return 0
	var available := mini(int(air_available.get(side, 0)),
		int(state.profile.air_strike_limit(side, state.weather)))
	var used_regular := int(air_used.get(side, 0)) - int(air_breakdown_used.get(side, 0))
	return maxi(0, available - air_split_of(side) - used_regular)


func _air_breakdown_base(state, side: String) -> int:
	return maxi(0, air_breakdowns_made(state, side) - int(air_breakdown_used.get(side, 0)))


## Counters that may still be handed to a new target hex (named ones reserved).
func air_regular_left(state, side: String) -> int:
	return maxi(0, _air_regular_base(state, side) - _air_pending_regular())


func air_breakdown_left(state, side: String) -> int:
	return maxi(0, _air_breakdown_base(state, side) - _air_pending_breakdowns())


## Total counters still available this turn, including strikes already named.
func air_remaining(state, side: String) -> int:
	return _air_regular_base(state, side) + _air_breakdown_base(state, side)


## 1.9: “Unused Air Strikes cannot be saved from turn to turn.”  When the last
## air-strike phase of this player turn closes, all counters still on hand go
## away; a German keeps them from Movement into Exploitation, not beyond.
func expire_air(state, side: String) -> void:
	_sync_air_scope(state)
	var available := int(air_available.get(side, 0))
	var split := air_split_of(side)
	var used_regular := int(air_used.get(side, 0)) - int(air_breakdown_used.get(side, 0))
	# Leave exactly the split/regular counters already consumed; every unused
	# regular counter and every unused breakdown half disappears.
	air_available[side] = mini(available, split + used_regular)
	air_breakdown_used[side] = air_breakdowns_made(state, side)
	air_targets_used.clear()
	air_committed.clear()


## Kept for the shell's counter display: breakdown counters still available.
func air_breakdown_remaining(state, side: String) -> int:
	return air_breakdown_left(state, side)


func air_committed_left(hx: String) -> int:
	var e = air_committed.get(hx, {})
	return int((e as Dictionary).get("left", 0)) if e is Dictionary else 0


func air_committed_breakdown(hx: String) -> bool:
	var e = air_committed.get(hx, {})
	return bool((e as Dictionary).get("breakdown", false)) if e is Dictionary else false


func air_pending_hexes() -> Array:
	var out: Array = []
	for hx in air_committed:
		if int((air_committed[hx] as Dictionary).get("left", 0)) > 0:
			out.append(str(hx))
	out.sort()
	return out


func _air_pending_regular() -> int:
	var n := 0
	for hx in air_committed:
		var e: Dictionary = air_committed[hx]
		if int(e.get("left", 0)) > 0 and not bool(e.get("breakdown", false)):
			n += int(e.get("left", 0))
	return n


func _air_pending_breakdowns() -> int:
	var n := 0
	for hx in air_committed:
		var e: Dictionary = air_committed[hx]
		if int(e.get("left", 0)) > 0 and bool(e.get("breakdown", false)):
			n += 1
	return n


func barrage_targets(state, uid: String) -> Array:
	var out: Array = []
	if state.profile == null or not state.is_alive(uid) or not state.can_barrage(uid):
		return out
	if state.effective_barrage(uid) <= 0:
		return out
	if not state.unit_state.has(uid):
		return out
	var st: Dictionary = state.unit_state[uid]
	if int(st.get("barraged_turn", -1)) == int(state.turn):
		return out
	if state.profile.has_method("barrage_unit_allowed") and not state.profile.barrage_unit_allowed(state, uid):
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
	_sync_air_scope(state)
	# 炮击目标只可能是敌军所在格，直接用敌军格集合当候选表，避免逐格重扫全部单位。
	var scan := _candidate_hexes(state, side)
	for hx in scan:
		var target := str(hx)
		if int(counts.get(target, 0)) >= max_per_target:
			continue
		if state.profile.barrage_declaration_required() and air_targets_used.has(target) \
				and not declarations.get(target, []).has(uid):
			continue
		if HexGridScript.distance(from, target) > range_hexes:
			continue
		if state.enemy_units_at(target, side).is_empty():
			continue
		# 3.3：舰船只能被空中弹幕攻击，地面炮兵不应把它们当候选目标。
		if state.enemy_units_at(target, side).all(func(enemy): return state.unit_class(enemy) == "ship"):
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


func declare_barrage(state, target_hx: String, uids: Array, air_side: String = "") -> Dictionary:
	if state.profile == null or not state.profile.barrage_declaration_required():
		return {"ok": true, "required": false, "uids": uids.duplicate()}
	_sync_air_scope(state)
	if int(counts.get(target_hx, 0)) > 0 or air_targets_used.has(target_hx):
		return {"ok": false, "reason": "目标已开始结算，不能再声明"}
	if air_side != "" and (not state.profile.barrage_phases(air_side).has(state.phase_key()) \
			or not air_can_name(state, air_side, target_hx)):
		return {"ok": false, "reason": "空袭无法加入此炮击"}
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
	if declared.size() > int(state.profile.barrage_max_per_target()):
		return {"ok": false, "reason": "超出每目标炮击上限"}
	declarations[target_hx] = declared
	if air_side != "":
		declared_air[target_hx] = air_side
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
	if state.profile.has_method("resolve_individual_barrage"):
		_spend_ground_barrage(state, uid, target_hx, side)
		return state.profile.resolve_individual_barrage(state, uid, target_hx, rating)
	var roll: int = state.roll_d6()
	var mod := int(state.terrain_barrage_mod(target_hx))
	var result: Dictionary = state.profile.barrage_result(state.unit_def(uid), rating, roll, mod)
	var modified := int(result.get("modified", roll + mod))
	var dg := bool(result.get("dg", false))
	var step := bool(result.get("step", false))
	var kill: Dictionary = {}
	var step_choice: Dictionary = {}
	if dg:
		_apply_dg(state, target_hx, side)
		kill = _resolve_kill(state, target_hx,
			state.profile.barrage_kill_rule(state.unit_def(uid)), "炮击", side)
	if step:
		var sr := begin_step_loss(state, target_hx, "target", "炮击",
			state.profile.barrage_can_eliminate_last_step(), side)
		if sr.has("pending"):
			step_choice = sr["pending"]
	_spend_ground_barrage(state, uid, target_hx, side)
	state.log_event("炮击 %s：%s 射 %d，骰 %d+%d=%d → %s%s" % [
		target_hx, state.unit_name(uid), rating, roll, mod, modified,
		("DG" if dg else "无效果"), (" + 减损" if step else "")])
	var out := {"ok": true, "roll": roll, "mod": mod, "modified": modified,
		"rating": rating, "dg": dg, "step": step, "kill": kill}
	if not step_choice.is_empty():
		out["step_choice"] = step_choice
	return out


func _spend_ground_barrage(state, uid: String, target: String, side: String) -> void:
	state.unit_state[uid]["barraged_turn"] = int(state.turn)
	counts[target] = int(counts.get(target, 0)) + 1
	barrages_turn[side] = int(barrages_turn.get(side, 0)) + 1


## 1.9: a hex can take any number of Air Strikes, but every one of them has to be
## named before the first is resolved, so a hex that already has strikes committed
## is not offered again; the board keeps asking to resolve what is still pending.
func air_targets(state, side: String) -> Array:
	var out: Array = []
	_sync_air_scope(state)
	if state.profile == null:
		return out
	# 1.9：点名后未结算的空袭已经占住额度；没有空闲的正牌或拆分子就不该再点名。
	if air_regular_left(state, side) + air_breakdown_left(state, side) <= 0:
		return out
	if not state.profile.air_strike_phases(side).has(state.phase_key()):
		return out
	for target in _candidate_hexes(state, side):
		if air_targets_used.has(target) or air_committed.has(target):
			continue
		if _air_target_ok(state, side, str(target)):
			out.append(str(target))
	return out


## 炮击/空袭的候选格：只有敌军所在的格才可能成为目标。
## 旧的点测试桩没有 `enemy_hex_set` 就退回全图（只有测试会走到）。
func _candidate_hexes(state, side: String) -> Array:
	if not state.has_method("enemy_hex_set"):
		return state.hexes
	var out: Array = (state.enemy_hex_set(side) as Dictionary).keys()
	out.sort()
	return out


## 单格版 `air_targets().has(hx)`：每次刷新盘面都要问“这格还能不能再点名空袭”，
## 不能为此重建整张合法目标表。
func air_can_name(state, side: String, target_hx: String) -> bool:
	if target_hx == "":
		return false
	_sync_air_scope(state)
	if state.profile == null:
		return false
	if air_regular_left(state, side) + air_breakdown_left(state, side) <= 0:
		return false
	if air_targets_used.has(target_hx) or air_committed.has(target_hx):
		return false
	return _air_target_ok(state, side, target_hx)


func _air_target_ok(state, side: String, target: String) -> bool:
	if state.profile == null or not state.hexes.has(target):
		return false
	if not state.profile.air_strike_phases(side).has(state.phase_key()):
		return false
	if state.profile.barrage_declaration_required() \
			and state.profile.barrage_phases(side).has(state.phase_key()) \
			and int(counts.get(target, 0)) > 0 and declared_air.get(target, "") != side:
		return false
	if state.enemy_units_at(target, side).is_empty():
		return false
	if _immune_entry(state, target):
		return false
	if not state.profile.air_strike_allowed(side, target):
		return false
	if state.profile.air_strike_requires_spotter(side) \
			and not _friendly_within(state, target, side,
				state.profile.air_strike_spotter_radius(side)):
		return false
	return true


## 1.9 declaration.  A batch of regular strikes on one hex, or a single breakdown
## strike (1.9b: breakdowns may not share a hex with any other Air Strike).
func declare_air_strike(state, side: String, target_hx: String, count: int,
		as_breakdown: bool = false) -> Dictionary:
	_sync_air_scope(state)
	if air_committed.has(target_hx) or air_targets_used.has(target_hx):
		return {"ok": false, "reason": "该格本阶段已经点名过空袭"}
	if count < 1:
		return {"ok": false, "reason": "至少要投入 1 枚"}
	if as_breakdown and count != 1:
		return {"ok": false, "reason": "拆分子只能单独使用（1.9b）"}
	if not _air_target_ok(state, side, target_hx):
		return {"ok": false, "reason": "目标无效"}
	if as_breakdown:
		if air_breakdown_left(state, side) <= 0:
			return {"ok": false, "reason": "本回合拆分子已用完"}
	else:
		if count > air_regular_left(state, side):
			return {"ok": false, "reason": "本回合正牌空袭不足"}
	air_committed[target_hx] = {"left": count, "breakdown": as_breakdown, "side": side}
	return {"ok": true, "left": count, "breakdown": as_breakdown}


func resolve_air_strike(state, side: String, target_hx: String) -> Dictionary:
	_sync_air_scope(state)
	var entry = air_committed.get(target_hx, {})
	var committed := entry is Dictionary and not (entry as Dictionary).is_empty()
	if committed:
		if str((entry as Dictionary).get("side", side)) != side:
			return {"ok": false, "reason": "该格空袭属于另一方"}
		if int((entry as Dictionary).get("left", 0)) <= 0:
			return {"ok": false, "reason": "该格空袭已结算完毕"}
	elif not _air_target_ok(state, side, target_hx):
		return {"ok": false, "reason": "目标无效"}
	var as_breakdown := bool((entry as Dictionary).get("breakdown", false)) if committed else false
	if as_breakdown:
		if _air_breakdown_base(state, side) <= 0:
			return {"ok": false, "reason": "本回合拆分子已用完"}
	else:
		if _air_regular_base(state, side) <= 0:
			return {"ok": false, "reason": "本回合空袭不足"}
	var rating := int(state.profile.air_strike_rating(side))
	if as_breakdown:
		rating = int(state.profile.air_strike_breakdown_rating(side))
	var roll: int = state.roll_d6()
	var mod := int(state.terrain_barrage_mod(target_hx))
	if state.profile != null and state.profile.has_method("air_strike_barrage_mod"):
		mod = int(state.profile.air_strike_barrage_mod(target_hx, mod))
	var result: Dictionary = state.profile.air_strike_result(side, rating, roll, mod)
	var modified := int(result.get("modified", roll + mod))
	var dg := bool(result.get("dg", false))
	var step := bool(result.get("step", false))
	var kill: Dictionary = {}
	var step_choice: Dictionary = {}
	if dg:
		_apply_dg(state, target_hx, side)
		var rule: Dictionary = state.profile.air_strike_kill_rule(side)
		if bool(rule.get("per_unit", false)):
			kill = _resolve_air_kill_per_unit(state, target_hx, rule, "空袭", side)
		else:
			kill = _resolve_kill(state, target_hx, rule, "空袭", side)
	if step:
		var sr := begin_step_loss(state, target_hx, state.profile.air_step_loss_chooser(), "空袭",
			state.profile.barrage_can_eliminate_last_step(), side)
		if sr.has("pending"):
			step_choice = sr["pending"]
	air_used[side] = int(air_used.get(side, 0)) + 1
	if as_breakdown:
		air_breakdown_used[side] = int(air_breakdown_used.get(side, 0)) + 1
	var left := int((entry as Dictionary).get("left", 0)) if committed else 1
	left -= 1
	if left > 0 and committed:
		(entry as Dictionary)["left"] = left
		air_committed[target_hx] = entry
	else:
		air_committed.erase(target_hx)
		air_targets_used[target_hx] = true
	state.log_event("空袭 %s：骰 %d+%d=%d → %s%s" % [
		target_hx, roll, mod, modified,
		("DG" if dg else "无效果"), (" + 减损" if step else "")])
	var out := {"ok": true, "roll": roll, "mod": mod, "modified": modified,
		"rating": rating, "dg": dg, "step": step, "kill": kill, "breakdown": as_breakdown}
	if not step_choice.is_empty():
		out["step_choice"] = step_choice
	return out


## 离图炮兵（INS-2.5）沿用同一套 DG / 减损 / Kill Roll，把三步开成公开方法，
## 免得两处各写一份结果结算。
func apply_dg(state, hx: String, side: String) -> void:
	_apply_dg(state, hx, side)


func apply_step_loss(state, hx: String, chooser: String = "target",
		label: String = "炮击", eliminate_last: bool = false,
		firing_side: String = "") -> String:
	return _apply_step_loss(state, hx, chooser, label, eliminate_last, firing_side)


func resolve_kill(state, hx: String, rule: Dictionary, label: String,
		firing_side: String = "") -> Dictionary:
	return _resolve_kill(state, hx, rule, label, firing_side)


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


func _resolve_kill(state, hx: String, rule: Dictionary, label: String,
		firing_side: String = "") -> Dictionary:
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
	var out := {"roll": roll, "hit": hit, "chooser": chooser, "unit": ""}
	if hit:
		var r := begin_step_loss(state, hx, chooser, label,
			state.profile.barrage_can_eliminate_last_step(), firing_side)
		if r.has("pending"):
			# 1.10a：两枚以上候选 → 不替玩家选，挂起等点选。
			out["choice"] = r["pending"]
		else:
			out["unit"] = str(r.get("unit", ""))
	return out


## AFB 1.9a: after a successful DG, each unit in the target hex rolls its own
## Kill Roll.  A hit costs that specific unit one step; one-step units are
## eliminated.  No owner-selection is involved because the rolling unit is fixed.
func _resolve_air_kill_per_unit(state, hx: String, rule: Dictionary, label: String,
		side: String) -> Dictionary:
	var success: Array = rule.get("success", [])
	var rolls: Array = []
	var hits: Array = []
	for uid in state.enemy_units_at(hx, side):
		if not state.is_alive(uid):
			continue
		var roll: int = state.roll_d6()
		var hit := false
		for value in success:
			if int(value) == roll:
				hit = true
				break
		var row := {"unit": str(uid), "roll": roll, "hit": hit}
		rolls.append(row)
		if hit:
			_take_step_loss(state, str(uid), label)
			hits.append(str(uid))
	return {"per_unit": true, "rolls": rolls, "hits": hits}


## 1.10a：同一格有两枚以上可减损单位时，由「owning player」选谁吃这一步
## （3.1 的 75/88 炮例外，由 firing player 选）。这一步拆成 begin/finish 两半：
## 单候选直接落定，多候选返回 pending，交给盘面点选后再落。
func begin_step_loss(state, hx: String, chooser: String = "target",
		label: String = "炮击", eliminate_last: bool = false,
		firing_side: String = "") -> Dictionary:
	var candidates := _step_loss_candidates(state, hx, eliminate_last)
	if candidates.is_empty():
		return {}
	if candidates.size() == 1:
		return {"unit": _take_step_loss(state, str(candidates[0]), label)}
	var pending := {
		"hx": hx,
		"chooser": chooser,
		"label": label,
		"candidates": candidates.duplicate(),
	}
	# ROS 1.6b：德军空袭可以打断苏军阶段，此时 firing 方不是 active_side。
	# 记录真正的开火方，盘面/联机才能把「射击方选」交给正确的人。
	if chooser == "firing":
		pending["side"] = firing_side
	return {"pending": pending}


func finish_step_loss(state, pending: Dictionary, uid: String) -> String:
	if bool(pending.get("done", false)):
		return ""
	var candidates: Array = pending.get("candidates", [])
	if not candidates.has(uid) or not state.is_alive(uid):
		return ""
	pending["done"] = true
	return _take_step_loss(state, uid, str(pending.get("label", "炮击")))


func _step_loss_candidates(state, hx: String, eliminate_last: bool) -> Array:
	var candidates: Array = []
	for uid in state.hex_units(hx):
		if eliminate_last or (state.unit_steps(uid) > 1 \
				and not bool(state.unit_state[uid].get("step_loss", false))):
			candidates.append(uid)
	return candidates


func _take_step_loss(state, uid: String, label: String) -> String:
	if state.has_method("is_alive") and not state.is_alive(uid):
		return ""
	if state.unit_steps(uid) <= 1 or bool(state.unit_state[uid].get("step_loss", false)):
		state.eliminate_unit(uid)
	else:
		state.unit_state[uid]["step_loss"] = true
		state.log_event("%s使 %s 减损" % [label, state.unit_name(uid)])
	return uid


## 无盘面时的自动口径（按堆叠顺序；chooser=firing 时取防御最高），只给
## 直接调用方与测试用；正常对局走 begin/finish 由玩家点选。
func _apply_step_loss(state, hx: String, chooser: String = "target",
		label: String = "炮击", eliminate_last: bool = false,
		firing_side: String = "") -> String:
	var r := begin_step_loss(state, hx, chooser, label, eliminate_last, firing_side)
	if r.has("unit"):
		return str(r.get("unit", ""))
	var pending: Dictionary = r.get("pending", {})
	if pending.is_empty():
		return ""
	var pick := str((pending.get("candidates", []) as Array)[0])
	if chooser == "firing":
		var best := -1.0
		for uid in pending.get("candidates", []):
			var defense := float(state.printed_defense(str(uid)))
			if defense > best:
				best = defense
				pick = str(uid)
	return finish_step_loss(state, pending, pick)
