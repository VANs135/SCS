extends SceneTree

## ROS 1.6b 反应窗的真实双盘面 UI 回归（同进程拉起房主/客机两个 Main）：
## 苏军点目标选炮并按“确认炮击”只宣布不结算 → 德军看到待结算横幅并可点空军栏
## 插入（即使苏军自己还有空袭余额）→ 德军插入期间苏军炮击窗锁定为“等待对手空袭结束”
## → 德军结束后苏军面板恢复“结算炮击”→ 点结算才掷骰清空。
##
## 运行：godot --headless --path . --script tests/test_net_rostov_barrage_window_ui.gd

const Direct = preload("res://scripts/net/direct_match.gd")
const HexGridScript = preload("res://scripts/core/hexgrid.gd")
const GAME_SCENE = preload("res://main.tscn")

var fails := 0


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


func _pump(host, guest, frames: int = 20) -> void:
	for i in frames:
		host.poll()
		guest.poll()
		await process_frame


func _wait_until(host, guest, pred: Callable, max_frames: int = 240) -> bool:
	for i in max_frames:
		host.poll()
		guest.poll()
		if bool(pred.call()):
			return true
		await process_frame
	return bool(pred.call())


func _fire_button(app) -> Button:
	for b in app.panel.find_children("*", "Button", true, false):
		if str(b.name) == "炮击按钮":
			return b
	return null


func _unit_row_by_name(app, name: String) -> PanelContainer:
	for n in app.panel.find_children("行", "PanelContainer", true, false):
		if n.is_visible_in_tree() and str(n.tooltip_text) == name \
				and (n as Control).size.x >= 40:
			return n
	return null


func _place_axis_adjacent(state) -> String:
	var gun := ""
	for raw in state.unit_state:
		var uid := str(raw)
		if state.is_alive(uid) and state.unit_side(uid) == "soviet" \
				and state.effective_barrage(uid) > 0:
			gun = uid
			break
	var axis_uid := ""
	for raw in state.unit_state:
		var uid := str(raw)
		if state.is_alive(uid) and state.unit_side(uid) == "axis":
			axis_uid = uid
			break
	if gun == "" or axis_uid == "":
		return ""
	var gun_hx := str(state.unit_state[gun].get("hex", ""))
	var all_hexes: Array = state.hexes.keys() if state.hexes is Dictionary else []
	for raw in all_hexes:
		var hx := str(raw)
		if HexGridScript.distance(gun_hx, hx) == 1:
			state.unit_state[axis_uid]["hex"] = hx
			state.drop_zoc_cache()
			if not state.barrage_targets(gun).is_empty():
				return gun
	return ""


