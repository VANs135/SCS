extends SceneTree

## 联机协作覆盖层回归：
## - 光标/画笔/标记/擦除只走 overlay 消息，不推进 seq、不改 GameState；
## - 房主/客机双向转发、不带回声，花色由裁判按席位下发；
## - 擦除、resync 快照、非法负载忽略；
## - 盘面画笔模式下点击不触发选格，画线/标记/擦除只增删覆盖层。

const DirectScript = preload("res://scripts/net/direct_match.gd")
const Proto = preload("res://scripts/net/protocol.gd")

var fails := 0
var host = null
var guest = null


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _drive(n: int = 1) -> void:
	for i in n:
		if host != null:
			host.poll()
		if guest != null:
			guest.poll()
		await process_frame


func _until(cond: Callable, timeout_sec: float = 8.0) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(timeout_sec * 1000.0):
		await _drive(1)
		if bool(cond.call()):
			return true
	return false


func _run() -> void:
	await _test_network_overlay()
	await _test_app_overlay_bridge()
	await _test_board_overlay()
	print("NET OVERLAY FAILS ", fails)
	quit(1 if fails > 0 else 0)


func _test_app_overlay_bridge() -> void:
	var dir := "user://net_overlay_app_test"
	var mid := "m_overlay_app_%d" % int(Time.get_ticks_msec())
	var made: Dictionary = DirectScript.create_host("rostov-41", "2.2", 23,
		{"a": "soviet", "b": "axis"}, 0, "a", dir, mid)
	check("桥接: 房主开局", bool(made.get("ok", false)), true)
	if not bool(made.get("ok", false)):
		return
	var h = made["host"]
	var jr: Dictionary = DirectScript.join_text(h.invite_text("b", "127.0.0.1"))
	if not bool(jr.get("ok", false)):
		h.stop()
		return
	var g = jr["guest"]
	var joined := false
	for i in 300:
		h.poll()
		g.poll()
		await process_frame
		if g.status == "ready" and h.host.is_seat_online("b"):
			joined = true
			break
	check("桥接: 客机入席", joined, true)
	if not joined:
		h.stop()
		return
	var host_app = load("res://main.tscn").instantiate()
	host_app.net_host = h
	host_app.game_mode = "NET"
	host_app.work_id = "rostov-41"
	host_app.scenario_id = "2.2"
	root.add_child(host_app)
	await process_frame
	await process_frame
	var guest_app = load("res://main.tscn").instantiate()
	guest_app.net_guest = g
	guest_app.game_mode = "NET"
	guest_app.work_id = "rostov-41"
	guest_app.scenario_id = "2.2"
	root.add_child(guest_app)
	await process_frame
	await process_frame
	for i in 8:
		await process_frame
	check("桥接: 房主盘面启用覆盖层", host_app.board.overlay_enabled, true)
	check("桥接: 客机盘面启用覆盖层", guest_app.board.overlay_enabled, true)
	check("桥接: 房主本席花色 ♠", int(host_app.board.overlay_local_suit), 0)
	check("桥接: 客机本席花色 ♥", int(guest_app.board.overlay_local_suit), 1)
	check("桥接: 联机显示画笔按钮", host_app.overlay_paint_button.visible, true)
	check("桥接: 联机显示标记按钮", host_app.overlay_mark_button.visible, true)
	check("桥接: 联机显示擦除按钮", host_app.overlay_erase_button.visible, true)
	check("桥接: 联机显示全清按钮", host_app.overlay_clear_button.visible, true)
	host_app._toggle_net_overlay_tool("paint")
	check("桥接: 切到画笔", str(host_app.board.overlay_tool), "paint")

	# 房主在盘面放标记 -> 客机通过 app._net_poll 收到并落到覆盖层。
	host_app.board.set_overlay_tool("mark")
	var at: Vector2 = host_app.board.size * 0.5
	var mp := InputEventMouseButton.new()
	mp.button_index = MOUSE_BUTTON_LEFT
	mp.pressed = true
	mp.position = at
	host_app.board._gui_input(mp)
	var mr := InputEventMouseButton.new()
	mr.button_index = MOUSE_BUTTON_LEFT
	mr.pressed = false
	mr.position = at
	host_app.board._gui_input(mr)
	var got_mark := false
	for i in 90:
		await process_frame
		if guest_app.board.overlay_items.size() > 0:
			got_mark = true
			break
	check("桥接: 客机盘面收到房主标记", got_mark, true)
	if got_mark:
		var it: Dictionary = guest_app.board.overlay_items[0]
		check("桥接: 客机看到的标记花色为 ♠", int(it.get("suit", -1)), 0)

	# 客机移动鼠标 -> 房主盘面出现客机花色光标。
	var motion := InputEventMouseMotion.new()
	motion.position = guest_app.board.size * 0.5 + Vector2(20.0, 20.0)
	guest_app.board._gui_input(motion)
	var got_cursor := false
	for i in 90:
		await process_frame
		if host_app.board.overlay_cursors.has("b"):
			got_cursor = true
			break
	check("桥接: 房主盘面收到客机光标", got_cursor, true)

	guest_app._on_net_erase_size_changed(14.0)
	check("桥接: 擦除大小可调", int(guest_app.board.overlay_erase_radius), 14)
	check("桥接: 擦除大小按钮显示", str(guest_app.overlay_erase_size_button.text), "大小 14")
	guest_app._on_net_erase_size_changed(46.0)
	# 客机用擦除点掉房主标记 -> 房主盘面同步删除。
	guest_app.board.set_overlay_tool("erase")
	if guest_app.board.overlay_items.size() > 0:
		var it2: Dictionary = guest_app.board.overlay_items[0]
		var epos: Vector2 = guest_app.board._overlay_screen(
			float(it2.get("x", 0.0)), float(it2.get("y", 0.0)))
		var ep := InputEventMouseButton.new()
		ep.button_index = MOUSE_BUTTON_LEFT
		ep.pressed = true
		ep.position = epos
		guest_app.board._gui_input(ep)
		var er := InputEventMouseButton.new()
		er.button_index = MOUSE_BUTTON_LEFT
		er.pressed = false
		er.position = epos
		guest_app.board._gui_input(er)
		check("桥接: 客机擦除成功", guest_app.board.overlay_items.size(), 0)
		var host_removed := false
		for i in 90:
			await process_frame
			if host_app.board.overlay_items.size() == 0:
				host_removed = true
				break
		check("桥接: 房主盘面同步擦除", host_removed, true)
	host_app.queue_free()
	guest_app.queue_free()
	await process_frame
	await process_frame
	h.stop()
	g.stop()


