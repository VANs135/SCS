extends SceneTree

## AFB 1.10：守备队拆分只从盘面右键菜单走，操作面板不再有“守备队”按钮。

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
	app.state.setup_active = false
	app.state.turn = 1
	app.state.active_side = "axis"
	app.state.phase = GameState.Phase.MOVEMENT
	app.state.begin_phase()
	var uid := "C071"
	check("unit is on the map", app.state.unit_state.has(uid) and app.state.is_alive(uid), true)
	app.selected_unit = uid
	app.selected_units = [uid]
	app.selected_hex = str(app.state.unit_state[uid].get("hex", ""))
	app._refresh_work_rule_menu()
	var action_index := -1
	for i in app._work_rule_actions.size():
		if str(app._work_rule_actions[i].get("id", "")) == "buildGarrison":
			action_index = i
	check("right-click menu offers 拆分守备队", action_index >= 0, true)
	app._on_rule_action(action_index)
	check("parent loses a step", bool(app.state.unit_state[uid].get("step_loss", false)), true)
	check("one garrison is in play", app.state.profile.garrisons_in_play(app.state, "axis"), 1)

	# Operation panel must not offer a second entry.
	app.panel.state = app.state
	app.panel.selected_unit = uid
	app.panel.selected_units = [uid]
	app.panel.selected_hex = app.selected_hex
	app.panel._rebuild()
	var has_garrison_button := false
	for node in app.panel.find_children("*", "Button", true, false):
		if str(node.text) == "守备队":
			has_garrison_button = true
	check("no 守备队 button in the operation panel", has_garrison_button, false)

	print("UI AFB garrison menu FAILS=", fails)
	quit(1 if fails > 0 else 0)