func _run() -> void:
	var made: Dictionary = Direct.create_host("rostov-41", "2.2", 2029,
		{"a": "soviet", "b": "axis"}, 0, "a", "user://net_rostov_barrage_ui_test", "")
	check("房主开局", bool(made.get("ok", false)), true)
	if not bool(made.get("ok", false)):
		quit(1)
		return
	var host = made["host"]
	var st = host.session.state
	st.setup_active = false
	st.active_side = "soviet"
	st.phase = GameState.Phase.BARRAGE
	st.begin_phase()
	_place_axis_adjacent(st)
	# 苏军自己也有空袭余额，验证顶栏入口不会被行动方空袭占用。
	st.barrage.air_available["soviet"] = 2
	st.barrage.air_used["soviet"] = 0
	st.barrage.air_used_key = ""
	st.barrage.air_available["axis"] = 2
	st.barrage.air_used["axis"] = 0
	var gun := ""
	var target := ""
	for raw in st.unit_state:
		if st.unit_side(str(raw)) != "soviet":
			continue
		var bt: Array = st.barrage_targets(str(raw))
		if not bt.is_empty():
			gun = str(raw)
			target = str(bt[0])
			break
	check("找到苏军可炮击的炮与目标", gun != "" and target != "", true)
	if gun == "" or target == "":
		host.stop()
		quit(1)
		return
	# 房主本地客户端投影也同步到准备后的局面；客机加入时直接读该视图。
	host.client.view = host.session.view_for("a")
	host.client.seq = host.session.seq
	var guest_res: Dictionary = Direct.join_text(host.invite_text("b", "127.0.0.1"))
	check("客机邀请可解析", bool(guest_res.get("ok", false)), true)
	if not bool(guest_res.get("ok", false)):
		host.stop()
		quit(1)
		return
	var guest = guest_res["guest"]
	for i in 300:
		host.poll()
		guest.poll()
		await process_frame
		if guest.status == "ready" and host.host.is_seat_online("b"):
			break
	check("客机入席", guest.status, "ready")

	var host_app = GAME_SCENE.instantiate()
	host_app.name = "HostApp"
	host_app.net_host = host
	host_app.game_mode = "NET"
	host_app.work_id = "rostov-41"
	host_app.scenario_id = "2.2"
	root.add_child(host_app)
	var guest_app = GAME_SCENE.instantiate()
	guest_app.name = "GuestApp"
	guest_app.net_guest = guest
	guest_app.game_mode = "NET"
	guest_app.work_id = "rostov-41"
	guest_app.scenario_id = "2.2"
	root.add_child(guest_app)
	for i in 8:
		await process_frame
		host_app._net_poll()
		guest_app._net_poll()
	check("房主固定苏军席", host_app.local_side, "soviet")
	check("客机固定德军席", guest_app.local_side, "axis")
	check("罗斯托夫进入两段炮击模式", host_app._net_barrage_window(), true)

	# 1) 苏军打开炮击窗，点炮兵行并点“确认炮击”：只发 barrage_begin。
	root.move_child(host_app, -1)
	await process_frame
	host_app._select_barrage_target(target)
	await process_frame
	host_app.panel.move_to_front()
	await process_frame
	var row := _unit_row_by_name(host_app, host_app.state.unit_name(gun))
	check("苏军炮击候选行存在", row != null, true)
	if row != null:
		await _click(row)
	var fire := _fire_button(host_app)
	check("宣布前按钮为确认炮击", fire != null and str(fire.text).contains("确认炮击"), true)
	var seq_before_begin := int(host.session.seq)
	if fire != null:
		await _click(fire)
	await _pump(host, guest, 8)
	check("确认炮击只推进一次命令", int(host.session.seq), seq_before_begin + 1)
	check("裁判记录待结算炮击", str(host.session.pending_barrage.get("target", "")), target)
	check("宣布后尚未掷骰", int(host.session.state.barrage.counts.get(target, 0)), 0)

	# 2) 苏军面板进入待结算锁定，结束阶段被禁用；德军看到横幅且空军栏可点。
	check("苏军同步待结算炮击", host_app._net_pending_barrage_mine(), true)
	check("苏军面板为待结算态", host_app.panel.barrage_pending, true)
	fire = _fire_button(host_app)
	check("苏军按钮变结算炮击", fire != null and str(fire.text) == "结算炮击 →"
		and not fire.disabled, true)
	check("苏军结束阶段按钮禁用", host_app.end_button.disabled, true)
	var seq_lock := int(host.session.seq)
	host_app._on_action("end")
	await _pump(host, guest, 4)
	check("待结算时点结束阶段不发命令", int(host.session.seq), seq_lock)

	check("德军同步待结算炮击", not guest_app._net_pending_barrage.is_empty(), true)
	check("德军席位不是待结算方", guest_app._net_pending_barrage_mine(), false)
	check("德军不弹苏军炮击面板", guest_app.barrage_target == ""
		and guest_app.panel.barrage_target == "" and not guest_app.panel.barrage_pending, true)
	check("德军看到待结算横幅", guest_app.mode_banner.visible, true)
	check("横幅提示对方已宣布炮击",
		str(guest_app.mode_banner_label.text).contains("已宣布炮击"), true)
	check("德军空军栏归属德军", guest_app._air_side(), "axis")
	check("苏军有空袭余额也不占德军插入入口", guest_app._air_chip_clickable, true)
	check("德军空军栏提示可插入空袭",
		str(guest_app.air_chip.tooltip_text).contains("插入空袭"), true)

	# 3) 德军点空军栏：立刻进入插入态；苏军面板锁成等待对手空袭结束。
	root.move_child(guest_app, -1)
	await process_frame
	await _click(guest_app.air_chip)
	var entered := await _wait_until(host, guest,
		func(): return not host.session.interrupt.is_empty() and guest_app._air_mode)
	check("德军点空军栏建立插入态", entered, true)
	check("插入态由德军发起", str(host.session.interrupt.get("side", "")), "axis")
	check("德军插入空袭可点目标", not guest_app._air_targets.is_empty(), true)
	check("德军插入后可点苏军炮兵所在格",
		guest_app._air_targets.has(str(host.session.state.unit_state[gun].get("hex", ""))), true)
	await host_app._net_poll()
	host_app._refresh()
	check("苏军被插入锁住", host_app._net_interrupt_blocks(), true)
	check("苏军炮击面板锁为等待对手", host_app.panel.barrage_pending_locked, true)
	fire = _fire_button(host_app)
	check("插入期间苏军不能点结算", fire != null and fire.disabled
		and str(fire.text).contains("等待对手空袭结束"), true)
	check("插入期间苏军结束阶段禁用", host_app.end_button.disabled, true)
	check("苏军待结算炮击未丢", str(host.session.pending_barrage.get("target", "")), target)

	# 4) 德军点结束放弃插入：回到原行动方，待结算炮击仍在，苏军面板恢复可结算。
	root.move_child(guest_app, -1)
	await process_frame
	await _click(guest_app.end_button)
	var released := await _wait_until(host, guest,
		func(): return host.session.interrupt.is_empty() and not guest_app._air_mode)
	check("德军放弃剩余空袭并交还行动权", released, true)
	await host_app._net_poll()
	host_app._refresh()
	check("插入结束后待结算炮击仍在", str(host.session.pending_barrage.get("target", "")), target)
	check("苏军炮击面板解除锁定", host_app.panel.barrage_pending_locked, false)
	fire = _fire_button(host_app)
	check("苏军按钮恢复结算炮击", fire != null and not fire.disabled, true)
	check("德军横幅恢复待结算提示", guest_app.mode_banner.visible, true)
	check("德军插入结束后横幅不再显示空袭", guest_app._air_mode, false)

	# 5) 苏军点“结算炮击”才真正掷骰并清空待结算。
	root.move_child(host_app, -1)
	await process_frame
	fire = _fire_button(host_app)
	var seq_resolve := int(host.session.seq)
	if fire != null:
		await _click(fire)
	var resolved := await _wait_until(host, guest,
		func(): return host.session.pending_barrage.is_empty() and int(host.session.seq) > seq_resolve)
	check("苏军点结算后清空待结算", resolved, true)
	await _pump(host, guest, 6)
	check("结算后待结算视图清空", host_app._net_pending_barrage.is_empty(), true)
	check("德军待结算视图同步清空", guest_app._net_pending_barrage.is_empty(), true)
	check("结算后德军横幅消失", guest_app.mode_banner.visible, false)
	check("苏军炮击面板清空", host_app.barrage_target, "")

	root.remove_child(host_app)
	root.remove_child(guest_app)
	host_app.queue_free()
	guest_app.queue_free()
	host.stop()
	guest.stop()
	print("FAILS ", fails)
	quit(1 if fails > 0 else 0)


func _init() -> void:
	call_deferred("_run")