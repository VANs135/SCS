extends SceneTree

## 存档日志滚动裁剪回归：写新检查点后，日志只保留上一代检查点之后的记录，
## 旧区间被裁掉、最近一段仍可回放，长局日志不随总步数无限增长；
## 裁剪后继续追加仍走增量补丁；检查点之后还有更新记录时不能丢新记录。

const StoreScript = preload("res://scripts/net/match_store.gd")
const Proto = preload("res://scripts/net/protocol.gd")

var pass_n := 0
var fail_n := 0


func _init() -> void:
	call_deferred("_run")


func check(label: String, got, want) -> void:
	if got == want:
		pass_n += 1
		print("PASS  ", label)
	else:
		fail_n += 1
		print("FAIL  ", label, "  got=", str(got), " want=", str(want))


func _size(path: String) -> int:
	if not FileAccess.file_exists(path):
		return 0
	return FileAccess.get_file_as_bytes(path).size()


func _lines(path: String) -> Array:
	var out: Array = []
	if not FileAccess.file_exists(path):
		return out
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return out
	while not f.eof_reached():
		var line := f.get_line()
		if line.strip_edges() == "":
			continue
		var parsed = JSON.parse_string(line)
		if parsed is Dictionary:
			out.append(parsed)
	f.close()
	return out


func _snap(seq: int, turn: int) -> Dictionary:
	return {
		"format": 1,
		"matchId": "m_trim",
		"seq": seq,
		"state": {
			"turn": turn,
			"log": ["行%d" % turn],
			"units": {"u1": {"hex": "%02d.01" % turn, "mp": turn}},
		},
	}


func _run() -> void:
	var base := "user://net_store_trim_%d" % int(Time.get_ticks_usec())
	var mid := "m_trim"
	var store = StoreScript.new()
	store.setup(base, mid)
	var snap0 := _snap(0, 0)
	check("写开局检查点", bool(store.write_checkpoint(0, snap0).get("ok", false)), true)
	var cur := snap0
	for i in range(1, 31):
		cur = _snap(i, i)
		var ap: Dictionary = store.append_commit(i, cur, {"seq": i})
		if not bool(ap.get("ok", false)):
			check("追加第 %d 条" % i, ap, "ok")
			break
	check("追加日志非空", _size(store.log_path()) > 0, true)
	var wr30: Dictionary = store.write_checkpoint(30, cur)
	check("写阶段检查点 30", bool(wr30.get("ok", false)), true)
	# 上一代检查点是 0，所以 1..30 仍需保留，供 .prev + 日志回放。
	check("首代区间日志保留", _lines(store.log_path()).size(), 30)

	var snap40 := cur
	for i in range(31, 41):
		snap40 = _snap(i, i)
		var ap2: Dictionary = store.append_commit(i, snap40, {"seq": i})
		if not bool(ap2.get("ok", false)):
			check("追加第 %d 条" % i, ap2, "ok")
			break
	var before40 := _size(store.log_path())
	var wr40: Dictionary = store.write_checkpoint(40, snap40)
	check("写阶段检查点 40", bool(wr40.get("ok", false)), true)
	var lines40 := _lines(store.log_path())
	check("滚动裁剪只留上一代检查点之后", lines40.size(), 10)
	check("裁剪窗口起点为 seq 31",
		int((lines40[0] as Dictionary).get("seq", -1)) if not lines40.is_empty() else -1, 31)
	check("裁剪窗口保留到检查点 seq 40",
		int((lines40[lines40.size() - 1] as Dictionary).get("seq", -1)) if not lines40.is_empty() else -1, 40)
	check("滚动裁剪后日志体积缩小", _size(store.log_path()) < before40, true)

	var snap41 := _snap(41, 41)
	var ap41: Dictionary = store.append_commit(41, snap41, {"seq": 41})
	check("裁剪后继续追加成功", bool(ap41.get("ok", false)), true)
	var lines41 := _lines(store.log_path())
	var last_line: Dictionary = lines41[lines41.size() - 1] if not lines41.is_empty() else {}
	check("裁剪后首条仍是增量补丁",
		not last_line.is_empty() and last_line.has("patch") and not last_line.has("snapshot"), true)
	store.close_log()

	var reload = StoreScript.new()
	reload.setup(base, mid)
	var loaded: Dictionary = reload.load_latest()
	check("重载 seq=41", int(loaded.get("seq", -1)), 41)
	check("重载快照一致", Proto.canonical(loaded.get("snapshot", {})) == Proto.canonical(snap41), true)
	reload.close_log()

	# 检查点之后已有更新记录：只裁掉上一代检查点已覆盖的旧行，保留更新行。
	var snap42 := _snap(42, 42)
	var snap43 := _snap(43, 43)
	store.close_log()
	store.setup(base, mid)
	store.load_latest()
	check("baseline 追加 42", bool(store.append_commit(42, snap42, {"seq": 42}).get("ok", false)), true)
	check("baseline 追加 43", bool(store.append_commit(43, snap43, {"seq": 43}).get("ok", false)), true)
	check("写回退检查点 42", bool(store.write_checkpoint(42, snap42).get("ok", false)), true)
	var lines42 := _lines(store.log_path())
	check("回退检查点只裁掉上一代检查点 40 之前的行",
		lines42.size() == 3
		and int((lines42[0] as Dictionary).get("seq", -1)) == 41
		and int((lines42[2] as Dictionary).get("seq", -1)) == 43, true)
	var reload2 = StoreScript.new()
	reload2.setup(base, mid)
	var loaded2: Dictionary = reload2.load_latest()
	check("检查点 42 + 后续补丁还原到 43", int(loaded2.get("seq", -1)), 43)
	check("检查点 + 后续补丁快照一致",
		Proto.canonical(loaded2.get("snapshot", {})) == Proto.canonical(snap43), true)
	reload2.close_log()
	store.close_log()

	print("\nSTORE TRIM  PASS=%d  FAIL=%d" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
