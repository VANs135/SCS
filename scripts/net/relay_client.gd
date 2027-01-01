extends RefCounted

## 网页中继客机端：与 wss_client.gd 同一套传输接口（attach / detach / send / poll），
## 走站点的 /relay/* HTTP 中继，不需要自签证书，也不要求房主监听端口。
##
## 只负责把 JSON 文本塞进中继收件队列、按游标拉回；协议、入席、续局全部由
## ClientSession 与房主端 DirectHost 处理，与桌面直连完全一致。

const Proto = preload("res://scripts/net/protocol.gd")
const POLL_MS := 40
const RETRY_BASE_MS := 200
const HTTP_TIMEOUT := 25.0
const BATCH := 64
## 发送体超过该字符数时 gzip+base64 压缩后上行，服务端 /relay/send 识别 {"gzip":...}。
const SEND_GZIP_MIN_CHARS := 4096
## 单批出站文本总字符上限：站点请求体上限 4MB，批量过大回 413 不能无限重发。
const MAX_BATCH_CHARS := 1500000
const MAX_BACKOFF_MS := 3000
## 中继回 404 时不立刻判死：站点重启/实例切换的短暂空窗先退避重试，
## 超过该宽限仍找不到房间才转终态错误交给重连逻辑。
const NOT_FOUND_GRACE_MS := 5000

var seat := ""
var match_id := ""
var token := ""
var url := ""
var opened := false
var closed := false
var last_error := ""
var latency_ms := 0
var inbox: Array = []
## 房主连续离线多久判“房主已离开”。服务端 PEER_ONLINE_MS=8s 之后才会报离线，
## 这里再留 30 秒余量，避免房主切后台/换标签页时被误判。
var peer_gone_ms := 60000

var _base := ""
var _room := ""
var _key := ""
var _tree: Node = null
var _http: HTTPRequest = null
## 发送与长轮询分两条 HTTP 通道：长轮询挂起时仍能立刻提交操作。
var _poll_http: HTTPRequest = null
var _cursor := 0
var _outbox: Array = []
var _sending: Array = []
var _inflight := ""
var _polling := false
var _last_poll_ms := 0
var _retry_at_ms := 0
var _fails := 0
var _poll_retry_at_ms := 0
var _poll_fails := 0
var _dead := false
## 对端在线状态：服务端只在状态变化时通过 200 回 peerOnline，状态不变回 204；
## 因此用“首次看到离线的时间”判断房主是否真的离开，而不是数 200 回包次数。
var _peer_seen_online := false
var _peer_offline_since := 0
var _not_found_since := 0


func _init(tree_node: Node = null) -> void:
	_tree = tree_node


func connect_invite(invite: Dictionary, seat_id: String) -> Dictionary:
	if str(invite.get("kind", "")) != "scs-direct-invite":
		return {"ok": false, "error": "不是 SCS 直连邀请"}
	seat = seat_id
	match_id = str(invite.get("matchId", ""))
	token = str(invite.get("token", ""))
	_room = str(invite.get("room", ""))
	_key = str(invite.get("relayKey", ""))
	var origin := str(invite.get("relayOrigin", "")).strip_edges()
	if OS.has_feature("web"):
		# 网页里直接用当前页面同源地址，站点换域名也不会失效。
		var cur = JavaScriptBridge.eval("location.origin", true)
		if cur is String and str(cur) != "":
			origin = str(cur)
	if origin == "" or _room == "" or _key == "":
		last_error = "中继邀请缺少地址或房间"
		return {"ok": false, "error": last_error}
	var path := str(invite.get("relayPath", "/relay"))
	if not path.begins_with("/"):
		path = "/" + path
	_base = origin.trim_suffix("/") + path
	url = _base
	if _tree == null or not _tree.is_inside_tree():
		last_error = "中继客机缺少场景节点"
		return {"ok": false, "error": last_error}
	_http = HTTPRequest.new()
	_http.timeout = HTTP_TIMEOUT
	# 浏览器 fetch 已透明解压；桌面端开启 gzip，由引擎解压站点压缩的中继回包。
	_http.accept_gzip = not OS.has_feature("web")
	_tree.add_child(_http)
	_http.request_completed.connect(_on_http_done)
	_poll_http = HTTPRequest.new()
	_poll_http.timeout = HTTP_TIMEOUT
	_poll_http.accept_gzip = not OS.has_feature("web")
	_tree.add_child(_poll_http)
	_poll_http.request_completed.connect(_on_poll_done)
	closed = false
	# HTTP 中继没有握手阶段：邀请校验通过即可发送 HELLO，不能等第一次长轮询回包。
	opened = true
	_dead = false
	_fails = 0
	_retry_at_ms = 0
	_poll_fails = 0
	_poll_retry_at_ms = 0
	_polling = false
	_cursor = 0
	_outbox = []
	_sending = []
	_inflight = ""
	_last_poll_ms = 0
	_peer_seen_online = false
	_peer_offline_since = 0
	_not_found_since = 0
	return {"ok": true, "url": url}


