extends SceneTree

## INS 全剧本真实大厅 + 双端盘面 UI + 裁判重启热重连验收：
## 每个剧本都走真实大厅建房/入席/准备/开局，盟军席用真实 UI 走 DZ/LZ 放置，
## 双方用真实盘面确认初设，再杀裁判并从同一存档恢复，确认客机自动回原席、
## 原序号、同一公开局面，且 DZ 标记与待选身份不丢。
##
## 运行：godot --headless --path . --script res://tests/test_net_lobby_ins_all.gd
## 可只跑部分剧本：... -- 5.1 5.4 5.8

const ServiceScript = preload("res://scripts/net/lobby_service.gd")
const NetScript = preload("res://scripts/net/lobby_net.gd")
const DirectMatchScript = preload("res://scripts/net/direct_match.gd")
const Proto = preload("res://scripts/net/protocol.gd")

const WORK := "it-never-snows"
const ALL_SCENARIOS := ["5.1", "5.2", "5.3", "5.4", "5.5", "5.6",
	"5.7", "5.8", "5.9", "5.10", "5.11", "5.12"]

var fails := 0
var passes := 0
var probe_host = null
var probe_match_id := ""
var save_dir := ""
var net = null
var homes: Array = []


func check(label: String, got, want) -> void:
	if got == want:
		passes += 1
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _pump() -> void:
	if net != null:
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


func _wait(cond: Callable, timeout_ms: int = 10000) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < timeout_ms:
		_pump()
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


func _pub_digest(view: Dictionary) -> String:
	var d: Dictionary = view.duplicate(true)
	for k in ["seat", "side", "decision", "air"]:
		d.erase(k)
	return Proto.digest(d)


func _decision_key(d: Dictionary) -> String:
	if d.is_empty():
		return ""
	return "%s|%s|%s|%d" % [str(d.get("id", "")), str(d.get("kind", "")),
		str(d.get("owner", "")), int(d.get("seq", -1))]


func _marker_hexes(state) -> Dictionary:
	var out := {}
	if state == null:
		return out
	for raw in state.dz_markers:
		var m: Dictionary = raw
		out[str(m.get("id", ""))] = str(m.get("hex", ""))
	return out


func _drive_setup(app_a, app_b) -> bool:
	for step in 24:
		_pump()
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
		# 5.4/5.7 初设要先按「指定渡口」给工兵挑一处渡口，否则确认会被拦。
		var ferry_spec: Dictionary = actor.state.setup_engineer_ferry()
		if not ferry_spec.is_empty() \
				and str(ferry_spec.get("side", "")) == str(actor.state.setup_side) \
				and not actor.state.setup_engineer_ferry_placed():
			actor._start_setup_ferry()
			if actor._eng_cands.size() > 0:
				actor._engineer_click(str((actor._eng_cands[0] as Dictionary).get("hex", "")))
			for i in 180:
				_pump()
				if actor.state.setup_engineer_ferry_placed():
					break
				await process_frame
			await process_frame
			continue
		var side_before := str(actor.state.setup_side)
		actor._confirm_setup_side()
		for i in 180:
			_pump()
			if not actor.state.setup_active or str(actor.state.setup_side) != side_before:
				break
			await process_frame
	return not app_a.state.setup_active and not app_b.state.setup_active


func _run() -> void:
	var wanted: Array = []
	for arg in OS.get_cmdline_user_args():
		if ALL_SCENARIOS.has(str(arg)):
			wanted.append(str(arg))
	if wanted.is_empty():
		wanted = ALL_SCENARIOS
	for sid in wanted:
		print("\n=== INS %s 大厅双端 UI + 热重连 ===" % str(sid))
		var ok: bool = await _run_scenario(str(sid))
		check("INS %s 验收流程完成" % str(sid), ok, true)
	print("\n%d passed, %d failed" % [passes, fails])
	quit(0 if fails == 0 else 1)


