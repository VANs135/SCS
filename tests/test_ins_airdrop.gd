extends SceneTree

## INS 2.1: 5.1 的 DZ 标定 → 德军初设 → 空降名册 → 点 DZ 落人。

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


func _run() -> void:
	var app = load("res://main.tscn").instantiate()
	app.work_id = "it-never-snows"
	app.scenario_id = "5.1"
	app.game_mode = "SOLO"
	app.player_side = "allied"
	root.add_child(app)
	for i in 10:
		await process_frame
	var st = app.state

	check("5.1 开局先做 DZ 标定", st.dz_active, true)
	check("INS 声明空降连放", st.profile.airdrop_auto_advance(), true)
	check("DZ 标定期间按住德军初设", st.setup_active, false)
	check("5.1 有 12 个 DZ/LZ", st.dz_markers.size(), 12)
	check("DZ 窗打开", app.dz_window.visible, true)
	check("DZ 窗按 4 个编成分 4 行", app.dz_list.get_child_count(), 4)
	check("12 枚标记都在编成行内", app.dz_list.find_children("*", "Button", true, false).size(), 12)
	check("首行是 1 空降师", app.dz_list.get_child(0).get_child(0).text, "1 空降师")
	check("阶段条写 DZ 放置", app.phase_chip_label.text.begins_with("DZ 放置 · 盟军"), true)
	# 2.1h：7 枚 Pilot 随滑翔点免费到场，不进点名册（164 - 7 = 157）。
	check("空降名册 157 个算子", st.airdrop_roster().size(), 157)
	check("82 师 505 团归 505 DZ", st.airdrop_units("82-505").size(), 9)
	check("101 师 506 团归 506 DZ", st.airdrop_units("101-506").size(), 9)

	# 2.1b 约束：相邻格不能放第二个标记。
	var placed_first: Dictionary = st.dz_place("1ABN-DIV", "A48.22")
	check("第一个 DZ 可以放历史格", bool(placed_first.get("ok", false)), true)
	var first_hex := str(st.dz_marker("1ABN-DIV").get("hex", ""))
	app._refresh()
	app._on_hex_clicked(first_hex)
	check("点已放 DZ 可回手", str(st.dz_marker("1ABN-DIV").get("hex", "")), "")
	check("回手后重新选中该标记", st.dz_selected, "1ABN-DIV")
	check("回手后已放置数归零", st.dz_placed_count(), 0)
	check("回手后可重新放置", bool(st.dz_place("1ABN-DIV", "A48.22").get("ok", false)), true)
	var nb := str(HexGrid.neighbors("A48.22")[0])
	var adj: Dictionary = st.dz_place("1ABN-1PARA", nb)
	check("相邻格拒绝第二个 DZ", bool(adj.get("ok", false)), false)

	app._auto_dz_historical()
	check("按历史格自动放满 12 个", st.dz_placed_count(), 12)
	check("标定完成", st.dz_ready(), true)
	check("历史格落在 A48.22",
		str(st.dz_marker("1ABN-DIV").get("hex", "")),
		str(st.profile.normalize_hex("A48.22", st.hexes)))

	app._confirm_dz()
	check("确认后进入德军初设", st.setup_active, true)
	check("初设方是德军", st.setup_side, "german")
	check("DZ 阶段关闭", st.dz_active, false)

	# 德军初设自动落完后，回合开始就把阶段推进到空降；第 1 回合 70/18。
	st.setup_auto_side("german")
	st.setup_confirm_side()
	check("初设结束", st.setup_active, false)
	check("阶段进入空降", st.phase, GameState.Phase.AIR_DROP)
	check("第 1 回合空投点", int(st.air_points.get("airDrop", 0)), 70)
	check("第 1 回合滑翔点", int(st.air_points.get("glider", 0)), 18)
	app._refresh()
	check("阶段条显示空投点", app.phase_chip_label.text.contains("空投 70/70"), true)

	app._air_open = true
	app._refresh()
	check("空降窗打开", app.air_window.visible, true)
	check("名册按空降师分 4 个选项卡", app.air_tabs.get_child_count(), 4)
	check("当前师按 DZ 分行（3 个 DZ × 标题+算子排）", app.air_list.get_child_count(), 6)

	var uid := ""
	for row in st.airdrop_roster():
		if not st.airdrop_is_glider(str(row.get("uid", ""))):
			uid = str(row.get("uid", ""))
			break
	check("有名册可选", uid != "", true)
	check("选中算子", st.airdrop_select(uid), true)
	app._refresh()
	var mhx := str(st.airdrop_marker_for(uid).get("hex", ""))
	check("选中后高亮所属 DZ", app.board.highlights.has(mhx), true)

	var before: int = st.airdrop_available_points("airDrop")
	var res: Dictionary = st.airdrop_drop(uid, 4, 2, 3)
	check("落人成功", bool(res.get("ok", false)), true)
	check("算子已上图", st.unit_state.has(uid), true)
	check("落点在图内", st.hexes.has(str(res.get("landing", ""))), true)
	check("空投点扣 1", st.airdrop_available_points("airDrop"), before - 1)
	var still := false
	for row in st.airdrop_roster():
		if str(row.get("uid", "")) == uid:
			still = true
	check("已投算子不再出现在名册", still, false)

	# 连续放置：同一 DZ 排落完一枚后，自动选中下一枚，玩家不用再回窗口点一次。
	var row_units: Array = []
	var row_hex := ""
	for row in st.airdrop_rows():
		var usable: Array = (row.get("units", []) as Array).filter(
			func(u): return not st.airdrop_is_glider(str(u)) \
				and bool(st.airdrop_can_drop(str(u)).get("ok", false)))
		if usable.size() >= 2:
			row_units = usable
			row_hex = str(row.get("hex", ""))
			break
	check("有一条可连放的 DZ 排", row_units.size() >= 2, true)
	if row_units.size() >= 2:
		var first := str(row_units[0])
		check("连放先选第一枚", st.airdrop_select(first), true)
		check("连放第一枚落点成功", app._on_drop_hex(row_hex), true)
		check("落完自动选中下一枚", st.drop_selected != "", true)
		check("自动选中的不是刚落的算子", st.drop_selected != first, true)
		check("自动选中仍在同一 DZ 排", row_units.has(st.drop_selected), true)

	# 滑翔机只能用滑翔点。
	var glider := ""
	for row in st.airdrop_roster():
		if st.airdrop_is_glider(str(row.get("uid", ""))):
			glider = str(row.get("uid", ""))
			break
	st.air_points["glider"] = 0
	st.air_spent["glider"] = 0
	var gc: Dictionary = st.airdrop_can_drop(glider)
	check("滑翔点用完时机降算子不可投", bool(gc.get("ok", false)), false)

	print("RESULT fails=", fails)
	quit()
