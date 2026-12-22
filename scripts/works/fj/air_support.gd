extends RefCounted
## Printed air support counters, batch placement, and §§1.8–1.9 resolution.

const LEDGER := "fjAirSupport"
var _state_ref: WeakRef
var g:
	get:
		return _state_ref.get_ref()
var fire
var chart: Dictionary
var aircraft: Dictionary


func _init(state, shared_fire, data: Dictionary) -> void:
	_state_ref = weakref(state)
	fire = shared_fire
	chart = data.get("airSupport", {})
	aircraft = chart.get("aircraft", {})
	g.vp_ledger[LEDGER] = {}


func _ledger() -> Dictionary:
	return g.vp_ledger[LEDGER]


func begin(side: String, setup: Dictionary, night := false) -> void:
	var l := _ledger()
	if l.get("turn") == g.turn and l.get("side") == side:
		return
	# 1.2 + 回合轨：夜间回合印着 “No Air Activities”，不出动任何飞机。
	if night:
		l.clear()
		l.merge({"turn": g.turn, "side": side, "stage": "closed", "reserve": {},
			"budget": 0, "orders": {}, "pending": {}})
		g.drop_selected = ""
		return
	var drawn: Array = []
	if setup.has("fixed"):
		for i in int(setup["fixed"].get(side, 0)):
			drawn.append("Ju-87b")
	elif side == "axis":
		var roll: int = g.roll_d6() + g.roll_d6()
		var amounts: Array = chart["axis"][roll - 2]
		var types := ["Ju-87b", "Ju-88a", "He-111h"]
		for i in types.size():
			for plane in int(amounts[i]):
				drawn.append(types[i])
	else:
		var roll: int = g.roll_d6()
		drawn = chart["allied"][roll - 1].duplicate()
		if g.turn == int(chart["britishTurn"]):
			for i in int(chart["british"][g.roll_d6() - 1]):
				drawn.append("Blenheim")
	l.clear()
	l.merge({"turn": g.turn, "side": side, "stage": "planning", "reserve": {},
		"budget": ceili(drawn.size() / 2.0) if setup.get("half", false) else drawn.size(),
		"orders": {}, "pending": {}})
	var serials := {}
	for kind in drawn:
		var serial := int(serials.get(kind, 0)) + 1
		serials[kind] = serial
		l["reserve"]["%s %d" % [kind, serial]] = kind
	g.drop_selected = ""


func has_work() -> bool:
	var l := _ledger()
	return l.get("side") == g.active_side and str(l.get("stage", "closed")) != "closed" \
		and not l.get("reserve", {}).is_empty()


func controls() -> Dictionary:
	var l := _ledger()
	return {"planned": l.get("orders", {}), "planning": l.get("stage") == "planning",
		"historical": false, "pending": l.get("pending", {}), "title": "空中弹幕",
		"resolveLabel": "结算空中弹幕", "chooseLabel": "选择飞机算子，再选择弹幕目标格"}


func end_phase_block() -> String:
	var l := _ledger()
	if not l.get("pending", {}).is_empty():
		return "请先完成空中弹幕的防空选择"
	if not l.get("orders", {}).is_empty():
		return "请先结算或撤销已安排的空中弹幕"
	return ""


func airdrop_points_text() -> String:
	var l := _ledger()
	return "可派 %d 架次 · 已安排 %d" % [l.get("budget", 0), l.get("orders", {}).size()]


func airdrop_rows() -> Array:
	var l := _ledger()
	return [{"label": "空军名册", "units": l.get("reserve", {}).keys()}]


func airdrop_can_drop(uid: String) -> Dictionary:
	var l := _ledger()
	if g.phase != g.Phase.PRE_BARRAGE or l.get("stage") != "planning" \
			or not l["reserve"].has(uid):
		return {"ok": false, "reason": "该飞机当前不能安排"}
	if l["orders"].size() >= int(l["budget"]) and not l["orders"].has(uid):
		return {"ok": false, "reason": "空军出动额度已用完"}
	return {"ok": true}


func airdrop_select(uid: String) -> bool:
	if not airdrop_can_drop(uid)["ok"]:
		return false
	g.drop_selected = uid
	return true


