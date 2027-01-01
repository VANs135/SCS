extends RefCounted

## UI 用的好友直连门面：房主开房 / 复制邀请 / 客机加入 / 本席提交。
##
## 网络层（DirectHost + WssClient）已经独立可测；这个文件只把 UI 需要的
## 生命周期收成两段，避免把 TCP、TLS、WebSocket 的细节散进 app.gd / home.gd。
## 不依赖场景树；UI 在自己的 _process 里调 poll()。

const SessionScript = preload("res://scripts/net/match_session.gd")
const StoreScript = preload("res://scripts/net/match_store.gd")
const HostScript = preload("res://scripts/net/direct_host.gd")
const WssScript = preload("res://scripts/net/wss_client.gd")
const RelayClientScript = preload("res://scripts/net/relay_client.gd")
const ClientScript = preload("res://scripts/net/client_session.gd")
const LobbyClientScript = preload("res://scripts/net/lobby_client.gd")
const TransportScript = preload("res://scripts/net/transport.gd")
const Manifest = preload("res://scripts/net/content_manifest.gd")
const Proto = preload("res://scripts/net/protocol.gd")
const NetArchiveScript = preload("res://scripts/net/net_archive.gd")

const INVITE_PREFIX := "SCS1:"


class HostLocalLink:
	extends RefCounted
	var owner = null

	func _init(host_ref) -> void:
		owner = host_ref

	func attach(seat: String) -> Dictionary:
		return owner.local_attach(seat)

	func detach(_seat: String) -> void:
		pass

	func send(seat: String, msg: Dictionary) -> Dictionary:
		return owner.local_send(seat, msg)

	func poll(seat: String) -> Array:
		return owner.local_poll(seat)


class HostSeat:
	extends RefCounted
	var session = null
	var host = null
	var client = null
	var port := 0
	var error := ""

	func poll() -> void:
		if host != null:
			host.poll()
		if client != null:
			client.pump()

	## 房主自己的操作也走同一套命令入口，不直接改 GameState。
	func submit(kind: String, payload: Dictionary) -> Dictionary:
		return client.submit(kind, payload)

	func answer(kind: String, choice: Dictionary) -> Dictionary:
		return client.answer(kind, choice)

	func invite_text(seat: String, lan_host: String, ttl: int = 1800) -> String:
		var inv: Dictionary = host.make_invite(seat, lan_host, ttl)
		if not bool(inv.get("ok", true)) and inv.has("error"):
			return ""
		return INVITE_PREFIX + Marshalls.utf8_to_base64(JSON.stringify(inv))

	func stop() -> void:
		if client != null:
			client.leave()
		if host != null:
			host.stop()


