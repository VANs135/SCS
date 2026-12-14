extends SceneTree

## M4 弱网基线：75ms 单程（约 150ms 往返）下，重复提交、守方待选与短断线重连仍只结算一次。
## 用延迟传输包住 LocalJudge，不改变生产协议与裁判逻辑。

const ProtoScript = preload("res://scripts/net/protocol.gd")
const SessionScript = preload("res://scripts/net/match_session.gd")
const TransportScript = preload("res://scripts/net/transport.gd")
const ClientScript = preload("res://scripts/net/client_session.gd")

const TARGET := "28.11"
const ATTACKERS := ["C121", "C122", "C123"]
const DEFENDER := "C004"
const ONE_WAY_MS := 75

var pass_n := 0
var fail_n := 0
var session = null
var judge = null


class DelayedJudge:
	var inner = null
	var latency_ms := 0
	var send_queue: Array = []       # {seat, msg, due}
	var pending_out: Dictionary = {} # seat -> [{msg, due}]
	var ready_out: Dictionary = {}   # seat -> [msg]

	func _init(session_ref, one_way_ms: int) -> void:
		inner = TransportScript.LocalJudge.new(session_ref)
		latency_ms = one_way_ms
		for seat in session_ref.seats.keys():
			pending_out[str(seat)] = []
			ready_out[str(seat)] = []

	func attach(seat: String) -> Dictionary:
		return inner.attach(seat)

	func detach(seat: String) -> void:
		inner.detach(seat)

	func send(seat: String, msg) -> Dictionary:
		send_queue.append({"seat": seat, "msg": msg,
			"due": Time.get_ticks_msec() + latency_ms})
		return {"ok": true, "queued": true}

	func poll(seat: String) -> Array:
		_tick()
		var out: Array = ready_out.get(seat, [])
		ready_out[seat] = []
		return out

	func _tick() -> void:
		var now := Time.get_ticks_msec()
		var due: Array = []
		for entry in send_queue:
			if int(entry.get("due", 0)) <= now:
				due.append(entry)
		for entry in due:
			send_queue.erase(entry)
			var seat := str(entry.get("seat", ""))
			inner.send(seat, entry.get("msg"))
			for target in pending_out.keys():
				for m in inner.poll(str(target)):
					(pending_out[target] as Array).append({
						"msg": m, "due": now + latency_ms})
		for seat in pending_out.keys():
			var ready: Array = []
			var remain: Array = []
			for entry in pending_out[seat]:
				if int(entry.get("due", 0)) <= now:
					ready.append(entry.get("msg"))
				else:
					remain.append(entry)
			pending_out[seat] = remain
			(ready_out[seat] as Array).append_array(ready)


func check(label: String, got, want) -> void:
	if got == want:
		pass_n += 1
		print("PASS  ", label)
	else:
		fail_n += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _pump(c1, c2) -> void:
	c1.pump()
	c2.pump()


func _wait_seq(c1, c2, target: int, timeout_ms: int = 3000) -> int:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < timeout_ms:
		_pump(c1, c2)
		if int(c1.seq) >= target and int(c2.seq) >= target:
			return Time.get_ticks_msec() - t0
		await create_timer(0.005).timeout
	return -1


func _wait_decision(c1, c2, owner, timeout_ms: int = 3000) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < timeout_ms:
		_pump(c1, c2)
		if not owner.decision.is_empty() and bool(owner.decision.get("mine", false)):
			return true
		await create_timer(0.005).timeout
	return false


func _run() -> void:
	var game := GameState.new()
	var ok := game.load_work("rostov-41", "2.2", 23)
	check("罗斯托夫 2.2 载入", ok, true)
	session = SessionScript.new()
	var r: Dictionary = session.setup_new(game, {"a": "soviet", "b": "axis"})
	check("开局快照", bool(r.get("ok", false)), true)
	judge = DelayedJudge.new(session, ONE_WAY_MS)
	var a = ClientScript.new(judge, "a")
	var b = ClientScript.new(judge, "b")
	a.join()
	b.join()
	var join_ms := await _wait_seq(a, b, 0)
	check("150ms 下双方入席", join_ms >= 0, true)
	check("a 视角苏军", a.side, "soviet")
	check("b 视角德军", b.side, "axis")

	# 同一 commandId 重发两次：只推进一次，回执按重复处理。
	var base_seq := int(a.seq)
	var cid := ProtoScript.new_command_id()
	var cmd := ProtoScript.make_command("a", cid, base_seq, "end_phase", {})
	judge.send("a", cmd)
	judge.send("a", cmd)
	var dup_ms := await _wait_seq(a, b, base_seq + 1)
	check("重复提交仍然只推进一次", int(session.seq), base_seq + 1)
	check("重复提交在 150ms 下收敛", dup_ms >= 0, true)

	# 继续推进到战斗阶段；测量一次普通提交到确认的时延。
	var guard := 0
	while int(a.view.get("phase", -1)) != GameState.Phase.COMBAT and guard < 8:
		var before := int(a.seq)
		var t0 := Time.get_ticks_msec()
		a.submit("end_phase", {})
		var elapsed := await _wait_seq(a, b, before + 1)
		check("阶段推进 #%d 有确认" % guard, elapsed >= 0, true)
		check("阶段推进 #%d 往返 < 500ms" % guard, elapsed >= 0 and elapsed < 500, true)
		guard += 1
	check("到达战斗阶段", int(a.view.get("phase", -1)), GameState.Phase.COMBAT)

	var combat_before := int(a.seq)
	var combat_t0 := Time.get_ticks_msec()
	var cr: Dictionary = a.submit("combat", {"target": TARGET, "attackers": ATTACKERS})
	var combat_ms := await _wait_seq(a, b, combat_before + 1)
	check("战斗提交被接受", bool(cr.get("ok", true)), true)
	check("战斗确认 < 500ms", combat_ms >= 0 and combat_ms < 500, true)
	var got_dec := await _wait_decision(a, b, b)
	check("守方收到战损待选", got_dec, true)
	var dec_id := str(b.decision.get("id", ""))
	check("待选归德军席", bool(b.decision.get("mine", false)), true)

	# 短断线：b 离席后用新会话认领原席，150ms 链路内恢复原待选。
	var b2 = ClientScript.new(judge, "b")
	b.leave()
	var reconnect_t0 := Time.get_ticks_msec()
	b2.join()
	var recovered := await _wait_decision(a, b2, b2, 5000)
	var reconnect_ms := Time.get_ticks_msec() - reconnect_t0
	check("短断线后恢复待选", recovered, true)
	check("5 秒内完成重连", reconnect_ms < 5000, true)
	check("重连后待选编号不变", str(b2.decision.get("id", "")), dec_id)
	check("重连后仍归本席", bool(b2.decision.get("mine", false)), true)

	var ans_before := int(a.seq)
	var ans: Dictionary = b2.answer("combat_loss", {"units": [DEFENDER], "steps": 2})
	var ans_ms := await _wait_seq(a, b2, ans_before + 1)
	check("守方答复被接受", bool(ans.get("ok", true)), true)
	check("答复确认 < 500ms", ans_ms >= 0 and ans_ms < 500, true)
	check("C004 减损", bool(session.state.unit_state[DEFENDER].get("step_loss", false)), true)

	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)