func attach(_seat: String) -> Dictionary:
	if _dead or closed or _http == null or not is_instance_valid(_http):
		return {"ok": false, "code": Proto.ERR_NOT_JOINED, "detail": last_error}
	return {"ok": true}


func detach(_seat: String) -> void:
	close()


func close() -> void:
	closed = true
	opened = false
	_dead = true
	if _http != null and is_instance_valid(_http):
		_http.cancel_request()
		_http.queue_free()
	_http = null
	if _poll_http != null and is_instance_valid(_poll_http):
		_poll_http.cancel_request()
		_poll_http.queue_free()
	_poll_http = null
	_inflight = ""
	_polling = false


func send(_seat: String, msg: Dictionary) -> Dictionary:
	if _dead or closed or _http == null or not is_instance_valid(_http):
		return {"ok": false, "code": Proto.ERR_NOT_JOINED, "detail": last_error}
	_outbox.append(JSON.stringify(msg))
	return {"ok": true}


func poll(_seat: String) -> Array:
	_pump_http()
	# 长轮询挂起期间也要按帧累计“对端已离线”时长，不能等下一次回包才判房主离开。
	if _peer_offline_since > 0:
		_check_peer_gone(Time.get_ticks_msec())
	var out := inbox
	inbox = []
	return out


func is_open() -> bool:
	return opened and not closed and not _dead \
		and _http != null and is_instance_valid(_http) \
		and _poll_http != null and is_instance_valid(_poll_http)


func _pump_http() -> void:
	if _http == null or not is_instance_valid(_http) or closed:
		return
	var now := Time.get_ticks_msec()
	if _inflight == "" and now >= _retry_at_ms and not _outbox.is_empty():
		var batch: Array = _take_batch()
		_outbox = _outbox.slice(batch.size())
		_sending = batch
		_inflight = "send"
		var err := _http.request(_base + "/send",
			PackedStringArray(["Content-Type: application/json"]),
			HTTPClient.METHOD_POST,
			_encode_send_body({"room": _room, "key": _key, "role": "guest", "messages": batch}))
		if err != OK:
			_inflight = ""
			_outbox = batch + _outbox
			_sending = []
			_note_fail("中继发送发起失败")
	if _polling or _poll_http == null or not is_instance_valid(_poll_http):
		return
	if now < _poll_retry_at_ms:
		return
	if now - _last_poll_ms < POLL_MS:
		return
	_last_poll_ms = now
	var err2 := _poll_http.request("%s/poll?room=%s&key=%s&role=guest&since=%d" % [
		_base, _room, _key, _cursor])
	if err2 != OK:
		_note_poll_fail()
		return
	_polling = true


func _encode_send_body(payload: Dictionary) -> String:
	var raw := JSON.stringify(payload)
	if raw.length() < SEND_GZIP_MIN_CHARS:
		return raw
	var raw_bytes := raw.to_utf8_buffer()
	var packed: PackedByteArray = raw_bytes.compress(FileAccess.COMPRESSION_GZIP)
	if packed.is_empty() or packed.size() >= raw_bytes.size():
		return raw
	return JSON.stringify({"gzip": Marshalls.raw_to_base64(packed)})


## 出站消息按条数与总字符数双上限取批，避免一次 POST 超过站点 4MB 请求上限。
func _take_batch() -> Array:
	var batch: Array = []
	var chars := 0
	for raw in _outbox:
		var text := str(raw)
		if not batch.is_empty() and (batch.size() >= BATCH \
				or chars + text.length() > MAX_BATCH_CHARS):
			break
		batch.append(raw)
		chars += text.length()
	return batch


