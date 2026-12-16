extends SceneTree

## AFB 1.1：增援阶段没有地面入场组，但仍是掷空袭骰、做 1.9b 拆分和 1.11
## 补充兵的阶段。内核不能把它当成空阶段直接跳进移动。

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
	s.turn = 1
	s.active_side = "axis"
	s.phase = GameState.Phase.REINFORCEMENT
	s.begin_phase()
	# 正常 `_begin_turn()` 会在 begin_phase 后尝试自动跳过增援；这里直接复现。
	s._auto_skip_reinforcement()
	check("AFB 增援阶段没有被自动跳过", s.phase, GameState.Phase.REINFORCEMENT)
	check("德军第 1 回合有空袭可拆", int(s.air_split_max("axis")) > 0, true)
	app._refresh()
	check("拆分窗不自动弹，等空军按钮", app.air_split_window.visible, false)
	check("空军按钮在增援阶段可点", app._air_chip_clickable, true)
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	app._on_air_chip_input(ev)
	check("点空军按钮展开拆分窗", app.air_split_window.visible, true)

	app._pick_air_split(1)
	check("拆分决定写入", int(s.air_split_of("axis")), 1)
	check("拆分后窗收起", app.air_split_window.visible, false)

	print("AFB reinforcement hold FAILS=", fails)
	quit(1 if fails > 0 else 0)
