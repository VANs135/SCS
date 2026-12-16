extends SceneTree

## 1.8a/1.8b 的交互口径：逐格问防空 → 开窗口选炮（同格 4 点上限）、
## 水上机降结算前用 He-59 占位、开过火的 AA 放 AA Fired 标记。

var failures := 0


func _init() -> void:
	call_deferred("_run")


func check(label: String, actual: Variant, expected: Variant) -> void:
	if actual == expected:
		print("PASS ", label)
	else:
		failures += 1
		print("FAIL ", label, ": got ", actual, ", expected ", expected)


func _match(sid: String) -> GameState:
	var state := GameState.new()
	check(sid + " loads", state.load_work("fallschirmjaeger", sid, 3401), true)
	for i in 3:
		if state.phase == GameState.Phase.AIR_DROP:
			break
		state.end_phase()
	return state


func _marker_images(g: GameState) -> Array:
	var out: Array = []
	for m in g.airdrop_mod.map_markers():
		out.append(str(m.get("image", "")))
	return out


func _run() -> void:
	var s := _match("5.1")
	var air = s.airdrop_mod
	check("historical batch queues", air.queue_historical(), 24)
	check("batch resolves", air.resolve_orders(), true)
	var pending: Dictionary = air.controls()["pending"]
	check("AA is asked per hex", pending.get("type", ""), "aa")
	check("AA hex options are board hexes", (pending.get("options", []) as Array).size() > 0, true)
	var hx := str(pending["options"][0])
	var info: Dictionary = air.choose_aa_hex(hx)
	check("choosing a hex opens the gun picker", info.get("ok", false), true)
	var pick: Dictionary = air.controls()["pending"]
	check("gun picker caps the hex at four points", pick.get("cap", 0), 4)
	check("gun picker keeps the chosen hex", pick.get("hex", ""), hx)
	var guns: Array = pick.get("options", [])
	check("gun picker lists selectable guns", guns.size() > 0, true)
	var before: int = int(pick.get("mandatory", 0))
	check("firing guns raises the hex rating", air.commit_aa_guns(hx, guns)["ok"], true)
	check("committed AA is counted for the hex", air.aa_rating(hx) >= before, true)
	check("AA Fired marker is on the gun hex",
		_marker_images(s).has(str(s.profile.marker_path("FJM004"))), true)
	var canceled := false
	pending = air.controls()["pending"]
	if pending.get("type", "") == "aa":
		canceled = air.choose_aa_hex(str(pending["options"][0]))["ok"] \
			and air.cancel_aa_hex()["ok"] and air.controls()["pending"].get("type", "") == "aa"
	check("cancelling the gun picker returns to hex choice", canceled or pending.is_empty(), true)
	# 放弃剩余防空，批次应全部落地。
	for i in 80:
		if air.controls()["pending"].is_empty():
			break
		air.confirm_choice("")
	check("waiving AA lands every platoon", s.air_done.size(), 24)

	# 没有能应答的防空单位时，不弹“防空应答”窗口，直接进入落地。
	var noaa := _match("5.1")
	for uid in noaa.unit_state:
		if noaa.unit_side(str(uid)) == "allied" and noaa.unit_def(str(uid)).get("aa") is Dictionary:
			noaa.unit_state[uid]["dg"] = true
	check("no-AA batch queues", noaa.airdrop_mod.queue_historical() > 0, true)
	check("no-AA batch resolves past AA", noaa.airdrop_mod.resolve_orders(), true)
	var noaa_pending: Dictionary = noaa.airdrop_mod.controls()["pending"]
	check("no-AA skips the AA response", str(noaa_pending.get("type", "")), "")

	# 1.8a：3 点 + 2 点同格只算 4 点有效；超出部分浪费，不能拒绝确认。
	var cap := _match("5.1")
	var cap_air = cap.airdrop_mod
	cap._place_unit("C004", "9.21", false)
	cap._place_unit("C005", "9.22", false)
	check("cap batch queues", cap_air.queue_historical() > 0, true)
	check("cap batch resolves", cap_air.resolve_orders(), true)
	var cap_pending: Dictionary = cap_air.controls()["pending"]
	if cap_pending.get("type", "") == "aa" and cap_pending.get("options", []).has("9.20"):
		check("cap hex opens guns", cap_air.choose_aa_hex("9.20").get("ok", false), true)
		var cap_pick: Dictionary = cap_air.controls()["pending"]
		var cap_guns: Array = cap_pick.get("options", []).filter(
			func(uid): return uid in ["C004", "C005"])
		check("cap picker lists both guns", cap_guns.size(), 2)
		var cap_result: Dictionary = cap_air.commit_aa_guns("9.20", cap_guns)
		check("five points commit as four",
			[cap_result.get("ok"), cap_result.get("points")], [true, 4])

	var sea := _match("5.3")
	var sea_air = sea.airdrop_mod
	check("5.3 historical batch queues", sea_air.queue_historical() > 0, true)
	var markers := _marker_images(sea)
	check("seaplanes hold a He-59 marker before AA",
		markers.has("res://assets/markers/fj/ge_He-59_b.png"), true)
	check("paratroopers hold a parachute marker before AA",
		markers.has(str(sea.profile.marker_path("FJM044"))), true)

	print("FJ AA FLOW fails=%d" % failures)
	quit(1 if failures > 0 else 0)
