extends SceneTree

## AFB 5.0 联机初设盘面入口：房主在 app 里选好初设单位，调用盘面落位入口，
## 裁判接受后客机镜像看到新格；再走“确认初设”入口，双方退出初设。

const Direct = preload("res://scripts/net/direct_match.gd")
const GAME_SCENE = preload("res://main.tscn")

var fails := 0


func _init() -> void:
	call_deferred("_run")


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _run() -> void:
	var made: Dictionary = Direct.create_host("autumn-for-barbarossa", "5.0", 2024,
		{"a": "axis", "b": "soviet"}, 0, "a", "user://net_board_setup", "")
	check("房主开局", bool(made.get("ok", false)), true)
	if not bool(made.get("ok", false)):
		quit(1)
		return
	var host = made["host"]
	var guest_res: Dictionary = Direct.join_text(host.invite_text("b", "127.0.0.1"))
	check("客机邀请可解析", bool(guest_res.get("ok", false)), true)
	if not bool(guest_res.get("ok", false)):
		host.stop()
		quit(1)
		return
	var guest = guest_res["guest"]
	for i in 300:
		host.poll()
		guest.poll()
		await process_frame
		if guest.status == "ready" and host.host.is_seat_online("b"):
			break
	check("客机入席", guest.status, "ready")

	var host_app = GAME_SCENE.instantiate()
	host_app.net_host = host
	host_app.game_mode = "NET"
	host_app.work_id = "autumn-for-barbarossa"
	host_app.scenario_id = "5.0"
	root.add_child(host_app)
	await process_frame
	await process_frame
	check("房主盘面载入", host_app.state != null, true)
	check("房主进入初设", bool(host_app.state.setup_active), true)

	var guest_app = GAME_SCENE.instantiate()
	guest_app.net_guest = guest
	guest_app.game_mode = "NET"
	guest_app.work_id = "autumn-for-barbarossa"
	guest_app.scenario_id = "5.0"
	root.add_child(guest_app)
	for i in 120:
		await process_frame
		if guest_app.state != null:
			break
	check("客机盘面载入", guest_app.state != null, true)
	check("客机进入初设", bool(guest_app.state.setup_active), true)

	# app 的初设选择状态相当于玩家双击过 3 Pz Div 的堆叠。
	host_app.state.setup_selected = 0
	host_app.state.setup_selected_unit = "C042"
	host_app.state.setup_selected_units = ["C042"]
	var handled: bool = host_app._on_setup_hex("A.7.7")
	check("盘面落位入口接管", handled, true)
	for i in 120:
		await process_frame
		if str(guest_app.state.unit_state.get("C042", {}).get("hex", "")) == "A.7.7":
			break
	check("客机看到落位后的单位", str(guest_app.state.unit_state.get("C042", {}).get("hex", "")),
		"A.7.7")

	var rev := int(host.client.seq)
	host_app._confirm_setup_side()
	for i in 120:
		await process_frame
		if not bool(guest_app.state.setup_active) and int(host.client.seq) > rev:
			break
	check("确认初设推进序号", int(host.client.seq) > rev, true)
	check("客机退出初设", bool(guest_app.state.setup_active), false)

	host.stop()
	guest.stop()
	print("\nFAILS ", fails)
	quit(1 if fails > 0 else 0)
