extends SceneTree

## 玩家回合开始的天气/昼夜/时段变化信息框：
## - ROS 天气变化、FJ 昼夜变化、INS 时段变化会弹；AFB 无此类变化不弹；
## - 同一玩家回合只弹一次，点「知道了」收起，未变化不重复弹；
## - SOLO 双方各自的回合开始都弹；PVP 两个玩家各自在本方回合开始看到；
## - PVE 人类方若后手，天气在 AI 先手回合开始就变了，仍要等人类方回合开始时提醒。

const SessionScript = preload("res://scripts/net/match_session.gd")


class FakeClient:
	extends RefCounted
	var seq := 1
	var last_error := ""
	var seat := "b"
	var side := ""
	var view: Dictionary = {}
	var decision: Dictionary = {}

	func poll() -> void:
		pass


class FakeGuest:
	extends RefCounted
	var status := "ready"
	var seat := "b"
	var client = FakeClient.new()
	var answers: Array = []
	var submits: Array = []

	func poll() -> void:
		pass

	func submit(_kind: String, _payload: Dictionary) -> Dictionary:
		return {"ok": true}

	func answer(_kind: String, _choice: Dictionary) -> Dictionary:
		return {"ok": true}


var fails := 0
var pass_n := 0


func check(label: String, got, want) -> void:
	if got == want:
		pass_n += 1
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _open_solo(work: String, scenario: String) -> Node:
	var app = load("res://main.tscn").instantiate()
	app.work_id = work
	app.scenario_id = scenario
	app.game_mode = "SOLO"
	root.add_child(app)
	await process_frame
	await process_frame
	if app.state != null:
		app.state.setup_active = false
		app.state.dz_active = false
		app.state.phase = GameState.Phase.MOVEMENT
		# 清掉进盘时的基线，按测试自己的回合序列重新记。
		app._turn_notice_seen.clear()
		app._hide_turn_notice()
		app._refresh()
	return app


func _place(app, turn: int, weather: String, side: String) -> void:
	app.state.turn = turn
	app.state.weather = weather
	app.state.active_side = side
	app.state.phase = GameState.Phase.MOVEMENT
	app._refresh()


func _test_ros() -> void:
	var app = await _open_solo("rostov-41", "2.1")
	check("ROS 载入", app.state != null, true)
	if app.state == null:
		return
	var s = app.state
	var side_a := str(s.first_side)
	var side_b := str(s.other_side(side_a))
	check("ROS 第 1 回合开局不弹", app.turn_notice.visible, false)
	# 先给后手方记下第 1 回合晴天的基线。
	_place(app, 1, "clear", side_b)
	check("ROS 后手方第 1 回合不弹", app.turn_notice.visible, false)
	_place(app, 1, "clear", side_a)
	check("ROS 同一回合再刷新不弹", app.turn_notice.visible, false)
	# 第 4 回合掷成泥泞：先手方回合开始弹一次。
	_place(app, 4, "mud", side_a)
	check("ROS 先手方第 4 回合天气变化弹框", app.turn_notice.visible, true)
	check("ROS 标题写回合与天气变化", app.turn_notice_title.text.contains("第 4 回合")
		and app.turn_notice_title.text.contains("天气变化"), true)
	check("ROS 显示晴到泥泞", app.turn_notice_change.text.contains("晴 → 泥泞"), true)
	check("ROS 显示本方回合开始", app.turn_notice_change.text.contains(s.side_name(side_a) + "回合开始"), true)
	check("ROS 泥泞说明行", str(app.turn_notice_body.text).contains("摩托化部队攻防"), true)
	check("ROS 确认按钮", app.turn_notice_ok.text == "知道了", true)
	app.turn_notice_ok.pressed.emit()
	check("ROS 点知道了关闭", app.turn_notice.visible, false)
	# 同一玩家回合内刷新阶段不重复弹。
	s.phase = GameState.Phase.COMBAT
	app._refresh()
	check("ROS 同回合换阶段不重弹", app.turn_notice.visible, false)
	# 后手方同回合稍后开始自己的玩家回合，也要看到这次变化。
	_place(app, 4, "mud", side_b)
	check("ROS 后手方同回合天气变化也弹框", app.turn_notice.visible, true)
	check("ROS 后手方提示是自己的回合", app.turn_notice_change.text.contains(s.side_name(side_b) + "回合开始"), true)
	check("ROS 后手方仍是晴到泥泞", app.turn_notice_change.text.contains("晴 → 泥泞"), true)
	app._hide_turn_notice()
	# 下一回合天气没变就不弹。
	_place(app, 5, "mud", side_a)
	check("ROS 天气维持泥泞不弹", app.turn_notice.visible, false)
	_place(app, 5, "mud", side_b)
	check("ROS 后手方天气维持也不弹", app.turn_notice.visible, false)
	# 再变一次仍会弹（泥泞到严寒）。
	_place(app, 8, "freeze", side_a)
	check("ROS 泥泞转严寒弹框", app.turn_notice.visible, true)
	check("ROS 泥泞到严寒文案", app.turn_notice_change.text.contains("泥泞 → 严寒"), true)
	check("ROS 严寒说明行", str(app.turn_notice_body.text).contains("大河封冻"), true)
	# 游戏结束/通用消息框出现时，回合信息框让位。
	app._show_message("测试消息", "占位")
	check("ROS 通用消息框盖住回合提示", app.turn_notice.visible, false and app.dialog.visible)
	app.queue_free()
	await process_frame