func _run_scenario(sid: String) -> bool:
	var seed_value := 5000 + int(sid.replace(".", ""))
	var svc = ServiceScript.new()
	svc.is_pid_alive_fn = func(_pid: int) -> bool: return true
	net = NetScript.new()
	var started: Dictionary = net.start(svc, 0)
	check("INS %s 大厅监听" % sid, bool(started.get("ok", false)), true)
	if not bool(started.get("ok", false)):
		return false
	var port := int(started.get("port", 0))
	var cert := str(started.get("certPem", ""))

	var a = load("res://home.tscn").instantiate()
	root.add_child(a)
	homes.append(a)
	await process_frame
	a._goto("net_server")
	a.lobby_server_host = "127.0.0.1"
	a.lobby_server_port = str(port)
	a.lobby_server_cert = cert
	a.lobby_server_cn = "SCS Lobby"
	a._lobby_connect()
	check("INS %s 房主连上大厅" % sid, await _wait(
		func(): return a.lobby_client != null and a.lobby_client.opened), true)
	await _wait(func(): return a.lobby_server_welcomed)

	a.lobby_create_work = WORK
	a.lobby_create_scenario = sid
	a.lobby_create_side = "allied"
	a.lobby_create_name = "INS %s 双端" % sid
	a.lobby_create_public = true
	a._lobby_create_room()
	check("INS %s 房主建房等入房" % sid, await _wait(
		func(): return not a.lobby_room_data.is_empty()), true)
	if a.lobby_room_data.is_empty():
		await _cleanup_homes([a])
		net.stop()
		return false
	var code := str(a.lobby_room_data.get("code", ""))
	var room_id := str(a.lobby_room_data.get("roomId", ""))
	check("INS %s 房号六位" % sid, code.length(), 6)
	check("INS %s 房间作品" % sid, str(a.lobby_room_data.get("workId", "")), WORK)
	check("INS %s 房间剧本" % sid, str(a.lobby_room_data.get("scenarioId", "")), sid)

	var b = load("res://home.tscn").instantiate()
	root.add_child(b)
	homes.append(b)
	await process_frame
	b._goto("net_server")
	b.lobby_server_host = "127.0.0.1"
	b.lobby_server_port = str(port)
	b.lobby_server_cert = cert
	b.lobby_server_cn = "SCS Lobby"
	b._lobby_connect()
	check("INS %s 客机连上大厅" % sid, await _wait(
		func(): return b.lobby_client != null and b.lobby_client.opened), true)
	await _wait(func(): return b.lobby_server_welcomed)
	b._lobby_join_code(code)
	check("INS %s 客机入席等待室" % sid, await _wait(
		func(): return not b.lobby_room_data.is_empty()), true)
	check("INS %s 客席 b" % sid, b.lobby_match_seat, "b")
	check("INS %s 客机执德军" % sid, str(b.lobby_room_data.get("guestSide", "")), "german")

	a._lobby_set_ready(true)
	b._lobby_set_ready(true)
	await _wait(func():
		var sa: Dictionary = a.lobby_room_data.get("seats", {})
		var sb: Dictionary = b.lobby_room_data.get("seats", {})
		return bool((sa.get("a", {}) as Dictionary).get("ready", false)) \
			and bool((sa.get("b", {}) as Dictionary).get("ready", false)) \
			and bool((sb.get("a", {}) as Dictionary).get("ready", false)) \
			and bool((sb.get("b", {}) as Dictionary).get("ready", false)))
	check("INS %s 双方已准备" % sid, bool(
		(a.lobby_room_data.get("seats", {}).get("b", {}) as Dictionary).get("ready", false)), true)

	save_dir = "user://net_tests/lobby_ins_all_%s_%d" % [sid, Time.get_ticks_msec()]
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

	check("INS %s 房主拿到邀请" % sid, await _wait(
		func(): return a.net_guest != null and a.net_guest.status == "ready"), true)
	check("INS %s 客机拿到邀请" % sid, await _wait(
		func(): return b.net_guest != null and b.net_guest.status == "ready"), true)
	var app_a = a.get_node_or_null("Main")
	var app_b = b.get_node_or_null("Main")
	check("INS %s 房主进入盘面" % sid, app_a != null, true)
	check("INS %s 客机进入盘面" % sid, app_b != null, true)
	if app_a == null or app_b == null:
		await _cleanup_homes([a, b])
		net.stop()
		return false
	check("INS %s 房主本地盟军" % sid, str(app_a.local_side), "allied")
	check("INS %s 客机本地德军" % sid, str(app_b.local_side), "german")
	check("INS %s 双端 ViewMirror 就绪" % sid, await _wait(
		func(): return app_a.state != null and app_b.state != null \
			and int(a.net_guest.client.seq) >= 0 and int(b.net_guest.client.seq) >= 0), true)

	# DZ/LZ 放置只由盟军房主在真实放置窗操作；德军客机看不到窗，点格也不被吞。
	var had_dz := bool(app_a.state.dz_active)
	if had_dz:
		check("INS %s 盟军出现放置窗" % sid, await _wait(
			func(): return app_a.dz_window.visible), true)
		check("INS %s 德军看不到放置窗" % sid, app_b.dz_window.visible, false)
		var any_hx := str(app_a.state.dz_markers[0].get("historicalHex", ""))
		check("INS %s 德军点格不被放置窗吞" % sid, app_b._on_dz_hex(any_hx), false)
		var seq0 := int(a.net_guest.client.seq)
		var st = app_a.state
		if str(st.dz_alt_marker) != "":
			var rows: Array = app_a.dz_list.get_children()
			check("INS %s 二选一列出两格" % sid, rows.size(), 2)
			var alt_hx := str((st.dz_alt_options as Array)[1])
			rows[1].pressed.emit()
			check("INS %s 点高亮格后自动确认" % sid, await _wait(
				func(): return int(a.net_guest.client.seq) > seq0 and not app_a.state.dz_active), true)
			check("INS %s 波兰旅落到所选格" % sid, str(
				app_a.state.dz_marker("POL").get("hex", "")), alt_hx)
		elif str(st.dz_mode) == "choice":
			var rows2: Array = app_a.dz_list.get_children()
			check("INS %s 方案二选一" % sid, rows2.size(), 2)
			rows2[1].pressed.emit()
			# 5.9 的历史方案仍保留波兰旅两格二选一：选完历史方案后放置窗会切到高亮格。
			check("INS %s 选历史方案生效" % sid, await _wait(
				func(): return int(a.net_guest.client.seq) > seq0 \
					and (not app_a.state.dz_active or str(app_a.state.dz_alt_marker) != "")), true)
			if app_a.state.dz_active and str(app_a.state.dz_alt_marker) != "":
				check("INS %s 历史方案切到波兰旅二选一" % sid, await _wait(
					func(): return app_a.dz_window.visible \
						and app_a.dz_list.get_child_count() == 2), true)
				var pol_rows: Array = app_a.dz_list.get_children()
				pol_rows[1].pressed.emit()
				check("INS %s 选波兰旅格后收口" % sid, await _wait(
					func(): return not app_a.state.dz_active), true)
			check("INS %s 历史方案收口" % sid, bool(app_a.state.dz_active), false)
			check("INS %s 历史方案免空投点" % sid, bool(app_a.state.air_no_points), true)
		else:
			check("INS %s 5.1 自由放置 12 枚" % sid, app_a.state.dz_markers.size(), 12)
			app_a.dz_hist_button.pressed.emit()
			check("INS %s 历史格铺满" % sid, await _wait(
				func(): return app_a.state.dz_placed_count() == app_a.state.dz_markers.size()), true)
			check("INS %s 铺满后可确认" % sid, app_a.dz_ok_button.disabled, false)
			app_a.dz_ok_button.pressed.emit()
			check("INS %s 确认后离开放置步" % sid, await _wait(
				func(): return int(a.net_guest.client.seq) > seq0 and not app_a.state.dz_active), true)
		check("INS %s 德军全程看不到放置窗" % sid, app_b.dz_window.visible, false)
	else:
		check("INS %s 无 DZ 窗" % sid, app_a.dz_window.visible, false)

	check("INS %s 双端初设确认完成" % sid, await _drive_setup(app_a, app_b), true)
	await _wait(func():
		return not app_a.state.setup_active and not app_b.state.setup_active \
			and int(a.net_guest.client.seq) == int(b.net_guest.client.seq), 8000)
	check("INS %s 双端初设结束" % sid,
		(not app_a.state.setup_active) and (not app_b.state.setup_active), true)
	check("INS %s 双端序号同步" % sid,
		int(a.net_guest.client.seq), int(b.net_guest.client.seq))
	check("INS %s 双端回合一致" % sid,
		int(app_a.state.turn), int(app_b.state.turn))
	check("INS %s 双端阶段一致" % sid,
		int(app_a.state.phase), int(app_b.state.phase))
	check("INS %s 双端行动方一致" % sid,
		str(app_a.state.active_side), str(app_b.state.active_side))
	check("INS %s 双端公开视图一致" % sid,
		_pub_digest(a.net_guest.client.view), _pub_digest(b.net_guest.client.view))

	var seq_keep := int(a.net_guest.client.seq)
	var dz_keep := _marker_hexes(app_a.state)
	var dec_keep := _decision_key(a.net_guest.client.decision)
	var dec_keep_b := _decision_key(b.net_guest.client.decision)
	check("INS %s 双端待选一致" % sid, dec_keep, dec_keep_b)

	# 杀裁判并同存档恢复：大厅换邀请，两端自动回原席/原序号。
	probe_host.stop()
	probe_host = null
	check("INS %s 断线被客机发现" % sid, await _wait(
		func(): return b.net_guest.status == "reconnecting" or b.net_guest.status == "error", 5000), true)
	check("INS %s 房主也发现断线" % sid, await _wait(
		func(): return a.net_guest.status == "reconnecting" or a.net_guest.status == "error", 5000), true)
	var resumed: Dictionary = DirectMatchScript.resume_host(save_dir, probe_match_id, 0, "a")
	check("INS %s 裁判从同存档恢复" % sid, bool(resumed.get("ok", false)), true)
	if not bool(resumed.get("ok", false)):
		print("  resume error=", resumed.get("error", ""), " save=", save_dir)
		await _cleanup_homes([a, b])
		net.stop()
		return false
	probe_host = resumed.get("host")
	var invite_path2 := save_dir.path_join("invites_restart.json")
	_write_invites(invite_path2, probe_host, probe_match_id, int(resumed.get("port", 0)))
	var restarted: Dictionary = svc.attach_restarted(room_id, probe_match_id,
		{"a": probe_host.invite_text("a", "127.0.0.1"),
		 "b": probe_host.invite_text("b", "127.0.0.1")},
		int(resumed.get("port", 0)), 4242, invite_path2)
	check("INS %s 大厅换上重启邀请" % sid, bool(restarted.get("ok", false)), true)
	check("INS %s 客机自动恢复就绪" % sid, await _wait(
		func(): return b.net_guest.status == "ready", 10000), true)
	check("INS %s 房主自动恢复就绪" % sid, await _wait(
		func(): return a.net_guest.status == "ready", 10000), true)
	# 盘面节点在自己的 _process 里消费 welcome / committed；让两帧再断言界面状态。
	for i in 3:
		_pump()
		await process_frame
	check("INS %s 客机仍为客席" % sid, str(b.net_guest.invite.get("seat", "")), "b")
	check("INS %s 客机序号不丢" % sid, int(b.net_guest.client.seq), seq_keep)
	check("INS %s 房主序号不丢" % sid, int(a.net_guest.client.seq), seq_keep)
	check("INS %s 恢复后公开视图一致" % sid,
		_pub_digest(a.net_guest.client.view), _pub_digest(b.net_guest.client.view))
	check("INS %s 恢复后 DZ 落格不丢" % sid, _marker_hexes(app_a.state), dz_keep)
	check("INS %s 恢复后待选不丢（盟军）" % sid,
		_decision_key(a.net_guest.client.decision), dec_keep)
	check("INS %s 恢复后待选不丢（德军）" % sid,
		_decision_key(b.net_guest.client.decision), dec_keep_b)
	if had_dz:
		check("INS %s 恢复后德军仍看不到放置窗" % sid, app_b.dz_window.visible, false)

	if dec_keep == "":
		# 没有待选时用真实“结束阶段”按钮再推一步，确认热重连后能继续下命令。
		var active_side := str(app_a.state.active_side)
		var actor = app_a if active_side == "allied" else app_b
		if actor.end_button.visible and not actor.end_button.disabled:
			var seq_before := int(actor.net_guest.client.seq)
			actor.end_button.pressed.emit()
			check("INS %s 恢复后可继续结束阶段" % sid, await _wait(
				func(): return int(actor.net_guest.client.seq) > seq_before, 6000), true)
			check("INS %s 恢复后双端仍同步" % sid,
				int(a.net_guest.client.seq), int(b.net_guest.client.seq))
			check("INS %s 恢复后公开视图仍一致" % sid,
				_pub_digest(a.net_guest.client.view), _pub_digest(b.net_guest.client.view))
	else:
		# 有增援/超堆叠等待选时，归属方应当看见待选窗。
		var owner := str(a.net_guest.client.decision.get("owner", ""))
		var owner_app = app_a if owner == "allied" else app_b
		check("INS %s 恢复后归属方待选窗可见" % sid, await _wait(
			func(): return owner_app._net_decision_panel.visible or owner_app.choice_card.visible, 3000), true)

	await _cleanup_homes([a, b])
	if probe_host != null:
		probe_host.stop()
		probe_host = null
	net.stop()
	await process_frame
	await process_frame
	return true


func _cleanup_homes(list: Array) -> void:
	for home in list:
		if home != null and is_instance_valid(home):
			home._on_back_to_menu()
	for i in 3:
		_pump()
		await process_frame
	for home in list:
		if home != null and is_instance_valid(home):
			home.queue_free()
	for i in 3:
		await process_frame
	homes.clear()