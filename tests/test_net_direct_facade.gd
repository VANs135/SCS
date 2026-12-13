extends SceneTree

## 好友直连门面验收：UI 只需要 create_host / invite_text / join_text / poll。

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
	var dir := "user://net_matches_facade_test"
	var mid := "m_facade_%d" % int(Time.get_ticks_msec())
	var r: Dictionary = DirectScript.create_host("rostov-41", "2.2", 23,
		{"a": "soviet", "b": "axis"}, 0, "a", dir, mid)
	check("房主开房", bool(r.get("ok", false)), true)
	if not bool(r.get("ok", false)):
		print("  ", r.get("error", ""))
		_finish()
		return
	host = r.get("host")
	check("房主席位", str(r.get("side", "")), "soviet")
	check("房主客户端已入席", int(host.client.seq), 0)

	var text: String = host.invite_text("b", "127.0.0.1")
	check("邀请带前缀", text.begins_with("SCS1:"), true)
	var inv: Dictionary = DirectScript.decode_invite(text)
	check("邀请可解码", str(inv.get("kind", "")), "scs-direct-invite")
	check("邀请席位", str(inv.get("seat", "")), "b")

	var jr: Dictionary = DirectScript.join_text(text)
	check("客机开始加入", bool(jr.get("ok", false)), true)
	guest = jr.get("guest")
	var ready := await _until(func(): return guest.status == "ready" and int(host.client.seq) == 0)
	check("客机就绪", ready, true)
	check("客机席位", str(guest.client.side), "axis")
	check("客机序号", int(guest.client.seq), 0)
	check("欢迎下发续局凭证", guest.resume_token != "", true)

	# 同一张一次性邀请再用一次：服务端拒绝，客机门面必须把错误暴露给界面。
	var stale_join: Dictionary = DirectScript.join_text(text)
	var stale = stale_join.get("guest")
	var stale_error := false
	var stale_t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - stale_t0 < 5000 and stale != null:
		if host != null:
			host.poll()
		stale.poll()
		if stale.status == "error":
			stale_error = true
			break
		await process_frame
	check("过期邀请进入错误态", stale_error, true)
	if stale != null:
		stale.stop()

	host.client.last_result = {}
	host.submit("end_phase", {})
	var advanced := await _until(func(): return int(host.client.seq) == 1 and int(guest.client.seq) == 1)
	check("房主操作经裁判", int(host.client.seq), 1)
	check("客机同步", advanced, true)
	check("客机仍固定德军视角", str(guest.client.side), "axis")

	# 房主重启：从同一存档续开，对手凭续局凭证回原席。
	var resume_b := str(guest.client.auth.get("token", ""))
	var old_seq := int(host.client.seq)
	guest.stop()
	host.stop()
	var rr: Dictionary = DirectScript.resume_host(dir, mid, 0, "a")
	check("房主续开", bool(rr.get("ok", false)), true)
	if bool(rr.get("ok", false)):
		host = rr.get("host")
		check("续开回到原序号", int(host.client.seq), old_seq)
		var inv2 := {
			"kind": "scs-direct-invite", "protocol": 1, "matchId": mid, "seat": "b",
			"host": "127.0.0.1", "port": int(host.port),
			"certPem": str(host.host.cert_pem), "commonName": "SCS Direct",
			"token": resume_b,
		}
		guest = DirectScript.GuestSeat.new()
		guest.begin(inv2)
		var back := await _until(func(): return guest.status == "ready" and int(guest.client.seq) == old_seq)
		check("对手原席恢复", back, true)
		check("恢复同一序号", int(guest.client.seq), old_seq)
		guest.stop()
	host.stop()
	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)


func _finish() -> void:
	if guest != null:
		guest.stop()
	if host != null:
		host.stop()
	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