class GuestSeat:
	extends RefCounted
	const PREFIX := "SCS1:"
	const RECONNECT_RETRY_MS := 2500
	const LOBBY_REQUEST_TIMEOUT_MS := 4000
	const LOBBY_PING_MS := 3000
	## 无大厅的同邀请重试（网页中继 / 桌面好友直连）等房主回来的最长时间；
	## 超时才转终态错误，避免一直转圈。
	const SAME_INVITE_REJOIN_TIMEOUT_MS := 120000
	var link = null
	var client = null
	var invite := {}
	var invite_text := ""
	var seat := ""
	var resume_token := ""
	var _rejoin_tries := 0
	var _rejoin_welcome_mark := 0
	var _same_invite_reconnect_since := 0
	var status := "idle"       # idle / connecting / joining / ready / reconnecting / error
	var error := ""
	var lobby := {}
	var auto_reconnect := false
	var lobby_client = null
	var lobby_req := ""
	var lobby_req_ms := 0
	var lobby_ping_ms := 0
	var next_reconnect_ms := 0
	var fallback_used := false
	var link_factory: Callable = Callable()
	var tree_node: Node = null

	func begin(invite_data: Dictionary, seat_override: String = "",
			initial_resume: String = "", lobby_info: Dictionary = {}) -> Dictionary:
		if invite_data.is_empty() or str(invite_data.get("kind", "")) != "scs-direct-invite":
			status = "error"
			error = "邀请内容无法识别"
			return {"ok": false, "error": error}
		var sid := seat_override if seat_override != "" else str(invite_data.get("seat", ""))
		if sid == "":
			status = "error"
			error = "邀请没有席位"
			return {"ok": false, "error": error}
		var want_digest := str(invite_data.get("contentDigest", ""))
		var work := str(invite_data.get("workId", ""))
		var scen := str(invite_data.get("scenarioId", ""))
		if want_digest != "" and work != "":
			var local := Manifest.build(work, scen)
			if str(local.get("digest", "")) != want_digest:
				status = "error"
				error = "作品版本不同：本机与房主的作品/剧本/规则文件不一致"
				return {"ok": false, "error": error, "code": Proto.ERR_PACK_MISMATCH}
		invite = invite_data
		seat = sid
		resume_token = initial_resume
		_rejoin_tries = 0
		_same_invite_reconnect_since = 0
		attach_lobby(lobby_info)
		link = _new_link()
		client = ClientScript.new(link, seat)
		var r: Dictionary = link.connect_invite(invite, seat)
		if not bool(r.get("ok", false)):
			status = "error"
			error = str(r.get("error", "连接失败"))
			# 大厅局在裁判刚重启/端口还没起来时也会先连失败；保留 GuestSeat
			# 让客户端向大厅重新取邀请，而不是在菜单里直接丢掉这个席位。
			if _lobby_ready() and not error.contains("作品版本"):
				_begin_reconnect(error)
				return {"ok": true, "seat": seat, "url": "", "pending": true}
			return r
		status = "connecting"
		return {"ok": true, "seat": seat, "url": str(r.get("url", ""))}

	## 大厅局把服务器地址、证书、席位凭证交给客机；只有四者齐全才启用热重连。
	func attach_lobby(info: Dictionary) -> void:
		lobby = info.duplicate(true) if info is Dictionary else {}
		if str(lobby.get("matchId", "")) == "" and not invite.is_empty():
			lobby["matchId"] = str(invite.get("matchId", ""))
		auto_reconnect = _lobby_ready()

	func poll() -> void:
		if client == null:
			return
		client.pump()
		if not _lobby_ready() and _same_invite_reconnect_since > 0 \
				and status in ["reconnecting", "connecting", "joining"] \
				and Time.get_ticks_msec() - _same_invite_reconnect_since > SAME_INVITE_REJOIN_TIMEOUT_MS:
			_same_invite_reconnect_since = 0
			status = "error"
			error = "房主长时间未回来，联机已断开"
			return
		if status == "connecting":
			if link != null and link.is_open():
				_join_now()
			elif link != null and link.last_error != "":
				_handle_link_failure(link.last_error)
			return
		if status == "joining":
			if int(client.seq) >= 0:
				_mark_ready()
			elif client.last_error != "":
				_handle_link_failure(client.last_error)
			elif link == null or (not link.is_open() and link.last_error != ""):
				var link_error := "连接已断开" if link == null else str(link.last_error)
				_handle_link_failure(link_error)
			return
		if status == "ready":
			if link == null or not link.is_open():
				var reason := "连接已断开，正在重连房主…" if not _lobby_ready() \
					else "连接已断开，正在向大厅申请新邀请…"
				if link != null and link.last_error != "":
					reason = "连接已断开：" + link.last_error
				_begin_reconnect(reason)
				return
			if _rejoin_tries > 0 and int(client.welcome_count) > _rejoin_welcome_mark:
				_rejoin_tries = 0
			if client.rejoin_needed:
				# 房主端已不认这条连接（例如手机切后台后旧伪连接被清）：用续局凭证重发 HELLO。
				client.rejoin_needed = false
				_rejoin_tries += 1
				if _rejoin_tries > 3:
					_rejoin_tries = 0
					_handle_link_failure("入席凭证已失效")
					return
				_rejoin_welcome_mark = int(client.welcome_count)
				_send_rejoin_hello()
				_poll_lobby_keepalive()
				return
			_poll_lobby_keepalive()
			return
		if status == "reconnecting":
			_poll_reconnect()
		elif status == "error" and _lobby_ready():
			if Time.get_ticks_msec() >= next_reconnect_ms:
				_begin_reconnect(error if error != "" else "正在重试连接")

	func submit(kind: String, payload: Dictionary) -> Dictionary:
		if client == null:
			return {"ok": false, "error": "尚未加入"}
		return client.submit(kind, payload)

	func answer(kind: String, choice: Dictionary) -> Dictionary:
		if client == null:
			return {"ok": false, "error": "尚未加入"}
		return client.answer(kind, choice)

	func stop() -> void:
		auto_reconnect = false
		_close_lobby()
		if client != null:
			client.leave()
		elif link != null:
			link.close()

	func _lobby_ready() -> bool:
		return str(lobby.get("host", "")) != "" and int(lobby.get("port", 0)) > 0 \
			and str(lobby.get("cert", "")) != "" and str(lobby.get("token", "")) != ""

	## 测试可注入带延迟的 WSS；生产默认仍创建真实 WssClient。
	## 邀请带 relayOrigin/room 时改走站点 HTTP 中继（网页版没有自签证书直连）。
	func _new_link() -> RefCounted:
		if link_factory.is_valid():
			var custom = link_factory.call()
			if custom is RefCounted:
				return custom
		if str(invite.get("relayOrigin", "")) != "" or str(invite.get("room", "")) != "":
			return RelayClientScript.new(tree_node)
		return WssScript.new()

	func _join_now() -> void:
		status = "joining"
		var token := resume_token if resume_token != "" else str(invite.get("token", ""))
		var r: Dictionary = client.join({"token": token,
			"matchId": str(invite.get("matchId", ""))})
		if not bool(r.get("ok", false)) and client.last_error != "":
			_handle_link_failure(client.last_error)

	func _mark_ready() -> void:
		status = "ready"
		fallback_used = false
		_rejoin_tries = 0
		_same_invite_reconnect_since = 0
		error = ""
		var auth_token := str(client.auth.get("token", ""))
		if auth_token != "":
			resume_token = auth_token
		if lobby_client != null:
			lobby_ping_ms = Time.get_ticks_msec()


	func _relay_mode() -> bool:
		return str(invite.get("relayOrigin", "")) != "" or str(invite.get("room", "")) != ""


	## 没有大厅重新派邀请时，能否拿原邀请原地重试：
	## 中继局靠原中继房+续局凭证；桌面直连靠原房主地址+续局凭证。
	func _same_invite_retryable() -> bool:
		if _relay_mode():
			return true
		return str(invite.get("host", "")) != "" and str(invite.get("token", "")) != ""


	func _invite_text_for_retry() -> String:
		if invite_text.strip_edges() != "":
			return invite_text
		return PREFIX + Marshalls.utf8_to_base64(JSON.stringify(invite))


	## 中继局遇到这些原因说明房间/席位已经作废，重试无意义，直接进错误态。
	func _relay_terminal_reason(reason: String) -> bool:
		for key in ["房间不存在", "凭证无效", "无法识别", "另一局", "别的席位",
				"另一份作品包", "没有本席邀请", "作品版本", "邀请没有席位"]:
			if reason.contains(key):
				return true
		return false


	func _send_rejoin_hello() -> void:
		var token := resume_token if resume_token != "" else str(invite.get("token", ""))
		var r: Dictionary = client.join({"token": token,
			"matchId": str(invite.get("matchId", ""))})
		if not bool(r.get("ok", false)) and client.last_error != "":
			_handle_link_failure(client.last_error)

	func _handle_link_failure(reason: String) -> void:
		if _try_join_token_fallback():
			return
		_begin_reconnect(reason)

	## 原 resumeToken 在房主重建 tokens 文件后可能失效；此时如果大厅给了
	## 一张尚未消费的新邀请，允许退回一次性 join token 再试一次。
	func _try_join_token_fallback() -> bool:
		if fallback_used or resume_token == "" or str(invite.get("token", "")) == "":
			return false
		fallback_used = true
		resume_token = ""
		if client != null:
			client.leave()
		var new_link = _new_link()
		client.rebind(new_link)
		link = new_link
		var r: Dictionary = link.connect_invite(invite, seat)
		if not bool(r.get("ok", false)):
			_begin_reconnect("新邀请连接失败：" + str(r.get("error", "未知错误")))
			return true
		status = "connecting"
		error = "原续局凭证失效，正在用新邀请重试…"
		return true

	func _begin_reconnect(reason: String) -> void:
		if status == "reconnecting":
			return
		if not _lobby_ready():
			# 没有大厅 WSS 热重连时，同一中继房/同一房主地址与客席续局凭证仍在，
			# 允许用续局凭证直接重试（房主切后台、网络瞬断回来后可自动续上）。
			if not _same_invite_retryable() or _relay_terminal_reason(reason):
				status = "error"
				error = reason
				return
		if client != null:
			client.leave()
		if link != null:
			link.close()
		link = null
		fallback_used = false
		_rejoin_tries = 0
		lobby_req = ""
		_close_lobby()
		status = "reconnecting"
		error = reason
		next_reconnect_ms = 0
		if not _lobby_ready():
			_same_invite_reconnect_since = Time.get_ticks_msec()

	func _poll_reconnect() -> void:
		var now := Time.get_ticks_msec()
		if now < next_reconnect_ms:
			return
		if not _lobby_ready():
			# 网络直连/网页中继：重连原地址或同一中继房，再用续局凭证 HELLO。
			_try_reconnect_invite(_invite_text_for_retry())
			return
		if lobby_client == null:
			var lc = LobbyClientScript.new()
			var opened: Dictionary = lc.open_lobby(str(lobby.get("host", "")),
				int(lobby.get("port", 0)), str(lobby.get("cert", "")),
				str(lobby.get("cn", "SCS Lobby")))
			if not bool(opened.get("ok", false)):
				error = "大厅连接失败：" + str(opened.get("error", "未知错误"))
				_schedule_reconnect()
				return
			lobby_client = lc
			lobby_req = ""
		var messages: Array = lobby_client.poll()
		if lobby_client.last_error != "" and not lobby_client.opened:
			error = "大厅：" + str(lobby_client.last_error)
			_close_lobby()
			_schedule_reconnect()
			return
		if not lobby_client.opened:
			return
		if lobby_req != "" and now - lobby_req_ms > LOBBY_REQUEST_TIMEOUT_MS:
			error = "大厅邀请请求超时，正在重试…"
			_close_lobby()
			_schedule_reconnect()
			return
		if lobby_req == "":
			lobby_req = lobby_client.match_info(str(lobby.get("token", "")))
			lobby_req_ms = now
			if lobby_req == "":
				error = "大厅请求发送失败：" + str(lobby_client.last_error)
				_close_lobby()
				_schedule_reconnect()
			return
		for raw in messages:
			if not raw is Dictionary:
				continue
			var msg: Dictionary = raw
			if str(msg.get("reqId", "")) != lobby_req:
				continue
			lobby_req = ""
			if not bool(msg.get("ok", false)):
				var code_s := str(msg.get("code", ""))
				if code_s in ["NOT_JOINED", "NO_ROOM", "ROOM_CLOSED", "NOT_PLAYING", "NO_INVITE"]:
					_lobby_fallback_reconnect(str(msg.get("error", code_s)))
					return
				error = "大厅：" + str(msg.get("error", msg.get("code", "请求失败")))
				_close_lobby()
				_schedule_reconnect()
				return
			var next_invite = msg.get("invite", "")
			if not next_invite is String or str(next_invite) == "":
				error = "大厅没有返回本席邀请，正在重试…"
				_close_lobby()
				_schedule_reconnect()
				return
			_try_reconnect_invite(str(next_invite))
			return

	## 大厅房间账本已丢（站点重启/换实例）但中继房可能还在：退回原邀请+续局凭证
	## 直接重连房主，不再卡在向大厅要新邀请的循环里。
	func _lobby_fallback_reconnect(reason: String) -> void:
		_close_lobby()
		if not _same_invite_retryable():
			error = "大厅：" + reason
			status = "error"
			return
		lobby = {}
		error = "大厅房间不可用，改用原邀请重连房主…"
		status = "reconnecting"
		next_reconnect_ms = 0
		if _same_invite_reconnect_since == 0:
			_same_invite_reconnect_since = Time.get_ticks_msec()

	func _try_reconnect_invite(text_value: String) -> void:
		var inv := _decode_invite(text_value)
		if inv.is_empty():
			error = "大厅返回的邀请无法识别"
			_schedule_reconnect()
			return
		var want_mid := str(invite.get("matchId", ""))
		if want_mid != "" and str(inv.get("matchId", "")) != want_mid:
			error = "大厅返回了另一局的邀请，仍在等待本局…"
			_schedule_reconnect()
			return
		if str(inv.get("seat", "")) != seat:
			error = "大厅返回了别的席位邀请，仍在等待本席…"
			_schedule_reconnect()
			return
		var want_digest := str(inv.get("contentDigest", ""))
		var work := str(inv.get("workId", ""))
		if want_digest != "" and work != "":
			var local := Manifest.build(work, str(inv.get("scenarioId", "")))
			if str(local.get("digest", "")) != want_digest:
				error = "新邀请对应另一份作品包，无法自动重连"
				_schedule_reconnect()
				return
		invite = inv.duplicate(true)
		invite_text = text_value
		fallback_used = false
		_rejoin_tries = 0
		if client != null:
			client.leave()
		var new_link = _new_link()
		client.rebind(new_link)
		link = new_link
		var r: Dictionary = link.connect_invite(invite, seat)
		if not bool(r.get("ok", false)):
			error = "新裁判连接失败：" + str(r.get("error", "未知错误"))
			_schedule_reconnect()
			return
		status = "connecting"
		if error == "":
			error = "正在重新连接房主…"

	func _decode_invite(text: String) -> Dictionary:
		var raw := text.strip_edges()
		if raw.begins_with(PREFIX):
			raw = raw.substr(PREFIX.length())
		var parsed = JSON.parse_string(Marshalls.base64_to_utf8(raw))
		if parsed is Dictionary and str((parsed as Dictionary).get("kind", "")) == "scs-direct-invite":
			return parsed
		return {}

	func _schedule_reconnect() -> void:
		if not _lobby_ready() and not _same_invite_retryable():
			status = "error"
			return
		status = "reconnecting"
		next_reconnect_ms = Time.get_ticks_msec() + RECONNECT_RETRY_MS

	func _poll_lobby_keepalive() -> void:
		if lobby_client == null:
			return
		lobby_client.poll()
		if lobby_client.last_error != "" and not lobby_client.opened:
			_close_lobby()
			return
		if not lobby_client.opened:
			return
		var now := Time.get_ticks_msec()
		if now - lobby_ping_ms >= LOBBY_PING_MS:
			lobby_ping_ms = now
			lobby_client.ping()

	func _close_lobby() -> void:
		if lobby_client != null:
			lobby_client.close()
			lobby_client = null
		lobby_req = ""
		lobby_req_ms = 0
		lobby_ping_ms = 0


