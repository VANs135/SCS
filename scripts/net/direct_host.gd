extends RefCounted

## 好友直连的房主端：TCPServer + 自签证书 + StreamPeerTLS + WebSocketPeer。
##
## 口径按《SCS联机方案》3.3：邀请里带地址、端口、证书和一次性入席凭证；
## 客户端按邀请里的证书固定信任（TLSOptions.client），不做跳过校验的连接。
## 房主自己的操作也应通过同一个 MatchSession，本类只负责把远端席位接进来。
##
## 首版只允许一个对局进程（MatchSession 独占），避免 HexGrid 静态地图串图。
##
## 网页中继模式（Web 版好友直连）：不监听 TCP/TLS，改由站点 HTTP 中继转发 JSON 文本。
## 房主浏览器仍在本进程里跑同一套 MatchSession；浏览器端没有 TCPServer，只能走这条。

const Proto = preload("res://scripts/net/protocol.gd")
const COMMON_NAME := "SCS Direct"
const CERT_DIR := "user://net_direct"
const KEY_PATH := "user://net_direct/host_key.pem"
const CERT_PATH := "user://net_direct/host_cert.pem"
const HANDSHAKE_TIMEOUT := 12.0
const MAX_PENDING := 64
const RELAY_POLL_MS := 40
const RELAY_HTTP_TIMEOUT := 25.0
const RELAY_BATCH := 64
## 发送体超过该字符数时 gzip+base64 压缩后上行（整份 view 通常可压到约 1/10）。
const RELAY_SEND_GZIP_MIN_CHARS := 4096
## 单批出站文本总字符上限：站点请求体上限 4MB，积压多条 200KB 的 committed
## 时不能把 64 条一次塞进去，否则 413 后整批重试会永久卡住队列。
const RELAY_MAX_BATCH_CHARS := 1500000
## 联机 PVE：房主浏览器里 AI 连续拍、远端席位要经中继收每拍广播。
## 待发/在途文本累计超过该字符数就先停一拍 AI，等队列消化完再继续，
## 否则一拍一条 POST 而每拍 90ms，远端客席会越落越远；留 240K 让多拍合成一批发。
const RELAY_AI_BACKLOG_CHARS := 240000
const RELAY_RETRY_MAX_MS := 3000
const RELAY_ALPHABET := "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
## 网页房主检查点：压缩后的快照文本异步上报 /relay/hoststate，刷新页面后原房续开。
const RELAY_HOSTSTATE_MAX_CHARS := 2 * 1024 * 1024
const RELAY_HOSTSTATE_INTERVAL_MS := 2000
const RELAY_HOSTSTATE_PREFIX_GZ := "H1G:"
const RELAY_HOSTSTATE_PREFIX_JSON := "H1J:"

## 中继模式的“伪连接”：协议处理只看 get_ready_state / send_text / poll，
## 这里把出站文本塞进中继队列，由 _poll_relay 批量 POST 给站点。
class RelaySocket:
	extends RefCounted
	var owner = null
	var target_seat := ""
	var open := true

	func _init(host_ref, seat_id: String = "") -> void:
		owner = host_ref
		target_seat = seat_id

	func get_ready_state() -> int:
		return WebSocketPeer.STATE_OPEN if open else WebSocketPeer.STATE_CLOSED

	func send_text(text: String) -> int:
		if open and owner != null:
			owner._relay_enqueue(text, target_seat)
		return OK

	func poll() -> void:
		if open and owner != null:
			# 中继回包处理里刚入队的响应在本帧末尾发，不等下一帧 app._net_poll；
			# 用 deferred 是为了等同一轮广播给所有席位的消息都入队后一起合批发。
			owner._schedule_relay_flush()

	func close(_code: int = 1000, _reason: String = "") -> void:
		open = false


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
## 联机协作覆盖层（光标/画笔/标记）：只驻留内存并随 welcome 快照补发，
## 不进 MatchSession / GameState / 存档 / 撤回栈。
const OVERLAY_MAX_ITEMS := 256
const OVERLAY_MARKER_TTL_MS := 3000
const OVERLAY_PALETTE_SIZE := 8
var overlay_items := {}     # id -> {id, kind, seat, suit, points|x,y}|{id, kind, seat, suit, x, y, expires}
var overlay_cursors := {}   # seat -> {x, y, suit, active}
var stopped := false
## 心跳只服务连接与资源回收，不推进棋局。正式网络默认 10 秒一次，30 秒无响应掉线。
var heartbeat_interval_ms := 10000
var offline_timeout_ms := 30000
var _last_beat := 0
## 中继模式状态
var relay_mode := false
var relay_origin := ""
var relay_path := "/relay"
var relay_room := ""
var relay_host_key := ""
## 主客席 key（兼容旧服务端与单席场景）；多人同方时每席另有一把 key。
var relay_guest_key := ""
var relay_guest_keys := {}  # seat -> 该席在站点中继上的 guestKey
var _relay_http: HTTPRequest = null
## 发送与长轮询分两条 HTTP 通道：长轮询挂起时仍能立刻把操作结果发给客机。
var _relay_poll_http: HTTPRequest = null
var _relay_conns := {}      # seat -> 该席在中继上的伪连接
var _relay_peers_online := {}  # seat -> 该席最近是否在轮询中继
var _relay_cursor := 0
var _relay_outbox: Array = []   # [{seat, text}]
var _relay_sending: Dictionary = {}
var _relay_inflight := ""
var _relay_polling := false
var _relay_last_poll_ms := 0
var _relay_retry_at_ms := 0
var _relay_fails := 0
var _relay_poll_retry_at_ms := 0
var _relay_poll_fails := 0
var _relay_dead := false
## 中继 404 宽限：站点重启/实例切换的短时空窗先退避重试，超时才判房间失效。
const RELAY_NOT_FOUND_GRACE_MS := 5000
var _relay_not_found_since := 0
var _relay_guest_online := false
var _relay_tree: Node = null
var _relay_flush_queued := false
## 房主检查点上报状态
var relay_host_state_rev := 0
var relay_host_state_interval_ms := RELAY_HOSTSTATE_INTERVAL_MS
var relay_host_state_last_error := ""
var _relay_state_http: HTTPRequest = null
var _relay_state_inflight := false
var _relay_state_last_ms := 0
var _relay_state_retry_at_ms := 0
var _relay_state_fails := 0
var _relay_state_last_sig := ""
var _relay_state_pending_sig := ""
var _relay_state_pending_rev := 0
## 联机 PVE：裁判进程按节拍推进 AI 方（每一步提交一次并广播）。
var ai_beat_ms := 90
var _ai_last_beat_ms := 0
## 按方在线+宽限：整方无人在线且超过宽限才暂停；同方还有人在线就继续。
const SIDE_GRACE_MS := 90000
## 单席掉线宽限：超过后同步给裁判，该席不再阻塞同方阶段锁定。
## 从未入席的预留席给更长宽限，避免直连/续局刚起步就被跳过。
const SEAT_PRESENCE_GRACE_MS := 15000
const SEAT_NEVER_JOINED_GRACE_MS := 90000
var _side_offline_since := {}
var _seat_offline_since := {}   # seat -> ticks，单席掉线起始时刻
var _seat_seen_online := {}     # seat -> true，曾在线过（掉线席判定前提）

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
	_side_offline_since.clear()
	_seat_offline_since.clear()
	_seat_seen_online.clear()
	overlay_items.clear()
	overlay_cursors.clear()
	stopped = false
	return {"ok": true, "port": port, "certPem": cert_pem, "commonName": COMMON_NAME}


