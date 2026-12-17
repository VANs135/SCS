extends SceneTree

## M3 大厅到盘面：两个菜单客户端在同一大厅建房/入席/准备/开局，
## 大厅回调启动一个真实 DirectHost 裁判，双方各拿自己的 SCS1 邀请进入盘面。

const ServiceScript = preload("res://scripts/net/lobby_service.gd")
const NetScript = preload("res://scripts/net/lobby_net.gd")
const DirectMatchScript = preload("res://scripts/net/direct_match.gd")

var fails := 0
var probe_host = null


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _pump(home, net) -> void:
	net.poll()
	if probe_host != null:
		probe_host.poll()
	if home != null:
		if home.net_host != null:
			home.net_host.poll()
		if home.net_guest != null:
			home.net_guest.poll()
		if home.lobby_client != null:
			home._lobby_poll()


func _run() -> void:
	var svc = ServiceScript.new()
	var net = NetScript.new()
	var started: Dictionary = net.start(svc, 0)
	check("大厅监听", bool(started.get("ok", false)), true)
	if not bool(started.get("ok", false)):
		quit(1)
		return
	var port := int(started.get("port", 0))
	var cert := str(started.get("certPem", ""))

	var a = load("res://home.tscn").instantiate()
	root.add_child(a)
	await process_frame
	a._goto("net_server")
	a.lobby_server_host = "127.0.0.1"
	a.lobby_server_port = str(port)
	a.lobby_server_cert = cert
	a.lobby_server_cn = "SCS Lobby"
	a._lobby_connect()
	for i in 120:
		_pump(a, net)
		await process_frame
		if a.lobby_client != null and a.lobby_client.opened:
			break
	a.lobby_create_work = "rostov-41"
	a.lobby_create_scenario = "2.2"
	a.lobby_create_side = "soviet"
	a.lobby_create_name = "大厅到盘面"
	a.lobby_create_public = true
	a._lobby_create_room()
	var code := ""
	for i in 240:
		_pump(a, net)
		await process_frame
		if not a.lobby_room_data.is_empty():
			code = str(a.lobby_room_data.get("code", ""))
			break
	check("房主建房", code.length(), 6)
	var lobby_room_id := str(a.lobby_room_data.get("roomId", ""))

	var b = load("res://home.tscn").instantiate()
	root.add_child(b)
	await process_frame
	b._goto("net_server")
	b.lobby_server_host = "127.0.0.1"
	b.lobby_server_port = str(port)
	b.lobby_server_cert = cert
	b.lobby_server_cn = "SCS Lobby"
	b._lobby_connect()
	for i in 120:
		_pump(b, net)
		await process_frame
		if b.lobby_client != null and b.lobby_client.opened:
			break
	b._lobby_join_code(code)
	for i in 240:
		_pump(b, net)
		await process_frame
		if not b.lobby_room_data.is_empty():
			break
	check("客机入席", b.lobby_match_seat, "b")

	a._lobby_set_ready(true)
	b._lobby_set_ready(true)
	for i in 60:
		_pump(a, net)
		_pump(b, net)
		await process_frame

	# 大厅启裁判：用真实的 DirectHost + 两席 SCS1 邀请，而不是假字符串。
	net.starter = func(start: Dictionary) -> Dictionary:
		var res: Dictionary = DirectMatchScript.create_host(
			str(start.get("workId", "")), str(start.get("scenarioId", "")),
			int(start.get("seed", 0)), start.get("seats", {}), 0, "a",
			"user://net_tests/lobby_e2e_%d" % Time.get_ticks_msec(),
			str(start.get("matchId", "")))
		if not bool(res.get("ok", false)):
			return res
		probe_host = res.get("host")
		var invite_path := "user://net_tests/lobby_e2e_invites.json"
		DirAccess.make_dir_recursive_absolute(invite_path.get_base_dir())
		var f := FileAccess.open(invite_path, FileAccess.WRITE)
		if f != null:
			f.store_string(JSON.stringify({"a": probe_host.invite_text("a", "127.0.0.1"),
				"b": probe_host.invite_text("b", "127.0.0.1"),
				"matchId": str(start.get("matchId", "")),
				"port": int(res.get("port", 0))}, "  "))
			f.close()
		return {"port": int(res.get("port", 0)),
			"invites": {"a": probe_host.invite_text("a", "127.0.0.1"),
				"b": probe_host.invite_text("b", "127.0.0.1")}, "pid": 0,
			"invitePath": invite_path}
	a._lobby_start_match()

	for i in 240:
		_pump(a, net)
		_pump(b, net)
		await process_frame
		if a.net_guest != null and b.net_guest != null:
			break
	check("房主拿到本席邀请", a.net_guest != null, true)
	check("客机拿到本席邀请", b.net_guest != null, true)
	check("房主裁判席位 a", str(a.net_guest.invite.get("seat", "")), "a")
	if b.net_guest != null:
		check("客机裁判席位 b", str(b.net_guest.invite.get("seat", "")), "b")
	check("大厅登记邀请文件路径",
		str((svc.rooms[lobby_room_id] as Dictionary).get("matchInvitePath", "")),
		"user://net_tests/lobby_e2e_invites.json")
	print("  seats before board: a=", a.net_guest.status, " ", a.net_guest.error,
		" b=", b.net_guest.status, " ", b.net_guest.error)

	for i in 600:
		_pump(a, net)
		_pump(b, net)
		await process_frame
		if a.get_node_or_null("Main") != null and b.get_node_or_null("Main") != null:
			break
	var app_a = a.get_node_or_null("Main")
	var app_b = b.get_node_or_null("Main")
	check("房主进入联机盘面", app_a != null, true)
	check("客机进入联机盘面", app_b != null, true)
	if app_a != null:
		check("房主盘面席位 a", str(app_a.net_seat), "a")
		check("房主本地苏军", str(app_a.local_side), "soviet")
	if app_b != null:
		check("客机盘面席位 b", str(app_b.net_seat), "b")
		check("客机本地德军", str(app_b.local_side), "axis")

	a._on_back_to_menu()
	b._on_back_to_menu()
	await process_frame
	if probe_host != null:
		probe_host.stop()
	net.stop()
	print("FAILS ", fails)
	quit(1 if fails > 0 else 0)
