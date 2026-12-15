extends SceneTree

## FJ 5.3 跨进程真实双客户端全点数空运：
## - 父进程拉起真实 server/match_main.gd；
## - 两个独立 Godot 进程各自载入 main.tscn，用邀请加入同一裁判；
## - 两席都 ready 后，各自按 active_side 结束阶段，推到空降阶段；
## - 轴心席先按 5.3 历史落点预排 57 单，再补排 18 单，把 72 点 Ju-52 全部安排并结算；
## - 盟军席必须收到同一 seq 的 committed，并处理自己的防空待选；
## - 最后核对两席的 matchId、席位、阵营、回合/阶段/行动方一致。
##
## 运行：godot --headless --path . --script tests/test_net_fj_5_3_full_cross_process.gd

const Launcher = preload("res://scripts/net/match_launcher.gd")
const Proto = preload("res://scripts/net/protocol.gd")

const WORK := "fallschirmjaeger"
const SCEN := "5.3"
const WAVE_LIMIT := 90

var passes := 0
var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		passes += 1
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}


func _wait_file(path: String, timeout_ms: int = 20000) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		if FileAccess.file_exists(path):
			return true
		await create_timer(0.05).timeout
	return FileAccess.file_exists(path)


func _wait_pid_gone(pid: int, timeout_ms: int = 5000) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		if not OS.is_process_running(pid):
			return true
		await create_timer(0.05).timeout
	return not OS.is_process_running(pid)


func _client_args(invite_file: String, seat: String, out_path: String,
		final_path: String, go_path: String, action: String,
		done_path: String = "", wave_limit: int = 0, use_history := false) -> PackedStringArray:
	var args := PackedStringArray([
		"--headless", "--path", ProjectSettings.globalize_path("res://"),
		"--script", "res://tests/net_client_proc.gd", "--",
		"--invite-file=" + invite_file, "--seat=" + seat,
		"--work=" + WORK, "--scenario=" + SCEN,
		"--out=" + out_path, "--final=" + final_path, "--go=" + go_path,
	])
	if action != "":
		args.append("--action=" + action)
	if done_path != "":
		args.append("--done=" + done_path)
	if wave_limit > 0:
		args.append("--wave-limit=%d" % wave_limit)
	if use_history:
		args.append("--use-history=1")
	return args