## 网页中继开房：不监听端口、不生成证书。房间由首次 host 轮询在站点上创建（create=1）。
func start_relay(session_ref, tree_node: Node, origin: String = "",
		path: String = "/relay", host_seat: String = "a",
		continuation: Dictionary = {}) -> Dictionary:
	session = session_ref
	match_id = str(session.match_id)
	relay_mode = true
	relay_origin = origin.strip_edges().trim_suffix("/")
	relay_path = path if path.begins_with("/") else "/" + path
	relay_room = _make_room_code()
	relay_host_key = _random_token()
	relay_guest_key = _random_token()
	# 每席一把中继客席 key；1V1 时 b 席沿用主 key，方便旧服务端单客席协议。
	relay_guest_keys = {}
	var primary_used := false
	var cont_gk = continuation.get("guestKeys", {}) if continuation is Dictionary else {}
	if continuation is Dictionary and str(continuation.get("room", "")) != "":
		# 网页房主刷新续开：沿用原房间与原 key，客机凭原邀请自动续上。
		relay_room = str(continuation.get("room", ""))
		relay_host_key = str(continuation.get("hostKey", ""))
		relay_guest_key = str(continuation.get("guestKey", ""))
		if not (cont_gk is Dictionary):
			cont_gk = {}
		for raw_k in (cont_gk as Dictionary).keys():
			var v := str((cont_gk as Dictionary)[raw_k])
			if v != "":
				relay_guest_keys[str(raw_k)] = v
				if v == relay_guest_key:
					primary_used = true
		if relay_guest_key == "":
			relay_guest_key = _random_token()
	for raw_seat in session.seats.keys():
		var seat_id := str(raw_seat)
		if seat_id == host_seat:
			continue
		if relay_guest_keys.has(seat_id) and str(relay_guest_keys[seat_id]) != "":
			continue
		if not primary_used:
			relay_guest_keys[seat_id] = relay_guest_key
			primary_used = true
		else:
			relay_guest_keys[seat_id] = _random_token()
	if relay_room == "" or relay_host_key == "":
		last_error = "中继续开缺少房间或房主凭证"
		return {"ok": false, "error": last_error}
	stopped = false
	_relay_dead = false
	_relay_not_found_since = 0
	_relay_cursor = int(continuation.get("cursor", 0)) if continuation is Dictionary else 0
	relay_host_state_rev = int(continuation.get("stateRev", 0)) if continuation is Dictionary else 0
	_relay_state_inflight = false
	_relay_state_last_ms = 0
	_relay_state_retry_at_ms = 0
	_relay_state_fails = 0
	_relay_state_last_sig = ""
	_relay_state_pending_sig = ""
	_relay_state_pending_rev = 0
	relay_host_state_last_error = ""
	_relay_outbox = []
	_relay_sending = {}
	_relay_inflight = ""
	_relay_polling = false
	_relay_conns = {}
	_relay_peers_online = {}
	_relay_last_poll_ms = 0
	_relay_retry_at_ms = 0
	_relay_fails = 0
	_relay_poll_retry_at_ms = 0
	_relay_poll_fails = 0
	_relay_guest_online = false
	_relay_flush_queued = false
	if relay_origin == "":
		last_error = "中继地址为空"
		return {"ok": false, "error": last_error}
	if tree_node == null or not tree_node.is_inside_tree():
		last_error = "中继开房缺少场景节点"
		return {"ok": false, "error": last_error}
	_relay_tree = tree_node
	_relay_http = HTTPRequest.new()
	_relay_http.timeout = RELAY_HTTP_TIMEOUT
	# 浏览器 fetch 已透明解压；桌面端开启 gzip，由引擎解压站点压缩的中继回包。
	_relay_http.accept_gzip = not OS.has_feature("web")
	tree_node.add_child(_relay_http)
	_relay_http.request_completed.connect(_on_relay_http_done)
	_relay_poll_http = HTTPRequest.new()
	_relay_poll_http.timeout = RELAY_HTTP_TIMEOUT
	_relay_poll_http.accept_gzip = not OS.has_feature("web")
	tree_node.add_child(_relay_poll_http)
	_relay_poll_http.request_completed.connect(_on_relay_poll_done)
	_relay_state_http = HTTPRequest.new()
	_relay_state_http.timeout = RELAY_HTTP_TIMEOUT
	_relay_state_http.accept_gzip = not OS.has_feature("web")
	tree_node.add_child(_relay_state_http)
	_relay_state_http.request_completed.connect(_on_relay_state_done)
	_load_or_make_tokens()
	_side_offline_since.clear()
	_seat_offline_since.clear()
	_seat_seen_online.clear()
	overlay_items.clear()
	overlay_cursors.clear()
	# 续开时中继检查点响应里带回了各客席当前在线快照：直接补建伪连接并补发 welcome。
	var online_peers = continuation.get("onlinePeers", null) if continuation is Dictionary else null
	if online_peers is Dictionary:
		for raw_key in (online_peers as Dictionary).keys():
			if not bool((online_peers as Dictionary)[raw_key]):
				continue
			var online_seat := _relay_seat_for_key(str(raw_key))
			if online_seat == "":
				continue
			_relay_peers_online[online_seat] = true
			_relay_guest_online = true
			_seat_seen_online[online_seat] = true
		_relay_rebind_online_guests()
	port = 0
	return {"ok": true, "port": 0, "relay": true, "room": relay_room}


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
		if bool((msg as Dictionary).get("slimView", false)) and session.has_method("mark_slim"):
			session.mark_slim(seat)
		if bool((msg as Dictionary).get("deltaView", false)) and session.has_method("mark_delta"):
			session.mark_delta(seat)
		if bool((msg as Dictionary).get("batchCommit", false)) and session.has_method("mark_batch"):
			session.mark_batch(seat)
		local_boxes[seat].append(_welcome(seat))
		return {"ok": true}
	if type == Proto.T_PING:
		local_boxes[seat].append(Proto.build(Proto.T_PONG,
			{"matchId": match_id, "seq": int(session.seq)}))
		return {"ok": true}
	if type == Proto.T_RESYNC:
		local_boxes[seat].append(_welcome(seat, "resync"))
		return {"ok": true}
	if type == Proto.T_OVERLAY:
		var om := _overlay_accept(seat, str((msg as Dictionary).get("op", "")), msg)
		if om.is_empty():
			return {"ok": false, "code": Proto.ERR_BAD_PAYLOAD}
		_overlay_broadcast(om, seat)
		return {"ok": true}
	if type != Proto.T_COMMAND and type != Proto.T_ANSWER and type != Proto.T_COMMAND_BATCH:
		return _local_reject(seat, Proto.ERR_UNKNOWN_TYPE)
	var blocked := _offline_side_block()
	if blocked != "":
		_local_reject(seat, Proto.ERR_PAUSED, "%s 席整方掉线，对局已暂停" % blocked)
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