func airdrop_choices(_uid: String) -> Dictionary:
	return {"barrage": "空中弹幕"}


func reserve_image(uid: String) -> String:
	var kind: String = _ledger().get("reserve", {}).get(uid, "")
	return "res://assets/markers/fj/" + str(aircraft[kind]["image"]) if aircraft.has(kind) else ""


func queue_order(uid: String, hx: String, _mode: String) -> Dictionary:
	var allowed := airdrop_can_drop(uid)
	if not allowed["ok"]:
		return allowed
	if not g.hexes.has(hx) or not g.profile.in_play_area(hx):
		return {"ok": false, "reason": "目标格不在剧本范围"}
	g.push_undo("安排空中弹幕")
	_ledger()["orders"][uid] = {"hex": hx, "uid": uid}
	g.drop_selected = ""
	return {"ok": true}


func cancel_order(uid: String) -> bool:
	var l := _ledger()
	if l.get("stage") != "planning" or not l["orders"].has(uid):
		return false
	g.push_undo("撤销空中弹幕")
	l["orders"].erase(uid)
	return true


func queue_historical() -> int:
	return 0


func resolve_orders() -> bool:
	var l := _ledger()
	if g.phase != g.Phase.PRE_BARRAGE or l.get("stage") != "planning" or l["orders"].is_empty():
		return false
	g.push_undo("开始结算空中弹幕")
	g.drop_selected = ""
	var defender: String = g.other_side(g.active_side)
	l["defender"] = defender
	l["mandatory"] = {}
	l["targets"] = {}
	l["aaDone"] = {}
	for order in l["orders"].values():
		l["targets"][order["hex"]] = true
	for gun in fire.aa_units(defender):
		var source: String = g.unit_state[gun]["hex"]
		if l["targets"].has(source):
			var rating: int = fire.aa_unit_rating(gun)
			l["mandatory"][source] = mini(4, int(l["mandatory"].get(source, 0)) + rating)
	l["stage"] = "aa"
	_next_aa_hex()
	return true


func _aa_rating(hx: String) -> int:
	var l := _ledger()
	return g.profile.rules.aa_points_capped(int(l["mandatory"].get(hx, 0)) + fire.allocated_aa(l["defender"], hx))


func _mandatory_guns(hx: String) -> Array:
	var l := _ledger()
	return fire.aa_units(str(l.get("defender", ""))) \
		.filter(func(uid): return str(g.unit_state[uid]["hex"]) == hx)


func _optional_guns(hx: String) -> Array:
	var l := _ledger()
	return fire.aa_units(str(l.get("defender", ""))) \
		.filter(func(uid): return str(g.unit_state[uid]["hex"]) != hx \
				and not fire.aa_fired(str(l.get("defender", "")), uid) \
				and fire.aa_reaches(uid, hx))


func aa_guns_for(hx: String) -> Dictionary:
	var l := _ledger()
	var side := str(l.get("defender", g.other_side(g.active_side)))
	var guns: Dictionary = {}
	for uid in _mandatory_guns(hx):
		guns[uid] = {"rating": fire.aa_unit_rating(uid), "mandatory": true,
			"hex": str(g.unit_state[uid]["hex"]), "name": g.unit_name(uid)}
	for uid in _optional_guns(hx):
		guns[uid] = {"rating": fire.aa_unit_rating(uid), "mandatory": false,
			"hex": str(g.unit_state[uid]["hex"]), "name": g.unit_name(uid)}
	return {"hex": hx, "guns": guns, "points": _aa_rating(hx), "cap": 4,
		"mandatory": int(l.get("mandatory", {}).get(hx, 0)), "side": side}


