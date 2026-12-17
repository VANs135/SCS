extends RefCounted

## M3 大厅客户端：TLS 证书固定 + 请求/响应配对；只管房间，不接管棋局。
## UI 只读 poll() 的结果，按 reqId 或 type 处理；断线重连后重新 hello/list 即可。

const WssScript = preload("res://scripts/net/wss_client.gd")
const Proto = preload("res://scripts/net/protocol.gd")

var link = null
var opened := false
var last_error := ""
var next_req := 0
var pending := {}          # reqId -> true
var sent_at := {}          # reqId -> 发送时刻（ms），用于最近一次请求往返
var last_rtt_ms := -1
var inbox: Array = []


func open_lobby(host: String, port: int, cert_pem: String,
		common_name: String = "SCS Lobby") -> Dictionary:
	link = WssScript.new()
	sent_at = {}
	last_rtt_ms = -1
	var r: Dictionary = link.connect_to(host, port, cert_pem, "lobby", "", "", common_name)
	if not bool(r.get("ok", false)):
		last_error = str(r.get("error", "连接失败"))
		return r
	return {"ok": true, "url": str(r.get("url", ""))}


func poll() -> Array:
	if link == null:
		return []
	var raw: Array = link.poll("")
	opened = link.is_open()
	if link.last_error != "":
		last_error = link.last_error
	var now_ms := Time.get_ticks_msec()
	for msg in raw:
		if msg is Dictionary:
			var req_id := str((msg as Dictionary).get("reqId", ""))
			inbox.append(msg)
			if sent_at.has(req_id):
				last_rtt_ms = maxi(0, now_ms - int(sent_at[req_id]))
				sent_at.erase(req_id)
			pending.erase(req_id)
	return take_inbox()


func take_inbox() -> Array:
	var out := inbox
	inbox = []
	return out


## 发一条大厅请求；返回本机 reqId，后续 poll() 里按 reqId 配对。
func request(type: String, fields: Dictionary = {}) -> String:
	if link == null or not opened:
		last_error = "大厅连接未就绪"
		return ""
	next_req += 1
	var req_id := "%d-%d" % [Time.get_ticks_msec(), next_req]
	var msg := {"protocol": Proto.VERSION, "type": type, "reqId": req_id}
	for k in fields.keys():
		msg[str(k)] = fields[k]
	var sent: Dictionary = link.send("lobby", msg)
	if not bool(sent.get("ok", false)):
		last_error = str(sent.get("detail", "大厅请求发送失败"))
		return ""
	pending[req_id] = true
	sent_at[req_id] = Time.get_ticks_msec()
	return req_id


func hello(work_filter: String = "") -> String:
	return request("lobby_hello", {"workFilter": work_filter})


func ping() -> String:
	return request("lobby_ping", {})


func list_rooms(work_filter: String = "") -> String:
	return request("lobby_list", {"workFilter": work_filter})


func create_room(player: String, work_id: String, scenario_id: String,
		content_digest: String, side: String, room_name: String,
		public_room: bool = false, seed_value: int = 0) -> String:
	return request("lobby_create", {"player": player, "workId": work_id,
		"scenarioId": scenario_id, "contentDigest": content_digest, "side": side,
		"name": room_name, "public": public_room, "seed": seed_value})


func join_room(code: String, player: String, invite_token: String = "",
		content_digest: String = "") -> String:
	return request("lobby_join", {"code": code, "player": player,
		"inviteToken": invite_token, "contentDigest": content_digest})


func set_ready(token: String, ready: bool, rev: int) -> String:
	return request("lobby_ready", {"token": token, "ready": ready, "rev": rev})


func update_room(token: String, patch: Dictionary, rev: int) -> String:
	return request("lobby_update", {"token": token, "patch": patch, "rev": rev})


func reply_side(token: String, accept: bool, rev: int) -> String:
	return request("lobby_side_reply", {"token": token, "accept": accept, "rev": rev})


func room_info(code: String, token: String = "") -> String:
	return request("lobby_room", {"code": code, "token": token})


func match_info(token: String) -> String:
	return request("lobby_match", {"token": token})


func start_match(token: String) -> String:
	return request("lobby_start", {"token": token})


func leave_room(token: String) -> String:
	return request("lobby_leave", {"token": token})


## 凭原席位凭证回到原房（误离、切后台后重进）。席位没被销毁，不必让房主踢人。
func rejoin_room(token: String) -> String:
	return request("lobby_rejoin", {"token": token})


## 房主移除客席；对手换机或卡死时不用重开房。
func kick_guest(token: String) -> String:
	return request("lobby_kick", {"token": token})


func set_online(token: String, online: bool) -> String:
	return request("lobby_online", {"token": token, "online": online})


func invite_for_host(token: String) -> String:
	return request("lobby_invite", {"token": token})


func close() -> void:
	if link != null:
		link.close()
	opened = false
