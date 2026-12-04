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


func _init() -> void:
	var s := GameState.new()
	s.load_all()
	var one := ""
	var two := ""
	for uid in s.unit_state:
		if not s.is_alive(uid) or s.is_artillery(uid):
			continue
		if one == "" and s.unit_steps(uid) == 1:
			one = uid
		if two == "" and s.unit_steps(uid) == 2 and not bool(s.unit_state[uid].get("step_loss", false)):
			two = uid
	check("found one-step", one != "", true)
	check("found two-step", two != "", true)
	s.apply_loss([one], 1, "defense")
	check("one-step eliminated by one loss", s.is_alive(one), false)
	s.apply_loss([two], 1, "defense")
	check("two-step survives first loss", s.is_alive(two), true)
	check("two-step marked reduced", bool(s.unit_state[two].get("step_loss", false)), true)
	s.apply_loss([two], 1, "defense")
	check("two-step eliminated by second loss", s.is_alive(two), false)
	if fails == 0:
		print("ALL STEP LOSS TESTS PASS")
		quit(0)
	else:
		quit(1)
