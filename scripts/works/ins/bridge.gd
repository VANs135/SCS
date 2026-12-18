extends RefCounted
##
## INS 1.15 / 3.2：桥标记（Prepared / Blown）、工兵架桥、爆桥判定、渡口。
## 状态容器仍在 GameState；桥的规则与流程归作品层。

const HexGrid = preload("res://scripts/core/hexgrid.gd")

var g = null
## 格边→桥标索引：桥标状态（prepared/blown/gone）会原地改写，索引里存的是
## 同一批字典引用，所以状态变化立即生效；只有桥表增删时才需要重建。
## 5.4 有 11 座桥，补给/ZOC 逐边判定会调用上万次，逐次遍历桥表太慢。
var _edge_bridges: Dictionary = {}
var _full_hex_bridges: Dictionary = {}
var _indexed_count := -1
var _indexed_sample: Dictionary = {}


func _init(state) -> void:
	g = state


func _build_bridge_index() -> void:
	_edge_bridges.clear()
	_full_hex_bridges.clear()
	for b in g.bridges:
		for pair in b.get("spans", []):
			if not (pair is Array) or pair.size() < 2:
				continue
			var a := str(pair[0])
			var c := str(pair[1])
			if a == "" or c == "":
				continue
			if not _edge_bridges.has(a):
				_edge_bridges[a] = {}
			if not (_edge_bridges[a] as Dictionary).has(c):
				_edge_bridges[a][c] = []
			(_edge_bridges[a][c] as Array).append(b)
			if not _edge_bridges.has(c):
				_edge_bridges[c] = {}
			if not (_edge_bridges[c] as Dictionary).has(a):
				_edge_bridges[c][a] = []
			(_edge_bridges[c][a] as Array).append(b)
		if bool(b.get("fullHex", false)):
			var bh := str(b.get("hex", ""))
			if bh != "":
				if not _full_hex_bridges.has(bh):
					_full_hex_bridges[bh] = []
				(_full_hex_bridges[bh] as Array).append(b)
	_indexed_count = g.bridges.size()
	_indexed_sample = g.bridges[0] if not g.bridges.is_empty() else {}


## 读档、撤回、联机镜像都会把 g.bridges 整组换成新字典；桥数不变时
## 计数判断会留下指向旧字典的索引，表现为“桥面已翻 Blown，却仍能过河”。
func invalidate_index() -> void:
	_indexed_count = -1


func _ensure_bridge_index() -> void:
	# 数量相同但首元素已换人 = 数组被整组替换（读档/撤回/联机镜像）。
	var replaced := false
	if not g.bridges.is_empty():
		replaced = not is_same(_indexed_sample, g.bridges[0])
	elif not _indexed_sample.is_empty():
		replaced = true
	if _indexed_count != g.bridges.size() or replaced:
		_build_bridge_index()


func _bridges_for_edge(a: String, c: String) -> Array:
	var row = _edge_bridges.get(a)
	if row == null:
		return []
	return row.get(c, [])


## 桥目录与每本剧本的在场清单都在 bridges.json 里；剧本只决定“哪几座在场、
## 哪几座已毁”，桥位与桥边一律以地图 hexsides 为准（路与水同边即桥）。
func _prepare_bridges() -> void:
	g.bridges.clear()
	g.bridge_queue.clear()
	g.bridge_catalog.clear()
	g.bridge_data = {}
	g.engineer_works.clear()
	g.pontoon_ready = false
	g.pontoon_hex = ""
	g.pontoon_banks.clear()
	if g.profile == null:
		return
	var path = str(g.profile.data_dir) + "bridges.json"
	if not FileAccess.file_exists(path):
		return
	var bd = g._read_json(path)
	if bd == null or not (bd is Dictionary):
		return
	g.bridge_data = bd
	for e in bd.get("catalog", []):
		if e is Dictionary:
			g.bridge_catalog[str(e.get("id", ""))] = e
	var pon: Dictionary = bd.get("pontoon", {}) if bd.get("pontoon", {}) is Dictionary else {}
	g.pontoon_hex = str(pon.get("hex", ""))
	for bank in pon.get("banks", []):
		if str(bank) != "":
			g.pontoon_banks.append(str(bank))
	var sc: Dictionary = bd.get("scenarios", {}) if bd.get("scenarios", {}) is Dictionary else {}
	var entry = sc.get(str(g.scenario.get("scenarioId", "")), {})
	if not (entry is Dictionary):
		entry = {}
	for id in entry.get("prepared", []):
		var b = _bridge_from_catalog(str(id), "prepared")
		if not b.is_empty():
			g.bridges.append(b)
	for id in entry.get("blown", []):
		var b = _bridge_from_catalog(str(id), "blown")
		if not b.is_empty():
			g.bridges.append(b)
	_build_bridge_index()


