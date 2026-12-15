extends SceneTree

## 好友直连的 FJ 入口：作品/剧本下拉必须列出 FJ 三剧本，阵营下拉
## 必须给出 axis/allied，创建后房主/客机席位按选择落桌。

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
	var work_opt := home.find_child("DirectWorkOpt", true, false) as OptionButton
	check("直连有作品下拉", work_opt != null, true)
	if work_opt == null:
		quit(1)
		return
	var fj_idx := -1
	for i in work_opt.item_count:
		if str(work_opt.get_item_metadata(i)) == "fallschirmjaeger":
			fj_idx = i
			break
	check("直连作品列表含 FJ", fj_idx >= 0, true)
	if fj_idx < 0:
		quit(1)
		return
	work_opt.select(fj_idx)
	work_opt.item_selected.emit(fj_idx)
	await process_frame
	var scen_opt := home.find_child("DirectScenarioOpt", true, false) as OptionButton
	check("换到 FJ 后重建剧本列表", scen_opt != null, true)
	if scen_opt == null:
		quit(1)
		return
	var ids: Array = []
	for i in scen_opt.item_count:
		ids.append(str(scen_opt.get_item_metadata(i)))
	check("FJ 直连列出 5.1", ids.has("5.1"), true)
	check("FJ 直连列出 5.2", ids.has("5.2"), true)
	check("FJ 直连列出 5.3", ids.has("5.3"), true)
	check("FJ 直连不列 5.4", ids.has("5.4"), false)
	check("FJ 默认剧本有效", str(home.selected_scenario), "5.1")

	var side_opt := home.find_child("DirectSideOpt", true, false) as OptionButton
	check("FJ 直连有阵营下拉", side_opt != null, true)
	check("FJ 阵营两项", side_opt != null and side_opt.item_count == 2, true)
	if side_opt != null:
		var axis_idx := -1
		for i in side_opt.item_count:
			if str(side_opt.get_item_metadata(i)) == "axis":
				axis_idx = i
				break
		check("FJ 阵营含 axis", axis_idx >= 0, true)
		if axis_idx >= 0:
			side_opt.select(axis_idx)
			side_opt.item_selected.emit(axis_idx)
	await process_frame
	check("直连记录房主执 axis", home.player_side, "axis")
	home.net_direct_port = 0
	home._render()
	await process_frame
	home.net_lan_host = "127.0.0.1"
	home._create_direct_host()
	check("FJ 直连建房", home.net_host != null, true)
	if home.net_host == null:
		print("  ", home.net_status)
		quit(1)
		return
	check("FJ 直连钉住 5.1", str(home.net_host.session.scenario_id), "5.1")
	check("FJ 房主席位 axis", str(home.net_host.session.seats.get("a", "")), "axis")
	check("FJ 客机席位 allied", str(home.net_host.session.seats.get("b", "")), "allied")
	check("FJ 直连实际端口", int(home.net_host.port) > 0, true)

	home.net_guest_input = home.net_invite
	home._join_direct()
	var ready := false
	for i in 300:
		home.net_host.poll()
		if home.net_guest != null:
			home.net_guest.poll()
		await process_frame
		if home.net_guest != null and home.net_guest.status == "ready" \
				and home.net_host.host.is_seat_online("b"):
			ready = true
			break
	check("FJ 客机经直连入席", ready, true)
	if home.net_guest != null:
		check("FJ 客机阵营 allied", str(home.net_guest.client.side), "allied")
	home._close_guest()
	home._close_direct()
	print("FAILS ", fails)
	quit(0 if fails == 0 else 1)