static func parse_text(text: String) -> Dictionary:
	var raw := text.strip_edges()
	if raw.begins_with(INVITE_PREFIX):
		raw = raw.substr(INVITE_PREFIX.length())
	var parsed = JSON.parse_string(Marshalls.base64_to_utf8(raw))
	if parsed is Dictionary and str((parsed as Dictionary).get("kind", "")) == "scs-direct-invite":
		return parsed
	return {}


static func decode_invite(text: String) -> Dictionary:
	return parse_text(text)


## 粘邀请直接开客机：解码 + 建连接，返回 GuestSeat；UI 每帧调 guest.poll()。
## tree_node 给网页中继模式挂 HTTPRequest 用（桌面直连可传 null）。
static func join_text(text: String, seat_override: String = "",
		resume_token: String = "", lobby_info: Dictionary = {},
		link_factory: Callable = Callable(), tree_node: Node = null) -> Dictionary:
	var inv := parse_text(text)
	if inv.is_empty():
		return {"ok": false, "error": "邀请内容无法识别"}
	var guest := GuestSeat.new()
	guest.link_factory = link_factory
	guest.tree_node = tree_node
	guest.invite_text = text
	var r: Dictionary = guest.begin(inv, seat_override, resume_token, lobby_info)
	if not bool(r.get("ok", false)):
		return r
	return {"ok": true, "guest": guest, "seat": str(r.get("seat", ""))}


