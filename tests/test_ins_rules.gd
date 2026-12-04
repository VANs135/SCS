extends SceneTree

## Headless checks for the It Never Snows special-rules layer.
## This test deliberately does not need a map, units or a scenario.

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
	var r := InsRules.new()
	check("rules load", r.load_all(), true)
	check("clause count >= 50", r.clause_count() >= 50, true)
	check("scenario 5.x excluded", r.clause("INS-5.1").is_empty(), true)
	check("1.5 text", r.rule_text("INS-1.5").contains("four units"), true)
	check("1.17 text", r.rule_text("INS-1.17").contains("2 MPs"), true)
	check("errata for 1.11", r.errata_for("INS-1.11").size(), 1)

	check("allied phase count", r.phase_order("allied").size(), 9)
	check("german phase count", r.phase_order("german").size(), 8)
	check("german has no air drop phase", r.phase_order("german").has("airDrop"), false)

	check("stacking default", r.stacking_limit(), 4)
	check("full hex bridge", r.stacking_limit_for({"full_hex_bridge": true}, "allied"), 1)
	check("entry area A exempt", r.stacking_limit_for({"entry_area_a": true}, "allied"), 999)
	check("emplaced bridge does not stack", r.counts_for_stacking({"bridging": true}, true), false)

	check("exploit overrun only", r.overrun_requires_exploit(), true)
	check("overrun cost", r.overrun_cost_mp(), 2)
	check("overrun ignores terrain", r.overrun_ignores_target_terrain_cost(), true)
	check("overrun from overstack", r.overrun_from_overstack_allowed(), false)

	check("DG attack", r.dg_effect("attack"), 0.5)
	check("DG engineering", r.dg_effect("engineering"), false)
	check("OOS attack", r.oos_attack_multiplier(), 0.0)
	check("OOS defense", r.oos_defense_multiplier(), 0.5)

	check("barrage declaration", r.barrage_declaration_required(), true)
	check("barrage target limit", r.barrage_max_per_target(), 999)
	check("yellow kill", r.barrage_kill_rule("yellow")["success"], [4, 5, 6])
	check("yellow coded kill", r.barrage_kill_rule("yellow_coded")["success"], [4, 5, 6])
	check("75/88 kill", r.barrage_kill_rule("88")["success"], [5, 6])
	check("75/88 coded kill", r.barrage_kill_rule("gun_75_88")["success"], [5, 6])
	check("75/88 chooser", r.barrage_kill_rule("88")["chooser"], "firing")
	check("other kill", r.barrage_kill_rule("other")["success"], [6])

	check("allied air rating", r.air_strike_rating("allied"), 4)
	check("german air rating", r.air_strike_rating("german"), 2)
	check("allied air dice", r.air_strike_dice("allied"), 2)
	check("german air max", r.air_strike_max("german"), 5)
	check("air needs no spotter", r.air_strike_requires_spotter(), false)

	check("turn 1 drop points", r.air_drop_points(1, false, 1)["airDrop"], 70)
	check("turn 1 glider points", r.air_drop_points(1, false, 1)["glider"], 18)
	check("turn 2 drop points", r.air_drop_points(2, false, 1)["airDrop"], 12)
	check("AM 5 glider points", r.air_drop_points(5, true, 5)["glider"], 10)
	check("unit scatter", r.air_drop_scatter(true, 5), 2)
	check("ammo scatter", r.air_drop_scatter(false, 5, 4), 9)
	check("drop direction north", r.air_drop_direction(1), "N")
	check("drop direction south", r.air_drop_direction(4), "S")
	check("drop direction northwest", r.air_drop_direction(6), "NW")
	check("drop loss", r.air_drop_loss(2, 2)["step_losses"], 1)
	check("drop clear", r.air_drop_loss(0, 1)["step_losses"], 0)
	check("drop EZOC extra", r.air_drop_loss(0, 1, true)["step_losses"], 1)
	check("drop enemy destroyed", r.air_drop_loss(0, 1, false, false, true)["destroyed"], true)

	check("road march max", r.road_march_max_hexes(true), 12)
	check("road march qualified", r.road_march_qualifies({"movement": 6}, true, 4, false)["ok"], true)
	check("road march stacked", r.road_march_qualifies({"movement": 6}, true, 4, true)["ok"], false)
	check("road march MA Na", r.road_march_qualifies({"movement": "Na"}, true, 4, false)["ok"], false)
	check("ferry capacity", r.ferry_capacity_per_turn(), 4)
	check("bridge 4 succeeds", r.engineer_bridge_success(4), true)
	check("bridge 3 fails", r.engineer_bridge_success(3), false)

	check("German supply areas", r.supply_source_areas("axis"), ["west", "north", "east"])
	check("XXX Corps trace", r.xxx_corps_max_hexes_to_road(), 5)
	check("reinforcement shift", r.reinforcement_shift_limit(), 3)
	check("victory fallback", r.victory_condition()["otherwise"], "german")

	var p := InsProfile.new()
	check("profile work id", p.work_id, "it-never-snows")
	check("profile rules ready", p.rules_ready(), true)
	check("profile stacking", p.stacking_limit(), 4)
	check("profile air allied", p.air_strike_rating("allied"), 4)
	check("profile air german", p.air_strike_rating("german"), 2)
	check("profile no spotter", p.air_strike_requires_spotter("allied"), false)
	check("profile OOS attack", p.oos_attack_multiplier(), 0.0)
	check("profile overrun exploit", p.overrun_requires_exploit(), true)
	check("profile overrun cost", p.overrun_cost_mp(), 2)
	check("profile supply pending without areas", p.supply_sources({}, "german"), [])
	check("profile German supply gate closed without areas", p.supply_rules_ready("german"), false)
	check("registry lists INS", WorkRegistry.ids().has("it-never-snows"), true)
	var reg = WorkRegistry.create("it-never-snows")
	check("registry creates INS profile", reg != null and reg.work_id == "it-never-snows", true)

	if fails == 0:
		print("ALL INS SPECIAL-RULE TESTS PASS")
		quit(0)
	else:
		print("FAILURES: ", fails)
		quit(1)
