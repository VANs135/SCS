extends SceneTree

## M2 盘面接线冒烟：同一进程起房主/客机两个 app，客机用裁判 view 镜像局面；
## 房主结束一次阶段后，客机同一帧能看到同样的回合并由本席 view 驱动。
## 不跑完整 UI 点击，只验证盘面拿到的是裁判状态，不是各算各的。

const Direct = preload("res://scripts/net/direct_match.gd")
const GAME_SCENE = preload("res://main.tscn")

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
	var made: Dictionary = Direct.create_host("rostov-41", "2.2", 23,
		{"a": "soviet", "b": "axis"}, 0, "a", "user://net_board_test", "")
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
	host_app.name = "HostApp"
	host_app.net_host = host
	host_app.game_mode = "NET"
	host_app.work_id = "rostov-41"
	host_app.scenario_id = "2.2"
	root.add_child(host_app)
	await process_frame
	await process_frame
	check("房主盘面载入", host_app.state != null, true)
	check("房主固定席位", host_app.local_side, "soviet")

	var guest_app = GAME_SCENE.instantiate()
	guest_app.name = "GuestApp"
	guest_app.net_guest = guest
	guest_app.game_mode = "NET"
	guest_app.work_id = "rostov-41"
	guest_app.scenario_id = "2.2"
	root.add_child(guest_app)
	await process_frame
	await process_frame
	check("客机盘面载入", guest_app.state != null, true)
	check("客机固定席位", guest_app.local_side, "axis")
	var guest_hex := ""
	for uid in guest_app.state.unit_state:
		var hx := str(guest_app.state.unit_state[uid].get("hex", ""))
		if hx != "":
			guest_hex = hx
			break
	check("客机单位已从 view 落到盘面", guest_hex != "", true)

	var before_side := str(host_app.state.active_side)
	var before_phase := int(host_app.state.phase)
	var r: Dictionary = host.submit("end_phase", {})
	check("房主命令被裁判接受", bool(r.get("ok", false)), true)
	for i in 30:
		await process_frame
		if int(guest_app.state.phase) != before_phase \
				or str(guest_app.state.active_side) != before_side:
			break
	check("客机镜像到裁判的新阶段", int(guest_app.state.phase) != before_phase \
		or str(guest_app.state.active_side) != before_side, true)
	check("客机序号与裁判一致", int(guest.client.seq), int(guest_app._net_last_seq))

	# 推到苏军战斗阶段，由房主（苏军席）提交一次与 M1 相同的战斗；
	# 守方是客机（德军席），两端盘面都应看到这次掷骰，客机拿到待选。
	# 盘面的“结束阶段”按钮入口要真的走 _on_action → 裁判，而不是测试直接 submit。
	var seq_from_button := int(host.session.seq)
	host_app._on_action("end")
	for i in 30:
		await process_frame
		if int(host.session.seq) > seq_from_button:
			break
	check("盘面结束阶段按钮被裁判接受", int(host.session.seq), seq_from_button + 1)
	var guard := 0
	while guard < 12 and not (str(host_app.state.active_side) == "soviet" \
			and int(host_app.state.phase) == GameState.Phase.COMBAT):
		var rr: Dictionary = host.submit("end_phase", {})
		check("推进到战斗阶段 #%d" % guard, bool(rr.get("ok", false)), true)
		guard += 1
		await process_frame
		await process_frame
	check("房主到达战斗阶段", int(host_app.state.phase), GameState.Phase.COMBAT)
	var combat_res: Dictionary = {"ok": true}
	host_app._assign_target = "28.11"
	host_app._assign_ids = ["C121", "C122", "C123"]
	# 联机只提交 target/attackers，房主端本地按“已确认指派”的锁定态进入掷骰。
	host_app._set_cstage("attack")
	host_app._commit_assign()
	for i in 30:
		await process_frame
		if not host.session.combat.is_empty():
			break
	check("房主战斗命令被接受", not host.session.combat.is_empty(), true)
	for i in 60:
		await process_frame
		if guest_app._net_decision_kind == "combat_loss":
			break
	check("客机盘面收到守方待选", guest_app._net_decision_kind, "combat_loss")
	check("客机待选窗可见", guest_app.choice_card.visible, true)
	check("客机掷骰视图带战果", str(guest_app.state.unit_side("C004")), "axis")
	# 用盘面待选窗的同一入口答复：退两步、C004 吃一步损失。
	var seq_before_answer := int(guest.client.seq)
	guest_app._net_answer({"steps": 2, "units": ["C004"]})
	for i in 60:
		await process_frame
		if int(guest.client.seq) > seq_before_answer:
			break
	check("客机待选答复被裁判接受", int(guest.client.seq) > seq_before_answer, true)
	check("答复后客机错误为空", str(guest.client.last_error), "")

	root.remove_child(host_app)
	root.remove_child(guest_app)
	host_app.queue_free()
	guest_app.queue_free()
	host.stop()
	guest.stop()
	print("FAILS ", fails)
	quit(1 if fails > 0 else 0)
