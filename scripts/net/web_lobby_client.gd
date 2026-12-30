extends RefCounted

## 网页大厅客户端：接口与 lobby_client.gd 对齐，但走站点的 HTTP 中继（/relay/lobby/req）。
## home.gd 的联机大厅 / 等待室 UI 不用改：poll() 回包形状与桌面大厅一致（reqId + ok + 字段）。
##
## 每条请求单独一个 HTTP POST，按 reqId 配对；请求排队逐条发，避免同一 HTTPRequest
## 在途冲突。网络抖动只在对应请求上回 ok:false，不把整条“大厅连接”判死。

var base_url := ""
var tree: Node = null
var http: HTTPRequest = null
var opened := false
var last_error := ""
var next_req := 0
var pending := {}
var sent_at := {}
var last_rtt_ms := -1
var inbox: Array = []
var _inflight := ""
var _queue: Array = []
var _closed := false


func open_lobby(origin: String, tree_node: Node) -> Dictionary:
	if tree_node == null or not tree_node.is_inside_tree():
		last_error = "网页大厅缺少场景节点"
		return {"ok": false, "error": last_error}
	var origin_clean := origin.strip_edges().trim_suffix("/")
	if origin_clean == "":
		last_error = "网页大厅地址为空"
		return {"ok": false, "error": last_error}
	tree = tree_node
	base_url = origin_clean + "/relay/lobby/req"
	http = HTTPRequest.new()
	http.timeout = 8.0
	# 浏览器 fetch 已透明解压，Godot 若再按 Content-Encoding: gzip 二次解压会报
	# stream_peer_gzip 失败，整条大厅请求会被误判为失败。
	http.accept_gzip = false
	tree.add_child(http)
	http.request_completed.connect(_on_done)
	opened = true
	last_error = ""
	next_req = 0
	pending.clear()
	sent_at.clear()
	inbox.clear()
	_queue.clear()
	_inflight = ""
	_closed = false
	return {"ok": true, "url": base_url}


func poll() -> Array:
	_pump()
	if _closed:
		opened = false
	return take_inbox()


func take_inbox() -> Array:
	var out := inbox
	inbox = []
	return out


## 发一条大厅请求；返回本机 reqId，后续 poll() 里按 reqId 配对。
func request(type: String, fields: Dictionary = {}) -> String:
	if _closed or http == null or not is_instance_valid(http):
		last_error = "大厅连接未就绪"
		return ""
	next_req += 1
	var req_id := "%d-%d" % [Time.get_ticks_msec(), next_req]
	var msg := {"protocol": 1, "type": type, "reqId": req_id}
	for k in fields.keys():
		msg[str(k)] = fields[k]
	pending[req_id] = true
	_queue.append(msg)
	_pump()
	return req_id


func hello(work_filter: String = "") -> String:
	return request("lobby_hello", {"workFilter": work_filter})


func ping() -> String:
	return request("lobby_ping", {})


func list_rooms(work_filter: String = "") -> String:
	return request("lobby_list", {"workFilter": work_filter})


func create_room(player: String, work_id: String, scenario_id: String,
		content_digest: String, side: String, room_name: String,
		public_room: bool = false, seed_value: int = 0,
		max_per_side: int = 1, ai_sides: Dictionary = {},
		password: String = "") -> String:
	return request("lobby_create", {"player": player, "workId": work_id,
		"scenarioId": scenario_id, "contentDigest": content_digest, "side": side,
		"name": room_name, "public": public_room, "seed": seed_value,
		"maxPerSide": max_per_side, "aiSides": ai_sides, "password": password})


func join_room(code: String, player: String, invite_token: String = "",
		content_digest: String = "", side_pref: String = "") -> String:
	var fields := {"code": code, "player": player,
		"inviteToken": invite_token, "contentDigest": content_digest}
	if side_pref != "":
		fields["side"] = side_pref
	return request("lobby_join", fields)


func set_ready(token: String, ready: bool, rev: int) -> String:
	return request("lobby_ready", {"token": token, "ready": ready, "rev": rev})


