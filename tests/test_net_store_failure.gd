extends SceneTree

## M4 异常停机：磁盘写满/日志追加失败时，裁判不能把命令当成已提交。
## 用真实 MatchSession + NetMatchStore 外层包一个只在 append_commit 失败一次的
## 包装器，验证序号/局面回滚、返回 STORE_FAILED；存储恢复后同一命令还能重提。

const SessionScript = preload("res://scripts/net/match_session.gd")
const StoreScript = preload("res://scripts/net/match_store.gd")
const Proto = preload("res://scripts/net/protocol.gd")

var pass_n := 0
var fail_n := 0
var save_dir := ""


class FailingStore:
	extends RefCounted
	var inner = null
	var match_id := ""
	var fail_next_append := false
	var fail_next_checkpoint := false

	func _init(inner_ref, id: String) -> void:
		inner = inner_ref
		match_id = id

	func write_checkpoint(seq: int, snapshot: Dictionary) -> Dictionary:
		if fail_next_checkpoint:
			fail_next_checkpoint = false
			return {"ok": false, "error": "模拟检查点写满"}
		return inner.write_checkpoint(seq, snapshot)

	func append_commit(seq: int, snapshot: Dictionary, receipt: Dictionary) -> Dictionary:
		if fail_next_append:
			fail_next_append = false
			return {"ok": false, "error": "模拟磁盘写满"}
		return inner.append_commit(seq, snapshot, receipt)

	func load_latest() -> Dictionary:
		return inner.load_latest()

	func repair_log(valid_lines: int) -> Dictionary:
		return inner.repair_log(valid_lines)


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
	var mid := "m_writefail_%d" % Time.get_ticks_msec()
	save_dir = "user://net_tests/write_failure_%d" % Time.get_ticks_msec()
	var raw_store = StoreScript.new()
	raw_store.setup(save_dir, mid)
	var store = FailingStore.new(raw_store, mid)
	var session = SessionScript.new()
	var setup: Dictionary = session.setup_new(game, {"a": "soviet", "b": "axis"},
		store, "rostov-41", "2.2")
	check("开局检查点落盘", bool(setup.get("ok", false)), true)
	var seq0 := int(session.seq)
	var phase0 := int(session.state.phase)

	var cid := Proto.new_command_id()
	var cmd := Proto.make_command("a", cid, seq0, "end_phase", {})
	store.fail_next_append = true
	var failed: Dictionary = session.submit(cmd)
	check("写盘失败时拒绝提交", bool(failed.get("ok", true)), false)
	check("写盘失败返回 STORE_FAILED", str(failed.get("code", "")), Proto.ERR_STORE_FAILED)
	check("写盘失败不推进序号", int(session.seq), seq0)
	check("写盘失败回滚阶段", int(session.state.phase), phase0)
	check("写盘失败不确认回执", bool(failed.get("duplicate", false)), false)
	check("写盘失败后没有留下回执", session.receipts.has(cid), false)
	var disk: Dictionary = raw_store.load_latest()
	check("磁盘仍停在旧序号", int(disk.get("seq", -1)), seq0)

	# 存储恢复后，同一 commandId / expectedSeq 再提交，必须能正常落盘并推进。
	var retry: Dictionary = session.submit(cmd)
	check("存储恢复后同一命令可提交", bool(retry.get("ok", false)), true)
	check("重试成功才推进序号", int(session.seq), seq0 + 1)
	check("重试成功才产生新回执", session.receipts.has(cid), true)
	check("重试成功后阶段变化", int(session.state.phase) != phase0, true)
	var latest: Dictionary = raw_store.load_latest()
	check("重试后日志记录新序号", int(latest.get("seq", -1)), seq0 + 1)

	# 阶段检查点写失败不回滚已落盘日志：命令本身已提交，恢复仍可继续。
	var cid2 := Proto.new_command_id()
	var side2 := str(session.state.active_side)
	var seat2 := "a" if side2 == "soviet" else "b"
	var cmd2 := Proto.make_command(seat2, cid2, int(session.seq), "end_phase", {})
	store.fail_next_checkpoint = true
	var next: Dictionary = session.submit(cmd2)
	check("检查点失败不影响已提交命令", bool(next.get("ok", false)), true)
	check("检查点失败仍推进序号", int(session.seq), seq0 + 2)
	var after: Dictionary = raw_store.load_latest()
	check("检查点失败后日志仍可恢复", int(after.get("seq", -1)), seq0 + 2)

	_remove_tree(save_dir)
	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
