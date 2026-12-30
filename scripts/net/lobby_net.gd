extends RefCounted

## M3 大厅网络入口：TLS + WebSocket，把请求转给 NetLobbyService。
##
## 与 DirectHost 用同一套证书与 WS 口径；大厅不持有棋局，只认房间与席位凭证。
## 所有请求都带 reqId；响应同 reqId 原样返回，客户端可按请求配对。

const ServiceScript = preload("res://scripts/net/lobby_service.gd")
const Proto = preload("res://scripts/net/protocol.gd")

const CERT_DIR := "user://net_lobby"
const KEY_PATH := "user://net_lobby/lobby_key.pem"
const CERT_PATH := "user://net_lobby/lobby_cert.pem"
const COMMON_NAME := "SCS Lobby"
const MAX_FRAME := 65536

var service = null
var server: TCPServer = null
var port := 0
var key: CryptoKey = null
var cert: X509Certificate = null
var cert_pem := ""
var plain_ws := false
var bind_host := "0.0.0.0"
var common_name := COMMON_NAME
var pending: Array = []
var peers: Array = []
var last_error := ""
var stopped := false
var started_at := 0
var starter: Callable = Callable()   # 开局后由大厅主进程拉起裁判；参数为 start 结果
var lease_interval_ms := 2000
var _next_lease_ms := 0


func start(service_ref = null, listen_port: int = 7788, options: Dictionary = {}) -> Dictionary:
	service = service_ref if service_ref != null else ServiceScript.new()
	plain_ws = bool(options.get("plainWs", false))
	bind_host = str(options.get("bindHost", "127.0.0.1" if plain_ws else "0.0.0.0"))
	common_name = str(options.get("commonName", COMMON_NAME))
	if not plain_ws:
		if not _load_or_make_cert():
			return {"ok": false, "error": last_error}
	else:
		# 反向代理在本机终止 TLS 时，大厅只接受回环上的明文 WebSocket。
		cert_pem = ""
	server = TCPServer.new()
	var err := server.listen(listen_port, bind_host)
	if err != OK:
		last_error = "大厅端口 %d 无法监听（%s）" % [listen_port, error_string(err)]
		server = null
		return {"ok": false, "error": last_error, "code": "PORT_BUSY"}
	port = server.get_local_port()
	stopped = false
	started_at = Time.get_ticks_msec()
	_next_lease_ms = started_at + lease_interval_ms
	return {"ok": true, "port": port, "certPem": cert_pem, "commonName": common_name}


func stop() -> void:
	stopped = true
	for c in peers + pending:
		_close_conn(c)
	peers.clear()
	pending.clear()
	if server != null:
		server.stop()
		server = null


func poll() -> void:
	if stopped or server == null:
		return
	while server.is_connection_available():
		var tcp: StreamPeerTCP = server.take_connection()
		if tcp == null:
			continue
		var conn := {"tcp": tcp, "tls": null, "ws": null, "born": Time.get_ticks_msec()}
		if not plain_ws:
			var tls := StreamPeerTLS.new()
			if tls.accept_stream(tcp, TLSOptions.server(key, cert)) != OK:
				tcp.disconnect_from_host()
				continue
			conn["tls"] = tls
		pending.append(conn)
	for c in pending.duplicate():
		_poll_conn(c)
	for c in peers.duplicate():
		_poll_conn(c)
	var now := Time.get_ticks_msec()
	for c in peers.duplicate():
		if now - int(c.get("last_seen", now)) > 30000:
			_drop(c)
	if service != null and service.has_method("refresh_leases") and now >= _next_lease_ms:
		_next_lease_ms = now + lease_interval_ms
		service.refresh_leases()


