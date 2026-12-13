extends SceneTree

## 多房隔离：同一大厅进程里两间房各自准备/开局，房号、token、matchId 与邀请不串。
## 不启动裁判进程，starter 只返回每局自己的端口和两席邀请。

const ServiceScript = preload("res://scripts/net/lobby_service.gd")
const NetScript = preload("res://scripts/net/lobby_net.gd")
const ClientScript = preload("res://scripts/net/lobby_client.gd")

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


func _until(idx: int, req_id: String, timeout_sec: float = 6.0) -> bool:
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


func _open_client(label: String, pem: String) -> int:
	var c = ClientScript.new()
	var idx := clients.size()
	clients.append(c)
	inboxes.append([])
	check(label + " 连接", bool(c.open_lobby("127.0.0.1", int(net.port), pem).get("ok", false)), true)
	return idx


func _create_and_join(host_idx: int, guest_idx: int, host_name: String,
		guest_name: String, room_name: String, scenario: String) -> Dictionary:
	var cr: String = clients[host_idx].create_room(host_name, "rostov-41", scenario,
		"digest-A", "axis", room_name, true)
	await _until(host_idx, cr)
	var cres := _find(inboxes[host_idx], cr)
	var room: Dictionary = cres.get("room", {})
	var host_token := str(cres.get("token", ""))
	var code := str(room.get("code", ""))
	var jr: String = clients[guest_idx].join_room(code, guest_name, "", "digest-A")
	await _until(guest_idx, jr)
	var jres := _find(inboxes[guest_idx], jr)
	var guest_token := str(jres.get("token", ""))
	var rev := int((jres.get("room", {}) as Dictionary).get("rev", -1))
	var rh: String = clients[host_idx].set_ready(host_token, true, rev)
	var rg: String = clients[guest_idx].set_ready(guest_token, true, rev)
	await _until(host_idx, rh)
	await _until(guest_idx, rg)
	var start_req: String = clients[host_idx].start_match(host_token)
	await _until(host_idx, start_req)
	var start_res := _find(inboxes[host_idx], start_req)
	var m1: String = clients[host_idx].match_info(host_token)
	var m2: String = clients[guest_idx].match_info(guest_token)
	await _until(host_idx, m1)
	await _until(guest_idx, m2)
	return {
		"host_token": host_token, "guest_token": guest_token, "code": code,
		"start": start_res, "host_match": _find(inboxes[host_idx], m1),
		"guest_match": _find(inboxes[guest_idx], m2),
	}


func _run() -> void:
	var svc = ServiceScript.new()
	svc.now_fn = func(): return 100
	net = NetScript.new()
	net.starter = func(_started):
		starter_calls += 1
		return {"port": 10 + starter_calls,
			"invites": {"a": "SCS1:ROOM%d-A" % starter_calls,
				"b": "SCS1:ROOM%d-B" % starter_calls}}
	var hr: Dictionary = net.start(svc, 0)
	check("大厅监听", bool(hr.get("ok", false)), true)
	var pem := str(net.cert_pem)

	var h1 := _open_client("甲房主", pem)
	var g1 := _open_client("甲客机", pem)
	var h2 := _open_client("乙房主", pem)
	var g2 := _open_client("乙客机", pem)
	for idx in clients.size():
		await _until(idx, str(clients[idx].hello()))

	var one: Dictionary = await _create_and_join(h1, g1, "甲", "甲客", "第一桌", "2.2")
	var two: Dictionary = await _create_and_join(h2, g2, "乙", "乙客", "第二桌", "2.3")
	check("两房都开局", bool((one.start as Dictionary).get("ok", false)) \
		and bool((two.start as Dictionary).get("ok", false)), true)
	check("两房编号不同", str((one.start as Dictionary).get("matchId", "")) != \
		str((two.start as Dictionary).get("matchId", "")), true)
	check("两房端口不同", str((one.start as Dictionary).get("port", "")) != \
		str((two.start as Dictionary).get("port", "")), true)
	check("两房房号不同", str(one.code) != str(two.code), true)
	check("两房邀请不串", str((one.host_match as Dictionary).get("invite", "")), "SCS1:ROOM1-A")
	check("甲客机拿乙席邀请", str((one.guest_match as Dictionary).get("invite", "")), "SCS1:ROOM1-B")
	check("乙房主拿乙房邀请", str((two.host_match as Dictionary).get("invite", "")), "SCS1:ROOM2-A")
	check("乙客机拿乙房邀请", str((two.guest_match as Dictionary).get("invite", "")), "SCS1:ROOM2-B")
	check("每房只拉起一次裁判", starter_calls, 2)

	if net != null:
		net.stop()
	for c in clients:
		c.close()
	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
