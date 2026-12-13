extends SceneTree

## 回归：客机提交后，房主本机席位也必须收到同一份 committed 回执。
## 防止 _handle_peer_msg() 只把回执发给远端，导致房主盘面停在旧序号。

const DirectMatchScript = preload("res://scripts/net/direct_match.gd")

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
		print("FAIL  ", label, "  got=", got, " want=", want)


func _run() -> void:
	var mid := "m_host_refresh_%d" % int(Time.get_ticks_msec())
	var made: Dictionary = DirectMatchScript.create_host("rostov-41", "2.2", 23,
		{"a": "soviet", "b": "axis"}, 0, "a", "user://net_host_refresh_test", mid)
	check("直连裁判启动", bool(made.get("ok", false)), true)
	if not bool(made.get("ok", false)):
		print("  ", made.get("error", ""))
		quit(1)
		return
	var host = made.get("host")
	var guest_res: Dictionary = DirectMatchScript.join_text(
		host.invite_text("b", "127.0.0.1"))
	check("客机拿到邀请", bool(guest_res.get("ok", false)), true)
	var guest = guest_res.get("guest")
	for i in 300:
		host.poll()
		guest.poll()
		await process_frame
		if guest.status == "ready":
			break
	check("客机入席", guest.status, "ready")
	check("已认证连接不再占握手池", host.host.pending.size(), 0)

	var guard := 0
	while guard < 12 and str(host.session.state.active_side) != "axis":
		var rr: Dictionary = host.submit("end_phase", {})
		check("房主推进阶段 #%d" % guard, bool(rr.get("ok", false)), true)
		for i in 12:
			host.poll()
			guest.poll()
			await process_frame
		guard += 1
	check("回合推进到德军席", str(host.session.state.active_side), "axis")
	if str(host.session.state.active_side) != "axis":
		host.stop()
		quit(1)
		return

	var before_session := int(host.session.seq)
	var before_host_client := int(host.client.seq)
	var gr: Dictionary = guest.submit("end_phase", {})
	check("客机提交成功", bool(gr.get("ok", false)), true)
	for i in 120:
		host.poll()
		guest.poll()
		await process_frame
		if int(host.session.seq) != before_session:
			break
	check("裁判推进", int(host.session.seq), before_session + 1)
	check("客机回执推进", int(guest.client.seq), int(host.session.seq))
	check("房主本机回执也推进", int(host.client.seq), int(host.session.seq))
	check("房主本机序号确实变化", int(host.client.seq) != before_host_client, true)

	host.stop()
	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