func _bridge_from_catalog(id: String, status: String) -> Dictionary:
	var e: Dictionary = g.bridge_catalog.get(id, {})
	if e.is_empty():
		return {}
	var rng_arr: Array = e.get("roll", [4, 6])
	return {
		"id": id,
		"name": str(e.get("name", id)),
		"hex": str(e.get("hex", "")),
		"roll": [int(rng_arr[0]), int(rng_arr[-1])],
		"image": str(e.get("image", "")),
		"fullHex": bool(e.get("fullHex", false)),
		"spans": (e.get("spans", []) as Array).duplicate(true),
		"status": status,
	}


func bridge_by_id(id: String) -> Dictionary:
	for b in g.bridges:
		if str(b.get("id", "")) == id:
			return b
	return {}


## 印花格上的桥（一座格上只可能有一座）。
func bridge_at_hex(hx: String) -> Dictionary:
	for b in g.bridges:
		if str(b.get("hex", "")) == hx:
			return b
	return {}


## 桥的两端格：格边桥取每条 span 的两端，全格桥再加上桥格本身。
func bridge_ends(b: Dictionary) -> Array:
	var out: Array = []
	for pair in b.get("spans", []):
		for x in pair:
			if not out.has(str(x)):
				out.append(str(x))
	var hx = str(b.get("hex", ""))
	if hx != "" and not out.has(hx):
		out.append(hx)
	return out


## 3.2：普通格边桥的桥跨本身。盟军必须先在桥端触发爆桥判定，
## 判定前不能一步跨过去；全格桥不走这里（进入桥格本身就是触发）。
func prepared_span_at_edge(a: String, c: String) -> bool:
	_ensure_bridge_index()
	for b in _bridges_for_edge(a, c):
		if str(b.get("status", "")) == "prepared" and not bool(b.get("fullHex", false)):
			return true
	return false


func _bridge_span_matches(b: Dictionary, a: String, c: String) -> bool:
	for pair in b.get("spans", []):
		if (str(pair[0]) == a and str(pair[1]) == c) or (str(pair[0]) == c and str(pair[1]) == a):
			return true
	return false


## 桥毁之后既不能渡也不能穿越桥格；浮桥铺成后照常通行。
func bridge_blocks_move(a: String, c: String) -> bool:
	_ensure_bridge_index()
	for b in _bridges_for_edge(a, c):
		if str(b.get("status", "")) == "blown":
			return true
	for b in _full_hex_bridges.get(a, []):
		if str(b.get("status", "")) == "blown":
			return true
	for b in _full_hex_bridges.get(c, []):
		if str(b.get("status", "")) == "blown":
			return true
	return false


## 1.13：全格桥炸毁后桥已不存在，该格退回 Enclosed，只有 DUKW 能穿（不能停）。
## 只认“全格桥炸毁”这一种；普通格边桥炸毁后仍是海线，DUKW 不得凭此通过。
func blown_full_hex_at_edge(a: String, c: String) -> bool:
	_ensure_bridge_index()
	for b in _bridges_for_edge(a, c):
		if str(b.get("status", "")) == "blown" and not bool(b.get("fullHex", false)):
			return false
	for b in _full_hex_bridges.get(a, []):
		if str(b.get("status", "")) == "blown":
			return true
	for b in _full_hex_bridges.get(c, []):
		if str(b.get("status", "")) == "blown":
			return true
	return false


## 1.8a / 1.12c / 1.16：还在 Prepared 面（未爆、未成桥）的桥跨的格边。
## 补给的指定路线不能跨它，道路行军也不能穿它。
func prepared_bridge_at_edge(a: String, c: String) -> bool:
	_ensure_bridge_index()
	for b in _bridges_for_edge(a, c):
		if str(b.get("status", "")) == "prepared":
			return true
	for b in _full_hex_bridges.get(a, []):
		if str(b.get("status", "")) == "prepared":
			return true
	for b in _full_hex_bridges.get(c, []):
		if str(b.get("status", "")) == "prepared":
			return true
	return false


