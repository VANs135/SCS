extends SceneTree

## FJ 5.2/5.3 联机空运 UI 的剧本专属分支：
## 5.2 条件空运单位、5.3 体育场/村庄特殊伞降都必须能经轴心席位点出去，
## 且盟军席位不能看到轴心的空运窗。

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


func _make_app(scenario: String) -> Dictionary:
	var app = load("res://main.tscn").instantiate()
	var fake = FakeGuest.new()
	app.work_id = "fallschirmjaeger"
	app.scenario_id = scenario
	app.game_mode = "NET"
	app.net_guest = fake
	root.add_child(app)
	await process_frame
	await process_frame
	var st = app.state
	if st == null:
		return {}
	st.setup_active = false
	st.active_side = "axis"
	st.phase = GameState.Phase.AIR_DROP
	st.turn = 1
	st.begin_phase()
	app.local_side = "axis"
	app._refresh()
	return {"app": app, "st": st, "fake": fake}


func _find_special(st: GameState, kind: String) -> Dictionary:
	var planner = st.airdrop_mod
	for raw_uid in planner.airdrop_roster():
		var uid := str(raw_uid)
		for raw_hex in st.hexes:
			var hx := str(raw_hex)
			var placed: Dictionary = planner.placement(uid, hx, "paradrop")
			if bool(placed.get("ok", false)) and str(placed.get("special", "")) == kind:
				return {"uid": uid, "hex": hx}
	return {}


func _send(app, st, fake, uid: String, hx: String, mode: String) -> Dictionary:
	st.drop_selected = uid
	app.air_plan_mode.clear()
	app.air_plan_mode.add_item(mode)
	app.air_plan_mode.set_item_metadata(0, mode)
	app.air_plan_mode.select(0)
	app._on_drop_hex(hx)
	return fake.submits[-1] if not fake.submits.is_empty() else {}


func _run() -> void:
	var a: Dictionary = await _make_app("5.3")
	check("5.3 盘面已载入", not a.is_empty(), true)
	if a.is_empty():
		quit(1)
		return
	var st: GameState = a.st
	var app = a.app
	var fake: FakeGuest = a.fake
	check("5.3 轴心空运窗打开", app.air_window.visible, true)

	var stadium: Dictionary = _find_special(st, "stadium")
	check("5.3 找到体育场特殊伞降点", not stadium.is_empty(), true)
	if not stadium.is_empty():
		var sent: Dictionary = _send(app, st, fake, str(stadium.uid), str(stadium.hex), "paradrop")
		check("5.3 体育场伞降发 air_plan", str(sent.get("kind", "")), "air_plan")
		check("5.3 体育场伞降带落点", str(sent.get("payload", {}).get("hex", "")),
			str(stadium.hex))
		check("5.3 体育场伞降带方式",
			str(sent.get("payload", {}).get("choice", "")), "paradrop")

	var village: Dictionary = _find_special(st, "village")
	check("5.3 找到村庄特殊伞降点", not village.is_empty(), true)
	if not village.is_empty():
		var sent_v: Dictionary = _send(app, st, fake, str(village.uid), str(village.hex), "paradrop")
		check("5.3 村庄伞降发 air_plan", str(sent_v.get("kind", "")), "air_plan")
		check("5.3 村庄伞降带落点", str(sent_v.get("payload", {}).get("hex", "")),
			str(village.hex))

	var sea: Dictionary = {}
	for raw_uid in st.airdrop_mod.airdrop_roster():
		var uid := str(raw_uid)
		if not st.airdrop_mod.airdrop_choices(uid).has("seaplane"):
			continue
		for raw_hex in st.hexes:
			var hx := str(raw_hex)
			if bool(st.airdrop_mod.placement(uid, hx, "seaplane").get("ok", false)):
				sea = {"uid": uid, "hex": hx}
				break
		if not sea.is_empty():
			break
	check("5.3 找到水上飞机落点", not sea.is_empty(), true)
	if not sea.is_empty():
		var sent_s: Dictionary = _send(app, st, fake, str(sea.uid), str(sea.hex), "seaplane")
		check("5.3 水上飞机发 air_plan", str(sent_s.get("kind", "")), "air_plan")
		check("5.3 水上飞机带落点", str(sent_s.get("payload", {}).get("hex", "")),
			str(sea.hex))
		check("5.3 水上飞机带方式",
			str(sent_s.get("payload", {}).get("choice", "")), "seaplane")

	app.local_side = "allied"
	app._refresh()
	check("5.3 盟军看不到轴心空运窗", app.air_window.visible, false)
	app.queue_free()
	await process_frame
	await process_frame

	var b: Dictionary = await _make_app("5.2")
	check("5.2 盘面已载入", not b.is_empty(), true)
	if b.is_empty():
		quit(1)
		return
	var st2: GameState = b.st
	var app2 = b.app
	var fake2: FakeGuest = b.fake
	# 条件空运的前提由作品规则解锁；这里直接标记已解锁，只验证 UI 把
	# 条件单位送进 air_plan，不绕过裁判的 placement 校验。
	st2.vp_ledger["airlift"]["conditionalUnlocked"] = true
	app2._refresh()
	var cond_uid := ""
	var cond_ids := {}
	for entry in st2.airdrop_mod.scenario.get("conditionalAirLanding", {}).get("units", []):
		cond_ids[str(entry.get("unitId", ""))] = true
	for raw in st2.airdrop_mod.airdrop_roster():
		if cond_ids.has(str(raw)):
			var choices: Dictionary = st2.airdrop_mod.airdrop_choices(str(raw))
			if choices.has("air_landing"):
				cond_uid = str(raw)
				break
	check("5.2 条件空运单位进入名册", cond_uid != "", true)
	if cond_uid != "":
		var sent_c: Dictionary = _send(app2, st2, fake2, cond_uid, "49.16", "air_landing")
		check("5.2 条件空运发 air_plan", str(sent_c.get("kind", "")), "air_plan")
		check("5.2 条件空运带机场", str(sent_c.get("payload", {}).get("hex", "")), "49.16")
		check("5.2 条件空运带方式",
			str(sent_c.get("payload", {}).get("choice", "")), "air_landing")
	app2.local_side = "allied"
	app2._refresh()
	check("5.2 盟军看不到轴心空运窗", app2.air_window.visible, false)
	app2.queue_free()
	await process_frame
	await process_frame

	print("FJ 5.2/5.3 SPECIAL UI  ", "PASS" if fails == 0 else "FAIL", "  fails=", fails)
	quit(0 if fails == 0 else 1)