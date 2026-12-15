extends SceneTree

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
	return state


func _oos_count(state: GameState, side: String) -> int:
	var n := 0
	for uid in state.unit_state:
		if not state.is_alive(uid):
			continue
		if state.unit_side(uid) != side:
			continue
		if bool(state.unit_state[uid].get("oos", false)):
			n += 1
	return n


func _in_play_sources(state: GameState) -> Array:
	var out: Array = []
	for hx in state.map["meta"]["supplySources"]["allied"]:
		if state.profile.in_play_area(hx):
			out.append(hx)
	return out


func _run() -> void:
	var state := _match("5.1")
	check("5.1 turn 1 source map empty (no supply phase)", state.profile.supply_map_for(state, "allied").size(), 0)
	check("5.1 turn 1 source map empty (axis)", state.profile.supply_map_for(state, "axis").size(), 0)

	# 3.2: an untouched source keeps its initial owner, so 5.1 is not starved.
	var srcs := _in_play_sources(state)
	check("5.1 sources inside playing area", srcs.size(), 3)
	state.turn = 3
	state._supply_cache.clear()
	check("5.1 turn 3 allied trace exists", state.profile.supply_map_for(state, "allied").size() > 0, true)
	state.compute_supply("allied")
	check("5.1 turn 3 allied units all in supply", _oos_count(state, "allied"), 0)
	state.compute_supply("axis")
	check("5.1 turn 3 axis units all in supply", _oos_count(state, "axis"), 0)

	# An enemy-held source must still be lost.
	var lost := _match("5.1")
	lost.turn = 3
	for hx in srcs:
		lost.set_control(hx, "axis")
	lost._supply_cache.clear()
	check("5.1 axis-held sources trace nothing", lost.profile.supply_map_for(lost, "allied").size(), 0)
	lost.compute_supply("allied")
	check("5.1 axis-held sources put the Allies out of supply", _oos_count(lost, "allied"), 26)

	# Regression guard: scenarios that were already healthy stay healthy.
	var den := _match("5.2")
	den.turn = 3
	den._supply_cache.clear()
	den.compute_supply("allied")
	check("5.2 turn 3 allied units all in supply", _oos_count(den, "allied"), 0)

	var brit := _match("5.2")
	brit.turn = 3
	brit._supply_cache.clear()
	check("5.2 British trace runs through Hoek van Holland", brit.profile.supply_map_for(brit, "uk").size() > 0, true)

	print("fails=", failures)
	quit(0 if failures == 0 else 1)
