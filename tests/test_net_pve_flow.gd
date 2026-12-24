extends SceneTree

## 联机 PVE 与单机 PVE 同流程回归：
##  - 裁判视图下发 aiSides / aiReport / aiReportSeq；
##  - 客机凭视图识别联机 PVE：AI 芯片（难度 + 上一行动）、状态栏“AI 行动中”、报告 toast；
##  - 进盘首帧不补弹旧报告，同一 seq 的报告不重复 toast；
##  - PVP 不误判成 PVE；直连房主在 AI 对手时不提示“对手未连接”，真人对手离线才提示；
##  - 联机 PVE 本机不代打（AI 初设不在客机本地铺算子）。

const StoreScript = preload("res://scripts/net/match_store.gd")
const SessionScript = preload("res://scripts/net/match_session.gd")

var fails := 0


class FakeClient:
	var seq := 0
	var last_error := ""
	var seat := "a"
	var side := "axis"
	var view: Dictionary = {}
	var decision: Dictionary = {}

	func poll() -> void:
		pass


class FakeGuest:
	var status := "ready"
	var error := ""
	var seat := "a"
	var client = FakeClient.new()

	func poll() -> void:
		pass

	func submit(_kind: String, _payload: Dictionary) -> Dictionary:
		return {"ok": true}

	func answer(_kind: String, _choice: Dictionary) -> Dictionary:
		return {"ok": true}


class FakePeer:
	var relay_mode := false
	var online := false

	func relay_dead() -> bool:
		return false

	func is_peer_online(seat: String) -> bool:
		return online and seat == "b"


class FakeHost:
	var session = null
	var client = FakeClient.new()
	var host = FakePeer.new()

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
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _make_store(tag: String):
	var mid := "m_pve_flow_%s_%d" % [tag, int(Time.get_unix_time_from_system() * 1000.0) % 1000000]
	var store = StoreScript.new()
	store.setup("user://net_tests", mid)
	return store


func _pump_until_handover(s) -> int:
	var beats := 0
	while beats < 400:
		var r: Dictionary = s.pump_ai_beat()
		beats += 1
		if not bool(r.get("ok", false)):
			return -1
		if not bool(r.get("acted", false)):
			break
		if str(s.state.active_side) != "soviet" or not s.decision.is_empty():
			break
	return beats


func _make_session(tag: String, ai_map: Dictionary, seats: Dictionary):
	var store = _make_store(tag)
	var st := GameState.new()
	st.load_work("rostov-41", "2.2", 23)
	var s = SessionScript.new()
	var started: Dictionary = s.setup_new(st, seats, store, "rostov-41", "2.2", ai_map)
	return {"s": s, "ok": bool(started.get("ok", false))}


