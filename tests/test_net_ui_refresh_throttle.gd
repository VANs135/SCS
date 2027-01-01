extends SceneTree

## 客机界面自动刷新节流回归：
## - 帧循环内连续局面变化按间隔合并（默认约 12.5Hz），不每帧整轮 _refresh；
## - 补同步 welcome、本席操作回执、拒绝回执等边界立即刷新；
## - 手动 _net_poll（非 _process 路径）保持立即刷新，兼容既有调用；
## - 间隔到后补刷一次，挂起标记清空。

const SessionScript = preload("res://scripts/net/match_session.gd")

var fails := 0


class FakeClient:
	extends RefCounted
	var seq := 0
	var last_error := ""
	var error_seq := 0
	var welcome_count := 1
	var last_result := {}
	var seat := "a"
	var side := "soviet"
	var view: Dictionary = {}
	var decision: Dictionary = {}

	func poll() -> void:
		pass


class FakeGuest:
	extends RefCounted
	var status := "ready"
	var seat := "a"
	var error := ""
	var client = FakeClient.new()
	var submits: Array = []

	func poll() -> void:
		pass

	func submit(_kind: String, _payload: Dictionary) -> Dictionary:
		return {"ok": true}

	func answer(_kind: String, _choice: Dictionary) -> Dictionary:
		return {"ok": true}


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", str(got), " want=", str(want))


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var st := GameState.new()
	st.load_work("rostov-41", "2.2", 23)
	var s = SessionScript.new()
	s.setup_new(st, {"a": "soviet", "b": "axis"}, null, "rostov-41", "2.2")
	var app = load("res://main.tscn").instantiate()
	app.work_id = "rostov-41"
	app.scenario_id = "2.2"
	app.game_mode = "NET"
	var fake = FakeGuest.new()
	fake.client.seq = int(s.seq)
	fake.client.view = s.view_for("a").duplicate(true)
	app.net_guest = fake
	root.add_child(app)
	await process_frame
	await process_frame
	check("联机盘面加载完成", app._is_net(), true)
	# 清掉初始化阶段的刷新计数。
	app._net_refresh_due = false
	app._net_refresh_force = false
	app._net_refresh_count = 0
	app._net_refresh_last_ms = Time.get_ticks_msec()
	app._net_local_op_pending = false

	# 帧循环内快速连推 5 次序号：节流窗口内只立即刷新一次，其余挂起。
	for i in 5:
		fake.client.seq += 1
		app._net_in_process = true
		app._net_poll()
		app._net_in_process = false
	check("节流窗口内连续局面变化不立即刷新", app._net_refresh_count, 0)
	check("节流期间挂起待刷新", app._net_refresh_due, true)

	# 补同步 welcome 边界：即使仍在节流窗口内也立即刷新。
	fake.client.welcome_count += 1
	fake.client.seq += 1
	app._net_in_process = true
	app._net_poll()
	app._net_in_process = false
	check("welcome 边界立即刷新", app._net_refresh_count, 1)

	# 本席操作回执：立即刷新并消费待回执标记。
	app._net_local_op_pending = true
	fake.client.seq += 1
	app._net_in_process = true
	app._net_poll()
	app._net_in_process = false
	check("本席操作回执立即刷新", app._net_refresh_count, 2)
	check("本席操作标记已消费", app._net_local_op_pending, false)

	# 非 _process 手动 _net_poll：保持立即刷新。
	fake.client.seq += 1
	app._net_poll()
	check("手动 _net_poll 立即刷新", app._net_refresh_count, 3)

	# 再次快速推进被节流；间隔到后补刷一次。
	for i in 3:
		fake.client.seq += 1
		app._net_in_process = true
		app._net_poll()
		app._net_in_process = false
	check("再次节流不新增刷新", app._net_refresh_count, 3)
	check("仍有挂起待刷新", app._net_refresh_due, true)
	app._net_refresh_last_ms = Time.get_ticks_msec() - 200
	app._net_maybe_flush_refresh()
	check("间隔到后补刷新一次", app._net_refresh_count, 4)
	check("补刷新后无挂起", app._net_refresh_due, false)

	# 拒绝回执边界立即刷新。
	app._net_refresh_last_ms = Time.get_ticks_msec()
	fake.client.last_error = "还有待选事项未完成"
	fake.client.error_seq = 1
	fake.client.last_result = {"ok": false, "code": "ILLEGAL"}
	app._net_in_process = true
	app._net_poll()
	app._net_in_process = false
	check("拒绝回执立即刷新", app._net_refresh_count, 5)

	app.queue_free()
	await process_frame
	print("\nUI REFRESH THROTTLE  fails=%d" % fails)
	quit(0 if fails == 0 else 1)
