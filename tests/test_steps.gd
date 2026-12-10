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
	# 8.0a-c：并列首损按指定，旧伤和本场已派点分别计，重复指定可耗尽单位步数。
	var pool: Array = []
	for uid in s.unit_state:
		if s.is_alive(uid) and s.loss_capacity(uid) == 2 and not s.is_artillery(uid):
			pool.append(uid)
		if pool.size() == 3:
			break
	check("found three two-step units", pool.size(), 3)
	if pool.size() == 3:
		var a: String = pool[0]
		var b: String = pool[1]
		var c: String = pool[2]
		s.unit_defs[a]["attack"] = 8
		s.unit_defs[b]["attack"] = 8
		s.unit_defs[c]["attack"] = 1
		s.unit_state[c]["step_loss"] = true
		s._loss_on(pool, 1, "attack", [b])
		check("8.0a selected tied strongest takes the loss", s.loss_capacity(b), 1)
		check("8.0a other tied unit keeps both steps", s.loss_capacity(a), 2)
		s.unit_state[b]["step_loss"] = false
		s._loss_on(pool, 4, "attack", [b, a, c, b])
		check("8.0b previously reduced unit takes its first loss this combat", s.is_alive(c), false)
		check("8.0c assigned unit takes its repeated loss", s.is_alive(b), false)
		check("8.0c unassigned second loss is not moved to another unit", s.loss_capacity(a), 1)
	if fails == 0:
		print("ALL STEP LOSS TESTS PASS")
		quit(0)
	else:
		quit(1)
