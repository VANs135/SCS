extends SceneTree

## INS 联机工兵 UI：初设「指定渡口」按钮在联机下保留、点击后提交裁判命令，
## 移动阶段工兵造渡口同样只发 engineer 命令，不在客机本地改状态。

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
	# ---- 5.4 初设盟军「指定渡口」 ----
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
		print("SKIP 没有 state")
		quit(0)
		return
	app._net_last_seq = int(fake.client.seq)
	app.local_side = "allied"
	st.setup_active = true
	st.setup_side = "allied"
	st.setup_auto_side("allied")
	app._refresh()
	check("联机盟军初设显示「指定渡口」", app.setup_ferry_button.visible, true)
	check("联机「指定渡口」按钮可点", app.setup_ferry_button.disabled, false)
	app.setup_ferry_button.pressed.emit()
	await process_frame
	check("联机进入初设渡口选点", app._eng_mode, true)
	check("联机初设渡口有候选", app._eng_cands.size() > 0, true)
	var target := str(app._eng_cands[0].get("hex", "")) if app._eng_cands.size() > 0 else ""
	app._engineer_click(target)
	check("初设渡口提交 engineer 命令",
		str(fake.submits[-1].get("kind", "")) if not fake.submits.is_empty() else "",
		"engineer")
	if not fake.submits.is_empty():
		var p: Dictionary = fake.submits[-1].get("payload", {})
		check("初设渡口负载是 setup_ferry/目标格",
			[str(p.get("kind", "")), str(p.get("hex", ""))], ["setup_ferry", target])
	check("客机不本地造渡口", st.setup_engineer_ferry_placed(), false)
	check("提交后退出工兵态", app._eng_mode, false)
	app.queue_free()
	await process_frame

	# ---- 5.7 移动阶段造跨整格渡口 ----
	var app2 = load("res://main.tscn").instantiate()
	var fake2 = FakeGuest.new()
	app2.work_id = "it-never-snows"
	app2.scenario_id = "5.7"
	app2.game_mode = "NET"
	app2.net_seat = "a"
	app2.net_guest = fake2
	root.add_child(app2)
	await process_frame
	await process_frame
	var st2 = app2.state
	app2._net_last_seq = int(fake2.client.seq)
	app2.local_side = "allied"
	st2.setup_active = false
	st2.dz_active = false
	st2.active_side = "allied"
	st2.phase = GameState.Phase.MOVEMENT
	st2.begin_phase()
	st2.engineer_works.clear()
	var uid := "INS-0361"
	st2._place_unit(uid, "B.21.33", false)
	st2.unit_state[uid]["moved"] = false
	st2.unit_state[uid]["mp_spent"] = 0.0
	st2.unit_state[uid]["dg"] = false
	app2.selected_hex = "B.21.33"
	app2.selected_units = [uid]
	app2.selected_unit = uid
	app2._start_engineer("ferry")
	check("联机移动阶段进入渡口选点", app2._eng_mode, true)
	var north := {}
	for c in app2._eng_cands:
		if str(c.get("middle", "")) == "B.22.33":
			north = c
	check("联机界面有封锁格渡口候选", not north.is_empty(), true)
	app2._engineer_click("B.23.34")
	check("移动渡口提交 engineer 命令",
		str(fake2.submits[-1].get("kind", "")) if not fake2.submits.is_empty() else "",
		"engineer")
	if not fake2.submits.is_empty():
		var p2: Dictionary = fake2.submits[-1].get("payload", {})
		check("移动渡口负载", [str(p2.get("uid", "")), str(p2.get("kind", "")),
			str(p2.get("hex", ""))], [uid, "ferry", "B.23.34"])
	check("客机不本地建渡口", st2.engineer_works.size(), 0)
	app2.queue_free()
	print("NET INS ENGINEER UI  ", "PASS" if fails == 0 else "FAIL", "  fails=", fails)
	quit(0 if fails == 0 else 1)