## 联机协作覆盖层：只存内存、只转发；不进入 MatchSession / GameState / 存档。
func _overlay_seat_suit(seat: String) -> int:
	if session != null and session.has_method("_seat_suit_index"):
		var s := int(session._seat_suit_index(seat))
		return s if s >= 0 else 0
	return 0


func _overlay_norm(v) -> float:
	if not (v is float or v is int):
		return NAN
	var f := float(v)
	if is_nan(f) or is_inf(f):
		return NAN
	return clampf(f, 0.0, 1.0)


func _overlay_id_ok(id: String) -> bool:
	if id == "" or id.length() > 48:
		return false
	for i in id.length():
		var ch := id.unicode_at(i)
		var is_digit := ch >= 48 and ch <= 57
		var is_upper := ch >= 65 and ch <= 90
		var is_lower := ch >= 97 and ch <= 122
		if not (is_digit or is_upper or is_lower or ch == 95 or ch == 45):
			return false
	return true


## 标记只保留 3 秒：到期从内存仓清掉，快照只带未过期的并附剩余毫秒 ttl。
func _overlay_prune(now_ms: int) -> void:
	for raw_id in overlay_items.keys():
		var it = overlay_items[raw_id]
		if not it is Dictionary:
			continue
		var d: Dictionary = it
		if str(d.get("kind", "")) == "marker" and now_ms >= int(d.get("expires", 0)):
			overlay_items.erase(raw_id)


func _overlay_snapshot() -> Dictionary:
	var now_ms := Time.get_ticks_msec()
	_overlay_prune(now_ms)
	var items: Array = []
	for raw_id in overlay_items.keys():
		var d := (overlay_items[raw_id] as Dictionary).duplicate(true)
		if str(d.get("kind", "")) == "marker":
			d["ttl"] = maxi(1, int(d.get("expires", now_ms)) - now_ms)
			d.erase("expires")
		elif d.has("points"):
			# 笔画坐标打包成 16 位量化 base64，快照体积压到 JSON 数组的零头，
			# 避免大量笔画后 welcome 撑破中继单条消息上限。
			var pts = d.get("points", [])
			d.erase("points")
			d["packed"] = Proto.pack_overlay_points(pts if pts is Array else [])
		items.append(d)
	var cursors := {}
	for raw_seat in overlay_cursors.keys():
		cursors[str(raw_seat)] = (overlay_cursors[raw_seat] as Dictionary).duplicate(true)
	return {"items": items, "cursors": cursors}


func _overlay_accept(seat: String, op: String, payload: Dictionary) -> Dictionary:
	var suit := _overlay_seat_suit(seat)
	_overlay_prune(Time.get_ticks_msec())
	match op:
		"cursor":
			var x := _overlay_norm(payload.get("x"))
			var y := _overlay_norm(payload.get("y"))
			if is_nan(x) or is_nan(y):
				return {}
			var active := bool(payload.get("active", true))
			overlay_cursors[seat] = {"x": x, "y": y, "suit": suit, "active": active}
			return Proto.build(Proto.T_OVERLAY, {
				"matchId": match_id, "seat": seat, "op": "cursor", "suit": suit,
				"x": x, "y": y, "active": active})
		"stroke":
			var sid := str(payload.get("id", ""))
			if not _overlay_id_ok(sid) or overlay_items.has(sid):
				return {}
			if overlay_items.size() >= OVERLAY_MAX_ITEMS:
				return {}
			var pts: Array = []
			var raw_pts = payload.get("points", null)
			if raw_pts is Array:
				var rp: Array = raw_pts
				if rp.size() < 4 or rp.size() > 512 or rp.size() % 2 != 0:
					return {}
				for raw in rp:
					var f := _overlay_norm(raw)
					if is_nan(f):
						return {}
					pts.append(f)
			elif payload.has("packed") and payload.get("packed") is String:
				pts = Proto.unpack_overlay_points(str(payload.get("packed")))
				if pts.size() < 4 or pts.size() > 512 or pts.size() % 2 != 0:
					return {}
			else:
				return {}
			var ci := -1
			if payload.has("color"):
				var raw_ci = payload.get("color")
				if not (raw_ci is float or raw_ci is int):
					return {}
				ci = int(raw_ci)
				if ci < 0 or ci >= OVERLAY_PALETTE_SIZE:
					return {}
			var item := {"id": sid, "kind": "stroke", "seat": seat, "suit": suit,
				"color": ci, "points": pts}
			overlay_items[sid] = item
			return Proto.build(Proto.T_OVERLAY, {
				"matchId": match_id, "seat": seat, "op": "stroke", "suit": suit,
				"color": ci, "id": sid,
				"packed": Proto.pack_overlay_points(pts)})
		"marker":
			var mid := str(payload.get("id", ""))
			if not _overlay_id_ok(mid) or overlay_items.has(mid):
				return {}
			if overlay_items.size() >= OVERLAY_MAX_ITEMS:
				return {}
			var mx := _overlay_norm(payload.get("x"))
			var my := _overlay_norm(payload.get("y"))
			if is_nan(mx) or is_nan(my):
				return {}
			var mark := {"id": mid, "kind": "marker", "seat": seat, "suit": suit,
				"x": mx, "y": my, "expires": Time.get_ticks_msec() + OVERLAY_MARKER_TTL_MS}
			overlay_items[mid] = mark
			return Proto.build(Proto.T_OVERLAY, {
				"matchId": match_id, "seat": seat, "op": "marker", "suit": suit,
				"id": mid, "x": mx, "y": my})
		"erase":
			var raw_ids = payload.get("ids", [])
			if not raw_ids is Array:
				return {}
			var removed: Array = []
			var seen := {}
			for raw in raw_ids:
				var eid := str(raw)
				if not _overlay_id_ok(eid) or seen.has(eid):
					continue
				seen[eid] = true
				if overlay_items.has(eid):
					overlay_items.erase(eid)
					removed.append(eid)
				if removed.size() >= 64:
					break
			return Proto.build(Proto.T_OVERLAY, {
				"matchId": match_id, "seat": seat, "op": "erase", "suit": suit,
				"ids": removed})
		"clear":
			overlay_items.clear()
			return Proto.build(Proto.T_OVERLAY, {
				"matchId": match_id, "seat": seat, "op": "clear", "suit": suit})
	return {}


