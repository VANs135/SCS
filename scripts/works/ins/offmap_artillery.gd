class_name InsOffMapArtillery
extends RefCounted

## INS-2.5 离图炮兵。
##
## 炮台本身不在盘上：它们在 Map E 的 “0” 行（或后续 Off-Map 增援）待着，只做火力支援。
## 这条规则和普通炮击的差别只有两点：
##   1. 射程按“格行号”算：目标必须落在 Map E，且 hexrow ≤ 炮台的 range（E12.xx = 12 格）；
##   2. 第 1–2 回合不需要观察员，从第 3 回合起和其它炮击一样要有相邻友军观察。
## 但作品允许剧本自己改口径（5.5–5.7「战场范围内随便打」、5.9「A51.xx 以南」），
## 这些差异由 profile 在解析剧本说明时给出 region/alwaysSpotter 两个开关。
##
## 开火结果表、DG、Kill Roll 都复用作品层和 WorkBarrageSystem，本类只管
## 谁还能打、能打哪儿、打了几发。

const HexGridScript = preload("res://scripts/core/hexgrid.gd")

## 每枚炮台的静态信息（由 setup 从剧本池 + 单位库拼出来）
var units: Array = []
## uid -> 本回合是否已经射击（炮击每个单位每回合一次）
var fired: Dictionary = {}
var _setup_key := ""


func setup(state) -> void:
	units.clear()
	fired.clear()
	_setup_key = str(state.scenario.get("scenarioId", "")) if state.scenario is Dictionary else ""
	if state.profile == null or not state.profile.has_method("off_map_artillery"):
		return
	var pool: Array = state.profile.off_map_artillery()
	for raw in pool:
		if not raw is Dictionary:
			continue
		var uid := str(raw.get("id", ""))
		if uid == "" or not state.unit_defs.has(uid):
			continue
		var def: Dictionary = state.unit_defs[uid]
		if int(def.get("barrage", 0)) <= 0:
			continue
		units.append({
			"id": uid,
			"name": str(def.get("name", raw.get("name", uid))),
			"side": str(raw.get("side", def.get("side", ""))),
			"turn": int(raw.get("turn", 0)),
			"group": str(raw.get("group", "")),
			"range": int(def.get("range", 0)),
			"barrage": int(def.get("barrage", 0)),
			"art_class": str(def.get("art_class", "other")),
			"region": str(raw.get("region", "map_e_row")),
			"always_spotter": bool(raw.get("always_spotter", false)),
		})


func snapshot() -> Dictionary:
	return {"fired": fired.duplicate(), "key": _setup_key}


func restore(snap: Dictionary) -> void:
	if snap.is_empty():
		return
	fired = (snap.get("fired", {}) as Dictionary).duplicate()


func begin_turn(_state) -> void:
	fired.clear()


func has_any(side: String) -> bool:
	for u in units:
		if str(u["side"]) == side:
			return true
	return false


func available_turn(u: Dictionary) -> int:
	var t := int(u.get("turn", 0))
	return t if t > 0 else 1


func is_available(state, u: Dictionary) -> bool:
	if state.turn < available_turn(u):
		return false
	if int(fired.get(str(u["id"]), 0)) == int(state.turn):
		return false
	if state.profile == null or not state.profile.barrage_phases(str(u["side"])) \
			.has(state.phase_key()):
		return false
	if state.has_method("ammo_can_fire") and not state.ammo_can_fire(str(u["id"])):
		return false
	return true


## 给 UI 用：本方这一阶段还能开火的炮台（含射程与已打标记）。
func list_for(state, side: String) -> Array:
	var out: Array = []
	for u in units:
		if str(u["side"]) != side:
			continue
			# 未到场的增援炮台也列出来，UI 上标“第 N 回合到”，免得玩家以为漏了。
		var row: Dictionary = u.duplicate(true)
		row["available"] = is_available(state, u)
		row["arrive_turn"] = available_turn(u)
		out.append(row)
	out.sort_custom(func(a, b):
		if bool(a["available"]) != bool(b["available"]):
			return bool(a["available"])
		return str(a["name"]) < str(b["name"]))
	return out


func find(uid: String) -> Dictionary:
	for u in units:
		if str(u["id"]) == uid:
			return u
	return {}


## 规则书的 "hexrow" 就是 hex id 的第一段（印刷编号前两位）。
## 5.12 原文 "Off the South edge of Map E ("0" hexrow, any hex)" 说明 Map E 的
## 0 号 hexrow 在图的南边缘、图外；这一段递增方向为北（地图横向印，右=北）。
func hexrow_of(hx: String) -> int:
	var parts := hx.split(".")
	if parts.size() < 2:
		return -1
	if not parts[1].is_valid_int():
		return -1
	return int(parts[1])


## 2.5 的射程口径：Map E 上 hexrow ≤ range 的格子都在射程内（炮在南边图外）。
func in_range(state, u: Dictionary, hx: String) -> bool:
	if not state.hexes.has(hx):
		return false
	var region := str(u.get("region", "map_e_row"))
	if region == "any":
		# 5.5–5.7 原文「can fire anywhere in the play area」——是「战场范围内随便打」，
		# 不是「全图随便打」，所以还要过一遍 play area。
		return _in_play_area(state, hx)
	if region == "a_south_51":
		# 5.9：「any hex south of A51.XX inclusive」→ A 图 hexrow ≤ 51。
		return hx.begins_with("A.") and hexrow_of(hx) <= 51
	var sheet := hx.split(".")[0]
	if sheet != "E_Top" and sheet != "E_Bot":
		return false
	var row := hexrow_of(hx)
	return row >= 1 and row <= int(u.get("range", 0))


