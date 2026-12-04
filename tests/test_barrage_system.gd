extends SceneTree

## Exercises the work-layer barrage/air service through GameState delegates.
## Also guards that the old work counters no longer live in the core state.

var fails := 0


func check(label: String, got, want) -> void:
	var ok := false
	if got is Array and want is Array:
		if got.size() == want.size():
			ok = true
			for i in range(got.size()):
				if str(got[i]) != str(want[i]):
					ok = false
					break
	else:
		ok = str(got) == str(want)
	if ok:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	var s := GameState.new()
	check("load rostov", s.load_all(), true)
	check("core has no barrage counter", s.get("barrage_counts"), null)
	check("core has no air counter", s.get("air_used"), null)
	check("core has no air stock", s.get("air_strikes"), null)
	check("core has no artillery cap", s.get("artillery_cap"), null)
	check("core has no barrage cap", s.get("barrages_turn"), null)
	check("core has no air target cache", s.get("air_targets_used"), null)
	check("barrage service is work layer", s.barrage is WorkBarrageSystem, true)
	check("scenario air stock", s.air_remaining("soviet"), 1)

	while s.phase != GameState.Phase.BARRAGE:
		s.end_phase()
	check("barrage phase", s.phase_name(), "炮击")

	var arty := ""
	var target := ""
	for uid in s.unit_state:
		if s.unit_side(uid) != "soviet" or not s.is_artillery(uid):
			continue
		var targets := s.barrage_targets(uid)
		if not targets.is_empty():
			arty = uid
			target = targets[0]
			break
	check("an artillery has a target", arty != "", true)
	if arty != "":
		var before := int(s.barrage.counts.get(target, 0))
		var shot := s.resolve_barrage(arty, target)
		check("barrage resolves", shot.get("ok", false), true)
		check("barrage rating", shot.get("rating", 0), int(s.effective_barrage(arty)))
		check("barrage counted", int(s.barrage.counts.get(target, 0)), before + 1)
		check("same artillery cannot repeat", s.barrage_targets(arty).has(target), false)

	var air_targets := s.air_targets("soviet")
	check("air has a target", not air_targets.is_empty(), true)
	if not air_targets.is_empty():
		var air := s.resolve_air_strike("soviet", air_targets[0])
		check("air resolves", air.get("ok", false), true)
		check("air is consumed", s.air_remaining("soviet"), 0)
		check("air target is spent", s.air_targets("soviet").is_empty(), true)

	print("ALL BARRAGE-SERVICE TESTS PASS" if fails == 0 else "%d FAILURES" % fails)
	quit(1 if fails > 0 else 0)
