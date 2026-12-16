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

	# 5.6 单盟军池：只画盟军一组，不重复画三个空降师。
	st.ammo = {"AMMO-ALLIED": 4, "AMMO-XXX-UNLIM": -1}
	app._refresh()
	await process_frame
	check("单盟军池只有一组标记", view.markers.size(), 1)
	check("盟军 x1 在个位 4", int(_token(view, "allied", 1).get("digit", -1)), 4)

	print("FAILS ", fails)
	quit()
