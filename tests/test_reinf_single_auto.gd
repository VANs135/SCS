extends SceneTree

## 增援窗单一「自动入场」回归：
##  - 入场区用选项卡分页；同一页内多编制只是上下排算子，不再一组一个自动入场按钮；
##  - 底部唯一的「自动入场」铺开当前入场区的全部非可选编制（单机/联机共用同一张窗）；
##  - FJ 可选增援仍逐组「入场（带 VP）/放弃」，INS 移区仍逐组「顺/逆」；
##  - AFB 没有地面增援窗，这一套不改它的增援阶段。

const GAME_SCENE = preload("res://main.tscn")

var fails := 0
var pass_n := 0


func check(label: String, got, want) -> void:
	if got == want:
		pass_n += 1
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _open(work: String, scen: String, side: String, turn: int, only_current := false):
	var app = GAME_SCENE.instantiate()
	app.work_id = work
	app.scenario_id = scen
	root.add_child(app)
	await process_frame
	await process_frame
	var s = app.state
	s.setup_active = false
	s.dz_active = false
	if only_current:
		# 只保留本回合及以后的批组，避免跳过前面回合后留下过期的可选组。
		s.due_reinforcements = s.due_reinforcements.filter(
			func(b): return int(b.get("turn", 1)) >= turn)
	s.turn = turn
	s.active_side = side
	s.phase = GameState.Phase.REINFORCEMENT
	s.begin_phase()
	app._refresh()
	await process_frame
	await process_frame
	return app


func _auto_buttons(app) -> Array:
	var out: Array = []
	for b in app.reinf_window.find_children("*", "Button", true, false):
		if str(b.text).begins_with("自动入场"):
			out.append(b)
	return out


func _button_with_text(app, text: String) -> Button:
	for b in app.reinf_window.find_children("*", "Button", true, false):
		if str(b.text) == text:
			return b
	return null


func _button_starting(app, prefix: String) -> Button:
	for b in app.reinf_window.find_children("*", "Button", true, false):
		if str(b.text).begins_with(prefix):
			return b
	return null


func _tab(app, key: String) -> Button:
	for b in app.reinf_tabs.get_children():
		if b is Button and str(b.text) == key:
			return b
	return null


func _current_page_key(app) -> String:
	for p in app._reinf_pages():
		if str(p.id) == str(app._reinf_tab):
			return str(p.key)
	return ""


func _run() -> void:
	await _check_rostov()
	await _check_fj()
	await _check_ins()
	await _check_afb()
	print("REINF SINGLE AUTO  %s  (%d passed, %d fails)" % ["PASS" if fails == 0 else "FAIL", pass_n, fails])
	quit(1 if fails else 0)


func _check_rostov() -> void:
	var app = await _open("rostov-41", "2.2", "axis", 2)
	check("ROS 2.2 增援窗打开", app.reinf_window.visible, true)
	check("ROS 2.2 增援窗首次打开高度正常",
		app.reinf_window.size.y <= 340.0 and app.reinf_hint.get_combined_minimum_size().y < 40.0, true)
	check("ROS 2.2 同区两编制共用一个选项卡", app.reinf_tabs.get_child_count(), 1)
	check("ROS 2.2 页内两编制各占一格网",
		app.reinf_list.find_children("*", "GridContainer", true, false).size(), 2)
	check("ROS 2.2 全窗只有一个自动入场", _auto_buttons(app).size(), 1)
	check("ROS 2.2 自动入场可按", app.reinf_auto_button.disabled, false)
	var before: int = app.state.unit_state.size()
	app.reinf_auto_button.pressed.emit()
	await process_frame
	check("ROS 2.2 一次铺开两编制都入场", app.state.unit_state.size() - before, 5)
	check("ROS 2.2 铺开后待选清空", app.state.reinforcement_choices.is_empty(), true)
	check("ROS 2.2 铺开后增援阶段收尾", app.state.reinforcement_hold_pending, false)
	check("ROS 2.2 铺开后窗口关闭", app.reinf_window.visible, false)
	app.queue_free()
	await process_frame
	await process_frame


