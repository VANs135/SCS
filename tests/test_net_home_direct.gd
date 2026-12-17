extends SceneTree

## 好友直连准备室：从主菜单创建邀请、粘贴加入并看到客机就绪。
## 不启动盘面，只验证玩家可见的连接/邀请/席位界面真的接到了 DirectMatch。

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _has_label_text(node: Node, needle: String) -> bool:
	for raw in node.find_children("*", "Label", true, false):
		var lbl := raw as Label
		if lbl != null and lbl.text.contains(needle):
			return true
	return false


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var home = load("res://home.tscn").instantiate()
	root.add_child(home)
	await process_frame
	home._goto("net_direct")
	check("直连页可进入", home.page, "net_direct")
	var work_opt := home.find_child("DirectWorkOpt", true, false) as OptionButton
	var scen_opt := home.find_child("DirectScenarioOpt", true, false) as OptionButton
	check("直连页有作品选择", work_opt != null, true)
	check("直连页有剧本选择", scen_opt != null, true)
	var side_opt := home.find_child("DirectSideOpt", true, false) as OptionButton
	var port_edit := home.find_child("DirectPortEdit", true, false) as LineEdit
	check("直连页有阵营选择", side_opt != null, true)
	check("直连页有监听端口", port_edit != null, true)
	if work_opt != null:
		check("直连页列出可联机作品", work_opt.item_count > 0, true)
		var rostov_idx := -1
		for i in work_opt.item_count:
			if str(work_opt.get_item_metadata(i)) == "rostov-41":
				rostov_idx = i
				break
		check("作品列表含罗斯托夫", rostov_idx >= 0, true)
		if rostov_idx >= 0:
			work_opt.select(rostov_idx)
			work_opt.item_selected.emit(rostov_idx)
	await process_frame
	scen_opt = home.find_child("DirectScenarioOpt", true, false) as OptionButton
	check("换作品后重建剧本列表", scen_opt != null, true)
	if scen_opt != null:
		var pick_22 := -1
		for i in scen_opt.item_count:
			if str(scen_opt.get_item_metadata(i)) == "2.2":
				pick_22 = i
				break
		check("剧本列表含罗斯托夫2.2", pick_22 >= 0, true)
		if pick_22 >= 0:
			scen_opt.select(pick_22)
			scen_opt.item_selected.emit(pick_22)
	check("直连页记录所选剧本", home.selected_scenario, "2.2")
	side_opt = home.find_child("DirectSideOpt", true, false) as OptionButton
	check("直连阵营选择有两项", side_opt != null and side_opt.item_count >= 2, true)
	home.net_direct_port = 0
	home._render()
	await process_frame
	port_edit = home.find_child("DirectPortEdit", true, false) as LineEdit
	check("端口输入可改为自动", port_edit != null and port_edit.text == "0", true)
	home.net_lan_host = "127.0.0.1"
	home._create_direct_host()
	check("房主创建直连", home.net_host != null, true)
	# 菜单空闲时 _process 是关着的（封面加载完就关）。建房后必须自己打开，
	# 否则房主不 poll，客机握手永远推不动 —— 这就是"直连连不上"的根因。
	check("房主建房后菜单轮询已打开", home.is_processing(), true)
	if home.net_host != null:
		check("直连实际监听端口", int(home.net_host.port) > 0, true)
	if home.net_host != null:
		check("邀请钉住所选作品", str(home.net_host.session.work_id), "rostov-41")
		check("邀请钉住所选剧本", str(home.net_host.session.scenario_id), "2.2")
	if home.net_host == null:
		print("  ", home.net_status)
		quit(1)
		return
	check("生成 SCS1 邀请", home.net_invite.begins_with("SCS1:"), true)
	home.net_guest_input = home.net_invite
	home._join_direct()
	check("客机开始加入", home.net_guest != null, true)
	check("客机加入后菜单轮询已打开", home.is_processing(), true)
	if home.net_guest == null:
		print("  ", home.net_status)
		home._close_direct()
		quit(1)
		return
	var ready := false
	# 不再手动 poll：只等菜单自己 _process 驱动的握手，验证玩家真的能连上。
	for i in 300:
		await process_frame
		if home.net_guest.status == "ready" and home.net_host.host.is_seat_online("b"):
			ready = true
			break
	check("客机就绪且房主看到席位在线", ready, true)
	check("客机席位固定为 b", str(home.net_guest.invite.get("seat", "")), "b")
	# 房主先建房时对手还没来，按钮画成灰色“等待对手连接”。对手连上后必须重建，
	# 否则房主会一直以为不能点（客机有自动进入，房主没有）。
	check("房主页门槛状态变为已连接", str(home._direct_gate_shown), "host:1")
	check("房主页出现可进入盘面的按钮", _has_label_text(home, "进入联机盘面"), true)
	# 从准备室真的点“进入联机盘面”，确认菜单把 HostSeat 交给盘面。
	home._start_net_game()
	await process_frame
	await process_frame
	var main_app = home.get_node_or_null("Main")
	check("准备室启动联机盘面", main_app != null, true)
	if main_app != null:
		check("盘面模式为 NET", str(main_app.game_mode), "NET")
		check("房主盘面席位为 a", str(main_app.net_seat), "a")
	home._on_back_to_menu()
	await process_frame
	check("退出盘面回到菜单", home.get_node_or_null("Main") == null, true)
	# 客机分支：把房主引用暂时移开，菜单应把 GuestSeat 交给盘面并预载镜像。
	var saved_host = home.net_host
	home.net_host = null
	home._start_net_game()
	await process_frame
	await process_frame
	main_app = home.get_node_or_null("Main")
	check("客机准备室启动联机盘面", main_app != null, true)
	if main_app != null:
		check("客机盘面席位为 b", str(main_app.net_seat), "b")
		check("客机盘面本地方为德军", str(main_app.local_side), "axis")
	home._on_back_to_menu()
	await process_frame
	home.net_host = saved_host
	print("FAILS ", fails)
	home._close_guest()
	home._close_direct()
	quit(1 if fails > 0 else 0)