static func create_host(work_id: String, scenario_id: String, seed: int,
		seats: Dictionary, listen_port: int = 7777, host_seat: String = "a",
		save_dir: String = "user://net_matches", match_id: String = "") -> Dictionary:
	var game := GameState.new()
	if not game.load_work(work_id, scenario_id, seed):
		return {"ok": false, "error": "作品或剧本无法载入"}
	var mid := match_id
	if mid == "":
		mid = "m_%d" % int(Time.get_ticks_msec())
	var store = StoreScript.new()
	store.setup(save_dir, mid)
	var session = SessionScript.new()
	var r: Dictionary = session.setup_new(game, seats, store, work_id, scenario_id)
	if not bool(r.get("ok", false)):
		return {"ok": false, "error": str(r.get("error", "开局快照失败"))}
	return _host_from_session(session, mid, listen_port, host_seat)


## 房主重启后续开：从最近检查点恢复同一对局，再按原端口/新端口重新邀请。
static func resume_host(save_dir: String, match_id: String,
		listen_port: int = 7777, host_seat: String = "a") -> Dictionary:
	var store = StoreScript.new()
	store.setup(save_dir, match_id)
	var rr: Dictionary = SessionScript.resume(store, match_id)
	if not bool(rr.get("ok", false)):
		return {"ok": false, "error": str(rr.get("error", "存档无法恢复"))}
	return _host_from_session(rr.get("session"), match_id, listen_port, host_seat)


