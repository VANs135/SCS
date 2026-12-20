extends SceneTree

## 联机推进路径与战损顺序的裁判层回归（不联网，直接走 DecisionFlow）。
const Flow = preload("res://scripts/core/decision_flow.gd")
var fails := 0


func _init() -> void:
	call_deferred("_run")


func check(label: String, ok: bool) -> void:
	print("PASS  " if ok else "FAIL  ", label)
	if not ok:
		fails += 1


func _new_state(work_id: String, sid: String) -> GameState:
	var s := GameState.new()
	if not s.load_work(work_id, sid, 1944):
		return null
	s.setup_auto_all()
	s.setup_active = false
	s.set_undo_enabled(false)
	s.invalidate_zoc()
	return s


func _find_route(s) -> Dictionary:
	for raw in s.unit_state.keys():
		var uid := str(raw)
		if not s.is_alive(uid) or not s.regular_combat_unit(uid) \
				or not s.can_advance_multiple(uid):
			continue
		var start := str((s.unit_state[uid] as Dictionary).get("hex", ""))
		if start == "" or not s.hexes.has(start):
			continue
		for nb in HexGrid.neighbors(start):
			var h1 := str(nb)
			if h1 == start or not s.hexes.has(h1) or not s.hex_units(h1).is_empty():
				continue
			if s.prepared_span_at_edge(start, h1) or not s._advance_ok(uid, start, h1):
				continue
			for nb2 in HexGrid.neighbors(h1):
				var h2 := str(nb2)
				if h2 == start or h2 == h1 or not s.hexes.has(h2) \
						or not s.hex_units(h2).is_empty():
					continue
				if s.prepared_span_at_edge(h1, h2) or not s._advance_ok(uid, h1, h2):
					continue
				return {"uid": uid, "start": start, "h1": h1, "h2": h2}
	return {}


func _load_with_route() -> Dictionary:
	for pair in [["it-never-snows", "5.12"], ["rostov-41", "2.2"],
			["fallschirmjaeger", "5.1"], ["autumn-for-barbarossa", "5.0"]]:
		var s := _new_state(str(pair[0]), str(pair[1]))
		if s == null:
			continue
		var c := _find_route(s)
		if not c.is_empty():
			return {"s": s, "c": c}
	return {}


func _decision_for(c: Dictionary, steps: int) -> Dictionary:
	return {"kind": Flow.K_ADVANCE, "options": {
		"target": str(c["h1"]), "steps": steps,
		"units": [{"uid": str(c["uid"]), "name": str(c["uid"]), "from": str(c["start"])}]}}


func _combat_for(c: Dictionary, retreat_steps: int) -> Dictionary:
	return {"d": {"target": str(c["h1"]), "attacker_ids": [str(c["uid"])],
		"def_retreat": retreat_steps, "overrun": false},
		"stage": Flow.ST_ADVANCE, "plan": {}}


func _far_hex(s, from: String) -> String:
	for raw in s.hexes:
		var hx := str(raw)
		if HexGrid.distance(from, hx) > 1:
			return hx
	return ""


func _find_retreat_route(s) -> Dictionary:
	for raw in s.unit_state.keys():
		var uid := str(raw)
		if not s.is_alive(uid):
			continue
		var start := str((s.unit_state[uid] as Dictionary).get("hex", ""))
		if start == "":
			continue
		var side := str(s.unit_side(uid))
		var opts1: Array = s.retreat_next_hexes(uid, start, "")
		for raw1 in opts1:
			var h1 := str(raw1)
			if s.is_enemy_zoc(h1, side):
				continue
			var opts2: Array = s.retreat_next_hexes(uid, start, h1)
			for raw2 in opts2:
				var h2 := str(raw2)
				if h2 == start or h2 == h1 or s.is_enemy_zoc(h2, side):
					continue
				return {"uid": uid, "start": start, "h1": h1, "h2": h2,
					"side": side, "hexes": opts1}
	return {}