## 拦截空军任务和空降防空共用同一套流程：先点红格，再在窗口里选炮。
## 同格强制炮自动计入，不占可选炮列表。
func _next_aa_hex() -> void:
	var l := _ledger()
	l["pending"] = {}
	if l.get("aaDone", null) == null:
		l["aaDone"] = {}
	var hexes: Array = []
	var points: Dictionary = {}
	for hx in l.get("targets", {}).keys():
		var hx_key := str(hx)
		if bool(l["aaDone"].get(hx_key, false)):
			continue
		if _aa_rating(hx_key) >= 4:
			l["aaDone"][hx_key] = true
			continue
		if _optional_guns(hx_key).is_empty():
			l["aaDone"][hx_key] = true
			continue
		hexes.append(hx_key)
		points[hx_key] = _aa_rating(hx_key)
	if hexes.is_empty():
		_resolve_barrages()
		return
	l["pending"] = {"type": "aa", "options": hexes, "points": points,
		"rating": 4, "side": str(l.get("defender", "")),
		"title": "防空：点高亮格，为这一格指派防空炮"}


func choose_aa_hex(hx: String) -> Dictionary:
	var l := _ledger()
	var pending: Dictionary = l.get("pending", {})
	if str(pending.get("type", "")) != "aa" or not (pending.get("options", []) as Array).has(hx):
		return {"ok": false, "reason": "只能点高亮的空中任务格"}
	var info := aa_guns_for(hx)
	var ids: Array = []
	for uid in info["guns"]:
		if not bool(info["guns"][uid]["mandatory"]):
			ids.append(uid)
	if ids.is_empty():
		l["aaDone"][hx] = true
		l["pending"] = {}
		_next_aa_hex()
		return {"ok": true}
	l["pending"] = {"type": "aaGuns", "hex": hx, "options": ids,
		"guns": info["guns"], "points": int(info["points"]), "cap": int(info["cap"]),
		"mandatory": int(info["mandatory"]), "side": info["side"],
		"title": "防空：%s 指派防空炮（同格最多 4 点）" % hx}
	return {"ok": true}


func cancel_aa_hex() -> Dictionary:
	var l := _ledger()
	var pending: Dictionary = l.get("pending", {})
	if str(pending.get("type", "")) != "aaGuns":
		return {"ok": false, "reason": "没有待取消的防空指派"}
	l["aaDone"][str(pending.get("hex", ""))] = true
	l["pending"] = {}
	_next_aa_hex()
	return {"ok": true}


func _apply_aa(hx: String, guns: Array) -> Dictionary:
	var l := _ledger()
	var total := _aa_rating(hx)
	var chosen: Array = []
	for raw in guns:
		var uid := str(raw)
		if chosen.has(uid):
			continue
		if not _optional_guns(hx).has(uid):
			return {"ok": false, "reason": "该防空炮不能对 %s 开火" % hx}
		total = mini(4, total + fire.aa_unit_rating(uid))
		chosen.append(uid)
	g.push_undo("指派防空")
	for uid in chosen:
		fire.commit_aa(str(l.get("defender", "")), uid, hx)
	if _aa_rating(hx) < 4 and not _optional_guns(hx).is_empty():
		var info := aa_guns_for(hx)
		var left: Array = []
		for uid in info["guns"]:
			if not bool(info["guns"][uid]["mandatory"]):
				left.append(uid)
		l["pending"] = {"type": "aaGuns", "hex": hx, "options": left,
			"guns": info["guns"], "points": int(info["points"]), "cap": int(info["cap"]),
			"mandatory": int(info["mandatory"]), "side": info["side"],
			"title": "防空：%s 指派防空炮（同格最多 4 点）" % hx}
	else:
		l["aaDone"][hx] = true
		l["pending"] = {}
		_next_aa_hex()
	return {"ok": true, "points": total, "guns": chosen,
		"mandatory": _mandatory_guns(hx).size()}


func commit_aa_guns(hx: String, guns: Array) -> Dictionary:
	var l := _ledger()
	var pending: Dictionary = l.get("pending", {})
	if str(pending.get("type", "")) != "aaGuns" or str(pending.get("hex", "")) != hx:
		return {"ok": false, "reason": "没有这一格的防空指派"}
	return _apply_aa(hx, guns)


func skip_all_aa() -> Dictionary:
	var l := _ledger()
	for hx in l.get("targets", {}).keys():
		l["aaDone"][str(hx)] = true
	l["pending"] = {}
	_resolve_barrages()
	return {"ok": true}