static func _restore_session_from_archive(archive_data: Dictionary, seats: Dictionary,
		ai_sides: Dictionary, mid: String, store) -> Dictionary:
	if not archive_data is Dictionary or not archive_data.get("snapshot") is Dictionary \
			or (archive_data.get("snapshot") as Dictionary).is_empty():
		return {"ok": false, "error": "联机存档内容为空"}
	var prep: Dictionary = NetArchiveScript.prepare_snapshot(
		archive_data.get("snapshot", {}), seats, ai_sides, mid)
	if not bool(prep.get("ok", false)):
		return {"ok": false, "error": str(prep.get("error", "联机存档无法恢复"))}
	var rr: Dictionary = SessionScript.restore_from_snapshot(
		prep.get("snapshot"), store, mid)
	if not bool(rr.get("ok", false)):
		return {"ok": false, "error": str(rr.get("error", "联机存档无法恢复")),
			"code": str(rr.get("code", ""))}
	var session = rr.get("session")
	var covered: Dictionary = NetArchiveScript.sides_covered(session, seats, ai_sides)
	if not bool(covered.get("ok", false)):
		return {"ok": false, "error": str(covered.get("error", "当前房间席位不完整"))}
	if store != null:
		var ck: Dictionary = store.write_checkpoint(int(session.seq), session.snapshot())
		if not bool(ck.get("ok", false)):
			return {"ok": false, "error": str(ck.get("error", "联机存档落盘失败"))}
	return {"ok": true, "session": session, "seq": int(session.seq)}


