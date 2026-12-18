extends SceneTree

## INS 3.2 桥标记：16 座具名桥 + Bridge Blown 背面 + 1.15d 浮桥。
## 剧本清单按原著 5.1–5.12 抄录；桥边一律以地图 hexsides 为准（路与水同边即桥）。

var fails := 0


func check(label: String, got, want) -> void:
	var ok: bool = got == want
	if ok:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _open(sid: String, seed_v: int = 11):
	var gs = load("res://scripts/core/game_state.gd").new()
	gs.load_work("it-never-snows", sid, seed_v)
	return gs


func _ids(gs) -> Array:
	var out: Array = []
	for b in gs.bridges:
		out.append(str(b["id"]))
	return out


func _blown_ids(gs) -> Array:
	var out: Array = []
	for b in gs.bridges:
		if str(b["status"]) == "blown":
			out.append(str(b["id"]))
	return out


func _status(gs, id: String) -> String:
	var b: Dictionary = gs.bridge_by_id(id)
	return "" if b.is_empty() else str(b["status"])


func _first_unit(gs, side: String, hx: String = "") -> String:
	for uid in gs.unit_state:
		if str(gs.unit_side(uid)) != side or not gs.is_alive(uid):
			continue
		if hx != "" and str(gs.unit_state[uid]["hex"]) != hx:
			continue
		return str(uid)
	return ""


## 5.1 的盟军全在空降批次里，初设时盘上一个也没有；测试直接摆一个上去。
func _spawn(gs, hx: String, def_id: String = "INS-0359") -> String:
	gs.unit_state[def_id] = {"hex": hx, "step_loss": false, "dg": false, "oos": false,
		"mp_spent": 0.0, "moved": false, "attacked": false, "barraged_turn": -1,
		"start_in_ezoc": false, "eliminated": false}
	return def_id