func _poll_conn(c: Dictionary) -> void:
	var now := Time.get_ticks_msec()
	if not c.has("established") and now - int(c.get("born", now)) > 10000:
		_drop(c)
		return
	var stream: StreamPeer = c.get("tcp")
	if not plain_ws:
		var tls: StreamPeerTLS = c.get("tls")
		var status := tls.get_status()
		if status == StreamPeerTLS.STATUS_DISCONNECTED or status == StreamPeerTLS.STATUS_ERROR \
				or status == StreamPeerTLS.STATUS_ERROR_HOSTNAME_MISMATCH:
			_drop(c)
			return
		if status == StreamPeerTLS.STATUS_HANDSHAKING:
			tls.poll()
			status = tls.get_status()
		if status != StreamPeerTLS.STATUS_CONNECTED:
			return
		stream = tls
	var ws: WebSocketPeer = c.get("ws")
	if ws == null:
		ws = WebSocketPeer.new()
		ws.set_inbound_buffer_size(1 << 20)
		ws.set_outbound_buffer_size(1 << 20)
		if ws.accept_stream(stream) != OK:
			_drop(c)
			return
		c["ws"] = ws
		c["last_seen"] = Time.get_ticks_msec()
		c["established"] = true
		peers.append(c)
		pending.erase(c)
	ws.poll()
	var state := ws.get_ready_state()
	if state == WebSocketPeer.STATE_CLOSED:
		_drop(c)
		return
	if state != WebSocketPeer.STATE_OPEN:
		return
	while ws.get_available_packet_count() > 0:
		_on_packet(c, ws.get_packet().get_string_from_utf8())


func _on_packet(c: Dictionary, text: String) -> void:
	c["last_seen"] = Time.get_ticks_msec()
	if text.length() > MAX_FRAME:
		_send(c, {"protocol": Proto.VERSION, "type": "lobby_result", "ok": false,
			"code": Proto.ERR_BAD_ENVELOPE, "error": "消息过长"})
		return
	var parsed = JSON.parse_string(text)
	if not parsed is Dictionary:
		_send(c, {"protocol": Proto.VERSION, "type": "lobby_result", "ok": false,
			"code": Proto.ERR_BAD_ENVELOPE, "error": "消息不是对象"})
		return
	var req: Dictionary = parsed
	var type := str(req.get("type", ""))
	var req_id := str(req.get("reqId", ""))
	if type == "lobby_ping":
		_send(c, {"protocol": Proto.VERSION, "type": "lobby_pong", "reqId": req_id,
			"t": int(Time.get_ticks_msec())})
		return
	var r: Dictionary = _dispatch(type, req, c)
	r["protocol"] = Proto.VERSION
	r["type"] = "lobby_result"
	r["reqId"] = req_id
	_send(c, r)


