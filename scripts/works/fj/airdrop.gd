extends RefCounted
## FJ 1.8 and 2.3–2.7. The ledger is part of GameState's undo snapshot.

const SIDE := "axis"
const PARA := "paradrop"
const LAND := "air_landing"
const SEA := "seaplane"
const LEDGER := "airlift"
const MODES := {PARA: "伞降", LAND: "空运", SEA: "水上飞机"}
## FJ 跳伞小人走 markers.json 的 FJM044（"Parachute side marker"），盘面占位不另立路径。

var _state_ref: WeakRef
var g:
	get:
		return _state_ref.get_ref()
var rules
var data: Dictionary
var scenario: Dictionary
var reserve: Dictionary = {}
var heads: Dictionary = {}
var fields: Dictionary = {}


func _init(state, config: Dictionary, helpers) -> void:
	_state_ref = weakref(state)
	data = config
	rules = helpers


func _prepare_airdrop() -> void:
	scenario = data.get("scenarios", {}).get(str(g.scenario.get("scenarioId", "")), {})
	g.airdrop = scenario
	g.dz_active = false
	g.dz_markers.clear()
	g.dz_selected = ""
	g.drop_selected = ""
	g.air_glider_pending.clear()
	g.air_points = {"airDrop": 0, "glider": 0}
	g.air_spent = {"airDrop": 0, "glider": 0}
	g.air_done.clear()
	g.vp_ledger[LEDGER] = {
		"turn": 0, "remaining": int(scenario.get("startingJu52", 0)), "flown": 0, "lost": 0,
		"wrecks": {}, "heads": {},
		"destroyedHeads": {}, "damage": {}, "attempted": {}, "orders": {}, "pending": {}, "stage": "closed",
	}
	# The capacity table describes operations. Only the map supplies the airfield symbol.
	fields.clear()
	for field in data.get("airfields", []):
		if g.hexes.get(field["hex"], {}).get("airfield", false):
			fields[field["hex"]] = field
	for key in [PARA, "paradropSupport", LAND, SEA]:
		for entry in scenario.get(key, []):
			var item: Dictionary = entry.duplicate()
			item["mode"] = PARA if key == "paradropSupport" else key
			reserve[entry["unitId"]] = item
	for head in scenario.get("supplyHeads", []):
		heads[head["id"]] = head


func _ledger() -> Dictionary:
	return g.vp_ledger[LEDGER]


func _begin_air_drop() -> void:
	if not airdrop_enabled() or g.active_side != SIDE:
		return
	var l := _ledger()
	if int(l["turn"]) == g.turn:
		return
	l["remaining"] = _turn_allowance()
	l["flown"] = 0
	l["turn"] = g.turn
	l["attempted"] = {}
	l["orders"] = {}
	l["pending"] = {}
	l["stage"] = "planning"
	g.drop_selected = ""
	_unlock_conditional()


func airdrop_enabled() -> bool:
	return not scenario.is_empty()


func airdrop_has_work() -> bool:
	if not airdrop_enabled() or g.active_side != SIDE or is_night(g.turn):
		return false
	if str(_ledger()["stage"]) != "planning":
		return true
	return not airdrop_roster().is_empty()


func is_night(turn: int) -> bool:
	return data.get("nightTurns", []).any(func(n): return int(n) == turn)


func _turn_allowance() -> int:
	var l := _ledger()
	if g.turn == int(data.get("ju52", {}).get("firstTurnCarryover", 2)):
		return int(l["remaining"])
	return maxi(0, int(scenario["startingJu52"]) - int(l["lost"]))


## 2.1b / 2.3a. Before the air phase, show the new allowance without advancing
## the ledger. A planned lift reserves points but has not flown yet.
func track_totals() -> Dictionary:
	var l := _ledger()
	var current: bool = int(l["turn"]) == g.turn
	var remaining := airdrop_available_points("airDrop") if current else _turn_allowance()
	return {"remaining": remaining, "lost": int(l["lost"]),
		"flown": int(l.get("flown", 0)) if current else 0,
		"reserved": int(l["remaining"]) - remaining if current else 0}


func airdrop_available_points(kind: String) -> int:
	if kind != "airDrop":
		return 0
	var l := _ledger()
	var points := int(l["remaining"])
	for order in l["orders"].values():
		# 对手席只拿公开订单，公开订单可能不含预算字段；缺字段按 0 计，不得取空键报错。
		points -= int(order.get("cost", 0) if order is Dictionary else 0)
	return maxi(0, points)


func airdrop_points_text() -> String:
	var l := _ledger()
	return "Ju-52 剩余 %d · 累计损失 %d" % [airdrop_available_points("airDrop"), l["lost"]]


func controls() -> Dictionary:
	var l := _ledger()
	return {
		"planned": l["orders"].duplicate(true),
		"planning": l["stage"] == "planning",
		"historical": l["stage"] == "planning" and g.turn == 1,
		"pending": l["pending"],
	}


func end_phase_block() -> String:
	var l := _ledger()
	if not l["pending"].is_empty():
		return "请先完成防空或飘散选择。"
	if l["stage"] == "planning" and not l["orders"].is_empty():
		return "请先结算已安排的空运与空降。"
	return ""


func _unlock_conditional() -> void:
	var condition: Dictionary = scenario.get("conditionalAirLanding", {})
	if condition.is_empty() or _ledger().get("conditionalUnlocked", false):
		return
	if not field_controlled(str(condition["airfield"])):
		return
	for uid in reserve:
		if g.unit_def(uid).is_empty() or not g.unit_state.has(uid):
			return
	_ledger()["conditionalUnlocked"] = true


func _unit_entry(uid: String) -> Dictionary:
	if reserve.has(uid):
		return reserve[uid]
	if heads.has(uid):
		return heads[uid]
	if _ledger().get("conditionalUnlocked", false):
		for entry in scenario.get("conditionalAirLanding", {}).get("units", []):
			if entry["unitId"] == uid:
				return {"unitId": uid, "mode": LAND}
	return {}


