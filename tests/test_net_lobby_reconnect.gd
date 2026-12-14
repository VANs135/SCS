extends SceneTree

## 大厅局裁判重启后的客户端热重连：客机用原 resumeToken 向大厅取新邀请，
## 连到新端口并恢复原序号/席位，不要求玩家回主菜单手动重进。

const ServiceScript = preload("res://scripts/net/lobby_service.gd")
const NetScript = preload("res://scripts/net/lobby_net.gd")
const DirectMatchScript = preload("res://scripts/net/direct_match.gd")
const Manifest = preload("res://scripts/net/content_manifest.gd")
const WssScript = preload("res://scripts/net/wss_client.gd")
const ONE_WAY_MS := 75

var fails := 0
var passes := 0
var save_dir := ""


func check(label: String, got, want) -> void:
	if got == want:
		passes += 1
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _pump(net, host, guest) -> void:
	net.poll()
	if host != null:
		host.poll()
	if guest != null:
		guest.poll()


## 给 GuestSeat 的 WSS 链路注入 75ms 单程延迟；裁判侧仍是真实 DirectHost。
func _delayed_link() -> RefCounted:
	var link := WssScript.new()
	link.latency_ms = ONE_WAY_MS
	return link


func _wait_ready(net, host, guest, want_ready: bool, timeout_ms: int = 10000) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < timeout_ms:
		_pump(net, host, guest)
		if want_ready:
			if guest.status == "ready":
				return true
		elif guest.status == "reconnecting" or guest.status == "error":
			return true
		await create_timer(0.005).timeout
	return false


func _write_invites(path: String, host, match_id: String, port: int) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({
			"a": host.invite_text("a", "127.0.0.1"),
			"b": host.invite_text("b", "127.0.0.1"),
			"matchId": match_id, "port": port}, "  "))
		f.close()


func _remove_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	for file in dir.get_files():
		DirAccess.remove_absolute(path.path_join(file))
	for sub in dir.get_directories():
		_remove_tree(path.path_join(sub))
	DirAccess.remove_absolute(path)


