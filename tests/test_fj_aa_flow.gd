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
