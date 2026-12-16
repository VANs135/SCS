extends SceneTree

## AFB 1.9b：增援阶段先出“空袭拆分”窗口，玩家选定拆分枚数后窗口收起；
## 未选之前不默认拆，选 0 也视为已决定。

var fails := 0

func check(label: String, got, want) -> void:
	var ok: bool = got == want
	if ok:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)

func _click_air_chip(app) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	app._on_air_chip_input(ev)

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var packed = load("res://main.tscn")
	var app = packed.instantiate()
	app.work_id = "autumn-for-barbarossa"
	app.scenario_id = "5.0"
	root.add_child(app)
	await process_frame
	await process_frame
	app.state.setup_active = false
	app.state.turn = 1
	app.state.active_side = "axis"
	app.state.phase = GameState.Phase.REINFORCEMENT
	app.state.begin_phase()
	app.state.barrage.air_available["axis"] = 8
	app._refresh()
	check("the split window is not auto-popped before the air chip is clicked",
		app.air_pick_window.visible, false)
	check("the air chip is clickable in Reinforcement for 1.9b",
		app._air_chip_clickable, true)
	_click_air_chip(app)
	check("the air chip opens the shared air window",
		app.air_pick_window.visible, true)
	check("the old split window is the same control",
		app.air_split_window == app.air_pick_window, true)
	check("title is 可用空军", app.air_pick_title.text, "可用空军")
	check("unsplit row lists all 8 counters", app.air_pick_grid.get_child_count(), 8)
	check("split row starts empty", app.air_pick_bd_grid.get_child_count(), 0)
	check("不拆分 button is offered in Reinforcement", app.air_pick_zero.visible, true)
	app._on_action("end")
	check("cannot end Reinforcement before deciding the split",
		app.state.phase, GameState.Phase.REINFORCEMENT)
	check("the shared air window stays open until a choice is made",
		app.air_pick_window.visible, true)
	check("nothing is split by default", int(app.state.air_split_of("axis")), 0)
	app._air_pick_pick(0)
	check("selecting an unsplit counter highlights the split action",
		app.air_pick_fire.text, "拆分为已拆 ×1")
	app._declare_air_pick(app._air_pick_sel, false)
	check("the split is recorded", int(app.state.air_split_of("axis")), 1)
	check("two breakdown counters are created",
		int(app.state.air_breakdown_remaining("axis")), 2)
	check("the shared window closes once the player decides",
		app.air_pick_window.visible, false)
	app._pick_air_split(2)
	check("a second decision is refused", int(app.state.air_split_of("axis")), 1)

	# 1.9：空袭只能在移动/进击阶段用。弹药数在顶栏一直显示，但非空袭阶段
	# 的顶栏不能点开空袭模式，否则玩家会点进一个没有目标的窗口。
	app._refresh()
	check("air chip is dead after the split is decided",
		app._air_chip_clickable, false)
	app.state.phase = GameState.Phase.MOVEMENT
	app.state.begin_phase()
	app._refresh()
	check("air chip opens in Movement", app._air_chip_clickable, true)
	app.state.phase = GameState.Phase.COMBAT
	app.state.begin_phase()
	app._refresh()
	check("air chip is dead in Combat", app._air_chip_clickable, false)
	check("combat tooltip names the legal phases",
		"移动/进击" in app.air_chip.tooltip_text, true)

	print("UI AFB air split FAILS=", fails)
	quit(1 if fails > 0 else 0)
