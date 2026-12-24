extends RefCounted
## FJ 1.10f–k and 3.6–3.7. Captives and cargo follow the selected carrier.

const GOLD := "fj-gold"
const GOLD_LEDGER := "goldCarrier"
var _state_ref: WeakRef
var g:
	get:
		return _state_ref.get_ref()


func _init(state) -> void:
	_state_ref = weakref(state)
	g.vp_ledger["pow"] = {}
	g.vp_ledger["truckLoads"] = {}


func _pow() -> Dictionary:
	return g.vp_ledger["pow"]


func is_pow(uid: String) -> bool:
	return _pow().has(uid)


func loyal_side(uid: String) -> String:
	return str(g.unit_def(uid).get("side", ""))


func is_leader(uid: String) -> bool:
	return g.unit_class(uid) == "leader"


func is_guard(uid: String) -> bool:
	return g.is_alive(uid) and g.unit_class(uid) not in ["leader", "transport", "ship", "marker"]


func capture_in_advance(guard: String, hx: String) -> void:
	if not is_guard(guard):
		return
	var side: String = g.unit_side(guard)
	for uid in g.enemy_units_at(hx, side):
		if not is_leader(uid):
			continue
		if loyal_side(uid) == side:
			_release(uid)
		else:
			_pow()[uid] = {"guard": guard, "side": side, "disposed": false}
			g.unit_state[uid]["controller"] = side
			g.unit_state[uid]["face_back"] = true
			g.log_event("%s 俘获 %s" % [g.unit_name(guard), g.unit_name(uid)])


func can_take_leaders(uid: String, hx: String) -> bool:
	if not g.hex_defended(hx) or not is_guard(uid):
		return false
	var opponents: Array = g.enemy_units_at(hx, g.unit_side(uid))
	# §3.3 / §3.5c：地面守军离开后，留在同格的舰艇或卡车不阻止推进或俘获。
	return not opponents.is_empty() and opponents.all(func(other):
		return is_leader(other) or other == GOLD or g.unit_class(other) in ["ship", "transport"])


func _release(uid: String) -> void:
	_pow().erase(uid)
	g.unit_state[uid].erase("controller")
	g.unit_state[uid].erase("face_back")
	g.invalidate_zoc()
	g.log_event("%s 脱离俘虏状态" % g.unit_name(uid))


func end_player_turn(side: String) -> void:
	for uid in _pow().keys():
		var entry: Dictionary = _pow()[uid]
		if entry["side"] != side or entry["disposed"]:
			continue
		var guard: String = entry["guard"]
		if not is_guard(guard) or g.unit_side(guard) != side \
				or g.unit_state[guard]["hex"] != g.unit_state[uid]["hex"]:
			_release(uid)


func colocated_prisoners(uid: String) -> Array:
	if not is_guard(uid) or g.unit_side(uid) != g.active_side or g.phase != g.Phase.MOVEMENT:
		return []
	var out: Array = []
	for prisoner in _pow():
		var item: Dictionary = _pow()[prisoner]
		if item["side"] == g.active_side and not item["disposed"] and item["guard"] != uid \
				and g.unit_state[prisoner]["hex"] == g.unit_state[uid]["hex"]:
			out.append(prisoner)
	return out


func assign_guard(uid: String, prisoner: String) -> bool:
	if not colocated_prisoners(uid).has(prisoner):
		return false
	g.push_undo("指定战俘护卫")
	_pow()[prisoner]["guard"] = uid
	return true


func transport_prisoners(uid: String, path: Array) -> void:
	var released: Array = []
	for prisoner in _pow():
		var item: Dictionary = _pow()[prisoner]
		if item["guard"] != uid or item["disposed"]:
			continue
		for hx in path:
			g.unit_state[prisoner]["hex"] = hx
			g.unit_state[prisoner]["moved"] = true
			if _pow_disposal_hex(prisoner, hx):
				var place := _place_label(hx)
				var escapes := loyal_side(prisoner) == "axis"
				if escapes:
					# A captured German general sailing for Britain is no longer a POW,
					# and must not count as a Dutch prisoner at game end (§4.0d).
					g.unit_state[prisoner].erase("controller")
					g.unit_state[prisoner].erase("face_back")
					released.append(prisoner)
				g._exit_unit(prisoner, hx, 0.0)
				item["disposed"] = true
				if escapes:
					g.log_event("%s 在 %s 撤离至英国（1.10k）" % [g.unit_name(prisoner), place])
					_append_notice("%s 已在 %s 撤离至英国（1.10k）" % [g.unit_name(prisoner), place])
				else:
					g.log_event("%s 从 %s 送往德国（1.10k）" % [g.unit_name(prisoner), place])
					_append_notice("%s 已从 %s 送往德国（1.10k）" % [g.unit_name(prisoner), place])
				break
	for prisoner in released:
		_pow().erase(prisoner)
	if not released.is_empty():
		g.invalidate_zoc()


