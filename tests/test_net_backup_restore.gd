extends SceneTree

## M4 备份恢复：把整局目录复制到备份目录，再删除原档，只用备份恢复同一局。
## 验证 checkpoint/log/回执完整，恢复后序号、阶段与行动方一致，旧 commandId 仍只回放不重算。

const SessionScript = preload("res://scripts/net/match_session.gd")
const StoreScript = preload("res://scripts/net/match_store.gd")
const Proto = preload("res://scripts/net/protocol.gd")

var pass_n := 0
var fail_n := 0
var save_dir := ""
var backup_dir := ""


func check(label: String, got, want) -> void:
	if got == want:
		pass_n += 1
		print("PASS  ", label)
	else:
		fail_n += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _remove_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	for file in dir.get_files():
		DirAccess.remove_absolute(path.path_join(file))
	for sub in dir.get_directories():
		_remove_tree(path.path_join(sub))
	DirAccess.remove_absolute(path)


func _copy_tree(src: String, dst: String) -> bool:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dst))
	var dir := DirAccess.open(src)
	if dir == null:
		return false
	for file in dir.get_files():
		var text := FileAccess.get_file_as_string(src.path_join(file))
		var out := FileAccess.open(dst.path_join(file), FileAccess.WRITE)
		if out == null:
			return false
		out.store_string(text)
		out.close()
	for sub in dir.get_directories():
		if not _copy_tree(src.path_join(sub), dst.path_join(sub)):
			return false
	return true


func _run() -> void:
	var game := GameState.new()
	var loaded := game.load_work("rostov-41", "2.2", 23)
	check("罗斯托夫 2.2 载入", loaded, true)
	if not loaded:
		quit(1)
		return

	var mid := "m_backup_%d" % Time.get_ticks_msec()
	save_dir = "user://net_tests/backup_restore_%d" % Time.get_ticks_msec()
	backup_dir = save_dir + "_backup"
	var store = StoreScript.new()
	store.setup(save_dir, mid)
	var session = SessionScript.new()
	var setup: Dictionary = session.setup_new(game, {"a": "soviet", "b": "axis"},
		store, "rostov-41", "2.2")
	check("开局检查点落盘", bool(setup.get("ok", false)), true)

	var seq0 := int(session.seq)
	var phase0 := int(session.state.phase)
	var checkpoint0 := FileAccess.get_file_as_string(store.snapshot_path())
	var cmd := Proto.make_command("a", Proto.new_command_id(), seq0, "end_phase", {})
	var committed: Dictionary = session.submit(cmd)
	check("提交并落盘", bool(committed.get("ok", false)), true)
	check("提交后序号推进", int(session.seq), seq0 + 1)
	check("提交后阶段变化", int(session.state.phase) != phase0, true)
	var seq1 := int(session.seq)
	var phase1 := int(session.state.phase)
	var active1 := str(session.state.active_side)

	# 模拟“日志已落盘、检查点还没替换”：恢复必须靠旧检查点 + 后续日志。
	var cf := FileAccess.open(store.snapshot_path(), FileAccess.WRITE)
	cf.store_string(checkpoint0)
	cf.close()

	check("备份目录复制成功", _copy_tree(save_dir, backup_dir), true)
	check("备份含检查点", FileAccess.file_exists(
		backup_dir.path_join(mid).path_join("checkpoint.json")), true)
	check("备份含日志", FileAccess.file_exists(
		backup_dir.path_join(mid).path_join("log.jsonl")), true)

	# 原档整体丢失；恢复到原路径，模拟管理员用备份目录回滚。
	# 进程崩溃时文件句柄会被系统释放；进程内模拟先关闭持久日志句柄再删目录。
	store.close_log()
	_remove_tree(save_dir)
	check("原档已删除", DirAccess.open(save_dir) == null, true)
	check("从备份恢复目录", _copy_tree(backup_dir, save_dir), true)

	var restored_store = StoreScript.new()
	restored_store.setup(save_dir, mid)
	var loaded_backup: Dictionary = restored_store.load_latest()
	check("备份可读出同一序号", int(loaded_backup.get("seq", -1)), seq1)
	check("备份日志记录数", int(loaded_backup.get("records", -1)), 1)
	var resumed: Dictionary = SessionScript.resume(restored_store, mid)
	check("从备份恢复同一局", bool(resumed.get("ok", false)), true)
	if not bool(resumed.get("ok", false)):
		quit(1)
		return
	var rsession = resumed.get("session")
	check("恢复序号一致", int(rsession.seq), seq1)
	check("恢复阶段一致", int(rsession.state.phase), phase1)
	check("恢复行动方一致", str(rsession.state.active_side), active1)

	var replay: Dictionary = rsession.submit(cmd)
	check("旧命令仍识别为重复", bool(replay.get("duplicate", false)), true)
	check("重复不推进序号", int(rsession.seq), seq1)

	var side2 := str(rsession.state.active_side)
	var seat2 := "a" if side2 == "soviet" else "b"
	var cmd2 := Proto.make_command(seat2, Proto.new_command_id(), int(rsession.seq), "end_phase", {})
	var next: Dictionary = rsession.submit(cmd2)
	check("恢复后新命令可提交", bool(next.get("ok", false)), true)
	check("恢复后新命令推进", int(rsession.seq), seq1 + 1)
	var after: Dictionary = SessionScript.resume(restored_store, mid)
	check("再次重启保留新提交", int(after.get("seq", -1)), seq1 + 1)

	restored_store.close_log()
	_remove_tree(backup_dir)
	_remove_tree(save_dir)
	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
