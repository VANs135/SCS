extends SceneTree

## INS 1.8b：D 幅印刷的炮兵弹药记录轨，四个池各用 x10/x1 标记占 0–9 轨位。

var fails := 0


func check(label: String, got, want) -> void:
	var ok: bool = got == want
	if ok:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _token(view, group: String, multiple: int) -> Dictionary:
	for t in view.markers:
		if str(t.get("group", "")) == group and int(t.get("multiple", 0)) == multiple:
			return t
	return {}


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
	var view = app.board.ammo_track_view

	check("弹药轨已接入盘面", view != null, true)
	var layout: Dictionary = st.profile.ammo_track_layout(st)
	var track: Dictionary = layout["tracks"][0]
	check("轨道是 0–9 十格", (track["boxes"] as Array).size(), 10)
	check("首格贴着印刷 0 格", (track["boxes"][0] as Array)[0], 6756.0)
	check("末格贴着印刷 9 格", (track["boxes"][9] as Array)[0], 6756.0 + 153.5 * 9.0)

	# 5.1：德军 25，三个空降师开局 0；0 只用一枚 x1 停在 0 格。
	check("无限池不进轨道", view.markers.size(), 5)
	var allied_view: Dictionary = st.ammo_readout("allied")
	var allied_entries: Array = allied_view.get("entries", [])
	check("盟军弹药标题写弹药", str(allied_view.get("title", "")), "弹药")
	check("盟军弹药按三师分段", allied_entries.size(), 3)
	check("1AB 数字用红色", allied_entries[0].get("color", null), InsProfile.AMMO_COLOR_1ABN)
	check("82 数字用浅绿", allied_entries[1].get("color", null), InsProfile.AMMO_COLOR_82)
	check("101 数字用深绿", allied_entries[2].get("color", null), InsProfile.AMMO_COLOR_101)
	check("XXX 无限不显示", allied_entries.size(), 3)
	var german_view: Dictionary = st.ammo_readout("german")
	var german_entries: Array = german_view.get("entries", [])
	check("德军弹药只一段", german_entries.size(), 1)
	check("德军弹药是全局 25", str(german_entries[0].get("text", "")), "25")
	check("德军数字用普通色", german_entries[0].get("color", null), InsProfile.AMMO_COLOR_NORMAL)
	var axis10 := _token(view, "axis", 10)
	var axis1 := _token(view, "axis", 1)
	check("德军 x10 在十位 2", int(axis10.get("digit", -1)), int(st.ammo_points("AMMO-GER") / 10) % 10)
	check("德军 x1 在个位 5", int(axis1.get("digit", -1)), int(st.ammo_points("AMMO-GER")) % 10)
	check("德军 x10 贴图已装", axis10.get("texture", null) != null, true)
	check("1AB 0 点有 x1 标记", int(_token(view, "1ab", 1).get("digit", -1)), 0)
	check("82 0 点有 x1 标记", int(_token(view, "82", 1).get("digit", -1)), 0)

	# 轨道框与标记都在原始图坐标里，不靠格心换算。
	var cell: Rect2 = axis10["cell"]
	check("x10 标记落在 2 号框内", cell.has_point(axis10["rect"].get_center()), true)

	# 存量变化后标记跟着走。
	st.ammo["AMMO-GER"] = 37
	app._refresh()
	await process_frame
	check("德军 37：x10 到 3", int(_token(view, "axis", 10).get("digit", -1)), 3)
	check("德军 37：x1 到 7", int(_token(view, "axis", 1).get("digit", -1)), 7)

	# 顶栏：标题「弹药」+ 三个师各一个数字，颜色跟算子底色一致。
	var chip_labels: Array = app.ammo_chip_row.get_children()
	check("顶栏弹药不再写「弹」", str((chip_labels[0] as Label).text), "弹药")
	check("顶栏只放三师数字", chip_labels.size(), 4)
	check("顶栏 1AB 数字 0", str((chip_labels[1] as Label).text), "0")
	check("顶栏 82 数字 0", str((chip_labels[2] as Label).text), "0")
	check("顶栏 101 数字 0", str((chip_labels[3] as Label).text), "0")
	check("顶栏 82 数字用浅绿", (chip_labels[2] as Label).get_theme_color("font_color"),
		InsProfile.AMMO_COLOR_82)
	# 空投或炮击改池后，下一次刷新就变。
	st.ammo["AMMO-82"] = 3
	app._refresh()
	await process_frame
	check("82 池变 3，顶栏跟着变", str((app.ammo_chip_row.get_child(2) as Label).text), "3")

	# 5.6 单盟军池：只画盟军一组，不重复画三个空降师。
	st.ammo = {"AMMO-ALLIED": 4, "AMMO-XXX-UNLIM": -1}
	app._refresh()
	await process_frame
	check("单盟军池只有一组标记", view.markers.size(), 1)
	check("盟军 x1 在个位 4", int(_token(view, "allied", 1).get("digit", -1)), 4)
	check("5.6 顶栏只写一个弹药数", app.ammo_chip_row.get_child_count(), 2)
	check("5.6 顶栏数值是 4", str((app.ammo_chip_row.get_child(1) as Label).text), "4")

	print("FAILS ", fails)
	quit()
