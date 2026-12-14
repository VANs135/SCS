extends SceneTree

## 裁判存档独占锁：同一局目录只允许一个裁判进程写；心跳过期后可接管。

const StoreScript = preload("res://scripts/net/match_store.gd")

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
	var base := "user://net_tests/store_lock"
	var s1 = StoreScript.new()
	s1.setup(base, "m_store_lock")
	if FileAccess.file_exists(s1.lock_path()):
		DirAccess.remove_absolute(s1.lock_path())
	var a: Dictionary = s1.acquire_lock()
	check("首次取得存档锁", bool(a.get("ok", false)), true)
	check("锁写回 pid", int(s1.read_lock().get("pid", 0)) > 0, true)
	var s2 = StoreScript.new()
	s2.setup(base, "m_store_lock")
	check("第二个裁判被拒", str(s2.acquire_lock().get("code", "")), "STORE_LOCKED")
	check("持有者可续租", s1.touch_lock(), true)
	check("未持有者不能续租", s2.touch_lock(), false)

	var stale := s1.read_lock()
	stale["updatedAt"] = int(Time.get_unix_time_from_system()) - 13
	s1._write_lock(stale)
	var b: Dictionary = s2.acquire_lock()
	check("心跳 13 秒后可接管", bool(b.get("ok", false)), true)
	check("接管写回 token", str(s2.read_lock().get("token", "")), str(b.get("token", "")))
	check("旧持有者不能释放新锁", s1.release_lock(), false)
	check("接管者可释放", s2.release_lock(), true)
	check("释放后锁清理", FileAccess.file_exists(s2.lock_path()), false)

	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