func _overlay_broadcast(msg: Dictionary, except_seat: String) -> void:
	if msg.is_empty() or session == null:
		return
	var op := str(msg.get("op", ""))
	if op == "erase" and (msg.get("ids", []) as Array).is_empty():
		return
	for raw in session.seats.keys():
		var t := str(raw)
		if t == except_seat:
			continue
		if peers.has(t):
			_send_seat(t, msg)
		elif local_boxes.has(t):
			local_boxes[t].append(msg.duplicate(true))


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
	if relay_mode:
		# 中继邀请不带地址/端口/证书，改带站点中继地址、房间码与客人凭证。
		return {
			"protocol": Proto.VERSION,
			"kind": "scs-direct-invite",
			"matchId": match_id,
			"seat": seat,
			"relayOrigin": relay_origin,
			"relayPath": relay_path,
			"room": relay_room,
			"relayKey": _relay_key_for(seat),
			"token": str(join_tokens[seat]),
			"expires": expires,
			"workId": str(session.work_id),
			"scenarioId": str(session.scenario_id),
			"contentDigest": str(session.content.get("digest", "")),
		}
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
	_side_offline_since.clear()
	_seat_offline_since.clear()
	_seat_seen_online.clear()
	overlay_items.clear()
	overlay_cursors.clear()
	for seat in peers.keys():
		_close_peer(str(seat))
	for c in pending:
		_close_conn(c)
	pending.clear()
	if server != null:
		server.stop()
		server = null
	if relay_mode:
		_relay_notify_close()
		if _relay_http != null and is_instance_valid(_relay_http):
			_relay_http.cancel_request()
			_relay_http.queue_free()
		_relay_http = null
		if _relay_poll_http != null and is_instance_valid(_relay_poll_http):
			_relay_poll_http.cancel_request()
			_relay_poll_http.queue_free()
		_relay_poll_http = null
		if _relay_state_http != null and is_instance_valid(_relay_state_http):
			_relay_state_http.cancel_request()
			_relay_state_http.queue_free()
		_relay_state_http = null
		_relay_state_inflight = false
		_relay_inflight = ""
		_relay_polling = false
		_relay_conns = {}
		_relay_peers_online = {}


func poll() -> void:
	if stopped:
		return
	_overlay_prune(Time.get_ticks_msec())
	_pump_ai()
	if relay_mode:
		_poll_relay()
		_sync_session_presence()
		return
	if server == null:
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
	_sync_session_presence()


func _make_room_code() -> String:
	var out := ""
	var bytes := Crypto.new().generate_random_bytes(6)
	for i in 6:
		out += RELAY_ALPHABET[int(bytes[i]) % RELAY_ALPHABET.length()]
	return out


func _relay_is_cursor_text(text: String) -> bool:
	return text.find("\"op\":\"cursor\"") >= 0 or text.find("\"op\": \"cursor\"") >= 0


func _relay_enqueue(text: String, target_seat: String = "") -> void:
	var seat := target_seat if target_seat != "" else _relay_primary_seat()
	# 光标更新是可覆盖的瞬时状态：同席队列里已有未发出的旧光标就直接替换，
	# 避免连续移动光标把局面消息挤到后面、或把中继积压撑大。
	if _relay_is_cursor_text(text):
		# 只回看尾部 64 条：积压很厚时也保持常数开销，旧光标留给后续覆盖。
		var floor := maxi(0, _relay_outbox.size() - 64)
		for i in range(_relay_outbox.size() - 1, floor - 1, -1):
			var it = _relay_outbox[i]
			if it is Dictionary and str(it.get("seat", "")) == seat \
					and _relay_is_cursor_text(str(it.get("text", ""))):
				_relay_outbox[i] = {"seat": seat, "text": text}
				return
	_relay_outbox.append({"seat": seat, "text": text})


## 给某席分配（或取回）站点中继上的 guestKey；房主本机席不需要。
func _relay_key_for(seat: String) -> String:
	var sid := seat if seat != "" else "b"
	if relay_guest_keys.has(sid):
		return str(relay_guest_keys[sid])
	var key := _random_token()
	if sid == "b" and relay_guest_key != "":
		key = relay_guest_key
	relay_guest_keys[sid] = key
	return key


func _relay_seat_for_key(guest_key: String) -> String:
	if guest_key == "":
		return ""
	for raw_seat in relay_guest_keys.keys():
		if str(relay_guest_keys[raw_seat]) == guest_key:
			return str(raw_seat)
	return ""


func _relay_primary_seat() -> String:
	for raw_seat in relay_guest_keys.keys():
		if str(relay_guest_keys[raw_seat]) == relay_guest_key:
			return str(raw_seat)
	for raw_seat in relay_guest_keys.keys():
		return str(raw_seat)
	return "b"


## 房主在轮询里登记全部客席 key；新生成的席位 key 也会在下一轮带上。
func _relay_keys_query() -> String:
	var seen := {}
	var out: Array = []
	if relay_guest_key != "":
		out.append(relay_guest_key)
		seen[relay_guest_key] = true
	for raw_seat in relay_guest_keys.keys():
		var key := str(relay_guest_keys[raw_seat])
		if key != "" and not seen.has(key):
			out.append(key)
			seen[key] = true
	return ",".join(out)


