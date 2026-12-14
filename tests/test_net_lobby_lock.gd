extends SceneTree

## 大厅索引租约：活着的旧大厅拒绝新实例；旧进程退出后新实例可接管。

const ServiceScript = preload("res://scripts/net/lobby_service.gd")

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
	var path := "user://net_tests/lobby_index_lease.json"
	var lease := ServiceScript.lease_path(path)
	for p in [lease, lease + ".tmp"]:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)

	var first: Dictionary = ServiceScript.acquire_index_lease(path)
	check("首次取得索引租约", bool(first.get("ok", false)), true)
	check("租约可续租", ServiceScript.touch_index_lease(path, str(first.get("token", ""))), true)
	var conflict: Dictionary = ServiceScript.acquire_index_lease(path, 999999)
	check("活着的旧大厅拒绝新实例", str(conflict.get("code", "")), "ALREADY_RUNNING")
	check("错误凭证不能释放", ServiceScript.release_index_lease(path, "bad"), false)
	check("冲突后租约仍在", FileAccess.file_exists(lease), true)
	check("持有者可释放", ServiceScript.release_index_lease(path, str(first.get("token", ""))), true)
	check("释放后租约清理", FileAccess.file_exists(lease), false)

	DirAccess.make_dir_recursive_absolute(lease.get_base_dir())
	var f := FileAccess.open(lease, FileAccess.WRITE)
	f.store_string(JSON.stringify({"format": 1, "pid": 999999999, "token": "stale",
		"startedAt": 0, "updatedAt": 0}, "  "))
	f.close()
	var takeover: Dictionary = ServiceScript.acquire_index_lease(path, 12345)
	check("旧进程退出后可接管", bool(takeover.get("ok", false)), true)
	check("接管者写回自己的 pid", int(ServiceScript.read_index_lease(path).get("pid", 0)), 12345)
	check("接管者可释放", ServiceScript.release_index_lease(path, str(takeover.get("token", ""))), true)

	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
