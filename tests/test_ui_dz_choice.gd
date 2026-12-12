extends SceneTree

## INS 5.2/5.3/5.9：历史 DZ 原文「A45.05 or A39.11」时要让玩家点盘面二选一，
## 不能自动替玩家选主格。这里走真实 main.tscn 开局，验证窗口、高亮和选后自动确认。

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
	app.scenario_id = "5.2"
	app.game_mode = "SOLO"
	app.player_side = "allied"
	root.add_child(app)
	for i in 10:
		await process_frame
	var st = app.state

	check("5.2 开局 DZ 待选", st.dz_alt_marker, "POL")
	check("盘面两格高亮", app.board.dz_choices.size(), 2)
	check("DZ 窗打开", app.dz_window.visible, true)
	check("历史一键按钮藏起", app.dz_hist_button.visible, false)
	check("确认按钮藏起", app.dz_ok_button.visible, false)
	check("阶段条提示二选一", app.phase_chip_label.text.contains("待选"), true)

	var alt := str(st.profile.normalize_hex("A39.11", st.hexes))
	check("点 A39.11 可以选", app._on_dz_hex(alt), true)
	check("选后 DZ 关门", st.dz_active, false)
	check("盘面高亮清空", app.board.dz_choices.is_empty(), true)
	check("DZ 窗关闭", app.dz_window.visible, false)
	check("波兰旅落 A39.11", str(st.dz_marker("POL").get("hex", "")), alt)

	print("RESULT fails=", fails)
	quit(1 if fails > 0 else 0)