func airdrop_choices(uid: String) -> Dictionary:
	var item := _unit_entry(uid)
	if item.is_empty():
		return {}
	var mode := str(item["mode"])
	var choices := {mode: MODES[mode]}
	if mode == PARA and _first_airfield() != "" and not heads.has(uid):
		choices[LAND] = MODES[LAND]
	if heads.has(uid):
		var costs: Array = item["cost"]
		return {mode: "%s（%d 点）" % [MODES[mode], costs[0]],
			mode + "_reduced": "%s减编（%d 点）" % [MODES[mode], costs[1]]}
	return choices


func _first_airfield() -> String:
	for hx in fields:
		if g.profile.in_play_area(hx):
			return hx
	return ""


func _cost(uid: String, reduced: bool) -> int:
	var entry := _unit_entry(uid)
	if heads.has(uid):
		return int(entry["cost"][int(reduced)])
	return int(entry.get("cost", 1))


func _display_name(uid: String) -> String:
	return str(heads[uid]["name"]) if heads.has(uid) else g.unit_name(uid)


func airdrop_rows() -> Array:
	var rows: Array = []
	var groups: Dictionary = {}
	for uid in airdrop_roster():
		var mode: String = _unit_entry(uid)["mode"]
		if not groups.has(mode):
			groups[mode] = []
		groups[mode].append(uid)
	for mode in groups:
		rows.append({"div": MODES[mode], "label": MODES[mode], "ids": groups[mode],
			"units": groups[mode], "marker": {}})
	return rows


func airdrop_roster() -> Array:
	var out: Array = []
	var ids := reserve.keys() + heads.keys()
	if _ledger().get("conditionalUnlocked", false):
		for entry in scenario.get("conditionalAirLanding", {}).get("units", []):
			ids.append(entry["unitId"])
	for uid in ids:
		if _available(str(uid)):
			out.append(uid)
	return out


func _available(uid: String) -> bool:
	var l := _ledger()
	var entry := _unit_entry(uid)
	if entry.is_empty() or l["attempted"].has(uid) or l["heads"].has(uid) or l["destroyedHeads"].has(uid):
		return false
	if g.unit_state.has(uid):
		return false
	return entry["mode"] != SEA or g.turn == 1


func reserve_image(uid: String) -> String:
	return "res://assets/markers/fj/" + str(heads[uid]["image"][0]) if heads.has(uid) else ""


func airdrop_can_drop(uid: String) -> Dictionary:
	if g.phase != g.Phase.AIR_DROP or g.active_side != SIDE or is_night(g.turn):
		return _reject("当前不能空运或空降")
	if _ledger()["stage"] != "planning" or not _available(uid):
		return _reject("该算子本回合不可安排")
	var reserved := int(_ledger()["orders"].get(uid, {}).get("cost", 0))
	if _cost(uid, heads.has(uid)) > airdrop_available_points("airDrop") + reserved:
		return _reject("Ju-52 点数不足")
	return {"ok": true}


func airdrop_select(uid: String) -> bool:
	if not airdrop_can_drop(uid)["ok"]:
		return false
	g.drop_selected = uid
	return true


func airdrop_hex_for(uid: String) -> String:
	var orders: Dictionary = _ledger()["orders"]
	if orders.has(uid):
		return str(orders[uid].get("hex", ""))
	if heads.has(uid):
		return str(heads[uid].get("hex", ""))
	return ""


## 2.7b：机场补给站只能落回自己的机场；给窗口提示和盘面高亮用。
func supply_head_info(uid: String) -> Dictionary:
	if not heads.has(uid):
		return {}
	var hx := str(heads[uid].get("hex", ""))
	if hx == "":
		return {}
	var field_name := str(fields.get(hx, {}).get("name", hx))
	return {"name": str(heads[uid].get("name", uid)),
		"hex": hx, "field": field_name}


## 规划阶段点盘面已放下的占位单位时，反查该格最后一枚还没结算的订单。
## 伞降、水上飞机和机降都在盘面留占位/单位图面；结算开始后不再回手。
## 只查 orders，不查 queue：结算开始后就不能再回手。
func planned_uid_at(hx: String) -> String:
	if _ledger()["stage"] != "planning":
		return ""
	var found := ""
	for uid in _ledger()["orders"]:
		var order: Dictionary = _ledger()["orders"][uid]
		if str(order.get("mode", "")) not in [PARA, SEA, LAND]:
			continue
		if str(order.get("hex", "")) == hx:
			found = str(uid)
	return found


func queue_order(uid: String, hx: String, choice: String) -> Dictionary:
	var result := airdrop_can_drop(uid)
	if not result["ok"]:
		return result
	if not airdrop_choices(uid).has(choice):
		return _reject("该算子不能采用这种入场方式")
	var reduced := choice.ends_with("_reduced")
	var mode := choice.trim_suffix("_reduced")
	var validate := placement(uid, hx, mode, reduced)
	if not validate["ok"]:
		return validate
	g.push_undo("安排空中入场")
	_ledger()["orders"][uid] = {"uid": uid, "hex": hx, "mode": mode,
		"cost": _cost(uid, reduced), "reduced": reduced, "special": validate["special"]}
	g.drop_selected = ""
	var out := {"ok": true}
	if mode == LAND and heads.has(uid):
		var notes: Array[String] = []
		if g.control_of(hx) != SIDE:
			notes.append("机场仍为敌方控制但格内无敌军，允许机降")
		if aa_threatened(hx):
			notes.append("受敌方防空火力影响：落地前先结算防空，空降补给站被命中会自动中止入场")
		if not notes.is_empty():
			out["note"] = "（" + "；".join(notes) + "）"
	return out


func cancel_order(uid: String) -> bool:
	var l := _ledger()
	if l["stage"] != "planning" or not l["orders"].has(uid):
		return false
	g.push_undo("取消空中入场")
	l["orders"].erase(uid)
	return true


