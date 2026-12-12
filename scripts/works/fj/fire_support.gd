extends RefCounted
## FJ 1.7 per-counter barrages and persistent Dutch fire missions.

const LEDGER := "fjFire"
var _state_ref: WeakRef
var g:
	get:
		return _state_ref.get_ref()


func _init(state) -> void:
	_state_ref = weakref(state)
	g.vp_ledger[LEDGER] = {"standing": {}, "aa": {}}


func _standing() -> Dictionary:
	return g.vp_ledger[LEDGER]["standing"]


func _aa_scope(side: String) -> Dictionary:
	var all: Dictionary = g.vp_ledger[LEDGER]["aa"]
	var scope: Dictionary = all.get(side, {})
	if scope.get("turn") != g.turn:
		scope = {"turn": g.turn, "guns": {}, "ratings": {}}
		all[side] = scope
	return scope


func aa_units(side: String, include_disorganized := false) -> Array:
	var out: Array = []
	for uid in g.unit_state:
		if g.is_alive(uid) and g.unit_side(uid) == side and g.unit_def(uid).get("aa") is Dictionary \
				and str(g.unit_state[uid]["hex"]) != "" \
				and (include_disorganized or not g.is_dg(uid)):
			out.append(uid)
	return out


func aa_unit_rating(uid: String) -> int:
	return int(g.unit_def(uid)["aa"]["rating"])


func aa_reaches(uid: String, hx: String) -> bool:
	return HexGrid.distance(str(g.unit_state[uid]["hex"]), hx) <= int(g.unit_def(uid)["aa"]["range"])


func aa_fired(side: String, uid: String) -> bool:
	return _aa_scope(side)["guns"].has(uid)


func allocated_aa(side: String, hx: String) -> int:
	return int(_aa_scope(side)["ratings"].get(hx, 0))


func commit_aa(side: String, uid: String, hx: String) -> void:
	var scope := _aa_scope(side)
	if not scope["guns"].has(uid):
		scope["guns"][uid] = hx
		scope["ratings"][hx] = g.profile.rules.aa_points_capped(allocated_aa(side, hx) + aa_unit_rating(uid))


func barrage_hex(side: String, rating: int, hx: String, air := false, adjacent := false,
		only: Array = []) -> Dictionary:
	var reports: Array = []
	var hit_units: Array = []
	var any_dg := false
	var targets: Array = g.enemy_units_at(hx, side) if only.is_empty() else only
	for uid in targets:
		var ship: bool = g.unit_class(uid) == "ship"
		if not g.is_alive(uid) or g.unit_class(uid) in ["leader", "marker"] or (ship and not air):
			continue
		var mod: int = 0 if ship else g.terrain_barrage_mod(hx)
		var roll: int = g.roll_d6()
		var dg: bool = g.profile.rules.barrage_hits(rating, roll, mod)
		var loss_roll := 0
		var lost := false
		if dg:
			g.unit_state[uid]["dg"] = true
			_standing().erase(uid)
			if not adjacent:
				loss_roll = g.roll_d6()
				if g.profile.rules.barrage_step_loss(loss_roll):
					g._step_loss_unit(uid)
					hit_units.append(uid)
					lost = true
			any_dg = true
		reports.append({"unit": uid, "roll": roll, "mod": mod, "dg": dg,
			"lossRoll": loss_roll, "hit": lost})
		g.log_event("%s %s：%d%+d 对 %d%s%s" % [
			"空中弹幕" if air else "炮击", g.unit_name(uid), roll, mod, rating,
			" → DG" if dg else "", "、损失一步" if lost else ""])
	if any_dg:
		g.invalidate_zoc()
	var first: Dictionary = reports[0] if not reports.is_empty() else {}
	return {"ok": true, "roll": first.get("roll", 0), "mod": first.get("mod", 0),
		"modified": int(first.get("roll", 0)) + int(first.get("mod", 0)),
		"rating": rating, "dg": any_dg, "step": false, "targets": reports,
		"kill": {"per_unit": true, "rolls": reports.filter(func(r): return r["lossRoll"] > 0),
			"hits": hit_units}}