func _run() -> void:
	var root := ProjectSettings.globalize_path(
		"user://net_tests/fj53_full_xproc_%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(root)
	var save_dir := root.path_join("saves")
	var invite_path := root.path_join("invite.json")
	var cfg_path := root.path_join("match_config.json")
	var port := Launcher.pick_port(8090)
	check("挑到裁判端口", port > 0, true)
	if port <= 0:
		quit(1)
		return

	var start := {
		"workId": WORK, "scenarioId": SCEN, "seed": 5301,
		"matchId": "m_fj53_full_xproc_%d" % Time.get_ticks_msec(),
		"seats": {"a": "axis", "b": "allied"},
	}
	var cfg: Dictionary = Launcher.config_for(start, port, save_dir,
		invite_path, "127.0.0.1", {"inviteRefreshSec": 1})
	check("裁判配置落盘", Launcher.write_config(cfg_path, cfg), true)
	var match_args := PackedStringArray([
		"--headless", "--path", ProjectSettings.globalize_path("res://"),
		"--script", "res://server/match_main.gd", "--",
		"--config=" + cfg_path,
	])
	var match_pid := OS.create_process(OS.get_executable_path(), match_args)
	check("裁判进程已拉起", match_pid > 0, true)
	var ready_invite := await _wait_file(invite_path, 20000)
	check("裁判写出邀请", ready_invite, true)
	if not ready_invite:
		if match_pid > 0:
			OS.kill(match_pid)
		quit(1)
		return
	var invites: Dictionary = _read_json(invite_path)
	check("邀请含两席", invites.has("a") and invites.has("b"), true)
	check("邀请写对局号", str(invites.get("matchId", "")), str(start["matchId"]))
	var invite_a := root.path_join("invite_a.txt")
	var invite_b := root.path_join("invite_b.txt")
	var fa := FileAccess.open(invite_a, FileAccess.WRITE)
	fa.store_string(str(invites.get("a", "")))
	fa.close()
	var fb := FileAccess.open(invite_b, FileAccess.WRITE)
	fb.store_string(str(invites.get("b", "")))
	fb.close()

	var out_a := root.path_join("ready_a.json")
	var out_b := root.path_join("ready_b.json")
	var final_a := root.path_join("final_a.json")
	var final_b := root.path_join("final_b.json")
	var go_a := root.path_join("go_a")
	var go_b := root.path_join("go_b")
	var done_path := root.path_join("done.json")
	var pid_a := OS.create_process(OS.get_executable_path(),
		_client_args(invite_a, "a", out_a, final_a, go_a, "fj_airflow", done_path,
			WAVE_LIMIT, true))
	var pid_b := OS.create_process(OS.get_executable_path(),
		_client_args(invite_b, "b", out_b, final_b, go_b, "fj_airflow", done_path,
			WAVE_LIMIT, true))
	check("轴心客户端进程已拉起", pid_a > 0, true)
	check("盟军客户端进程已拉起", pid_b > 0, true)

	var got_a := await _wait_file(out_a, 20000)
	var got_b := await _wait_file(out_b, 20000)
	check("轴心进程 ready 落盘", got_a, true)
	check("盟军进程 ready 落盘", got_b, true)
	var ready_a: Dictionary = _read_json(out_a)
	var ready_b: Dictionary = _read_json(out_b)
	check("轴心进程 ready", bool(ready_a.get("ok", false)), true)
	check("盟军进程 ready", bool(ready_b.get("ok", false)), true)
	check("轴心席位 a", str(ready_a.get("seat", "")), "a")
	check("盟军席位 b", str(ready_b.get("seat", "")), "b")
	check("轴心阵营 axis", str(ready_a.get("side", "")), "axis")
	check("盟军阵营 allied", str(ready_b.get("side", "")), "allied")
	check("两进程同一对局", str(ready_a.get("matchId", "")), str(ready_b.get("matchId", "")))
	check("两进程开局 seq 一致", int(ready_a.get("seq", -2)), int(ready_b.get("seq", -1)))
	var base_seq := int(ready_a.get("seq", 0))

	# 两席都 ready 后才放行；两边各自推进到空降，轴心安排并结算一单。
	var ga := FileAccess.open(go_a, FileAccess.WRITE)
	ga.store_string("go")
	ga.close()
	var gb := FileAccess.open(go_b, FileAccess.WRITE)
	gb.store_string("go")
	gb.close()
	var done_a := await _wait_file(final_a, 120000)
	var done_b := await _wait_file(final_b, 120000)
	check("轴心进程收尾", done_a, true)
	check("盟军进程收尾", done_b, true)
	var final_a_data: Dictionary = _read_json(final_a)
	var final_b_data: Dictionary = _read_json(final_b)
	check("轴心空运命令成功", bool((final_a_data.get("action", {}) as Dictionary).get("ok", false)), true)
	var lead_action: Dictionary = final_a_data.get("action", {})
	var follow_action: Dictionary = final_b_data.get("action", {})
	check("轴心安排全点数整波", int(lead_action.get("orders", 0)), 75)
	check("历史落点预排 57 单", int(lead_action.get("history", 0)), 57)
	check("普通盘面补排 18 单", int(lead_action.get("filled", 0)), 18)
	check("补排明细 18 条", (lead_action.get("details", []) as Array).size(), 18)
	check("空降波次已关闭", bool(lead_action.get("closed", false)), true)
	check("盟军防空待选已作答", int(follow_action.get("choices", 0)) >= 1, true)
	check("盟军作答类型含防空",
		int((follow_action.get("byType", {}) as Dictionary).get("aa", 0)) >= 1, true)
	check("轴心序号推进", int(final_a_data.get("seq", -1)) > base_seq, true)
	check("盟军收到同一广播序号", int(final_b_data.get("seq", -1)), int(final_a_data.get("seq", -2)))
	check("轴心仍 ready", str(final_a_data.get("status", "")), "ready")
	check("盟军仍 ready", str(final_b_data.get("status", "")), "ready")
	check("两进程回合一致",
		int(final_a_data.get("viewTurn", -1)), int(final_b_data.get("viewTurn", -2)))
	check("两进程阶段一致",
		int(final_a_data.get("viewPhase", -1)), int(final_b_data.get("viewPhase", -2)))
	check("两进程行动方一致",
		str(final_a_data.get("viewActive", "")), str(final_b_data.get("viewActive", "")))

	# 清理：客户端应已自行退出；裁判由父进程回收。
	for pid in [pid_a, pid_b]:
		if pid > 0 and OS.is_process_running(pid):
			OS.kill(pid)
	if match_pid > 0 and OS.is_process_running(match_pid):
		OS.kill(match_pid)
	var gone := await _wait_pid_gone(match_pid, 5000)
	check("裁判进程已退出", gone, true)
	print("\n%d passed, %d failed" % [passes, fails])
	quit(0 if fails == 0 else 1)