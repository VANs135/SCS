extends SceneTree

## 大厅进程重启时，仍在进行中的对局从索引恢复：裁判还活着、租约有效，
## 不把房间退回等待室；旧席位凭证仍能取回本席邀请并继续对局。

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
	var base := "user://net_tests/lobby_restart_active"
	var index_path := base.path_join("lobby_index.json")
	var invite_path := base.path_join("invite.json")
	var lease_path := base.path_join("match_lease.json")
	for p in [index_path, invite_path, lease_path]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)
	DirAccess.make_dir_recursive_absolute(base)

	var svc = ServiceScript.new()
	var host: Dictionary = svc.create_room("甲", "rostov-41", "2.2", "digest-A",
		"axis", "大厅重启中的局", true, 42)
	var room: Dictionary = host.room
	var guest: Dictionary = svc.join_room(str(room.code), "乙", "", "digest-A")
	var rev := int((guest.get("room", {}) as Dictionary).get("rev", 0))
	svc.set_ready(str(host.get("token", "")), true, rev)
	svc.set_ready(str(guest.get("token", "")), true, rev)
	var started: Dictionary = svc.start_match(str(host.get("token", "")))
	var match_id := str(started.get("matchId", ""))

	var lease_token := LeaseScript.new_token()
	check("写入有效裁判租约", LeaseScript.write(lease_path, match_id, 7777, lease_token), true)
	var f := FileAccess.open(invite_path, FileAccess.WRITE)
	f.store_string(JSON.stringify({"a": "SCS1:R-A", "b": "SCS1:R-B",
		"matchId": match_id, "port": 7905}, "  "))
	f.close()
	var attached: Dictionary = svc.attach_match(str(host.get("token", "")), match_id,
		{"a": "SCS1:R-A", "b": "SCS1:R-B"}, 7905, 7777, invite_path,
		"match_config.json", lease_path, lease_token)
	check("原大厅挂载裁判", bool(attached.get("ok", false)), true)
	check("原大厅开局状态", str(svc.get_room(str(room.roomId)).state), "playing")

	# 模拟进程被 kill 前写下的索引；导出不含明文邀请，只留邀请文件路径。
	var snapshot: Dictionary = svc.export_state()
	var saved_room: Dictionary = (snapshot.get("rooms", {}) as Dictionary).get(str(room.roomId), {})
	check("索引保存仍在进行的局", str(saved_room.get("state", "")), "playing")
	check("索引不保存明文配对邀请", saved_room.has("matchInvites"), false)

	# 新大厅实例从同一索引恢复。裁判进程与租约都还在，不能回等待室。
	var svc2 = ServiceScript.new()
	check("恢复索引", svc2.import_state(snapshot), true)
	var restored: Dictionary = svc2.get_room(str(room.roomId))
	var restored_room: Dictionary = svc2.rooms[str(room.roomId)]
	check("恢复后仍是 playing", str(restored.get("state", "")), "playing")
	check("恢复后对局号不变", str(restored.get("matchId", "")), match_id)
	check("恢复后旧裁判邀请未预载",
		(restored_room.get("matchInvites", {}) as Dictionary).is_empty(), true)
	check("恢复后席位先标离线",
		bool((restored.get("seats", {}).get("a", {}) as Dictionary).get("online", true)), false)

	# 旧客席凭证仍能验证，并按 invite 文件重新挂回自己的邀请。
	var guest_info: Dictionary = svc2.match_for_seat(str(guest.get("token", "")))
	check("旧客席凭证可恢复取邀请", bool(guest_info.get("ok", false)), true)
	check("恢复后仍坐 b 席", str(guest_info.get("seat", "")), "b")
	check("恢复后对局号一致", str(guest_info.get("matchId", "")), match_id)
	check("恢复后返回本席邀请", str(guest_info.get("invite", "")), "SCS1:R-B")
	check("邀请文件端口回填", int(guest_info.get("port", 0)), 7905)
	check("邀请文件已重新挂回",
		str((svc2.rooms[str(room.roomId)] as Dictionary).get("matchInvites", {}).get("b", "")),
		"SCS1:R-B")

	# 租约仍有效时巡检不能触发回退。
	var scan: Dictionary = svc2.refresh_leases()
	check("有效租约不产生回退", int((scan.get("changed", []) as Array).size()), 0)
	check("巡检后仍 playing", str(svc2.get_room(str(room.roomId)).state), "playing")

	var host_info: Dictionary = svc2.match_for_seat(str(host.get("token", "")))
	check("旧房主凭证也可恢复取邀请", bool(host_info.get("ok", false)), true)
	check("房主仍坐 a 席", str(host_info.get("seat", "")), "a")

	check("索引可再次保存", svc2.save_to(index_path), true)
	check("索引文件存在", FileAccess.file_exists(index_path), true)

	LeaseScript.clear(lease_path)
	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
