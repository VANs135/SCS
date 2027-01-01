extends SceneTree

## 网页房主刷新原房恢复验收（阶段 5A）：
## 房主检查点上报中继 → 用本地身份取回检查点 → 以原房原 key 续开 → 客机无感续局并可继续交互。
##
## 需要本地先起一个中继服务：
##   PORT=8787 node web/relay_server.mjs
## 可用环境变量 SCS_RELAY_ORIGIN 覆盖地址（默认 http://127.0.0.1:8787）。

const DirectScript = preload("res://scripts/net/direct_match.gd")

var pass_n := 0
var fail_n := 0


func _init() -> void:
	call_deferred("_run")


func check(label: String, got, want) -> void:
	if got == want:
		pass_n += 1
		print("PASS  ", label)
	else:
		fail_n += 1
		print("FAIL  ", label, "  got=", str(got), " want=", str(want))


func _drive(host, guest, secs: float) -> void:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(secs * 1000.0):
		if host != null:
			host.poll()
		if guest != null:
			guest.poll()
		await process_frame


func _until(host, guest, cond: Callable, timeout_sec: float = 10.0) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(timeout_sec * 1000.0):
		await _drive(host, guest, 0.02)
		if bool(cond.call()):
			return true
	return false


func _to_axis_turn(host, guest) -> bool:
	for i in 16:
		if str(host.session.state.active_side) == "axis":
			return true
		var active := str(host.session.state.active_side)
		var actor = host if str(host.session.seat_side(host.client.seat)) == active else guest
		actor.client.last_result = {}
		actor.submit("end_phase", {})
		await _drive(host, guest, 0.35)
	return str(host.session.state.active_side) == "axis"


func _relay_origin() -> String:
	var origin := "http://127.0.0.1:8787"
	var env_origin := OS.get_environment("SCS_RELAY_ORIGIN")
	if env_origin != "":
		origin = env_origin
	return origin


