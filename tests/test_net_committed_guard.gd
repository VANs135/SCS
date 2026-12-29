extends SceneTree

## 联机回执序号与轻量校验回归：
## - 旧序号/缺口回执不能覆盖客机现有 view；
## - viewStamp 不一致时保持原 view 不落盘并请求补同步；
## - viewStamp 跨 JSON 序列化/解析稳定。
##
## 运行：godot --headless --path . --script tests/test_net_committed_guard.gd

const ClientSessionScript = preload("res://scripts/net/client_session.gd")
const Proto = preload("res://scripts/net/protocol.gd")

var pass_n := 0
var fail_n := 0


class DummyTransport:
	extends RefCounted
	var sent: Array = []

	func attach(_seat: String) -> Dictionary:
		return {"ok": true}

	func detach(_seat: String) -> void:
		pass

	func send(_seat: String, msg: Dictionary) -> Dictionary:
		sent.append(msg)
		return {"ok": true}

	func poll(_seat: String) -> Array:
		return []


func _init() -> void:
	call_deferred("_run")


func check(label: String, got, want) -> void:
	if got == want:
		pass_n += 1
		print("PASS  ", label)
	else:
		fail_n += 1
		print("FAIL  ", label, "  got=", str(got), " want=", str(want))


func _run() -> void:
	var view_a := {"turn": 5, "phase": 2, "activeSide": "axis", "weather": "clear",
		"gameOver": false, "control": {"A.1.1": "axis"},
		"units": {"u1": {"hex": "A.1.1", "side": "axis", "stepLost": false,
			"mpSpent": 1.5, "controller": "axis"}}}
	var stamp := Proto.view_stamp(view_a)
	var roundtrip = JSON.parse_string(JSON.stringify(view_a))
	check("轻量校验跨 JSON 一致", Proto.view_stamp(roundtrip), stamp)
	var changed: Dictionary = JSON.parse_string(JSON.stringify(view_a))
	changed["units"]["u1"]["hex"] = "A.1.2"
	check("单位格号变化能改变轻量校验", Proto.view_stamp(changed) != stamp, true)

	var transport = DummyTransport.new()
	var c = ClientSessionScript.new(transport, "a")
	c.connected = true
	c.seq = 5
	c.view = view_a
	# 旧序号回执：既不换视图也不回退序号。
	c._apply_committed({"seq": 4, "view": changed})
	check("旧序号不覆盖本席视图", int((c.view as Dictionary).get("turn", -1)), 5)
	check("旧序号不推进序号", int(c.seq), 5)
	check("旧序号返回过期错误", str(c.last_result.get("code", "")), Proto.ERR_STALE_SEQ)
	# 缺口回执：保持原视图和序号，发补同步。
	transport.sent.clear()
	c._apply_committed({"seq": 7, "view": changed})
	check("缺口不覆盖本席视图", int((c.view as Dictionary).get("turn", -1)), 5)
	check("缺口不推进序号", int(c.seq), 5)
	check("缺口请求补同步", transport.sent.size() >= 1, true)
	# 校验不一致：保持原视图和序号，发补同步。
	transport.sent.clear()
	var bad_view: Dictionary = view_a.duplicate(true)
	bad_view["turn"] = 6
	c._apply_committed({"seq": 6, "view": bad_view, "viewStamp": "bad"})
	check("指纹不一致不覆盖本席视图", int((c.view as Dictionary).get("turn", -1)), 5)
	check("指纹不一致不推进序号", int(c.seq), 5)
	check("指纹不一致请求补同步", transport.sent.size() >= 1, true)
	# 正常连续回执：接受并推进。
	var good_view: Dictionary = view_a.duplicate(true)
	good_view["turn"] = 6
	c._apply_committed({"seq": 6, "view": good_view, "viewStamp": Proto.view_stamp(good_view)})
	check("连续且校验一致的回执被接受", int(c.seq), 6)
	check("接受后的视图生效", int((c.view as Dictionary).get("turn", -1)), 6)
	# 带 fx 的连续回执：fx 存到会话供客机回放。
	var fx_view: Dictionary = view_a.duplicate(true)
	fx_view["turn"] = 7
	c._apply_committed({"seq": 7, "view": fx_view, "viewStamp": Proto.view_stamp(fx_view),
		"fx": [{"kind": "move", "payload": {"uid": "u1"}}]})
	check("带 fx 的连续回执被接受", int(c.seq), 7)
	check("committed.fx 收到特效事件", c.fx.size(), 1)
	check("特效事件带 kind", str((c.fx[0] as Dictionary).get("kind", "")), "move")

	print("COMMITTED GUARD  PASS=%d  FAIL=%d" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
