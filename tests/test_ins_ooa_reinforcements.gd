extends SceneTree

## INS 3.3 / 5.x 增援：剧本顶层 `reinforcements` 只有一句文字，
## 真正的地面增援在 OOA（data/works/ins/ooa.json），按 Turn + Entry Area 入场。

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


func _open(sid: String):
	var gs = load("res://scripts/core/game_state.gd").new()
	gs.load_work("it-never-snows", sid, 11)
	return gs


func _batch(gs, side: String, turn: int) -> Dictionary:
	for b in gs.ooa_reinforcement_batches():
		if str(b.get("side", "")) == side and int(b.get("turn", 1)) == turn:
			return b
	return {}


func _on_side(gs, side: String) -> int:
	var n := 0
	for uid in gs.unit_state:
		if str(gs.unit_side(uid)) == side:
			n += 1
	return n


func _run() -> void:
	var gs = _open("5.1")
	var batches: Array = gs.ooa_reinforcement_batches()
	check("OOA 批次数", batches.size(), 49)
	var allies: Array = batches.filter(func(b): return str(b.get("side", "")) == "allied")
	var germans: Array = batches.filter(func(b): return str(b.get("side", "")) == "german")
	check("盟军批次", allies.size(), 10)
	check("德军批次", germans.size(), 39)
	var units_allied := 0
	for b in allies:
		units_allied += (b["units"] as Array).size()
	check("盟军 OOA 算子数", units_allied, 158)

	# 没有伞兵/滑翔机混进地面 OOA（那些人走空降表）。
	var airborne_leaks := 0
	for b in batches:
		for u in b["units"]:
			var d: Dictionary = gs.unit_defs[str(u["unitId"])]
			var mode := str(d.get("airborne_mode", ""))
			if mode == "parachute" or mode == "airlanding":
				airborne_leaks += 1
	check("OOA 不含空降算子", airborne_leaks, 0)

	# 5.1 第 1 回合：21 个 XXX Corps 全部进 Entry Area A 的那一格。
	var b1 := _batch(gs, "allied", 1)
	check("5.1 第 1 回合批次", (b1.get("units", []) as Array).size(), 21)
	check("5.1 第 1 回合入场区", str(b1.get("areas", [])[0]), "A")
	gs.turn = 1
	gs.phase = gs.Phase.REINFORCEMENT
	gs.active_side = "allied"
	var placed: int = gs.place_due_reinforcements("allied")
	check("5.1 第 1 回合进场数", placed, 21)
	check("5.1 无卡住批次", gs.pending_reinforcements.size(), 0)
	var a_hex := "E_Bot.1.13"
	var a_count := 0
	for uid in gs.unit_state:
		if str(gs.unit_state[uid].get("hex", "")) == a_hex:
			a_count += 1
	check("21 个都落在 A 区格", a_count, 21)
	check("A 区不受堆叠上限", gs._stack_limit_at(a_hex, "allied"), 999)

	# 第 2、3 回合接着来。
	gs.turn = 2
	gs.phase = gs.Phase.REINFORCEMENT
	check("5.1 第 2 回合进场数", gs.place_due_reinforcements("allied"), 10)
	gs.turn = 3
	gs.phase = gs.Phase.REINFORCEMENT
	check("5.1 第 3 回合进场数", gs.place_due_reinforcements("allied"), 16)
	check("5.1 盟军已入场合计", _on_side(gs, "allied"), 47)

	# 5.1 德军第 1 回合（B/C-D/E/H/J 五段）。
	gs.turn = 1
	gs.phase = gs.Phase.REINFORCEMENT
	check("5.1 德军第 1 回合进场数", gs.place_due_reinforcements("german"), 31)

	# 5.2 德军第 2 回合：入场区 "C or D"、以及印值 "w/i 2 A34.07"。
	var gs2 = _open("5.2")
	check("5.2 第 2 回合德军批次数", _count_turn(gs2, "german", 2), 9)
	gs2.turn = 1
	gs2.phase = gs2.Phase.REINFORCEMENT
	check("5.2 德军第 1 回合进场数", gs2.place_due_reinforcements("german"), 31)
	# C or D 的 KG Dewald（4 个）必须落在 C 区或 D 区的格子里。
	var c_or_d := 0
	var c_hexes: Array = gs2.entry_areas["C"]["hexes"] + gs2.entry_areas["D"]["hexes"]
	for uid in gs2.unit_state:
		if str(gs2.unit_side(uid)) != "german":
			continue
		var d: Dictionary = gs2.unit_defs[uid]
		if not str(d.get("name", "")).contains("Dewald"):
			continue
		if c_hexes.has(str(gs2.unit_state[uid].get("hex", ""))):
			c_or_d += 1
	check("C or D 落在 C/D 区", c_or_d, 4)

	gs2.turn = 2
	gs2.phase = gs2.Phase.REINFORCEMENT
	var n2: int = gs2.place_due_reinforcements("german")
	check("5.2 第 2 回合德军进场数", n2, 100)
	check("5.2 德军无卡住批次", gs2.pending_reinforcements.size(), 0)
	# w/i 2 A34.07 的 KG Grabner：三格之内。
	var anchor: String = gs2.profile.normalize_hex("A34.07", gs2.hexes)
	var grabner := 0
	var grabner_bad := 0
	for uid in gs2.unit_state:
		var d: Dictionary = gs2.unit_defs[uid]
		if not str(d.get("name", "")).contains("Grabner"):
			continue
		grabner += 1
		if HexGrid.distance(str(gs2.unit_state[uid].get("hex", "")), anchor) > 2:
			grabner_bad += 1
	check("KG Grabner 3 个已入场", grabner, 3)
	check("KG Grabner 都在 A34.07 两格内", grabner_bad, 0)

	# 5.3 从第 2 回合开始：第 1 回合的盟军批次不该补投。
	var gs3 = _open("5.3")
	check("5.3 首批盟军在第 2 回合", _first_turn(gs3, "allied"), 2)
	gs3.turn = 2
	gs3.phase = gs3.Phase.REINFORCEMENT
	check("5.3 第 2 回合只进 10 个", gs3.place_due_reinforcements("allied"), 10)

	# 5.9–5.12 是剧本自带增援表，不走 OOA。
	var gs9 = _open("5.9")
	check("5.9 不用盟军 OOA", gs9.ooa_turn_from("allied"), 0)
	check("5.9 不用德军 OOA", gs9.ooa_turn_from("german"), 0)
	gs9.turn = 1
	gs9.phase = gs9.Phase.REINFORCEMENT
	check("5.9 第 1 回合没有 OOA 进场", gs9.place_due_reinforcements("allied"), 0)

	# 已在图上的算子不会被重复投放（5.4 自带剧本批次，从第 7 回合起）。
	var gs4 = _open("5.4")
	gs4.turn = 7
	gs4.phase = gs4.Phase.REINFORCEMENT
	var before := _on_side(gs4, "allied")
	gs4.place_due_reinforcements("allied")
	var after := _on_side(gs4, "allied")
	check("5.4 第 7 回合进场数", after - before, 20)

	print("FAILS ", fails)
	quit()


func _count_turn(gs, side: String, turn: int) -> int:
	var n := 0
	for b in gs.ooa_reinforcement_batches():
		if str(b.get("side", "")) == side and int(b.get("turn", 1)) == turn:
			n += 1
	return n


func _row_by_label(gs, side: String, turn: int, label: String) -> Array:
	var out: Array = []
	for b in gs.ooa_reinforcement_batches():
		if str(b.get("side", "")) == side and int(b.get("turn", 1)) == turn:
			if str(b.get("formation", "")).contains(label):
				out.append(b)
	return out


func _first_turn(gs, side: String) -> int:
	var t := 99
	for b in gs.due_reinforcements:
		if str(b.get("side", "")) == side and not (b.get("units", []) as Array).is_empty():
			t = mini(t, int(b.get("turn", 1)))
	return t