func _test_fj() -> void:
	var app = await _open_solo("fallschirmjaeger", "5.2")
	check("FJ 载入", app.state != null, true)
	if app.state == null:
		return
	var s = app.state
	var side_a := str(s.first_side)
	var side_b := str(s.other_side(side_a))
	# 第 4 回合仍是昼间：双方不弹。
	_place(app, 4, str(s.weather), side_a)
	_place(app, 4, str(s.weather), side_b)
	check("FJ 第 4 回合昼间不弹", app.turn_notice.visible, false)
	# 用真实的换手推进到第 5 回合（夜间）。
	s.active_side = side_b
	s._end_player_turn()
	check("FJ 真实换回合到第 5 回合", int(s.turn), 5)
	app._refresh()
	check("FJ 第 5 回合夜间弹框", app.turn_notice.visible, true)
	check("FJ 标题是昼夜变化", app.turn_notice_title.text.contains("昼夜变化"), true)
	check("FJ 显示昼到夜", app.turn_notice_change.text.contains("昼间 → 夜间"), true)
	check("FJ 夜间停飞说明", str(app.turn_notice_body.text).contains("夜间停飞"), true)
	app.turn_notice_ok.pressed.emit()
	# 后手方同回合开始也弹。
	_place(app, 5, str(s.weather), side_b)
	check("FJ 后手方第 5 回合夜间也弹", app.turn_notice.visible, true)
	app._hide_turn_notice()
	# 第 6 回合回到昼间。
	s.active_side = side_b
	s._end_player_turn()
	check("FJ 真实换回合到第 6 回合", int(s.turn), 6)
	app._refresh()
	check("FJ 第 6 回合昼间恢复弹框", app.turn_notice.visible, true)
	check("FJ 显示夜到昼", app.turn_notice_change.text.contains("夜间 → 昼间"), true)
	check("FJ 昼间说明恢复空中活动", str(app.turn_notice_body.text).contains("按正常规则执行"), true)
	app.queue_free()
	await process_frame


func _test_ins() -> void:
	var app = await _open_solo("it-never-snows", "5.1")
	check("INS 载入", app.state != null, true)
	if app.state == null:
		return
	var s = app.state
	var side_a := str(s.first_side)
	var side_b := str(s.other_side(side_a))
	check("INS 第 1 回合首日不弹", app.turn_notice.visible, false)
	# 后手方第 1 回合也先走一遍，记下首日基线。
	_place(app, 1, str(s.weather), side_b)
	check("INS 后手方第 1 回合首日不弹", app.turn_notice.visible, false)
	# 真实换回合：第 1 回合后手结束→第 2 回合上午。
	s.active_side = side_b
	s._end_player_turn()
	check("INS 真实换回合到第 2 回合", int(s.turn), 2)
	app._refresh()
	check("INS 第 2 回合上午弹框", app.turn_notice.visible, true)
	check("INS 标题是时段变化", app.turn_notice_title.text.contains("时段变化"), true)
	check("INS 显示首日到上午", app.turn_notice_change.text.contains("首日 → 上午"), true)
	check("INS 上午空投可用说明", str(app.turn_notice_body.text).contains("上午回合：空投可用"), true)
	app._hide_turn_notice()
	_place(app, 2, str(s.weather), side_b)
	check("INS 后手方第 2 回合上午也弹", app.turn_notice.visible, true)
	app._hide_turn_notice()
	# 第 3 回合下午。
	s.active_side = side_b
	s._end_player_turn()
	check("INS 真实换回合到第 3 回合", int(s.turn), 3)
	app._refresh()
	check("INS 第 3 回合下午弹框", app.turn_notice.visible, true)
	check("INS 显示上午到下午", app.turn_notice_change.text.contains("上午 → 下午"), true)
	check("INS 下午无空投说明", str(app.turn_notice_body.text).contains("下午回合：无空投"), true)
	app.queue_free()
	await process_frame


