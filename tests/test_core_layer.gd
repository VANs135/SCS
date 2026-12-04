extends SceneTree

## Checks the boundary between the SCS 1.8 core and a work profile.
## This test does not load a map or a scenario; it proves that phase order,
## sides, weather modifiers and loss VP are answered by the profile.

var fails := 0


func _value_equal(got, want) -> bool:
	if (got is int or got is float) and (want is int or want is float):
		return is_equal_approx(float(got), float(want))
	return str(got) == str(want)


func check(label: String, got, want) -> void:
	var ok := false
	if got is Array and want is Array:
		if got.size() == want.size():
			ok = true
			for i in range(got.size()):
				if not _value_equal(got[i], want[i]):
					ok = false
					break
	else:
		ok = _value_equal(got, want)
	if ok:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	check("registry default", WorkRegistry.default_id(), "rostov-41")

	var r := RostovProfile.new()
	check("rostov sides", r.side_ids(), ["axis", "soviet"])
	check("rostov axis has pre-barrage", r.phase_order("axis").has("preBarrage"), true)
	check("rostov soviet has no pre-barrage", r.phase_order("soviet").has("preBarrage"), false)
	check("rostov pre-barrage label", r.phase_label("preBarrage"), "德军炮击")
	check("rostov barrage phases axis", r.barrage_phases("axis"), ["preBarrage", "barrage"])
	check("rostov air phases soviet", r.air_strike_phases("soviet"), ["barrage"])
	check("rostov default weather", r.default_weather(), "freeze")

	var armor := {"class": "armor", "motorized": true}
	check("rostov freeze axis armor", r.attack_multiplier(armor, "axis", "freeze"), 0.5)
	check("rostov freeze soviet armor", r.attack_multiplier(armor, "soviet", "freeze"), 1.0)
	check("rostov mud motorized", r.attack_multiplier({"motorized": true}, "axis", "mud"), 0.5)
	check("rostov mud retreat", r.retreat_steps("mud", 3), 1)
	check("rostov loss vp", r.vp_loss_adjustment([
		{"side": "axis", "class": "armor", "steps": 2, "recon": false, "artillery": false},
	]).get("vp", 0), -1)

	var i := InsProfile.new()
	check("ins sides", i.side_ids(), ["allied", "german"])
	check("ins allied air drop", i.phase_order("allied").has("airDrop"), true)
	check("ins german no air drop", i.phase_order("german").has("airDrop"), false)
	check("ins allied road march", i.phase_order("allied").has("roadMarch"), true)
	check("ins phase label", i.phase_label("airDrop"), "空降")
	check("ins default weather", i.default_weather(), "clear")
	check("ins retreat unchanged", i.retreat_steps("mud", 3), 3)
	check("ins loss vp pending", i.vp_loss_adjustment([]).get("vp", 0), 0)

	var gs := GameState.new()
	gs.profile = i
	check("core maps allied air drop", gs.phase_sequence("allied").has(GameState.Phase.AIR_DROP), true)
	check("core maps german road march", gs.phase_sequence("german").has(GameState.Phase.ROAD_MARCH), true)
	check("core maps dg removal", gs.phase_sequence("allied").has(GameState.Phase.DG_REMOVAL), true)
	check("core no ins exploitation removal", gs.phase_sequence("allied").has(GameState.Phase.EXPLOITATION), true)

	if fails == 0:
		print("ALL CORE/PROFILE BOUNDARY TESTS PASS")
		quit(0)
	else:
		print("FAILURES: ", fails)
		quit(1)
