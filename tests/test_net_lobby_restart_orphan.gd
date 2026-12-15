extends SceneTree

## P0-10 后续：大厅重启时，旧裁判退出并清掉租约后，新大厅必须立刻
## 重拉裁判，而不是等 20 秒租约 TTL。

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
	var svc = ServiceScript.new()
	var made: Dictionary = svc.create_room("甲", "rostov-41", "2.2", "digest-A",
		"axis", "租约回收", true, 23)
	var joined: Dictionary = svc.join_room(str(made.room.code), "乙", "", "digest-A")
	svc.set_ready(str(made.get("token", "")), true, int(joined.room.rev))
	svc.set_ready(str(joined.get("token", "")), true,
		int(svc.get_room(str(made.room.roomId)).rev))
	var started: Dictionary = svc.start_match(str(made.get("token", "")))
	check("先开局", bool(started.get("ok", false)), true)
	var mid := str(started.get("matchId", ""))

	var base := "user://net_tests/lobby_orphan_%d" % Time.get_ticks_msec()
	var lease_path := base.path_join("match_lease.json")
	var invite_path := base.path_join("invite.json")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(base))
	var lease_token := LeaseScript.new_token()
	check("写入裁判租约", LeaseScript.write(lease_path, mid, 999999, lease_token), true)
	var f := FileAccess.open(invite_path, FileAccess.WRITE)
	f.store_string(JSON.stringify({"a": "SCS1:R-A", "b": "SCS1:R-B",
		"matchId": mid, "port": 7905}, "  "))
	f.close()
	var attached: Dictionary = svc.attach_match(str(made.get("token", "")), mid,
		{"a": "SCS1:R-A", "b": "SCS1:R-B"}, 7905, 999999, invite_path,
		"match_config.json", lease_path, lease_token)
	check("原大厅挂载裁判", bool(attached.get("ok", false)), true)

	var snapshot: Dictionary = svc.export_state()
	var svc2 = ServiceScript.new()
	var restarts := [0]
	svc2.restart_fn = func(_room: Dictionary) -> Dictionary:
		restarts[0] += 1
		return {"ok": true}
	check("新大厅恢复索引", svc2.import_state(snapshot), true)
	check("租约未失效时保持 playing",
		str(svc2.get_room(str(made.room.roomId)).state), "playing")
	check("租约未失效时不重拉", int(restarts[0]), 0)

	# P0-10：旧裁判退出时清掉租约，新大厅下一次巡检应立即重拉。
	check("清掉旧租约", LeaseScript.clear(lease_path), true)
	check("旧租约已失效", LeaseScript.valid(lease_path, mid, lease_token), false)
	svc2.refresh_leases()
	check("清租约后立即重拉裁判", int(restarts[0]), 1)
	check("重拉后房间仍 playing",
		str(svc2.get_room(str(made.room.roomId)).state), "playing")

	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)