func _on_http_done(result: int, code: int, _headers: PackedStringArray,
		_body: PackedByteArray) -> void:
	var tag := _inflight
	_inflight = ""
	if tag != "send":
		return
	if _dead or closed:
		_sending = []
		return
	if result == HTTPRequest.RESULT_SUCCESS and code == 200:
		_fails = 0
		_retry_at_ms = 0
		_not_found_since = 0
		# 发完立刻允许下一帧轮询，不用空等一个轮询间隔。
		_last_poll_ms = 0
		_sending = []
		return
	if code == 413 and _sending.size() > 1:
		# 批量超限：放回队列，下一次按字符上限拆成更小的批重发。
		_outbox = _sending + _outbox
		_sending = []
		_note_fail("中继发送批量过大")
		return
	if code == 413:
		# 单条就超过中继上限：丢弃，避免无限重发堵死后面的消息。
		_sending = []
		last_error = "中继消息过大"
		_note_fail("中继消息过大")
		return
	_outbox = _sending + _outbox
	_sending = []
	if code == 403:
		_die("中继房间凭证无效")
	elif code == 404:
		if _not_found_expired():
			_die("房间不存在或已关闭")
		else:
			_note_fail("中继房间暂时不可用")
	else:
		_note_fail("中继发送失败")


func _not_found_expired() -> bool:
	var now := Time.get_ticks_msec()
	if _not_found_since <= 0:
		_not_found_since = now
	if now - _not_found_since >= NOT_FOUND_GRACE_MS:
		return true
	return false


func _on_poll_done(result: int, code: int, _headers: PackedStringArray,
		body: PackedByteArray) -> void:
	_polling = false
	if _dead or closed:
		return
	var now := Time.get_ticks_msec()
	if result != HTTPRequest.RESULT_SUCCESS or code == 0:
		_note_poll_fail()
		return
	if code == 403:
		_die("中继房间凭证无效")
		return
	if code == 404:
		if _not_found_expired():
			_die("房间不存在或已关闭")
		else:
			_note_poll_fail()
		return
	if code == 204:
		_poll_fails = 0
		_poll_retry_at_ms = 0
		_fails = 0
		_retry_at_ms = 0
		_not_found_since = 0
		_last_poll_ms = 0
		opened = true
		last_error = ""
		# 204 = 长轮询超时且对端状态没变：若之前已报离线，继续按离线时长累计。
		_check_peer_gone(now)
		return
	if code != 200:
		_note_poll_fail()
		return
	_poll_fails = 0
	_poll_retry_at_ms = 0
	_fails = 0
	_retry_at_ms = 0
	_not_found_since = 0
	# 本轮带回消息（可能还有下一批）：下一帧立即继续拉，不再空等轮询间隔。
	_last_poll_ms = 0
	opened = true
	last_error = ""
	var parsed = JSON.parse_string(body.get_string_from_utf8())
	if not parsed is Dictionary:
		return
	var d: Dictionary = parsed
	_cursor = int(d.get("cursor", _cursor))
	for raw in d.get("messages", []):
		var msg = JSON.parse_string(str(raw))
		if msg is Dictionary:
			inbox.append(msg)
	var peer_on := bool(d.get("peerOnline", true))
	if peer_on:
		_peer_seen_online = true
		_peer_offline_since = 0
	elif _peer_seen_online:
		if _peer_offline_since == 0:
			_peer_offline_since = now
		_check_peer_gone(now)


func _check_peer_gone(now: int) -> void:
	if _peer_offline_since <= 0 or peer_gone_ms <= 0:
		return
	if now - _peer_offline_since >= peer_gone_ms:
		_die("房主已离开")


## 网络抖动/5xx 只做指数退避重试，不把整条链路判死；只有 403/404 才 _die。
func _note_fail(_text: String) -> void:
	_fails += 1
	_retry_at_ms = Time.get_ticks_msec() + mini(RETRY_BASE_MS * _fails, MAX_BACKOFF_MS)


func _note_poll_fail() -> void:
	_poll_fails += 1
	_poll_retry_at_ms = Time.get_ticks_msec() + mini(RETRY_BASE_MS * _poll_fails, MAX_BACKOFF_MS)


func _die(text: String) -> void:
	_dead = true
	closed = true
	opened = false
	last_error = text