func _run() -> void:
	# ---- 目录与贴图
	var gs1 = _open("5.1")
	check("5.1 桥数", gs1.bridges.size(), 16)
	check("5.1 全 Prepared", _blown_ids(gs1).size(), 0)
	check("5.1 桥序首", str(gs1.bridges[0]["id"]), "A14.02")
	check("5.1 桥序末", str(gs1.bridges[15]["id"]), "E55.25")
	check("A14.02 名称", str(gs1.bridge_by_id("A14.02")["name"]), "Honinghutje RR Bridge")
	check("A14.02 骰段", gs1.bridge_by_id("A14.02")["roll"], [4, 6])
	check("B23.33 骰段", gs1.bridge_by_id("B23.33")["roll"], [5, 6])
	check("D1.32 骰段", gs1.bridge_by_id("D1.32")["roll"], [4, 6])
	check("桥目录 16 条", gs1.bridge_catalog.size(), 16)
	check("浮桥格", gs1.pontoon_hex, "A.49.7")
	check("浮桥未铺", gs1.pontoon_ready, false)
	# 贴图文件必须在 assets 里，否则盘面会掉回色块
	var missing := ""
	for b in gs1.bridges:
		var p := "res://assets/markers/ins/" + str(b["image"])
		if not FileAccess.file_exists(p):
			missing += str(b["id"]) + " "
	check("桥正面贴图齐全", missing, "")
	check("Blown 背面贴图", FileAccess.file_exists("res://assets/markers/ins/Misc_BridgeBlown.png"), true)
	check("浮桥完成贴图", FileAccess.file_exists("res://assets/markers/ins/Pont_Comp.png"), true)
	check("空军 USAir", FileAccess.file_exists("res://assets/markers/ins/USAir.png"), true)
	check("空军 BritAir", FileAccess.file_exists("res://assets/markers/ins/BritAir.png"), true)
	check("空军 Axis_Air2", FileAccess.file_exists("res://assets/markers/ins/Axis_Air2.png"), true)

	# ---- 桥边（路 + 水 = 桥）
	var a48: Dictionary = gs1.bridge_by_id("A48.05")
	check("A48.05 双向桥边", (a48["spans"] as Array).size(), 2)
	check("A48.05 是全格桥", bool(a48["fullHex"]), true)
	check("A48.05 一边到 A.47.6", gs1._bridge_span_matches(a48, "A.48.5", "A.47.6"), true)
	var son: Dictionary = gs1.bridge_by_id("E55.25")
	check("Son 用地图真桥边", (son["spans"] as Array).size(), 1)
	check("Son 桥边落在 55.24-54.24", str((son["spans"][0] as Array)[0]), "E_Top.55.24")
	check("Son 印花格仍在 E.55.25", str(son["hex"]), "E_Top.55.25")
	var c16: Dictionary = gs1.bridge_by_id("C16.15")
	check("C16.15 单边", (c16["spans"] as Array).size(), 1)
	check("桥两端含印花格", gs1.bridge_ends(c16).has("C.16.15"), true)

	# ---- 12 本剧本的在场清单
	var gs2 = _open("5.2")
	check("5.2 沿用 5.1", _ids(gs2).size(), 16)
	var gs3 = _open("5.3")
	check("5.3 桥数", gs3.bridges.size(), 11)
	check("5.3 C61.17 仍为 prepared（原文 Prepared Side Up）", _status(gs3, "C61.17"), "prepared")
	check("5.3 A44.11 已毁面朝上", _status(gs3, "A44.11"), "blown")
	check("5.3 A48.05 不在场", gs3.bridge_by_id("A48.05").is_empty(), true)
	check("5.3 B5.27 不在场", gs3.bridge_by_id("B5.27").is_empty(), true)
	check("5.3 C15.13 不在场", gs3.bridge_by_id("C15.13").is_empty(), true)
	var gs4 = _open("5.4")
	check("5.4 桥数", gs4.bridges.size(), 11)
	check("5.4 C61.17 仍为 prepared", _status(gs4, "C61.17"), "prepared")
	check("5.4 A44.11 已毁", _status(gs4, "A44.11"), "blown")
	check("5.4 A14.02 已毁", _status(gs4, "A14.02"), "blown")
	var gs5 = _open("5.5")
	check("5.5 只有 A44.11", _ids(gs5), ["A44.11"])
	check("5.5 A44.11 已毁", _status(gs5, "A44.11"), "blown")
	var gs6 = _open("5.6")
	check("5.6 无桥标记", gs6.bridges.size(), 0)
	var gs7 = _open("5.7")
	check("5.7 只有 B22.34", _ids(gs7), ["B22.34"])
	# 1.13：全格桥的桥格是过路格。北岸单位必须能一路走到南岸，
	# 不能把桥格本身当成「桥端」把移动截断在桥上。
	gs7.phase = GameState.Phase.MOVEMENT
	gs7.active_side = "allied"
	gs7.unit_state.clear()
	var cross_uid := _spawn(gs7, "B.23.35", "INS-0359")
	gs7.invalidate_zoc()
	check("5.7 全格桥南北互通", gs7.reachable(cross_uid).has("B.21.34"), true)
	check("5.7 桥格仍是桥端（3.2 触发）",
		gs7._bridge_stops_for("allied").has("B.22.34"), false)
	gs7.bridge_queue.clear()
	var onto_bridge = gs7.move_unit(cross_uid, "B.22.34")
	check("5.7 进入桥格仍要求德军决定", onto_bridge, true)
	check("5.7 桥格触发爆桥队列", gs7.bridge_pending().get("id"), "B22.34")
	# 1.13：全格桥炸毁后桥已不存在，桥格退回 Enclosed——只有 DUKW 能穿，且不能停；
	# 普通单位不得通过（3.2「桥不复存在」+ 1.13 Enclosed）。
	gs7.bridge_queue.clear()
	var blown_b: Dictionary = gs7.bridge_by_id("B22.34")
	blown_b["status"] = "blown"
	gs7.invalidate_bridge_index()
	check("5.7 炸后桥格算 Enclosed", gs7.is_enclosed_hex("B.22.34"), true)
	var duck := _spawn(gs7, "B.23.35", "INS-0552")
	check("5.7 DUKW 可入 Enclosed 桥格", gs7.step_cost(duck, "B.23.35", "B.22.34"), 4.0)
	check("5.7 DUKW 可出到对岸", gs7.step_cost(duck, "B.22.34", "B.21.34"), 4.0)
	check("5.7 DUKW 不能停在桥格", gs7.move_unit(duck, "B.22.34"), false)
	var leg := _spawn(gs7, "B.21.34", "INS-0359")
	check("5.7 普通单位不能入桥格",
		gs7.step_cost(leg, "B.21.34", "B.22.34") >= GameState.INF, true)
	var gs8 = _open("5.8")
	check("5.8 无桥标记", gs8.bridges.size(), 0)
	var gs9 = _open("5.9")
	check("5.9 只有 A44.11（公路桥不入场）", _ids(gs9), ["A44.11"])
	var gs10 = _open("5.10")
	check("5.10 桥数", gs10.bridges.size(), 9)
	check("5.10 排除 B23.33", gs10.bridge_by_id("B23.33").is_empty(), true)
	check("5.10 保留 B22.34", gs10.bridge_by_id("B22.34").is_empty(), false)
	var gs11 = _open("5.11")
	check("5.11 桥数", gs11.bridges.size(), 4)
	check("5.11 含 Son", gs11.bridge_by_id("E55.25").is_empty(), false)
	var gs12 = _open("5.12")
	check("5.12 只有 Son", _ids(gs12), ["E55.25"])

	# ---- 空军标记表
	var mf := FileAccess.open("res://data/works/ins/markers.json", FileAccess.READ)
	check("markers.json 存在", mf != null, true)
	var mcfg = JSON.parse_string(mf.get_as_text()) if mf != null else null
	check("markers.json 可解析", mcfg is Dictionary, true)
	if mcfg is Dictionary:
		var air: Dictionary = mcfg.get("air", {})
		var by: Dictionary = mcfg.get("airByScenario", {})
		check("德军空军图", str(air.get("german", "")), "Axis_Air2.png")
		check("盟军默认空军图", str(air.get("allied", "")), "BritAir.png")
		check("5.9 用 USAir", str((by.get("5.9", {}) as Dictionary).get("allied", "")), "USAir.png")
		check("5.1 不覆盖", by.has("5.1"), false)
		check("回合标记贴图目录", str(mcfg.get("airDir", "")), "res://assets/markers/ins/")
		# 侧别 id 是作品数据：表里不许再出现 axis/soviet 这类别名键。
		var air_keys: Array = air.keys()
		air_keys.sort()
		check("空军图只登记作品侧别", air_keys, ["allied", "german"])
		var turn_keys: Array = (mcfg.get("turn", {}) as Dictionary).keys()
		turn_keys.sort()
		check("回合图只登记作品侧别", turn_keys, ["allied", "german"])

	# ---- 桥毁即断路（5.1/5.3 的 C61.17 均未毁；5.3 的 A44.11 已毁）
	var some_uid = _spawn(gs1, "C.61.17")
	check("5.1 C61.17 未毁可过", gs1.step_cost(some_uid, "C.61.17", "C.62.16") < 1000000.0, true)
	var some_uid3 = _spawn(gs3, "C.61.17")
	check("5.3 C61.17 未毁可过", gs3.step_cost(some_uid3, "C.61.17", "C.62.16") < 1000000.0, true)
	var some_uid3b = _spawn(gs3, "A.44.11")
	check("5.3 A44.11 已毁不可过", gs3.step_cost(some_uid3b, "A.44.11", "A.43.11") >= 1000000.0, true)
	check("5.3 A44.11 反向也不可过", gs3.step_cost(some_uid3b, "A.43.11", "A.44.11") >= 1000000.0, true)
	gs3.phase = gs3.Phase.MOVEMENT
	gs3.active_side = "allied"
	gs3.begin_phase()
	check("5.3 移动场里过不了毁掉的 A44.11", gs3.reachable(some_uid3b).has("A.43.11"), false)
	gs1.phase = gs1.Phase.MOVEMENT
	gs1.active_side = "allied"
	gs1.begin_phase()
	check("5.1 移动场里能过", gs1.reachable(some_uid).has("C.62.16"), true)
	check("5.3 Grave 不在场，桥格不受毁桥影响", gs3.bridge_by_id("C60.05").is_empty(), true)

	# ---- 3.2 触发：盟军进入桥端
	gs1.active_side = "allied"
	gs1.phase = gs1.Phase.MOVEMENT
	# 先把刚才摆在 C.61.17（桥端）的测试单位挪开，再清队列，验证“无人在桥端不弹窗”。
	gs1.unit_state[some_uid]["hex"] = "C.60.6"
	gs1.bridge_queue.clear()
	gs1.begin_phase()
	check("移动阶段开始无敌桥端盟军则不弹窗", gs1.bridge_queue.size(), 0)
	var uid_a14 = _spawn(gs1, "A.14.2")
	gs1._bridge_note_enter(uid_a14, "A.14.2")
	check("进入 A14.02 桥端即排队", gs1.bridge_queue.has("A14.02"), true)
	check("待决桥可读", str(gs1.bridge_pending().get("id", "")), "A14.02")
	check("待决桥数", gs1.bridge_pending_count(), 1)
	# 3.2 原文：Advance After Combat 也触发（那发生在 COMBAT 阶段，旧实现只认
	# MOVEMENT/EXPLOITATION，把战后推进进来的那一格漏掉了）。
	gs1.phase = gs1.Phase.COMBAT
	gs1.bridge_queue.clear()
	gs1._bridge_note_enter(uid_a14, "A.14.2")
	check("战后推进进入桥端也排队", gs1.bridge_queue.has("A14.02"), true)
	# 道路行军不触发。
	gs1.phase = gs1.Phase.ROAD_MARCH
	gs1.bridge_queue.clear()
	gs1._bridge_note_enter(uid_a14, "A.14.2")
	check("道路行军进入桥端不触发 3.2", gs1.bridge_queue.has("A14.02"), false)
	gs1.phase = gs1.Phase.MOVEMENT
	# 同一座桥重复进入只排一次
	gs1._bridge_note_enter(uid_a14, "A.13.3")
	check("重复进入不重复排队", gs1.bridge_pending_count(), 1)
	# 德军单位进入不触发
	var ger_uid = _first_unit(gs1, "german")
	check("有德军单位", ger_uid != "", true)
	gs1._bridge_note_enter(ger_uid, "A.15.3")
	check("德军进入不触发", gs1.bridge_pending_count(), 1)

	# ---- 不爆破 = 标记移除，此后再不能爆
	var r_hold: Dictionary = gs1.resolve_bridge_decision("A14.02", false)
	check("不爆破结算成功", bool(r_hold.get("ok", false)), true)
	check("不爆破后标记移除", _status(gs1, "A14.02"), "gone")
	check("不爆破不再弹窗", gs1.bridge_queue.size(), 0)
	var r_again: Dictionary = gs1.resolve_bridge_decision("A14.02", true)
	check("移除后不能再爆", bool(r_again.get("ok", true)), false)

	# ---- 爆破：骰段内则桥毁、段外则桥存留（两种结果标记都不再在场）
	var blow_true := 0
	var blow_false := 0
	var rolled := {}
	for s in range(1, 16):
		var g = _open("5.1", s)
		g.bridge_queue.append("B23.33")
		var r: Dictionary = g.resolve_bridge_decision("B23.33", true)
		rolled[int(r.get("roll", 0))] = true
		if bool(r.get("destroyed", false)):
			blow_true += 1
			check("掷点落 5-6 才毁桥 #%d" % s, int(r["roll"]) >= 5, true)
			check("毁桥后状态 blown", str(g.bridge_by_id("B23.33")["status"]), "blown")
		else:
			blow_false += 1
			check("掷点不在 5-6 则桥存留 #%d" % s, int(r["roll"]) < 5, true)
			check("存留后标记移除", str(g.bridge_by_id("B23.33")["status"]), "gone")
	check("爆破两分支都出现过", blow_true > 0 and blow_false > 0, true)
	check("掷点都合法", rolled.keys().all(func(x): return x >= 1 and x <= 6), true)

	# ---- 桥毁断路：同一座桥 destroyed 后该桥边不可过
	var g_done = null
	for s in range(1, 16):
		var g = _open("5.1", s)
		g.bridge_queue.append("B23.33")
		var r: Dictionary = g.resolve_bridge_decision("B23.33", true)
		if bool(r.get("destroyed", false)):
			g_done = g
			break
	check("找到一座被炸掉的 B23.33", g_done != null, true)
	if g_done != null:
		var u = _spawn(g_done, "B.23.32")
		check("桥毁后 B23.33-B23.34 不可过", g_done.step_cost(u, "B.23.33", "B.23.34") >= 1000000.0, true)
		check("桥毁后 B23.33-B22.32 不可过", g_done.step_cost(u, "B.23.33", "B.22.32") >= 1000000.0, true)
		check("桥毁后桥格本身也不可进", g_done.step_cost(u, "B.23.32", "B.23.33") >= 1000000.0, true)

	# ---- 炸桥当口：桥格上盟军被消灭，德军退到一端
	var seat = null
	for s in range(1, 20):
		var g = _open("5.1", s)
		var ally = _spawn(g, "C.60.5")
		g.bridge_queue.append("C60.05")
		var r: Dictionary = g.resolve_bridge_decision("C60.05", true)
		if bool(r.get("destroyed", false)):
			seat = [g, ally, r]
			break
	check("找到炸掉 Grave 的种子", seat != null, true)
	if seat != null:
		var g2 = seat[0]
		var ally2 = seat[1]
		check("桥上盟军被消灭", bool(g2.unit_state[ally2]["eliminated"]), true)
		check("Grave 已毁", str(g2.bridge_by_id("C60.05")["status"]), "blown")
		check("Grave 桥格此后再进不去", g2.bridge_blocks_move("C.61.5", "C.60.5"), true)

	# ---- 移动阶段开始时桥端已有盟军：也要问
	var gm = _open("5.1")
	var ally_m = _spawn(gm, "B.4.24")
	gm.active_side = "allied"
	gm.phase = gm.Phase.MOVEMENT
	gm.bridge_queue.clear()
	gm.begin_phase()
	check("阶段开始桥端有盟军即弹窗", gm.bridge_queue.has("B4.24"), true)
	gm.active_side = "german"
	gm.bridge_queue.clear()
	gm.begin_phase()
	check("德军移动阶段不弹桥窗", gm.bridge_queue.size(), 0)

	# ---- 已毁面朝上的剧本不再问（5.3 A44.11 直接 blown）
	var gp = _open("5.3")
	check("5.3 A44.11 直接是 blown 而非 prepared", str(gp.bridge_by_id("A44.11")["status"]), "blown")
	gp.bridge_queue.append("A44.11")
	check("blown 的桥不进待决", gp.bridge_pending().is_empty(), true)

	# ---- 1.15d 安恒浮桥：工兵在移动阶段开始时已 emplaced 在进桥公路格
	var ge = _open("5.9")
	ge.phase = GameState.Phase.MOVEMENT
	ge.active_side = "allied"
	var eng = _spawn(ge, "A.48.7", "INS-0359")
	ge._bridge_check_pontoon(eng, "A.48.7")
	check("工兵开局在进桥公路格，浮桥铺成", ge.pontoon_ready, true)
	check("浮桥两端岸格已登记", ge.pontoon_banks, ["A.48.7", "A.50.7"])
	check("北岸可进浮桥", ge.can_enter_for_zoc("", "A.48.7", "A.49.7", "allied", false), true)
	check("南岸也可进浮桥", ge.can_enter_for_zoc("", "A.50.7", "A.49.7", "allied", false), true)
	check("浮桥隔一格的两岸可对穿",
		ge.can_enter_for_zoc("", "A.48.7", "A.49.7", "allied", false)
			and ge.can_enter_for_zoc("", "A.49.7", "A.50.7", "allied", false), true)
	# 1.15d 的「any engineer unit」不限盟军
	var ge2 = _open("5.9")
	ge2.phase = GameState.Phase.MOVEMENT
	ge2.active_side = "german"
	var ger_eng = _spawn(ge2, "A.48.7", "INS-0034")
	ge2._bridge_check_pontoon(ger_eng, "A.48.7")
	check("德军工兵同样可完成浮桥", ge2.pontoon_ready, true)
	# 但不能借盟军的移动阶段完成：必须是本方移动阶段
	var ge2b = _open("5.9")
	ge2b.phase = GameState.Phase.MOVEMENT
	ge2b.active_side = "allied"
	var ger_eng_b = _spawn(ge2b, "A.48.7", "INS-0034")
	ge2b._bridge_check_pontoon(ger_eng_b, "A.48.7")
	check("德军工兵不能在盟军移动阶段铺浮桥", ge2b.pontoon_ready, false)
	# 只挨着浮桥格、路并不进桥（A.49.6）不算 emplaced
	var ge3 = _open("5.9")
	ge3.phase = GameState.Phase.MOVEMENT
	var side_eng = _spawn(ge3, "A.49.6", "INS-0359")
	ge3._bridge_check_pontoon(side_eng, "A.49.6")
	check("邻格的路不进桥不算就位", ge3.pontoon_ready, false)
	# 本阶段已经动过 / DG 都不算 emplaced
	var ge4 = _open("5.9")
	ge4.phase = GameState.Phase.MOVEMENT
	var moved_eng = _spawn(ge4, "A.48.7", "INS-0359")
	ge4.unit_state[moved_eng]["moved"] = true
	ge4._bridge_check_pontoon(moved_eng, "A.48.7")
	check("本阶段移动过的工兵不铺浮桥", ge4.pontoon_ready, false)
	var ge5 = _open("5.9")
	ge5.phase = GameState.Phase.MOVEMENT
	var dg_eng = _spawn(ge5, "A.48.7", "INS-0359")
	ge5.unit_state[dg_eng]["dg"] = true
	ge5._bridge_check_pontoon(dg_eng, "A.48.7")
	check("DG 工兵不铺浮桥", ge5.pontoon_ready, false)
	# 移动阶段开始的扫描入口能自动铺成
	var ge6 = _open("5.9")
	ge6.phase = GameState.Phase.MOVEMENT
	ge6.active_side = "allied"
	_spawn(ge6, "A.48.7", "INS-0359")
	ge6._bridge_scan_movement_start()
	check("移动阶段开始扫描即铺成", ge6.pontoon_ready, true)
	# 1.15d「either of the road hexes」：南岸进桥公路格同样可完成
	var ge6b = _open("5.9")
	ge6b.phase = GameState.Phase.MOVEMENT
	ge6b.active_side = "allied"
	_spawn(ge6b, "A.50.7", "INS-0359")
	ge6b._bridge_scan_movement_start()
	check("南岸进桥公路格也能铺成浮桥", ge6b.pontoon_ready, true)
	# 离浮桥格两格以外不触发
	var ge7 = _open("5.9")
	ge7.phase = GameState.Phase.MOVEMENT
	var far_eng = _spawn(ge7, "A.51.7", "INS-0359")
	ge7._bridge_check_pontoon(far_eng, "A.51.7")
	check("隔两格不铺浮桥", ge7.pontoon_ready, false)

	# ---- 1.11 空袭额度：每方增援阶段掷骰
	var ga = _open("5.1", 21)
	check("盟军空袭骰数", ga.profile.air_strike_dice("allied"), 2)
	check("德军空袭骰数", ga.profile.air_strike_dice("german"), 1)
	check("盟军空袭上限", ga.profile.air_strike_max("allied"), 10)
	check("德军空袭上限", ga.profile.air_strike_max("german"), 5)
	ga.active_side = "allied"
	ga.phase = ga.Phase.REINFORCEMENT
	ga.begin_phase()
	var air_a: int = ga.air_remaining("allied")
	check("盟军空袭次数在 2-10", air_a >= 2 and air_a <= 10, true)
	ga.active_side = "german"
	ga.begin_phase()
	var air_g: int = ga.air_remaining("german")
	check("德军空袭次数在 1-5", air_g >= 1 and air_g <= 5, true)
	# 同种子可重放；换种子会变
	var ga2 = _open("5.1", 21)
	ga2.bridge_queue.clear()
	ga2.active_side = "allied"
	ga2.phase = ga2.Phase.REINFORCEMENT
	ga2.begin_phase()
	check("同种子空袭次数一致", ga2.air_remaining("allied"), air_a)
	# 空袭骰走独立骰流：掷完不影响主骰序
	var diff := 0
	for s in range(1, 8):
		var g1 = _open("5.1", s)
		var g2b = _open("5.1", s)
		g2b.active_side = "allied"
		g2b.phase = g2b.Phase.REINFORCEMENT
		g2b.begin_phase()
		if g1.roll_d6() != g2b.roll_d6():
			diff += 1
	check("增援掷空袭不推后主骰序", diff, 0)

	print("FAILS ", fails)
	if fails == 0:
		print("ALL PASS")
	_check_bridge_interruption()
	quit(0 if fails == 0 else 1)