func queue_historical() -> int:
	if g.turn != 1:
		return 0
	var count := 0
	for uid in reserve:
		var item: Dictionary = reserve[uid]
		var hx := str(item.get("historicalHex", ""))
		if hx != "" and not _ledger()["orders"].has(uid) and queue_order(uid, hx, item["mode"])["ok"]:
			count += 1
	return count


func placement(uid: String, hx: String, mode: String, reduced := false) -> Dictionary:
	if not _on_map(hx):
		return _reject("落点不在剧本范围")
	var map_hex: Dictionary = g.hexes[hx]
	var orders: Dictionary = _ledger()["orders"]
	var cost := _cost(uid, reduced)
	if cost > airdrop_available_points("airDrop") + int(orders.get(uid, {}).get("cost", 0)):
		return _reject("Ju-52 点数不足")
	var special := ""
	if mode == LAND:
		if not fields.has(hx):
			return _reject("机降只能落在机场格")
		if heads.has(uid) and str(heads[uid]["hex"]) != hx:
			var own_hx := str(heads[uid]["hex"])
			var own_name := str(fields.get(own_hx, {}).get("name", own_hx))
			var here_name := str(fields.get(hx, {}).get("name", hx))
			return _reject("%s只能落在 %s（%s），当前点是 %s（%s）" % [
				str(heads[uid]["name"]), own_name, own_hx, here_name, hx])
		if _enemy_here(hx):
			if heads.has(uid):
				return _reject("机场格内有敌军占据（控制区），空降补给站不能入场")
			return _reject("机场格内有敌军占据（控制区），不能机降")
		if cost + _assigned_load(hx, LAND, uid) > int(fields[hx]["max"]):
			return _reject("超过机场 Max")
	elif mode == SEA:
		if bool(map_hex.get("water", false)) or not bool(map_hex.get("partial_water", false)):
			return _reject("水上飞机需要部分海／大河格")
		if _enemy_here(hx):
			return _reject("落点有敌军")
	else:
		var names: Array = g.terrain_names(hx)
		if g.turn == 1 and hx == str(scenario.get("stadium", "")) and _is_para_platoon(uid):
			special = "stadium"
		elif g.turn == 1 and int(scenario.get("villageJumpers", 0)) > 0 \
				and "Village" in names and "Woods" not in names and _is_para_platoon(uid):
			special = "village"
		if special != "":
			var used := orders.values().filter(func(o): return o["uid"] != uid and o["special"] == special)
			var limit := 1 if special == "stadium" else int(scenario["villageJumpers"])
			if used.size() >= limit:
				return _reject("该特殊空降已达 %d 个排" % limit)
		if special == "" and (bool(map_hex.get("water", false)) or bool(map_hex.get("full_hex_bridge", false))
				or names.is_empty() or not names.all(func(n): return rules.paradrop_legal(str(n)))):
			return _reject("预定伞降地形须为开阔地、果园或沙丘")
		var steps := 0 if heads.has(uid) else _remaining_steps(uid)
		if not rules.paradrop_stack_ok(_assigned_load(hx, PARA, uid), steps):
			return _reject("同一预定伞降格最多 4 步")
	return {"ok": true, "special": special}


func _is_para_platoon(uid: String) -> bool:
	return _unit_entry(uid).has("platoon")


func _remaining_steps(uid: String) -> int:
	return g.unit_steps(uid) - int(_ledger()["damage"].get(uid, 0))


func _assigned_load(hx: String, mode: String, except_uid: String) -> int:
	var total := 0
	for uid in _ledger()["orders"]:
		var order: Dictionary = _ledger()["orders"][uid]
		if uid == except_uid or order["hex"] != hx or order["mode"] != mode:
			continue
		if mode == LAND:
			total += int(order["cost"])
		elif not heads.has(uid):
			total += _remaining_steps(uid)
	return total


func _on_map(hx: String) -> bool:
	return g.hexes.has(hx) and bool(g.hexes[hx].get("on_map", true)) and g.profile.in_play_area(hx)


func _enemy_here(hx: String) -> bool:
	return not g.enemy_units_at(hx, SIDE).is_empty()


func _reject(reason: String) -> Dictionary:
	return {"ok": false, "reason": reason}


func resolve_orders() -> bool:
	var l := _ledger()
	if g.phase != g.Phase.AIR_DROP or g.active_side != SIDE or l["stage"] != "planning" \
			or l["orders"].is_empty() or is_night(g.turn):
		return false
	g.push_undo("结算空中入场")
	l["queue"] = l["orders"].values()
	l["defender"] = g.other_side(SIDE)
	l["fieldLoad"] = {}
	l["aa"] = {}
	for order in l["queue"]:
		l["aa"][order["hex"]] = g.profile.fire_support.allocated_aa(g.other_side(SIDE), order["hex"])
	l["index"] = 0
	for order in l["queue"]:
		l["remaining"] = int(l["remaining"]) - int(order["cost"])
		l["flown"] = int(l.get("flown", 0)) + int(order["cost"])
		l["attempted"][order["uid"]] = true
		if order["mode"] == LAND:
			var hx: String = order["hex"]
			order["capacityHex"] = hx
			l["fieldLoad"][hx] = int(l["fieldLoad"].get(hx, 0)) + int(order["cost"])
	l["orders"] = {}
	g.drop_selected = ""
	l["stage"] = "initial" if g.turn >= 3 else "allocate"
	_process()
	return true


