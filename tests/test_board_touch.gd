extends SceneTree

## 触摸语义回归：长按开右键菜单、初设双击开堆叠、双指缩放。
## 不需要真机；直接送 InputEventScreenTouch/Drag 给盘面，走与安卓同一路径。

var fails := 0
var long_presses := 0
var doubles := 0
var clicks := 0
var app


func _init() -> void:
	call_deferred("_run")


func check(name: String, got, want) -> void:
	if got == want:
		print("PASS  ", name)
	else:
		fails += 1
		print("FAIL  ", name, "  got=", got, " want=", want)


func _touch(index: int, pos: Vector2, pressed: bool) -> void:
	var ev := InputEventScreenTouch.new()
	ev.index = index
	ev.position = pos
	ev.pressed = pressed
	app.board._gui_input(ev)


func _run() -> void:
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	await process_frame
	var b = app.board
	b.hex_long_pressed.connect(func(_hx, _at): long_presses += 1)
	b.hex_double_clicked.connect(func(_hx): doubles += 1)
	b.hex_clicked.connect(func(_hx): clicks += 1)
	var at: Vector2 = b.size * 0.5
	var hx: String = b.pick_hex(at)
	check("center has a hex", hx != "", true)

	# 长按：按住 0.75s，不移动；应开右键菜单，抬手不补点击。
	_touch(0, at, true)
	await create_timer(0.75).timeout
	check("long press opens the context menu", long_presses, 1)
	_touch(0, at, false)
	await process_frame
	check("long press does not add a click", clicks, 0)

	# 初设双击：两次点击间隔内，第二下走双击开堆叠。
	app.state.setup_active = true
	_touch(0, at, true)
	_touch(0, at, false)
	_touch(0, at, true)
	_touch(0, at, false)
	await process_frame
	check("double tap opens the setup stack", doubles, 1)
	check("double tap keeps the first tap as a normal click", clicks, 1)

	# 双指：两指分开拖动，应放大而不是平移。
	var z0: float = b.zoom
	_touch(0, at + Vector2(-40, 0), true)
	_touch(1, at + Vector2(40, 0), true)
	check("two touches are tracked", b._touches.size(), 2)
	var drag := InputEventScreenDrag.new()
	drag.index = 1
	drag.position = at + Vector2(120, 0)
	drag.relative = Vector2(80, 0)
	b._gui_input(drag)
	var z1: float = b.zoom
	check("pinch zooms in", z1 > z0, true)
	_touch(0, at + Vector2(-40, 0), false)
	_touch(1, at + Vector2(120, 0), false)
	await process_frame

	print("BOARD TOUCH fails=%d" % fails)
	app.queue_free()
	quit()
