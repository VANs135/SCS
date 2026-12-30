extends SceneTree

## 「回主菜单」二次确认：菜单项与 Esc 都先弹一只小确认窗，只有点「回主菜单」才真退出，
## 「继续对局」或再按 Esc 把窗收回去；打完的局不必再拦；结算提示框不受影响。
## 运行：godot --headless --path . --script res://tests/test_exit_confirm.gd

var fails := 0
var passes := 0
var exits := 0
var app


func check(label: String, got, want) -> void:
	if str(got) == str(want):
		passes += 1
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  %s  got=%s want=%s" % [label, str(got), str(want)])


func check_true(label: String, cond: bool) -> void:
	check(label, cond, true)


func _init() -> void:
	call_deferred("_run")


## Esc 在 app 里走的是 _unhandled_input（表格窗/操作说明先收，再轮到这里），
## 无显示器的 --script 模式拿不到真实按键投递，这里直接把同一路事件喂给该处理函数。
func _press_esc() -> void:
	var ev := InputEventAction.new()
	ev.action = "ui_cancel"
	ev.pressed = true
	app._unhandled_input(ev)


func _run() -> void:
	app = load("res://main.tscn").instantiate()
	app.game_mode = "SOLO"
	root.add_child(app)
	for i in 6:
		await process_frame
	app.exit_to_menu.connect(func(): exits += 1)
	await process_frame
	if app.state == null:
		print("FAIL  game state not loaded")
		quit(1)
		return

	check_true("confirm window not built before use", app.exit_confirm == null)
	check("no confirm at start", app.exit_confirm_open(), false)

	# ---------- 菜单项「回主菜单」走二次确认 ----------
	app._on_menu_id(2)
	await process_frame
	check_true("menu: window built", app.exit_confirm != null)
	check("menu: window shown", app.exit_confirm_open(), true)
	check("menu: cancel label", app.exit_confirm_cancel.text, "继续对局")
	check("menu: go label", app.exit_confirm_go.text, "回主菜单")
	check_true("menu: body warns unsaved", str(app.exit_confirm_body.text).find("不会保存") >= 0)
	check_true("menu: body shows turn/side/phase",
		str(app.exit_confirm_body.text).find("第 %d 回合" % app.state.turn) >= 0)
	check("menu: not exited yet", exits, 0)
	var rect: Rect2 = app.exit_confirm.get_global_rect()
	var vp: Vector2 = app.get_viewport_rect().size
	check_true("menu: window centered", absf(rect.get_center().x - vp.x * 0.5) <= 2.0)
	check_true("menu: window stays compact", rect.size.y <= 190.0 and rect.size.x <= 400.0)
	check("menu: message dialog not used", app.dialog.visible, false)

	# 「继续对局」只是收窗
	app.exit_confirm_cancel.pressed.emit()
	await process_frame
	check("cancel hides window", app.exit_confirm_open(), false)
	check("cancel does not exit", exits, 0)

	# 再点一次，这次真退
	app._on_menu_id(2)
	await process_frame
	app.exit_confirm_go.pressed.emit()
	await process_frame
	check("go exits", exits, 1)
	check("go hides window", app.exit_confirm_open(), false)

	# ---------- Esc 也走二次确认 ----------
	_press_esc()
	await process_frame
	check("esc: window shown", app.exit_confirm_open(), true)
	check("esc: still in game", exits, 1)

	# 确认窗开着时再按 Esc = 继续对局
	_press_esc()
	await process_frame
	check("esc again hides window", app.exit_confirm_open(), false)
	check("esc again does not exit", exits, 1)

	# ---------- 结算提示框照旧，不受影响 ----------
	app._show_message("提示", "随便一条提示")
	await process_frame
	check_true("message dialog still works", app.dialog.visible)
	check("message does not open confirm", app.exit_confirm_open(), false)
	check("message: no exit flag", app._dialog_exits, false)
	app.dialog_ok.pressed.emit()
	await process_frame
	check("message ok does not exit", exits, 1)

	# ---------- 表格窗开着时 Esc 先收表，不弹确认 ----------
	app._open_tables()
	await process_frame
	_press_esc()
	await process_frame
	check("esc closes the tables window first", app.tables_window.visible, false)
	check("esc with tables open does not confirm", app.exit_confirm_open(), false)
	check("esc with tables open does not exit", exits, 1)

	# ---------- 打完的局直接回主菜单 ----------
	app.state.game_over = true
	app._on_menu_id(2)
	await process_frame
	check("game over exits straight", exits, 2)
	check("game over does not open confirm", app.exit_confirm_open(), false)
	app.state.game_over = false

	app.queue_free()
	print("TOTAL PASS=%d FAIL=%d" % [passes, fails])
	quit(0 if fails == 0 else 1)
