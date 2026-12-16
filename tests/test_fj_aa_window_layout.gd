extends SceneTree

## FJ 防空窗：小窗、无格号列表；PVE 的 AI 等待刷新不能把炮卡重建掉。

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


func _press_card(app, card: Button) -> void:
	var screen: Vector2 = app.get_viewport().get_final_transform() * card.get_global_rect().get_center()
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


func _release_card(app, card: Button) -> void:
	var screen: Vector2 = app.get_viewport().get_final_transform() * card.get_global_rect().get_center()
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
	app.game_mode = "PVE"
	app.player_side = "allied"
	app.ai_side = "axis"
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
	check("防空窗宽不超过 320", app.air_aa_window.size.x <= 320.0, true)
	check("待选阶段没有格号按钮", app.air_aa_guns.get_child_count(), 0)
	var covered := 0
	for hx in pending.get("options", []):
		if app.air_aa_window.get_global_rect().has_point(_screen_point(app, str(hx))):
			covered += 1
	check("防空窗不盖待选格", covered, 0)
	# 走盘面点击进选炮，而不是窗口里的格号（格号已移除）。
	var hidden_hex := "10.22"
	await _push_click(app, _screen_point(app, hidden_hex))
	var guns_pending: Dictionary = air.controls()["pending"]
	check("盘面点 10.22 进入选炮", str(guns_pending.get("type", "")), "aaGuns")
	check("选中格正确", str(guns_pending.get("hex", "")), hidden_hex)
	check("选炮窗有炮卡", app.air_aa_guns.get_child_count() > 0, true)
	var card: Button = app.air_aa_guns.get_child(0)
	# 模拟 PVE 的 AI 等待：按下后连续刷新，再抬起；炮卡不能被重建掉。
	await _press_card(app, card)
	for i in 3:
		app._refresh()
		await process_frame
	check("刷新后炮卡仍在原位", app.air_aa_guns.get_child(0) == card, true)
	await _release_card(app, card)
	check("刷新期间点击仍能选中炮", app._aa_sel_uid != "", true)
	check("开火键显示已选点数", app.air_aa_fire.text.contains("/4"), true)
	app.queue_free()
	await process_frame
	await process_frame
	print("FJ AA LAYOUT  ", "PASS" if fails == 0 else "FAIL", "  fails=", fails)
	quit(0 if fails == 0 else 1)