func _check_fj() -> void:
	var app = await _open("fallschirmjaeger", "5.2", "allied", 6, true)
	check("FJ 5.2 增援窗打开", app.reinf_window.visible, true)
	check("FJ 5.2 增援窗首次打开高度正常", app.reinf_window.size.y <= 340.0, true)
	check("FJ 5.2 不同入场区分选项卡", app.reinf_tabs.get_child_count(), 2)
	check("FJ 5.2 全窗只有一个自动入场", _auto_buttons(app).size(), 1)
	var d_tab := _tab(app, "D")
	check("FJ 5.2 D 区有选项卡", d_tab != null, true)
	if d_tab != null and _current_page_key(app) != "D":
		d_tab.pressed.emit()
		await process_frame
		await process_frame
	check("FJ 5.2 当前在 D 区页", _current_page_key(app), "D")
	check("FJ 5.2 D 页同区两编制各占一格网",
		app.reinf_list.find_children("*", "GridContainer", true, false).size(), 2)
	check("FJ 5.2 页内无按编制的自动入场按钮", _auto_buttons(app).size(), 1)
	var accept2 := _button_with_text(app, "入场 · 德军 +2 VP")
	var accept1 := _button_with_text(app, "入场 · 德军 +1 VP")
	check("FJ 5.2 C/D 可选增援保留逐组代价按钮",
		_tab(app, "C") != null and accept1 != null and accept2 == null, true)
	check("FJ 5.2 可选增援保留放弃按钮", _button_with_text(app, "放弃") != null, true)
	var choices_before: int = app.state.reinforcement_choices.size()
	check("FJ 5.2 本回合共三组", choices_before, 3)
	var before: int = app.state.unit_state.size()
	app.reinf_auto_button.pressed.emit()
	await process_frame
	await process_frame
	check("FJ 5.2 自动入场只铺非可选编制", app.state.unit_state.size() - before, 1)
	check("FJ 5.2 自动入场不替可选增援作决定",
		app.state.reinforcement_choices.size(), 2)
	check("FJ 5.2 可选增援未决时窗仍开", app.reinf_window.visible, true)
	check("FJ 5.2 只剩可选增援时自动入场置灰", app.reinf_auto_button.disabled, true)
	# 接受 D 区第 9 团及装甲车（+1 VP），确认只扣这一组的代价。
	accept1 = _button_with_text(app, "入场 · 德军 +1 VP")
	check("FJ 5.2 D 区 +1 VP 可选增援仍在", accept1 != null, true)
	var before_accept: int = app.state.unit_state.size()
	if accept1 != null:
		accept1.pressed.emit()
		await process_frame
		await process_frame
	check("FJ 5.2 接受 D 区可选增援 5 枚入场", app.state.unit_state.size() - before_accept, 5)
	check("FJ 5.2 接受 D 区可选后只剩 C 区", app.state.reinforcement_choices.size(), 1)
	check("FJ 5.2 D 页清空后切到 C 区页", _current_page_key(app), "C")
	check("FJ 5.2 C 区只剩可选增援时自动入场置灰", app.reinf_auto_button.disabled, true)
	var decline := _button_with_text(app, "放弃")
	check("FJ 5.2 C 区有放弃按钮", decline != null, true)
	if decline != null:
		decline.pressed.emit()
		await process_frame
		await process_frame
	check("FJ 5.2 可选增援全部决定后待选清空", app.state.reinforcement_choices.is_empty(), true)
	check("FJ 5.2 可选增援全部决定后增援态结束", app.state.reinforcement_hold_pending, false)
	check("FJ 5.2 可选增援全部决定后窗关闭", app.reinf_window.visible, false)
	app.queue_free()
	await process_frame
	await process_frame


func _check_ins() -> void:
	var app = await _open("it-never-snows", "5.12", "german", 2)
	check("INS 5.12 德军增援窗打开", app.reinf_window.visible, true)
	check("INS 5.12 德军同区四编制共用一个选项卡", app.reinf_tabs.get_child_count(), 1)
	check("INS 5.12 页内四编制各占一格网",
		app.reinf_list.find_children("*", "GridContainer", true, false).size(), 4)
	check("INS 5.12 全窗只有一个自动入场", _auto_buttons(app).size(), 1)
	check("INS 5.12 多编制仍逐组保留顺/逆按钮",
		app.reinf_window.find_children("*", "Button", true, false).any(
			func(b): return str(b.text).begins_with("顺 ")), true)
	check("INS 5.12 页内无按编制的自动入场按钮", _auto_buttons(app).size(), 1)
	var choices_before: int = app.state.reinforcement_choices.size()
	var before: int = app.state.unit_state.size()
	app.reinf_auto_button.pressed.emit()
	await process_frame
	await process_frame
	check("INS 5.12 自动入场铺开当前区多编制", app.state.unit_state.size() > before, true)
	check("INS 5.12 多编制都得到处理（不只第一组）",
		app.state.reinforcement_choices.size() < choices_before
			or app.state.reinforcement_choices.any(func(g): return int(g.get("entered", 0)) > 0), true)
	if app.reinf_window.visible:
		check("INS 5.12 窗仍开时仍只有一个自动入场", _auto_buttons(app).size(), 1)
		var confirm := _button_with_text(app, "确认")
		check("INS 5.12 可确认收尾", confirm != null, true)
		if confirm != null:
			confirm.pressed.emit()
			await process_frame
			await process_frame
	check("INS 5.12 确认后增援态结束", app.state.reinforcement_hold_pending, false)
	check("INS 5.12 确认后窗关闭", app.reinf_window.visible, false)
	app.queue_free()
	await process_frame
	await process_frame


func _check_afb() -> void:
	var app = await _open("autumn-for-barbarossa", "5.0", "axis", 1)
	check("AFB 5.0 无地面增援窗", app.reinf_window.visible, false)
	check("AFB 5.0 无增援待选", app.state.reinforcement_hold_pending, false)
	check("AFB 5.0 本作不启用增援窗", app.state.reinforcement_needs_window(), false)
	app.queue_free()
	await process_frame
	await process_frame