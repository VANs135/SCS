extends SceneTree

## 好友直连的 INS 入口：作品/剧本下拉列出 5.1–5.12，阵营下拉给出
## 德军/盟军，创建后房主/客机席位按选择落桌。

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
	var ins_idx := -1
	for i in work_opt.item_count:
		if str(work_opt.get_item_metadata(i)) == "it-never-snows":
			ins_idx = i
			break
	check("直连作品列表含 INS", ins_idx >= 0, true)
	if ins_idx < 0:
		quit(1)
		return
	work_opt.select(ins_idx)
	work_opt.item_selected.emit(ins_idx)
	await process_frame
	var scen_opt := home.find_child("DirectScenarioOpt", true, false) as OptionButton
	check("换到 INS 后重建剧本列表", scen_opt != null, true)
	if scen_opt == null:
		quit(1)
		return
	var ids: Array = []
	for i in scen_opt.item_count:
		ids.append(str(scen_opt.get_item_metadata(i)))
	check("INS 直连列出 5.4", ids.has("5.4"), true)
	check("INS 直连列出 5.1", ids.has("5.1"), true)
	check("INS 直连列出 5.2", ids.has("5.2"), true)
	check("INS 直连列出 5.3", ids.has("5.3"), true)
	check("INS 直连列出 5.12", ids.has("5.12"), true)
	for i in scen_opt.item_count:
		if str(scen_opt.get_item_metadata(i)) == "5.4":
			scen_opt.select(i)
			scen_opt.item_selected.emit(i)
			break
	await process_frame
	check("INS 直连记录 5.4", str(home.selected_scenario), "5.4")

	var side_opt := home.find_child("DirectSideOpt", true, false) as OptionButton
	check("INS 直连有阵营下拉", side_opt != null, true)
	check("INS 阵营两项", side_opt != null and side_opt.item_count == 2, true)
	if side_opt != null:
		var allied_idx := -1
		for i in side_opt.item_count:
			if str(side_opt.get_item_metadata(i)) == "allied":
				allied_idx = i
				break
		check("INS 阵营含 allied", allied_idx >= 0, true)
		if allied_idx >= 0:
			side_opt.select(allied_idx)
			side_opt.item_selected.emit(allied_idx)
	await process_frame
	check("直连记录房主执 allied", home.player_side, "allied")
	home.net_direct_port = 0
	home._render()
	await process_frame
	home.net_lan_host = "127.0.0.1"
	home._create_direct_host()
	check("INS 直连建房", home.net_host != null, true)
	if home.net_host == null:
		print("  ", home.net_status)
		quit(1)
		return
	check("INS 直连钉住 5.4", str(home.net_host.session.scenario_id), "5.4")
	check("INS 房主席位 allied", str(home.net_host.session.seats.get("a", "")), "allied")
	check("INS 客机席位 german", str(home.net_host.session.seats.get("b", "")), "german")
	check("INS 直连实际端口", int(home.net_host.port) > 0, true)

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
	check("INS 客机经直连入席", ready, true)
	if home.net_guest != null:
		check("INS 客机阵营 german", str(home.net_guest.client.side), "german")
	home._close_guest()
	home._close_direct()
	print("FAILS ", fails)
	quit(0 if fails == 0 else 1)