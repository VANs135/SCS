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
	s.phase = GameState.Phase.MOVEMENT
	var mover := ""
	var target := ""
	for uid in s.unit_state:
		if s.unit_side(uid) != "soviet" or not s.is_alive(uid):
			continue
		if s.printed_movement(uid) < 5 or s.is_artillery(uid):
			continue
		for ax in s.unit_state:
			if s.unit_side(ax) != "axis" or not s.is_alive(ax):
				continue
			if not s.overrun_allowed_hx(str(s.unit_state[ax]["hex"])):
				continue
			for nb in HexGrid.neighbors(str(s.unit_state[ax]["hex"])):
				if not s.hexes.has(nb) or not s.enemy_units_at(nb, "soviet").is_empty():
					continue
				if not s.hex_units(nb).is_empty():
					continue
				if s.terrain_mp_for(uid, nb) > 2.0:
					continue
				mover = uid
				target = str(s.unit_state[ax]["hex"])
				s.unit_state[uid]["hex"] = nb
				s.unit_state[uid]["mp_spent"] = 0.0
				s.unit_state[uid]["start_in_ezoc"] = false
				break
			if mover != "":
				break
		if mover != "":
			break
	check("found overrun setup", mover != "", true)
	if mover == "":
		quit(1)
		return
	var targets := s.overrun_targets_for(mover)
	check("target eligible", targets.has(target), true)
	var detail := s.resolve_overrun(mover, target)
	check("overrun resolved", bool(detail.get("ok", false)), true)
	check("movement ends after overrun", s.unit_state[mover]["mp_spent"], s.effective_ma(mover))
	if s.hex_units(target).is_empty():
		check("moved into emptied target", s.unit_state[mover]["hex"], target)
	if fails == 0:
		print("ALL OVERRUN TESTS PASS")
		quit(0)
	else:
		quit(1)

