extends RefCounted
## 2.9 canal bridges. Construction spends one printed counter from the arrival pool.

var _state_ref: WeakRef
var g:
	get:
		return _state_ref.get_ref()


func _init(state) -> void:
	_state_ref = weakref(state)
	g.vp_ledger["fjEngineer"] = {"used": 0, "pending": {}}


func _status() -> Dictionary:
	return g.vp_ledger["fjEngineer"]


func available() -> int:
	var pool: Dictionary = g.scenario.get("engineerBridges", {})
	var inbound := 0
	for turn in pool.get("arrivals", {}):
		if int(turn) <= g.turn:
			inbound += int(pool["arrivals"][turn])
	return maxi(0, inbound - int(_status()["used"]))


func _engineer_ready(uid: String, hx: String) -> bool:
	var pool: Dictionary = g.scenario.get("engineerBridges", {})
	return pool.get("engineers", []).has(uid) and g.is_alive(uid) and g.unit_state[uid]["hex"] == hx \
		and not g.is_dg(uid) and not g.is_enemy_zoc(hx, "axis") and not g.profile.has_standing_barrage(hx)


func canal_options(uid: String) -> Array:
	if g.active_side != "axis" or g.phase != g.Phase.MOVEMENT or available() == 0 \
			or _status()["pending"].has(uid) or not g.is_alive(uid):
		return []
	var st: Dictionary = g.unit_state[uid]
	var hx: String = st["hex"]
	if _status().get("starts", {}).get(uid) != hx or st.get("moved", false) or float(st["mp_spent"]) > 0.0 \
			or not _engineer_ready(uid, hx):
		return []
	return Array(HexGrid.neighbors(hx)).filter(func(nb):
		var kind: String = g.edge_kind(hx, nb)
		return g.hexes.has(nb) and g.profile.in_play_area(nb) and kind.contains("canal") \
			and not kind.contains("bridge") and g.engineer_work_for(hx, nb).is_empty())


func start(uid: String, to: String) -> bool:
	if not canal_options(uid).has(to):
		return false
	g.push_undo("工兵开始架桥")
	var from: String = g.unit_state[uid]["hex"]
	_status()["used"] = int(_status()["used"]) + 1
	_status()["pending"][uid] = {"hex": from, "to": to, "turn": g.turn}
	g.finish_move([uid])
	g.log_event("%s 开始在 %s–%s 架桥" % [g.unit_name(uid), from, to])
	return true


func moving(uid: String, to: String) -> void:
	var pending: Dictionary = _status()["pending"]
	if pending.has(uid) and pending[uid]["hex"] != to:
		pending.erase(uid)
		g.log_event("%s 离开工地，未完工的桥梁损失" % g.unit_name(uid))


func begin_movement() -> void:
	# 2.9b requires eligibility at the start, before new arrivals are placed.
	var starts := {}
	for uid in g.scenario.get("engineerBridges", {}).get("engineers", []):
		var hx := str(g.unit_state.get(uid, {}).get("hex", ""))
		if hx != "" and _engineer_ready(uid, hx):
			starts[uid] = hx
	_status()["starts"] = starts
	var pending: Dictionary = _status()["pending"]
	for uid in pending.keys():
		var work: Dictionary = pending[uid]
		if not g.is_alive(uid):
			pending.erase(uid)
			continue
		var from: String = work["hex"]
		var to: String = work["to"]
		if g.turn <= int(work["turn"]) or not _engineer_ready(uid, from):
			continue
		g.engineer_works.append({"kind": "bridge", "side": "axis", "hex": from,
			"spans": [[from, to]], "turn": g.turn, "uid": uid,
			"marker": "res://assets/markers/fj/ge_bridge_f.png"})
		pending.erase(uid)
		g.log_event("%s–%s 的运河桥竣工" % [from, to])
		g.invalidate_zoc()


func markers() -> Array:
	var out: Array = []
	for work in _status()["pending"].values():
		out.append({"hex": work["hex"], "a": work["hex"], "b": work["to"],
			"edge": true, "image": "res://assets/markers/fj/ge_bridge-const_b.png"})
	return out
