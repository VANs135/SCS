extends SceneTree

## 网页中继房主内存裁判回归（SCS 联机交互延迟修复）：
## - 网页中继开房不再创建逐笔落盘 store（刷新页面本就无法续局，落盘只阻塞主线程）；
## - 每席 committed 只构造一次，各席拿到自己的视图且摘要与视图一致；
## - 跑完一笔命令后不产生 net_matches 存档目录/日志。
##
## 运行：godot --headless --path . --script tests/test_net_web_inmemory.gd

const DirectScript = preload("res://scripts/net/direct_match.gd")
const Proto = preload("res://scripts/net/protocol.gd")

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


func _run() -> void:
	var dir := "user://net_matches_web_inmemory_test"
	var global_dir := ProjectSettings.globalize_path(dir)
	if DirAccess.dir_exists_absolute(global_dir):
		_remove_tree(global_dir)
	var mid := "m_web_mem_%d" % int(Time.get_ticks_msec())
	var made: Dictionary = DirectScript.create_relay_host("rostov-41", "2.2", 23,
		{"a": "soviet", "b": "axis"}, "a", dir, mid, get_root(),
		"http://127.0.0.1:1", {}, false)
	check("中继开房成功", bool(made.get("ok", false)), true)
	if not bool(made.get("ok", false)):
		print("  ", made.get("error", ""))
		_finish()
		return
	var host = made.get("host")
	var sess = host.session
	check("网页中继房主无落盘 store", sess.store == null, true)
	check("开房未创建存档目录", DirAccess.dir_exists_absolute(global_dir), false)

	# 找当前行动方对应的席位，提交一笔 end_phase；旧实现这里会写 log/checkpoint。
	var seat := "a"
	for s in sess.seats.keys():
		if str(sess.seat_side(str(s))) == str(sess.state.active_side):
			seat = str(s)
			break
	var cmd: Dictionary = Proto.make_command(seat, "cmd_web_mem_001", int(sess.seq),
		"end_phase", {})
	var r: Dictionary = sess.submit(cmd)
	check("内存裁判接受命令", bool(r.get("ok", false)), true)
	if not bool(r.get("ok", false)):
		print("  ", r.get("message", r))
		host.host.relay_room = ""
		host.stop()
		_finish()
		return
	var msgs: Dictionary = r.get("messages", {})
	check("两席各收到一条回执", msgs.size(), 2)
	for s in ["a", "b"]:
		var msg: Dictionary = msgs.get(s, {})
		var view: Dictionary = msg.get("view", {})
		var is_patch: bool = msg.has("viewPatch")
		# 房主本机席 a 入席时声明了 deltaView，拿到的是基于 welcome 基线的增量补丁；
		# 未入席的 b 走完整本席视图。两条路径都必须带本席视图校验。
		check("%s 席有本席视图或增量补丁" % s,
			not view.is_empty() or is_patch, true)
		if not view.is_empty():
			check("%s 席视图带本席 seat" % s, str(view.get("seat", "")), s)
			check("%s 席回执带轻量视图校验" % s,
				str(msg.get("viewStamp", "")) == Proto.view_stamp(view), true)
			var parsed_view = JSON.parse_string(JSON.stringify(view))
			check("%s 席轻量校验跨 JSON 一致" % s,
				Proto.view_stamp(parsed_view), Proto.view_stamp(view))
		else:
			check("%s 席补丁基线对齐 welcome" % s, int(msg.get("baseSeq", -1)), 0)
			check("%s 席补丁带轻量视图校验" % s,
				str(msg.get("viewStamp", "")) != "", true)
		check("%s 席回执不重算整份视图摘要" % s, msg.has("viewDigest"), false)
		check("%s 席序号一致" % s, int(msg.get("seq", -1)), int(sess.seq))
	sess._fx_buf.clear()
	sess.state.fx_event.emit("combat", {"target": "A.1.1", "roll": 7, "result": "D1"})
	var fx_msgs: Dictionary = sess._committed_for_seats([])
	var fx_list: Array = (fx_msgs.get("a", {}) as Dictionary).get("fx", [])
	check("本笔 fx_event 随 committed 下发",
		fx_list.size() == 1 and str((fx_list[0] as Dictionary).get("kind", "")) == "combat", true)
	check("两席都拿到同一笔 fx",
		((fx_msgs.get("b", {}) as Dictionary).get("fx", []) as Array).size(), 1)
	var next_msgs: Dictionary = sess._committed_for_seats([])
	check("fx 缓冲消费后清空", (next_msgs.get("a", {}) as Dictionary).has("fx"), false)
	check("命令后仍不产生存档目录", DirAccess.dir_exists_absolute(global_dir), false)

	host.host.relay_room = ""
	host.stop()
	_finish()


func _remove_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	for file in dir.get_files():
		DirAccess.remove_absolute(path.path_join(file))
	for sub in dir.get_directories():
		_remove_tree(path.path_join(sub))
	DirAccess.remove_absolute(path)


func _finish() -> void:
	print("WEB INMEMORY  PASS=%d  FAIL=%d" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
