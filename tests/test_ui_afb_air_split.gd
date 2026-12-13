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
	app._refresh()
	check("the split window opens before any strike is named",
		app.air_split_window.visible, true)
	check("nothing is split by default", int(app.state.air_split_of("axis")), 0)
	app._pick_air_split(1)
	check("the split is recorded", int(app.state.air_split_of("axis")), 1)
	check("two breakdown counters are created",
		int(app.state.air_breakdown_remaining("axis")), 2)
	check("the window closes once the player decides",
		app.air_split_window.visible, false)
	app._pick_air_split(2)
	check("a second decision is refused", int(app.state.air_split_of("axis")), 1)

	# 1.9：空袭只能在移动/进击阶段用。弹药数在顶栏一直显示，但非空袭阶段
	# 的顶栏不能点开空袭模式，否则玩家会点进一个没有目标的窗口。
	app._refresh()
	check("air chip is not clickable in Reinforcement",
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
