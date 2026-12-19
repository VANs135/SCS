extends SceneTree

## INS 5.1 联机 DZ/LZ 窗：盟军点格走 air_dz_place，确认走 air_dz_confirm；
## 德军席看不到盟军的放置窗，但能看到已落下的 DZ/LZ 标记。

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
	var app = null

	func poll() -> void:
		pass

	func submit(kind: String, payload: Dictionary) -> Dictionary:
		submits.append({"kind": kind, "payload": payload.duplicate(true)})
		if app != null and kind == "air_dz_place":
			for m in app.state.dz_markers:
				if str(m.get("id", "")) == str(payload.get("marker", "")):
					m["hex"] = str(payload.get("hex", ""))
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
	fake.app = app
	app.work_id = "it-never-snows"
	app.scenario_id = "5.1"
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
	app.local_side = "allied"
	st.dz_active = true
	st.dz_side = "allied"
	st.dz_mode = "planned"
	st.dz_markers = [
		{"id": "1ABN-DIV", "nameZh": "1 空降师", "kind": "LZ/DZ", "hex": "A48.22"},
		{"id": "1ABN-1PARA", "nameZh": "1 伞兵旅", "kind": "DZ", "hex": ""},
	]
	app._refresh()
	app._refresh_dz_window()
	check("盟军看到 DZ 放置窗", app.dz_window.visible, true)

	st.dz_select("1ABN-DIV")
	var consumed: bool = app._on_dz_hex("A48.22")
	check("点格被 DZ 窗消费", consumed, true)
	check("发出 air_dz_place", str(fake.submits[-1].get("kind", "")), "air_dz_place")
	check("带标记 id", str((fake.submits[-1].get("payload", {}) as Dictionary).get("marker", "")),
		"1ABN-DIV")
	check("带格号", str((fake.submits[-1].get("payload", {}) as Dictionary).get("hex", "")),
		"A48.22")
	check("放完自动选下一枚", str(st.dz_selected), "1ABN-1PARA")

	app._confirm_dz()
	check("确认走 air_dz_confirm", str(fake.submits[-1].get("kind", "")), "air_dz_confirm")

	app.local_side = "german"
	app._refresh()
	check("德军看不到 DZ 放置窗", app.dz_window.visible, false)
	check("德军能看到已落下的 DZ 标记", app.board.dz_marks.has("A48.22"), true)
	check("德军点格不被 DZ 窗吞掉", app._on_dz_hex("A48.22"), false)

	print("NET INS DZ UI fails=", fails)
	quit(1 if fails > 0 else 0)