extends SceneTree

## M2 连接层验收：裁判心跳探活；静默超时掉线后原席仍可用续局凭证回来。
## 只测连接与席位，不推进棋局。

const SessionScript = preload("res://scripts/net/match_session.gd")
const HostScript = preload("res://scripts/net/direct_host.gd")
const WssScript = preload("res://scripts/net/wss_client.gd")
const ClientScript = preload("res://scripts/net/client_session.gd")

var pass_n := 0
var fail_n := 0
var host = null
var link = null
var client = null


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
		if client != null:
			client.pump()
		elif link != null:
			link.poll("")
		await process_frame


func _until(cond: Callable, timeout_sec: float = 5.0) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(timeout_sec * 1000.0):
		await _drive(1)
		if bool(cond.call()):
			return true
	return false


func _run() -> void:
	var game := GameState.new()
	check("罗斯托夫 2.2 载入", game.load_work("rostov-41", "2.2", 23), true)
	var session = SessionScript.new()
	session.setup_new(game, {"a": "soviet", "b": "axis"})
	var mid := str(session.match_id)
	host = HostScript.new()
	var hs: Dictionary = host.start(session, 0)
	check("房主监听", bool(hs.get("ok", false)), true)

	var inv: Dictionary = host.make_invite("b", "127.0.0.1")
	link = WssScript.new()
	check("客机连接", bool(link.connect_invite(inv, "b").get("ok", false)), true)
	await _until(func(): return link.is_open())
	var client = ClientScript.new(link, "b")
	self.client = client
	client.join({"token": str(inv.get("token", "")), "matchId": mid})
	check("客机入席", await _until(func(): return int(client.seq) >= 0), true)
	check("席位在线", host.is_seat_online("b"), true)
	var resume := str(client.auth.get("token", ""))
	var old_seq := int(client.seq)

	# 关掉主动探活，只留 300ms 静默窗口；客户端不再泵帧，裁判应判掉线。
	host.heartbeat_interval_ms = 0
	host.offline_timeout_ms = 300
	OS.delay_msec(450)
	host.poll()
	check("静默超时掉线", host.is_seat_online("b"), false)
	link.poll("")
	check("旧连接已关闭", link.closed, true)

	# 原席凭证不改：换一条连接回来，序号和席位都在。
	self.client = null
	link = WssScript.new()
	var lb2 = link
	check("续局连接", bool(lb2.connect_to("127.0.0.1", int(host.port),
		str(inv.get("certPem", "")), "b", resume, mid, "SCS Direct").get("ok", false)), true)
	await _until(func(): return lb2.is_open())
	var client2 = ClientScript.new(lb2, "b")
	self.client = client2
	client2.join({"token": resume, "matchId": mid})
	check("原席恢复", await _until(func(): return int(client2.seq) == old_seq), true)
	check("恢复后在线", host.is_seat_online("b"), true)

	# 主动探活也走通：裁判发 ping，客户端回 pong，连续多轮不掉线。
	host.heartbeat_interval_ms = 100
	host.offline_timeout_ms = 600
	await _until(func(): return false, 0.25)
	await _drive(2)
	check("心跳往来后仍在线", host.is_seat_online("b"), true)
	check("心跳回执未被判席位不符", client2.last_error, "")
	check("心跳期间连接未断开", lb2.is_open(), true)

	print("\n%d passed, %d failed" % [pass_n, fail_n])
	if host != null:
		host.stop()
	if link != null:
		link.close()
	quit(0 if fail_n == 0 else 1)