func update_room(token: String, patch: Dictionary, rev: int) -> String:
	return request("lobby_update", {"token": token, "patch": patch, "rev": rev})


func reply_side(token: String, accept: bool, rev: int) -> String:
	return request("lobby_side_reply", {"token": token, "accept": accept, "rev": rev})


## 自选换边：非房主玩家请求把自己移到对面阵营的空席。
func switch_side(token: String, rev: int) -> String:
	return request("lobby_switch_side", {"token": token, "rev": rev})


func room_info(code: String, token: String = "") -> String:
	return request("lobby_room", {"code": code, "token": token})


func match_info(token: String) -> String:
	return request("lobby_match", {"token": token})


func start_match(token: String) -> String:
	return request("lobby_start", {"token": token})


## 网页版开局：房主浏览器先建好中继房，再把给客席的邀请随开局请求交给大厅登记。
func start_match_with_invite(token: String, invite: String) -> String:
	return request("lobby_start", {"token": token, "invite": invite})


## 多人/同方 4V4 开局：按席位提交每张中继邀请（只含远端人类席位；PVE 仅房主时可传空字典）。
func start_match_with_invites(token: String, invites: Dictionary) -> String:
	return request("lobby_start", {"token": token, "invites": invites})


func leave_room(token: String) -> String:
	return request("lobby_leave", {"token": token})


## 房主解散房间：大厅直接删房，客席轮询会拿到 NO_ROOM 并被请回大厅。
func close_room(token: String) -> String:
	return request("lobby_close", {"token": token})


func rejoin_room(token: String) -> String:
	return request("lobby_rejoin", {"token": token})


func kick_guest(token: String, target_seat: String = "") -> String:
	var fields := {"token": token}
	if target_seat != "":
		fields["seat"] = target_seat
	return request("lobby_kick", fields)


func set_online(token: String, online: bool) -> String:
	return request("lobby_online", {"token": token, "online": online})


func invite_for_host(token: String) -> String:
	return request("lobby_invite", {"token": token})


func close() -> void:
	_closed = true
	opened = false
	_queue.clear()
	_inflight = ""
	if http != null and is_instance_valid(http):
		http.cancel_request()
		http.queue_free()
	http = null


func _pump() -> void:
	if http == null or not is_instance_valid(http) or _closed:
		return
	if _inflight != "":
		return
	if _queue.is_empty():
		return
	var msg: Dictionary = _queue.pop_front()
	var req_id := str(msg.get("reqId", ""))
	_inflight = req_id
	# 往返从真正发出时起算，排队等待不算进 RTT。
	sent_at[req_id] = Time.get_ticks_msec()
	var err := http.request(base_url, PackedStringArray(["Content-Type: application/json"]),
		HTTPClient.METHOD_POST, JSON.stringify(msg))
	if err != OK:
		_inflight = ""
		_fail_req(req_id, "SEND_FAILED", "大厅请求发送失败")


func _on_done(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	var req_id := _inflight
	_inflight = ""
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		_fail_req(req_id, "HTTP_ERROR", "大厅请求失败")
		return
	var parsed = JSON.parse_string(body.get_string_from_utf8())
	if not parsed is Dictionary:
		_fail_req(req_id, "BAD_REPLY", "大厅回包无法识别")
		return
	var msg: Dictionary = parsed
	if str(msg.get("reqId", "")) == "":
		msg["reqId"] = req_id
	var rid := str(msg.get("reqId", ""))
	if sent_at.has(rid):
		last_rtt_ms = maxi(0, Time.get_ticks_msec() - int(sent_at[rid]))
		sent_at.erase(rid)
	pending.erase(rid)
	last_error = ""
	inbox.append(msg)


func _fail_req(req_id: String, code: String, error: String) -> void:
	if req_id == "":
		return
	if sent_at.has(req_id):
		sent_at.erase(req_id)
	pending.erase(req_id)
	# 与桌面大厅口径一致：传输层失败要让 home 的掉线重连分支看到，
	# 否则网页大厅一次请求失败后永远停在“已连接”，不会自动重试。
	last_error = error
	inbox.append({"type": "lobby_result", "reqId": req_id, "ok": false, "code": code, "error": error})
