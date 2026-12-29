extends SceneTree

## 联机撤销回归（SCS）：
## - 当前行动方只能撤回自己的最近一步，对手不能代撤/退回别人的棋；
## - 撤回后主客机视图一致，客机战报整份重置（撤掉被退回的旧战报行）；
## - 掷骰/待选（战斗类）锁住撤回；超堆叠/爆桥/增援等棋盘待选可随撤回一起退回；
## - 界面按钮按裁判下发的本席视图联动，提交期间防重复点击。
##
## 运行：godot --headless --path . --script tests/test_net_undo.gd

const SessionScript = preload("res://scripts/net/match_session.gd")
const TransportScript = preload("res://scripts/net/transport.gd")
const ClientScript = preload("res://scripts/net/client_session.gd")
const Proto = preload("res://scripts/net/protocol.gd")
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
	var welcome_count := 0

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
		return {"ok": true}


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", str(got), " want=", str(want))


func _occupied(state) -> Dictionary:
	var out := {}
	for uid in state.unit_state:
		if state.is_alive(str(uid)):
			out[str(state.unit_state[uid].get("hex", ""))] = true
	return out


func _find_move(state, skip: Array = []) -> Dictionary:
	var occupied := _occupied(state)
	for raw_uid in state.unit_state:
		var uid := str(raw_uid)
		if skip.has(uid) or not state.is_alive(uid):
			continue
		if str(state.unit_side(uid)) != str(state.active_side):
			continue
		var origin := str(state.unit_state[uid].get("hex", ""))
		for hx in state.reachable(uid):
			var to := str(hx)
			if to == origin or occupied.has(to):
				continue
			if not state.enemy_units_at(to, str(state.active_side)).is_empty():
				continue
			return {"uid": uid, "from": origin, "to": to}
	return {}


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	await _test_session_flow()
	await _test_ui_flow()
	print("NET UNDO  %s  fails=%d" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(0 if fails == 0 else 1)


func _test_session_flow() -> void:
	check("协议接受空 undo 载荷", bool(Proto.validate_payload("undo", {}).get("ok", false)), true)
	check("协议拒绝 undo 多余字段",
		bool(Proto.validate_payload("undo", {"x": 1}).get("ok", false)), false)

	var game := GameState.new()
	check("罗斯托夫 2.2 载入", game.load_work("rostov-41", "2.2", 23), true)
	var session = SessionScript.new()
	var started: Dictionary = session.setup_new(game, {"a": "soviet", "b": "axis"})
	check("内存裁判开局", bool(started.get("ok", false)), true)
	check("联机开局无撤回点", bool(session.view_for("a").get("undo", {}).get("available", true)), false)
	var judge = TransportScript.LocalJudge.new(session)
	var a = ClientScript.new(judge, "a")
	var b = ClientScript.new(judge, "b")
	check("a 入席", bool(a.join().get("ok", false)), true)
	check("b 入席", bool(b.join().get("ok", false)), true)
	# 消费 welcome 的战报重置标记，后续只观察本笔命令的日志推进。
	b.logs_reset_pending = false
	b.logs_reset = []
	b.logs_delta.clear()

	var mv := _find_move(session.state)
	check("找到可移动的苏军单位", not mv.is_empty(), true)
	if mv.is_empty():
		return
	var uid := str(mv["uid"])
	var origin := str(mv["from"])
	var dest := str(mv["to"])
	var seq0 := int(a.seq)
	var mr: Dictionary = a.submit("move", {"target": dest, "unitIds": [uid]})
	check("苏军移动被接受", bool(mr.get("ok", false)), true)
	b.pump()
	check("客机同步移动", b.seq, a.seq)
	check("客机单位落到新格", str(b.view.get("units", {}).get(uid, {}).get("hex", "")), dest)
	check("行动方视图可撤回", bool(a.view.get("undo", {}).get("available", false)), true)
	check("行动方撤回标签", str(a.view.get("undo", {}).get("label", "")).begins_with("移动"), true)
	check("对手视图不可撤回", bool(b.view.get("undo", {}).get("available", true)), false)
	var move_log := str(session.state.log_lines.back())

	# 对手不能替行动方撤回。
	var seq_before_deny := int(session.seq)
	var deny: Dictionary = b.submit("undo", {})
	check("对手撤回被拒", bool(deny.get("ok", false)), false)
	check("对手撤回不推进序号", int(session.seq), seq_before_deny)
	check("单位仍在移动后的格", str(session.state.unit_state[uid].get("hex", "")), dest)

	# 行动方撤回：状态还原、客机视图同步、客机战报整份重置。
	var ur: Dictionary = a.submit("undo", {})
	check("行动方撤回被接受", bool(ur.get("ok", false)), true)
	b.pump()
	check("撤回推进序号", int(session.seq), seq0 + 2)
	check("裁判单位回到原格", str(session.state.unit_state[uid].get("hex", "")), origin)
	check("撤回来后行动方视图同步", str(a.view.get("units", {}).get(uid, {}).get("hex", "")), origin)
	check("撤回来后客机视图同步", str(b.view.get("units", {}).get(uid, {}).get("hex", "")), origin)
	check("撤回后栈空不可再撤", bool(a.view.get("undo", {}).get("available", true)), false)
	check("客机收到战报重置", b.logs_reset_pending, true)
	check("客机重置战报移除被撤旧行", (b.logs_reset as Array).has(move_log), false)
	var has_undo_line := false
	for line in b.logs_reset:
		if str(line).contains("撤回一步"):
			has_undo_line = true
			break
	check("客机重置战报带撤回记录", has_undo_line, true)
	b.logs_reset_pending = false
	b.logs_reset = []

	# 换阶段也可撤回（同行动方继续下一阶段），撤回只退结束阶段、保留已走移动。
	var mv2 := _find_move(session.state)
	check("找到第二步移动", not mv2.is_empty(), true)
	if mv2.is_empty():
		return
	var uid2 := str(mv2["uid"])
	var dest2 := str(mv2["to"])
	check("第二步移动被接受",
		bool(a.submit("move", {"target": dest2, "unitIds": [uid2]}).get("ok", false)), true)
	b.pump()
	var phase_before := int(session.state.phase)
	var side_before := str(session.state.active_side)
	var ep: Dictionary = a.submit("end_phase", {})
	check("结束阶段被接受", bool(ep.get("ok", false)), true)
	b.pump()
	if bool(ep.get("ok", false)) and str(session.state.active_side) == side_before:
		check("结束阶段可撤回",
			bool(session.view_for("a").get("undo", {}).get("available", false)), true)
		var ep_undo: Dictionary = a.submit("undo", {})
		check("撤回结束阶段被接受", bool(ep_undo.get("ok", false)), true)
		b.pump()
		check("阶段退回", int(session.state.phase), phase_before)
		check("移动结果保留", str(session.state.unit_state[uid2].get("hex", "")), dest2)
	else:
		print("SKIP  结束阶段已换手，不在此验证同方阶段撤回")

	# 棋盘待选（超堆叠）可随撤回一起退回；战斗待选锁住撤回。
	if int(session.state.phase) == GameState.Phase.MOVEMENT:
		session.decision = {"id": "fake-combat", "kind": "combat_loss",
			"owner": "soviet", "options": {}}
		check("战斗待选锁住撤回",
			bool(session.view_for("a").get("undo", {}).get("available", true)), false)
		var seq_lock := int(session.seq)
		var locked: Dictionary = a.submit("undo", {})
		check("待选期间撤回被拒", bool(locked.get("ok", false)), false)
		check("待选被拒不推进序号", int(session.seq), seq_lock)
		session.decision = {"id": "fake-overstack", "kind": "overstack",
			"owner": "soviet", "options": {}}
		check("超堆叠待选允许撤回",
			bool(session.view_for("a").get("undo", {}).get("available", false)), true)
		var pending_undo: Dictionary = a.submit("undo", {})
		check("超堆叠待选时撤回被接受", bool(pending_undo.get("ok", false)), true)
		b.pump()
		check("待选随撤回清掉", session.decision.is_empty(), true)
		check("第二步移动被撤回", str(session.state.unit_state[uid2].get("hex", "")) != dest2, true)

	# 掷骰封盘：任何 d6 清空撤回栈，不能再撤。
	session.state.push_undo("测试点")
	check("手动压点后可视撤回", bool(session.view_for("a").get("undo", {}).get("available", false)), true)
	session.state.roll_d6()
	check("掷骰后视图不可撤回", bool(session.view_for("a").get("undo", {}).get("available", true)), false)
	var seq_dice := int(session.seq)
	var dice_undo = a.submit("undo", {})
	check("掷骰后撤回被拒", bool(dice_undo.get("ok", false)), false)
	check("掷骰被拒不推进序号", int(session.seq), seq_dice)

	# 初设阶段不能撤回。
	session.state.push_undo("测试点")
	session.state.setup_active = true
	check("初设期间视图不可撤回",
		bool(session.view_for("a").get("undo", {}).get("available", true)), false)
	session.state.setup_active = false


func _test_ui_flow() -> void:
	var app = GAME_SCENE.instantiate()
	app.work_id = "rostov-41"
	app.scenario_id = "2.2"
	var fake = FakeGuest.new()
	fake.client.seat = "b"
	fake.client.side = "axis"
	fake.client.seq = 1
	fake.client.view = {"undo": {"available": true, "label": "移动 某部"}}
	fake.client.decision = {}
	app.net_guest = fake
	app.game_mode = "NET"
	root.add_child(app)
	for i in 3:
		await process_frame
	check("客机盘面载入", app.state != null, true)
	if app.state == null:
		return
	app._net_last_seq = int(fake.client.seq)
	app._net_last_welcome = int(fake.client.welcome_count)
	app._net_decision_dirty = false
	app._net_decision_data = {"id": "d", "kind": "overstack", "owner": "axis",
		"mine": true, "options": {}}
	app._cstage = "overstack"
	app._oss_queue = [{"hex": "A.1.1", "excess": 1, "ids": []}]
	app.selected_hex = "A.1.1"
	app._refresh()
	check("视图允许时撤回按钮可点", app.undo_button.disabled, false)

	app._undo()
	check("点击撤回提交 undo 命令", fake.submits.size(), 1)
	if not fake.submits.is_empty():
		check("提交的是空载荷 undo", str((fake.submits[0] as Dictionary).get("kind", ""))
			== "undo" and ((fake.submits[0] as Dictionary).get("payload", {}) as Dictionary).is_empty(), true)
	check("提交后撤回界面已清理", app._cstage == "" and app._oss_queue.is_empty()
		and app.selected_hex == "", true)
	check("回执前按钮锁住防重复", app.undo_button.disabled, true)
	check("回执前 pending 标记", app._net_undo_pending, true)

	# 回执到达：seq 推进、本席视图说不可再撤。
	fake.client.seq += 1
	fake.client.view = {"undo": {"available": false, "label": ""}}
	app._net_poll()
	check("回执后 pending 清掉", app._net_undo_pending, false)
	check("回执后按钮仍禁用", app.undo_button.disabled, true)

	# 视图说可撤时按钮重新可点。
	fake.client.seq += 1
	fake.client.view = {"undo": {"available": true, "label": "结束阶段"}}
	app._net_poll()
	check("新视图可撤时按钮恢复", app.undo_button.disabled, false)
	# 对手视角（view 不允许）按钮禁用。
	fake.client.seq += 1
	fake.client.view = {"undo": {"available": false, "label": ""}}
	app._net_poll()
	check("对手视图不可撤时按钮禁用", app.undo_button.disabled, true)
	app.queue_free()
