extends SceneTree

## AFB 1.9 连续空袭：点“空袭 ×N →”结算后空军面板保持打开、盘面继续停留在指定空袭态；
## 点另一个敌格可直接在同一面板继续点名，只有点面板 × 或飞机全部用完才收起。

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _new_app(air_count: int):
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
	s.phase = GameState.Phase.MOVEMENT
	s.begin_phase()
	s.barrage.air_available["axis"] = air_count
	s.barrage.air_used["axis"] = 0
	s.barrage.air_breakdown_used["axis"] = 0
	s.barrage.air_split["axis"] = 0
	s.barrage.air_split_set["axis"] = true
	s.barrage.air_targets_used.clear()
	s.barrage.air_committed.clear()
	app._refresh()
	await process_frame
	return app


func _targets_with_one_enemy(s) -> Array:
	var out: Array = []
	for raw in s.air_targets("axis"):
		var hx := str(raw)
		if s.enemy_units_at(hx, "axis").size() == 1:
			out.append(hx)
	return out


func _close_button(app) -> Button:
	for n in app.air_pick_window.find_children("*", "Button", true, false):
		if n is Button and str(n.text) == "×":
			return n
	return null


func _run() -> void:
	# 1) 连打两个目标：第一发后面板保留、自动进入等下一个目标的状态。
	var app = await _new_app(2)
	var s = app.state
	var targets := _targets_with_one_enemy(s)
	check("找到两个可连续空袭的单枚敌格", targets.size() >= 2, true)
	if targets.size() < 2:
		app.queue_free()
		await process_frame
		print("UI AFB AIR KEEP OPEN FAILS=", fails)
		quit(1)
		return
	var hx1 := str(targets[0])
	var hx2 := str(targets[1])
	app._start_air_mode("axis")
	await process_frame
	check("进入指定空袭态", bool(app._air_mode), true)
	check("刷新后第一个目标格仍高亮", app.board.highlights.has(hx1), true)
	check("刷新后第二个目标格仍高亮", app.board.highlights.has(hx2), true)
	app._open_air_pick("axis", hx1)
	await process_frame
	check("首个目标点名窗打开", app.air_pick_window.visible, true)
	check("首目标两张空袭卡", app.air_pick_grid.get_child_count(), 2)
	app._air_pick_pick(0)
	check("选中一枚后可结算", app.air_pick_fire.disabled, false)
	app.air_pick_fire.pressed.emit()
	await process_frame
	await process_frame
	check("结算后仍有 1 枚空袭", int(s.air_remaining("axis")), 1)
	check("结算后面板不关闭", app.air_pick_window.visible, true)
	check("结算后仍停留在指定空袭态", bool(app._air_mode), true)
	check("面板改列剩下的 1 张空袭卡", app.air_pick_grid.get_child_count(), 1)
	check("等待下一目标时结算键不可点", app.air_pick_fire.disabled, true)
	check("旧的已用目标不再可选", app._air_targets.has(hx1), false)
	check("另一个敌格仍在可选目标内", app._air_targets.has(hx2), true)
	check("盘面高亮移除已用目标", app.board.highlights.has(hx1), false)
	check("盘面高亮保留下一目标", app.board.highlights.has(hx2), true)

	# 直接点下一个敌格，不重新点顶栏空军按钮，也不重开面板。
	app._on_hex_clicked(hx2)
	await process_frame
	check("点下一敌格直接把面板切到该目标", app._air_pick_hex, hx2)
	check("切目标后面板仍打开", app.air_pick_window.visible, true)
	check("切目标后清空上一批勾选", app._air_pick_sel, 0)
	check("切目标后结算键先置灰", app.air_pick_fire.disabled, true)
	app._air_pick_pick(0)
	app.air_pick_fire.pressed.emit()
	await process_frame
	await process_frame
	check("最后一枚打完后空袭归零", int(s.air_remaining("axis")), 0)
	check("飞机用完后面板自动关闭", app.air_pick_window.visible, false)
	check("飞机用完后退回普通模式", bool(app._air_mode), false)
	check("飞机用完后退回普通盘面态", app.mode_banner.visible, false)
	app.queue_free()
	await process_frame

	# 2) 面板 ×：仍在空袭阶段也允许中途关闭，并退出指定空袭态。
	var app2 = await _new_app(2)
	var s2 = app2.state
	var targets2 := _targets_with_one_enemy(s2)
	check("× 用例有两个目标", targets2.size() >= 2, true)
	if targets2.size() >= 2:
		var a1 := str(targets2[0])
		var a2 := str(targets2[1])
		app2._start_air_mode("axis")
		await process_frame
		app2._open_air_pick("axis", a1)
		app2._air_pick_pick(0)
		app2.air_pick_fire.pressed.emit()
		await process_frame
		await process_frame
		check("× 用例第一发后面板保持打开", app2.air_pick_window.visible, true)
		check("× 用例第一发后仍可继续", bool(app2._air_mode), true)
		var close_btn := _close_button(app2)
		check("面板有关闭 × 按钮", close_btn != null, true)
		if close_btn != null:
			close_btn.pressed.emit()
			await process_frame
		check("点 × 后面板关闭", app2.air_pick_window.visible, false)
		check("点 × 后退出指定空袭态", bool(app2._air_mode), false)
		check("点 × 后未消耗的飞机仍保留", int(s2.air_remaining("axis")), 1)
	app2.queue_free()
	await process_frame

	# 3) 连续空袭等待下一目标时点非目标格：仍按普通选堆退出空袭，面板不能悬在盘面上。
	var app3 = await _new_app(2)
	var s3 = app3.state
	var targets3 := _targets_with_one_enemy(s3)
	var own_hex := ""
	for raw_uid in s3.unit_state.keys():
		var uid := str(raw_uid)
		if s3.is_alive(uid) and s3.unit_side(uid) == "axis":
			var uh := str(s3.unit_state[uid].get("hex", ""))
			if uh != "" and s3.enemy_units_at(uh, "axis").is_empty():
				own_hex = uh
				break
	check("留面板用例有目标与己方格", targets3.size() >= 1 and own_hex != "", true)
	if targets3.size() >= 1 and own_hex != "":
		app3._start_air_mode("axis")
		await process_frame
		app3._open_air_pick("axis", str(targets3[0]))
		app3._air_pick_pick(0)
		app3.air_pick_fire.pressed.emit()
		await process_frame
		await process_frame
		check("留面板用例第一发后面板保持打开", app3.air_pick_window.visible, true)
		app3._on_hex_clicked(own_hex)
		await process_frame
		check("点己方格后退出空袭态", bool(app3._air_mode), false)
		check("点己方格后空袭面板一并收起", app3.air_pick_window.visible, false)
	app3.queue_free()
	await process_frame

	# 4) 联机裁判逐枚结算：本方可用的 2 枚全部点名到一格，第 1 枚回包后面板也不能误关。
	var app4 = await _new_app(2)
	var s4 = app4.state
	var targets4 := _targets_with_one_enemy(s4)
	check("全点名用例有目标", targets4.size() >= 1, true)
	if targets4.size() >= 1:
		var b1 := str(targets4[0])
		app4._start_air_mode("axis")
		await process_frame
		app4._open_air_pick("axis", b1)
		app4._air_pick_pick(0)
		app4._air_pick_pick(1)
		s4.declare_air_strike("axis", b1, 2, false)
		s4.resolve_air_strike("axis", b1)
		check("全点名第 1 枚后仍有 1 枚待结算", s4.air_committed_left(b1), 1)
		app4._air_pick_busy = true
		app4._net_view_dirty_refresh = true
		app4._refresh_air_pick_for_sync()
		app4._net_view_dirty_refresh = false
		check("全点名第 1 枚后面板仍保持打开", app4.air_pick_window.visible, true)
		check("全点名第 1 枚后进入等待下一目标", app4._air_pick_await_target, true)
		check("全点名第 1 枚后仍留在空袭态", bool(app4._air_mode), true)
		check("全点名第 1 枚后不误报没有空袭", app4.air_pick_hint.text.contains("还有空袭待结算"), true)
		check("全点名第 1 枚后未点名卡为 0", app4.air_pick_grid.get_child_count(), 0)
		s4.resolve_air_strike("axis", b1)
		app4._refresh()
		check("全点名全部结算后空袭归零", int(s4.air_remaining("axis")), 0)
		check("全点名全部结算后面板关闭", app4.air_pick_window.visible, false)
		check("全点名全部结算后退出空袭态", bool(app4._air_mode), false)
	app4.queue_free()
	await process_frame

	# 5) 联机多枚点名：批次最后一枚结算后，等待提示必须从“点该格继续”变成下一目标提示。
	var app5 = await _new_app(3)
	var s5 = app5.state
	var targets5 := _targets_with_one_enemy(s5)
	check("多枚批次用例有目标", targets5.size() >= 1, true)
	if targets5.size() >= 1:
		var c1 := str(targets5[0])
		app5._start_air_mode("axis")
		await process_frame
		app5._open_air_pick("axis", c1)
		app5._air_pick_pick(0)
		app5._air_pick_pick(1)
		s5.declare_air_strike("axis", c1, 2, false)
		s5.resolve_air_strike("axis", c1)
		app5._air_pick_busy = true
		app5._net_view_dirty_refresh = true
		app5._refresh_air_pick_for_sync()
		app5._net_view_dirty_refresh = false
		check("多枚批次第 1 枚后等待提示指向该格", app5.air_pick_hint.text.contains("还有空袭待结算"), true)
		s5.resolve_air_strike("axis", c1)
		app5._air_pick_busy = true
		app5._net_view_dirty_refresh = true
		app5._refresh_air_pick_for_sync()
		app5._net_view_dirty_refresh = false
		check("多枚批次结算完待结算归零", s5.air_committed_left(c1), 0)
		check("多枚批次结算完不再提示点该格继续", app5.air_pick_hint.text.contains("还有空袭待结算"), false)
		check("多枚批次结算完提示上一目标已结算", app5.air_pick_hint.text.contains("上一目标 %s 已结算" % c1), true)
		check("多枚批次结算完已用目标不再可选", app5._air_targets.has(c1), false)
		check("多枚批次结算完面板仍保持打开", app5.air_pick_window.visible, true)
		check("多枚批次结算完保留 1 张未点名卡", app5.air_pick_grid.get_child_count(), 1)
	app5.queue_free()
	await process_frame

	print("UI AFB AIR KEEP OPEN FAILS=", fails)
	quit(1 if fails > 0 else 0)