func _run() -> void:
	# ---- 1) 裁判核：视图带 aiSides / aiReport ----
	var made: Dictionary = _make_session("s", {"soviet": "recruit"}, {"a": "axis"})
	check("联机 PVE 开局", bool(made.get("ok", false)), true)
	var s = made.get("s")
	var v0: Dictionary = s.view_for("a")
	check("视图下发 aiSides", (v0.get("aiSides", {}) as Dictionary).get("soviet", ""), "recruit")
	check("AI 未收官时无报告", str(v0.get("aiReport", "")), "")
	var beats := _pump_until_handover(s)
	check("AI 驱动无报错", beats > 0, true)
	check("AI 走完一手交还行动权", str(s.state.active_side), "axis")
	check("AI 报告已生成", s.ai_report != "", true)
	var v1: Dictionary = s.view_for("a")
	check("视图下发 AI 报告", str(v1.get("aiReport", "")), str(s.ai_report))
	check("视图下发 AI 报告序号", int(v1.get("aiReportSeq", -1)), int(s.ai_report_seq))
	check("报告序号即收官那次提交", int(s.ai_report_seq), int(s.seq))

	await _test_guest_app(s, v1)
	await _test_pvp_guest(s)
	await _test_direct_host_ai(s)
	await _test_direct_host_pvp()
	_test_human_turn_ai_decision()
	await _test_wait_room_pve_copy()

	print("\nNET PVE FLOW  %s  (%d fails)" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(0 if fails == 0 else 1)


func _test_guest_app(s, v1: Dictionary) -> void:
	var app = load("res://main.tscn").instantiate()
	var fake = FakeGuest.new()
	fake.client.seat = "a"
	fake.client.side = "axis"
	fake.client.seq = int(s.seq)
	fake.client.view = v1.duplicate(true)
	app.work_id = "rostov-41"
	app.scenario_id = "2.2"
	app.game_mode = "NET"
	app.net_guest = fake
	root.add_child(app)
	await process_frame
	await process_frame
	check("联机 PVE 客机识别 PVE", app._is_pve(), true)
	check("联机 PVE 客机识别 _is_net_pve", app._is_net_pve(), true)
	check("客机同步 AI 方", app.ai_side, "soviet")
	check("客机同步 AI 难度", app.ai_difficulty, "recruit")
	check("客机顶栏显示 AI 芯片", app.ai_chip.visible, true)
	check("AI 芯片显示难度", app.ai_chip_label.text.contains("新兵"), true)
	check("客机拿到上一行动报告", app._ai_last_report, str(s.ai_report))
	check("AI 芯片提示含上一行动", app.ai_chip.tooltip_text.contains("上一行动"), true)
	check("AI 芯片可悬停（tooltip 可达）",
		app.ai_chip.mouse_filter != Control.MOUSE_FILTER_IGNORE, true)
	check("进盘首帧不补弹旧报告", app._net_ai_report_seq, int(s.ai_report_seq))

	# 状态栏：AI 回合显示“AI 行动中”，不显示“等待对手”；结束按钮与单机同口径写“AI 行动中”。
	app.state.active_side = "soviet"
	app._net_refresh_status()
	check("AI 回合状态栏标 AI 行动中", app._net_status_label.text.contains("AI 行动中"), true)
	check("AI 回合状态栏不写等待对手", app._net_status_label.text.contains("等待对手"), false)
	app._sync_end_button_state()
	check("AI 回合结束按钮写 AI 行动中", app.end_button.text, "AI 行动中")
	check("AI 回合结束按钮置灰", app.end_button.disabled, true)
	# 本席在 AI 回合里插入 1.6b 空袭时，结束按钮用来放弃剩余空袭：保留阶段文案、不写“AI 行动中”。
	app._net_interrupt = {"side": "axis"}
	app._sync_end_button_state()
	check("AI 回合本席插入空袭时不写 AI 行动中", app.end_button.text.contains("AI 行动中"), false)
	app._net_interrupt = {}
	app._sync_end_button_state()

	# 归属 AI 的待选（人类回合里 AI 应答防守，或 AI 半回合中）：不借用 PVP 的“等待对手”措辞。
	app._net_show_decision({"id": "d_ai_pending", "kind": "combat_loss", "owner": "soviet",
		"mine": false, "options": {}})
	check("AI 待选提示写 AI 思考中", app._net_decision_title.text, "AI 思考中")
	check("AI 待选提示不写等待对手", app._net_decision_title.text.contains("等待对手"), false)
	var ai_note := str(app._net_decision_body.get_child(
		app._net_decision_body.get_child_count() - 1).text)
	check("AI 待选正文写 AI 正在选择", ai_note.contains("AI 正在选择"), true)
	check("AI 待选正文不写对手正在选择", ai_note.contains("对手正在选择"), false)
	app._net_show_decision({})

	# 新报告：只 toast 一次；难度随视图更新。
	var v2: Dictionary = v1.duplicate(true)
	v2["aiReport"] = "战斗 1 · 移动 2"
	v2["aiReportSeq"] = 999
	v2["aiSides"] = {"soviet": "ace"}
	fake.client.view = v2
	fake.client.seq = int(fake.client.seq) + 1
	app._net_poll()
	check("新报告更新上一行动", app._ai_last_report, "战斗 1 · 移动 2")
	check("新报告 toast 给人类席位", app.toast_label.text.contains("战斗 1 · 移动 2"), true)
	check("新报告 toast 带 AI 方名", app.toast_label.text.contains("苏军"), true)
	check("新报告序号已记", app._net_ai_report_seq, 999)
	check("难度随视图切换", app.ai_difficulty, "ace")
	check("AI 芯片难度同步", app.ai_chip_label.text.contains("王牌"), true)
	app.toast_label.text = ""
	app._net_poll()
	check("同一报告不重复 toast", app.toast_label.text, "")

	# 本机不代打：AI 初设不在客机本地铺算子。
	app.state.setup_active = true
	app.state.setup_side = "soviet"
	var before_placed := int(app.state.setup_placed_units)
	app._maybe_auto_setup_ai()
	check("联机 PVE 客机不本地铺 AI 初设", int(app.state.setup_placed_units), before_placed)
	app.state.setup_active = false

	app.queue_free()
	await process_frame


func _test_pvp_guest(s_pve) -> void:
	var made: Dictionary = _make_session("pvp", {}, {"a": "axis", "b": "soviet"})
	check("联机 PVP 开局", bool(made.get("ok", false)), true)
	var s = made.get("s")
	var v: Dictionary = s.view_for("a")
	var app = load("res://main.tscn").instantiate()
	var fake = FakeGuest.new()
	fake.client.seat = "a"
	fake.client.side = "axis"
	fake.client.seq = int(s.seq)
	fake.client.view = v
	app.work_id = "rostov-41"
	app.scenario_id = "2.2"
	app.game_mode = "NET"
	app.net_guest = fake
	root.add_child(app)
	await process_frame
	await process_frame
	check("PVP 不判成 PVE", app._is_pve(), false)
	check("PVP 不判成 _is_net_pve", app._is_net_pve(), false)
	check("PVP 隐藏 AI 芯片", app.ai_chip.visible, false)
	check("PVP 状态栏仍是等待对手", app._net_status_label.text.contains("等待对手"), true)
	check("PVP 状态栏不写 AI 行动中", app._net_status_label.text.contains("AI 行动中"), false)
	# PVP 里对手作答仍保留原“等待对手”措辞，不被联机 PVE 的 AI 文案带走。
	app._net_show_decision({"id": "d_pvp_pending", "kind": "combat_loss", "owner": "soviet",
		"mine": false, "options": {}})
	check("PVP 待选提示仍是等待对手", app._net_decision_title.text, "等待对手")
	var pvp_note := str(app._net_decision_body.get_child(
		app._net_decision_body.get_child_count() - 1).text)
	check("PVP 待选正文仍写对手正在选择", pvp_note.contains("对手正在选择"), true)
	app._net_show_decision({})
	app.queue_free()
	await process_frame


func _test_direct_host_ai(s_pve) -> void:
	var app = load("res://main.tscn").instantiate()
	var fake = FakeHost.new()
	fake.session = s_pve
	fake.client.seat = "a"
	fake.client.side = "axis"
	app.work_id = "rostov-41"
	app.scenario_id = "2.2"
	app.game_mode = "NET"
	app.net_host = fake
	root.add_child(app)
	await process_frame
	await process_frame
	check("直连房主（AI 对手）识别 PVE", app._is_pve(), true)
	check("直连房主（AI 对手）显示 AI 芯片", app.ai_chip.visible, true)
	check("AI 对手不算对手掉线", app._net_host_opponent_offline(), false)
	check("AI 对手不提示对手未连接", app._net_status_label.text.contains("未连接"), false)
	app.state.active_side = "soviet"
	app._net_refresh_status()
	check("直连 AI 回合标 AI 行动中", app._net_status_label.text.contains("AI 行动中"), true)

	# 裁判核里的新报告：房主同样 toast 一次。
	s_pve.ai_report = "移动 3"
	s_pve.ai_report_seq = 4321
	fake.client.seq = int(fake.client.seq) + 1
	app._net_poll()
	check("房主拿到新报告", app._ai_last_report, "移动 3")
	check("房主新报告 toast", app.toast_label.text.contains("移动 3"), true)
	app.toast_label.text = ""
	app._net_poll()
	check("房主同一报告不重复 toast", app.toast_label.text, "")
	app.queue_free()
	await process_frame


func _test_direct_host_pvp() -> void:
	var made: Dictionary = _make_session("hpvp", {}, {"a": "axis", "b": "soviet"})
	var s = made.get("s")
	var app = load("res://main.tscn").instantiate()
	var fake = FakeHost.new()
	fake.session = s
	fake.host.online = false
	fake.client.seat = "a"
	fake.client.side = "axis"
	app.work_id = "rostov-41"
	app.scenario_id = "2.2"
	app.game_mode = "NET"
	app.net_host = fake
	root.add_child(app)
	await process_frame
	await process_frame
	check("直连真人对手离线判定", app._net_host_opponent_offline(), true)
	check("直连真人对手离线提示", app._net_status_label.text.contains("对手未连接"), true)
	fake.host.online = true
	app._net_refresh_status()
	check("直连真人对手在线不提示", app._net_status_label.text.contains("未连接"), false)
	app.queue_free()
	await process_frame


## 人类回合里 AI 应答防守待选（战损/撤退/减损等）也走 _ai_commit：不能再把 AI 上一手
## 报告改写成新序号，否则两端会在人类回合中途把旧报告再 toast 一遍。
func _test_human_turn_ai_decision() -> void:
	var made: Dictionary = _make_session("answer", {"soviet": "recruit"}, {"a": "axis"})
	check("回合内 AI 待选：开局", bool(made.get("ok", false)), true)
	var s = made.get("s")
	_pump_until_handover(s)
	check("回合内 AI 待选：AI 已交还行动权", str(s.state.active_side), "axis")
	check("回合内 AI 待选：已有上一手报告", str(s.ai_report) != "", true)
	var seq_before := int(s.seq)
	var rep_before := str(s.ai_report)
	var rseq_before := int(s.ai_report_seq)

	var uid := ""
	for raw in s.state.unit_state.keys():
		var u := str(raw)
		if s.state.unit_side(u) == "soviet" and s.state.is_alive(u) \
				and int(s.state.unit_steps(u)) > 1 \
				and not bool((s.state.unit_state[u] as Dictionary).get("step_loss", false)):
			uid = u
			break
	check("回合内 AI 待选：找到苏军两步单位", uid != "", true)
	var hx := str((s.state.unit_state[uid] as Dictionary).get("hex", ""))
	var pending := {"hex": hx, "candidates": [uid], "label": "炮击", "chooser": "target",
		"side": "soviet", "done": false}
	s.decision = {
		"id": "d_test_step_loss",
		"kind": "step_loss",
		"owner": "soviet",
		"pending": pending,
		"options": {"hex": hx, "label": "炮击", "chooser": "target",
			"units": [{"uid": uid, "name": s.state.unit_name(uid)}]},
	}
	var r: Dictionary = s.pump_ai_beat()
	check("回合内 AI 待选：AI 正常作答", bool(r.get("ok", false)) and bool(r.get("acted", false)), true)
	check("回合内 AI 待选：作答后仍轮到人类", str(s.state.active_side), "axis")
	check("回合内 AI 待选：提交序号前进", int(s.seq), seq_before + 1)
	check("回合内 AI 待选：不重写上一手报告", str(s.ai_report), rep_before)
	check("回合内 AI 待选：不推进报告序号", int(s.ai_report_seq), rseq_before)
	var v: Dictionary = s.view_for("a")
	check("回合内 AI 待选：视图报告序号不变", int(v.get("aiReportSeq", -1)), rseq_before)
	check("回合内 AI 待选：视图报告文本不变", str(v.get("aiReport", "")), rep_before)


## 等待室文案：房主把对手设为 AI 后没有对手方席位可邀，私房邀请只能拉同方队友（a2..a4）。
func _test_wait_room_pve_copy() -> void:
	var home = load("res://home.tscn").instantiate()
	root.add_child(home)
	await process_frame
	home.lobby_match_seat = "a"
	home.lobby_room_data = {
		"code": "PVE123", "state": "waiting", "workId": "rostov-41", "scenarioId": "2.2",
		"hostSide": "soviet", "guestSide": "axis", "maxPerSide": 4, "rev": 1,
		"seats": {
			"a": {"side": "soviet", "host": true, "player": "房主", "online": true},
			"a2": {}, "a3": {}, "a4": {}, "b": {}, "b2": {}, "b3": {}, "b4": {},
		},
		"aiSides": {"axis": "recruit"},
	}
	home._render_net_wait()
	check("等待室 AI 对手邀请条写同方队友", _labels_contain(home, "私房邀请（复制给同方队友）"), true)
	check("等待室 AI 对手邀请条不写对手", _labels_contain(home, "复制给对手"), false)
	home.queue_free()
	await process_frame
	# 真人对手（无 AI 配置）保持原措辞；另起一个首页节点，避免上一轮渲染残留。
	var home2 = load("res://home.tscn").instantiate()
	root.add_child(home2)
	await process_frame
	home2.lobby_match_seat = "a"
	home2.lobby_room_data = {
		"code": "PVP123", "state": "waiting", "workId": "rostov-41", "scenarioId": "2.2",
		"hostSide": "soviet", "guestSide": "axis", "maxPerSide": 4, "rev": 1,
		"seats": {
			"a": {"side": "soviet", "host": true, "player": "房主", "online": true},
			"a2": {}, "a3": {}, "a4": {}, "b": {}, "b2": {}, "b3": {}, "b4": {},
		},
		"aiSides": {},
	}
	home2._render_net_wait()
	check("等待室真人对手邀请条仍写对手", _labels_contain(home2, "私房邀请（复制给对手）"), true)
	check("等待室真人对手邀请条不写同方队友", _labels_contain(home2, "复制给同方队友"), false)
	home2.queue_free()
	await process_frame


func _labels_contain(node: Node, needle: String) -> bool:
	for raw in node.find_children("*", "Label", true, false):
		var ctrl = raw
		var t = ctrl.get("text")
		if t is String and (t as String).contains(needle):
			return true
	return false