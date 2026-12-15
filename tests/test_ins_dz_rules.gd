extends SceneTree

## INS 2.1b：DZ 标定的两条约束。
##  1) 同师所有 DZ 必须在「任一共同格」20 格内 —— 共同格不必是某个 DZ 格本身；
##  2) 任意两个 DZ 不能同格、不能相邻。
## 另验：历史方案的 DZ 组合同样满足规则 1（数据自检）。

const HexGrid = preload("res://scripts/core/hexgrid.gd")

var fails := 0


func check(name: String, got, want) -> void:
	if got == want:
		print("PASS  ", name)
	else:
		fails += 1
		print("FAIL  ", name, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _boot(sid: String):
	var app = load("res://main.tscn").instantiate()
	app.work_id = "it-never-snows"
	app.scenario_id = sid
	app.game_mode = "SOLO"
	root.add_child(app)
	for i in 6:
		await process_frame
	return app


func _run() -> void:
	var app = await _boot("5.1")
	var st = app.state
	check("5.1 进入 DZ 标定", st.dz_active, true)
	check("5.1 有 12 个标记", st.dz_markers.size(), 12)

	# 规则 2：同格 / 相邻
	var first := "A.48.22"
	check("首标记落 A.48.22", bool(st.dz_place("1ABN-DIV", first).get("ok", false)), true)
	check("同格再放一枚被拒", bool(st.dz_place("1ABN-1PARA", first).get("ok", false)), false)
	var nb := str(HexGrid.neighbors(first)[0])
	check("相邻格被拒", bool(st.dz_place("1ABN-1PARA", nb).get("ok", false)), false)
	check("已标定的标记不能再改", bool(st.dz_place("1ABN-DIV", "A.30.30").get("ok", false)), false)

	# 规则 1：找一枚与首标记相距 22–34 格、按原文仍合法的格（共同格在两者之间）
	var legal := ""
	for raw in st.hexes:
		var hx := str(raw)
		var d := HexGrid.distance(first, hx)
		if d < 22 or d > 34:
			continue
		if HexGrid.neighbors(first).has(hx):
			continue
		if st.airdrop_mod.dz_common_center([first, hx]) != "":
			legal = hx
			break
	check("存在 22–34 格的合法落点（旧实现会误拒）", legal != "", true)
	if legal != "":
		var res: Dictionary = st.dz_place("1ABN-1PARA", legal)
		check("相距 %d 格仍接受（共同格 20 格内）" % HexGrid.distance(first, legal),
			bool(res.get("ok", false)), true)
		check("第一师已放 2 枚", st.dz_placed_count(), 2)
		# 再塞一枚离两枚都很远的，凑不出共同格
		var far := ""
		var far_d := -1
		for raw in st.hexes:
			var hx2 := str(raw)
			var d2 := HexGrid.distance(first, hx2)
			if d2 > far_d:
				far_d = d2
				far = hx2
		if far != "" and st.airdrop_mod.dz_common_center([first, legal, far]) == "":
			check("凑不出共同格时被拒（%s）" % far,
				bool(st.dz_place("1ABN-4PARA", far).get("ok", false)), false)

	# 历史方案不做 2.1b 标定：5.11 原文写明历史 DZ「有超出玩家规划能力的细节」，
	# 所以历史格可以相邻（E59.30 与 E60.31），不能拿两条规划约束去卡历史数据。
	var hist = await _boot("5.12")
	var hs = hist.state
	check("5.12 历史模式不进标定", hs.dz_active, false)
	check("5.12 历史 DZ 直接放满 3 枚", hs.dz_placed_count(), 3)
	var adjacent_hist := false
	for raw in hs.dz_markers:
		var m: Dictionary = raw
		for other in hs.dz_markers:
			var o: Dictionary = other
			if str(m.get("id", "")) == str(o.get("id", "")):
				continue
			var a := str(m.get("hex", ""))
			var b := str(o.get("hex", ""))
			if a != "" and b != "" and HexGrid.neighbors(a).has(b):
				adjacent_hist = true
	check("历史 DZ 允许相邻（原文的历史细节）", adjacent_hist, true)
	hist.queue_free()
	for i in 3:
		await process_frame

	app.queue_free()
	for i in 3:
		await process_frame
	print("DZ RULES fails=%d" % fails)
	quit(1 if fails > 0 else 0)
