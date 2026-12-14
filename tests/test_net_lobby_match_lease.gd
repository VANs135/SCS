extends SceneTree

## 大厅重启/接管时，裁判租约优先于 pid；新鲜租约即使 pid 查询失效也保持 playing。

const ServiceScript = preload("res://scripts/net/lobby_service.gd")
const LeaseScript = preload("res://scripts/net/match_lease.gd")

var pass_n := 0
var fail_n := 0


func check(label: String, got, want) -> void:
	if got == want:
		pass_n += 1
		print("PASS  ", label)
	else:
		fail_n += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	var invite_path := "user://net_tests/lobby_match_lease_invites.json"
	var lease_path := "user://net_tests/lobby_match_lease.json"
	for p in [invite_path, lease_path]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)

	var svc = ServiceScript.new()
	var host: Dictionary = svc.create_room("甲", "rostov-41", "2.2", "digest-A",
		"axis", "裁判租约", true, 41)
	var room: Dictionary = host.room
	var guest: Dictionary = svc.join_room(str(room.code), "乙", "", "digest-A")
	var rev := int((guest.get("room", {}) as Dictionary).get("rev", 0))
	svc.set_ready(str(host.get("token", "")), true, rev)
	svc.set_ready(str(guest.get("token", "")), true, rev)
	var started: Dictionary = svc.start_match(str(host.get("token", "")))
	var match_id := str(started.get("matchId", ""))
	var token := LeaseScript.new_token()
	check("写裁判心跳", LeaseScript.write(lease_path, match_id, 7777, token), true)
	DirAccess.make_dir_recursive_absolute(invite_path.get_base_dir())
	var f := FileAccess.open(invite_path, FileAccess.WRITE)
	f.store_string(JSON.stringify({"a": "SCS1:LEASE-A", "b": "SCS1:LEASE-B",
		"matchId": match_id, "port": 7904}, "  "))
	f.close()
	var attached: Dictionary = svc.attach_match(str(host.get("token", "")), match_id,
		{"a": "SCS1:LEASE-A", "b": "SCS1:LEASE-B"}, 7904, 7777, invite_path,
		"match_config.json", lease_path, token)
	check("登记租约与邀请路径", bool(attached.get("ok", false)), true)
	svc.is_pid_alive_fn = func(_pid): return false
	var scan: Dictionary = svc.refresh_leases()
	check("pid 失效但心跳新鲜不回退", int((scan.get("changed", []) as Array).size()), 0)
	check("新鲜租约保持 playing", str(svc.get_room(str(room.roomId)).state), "playing")

	var dumped: Dictionary = svc.export_state()
	var svc2 = ServiceScript.new()
	svc2.is_pid_alive_fn = func(_pid): return false
	check("账本能导入", bool(svc2.import_state(dumped)), true)
	check("接管后旧局保持 playing", str(svc2.get_by_code(str(room.code)).state), "playing")
	check("接管后重取房主邀请",
		str((svc2.match_for_seat(str(host.get("token", ""))) as Dictionary).get("invite", "")),
		"SCS1:LEASE-A")

	var stale := LeaseScript.read(lease_path)
	stale["updatedAt"] = int(Time.get_unix_time_from_system()) - 30
	LeaseScript._write(lease_path, stale)
	var dead_scan: Dictionary = svc.refresh_leases()
	check("心跳过期产生回退", int((dead_scan.get("changed", []) as Array).size()), 1)
	check("心跳过期回等待室", str(svc.get_room(str(room.roomId)).state), "waiting")
	check("回退后清对局号", str(svc.get_room(str(room.roomId)).matchId), "")

	LeaseScript.clear(lease_path)
	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
