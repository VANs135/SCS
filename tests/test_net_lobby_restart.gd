extends SceneTree

## 裁判租约过期时，大厅先尝试重启裁判；成功保留 playing，失败才回等待室。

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
	var invite_path := "user://net_tests/lobby_restart_invites.json"
	var lease_path := "user://net_tests/lobby_restart_lease.json"
	for p in [invite_path, lease_path]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)
	DirAccess.make_dir_recursive_absolute(invite_path.get_base_dir())

	var svc = ServiceScript.new()
	var host: Dictionary = svc.create_room("甲", "rostov-41", "2.2", "digest-A",
		"axis", "裁判重启", true, 42)
	var room: Dictionary = host.room
	var guest: Dictionary = svc.join_room(str(room.code), "乙", "", "digest-A")
	var rev := int((guest.get("room", {}) as Dictionary).get("rev", 0))
	svc.set_ready(str(host.get("token", "")), true, rev)
	svc.set_ready(str(guest.get("token", "")), true, rev)
	var started: Dictionary = svc.start_match(str(host.get("token", "")))
	var match_id := str(started.get("matchId", ""))
	var token := LeaseScript.new_token()
	check("初始裁判心跳", LeaseScript.write(lease_path, match_id, 7777, token), true)
	var f := FileAccess.open(invite_path, FileAccess.WRITE)
	f.store_string(JSON.stringify({"a": "SCS1:R-A", "b": "SCS1:R-B",
		"matchId": match_id, "port": 7905}, "  "))
	f.close()
	var attached: Dictionary = svc.attach_match(str(host.get("token", "")), match_id,
		{"a": "SCS1:R-A", "b": "SCS1:R-B"}, 7905, 7777, invite_path,
		"match_config.json", lease_path, token)
	check("登记原裁判", bool(attached.get("ok", false)), true)

	# 把心跳改旧，模拟裁判异常退出；restart_fn 写新租约并登记新进程。
	var stale := LeaseScript.read(lease_path)
	stale["updatedAt"] = int(Time.get_unix_time_from_system()) - 30
	LeaseScript._write(lease_path, stale)
	svc.restart_fn = func(r: Dictionary) -> Dictionary:
		var new_token := LeaseScript.new_token()
		LeaseScript.write(lease_path, str(r.get("matchId", "")), 8888, new_token)
		var ok: Dictionary = svc.attach_restarted(str(r.get("roomId", "")),
			str(r.get("matchId", "")), {"a": "SCS1:R-A", "b": "SCS1:R-B"},
			7906, 8888, invite_path, "match_config.json", lease_path, new_token)
		return {"ok": bool(ok.get("ok", false))}
	var scan: Dictionary = svc.refresh_leases()
	check("重启成功不产生回退", int((scan.get("changed", []) as Array).size()), 0)
	check("重启成功保持 playing", str(svc.get_room(str(room.roomId)).state), "playing")
	check("重启后新 pid",
		int((svc.rooms[str(room.roomId)] as Dictionary).get("matchPid", 0)), 8888)

	svc.restart_fn = Callable()
	var stale2 := LeaseScript.read(lease_path)
	stale2["updatedAt"] = int(Time.get_unix_time_from_system()) - 30
	LeaseScript._write(lease_path, stale2)
	var dead: Dictionary = svc.refresh_leases()
	check("没有重启器时回退", int((dead.get("changed", []) as Array).size()), 1)
	check("回退后等待室", str(svc.get_room(str(room.roomId)).state), "waiting")
	check("回退清对局号", str(svc.get_room(str(room.roomId)).matchId), "")

	LeaseScript.clear(lease_path)
	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