func _mission_intact(uid: String) -> bool:
	var mission: Dictionary = _standing().get(uid, {})
	return not mission.is_empty() and g.is_alive(uid) and not g.is_dg(uid) \
		and mission["source"] == g.unit_state[uid]["hex"] \
		and not g.is_enemy_zoc(mission["source"], "allied")


func prune() -> void:
	for uid in _standing().keys():
		if not _mission_intact(uid):
			_standing().erase(uid)


func busy(uid: String) -> bool:
	return _mission_intact(uid)


func can_place_standing(uid: String, hx: String) -> bool:
	if g.active_side != "allied" or g.phase != g.Phase.BARRAGE or not g.is_alive(uid):
		return false
	var def: Dictionary = g.unit_def(uid)
	return def.get("nation") == "du" and def.get("type") == "art" \
		and not bool(g.unit_state[uid].get("moved", false)) \
		and g.barrage_targets(uid).has(hx)


func place_standing(uid: String, hx: String) -> Dictionary:
	if not can_place_standing(uid, hx):
		return {"ok": false, "reason": "只有上一移动阶段未移动的荷兰炮兵可以布设持续炮击"}
	var result: Dictionary = g.resolve_barrage(uid, hx)
	if result["ok"]:
		_standing()[uid] = {"hex": hx, "source": g.unit_state[uid]["hex"],
			"rating": int(result["rating"])}
		g.log_event("%s 在 %s 布设持续炮击" % [g.unit_name(uid), hx])
	return result


func can_remove_standing(uid: String) -> bool:
	return g.active_side == "allied" and g.phase in [g.Phase.MOVEMENT, g.Phase.EXPLOITATION] \
		and busy(uid)


func remove_standing(uid: String) -> bool:
	if not can_remove_standing(uid):
		return false
	g.push_undo("撤掉持续炮击")
	_standing().erase(uid)
	g.log_event("%s 撤掉持续炮击" % g.unit_name(uid))
	return true


func path_entered(uid: String, path: Array) -> void:
	if path.size() < 2:
		return
	_standing().erase(uid)
	if g.unit_side(uid) != "axis":
		return
	for gun in _standing().keys():
		var source: String = _standing()[gun]["source"]
		if path.slice(1).any(func(hx): return HexGrid.distance(source, hx) == 1):
			_standing().erase(gun)


func has_standing(hx: String) -> bool:
	for gun in _standing():
		if _standing()[gun]["hex"] == hx and _mission_intact(gun):
			return true
	return false


func enter_standing(uid: String, hx: String) -> void:
	if g.unit_side(uid) != "axis":
		return
	prune()
	for gun in _standing().keys():
		var mission: Dictionary = _standing()[gun]
		if mission["hex"] == hx and g.is_alive(uid):
			barrage_hex("allied", int(mission["rating"]), hx, false, false, [uid])


func map_markers() -> Array:
	var markers: Array = []
	# The printed AA Fired face is recovered at the end of air activities.
	if g.phase in [g.Phase.PRE_BARRAGE, g.Phase.AIR_DROP]:
		var side: String = g.other_side(g.active_side)
		var scope: Dictionary = g.vp_ledger[LEDGER]["aa"].get(side, {})
		if scope.get("turn") == g.turn:
			for uid in scope["guns"]:
				if g.is_alive(uid) and g.unit_state[uid]["hex"] != "":
					markers.append({"hex": g.unit_state[uid]["hex"], "image": g.profile.marker_path("FJM004")})
	for gun in _standing():
		if _mission_intact(gun):
			var file := str(g.unit_def(gun).get("image", "")).replace("du_art_", "du_bar_")
			var image := "res://assets/markers/fj/" + file
			if FileAccess.file_exists(image):
				markers.append({"hex": _standing()[gun]["hex"], "image": image})
	return markers