## 从联机存档开一个全新直连房：存档只带局面，席位表与 AI 方按当前房间重建，
## 新对局号与新邀请让另一批玩家入席继续。
static func create_host_from_archive(archive_data: Dictionary, seats: Dictionary,
		ai_sides: Dictionary, listen_port: int = 7777, host_seat: String = "a",
		save_dir: String = "user://net_matches", match_id: String = "") -> Dictionary:
	if not seats.has(host_seat):
		return {"ok": false, "error": "房主席位缺失"}
	var mid := match_id
	if mid == "":
		mid = "m_%d" % int(Time.get_ticks_msec())
	var store = StoreScript.new()
	store.setup(save_dir, mid)
	var restored: Dictionary = _restore_session_from_archive(archive_data, seats,
		ai_sides, mid, store)
	if not bool(restored.get("ok", false)):
		return restored
	var session = restored.get("session")
	var host = HostScript.new()
	var hs: Dictionary = host.start(session, listen_port)
	if not bool(hs.get("ok", false)):
		return {"ok": false, "error": str(hs.get("error", "监听失败")),
			"code": str(hs.get("code", ""))}
	var seat := HostSeat.new()
	seat.session = session
	seat.host = host
	seat.port = int(host.port)
	seat.client = ClientScript.new(HostLocalLink.new(host), host_seat)
	seat.client.join({"matchId": mid})
	return {"ok": true, "host": seat, "matchId": mid, "port": seat.port,
		"seat": host_seat, "side": str(session.seat_side(host_seat))}


## 从联机存档开一个全新网页中继房：新房间、新密钥、新邀请，玩家席位与 AI 方
## 由当前等待室配置重建，存档里不带任何旧玩家归属。
static func create_relay_host_from_archive(archive_data: Dictionary, seats: Dictionary,
		ai_sides: Dictionary, host_seat: String = "a",
		save_dir: String = "user://net_matches", match_id: String = "",
		tree_node: Node = null, origin: String = "", persist_store: bool = true) -> Dictionary:
	if not seats.has(host_seat):
		return {"ok": false, "error": "房主席位缺失"}
	var mid := match_id
	if mid == "":
		mid = "m_%d" % int(Time.get_ticks_msec())
	var store = null
	if persist_store and not OS.has_feature("web"):
		store = StoreScript.new()
		store.setup(save_dir, mid)
	var restored: Dictionary = _restore_session_from_archive(archive_data, seats,
		ai_sides, mid, store)
	if not bool(restored.get("ok", false)):
		return restored
	var session = restored.get("session")
	var host = HostScript.new()
	var hs: Dictionary = host.start_relay(session, tree_node, origin, "/relay", host_seat)
	if not bool(hs.get("ok", false)):
		return {"ok": false, "error": str(hs.get("error", "中继开房失败"))}
	var seat := HostSeat.new()
	seat.session = session
	seat.host = host
	seat.port = 0
	seat.client = ClientScript.new(HostLocalLink.new(host), host_seat)
	seat.client.join({"matchId": mid})
	return {"ok": true, "host": seat, "matchId": mid, "port": 0,
		"seat": host_seat, "side": str(session.seat_side(host_seat)), "relay": true}


static func _host_from_session(session, mid: String, listen_port: int,
		host_seat: String) -> Dictionary:
	var host = HostScript.new()
	var hs: Dictionary = host.start(session, listen_port)
	if not bool(hs.get("ok", false)):
		return {"ok": false, "error": str(hs.get("error", "监听失败")),
			"code": str(hs.get("code", ""))}
	var seat := HostSeat.new()
	seat.session = session
	seat.host = host
	seat.port = int(host.port)
	seat.client = ClientScript.new(HostLocalLink.new(host), host_seat)
	seat.client.join({"matchId": mid})
	return {"ok": true, "host": seat, "matchId": mid, "port": seat.port,
		"seat": host_seat, "side": str(session.seat_side(host_seat))}


## 网页中继开房：与 create_host 同口径，只是房主端不监听端口，走站点 HTTP 中继。
## origin 为站点地址（网页里取 location.origin；桌面/测试可显式传入）。
static func create_relay_host(work_id: String, scenario_id: String, seed: int,
		seats: Dictionary, host_seat: String = "a",
		save_dir: String = "user://net_matches", match_id: String = "",
		tree_node: Node = null, origin: String = "", ai_map: Dictionary = {},
		persist_store: bool = true) -> Dictionary:
	var game := GameState.new()
	if not game.load_work(work_id, scenario_id, seed):
		return {"ok": false, "error": "作品或剧本无法载入"}
	var mid := match_id
	if mid == "":
		mid = "m_%d" % int(Time.get_ticks_msec())
	# 网页版房间与房主页面同生共死（刷新/关闭即失效），每笔命令落盘且回读校验
	# 没有续局收益，只会用整份快照的 JSON 规范化和写文件阻塞 WASM 主线程。
	# 站点中继局在浏览器里改用内存裁判；桌面/测试仍保留落盘。
	var store = null
	if persist_store and not OS.has_feature("web"):
		store = StoreScript.new()
		store.setup(save_dir, mid)
	var session = SessionScript.new()
	var r: Dictionary = session.setup_new(game, seats, store, work_id, scenario_id, ai_map)
	if not bool(r.get("ok", false)):
		return {"ok": false, "error": str(r.get("error", "开局快照失败"))}
	var host = HostScript.new()
	var hs: Dictionary = host.start_relay(session, tree_node, origin, "/relay", host_seat)
	if not bool(hs.get("ok", false)):
		return {"ok": false, "error": str(hs.get("error", "中继开房失败"))}
	var seat := HostSeat.new()
	seat.session = session
	seat.host = host
	seat.port = 0
	seat.client = ClientScript.new(HostLocalLink.new(host), host_seat)
	seat.client.join({"matchId": mid})
	return {"ok": true, "host": seat, "matchId": mid, "port": 0,
		"seat": host_seat, "side": str(session.seat_side(host_seat)), "relay": true}


