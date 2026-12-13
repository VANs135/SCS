extends SceneTree

## M2 直连验收：自签证书 + TLS 固定信任 + WebSocket + 入席凭证 + 断线重连。
## 房主与两个客户端在同一进程里跑，但仍走完整的 TCP/TLS/WS 握手与消息帧。

const SessionScript = preload("res://scripts/net/match_session.gd")
const HostScript = preload("res://scripts/net/direct_host.gd")
const ClientScript = preload("res://scripts/net/client_session.gd")
const WssScript = preload("res://scripts/net/wss_client.gd")

var pass_n := 0
var fail_n := 0
var host = null
var links: Array = []
var clients: Array = []
var session = null
var match_id := ""


func _init() -> void:
	call_deferred("_run")


func check(label: String, got, want) -> void:
	if got == want:
		pass_n += 1
		print("PASS  ", label)
	else:
		fail_n += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _drive(frames: int = 1) -> void:
	for i in frames:
		if host != null:
			host.poll()
		if clients.is_empty():
			for l in links:
				l.poll("")
		else:
			for c in clients:
				if c.has_method("pump"):
					c.pump()
				else:
					c.poll("")
		await process_frame


func _until(cond: Callable, timeout_sec: float = 8.0) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(timeout_sec * 1000.0):
		await _drive(1)
		if bool(cond.call()):
			return true
	return false


func _wait_committed(c, want_seq: int) -> bool:
	var ok := await _until(func():
		return int(c.seq) == want_seq and str(c.last_result.get("kind", "")) == "committed")
	return ok


func _run() -> void:
	var game := GameState.new()
	check("罗斯托夫 2.2 载入", game.load_work("rostov-41", "2.2", 23), true)
	session = SessionScript.new()
	session.setup_new(game, {"a": "soviet", "b": "axis"})
	match_id = str(session.match_id)
	host = HostScript.new()
	var hs: Dictionary = host.start(session, 0)
	check("房主监听", bool(hs.get("ok", false)), true)
	check("分配端口", int(host.port) > 0, true)
	var inv_a: Dictionary = host.make_invite("a", "127.0.0.1")
	var inv_b: Dictionary = host.make_invite("b", "127.0.0.1")
	check("邀请带证书", str(inv_a.get("certPem", "")).begins_with("-----BEGIN CERTIFICATE-----"), true)

	var la = WssScript.new()
	var lb = WssScript.new()
	links = [la, lb]
	check("a 开始连接", bool(la.connect_invite(inv_a, "a").get("ok", false)), true)
	check("b 开始连接", bool(lb.connect_invite(inv_b, "b").get("ok", false)), true)
	var open_ok := await _until(func(): return la.is_open() and lb.is_open(), 10.0)
	check("TLS/WS 握手完成", open_ok, true)
	if not open_ok:
		print("  a=", la.last_error, " b=", lb.last_error)
		_finish()
		return

	var a = ClientScript.new(la, "a")
	var b = ClientScript.new(lb, "b")
	clients = [a, b]
	check("a 入席", bool(a.join({"token": inv_a.get("token", ""), "matchId": match_id}).get("ok", false)), true)
	check("b 入席", bool(b.join({"token": inv_b.get("token", ""), "matchId": match_id}).get("ok", false)), true)
	var wel_ok := await _until(func(): return a.seq >= 0 and b.seq >= 0)
	check("收到 welcome", wel_ok, true)
	if not wel_ok:
		print("  a.err=", a.last_error, " a.last=", a.last_result)
		print("  b.err=", b.last_error, " b.last=", b.last_result)
		print("  host peers=", host.peers.keys(), " pending=", host.pending.size(),
			" last=", host.last_error)
	check("a 视角苏军", a.side, "soviet")
	check("b 视角德军", b.side, "axis")
	check("开局序号 0", a.seq, 0)
	check("welcome 带回重连凭证", str(a.auth.get("token", "")) != str(inv_a.get("token", "")), true)

	# 一次命令走完整网络路径，两个席位都收到提交结果。
	a.last_result = {}
	var old_seq := int(a.seq)
	a.submit("end_phase", {})
	var commit_ok := await _wait_committed(a, old_seq + 1)
	check("命令经裁判提交", commit_ok, true)
	var b_sync := await _until(func(): return int(b.seq) == old_seq + 1)
	check("对手收到同一序号", b_sync, true)

	# 错误凭证不能顶替席位。
	var lc = WssScript.new()
	var cc = ClientScript.new(lc, "a")
	links.append(lc)
	clients = [a, b, cc]
	check("错误凭证连接", bool(lc.connect_invite(inv_a, "a").get("ok", false)), true)
	await _until(func(): return lc.is_open(), 5.0)
	cc.join({"token": "deadbeef", "matchId": match_id})
	await _until(func(): return cc.last_error != "" or cc.seq >= 0, 3.0)
	check("错误凭证被拒", cc.last_error.contains("凭证"), true)
	if not cc.last_error.contains("凭证"):
		print("  cc.err=", cc.last_error, " last=", cc.last_result, " open=", lc.is_open(),
			" host=", host.last_error)
	lc.close()
	clients = [a, b]

	# 断线重连：原席、原序号、原待选。
	var resume_b := str(b.auth.get("token", ""))
	# 模拟客户端进程直接消失：不发 close 帧，新连接凭续局凭证接管原席。
	var lb2 = WssScript.new()
	links = [la, lb2]
	clients = [a, lb2]
	check("重连开始", bool(lb2.connect_to("127.0.0.1", int(host.port), str(inv_b.get("certPem", "")),
		"b", resume_b, match_id, "SCS Direct").get("ok", false)), true)
	await _until(func(): return lb2.is_open(), 8.0)
	var b2 = ClientScript.new(lb2, "b")
	clients = [a, b2]
	b2.join({"token": resume_b, "matchId": match_id})
	var re_ok := await _until(func(): return b2.seq >= 0)
	check("原席恢复", re_ok, true)
	if not re_ok:
		print("  b2.err=", b2.last_error, " last=", b2.last_result,
			" lb2=", lb2.last_error, " open=", lb2.is_open(),
			" host peers=", host.peers.keys(), " pending=", host.pending.size(),
			" host.err=", host.last_error)
	check("恢复同一序号", b2.seq, a.seq)

	# 另一张证书必须握手失败，证明不是跳过校验。
	var other := Crypto.new().generate_self_signed_certificate(
		Crypto.new().generate_rsa(2048), "CN=Other,O=Other",
		"20260101000000", "20360101000000")
	var ld = WssScript.new()
	links.append(ld)
	clients.append(ld)
	ld.connect_to("127.0.0.1", int(host.port), other.save_to_string(), "b", resume_b, match_id, "SCS Direct")
	await _until(func(): return ld.is_open() or ld.closed, 6.0)
	check("证书不符被拒", ld.is_open(), false)

	print("\n%d passed, %d failed" % [pass_n, fail_n])
	_finish()


func _finish() -> void:
	if host != null:
		host.stop()
	for c in links:
		c.close()
	quit(0 if fail_n == 0 else 1)