func _test_network_overlay() -> void:
	var dir := "user://net_overlay_test"
	var mid := "m_overlay_%d" % int(Time.get_ticks_msec())
	var r: Dictionary = DirectScript.create_host("rostov-41", "2.2", 23,
		{"a": "soviet", "b": "axis"}, 0, "a", dir, mid)
	check("房主开房", bool(r.get("ok", false)), true)
	if not bool(r.get("ok", false)):
		return
	host = r.get("host")
	var jr: Dictionary = DirectScript.join_text(host.invite_text("b", "127.0.0.1"))
	check("客机邀请可解析", bool(jr.get("ok", false)), true)
	if not bool(jr.get("ok", false)):
		host.stop()
		host = null
		return
	guest = jr.get("guest")
	var joined := await _until(func():
		return guest.status == "ready" and host.host.is_seat_online("b"))
	check("客机入席就绪", joined, true)
	if not joined:
		_finish()
		return
	check("本席花色 a=♠", int(host.host.session.view_for("a").get("seatSuit", -9)), 0)
	check("本席花色 b=♥", int(guest.client.view.get("seatSuit", -9)), 1)
	host.client.overlay_snapshot_pending = false
	host.client.overlay_ops = []
	guest.client.overlay_snapshot_pending = false
	guest.client.overlay_ops = []
	var seq0 := int(host.session.seq)
	var state_before := JSON.stringify(host.host.session.state._capture_state())

	# 房主画一条线 -> 客机收到同 id 线条，房主本地不回显。
	var sr: Dictionary = host.client.overlay("stroke",
		{"id": "s_a_1", "points": [0.1, 0.2, 0.3, 0.4], "color": 3})
	check("房主发送画笔被接受", bool(sr.get("ok", false)), true)
	var got_stroke := await _until(func(): return not guest.client.overlay_ops.is_empty())
	check("客机收到画笔", got_stroke, true)
	var op: Dictionary = guest.client.overlay_ops[0] if not guest.client.overlay_ops.is_empty() else {}
	check("客机收到 op=stroke", str(op.get("op", "")), "stroke")
	check("线条归属席位 a", str(op.get("seat", "")), "a")
	check("线条花色由裁判定为 ♠", int(op.get("suit", -1)), 0)
	check("线条颜色随消息转发", int(op.get("color", -1)), 3)
	check("笔画坐标打包下发", op.get("packed", "") is String and str(op.get("packed", "")) != "", true)
	check("笔画消息不再带原始坐标数组", op.has("points"), false)
	# 客机发打包笔画也要被裁判接受并解码落库。
	guest.client.overlay("stroke", {"id": "s_b_pk",
		"packed": Proto.pack_overlay_points([0.2, 0.2, 0.3, 0.3]), "color": 4})
	var got_pk := await _until(func(): return host.host.overlay_items.has("s_b_pk"))
	check("打包笔画被裁判接受", got_pk, true)
	var pk_pts: Array = (host.host.overlay_items.get("s_b_pk", {}) as Dictionary).get("points", [])
	check("打包笔画解码点数", pk_pts.size(), 4)
	check("打包笔画解码近似", absf(float(pk_pts[0]) - 0.2) < 0.0002
		and absf(float(pk_pts[3]) - 0.3) < 0.0002, true)
	host.host.overlay_items.erase("s_b_pk")
	host.client.overlay_ops = []
	check("裁判侧线条记住颜色", int((host.host.overlay_items.get("s_a_1", {}) as Dictionary).get("color", -1)), 3)
	guest.client.overlay("stroke", {"id": "badc", "points": [0.1, 0.2, 0.3, 0.4], "color": 99})
	await _drive(4)
	check("越界颜色被忽略", host.host.overlay_items.has("badc"), false)
	check("房主本机不回显自己的画笔", host.client.overlay_ops.is_empty(), true)
	check("房主裁判侧已存线条", host.host.overlay_items.has("s_a_1"), true)
	guest.client.overlay_ops = []

	# 客机放一枚标记 -> 房主收到，客机不回显。
	var mr: Dictionary = guest.client.overlay("marker",
		{"id": "m_b_1", "x": 0.5, "y": 0.6})
	check("客机发送标记被接受", bool(mr.get("ok", false)), true)
	var got_mark := await _until(func():
		return not host.client.overlay_ops.is_empty() \
			and str((host.client.overlay_ops[-1] as Dictionary).get("op", "")) == "marker")
	check("房主收到标记", got_mark, true)
	op = host.client.overlay_ops[-1] if not host.client.overlay_ops.is_empty() else {}
	check("标记归属席位 b", str(op.get("seat", "")), "b")
	check("标记花色由裁判定为 ♥", int(op.get("suit", -1)), 1)
	check("房主裁判侧已存标记", host.host.overlay_items.has("m_b_1"), true)
	check("客机本机不回显自己的标记", guest.client.overlay_ops.is_empty(), true)
	host.client.overlay_ops = []

	# 客机光标 -> 房主收到花色光标；不进入任何局面。
	var cr: Dictionary = guest.client.overlay("cursor",
		{"x": 0.25, "y": 0.75, "active": true})
	check("客机发送光标被接受", bool(cr.get("ok", false)), true)
	var got_cursor := await _until(func():
		return not host.client.overlay_ops.is_empty() \
			and str((host.client.overlay_ops[-1] as Dictionary).get("op", "")) == "cursor")
	check("房主收到光标", got_cursor, true)
	op = host.client.overlay_ops[-1] if not host.client.overlay_ops.is_empty() else {}
	check("光标带席位 b", str(op.get("seat", "")), "b")
	check("光标带花色 ♥", int(op.get("suit", -1)), 1)
	check("裁判侧记录 b 光标", host.host.overlay_cursors.has("b"), true)
	host.client.overlay_ops = []

	# 房主擦除客机标记 -> 双方状态同步删除。
	var er: Dictionary = host.client.overlay("erase", {"ids": ["m_b_1"]})
	check("房主发送擦除被接受", bool(er.get("ok", false)), true)
	var got_erase := await _until(func():
		return not guest.client.overlay_ops.is_empty() \
			and str((guest.client.overlay_ops[-1] as Dictionary).get("op", "")) == "erase")
	check("客机收到擦除", got_erase, true)
	op = guest.client.overlay_ops[-1] if not guest.client.overlay_ops.is_empty() else {}
	check("擦除消息带目标 id", op.get("ids", []), ["m_b_1"])
	check("裁判侧标记已删除", host.host.overlay_items.has("m_b_1"), false)
	check("另一条线仍在", host.host.overlay_items.has("s_a_1"), true)
	guest.client.overlay_ops = []

	# resync welcome 快照补发覆盖层，画笔不因补同步丢失。
	guest.client.request_resync()
	var got_snap := await _until(func():
		return bool(guest.client.overlay_snapshot_pending))
	check("resync 下发覆盖层快照", got_snap, true)
	var snap: Dictionary = guest.client.overlay_snapshot
	var snap_has := false
	for it in snap.get("items", []):
		if it is Dictionary and str((it as Dictionary).get("id", "")) == "s_a_1":
			snap_has = true
	check("快照保留已画线条", snap_has, true)
	for it in snap.get("items", []):
		if it is Dictionary and str((it as Dictionary).get("id", "")) == "s_a_1":
			check("快照保留线条颜色", int((it as Dictionary).get("color", -1)), 3)
			check("快照线条坐标打包", str((it as Dictionary).get("packed", "")) != ""
				and not (it as Dictionary).has("points"), true)

	# 标记 3 秒过期：快照带剩余 ttl，超时后裁判侧清掉。
	guest.client.overlay("marker", {"id": "m_b_ttl", "x": 0.3, "y": 0.3})
	await _drive(4)
	check("标记写入裁判侧", host.host.overlay_items.has("m_b_ttl"), true)
	var snap2: Dictionary = host.host._overlay_snapshot()
	var ttl_seen := -1
	for it in snap2.get("items", []):
		if it is Dictionary and str((it as Dictionary).get("id", "")) == "m_b_ttl":
			ttl_seen = int((it as Dictionary).get("ttl", -1))
	check("标记快照带剩余 ttl", ttl_seen > 0 and ttl_seen <= 3000, true)
	host.host._overlay_prune(Time.get_ticks_msec() + 3001)
	check("标记超时后裁判侧清除", host.host.overlay_items.has("m_b_ttl"), false)
	guest.client.overlay_snapshot_pending = false
	guest.client.overlay_ops = []

	# 全清：裁判侧清空并广播给其他席位。
	host.client.overlay("clear", {})
	var got_clear := await _until(func():
		return not guest.client.overlay_ops.is_empty() \
			and str((guest.client.overlay_ops[-1] as Dictionary).get("op", "")) == "clear")
	check("客机收到全清", got_clear, true)
	check("全清清空裁判侧覆盖层", host.host.overlay_items.is_empty(), true)
	guest.client.overlay_ops = []

	# 上限打满（256 条 × 256 点）后，打包快照仍远低于中继单条上限，welcome 不会因体积被丢。
	var stress: Array = []
	for si in 256:
		var pts: Array = []
		for pi in 256:
			pts.append(0.1 + 0.001 * pi)
			pts.append(0.2 + 0.002 * pi)
		stress.append(pts)
	for si in 256:
		host.host.overlay_items["st_%d" % si] = {"id": "st_%d" % si, "kind": "stroke",
			"seat": "b", "suit": 1, "color": 2, "points": stress[si]}
	var big_text := JSON.stringify(host.host._overlay_snapshot())
	check("满额笔画打包快照体积可控", big_text.length() < 600000, true)
	host.host.overlay_items = {}

	# 非法绘制负载被忽略，不断线、不新增覆盖层、也不推序号。
	guest.client.overlay("stroke", {"id": "bad", "points": [0.1, 0.2]})
	await _drive(4)
	check("非法线条被忽略", host.host.overlay_items.has("bad"), false)
	check("拒绝非法绘制不断线", guest.status, "ready")

	check("覆盖层操作不推进序号", int(host.session.seq), seq0)
	check("覆盖层操作不改 GameState",
		JSON.stringify(host.host.session.state._capture_state()), state_before)
	_finish()


