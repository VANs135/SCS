extends SceneTree

## AFB 1.1 / 1.9b / 1.11：同一个增援阶段里，顶栏空军按钮展开拆分窗，
## 同时补充兵窗仍按 1.11 可用，两窗不互相遮挡。

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var app = load("res://main.tscn").instantiate()
	app.work_id = "autumn-for-barbarossa"
	app.scenario_id = "5.0"
	root.add_child(app)
	await process_frame
	await process_frame
	var s = app.state
	s.setup_active = false
	s.turn = 2
	s.profile.on_turn_begin(s)
	s.active_side = "axis"
	s.phase = GameState.Phase.REINFORCEMENT
	s.begin_phase()
	# 制造一枚死杯单位，让 1.11 补充兵窗口必须出现。
	s.eliminate_unit("C071")
	app._refresh()
	check("补充兵窗在增援阶段打开", app.repl_window.visible, true)
	check("补员点数按专规可用", int(s.profile.replacement_left(s, "axis")) > 0, true)
	check("空军按钮可点", app._air_chip_clickable, true)

	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	app._on_air_chip_input(ev)
	check("拆分窗展开", app.air_split_window.visible, true)
	check("补充兵窗没有被拆掉", app.repl_window.visible, true)
	check("拆分窗在补充兵窗下方",
		app.air_split_window.position.y >= app.repl_window.position.y + app.repl_window.size.y,
		true)

	print("AFB repl+split FAILS=", fails)
	quit(1 if fails > 0 else 0)
