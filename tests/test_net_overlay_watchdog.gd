extends SceneTree

## 客机画笔冻结回归（四合一）：
## 客机长时间画线只发 overlay、不等裁判回执；看门狗不能把这种“只发不收”
## 误判为掉线去反复补发整份 welcome（含全部笔画快照），否则越画越卡。

const ClientScript = preload("res://scripts/net/client_session.gd")
const Proto = preload("res://scripts/net/protocol.gd")

var fails := 0
var _t = StubTransport.new()


class StubTransport:
	extends RefCounted
	var sent: Array = []
	func send(_seat: String, msg: Dictionary) -> Dictionary:
		sent.append(msg)
		return {"ok": true}
	func poll(_seat: String) -> Array:
		return []
	func attach(_seat: String) -> Dictionary:
		return {"ok": true}
	func detach(_seat: String) -> void:
		pass


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", str(got), " want=", str(want))


func _resync_count() -> int:
	var n := 0
	for raw in _t.sent:
		if raw is Dictionary and str((raw as Dictionary).get("type", "")) == str(Proto.T_RESYNC):
			n += 1
	return n


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var c = ClientScript.new(_t, "b")
	c.match_id = "m_overlay_watchdog"
	c.connected = true
	c.seq = 0
	var now := Time.get_ticks_msec()
	c.last_msg_msec = now - 20000
	_t.sent.clear()
	c.watchdog(now)
	check("空闲超时先触发一次补同步", _resync_count(), 1)
	c.last_msg_msec = now - 20000
	var r: Dictionary = c.overlay("cursor", {"x": 0.5, "y": 0.5, "active": true})
	check("覆盖层消息发出成功", bool(r.get("ok", false)), true)
	check("覆盖层发送刷新活跃时刻", int(c.last_msg_msec) >= now, true)
	_t.sent.clear()
	c.watchdog(now + 9000)
	check("画线期间看门狗不重复补同步", _resync_count(), 0)
	c.last_msg_msec = now - 20000
	c._resync_at_msec = 0
	c.watchdog(now + 9000)
	check("真正空闲超时仍会补同步", _resync_count(), 1)
	print("NET OVERLAY WATCHDOG  fails=", fails)
	quit(0 if fails == 0 else 1)