func _dispatch(type: String, req: Dictionary, c: Dictionary = {}) -> Dictionary:
	if service == null:
		return {"ok": false, "code": "NO_SERVICE", "error": "大厅还没启动"}
	match type:
		"lobby_hello":
			return {"ok": true, "name": "SCS Lobby", "protocol": Proto.VERSION,
				"rooms": service.list_rooms(str(req.get("workFilter", "")))}
		"lobby_list":
			return {"ok": true, "rooms": service.list_rooms(str(req.get("workFilter", "")))}
		"lobby_room":
			# 客户端每秒轮询一次房间；带席位凭证的轮询顺带续在线标记，
			# 否则大厅重启或连接迁移后席位会一直是旧状态。
			var room_token := str(req.get("token", ""))
			var room_code := str(req.get("code", ""))
			_bind_seat_token(c, room_token)
			var by_code: Dictionary = service.get_by_code(room_code)
			if by_code.is_empty():
				return {"ok": false, "code": "NO_ROOM", "error": "房号不存在"}
			var out := {"ok": true, "room": by_code}
			var my_seat: String = service.seat_in_room(room_code, room_token)
			if my_seat != "":
				out["seat"] = my_seat
			return out
		"lobby_create":
			var raw_ai = req.get("aiSides", {})
			if not raw_ai is Dictionary:
				return {"ok": false, "code": "BAD_CONFIG", "error": "aiSides 必须是 {阵营: 难度}"}
			var created: Dictionary = service.create_room(str(req.get("player", "")),
				str(req.get("workId", "")), str(req.get("scenarioId", "")),
				str(req.get("contentDigest", "")), str(req.get("side", "")),
				str(req.get("name", "")), bool(req.get("public", false)),
				int(req.get("seed", 0)), int(req.get("maxPerSide", 1)), raw_ai)
			if bool(created.get("ok", false)):
				_bind_seat_token(c, str(created.get("token", "")))
			return created
		"lobby_join":
			var joined: Dictionary = service.join_room(str(req.get("code", "")),
				str(req.get("player", "")), str(req.get("inviteToken", "")),
				str(req.get("contentDigest", "")), str(req.get("side", "")))
			if bool(joined.get("ok", false)):
				_bind_seat_token(c, str(joined.get("token", "")))
			return joined
		"lobby_ready":
			_bind_seat_token(c, str(req.get("token", "")))
			return service.set_ready(str(req.get("token", "")),
				bool(req.get("ready", false)), int(req.get("rev", -1)))
		"lobby_update":
			_bind_seat_token(c, str(req.get("token", "")))
			var patch = req.get("patch", {})
			if not patch is Dictionary:
				return {"ok": false, "code": "BAD_CONFIG", "error": "房间配置无效"}
			return service.update_room(str(req.get("token", "")), patch,
				int(req.get("rev", -1)))
		"lobby_side_reply":
			_bind_seat_token(c, str(req.get("token", "")))
			return service.reply_side(str(req.get("token", "")),
				bool(req.get("accept", false)), int(req.get("rev", -1)))
		"lobby_switch_side":
			_bind_seat_token(c, str(req.get("token", "")))
			return service.switch_side(str(req.get("token", "")),
				int(req.get("rev", -1)))
		"lobby_match":
			_bind_seat_token(c, str(req.get("token", "")))
			return service.match_for_seat(str(req.get("token", "")))
		"lobby_start":
			_bind_seat_token(c, str(req.get("token", "")))
			var started: Dictionary = service.start_match(str(req.get("token", "")))
			# 重复开局只返回同一编号；已经开始的那一席不能再拉起第二个裁判进程。
			if not bool(started.get("ok", false)) or bool(started.get("duplicate", false)):
				return started
			if not starter.is_valid():
				return _start_failed(str(req.get("token", "")), started,
					"裁判启动器不可用")
			var extra = starter.call(started)
			if not extra is Dictionary:
				return _start_failed(str(req.get("token", "")), started,
					"裁判启动器返回无效结果")
			if not bool((extra as Dictionary).get("ok", true)):
				var starter_error := str((extra as Dictionary).get("error", ""))
				if starter_error == "":
					starter_error = "裁判启动失败"
				return _start_failed(str(req.get("token", "")), started, starter_error)
			var invites = (extra as Dictionary).get("invites", {})
			if not invites is Dictionary or (invites as Dictionary).is_empty():
				return _start_failed(str(req.get("token", "")), started,
					"裁判没有生成本局邀请")
			var attached: Dictionary = service.attach_match(str(req.get("token", "")),
				str(started.get("matchId", "")), invites, int(extra.get("port", 0)),
				int(extra.get("pid", 0)), str(extra.get("invitePath", "")),
				str(extra.get("configPath", "")), str(extra.get("leasePath", "")),
				str(extra.get("leaseToken", "")))
			if not bool(attached.get("ok", false)):
				var attach_error := str(attached.get("error", ""))
				if attach_error == "":
					attach_error = str(attached.get("code", "邀请挂载失败"))
				return _start_failed(str(req.get("token", "")), started, attach_error)
			started.merge(extra, true)
			# 裁判租约 token 只用于大厅核对裁判进程，不能回给客户端。
			started.erase("leaseToken")
			started.erase("leasePath")
			return started
		"lobby_leave":
			# 等待室房主离开会直接关房；客席与对局中离房只标离线，凭证继续绑在这条连接上，
			# 误点离开后可以直接 lobby_rejoin 回原席，不需要房主踢人。
			var left: Dictionary = service.leave_room(str(req.get("token", "")))
			return left
		"lobby_rejoin":
			var back: Dictionary = service.rejoin_room(str(req.get("token", "")))
			if bool(back.get("ok", false)):
				_bind_seat_token(c, str(req.get("token", "")))
			return back
		"lobby_kick":
			_bind_seat_token(c, str(req.get("token", "")))
			return service.kick_guest(str(req.get("token", "")),
				str(req.get("seat", req.get("targetSeat", "b"))))
		"lobby_online":
			var token := str(req.get("token", ""))
			var online := bool(req.get("online", true))
			_bind_seat_token(c, token, online)
			return service.set_online(token, online)
		"lobby_invite":
			_bind_seat_token(c, str(req.get("token", "")))
			return service.invite_for_host(str(req.get("token", "")))
	return {"ok": false, "code": Proto.ERR_UNKNOWN_TYPE, "error": "大厅不认识这个消息"}