func _append_notice(text: String) -> void:
	if str(g.notice).contains(text):
		return
	g.notice = text if str(g.notice) == "" else "%s；%s" % [g.notice, text]


func _place_label(hx: String) -> String:
	var fields: Dictionary = g.airdrop_mod.fields
	var field: Variant = fields.get(hx, {})
	var place := str(field.get("name", "")) if field is Dictionary else ""
	if place == "":
		place = {"56.32": "Hoek van Holland", "59.17": "Fishing Harbor"}.get(hx, "")
	return hx if place == "" else "%s（%s）" % [place, hx]


func _pow_disposal_hex(uid: String, hx: String) -> bool:
	var victory: Dictionary = g.scenario["victory"]
	if loyal_side(uid) == "axis":
		return victory.get("evacuationPorts", []).has(hx)
	var item: Dictionary = victory.get("captures", {}).get(uid, {})
	return item.get("evacuation", false) and g.airdrop_mod.fields.has(hx)


func _gold_carrier_ok(uid: String) -> bool:
	if not g.is_alive(GOLD) or not g.is_alive(uid) or g.unit_side(uid) != g.unit_side(GOLD):
		return false
	var st: Dictionary = g.unit_state[uid]
	if bool(st.get("step_loss", false)) or g.is_dg(uid):
		return false
	if carrier_of(uid) != "":
		return false
	var unit: Dictionary = g.unit_def(uid)
	if not truck_load(uid).is_empty():
		return false
	return (unit.get("class") == "transport" and g.unit_steps(uid) == 2) or \
		(unit.get("class") == "infantry" and unit.get("echelon") == "company")


func can_handle_gold(uid: String) -> bool:
	if not g.is_alive(GOLD) or not g.is_alive(uid) or g.unit_side(uid) != g.active_side \
			or g.phase != g.Phase.MOVEMENT:
		return false
	var st: Dictionary = g.unit_state[uid]
	if st["hex"] == "" or st["hex"] != g.unit_state[GOLD]["hex"] or g.unit_side(uid) != g.unit_side(GOLD):
		return false
	return _gold_carrier_ok(uid)


func toggle_gold_carrier(uid: String) -> bool:
	if not can_handle_gold(uid):
		return false
	g.push_undo("金库运送")
	if g.vp_ledger.get(GOLD_LEDGER) == uid:
		g.vp_ledger.erase(GOLD_LEDGER)
	else:
		g.vp_ledger[GOLD_LEDGER] = uid
	return true


func moves_gold(uid: String) -> bool:
	return g.is_alive(GOLD) and g.unit_state[GOLD]["hex"] != "" and g.vp_ledger.get(GOLD_LEDGER) == uid


