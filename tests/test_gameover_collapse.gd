extends SceneTree

## 四作游戏结束窗都可以收起成「战报」入口，再放回来；回主菜单仍只走原按钮。

var fails := 0
var works := [
	["autumn-for-barbarossa", "5.0", "AFB"],
	["fallschirmjaeger", "5.1", "FJ"],
	["it-never-snows", "5.1", "INS"],
	["rostov-41", "2.1", "ROS"],
]


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _case(work_id: String, scenario_id: String, tag: String) -> void:
	var app = load("res://main.tscn").instantiate()
	app.work_id = work_id
	app.scenario_id = scenario_id
	app.game_mode = "SOLO"
	root.add_child(app)
	await process_frame
	await process_frame
	app.state.setup_active = false
	app._show_game_over()
	await process_frame
	check(tag + " 结束窗默认展开", app.dialog.visible, true)
	check(tag + " 结束窗才显示收起键", app.dialog_collapse.visible, true)
	check(tag + " 结束键仍是回主菜单", app.dialog_ok.text, "回主菜单")
	check(tag + " 收起入口默认隐藏", app.dialog_restore.visible, false)

	app.dialog_collapse.emit_signal("pressed")
	await process_frame
	check(tag + " 收起后结算窗隐藏", app.dialog.visible, false)
	check(tag + " 收起后出现战报入口", app.dialog_restore.visible, true)

	app.dialog_restore.emit_signal("pressed")
	await process_frame
	check(tag + " 点战报恢复结算窗", app.dialog.visible, true)
	check(tag + " 恢复后战报入口收起", app.dialog_restore.visible, false)

	var exits := [0]
	app.exit_to_menu.connect(func(): exits[0] += 1)
	app.dialog_ok.emit_signal("pressed")
	await process_frame
	check(tag + " 回主菜单仍会发退出信号", exits[0], 1)
	check(tag + " 回主菜单后结算窗隐藏", app.dialog.visible, false)
	check(tag + " 回主菜单后不留战报入口", app.dialog_restore.visible, false)

	app._show_message("普通提示", "测试")
	await process_frame
	check(tag + " 普通提示不显示收起键", app.dialog_collapse.visible, false)

	app.queue_free()
	await process_frame


func _run() -> void:
	for w in works:
		await _case(w[0], w[1], w[2])
	print("GAME OVER collapse FAILS=", fails)
	quit(1 if fails > 0 else 0)


func _init() -> void:
	call_deferred("_run")