func _check_bridge_interruption() -> void:
	var g: GameState = _open("5.4")
	g.phase = GameState.Phase.MOVEMENT
	g.active_side = "allied"
	g.unit_state.clear()
	g.bridge_queue.clear()
	var marker: Dictionary = g.bridge_by_id("D1.32")
	g.bridges = [marker]
	var uid := _spawn(g, "D.1.33", "INS-0622")
	g.invalidate_zoc()
	var field := g.walk_field(uid)
	var beyond := g.path_from(field, "D.3.33")
	check("3.2 路径不能通过未决的 D.2.33",
		beyond.slice(1, -1).has("D.2.33"), false)
	check("3.2 盟军可以进入桥端", g.move_unit(uid, "D.2.33"), true)
	check("3.2 进入桥端立即要求德军决定", g.bridge_pending().get("id"), "D1.32")
	check("3.2 决定前不能继续移动", g.move_unit(uid, "D.3.33"), false)
	g.resolve_bridge_decision("D1.32", false)
	check("3.2 不爆桥后可以继续移动", g.move_unit(uid, "D.3.33"), true)

	marker["status"] = "prepared"
	g.phase = GameState.Phase.COMBAT
	_spawn(g, "D.1.34", uid)
	g.unit_defs[uid]["exploit"] = true
	g.invalidate_zoc()
	g.advance_after_combat("D.1.33", [uid], 3, false, {uid: ["D.2.33", "D.3.33"]})
	check("3.2 多格推进在第二步桥端暂停", g.unit_state[uid]["hex"], "D.2.33")
	check("3.2 第二步同样要求爆桥决定", g.bridge_pending().get("id"), "D1.32")
	g.resolve_bridge_decision("D1.32", false)
	check("3.2 不爆桥后继续已选的第三步", g.unit_state[uid]["hex"], "D.3.33")

	marker["status"] = "prepared"
	marker["roll"] = [1, 6]
	_spawn(g, "D.1.33", uid)
	g.invalidate_zoc()
	check("3.2 爆破前确有一条跨桥推进路线", g._advance_ok(uid, "D.2.33", "D.1.32"), true)
	g.advance_after_combat("D.2.33", [uid], 2, false, {uid: ["D.1.32"]})
	check("3.2 跨桥推进前在近岸暂停", g.unit_state[uid]["hex"], "D.2.33")
	var blast := g.resolve_bridge_decision("D1.32", true)
	check("3.2 测试桥成功炸毁", bool(blast.get("destroyed", false)), true)
	check("3.2 炸毁后不能执行已经选好的跨桥步骤", g.unit_state[uid]["hex"], "D.2.33")

	# ---- 读档/撤回会整组替换 g.bridges：桥索引必须跟着换，不能只比数量
	var gb = _open("5.12")
	var son: Dictionary = gb.bridge_by_id("E55.25")
	check("Son 桥初始可过", gb.bridge_blocks_move("E_Top.55.24", "E_Top.54.24"), false)
	var intact_snap: Dictionary = gb._capture_state()
	son["status"] = "blown"
	check("Son 炸毁后不可过", gb.bridge_blocks_move("E_Top.55.24", "E_Top.54.24"), true)
	var blown_snap: Dictionary = gb._capture_state()
	gb._restore_state(intact_snap)
	check("撤回后 Son 桥恢复可过", gb.bridge_blocks_move("E_Top.55.24", "E_Top.54.24"), false)
	gb._restore_state(blown_snap)
	check("读档后 Son 桥仍不可过", gb.bridge_blocks_move("E_Top.55.24", "E_Top.54.24"), true)
	check("读档后 Son 桥状态仍是 blown", str(gb.bridge_by_id("E55.25")["status"]), "blown")

	# ---- 先算好跨桥范围再炸桥：缓存路径不能把单位送过已炸的桥
	var gc = _open("5.12")
	var uid_c = _spawn(gc, "E_Top.55.24")
	gc.phase = GameState.Phase.MOVEMENT
	gc.active_side = "allied"
	gc.invalidate_zoc()
	var cached_field: Dictionary = gc._walk_field(uid_c)
	var cached_dist: Dictionary = cached_field.get("dist", {})
	check("炸桥前对岸在移动范围内", cached_dist.has("E_Top.54.24"), true)
	gc.bridge_by_id("E55.25")["status"] = "blown"
	gc.invalidate_bridge_index()
	check("炸桥后缓存路径不能过桥", gc.move_unit(uid_c, "E_Top.54.24", cached_dist, cached_field), false)
	check("炸桥后单位留在原岸", str(gc.unit_state[uid_c]["hex"]), "E_Top.55.24")

	# ---- 炸桥格边上另架工兵桥：路径预检必须按核心规则放行
	var gd = _open("5.12")
	var uid_d = _spawn(gd, "E_Top.55.24")
	gd.bridge_by_id("E55.25")["status"] = "blown"
	gd.invalidate_bridge_index()
	var cross := ["E_Top.55.24", "E_Top.54.24"]
	check("炸桥后路径预检不可过", gd.path_steps_passable(uid_d, cross), false)
	gd.engineer_works.append({"kind": "bridge", "side": "", "hex": "E_Top.55.24",
		"spans": [["E_Top.55.24", "E_Top.54.24"]], "turn": 1, "uid": "TEST", "unit": {}})
	check("同格边工兵桥后路径预检可过", gd.path_steps_passable(uid_d, cross), true)