## 网页房主刷新后按检查点续开中继房：恢复同一对局并沿用原房间/原 key/原游标，
## 客机凭原邀请自动续上，无需重新建房或重发邀请。
static func resume_relay_host(host_doc: Dictionary, tree_node: Node,
		origin: String = "") -> Dictionary:
	var snap = host_doc.get("snapshot", {})
	if not snap is Dictionary or (snap as Dictionary).is_empty():
		return {"ok": false, "error": "房主检查点缺失"}
	var mid := str(host_doc.get("matchId", ""))
	var rr: Dictionary = SessionScript.restore_from_snapshot(snap, null, mid)
	if not bool(rr.get("ok", false)):
		return {"ok": false, "error": str(rr.get("error", "房主检查点无法恢复")),
			"code": str(rr.get("code", ""))}
	var session = rr.get("session")
	var host_seat := str(host_doc.get("hostSeat", "a"))
	if not session.seats.has(host_seat):
		host_seat = "a" if session.seats.has("a") \
			else (str(session.seats.keys()[0]) if not session.seats.is_empty() else "")
	if host_seat == "":
		return {"ok": false, "error": "房主检查点缺少席位"}
	var host = HostScript.new()
	var continuation := {
		"room": str(host_doc.get("room", "")),
		"hostKey": str(host_doc.get("hostKey", "")),
		"guestKey": str(host_doc.get("guestKey", "")),
		"guestKeys": host_doc.get("guestKeys", {}),
		"cursor": int(host_doc.get("cursor", 0)),
		"stateRev": int(host_doc.get("stateRev", 0)),
		"onlinePeers": host_doc.get("onlinePeers", {}),
	}
	var hs: Dictionary = host.start_relay(session, tree_node, origin,
		str(host_doc.get("path", "/relay")), host_seat, continuation)
	if not bool(hs.get("ok", false)):
		return {"ok": false, "error": str(hs.get("error", "中继开房失败"))}
	var seat := HostSeat.new()
	seat.session = session
	seat.host = host
	seat.port = 0
	seat.client = ClientScript.new(HostLocalLink.new(host), host_seat)
	seat.client.join({"matchId": mid})
	return {"ok": true, "host": seat, "matchId": mid, "port": 0,
		"seat": host_seat, "side": str(session.seat_side(host_seat)),
		"relay": true, "resumed": true}


## 网页房主身份：刷新后凭这份身份向 /relay/hoststate 取回检查点并原房续开。
const WEB_HOST_IDENTITY_KEY := "scs_relay_host_v1"

static func host_identity_of(host) -> Dictionary:
	if host == null or host.host == null:
		return {}
	var h = host.host
	if not h.relay_mode or str(h.relay_room) == "":
		return {}
	return {
		"v": 1,
		"matchId": str(h.match_id),
		"seat": str(host.client.seat) if host.client != null else "a",
		"room": str(h.relay_room),
		"hostKey": str(h.relay_host_key),
		"guestKey": str(h.relay_guest_key),
		"guestKeys": h.relay_guest_keys.duplicate(),
		"path": str(h.relay_path),
		"origin": str(h.relay_origin),
	}

static func save_web_host_identity(host) -> void:
	if not OS.has_feature("web"):
		return
	var identity := host_identity_of(host)
	if identity.is_empty():
		return
	var raw := JSON.stringify(identity)
	JavaScriptBridge.eval("window.localStorage.setItem(%s,%s)" % [
		JSON.stringify(WEB_HOST_IDENTITY_KEY), JSON.stringify(raw)], true)

static func load_web_host_identity() -> Dictionary:
	if not OS.has_feature("web"):
		return {}
	var raw = JavaScriptBridge.eval(
		"window.localStorage.getItem(%s) || ''" % JSON.stringify(WEB_HOST_IDENTITY_KEY), true)
	if not raw is String or str(raw) == "":
		return {}
	var parsed = JSON.parse_string(str(raw))
	if parsed is Dictionary and str((parsed as Dictionary).get("room", "")) != "" \
			and str((parsed as Dictionary).get("hostKey", "")) != "":
		return parsed
	return {}