func _test_afb() -> void:
	var app = await _open_solo("autumn-for-barbarossa", "5.0")
	check("AFB 载入", app.state != null, true)
	if app.state == null:
		return
	var s = app.state
	var side_a := str(s.active_side)
	check("AFB 状态键固定为 6日", str(s.profile.turn_start_status_key(s)), "6日")
	_place(app, int(s.turn) + 1, str(s.weather), side_a)
	check("AFB 换回合不弹天气框", app.turn_notice.visible, false)
	check("AFB 确实进了下一回合", int(s.turn) > 1, true)
	app.queue_free()
	await process_frame


func _test_pve_second() -> void:
	var app = await _open_solo("rostov-41", "2.1")
	check("PVE 载入", app.state != null, true)
	if app.state == null:
		return
	var s = app.state
	var ai_side := str(s.first_side)
	var human_side := str(s.other_side(ai_side))
	app.game_mode = "PVE"
	app.player_side = human_side
	app._turn_notice_seen.clear()
	app._hide_turn_notice()
	# 人类方第 3 回合基线（晴天）由自己回合开始记录。
	_place(app, 3, "clear", human_side)
	check("PVE 人类方第 3 回合无变化不弹", app.turn_notice.visible, false)
	# 第 4 回合由 AI 先手开始，天气转泥泞：人类不应被对面的回合弹窗打扰。
	_place(app, 4, "mud", ai_side)
	check("PVE AI 先手回合不向人类弹天气框", app.turn_notice.visible, false)
	# 轮到人类方自己回合开始才弹。
	_place(app, 4, "mud", human_side)
	check("PVE 人类方回合开始补弹天气变化", app.turn_notice.visible, true)
	check("PVE 弹窗指向人类方回合", app.turn_notice_change.text.contains(s.side_name(human_side) + "回合开始"), true)
	check("PVE 仍显示晴到泥泞", app.turn_notice_change.text.contains("晴 → 泥泞"), true)
	app.queue_free()
	await process_frame


func _make_net_app(work: String, scenario: String, session, seat: String) -> Dictionary:
	var app = load("res://main.tscn").instantiate()
	var fake := FakeGuest.new()
	fake.seat = seat
	fake.client.seat = seat
	fake.client.side = str(session.seat_side(seat))
	fake.client.view = session.view_for(seat)
	fake.client.seq = 1
	app.work_id = work
	app.scenario_id = scenario
	app.game_mode = "NET"
	app.net_guest = fake
	root.add_child(app)
	await process_frame
	await process_frame
	return {"app": app, "fake": fake}


func _push_view(bundle: Dictionary, session, seat: String) -> void:
	var fake: FakeGuest = bundle["fake"]
	fake.client.seq += 1
	fake.client.view = session.view_for(seat)
	bundle["app"]._net_poll()