func _run() -> void:
	var origin := _relay_origin()
	var mid := "m_hresume_%d" % int(Time.get_ticks_msec())
	var made: Dictionary = DirectScript.create_relay_host("rostov-41", "2.2", 23,
		{"a": "soviet", "b": "axis"}, "a", "user://net_web_host_resume_test", mid, get_root(), origin)
	check("中继房主创建成功", bool(made.get("ok", false)), true)
	if not bool(made.get("ok", false)):
		print("  ", made.get("error", ""))
		_finish()
		return
	var host = made.get("host")
	host.host.relay_host_state_interval_ms = 0
	var invite_text: String = host.invite_text("b", "")
	var jr: Dictionary = DirectScript.join_text(invite_text, "", "", {}, Callable(), get_root())
	check("客机创建成功", bool(jr.get("ok", false)), true)
	var guest = jr.get("guest")
	check("客机入席就绪", await _until(host, guest,
		func(): return guest.status == "ready" and host.host.is_seat_online("b"), 8.0), true)

	# 推到客机行动方（axis），让客机提交一笔真实指令产生新序号。
	check("刷新前推进到客机回合", await _to_axis_turn(host, guest), true)
	guest.client.last_result = {}
	var guest_sub: Dictionary = guest.submit("end_phase", {})
	check("刷新前客机指令提交成功", bool(guest_sub.get("ok", false)), true)
	check("刷新前客机指令同步", await _until(host, guest,
		func(): return int(host.client.seq) == int(guest.client.seq) and int(host.client.seq) >= 1, 6.0), true)

	# 等房主把最新检查点异步上报中继。
	var old_seq := int(host.session.seq)
	var old_turn := int(host.session.state.turn)
	var old_active := str(host.session.state.active_side)
	check("房主检查点上报成功", await _until(host, guest,
		func(): return int(host.host.relay_host_state_rev) >= 1 \
			and int(host.host._relay_state_last_sig.split(":")[0]) == int(host.session.seq), 6.0), true)
	var identity: Dictionary = DirectScript.host_identity_of(host)
	check("提取房主身份含房间号", str(identity.get("room", "")), str(host.host.relay_room))
	check("提取房主身份含房主 key", str(identity.get("hostKey", "")), str(host.host.relay_host_key))
	check("提取房主身份含客席 key", str((identity.get("guestKeys", {}) as Dictionary).get("b", "")),
		str(host.host.relay_guest_keys.get("b", "")))
	check("提取房主身份含席位", str(identity.get("seat", "")), "a")

	# 模拟浏览器刷新：旧房主进程停止轮询（不发 close，不删中继房）。
	host.host.stopped = true

	# 刷新后启动恢复：GET /relay/hoststate 取回检查点。
	var resumer = DirectScript.RelayHostResume.new()
	var begin: Dictionary = resumer.begin(get_root(), identity, origin)
	check("恢复请求发起成功", bool(begin.get("ok", false)), true)
	check("恢复请求返回就绪", await _until(null, null,
		func(): return resumer.status != "fetching", 8.0) and resumer.status == "ready", true)
	check("恢复读取无错误", resumer.error_code, "")
	check("检查点序号为刷新前序号", int(resumer.host_doc.get("seq", -1)), old_seq)
	check("检查点房间号为原房", str(resumer.host_doc.get("room", "")), str(identity.get("room", "")))

	# 用检查点以原房原 key 续开。
	var resumed: Dictionary = DirectScript.resume_relay_host(resumer.host_doc, get_root(), origin)
	check("续开房主成功", bool(resumed.get("ok", false)), true)
	if not bool(resumed.get("ok", false)):
		print("  ", resumed.get("error", ""))
		_finish()
		return
	var host2 = resumed.get("host")
	check("续开沿用原房间号", str(host2.host.relay_room), str(identity.get("room", "")))
	check("续开沿用原房主 key", str(host2.host.relay_host_key), str(identity.get("hostKey", "")))
	check("续开恢复序号", int(host2.client.seq), old_seq)
	check("续开恢复局面回合", int(host2.session.state.turn), old_turn)
	check("续开恢复行动方", str(host2.session.state.active_side), old_active)

	# 客机未重新粘贴邀请：房主续开后自动补 welcome 重绑伪连接。
	var welcomes_before := int(guest.client.welcome_count)
	check("续开后客机重新拿到本席局面", await _until(host2, guest,
		func(): return guest.status == "ready" and int(guest.client.welcome_count) > welcomes_before \
			and host2.host.is_seat_online("b"), 10.0), true)
	# 续开后客机发来的消息仍被续开房主接收（用不带序号的协作光标验证反向通道）。
	guest.client.overlay("cursor", {"x": 0.5, "y": 0.5, "active": true})
	check("续开后客机消息可被房主接收", await _until(host2, guest,
		func(): return host2.host.overlay_cursors.has("b"), 5.0), true)

	# 客机再用续局凭证重入同一续开房（验证房主本地凭证文件仍有效）。
	var resume_tok := str(guest.resume_token)
	guest.stop()
	await _drive(host2, null, 0.4)
	var jr2: Dictionary = DirectScript.join_text(invite_text, "", resume_tok, {}, Callable(), get_root())
	var guest2 = jr2.get("guest")
	check("续局客机入席就绪", await _until(host2, guest2,
		func(): return guest2.status == "ready" and guest2.error == "", 8.0), true)
	check("续局后房主仍见客机在线", await _until(host2, guest2,
		func(): return host2.host.is_seat_online("b"), 5.0), true)
	guest2.stop()
	host2.stop()
	await _drive(null, null, 0.2)

	# 房间关闭后，再用旧身份恢复应得到明确失效码（调用方会清理 localStorage）。
	var resumer2 = DirectScript.RelayHostResume.new()
	resumer2.begin(get_root(), identity, origin)
	await _until(null, null, func(): return resumer2.status != "fetching", 8.0)
	check("原房关闭后恢复失败", resumer2.status, "error")
	check("原房关闭后错误码为房间失效", resumer2.error_code, "ROOM_GONE")

	_finish()


func _finish() -> void:
	print("\nWEB HOST RESUME  PASS=%d  FAIL=%d" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