func _run() -> void:
	var found := _load_with_route()
	check("找到可验证多格推进的真实单位与路线", not found.is_empty())
	if found.is_empty():
		quit(1)
		return
	var s = found["s"]
	var c: Dictionary = found["c"]
	var uid := str(c["uid"])

	# ---- 多格推进：非法路径在裁判层全部拒绝，不能改动盘面 ----
	var bad_empty: Dictionary = Flow.apply_answer(s, _combat_for(c, 2), _decision_for(c, 2),
		{"units": [], "paths": {uid: [str(c["h2"])]}})
	check("未勾选的单位不能塞路径", not bool(bad_empty.get("ok", false)))
	check("拒绝后单位仍在出发格", str(s.unit_state[uid]["hex"]) == str(c["start"]))
	var far := _far_hex(s, str(c["h1"]))
	var bad_far: Dictionary = Flow.apply_answer(s, _combat_for(c, 2), _decision_for(c, 2),
		{"units": [uid], "paths": {uid: [far]}})
	check("非法路径格被拒绝", not bool(bad_far.get("ok", false)))
	var too_long: Dictionary = Flow.apply_answer(s, _combat_for(c, 2), _decision_for(c, 2),
		{"units": [uid], "paths": {uid: [str(c["h2"]), str(c["h2"])]}})
	check("超过进击步数的路径被拒绝", not bool(too_long.get("ok", false)))
	check("多次拒绝后盘面未变", str(s.unit_state[uid]["hex"]) == str(c["start"]))

	var good: Dictionary = Flow.apply_answer(s, _combat_for(c, 2), _decision_for(c, 2),
		{"units": [uid], "paths": {uid: [str(c["h2"])]}})
	check("合法多格推进路径被接受", bool(good.get("ok", false)))
	check("多格推进后到达路径末格", str(s.unit_state[uid]["hex"]) == str(c["h2"]))

	# ---- 单步推进：不提供路径，照旧只进目标格 ----
	for pair in [["it-never-snows", "5.12"], ["rostov-41", "2.2"],
			["fallschirmjaeger", "5.1"], ["autumn-for-barbarossa", "5.0"]]:
		var s1 := _new_state(str(pair[0]), str(pair[1]))
		if s1 == null:
			continue
		var c1 := _find_route(s1)
		if c1.is_empty():
			continue
		var uid1 := str(c1["uid"])
		var one: Dictionary = Flow.apply_answer(s1, _combat_for(c1, 1), _decision_for(c1, 1),
			{"units": [uid1]})
		check("单步推进无路径也可提交", bool(one.get("ok", false)))
		check("单步推进只进目标格", str(s1.unit_state[uid1]["hex"]) == str(c1["h1"]))
		break

	# ---- 多格撤退：与单人同一次选完整路径，裁判一次校验并走完 ----
	var sr := _new_state("it-never-snows", "5.12")
	check("撤退路径用例盘面载入", sr != null)
	if sr != null:
		var rc := _find_retreat_route(sr)
		check("找到可验证多步撤退的真实单位与路线", not rc.is_empty())
		if not rc.is_empty():
			var ru := str(rc["uid"])
			var side := str(rc["side"])
			var start := str(rc["start"])
			var h1 := str(rc["h1"])
			var h2 := str(rc["h2"])
			sr._retreat_resolution = {"ids": [ru], "paths": {}, "origin": start,
				"origins": {ru: start}, "steps": 2, "step": 0, "side": side,
				"preferred": [], "defer": true}
			sr.retreat_path_pending = [ru]
			var rdec := {"kind": Flow.K_RETREAT_HOP, "owner": side,
				"options": {"step": 0, "steps": 2, "origin": start, "units": [
					{"uid": ru, "name": sr.unit_name(ru), "from": start,
					"origin": start, "hexes": (rc["hexes"] as Array).duplicate()}]}}
			var rfar := _far_hex(sr, h1)
			var rbad: Dictionary = Flow.apply_answer(sr, {}, rdec,
				{"paths": {ru: [h1, rfar]}})
			check("撤退路径后续非法格被拒绝", not bool(rbad.get("ok", false)))
			check("拒绝后撤退单位仍在出发格",
				str(sr.unit_state[ru]["hex"]) == start)
			var roob: Dictionary = Flow.apply_answer(sr, {}, rdec,
				{"paths": {ru: [h1, h2, h2]}})
			check("超过剩余撤退步数的路径被拒绝", not bool(roob.get("ok", false)))
			var rgood: Dictionary = Flow.apply_answer(sr, {}, rdec,
				{"paths": {ru: [h1, h2]}})
			check("完整撤退路径一次被接受", bool(rgood.get("ok", false)))
			check("完整撤退路径一次走完两格", str(sr.unit_state[ru]["hex"]) == h2)

	# ---- 8.0a/8.0b：首点必须先由印刷战力最高者承担，顺序错要被裁判拒绝 ----
	var st := _new_state("it-never-snows", "5.12")
	check("战损顺序用例盘面载入", st != null)
	if st != null:
		var pair_ids: Array = []
		for raw in st.unit_state.keys():
			var u := str(raw)
			if not st.is_alive(u) or int(st.loss_capacity(u)) <= 0:
				continue
			for raw2 in st.unit_state.keys():
				var v := str(raw2)
				if v == u or not st.is_alive(v) or int(st.loss_capacity(v)) <= 0:
					continue
				if st.unit_side(u) != st.unit_side(v):
					continue
				if st.printed_defense(u) == st.printed_defense(v):
					continue
				pair_ids = [u, v]
				break
			if not pair_ids.is_empty():
				break
		check("找到印刷防御不同的两枚单位", pair_ids.size() == 2)
		if pair_ids.size() == 2:
			var u1 := str(pair_ids[0])
			var u2 := str(pair_ids[1])
			var strong := u1 if st.printed_defense(u1) > st.printed_defense(u2) else u2
			var weak := u2 if strong == u1 else u1
			var d_loss := {"defender_ids": [weak, strong], "def_loss": 2, "def_retreat": 0,
				"target": ""}
			var dec_loss := {"kind": Flow.K_COMBAT_LOSS, "stage": "def",
				"options": {"loss": 2, "retreat": 0, "units": [
					{"uid": weak, "capacity": int(st.loss_capacity(weak))},
					{"uid": strong, "capacity": int(st.loss_capacity(strong))}]}}
			var bad_order: Dictionary = Flow.apply_answer(st,
				{"d": d_loss.duplicate(true), "stage": "def", "plan": {}},
				dec_loss, {"steps": 0, "units": [weak, strong]})
			check("8.0a 拆分首点顺序错误被拒绝", not bool(bad_order.get("ok", false)))
			var good_order: Dictionary = Flow.apply_answer(st,
				{"d": d_loss.duplicate(true), "stage": "def", "plan": {}},
				dec_loss, {"steps": 0, "units": [strong, weak]})
			check("8.0a 最高战力先损被接受", bool(good_order.get("ok", false)))

	quit(int(fails > 0))