func _relay_guest_online_compat() -> bool:
	if _relay_peers_online.has("b"):
		return bool(_relay_peers_online["b"])
	for raw_seat in _relay_peers_online.keys():
		if bool(_relay_peers_online[raw_seat]):
			return true
	return false


func _relay_post(op: String, body: Dictionary, tag: String) -> bool:
	if _relay_http == null or not is_instance_valid(_relay_http):
		return false
	var raw := JSON.stringify(body)
	var wire := raw
	if raw.length() >= RELAY_SEND_GZIP_MIN_CHARS:
		var raw_bytes := raw.to_utf8_buffer()
		var packed: PackedByteArray = raw_bytes.compress(FileAccess.COMPRESSION_GZIP)
		if not packed.is_empty() and packed.size() < raw_bytes.size():
			wire = JSON.stringify({"gzip": Marshalls.raw_to_base64(packed)})
	var headers := PackedStringArray(["Content-Type: application/json"])
	var err := _relay_http.request("%s%s/%s" % [relay_origin, relay_path, op],
		headers, HTTPClient.METHOD_POST, wire)
	if err != OK:
		return false
	_relay_inflight = tag
	return true


func _schedule_relay_flush() -> void:
	if _relay_flush_queued or _relay_dead or stopped:
		return
	_relay_flush_queued = true
	call_deferred("_run_relay_flush")


func _run_relay_flush() -> void:
	_relay_flush_queued = false
	_relay_flush_send()


## 只负责把待发中继批尽快 POST 出去；回包处理里刚排队的响应也能当帧发出。
func _relay_flush_send() -> void:
	if _relay_dead or stopped:
		return
	if _relay_inflight != "" or _relay_outbox.is_empty():
		return
	if Time.get_ticks_msec() < _relay_retry_at_ms:
		return
	if _relay_http == null or not is_instance_valid(_relay_http):
		return
	var batch: Dictionary = _take_relay_batch()
	if batch.is_empty():
		return
	var batch_items: Array = batch.get("items", [])
	_relay_outbox = _relay_outbox.slice(batch_items.size())
	_relay_sending = batch
	var targets: Array = batch.get("targets", [])
	var body := {"room": relay_room, "key": relay_host_key,
		"role": "host", "messages": batch.get("texts", [])}
	var unique_keys := {}
	for raw_key in targets:
		unique_keys[str(raw_key)] = true
	if unique_keys.size() <= 1:
		body["to"] = str(targets[0]) if not targets.is_empty() else ""
	else:
		body["targets"] = targets
	if not _relay_post("send", body, "send"):
		_relay_outbox = batch_items + _relay_outbox
		_relay_sending = {}
		_relay_note_fail()


## 房主检查点：当前会话快照 + 原房身份压成可上报文本（压缩后仍超上限则拒绝）。
func build_host_state() -> Dictionary:
	if session == null or not relay_mode:
		return {"ok": false, "error": "not_relay_host"}
	var doc := {
		"v": 1,
		"matchId": match_id,
		"hostSeat": local_seat,
		"room": relay_room,
		"hostKey": relay_host_key,
		"guestKey": relay_guest_key,
		"guestKeys": relay_guest_keys.duplicate(),
		"path": relay_path,
		"cursor": int(_relay_cursor),
		"stateRev": int(relay_host_state_rev),
		"seq": int(session.seq),
		"savedAt": int(Time.get_unix_time_from_system()),
		"snapshot": session.snapshot(),
	}
	return encode_host_state(doc)


static func encode_host_state(doc: Dictionary) -> Dictionary:
	var raw := JSON.stringify(doc)
	var text := RELAY_HOSTSTATE_PREFIX_JSON + raw
	var raw_bytes := raw.to_utf8_buffer()
	var packed: PackedByteArray = raw_bytes.compress(FileAccess.COMPRESSION_GZIP)
	if not packed.is_empty():
		var encoded := RELAY_HOSTSTATE_PREFIX_GZ + Marshalls.raw_to_base64(packed)
		if encoded.length() < text.length():
			text = encoded
	if text.length() > RELAY_HOSTSTATE_MAX_CHARS:
		return {"ok": false, "error": "hoststate_too_large", "chars": text.length()}
	return {"ok": true, "state": text, "chars": text.length(),
		"seq": int(doc.get("seq", 0)), "cursor": int(doc.get("cursor", 0))}


static func decode_host_state(text: String) -> Dictionary:
	if text.begins_with(RELAY_HOSTSTATE_PREFIX_GZ):
		var raw_bytes := Marshalls.base64_to_raw(text.substr(RELAY_HOSTSTATE_PREFIX_GZ.length()))
		if raw_bytes.is_empty():
			return {}
		var unpacked: PackedByteArray = raw_bytes.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
		if unpacked.is_empty():
			return {}
		var parsed = JSON.parse_string(unpacked.get_string_from_utf8())
		return parsed if parsed is Dictionary else {}
	if text.begins_with(RELAY_HOSTSTATE_PREFIX_JSON):
		var parsed2 = JSON.parse_string(text.substr(RELAY_HOSTSTATE_PREFIX_JSON.length()))
		return parsed2 if parsed2 is Dictionary else {}
	var parsed3 = JSON.parse_string(text)
	return parsed3 if parsed3 is Dictionary else {}


## 节流上报房主检查点：只在序号或客席游标变化后发，失败退避重试，不阻塞消息通道。
func _relay_maybe_post_host_state(now: int) -> void:
	if _relay_dead or stopped or session == null:
		return
	if _relay_state_inflight or _relay_state_http == null or not is_instance_valid(_relay_state_http):
		return
	if now < _relay_state_retry_at_ms:
		return
	if now - _relay_state_last_ms < relay_host_state_interval_ms:
		return
	var sig := "%d:%d" % [int(session.seq), int(_relay_cursor)]
	if sig == _relay_state_last_sig:
		return
	_relay_state_last_ms = now
	var built: Dictionary = build_host_state()
	if not bool(built.get("ok", false)):
		_relay_state_last_sig = sig
		relay_host_state_last_error = str(built.get("error", "hoststate_build_failed"))
		return
	var next_rev := relay_host_state_rev + 1
	var body := {"room": relay_room, "key": relay_host_key,
		"rev": next_rev, "state": str(built.get("state", ""))}
	var err := _relay_state_http.request("%s%s/hoststate" % [relay_origin, relay_path],
		PackedStringArray(["Content-Type: application/json"]),
		HTTPClient.METHOD_POST, JSON.stringify(body))
	if err != OK:
		_relay_state_note_fail()
		return
	_relay_state_inflight = true
	_relay_state_pending_sig = sig
	_relay_state_pending_rev = next_rev
	relay_host_state_last_error = ""


