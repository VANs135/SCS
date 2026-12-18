extends SceneTree

## FJ 5.1 全点数人工 UI 链路：真实 main.tscn + MatchSession。
## 每次点盘面发 air_plan，排满 24 点后点结算，再逐项处理本方待选。

const SessionScript = preload("res://scripts/net/match_session.gd")
const Proto = preload("res://scripts/net/protocol.gd")
const WORK := "fallschirmjaeger"
const SCEN := "5.3"

var passes := 0
var fails := 0


class FakeClient:
	var seq := 0
	var last_error := ""
	var seat := "a"
	var side := "axis"
	var view: Dictionary = {}
	var decision: Dictionary = {}

	func poll() -> void:
		pass


class FakeGuest:
	var status := "ready"
	var client = FakeClient.new()
	var session = null
	var submits: Array = []

	func poll() -> void:
		pass

	func submit(kind: String, payload: Dictionary) -> Dictionary:
		return _send("a", kind, payload)

	func submit_as(side: String, kind: String, payload: Dictionary) -> Dictionary:
		return _send("b" if side != "axis" else "a", kind, payload)

	func _send(seat: String, kind: String, payload: Dictionary) -> Dictionary:
		var r: Dictionary = session.submit(Proto.make_command(
			seat, Proto.new_command_id(), session.seq, kind, payload))
		submits.append({"kind": kind, "payload": payload.duplicate(true),
			"ok": bool(r.get("ok", false))})
		if bool(r.get("ok", false)):
			client.seq = int(session.seq)
		return r

	func answer(_kind: String, _choice: Dictionary) -> Dictionary:
		return {"ok": true}


func check(label: String, got, want) -> void:
	if got == want:
		passes += 1
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _find_order(st) -> Dictionary:
	var c = st.airdrop_mod
	var planned: Dictionary = c.controls().get("planned", {})
	for raw in c.airdrop_roster():
		var uid := str(raw)
		if planned.has(uid):
			continue
		for mode in c.airdrop_choices(uid):
			for raw_hex in st.hexes:
				var hx := str(raw_hex)
				var placed: Dictionary = c.placement(uid, hx,
					str(mode).trim_suffix("_reduced"), str(mode).ends_with("_reduced"))
				if bool(placed.get("ok", false)):
					return {"uid": uid, "hex": hx, "choice": str(mode)}
	return {}


func _pick(pending: Dictionary) -> String:
	if str(pending.get("type", "")) == "terrainLoss":
		var units: Array = pending.get("units", [])
		return str(units[0]) if not units.is_empty() else ""
	var options: Array = pending.get("options", [])
	return str(options[0]) if not options.is_empty() else ""


func _run() -> void:
	var app = load("res://main.tscn").instantiate()
	var fake = FakeGuest.new()
	app.work_id = WORK
	app.scenario_id = SCEN
	app.game_mode = "NET"
	app.net_guest = fake
	root.add_child(app)
	await process_frame
	await process_frame
	var st = app.state
	check("盘面载入 FJ 5.3", st != null, true)
	if st == null:
		quit(1)
		return
	st.setup_active = false
	st.active_side = "axis"
	st.phase = GameState.Phase.AIR_DROP
	st.turn = 1
	st.set_seed(5301)
	st.begin_phase()
	var s = SessionScript.new()
	var started: Dictionary = s.setup_new(st, {"a": "axis", "b": "allied"},
		null, WORK, SCEN)
	check("裁判会话建立", bool(started.get("ok", false)), true)
	fake.session = s
	fake.client.seq = int(s.seq)
	app.local_side = "axis"
	app._refresh()
	check("空运规划窗打开", app.air_window.visible, true)
	check("历史落点按钮可见", app.air_plan_history.visible, true)
	if app.air_plan_history.visible:
		app.air_plan_history.pressed.emit()
		await process_frame

	var c = st.airdrop_mod
	var initial := int(c._ledger().get("remaining", 0))
	check("初始 Ju-52 点数", initial, 72)
	var planned := (c.controls().get("planned", {}) as Dictionary).size()
	check("历史落点已预排", planned > 0, true)
	while int(c.airdrop_available_points("airDrop")) > 0 and planned < 90:
		var order := _find_order(st)
		if order.is_empty():
			break
		st.drop_selected = str(order["uid"])
		app.air_plan_mode.clear()
		app.air_plan_mode.add_item(str(order["choice"]))
		app.air_plan_mode.set_item_metadata(0, str(order["choice"]))
		app.air_plan_mode.select(0)
		var before := int(s.seq)
		app._on_drop_hex(str(order["hex"]))
		if int(s.seq) <= before:
			check("安排 %d 被裁判接受" % (planned + 1), false, true)
			break
		planned += 1
	check("排单覆盖全点数", planned >= initial, true)
	check("点数排空", int(c.airdrop_available_points("airDrop")), 0)

	var before_resolve := int(s.seq)
	app.air_plan_resolve.pressed.emit()
	check("结算被裁判接受", int(s.seq) > before_resolve, true)

	var answered := 0
	for _i in range(200):
		var pending: Dictionary = c.controls().get("pending", {})
		if pending.is_empty():
			if str(c._ledger().get("stage", "")) == "closed":
				break
			await process_frame
			continue
		var owner := str(pending.get("side", "axis"))
		var before := int(s.seq)
		if owner == "axis" and str(pending.get("type", "")) == "scatter":
			app.air_plan_pass.pressed.emit()
		elif owner == "axis" and str(pending.get("type", "")) == "terrainLoss":
			if app.air_list.get_child_count() == 0:
				break
			(app.air_list.get_child(0) as Button).pressed.emit()
		else:
			var payload := {"choice": _pick(pending)}
			# 防空与本地一致：先点格，再在炮卡窗里整批开火。
			if str(pending.get("type", "")) == "aaGuns":
				payload = {"choice": "", "choices": pending.get("options", [])}
			fake.submit_as("allied" if owner != "axis" else "axis",
				"air_choice", payload)
			app._refresh()
		if int(s.seq) <= before:
			check("待选 %d 被裁判接受" % (answered + 1), false, true)
			break
		answered += 1
	check("波次关闭", str(c._ledger().get("stage", "")), "closed")
	check("已飞点数等于初始", int(c._ledger().get("flown", 0)), initial)
	check("无残留待选", (c.controls().get("pending", {}) as Dictionary).is_empty(), true)
	check("至少处理一次待选", answered > 0, true)
	print("  planned=", planned, " answered=", answered, " seq=", s.seq)

	app.queue_free()
	await process_frame
	print("\n%d passed, %d failed" % [passes, fails])
	quit(0 if fails == 0 else 1)


func _init() -> void:
	call_deferred("_run")


