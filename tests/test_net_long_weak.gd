extends SceneTree

## M4 长多轮弱网：75ms 单程（约 150ms 往返）下连续推进多个阶段/回合，
## 中途断线换新客机会话，验证序号、增援待选与结算都不丢。

const ProtoScript = preload("res://scripts/net/protocol.gd")
const SessionScript = preload("res://scripts/net/match_session.gd")
const TransportScript = preload("res://scripts/net/transport.gd")
const ClientScript = preload("res://scripts/net/client_session.gd")

const ONE_WAY_MS := 75

var pass_n := 0
var fail_n := 0
var session = null
var judge = null


class DelayedJudge:
	var inner = null
	var latency_ms := 0
	var send_queue: Array = []
	var pending_out: Dictionary = {}
	var ready_out: Dictionary = {}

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


func _wait_seq(c1, c2, target: int, timeout_ms: int = 4000) -> int:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < timeout_ms:
		_pump(c1, c2)
		if int(c1.seq) >= target and int(c2.seq) >= target:
			return Time.get_ticks_msec() - t0
		await create_timer(0.005).timeout
	return -1


func _wait_decision(owner, timeout_ms: int = 3000) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < timeout_ms:
		_pump(owner, owner)
		if not owner.decision.is_empty() and bool(owner.decision.get("mine", false)):
			return true
		await create_timer(0.005).timeout
	return false


func _run() -> void:
	var game := GameState.new()
	check("罗斯托夫 2.2 载入", game.load_work("rostov-41", "2.2", 23), true)
	session = SessionScript.new()
	var r: Dictionary = session.setup_new(game, {"a": "soviet", "b": "axis"})
	check("开局快照", bool(r.get("ok", false)), true)
	judge = DelayedJudge.new(session, ONE_WAY_MS)
	var a = ClientScript.new(judge, "a")
	var b = ClientScript.new(judge, "b")
	var b2 = b
	a.join()
	b.join()
	check("150ms 下双方入席", await _wait_seq(a, b, 0) >= 0, true)

	var steps := 0
	var reconnected := false
	var guard := 0
	var times: Array = []
	while guard < 80 and not bool(session.state.game_over) and int(session.state.turn) < 2:
		guard += 1
		if not session.decision.is_empty():
			var kind := str(session.decision.get("kind", ""))
			check("多轮待选是增援", kind, "reinforcement")
			if kind != "reinforcement":
				break
			var owner := str(session.decision.get("owner", ""))
			var owner_client = a if owner == "soviet" else b2
			if not await _wait_decision(owner_client):
				check("增援待选已同步到本席", false, true)
				break
			var groups: Array = (owner_client.decision.get("options", {}) as Dictionary).get("groups", [])
			if groups.is_empty():
				check("增援有可答组", false, true)
				break
			var ans_before := int(session.seq)
			var ans_t0 := Time.get_ticks_msec()
			var ans: Dictionary = owner_client.answer("reinforcement",
				{"index": int(groups[0].get("index", 0)), "action": "enter"})
			var ans_ms := await _wait_seq(a, b2, ans_before + 1)
			check("增援答复被接受", bool(ans.get("ok", true)), true)
			check("增援确认 < 500ms", ans_ms >= 0 and ans_ms < 500, true)
			times.append(Time.get_ticks_msec() - ans_t0)
			continue

		var seat := "a" if str(session.state.active_side) == "soviet" else "b"
		var client = a if seat == "a" else b2
		var before := int(session.seq)
		var t0 := Time.get_ticks_msec()
		var res: Dictionary = client.submit("end_phase", {})
		var elapsed := await _wait_seq(a, b2, before + 1)
		check("多轮结束阶段 #%d 被接受" % steps, bool(res.get("ok", true)), true)
		check("多轮结束阶段 #%d 有确认" % steps, elapsed >= 0, true)
		check("多轮结束阶段 #%d < 500ms" % steps, elapsed >= 0 and elapsed < 500, true)
		times.append(Time.get_ticks_msec() - t0)
		steps += 1

		if steps == 8 and not reconnected:
			var target_seq := int(session.seq)
			b2.leave()
			b2 = ClientScript.new(judge, "b")
			b2.join()
			var rec_ms := await _wait_seq(a, b2, target_seq)
			check("第 8 步后换新客机会话", rec_ms >= 0, true)
			check("重连后序号追上裁判", int(b2.seq), target_seq)
			reconnected = true

	check("至少完成 8 次阶段提交", steps >= 8, true)
	check("推进到第二回合", int(session.state.turn) >= 2 or bool(session.state.game_over), true)
	check("已完成中途换客机", reconnected, true)
	check("双方序号一致", int(a.seq), int(session.seq))
	check("新客机序号一致", int(b2.seq), int(session.seq))
	var max_ms := 0
	for v in times:
		max_ms = maxi(max_ms, int(v))
	check("多轮弱网每次确认 < 500ms", max_ms < 500, true)
	print("  多轮弱网 %d 次提交，最大确认 %d ms" % [steps, max_ms])

	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
