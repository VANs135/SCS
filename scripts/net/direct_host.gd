extends RefCounted

## 好友直连的房主端：TCPServer + 自签证书 + StreamPeerTLS + WebSocketPeer。
##
## 口径按《SCS联机方案》3.3：邀请里带地址、端口、证书和一次性入席凭证；
## 客户端按邀请里的证书固定信任（TLSOptions.client），不做跳过校验的连接。
## 房主自己的操作也应通过同一个 MatchSession，本类只负责把远端席位接进来。
##
## 首版只允许一个对局进程（MatchSession 独占），避免 HexGrid 静态地图串图。

const Proto = preload("res://scripts/net/protocol.gd")
const COMMON_NAME := "SCS Direct"
const CERT_DIR := "user://net_direct"
const KEY_PATH := "user://net_direct/host_key.pem"
const CERT_PATH := "user://net_direct/host_cert.pem"
const HANDSHAKE_TIMEOUT := 12.0
const MAX_PENDING := 64

var session = null
var server: TCPServer = null
var port := 0
var cert: X509Certificate = null
var key: CryptoKey = null
var cert_pem := ""
var match_id := ""
var last_error := ""
var join_tokens := {}       # seat -> token（邀请用，首次入席后作废）
var resume_tokens := {}     # seat -> token（重连用）
var consumed := {}          # seat -> bool
var join_expiry := {}       # seat -> unix time
var peers := {}             # seat -> {ws, tls, seat}
var pending: Array = []     # 未完成 TLS/WS 握手的连接
var local_boxes := {}       # seat -> Array，房主本机席位的收件箱
var local_seat := ""        # 房主本机固定席位；其他席位只能从网络入席
var stopped := false
## 心跳只服务连接与资源回收，不推进棋局。正式网络默认 10 秒一次，30 秒无响应掉线。
var heartbeat_interval_ms := 10000
var offline_timeout_ms := 30000
var _last_beat := 0

func start(session_ref, listen_port: int = 7777) -> Dictionary:
	session = session_ref
	match_id = str(session.match_id)
	if not _load_or_make_cert():
		return {"ok": false, "error": last_error}
	server = TCPServer.new()
	var err := server.listen(listen_port, "0.0.0.0")
	if err != OK:
		last_error = "端口 %d 无法监听（%s）" % [listen_port, error_string(err)]
		server = null
		return {"ok": false, "error": last_error, "code": "PORT_BUSY"}
	port = server.get_local_port()
	_load_or_make_tokens()
	stopped = false
	return {"ok": true, "port": port, "certPem": cert_pem, "commonName": COMMON_NAME}


## 房主本机席位：与远端走同一个 MatchSession，结果同时分给本机与网络席位。
func local_attach(seat: String) -> Dictionary:
	if not session.seats.has(seat):
		return {"ok": false, "code": Proto.ERR_NOT_JOINED}
	if local_seat != "" and local_seat != seat:
		return {"ok": false, "code": Proto.ERR_WRONG_SEAT}
	local_seat = seat
	if not local_boxes.has(seat):
		local_boxes[seat] = []
	return {"ok": true}


func local_poll(seat: String) -> Array:
	if not local_boxes.has(seat):
		return []
	var out: Array = local_boxes.get(seat, [])
	local_boxes[seat] = []
	return out


func local_send(seat: String, msg) -> Dictionary:
	if not local_boxes.has(seat):
		return {"ok": false, "code": Proto.ERR_NOT_JOINED}
	var env: Dictionary = Proto.validate(msg)
	if not bool(env.get("ok", false)):
		return _local_reject(seat, str(env.get("error", Proto.ERR_BAD_ENVELOPE)))
	var type := str(env.get("type", ""))
	if type == Proto.T_HELLO:
		local_boxes[seat].append(_welcome(seat))
		return {"ok": true}
	if type == Proto.T_PING:
		local_boxes[seat].append(Proto.build(Proto.T_PONG,
			{"matchId": match_id, "seq": int(session.seq)}))
		return {"ok": true}
	if type == Proto.T_RESYNC:
		local_boxes[seat].append(_welcome(seat, "resync"))
		return {"ok": true}
	if type != Proto.T_COMMAND and type != Proto.T_ANSWER:
		return _local_reject(seat, Proto.ERR_UNKNOWN_TYPE)
	var missing := _first_offline_seat()
	if missing != "":
		_local_reject(seat, Proto.ERR_PAUSED, "席位 %s 掉线，对局已暂停" % missing)
		return {"ok": false, "code": Proto.ERR_PAUSED}
	var r: Dictionary = session.submit(msg)
	if bool(r.get("ok", false)):
		_dispatch_messages(r.get("messages", {}) as Dictionary)
		return {"ok": true, "seq": int(r.get("seq", session.seq))}
	return _local_reject(seat, str(r.get("code", Proto.ERR_ILLEGAL)))