func _run() -> void:
	var digest := str(Manifest.build("rostov-41", "2.2").get("digest", ""))
	var svc = ServiceScript.new()
	var net = NetScript.new()
	var started: Dictionary = net.start(svc, 0)
	check("大厅监听", bool(started.get("ok", false)), true)
	if not bool(started.get("ok", false)):
		quit(1)
		return
	var lobby_port := int(started.get("port", 0))
	var lobby_cert := str(started.get("certPem", ""))

	# 测试里的裁判是进程内 DirectHost，没有真实 pid；用一个固定假 pid
	# 让大厅租约巡检不要把 playing 房间回滚成等待室。
	svc.is_pid_alive_fn = func(pid: int) -> bool: return int(pid) == 4242
	var host_room: Dictionary = svc.create_room("房主", "rostov-41", "2.2",
		digest, "soviet", "自动重连测试", true, 17)
	var code := str((host_room.get("room", {}) as Dictionary).get("code", ""))
	var guest_join: Dictionary = svc.join_room(code, "客机", "", digest)
	var rev := int((guest_join.get("room", {}) as Dictionary).get("rev", -1))
	svc.set_ready(str(host_room.token), true, rev)
	svc.set_ready(str(guest_join.token), true, rev)
	var start: Dictionary = svc.start_match(str(host_room.token))
	check("大厅锁定开局", bool(start.get("ok", false)), true)
	var match_id := str(start.get("matchId", ""))
	var room_id := str((start.get("room", {}) as Dictionary).get("roomId", ""))
	var seats: Dictionary = start.get("seats", {})

	save_dir = "user://net_tests/lobby_auto_reconnect_%d" % Time.get_ticks_msec()
	var h1: Dictionary = DirectMatchScript.create_host("rostov-41", "2.2",
		int(start.get("seed", 0)), seats, 0, "a", save_dir, match_id)
	check("裁判一启动", bool(h1.get("ok", false)), true)
	var host1 = h1.get("host")
	var invite_path1 := "user://net_tests/lobby_auto_reconnect_invites_1.json"
	_write_invites(invite_path1, host1, match_id, int(h1.get("port", 0)))
	var attached: Dictionary = svc.attach_match(str(host_room.token), match_id,
		{"a": host1.invite_text("a", "127.0.0.1"),
		 "b": host1.invite_text("b", "127.0.0.1")},
		int(h1.get("port", 0)), 4242, invite_path1)
	check("大厅挂载裁判邀请", bool(attached.get("ok", false)), true)
	var mi: Dictionary = svc.match_for_seat(str(guest_join.token))
	check("客席取到本席邀请", bool(mi.get("ok", false)), true)
	var lobby_info := {"host": "127.0.0.1", "port": lobby_port,
		"cert": lobby_cert, "cn": "SCS Lobby",
		"token": str(guest_join.token), "matchId": match_id}
	var joined: Dictionary = DirectMatchScript.join_text(str(mi.get("invite", "")),
		"", "", lobby_info, _delayed_link)
	check("客机建立直连", bool(joined.get("ok", false)), true)
	var guest = joined.get("guest")
	check("客机热重连材料已挂", bool(guest != null and guest.auto_reconnect), true)
	check("客机链路已注入 75ms 单程", int(guest.link.latency_ms), ONE_WAY_MS)
	check("客机首次入席", await _wait_ready(net, host1, guest, true), true)
	var seq_before := int(guest.client.seq)
	check("客机已取得裁判序号", seq_before >= 0, true)
	var app = load("res://main.tscn").instantiate()
	app.game_mode = "NET"
	app.net_guest = guest
	app.work_id = "rostov-41"
	app.scenario_id = "2.2"
	root.add_child(app)
	await create_timer(0.10).timeout
	check("盘面套用客机序号", int(app._net_last_seq), seq_before)

	# 模拟裁判崩溃后大厅已拉起新裁判：旧端口关闭，房间仍 playing，
	# 大厅挂上新端口的新邀请；客机应在原局内自动换邀请重连。
	host1.stop()
	check("客机发现断线", await _wait_ready(net, null, guest, false), true)
	await create_timer(0.05).timeout
	check("盘面进入重连时清掉旧序号", int(app._net_last_seq), -1)
	var h2: Dictionary = DirectMatchScript.resume_host(save_dir, match_id, 0, "a")
	check("裁判二从同一存档恢复", bool(h2.get("ok", false)), true)
	var host2 = h2.get("host")
	var invite_path2 := "user://net_tests/lobby_auto_reconnect_invites_2.json"
	_write_invites(invite_path2, host2, match_id, int(h2.get("port", 0)))
	var restarted: Dictionary = svc.attach_restarted(room_id, match_id,
		{"a": host2.invite_text("a", "127.0.0.1"),
		 "b": host2.invite_text("b", "127.0.0.1")},
		int(h2.get("port", 0)), 4242, invite_path2)
	check("大厅换上重启后邀请", bool(restarted.get("ok", false)), true)
	var reconnect_t0 := Time.get_ticks_msec()
	check("客机自动恢复就绪", await _wait_ready(net, host2, guest, true), true)
	var reconnect_ms := Time.get_ticks_msec() - reconnect_t0
	check("5 秒内完成热重连", reconnect_ms < 5000, true)
	check("重连链路仍为 75ms 单程", int(guest.link.latency_ms), ONE_WAY_MS)
	check("恢复后仍为原席位", str(guest.invite.get("seat", "")), "b")
	check("恢复后仍为原序号", int(guest.client.seq), seq_before)
	check("恢复后无残留错误", str(guest.error), "")
	check("恢复后裁判看到客席在线", host2.host.is_seat_online("b"), true)
	check("客机邀请已指向新端口", int(guest.invite.get("port", 0)), int(h2.get("port", 0)))

	guest.stop()
	host2.stop()
	net.stop()
	_remove_tree(save_dir)
	DirAccess.remove_absolute(invite_path1)
	DirAccess.remove_absolute(invite_path2)
	print("FAILS ", fails)
	quit(1 if fails > 0 else 0)
