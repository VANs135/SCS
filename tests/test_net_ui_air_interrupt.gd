extends SceneTree

## ROS 1.6b：德军在苏军阶段点空军栏 → 先发插入命令 → 进入空袭选目标 →
## 结算/退出时把行动权还给苏军。

const GAME_SCENE = preload("res://main.tscn")

var fails := 0


class FakeClient:
	extends RefCounted
	var seq := 1
	var last_error := ""
	var seat := "b"
	var side := "axis"
	var view: Dictionary = {}
	var decision: Dictionary = {}

	func poll() -> void:
		pass


class FakeGuest:
	extends RefCounted
	var status := "ready"
	var seat := "b"
	var client = FakeClient.new()
	var submits: Array = []

	func poll() -> void:
		pass

	func submit(kind: String, payload: Dictionary) -> Dictionary:
		submits.append({"kind": kind, "payload": payload.duplicate(true)})
		if kind == "air_interrupt_begin":
			client.view["interrupt"] = {"side": "axis", "kind": "air_strike"}
			client.seq += 1
		elif kind == "air_strike":
			client.seq += 1
		elif kind == "air_interrupt_end":
			client.view.erase("interrupt")
			client.seq += 1
		return {"ok": true}


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _click(ctrl: Control) -> void:
	var pos := ctrl.get_global_rect().get_center()
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = pos
	press.global_position = pos
	root.push_input(press, true)
	await process_frame
	var rel := InputEventMouseButton.new()
	rel.button_index = MOUSE_BUTTON_LEFT
	rel.pressed = false
	rel.position = pos
	rel.global_position = pos
	root.push_input(rel, true)
	await process_frame
	await process_frame


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	root.size = Vector2i(960, 960)
	await process_frame

	var app = GAME_SCENE.instantiate()
	app.work_id = "rostov-41"
	app.scenario_id = "2.2"
	var fake = FakeGuest.new()
	app.net_guest = fake
	app.game_mode = "NET"
	app.local_side = "axis"
	app.player_side = "axis"
	root.add_child(app)
	await process_frame
	await process_frame
	check("盘面载入", app.state != null, true)
	if app.state == null:
		quit(1)
		return

	app.state.setup_active = false
	app.state.active_side = "soviet"
	app.state.phase = GameState.Phase.MOVEMENT
	app.state.begin_phase()
	app.state.barrage.air_available["axis"] = 2
	app.state.barrage.air_used["axis"] = 0
	app.state.barrage.air_used_key = ""
	# 假裁判的 view 必须带全量单位；ViewMirror 会按“未出现=已消灭”处理。
	var units := {}
	for uid in app.state.unit_state:
		units[str(uid)] = {"hex": str(app.state.unit_state[uid].get("hex", ""))}
	fake.client.view = {
		"turn": int(app.state.turn),
		"phase": int(app.state.phase),
		"activeSide": "soviet",
		"weather": str(app.state.weather),
		"units": units,
	}
	app._net_last_seq = int(fake.client.seq)
	app._refresh()
	await process_frame

	check("德军在苏军阶段空军栏可点", app._air_chip_clickable, true)
	check("空军栏显示德军余量", app.state.air_remaining("axis"), 2)
	check("插入前不锁苏军", app._net_interrupt_blocks(), false)

	root.move_child(app, -1)
	await process_frame
	await _click(app.air_chip)
	check("点空军栏先发插入命令", fake.submits[0].get("kind", ""), "air_interrupt_begin")
	check("进入空袭模式", bool(app._air_mode), true)
	check("插入态已落地", str(app._net_interrupt.get("side", "")), "axis")
	check("德军插入时苏军被锁", app._net_interrupt_blocks(), false)

	# 换成苏军席位看同一插入态：盘面锁住、结束阶段也点不动。
	app.local_side = "soviet"
	app._refresh()
	await process_frame
	check("苏军席位看到插入锁", app._net_interrupt_blocks(), true)
	check("苏军结束按钮被禁用", app.end_button.disabled, true)
	app.local_side = "axis"
	app._refresh()
	await process_frame

	var targets: Array = app._air_targets
	check("空袭模式有目标", targets.is_empty(), false)
	if targets.is_empty():
		print("ALL UI INTERRUPT TESTS FAIL")
		quit(1)
		return
	app._on_hex_clicked(str(targets[0]))
	await process_frame
	await process_frame
	check("点敌堆叠打开点名窗", app.air_pick_window.visible, true)
	# 联机同步刷新不该关掉本机点名窗（PVP 与 PVE 同口径）。
	app._refresh()
	await process_frame
	check("刷新后点名窗仍在", app.air_pick_window.visible, true)
	# 1.9b 起点名窗是“可用空军”卡片格：点第一张卡再点投入，不再有逐机“投入 1 枚”行。
	var has_card := not (app._air_pick_cards as Array).is_empty()
	check("点名窗有空袭卡", has_card, true)
	if has_card:
		(app._air_pick_cards[0] as Button).pressed.emit()
		await process_frame
	check("空袭卡可选中", int(app._air_pick_sel) > 0, true)
	(app.air_pick_fire as Button).pressed.emit()
	await process_frame
	check("空袭命令已发出", fake.submits[1].get("kind", ""), "air_strike")
	check("空袭后归还行动权", fake.submits[2].get("kind", ""), "air_interrupt_end")
	check("退出空袭模式", bool(app._air_mode), false)

	# 再插一次，用结束阶段按钮放弃剩余空袭，不能把 end_phase 发给苏军回合。
	app._refresh()
	await process_frame
	if app._air_chip_clickable:
		await _click(app.air_chip)
		check("再次点空军栏重新插入", fake.submits[3].get("kind", ""), "air_interrupt_begin")
		check("重新进入空袭模式", bool(app._air_mode), true)
		await _click(app.end_button)
		var end_kind := str(fake.submits[4].get("kind", "")) if fake.submits.size() > 4 else "missing"
		check("结束按钮改为结束插入", end_kind, "air_interrupt_end")
		check("放弃插入后退出空袭", bool(app._air_mode), false)
		check("放弃插入后清空锁", app._net_interrupt.is_empty(), true)
	else:
		check("剩余空袭仍可再次插入", false, true)

	print("\n%d failed" % fails)
	quit(0 if fails == 0 else 1)