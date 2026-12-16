extends SceneTree

## FJ 防空窗自动避让与候选格按钮：防空窗盖住地图时，格号按钮仍能把玩家送进选炮。

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _screen_point(app, hx: String) -> Vector2:
	var h: Dictionary = app.state.hexes[hx]
	return app.board.get_global_transform() * app.board.map_to_screen(
		Vector2(float(h["cx"]), float(h["cy"])))


func _push_click(app, pos: Vector2) -> void:
	var screen: Vector2 = app.get_viewport().get_final_transform() * pos
	var motion := InputEventMouseMotion.new()
	motion.position = screen
	motion.global_position = screen
	root.push_input(motion, false)
	await process_frame
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.button_mask = MOUSE_BUTTON_MASK_LEFT
	press.pressed = true
	press.position = screen
	press.global_position = screen
	root.push_input(press, false)
	await process_frame
	var rel := InputEventMouseButton.new()
	rel.button_index = MOUSE_BUTTON_LEFT
	rel.pressed = false
	rel.position = screen
	rel.global_position = screen
	root.push_input(rel, false)
	await process_frame


func _run() -> void:
	var app = load("res://main.tscn").instantiate()
	app.work_id = "fallschirmjaeger"
	app.scenario_id = "5.1"
	app.game_mode = "SOLO"
	root.add_child(app)
	await process_frame
	await process_frame
	var s = app.state
	s.setup_active = false
	s.active_side = "axis"
	s.phase = GameState.Phase.AIR_DROP
	s.begin_phase()
	var air = s.airdrop_mod
	air.queue_historical()
	air.resolve_orders()
	app._refresh()
	await process_frame
	await process_frame
	var pending: Dictionary = air.controls()["pending"]
	check("防空先给可打格", str(pending.get("type", "")), "aa")
	var options: Array = pending.get("options", [])
	var covered := 0
	for hx in options:
		if app.air_aa_window.get_global_rect().has_point(_screen_point(app, str(hx))):
			covered += 1
	check("防空窗不盖任何待选格", covered, 0)
	check("窗口内有全部格号按钮", app.air_aa_guns.get_child_count(), options.size())
	var first_hex := str(options[0])
	var first_btn: Button = app.air_aa_guns.get_child(0)
	check("格号按钮文案是格号", first_btn.text, first_hex)
	# 从窗口格号按钮选格。
	first_btn.pressed.emit()
	await process_frame
	var guns_pending: Dictionary = air.controls()["pending"]
	check("格号按钮能进入选炮", str(guns_pending.get("type", "")), "aaGuns")
	check("选中格正确", str(guns_pending.get("hex", "")), first_hex)
	check("选炮窗有炮卡", app.air_aa_guns.get_child_count() > 0, true)
	# 放弃本格回到待选格，再验证盘面点击（用被窗口挡住过的 8.23）。
	app.air_aa_pass.pressed.emit()
	await process_frame
	var back: Dictionary = air.controls()["pending"]
	check("放弃本格回到待选格", str(back.get("type", "")), "aa")
	var hidden_hex := ""
	for hx in back.get("options", []):
		if str(hx) == "8.23":
			hidden_hex = "8.23"
	if hidden_hex != "":
		var p := _screen_point(app, hidden_hex)
		check("8.23 在窗口外", app.air_aa_window.get_global_rect().has_point(p), false)
		await _push_click(app, p)
		var after: Dictionary = air.controls()["pending"]
		check("盘面点 8.23 进入选炮", str(after.get("type", "")), "aaGuns")
		check("盘面选中的是 8.23", str(after.get("hex", "")), "8.23")
	app.queue_free()
	await process_frame
	await process_frame
	print("FJ AA LAYOUT  ", "PASS" if fails == 0 else "FAIL", "  fails=", fails)
	quit(0 if fails == 0 else 1)