## 把一条已建立的大厅连接绑定到席位凭证。之后该连接断开时，才能把席位
## 从“在线”改成离线；创建/入席成功也会在这里绑定。
func _bind_seat_token(c: Dictionary, token: String, mark_online: bool = true) -> void:
	if c.is_empty() or token == "":
		return
	c["seatToken"] = token
	if mark_online and service != null and service.has_method("set_online"):
		service.set_online(token, true)


func _start_failed(seat_token: String, started: Dictionary, error: String) -> Dictionary:
	var match_id := str(started.get("matchId", ""))
	var aborted: Dictionary = service.abort_start(seat_token, match_id)
	var out := {"ok": false, "code": "START_FAILED", "error": error,
		"matchId": match_id}
	if bool(aborted.get("ok", false)):
		out["room"] = aborted.get("room", {})
	else:
		out["rollbackError"] = str(aborted.get("error", aborted.get("code", "")))
	return out


func _send(c: Dictionary, msg: Dictionary) -> void:
	var ws: WebSocketPeer = c.get("ws")
	if ws == null or ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return
	ws.send_text(JSON.stringify(msg))


func _drop(c: Dictionary) -> void:
	var token := str(c.get("seatToken", ""))
	if token != "" and service != null and service.has_method("set_online"):
		var still_bound := false
		for p in peers:
			if p == c:
				continue
			if str((p as Dictionary).get("seatToken", "")) == token:
				still_bound = true
				break
		if not still_bound:
			service.set_online(token, false)
	var ws: WebSocketPeer = c.get("ws")
	if ws != null and ws.get_ready_state() != WebSocketPeer.STATE_CLOSED:
		ws.close(1000, "bye")
	var tls: StreamPeerTLS = c.get("tls")
	if tls != null and tls.get_status() != StreamPeerTLS.STATUS_DISCONNECTED:
		tls.disconnect_from_stream()
	elif tls == null:
		var tcp: StreamPeerTCP = c.get("tcp")
		if tcp != null:
			tcp.disconnect_from_host()
	peers.erase(c)
	pending.erase(c)


func _close_conn(c: Dictionary) -> void:
	var ws: WebSocketPeer = c.get("ws")
	if ws != null:
		ws.close(1000, "bye")
	var tls: StreamPeerTLS = c.get("tls")
	if tls != null and tls.get_status() != StreamPeerTLS.STATUS_DISCONNECTED:
		tls.disconnect_from_stream()
	elif tls == null:
		var tcp: StreamPeerTCP = c.get("tcp")
		if tcp != null:
			tcp.disconnect_from_host()


func _load_or_make_cert() -> bool:
	DirAccess.make_dir_recursive_absolute(CERT_DIR)
	cert = X509Certificate.new()
	key = CryptoKey.new()
	if FileAccess.file_exists(KEY_PATH) and FileAccess.file_exists(CERT_PATH):
		if key.load(KEY_PATH) == OK and cert.load(CERT_PATH) == OK:
			cert_pem = cert.save_to_string()
			return true
	var crypto := Crypto.new()
	key = crypto.generate_rsa(2048)
	if key == null:
		last_error = "无法生成大厅证书私钥"
		return false
	cert = crypto.generate_self_signed_certificate(
		key, "CN=%s,O=SCS" % COMMON_NAME, "20260101000000", "20360101000000")
	if cert == null:
		last_error = "无法生成大厅自签证书"
		return false
	if key.save(KEY_PATH) != OK or cert.save(CERT_PATH) != OK:
		last_error = "大厅证书无法写入"
		return false
	cert_pem = cert.save_to_string()
	return cert_pem != ""
