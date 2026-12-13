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
const ClientScript = preload("res://scripts/net/client_session.gd")
const TransportScript = preload("res://scripts/net/transport.gd")
const Manifest = preload("res://scripts/net/content_manifest.gd")
const Proto = preload("res://scripts/net/protocol.gd")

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
	var link = null
	var client = null
	var invite := {}
	var resume_token := ""
	var status := "idle"       # idle / connecting / joining / ready / error
	var error := ""

	func begin(invite_data: Dictionary, seat_override: String = "",
			initial_resume: String = "") -> Dictionary:
		if invite_data.is_empty() or str(invite_data.get("kind", "")) != "scs-direct-invite":
			status = "error"
			error = "邀请内容无法识别"
			return {"ok": false, "error": error}
		var seat := seat_override if seat_override != "" else str(invite_data.get("seat", ""))
		if seat == "":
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
		resume_token = initial_resume
		link = WssScript.new()
		client = ClientScript.new(link, seat)
		var r: Dictionary = link.connect_invite(invite, seat)
		if not bool(r.get("ok", false)):
			status = "error"
			error = str(r.get("error", "连接失败"))
			return r
		status = "connecting"
		return {"ok": true, "seat": seat, "url": str(r.get("url", ""))}

	func poll() -> void:
		if client == null:
			return
		client.pump()
		if status == "connecting" and link != null and link.is_open():
			status = "joining"
			var token := resume_token if resume_token != "" else str(invite.get("token", ""))
			client.join({"token": token, "matchId": str(invite.get("matchId", ""))})
		if status == "joining" and int(client.seq) >= 0:
			status = "ready"
			var auth_token := str(client.auth.get("token", ""))
			if auth_token != "":
				resume_token = auth_token
			error = ""
		# 服务端拒绝（过期/已用邀请、席位不符）会落在 ClientSession 上，
		# 不能只盯 WSS 传输层错误，否则界面会永远停在 joining。
		if status != "ready" and client.last_error != "":
			status = "error"
			error = client.last_error
			return
		if status == "ready" and (link == null or not link.is_open()):
			status = "error"
			error = link.last_error if link != null and link.last_error != "" \
				else "连接已断开，请从最近对局重新入席"
			return
		if link != null and link.last_error != "" and status != "ready":
			status = "error"
			error = link.last_error

	func submit(kind: String, payload: Dictionary) -> Dictionary:
		if client == null:
			return {"ok": false, "error": "尚未加入"}
		return client.submit(kind, payload)

	func answer(kind: String, choice: Dictionary) -> Dictionary:
		if client == null:
			return {"ok": false, "error": "尚未加入"}
		return client.answer(kind, choice)

	func stop() -> void:
		if link != null:
			link.close()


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
static func join_text(text: String, seat_override: String = "",
		resume_token: String = "") -> Dictionary:
	var inv := parse_text(text)
	if inv.is_empty():
		return {"ok": false, "error": "邀请内容无法识别"}
	var guest := GuestSeat.new()
	var r: Dictionary = guest.begin(inv, seat_override, resume_token)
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


static func _host_from_session(session, mid: String, listen_port: int,
		host_seat: String) -> Dictionary:
	var host = HostScript.new()
	var hs: Dictionary = host.start(session, listen_port)
	if not bool(hs.get("ok", false)):
		return {"ok": false, "error": str(hs.get("error", "监听失败"))}
	var seat := HostSeat.new()
	seat.session = session
	seat.host = host
	seat.port = int(host.port)
	seat.client = ClientScript.new(HostLocalLink.new(host), host_seat)
	seat.client.join({"matchId": mid})
	return {"ok": true, "host": seat, "matchId": mid, "port": seat.port,
		"seat": host_seat, "side": str(session.seat_side(host_seat))}
