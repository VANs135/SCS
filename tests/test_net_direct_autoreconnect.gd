extends SceneTree

## 桌面好友直连掉线自动重连 + 多人同方锁定/掉线跳过回归：
## 1) 2 人同方直连局，a2 先锁定本阶段；
## 2) a2 连接断开后，房主宽限到期同步掉线席，本阶段只需在线席位锁定；
## 3) a2 自动用原邀请+续局凭证重连回原席，恢复原序号与锁定进度，掉线标记清除；
## 4) 房主 a 补锁后阶段推进。

const DirectScript = preload("res://scripts/net/direct_match.gd")

var pass_n := 0
var fail_n := 0
var host = null
var guest = null


func _init() -> void:
	call_deferred("_run")


func check(label: String, got, want) -> void:
	if got == want:
		pass_n += 1
		print("PASS  ", label)
	else:
		fail_n += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _drive(n: int = 1) -> void:
	for i in n:
		if host != null:
			host.poll()
		if guest != null:
			guest.poll()
		await process_frame


func _until(cond: Callable, timeout_sec: float = 8.0) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(timeout_sec * 1000.0):
		await _drive(1)
		if bool(cond.call()):
			return true
	return false


func _run() -> void:
	var dir := "user://net_matches_autoreconnect_test"
	var mid := "m_autoreconnect_%d" % int(Time.get_ticks_msec())
	var r: Dictionary = DirectScript.create_host("rostov-41", "2.2", 23,
		{"a": "soviet", "a2": "soviet", "b": "axis"}, 0, "a", dir, mid)
	check("房主开房", bool(r.get("ok", false)), true)
	if not bool(r.get("ok", false)):
		_finish()
		return
	host = r.get("host")
	var text: String = host.invite_text("a2", "127.0.0.1")
	var jr: Dictionary = DirectScript.join_text(text)
	check("a2 开始加入", bool(jr.get("ok", false)), true)
	guest = jr.get("guest")
	var joined := await _until(func():
		return guest.status == "ready" and int(host.host.session.seq) == 0)
	check("a2 入席就绪", joined, true)
	check("a2 为苏军同方席位", str(guest.client.side), "soviet")
	check("开局行动方为苏军", str(host.host.session.state.active_side), "soviet")

	# a2 先锁定本阶段，阶段不推进。
	guest.submit("end_phase", {})
	var locked := await _until(func():
		return int(host.host.session.seq) == 1 and int(guest.client.seq) == 1)
	check("a2 锁定同步到裁判", locked, true)
	var phase_before := [int(host.host.session.state.turn), int(host.host.session.state.phase),
		str(host.host.session.state.active_side)]
	var v_a: Dictionary = host.host.session.view_for("a")
	check("锁定后仍需两席", int(v_a.get("phaseLocks", {}).get("need", 0)), 2)
	check("锁定名单含 a2", v_a.get("phaseLocks", {}).get("seats", []), ["a2"])
	check("锁定不推进阶段", [int(host.host.session.state.turn),
		int(host.host.session.state.phase), str(host.host.session.state.active_side)], phase_before)

	# 模拟 a2 网络断开：不泵客机，只泵房主直到旧连接被回收。
	guest.link.close()
	var dropped := false
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 5000:
		host.poll()
		await process_frame
		if not host.host.peers.has("a2"):
			dropped = true
			break
	check("房主回收 a2 断开的连接", dropped, true)

	# 把掉线起始时刻回拨过宽限，验证房主巡检同步掉线席 -> 本阶段只需在线 1 席。
	var offline_since: Dictionary = host.host._seat_offline_since
	check("房主记录 a2 掉线起始", offline_since.has("a2"), true)
	if offline_since.has("a2"):
		offline_since["a2"] = Time.get_ticks_msec() - 20000
	host.poll()
	check("宽限到期同步掉线席", host.host.session.offline_seats.has("a2"), true)
	var v_off: Dictionary = host.host.session.view_for("a")
	check("掉线后需锁人数降为 1", int(v_off.get("phaseLocks", {}).get("need", 0)), 1)
	check("掉线后旧锁定清空", v_off.get("phaseLocks", {}).get("seats", ["x"]), [])

	# 从未入席的预留席（对手 b）：20 秒不判掉线，超过长宽限才判掉线。
	var b_since: Dictionary = host.host._seat_offline_since
	b_since["b"] = Time.get_ticks_msec() - 20000
	host.poll()
	check("从未入席的预留席 20 秒不判掉线", host.host.session.offline_seats.has("b"), false)
	b_since["b"] = Time.get_ticks_msec() - 95000
	host.poll()
	check("从未入席的预留席超长宽限才判掉线", host.host.session.offline_seats.has("b"), true)

	# 恢复泵客机：应自动用原邀请 + 续局凭证重连回 a2 原席。
	var seq_locked := int(host.host.session.seq)
	await _drive(1)
	check("客机进入自动重连", guest.status == "reconnecting" or guest.status == "ready", true)
	var back := await _until(func():
		return guest.status == "ready" and int(guest.client.seq) == seq_locked \
			and not host.host.session.offline_seats.has("a2"))
	check("a2 掉线后自动重连回原席", back, true)
	if back:
		check("重连后仍为原席位", str(guest.client.side), "soviet")
		check("重连后序号不丢", int(guest.client.seq), seq_locked)
		check("重连后掉线标记清除", host.host.session.offline_seats.has("a2"), false)
		var v_back: Dictionary = host.host.session.view_for("a2")
		check("重连后保留 a2 已锁定", bool(v_back.get("phaseLocked", false)), true)
		check("重连后需锁人数恢复 2", int(v_back.get("phaseLocks", {}).get("need", 0)), 2)
		# 房主 a 补锁，两席都锁定后阶段推进。
		host.client.last_result = {}
		host.submit("end_phase", {})
		var advanced := await _until(func():
			return [int(host.host.session.state.turn), int(host.host.session.state.phase),
				str(host.host.session.state.active_side)] != phase_before)
		check("房主补锁后推进阶段", advanced, true)
	_finish()


func _finish() -> void:
	if guest != null:
		guest.stop()
	if host != null:
		host.stop()
	print("\nDIRECT AUTORECONNECT  %s  (%d passed, %d failed)" % [
		"PASS" if fail_n == 0 else "FAIL", pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
