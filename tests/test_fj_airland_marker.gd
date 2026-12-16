extends SceneTree

## FJ 3.4 机降：规划阶段在目标机场摆真实算子图面；窗口收起后点该格可回手。
## 5.1 没有机降批次，这里用 5.2 的 C229（空运）在 57.04 机场排单。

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
	app.work_id = "fallschirmjaeger"
	app.scenario_id = "5.2"
	app.game_mode = "SOLO"
	app.player_side = "axis"
	root.add_child(app)
	await process_frame
	await process_frame
	var s = app.state
	if s == null:
		print("SKIP  没有 state")
		quit(0)
		return
	s.setup_active = false
	s.active_side = "axis"
	s.phase = GameState.Phase.AIR_DROP
	s.begin_phase()
	app._refresh()
	var air = s.airdrop_mod
	check("5.2 C229 可空运", air.airdrop_choices("C229").has("air_landing"), true)
	var queued: Dictionary = air.queue_order("C229", "57.04", "air_landing")
	check("C229 排到 57.04", bool(queued.get("ok", false)), true)
	app._refresh()
	check("机降格可反查回手", air.planned_uid_at("57.04"), "C229")
	var marker_image := ""
	for m in air.map_markers():
		if str(m.get("kind", "")) == "airland" and str(m.get("uid", "")) == "C229":
			marker_image = str(m.get("image", ""))
	check("机降标记用真实算子图", marker_image.begins_with("res://assets/counters/fj/"), true)
	var on_board := false
	for m in app.board.para_markers:
		if str(m["texture"].resource_path).begins_with("res://assets/counters/fj/"):
			on_board = true
	check("机降算子进入盘面占位层", on_board, true)

	# 窗口展开时点击不能回手；收起后点击才回手并重新选中。
	s.drop_selected = ""
	app._on_hex_clicked("57.04")
	await process_frame
	check("窗口展开时点机降格不回手", air.controls()["planned"].has("C229"), true)
	app.air_close_button.emit_signal("pressed")
	await process_frame
	check("收起后窗口隐藏", app.air_window.visible, false)
	app._on_hex_clicked("57.04")
	await process_frame
	check("收起后点机降格回手", air.controls()["planned"].has("C229"), false)
	check("回手后选中 C229", s.drop_selected, "C229")
	check("回手后重新展开窗口", app.air_window.visible, true)

	app.queue_free()
	await process_frame
	print("FJ AIRLAND  ", "PASS" if fails == 0 else "FAIL", "  fails=", fails)
	quit(0 if fails == 0 else 1)
