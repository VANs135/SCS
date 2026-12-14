extends SceneTree

## 反向代理明文 WebSocket 入口的最小回归：不经过 TLS 层，直接跑大厅握手。

const LobbyNetScript = preload("res://scripts/net/lobby_net.gd")
const LobbyServiceScript = preload("res://scripts/net/lobby_service.gd")

var pass_n := 0
var fail_n := 0


func check(label: String, got, want) -> void:
	if got == want:
		pass_n += 1
		print("PASS  ", label)
	else:
		fail_n += 1
		print("FAIL  ", label, " got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var svc = LobbyServiceScript.new()
	var net = LobbyNetScript.new()
	var started: Dictionary = net.start(svc, 0, {"plainWs": true})
	check("明文入口启动", bool(started.get("ok", false)), true)
	if not bool(started.get("ok", false)):
		quit(1)
		return
	check("明文入口绑定回环", net.bind_host, "127.0.0.1")
	check("明文入口不生成证书", net.cert_pem, "")

	var ws := WebSocketPeer.new()
	ws.set_inbound_buffer_size(1 << 20)
	ws.set_outbound_buffer_size(1 << 20)
	var err := ws.connect_to_url("ws://127.0.0.1:%d" % net.port)
	check("明文 WS 发起连接", err, OK)
	if err != OK:
		net.stop()
		quit(1)
		return

	var t0 := Time.get_ticks_msec()
	while ws.get_ready_state() != WebSocketPeer.STATE_OPEN \
			and Time.get_ticks_msec() - t0 < 5000:
		net.poll()
		ws.poll()
		await create_timer(0.02).timeout
	check("明文 WS 已打开", ws.get_ready_state(), WebSocketPeer.STATE_OPEN)
	if ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
		net.stop()
		quit(1)
		return

	ws.send_text(JSON.stringify({"protocol": 1, "type": "lobby_hello", "reqId": "plain-1"}))
	var reply: Dictionary = {}
	var t1 := Time.get_ticks_msec()
	while reply.is_empty() and Time.get_ticks_msec() - t1 < 5000:
		net.poll()
		ws.poll()
		while ws.get_available_packet_count() > 0:
			var parsed = JSON.parse_string(ws.get_packet().get_string_from_utf8())
			if parsed is Dictionary:
				reply = parsed
		await create_timer(0.02).timeout
	check("明文入口返回 lobby_result", str(reply.get("type", "")), "lobby_result")
	check("明文入口 hello 成功", bool(reply.get("ok", false)), true)
	check("明文入口协议版本", int(reply.get("protocol", 0)), 1)

	ws.close()
	net.stop()
	print("%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
