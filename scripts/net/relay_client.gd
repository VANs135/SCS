extends RefCounted

## 网页中继客机端：与 wss_client.gd 同一套传输接口（attach / detach / send / poll），
## 走站点的 /relay/* HTTP 中继，不需要自签证书，也不要求房主监听端口。
##
## 只负责把 JSON 文本塞进中继收件队列、按游标拉回；协议、入席、续局全部由
## ClientSession 与房主端 DirectHost 处理，与桌面直连完全一致。

const Proto = preload("res://scripts/net/protocol.gd")
const POLL_MS := 220
const BATCH := 64
const MAX_BACKOFF_MS := 3000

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
var peer_gone_ms := 30000

var _base := ""
var _room := ""
var _key := ""
var _tree: Node = null
var _http: HTTPRequest = null
var _cursor := 0
var _outbox: Array = []
var _sending: Array = []
var _inflight := ""
var _last_poll_ms := 0
var _retry_at_ms := 0
var _fails := 0
var _dead := false
## 对端在线状态：服务端只在状态变化时通过 200 回 peerOnline，状态不变回 204；
## 因此用“首次看到离线的时间”判断房主是否真的离开，而不是数 200 回包次数。
var _peer_seen_online := false
var _peer_offline_since := 0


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
	_http.timeout = 10.0
	# 浏览器 fetch 已透明解压；关闭引擎侧 gzip 二次解压，避免大回包（welcome）失败。
	_http.accept_gzip = false
	_tree.add_child(_http)
	_http.request_completed.connect(_on_http_done)
	closed = false
	opened = false
	_dead = false
	_fails = 0
	_retry_at_ms = 0
	_cursor = 0
	_outbox = []
	_sending = []
	_inflight = ""
	_last_poll_ms = 0
	_peer_seen_online = false
	_peer_offline_since = 0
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
	_inflight = ""


func send(_seat: String, msg: Dictionary) -> Dictionary:
	if _dead or closed or _http == null or not is_instance_valid(_http):
		return {"ok": false, "code": Proto.ERR_NOT_JOINED, "detail": last_error}
	_outbox.append(JSON.stringify(msg))
	return {"ok": true}


func poll(_seat: String) -> Array:
	_pump_http()
	var out := inbox
	inbox = []
	return out


func is_open() -> bool:
	return opened and not closed and not _dead and _http != null and is_instance_valid(_http)


func _pump_http() -> void:
	if _http == null or not is_instance_valid(_http) or closed:
		return
	if _inflight != "":
		return
	var now := Time.get_ticks_msec()
	if now < _retry_at_ms:
		return
	if not _outbox.is_empty():
		var batch: Array = _outbox.slice(0, BATCH)
		_outbox = _outbox.slice(batch.size())
		_sending = batch
		_inflight = "send"
		var err := _http.request(_base + "/send",
			PackedStringArray(["Content-Type: application/json"]),
			HTTPClient.METHOD_POST,
			JSON.stringify({"room": _room, "key": _key, "role": "guest", "messages": batch}))
		if err != OK:
			_inflight = ""
			_outbox = batch + _outbox
			_sending = []
			_note_fail("中继发送发起失败")
		return
	if now - _last_poll_ms < POLL_MS:
		return
	_last_poll_ms = now
	_inflight = "poll"
	var err2 := _http.request("%s/poll?room=%s&key=%s&role=guest&since=%d" % [
		_base, _room, _key, _cursor])
	if err2 != OK:
		_inflight = ""
		_note_fail("中继轮询发起失败")


func _on_http_done(result: int, code: int, _headers: PackedStringArray,
		body: PackedByteArray) -> void:
	var tag := _inflight
	_inflight = ""
	var now := Time.get_ticks_msec()
	if tag == "send":
		if result == HTTPRequest.RESULT_SUCCESS and code == 200:
			_fails = 0
			_retry_at_ms = 0
			_sending = []
			return
		_outbox = _sending + _outbox
		_sending = []
		if code == 403 or code == 404:
			_die("房间不存在或已关闭")
		else:
			_note_fail("中继发送失败")
		return
	if tag != "poll":
		return
	if result != HTTPRequest.RESULT_SUCCESS or code == 0:
		_note_fail("中继连接失败")
		return
	if code == 403:
		_die("中继房间凭证无效")
		return
	if code == 404:
		_die("房间不存在或已关闭")
		return
	if code == 204:
		_fails = 0
		_retry_at_ms = 0
		opened = true
		last_error = ""
		# 204 = 对端状态没变：若之前已报离线，继续按离线时长累计。
		_check_peer_gone(now)
		return
	if code != 200:
		_note_fail("中继返回 %d" % code)
		return
	_fails = 0
	_retry_at_ms = 0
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
	_retry_at_ms = Time.get_ticks_msec() + mini(POLL_MS * _fails, MAX_BACKOFF_MS)


func _die(text: String) -> void:
	_dead = true
	closed = true
	opened = false
	last_error = text