func on_arrival(uid: String, hx: String) -> void:
	transport_prisoners(uid, [hx])
	for passenger in truck_load(uid):
		if g.is_alive(passenger):
			g.unit_state[passenger]["hex"] = hx
			g.unit_state[passenger]["moved"] = true
			g.unit_state[passenger]["mp_spent"] = g.effective_ma(passenger)
			# 乘员自己带的东西（黄金、看管的战俘）也要跟着卡车到新格。
			transport_prisoners(passenger, [hx])
			if moves_gold(passenger):
				g.unit_state[GOLD]["hex"] = hx
				g.unit_state[GOLD]["moved"] = true
	# 3.6：满载步兵连/卡车“开始或途经”金库格即可携带，不额外收费，也不
	# 阻断继续移动。已经在搬运的单位不会被后来路过的单位抢走。
	if g.phase in [g.Phase.MOVEMENT, g.Phase.EXPLOITATION] \
			and g.unit_side(uid) == "allied" and g.vp_ledger.get(GOLD_LEDGER, "") == "" \
			and g.is_alive(GOLD) and g.unit_state[GOLD]["hex"] == hx and _gold_carrier_ok(uid):
		g.vp_ledger[GOLD_LEDGER] = uid
	if moves_gold(uid):
		g.unit_state[GOLD]["hex"] = hx
		g.unit_state[GOLD]["moved"] = true
		if g.is_step_lost(uid) or not g.is_alive(uid):
			g.vp_ledger.erase(GOLD_LEDGER)
	elif g.unit_side(uid) == "axis" and g.is_alive(GOLD) and g.unit_state[GOLD]["hex"] == hx:
		g.unit_state[GOLD]["controller"] = "axis"
		g.vp_ledger.erase(GOLD_LEDGER)
	if g.unit_side(uid) == "axis":
		destroy_exposed_trucks(hx)
		# 1.10k：只有女王与荷兰政府可经机场送往德国；其余战俘明确提示不能运走。
		if g.airdrop_mod.fields.has(hx):
			for prisoner in _pow():
				if _pow()[prisoner]["guard"] != uid or _pow()[prisoner]["disposed"]:
					continue
				if loyal_side(prisoner) == "axis" or _pow_disposal_hex(prisoner, hx):
					continue
				_append_notice("%s 不能由机场运走：1.10k 仅女王与荷兰政府可作为战利品送往德国" \
					% g.unit_name(prisoner))


func begin_truck_phase() -> void:
	var snapshot := {}
	for uid in g.unit_state:
		if g.is_alive(uid) and g.unit_side(uid) == "allied":
			snapshot[uid] = g.unit_state[uid]["hex"]
	g.vp_ledger["truckStart"] = snapshot
	g.vp_ledger["truckLoads"] = {}
	g.vp_ledger["unloadedPassengers"] = {}


func truck_load(uid: String) -> Array:
	return g.vp_ledger["truckLoads"].get(uid, [])


## 1.10g + 3.5b：战俘本身是 leader 货物，但护卫不能是卡车；
## 所以要把战俘装上卡车，必须先把它当前的护卫也装在同一辆车上。
func truck_pow_ready(truck: String, prisoner: String) -> bool:
	if not is_pow(prisoner):
		return true
	var guard: String = guard_of(prisoner)
	return guard != "" and truck_load(truck).has(guard)


## 被载乘员右键时，列出整辆车的下车项：卡车本身可能已经缩成角标。
func truck_unload_actions(uid: String) -> Array:
	var carrier: String = carrier_of(uid)
	if carrier == "":
		return []
	if g.active_side != "allied" or g.phase not in [g.Phase.MOVEMENT, g.Phase.EXPLOITATION]:
		return []
	return truck_actions(carrier).filter(func(a): return str(a.get("id", "")) == "truckOut")


## 3.5a–b：这枚算子在哪辆卡车上。乘员不自己走，跟着卡车整组选、整组走。
func carrier_of(uid: String) -> String:
	if not g.unit_state.has(uid):
		return ""
	for truck in g.vp_ledger.get("truckLoads", {}):
		if not g.unit_state.has(str(truck)):
			continue
		if truck_load(str(truck)).has(uid) \
				and g.unit_state[str(truck)]["hex"] == g.unit_state[uid]["hex"]:
			return str(truck)
	return ""


## 1.10g：这枚战俘由哪枚护卫看管（已处置的不算）。
func guard_of(uid: String) -> String:
	var item: Dictionary = _pow().get(uid, {})
	if item.is_empty() or bool(item.get("disposed", false)):
		return ""
	return str(item.get("guard", ""))


func prisoners_of(guard: String) -> Array:
	var out: Array = []
	for prisoner in _pow():
		var item: Dictionary = _pow()[prisoner]
		if item["guard"] == guard and not item["disposed"]:
			out.append(prisoner)
	return out


func gold_carrier() -> String:
	var carrier := str(g.vp_ledger.get(GOLD_LEDGER, ""))
	if carrier == "" or not g.is_alive(carrier) or not g.is_alive(GOLD):
		return ""
	if g.unit_state[carrier]["hex"] != g.unit_state[GOLD]["hex"]:
		return ""
	return carrier


