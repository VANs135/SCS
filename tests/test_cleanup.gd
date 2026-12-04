extends SceneTree

## Guards that DG cleanup is a work hook, not an unconditional core rule.

var fails := 0


func check(label: String, got, want) -> void:
	var ok := str(got) == str(want)
	if ok:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	var s := GameState.new()
	check("load rostov", s.load_all(), true)
	var uid := ""
	for hx in s.hexes:
		var ids := s.hex_units_side(str(hx), "soviet")
		if ids.size() == 1:
			uid = str(ids[0])
			break
	check("found a lone soviet unit", uid != "", true)
	if uid != "":
		s.unit_state[uid]["dg"] = true
		s.cleanup("soviet")
		check("cleanup keeps the unit", s.is_alive(uid), true)
		check("rostov cleanup clears DG", s.is_dg(uid), false)

	var axis := ""
	for x in s.unit_state:
		if s.unit_side(x) == "axis" and s.is_alive(x):
			axis = x
			break
	if axis != "":
		s.unit_state[axis]["dg"] = true
		s.clear_dg("soviet")
		check("clear_dg is side-scoped", s.is_dg(axis), true)

	print("ALL DG-CLEANUP TESTS PASS" if fails == 0 else "%d FAILURES" % fails)
	quit(1 if fails > 0 else 0)
