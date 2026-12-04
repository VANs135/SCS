extends SceneTree

func _init() -> void:
	var s := GameState.new()
	s.load_all()
	print("start ", s.side_name(s.active_side), " ", s.phase_name(), " units ", s.unit_state.size())

	# Pick a Soviet unit that can move.
	var mover := ""
	for uid in s.unit_state:
		if s.unit_side(uid) == "soviet" and s.reachable(uid).size() > 1:
			mover = uid
			break
	print("mover ", mover, " ", s.unit_name(mover), " reach ", s.reachable(mover).size())
	if mover != "":
		var dest := ""
		for hx in s.reachable(mover):
			if hx != str(s.unit_state[mover]["hex"]):
				dest = hx
				break
		print("move ", dest, " ", s.move_unit(mover, dest))

	# Advance to barrage.
	while s.phase != GameState.Phase.BARRAGE:
		s.end_phase()
	print("phase ", s.phase_name())
	var arty := ""
	var target := ""
	for uid in s.unit_state:
		if s.unit_side(uid) == "soviet" and s.is_artillery(uid):
			var ts := s.barrage_targets(uid)
			if not ts.is_empty():
				arty = uid
				target = ts[0]
				break
	print("arty ", arty, " target ", target, " -> ", s.resolve_barrage(arty, target) if arty != "" else "none")

	# Advance to combat.
	while s.phase != GameState.Phase.COMBAT:
		s.end_phase()
	print("phase ", s.phase_name())
	var attacker := ""
	var ctarget := ""
	for uid in s.unit_state:
		if s.unit_side(uid) == "soviet":
			var ts2 := s.combat_targets_for(uid)
			if not ts2.is_empty():
				attacker = uid
				ctarget = ts2[0]
				break
	print("attacker ", attacker, " target ", ctarget)
	if attacker != "":
		var ids := s.attackers_for(ctarget, "soviet")
		print("combat ", s.resolve_combat(ctarget, ids))

	# Run to supply.
	while s.phase != GameState.Phase.SUPPLY:
		s.end_phase()
	print("phase ", s.phase_name())
	var oos := 0
	for uid in s.unit_state:
		if s.unit_side(uid) == "soviet" and s.is_oos(uid):
			oos += 1
	print("soviet oos ", oos)
	print("log tail\n", s.log_text())
	quit()