func _relay_state_note_fail() -> void:
	_relay_state_fails += 1
	_relay_state_retry_at_ms = Time.get_ticks_msec() + mini(1000 * _relay_state_fails, 10000)


func _on_relay_state_done(result: int, code: int, _headers: PackedStringArray,
		_body: PackedByteArray) -> void:
	_relay_state_inflight = false
	if _relay_dead or stopped:
		return
	if result == HTTPRequest.RESULT_SUCCESS and code == 200:
		_relay_state_fails = 0
		_relay_state_retry_at_ms = 0
		_relay_state_last_sig = _relay_state_pending_sig
		relay_host_state_rev = maxi(relay_host_state_rev, _relay_state_pending_rev)
		relay_host_state_last_error = ""
		return
	relay_host_state_last_error = "hoststate_%d_%d" % [int(result), int(code)]
	_relay_state_note_fail()


## 中继状态机：发送与长轮询各占一条 HTTP 通道，长轮询挂起时仍能立刻发送；
## 出站消息按目标席分批 POST，空闲时发起站点长轮询（消息到达立即返回）。
func _poll_relay() -> void:
	if _relay_dead:
		return
	var now := Time.get_ticks_msec()
	_heartbeat(now)
	_relay_maybe_post_host_state(now)
	_relay_flush_send()
	if _relay_polling or _relay_poll_http == null or not is_instance_valid(_relay_poll_http):
		return
	if now < _relay_poll_retry_at_ms:
		return
	if now - _relay_last_poll_ms < RELAY_POLL_MS:
		return
	_relay_last_poll_ms = now
	var url := "%s%s/poll?room=%s&key=%s&role=host&since=%d&create=1&guestKey=%s&guestKeys=%s" % [
		relay_origin, relay_path, relay_room, relay_host_key, _relay_cursor,
		relay_guest_key, _relay_keys_query()]
	var err := _relay_poll_http.request(url)
	if err != OK:
		last_error = "中继轮询发起失败"
		_relay_poll_note_fail()
		return
	_relay_polling = true


## 出站消息按顺序合批（可跨多个目标席），按条数与总字符数双上限取批：
## 每个席位各有自己的 guestKey，targets 与 texts 下标一一对应，一次 POST 发给站点。
func _take_relay_batch() -> Dictionary:
	if _relay_outbox.is_empty():
		return {}
	var items: Array = []
	var texts: Array = []
	var targets: Array = []
	var chars := 0
	for raw in _relay_outbox:
		if not raw is Dictionary:
			continue
		var item: Dictionary = raw
		var text := str(item.get("text", ""))
		if not items.is_empty() and (items.size() >= RELAY_BATCH \
				or chars + text.length() > RELAY_MAX_BATCH_CHARS):
			break
		items.append(item)
		texts.append(text)
		targets.append(_relay_key_for(str(item.get("seat", ""))))
		chars += text.length()
	if items.is_empty():
		return {}
	return {"texts": texts, "targets": targets, "items": items}


## 中继队列积压字符数（待发 + 在途发送）：AI 推进前用来限流，避免远端客席越落越远。
func _relay_pending_chars() -> int:
	var total := 0
	for raw in _relay_outbox:
		if raw is Dictionary:
			total += str((raw as Dictionary).get("text", "")).length()
	for raw in _relay_sending.get("texts", []):
		total += str(raw).length()
	return total


func _relay_note_fail() -> void:
	_relay_fails += 1
	_relay_retry_at_ms = Time.get_ticks_msec() + mini(200 * _relay_fails, RELAY_RETRY_MAX_MS)


func _relay_poll_note_fail() -> void:
	_relay_poll_fails += 1
	_relay_poll_retry_at_ms = Time.get_ticks_msec() + mini(200 * _relay_poll_fails, RELAY_RETRY_MAX_MS)


func _on_relay_http_done(result: int, code: int, _headers: PackedStringArray,
		_body: PackedByteArray) -> void:
	var tag := _relay_inflight
	_relay_inflight = ""
	if tag != "send":
		return
	var sent_items: Array = _relay_sending.get("items", [])
	if stopped:
		_relay_sending = {}
		return
	if result == HTTPRequest.RESULT_SUCCESS and code == 200:
		_relay_fails = 0
		_relay_retry_at_ms = 0
		# 发完立刻允许下一帧 poll：不用再空等一个轮询间隔。
		_relay_last_poll_ms = 0
		_relay_sending = {}
		return
	if code == 413 and sent_items.size() > 1:
		# 批量超限：原样放回队列，下一次按字符上限拆成更小的批重发。
		_relay_outbox = sent_items + _relay_outbox
		_relay_sending = {}
		_relay_note_fail()
		return
	if code == 413:
		# 单条就超过中继上限：丢弃，避免无限重发把后面的消息全堵死。
		_relay_sending = {}
		last_error = "中继消息过大"
		_relay_note_fail()
		return
	_relay_outbox = sent_items + _relay_outbox
	_relay_sending = {}
	_relay_note_fail()


