extends SceneTree

## M2 盘面移动入口：房主在盘面选中一支苏军，调用 _move_selected_step()
## 会把 move 交给裁判，客机镜像收到新格。

const DirectMatchScript = preload("res://scripts/net/direct_match.gd")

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
	var made: Dictionary = DirectMatchScript.create_host("rostov-41", "2.2", 23,
		{"a": "soviet", "b": "axis"}, 0, "a", "user://net_tests", "")
	check("直连裁判启动", bool(made.get("ok", false)), true)
	if not bool(made.get("ok", false)):
		quit(1)
		return
	var host = made.get("host")
	var guest_res: Dictionary = DirectMatchScript.join_text(
		host.invite_text("b", "127.0.0.1"))
	check("客机拿到邀请", bool(guest_res.get("ok", false)), true)
	var guest = guest_res.get("guest")

	var host_app = load("res://main.tscn").instantiate()
	host_app.net_host = host
	host_app.game_mode = "NET"
	host_app.work_id = "rostov-41"
	host_app.scenario_id = "2.2"
	root.add_child(host_app)
	await process_frame
	await process_frame

	var guest_app = load("res://main.tscn").instantiate()
	guest_app.net_guest = guest
	guest_app.game_mode = "NET"
	guest_app.work_id = "rostov-41"
	guest_app.scenario_id = "2.2"
	root.add_child(guest_app)
	for i in 120:
		await process_frame
		if guest.status == "ready" and guest_app.state != null:
			break
	check("客机入席", guest.status, "ready")
	check("初始为苏军移动阶段", str(host_app.state.active_side), "soviet")
	check("初始阶段可移动", int(host_app.state.phase), GameState.Phase.MOVEMENT)

	# 找一支能走、且不参加 28.11 战斗的苏军；避免改变后续 M1 骰点场景。
	var mover := ""
	var target := ""
	for uid in host_app.state.unit_state.keys():
		if str(uid) in ["C121", "C122", "C123"]:
			continue
		if str(host_app.state.unit_side(str(uid))) != "soviet" \
				or not host_app.state.is_alive(str(uid)):
			continue
		var reach: Dictionary = host_app.state.reachable(str(uid))
		for hx in reach.keys():
			var cur := str((host_app.state.unit_state[str(uid)] as Dictionary).get("hex", ""))
			if str(hx) != cur:
				mover = str(uid)
				target = str(hx)
				break
		if mover != "":
			break
	check("找到可移动苏军", mover != "", true)
	if mover == "":
		root.remove_child(guest_app)
		root.remove_child(host_app)
		host.stop()
		quit(1)
		return

	var seq_before := int(host.session.seq)
	host_app.selected_units = [mover]
	host_app.selected_unit = ""
	host_app._move_selected_step(target)
	check("盘面 move 被裁判接受", int(host.session.seq), seq_before + 1)
	for i in 60:
		await process_frame
		var gv = guest_app.state.unit_state.get(mover, {})
		if str((gv as Dictionary).get("hex", "")) == target:
			break
	var gv2 = guest_app.state.unit_state.get(mover, {})
	check("客机镜像收到移动后的格", str((gv2 as Dictionary).get("hex", "")), target)
	check("客机序号与裁判同步", int(guest_app._net_last_seq), int(host.session.seq))

	root.remove_child(guest_app)
	root.remove_child(host_app)
	host.stop()
	print("FAILS ", fails)
	quit(1 if fails > 0 else 0)
