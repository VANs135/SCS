extends RefCounted
## FJ 1.7 per-counter barrages and persistent Dutch fire missions.

const LEDGER := "fjFire"
var _state_ref: WeakRef
var g:
	get:
		return _state_ref.get_ref()


func _init(state) -> void:
	_state_ref = weakref(state)
	g.vp_ledger[LEDGER] = {"standing": {}, "aa": {}, "lifted": {}}


func _standing() -> Dictionary:
	return g.vp_ledger[LEDGER]["standing"]


func _lifted() -> Dictionary:
	var l: Dictionary = g.vp_ledger[LEDGER]
	if not l.has("lifted"):
		l["lifted"] = {}
	return l["lifted"]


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


## 实际被指派拦截 hx 上空的防空单位（用于特效定位，不改变规则）。
func allocated_aa_units(side: String, hx: String) -> Array:
	var out: Array = []
	var guns: Dictionary = _aa_scope(side)["guns"]
	for uid in guns:
		if str(guns[uid]) == hx:
			out.append(str(uid))
	return out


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


func _artillery_ok(uid: String) -> bool:
	if not g.is_alive(uid):
		return false
	var def: Dictionary = g.unit_def(uid)
	return def.get("nation") == "du" and def.get("type") == "art" \
		and not bool(g.unit_state[uid].get("moved", false)) \
		and not g.is_dg(uid) and not g.is_enemy_zoc(g.unit_state[uid]["hex"], "allied")


func _range_ok(uid: String, hx: String) -> bool:
	var r := int(g.unit_def(uid).get("range", 0))
	if r <= 0:
		r = int(g.printed_range(uid))
	return r > 0 and HexGrid.distance(g.unit_state[uid]["hex"], hx) <= r


func can_place_standing(uid: String, hx: String) -> bool:
	if g.active_side != "allied" or not g.is_alive(uid):
		return false
	var def: Dictionary = g.unit_def(uid)
	if g.phase == g.Phase.BARRAGE:
		return def.get("nation") == "du" and def.get("type") == "art" \
			and not bool(g.unit_state[uid].get("moved", false)) \
			and g.barrage_targets(uid).has(hx)
	# 1.7b：已撤下的标记可以在之后任一荷兰移动/进击阶段放到别处；
	# 不再重新结算首次弹幕，只恢复标记。
	if g.phase not in [g.Phase.MOVEMENT, g.Phase.EXPLOITATION] or not _lifted().has(uid):
		return false
	return _artillery_ok(uid) and g.hexes.has(hx) and not g.is_exit_hex(hx) \
		and _range_ok(uid, hx)


func redeploy_hexes(uid: String) -> Array:
	var out: Array = []
	if g.active_side != "allied" or g.phase not in [g.Phase.MOVEMENT, g.Phase.EXPLOITATION] \
			or not _lifted().has(uid) or not _artillery_ok(uid):
		return out
	for hx in g.hexes.keys():
		var shx := str(hx)
		if not g.is_exit_hex(shx) and _range_ok(uid, shx):
			out.append(shx)
	return out


func place_standing(uid: String, hx: String) -> Dictionary:
	if not can_place_standing(uid, hx):
		return {"ok": false, "reason": "该炮当前不能布设/移动持续炮击"}
	var result: Dictionary = {"ok": true}
	if g.phase == g.Phase.BARRAGE:
		result = g.resolve_barrage(uid, hx)
		if not result["ok"]:
			return result
		_standing()[uid] = {"hex": hx, "source": g.unit_state[uid]["hex"],
			"rating": int(result["rating"])}
		g.log_event("%s 在 %s 布设持续炮击" % [g.unit_name(uid), hx])
	else:
		# 撤下后异地重放：不重掷首次弹幕，只把原标记放回去。
		var lifted: Dictionary = _lifted()[uid]
		g.push_undo("重新布设持续炮击")
		_standing()[uid] = {"hex": hx, "source": g.unit_state[uid]["hex"],
			"rating": int(lifted.get("rating", 0))}
		_lifted().erase(uid)
		g.log_event("%s 在 %s 重新布设持续炮击" % [g.unit_name(uid), hx])
	return result


func can_remove_standing(uid: String) -> bool:
	return g.active_side == "allied" and g.phase in [g.Phase.MOVEMENT, g.Phase.EXPLOITATION] \
		and busy(uid)


func remove_standing(uid: String) -> bool:
	if not can_remove_standing(uid):
		return false
	g.push_undo("撤掉持续炮击")
	var mission: Dictionary = _standing()[uid]
	_lifted()[uid] = {"rating": int(mission.get("rating", 0)),
		"source": str(mission.get("source", "")), "turn": g.turn}
	_standing().erase(uid)
	g.log_event("%s 撤掉持续炮击（标记可另行布设）" % g.unit_name(uid))
	return true


func path_entered(uid: String, path: Array) -> void:
	if path.size() < 2:
		return
	_standing().erase(uid)
	_lifted().erase(uid)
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
					markers.append({"hex": g.unit_state[uid]["hex"],
						"image": g.profile.marker_path("FJM004"), "kind": "aa"})
	for gun in _standing():
		if _mission_intact(gun):
			# 印面图名以源库标记层为准（for_counter → images.file）：1/Pol-NB 的弹幕图是
			# du_bar_1-Pol_NB_f.png，按算子图名机械替换会得到不存在的 du_bar_1_Pol-NB_f.png。
			var image: String = g.profile.barrage_marker_path(gun)
			if image == "":
				image = "res://assets/markers/fj/" + str(g.unit_def(gun).get("image", "")).replace("du_art_", "du_bar_")
			if FileAccess.file_exists(image):
				markers.append({"hex": _standing()[gun]["hex"], "image": image})
	return markers