func _process() -> void:
	var l := _ledger()
	while l["pending"].is_empty():
		var orders: Array = l["queue"]
		match str(l["stage"]):
			"initial":
				if int(l["index"]) == orders.size():
					l["index"] = 0
					l["stage"] = "allocate"
					continue
				var order: Dictionary = orders[l["index"]]
				l["index"] += 1
				if order["mode"] == PARA and not heads.has(order["uid"]):
					_queue_scatter(order, "initial")
			"allocate":
				var defender: String = g.other_side(SIDE)
				l["guns"] = _aa_units().filter(func(uid): return not g.profile.fire_support.aa_fired(defender, uid))
				l["mandatory"] = {}
				l["aaDone"] = {}
				for gun in _aa_units():
					var source: String = g.unit_state[gun]["hex"]
					if _aa_eligible_orders().any(func(order): return str(order["hex"]) == source):
						l["mandatory"][source] = mini(4,
							int(l["mandatory"].get(source, 0)) + g.profile.fire_support.aa_unit_rating(gun))
				l["stage"] = "aa"
				_next_aa_hex()
			"aa":
				_next_aa_hex()
			"landing":
				if int(l["index"]) == orders.size():
					_prepare_para_touchdowns()
					continue
				var order: Dictionary = orders[l["index"]]
				l["index"] += 1
				if not bool(order.get("aborted", false)):
					_resolve_order(order)
			"paraTouchdowns":
				_finish_para_touchdown()
			_:
				break


func _aa_units(include_disorganized := false) -> Array:
	return g.profile.fire_support.aa_units(g.other_side(SIDE), include_disorganized)


## 1.8b：水上机降（SEA）与特降不吃 AA；已中止/已落地/已消灭的批次也不再吃。
func _aa_eligible_orders() -> Array:
	var out: Array = []
	for order in _ledger()["queue"]:
		if not (order is Dictionary):
			continue
		if bool(order.get("aborted", false)) or bool(order.get("landed", false)) or bool(order.get("gone", false)):
			continue
		if str(order.get("mode", "")) == SEA or str(order.get("special", "")) != "":
			continue
		out.append(order)
	return out


## 1.8a：自己就在被打格里的防空炮必须开火（单发例外，不占本回合次数）。
func _mandatory_guns(hx: String) -> Array:
	var l := _ledger()
	return g.profile.fire_support.aa_units(_defender()) \
		.filter(func(uid): return str(g.unit_state[uid]["hex"]) == hx)


func _optional_guns(hx: String) -> Array:
	var l := _ledger()
	return g.profile.fire_support.aa_units(_defender()) \
		.filter(func(uid): return str(g.unit_state[uid]["hex"]) != hx \
				and not g.profile.fire_support.aa_fired(_defender(), uid) \
			and g.profile.fire_support.aa_reaches(uid, hx))


## 每格实际可用的防空点数（强制单发 + 已指派，封顶 4）。
func _aa_points(hx: String) -> int:
	var l := _ledger()
	return g.profile.rules.aa_points_capped(int(l.get("mandatory", {}).get(hx, 0)) \
		+ g.profile.fire_support.allocated_aa(_defender(), hx))


func _options_max_rating(hexes: Array) -> int:
	var top := 0
	for hx in hexes:
		top = maxi(top, _hex_max_rating(str(hx)))
	return top


func _hex_max_rating(hx: String) -> int:
	var top := 4 - _aa_points(hx)
	for uid in _optional_guns(hx):
		top = maxi(top, g.profile.fire_support.aa_unit_rating(uid))
	return clampi(top, 0, 4)


func _defender() -> String:
	var l := _ledger()
	return str(l.get("defender", g.other_side(SIDE)))


func aa_guns_for(hx: String) -> Dictionary:
	var l := _ledger()
	var guns: Dictionary = {}
	for uid in _mandatory_guns(hx):
		guns[uid] = {"rating": g.profile.fire_support.aa_unit_rating(uid), "mandatory": true,
			"hex": str(g.unit_state[uid]["hex"]), "name": g.unit_name(uid)}
	for uid in _optional_guns(hx):
		guns[uid] = {"rating": g.profile.fire_support.aa_unit_rating(uid), "mandatory": false,
			"hex": str(g.unit_state[uid]["hex"]), "name": g.unit_name(uid)}
	return {"hex": hx, "guns": guns, "points": _aa_points(hx), "cap": 4,
		"mandatory": int(l.get("mandatory", {}).get(hx, 0)), "side": _defender()}


## 逐格问：先点高亮格，再在窗口里挑炮；没有可用炮的格直接跳过。
func _next_aa_hex() -> void:
	var l := _ledger()
	l["pending"] = {}
	var hexes: Array = []
	var points: Dictionary = {}
	for order in _aa_eligible_orders():
		var hx: String = str(order["hex"])
		if hexes.has(hx) or bool(l["aaDone"].get(hx, false)):
			continue
		if _aa_points(hx) >= 4:
			l["aaDone"][hx] = true
			continue
		# 没有可选炮（包括“只有同格强制炮、没有可另选的炮”）就不开应答窗口：
		# 同格强制点数照 1.8a 自动计入，玩家没有可点的炮时直接进入落地。
		if _optional_guns(hx).is_empty():
			l["aaDone"][hx] = true
			continue
		hexes.append(hx)
		points[hx] = _aa_points(hx)
	if hexes.is_empty():
		l["stage"] = "landing"
		return
	l["pending"] = {"type": "aa", "options": hexes, "points": points,
		"rating": _options_max_rating(hexes), "side": _defender(),
		"title": "防空：点高亮格，为这一格指派防空炮"}


func choose_aa_hex(hx: String) -> Dictionary:
	var l := _ledger()
	var pending: Dictionary = l.get("pending", {})
	if str(pending.get("type", "")) != "aa" or not (pending.get("options", []) as Array).has(hx):
		return {"ok": false, "reason": "只能点高亮的入场格"}
	var info := aa_guns_for(hx)
	var ids: Array = []
	for uid in info["guns"]:
		if not bool(info["guns"][uid]["mandatory"]):
			ids.append(uid)
	# 只有同格强制炮、没有可另选的炮：不打开空窗口，强制点数自动计入后直接下一格。
	if ids.is_empty():
		l["aaDone"][hx] = true
		l["pending"] = {}
		_next_aa_hex()
		if l["pending"].is_empty():
			_process()
		return {"ok": true}
	l["pending"] = {"type": "aaGuns", "hex": hx, "options": ids,
		"guns": info["guns"], "points": int(info["points"]), "cap": int(info["cap"]),
		"mandatory": int(info["mandatory"]), "side": l["defender"],
		"title": "防空：%s 指派防空炮（同格最多 4 点）" % hx}
	return {"ok": true}