func _on_relay_poll_done(result: int, code: int, _headers: PackedStringArray,
		body: PackedByteArray) -> void:
	_relay_polling = false
	if _relay_dead or stopped:
		return
	if result != HTTPRequest.RESULT_SUCCESS or code == 0:
		_relay_poll_note_fail()
		return
	if code == 403:
		_relay_fail("中继房间不可用（%d）" % code)
		return
	if code == 404:
		var now_404 := Time.get_ticks_msec()
		if _relay_not_found_since <= 0:
			_relay_not_found_since = now_404
		if now_404 - _relay_not_found_since >= RELAY_NOT_FOUND_GRACE_MS:
			_relay_fail("中继房间不可用（%d）" % code)
		else:
			_relay_poll_note_fail()
		return
	if code == 204:
		_relay_poll_fails = 0
		_relay_poll_retry_at_ms = 0
		_relay_fails = 0
		_relay_retry_at_ms = 0
		_relay_not_found_since = 0
		_relay_last_poll_ms = 0
		last_error = ""
		return
	if code != 200:
		last_error = "中继返回 %d" % code
		_relay_poll_note_fail()
		return
	_relay_poll_fails = 0
	_relay_poll_retry_at_ms = 0
	_relay_fails = 0
	_relay_retry_at_ms = 0
	_relay_not_found_since = 0
	# 本轮带回消息（可能还有下一批）：下一帧立即继续拉，不再空等轮询间隔。
	_relay_last_poll_ms = 0
	last_error = ""
	var parsed = JSON.parse_string(body.get_string_from_utf8())
	if not parsed is Dictionary:
		return
	var d: Dictionary = parsed
	_relay_cursor = int(d.get("cursor", _relay_cursor))
	# 中继模式下 peerOnline=false 只代表客机最近 8 秒没轮询（切后台/锁屏/弱网），
	# 不能据此拆掉伪连接和席位：否则客机回来发补同步会被当成“未入席”拒绝，
	# 房主也因席位离线永久 PAUSED。保留已认证连接，等客机回来继续用。
	var peers_map = d.get("peers", null)
	if peers_map is Dictionary:
		for raw_key in (peers_map as Dictionary).keys():
			var seat := _relay_seat_for_key(str(raw_key))
			if seat == "":
				continue
			_relay_peers_online[seat] = bool((peers_map as Dictionary)[raw_key])
	else:
		# 旧服务端只回一个 peerOnline：归到主客席，保持 1V1 兼容。
		var primary := _relay_primary_seat()
		if primary != "":
			_relay_peers_online[primary] = bool(d.get("peerOnline", false))
	_relay_guest_online = _relay_guest_online_compat()
	_relay_rebind_online_guests()
	var msgs: Array = d.get("messages", [])
	var sources: Array = d.get("from", [])
	for i in msgs.size():
		var from_key := str(sources[i]) if i < sources.size() else ""
		_on_relay_frame(str(msgs[i]), from_key)


## 房主刷新续开后，中继里标记在线的客席在本进程还没有伪连接：
## 直接按 guestKey 对应的席位补建已认证连接并补发全量 welcome，客机无需先吃一次 NOT_JOINED。
func _relay_rebind_online_guests() -> void:
	if session == null:
		return
	for raw_seat in session.seats.keys():
		var seat := str(raw_seat)
		if local_boxes.has(seat):
			continue
		if not bool(_relay_peers_online.get(seat, false)):
			continue
		if peers.has(seat):
			continue
		var c := {"ws": RelaySocket.new(self, seat), "seat": seat, "authed": true,
			"ws_open": true, "born": Time.get_ticks_msec(),
			"last_seen": Time.get_ticks_msec()}
		_relay_conns[seat] = c
		peers[seat] = c
		_send_conn(c, _welcome(seat))
		_seat_seen_online[seat] = true
		_seat_offline_since.erase(seat)
		if session.has_method("set_seat_offline"):
			session.set_seat_offline(seat, false)


## 收到某客席经中继转来的一条文本：按来源 key 归到该席的伪连接，首条消息时建立。
## 每次新连接都配一个新的 RelaySocket（带目标席），避免同一席位重连时旧连接关闭把新连接也关掉。
func _on_relay_frame(text: String, from_key: String = "") -> void:
	var seat := _relay_seat_for_key(from_key)
	if seat == "":
		if from_key != "":
			return
		# 旧服务端不回 from：只有单客席时归到主客席。
		seat = _relay_primary_seat()
		if seat == "":
			return
	var conn: Dictionary = _relay_conns.get(seat, {})
	if not conn.is_empty():
		var old_ws = conn.get("ws")
		if old_ws == null or old_ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
			# 伪连接已被关闭（心跳超时/对端离线）：丢弃旧字典，按新连接重建。
			conn = {}
	if conn.is_empty():
		conn = {"ws": RelaySocket.new(self, seat), "seat": "", "authed": false,
			"ws_open": true, "born": Time.get_ticks_msec(),
			"last_seen": Time.get_ticks_msec()}
		_relay_conns[seat] = conn
	_on_packet(conn, text)


func _relay_fail(text: String) -> void:
	last_error = text
	_relay_dead = true
	for raw_seat in _relay_conns.keys():
		var c: Dictionary = _relay_conns[raw_seat]
		_drop_conn(c)
	_relay_conns.clear()


## 关房时通知中继删掉本局房间：客机下一次轮询立刻拿到 404，不必等在线超时。
func _relay_notify_close() -> void:
	if relay_room == "" or relay_origin == "":
		return
	if _relay_tree == null or not is_instance_valid(_relay_tree) or not _relay_tree.is_inside_tree():
		return
	var req := HTTPRequest.new()
	req.timeout = 5.0
	req.accept_gzip = false
	_relay_tree.add_child(req)
	req.request_completed.connect(func(_r, _c, _h, _b): req.queue_free())
	var err := req.request("%s%s/close" % [relay_origin, relay_path],
		PackedStringArray(["Content-Type: application/json"]), HTTPClient.METHOD_POST,
		JSON.stringify({"room": relay_room, "key": relay_host_key}))
	if err != OK:
		req.queue_free()


func _heartbeat(now: int) -> void:
	if now - _last_beat >= heartbeat_interval_ms:
		_last_beat = now
		for seat in peers.keys():
			if relay_mode and not bool(_relay_peers_online.get(str(seat), false)):
				continue
			var c = peers[seat]
			_send_conn(c, Proto.build(Proto.T_PING, {
				"matchId": match_id, "seq": int(session.seq)}))
	if relay_mode:
		# 中继模式由服务端的在线状态与客机自动重入席负责恢复；这里不因心跳超时
		# 拆席，避免手机切后台超过 30 秒就把对局判死。
		return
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


## 给状态栏用：中继模式下区分“席位仍有效但对方暂时没轮询”和“还没入席”。
func is_peer_online(seat: String) -> bool:
	if relay_mode:
		return peers.has(seat) and bool(_relay_peers_online.get(seat, false))
	return is_seat_online(seat)


func relay_dead() -> bool:
	return relay_mode and _relay_dead


## 联机 PVE：裁判进程按节拍推进 AI 方，每一步与人类提交一样广播给所有席位。
func _pump_ai() -> void:
	if session == null or not session.has_ai_side():
		return
	# 网页中继模式下 AI 每拍都要广播整份 view 给远端人类席位：先把积压送到再推下一拍，
	# 否则远端会一直追不上房主浏览器，操作响应也排在旧广播后面越等越久。
	if relay_mode and _relay_pending_chars() >= RELAY_AI_BACKLOG_CHARS:
		return
	var now := Time.get_ticks_msec()
	if now - _ai_last_beat_ms < ai_beat_ms:
		return
	_ai_last_beat_ms = now
	var r: Dictionary = {}
	if session.has_method("pump_ai_batch"):
		r = session.pump_ai_batch(12, 64)
	else:
		r = session.pump_ai_beat()
	if not bool(r.get("ok", false)):
		var detail := str(r.get("detail", ""))
		if detail == "":
			detail = str(r.get("error", ""))
		if detail == "":
			detail = "AI 无法继续行动"
		last_error = "AI 停表：%s" % detail
		return
	if bool(r.get("acted", false)):
		_dispatch_messages(r.get("messages", {}) as Dictionary)
		# 大剧本批推进时不等 90ms 节拍：只要批内走了多步，下一帧继续；
		# 一拍的普通节奏仍按 ai_beat_ms 走。
		if int(r.get("steps", 1)) > 1:
			_ai_last_beat_ms = now - ai_beat_ms + 16


