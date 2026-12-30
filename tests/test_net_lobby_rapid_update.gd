extends SceneTree

## 等待室连续改配置回归：
##   1) 切作品后立刻选 PVE（旧 rev 被拒 REV_MISMATCH）应自动按新 rev 重放，模式不再弹回 PVP；
##   2) 先选 PVE 立刻切作品也不丢：作品落到新作品、PVE 跟到新的对手方；
##   3) 切作品时房主阵营按同阵营语义映射（soviet↔allied、axis↔german），不落到对手方。

const ServiceScript = preload("res://scripts/net/lobby_service.gd")
const NetScript = preload("res://scripts/net/lobby_net.gd")
const DifficultyScript = preload("res://scripts/ai/ai_difficulty.gd")

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _pump(home, net) -> void:
	net.poll()
	if home != null and home.lobby_client != null:
		home._lobby_poll()


func _settle(home, net, cond: Callable, frames: int = 240) -> bool:
	for i in frames:
		_pump(home, net)
		await process_frame
		if bool(cond.call()):
			return true
	return false


func _idle(home, net, frames: int = 30) -> void:
	for i in frames:
		_pump(home, net)
		await process_frame


func _emit_option(home, node_name: String, pick: String, by_label: bool = false) -> void:
	var o := home.find_child(node_name, true, false) as OptionButton
	if o == null:
		return
	var idx := -1
	for i in o.item_count:
		var meta := str(o.get_item_metadata(i))
		if (by_label and o.get_item_text(i).contains(pick)) or (not by_label and meta == pick):
			idx = i
			break
	if idx < 0:
		return
	o.select(idx)
	o.item_selected.emit(idx)


func _done_pve_work(home, work: String) -> bool:
	if str(home.lobby_room_data.get("workId", "")) != work:
		return false
	return not (home.lobby_room_data.get("aiSides", {}) as Dictionary).is_empty()


func _done_pve_diff(home, work: String, diff: String) -> bool:
	if str(home.lobby_room_data.get("workId", "")) != work:
		return false
	var ai: Dictionary = home.lobby_room_data.get("aiSides", {})
	var gs := str(home.lobby_room_data.get("guestSide", ""))
	return str(ai.get(gs, "")) == diff


func _mode_text(home) -> String:
	var m := home.find_child("WaitModeOpt", true, false) as OptionButton
	return m.get_item_text(m.selected) if m != null else ""


