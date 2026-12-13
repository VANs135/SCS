extends SceneTree

## 双客户端进程内联调：验证 client_session + transport 的入席、提交、
## 待选归属、断线重连、本席视图过滤与序号回执。

const ProtoScript = preload("res://scripts/net/protocol.gd")
const SessionScript = preload("res://scripts/net/match_session.gd")
const TransportScript = preload("res://scripts/net/transport.gd")
const ClientScript = preload("res://scripts/net/client_session.gd")

const TARGET := "28.11"
const ATTACKERS := ["C121", "C122", "C123"]
const DEFENDER := "C004"

var pass_n := 0
var fail_n := 0
var judge = null
var session = null


func _init() -> void:
	call_deferred("_run")


func check(label: String, got, want) -> void:
	if got == want:
		pass_n += 1
		print("PASS  ", label)
	else:
		fail_n += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _run() -> void:
	var game := GameState.new()
	var ok := game.load_work("rostov-41", "2.2", 23)
	check("罗斯托夫 2.2 载入", ok, true)
	session = SessionScript.new()
	var r: Dictionary = session.setup_new(game, {"a": "soviet", "b": "axis"})
	check("开局快照", bool(r.get("ok", false)), true)
	judge = TransportScript.LocalJudge.new(session)
	var a = ClientScript.new(judge, "a")
	var b = ClientScript.new(judge, "b")
	check("a 入席", bool(a.join().get("ok", false)), true)
	check("b 入席", bool(b.join().get("ok", false)), true)
	check("双方同序号", a.seq == b.seq, true)
	check("a 视角苏军", a.side, "soviet")
	check("b 视角德军", b.side, "axis")

	# 推进到战斗阶段（走客户端命令，不绕过裁判）。
	var guard := 0
	while int(a.view.get("phase", -1)) != GameState.Phase.COMBAT and guard < 8:
		var ep: Dictionary = a.submit("end_phase", {})
		check("a 结束阶段 #%d" % guard, bool(ep.get("ok", false)), true)
		b.pump()
		check("b 同步序号 #%d" % guard, b.seq, a.seq)
		guard += 1
	check("到达战斗阶段", int(a.view.get("phase", -1)), GameState.Phase.COMBAT)

	var cr: Dictionary = a.submit("combat", {"target": TARGET, "attackers": ATTACKERS})
	check("进攻方提交战斗", bool(cr.get("ok", false)), true)
	b.pump()
	check("b 收到守方待选", str(b.decision.get("kind", "")), "combat_loss")
	check("待选归德军席", str(b.decision.get("owner", "")), "axis")
	check("b 有权作答", bool(b.decision.get("mine", false)), true)
	check("a 只见等待", bool(a.decision.get("mine", false)), false)
	check("a 拿不到对手选项", a.decision.has("options"), false)

	var dec_id := str(b.decision.get("id", ""))
	# 断线：b 下线，换一个新连接认领原席。
	var b2 = ClientScript.new(judge, "b")
	b.leave()
	var re: Dictionary = b2.join()
	check("重连成功", bool(re.get("ok", false)), true)
	check("重连后序号一致", b2.seq, a.seq)
	check("重连后待选编号一致", str(b2.decision.get("id", "")), dec_id)
	check("重连后仍归本席", bool(b2.decision.get("mine", false)), true)

	var ans: Dictionary = b2.answer("combat_loss", {"units": [DEFENDER], "steps": 2})
	check("守方答复被接受", bool(ans.get("ok", false)), true)
	check("C004 减损", bool(session.state.unit_state[DEFENDER].get("step_loss", false)), true)
	check("进入撤退待选", str(b2.decision.get("kind", "")), "retreat_hop")

	var hops := 0
	while hops < 4 and str(b2.decision.get("kind", "")) == "retreat_hop":
		var one: Dictionary = (b2.decision.get("options", {}).get("units", []) as Array)[0]
		var uid := str(one.get("uid", ""))
		var origin := str(b2.decision.get("options", {}).get("origin", ""))
		var cands: Array = one.get("hexes", [])
		var hex := str(cands[0]) if not cands.is_empty() else ""
		if int(b2.decision.get("options", {}).get("step", 0)) + 1 \
				< int(b2.decision.get("options", {}).get("steps", 0)):
			for c in cands:
				if str(c) != hex and not session.state.retreat_next_hexes(uid, origin, str(c)).is_empty():
					hex = str(c)
					break
		var hr: Dictionary = b2.answer("retreat_hop", {"paths": {uid: hex}})
		check("撤退第 %d 步" % (hops + 1), bool(hr.get("ok", false)), true)
		hops += 1
		if str(b2.decision.get("kind", "")) == "retreat_loss":
			var rl: Dictionary = b2.decision.duplicate(true)
			var order: Array = []
			for u in rl.get("options", {}).get("units", []):
				for i in int(u.get("capacity", 0)):
					if order.size() < int(rl.get("options", {}).get("count", 0)):
						order.append(str(u.get("uid", "")))
			var rr: Dictionary = b2.answer("retreat_loss", {"order": order})
			check("撤退折损落账", bool(rr.get("ok", false)), true)
	check("撤退两格", hops, 2)
	a.pump()
	check("a 收到攻方推进待选", str(a.decision.get("kind", "")), "advance")
	check("推进归攻方", bool(a.decision.get("mine", false)), true)
	var adv_id := str(a.decision.get("id", ""))
	var adv_units: Array = a.decision.get("options", {}).get("units", [])
	var pick := str((adv_units[0] as Dictionary).get("uid", "")) if not adv_units.is_empty() else ""
	var ar: Dictionary = a.answer("advance", {"units": [] if pick == "" else [pick]})
	check("推进被接受", bool(ar.get("ok", false)), true)
	b2.pump()
	check("b 看到战后同步", b2.seq, a.seq)
	check("战斗收束", a.decision.is_empty(), true)

	# 重发与旧序号：同序号重发不推进；旧序号直接拒绝。
	var stale_seq := int(a.seq)
	var replay: Dictionary = judge.send("a", ProtoScript.make_command("a",
		ProtoScript.new_command_id(), stale_seq - 1, "end_phase", {}))
	check("旧序号被拒", str(replay.get("code", "")), "STALE_SEQ")
	check("拒绝不推进序号", int(session.seq), stale_seq)

	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)

