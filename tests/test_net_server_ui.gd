extends SceneTree

## M3 服务器大厅菜单：两台本机玩家连同一个大厅，建房、入席、双方准备。
## 不启裁判进程；只验证 LobbyClient 真的接到 home 的页面与按钮动作。

const ServiceScript = preload("res://scripts/net/lobby_service.gd")
const NetScript = preload("res://scripts/net/lobby_net.gd")

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _pump(home, net) -> void:
	net.poll()
	if home != null and home.lobby_client != null:
		home._lobby_poll()


func _run() -> void:
	var svc = ServiceScript.new()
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
	check("房主客户端开始连接", a.lobby_client != null, true)
	for i in 120:
		_pump(a, net)
		await process_frame
		if a.lobby_client != null and a.lobby_client.opened:
			break
	check("房主客户端已连上 TLS/WSS", bool(a.lobby_client.opened if a.lobby_client != null else false), true)
	for i in 60:
		_pump(a, net)
		await process_frame
		if a.lobby_server_welcomed:
			break
	check("房主完成 hello", a.lobby_server_welcomed, true)
	check("连接后服务器档案已保存", a.lobby_servers.size() >= 1, true)
	if a.lobby_servers.size() >= 1:
		var saved: Dictionary = a.lobby_servers[0]
		check("最近档案就是当前大厅", "%s:%d" % [str(saved.get("host", "")),
			int(saved.get("port", 0))], "127.0.0.1:%d" % port)
		a.lobby_server_host = "0.0.0.0"
		a._lobby_use_server(0)
		check("选档案恢复地址", a.lobby_server_host, "127.0.0.1")

	# 建房页只收房名/公开范围；作品、剧本、阵营统一放到等待室由房主选。
	a._goto("net_create")
	check("建房页可进入", a.page, "net_create")
	check("建房页不再放作品下拉",
		a.find_child("LobbyCreateWorkOpt", true, false) == null, true)
	check("建房页不再放剧本下拉",
		a.find_child("LobbyCreateScenarioOpt", true, false) == null, true)
	check("建房页提示进入等待室再配置",
		a.find_child("LobbyCreateInfo", true, false) != null, true)

	# 建房：先用默认作品/剧本/阵营落桌，进入等待室后再由房主改。
	a.lobby_create_work = "rostov-41"
	a.lobby_create_scenario = "2.2"
	a.lobby_create_side = "soviet"
	a.lobby_create_name = "UI 测试房"
	a.lobby_create_public = true
	a._lobby_create_room()
	var code := ""
	for i in 240:
		_pump(a, net)
		await process_frame
		if not a.lobby_room_data.is_empty():
			code = str(a.lobby_room_data.get("code", ""))
			break
	check("创建房间后进入等待室", a.page, "net_wait")
	check("房主席位 a", a.lobby_match_seat, "a")
	check("房号六位", code.length(), 6)
	check("等待室房主可选作品", a.find_child("WaitWorkOpt", true, false) != null, true)
	check("等待室房主可选剧本", a.find_child("WaitScenarioOpt", true, false) != null, true)
	check("等待室房主可选阵营", a.find_child("WaitSideOpt", true, false) != null, true)
	check("房主阵营苏军", str((a.lobby_room_data.get("seats", {}) as Dictionary).get("a", {}).get("side", "")), "soviet")

	# 客机菜单独立连接同一大厅，凭公开房号入席。
	var b = load("res://home.tscn").instantiate()
	root.add_child(b)
	await process_frame
	b._goto("net_server")
	b.lobby_server_host = "127.0.0.1"
	b.lobby_server_port = str(port)
	b.lobby_server_cert = cert
	b.lobby_server_cn = "SCS Lobby"
	b._lobby_connect()
	for i in 120:
		_pump(b, net)
		await process_frame
		if b.lobby_client != null and b.lobby_client.opened:
			break
	for i in 120:
		_pump(b, net)
		await process_frame
		if b.lobby_room_data.is_empty() and b.lobby_client != null and b.lobby_client.opened:
			b._lobby_join_code(code)
			break
	for i in 240:
		_pump(b, net)
		await process_frame
		if not b.lobby_room_data.is_empty():
			break
	check("客机凭房号入席", b.page, "net_wait")
	check("客席 b", b.lobby_match_seat, "b")
	check("客机阵营德军", str((b.lobby_room_data.get("seats", {}) as Dictionary).get("b", {}).get("side", "")), "axis")
	check("公开房房主显示复制房号入口",
		a.find_child("WaitCopyCode", true, false) != null, true)
	check("公开房房主不再显示私房复制邀请入口",
		a.find_child("WaitCopyInvite", true, false) == null, true)
	check("客机有复制房号入口",
		b.find_child("WaitCopyCode", true, false) != null, true)
	check("客机不显示复制邀请入口",
		b.find_child("WaitCopyInvite", true, false) == null, true)

	# 房主在等待室换作品：先刷新到客机入席后的 rev，再连剧本和摘要一起换。
	if a.lobby_client != null:
		a._lobby_track(a.lobby_client.room_info(code), "room")
	for i in 120:
		_pump(a, net)
		await process_frame
		if int(a.lobby_room_data.get("rev", 0)) >= 2:
			break
	var wait_work := a.find_child("WaitWorkOpt", true, false) as OptionButton
	var afb_idx := -1
	if wait_work != null:
		for i in wait_work.item_count:
			if str(wait_work.get_item_metadata(i)) == "autumn-for-barbarossa":
				afb_idx = i
				break
	check("等待室作品下拉含 AFB", afb_idx >= 0, true)
	if afb_idx >= 0:
		wait_work.select(afb_idx)
		wait_work.item_selected.emit(afb_idx)
	for i in 120:
		_pump(a, net)
		await process_frame
		if str(a.lobby_room_data.get("workId", "")) == "autumn-for-barbarossa":
			break
	check("房主换作品到 AFB", str(a.lobby_room_data.get("workId", "")), "autumn-for-barbarossa")
	check("换作品后剧本落到 5.0", str(a.lobby_room_data.get("scenarioId", "")), "5.0")
	if b.lobby_client != null:
		b._lobby_track(b.lobby_client.room_info(code), "room")
	for i in 120:
		_pump(b, net)
		await process_frame
		if str(b.lobby_room_data.get("workId", "")) == "autumn-for-barbarossa":
			break
	check("客机看到 AFB", str(b.lobby_room_data.get("workId", "")), "autumn-for-barbarossa")
	check("客机看到 5.0", str(b.lobby_room_data.get("scenarioId", "")), "5.0")

	# 换到 INS：旧阵营 soviet 不在 allied/german 中，应自动落到盟军，客机执德军。
	a._lobby_change_work("it-never-snows")
	for i in 120:
		_pump(a, net)
		await process_frame
		if str(a.lobby_room_data.get("workId", "")) == "it-never-snows":
			break
	var ins_side := a.find_child("WaitSideOpt", true, false) as OptionButton
	var has_allied := false
	if ins_side != null:
		for i in ins_side.item_count:
			if ins_side.get_item_text(i).contains("盟军"):
				has_allied = true
	check("INS 等待室阵营显示盟军", has_allied, true)
	check("INS 非法旧阵营被重置", str(a.lobby_room_data.get("hostSide", "")), "allied")
	if b.lobby_client != null:
		b._lobby_track(b.lobby_client.room_info(code), "room")
	for i in 120:
		_pump(b, net)
		await process_frame
		if str(b.lobby_room_data.get("workId", "")) == "it-never-snows":
			break
	check("客机在 INS 执德军", str(b.lobby_room_data.get("guestSide", "")), "german")

	# 换回罗斯托夫 2.2，后续换边/改剧本仍按罗斯托夫验证。
	a._lobby_change_work("rostov-41")
	for i in 120:
		_pump(a, net)
		await process_frame
		if str(a.lobby_room_data.get("workId", "")) == "rostov-41":
			break
	check("房主换回罗斯托夫", str(a.lobby_room_data.get("workId", "")), "rostov-41")
	check("换回后剧本落到 2.4", str(a.lobby_room_data.get("scenarioId", "")), "2.4")
	check("换回罗斯托夫后房主执苏（盟军同阵营映射）", str(a.lobby_room_data.get("hostSide", "")), "soviet")
	if b.lobby_client != null:
		b._lobby_track(b.lobby_client.room_info(code), "room")
	for i in 120:
		_pump(b, net)
		await process_frame
		if str(b.lobby_room_data.get("workId", "")) == "rostov-41":
			break

	# 房主在等待室换边：对手已入席，先成提议；客席同意后才真正换边并清空准备。
	if a.lobby_client != null:
		a._lobby_track(a.lobby_client.room_info(code), "room")
	for i in 120:
		_pump(a, net)
		await process_frame
		if str(a.lobby_room_data.get("hostSide", "")) == "soviet":
			break
	a._lobby_swap_sides()
	for i in 120:
		_pump(a, net)
		await process_frame
		if not (a.lobby_room_data.get("swapProposal", {}) as Dictionary).is_empty():
			break
	check("房主换边先成提议", str(a.lobby_room_data.get("hostSide", "")), "soviet")
	check("提议里房主将执德",
		str((a.lobby_room_data.get("swapProposal", {}) as Dictionary).get("hostSide", "")), "axis")
	check("房主看到取消提议按钮",
		a.find_child("WaitCancelSide", true, false) != null, true)
	a._lobby_cancel_side_proposal()
	for i in 120:
		_pump(a, net)
		await process_frame
		if (a.lobby_room_data.get("swapProposal", {}) as Dictionary).is_empty():
			break
	check("房主可取消换边提议",
		(a.lobby_room_data.get("swapProposal", {}) as Dictionary).is_empty(), true)
	check("取消后仍执苏", str(a.lobby_room_data.get("hostSide", "")), "soviet")
	a._lobby_swap_sides()
	for i in 120:
		_pump(a, net)
		await process_frame
		if not (a.lobby_room_data.get("swapProposal", {}) as Dictionary).is_empty():
			break
	check("取消后可重新提议",
		not (a.lobby_room_data.get("swapProposal", {}) as Dictionary).is_empty(), true)
	if b.lobby_client != null:
		b._lobby_track(b.lobby_client.room_info(code), "room")
	for i in 120:
		_pump(b, net)
		await process_frame
		if not (b.lobby_room_data.get("swapProposal", {}) as Dictionary).is_empty():
			break
	check("客机看到同意按钮", b.find_child("WaitSideAccept", true, false) != null, true)
	check("客机看到拒绝按钮", b.find_child("WaitSideReject", true, false) != null, true)
	b._lobby_reply_side(true)
	for i in 120:
		_pump(b, net)
		await process_frame
		if str(b.lobby_room_data.get("hostSide", "")) == "axis":
			break
	check("客机同意后房主执德", str(b.lobby_room_data.get("hostSide", "")), "axis")
	check("客机同意后客席执苏", str(b.lobby_room_data.get("guestSide", "")), "soviet")
	check("同意后提议清空",
		(b.lobby_room_data.get("swapProposal", {}) as Dictionary).is_empty(), true)
	if a.lobby_client != null:
		a._lobby_track(a.lobby_client.room_info(code), "room")
	for i in 120:
		_pump(a, net)
		await process_frame
		if str(a.lobby_room_data.get("hostSide", "")) == "axis":
			break
	check("房主看到换边结果", str(a.lobby_room_data.get("hostSide", "")), "axis")

	# 房主改剧本：走 update_room，客机刷新后看到同一剧本。
	a._lobby_change_scenario("2.1")
	for i in 120:
		_pump(a, net)
		await process_frame
		if str(a.lobby_room_data.get("scenarioId", "")) == "2.1":
			break
	check("房主改剧本后看到 2.1", str(a.lobby_room_data.get("scenarioId", "")), "2.1")
	if b.lobby_client != null:
		b._lobby_track(b.lobby_client.room_info(code), "room")
	for i in 120:
		_pump(b, net)
		await process_frame
		if str(b.lobby_room_data.get("scenarioId", "")) == "2.1":
			break
	check("客机看到剧本 2.1", str(b.lobby_room_data.get("scenarioId", "")), "2.1")
	check("改剧本后客席未准备",
		bool((b.lobby_room_data.get("seats", {}) as Dictionary).get("b", {}).get("ready", true)), false)

	# 双方准备；最新 rev 必须一致。
	a._lobby_set_ready(true)
	b._lobby_set_ready(true)
	# 无头帧不推进真实时间，等待室 1 秒轮询可能还没跑到；先显式拉一次房况，
	# 否则房主会停在只看到自己准备的那一版。
	if a.lobby_client != null:
		a._lobby_track(a.lobby_client.room_info(code), "room")
	for i in 120:
		_pump(a, net)
		_pump(b, net)
		await process_frame
		var both := bool((a.lobby_room_data.get("seats", {}) as Dictionary).get("a", {}).get("ready", false)) \
			and bool((a.lobby_room_data.get("seats", {}) as Dictionary).get("b", {}).get("ready", false)) \
			and bool((b.lobby_room_data.get("seats", {}) as Dictionary).get("a", {}).get("ready", false)) \
			and bool((b.lobby_room_data.get("seats", {}) as Dictionary).get("b", {}).get("ready", false))
		if both:
			break
		# 两个客户端各自发准备，服务端处理先后不定：首轮房况可能早于客席准备，
		# 隔几帧再补拉一次房况，避免无头快跑时房主停在旧 rev。
		if i % 20 == 19 and a.lobby_client != null:
			a._lobby_track(a.lobby_client.room_info(code), "room")
	check("房主看到双方已准备",
		bool((a.lobby_room_data.get("seats", {}) as Dictionary).get("b", {}).get("ready", false)), true)
	# 等待室每 1 秒轮询一次；无头测试帧远快于真实时间，这里显式补一次刷新。
	for i in 12:
		_pump(a, net)
		_pump(b, net)
		await process_frame
	if b.lobby_client != null:
		b._lobby_track(b.lobby_client.room_info(code), "room")
	for i in 60:
		_pump(b, net)
		await process_frame
		if bool((b.lobby_room_data.get("seats", {}) as Dictionary).get("a", {}).get("ready", false)):
			break
	print("  guest room ", JSON.stringify(b.lobby_room_data.get("seats", {})))
	check("客机看到双方已准备",
		bool((b.lobby_room_data.get("seats", {}) as Dictionary).get("a", {}).get("ready", false)), true)
	check("准备不改房号", str(b.lobby_room_data.get("code", "")), code)

	# 裁判租约失效：服务端回等待室并把两席置离线；仍在等待室的两个 Home
	# 必须在收到 room 刷新后自动 lobby_online(true)，否则房主会对着空席开局。
	var ui_started: Dictionary = svc.start_match(a.lobby_token)
	check("UI 测试房可开局", bool(ui_started.get("ok", false)), true)
	svc.attach_match(a.lobby_token, str(ui_started.get("matchId", "")),
		{"a": "SCS1:UI-A", "b": "SCS1:UI-B"}, 1, 4242)
	svc.is_pid_alive_fn = func(_pid): return false
	svc.refresh_leases()
	check("租约失效后房主离线",
		bool((svc.get_by_code(code).get("seats", {}) as Dictionary).get("a", {}).get("online", true)),
		false)
	check("租约失效后客席离线",
		bool((svc.get_by_code(code).get("seats", {}) as Dictionary).get("b", {}).get("online", true)),
		false)
	a.lobby_online_ms = 0
	b.lobby_online_ms = 0
	if a.lobby_client != null:
		a._lobby_track(a.lobby_client.room_info(code), "room")
	if b.lobby_client != null:
		b._lobby_track(b.lobby_client.room_info(code), "room")
	for i in 180:
		_pump(a, net)
		_pump(b, net)
		await process_frame
		var seats_now: Dictionary = svc.get_by_code(code).get("seats", {})
		if bool((seats_now.get("a", {}) as Dictionary).get("online", false)) \
				and bool((seats_now.get("b", {}) as Dictionary).get("online", false)):
			break
	check("租约回退后房主自动恢复在线",
		bool((svc.get_by_code(code).get("seats", {}) as Dictionary).get("a", {}).get("online", false)),
		true)
	check("租约回退后客席自动恢复在线",
		bool((svc.get_by_code(code).get("seats", {}) as Dictionary).get("b", {}).get("online", false)),
		true)

	a._lobby_disconnect()
	b._lobby_disconnect()
	net.stop()
	print("FAILS ", fails)
	quit(1 if fails > 0 else 0)
