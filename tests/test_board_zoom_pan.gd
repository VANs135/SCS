extends SceneTree

## 所有作品共用棋盘：缩小到地图完整落在视口内时，仍应该能拖动查看角落，
## 不能把 view_center 强制锁回地图正中。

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
	var board = app.board
	var ts: Vector2 = board._logical_size()
	board.zoom = 0.8
	board.view_center = ts * 0.5
	board._clamp_view()
	var half: Vector2 = board.size * 0.5 / board._scale()
	check("缩小时地图确实小于视口", ts.x <= half.x * 2.0 and ts.y <= half.y * 2.0, true)

	# 直接把中心放到地图右下角，旧逻辑会强制锁回正中。
	board.view_center = ts
	board._clamp_view()
	check("缩小后中心不再锁回正中 x", board.view_center.x, ts.x)
	check("缩小后中心不再锁回正中 y", board.view_center.y, ts.y)

	# 模拟一次左键拖动：按下 → 移动 200px → 抬起。
	board.view_center = ts * 0.5
	board._clamp_view()
	var before: Vector2 = board.view_center
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = Vector2(640, 360)
	board._gui_input(press)
	var move := InputEventMouseMotion.new()
	move.position = Vector2(840, 360)
	move.relative = Vector2(200, 0)
	board._gui_input(move)
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	release.position = move.position
	board._gui_input(release)
	check("缩小后拖动确实改变视图 x", board.view_center.x != before.x, true)
	check("缩小后拖动方向正确", board.view_center.x < before.x, true)

	print("Board zoom pan FAILS=", fails)
	quit(1 if fails > 0 else 0)