func _init() -> void:
	call_deferred("_run")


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
	var connected := await _settle(a, net, func(): return a.lobby_client != null and a.lobby_client.opened and a.lobby_server_welcomed)
	check("房主连接大厅", connected, true)

	a._goto("net_create")
	a.lobby_create_work = "rostov-41"
	a.lobby_create_scenario = "2.2"
	a.lobby_create_side = "soviet"
	a.lobby_create_name = "竞态测试房"
	a.lobby_create_public = true
	a._lobby_create_room()
	var ready := await _settle(a, net, func(): return not a.lobby_room_data.is_empty())
	check("建房进入等待室", ready, true)
	check("初始执苏军", str(a.lobby_room_data.get("hostSide", "")), "soviet")

	# ---- 1) 切作品后不等回包立刻选 PVE：PVE 不能因为旧 rev 被拒而弹回 PVP。
	_emit_option(a, "WaitWorkOpt", "fallschirmjaeger")
	_emit_option(a, "WaitModeOpt", "PVE", true)
	var settled1 := await _settle(a, net, func(): return _done_pve_work(a, "fallschirmjaeger"))
	await _idle(a, net, 20)
	check("切作品并立刻选 PVE 最终生效", settled1, true)
	check("最终作品为 FJ", str(a.lobby_room_data.get("workId", "")), "fallschirmjaeger")
	check("房主阵营按同阵营映射到盟军", str(a.lobby_room_data.get("hostSide", "")), "allied")
	check("对手方为德军", str(a.lobby_room_data.get("guestSide", "")), "axis")
	check("AI 在对手方德军", (a.lobby_room_data.get("aiSides", {}) as Dictionary).has("axis"), true)
	check("模式下拉保持 PVE", _mode_text(a).contains("PVE"), true)
	check("重放后状态行不是报错", a.lobby_server_status.begins_with("大厅："), false)

	# ---- 2) 已在 PVE：立刻切到 INS 并换难度（王牌），两笔都要落地。
	var target_diff := str(DifficultyScript.ORDER[DifficultyScript.ORDER.size() - 2])
	_emit_option(a, "WaitWorkOpt", "it-never-snows")
	_emit_option(a, "WaitModeOpt", target_diff)
	var settled2 := await _settle(a, net, func(): return _done_pve_diff(a, "it-never-snows", target_diff))
	await _idle(a, net, 20)
	check("切作品并立刻换 AI 难度最终生效", settled2, true)
	check("最终作品为 INS", str(a.lobby_room_data.get("workId", "")), "it-never-snows")
	check("INS 房主执盟军", str(a.lobby_room_data.get("hostSide", "")), "allied")
	check("INS 对手为德军", str(a.lobby_room_data.get("guestSide", "")), "german")
	check("难度落到新对手方德军",
		str((a.lobby_room_data.get("aiSides", {}) as Dictionary).get("german", "")), target_diff)
	check("模式下拉保持 PVE 新难度", _mode_text(a).contains("PVE"), true)

	# ---- 3) 从 INS（盟军）正常切回罗斯托夫：盟军语义映射为苏军，不翻到德军。
	_emit_option(a, "WaitWorkOpt", "rostov-41")
	var settled3 := await _settle(a, net, func(): return str(a.lobby_room_data.get("workId", "")) == "rostov-41")
	await _idle(a, net, 20)
	check("切回罗斯托夫成功", settled3, true)
	check("盟军切回罗斯托夫执苏军", str(a.lobby_room_data.get("hostSide", "")), "soviet")
	check("罗斯托夫对手为德军", str(a.lobby_room_data.get("guestSide", "")), "axis")
	check("PVE 跟到德军不弹回 PVP",
		str((a.lobby_room_data.get("aiSides", {}) as Dictionary).get("axis", "")), target_diff)
	check("模式下拉仍为 PVE", _mode_text(a).contains("PVE"), true)

	# ---- 4) 等待室开局挡因提示（PVP/PVE 各类等待状态）。
	var base_room := {"state": "waiting", "workId": "rostov-41", "scenarioId": "2.2",
		"hostSide": "soviet", "guestSide": "axis", "aiSides": {},
		"seats": {"a": {"side": "soviet", "host": true, "ready": true, "online": true}, "b": {}}}
	check("PVP 无对手提示等待加入", a._lobby_start_hint(base_room), "等待对手加入")
	var host_unready := base_room.duplicate(true)
	host_unready["seats"]["a"]["ready"] = false
	host_unready["seats"]["b"] = {"side": "axis" if "rostov" in str(base_room.get("workId", "")) else "wp", "ready": true, "online": true}
	check("房主未准备提示先准备", a._lobby_start_hint(host_unready), "准备好后才能开局")
	var guest_unready := base_room.duplicate(true)
	guest_unready["seats"]["b"] = {"side": "axis", "ready": false, "online": true}
	check("对手未准备提示等对方准备", a._lobby_start_hint(guest_unready), "等待其他玩家准备")
	var pve_ready := base_room.duplicate(true)
	pve_ready["aiSides"] = {"axis": "recruit"}
	pve_ready["seats"] = {"a": {"side": "soviet", "host": true, "ready": true, "online": true}}
	check("PVE 房主准备好可开局", a._lobby_can_start(pve_ready), true)
	var swap_room := pve_ready.duplicate(true)
	swap_room["swapProposal"] = {"hostSide": "axis", "guestSide": "soviet"}
	check("换边提议中不可开局", a._lobby_can_start(swap_room), false)
	check("换边提议挡因提示", a._lobby_start_hint(swap_room), "换边提议等待对方回应")
	var g_room := base_room.duplicate(true)
	g_room["seats"]["a"]["ready"] = false
	g_room["seats"]["b"] = {"side": "axis", "ready": true, "online": true}
	a.lobby_match_seat = "b"
	check("客席等房主准备提示", a._lobby_guest_wait_hint(g_room), "等待房主准备…")
	g_room["seats"]["b"]["ready"] = false
	check("客席未准备提示先准备", a._lobby_guest_wait_hint(g_room), "准备后等待房主开局…")

	if a.lobby_client != null and a.lobby_token != "":
		a.lobby_client.leave_room(a.lobby_token)
		await _idle(a, net, 10)
	a.queue_free()
	await process_frame
	print("\nRAPID UPDATE FAILS=", fails)
	quit(0 if fails == 0 else 1)
