extends SceneTree
## 初始归属：剧本未另行说明的补给源、机场、桥梁都属于防守方，不存在中立格。

var failures := 0


func _init() -> void:
	call_deferred("_run")


func check(label: String, actual: Variant, expected: Variant) -> void:
	if actual == expected:
		print("PASS ", label)
	else:
		failures += 1
		print("FAIL ", label, ": got ", actual, ", expected ", expected)


func _owned_hexes(state: GameState) -> Array:
	var out: Array = []
	out.append_array(state.map["meta"]["supplySources"]["allied"])
	out.append(str(state.profile._places["germanSupply"]))
	var victory: Dictionary = state.profile._scenario["victory"]
	for field in victory.get("airfields", []):
		out.append_array(field["hexes"])
	for bridge in victory.get("bridges", []):
		out.append_array(bridge["path"])
	return out


func _run() -> void:
	for sid in ["5.1", "5.2", "5.3"]:
		var state := GameState.new()
		check(sid + " loads", state.load_work("fallschirmjaeger", sid, 3401), true)
		var neutral: Array = []
		var counted := 0
		for raw in _owned_hexes(state):
			var hx := str(raw)
			if not state.hexes.has(hx) or not state.profile.in_play_area(hx):
				continue
			counted += 1
			if state.control_of(hx) == "":
				neutral.append(hx)
		check(sid + " every supply/airfield/bridge hex starts owned", neutral, [])
		check(sid + " owned hexes counted", counted > 0, true)

	# 易手仍然生效：德军占住补给源后，该源不再供补。
	var lost := GameState.new()
	lost.load_work("fallschirmjaeger", "5.1", 3401)
	var src: String = str(lost.map["meta"]["supplySources"]["allied"].filter(
		func(hx): return lost.profile.in_play_area(hx))[0])
	check("source starts Allied", lost.control_of(src), "allied")
	lost.set_control(src, "axis")
	check("axis-held source flips control", lost.control_of(src), "axis")
	check("axis-held source no longer serves the Allies",
		lost.profile._source_available(lost, src, "allied"), false)

	print("fails=", failures)
	quit(0 if failures == 0 else 1)