func _dispatch_messages(messages: Dictionary) -> void:
	for target in messages.keys():
		var t := str(target)
		if not _send_seat(t, messages[target]) and local_boxes.has(t):
			local_boxes[t].append(messages[target])


func _local_reject(seat: String, code: String, detail: String = "") -> Dictionary:
	local_boxes[seat].append(Proto.make_rejected(match_id, int(session.seq), code, detail))
	return {"ok": false, "code": code}


## 生成给某一席的邀请。host 填对方可达地址（局域网 IP、域名或公网地址）。
func make_invite(seat: String, host: String, ttl_sec: int = 1800) -> Dictionary:
	if not join_tokens.has(seat):
		return {"ok": false, "error": "没有这一席"}
	# 旧邀请已经用过：换一张新的一次性凭证，续局仍走 resume_tokens。
	if bool(consumed.get(seat, false)):
		join_tokens[seat] = _random_token()
		consumed[seat] = false
		_save_tokens()
	var expires := int(Time.get_unix_time_from_system()) + maxi(60, ttl_sec)
	join_expiry[seat] = expires
	_save_tokens()
	return {
		"protocol": Proto.VERSION,
		"kind": "scs-direct-invite",
		"matchId": match_id,
		"seat": seat,
		"host": host,
		"port": port,
		"certPem": cert_pem,
		"commonName": COMMON_NAME,
		"token": str(join_tokens[seat]),
		"expires": expires,
		"workId": str(session.work_id),
		"scenarioId": str(session.scenario_id),
		"contentDigest": str(session.content.get("digest", "")),
	}


func stop() -> void:
	stopped = true
	for seat in peers.keys():
		_close_peer(str(seat))
	for c in pending:
		_close_conn(c)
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
		if pending.size() >= MAX_PENDING:
			# 未完成升级的连接不能无限占着对象；正常对局只有两席，64 已很宽。
			tcp.disconnect_from_host()
			continue
		var tls := StreamPeerTLS.new()
		var e := tls.accept_stream(tcp, TLSOptions.server(key, cert))
		if e != OK:
			tcp.disconnect_from_host()
			continue
		pending.append({"tcp": tcp, "tls": tls, "ws": null, "seat": "",
			"authed": false, "born": Time.get_ticks_msec()})
	for c in pending.duplicate():
		_poll_conn(c)
	# 完成入席的连接会从 pending 移到 peers；两处都要泵，避免已建立连接
	# 只靠 pending 存活，连接池被累计连接耗尽。
	for c in peers.duplicate().values():
		_poll_conn(c)
	_heartbeat(Time.get_ticks_msec())


func _heartbeat(now: int) -> void:
	if now - _last_beat >= heartbeat_interval_ms:
		_last_beat = now
		for seat in peers.keys():
			var c = peers[seat]
			_send_conn(c, Proto.build(Proto.T_PING, {
				"matchId": match_id, "seq": int(session.seq)}))
	for seat in peers.keys():
		var c = peers[seat]
		if now - int(c.get("last_seen", now)) > offline_timeout_ms:
			last_error = "席位 %s 心跳超时" % str(seat)
			_close_peer(str(seat))


## 房主本机席位常在线；远端席位只有在完成入席后才算在线。
func is_seat_online(seat: String) -> bool:
	if local_boxes.has(seat):
		return true
	return peers.has(seat)


