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
	l["guns"] = []
	l["mandatory"] = {}
	l["targets"] = {}
	l["gunIndex"] = 0
	for order in l["orders"].values():
		l["targets"][order["hex"]] = true
	for gun in fire.aa_units(defender):
		var source: String = g.unit_state[gun]["hex"]
		if l["targets"].has(source):
			var rating: int = fire.aa_unit_rating(gun)
			l["mandatory"][source] = mini(4, int(l["mandatory"].get(source, 0)) + rating)
		elif not fire.aa_fired(defender, gun):
			l["guns"].append(gun)
	l["stage"] = "aa"
	_next_gun()
	return true


func _aa_rating(hx: String) -> int:
	var l := _ledger()
	return g.profile.rules.aa_points_capped(int(l["mandatory"].get(hx, 0)) + fire.allocated_aa(l["defender"], hx))


func _next_gun() -> void:
	var l := _ledger()
	while int(l["gunIndex"]) < l["guns"].size():
		var gun: String = l["guns"][l["gunIndex"]]
		l["gunIndex"] += 1
		var options: Array = l["targets"].keys().filter(
			func(hx): return _aa_rating(hx) < 4 and fire.aa_reaches(gun, hx))
		if not options.is_empty():
			var points := {}
			for hx in options:
				points[hx] = _aa_rating(hx)
			l["pending"] = {"type": "aa", "uid": gun, "options": options,
				"rating": fire.aa_unit_rating(gun), "points": points,
				"side": l["defender"],
				"title": "%s 防空：点盘面高亮格或放弃" % g.unit_name(gun)}
			return
	_resolve_barrages()


func confirm_choice(hx: String) -> Dictionary:
	var l := _ledger()
	var pending: Dictionary = l.get("pending", {})
	if pending.is_empty() or (hx != "" and not pending["options"].has(hx)):
		return {"ok": false, "reason": "请选择高亮格或放弃"}
	g.push_undo("指派防空")
	if hx != "":
		fire.commit_aa(l["defender"], pending["uid"], hx)
	l["pending"] = {}
	_next_gun()
	return {"ok": true}


func _resolve_barrages() -> void:
	var l := _ledger()
	var shots: Array = []
	for order in l["orders"].values():
		var rating := _aa_rating(order["hex"])
		if rating > 0 and g.roll_d6() <= rating:
			g.log_event("%s 在 %s 被防空击退" % [order["uid"], order["hex"]])
		else:
			shots.append(order)
	for order in shots:
		var uid: String = order["uid"]
		var hx: String = order["hex"]
		var kind: String = l["reserve"][uid]
		var stats: Dictionary = aircraft[kind]
		fire.barrage_hex(g.active_side, int(stats["rating"]), hx, true)
		if stats.has("adjacent"):
			for neighbor in HexGrid.neighbors(hx):
				if g.hexes.has(neighbor) and g.profile.in_play_area(neighbor):
					fire.barrage_hex(g.active_side, int(stats["adjacent"]), neighbor, true, true)
	l["orders"] = {}
	l["stage"] = "closed"
