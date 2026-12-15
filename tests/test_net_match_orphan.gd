extends SceneTree

## P0-10 裁判孤儿回收：大厅被强杀后，大厅拉起的裁判必须自行退出，
## 不能把监听端口和存档锁留在后台。

const Launcher = preload("res://scripts/net/match_launcher.gd")
const StoreScript = preload("res://scripts/net/match_store.gd")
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
	call_deferred("_run")


func _until(cond: Callable, timeout_sec: float = 8.0) -> bool:
	var deadline := Time.get_ticks_msec() + int(timeout_sec * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if bool(cond.call()):
			return true
		await create_timer(0.05).timeout
	return bool(cond.call())


func _run() -> void:
	var root := ProjectSettings.globalize_path(
		"user://net_tests/orphan_%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(root)
	var save_dir := root.path_join("saves")
	var invite_path := root.path_join("invite.json")
	var lease_path := root.path_join("match_lease.json")
	var cfg_path := root.path_join("match_config.json")
	var port := Launcher.pick_port(7960)
	check("挑到裁判端口", port > 0, true)

	var start := {
		"workId": "rostov-41", "scenarioId": "2.2", "seed": 23,
		"matchId": "m_orphan_test",
		"seats": {"a": "axis", "b": "soviet"},
	}
	var cfg: Dictionary = Launcher.config_for(start, port, save_dir,
		invite_path, "127.0.0.1",
		{"leasePath": lease_path, "leaseToken": "tok_orphan",
			"leaseRefreshSec": 1, "lobbyPid": 999999})
	check("配置写入大厅 pid", int(cfg.get("lobbyPid", 0)), 999999)
	check("配置落盘", Launcher.write_config(cfg_path, cfg), true)

	var args := PackedStringArray([
		"--headless", "--path", ProjectSettings.globalize_path("res://"),
		"--script", "res://server/match_main.gd", "--",
		"--config=" + cfg_path,
	])
	var pid := OS.create_process(OS.get_executable_path(), args)
	check("裁判进程已拉起", pid > 0, true)
	var ready := await _until(func(): return FileAccess.file_exists(invite_path))
	check("裁判进入监听", ready, true)
	check("裁判已写租约", FileAccess.file_exists(lease_path), true)

	var gone := await _until(func(): return not OS.is_process_running(pid))
	check("大厅消失后裁判自行退出", gone, true)
	if not gone:
		OS.kill(pid)
	check("裁判退出后租约文件已删除", FileAccess.file_exists(lease_path), false)
	check("裁判退出后租约不再有效",
		LeaseScript.valid(lease_path, "m_orphan_test", "tok_orphan"), false)

	var probe := TCPServer.new()
	var rebind := probe.listen(port, "0.0.0.0")
	check("裁判端口可复用", rebind == OK, true)
	probe.stop()

	var store = StoreScript.new()
	store.setup(save_dir, "m_orphan_test")
	check("存档锁已删除", FileAccess.file_exists(store.lock_path()), false)
	var lock: Dictionary = store.acquire_lock()
	check("存档锁可重新取得", bool(lock.get("ok", false)), true)
	store.release_lock()

	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)