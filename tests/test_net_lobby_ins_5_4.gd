extends SceneTree

## INS 5.4 联机：真实大厅 + 两套菜单/盘面 + 空投中裁判重启热重连。
##
## 覆盖 8 步验收里此前缺的三段：
## - 两个独立 home/main 场景经大厅建房、入席、准备、开局；
## - 盟军席在真实盘面上点空投名册、点历史落点，命令走裁判；
## - 裁判重启后客机从大厅取新邀请自动回到原席/原序号，已投名册不丢。
##
## 运行：godot --headless --path . --script tests/test_net_lobby_ins_5_4.gd

const ServiceScript = preload("res://scripts/net/lobby_service.gd")
const NetScript = preload("res://scripts/net/lobby_net.gd")
const DirectMatchScript = preload("res://scripts/net/direct_match.gd")

const WORK := "it-never-snows"
const SCEN := "5.4"

var fails := 0
var passes := 0
var probe_host = null
var probe_match_id := ""
var save_dir := ""


func check(label: String, got, want) -> void:
	if got == want:
		passes += 1
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _pump(net, homes: Array) -> void:
	net.poll()
	if probe_host != null:
		probe_host.poll()
	for home in homes:
		if home == null or not is_instance_valid(home):
			continue
		var nh = home.get("net_host")
		if nh != null:
			nh.poll()
		var ng = home.get("net_guest")
		if ng != null:
			ng.poll()
		var lc = home.get("lobby_client")
		if lc != null:
			home._lobby_poll()


func _wait(net, homes: Array, cond: Callable, timeout_ms: int = 10000) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < timeout_ms:
		_pump(net, homes)
		if bool(cond.call()):
			return true
		await process_frame
	return false


func _write_invites(path: String, host, match_id: String, port: int) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify({
			"a": host.invite_text("a", "127.0.0.1"),
			"b": host.invite_text("b", "127.0.0.1"),
			"matchId": match_id, "port": port}, "  "))
		f.close()


func _click(ctrl: Control) -> void:
	var pos := ctrl.get_global_rect().get_center()
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = pos
	press.global_position = pos
	root.push_input(press, true)
	await process_frame
	var rel := InputEventMouseButton.new()
	rel.button_index = MOUSE_BUTTON_LEFT
	rel.pressed = false
	rel.position = pos
	rel.global_position = pos
	root.push_input(rel, true)
	await process_frame
	await process_frame


func _drive_setup(net, app_a, app_b) -> bool:
	for step in 16:
		_pump(net, [app_a, app_b])
		if not app_a.state.setup_active and not app_b.state.setup_active:
			return true
		var actor = null
		for app in [app_a, app_b]:
			if app.state.setup_active and str(app.state.setup_side) == str(app.local_side):
				actor = app
				break
		if actor == null:
			await process_frame
			continue
		actor._confirm_setup_side()
		for i in 180:
			_pump(net, [app_a, app_b])
			if not actor.state.setup_active or str(actor.state.setup_side) != str(actor.local_side):
				break
			await process_frame
	return false