func _in_play_area(state, hx: String) -> bool:
	var p = state.profile
	if p == null or not p.has_method("in_play_area"):
		return true
	return bool(p.in_play_area(hx))


func needs_spotter(state, u: Dictionary) -> bool:
	if bool(u.get("always_spotter", false)):
		return true
	return int(state.turn) >= 3


func has_friendly_adjacent(state, hx: String, side: String) -> bool:
	for nb in HexGridScript.neighbors(hx):
		if not state.hex_units_side(nb, side).is_empty():
			return true
	return false


func immune_entry(state, hx: String) -> bool:
	var p = state.profile
	if p == null or not p.has_method("entry_hexes_immune") or not bool(p.entry_hexes_immune()):
		return false
	return state.has_method("is_entry_hex") and state.is_entry_hex(hx)


## 敌方单位占着的格子（去重）。只扫 unit_state，不扫全图 11000 格。
func enemy_hexes(state, side: String) -> Array:
	var seen := {}
	for other in state.unit_state:
		if str(state.unit_state[other].get("hex", "")) == "":
			continue
		if str(state.unit_side(str(other))) == side:
			continue
		seen[str(state.unit_state[other]["hex"])] = true
	var out: Array = []
	for hx in seen:
		out.append(str(hx))
	return out


## 这一门炮此刻能打的所有敌格。
func targets(state, uid: String) -> Array:
	var out: Array = []
	var u := find(uid)
	if u.is_empty() or not is_available(state, u):
		return out
	var side := str(u["side"])
	var max_per_target := int(state.profile.barrage_max_per_target()) \
		if state.profile != null else 0
	for hx in enemy_hexes(state, side):
		var target := str(hx)
		if state.enemy_units_at(target, side).is_empty():
			continue
		if not in_range(state, u, target):
			continue
		if immune_entry(state, target):
			continue
		if max_per_target > 0 and int(state.barrage.counts.get(target, 0)) >= max_per_target:
			continue
		if needs_spotter(state, u) and not has_friendly_adjacent(state, target, side):
			continue
		out.append(target)
	return out


## 盘面提示：本方所有离图炮合起来能覆盖的敌格（炮击阶段画一层琥珀）。
func coverage(state, side: String) -> Array:
	var seen := {}
	for u in units:
		if str(u["side"]) != side:
			continue
		for hx in targets(state, str(u["id"])):
			seen[str(hx)] = true
	var out: Array = []
	for hx in seen:
		out.append(str(hx))
	return out


## 这一格里，本方哪些离图炮能打（点格时并进候选列表）。
func guns_for(state, hx: String, side: String) -> Array:
	var out: Array = []
	for u in units:
		if str(u["side"]) != side:
			continue
		if targets(state, str(u["id"])).has(hx):
			out.append(str(u["id"]))
	return out


## 结算一发。返回结构跟 WorkBarrageSystem.resolve_barrage 保持一致，UI 共用一张卡。
func fire(state, uid: String, target: String) -> Dictionary:
	var u := find(uid)
	if u.is_empty():
		return {"ok": false, "reason": "没有这枚炮台"}
	if not targets(state, uid).has(target):
		return {"ok": false, "reason": "该格不在射程内或缺少观察员"}
	if state.has_method("consume_ammo") and not state.consume_ammo(uid):
		return {"ok": false, "reason": "弹药耗尽，黄色炮兵不能射击"}
	var rating := int(u.get("barrage", 0))
	var roll: int = state.roll_d6()
	var mod := int(state.terrain_barrage_mod(target))
	var result: Dictionary = state.profile.barrage_result(
		state.unit_def(uid), rating, roll, mod)
	var modified := int(result.get("modified", roll + mod))
	var dg := bool(result.get("dg", false))
	var step := bool(result.get("step", false))
	var kill: Dictionary = {}
	var step_choice: Dictionary = {}
	var side := str(u["side"])
	if dg:
		state.barrage.apply_dg(state, target, side)
		kill = state.barrage.resolve_kill(
			state, target, state.profile.barrage_kill_rule(state.unit_def(uid)), "炮击", side)
	if step:
		var sr: Dictionary = state.barrage.begin_step_loss(state, target, "target", "炮击",
			state.profile.barrage_can_eliminate_last_step(), side)
		if sr.has("pending"):
			step_choice = sr["pending"]
	fired[uid] = int(state.turn)
	state.barrage.counts[target] = int(state.barrage.counts.get(target, 0)) + 1
	state.barrage.barrages_turn[side] = int(state.barrage.barrages_turn.get(side, 0)) + 1
	state.log_event("离图炮击 %s：%s 射 %d，骰 %d+%d=%d → %s%s" % [
		target, state.unit_name(uid), rating, roll, mod, modified,
		("DG" if dg else "无效果"), (" + 减损" if step else "")])
	var out := {"ok": true, "roll": roll, "mod": mod, "modified": modified,
		"rating": rating, "dg": dg, "step": step, "kill": kill, "offmap": true}
	if not step_choice.is_empty():
		out["step_choice"] = step_choice
	return out
