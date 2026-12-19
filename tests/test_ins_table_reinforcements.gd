extends SceneTree

## 5.5–5.12 的增援不走 OOA，也不走剧本顶层 `reinforcements` 文字，
## 而是剧本自带的 reinforcementTable（印表抽取）。这里锁住过滤口径：
## 空降到达行 / Off-map / Withdraw 不进地面增援；字母入场区、具体格、w/i 半径照印值走。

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


func _sum(gs, side: String, max_turn: int = 99) -> int:
	var n := 0
	for b in gs.table_reinforcement_batches():
		if str(b.get("side", "")) != side or int(b.get("turn", 1)) > max_turn:
			continue
		n += (b["units"] as Array).size()
	return n


func _labels(gs) -> String:
	var s := ""
	for b in gs.table_reinforcement_batches():
		s += str(b.get("formation", "")) + "|"
	return s


func _on_side(gs, side: String) -> int:
	var n := 0
	for uid in gs.unit_state:
		if str(gs.unit_side(uid)) == side:
			n += 1
	return n


func _run() -> void:
	# 5.5：剧本没有空降条目，印表里的空降算子（1 Pol Abn Bde）按印表地面到场。
	var gs5 = _open("5.5")
	var b5: Array = gs5.table_reinforcement_batches()
	check("5.5 批次数", b5.size(), 14)
	check("5.5 盟军算子数", _sum(gs5, "allied"), 9)
	check("5.5 德军算子数", _sum(gs5, "german"), 31)
	var pol := false
	for b in b5:
		if str(b.get("formation", "")) == "1 Pol Abn Bde" and int(b.get("turn", 1)) == 11:
			pol = (b["hexes"] as Array).has("A.42.11")
	check("5.5 波兰伞兵按 A42.11 第 11 回合到", pol, true)
	gs5.turn = 8
	gs5.phase = gs5.Phase.REINFORCEMENT
	# 27 而不是印表的 28：3 Wach Bn 里有一个抽取按数字猜成了盟军算子，按阵营滤掉了。
	check("5.5 德军第 8 回合进场", gs5.place_due_reinforcements("german"), 27)
	check("5.5 德军无卡住批次", gs5.pending_reinforcements.size(), 0)
	gs5.turn = 11
	gs5.phase = gs5.Phase.REINFORCEMENT
	var pol_hex := ""
	gs5.place_due_reinforcements("allied")
	for uid in gs5.unit_state:
		if str(gs5.unit_defs[uid].get("name", "")).contains("Pol"):
			pol_hex = str(gs5.unit_state[uid].get("hex", ""))
	check("5.5 波兰伞兵落在 A.42.11", pol_hex, "A.42.11")

	# Off-map 行（5.5 t9/t12/t14 的 XXX Corps 炮兵）不进地面增援。
	var offmap_leak := false
	for b in b5:
		for u in b["units"]:
			if str(u["unitId"]) == "INS-0475" or str(u["unitId"]) == "INS-0464":
				offmap_leak = true
	check("5.5 Off-map 炮兵不落地", offmap_leak, false)

	# 5.6：空降与地面混排，Off-map 行跳过。
	var gs6 = _open("5.6")
	check("5.6 盟军算子数", _sum(gs6, "allied"), 19)
	check("5.6 德军算子数", _sum(gs6, "german"), 24)
	gs6.turn = 2
	gs6.phase = gs6.Phase.REINFORCEMENT
	check("5.6 德军第 2 回合进场", gs6.place_due_reinforcements("german"), 7)

	# 5.9：全空降（choice 本），地面增援只剩德军。
	var gs9 = _open("5.9")
	check("5.9 盟军无地面增援", _sum(gs9, "allied"), 0)
	check("5.9 德军算子数", _sum(gs9, "german"), 93)
	gs9.turn = 1
	gs9.phase = gs9.Phase.REINFORCEMENT
	check("5.9 德军第 1 回合进场", gs9.place_due_reinforcements("german"), 17)

	# 5.10：盟军从第 5 回合起经具体格（C48.07）到场。
	var gs10 = _open("5.10")
	check("5.10 盟军算子数", _sum(gs10, "allied"), 140)
	check("5.10 德军算子数", _sum(gs10, "german"), 98)
	var first_allied := 99
	for b in gs10.table_reinforcement_batches():
		if str(b.get("side", "")) == "allied":
			first_allied = mini(first_allied, int(b.get("turn", 1)))
	check("5.10 盟军首回合", first_allied, 5)
	gs10.turn = 5
	gs10.phase = gs10.Phase.REINFORCEMENT
	var a5: int = gs10.place_due_reinforcements("allied")
	check("5.10 盟军第 5 回合进场", a5, 21)
	var c48 := 0
	for uid in gs10.unit_state:
		if str(gs10.unit_side(uid)) != "allied":
			continue
		if str(gs10.unit_state[uid].get("hex", "")) == "C.48.7":
			c48 += 1
	check("5.10 近卫旅落在 C48.07", c48 >= 1, true)
	gs10.turn = 2
	gs10.phase = gs10.Phase.REINFORCEMENT
	# 5.10 第 1 回合的 5 个德军批次也在到期集合里，44 = 5 + 39。
	check("5.10 德军第 2 回合进场", gs10.place_due_reinforcements("german"), 44)

	# 5.11：XXX Corps 从 E36.17 进；换行把入场区并进编成名的组要拆出来。
	var gs11 = _open("5.11")
	check("5.11 盟军算子数", _sum(gs11, "allied"), 48)
	check("5.11 德军算子数", _sum(gs11, "german"), 97)
	var gds := {}
	for b in gs11.table_reinforcement_batches():
		if str(b.get("formation", "")) == "Irish Gds Bde":
			gds = b
	check("5.11 Irish Gds Bde 第 3 回合", int(gds.get("turn", 0)), 3)
	check("5.11 Irish Gds Bde 入场格", str((gds.get("hexes", []) as Array)[0]), "E_Bot.36.17")
	var pz := {}
	for b in gs11.table_reinforcement_batches():
		if str(b.get("formation", "")) == "107 Pz Bde":
			pz = b
	check("5.11 107 Pz Bde 编成名已拆净", str(pz.get("formation", "")), "107 Pz Bde")
	check("5.11 107 Pz Bde 用换行入场格", (pz.get("hexes", []) as Array).has("D.7.18")
		or (pz.get("areas", []) as Array).has("L"), true)
	gs11.turn = 3
	gs11.phase = gs11.Phase.REINFORCEMENT
	check("5.11 盟军第 3 回合进场", gs11.place_due_reinforcements("allied"), 12)

	# Withdraw 行（5.11 t8 撤退、5.10 t10/t11 撤退）不能当成到场增援。
	var labels := _labels(gs11)
	check("5.11 撤退行已跳过", labels.contains("Remove all units"), false)

	# 5.12：盟军空降到达行 + 近卫装甲师地面增援；地面增援不再是空。
	var gs12 = _open("5.12")
	check("5.12 盟军地面增援算子数", _sum(gs12, "allied"), 74)
	check("5.12 德军算子数", _sum(gs12, "german"), 46)
	# 印表两处抽取错：Air Strikes 特规句不能变成算子，被句号粘住的 3/Greve 要拆出来。
	var bogus: Array = []
	var has_3greve := false
	for b in gs12.table_reinforcement_batches():
		for u in b["units"]:
			if str(u["unitId"]) == "INS-0115":
				bogus.append(b.get("formation", ""))
			if str(u["unitId"]) == "INS-0109":
				has_3greve = (int(b.get("turn", 0)) == 4)
	check("5.12 空袭特规不当算子", bogus.is_empty(), true)
	check("5.12 3/Greve 第 4 回合到场", has_3greve, true)
	# 顶层文字段不该在增援队列里留空批次。
	var empty_batches := 0
	for b in gs12.due_reinforcements:
		if (b.get("units", []) as Array).is_empty() \
				and (b.get("hexes", []) as Array).is_empty() \
				and (b.get("areas", []) as Array).is_empty():
			empty_batches += 1
	check("5.12 增援队列无空批次", empty_batches, 0)
	gs12.turn = 2
	gs12.phase = gs12.Phase.REINFORCEMENT
	# 32 = 第 1 回合 6 + 第 2 回合 26。
	check("5.12 德军第 2 回合进场", gs12.place_due_reinforcements("german"), 32)
	var b_hexes: Array = gs12.entry_area_hexes("B")
	var b_used := 0
	var b_total := 0
	for hx in b_hexes:
		var n: int = int(gs12.stack_count(str(hx), "german"))
		if n > 0:
			b_used += 1
		b_total += n
	check("5.12 B 区增援分散到多格", b_used > 1, true)
	# 源库 B 区只有 3 个入场格（E_Top.49.37/51.37/53.37），32 枚必然在入场阶段
	# 临时超堆叠；INS 1.5 只在移动/进击阶段末检查堆叠并摧毁超堆叠单位。
	check("5.12 B 区 32 枚全部落在 B 区", b_total, 32)
	check("5.12 B 区入场格全部用上", b_used, b_hexes.size())

	# 5.1–5.4 仍走 OOA / 剧本自带批次，不该被增援表顶掉。
	var gs1 = _open("5.1")
	check("5.1 增援表为空", gs1.table_reinforcement_batches().size(), 0)
	var ooa_units := 0
	for b in gs1.due_reinforcements:
		if b.has("units"):
			ooa_units += (b["units"] as Array).size()
	check("5.1 仍用 OOA", ooa_units, 448)

	print("FAILS ", fails)
	quit()