func cancel_aa_hex() -> Dictionary:
	var l := _ledger()
	if str(l.get("pending", {}).get("type", "")) != "aaGuns":
		return {"ok": false, "reason": "没有待取消的防空指派"}
	l["pending"] = {}
	_next_aa_hex()
	if l["pending"].is_empty():
		_process()
	return {"ok": true}


func _apply_aa(hx: String, guns: Array, strict := true) -> Dictionary:
	var l := _ledger()
	var mandatory := _mandatory_guns(hx)
	var total := int(l.get("mandatory", {}).get(hx, 0))
	var chosen: Array = []
	for uid in guns:
		if not _optional_guns(hx).has(uid):
			if strict:
				return {"ok": false, "reason": "该防空炮不能对 %s 开火" % hx}
			continue
		var rating: int = g.profile.fire_support.aa_unit_rating(uid)
		# 1.8a：同格有效上限 4 点；超出部分浪费，不是禁止玩家继续选炮。
		total = mini(4, total + rating)
		chosen.append(uid)
	g.push_undo("指派防空")
	for uid in chosen:
		g.profile.fire_support.commit_aa(_defender(), uid, hx)
	# 同格点数还没到 4、还有能打的炮，就继续在这一格问。
	if _aa_points(hx) < 4 and not _optional_guns(hx).is_empty():
		l["pending"] = {"type": "aa", "options": [hx], "points": {hx: _aa_points(hx)},
			"rating": _hex_max_rating(hx), "side": _defender(),
			"title": "防空：点高亮格，为这一格指派防空炮"}
		return {"ok": true, "points": total, "guns": chosen, "mandatory": mandatory.size()}
	l["aaDone"][hx] = true
	l["pending"] = {}
	_next_aa_hex()
	if l["pending"].is_empty():
		_process()
	return {"ok": true, "points": total, "guns": chosen,
		"mandatory": mandatory.size()}


func commit_aa_guns(hx: String, guns: Array) -> Dictionary:
	var l := _ledger()
	var pending: Dictionary = l.get("pending", {})
	if str(pending.get("type", "")) != "aaGuns" or str(pending.get("hex", "")) != hx:
		return {"ok": false, "reason": "没有这一格的防空指派"}
	return _apply_aa(hx, guns, true)


func _answer_aa_hex(hx: String) -> Dictionary:
	var l := _ledger()
	if hx == "":
		g.push_undo("放弃防空")
		for hx2 in l["pending"].get("options", []):
			l["aaDone"][hx2] = true
		l["pending"] = {}
		_next_aa_hex()
		if l["pending"].is_empty():
			_process()
		return {"ok": true}
	# 旧的“逐炮作答”通道：一次只提交一门，和逐炮询问等价。
	var options := _optional_guns(hx)
	if options.is_empty():
		l["aaDone"][hx] = true
		l["pending"] = {}
		_next_aa_hex()
		if l["pending"].is_empty():
			_process()
		return {"ok": true, "points": _aa_points(hx), "guns": []}
	return _apply_aa(hx, [options[0]], false)


func aa_rating(hx: String) -> int:
	return _aa_points(hx)


## 1.8b/2.7c：防空火力仍会射向空降补给站；这里判断本回合实际可开火的敌防空。
func aa_threatened(hx: String) -> bool:
	return not _mandatory_guns(hx).is_empty() or not _optional_guns(hx).is_empty()


func field_controlled(hx: String) -> bool:
	if g.control_of(hx) != SIDE:
		return false
	for uid in _aa_units(true):
		var aa: Dictionary = g.unit_def(uid)["aa"]
		if HexGrid.distance(g.unit_state[uid]["hex"], hx) <= int(aa["range"]):
			return false
	return true


func _scatter_legal_hexes(order: Dictionary, options: Array) -> Array:
	var out: Array = []
	var mode := str(order.get("mode", ""))
	var special := str(order.get("special", ""))
	var l := _ledger()
	var field_load: Dictionary = l.get("fieldLoad", {})
	for hx in options:
		if not _on_map(hx) or _enemy_here(hx):
			continue
		if mode == PARA and special == "":
			var rec: Dictionary = g.hexes.get(hx, {})
			if bool(rec.get("water", false)) or bool(rec.get("full_hex_bridge", false)):
				continue
		elif mode == LAND:
			if air_landing_modifier(hx) == -99:
				continue
			if fields.has(hx) and str(order.get("capacityHex", "")) != str(hx):
				var load := int(field_load.get(hx, 0)) + int(order.get("cost", 0))
				if load > int(fields[hx]["max"]):
					continue
		out.append(hx)
	return out


func _queue_scatter(order: Dictionary, kind: String) -> void:
	var center: String = order["hex"]
	var dir: String = HexGrid.DIRECTIONS[g.roll_d6() - 1]
	var distance: int = g.roll_d6() + g.roll_d6()
	for i in distance:
		center = HexGrid.neighbor_key(center, dir)
	var options: Array = []
	for hx in g.hexes:
		if _on_map(hx) and HexGrid.distance(center, hx) <= 3:
			options.append(hx)
	var landing_options := _scatter_legal_hexes(order, options)
	var title := "%s 飘散：点 3 格内高亮格，或中止" % _display_name(order["uid"])
	if landing_options.is_empty():
		title = "%s 飘散：没有可降落格" % _display_name(order["uid"])
	var l := _ledger()
	var seq := int(l.get("index", 1)) - 1
	l["pending"] = {"type": "scatter", "kind": kind, "uid": order["uid"],
		"hex": center, "options": landing_options, "landing_options": landing_options,
		"all_options": options, "index": seq, "title": title}