static func clear_web_host_identity() -> void:
	if not OS.has_feature("web"):
		return
	JavaScriptBridge.eval(
		"window.localStorage.removeItem(%s)" % JSON.stringify(WEB_HOST_IDENTITY_KEY), true)


## 刷新后恢复：异步向中继 GET /relay/hoststate 取回检查点，成功后交 resume_relay_host 续开。
## 房间/凭证已失效时返回明确 error_code，调用方据此清理本地身份。
class RelayHostResume:
	extends RefCounted
	var identity := {}
	var origin := ""
	var url := ""
	var http: HTTPRequest = null
	var status := "idle"       # idle / fetching / ready / error
	var host_doc := {}
	var error := ""
	var error_code := ""

	func begin(tree: Node, identity_data: Dictionary, origin_override: String = "") -> Dictionary:
		identity = identity_data.duplicate(true)
		var room := str(identity.get("room", ""))
		var key := str(identity.get("hostKey", ""))
		var path := str(identity.get("path", "/relay"))
		if not path.begins_with("/"):
			path = "/" + path
		origin = origin_override.strip_edges().trim_suffix("/")
		if origin == "":
			origin = str(identity.get("origin", "")).strip_edges().trim_suffix("/")
		if origin == "" and OS.has_feature("web"):
			var cur = JavaScriptBridge.eval("location.origin", true)
			if cur is String:
				origin = str(cur).trim_suffix("/")
		if room == "" or key == "" or origin == "" \
				or tree == null or not tree.is_inside_tree():
			status = "error"
			error = "房主身份不完整"
			error_code = "BAD_IDENTITY"
			return {"ok": false, "error": error, "code": error_code}
		http = HTTPRequest.new()
		http.timeout = 12.0
		http.accept_gzip = not OS.has_feature("web")
		tree.add_child(http)
		http.request_completed.connect(_on_done)
		url = "%s%s/hoststate?room=%s&key=%s" % [
			origin, path, room.uri_encode(), key.uri_encode()]
		var err := http.request(url)
		if err != OK:
			http.queue_free()
			http = null
			status = "error"
			error = "请求房主检查点发起失败"
			error_code = "HTTP_REQUEST"
			return {"ok": false, "error": error, "code": error_code}
		status = "fetching"
		return {"ok": true}

	func cancel() -> void:
		if http != null and is_instance_valid(http):
			http.cancel_request()
			http.queue_free()
		http = null
		if status == "fetching":
			status = "error"
			error = "已取消恢复"
			error_code = "CANCELLED"

	func _on_done(result: int, code: int, _headers: PackedStringArray,
			body: PackedByteArray) -> void:
		if http != null and is_instance_valid(http):
			http.queue_free()
		http = null
		if status != "fetching":
			return
		if result != HTTPRequest.RESULT_SUCCESS or code == 0:
			status = "error"
			error = "读取房主检查点失败"
			error_code = "NETWORK"
			return
		var parsed = JSON.parse_string(body.get_string_from_utf8()) if body.size() > 0 else null
		if code == 404:
			var err_code := "ROOM_GONE"
			if parsed is Dictionary \
					and str((parsed as Dictionary).get("error", "")) == "NO_HOSTSTATE":
				err_code = "NO_HOSTSTATE"
			status = "error"
			error = "房主检查点不存在"
			error_code = err_code
			return
		if code == 403:
			status = "error"
			error = "房主凭证已被拒绝"
			error_code = "BAD_KEY"
			return
		if code != 200 or not parsed is Dictionary:
			status = "error"
			error = "读取房主检查点失败（%d）" % code
			error_code = "HTTP_%d" % code
			return
		var d: Dictionary = parsed
		var doc: Dictionary = HostScript.decode_host_state(str(d.get("state", "")))
		if doc.is_empty() or not doc.has("snapshot"):
			status = "error"
			error = "房主检查点无法解析"
			error_code = "BAD_STATE"
			return
		if str(doc.get("room", "")) == "":
			doc["room"] = str(identity.get("room", ""))
		if str(doc.get("hostKey", "")) == "":
			doc["hostKey"] = str(identity.get("hostKey", ""))
		if str(doc.get("guestKey", "")) == "":
			doc["guestKey"] = str(identity.get("guestKey", ""))
		if not doc.get("guestKeys", null) is Dictionary:
			doc["guestKeys"] = identity.get("guestKeys", {})
		if str(doc.get("path", "")) == "":
			doc["path"] = str(identity.get("path", "/relay"))
		if int(doc.get("stateRev", 0)) <= 0:
			doc["stateRev"] = int(d.get("rev", 0))
		if d.get("peers") is Dictionary:
			doc["onlinePeers"] = (d.get("peers") as Dictionary).duplicate()
		host_doc = doc
		status = "ready"
		error = ""
		error_code = ""
