extends RefCounted

## 跨平台进程存活判断。
## Godot 的 OS.is_process_running 在 Unix 只对当前进程的子进程可靠；
## 裁判进程检查父大厅（或大厅检查旧索引租约持有者）时不是父子方向，
## 必须直接查 /proc；Windows 继续使用系统 API。


static func is_alive(pid: int) -> bool:
	if pid <= 0:
		return false
	if OS.get_name() == "Windows":
		return OS.is_process_running(pid)
	if DirAccess.dir_exists_absolute("/proc/self"):
		return DirAccess.dir_exists_absolute("/proc/%d" % pid)
	var out: Array = []
	return OS.execute("/bin/kill", ["-0", str(pid)], out, true) == 0