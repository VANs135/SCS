extends SceneTree

## M4 并发压力：同一大厅同时开 6 房、12 条真实 WSS 客户端，开局请求同一帧发出。
## 验证房号/matchId/端口/两席邀请逐房隔离，且每个开局只拉起一次裁判。

const ServiceScript = preload("res://scripts/net/lobby_service.gd")
const NetScript = preload("res://scripts/net/lobby_net.gd")
const ClientScript = preload("res://scripts/net/lobby_client.gd")

const ROOM_COUNT := 6

var pass_n := 0
var fail_n := 0
var net = null
var clients: Array = []
var inboxes: Array = []
var starter_calls := 0


func _init() -> void:
	call_deferred("_run")


func check(label: String, got, want) -> void:
	if got == want:
		pass_n += 1
		print("PASS  ", label)
	else:
		fail_n += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _drive(frames: int = 1) -> void:
	for i in frames:
		if net != null:
			net.poll()
		for idx in clients.size():
			var c = clients[idx]
			for msg in c.poll():
				(inboxes[idx] as Array).append(msg)
		await process_frame


func _until(idx: int, req_id: String, timeout_sec: float = 10.0) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(timeout_sec * 1000.0):
		await _drive(1)
		if not _find(inboxes[idx], req_id).is_empty():
			return true
	return false


func _find(items: Array, req_id: String) -> Dictionary:
	for m in items:
		if str((m as Dictionary).get("reqId", "")) == req_id:
			return m
	return {}


func _await(idx: int, req_id: String, timeout_sec: float = 10.0) -> Dictionary:
	await _until(idx, req_id, timeout_sec)
	return _find(inboxes[idx], req_id)


func _open_client(label: String, pem: String) -> int:
	var c = ClientScript.new()
	var idx := clients.size()
	clients.append(c)
	inboxes.append([])
	check(label + " 连接", bool(c.open_lobby("127.0.0.1", int(net.port), pem).get("ok", false)), true)
	return idx


func _run() -> void:
	var svc = ServiceScript.new()
	svc.now_fn = func(): return 100
	net = NetScript.new()
	net.starter = func(_started):
		starter_calls += 1
		return {"port": 1000 + starter_calls,
			"invites": {"a": "SCS1:STRESS%d-A" % starter_calls,
				"b": "SCS1:STRESS%d-B" % starter_calls}}
	var hr: Dictionary = net.start(svc, 0)
	check("大厅监听", bool(hr.get("ok", false)), true)
	var pem := str(net.cert_pem)

	var hosts: Array = []
	var guests: Array = []
	for i in ROOM_COUNT:
		hosts.append(_open_client("房%d 房主" % (i + 1), pem))
		guests.append(_open_client("房%d 客机" % (i + 1), pem))
	for idx in clients.size():
		await _until(idx, str(clients[idx].hello()))

	var rooms: Array = []
	for i in ROOM_COUNT:
		var h: int = int(hosts[i])
		var g: int = int(guests[i])
		var cr: String = clients[h].create_room("房主%d" % (i + 1), "rostov-41",
			"2.2", "digest-A", "axis", "压力桌%d" % (i + 1), true)
		var cres: Dictionary = await _await(h, cr)
		check("房%d 创建" % (i + 1), bool(cres.get("ok", false)), true)
		var code := str((cres.get("room", {}) as Dictionary).get("code", ""))
		var host_token := str(cres.get("token", ""))
		var jr: String = clients[g].join_room(code, "客机%d" % (i + 1), "", "digest-A")
		var jres: Dictionary = await _await(g, jr)
		check("房%d 客机入席" % (i + 1), bool(jres.get("ok", false)), true)
		var guest_token := str(jres.get("token", ""))
		var rev := int((jres.get("room", {}) as Dictionary).get("rev", -1))
		var rh: String = clients[h].set_ready(host_token, true, rev)
		var rg: String = clients[g].set_ready(guest_token, true, rev)
		await _until(h, rh)
		await _until(g, rg)
		rooms.append({"host": h, "guest": g, "code": code,
			"host_token": host_token, "guest_token": guest_token})

	# 所有房主在同一帧提交开局，随后统一轮询；不逐房等待，制造并发开局。
	var t0 := Time.get_ticks_msec()
	var start_reqs: Array = []
	var dup_reqs: Array = []
	for i in ROOM_COUNT:
		var r: Dictionary = rooms[i]
		start_reqs.append(clients[int(r.host)].start_match(str(r.host_token)))
		dup_reqs.append(clients[int(r.host)].start_match(str(r.host_token)))
	var starts: Array = []
	for i in ROOM_COUNT:
		var r: Dictionary = rooms[i]
		var res: Dictionary = await _await(int(r.host), str(start_reqs[i]))
		starts.append(res)
		check("房%d 并发开局" % (i + 1), bool(res.get("ok", false)), true)
	var dups: Array = []
	for i in ROOM_COUNT:
		var r: Dictionary = rooms[i]
		var res: Dictionary = await _await(int(r.host), str(dup_reqs[i]))
		dups.append(res)
		check("房%d 重复开局同编号" % (i + 1), str(res.get("matchId", "")),
			str((starts[i] as Dictionary).get("matchId", "")))
		check("房%d 重复开局标记" % (i + 1), bool(res.get("duplicate", false)), true)
	var elapsed_ms := Time.get_ticks_msec() - t0

	var match_ids: Array = []
	var ports: Array = []
	var codes: Array = []
	for i in ROOM_COUNT:
		var res: Dictionary = starts[i]
		check("房%d 分配对局" % (i + 1), str(res.get("matchId", "")).begins_with("m_"), true)
		match_ids.append(str(res.get("matchId", "")))
		ports.append(int(res.get("port", 0)))
		codes.append(str((rooms[i] as Dictionary).get("code", "")))
	check("6 个 matchId 互异", _unique_count(match_ids), ROOM_COUNT)
	check("6 个端口互异", _unique_count(ports), ROOM_COUNT)
	check("6 个房号互异", _unique_count(codes), ROOM_COUNT)
	check("每房只拉起一次裁判", starter_calls, ROOM_COUNT)
	check("并发开局 10 秒内完成", elapsed_ms < 10000, true)
	print("  并发开局 %d 房耗时 %d ms" % [ROOM_COUNT, elapsed_ms])

	var infos_host: Array = []
	var infos_guest: Array = []
	for i in ROOM_COUNT:
		var r: Dictionary = rooms[i]
		infos_host.append(clients[int(r.host)].match_info(str(r.host_token)))
		infos_guest.append(clients[int(r.guest)].match_info(str(r.guest_token)))
	for i in ROOM_COUNT:
		var r: Dictionary = rooms[i]
		var hm: Dictionary = await _await(int(r.host), str(infos_host[i]))
		var gm: Dictionary = await _await(int(r.guest), str(infos_guest[i]))
		var slot := int(ports[i]) - 1000
		check("房%d 房主拿本席邀请" % (i + 1), str(hm.get("invite", "")),
			"SCS1:STRESS%d-A" % slot)
		check("房%d 客机拿本席邀请" % (i + 1), str(gm.get("invite", "")),
			"SCS1:STRESS%d-B" % slot)
		check("房%d 对局编号一致" % (i + 1), str(gm.get("matchId", "")),
			str((starts[i] as Dictionary).get("matchId", "")))

	if net != null:
		net.stop()
	for c in clients:
		c.close()
	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)


func _unique_count(items: Array) -> int:
	var seen: Dictionary = {}
	for item in items:
		seen[item] = true
	return seen.size()
