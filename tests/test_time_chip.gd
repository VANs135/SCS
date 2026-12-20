extends SceneTree

## 四作顶栏“时间/天气”芯片：
## - 只有罗斯托夫 41 有会变的天气，保留原版 Clear/Freeze/Mud 贴图；
## - AFB 无天气，显示 6 日/回合；
## - 空降猎兵无天气，显示昼间/夜间（5/8/11/14 夜间停飞）；
## - 不下雪无天气，显示首日/上午/下午（偶数回合上午）。

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _open_work(work: String, scenario: String) -> Node:
	var app = load("res://main.tscn").instantiate()
	app.work_id = work
	app.scenario_id = scenario
	root.add_child(app)
	await process_frame
	await process_frame
	return app


func _check_popup(app, label: String, min_lines: int) -> void:
	app._show_weather()
	await process_frame
	check(label + " 详情窗打开", app.weather_popup.visible, true)
	check(label + " 详情窗有标题和说明行", app.weather_body.get_child_count() >= min_lines, true)
	var chip_rect: Rect2 = app.weather_chip.get_global_rect()
	var pop_rect: Rect2 = app.weather_popup.get_global_rect()
	check(label + " 详情窗贴在天气芯片下方",
		pop_rect.position.y >= chip_rect.position.y + chip_rect.size.y \
		and pop_rect.position.y <= chip_rect.position.y + chip_rect.size.y + 10.0, true)
	check(label + " 详情窗左沿对齐天气芯片",
		absf(pop_rect.position.x - chip_rect.position.x) <= 2.0, true)
	var inside := InputEventMouseButton.new()
	inside.button_index = MOUSE_BUTTON_LEFT
	inside.pressed = true
	inside.position = chip_rect.get_center()
	app._input(inside)
	app._on_weather_chip_input(inside)
	check(label + " 点天气芯片本身关闭详情窗", app.weather_popup.visible, false)
	app._input(inside)
	app._on_weather_chip_input(inside)
	check(label + " 再点天气芯片重新打开详情窗", app.weather_popup.visible, true)
	var outside := InputEventMouseButton.new()
	outside.button_index = MOUSE_BUTTON_LEFT
	outside.pressed = true
	outside.position = Vector2(chip_rect.end.x + 500.0, chip_rect.end.y + 250.0)
	app._input(outside)
	check(label + " 点别处关闭详情窗", app.weather_popup.visible, false)


func _run() -> void:
	# AFB：无天气，顶栏只报时间尺度，不显示“晴”。
	var afb = await _open_work("autumn-for-barbarossa", "5.0")
	if afb.state == null:
		print("SKIP  AFB 没有 state")
	else:
		check("AFB 无天气", afb._is_weather_work(), false)
		check("AFB 顶栏写 6日", afb._time_label(), "6日")
		check("AFB 用文字而非天气贴图", afb.weather_icon.visible, false)
		check("AFB 文字芯片可见", afb.weather_label.visible, true)
		check("AFB 芯片文字", afb.weather_label.text, "6日")
		check("AFB 悬浮提示是时间尺度", str(afb.weather_chip.tooltip_text).contains("6 天"), true)
		await _check_popup(afb, "AFB", 4)
	afb.queue_free()
	await process_frame

	# FJ：无天气，按夜间回合表显示昼间/夜间。
	var fj = await _open_work("fallschirmjaeger", "5.1")
	if fj.state == null:
		print("SKIP  FJ 没有 state")
	else:
		check("FJ 无天气", fj._is_weather_work(), false)
		fj.state.turn = 4
		fj._refresh_weather_icon()
		check("FJ 第 4 回合昼间", fj._time_label(), "昼间")
		fj.state.turn = 5
		fj._refresh_weather_icon()
		check("FJ 第 5 回合夜间", fj._time_label(), "夜间")
		check("FJ 夜间无天气贴图", fj.weather_icon.visible, false)
		check("FJ 夜间文字芯片", fj.weather_label.text, "夜间")
		check("FJ 悬浮提示提夜间停飞", str(fj.weather_chip.tooltip_text).contains("夜间停飞"), true)
		await _check_popup(fj, "FJ", 4)
	fj.queue_free()
	await process_frame

	# INS：无天气，按半天回合显示首日/上午/下午。
	var ins = await _open_work("it-never-snows", "5.4")
	if ins.state == null:
		print("SKIP  INS 没有 state")
	else:
		check("INS 无天气", ins._is_weather_work(), false)
		ins.state.turn = 1
		ins._refresh_weather_icon()
		check("INS 第 1 回合首日", ins._time_label(), "首日")
		ins.state.turn = 6
		ins._refresh_weather_icon()
		check("INS 第 6 回合上午", ins._time_label(), "上午")
		ins.state.turn = 7
		ins._refresh_weather_icon()
		check("INS 第 7 回合下午", ins._time_label(), "下午")
		check("INS 用文字而非天气贴图", ins.weather_icon.visible, false)
		check("INS 悬浮提示提上午", str(ins.weather_chip.tooltip_text).contains("上午"), true)
		await _check_popup(ins, "INS", 4)
	ins.queue_free()
	await process_frame

	# ROS：唯一有天气的作品，保留原版天气贴图与天气说明。
	var ros = await _open_work("rostov-41", "2.4")
	if ros.state == null:
		print("SKIP  ROS 没有 state")
	else:
		check("ROS 有天气", ros._is_weather_work(), true)
		check("ROS 天气芯片用贴图", ros.weather_icon.visible, true)
		check("ROS 天气贴图已载入", ros.weather_icon.texture != null, true)
		check("ROS 天气文字标签仅作缺图回退", ros.weather_label.visible, false)
		check("ROS 悬浮提示仍是天气", str(ros.weather_chip.tooltip_text).contains("天气"), true)
		ros.state.weather = "mud"
		ros._refresh_weather_icon()
		check("ROS 泥泞换成 Mud 贴图", ros.weather_icon.texture, ros.weather_textures["mud"])
		await _check_popup(ros, "ROS", 4)
	ros.queue_free()
	await process_frame

	if fails == 0:
		print("ALL TIME CHIP TESTS PASS")
	else:
		print("FAILURES ", fails)
	quit()