func _test_pvp_both_players() -> void:
	var st := GameState.new()
	check("PVP ROS 2.1 载入", st.load_work("rostov-41", "2.1", 2101), true)
	var sides: Array = st.profile.side_ids()
	var seats := {"a": str(sides[0]), "b": str(sides[1])}
	var session = SessionScript.new()
	var started: Dictionary = session.setup_new(st, seats, null, "rostov-41", "2.1")
	check("PVP ROS 联机开局", bool(started.get("ok", false)), true)
	if not bool(started.get("ok", false)):
		return
	var side_a := str(seats["a"])
	var side_b := str(seats["b"])
	session.state.setup_active = false
	session.state.dz_active = false
	session.state.turn = 3
	session.state.weather = "clear"
	session.state.active_side = side_a
	session.state.phase = GameState.Phase.MOVEMENT

	var a := await _make_net_app("rostov-41", "2.1", session, "a")
	var b := await _make_net_app("rostov-41", "2.1", session, "b")
	var app_a = a["app"]
	var app_b = b["app"]
	check("PVP 客机 A 载入", app_a.state != null and app_a.local_side == side_a, true)
	check("PVP 客机 B 载入", app_b.state != null and app_b.local_side == side_b, true)
	app_a._hide_turn_notice()
	app_b._hide_turn_notice()
	# 第 3 回合后手方 B 先开始，记下晴天基线。
	_push_view(a, session, "a")
	_push_view(b, session, "b")
	session.state.active_side = side_b
	_push_view(a, session, "a")
	_push_view(b, session, "b")
	check("PVP 第 3 回合 B 方基线不弹", app_b.turn_notice.visible, false)
	# 第 4 回合天气转泥泞，A 先手开始：A 玩家看到，B 玩家此时不被打扰。
	session.state.turn = 4
	session.state.weather = "mud"
	session.state.active_side = side_a
	_push_view(a, session, "a")
	_push_view(b, session, "b")
	check("PVP 第 4 回合 A 玩家先手看到天气框", app_a.turn_notice.visible, true)
	check("PVP A 看到晴到泥泞", app_a.turn_notice_change.text.contains("晴 → 泥泞"), true)
	check("PVP B 玩家在对方回合不弹", app_b.turn_notice.visible, false)
	app_a.turn_notice_ok.pressed.emit()
	check("PVP A 关闭自己的天气框", app_a.turn_notice.visible, false)
	# 轮到 B 回合开始：B 玩家也看到这次变化。
	session.state.active_side = side_b
	_push_view(a, session, "a")
	_push_view(b, session, "b")
	check("PVP 第 4 回合 B 玩家回合开始也看到天气框", app_b.turn_notice.visible, true)
	check("PVP B 看到晴到泥泞", app_b.turn_notice_change.text.contains("晴 → 泥泞"), true)
	check("PVP B 弹窗写的是 B 的回合", app_b.turn_notice_change.text.contains(app_b.state.side_name(side_b) + "回合开始"), true)
	check("PVP A 在对方回合不重复弹", app_a.turn_notice.visible, false)
	app_b.turn_notice_ok.pressed.emit()
	# 重复同步同一局面不重弹。
	_push_view(b, session, "b")
	check("PVP B 同一回合重复同步不重弹", app_b.turn_notice.visible, false)
	# 第 5 回合天气仍泥泞：双方都不弹。
	session.state.turn = 5
	session.state.active_side = side_a
	_push_view(a, session, "a")
	_push_view(b, session, "b")
	check("PVP 第 5 回合天气未变 A 不弹", app_a.turn_notice.visible, false)
	session.state.active_side = side_b
	_push_view(a, session, "a")
	_push_view(b, session, "b")
	check("PVP 第 5 回合天气未变 B 不弹", app_b.turn_notice.visible, false)
	app_a.queue_free()
	app_b.queue_free()
	await process_frame


func _test_no_overlap_with_combat_card() -> void:
	var old_size := root.size
	root.size = Vector2i(896, 414)
	var app = await _open_solo("fallschirmjaeger", "5.2")
	if app.state == null:
		root.size = old_size
		return
	app._show_combat_card("战斗", {
		"attack": 12.0, "defense": 4.0, "shift": 0, "column": 1,
		"roll": 7, "modifier": 0, "result": "A1D1", "odds": "3:1",
		"alternate": true})
	await process_frame
	app._show_turn_notice({"title": "昼夜变化", "from": "昼间", "to": "夜间"})
	await process_frame
	await process_frame
	var nr: Rect2 = app.turn_notice.get_global_rect()
	var rr: Rect2 = app.result_card.get_global_rect()
	check("战斗卡与天气框都显示", app.result_card.visible and app.turn_notice.visible, true)
	check("天气框不压住上回合战斗卡", nr.intersects(rr), false)
	check("天气框仍在视口内", nr.position.y >= 0.0 and nr.end.y <= 414.0, true)
	var old_y := nr.position.y
	app._hide_result_card()
	await process_frame
	check("战斗卡收起后天气框回到居中", app.turn_notice.position.y < old_y, true)
	app.queue_free()
	await process_frame
	root.size = old_size


func _run() -> void:
	await _test_ros()
	await _test_fj()
	await _test_ins()
	await _test_afb()
	await _test_pve_second()
	await _test_pvp_both_players()
	await _test_no_overlap_with_combat_card()
	print("\nTURN NOTICE  %s  (%d passed, %d fails)" % [
		"PASS" if fails == 0 else "FAIL", pass_n, fails])
	quit(0 if fails == 0 else 1)