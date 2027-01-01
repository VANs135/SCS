extends SceneTree

## 联机大规模对局压力基线：在指定大剧本上量每步开销、快照/视图大小与落盘量。
##
## 运行：
##   godot --headless --path . --script tests/test_net_stress_large.gd
##   godot --headless --path . --script tests/test_net_stress_large.gd -- --steps=1000 --scenario=fj:5.3

const SessionScript = preload("res://scripts/net/match_session.gd")
const StoreScript = preload("res://scripts/net/match_store.gd")
const Proto = preload("res://scripts/net/protocol.gd")

const CASES := [
	{"work": "fallschirmjaeger", "scen": "5.3", "seed": 5301},
	{"work": "autumn-for-barbarossa", "scen": "5.0", "seed": 5001},
	{"work": "it-never-snows", "scen": "5.1", "seed": 5101},
	{"work": "it-never-snows", "scen": "5.3", "seed": 5301},
]

var _steps := 20
var _filter := ""
var _use_store := false
var _all := false

func _init() -> void:
	for raw in OS.get_cmdline_user_args():
		var arg := str(raw)
		if arg.begins_with("--steps="):
			_steps = maxi(1, int(arg.trim_prefix("--steps=")))
		elif arg.begins_with("--scenario="):
			_filter = arg.trim_prefix("--scenario=")
		elif arg == "--store":
			_use_store = true
		elif arg == "--all":
			_all = true
	call_deferred("_run")


func _ms(usec: int) -> String:
	return "%.2f" % (float(usec) / 1000.0)


func _run() -> void:
	print("STRESS_LARGE steps=%d store=%s" % [_steps, str(_use_store)])
	for raw in CASES:
		var c: Dictionary = raw
		var work := str(c.work)
		var scen := str(c.scen)
		if _filter != "" and not _filter in ["%s:%s" % [work, scen], work, scen]:
			continue
		_run_case(work, scen, int(c.seed))
		if not _all and _filter == "":
			break
	quit(0)


func _other_side(st, side: String) -> String:
	if st.profile != null and st.profile.has_method("side_ids"):
		for raw in st.profile.side_ids():
			if str(raw) != side:
				return str(raw)
	return "b" if side == "a" else "b"


func _run_case(work: String, scen: String, seed_value: int) -> void:
	var st := GameState.new()
	var loaded: bool = st.load_work(work, scen, seed_value)
	print("CASE %s %s loaded=%s units=%d active=%s phase=%s setup=%s" % [
		work, scen, str(loaded), st.unit_defs.size(), str(st.active_side),
		str(st.phase_key()), str(st.setup_active)])
	if not loaded:
		return
	var side := str(st.active_side)
	var other := _other_side(st, side)
	var session = SessionScript.new()
	var store = null
	var mid := ""
	if _use_store:
		mid = "m_stress_%s_%s_%d" % [work, scen.replace(".", "_"), int(Time.get_ticks_msec())]
		store = StoreScript.new()
		store.setup("user://net_stress", mid)
	var started: Dictionary = session.setup_new(st, {"a": side, "b": other}, store, work, scen)
	if not bool(started.get("ok", false)):
		print("  SETUP_FAIL ", str(started))
		return
	# 快照与视图单次大小/耗时
	for i in 30:
		st.push_undo("stress", str(st.active_side))
	var snap: Dictionary = session.snapshot()
	var snap_text := JSON.stringify(snap)
	var undo_bounded := st.undo_stack.size() <= st.UNDO_LIMIT
	var undo_in_snap := (snap.get("state", {}) as Dictionary).has("undo_stack") \
		or snap_text.contains("\"undo_stack\"")
	print("  BOUNDS undo_in_snapshot=%s undo_limit=%d undo_size=%d log_window=%d" % [
		str(undo_in_snap), st.UNDO_LIMIT, st.undo_stack.size(), st.log_lines.size()])
	if undo_in_snap or not undo_bounded:
		print("BOUNDS_FAIL")
		quit(1)
		return
	var t0 := Time.get_ticks_usec()
	snap = session.snapshot()
	var snap_ms := Time.get_ticks_usec() - t0
	snap_text = JSON.stringify(snap)
	t0 = Time.get_ticks_usec()
	var view_a: Dictionary = session.view_for("a")
	var view_ms := Time.get_ticks_usec() - t0
	var view_text := JSON.stringify(view_a)
	t0 = Time.get_ticks_usec()
	var stamp := Proto.view_stamp(view_a)
	var stamp_ms := Time.get_ticks_usec() - t0
	print("  SIZE snapshot=%d viewA=%d viewB=%d stamp=%s" % [
		snap_text.length(), view_text.length(),
		JSON.stringify(session.view_for("b")).length(), stamp])
	print("  MS snapshot=%.2f view=%.2f stamp=%.2f snapBytes=%d" % [
		float(snap_ms) / 1000.0, float(view_ms) / 1000.0,
		float(stamp_ms) / 1000.0, snap_text.to_utf8_buffer().size()])
	# 按现代客户端协议声明 slimView + deltaView 并记录 welcome 基线，
	# 后续逐条提交走增量补丁，测真实线上消息大小。
	for raw_seat in session.seats.keys():
		var sid := str(raw_seat)
		session.mark_slim(sid)
		session.mark_delta(sid)
		session.note_welcome(sid, session.view_for(sid))

	# 逐条命令基线：用合法的空 finish_move 驱动完整提交链路（快照→落盘→各席视图→回执）。
	var drive_uid := ""
	for raw_uid in st.unit_defs.keys():
		var uid := str(raw_uid)
		if str(st.unit_side(uid)) == side and st.unit_state.has(uid) \
				and str((st.unit_state[uid] as Dictionary).get("hex", "")) != "":
			drive_uid = uid
			break
	if drive_uid == "":
		for raw_uid in st.unit_state.keys():
			if str((st.unit_state[raw_uid] as Dictionary).get("hex", "")) != "":
				drive_uid = str(raw_uid)
				break
	var total_usec := 0
	var total_bytes := 0
	var max_bytes := 0
	var ok_n := 0
	var fail_n := 0
	var store_bytes := 0
	for i in _steps:
		var cmd := Proto.make_command("a", Proto.new_command_id(), session.seq,
			"finish_move", {"unitIds": [drive_uid]})
		var t := Time.get_ticks_usec()
		var r: Dictionary = session.submit(cmd)
		total_usec += Time.get_ticks_usec() - t
		if bool(r.get("ok", false)):
			ok_n += 1
			var msgs: Dictionary = r.get("messages", {})
			for seat in msgs:
				var n := JSON.stringify(msgs[seat]).length()
				total_bytes += n
				if n > max_bytes:
					max_bytes = n
		else:
			fail_n += 1
			if fail_n <= 2:
				print("  CMD_FAIL code=", str(r.get("code", "")),
					" detail=", str(r.get("detail", "")))
			# 失败也推进不了 seq，改用 end_phase 或停止
			break
	print("  CMD steps_ok=%d fail=%d avg_ms=%.2f total_ms=%s avg_msg_chars=%d max_msg_chars=%d" % [
		ok_n, fail_n, float(total_usec) / 1000.0 / maxi(1, ok_n),
		_ms(total_usec), total_bytes / maxi(1, ok_n), max_bytes])
	if _use_store and store != null:
		var log_path: String = store.log_path()
		store_bytes = FileAccess.get_file_as_bytes(log_path).size() if FileAccess.file_exists(log_path) else 0
		print("  STORE log_bytes=%d bytes_per_step=%d" % [
			store_bytes, store_bytes / maxi(1, _steps)])
