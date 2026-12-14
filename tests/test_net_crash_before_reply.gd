extends SceneTree

## M4 异常停机验收：裁判已经落盘提交、但回执尚未送到客户端时进程崩溃。
## 重启后必须从同一份日志恢复同一 seq/局面；客户端重发原 commandId 只能拿回
## 原回执，不能把同一次操作再结算一遍。完全用真实 MatchSession / NetMatchStore，
## 只是跳过“把 commit.messages 交给客户端”这一步来模拟回执途中断开。

const SessionScript = preload("res://scripts/net/match_session.gd")
const StoreScript = preload("res://scripts/net/match_store.gd")
const Proto = preload("res://scripts/net/protocol.gd")

var pass_n := 0
var fail_n := 0
var save_dir := ""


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


func _run() -> void:
	var game := GameState.new()
	var loaded := game.load_work("rostov-41", "2.2", 23)
	check("罗斯托夫 2.2 载入", loaded, true)
	if not loaded:
		quit(1)
		return
	var mid := "m_crash_%d" % Time.get_ticks_msec()
	save_dir = "user://net_tests/crash_before_reply_%d" % Time.get_ticks_msec()
	var store = StoreScript.new()
	store.setup(save_dir, mid)
	var session = SessionScript.new()
	var setup: Dictionary = session.setup_new(game, {"a": "soviet", "b": "axis"},
		store, "rostov-41", "2.2")
	check("开局检查点落盘", bool(setup.get("ok", false)), true)
	var checkpoint0 := FileAccess.get_file_as_string(store.snapshot_path())
	var seq0 := int(session.seq)
	var phase0 := int(session.state.phase)

	# 构造一次合法提交；返回的 messages 故意不送给客户端，模拟“保存后、发送前”崩溃。
	var cid := Proto.new_command_id()
	var cmd := Proto.make_command("a", cid, seq0, "end_phase", {})
	var committed: Dictionary = session.submit(cmd)
	check("提交被接受并落盘", bool(committed.get("ok", false)), true)
	check("提交后裁判序号推进", int(session.seq), seq0 + 1)
	var phase_after := int(session.state.phase)
	check("提交后阶段已变化", phase_after != phase0, true)
	if not bool(committed.get("ok", false)):
		print("COMMIT_RESULT ", JSON.stringify(committed))
		quit(1)
		return

	# 把检查点写回开局时那份，模拟“日志已落盘、进程在替换阶段检查点前退出”。
	# 这样恢复必须走旧检查点 + 后续日志，而不是走刚写出的 seq+1 检查点。
	var cf := FileAccess.open(store.snapshot_path(), FileAccess.WRITE)
	cf.store_string(checkpoint0)
	cf.close()

	# 丢掉旧进程的 session，只用磁盘重新装配，等价于裁判重启。
	var latest: Dictionary = store.load_latest()
	check("磁盘记录到已提交序号", int(latest.get("seq", -1)), seq0 + 1)
	check("旧检查点后日志补上了一条", int(latest.get("records", 0)), 1)
	check("磁盘无坏尾", int(latest.get("truncated", 0)), 0)
	var resumed: Dictionary = SessionScript.resume(store, mid)
	check("重启后能恢复同一局", bool(resumed.get("ok", false)), true)
	if not bool(resumed.get("ok", false)):
		quit(1)
		return
	var rsession = resumed.get("session")
	check("重启后序号不变", int(rsession.seq), seq0 + 1)
	check("重启后局面阶段一致", int(rsession.state.phase), phase_after)
	check("重启后行动方一致", str(rsession.state.active_side), str(session.state.active_side))

	# 客户端断线前没收到回执，恢复后按原 commandId 重发；应命中回执而不结算。
	var replay: Dictionary = rsession.submit(cmd)
	check("重发原命令被识别为重复", bool(replay.get("duplicate", false)), true)
	check("重发不推进序号", int(rsession.seq), seq0 + 1)
	check("重发仍返回原回执序号", int(replay.get("seq", -1)), seq0 + 1)

	# 恢复后的裁判还必须能继续追加新记录，不能被旧日志尾巴卡住。
	var side2 := str(rsession.state.active_side)
	var seat2 := "a" if side2 == "soviet" else "b"
	var cid2 := Proto.new_command_id()
	var cmd2 := Proto.make_command(seat2, cid2, int(rsession.seq), "end_phase", {})
	var next: Dictionary = rsession.submit(cmd2)
	check("恢复后新命令可提交", bool(next.get("ok", false)), true)
	check("恢复后新命令推进", int(rsession.seq), seq0 + 2)
	var after: Dictionary = SessionScript.resume(store, mid)
	check("再次重启保留新提交", int(after.get("seq", -1)), seq0 + 2)

	_remove_tree(save_dir)
	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