func confirm_choice(choice: String) -> Dictionary:
	var l := _ledger()
	var pending: Dictionary = l["pending"]
	if pending.is_empty():
		return _reject("当前没有待结算的选择")
	if pending["type"] == "terrainLoss":
		if not pending["units"].has(choice):
			return _reject("请选择在该格承担损失的算子")
		g.push_undo("分配伞降地形损失")
		l["pending"] = {}
		_apply_para_terrain_loss(l["touchdowns"][0], choice)
	elif pending["type"] == "aa":
		return _answer_aa_hex(choice)
	elif pending["type"] == "aaGuns":
		if choice == "":
			return cancel_aa_hex()
		return _reject("请在防空窗口里选择防空炮")
	elif choice != "" and not pending["options"].has(choice):
		return _reject("请选择高亮格或放弃")
	else:
		g.push_undo("确认空中入场选择")
		l["pending"] = {}
		var order: Dictionary = l["queue"][pending["index"]]
		if choice == "":
			_abort(order, "放弃飘散落点")
		else:
			order["hex"] = choice
			if pending["kind"] != "initial":
				_resolve_landing(order)
	_process()
	return {"ok": true}


func _resolve_order(order: Dictionary) -> void:
	var uid: String = order["uid"]
	var hx: String = order["hex"]
	var rating := aa_rating(hx)
	var aa_payload: Dictionary = {}
	if rating > 0 and order["mode"] != SEA and order["special"] == "":
		var adef: String = _defender()
		var fire: Variant = g.profile.fire_support
		var airdrop_guns: Array = []
		var airdrop_ships: Array = []
		var airdrop_infos: Array = []
		if fire != null:
			var gun_uids: Array = []
			gun_uids.append_array(_mandatory_guns(hx))
			gun_uids.append_array(fire.allocated_aa_units(adef, hx))
			for gun in gun_uids:
				if not g.unit_state.has(gun):
					continue
				var ghx: String = str(g.unit_state[gun]["hex"])
				if ghx == "":
					continue
				if not airdrop_guns.has(ghx):
					airdrop_guns.append(ghx)
				var is_ship: bool = g.unit_class(gun) == "ship"
				if is_ship and not airdrop_ships.has(ghx):
					airdrop_ships.append(ghx)
				var dup := false
				for gi in airdrop_infos:
					if str(gi["uid"]) == str(gun):
						dup = true
						break
				if not dup:
					airdrop_infos.append({"uid": str(gun), "hex": ghx, "rating": fire.aa_unit_rating(gun),
						"ship": is_ship, "name": g.unit_name(gun)})
		var target_img := ""
		if order["mode"] == PARA:
			target_img = str(g.profile.marker_path("FJM044"))
		elif order["mode"] == SEA:
			target_img = "res://assets/markers/fj/ge_He-59_b.png"
		else:
			target_img = str(g.unit_def(uid).get("image", ""))
			if target_img == "" and heads.has(uid):
				target_img = "res://assets/markers/fj/" + str(heads[uid]["image"][0])
			elif target_img != "" and not target_img.begins_with("res://"):
				target_img = "res://assets/counters/fj/" + target_img
		aa_payload = {"target": hx, "rating": rating, "gun_hexes": airdrop_guns,
			"ship_hexes": airdrop_ships, "guns": airdrop_infos,
			"target_kind": "para", "target_image": target_img, "target_uid": uid,
			"target_mode": ("para" if order["mode"] == PARA else "ju52"),
			"target_survives": false, "side": adef}
	if order["mode"] != SEA and order["special"] == "" and rating > 0:
		var hit_roll: int = g.roll_d6()
		if hit_roll <= rating:
			if not aa_payload.is_empty():
				g.fx_event.emit("aa", aa_payload)
			var hit: Dictionary = rules.aa_result(rating, hit_roll, g.roll_d6())
			_lose_ju52(int(hit["ju52_loss"]), uid)
			if _take_losses(order, int(hit["step_loss"])):
				return
			if heads.has(uid) and order["mode"] == LAND:
				_abort(order, "受敌方防空火力影响")
			else:
				_queue_scatter(order, "aa")
			return
	if not aa_payload.is_empty():
		aa_payload["target_survives"] = true
	# 先落 landing 场景（机降的 Ju-52 / 伞降落点），再发防空：
	# 特效层据此让防空弹道追着运输机 / 伞兵打。
	_resolve_landing(order)
	if not aa_payload.is_empty():
		g.fx_event.emit("aa", aa_payload)


func _resolve_landing(order: Dictionary) -> void:
	var hx: String = order["hex"]
	var uid: String = order["uid"]
	if not _on_map(hx):
		_abort(order, "落点离图")
		return
	if _enemy_here(hx):
		_abort(order, "落点格内有敌军占据（控制区）")
		return
	var rec: Dictionary = g.hexes[hx]
	if order["mode"] == LAND:
		_resolve_air_landing(order)
		return
	if order["mode"] == PARA and order["special"] == "":
		if bool(rec.get("water", false)) or bool(rec.get("full_hex_bridge", false)):
			_abort(order, "落点地形不可伞降")
			return
		order["paraTouchdown"] = true
		return
	_land(order, uid, hx)


## §2.5b: the landing-hex loss is shared by the arriving stack.
func _prepare_para_touchdowns() -> void:
	var l := _ledger()
	var by_hex := {}
	for index in l["queue"].size():
		var order: Dictionary = l["queue"][index]
		if order.get("paraTouchdown", false):
			var hx: String = order["hex"]
			if not by_hex.has(hx):
				var losses := 0
				for terrain in g.terrain_names(hx):
					losses = maxi(losses, rules.scatter_step_loss(str(terrain)))
				by_hex[hx] = {"hex": hx, "remaining": losses, "orders": []}
			by_hex[hx]["orders"].append(index)
	l["touchdowns"] = by_hex.values()
	l["stage"] = "paraTouchdowns"