## 还有哪一席没在线；有则整局暂停，避免一方掉线时另一方继续推局面。
func _first_offline_seat() -> String:
	for seat in session.seats.keys():
		var s := str(seat)
		if not is_seat_online(s):
			return s
	return ""


func _poll_conn(c: Dictionary) -> void:
	var now := Time.get_ticks_msec()
	# accept_stream() 只代表 TLS 已交棒；WS 升级可能永远停在 CONNECTING。
	# 只有在 WS 真正 OPEN 之后才停止握手计时，避免半开连接长期占用对象。
	if not bool(c.get("ws_open", false)) and now - int(c.get("born", now)) > int(HANDSHAKE_TIMEOUT * 1000.0):
		_drop_conn(c)
		return
	var tls: StreamPeerTLS = c.get("tls")
	var status := tls.get_status()
	if status == StreamPeerTLS.STATUS_DISCONNECTED:
		_drop_conn(c)
		return
	if status == StreamPeerTLS.STATUS_ERROR \
			or status == StreamPeerTLS.STATUS_ERROR_HOSTNAME_MISMATCH:
		_drop_conn(c)
		return
	if status == StreamPeerTLS.STATUS_HANDSHAKING:
		tls.poll()
		status = tls.get_status()
	if status != StreamPeerTLS.STATUS_CONNECTED:
		return
	var ws: WebSocketPeer = c.get("ws")
	if ws == null:
		c["ws"] = WebSocketPeer.new()
		ws = c["ws"]
		c["ws_open"] = false
		ws.set_inbound_buffer_size(1 << 20)
		ws.set_outbound_buffer_size(1 << 20)
		var e := ws.accept_stream(tls)
		if e != OK:
			_drop_conn(c)
			return
		c["established"] = true
	ws.poll()
	var state := ws.get_ready_state()
	if state == WebSocketPeer.STATE_CLOSED:
		_drop_conn(c)
		return
	if state != WebSocketPeer.STATE_OPEN:
		return
	c["ws_open"] = true
	while ws.get_available_packet_count() > 0:
		_on_packet(c, ws.get_packet().get_string_from_utf8())


func _on_packet(c: Dictionary, text: String) -> void:
	c["last_seen"] = Time.get_ticks_msec()
	if text.length() > 65536:
		_reject_conn(c, Proto.ERR_BAD_ENVELOPE, "消息过长")
		return
	var parsed = JSON.parse_string(text)
	if not parsed is Dictionary:
		_reject_conn(c, Proto.ERR_BAD_ENVELOPE)
		return
	var msg: Dictionary = parsed
	var env: Dictionary = Proto.validate(msg)
	if not bool(env.get("ok", false)):
		_reject_conn(c, str(env.get("error", Proto.ERR_BAD_ENVELOPE)))
		return
	var type := str(env.get("type", ""))
	if type == Proto.T_HELLO:
		_hello(c, msg)
		return
	if not bool(c.get("authed", false)):
		_reject_conn(c, Proto.ERR_NOT_JOINED, "先完成入席")
		return
	# 心跳回执不带席位（协议里的 pong 只有 matchId/seq）；它只是探活，
	# 不能拿席位校验把已认证连接踢掉，否则空闲一小会儿就会被判掉线。
	if type == Proto.T_PONG:
		return
	if str(msg.get("seat", "")) != str(c.get("seat", "")):
		_reject_conn(c, Proto.ERR_WRONG_SEAT, "席位与连接不符")
		return
	if str(msg.get("matchId", match_id)) != match_id:
		_reject_conn(c, Proto.ERR_NOT_JOINED, "对局编号不符")
		return
	if type == Proto.T_PING:
		_send_conn(c, Proto.build(Proto.T_PONG, {"matchId": match_id, "seq": int(session.seq)}))
		return
	if type == Proto.T_PONG:
		return
	if type != Proto.T_COMMAND and type != Proto.T_ANSWER:
		_reject_conn(c, Proto.ERR_UNKNOWN_TYPE)
		return
	var missing := _first_offline_seat()
	if missing != "":
		_reject_conn(c, Proto.ERR_PAUSED, "席位 %s 掉线，对局已暂停" % missing)
		return
	var r: Dictionary = session.submit(msg)
	if bool(r.get("ok", false)):
		_dispatch_messages(r.get("messages", {}) as Dictionary)
		if not (r.get("messages", {}) as Dictionary).has(str(c.get("seat", ""))):
			_send_conn(c, _welcome(str(c.get("seat", ""))), false)
		return
	var rej = r.get("message", {})
	if rej is Dictionary and not (rej as Dictionary).is_empty():
		_send_conn(c, rej)
	else:
		_reject_conn(c, str(r.get("code", Proto.ERR_ILLEGAL)))