func is_bridge_engineer(uid: String) -> bool:
	var c = g._caps_of(uid)
	return c.has("engineer_emplace") or c.has("pioneer_as_engineer")


## 1.15c：桥接单位架桥。成功翻桥面，单位寄存为桥标（不占堆叠）。
func build_bridge(uid: String, spans: Array) -> Dictionary:
	if not g.is_bridging_unit(uid):
		return {"ok": false, "reason": "not_bridging_unit"}
	if g.profile == null or g.profile.bridge_build_rolls().is_empty():
		return {"ok": false, "reason": "no_bridge_rule"}
	if not g.emplace_ok(uid, spans):
		return {"ok": false, "reason": "not_emplaced"}
	if not g._spans_are_sea_lines(spans):
		return {"ok": false, "reason": "not_sea_line"}
	for sp in spans:
		if not g.engineer_work_for(str(sp[0]), str(sp[1])).is_empty():
			return {"ok": false, "reason": "work_exists"}
	if int(g.unit_state[uid].get("bridge_try_turn", -1)) == g.turn:
		return {"ok": false, "reason": "already_tried"}
	g.push_undo("架桥 %s" % g.unit_name(uid))
	g.unit_state[uid]["bridge_try_turn"] = g.turn
	var roll = g.roll_d6()
	var rolls = g.profile.bridge_build_rolls()
	var ok = roll >= int(rolls[0]) and roll <= int(rolls[-1])
	if not ok:
		g._log("1.15c：%s 架桥掷 %d，失败，下个移动阶段可再试。" % [g.unit_name(uid), roll])
		g.state_revision += 1
		return {"ok": true, "built": false, "roll": roll}
	var st: Dictionary = g.unit_state[uid].duplicate(true)
	g.unit_state.erase(uid)
	g.invalidate_zoc()
	g.engineer_works.append({
		"kind": "bridge", "side": "", "hex": str(spans[0][0]),
		"spans": spans.duplicate(true), "turn": g.turn, "uid": uid, "unit": st,
	})
	g._log("1.15c：%s 架桥掷 %d，成功，桥已建成。" % [g.unit_name(uid), roll])
	g.state_revision += 1
	return {"ok": true, "built": true, "roll": roll}


## 1.15c：把桥翻回桥接单位，落在任一岸，之后可正常移动。
func flip_back_bridge(index: int, bank: String) -> bool:
	if index < 0 or index >= g.engineer_works.size():
		return false
	var w: Dictionary = g.engineer_works[index]
	if str(w.get("kind", "")) != "bridge":
		return false
	if g.phase != GameState.Phase.MOVEMENT or g.active_side != "allied":
		return false
	if int(w.get("turn", g.turn)) >= g.turn:
		return false
	if not g._span_ends(w.get("spans", [])).has(bank):
		return false
	var st: Dictionary = (w.get("unit", {}) as Dictionary).duplicate(true)
	if st.is_empty():
		return false
	var uid = str(w.get("uid", ""))
	if uid == "":
		return false
	g.push_undo("翻回桥接单位")
	st["hex"] = bank
	st["mp_spent"] = 0.0
	st["moved"] = false
	g.unit_state[uid] = st
	g.engineer_works.remove_at(index)
	g.invalidate_zoc()
	g.state_revision += 1
	return true


## 3.2 的触发：盟军以常规移动 / 扩张移动 / 战后推进进入桥端格的那一刻，
## 德军必须决定爆不爆。撤退与陆路行军不触发（本函数只被这三条路径调用）。
## 战后推进发生在 COMBAT 阶段，所以这里要放行 COMBAT，不能只认移动/扩张。
func prepared_ends_for(side: String) -> Dictionary:
	var ends := {}
	if side != "allied":
		return ends
	if g.phase != GameState.Phase.MOVEMENT and g.phase != GameState.Phase.EXPLOITATION \
			and g.phase != GameState.Phase.COMBAT:
		return ends
	for b in g.bridges:
		if str(b.get("status", "")) != "prepared":
			continue
		var bhex := str(b.get("hex", ""))
		var full := bool(b.get("fullHex", false))
		for hx in bridge_ends(b):
			# 1.13：全格桥的桥格本身是过路格，不是「桥端」。把桥格当终点会
			# 让北岸单位只能走到桥上、永远下不了南岸；3.2 的触发另走 _bridge_note_enter。
			if full and str(hx) == bhex:
				continue
			if not ends.has(hx):
				ends[hx] = []
			ends[hx].append(b)
	return ends