func _finish_para_touchdown() -> void:
	var l := _ledger()
	if l["touchdowns"].is_empty():
		l["stage"] = "closed"
		return
	var group: Dictionary = l["touchdowns"][0]
	var candidates: Array = []
	if int(group["remaining"]) > 0:
		for index in group["orders"]:
			var order: Dictionary = l["queue"][index]
			if not order.get("terrainAssessed", false):
				candidates.append(order["uid"])
	if candidates.size() > 1:
		l["pending"] = {"type": "terrainLoss", "units": candidates, "options": [],
			"title": "伞降部队还需承担 %d 步地形损失" % group["remaining"]}
		return
	if candidates.size() == 1:
		_apply_para_terrain_loss(group, candidates[0])
		return
	for index in group["orders"]:
		var order: Dictionary = l["queue"][index]
		_land(order, order["uid"], group["hex"])
	l["touchdowns"].pop_front()


func _apply_para_terrain_loss(group: Dictionary, uid: String) -> void:
	var queue: Array = _ledger()["queue"]
	for index in group["orders"]:
		var order: Dictionary = queue[index]
		if order["uid"] == uid:
			if _take_losses(order, 1):
				group["orders"].erase(index)
			elif heads.has(uid):
				order["terrainAssessed"] = true
			group["remaining"] = int(group["remaining"]) - 1
			break


func air_landing_modifier(hx: String) -> int:
	var l := _ledger()
	var rec: Dictionary = g.hexes.get(hx, {})
	var names: Array = g.terrain_names(hx)
	if rec.is_empty() or bool(rec.get("water", false)) or bool(rec.get("full_hex_bridge", false)):
		return -99
	if names.any(func(n): return str(n) in ["Orchard", "Marsh", "Woods", "City", "Village"]):
		return -99
	var mod := -1 if g.is_enemy_zoc(hx, SIDE) else 0
	if fields.has(hx):
		if l["wrecks"].has(hx):
			mod -= 1
		if int(l.get("fieldLoad", {}).get(hx, 0)) > int(fields[hx]["cap"]):
			mod -= 2
	else:
		var road := (rec.get("hexsides", {}) as Dictionary).values().any(
			func(edge): return g._has_road_token(str(edge)) or "highway" in str(edge).split("+"))
		mod -= 1 if road or "Dunes" in names else 2
	if g.profile.has_standing_barrage(hx):
		mod -= 2
	return mod


func _resolve_air_landing(order: Dictionary) -> void:
	var hx: String = order["hex"]
	var uid: String = order["uid"]
	var field_load: Dictionary = _ledger()["fieldLoad"]
	if not fields.has(hx):
		# 飘散到非机场格：不再占用原机场的 Ju-52 容量。
		_release_field_load(order)
	elif order["capacityHex"] != hx:
		var diverted_load := int(field_load.get(hx, 0)) + int(order["cost"])
		if diverted_load > int(fields[hx]["max"]):
			_abort(order, "目标机场 Ju-52 容量超过 Max")
			return
		_release_field_load(order)
		field_load[hx] = diverted_load
		order["capacityHex"] = hx
	var mod := air_landing_modifier(hx)
	if mod == -99:
		_abort(order, "机场地形不允许机降")
		return
	var result: Dictionary = rules.air_landing_result(g.roll_d6(), mod)
	_lose_ju52(int(result["ju52_loss"]), uid)
	if result["scatter"]:
		if fields.has(hx):
			_ledger()["wrecks"][hx] = true
		if heads.has(uid):
			_abort(order, "落地表飘散，空降补给站必须返回本机场")
		else:
			_queue_scatter(order, "landing")
		return
	_land(order, uid, hx)


func _lose_ju52(count: int, uid: String) -> void:
	if count <= 0:
		return
	var l := _ledger()
	l["lost"] = int(l["lost"]) + count
	g.log_event("%s：损失 %d 个 Ju-52 点" % [_display_name(uid), count])


func _take_losses(order: Dictionary, losses: int) -> bool:
	if losses == 0:
		return false
	var uid: String = order["uid"]
	var l := _ledger()
	if heads.has(uid):
		if bool(order["reduced"]):
			l["destroyedHeads"][uid] = true
			order["gone"] = true
			_release_field_load(order)
			g.log_event("%s 被摧毁" % _display_name(uid))
			return true
		order["reduced"] = true
		return false
	var old_damage := int(l["damage"].get(uid, 0))
	if losses >= g.unit_steps(uid) - old_damage:
		# Record an off-board loss without claiming the intended hex.
		g.unit_state[uid] = {"hex": "", "eliminated": false, "step_loss": old_damage > 0}
		g.eliminate_unit(uid)
		order["gone"] = true
		l["damage"].erase(uid)
		_release_field_load(order)
		return true
	l["damage"][uid] = old_damage + losses
	return false


func _abort(order: Dictionary, cause: String = "") -> void:
	order["aborted"] = true
	_release_field_load(order)
	var suffix := "（%s）" % cause if cause != "" else ""
	g.log_event("%s 在 %s 中止入场%s，本回合不可再尝试" % [
		_display_name(order["uid"]), order["hex"], suffix])


## 机降订单在结算前预占机场 Ju-52 容量；中止、被击毁或改落到别处时归还预占。
func _release_field_load(order: Dictionary) -> void:
	var cap := str(order.get("capacityHex", ""))
	if cap == "":
		return
	var l := _ledger()
	var loads: Dictionary = l.get("fieldLoad", {})
	if loads.has(cap):
		loads[cap] = maxi(0, int(loads[cap]) - int(order.get("cost", 0)))
		l["fieldLoad"] = loads
	order["capacityHex"] = ""


func _land(order: Dictionary, uid: String, hx: String) -> void:
	var l := _ledger()
	order["landed"] = true
	if heads.has(uid):
		l["heads"][uid] = {"hex": hx, "reduced": order["reduced"]}
		g.invalidate_zoc()
	else:
		g._place_unit(uid, hx, int(l["damage"].get(uid, 0)) > 0)
		l["damage"].erase(uid)
		g.air_done[uid] = true
		if order["mode"] == PARA:
			var st: Dictionary = g.unit_state[uid]
			st["air_dropped_turn"] = g.turn
			st["air_moves"] = 0
			st["stadium_jumper"] = order["special"] == "stadium"
		g.invalidate_zoc()
		if order["mode"] == LAND:
			g.profile.on_unit_arrived(g, uid, hx)
		if g.is_alive(uid):
			g.unit_air_dropped.emit(uid, hx)
			var lmode := "para"
			if str(order.get("mode", "")) == LAND:
				lmode = "ju52"
			elif str(order.get("mode", "")) == SEA:
				lmode = "sea"
			g.fx_event.emit("landing", {"uid": uid, "hex": hx, "mode": lmode})
	g.log_event("%s 抵达 %s" % [_display_name(uid), hx])
	_unlock_conditional()