func _hello(c: Dictionary, msg: Dictionary) -> void:
	var seat := str(msg.get("seat", ""))
	if not session.seats.has(seat):
		_reject_conn(c, Proto.ERR_NOT_JOINED, "没有这一席")
		return
	if str(msg.get("matchId", match_id)) != match_id:
		_reject_conn(c, Proto.ERR_NOT_JOINED, "对局编号不符")
		return
	var token := str(msg.get("token", ""))
	var is_join := _token_eq(token, str(join_tokens.get(seat, ""))) \
		and not bool(consumed.get(seat, false))
	var is_resume := _token_eq(token, str(resume_tokens.get(seat, "")))
	if is_join and int(join_expiry.get(seat, 0)) > 0 \
			and int(Time.get_unix_time_from_system()) > int(join_expiry.get(seat, 0)):
		_reject_conn(c, Proto.ERR_NOT_JOINED, "邀请已过期，请让房主重发")
		return
	if not is_join and not is_resume:
		_reject_conn(c, Proto.ERR_NOT_JOINED, "入席凭证无效或已使用")
		return
	if is_join:
		consumed[seat] = true
		_save_tokens()
	# 同一席位新连接接管，旧连接立即失效。
	if peers.has(seat):
		_close_peer(seat)
	c["seat"] = seat
	c["authed"] = true
	c["last_seen"] = Time.get_ticks_msec()
	peers[seat] = c
	# 已认证连接不再占握手池；后续由 poll() 的 peers 循环继续泵。
	pending.erase(c)
	var w := _welcome(seat)
	_send_conn(c, w)
	c["last_seq"] = int(session.seq)


func _welcome(seat: String, reason: String = "") -> Dictionary:
	var msg := Proto.build(Proto.T_WELCOME, {
		"matchId": match_id,
		"seat": seat,
	        "side": str(session.seat_side(seat)),
		"seq": int(session.seq),
		"view": session.view_for(seat),
		"decision": session._public_decision(seat),
		"resumeToken": str(resume_tokens.get(seat, "")),
	})
	if reason != "":
		msg["reason"] = reason
	return msg


func _send_seat(seat: String, msg: Dictionary) -> bool:
	var c = peers.get(seat)
	if c == null:
		return false
	return _send_conn(c, msg)


func _send_conn(c: Dictionary, msg: Dictionary, check_state: bool = true) -> bool:
	var ws: WebSocketPeer = c.get("ws")
	if ws == null:
		return false
	if check_state and ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return false
	var send_err := ws.send_text(JSON.stringify(msg))
	# 发送后立即泵一次，保证大帧（welcome 含本席局面）不必等下一轮 poll 才出站。
	ws.poll()
	return send_err == OK


func _reject_conn(c: Dictionary, code: String, detail: String = "") -> void:
	last_error = "%s %s" % [code, detail]
	_send_conn(c, Proto.make_rejected(match_id, int(session.seq), code, detail))


func _drop_conn(c: Dictionary) -> void:
	var seat := str(c.get("seat", ""))
	if seat != "" and peers.has(seat) and peers[seat] == c:
		peers.erase(seat)
	_close_conn(c)
	if not pending.has(c):
		return
	pending.erase(c)


func _close_conn(c: Dictionary) -> void:
	var ws: WebSocketPeer = c.get("ws")
	if ws != null:
		ws.close(1000, "bye")
	var tls: StreamPeerTLS = c.get("tls")
	if tls != null and tls.get_status() != StreamPeerTLS.STATUS_DISCONNECTED:
		tls.disconnect_from_stream()


func _close_peer(seat: String) -> void:
	var c = peers.get(seat)
	if c == null:
		return
	peers.erase(seat)
	_close_conn(c)
	if pending.has(c):
		pending.erase(c)


