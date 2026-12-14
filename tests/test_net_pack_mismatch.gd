extends SceneTree

## M4 版本升级：旧局存档钉住的是开局时的作品内容清单。当前包被改动后，
## 恢复必须明确报 PACK_MISMATCH 并保留原档，不能静默换用新包。
## 用真实 MatchSession/NetMatchStore；只把存档快照里的内容清单改坏来模拟新版本。

const SessionScript = preload("res://scripts/net/match_session.gd")
const StoreScript = preload("res://scripts/net/match_store.gd")
const Proto = preload("res://scripts/net/protocol.gd")

const MAP_FILE := "res://data/works/rostov/map.json"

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
	var mid := "m_pack_%d" % Time.get_ticks_msec()
	save_dir = "user://net_tests/pack_mismatch_%d" % Time.get_ticks_msec()
	var store = StoreScript.new()
	store.setup(save_dir, mid)
	var session = SessionScript.new()
	var setup: Dictionary = session.setup_new(game, {"a": "soviet", "b": "axis"},
		store, "rostov-41", "2.2")
	check("开局检查点落盘", bool(setup.get("ok", false)), true)

	# 复制一份快照，把地图文件摘要替换为“新版本”，再用正式检查点接口重写。
	# 这样 seq/digest 仍有效，唯一差异是钉住的内容清单与当前包不同。
	var snap: Dictionary = session.snapshot()
	var changed: Dictionary = snap.duplicate(true)
	var content: Dictionary = changed.get("content", {})
	var files: Dictionary = content.get("files", {})
	check("存档含地图清单", files.has(MAP_FILE), true)
	files[MAP_FILE] = "deadbeef-from-next-build"
	content["digest"] = "changed-content-digest"
	changed["content"] = content
	check("重写带差异的检查点", bool(store.write_checkpoint(0, changed).get("ok", false)), true)

	var resumed: Dictionary = SessionScript.resume(store, mid)
	check("内容不符时拒绝恢复", bool(resumed.get("ok", false)), false)
	check("返回 PACK_MISMATCH", str(resumed.get("code", "")), Proto.ERR_PACK_MISMATCH)
	var diff = resumed.get("diff", [])
	check("错误说明含差异文件", diff is Array and str(diff).contains("map.json"), true)

	# 拒绝恢复不能改写原档：仍应能读回同一份被钉住的快照和序号。
	var disk: Dictionary = store.load_latest()
	var disk_snap: Dictionary = disk.get("snapshot", {})
	check("原档仍在", int(disk.get("seq", -1)), 0)
	check("原档内容仍是旧包清单",
		str((disk_snap.get("content", {}) as Dictionary).get("digest", "")),
		"changed-content-digest")

	_remove_tree(save_dir)
	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