func active_heads() -> Dictionary:
	return _ledger()["heads"]


func head_range(uid: String, reduced: bool) -> int:
	return int(heads[uid]["range"][int(reduced)])


func remove_heads(hx: String = "") -> void:
	var active := active_heads()
	for uid in active.keys():
		if hx == "" or active[uid]["hex"] == hx:
			active.erase(uid)
			g.invalidate_zoc()


func map_markers() -> Array:
	var l := _ledger()
	var out: Array = []
	for hx in l["wrecks"]:
		out.append({"hex": hx, "image": "res://assets/markers/fj/misc_wreck_f.png"})
	for uid in l["heads"]:
		var placed: Dictionary = l["heads"][uid]
		out.append({"hex": placed["hex"],
			"image": "res://assets/markers/fj/" + str(heads[uid]["image"][int(placed["reduced"])])})
	# 伞降单位在盘面上先以“跳伞小人”占位：规划时摆几枚就画几枚，
	# 防空结算完、真正落地的算子由 _land() 放上盘面并把标记收掉。
	for pos in para_marker_hexes():
		var ptex: String = str(g.profile.marker_path("FJM044"))
		if ptex == "":
			continue
		out.append({"hex": str(pos["hex"]), "image": ptex, "kind": "para"})
	# 水上机降（1.8b）同伞兵：还没结算、没落地前先用水上飞机标记占格。
	for pos in sea_marker_hexes():
		out.append({"hex": str(pos["hex"]),
			"image": "res://assets/markers/fj/ge_He-59_b.png", "kind": "para"})
	# 机降（3.4）规划时也在目标机场摆真实算子图面，收起空降窗后点它可回手。
	for pos in airland_marker_hexes():
		var luid := str(pos.get("uid", ""))
		var limg := str(g.unit_def(luid).get("image", ""))
		if limg == "" and heads.has(luid):
			# 空降补给站是 heads 条目，没有普通算子图面，仍用它的印刷标记占位。
			limg = "res://assets/markers/fj/" + str(heads[luid]["image"][0])
		if limg == "":
			continue
		if not limg.begins_with("res://"):
			limg = "res://assets/counters/fj/" + limg
		out.append({"hex": str(pos["hex"]), "image": limg,
			"kind": "airland", "uid": luid})
	out.append_array(g.profile.fire_support.map_markers())
	out.append_array(g.profile.engineers.markers())
	for hx in g.vp_ledger.get("destroyedRefinery", []):
		out.append({"hex": hx, "image": g.profile.marker_path("FJM063")})
	return out


## 还没落地、也没被中止/消灭的伞降批次，一个算子一枚标记。
func para_marker_hexes() -> Array:
	var l := _ledger()
	var out: Array = []
	var pend: Dictionary = l.get("pending", {})
	var scatter_uid := ""
	var scatter_hex := ""
	if str(pend.get("type", "")) == "scatter":
		scatter_uid = str(pend.get("uid", ""))
		scatter_hex = str(pend.get("hex", ""))
	for source in [(l.get("orders", {}) as Dictionary).values(), l.get("queue", [])]:
		for order in source:
			if not (order is Dictionary):
				continue
			if str(order.get("mode", "")) != PARA:
				continue
			if bool(order.get("aborted", false)) or bool(order.get("landed", false)) \
					or bool(order.get("gone", false)):
				continue
			var hx := str(order.get("hex", ""))
			if scatter_uid != "" and str(order.get("uid", "")) == scatter_uid:
				hx = scatter_hex
			if hx != "":
				out.append({"hex": hx, "uid": str(order.get("uid", ""))})
	return out


## 水上机降批次在结算完成前的占位标记。
func sea_marker_hexes() -> Array:
	var l := _ledger()
	var out: Array = []
	var pend: Dictionary = l.get("pending", {})
	var skip_uid := ""
	if str(pend.get("type", "")) == "scatter":
		skip_uid = str(pend.get("uid", ""))
	for source in [(l.get("orders", {}) as Dictionary).values(), l.get("queue", [])]:
		for order in source:
			if not (order is Dictionary) or str(order.get("mode", "")) != SEA:
				continue
			if bool(order.get("aborted", false)) or bool(order.get("landed", false)) \
					or bool(order.get("gone", false)):
				continue
			if skip_uid != "" and str(order.get("uid", "")) == skip_uid:
				continue
			var hx := str(order.get("hex", ""))
			if hx != "":
				out.append({"hex": hx, "uid": str(order.get("uid", ""))})
	return out


## 机降批次在结算完成前的占位：用真实算子图面表示该格已有计划，
## 与伞降/水上飞机同层，收起空降窗后由 planned_uid_at 反查回手。
func airland_marker_hexes() -> Array:
	var l := _ledger()
	var out: Array = []
	for source in [(l.get("orders", {}) as Dictionary).values(), l.get("queue", [])]:
		for order in source:
			if not (order is Dictionary) or str(order.get("mode", "")) != LAND:
				continue
			if bool(order.get("aborted", false)) or bool(order.get("landed", false)) \
					or bool(order.get("gone", false)):
				continue
			var hx := str(order.get("hex", ""))
			if hx != "":
				out.append({"hex": hx, "uid": str(order.get("uid", ""))})
	return out


func airdrop_pending() -> Dictionary:
	# This work exposes decisions through confirm_choice(), not the glider API.
	return {}


func airdrop_is_glider(_uid: String) -> bool:
	return false