func _tokens_path() -> String:
	return "%s/tokens_%s.json" % [CERT_DIR, match_id]


## 凭证是本机文件，不进对局存档、也不下发对手；房主重启后原席还能认领。
func _load_or_make_tokens() -> void:
	local_boxes.clear()
	join_tokens.clear()
	resume_tokens.clear()
	consumed.clear()
	join_expiry.clear()
	var parsed = null
	var token_path := _tokens_path()
	if FileAccess.file_exists(token_path):
		var f := FileAccess.open(token_path, FileAccess.READ)
		if f != null:
			parsed = JSON.parse_string(f.get_as_text())
			f.close()
	if parsed is Dictionary:
		var d: Dictionary = parsed
		for k in d.get("join", {}):
			join_tokens[str(k)] = str((d.get("join", {}) as Dictionary)[k])
		for k in d.get("resume", {}):
			resume_tokens[str(k)] = str((d.get("resume", {}) as Dictionary)[k])
		for k in d.get("consumed", {}):
			consumed[str(k)] = bool((d.get("consumed", {}) as Dictionary)[k])
		for k in d.get("expiry", {}):
			join_expiry[str(k)] = int((d.get("expiry", {}) as Dictionary)[k])
	for seat in session.seats.keys():
		var s := str(seat)
		if local_seat != "" and s == local_seat:
			local_boxes[s] = []
		if not join_tokens.has(s) or str(join_tokens[s]) == "":
			join_tokens[s] = _random_token()
		if not resume_tokens.has(s) or str(resume_tokens[s]) == "":
			resume_tokens[s] = _random_token()
		if not consumed.has(s):
			consumed[s] = false
		if not join_expiry.has(s):
			join_expiry[s] = 0
	_save_tokens()


func _save_tokens() -> void:
	DirAccess.make_dir_recursive_absolute(CERT_DIR)
	var f := FileAccess.open(_tokens_path(), FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify({
		"join": join_tokens, "resume": resume_tokens,
		"consumed": consumed, "expiry": join_expiry,
	}, "  "))
	f.close()


func _load_or_make_cert() -> bool:
	DirAccess.make_dir_recursive_absolute(CERT_DIR)
	cert = X509Certificate.new()
	key = CryptoKey.new()
	if FileAccess.file_exists(KEY_PATH) and FileAccess.file_exists(CERT_PATH):
		if key.load(KEY_PATH) == OK and cert.load(CERT_PATH) == OK:
			cert_pem = _clean_pem(cert.save_to_string())
			return cert_pem != ""
	var crypto := Crypto.new()
	key = crypto.generate_rsa(2048)
	if key == null:
		last_error = "无法生成本机证书私钥"
		return false
	cert = crypto.generate_self_signed_certificate(
		key, "CN=%s,O=SCS" % COMMON_NAME, "20260101000000", "20360101000000")
	if cert == null:
		last_error = "无法生成本机自签证书"
		return false
	if key.save(KEY_PATH) != OK or cert.save(CERT_PATH) != OK:
		last_error = "证书无法写入 %s" % CERT_DIR
		return false
	cert_pem = _clean_pem(cert.save_to_string())
	return cert_pem != ""


## save_to_string() 返回的 PEM 末尾会多带一个非 UTF-8 字节，序列化进 JSON 后
## 变成 U+FFFD（邀请里能看到“77+9”）。邀请要走 base64 + 剪贴板，安卓端
## x509_cert_from_pem 对这种尾巴比桌面更敏感，所以只保留到 END 行。
func _clean_pem(raw: String) -> String:
	var marker := "-----END CERTIFICATE-----"
	var at := raw.find(marker)
	if at < 0:
		return raw.strip_edges()
	return raw.substr(0, at + marker.length()) + "\n"


func _random_token() -> String:
	var b := Crypto.new().generate_random_bytes(16)
	return b.hex_encode()


func _token_eq(a: String, b: String) -> bool:
	if a == "" or b == "":
		return false
	return Crypto.new().constant_time_compare(a.to_utf8_buffer(), b.to_utf8_buffer())