func _finish() -> void:
	if guest != null:
		guest.stop()
		guest = null
	if host != null:
		host.stop()
		host = null


func _test_board_overlay() -> void:
	var app = load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	await process_frame
	var b = app.board
	check("覆盖层独立静态子层", b._overlay_static_layer != null, true)
	check("覆盖层独立动态子层", b._overlay_dynamic_layer != null, true)
	check("覆盖层动态子层不拦鼠标",
		b._overlay_dynamic_layer.mouse_filter if b._overlay_dynamic_layer != null else -1,
		Control.MOUSE_FILTER_IGNORE)
	var at: Vector2 = b.size * 0.5
	var hx_probe: String = b.pick_hex(at)
	if hx_probe == "":
		for raw in b.state.hexes.keys():
			var h: Dictionary = b.state.hexes[raw]
			var c: Vector2 = b.map_to_screen(Vector2(float(h["cx"]), float(h["cy"])))
			if Rect2(Vector2.ZERO, b.size).has_point(c) and b.pick_hex(c) != "":
				at = c
				hx_probe = str(raw)
				break
	check("盘面中心有可点格", hx_probe != "", true)
	var clicks := [0]
	b.hex_clicked.connect(func(_hx): clicks[0] += 1)
	var actions: Array = []
	b.overlay_action.connect(func(op: String, payload: Dictionary):
		actions.append({"op": op, "payload": payload.duplicate(true)}))
	b.overlay_items.clear()
	b.overlay_cursors.clear()
	var sel_before: String = b.selected_hex
	b.set_overlay_context(true, 2, "a")

	# 画笔模式：按住拖动画线，不触发选格；颜色可改。
	b.set_overlay_paint_color(3)
	check("画笔颜色可改", b.overlay_paint_color, 3)
	b.set_overlay_tool("paint")
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = at
	b._gui_input(press)
	for k in range(1, 5):
		var motion := InputEventMouseMotion.new()
		motion.position = at + Vector2(12.0 * k, 5.0 * k)
		b._gui_input(motion)
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	release.position = at + Vector2(48.0, 20.0)
	b._gui_input(release)
	check("画笔生成一条线", b.overlay_items.size(), 1)
	check("画笔发出 stroke 动作",
		str((actions[-1] as Dictionary).get("op", "")) if not actions.is_empty() else "", "stroke")
	check("画笔模式点击不触发选格", clicks[0], 0)
	check("画笔不影响已有选中格", b.selected_hex, sel_before)
	check("线条携带所选颜色", int((b.overlay_items[0] as Dictionary).get("color", -1)), 3)
	check("stroke 动作携带所选颜色",
		int(((actions[-1] as Dictionary).get("payload", {}) as Dictionary).get("color", -1)), 3)

	# 标记模式：点一下放一枚标记。
	b.set_overlay_tool("mark")
	actions.clear()
	var mpos := at + Vector2(70.0, -30.0)
	var mp := InputEventMouseButton.new()
	mp.button_index = MOUSE_BUTTON_LEFT
	mp.pressed = true
	mp.position = mpos
	b._gui_input(mp)
	var mr := InputEventMouseButton.new()
	mr.button_index = MOUSE_BUTTON_LEFT
	mr.pressed = false
	mr.position = mpos
	b._gui_input(mr)
	check("标记生成第二项", b.overlay_items.size(), 2)
	check("标记发出 marker 动作",
		str((actions[-1] as Dictionary).get("op", "")) if not actions.is_empty() else "", "marker")
	var marker_item: Dictionary = b.overlay_items[-1]
	check("标记类型为 marker", str(marker_item.get("kind", "")), "marker")
	check("标记使用本席花色 ♣", int(marker_item.get("suit", -1)), 2)
	check("标记带 3 秒到期时间", int(marker_item.get("expires", 0)) > Time.get_ticks_msec(), true)

	# 擦除模式：点标记擦掉标记，点线条擦掉线条。
	b.set_overlay_tool("erase")
	actions.clear()
	var epos: Vector2 = b._overlay_screen(float(marker_item["x"]), float(marker_item["y"]))
	var ep := InputEventMouseButton.new()
	ep.button_index = MOUSE_BUTTON_LEFT
	ep.pressed = true
	ep.position = epos
	b._gui_input(ep)
	var er := InputEventMouseButton.new()
	er.button_index = MOUSE_BUTTON_LEFT
	er.pressed = false
	er.position = epos
	b._gui_input(er)
	check("擦除删掉标记", b.overlay_items.size(), 1)
	check("擦除发出 erase 动作",
		str((actions[-1] as Dictionary).get("op", "")) if not actions.is_empty() else "", "erase")
	var stroke_item: Dictionary = b.overlay_items[0]
	var flat: Array = stroke_item.get("points", [])
	var spos: Vector2 = b._overlay_screen(float(flat[0]), float(flat[1]))
	var sp := InputEventMouseButton.new()
	sp.button_index = MOUSE_BUTTON_LEFT
	sp.pressed = true
	sp.position = spos
	b._gui_input(sp)
	var sr := InputEventMouseButton.new()
	sr.button_index = MOUSE_BUTTON_LEFT
	sr.pressed = false
	sr.position = spos
	b._gui_input(sr)
	check("擦除删掉线条", b.overlay_items.size(), 0)

	# 退出画笔模式后照常选格（证明拦截只在工具模式内）。
	b.set_overlay_tool("")
	clicks[0] = 0
	var np := InputEventMouseButton.new()
	np.button_index = MOUSE_BUTTON_LEFT
	np.pressed = true
	np.position = at
	b._gui_input(np)
	var nr := InputEventMouseButton.new()
	nr.button_index = MOUSE_BUTTON_LEFT
	nr.pressed = false
	nr.position = at
	b._gui_input(nr)
	check("退出画笔后恢复选格", clicks[0], 1)

	# 远端覆盖层应用：快照、光标、擦除与光标隐藏。
	b.apply_overlay_snapshot({
		"items": [{"id": "r1", "kind": "marker", "seat": "b", "suit": 1, "x": 0.5, "y": 0.5}],
		"cursors": {"b": {"x": 0.2, "y": 0.3, "suit": 1, "active": true}},
	})
	check("远端快照恢复标记", b.overlay_items.size(), 1)
	check("远端快照恢复光标", b.overlay_cursors.has("b"), true)
	b.apply_overlay_op("cursor", {"seat": "b", "x": 0.4, "y": 0.4, "suit": 1, "active": false})
	check("光标隐藏后移除", b.overlay_cursors.has("b"), false)
	b.apply_overlay_op("erase", {"ids": ["r1"]})
	check("远端擦除生效", b.overlay_items.size(), 0)
	b.apply_overlay_op("marker", {"id": "r2", "kind": "marker", "seat": "b", "suit": 1,
		"x": 0.4, "y": 0.4, "ttl": 2500})
	check("远端标记按 ttl 登记", b.overlay_items.size(), 1)
	check("标记未到期仍在", b._overlay_prune_items(Time.get_ticks_msec() + 100), false)
	check("标记到期后清除", b._overlay_prune_items(Time.get_ticks_msec() + 3001), true)
	check("到期标记已移除", b.overlay_items.size(), 0)

	# 橡皮擦大块清除：半径内的多条线/标记一次擦掉。
	b.overlay_items.clear()
	actions.clear()
	b.apply_overlay_op("marker", {"id": "e1", "kind": "marker", "seat": "b", "suit": 1, "x": 0.5, "y": 0.5, "ttl": 3000})
	b.apply_overlay_op("marker", {"id": "e2", "kind": "marker", "seat": "b", "suit": 1, "x": 0.5, "y": 0.5, "ttl": 3000})
	b.apply_overlay_op("stroke", {"id": "e3", "kind": "stroke", "seat": "b", "suit": 1, "points": [0.49, 0.5, 0.51, 0.5]})
	var ecenter: Vector2 = b._overlay_screen(0.5, 0.5)
	b.set_overlay_tool("erase")
	b._overlay_erase_at(ecenter)
	check("橡皮擦一次清掉半径内全部", b.overlay_items.size(), 0)
	var erase_payload: Dictionary = {}
	if not actions.is_empty() and str((actions[-1] as Dictionary).get("op", "")) == "erase":
		erase_payload = (actions[-1] as Dictionary).get("payload", {})
	check("橡皮擦批量发出 id", (erase_payload.get("ids", []) as Array).size(), 3)

	# 可调大小：小半径只擦附近条目，大半径成片清除，数值有上下限。
	b.set_overlay_erase_radius(999.0)
	check("擦除半径上限", int(b.overlay_erase_radius), 96)
	b.set_overlay_erase_radius(1.0)
	check("擦除半径下限", int(b.overlay_erase_radius), 8)
	actions.clear()
	b.overlay_items.clear()
	b.apply_overlay_op("marker", {"id": "z1", "kind": "marker", "seat": "b", "suit": 1, "x": 0.5, "y": 0.5, "ttl": 3000})
	b.apply_overlay_op("marker", {"id": "z2", "kind": "marker", "seat": "b", "suit": 1, "x": 0.5, "y": 0.5, "ttl": 3000})
	b.apply_overlay_op("stroke", {"id": "z3", "kind": "stroke", "seat": "b", "suit": 1, "points": [0.1, 0.1, 0.11, 0.1]})
	b.set_overlay_erase_radius(8.0)
	b._overlay_erase_at(ecenter)
	check("小半径只擦附近条目", b.overlay_items.size(), 1)
	check("远处线条未被擦", str((b.overlay_items[0] as Dictionary).get("id", "")), "z3")
	b.set_overlay_erase_radius(96.0)
	b._overlay_erase_at(b._overlay_screen(0.105, 0.1))
	check("大半径扫掉远处线条", b.overlay_items.size(), 0)
	b.set_overlay_erase_radius(46.0)

	# 橡皮在界外不擦除，也不留下残留圆盘位置。
	b.apply_overlay_op("marker", {"id": "oob", "kind": "marker", "seat": "b", "suit": 1, "x": 0.5, "y": 0.5, "ttl": 3000})
	b.set_overlay_tool("erase")
	b._overlay_erase_at(Vector2(-500.0, -500.0))
	check("界外擦除不删条目", b.overlay_items.size(), 1)
	check("界外擦除不残留圆盘", b._overlay_erase_pos.x < 0.0, true)
	b.overlay_clear_all()

	# 全清：清空本机并发出 clear 动作。
	actions.clear()
	b.apply_overlay_op("marker", {"id": "e4", "kind": "marker", "seat": "b", "suit": 1, "x": 0.5, "y": 0.5})
	b.apply_overlay_op("stroke", {"id": "e5", "kind": "stroke", "seat": "b", "suit": 1, "points": [0.1, 0.1, 0.2, 0.2]})
	b.overlay_clear_all()
	check("全清清空本机", b.overlay_items.size(), 0)
	check("全清发出 clear 动作", str((actions[-1] as Dictionary).get("op", "")) if not actions.is_empty() else "", "clear")
	b.set_overlay_tool("")
	app.queue_free()
	await process_frame