func _bridge_note_enter(uid: String, hx: String) -> void:
	if g.unit_side(uid) != "allied":
		return
	if g.phase != GameState.Phase.MOVEMENT and g.phase != GameState.Phase.EXPLOITATION \
			and g.phase != GameState.Phase.COMBAT:
		return
	for b in g.bridges:
		if str(b.get("status", "")) != "prepared":
			continue
		if not bridge_ends(b).has(hx):
			continue
		var id = str(b["id"])
		if not g.bridge_queue.has(id):
			g.bridge_queue.append(id)
			g._log("3.2：盟军进入 %s 端，%s（%s）需要德军决定是否爆破。" % [hx, b["name"], id])
		g.state_revision += 1


## 盟军移动阶段开始时，桥端已经有盟军，也要立刻问一次。
func _bridge_scan_movement_start() -> void:
	_bridge_scan_pontoon_start()
	if g.active_side != "allied" or g.bridges.is_empty():
		return
	for b in g.bridges:
		if str(b.get("status", "")) != "prepared":
			continue
		var occupied = ""
		for end_hx in bridge_ends(b):
			if not g.hex_units_side(str(end_hx), "allied").is_empty():
				occupied = str(end_hx)
				break
		if occupied == "":
			continue
		var id = str(b["id"])
		if not g.bridge_queue.has(id):
			g.bridge_queue.append(id)
			g._log("3.2：盟军移动阶段开始时 %s 端已有盟军，%s（%s）需要德军决定。" % [occupied, b["name"], id])
			g.state_revision += 1


## 当前要德军决断的那座桥；队列里已失效的（已爆/已移除）先剔掉。
func bridge_pending() -> Dictionary:
	while not g.bridge_queue.is_empty():
		var b = bridge_by_id(str(g.bridge_queue[0]))
		if b.is_empty() or str(b.get("status", "")) != "prepared":
			g.bridge_queue.pop_front()
			continue
		return b
	return {}


func bridge_pending_count() -> int:
	var n = 0
	for id in g.bridge_queue:
		var b = bridge_by_id(str(id))
		if not b.is_empty() and str(b.get("status", "")) == "prepared":
			n += 1
	return n


## 德军做决定：blow=true 掷 1 骰，落在计数器段内桥毁（翻 Blown 面），
## 否则桥存留、标记移除；blow=false 直接移除标记。两种结果此后再不能爆。
func resolve_bridge_decision(id: String, blow: bool) -> Dictionary:
	var b = bridge_by_id(id)
	if b.is_empty() or str(b.get("status", "")) != "prepared":
		return {"ok": false, "reason": "no_bridge"}
	g.push_undo("爆桥 %s" % str(b["name"]))
	g.bridge_queue.erase(id)
	if not blow:
		b["status"] = "gone"
		g._log("3.2：德军不爆破 %s（%s），标记移除，此后再不能爆。" % [b["name"], b["hex"]])
		g.invalidate_zoc()
		return {"ok": true, "decision": "hold", "destroyed": false, "roll": 0, "bridge": b}
	var roll = g.roll_d6()
	var rng_arr: Array = b.get("roll", [4, 6])
	var lo = int(rng_arr[0])
	var hi = int(rng_arr[-1])
	var hit = roll >= lo and roll <= hi
	if not hit:
		b["status"] = "gone"
		g._log("3.2：德军爆破 %s，掷 %d 不在 %d-%d 内，桥存留，标记移除。" % [b["name"], roll, lo, hi])
		g.invalidate_zoc()
		return {"ok": true, "decision": "blow", "destroyed": false, "roll": roll, "bridge": b}
	b["status"] = "blown"
	g._log("3.2：德军爆破 %s，掷 %d 在 %d-%d 内，桥被炸毁。" % [b["name"], roll, lo, hi])
	_resolve_blown_bridge(b)
	g.invalidate_zoc()
	return {"ok": true, "decision": "blow", "destroyed": true, "roll": roll, "bridge": b}


