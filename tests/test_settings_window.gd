extends SceneTree

## 局内「设置」窗：右上菜单第二项打开，改盘面填色/界面缩放/全屏即时生效并落盘，
## 恢复默认归零，Esc 只收窗（不触发回主菜单确认）。
## 跑完把玩家原来的设置写回去，别把测试值留在 user://settings.cfg 里。
## 运行：godot --headless --path . --script res://tests/test_settings_window.gd

var fails := 0
var passes := 0
var app
var _orig_fill := ""
var _orig_scale := 1.0
var _orig_full := false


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


func _press_esc() -> void:
	var ev := InputEventAction.new()
	ev.action = "ui_cancel"
	ev.pressed = true
	app._unhandled_input(ev)


func _chip(key: String, name: String) -> Button:
	return app.settings_window.find_child(name, true, false) as Button


func _run() -> void:
	_orig_fill = AppSettings.fill_style
	_orig_scale = AppSettings.ui_scale
	_orig_full = AppSettings.fullscreen

	app = load("res://main.tscn").instantiate()
	app.game_mode = "SOLO"
	root.add_child(app)
	for i in 8:
		await process_frame
	if app.state == null:
		print("FAIL  game state not loaded")
		quit(1)
		return

	# ---------- 入口：右上菜单第二项 ----------
	check("menu item 1 is settings", app.menu_popup.get_item_text(1), "设置")
	check("settings window not open at start", app.settings_window_open(), false)
	app._on_menu_id(4)
	await process_frame
	check("settings window opens", app.settings_window_open(), true)
	check("settings window stays compact", app.settings_window.size.x <= 340.0
		and app.settings_window.size.y <= 190.0, true)
	var vp: Vector2 = app.get_viewport_rect().size
	var rect: Rect2 = app.settings_window.get_global_rect()
	check_true("settings window centered", absf(rect.get_center().x - vp.x * 0.5) <= 2.0)

	# ---------- 盘面填色：点了就生效 ----------
	AppSettings.set_fill_style("clear")
	app._rebuild_settings_window()
	await process_frame
	var bold := _chip("FillStyle_bold", "FillStyle_bold")
	check_true("fill chip for bold exists", bold != null)
	bold.pressed.emit()
	await process_frame
	check("fill style applied", AppSettings.fill_style, "bold")
	check("settings window stays open after a change", app.settings_window_open(), true)
	var bold_now := _chip("FillStyle_bold", "FillStyle_bold")
	check_true("bold chip repainted as selected",
		bold_now.has_theme_stylebox_override("normal"))

	# ---------- 界面缩放 ----------
	var scale_chip := _chip("UIScale_125", "UIScale_125")
	check_true("scale chip 125% exists", scale_chip != null)
	scale_chip.pressed.emit()
	await process_frame
	check("ui scale applied", is_equal_approx(AppSettings.ui_scale, 1.25), true)

	# ---------- 全屏（headless 只落设置，不改窗口模式） ----------
	var full := _chip("Display_Fullscreen", "Display_Fullscreen")
	check_true("fullscreen chip exists", full != null)
	full.pressed.emit()
	await process_frame
	check("fullscreen applied", AppSettings.fullscreen, true)

	# ---------- 恢复默认 ----------
	var reset := _chip("SettingsReset", "SettingsReset")
	check_true("reset button exists", reset != null)
	reset.pressed.emit()
	await process_frame
	check("reset restores fill", AppSettings.fill_style, "clear")
	check("reset restores scale", is_equal_approx(AppSettings.ui_scale, 1.0), true)
	check("reset restores windowed", AppSettings.fullscreen, false)

	# ---------- Esc 只收窗，不叠回主菜单确认 ----------
	_press_esc()
	await process_frame
	check("esc closes the settings window", app.settings_window_open(), false)
	check("esc does not confirm exit", app.exit_confirm_open(), false)

	# ---------- 设置窗与表格窗互不挡路：开着表也能开设置 ----------
	app.tables_button.pressed.emit()
	await process_frame
	app._on_menu_id(4)
	await process_frame
	check("tables stay open under the settings window", app.tables_window.visible, true)
	check("settings opens over the tables", app.settings_window_open(), true)
	app._hide_settings()
	await process_frame

	# 还原玩家原设置
	AppSettings.set_fill_style(_orig_fill)
	AppSettings.set_ui_scale(_orig_scale)
	AppSettings.set_fullscreen(_orig_full)
	AppSettings.apply(root)

	app.queue_free()
	print("TOTAL PASS=%d FAIL=%d" % [passes, fails])
	quit(0 if fails == 0 else 1)