func _run() -> void:
	var svc = ServiceScript.new()
	# 本测试用进程内 DirectHost 代替真实裁判进程；固定假 pid 让大厅租约巡检
	# 不要把正在进行的局回滚成等待室。
	svc.is_pid_alive_fn = func(_pid: int) -> bool: return true
	var net = NetScript.new()
	var started: Dictionary = net.start(svc, 0)
	check("大厅监听", bool(started.get("ok", false)), true)
	if not bool(started.get("ok", false)):
		quit(1)
		return
	var port := int(started.get("port", 0))
	var cert := str(started.get("certPem", ""))

	var a = load("res://home.tscn").instantiate()
	root.add_child(a)
	await process_frame
	a._goto("net_server")
	a.lobby_server_host = "127.0.0.1"
	a.lobby_server_port = str(port)
	a.lobby_server_cert = cert
	a.lobby_server_cn = "SCS Lobby"
	a._lobby_connect()
	check("房主连上大厅", await _wait(net, [a],
		func(): return a.lobby_client != null and a.lobby_client.opened), true)
	await _wait(net, [a], func(): return a.lobby_server_welcomed)

	a.lobby_create_work = WORK
	a.lobby_create_scenario = SCEN
	a.lobby_create_side = "german"
	a.lobby_create_name = "INS 5.4 双端"
	a.lobby_create_public = true
	a._lobby_create_room()
	check("房主建房进入等待室", await _wait(net, [a],
		func(): return not a.lobby_room_data.is_empty()), true)
	var code := str(a.lobby_room_data.get("code", ""))
	var room_id := str(a.lobby_room_data.get("roomId", ""))
	check("房号六位", code.length(), 6)
	check("房间作品 INS", str(a.lobby_room_data.get("workId", "")), WORK)
	check("房间剧本 5.4", str(a.lobby_room_data.get("scenarioId", "")), SCEN)
	check("房主执德军", str(a.lobby_room_data.get("hostSide", "")), "german")

	var b = load("res://home.tscn").instantiate()
	root.add_child(b)
	await process_frame
	b._goto("net_server")
	b.lobby_server_host = "127.0.0.1"
	b.lobby_server_port = str(port)
	b.lobby_server_cert = cert
	b.lobby_server_cn = "SCS Lobby"
	b._lobby_connect()
	check("客机连上大厅", await _wait(net, [a, b],
		func(): return b.lobby_client != null and b.lobby_client.opened), true)
	await _wait(net, [a, b], func(): return b.lobby_server_welcomed)
	b._lobby_join_code(code)
	check("客机入席等待室", await _wait(net, [a, b],
		func(): return not b.lobby_room_data.is_empty()), true)
	check("客席 b", b.lobby_match_seat, "b")
	check("客机执盟军", str(b.lobby_room_data.get("guestSide", "")), "allied")

	a._lobby_set_ready(true)
	b._lobby_set_ready(true)
	await _wait(net, [a, b], func():
		var sa: Dictionary = a.lobby_room_data.get("seats", {})
		var sb: Dictionary = b.lobby_room_data.get("seats", {})
		return bool((sa.get("a", {}) as Dictionary).get("ready", false)) \
			and bool((sa.get("b", {}) as Dictionary).get("ready", false)) \
			and bool((sb.get("a", {}) as Dictionary).get("ready", false)) \
			and bool((sb.get("b", {}) as Dictionary).get("ready", false)))
	check("双方已准备", bool((a.lobby_room_data.get("seats", {}).get("b", {}) as Dictionary).get("ready", false)), true)

	# 大厅拉起真实 DirectHost 裁判；两个菜单各自拿本席邀请进盘面。
	save_dir = "user://net_tests/lobby_ins_5_4_%d" % Time.get_ticks_msec()
	net.starter = func(start: Dictionary) -> Dictionary:
		probe_match_id = str(start.get("matchId", ""))
		var res: Dictionary = DirectMatchScript.create_host(
			str(start.get("workId", "")), str(start.get("scenarioId", "")),
			int(start.get("seed", 0)), start.get("seats", {}), 0, "a",
			save_dir, probe_match_id)
		if not bool(res.get("ok", false)):
			return res
		probe_host = res.get("host")
		var invite_path := save_dir.path_join("invites.json")
		_write_invites(invite_path, probe_host, probe_match_id, int(res.get("port", 0)))
		return {"port": int(res.get("port", 0)),
			"invites": {"a": probe_host.invite_text("a", "127.0.0.1"),
				"b": probe_host.invite_text("b", "127.0.0.1")}, "pid": 4242,
			"invitePath": invite_path}
	a._lobby_start_match()

	check("房主拿到本席邀请", await _wait(net, [a, b],
		func(): return a.net_guest != null and a.net_guest.status == "ready"), true)
	check("客机拿到本席邀请", await _wait(net, [a, b],
		func(): return b.net_guest != null and b.net_guest.status == "ready"), true)
	var app_a = a.get_node_or_null("Main")
	var app_b = b.get_node_or_null("Main")
	check("房主进入盘面", app_a != null, true)
	check("客机进入盘面", app_b != null, true)
	if app_a == null or app_b == null:
		print("\n%d passed, %d failed" % [passes, fails])
		quit(1)
		return
	check("房主本地德军", str(app_a.local_side), "german")
	check("客机本地盟军", str(app_b.local_side), "allied")
	check("双方初设走完", await _drive_setup(net, app_a, app_b), true)

	check("INS 处于空投阶段", int(app_b.state.phase), GameState.Phase.AIR_DROP)
	check("盟军客机有历史空投名册", not app_b.state.airdrop_roster().is_empty(), true)
	check("盟军客机有空投入口", app_b.air_open_button.visible or app_b.air_window.visible, true)
	if app_b.air_open_button.visible:
		app_b.air_open_button.pressed.emit()
		await process_frame
		await process_frame
	check("盟军客机空投窗打开", app_b.air_window.visible, true)
	check("德军房主看不到盟军空投名册",
		(not app_a.air_window.visible) or app_a.state.airdrop_roster().is_empty(), true)

	# 真实指针点第一枚可投算子，再点其历史落点；命令必须由裁判回执。
	# INS 的空投格不走 FJ 的 _air_cells 缓存，按 air_list 里实际生成的算子格点。
	var cells: Array = app_b.air_list.find_children("*", "PanelContainer", true, false)
	check("名册有可点算子格", not cells.is_empty(), true)
	for cell in cells:
		await _click(cell)
		if str(app_b.state.drop_selected) != "":
			break
	var uid := str(app_b.state.drop_selected)
	check("点算子后选中", uid != "", true)
	var hx := str(app_b.state.airdrop_hex_for(uid))
	var seq_before := int(b.net_guest.client.seq)
	app_b._on_drop_hex(hx)
	check("投送命令被裁判接受", await _wait(net, [a, b],
		func(): return int(b.net_guest.client.seq) > seq_before), true)
	var glider_pending := str(app_b.state.air_glider_pending.get("uid", "")) == uid
	check("客机盘面记录已投送", await _wait(net, [a, b],
		func(): return app_b.state.air_done.has(uid) \
			or str(app_b.state.air_glider_pending.get("uid", "")) == uid, 3000), true)
	if glider_pending:
		print("  本次投送进入滑翔机落点待选")
	var seq_after := int(b.net_guest.client.seq)
	var done_after: Dictionary = app_b.state.air_done.duplicate(true)
	var pending_after: Dictionary = app_b.state.air_glider_pending.duplicate(true)

	# 裁判进程崩溃并由大厅拉起新裁判：客机从大厅取新邀请自动回原席。
	probe_host.stop()
	probe_host = null
	check("客机发现断线", await _wait(net, [a, b],
		func(): return b.net_guest.status == "reconnecting" or b.net_guest.status == "error", 5000), true)
	var resumed: Dictionary = DirectMatchScript.resume_host(save_dir, probe_match_id, 0, "a")
	check("裁判从同一存档恢复", bool(resumed.get("ok", false)), true)
	if not bool(resumed.get("ok", false)):
		print("  resume error=", resumed.get("error", ""), " save=", save_dir,
			" mid=", probe_match_id)
		print("\n%d passed, %d failed" % [passes, fails])
		quit(1)
		return
	probe_host = resumed.get("host")
	var invite_path2 := save_dir.path_join("invites_restart.json")
	_write_invites(invite_path2, probe_host, probe_match_id, int(resumed.get("port", 0)))
	var restarted: Dictionary = svc.attach_restarted(room_id, probe_match_id,
		{"a": probe_host.invite_text("a", "127.0.0.1"),
		 "b": probe_host.invite_text("b", "127.0.0.1")},
		int(resumed.get("port", 0)), 4242, invite_path2)
	check("大厅换上重启后邀请", bool(restarted.get("ok", false)), true)
	check("客机自动恢复就绪", await _wait(net, [a, b],
		func(): return b.net_guest.status == "ready", 8000), true)
	check("恢复后仍为客席", str(b.net_guest.invite.get("seat", "")), "b")
	check("恢复后仍为原序号", int(b.net_guest.client.seq), seq_after)
	check("恢复后已投名册不丢", app_b.state.air_done, done_after)
	check("恢复后滑翔机待选不丢", app_b.state.air_glider_pending, pending_after)
	check("恢复后空投窗仍在", app_b.air_window.visible or app_b.state.airdrop_pending().size() > 0, true)
	check("恢复后无错误", str(b.net_guest.error), "")

	a._on_back_to_menu()
	b._on_back_to_menu()
	await process_frame
	if probe_host != null:
		probe_host.stop()
	net.stop()
	print("\n%d passed, %d failed" % [passes, fails])
	quit(0 if fails == 0 else 1)