## 桥毁当口：桥格上的盟军直接消灭，桥格上的德军退到桥的一端。
func _resolve_blown_bridge(b: Dictionary) -> void:
	var hx = str(b.get("hex", ""))
	if hx == "" or not bool(b.get("fullHex", false)):
		return
	for uid in g.hex_units_side(hx, "allied"):
		g.eliminate_unit(uid)
		g._log("3.2：桥上盟军 %s 随桥炸毁被消灭。" % g.unit_name(uid))
	var ends = bridge_ends(b)
	for uid in g.hex_units_side(hx, "german"):
		var dest = ""
		for end in ends:
			if end == hx:
				continue
			if g.enemy_units_at(end, "german").is_empty() \
					and g.stack_count(end, "german") < g._stack_limit_at(end, "german"):
				dest = str(end)
				break
		if dest == "":
			for end in ends:
				if end != hx:
					dest = str(end)
					break
		if dest != "":
			g.unit_state[uid]["hex"] = dest
			g._log("3.2：桥上德军 %s 退到 %s。" % [g.unit_name(uid), dest])
	g.invalidate_zoc()


## 1.15d：任何工兵「本方移动阶段开始时就在连接安恒浮桥格的公路格上」
## （1.15a 的 emplaced：未移动、未 DG），浮桥即铺成；不是移动进去的瞬间铺。
func _bridge_scan_pontoon_start() -> void:
	if g.pontoon_ready or g.pontoon_hex == "" or not g.hexes.has(g.pontoon_hex):
		return
	for uid in g.unit_state.keys():
		if g.unit_side(str(uid)) != g.active_side:
			continue
		_bridge_check_pontoon(str(uid), str((g.unit_state[uid] as Dictionary).get("hex", "")))


func _bridge_check_pontoon(uid: String, hx: String) -> void:
	if g.pontoon_ready or g.pontoon_hex == "" or not g.hexes.has(g.pontoon_hex):
		return
	if not g.unit_state.has(uid) or str((g.unit_state[uid] as Dictionary).get("hex", "")) != hx:
		return
	var caps: Array = g.unit_def(uid).get("capabilities", [])
	if not caps.has("pontoon_bridge_complete"):
		return
	if not _pontoon_emplaced(uid, hx):
		return
	g.push_undo("铺安恒浮桥")
	g.pontoon_ready = true
	g._log("1.15d：工兵 %s 已在 %s（安恒浮桥旁的公路格）就位，浮桥铺成（Pontoon Completed），此后按全格桥使用。" % [
		g.unit_name(uid), hx])
	g.state_revision += 1


## 1.15a：emplaced = 本方移动阶段开始时就在该公路格上，且未移动、未 DG。
func _pontoon_emplaced(uid: String, hx: String) -> bool:
	# 1.15a/1.15d：必须是该工兵本方（friendly）的移动阶段，不能借对方的
	# 移动阶段开局扫描完成浮桥。
	if g.phase != g.Phase.MOVEMENT or not g.is_alive(uid):
		return false
	if g.unit_side(uid) != g.active_side:
		return false
	if not _pontoon_road_hex(hx):
		return false
	var st: Dictionary = g.unit_state.get(uid, {})
	if st.is_empty() or bool(st.get("dg", false)):
		return false
	return not bool(st.get("moved", false)) and float(st.get("mp_spent", 0.0)) <= 0.01


## 1.15d：必须是「进入并紧邻浮桥格的公路格」，不是随便一个带路的邻格。
func _pontoon_road_hex(hx: String) -> bool:
	if hx == "" or hx == g.pontoon_hex:
		return false
	if HexGrid.distance(hx, g.pontoon_hex) != 1:
		return false
	# 1.15d「either of the road hexes」：两端岸格都算进桥公路格。
	if g.pontoon_banks.has(hx):
		return true
	var phex: Dictionary = g.hexes.get(g.pontoon_hex, {})
	if (phex.get("road_nb", []) as Array).has(hx):
		return true
	var edge := str(g.edge_kind(g.pontoon_hex, hx)).to_lower()
	return edge.contains("road") or edge.contains("railroad")
