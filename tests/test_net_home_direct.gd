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


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var home = load("res://home.tscn").instantiate()
	root.add_child(home)
	await process_frame
	home._goto("net_direct")
	check("直连页可进入", home.page, "net_direct")
	home.net_lan_host = "127.0.0.1"
	home._create_direct_host()
	check("房主创建直连", home.net_host != null, true)
	if home.net_host == null:
		print("  ", home.net_status)
		quit(1)
		return
	check("生成 SCS1 邀请", home.net_invite.begins_with("SCS1:"), true)
	home.net_guest_input = home.net_invite
	home._join_direct()
	check("客机开始加入", home.net_guest != null, true)
	if home.net_guest == null:
		print("  ", home.net_status)
		home._close_direct()
		quit(1)
		return
	var ready := false
	for i in 300:
		home.net_host.poll()
		home.net_guest.poll()
		await process_frame
		if home.net_guest.status == "ready" and home.net_host.host.is_seat_online("b"):
			ready = true
			break
	check("客机就绪且房主看到席位在线", ready, true)
	check("客机席位固定为 b", str(home.net_guest.invite.get("seat", "")), "b")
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
