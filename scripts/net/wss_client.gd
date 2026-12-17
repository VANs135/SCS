extends RefCounted

## 好友直连的客机端：WebSocketPeer + 邀请里的证书固定。
##
## 接受两种入参：
##   1. direct_host.make_invite() 的字典（host/port/certPem/commonName/token）；
##   2. 手动填的同一组字段。
## 证书只信邀请里那一张，不做 client_unsafe；证书或域名不符时握手失败。

const Proto = preload("res://scripts/net/protocol.gd")

var ws: WebSocketPeer = null
var seat := ""
var match_id := ""
var token := ""
var url := ""
var opened := false
var closed := false
var last_error := ""
var inbox: Array = []
var latency_ms := 0
var _outbox: Array = []
var _inbox_due: Array = []


func connect_invite(invite: Dictionary, seat_id: String) -> Dictionary:
	if str(invite.get("kind", "")) != "scs-direct-invite":
		return {"ok": false, "error": "不是 SCS 直连邀请"}
	var host := str(invite.get("host", ""))
	var port := int(invite.get("port", 0))
	var pem := str(invite.get("certPem", ""))
	if host == "" or port <= 0 or pem == "":
		return {"ok": false, "error": "邀请缺少地址、端口或证书"}
	seat = seat_id
	match_id = str(invite.get("matchId", ""))
	token = str(invite.get("token", ""))
	return _open(host, port, pem, str(invite.get("commonName", "SCS Direct")))


func connect_to(host: String, port: int, cert_pem: String,
		seat_id: String, token_text: String, match_id_text: String,
		common_name: String = "SCS Direct") -> Dictionary:
	seat = seat_id
	token = token_text
	match_id = match_id_text
	return _open(host, port, cert_pem, common_name)


func _open(host: String, port: int, cert_pem: String, common_name: String) -> Dictionary:
	var tls: TLSOptions = null
	if cert_pem.strip_edges() == "":
		# 公有 CA 入口（公网大厅走 Cloudflare 隧道时没有固定自签证书）：
		# 交回系统/内置根证书链校验主机名，不再做证书固定。
		tls = TLSOptions.client()
	else:
		var cert := X509Certificate.new()
		if cert.load_from_string(cert_pem) != OK:
			last_error = "邀请里的证书无法读取"
			return {"ok": false, "error": last_error}
		tls = TLSOptions.client(cert, common_name)
	if tls == null:
		last_error = "无法建立证书固定"
		return {"ok": false, "error": last_error}
	ws = WebSocketPeer.new()
	ws.set_inbound_buffer_size(1 << 20)
	ws.set_outbound_buffer_size(1 << 20)
	url = "wss://%s:%d" % [host, port]
	var err := ws.connect_to_url(url, tls)
	if err != OK:
		last_error = "无法连接 %s（%s）" % [url, error_string(err)]
		ws = null
		return {"ok": false, "error": last_error}
	closed = false
	opened = false
	return {"ok": true, "url": url}


## 传输层接口：attach 只检查握手是否已完成；真正的 hello 由 ClientSession 发。
func attach(_seat: String) -> Dictionary:
	if ws == null:
		return {"ok": false, "code": Proto.ERR_NOT_JOINED, "detail": last_error}
	if not opened:
		return {"ok": false, "code": Proto.ERR_FUTURE_SEQ, "detail": "连接还在握手"}
	return {"ok": true}


func detach(_seat: String) -> void:
	close()


func close() -> void:
	if ws != null and ws.get_ready_state() != WebSocketPeer.STATE_CLOSED:
		ws.close(1000, "bye")
	closed = true
	opened = false


func send(_seat: String, msg: Dictionary) -> Dictionary:
	if ws == null or not opened:
		return {"ok": false, "code": Proto.ERR_NOT_JOINED, "detail": "连接未就绪"}
	var text := JSON.stringify(msg)
	if latency_ms > 0:
		_outbox.append({"text": text, "due": Time.get_ticks_msec() + latency_ms})
	else:
		ws.send_text(text)
	return {"ok": true}


func poll(_seat: String) -> Array:
	if ws == null:
		return []
	_flush_outbox()
	ws.poll()
	var now := Time.get_ticks_msec()
	var state := ws.get_ready_state()
	if state == WebSocketPeer.STATE_OPEN:
		opened = true
	while ws.get_available_packet_count() > 0:
		var text := ws.get_packet().get_string_from_utf8()
		var parsed = JSON.parse_string(text)
		if parsed is Dictionary:
			if latency_ms > 0:
				_inbox_due.append({"msg": parsed, "due": now + latency_ms})
			else:
				inbox.append(parsed)
	_flush_inbox(now)
	if state == WebSocketPeer.STATE_CLOSED:
		if not closed:
			last_error = "连接已断开（%d %s）" % [ws.get_close_code(), ws.get_close_reason()]
		closed = true
		opened = false
	return take_inbox()


## 调试/验收用的单向延迟：只影响 WSS 客机链路，默认 0 时完全走原路径。
func _flush_outbox() -> void:
	var now := Time.get_ticks_msec()
	var remain: Array = []
	for entry in _outbox:
		if int(entry.get("due", 0)) <= now:
			if ws != null and ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
				ws.send_text(str(entry.get("text", "")))
			# 未连上时到期即丢弃，不留在队列里阻塞后续排空。
		else:
			remain.append(entry)
	_outbox = remain


func _flush_inbox(now: int) -> void:
	var remain: Array = []
	for entry in _inbox_due:
		if int(entry.get("due", 0)) <= now:
			inbox.append(entry.get("msg"))
		else:
			remain.append(entry)
	_inbox_due = remain


func take_inbox() -> Array:
	var out := inbox
	inbox = []
	return out


func is_open() -> bool:
	return opened and ws != null and ws.get_ready_state() == WebSocketPeer.STATE_OPEN