func confirm_choice(hx: String) -> Dictionary:
	var l := _ledger()
	var pending: Dictionary = l.get("pending", {})
	if pending.is_empty():
		return {"ok": false, "reason": "当前没有待选的防空"}
	if str(pending.get("type", "")) == "aaGuns":
		if hx == "":
			return cancel_aa_hex()
		if (pending.get("options", []) as Array).has(hx):
			return commit_aa_guns(str(pending.get("hex", "")), [hx])
		return {"ok": false, "reason": "请在防空窗口里选择防空炮"}
	if str(pending.get("type", "")) != "aa":
		return {"ok": false, "reason": "当前没有待选的防空"}
	if hx == "":
		return skip_all_aa()
	if not (pending.get("options", []) as Array).has(hx):
		return {"ok": false, "reason": "请选择高亮格或放弃"}
	return choose_aa_hex(hx)


func _resolve_barrages() -> void:
	var l := _ledger()
	var shots: Array = []
	var batch: Array = []
	var aa_payloads: Array = []
	for order in l["orders"].values():
		var rating := _aa_rating(order["hex"])
		var aa_payload: Dictionary = {}
		if rating > 0:
			var gun_hexes: Array = []
			var ship_hexes: Array = []
			var gun_uids: Array = []
			var gun_infos: Array = []
			gun_uids.append_array(_mandatory_guns(order["hex"]))
			gun_uids.append_array(fire.allocated_aa_units(str(l.get("defender", g.other_side(g.active_side))), order["hex"]))
			for gun in gun_uids:
				var ghx: String = str(g.unit_state[gun]["hex"]) if g.unit_state.has(gun) else ""
				if ghx != "" and not gun_hexes.has(ghx):
					gun_hexes.append(ghx)
				var is_ship: bool = ghx != "" and g.unit_class(gun) == "ship"
				if is_ship and not ship_hexes.has(ghx):
					ship_hexes.append(ghx)
				var dup := false
				for gi in gun_infos:
					if str(gi["uid"]) == str(gun):
						dup = true
						break
				if not dup and ghx != "":
					gun_infos.append({"uid": str(gun), "hex": ghx, "rating": fire.aa_unit_rating(gun),
						"ship": is_ship, "name": g.unit_name(gun)})
			var order_uid: String = str(order["uid"])
			var model: String = str(l["reserve"].get(order_uid, ""))
			var target_img: String = ("res://assets/markers/fj/" + str(aircraft[model]["image"])) if aircraft.has(model) else ""
			aa_payload = {"target": order["hex"], "rating": rating,
				"gun_hexes": gun_hexes, "ship_hexes": ship_hexes, "guns": gun_infos,
				"target_kind": "air", "target_image": target_img, "target_uid": order_uid,
				"target_model": model, "side": g.other_side(g.active_side)}
		var repelled := false
		if rating > 0 and g.roll_d6() <= rating:
			repelled = true
			g.log_event("%s 在 %s 被防空击退" % [order["uid"], order["hex"]])
		else:
			shots.append(order)
		if not aa_payload.is_empty():
			aa_payload["target_survives"] = not repelled
			aa_payloads.append(aa_payload)
	for order in shots:
		var uid: String = order["uid"]
		var hx: String = order["hex"]
		var kind: String = l["reserve"][uid]
		var stats: Dictionary = aircraft[kind]
		batch.append({"kind": kind, "hex": hx, "uid": str(uid)})
		fire.barrage_hex(g.active_side, int(stats["rating"]), hx, true)
		if stats.has("adjacent"):
			for neighbor in HexGrid.neighbors(hx):
				if g.hexes.has(neighbor) and g.profile.in_play_area(neighbor):
					fire.barrage_hex(g.active_side, int(stats["adjacent"]), neighbor, true, true)
	# 先安排轰炸机进场，再发防空：特效层据此把防空火力直接对准来袭飞机。
	if not batch.is_empty():
		g.fx_event.emit("air_fj_batch", {"orders": batch, "side": g.active_side})
	for ap in aa_payloads:
		g.fx_event.emit("aa", ap)
	l["orders"] = {}
	l["stage"] = "closed"