func cargo_move_blocked(uid: String) -> bool:
	return g.vp_ledger.get("unloadedPassengers", {}).has(uid) or \
		g.vp_ledger["truckLoads"].values().any(func(load): return load.has(uid))


func truck_actions(uid: String) -> Array:
	if g.active_side != "allied" or g.phase not in [g.Phase.MOVEMENT, g.Phase.EXPLOITATION] \
			or not g.is_alive(uid) or g.unit_side(uid) != "allied" or g.unit_class(uid) != "transport":
		return []
	var load := truck_load(uid)
	var actions: Array = []
	var capacity: int = g.unit_steps(uid) - int(g.is_step_lost(uid))
	for passenger in load:
		capacity -= g.unit_steps(passenger) - int(g.is_step_lost(passenger))
		actions.append({"id": "truckOut", "uid": uid, "item": passenger,
			"label": "下车 " + g.unit_name(passenger)})
	var start: Dictionary = g.vp_ledger.get("truckStart", {})
	var hx: String = g.unit_state[uid]["hex"]
	if moves_gold(uid) or capacity <= 0 or start.get(uid) != hx or g.unit_state[uid].get("moved", false):
		return actions
	for passenger in g.hex_units_side(hx, "allied"):
		if passenger == uid or passenger == GOLD or start.get(passenger) != hx \
				or g.is_dg(passenger) or cargo_move_blocked(passenger) \
				or g.unit_state[passenger].get("moved", false):
			continue
		var definition: Dictionary = g.unit_def(passenger)
		if definition.get("exploit", false) or definition.get("class") in ["transport", "ship", "marker"]:
			continue
		if g.unit_steps(passenger) - int(g.is_step_lost(passenger)) <= capacity \
				and truck_pow_ready(uid, passenger):
			actions.append({"id": "truckIn", "uid": uid, "item": passenger,
				"label": "载运 " + g.unit_name(passenger)})
	return actions


func change_truck_load(action: Dictionary) -> bool:
	var truck: String = action["uid"]
	if not truck_actions(truck).has(action):
		return false
	g.push_undo("卡车装卸")
	var loads: Dictionary = g.vp_ledger["truckLoads"]
	var load: Array = loads.get_or_add(truck, [])
	if action["id"] == "truckIn":
		load.append(action["item"])
		g.unit_state[action["item"]]["moved"] = true
	else:
		# 1.10g：放下护卫时必须同时放下他看押的战俘，不能让战俘留在车上无人看押。
		var leaving: Array = [action["item"]]
		for rider in load:
			if is_pow(rider) and guard_of(rider) == action["item"]:
				leaving.append(rider)
		for rider in leaving:
			load.erase(rider)
			g.vp_ledger["unloadedPassengers"][rider] = true
			g.unit_state[rider]["moved"] = true
	return true


func destroy_exposed_trucks(entered := "") -> void:
	for uid in g.unit_state.keys():
		if not g.is_alive(uid) or g.unit_class(uid) != "transport":
			continue
		var hx: String = g.unit_state[uid]["hex"]
		if hx == "":
			continue
		if hx == entered or (g.hex_units_side(hx, "allied").all(func(other): return g.unit_class(other) == "transport") \
				and g.is_enemy_zoc(hx, "allied")):
			g.eliminate_unit(uid)
			g.vp_ledger["truckLoads"].erase(uid)


func ship_withdrawals() -> void:
	if g.turn < 3 or g.vp_ledger.get("shipWithdrawals") == g.turn:
		return
	g.vp_ledger["shipWithdrawals"] = g.turn
	for uid in g.unit_state.keys():
		var hx := str(g.unit_state[uid].get("hex", ""))
		if g.is_alive(uid) and hx != "" and g.unit_class(uid) == "ship" and g.unit_side(uid) == "allied":
			var die: int = g.roll_d6()
			g.log_event("%s 撤离骰 %d" % [g.unit_name(uid), die])
			if die <= 2:
				g._exit_unit(uid, hx, 0.0)


