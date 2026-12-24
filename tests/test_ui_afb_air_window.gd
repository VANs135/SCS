extends SceneTree

## AFB 1.9/1.9b：点名窗不是“投入 N 枚”文字行，而是按炮击窗的算子卡列出
## 当前可用的空袭正牌；拆分子单独一张卡。4 点不是上限，正牌可自由多选。

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _enemy_hex(state) -> String:
	for hx in state.hexes.keys():
		if not state.enemy_units_at(str(hx), "axis").is_empty():
			return str(hx)
	return ""


func _run() -> void:
	var app = load("res://main.tscn").instantiate()
	app.work_id = "autumn-for-barbarossa"
	app.scenario_id = "5.0"
	root.add_child(app)
	await process_frame
	await process_frame
	var s = app.state
	if s == null:
		print("SKIP  没有 state")
		quit(0)
		return
	# 初设入口必须留在“撤回”左侧，不能被它压住。
	check("自动初设不压撤回", not app.setup_auto_button.get_global_rect().intersects(
		app.undo_button.get_global_rect()), true)
	s.setup_active = false
	s.turn = 1
	s.active_side = "axis"
	s.phase = GameState.Phase.REINFORCEMENT
	s.begin_phase()
	s.barrage.air_available["axis"] = 8
	var split: Dictionary = s.declare_air_split("axis", 1)
	check("1 枚正牌拆成 2 枚拆分子", split.get("ok", false), true)
	check("正牌剩 7", int(s.air_regular_left("axis")), 7)
	check("拆分子剩 2", int(s.air_breakdown_left("axis")), 2)
	s.phase = GameState.Phase.MOVEMENT
	s.begin_phase()
	app._refresh()
	await process_frame
	# 1.9b：顶栏按“正牌 7 + 拆分子 2”画两种贴图，不能九枚都重复正牌。
	check("顶栏空袭标记 9 枚", app.air_marks.get_child_count(), 9)
	var full_marks := 0
	var bd_marks := 0
	for mark in app.air_marks.get_children():
		if mark is TextureRect and mark.texture != null \
				and mark.texture.resource_path.ends_with("GE_AIR.png"):
			full_marks += 1
		elif mark is TextureRect and mark.texture != null \
				and mark.texture.resource_path.ends_with("GE_AIRB.png"):
			bd_marks += 1
	check("顶栏 7 枚正牌", full_marks, 7)
	check("顶栏 2 枚拆分子", bd_marks, 2)

	# 回合标记：AFB 地图右侧印刷轨道，10 个单列格，当前格随 state.turn 走。
	var track: Dictionary = s.profile.turn_track()
	check("AFB 有回合计", track.is_empty(), false)
	check("10 个回合格", int(track.get("turns", 0)), 10)
	check("单列", int(track.get("cols", 0)), 1)
	check("不盖印刷援军条", bool(track.get("reinf_band", true)), false)
	check("第 1 格命中", app.board.track_turn_at(track, Vector2(
		float(track["x"]) + 10.0, float(track["y"]) + 10.0)), 1)
	check("第 10 格命中", app.board.track_turn_at(track, Vector2(
		float(track["x"]) + 10.0, float(track["y"]) + float(track["step_y"]) * 9.0 + 10.0)), 10)
	check("轴心回合标记已载入", app.board.turn_marker_textures.has("axis"), true)
	check("苏军回合标记已载入", app.board.turn_marker_textures.has("soviet"), true)

	var hx := _enemy_hex(s)
	check("有可空袭的敌格", hx != "", true)
	if hx == "":
		print("UI AFB air window FAILS=", fails)
		quit(1 if fails > 0 else 0)
		return
	app._open_air_pick("axis", hx)
	await process_frame
	check("窗口打开", app.air_pick_window.visible, true)
	check("标题是可用空军", app.air_pick_title.text, "可用空军")
	check("未拆分排 7 张", app.air_pick_grid.get_child_count(), 7)
	check("已拆排 2 张", app.air_pick_bd_grid.get_child_count(), 2)
	check("窗口在左上角", app.air_pick_window.position, Vector2(10, 52))
	check("正牌卡是 Button", app._air_pick_cards[0] is Button, true)
	check("正牌卡带空袭算子图面", app._air_pick_cards[0].find_children(
		"*", "TextureRect", true, false).any(func(n): return n.texture != null), true)
	check("卡面不叠数值 Label", app._air_pick_cards[0].find_children(
		"*", "Label", true, false).is_empty(), true)
	check("拆分子卡存在", app._air_pick_bd_card != null, true)
	check("拆分子用德军 2 点专用贴图", app._air_pick_bd_card.find_children(
		"*", "TextureRect", true, false)[0].texture.resource_path.ends_with("GE_AIRB.png"), true)
	check("苏军拆分子用 1 点专用贴图", str(app.air_breakdown_markers.get(
		"soviet", null).resource_path).ends_with("SU_AIRB.png"), true)
	check("窗口已压缩到两排卡高度", app.air_pick_window.size.y <= 280.0, true)
	check("未选时开火键不可点", app.air_pick_fire.disabled, true)
	check("开火键在窗口可见范围内", app.air_pick_window.get_global_rect().encloses(
		app.air_pick_fire.get_global_rect()), true)

	app._air_pick_pick(0)
	app._air_pick_pick(2)
	check("任意点第 1、3 张卡共选 2 枚", app._air_pick_sel, 2)
	check("开火键显示 2 枚", app.air_pick_fire.text, "空袭 ×2 →")
	check("开火键可点", app.air_pick_fire.disabled, false)
	check("选中的两张卡高亮", app._air_pick_cards[0].has_theme_stylebox_override("normal") \
		and app._air_pick_cards[2].has_theme_stylebox_override("normal"), true)

	app._air_pick_pick_bd(0)
	check("选拆分子后清空正牌", app._air_pick_sel, 0)
	check("拆分子按钮文案", app.air_pick_fire.text, "投入拆分子 →")
	check("拆分子可点", app.air_pick_fire.disabled, false)
	app._air_pick_pick(0)
	check("再选正牌清掉拆分子", app._air_pick_bd, false)
	check("再选正牌 1 枚", app._air_pick_sel, 1)

	app._close_air_pick()
	check("关窗后隐藏", app.air_pick_window.visible, false)

	app._start_air_mode("axis")
	await process_frame
	check("空袭提示框可见", app.mode_banner.visible, true)
	check("空袭提示只有四个字", app.mode_banner_label.text, "指定空袭")
	check("空袭提示在屏幕左下角 x", app.mode_banner.position.x, 10.0)
	check("空袭提示在屏幕左下角 y", app.mode_banner.position.y,
		app.get_viewport_rect().size.y - 46.0)
	check("空袭提示不显示算子图标", app.mode_icon.visible, false)
	check("空袭提示不显示关闭键", app.mode_close.visible, false)
	app._exit_air_mode()

	# 多枚一次确认：确认后应把这一批全部结算完，不需要逐枚回点目标格。
	if s.enemy_units_at(hx, "axis").size() == 1:
		app._open_air_pick("axis", hx)
		app._air_pick_pick(0)
		app._air_pick_pick(1)
		app._declare_air_pick(2, false)
		await process_frame
		check("多枚确认后本格点名批次清零", int(s.air_committed_left(hx)), 0)
		check("多枚确认后队列已收口", app._air_batch_after.is_empty(), true)

	app.queue_free()
	await process_frame
	await _check_breakdown_fire()

	print("UI AFB air window FAILS=", fails)
	quit(1 if fails > 0 else 0)


