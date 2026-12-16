extends SceneTree

## 跨平台进程存活判断：本进程、子进程、已退出子进程与不存在的 pid。

const ProcessAlive = preload("res://scripts/net/process_alive.gd")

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
	check("本进程存活", ProcessAlive.is_alive(OS.get_process_id()), true)
	check("pid 0 视为已退出", ProcessAlive.is_alive(0), false)
	check("不存在的 pid 视为已退出", ProcessAlive.is_alive(999999999), false)
	if OS.get_name() == "Windows":
		var pid := OS.create_process("cmd", ["/c", "ping -n 30 127.0.0.1 >NUL"])
		check("子进程已拉起", pid > 0, true)
		if pid > 0:
			OS.delay_msec(200)
			check("存活的子进程判定为存活", ProcessAlive.is_alive(pid), true)
			OS.kill(pid)
			OS.delay_msec(300)
			check("退出后的子进程判定为已退出", ProcessAlive.is_alive(pid), false)
	else:
		var pid := OS.create_process("/bin/sleep", ["30"])
		check("子进程已拉起", pid > 0, true)
		if pid > 0:
			OS.delay_msec(100)
			check("存活的子进程判定为存活", ProcessAlive.is_alive(pid), true)
			OS.kill(pid)
			OS.delay_msec(200)
			check("退出后的子进程判定为已退出", ProcessAlive.is_alive(pid), false)
	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)