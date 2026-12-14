extends SceneTree

## M4 网络中断：裁判和大厅同时短暂不可达时，客户端不能把重连直接判死。
## 大厅恢复后重新挂载重启裁判，GuestSeat 应继续重试、取本席新邀请并恢复原席。

const ServiceScript = preload("res://scripts/net/lobby_service.gd")
const NetScript = preload("res://scripts/net/lobby_net.gd")
const DirectMatchScript = preload("res://scripts/net/direct_match.gd")
const Manifest = preload("res://scripts/net/content_manifest.gd")

var passes := 0
var fails := 0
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
	if net != null:
		net.poll()
	if host != null:
		host.poll()
	if guest != null:
		guest.poll()


func _until(net, host, guest, cond: Callable, timeout_sec: float = 12.0) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(timeout_sec * 1000.0):
		_pump(net, host, guest)
		if bool(cond.call()):
			return true
		await create_timer(0.01).timeout
	return false


func _remove_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	for file in dir.get_files():
		DirAccess.remove_absolute(path.path_join(file))
	for sub in dir.get_directories():
		_remove_tree(path.path_join(sub))
	DirAccess.remove_absolute(path)


func _attach_room(svc, room_id: String, match_id: String, host, invite_path: String,
		token: String, pid: int) -> Dictionary:
	var f := FileAccess.open(invite_path, FileAccess.WRITE)
	if f == null:
		return {"ok": false, "error": "邀请文件写不了"}
	f.store_string(JSON.stringify({
		"a": host.invite_text("a", "127.0.0.1"),
		"b": host.invite_text("b", "127.0.0.1"),
		"matchId": match_id, "port": int(host.port)}, "  "))
	f.close()
	return svc.attach_restarted(room_id, match_id,
		{"a": host.invite_text("a", "127.0.0.1"),
		 "b": host.invite_text("b", "127.0.0.1")},
		int(host.port), pid, invite_path)


func _run() -> void:
	var digest := str(Manifest.build("rostov-41", "2.2").get("digest", ""))
	var svc = ServiceScript.new()
	svc.is_pid_alive_fn = func(pid: int) -> bool: return int(pid) == 4242
	var net = NetScript.new()
	var started: Dictionary = net.start(svc, 0)
	check("大厅监听", bool(started.get("ok", false)), true)
	if not bool(started.get("ok", false)):
		quit(1)
		return
	var lobby_port := int(started.get("port", 0))
	var lobby_cert := str(started.get("certPem", ""))
	var host_room: Dictionary = svc.create_room("房主", "rostov-41", "2.2",
		digest, "soviet", "中断重试测试", true, 17)
	var code := str((host_room.get("room", {}) as Dictionary).get("code", ""))
	var guest_join: Dictionary = svc.join_room(code, "客机", "", digest)
	var rev := int((guest_join.get("room", {}) as Dictionary).get("rev", -1))
	svc.set_ready(str(host_room.token), true, rev)
	svc.set_ready(str(guest_join.token), true, rev)
	var start: Dictionary = svc.start_match(str(host_room.token))
	var match_id := str(start.get("matchId", ""))
	var room_id := str((start.get("room", {}) as Dictionary).get("roomId", ""))
	var seats: Dictionary = start.get("seats", {})

	save_dir = "user://net_tests/lobby_retry_%d" % Time.get_ticks_msec()
	var h1: Dictionary = DirectMatchScript.create_host("rostov-41", "2.2",
		int(start.get("seed", 0)), seats, 0, "a", save_dir, match_id)
	check("裁判一启动", bool(h1.get("ok", false)), true)
	var host1 = h1.get("host")
	var invite_path1 := "user://net_tests/lobby_retry_invites_1.json"
	var attached: Dictionary = _attach_room(svc, room_id, match_id, host1,
		invite_path1, str(host_room.token), 4242)
	check("大厅挂载裁判邀请", bool(attached.get("ok", false)), true)
	var mi: Dictionary = svc.match_for_seat(str(guest_join.token))
	var lobby_info := {"host": "127.0.0.1", "port": lobby_port,
		"cert": lobby_cert, "cn": "SCS Lobby",
		"token": str(guest_join.token), "matchId": match_id}
	var joined: Dictionary = DirectMatchScript.join_text(str(mi.get("invite", "")),
		"", "", lobby_info)
	check("客机建立直连", bool(joined.get("ok", false)), true)
	var guest = joined.get("guest")
	check("客机首次就绪", await _until(net, host1, guest,
		func(): return guest.status == "ready"), true)
	var seq0 := int(guest.client.seq)
	check("客机取得序号", seq0 >= 0, true)

	# 裁判与大堂同时下线；客户端应保持重试而不是停在 error。
	host1.stop()
	net.stop()
	check("裁判掉线后进入重试", await _until(null, null, guest,
		func(): return guest.status == "reconnecting"), true)
	await create_timer(0.5).timeout
	check("大堂不可达时仍为重试状态", str(guest.status), "reconnecting")

	# 大厅在同一端口用同一证书恢复，重新挂载重启裁判。
	var net2 = NetScript.new()
	var restarted: Dictionary = net2.start(svc, lobby_port)
	check("大厅恢复监听", bool(restarted.get("ok", false)), true)
	if not bool(restarted.get("ok", false)):
		print("RESTART_RESULT ", JSON.stringify(restarted))
		quit(1)
		return
	var h2: Dictionary = DirectMatchScript.resume_host(save_dir, match_id, 0, "a")
	check("裁判二从同一存档恢复", bool(h2.get("ok", false)), true)
	var host2 = h2.get("host")
	var invite_path2 := "user://net_tests/lobby_retry_invites_2.json"
	var re_attached: Dictionary = _attach_room(svc, room_id, match_id, host2,
		invite_path2, str(host_room.token), 4242)
	check("大厅恢复后挂载新裁判", bool(re_attached.get("ok", false)), true)
	check("客机在重试中恢复就绪", await _until(net2, host2, guest,
		func(): return guest.status == "ready", 15.0), true)
	check("恢复原对局", str(guest.invite.get("matchId", "")), match_id)
	check("恢复原席位", str(guest.invite.get("seat", "")), "b")
	check("恢复后仍为原序号", int(guest.client.seq), seq0)
	check("恢复后无残留错误", str(guest.error), "")
	check("恢复后裁判看到客席在线", bool(host2.host.is_seat_online("b")), true)

	guest.stop()
	host2.stop()
	net2.stop()
	_remove_tree(save_dir)
	DirAccess.remove_absolute(invite_path1)
	DirAccess.remove_absolute(invite_path2)
	print("\n%d passed, %d failed" % [passes, fails])
	quit(0 if fails == 0 else 1)