func unload_resupply_ship() -> void:
	var cfg: Dictionary = g.scenario.get("resupplyShip", {})
	if cfg.is_empty() or g.turn != int(cfg["unloadTurn"]):
		return
	var uid: String = cfg["uid"]
	var hx := str(g.unit_state.get(uid, {}).get("hex", ""))
	if g.is_alive(uid) and cfg["ports"].has(hx):
		g.unit_state[uid]["face_back"] = true
		g.vp_ledger["unloadedMunitions"] = hx
		g.log_event("%s 已在 %s 卸下弹药" % [g.unit_name(uid), hx])


func remove_resupply_ship() -> void:
	var cfg: Dictionary = g.scenario.get("resupplyShip", {})
	if not cfg.is_empty() and g.turn == int(cfg["unloadTurn"]) and g.vp_ledger.has("unloadedMunitions"):
		var uid: String = cfg["uid"]
		if g.is_alive(uid) and g.unit_state[uid]["hex"] != "":
			g._exit_unit(uid, g.unit_state[uid]["hex"], 0.0)


func reorganization_actions(uid: String) -> Array:
	if g.phase != g.Phase.REORGANIZATION or not g.is_alive(uid) or is_pow(uid) \
			or g.unit_side(uid) != g.active_side or uid not in ["C024", "C229", "C230"]:
		return []
	if int(g.vp_ledger.get("reorganized", {}).get(uid, -1)) == g.turn:
		return []
	var hx: String = g.unit_state[uid]["hex"]
	if hx.is_empty() or g.is_enemy_zoc(hx, g.unit_side(uid)):
		return []
	var out: Array = []
	var resources: Array = g.airdrop_mod.scenario.get("adHocCompanies", [])
	var upgrades: Array = []
	for target in g.hex_units_side(hx, g.unit_side(uid)):
		var unit: Dictionary = g.unit_def(target)
		if not g.is_step_lost(target) or g.is_dg(target) or g.is_oos(target):
			continue
		# 1.10d: Winkelmann/Sponeck only start reorganizing on turn 3.
		# 1.10e: Student's Ad Hoc companies have no turn-3 restriction.
		var eligible := false
		if g.turn >= 3 and uid == "C024" and unit.get("nation") == "du":
			eligible = true
		if g.turn >= 3 and uid == "C229" and str(unit.get("formation", "")) in ["22LL", "16", "47", "65", "72"]:
			eligible = true
		if uid == "C230" and resources.has(target):
			eligible = true
		if eligible:
			upgrades.append(target)
			out.append({"id": "reorganize", "uid": uid, "item": target,
				"label": "重整 " + g.unit_name(target)})
	if uid != "C230":
		return out
	var platoons := 0
	for loss in g.eliminated:
		var unit: Dictionary = g.unit_def(loss["id"])
		if unit.get("echelon") == "platoon" and unit.get("type") == "fj":
			platoons += 1
	if floori(platoons / 5.0) <= int(g.vp_ledger.get("adHocAwardsSpent", 0)):
		return out
	for company in resources:
		if not g.is_alive(company):
			out.append({"id": "adHoc", "uid": uid, "item": company,
				"label": "组建 " + g.unit_name(company)})
			for target in upgrades:
				out.append({"id": "adHocSplit", "uid": uid, "item": company, "upgrade": target,
					"label": "组建减编连并重整 " + g.unit_name(target)})
			break
	return out


func reorganize(action: Dictionary) -> bool:
	var uid: String = action["uid"]
	if not reorganization_actions(uid).has(action):
		return false
	g.push_undo("部队重整")
	var used: Dictionary = g.vp_ledger.get_or_add("reorganized", {})
	used[uid] = g.turn
	var kind: String = action["id"]
	var target: String = action["item"]
	if kind == "reorganize":
		g.unit_state[target]["step_loss"] = false
	else:
		g._place_unit(target, g.unit_state[uid]["hex"], kind == "adHocSplit")
		g.vp_ledger["adHocAwardsSpent"] = int(g.vp_ledger.get("adHocAwardsSpent", 0)) + 1
		if kind == "adHocSplit":
			g.unit_state[action["upgrade"]]["step_loss"] = false
	g.log_event("%s 重整 %s" % [g.unit_name(uid), g.unit_name(target)])
	g.invalidate_zoc()
	return true