## 把单席在线状态同步给裁判（仅掉线超宽限才标记）：在线/重连立即清掉标记。
## 曾在线过的席按短宽限；从未入席的预留席按长宽限，避免开局加载慢/续局未连入被跳过。
func _sync_session_presence() -> void:
	if session == null or stopped or not session.has_method("set_seat_offline"):
		return
	var now := Time.get_ticks_msec()
	for raw in session.seats.keys():
		var seat := str(raw)
		if local_boxes.has(seat):
			continue
		if is_peer_online(seat):
			_seat_seen_online[seat] = true
			_seat_offline_since.erase(seat)
			session.set_seat_offline(seat, false)
			# 中继客席回线不一定重发 HELLO（伪连接还在）：主动补一份 resync welcome，
			# 清掉待重同步并直接给最新全量局面，不等看门狗或下一笔提交。
			if session.has_method("seat_needs_resync") and session.seat_needs_resync(seat):
				var w := _welcome(seat, "resync")
				if not _send_seat(seat, w) and local_boxes.has(seat):
					local_boxes[seat].append(w)
			continue
		if not _seat_offline_since.has(seat):
			_seat_offline_since[seat] = now
		var grace := SEAT_PRESENCE_GRACE_MS \
			if bool(_seat_seen_online.get(seat, false)) else SEAT_NEVER_JOINED_GRACE_MS
		if now - int(_seat_offline_since[seat]) >= grace:
			session.set_seat_offline(seat, true)


## 按方在线：同方还有任意一席在线就不算掉线（有人在线就行）；整方离线超过
## 宽限时间才暂停，避免单人掉线时其余人继续推局面。
func _offline_side_block() -> String:
	var now := Time.get_ticks_msec()
	var online := {}
	for side in session.ai_sides.keys():
		online[str(side)] = true
	for seat in session.seats.keys():
		if is_seat_online(str(seat)):
			online[str(session.seats[seat])] = true
	for seat in session.seats.keys():
		var side := str(session.seats[seat])
		if online.get(side, false):
			_side_offline_since.erase(side)
		elif not _side_offline_since.has(side):
			_side_offline_since[side] = now
	for side in _side_offline_since.keys():
		if int(now) - int(_side_offline_since[side]) >= SIDE_GRACE_MS:
			if session.state != null:
				return str(session.state.side_name(str(side)))
			return str(side)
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
	# 客机看门狗补同步：与本地席位同一条口径，回一份本席 welcome。
	# 早先只在 local_send 里认 resync，联机空闲超过 4 秒就被回“未知消息类型”，
	# 客机随后把这条错误当成提交失败。
	if type == Proto.T_RESYNC:
		_send_conn(c, _welcome(str(c.get("seat", "")), "resync"))
		return
	if type == Proto.T_OVERLAY:
		var from_seat := str(c.get("seat", ""))
		var om := _overlay_accept(from_seat, str(msg.get("op", "")), msg)
		if not om.is_empty():
			_overlay_broadcast(om, from_seat)
		return
	if type != Proto.T_COMMAND and type != Proto.T_ANSWER and type != Proto.T_COMMAND_BATCH:
		_reject_conn(c, Proto.ERR_UNKNOWN_TYPE)
		return
	var blocked := _offline_side_block()
	if blocked != "":
		_reject_conn(c, Proto.ERR_PAUSED, "%s 席整方掉线，对局已暂停" % blocked)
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
	# 中继模式只有一个共享伪连接：同一席位重复 HELLO 时不能把它关掉，直接复用重发 welcome。
	if peers.has(seat):
		if relay_mode and is_same(peers[seat], c):
			pass
		else:
			_close_peer(seat)
	c["seat"] = seat
	c["authed"] = true
	c["last_seen"] = Time.get_ticks_msec()
	peers[seat] = c
	# 已认证连接不再占握手池；后续由 poll() 的 peers 循环继续泵。
	pending.erase(c)
	if bool(msg.get("slimView", false)) and session.has_method("mark_slim"):
		session.mark_slim(seat)
	if bool(msg.get("deltaView", false)) and session.has_method("mark_delta"):
		session.mark_delta(seat)
	if bool(msg.get("batchCommit", false)) and session.has_method("mark_batch"):
		session.mark_batch(seat)
	var w := _welcome(seat)
	_send_conn(c, w)
	c["last_seq"] = int(session.seq)


func _welcome(seat: String, reason: String = "") -> Dictionary:
	var logs: Array = session.welcome_logs()
	var v: Dictionary = session.view_for(seat)
	if session.has_method("note_welcome"):
		session.note_welcome(seat, v)
	var msg := Proto.build(Proto.T_WELCOME, {
		"matchId": match_id,
		"seat": seat,
	        "side": str(session.seat_side(seat)),
		"seq": int(session.seq),
		"view": v,
		"decision": session._public_decision(seat),
		"resumeToken": str(resume_tokens.get(seat, "")),
		# 客机本地战报从开局起只带本机初始日志；连上/补同步时用裁判的完整公共战报对齐。
		"logs": logs,
		# 协作覆盖层快照只随 welcome 补发，不属于局面；resync/重连后画笔不丢。
		"overlay": _overlay_snapshot(),
		"batchCommit": true,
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
	# ws 既可能是 WebSocketPeer，也可能是中继模式的 RelaySocket（同接口鸭子类型）。
	var ws = c.get("ws")
	if ws == null:
		return false
	if check_state and ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return false
	var send_err = ws.send_text(JSON.stringify(msg))
	# 发送后立即泵一次，保证大帧（welcome 含本席局面）不必等下一轮 poll 才出站。
	ws.poll()
	return int(send_err) == OK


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
	var ws = c.get("ws")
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
	if relay_mode:
		for raw_seat in _relay_conns.keys():
			if is_same(c, _relay_conns[raw_seat]):
				_relay_conns.erase(raw_seat)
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
