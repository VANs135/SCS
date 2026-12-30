extends SceneTree

## 联机客机重复被拒 / 补同步后的移动挂起回归：
## - 同一文案的拒绝重复到达时，必须按“新拒绝事件”处理（不能只看文案变化）；
## - 重复拒绝后，被拒移动留下的 _net_move_pending 必须清掉，否则客机点落点没反应；
## - resync/重连 welcome（welcome_count 变化）也要清掉移动挂起，让客机可重新点落位；
## - STALE_SEQ 每次都请求补同步，不被上一轮的节流吞掉；
## - 房主 PING 不刷新看门狗活跃时间，避免丢最后一手后看门狗永远不触发。
##
## 运行：godot --headless --path . --script tests/test_net_repeated_reject_pending.gd

const ClientSessionScript = preload("res://scripts/net/client_session.gd")
const Proto = preload("res://scripts/net/protocol.gd")

var fails := 0


class FakeTransport:
	extends RefCounted
	var sent: Array = []
	var inbox: Array = []

	func attach(_seat: String) -> Dictionary:
		return {"ok": true}

	func detach(_seat: String) -> void:
		pass

	func send(_seat: String, msg: Dictionary) -> Dictionary:
		sent.append(msg.duplicate(true))
		return {"ok": true}

	func poll(_seat: String) -> Array:
		var out := inbox
		inbox = []
		return out


class FakeClient:
	var seq := 1
	var last_error := ""
	var error_seq := 0
	var seat := "a2"
	var side := "axis"
	var view: Dictionary = {}
	var decision: Dictionary = {}
	var welcome_count := 0

	func poll() -> void:
		pass


class FakeGuest:
	var status := "ready"
	var seat := "a2"
	var client = FakeClient.new()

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


func _run() -> void:
	var stale_text := Proto.error_text(Proto.ERR_STALE_SEQ)
	var tp := FakeTransport.new()
	var cs = ClientSessionScript.new(tp, "a2")
	cs._apply({"type": Proto.T_WELCOME, "matchId": "m", "seat": "a2", "side": "axis",
		"seq": 5, "view": {"turn": 1}, "decision": {}})
	cs._apply({"type": Proto.T_REJECTED, "code": Proto.ERR_STALE_SEQ, "detail": ""})
	var seq1 := int(cs.get("error_seq")) if cs.get("error_seq") != null else 0
	var resync1 := 0
	for m in tp.sent:
		if str((m as Dictionary).get("type", "")) == "resync":
			resync1 += 1
	check("首次 STALE 记录错误事件序号", seq1 > 0, true)
	check("首次 STALE 请求补同步", resync1, 1)
	# 补同步 welcome 把局面追平后，last_error 可能残留；第二次同文案 STALE 仍是新事件。
	cs._apply({"type": Proto.T_WELCOME, "matchId": "m", "seat": "a2", "side": "axis",
		"seq": 5, "view": {"turn": 1}, "decision": {}, "reason": "resync"})
	tp.sent.clear()
	cs._apply({"type": Proto.T_REJECTED, "code": Proto.ERR_STALE_SEQ, "detail": ""})
	var seq2 := int(cs.get("error_seq")) if cs.get("error_seq") != null else 0
	var resync2 := 0
	for m in tp.sent:
		if str((m as Dictionary).get("type", "")) == "resync":
			resync2 += 1
	check("重复同文案 STALE 错误事件序号递增", seq2 > seq1, true)
	check("重复同文案 STALE 仍请求补同步", resync2 >= 1, true)
	check("重复拒绝文案保持可读", cs.last_error, stale_text)

	# 房主 PING 不算有效局面消息，不能把看门狗的空闲计时一直刷新。
	var t_ping := FakeTransport.new()
	var c_ping = ClientSessionScript.new(t_ping, "a2")
	c_ping.last_msg_msec = Time.get_ticks_msec() - 30000
	var before_ping := int(c_ping.last_msg_msec)
	t_ping.sent.clear()
	t_ping.inbox.append({"type": Proto.T_PING, "matchId": "m", "seq": 5})
	c_ping.pump()
	check("单独 PING 不刷新看门狗活跃时间", int(c_ping.last_msg_msec), before_ping)

	# app 层：错误文案与上次相同，但错误事件序号变了 → 必须清掉挂起的移动并提示。
	var app = load("res://main.tscn").instantiate()
	app.work_id = "rostov-41"
	app.scenario_id = "2.2"
	app.game_mode = "NET"
	var fake = FakeGuest.new()
	fake.client.seq = 6
	fake.client.view = {"turn": 1, "phase": 3, "activeSide": "axis", "units": {},
		"setup": {}, "reinf": {}, "air": {}, "work": {}, "aiSides": {}, "aiReport": "",
		"aiReportSeq": -1}
	fake.client.last_error = stale_text
	fake.client.error_seq = 1
	app.net_guest = fake
	root.add_child(app)
	await process_frame
	await process_frame
	app._net_last_seq = 6
	app._net_last_error = stale_text
	if app.get("_net_last_error_seq") != null:
		app.set("_net_last_error_seq", 1)
	app._net_move_pending = {"hex": "A1", "ids": ["u1"], "visual": ["u1"],
		"lead": "u1", "keep": true}
	fake.client.error_seq = 2
	app._net_poll()
	check("同文案新拒绝清掉 move_pending", app._net_move_pending.is_empty(), true)
	check("同文案新拒绝后允许重新提交移动",
		app._net_submit("move", {"target": "A1", "unitIds": ["u1"]}), true)

	# 补同步 welcome（welcome_count 变、seq 不变）也要清掉上次挂起的移动。
	app._net_move_pending = {"hex": "A2", "ids": ["u1"], "visual": ["u1"],
		"lead": "u1", "keep": true}
	fake.client.last_error = ""
	fake.client.error_seq = 0
	fake.client.welcome_count = int(fake.client.welcome_count) + 1
	app._net_poll()
	check("resync welcome 清掉残留 move_pending", app._net_move_pending.is_empty(), true)

	app.queue_free()
	await process_frame
	print("\nREPEATED REJECT  %s  fails=%d" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(0 if fails == 0 else 1)
