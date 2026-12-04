extends SceneTree

var fails := 0


func check(label: String, got, want) -> void:
	var ok := false
	if got is float or want is float:
		ok = is_equal_approx(float(got), float(want))
	else:
		ok = got == want
	if ok:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _find_stack(s, side: String) -> Array:
	for hx in s.hexes:
		var ids: Array = s.hex_units_side(hx, side)
		if ids.size() < 2:
			continue
		var reach: Dictionary = s.reachable_stack(ids)
		if reach.size() > 1:
			return ids
	return []


func _init() -> void:
	var s := GameState.new()
	s.load_all()
	s.phase = GameState.Phase.MOVEMENT
	var stack := _find_stack(s, "soviet")
	check("rostov has a movable soviet stack", stack.size() >= 2, true)
	if stack.size() >= 2:
		var origin := str(s.unit_state[stack[0]]["hex"])
		var reach: Dictionary = s.reachable_stack(stack)
		var dest := ""
		for hx in reach:
			if hx != origin:
				dest = hx
				break
		check("stack move succeeds", s.move_stack(stack, dest), true)
		var all_there := true
		for uid in stack:
			if str(s.unit_state[uid]["hex"]) != dest:
				all_there = false
		check("all stack units end in target", all_there, true)

	var b := GameState.new()
	b.load_all()
	while b.phase != GameState.Phase.BARRAGE:
		b.end_phase()
	var found_target := ""
	var found_arty := ""
	for uid in b.unit_state:
		if b.unit_side(uid) != "soviet" or not b.is_artillery(uid):
			continue
		for hx in b.barrage_targets(uid):
			if not b.enemy_units_at(hx, "soviet").is_empty():
				found_target = hx
				found_arty = uid
				break
		if found_target != "":
			break
	check("barrage target exists", found_target != "", true)
	if found_target != "":
		var candidates: Array = b.barrage_units_for_target(found_target, "soviet")
		check("target-first returns candidates", candidates.has(found_arty), true)
		var legal := true
		for uid in candidates:
			if not b.is_artillery(uid) or not b.barrage_targets(uid).has(found_target):
				legal = false
		check("all candidates legal", legal, true)

	if fails == 0:
		print("ALL STACK/BARRAGE TESTS PASS")
	else:
		print("FAILURES ", fails)
	quit()
