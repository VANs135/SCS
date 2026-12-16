extends SceneTree

## FJ 5.1 联机 UI 接线：规划、结算、盟军防空窗走裁判，不本地改状态。

const NetAirdropScript = preload("res://scripts/net/airdrop_net.gd")

var fails := 0


class FakeClient:
	var seq := 1
	var last_error := ""
	var seat := "b"
	var side := "axis"
	var view: Dictionary = {}
	var decision: Dictionary = {}

	func poll() -> void:
		pass


class FakeGuest:
	var status := "ready"
	var seat := "b"
	var client = FakeClient.new()
	var submits: Array = []

	func poll() -> void:
		pass

	func submit(kind: String, payload: Dictionary) -> Dictionary:
		submits.append({"kind": kind, "payload": payload.duplicate(true)})
		return {"ok": true}

	func answer(_kind: String, _choice: Dictionary) -> Dictionary:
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
	app.work_id = "fallschirmjaeger"
	app.scenario_id = "5.1"
	app.game_mode = "NET"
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
	st.active_side = "axis"
	st.phase = GameState.Phase.AIR_DROP
	st.turn = 3
	st.begin_phase()
	app.local_side = "axis"
	app._refresh()
	check("FJ 联机空运窗常开", app.air_window.visible, true)
	check("FJ 联机有结算按钮", app.air_plan_resolve.visible, true)
	check("FJ 联机有历史落点按钮", app.air_plan_history.visible, false)
	# 盟军席不能看到轴心的规划窗；没有防空待选时也不开防空窗。
	app.local_side = "allied"
	app._refresh()
	check("盟军看不到轴心规划窗", app.air_window.visible, false)
	check("盟军无待选不露防空窗", app.air_aa_window.visible, false)
	app.local_side = "axis"
	app._refresh()

	# 选一枚可安排的算子，点合法落点应发 air_plan。
	var uid := ""
	var hx := ""
	var choice := ""
	for raw in st.airdrop_mod.airdrop_roster():
		var candidate := str(raw)
		var choices: Dictionary = st.airdrop_mod.airdrop_choices(candidate)
		if choices.is_empty():
			continue
		for mode in choices:
			for test_hex in st.hexes:
				if bool(st.airdrop_mod.placement(candidate, str(test_hex),
						str(mode).trim_suffix("_reduced"),
						str(mode).ends_with("_reduced")).get("ok", false)):
					uid = candidate
					hx = str(test_hex)
					choice = str(mode)
					break
			if uid != "":
				break
		if uid != "":
			break
	if uid != "":
		st.drop_selected = uid
		app.air_plan_mode.clear()
		app.air_plan_mode.add_item(choice)
		app.air_plan_mode.set_item_metadata(0, choice)
		app.air_plan_mode.select(0)
		app._on_drop_hex(hx)
		var sent: Dictionary = fake.submits[-1] if not fake.submits.is_empty() else {}
		check("点落点发 air_plan", str(sent.get("kind", "")), "air_plan")
		check("air_plan 带 uid", str(sent.get("payload", {}).get("uid", "")), uid)
		check("air_plan 带 hex", str(sent.get("payload", {}).get("hex", "")), hx)
		check("air_plan 带入场方式", str(sent.get("payload", {}).get("choice", "")), choice)
		# 裁判提交成功后会清空 dropSelected；轴心本机应自动选中同一排下一枚。
		st.drop_selected = ""
		app._net_consume_air({"air": {"last": {
			"kind": "air_plan", "uid": uid, "seq": 1}}})
		check("联机安排后自动选下一枚", str(st.drop_selected) != "", true)
		check("自动选中不是原算子", str(st.drop_selected) != uid, true)

	# 结算按钮走裁判。
	if app.air_plan_resolve.visible:
		app.air_plan_resolve.pressed.emit()
		var resolved: Dictionary = fake.submits[-1]
		check("结算发 air_plan_resolve", str(resolved.get("kind", "")), "air_plan_resolve")

	# 盟军席：轴心规划窗不露出；防空待选只开防空窗。
	st.vp_ledger["airlift"]["pending"] = {
		"type": "aa", "side": "allied", "uid": str(st.airdrop_mod.airdrop_roster()[0]),
		"options": [hx], "rating": 1, "points": {hx: 0}, "title": "test"}
	var axis_view: Dictionary = NetAirdropScript.view_for(st, "axis", {})
	check("轴心视图不夹带盟军防空待选",
		(axis_view.get("ledger", {}).get("pending", {}) as Dictionary).is_empty(), true)
	var allied_view: Dictionary = NetAirdropScript.view_for(st, "allied", {})
	check("盟军视图收到防空待选",
		(allied_view.get("ledger", {}).get("pending", {}) as Dictionary).is_empty(), false)
	app.local_side = "axis"
	app._refresh()
	check("轴心看不到盟军防空窗", app.air_aa_window.visible, false)
	app.local_side = "allied"
	app._refresh()
	check("盟军看不到轴心空运窗", app.air_window.visible, false)
	check("盟军防空窗打开", app.air_aa_window.visible, true)
	app.air_aa_pass.pressed.emit()
	var aa: Dictionary = fake.submits[-1]
	check("放弃防空发 air_choice", str(aa.get("kind", "")), "air_choice")
	check("放弃防空送空选择", str(aa.get("payload", {}).get("choice", "")), "")

	# 盟军防空选炮：先在本地勾选多门并高亮，点开火整批交给裁判；
	# 不再点一张炮卡就立刻提交一门。
	var guns: Array = []
	for raw_uid in st.unit_state.keys():
		if st.is_alive(str(raw_uid)):
			guns.append(str(raw_uid))
	if guns.size() >= 2:
		var g1 := str(guns[0])
		var g2 := str(guns[1])
		st.vp_ledger["airlift"]["pending"] = {
			"type": "aaGuns", "side": "allied", "hex": hx, "options": [g1, g2],
			"guns": {g1: {"rating": 2}, g2: {"rating": 2}},
			"rating": 2, "points": {}, "title": "test"}
		app.local_side = "allied"
		app._refresh()
		check("盟军选炮窗打开", app.air_aa_window.visible, true)
		check("选炮窗有开火键", app.air_aa_fire.visible, true)
		check("选炮窗两门炮卡", app.air_aa_guns.get_child_count(), 2)
		var before_submits: int = fake.submits.size()
		if app.air_aa_guns.get_child_count() >= 2:
			(app.air_aa_guns.get_child(0) as Button).pressed.emit()
			check("点第一张炮卡只选中不提交", fake.submits.size(), before_submits)
			check("第一门已选中", app._aa_sel.has(g1), true)
			check("开火键未选满也可点", app.air_aa_fire.disabled, false)
			(app.air_aa_guns.get_child(1) as Button).pressed.emit()
			check("两门都已选中", [app._aa_sel.has(g1), app._aa_sel.has(g2)], [true, true])
			app.air_aa_fire.pressed.emit()
			var aa_multi: Dictionary = fake.submits[-1] if fake.submits.size() > before_submits else {}
			check("开火发 air_choice", str(aa_multi.get("kind", "")), "air_choice")
			check("防空多选送 choices", aa_multi.get("payload", {}).get("choices", []), [g1, g2])
			check("防空多选不带单门 choice", str(aa_multi.get("payload", {}).get("choice", "")), "")

	# 轴心的着地/地形损失：窗口列算子，点一枚发 air_choice。
	var roster: Array = st.airdrop_mod.airdrop_roster()
	var loss_units := [str(roster[0]), str(roster[1])]
	st.vp_ledger["airlift"]["pending"] = {
		"type": "terrainLoss", "side": "axis", "units": loss_units, "title": "test"}
	app.local_side = "axis"
	app._refresh()
	check("轴心地形损失窗打开", app.air_window.visible, true)
	check("地形损失列出两枚算子", app.air_list.get_child_count(), 2)
	if app.air_list.get_child_count() > 0:
		(app.air_list.get_child(0) as Button).pressed.emit()
		var loss: Dictionary = fake.submits[-1] if not fake.submits.is_empty() else {}
		check("地形损失作答发 air_choice", str(loss.get("kind", "")), "air_choice")
		check("地形损失送算子", str(loss.get("payload", {}).get("choice", "")), loss_units[0])

	app.queue_free()
	await process_frame
	await process_frame
	print("FJ NET AIRDROP UI  ", "PASS" if fails == 0 else "FAIL", "  fails=", fails)
	quit(0 if fails == 0 else 1)