## 1.9b：选中拆分子后按窗口主按钮，必须真的以拆分评值（德 2 / 苏 1）结算。
func _check_breakdown_fire() -> void:
	var app = load("res://main.tscn").instantiate()
	app.work_id = "autumn-for-barbarossa"
	app.scenario_id = "5.0"
	root.add_child(app)
	await process_frame
	await process_frame
	var s = app.state
	s.setup_active = false
	s.turn = 1
	s.active_side = "axis"
	s.phase = GameState.Phase.REINFORCEMENT
	s.begin_phase()
	s.barrage.air_available["axis"] = 8
	check("拆分子用例：拆 1 枚正牌", bool(s.declare_air_split("axis", 1).get("ok", false)), true)
	s.phase = GameState.Phase.MOVEMENT
	s.begin_phase()
	var hx := _enemy_hex(s)
	check("拆分子用例：有可空袭敌格", hx != "", true)
	if hx == "":
		app.queue_free()
		await process_frame
		return
	var seen: Array = []
	s.fx_event.connect(func(kind: String, data: Dictionary):
		if kind == "air_strike":
			seen.append(int((data.get("result", {}) as Dictionary).get("rating", 0))))
	app._open_air_pick("axis", hx)
	app._air_pick_pick_bd(0)
	check("拆分子选中后主按钮可点", app.air_pick_fire.disabled, false)
	app.air_pick_fire.pressed.emit()
	await process_frame
	await process_frame
	check("拆分子按钮实际结算一次", seen.size() > 0, true)
	check("拆分子以德军 2 点评值轰炸", int(seen[0]) if not seen.is_empty() else 0, 2)
	check("拆分子消耗 1 枚", int(s.air_breakdown_left("axis")), 1)
	check("正牌未因拆分子结算而减少", int(s.air_regular_left("axis")), 7)
	app.queue_free()
	await process_frame
	await process_frame
