extends SceneTree

## 联机丢包自愈回归：committed 整条丢失时，客户端要靠序号自己发现并补局面。
## 这条路径只在真实网络里出现（进程内直连不丢包），必须单独造。

const ClientSession = preload("res://scripts/net/client_session.gd")
const Proto = preload("res://scripts/net/protocol.gd")

var fails := 0


class FakeTransport:
	extends RefCounted
	var inbox := {}
	var judge_seq := 1
	var view := {"turn": 1, "phase": 4}
	var resyncs := 0
	var reject_next := ""

	func attach(_seat: String) -> Dictionary:
		return {"ok": true}

	func detach(_seat: String) -> void:
		pass

	func poll(seat: String) -> Array:
		var out: Array = inbox.get(seat, [])
		inbox[seat] = []
		return out

	func push(seat: String, msg: Dictionary) -> void:
		if not inbox.has(seat):
			inbox[seat] = []
		(inbox[seat] as Array).append(msg)

	func send(seat: String, msg) -> Dictionary:
		match str(msg.get("type", "")):
			"hello":
				_welcome(seat)
			"resync":
				resyncs += 1
				_welcome(seat)
			"command":
				if reject_next != "":
					push(seat, Proto.make_rejected("m", judge_seq, reject_next))
					reject_next = ""
				else:
					judge_seq += 1
					push(seat, Proto.make_committed("m", judge_seq, view, [], {}))
			_:
				pass
		return {"ok": true}

	func _welcome(seat: String) -> void:
		push(seat, Proto.build(Proto.T_WELCOME, {
			"matchId": "m", "seat": seat, "side": "soviet",
			"seq": judge_seq, "view": view, "decision": {},
		}))


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	# 1) 空闲看门狗：裁判推进过、committed 全丢，客机靠探活把局面补回来。
	var t := FakeTransport.new()
	var c = ClientSession.new(t, "b")
	c.join()
	c.pump()
	check("入席拿到序号", int(c.seq), 1)
	t.judge_seq = 3
	t.view = {"turn": 2, "phase": 5}
	check("丢包后本地停在旧序号", int(c.seq), 1)
	c.watchdog(int(c.last_msg_msec) + 100)
	check("未到空闲阈值不探测", int(t.resyncs), 0)
	c.watchdog(int(c.last_msg_msec) + ClientSession.WATCHDOG_IDLE_MSEC + 1)
	c.pump()
	check("空闲后自动补同步", int(t.resyncs) >= 1, true)
	check("补同步后序号对齐", int(c.seq), 3)
	check("补同步后局面更新", int(c.view.get("turn", 0)), 2)
	# 连续两次看门狗不重复轰炸裁判。
	var probes := int(t.resyncs)
	c.watchdog(int(c.last_msg_msec) + ClientSession.WATCHDOG_IDLE_MSEC + 1)
	check("两次探测之间留间隔", int(t.resyncs), probes)

	# 2) 序号过期的拒绝要立刻补同步，而不是让玩家反复点同一个按钮。
	var t2 := FakeTransport.new()
	t2.judge_seq = 5
	var c2 = ClientSession.new(t2, "b")
	c2.join()
	c2.pump()
	check("第二个会话入席", int(c2.seq), 5)
	t2.judge_seq = 7
	t2.view = {"turn": 3, "phase": 6}
	t2.reject_next = Proto.ERR_STALE_SEQ
	var r: Dictionary = c2.submit("end_phase", {})
	c2.pump()
	check("过期命令被拒", bool(r.get("ok", true)), false)
	check("被拒后自动补同步", int(t2.resyncs) >= 1, true)
	check("被拒后序号对齐", int(c2.seq), 7)
	check("被拒后局面更新", int(c2.view.get("turn", 0)), 3)

	print("\nNET WATCHDOG  %s  fails=%d" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(0 if fails == 0 else 1)
