extends SceneTree

## INS 5.4 联机 UI：历史空投走裁判、滑翔机修正走裁判、爆桥待选只给德军。

var fails := 0


class FakeClient:
	var seq := 1
	var last_error := ""
	var seat := "a"
	var side := "allied"
	var view: Dictionary = {}
	var decision: Dictionary = {}

	func poll() -> void:
		pass


class FakeGuest:
	var status := "ready"
	var seat := "a"
	var client = FakeClient.new()
	var submits: Array = []
	var answers: Array = []

	func poll() -> void:
		pass

	func submit(kind: String, payload: Dictionary) -> Dictionary:
		submits.append({"kind": kind, "payload": payload.duplicate(true)})
		return {"ok": true}

	func answer(kind: String, choice: Dictionary) -> Dictionary:
		answers.append({"kind": kind, "choice": choice.duplicate(true)})
		return {"ok": true}


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var app = load("res://main.tscn").instantiate()
	var fake = FakeGuest.new()
	app.work_id = "it-never-snows"
	app.scenario_id = "5.4"
	app.game_mode = "NET"
	app.net_seat = "a"
	app.net_guest = fake
	root.add_child(app)
	await process_frame
	await process_frame
	var st = app.state
	if st == null:
		print("SKIP  没有 state")
		quit(0)
		return
	st.setup_active = false
	st.dz_active = false
	st.active_side = "allied"
	st.phase = GameState.Phase.AIR_DROP
	app.local_side = "allied"
	app._refresh()
	check("INS 盟军有空降入口", app.air_open_button.visible or app.air_window.visible, true)
	app.air_open_button.pressed.emit()
	check("INS 空降窗打开", app.air_window.visible, true)
	check("INS 不露 FJ 规划按钮", app.air_plan_actions.visible, false)
	check("INS 不露 DZ 标定窗", app.dz_window.visible, false)

	app.local_side = "german"
	app._refresh()
	check("德军看不到盟军空降窗", app.air_window.visible, false)

	app.local_side = "allied"
	app._air_open = true
	app._refresh()
	var uid := ""
	var hx := ""
	for raw in st.airdrop_roster():
		var candidate := _roster_uid(raw)
		if not bool(st.airdrop_can_drop(candidate).get("ok", false)):
			continue
		var hex := str(st.airdrop_hex_for(candidate))
		if hex == "":
			continue
		uid = candidate
		hx = hex
		break
	check("找到可投送算子", uid != "", true)
	if uid != "":
		st.airdrop_select(uid)
		app._on_drop_hex(hx)
		var sent: Dictionary = fake.submits[-1] if not fake.submits.is_empty() else {}
		check("点落点发 air_drop", str(sent.get("kind", "")), "air_drop")
		check("air_drop 带 uid", str(sent.get("payload", {}).get("uid", "")), uid)
		# 联机回执：裁判先落盘（该枚进 air_done、名册不再列它），客户端再自动续选
		# 同一 DZ 排的下一枚；和单机“连点落点”同一口径。
		var row_before: Array = app._airdrop_row_units(uid)
		check("首枚所在排不止一枚", row_before.size() >= 2, true)
		var res: Dictionary = st.airdrop_drop(uid)
		check("裁判接受投放", bool(res.get("ok", false)), true)
		app._net_consume_air({"air": {"last": {
			"kind": "air_drop", "uid": uid, "seq": 1, "result": res}}})
		check("联机落完自动选中下一枚", str(st.drop_selected) != "", true)
		check("续选不是刚落的算子", str(st.drop_selected) != uid, true)
		check("续选在同一 DZ 排", row_before.has(str(st.drop_selected)), true)

	# 滑翔机落点修正：裁判在 pending 里发 options，客户端只发 highligt 格。
	var pend_uid := _roster_uid(st.airdrop_roster()[0]) if not st.airdrop_roster().is_empty() else "G1"
	var opt := hx if hx != "" else str(st.hexes.keys()[0])
	st.air_glider_pending = {"uid": pend_uid, "options": [opt], "hex": opt}
	app._air_open = true
	app._refresh()
	app._on_glider_adjust_hex(opt)
	var adj: Dictionary = fake.submits[-1] if not fake.submits.is_empty() else {}
	check("滑翔机点格发 air_adjust", str(adj.get("kind", "")), "air_adjust")
	check("air_adjust 带 hex", str(adj.get("payload", {}).get("hex", "")), opt)

	# 爆桥是德军待选：德军席能看到“爆破/保留”，盟军只看到等待。
	var bridge := {"id": "b1", "kind": "bridge", "owner": "german",
		"options": {"id": "A14.02", "name": "测试桥", "hex": "A14.02", "roll": [4, 6]},
		"mine": true}
	app.local_side = "german"
	app._net_show_decision(bridge)
	check("德军爆桥窗打开", app.bridge_window.visible, true)
	var texts := _button_texts(app.bridge_window)
	check("德军能爆破", texts.has("爆破"), true)
	check("德军能保留", texts.has("不爆破"), true)
	_emit_button(app.bridge_window, "不爆破")
	check("爆桥答复发裁判", str(fake.answers[-1].get("kind", "")) if not fake.answers.is_empty() else "", "bridge")
	if not fake.answers.is_empty():
		check("保留不炸桥", bool(fake.answers[-1].get("choice", {}).get("blow", true)), false)

	bridge["mine"] = false
	app.local_side = "allied"
	app._net_show_decision(bridge)
	await process_frame
	check("盟军爆桥不显示操作窗", app.bridge_window.visible, false)
	check("盟军爆桥只显示等待条", app._net_decision_panel.visible, true)
	check("盟军爆桥窗没有操作键", _button_texts(app._net_decision_body).is_empty(), true)

	app.queue_free()
	await process_frame
	await process_frame
	print("INS NET AIRDROP UI  ", "PASS" if fails == 0 else "FAIL", "  fails=", fails)
	quit(0 if fails == 0 else 1)


func _roster_uid(raw) -> String:
	if raw is Dictionary:
		return str((raw as Dictionary).get("uid", ""))
	return str(raw)


func _button_texts(node: Node) -> Array:
	var out: Array = []
	for child in node.get_children():
		if child is Button:
			out.append(str((child as Button).text))
		out.append_array(_button_texts(child))
	return out


func _emit_button(node: Node, text_value: String) -> bool:
	for child in node.get_children():
		if child is Button and str((child as Button).text) == text_value:
			(child as Button).pressed.emit()
			return true
		if _emit_button(child, text_value):
			return true
	return false