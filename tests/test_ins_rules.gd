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

	check("allied phase count", r.phase_order("allied").size(), 9)
	check("german phase count", r.phase_order("german").size(), 8)
	check("german has no air drop phase", r.phase_order("german").has("airDrop"), false)

	check("stacking default", r.stacking_limit(), 4)
	check("full hex bridge", r.stacking_limit_for({"full_hex_bridge": true}, "allied"), 1)
	check("entry area A exempt", r.stacking_limit_for({"entry_areas": ["A"]}, "allied"), 999)
	check("entry area B not exempt", r.stacking_limit_for({"entry_areas": ["B"]}, "allied"), 4)

	check("exploit overrun only", r.overrun_requires_exploit(), true)
	check("overrun ignores terrain", r.overrun_ignores_target_terrain_cost(), true)
	check("overrun cost is series value", r.has_method("overrun_cost_mp"), false)
	check("overrun from overstack", r.overrun_from_overstack_allowed(), false)

	check("DG attack", r.dg_effect("attack"), 0.5)
	# 1.7 的“DG 不能执行工兵作业”由 emplace_ok 拦，不再单独存一份 dg.engineering 值。
	# 1.8a 断补口径只在 rules_overlay() 一处，由下面的 ins_gs 断言核对。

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

	check("ferry capacity", r.ferry_capacity_per_turn(), 4)
	check("bridge rolls", r.bridge_build_rolls(), [4, 5, 6])

	check("XXX Corps trace", r.xxx_corps_max_hexes_to_road(), 5)
	check("reinforcement shift", r.reinforcement_shift_limit(), 3)

	var p := InsProfile.new()
	check("profile work id", p.work_id, "it-never-snows")
	check("profile rules ready", p.rules_ready(), true)
	check("profile stacking", p.stacking_limit(), 4)
	check("profile air allied", p.air_strike_rating("allied"), 4)
	check("profile air german", p.air_strike_rating("german"), 2)
	check("profile no spotter", p.air_strike_requires_spotter("allied"), false)
	check("profile overrun exploit", p.overrun_requires_exploit(), true)
	check("profile has no overrun cost override", p.overrun_cost_mp(), -1.0)
	check("profile supply pending without areas", p.supply_sources({}, "german"), [])
	check("profile German supply gate closed without areas", p.supply_rules_ready("german"), false)
	check("registry lists INS", WorkRegistry.ids().has("it-never-snows"), true)
	var reg = WorkRegistry.create("it-never-snows")
	check("registry creates INS profile", reg != null and reg.work_id == "it-never-snows", true)

	# APP8 结果串：一串可带攻守两段；城市替代结果只取 d#，D# 与 r# 作废。
	var gs := GameState.new()
	var p1: Dictionary = gs.parse_combat_result("A1D1")
	check("A1D1 attacker loss", p1["atk_loss"], 1)
	check("A1D1 defender loss", p1["def_loss"], 1)
	var p2: Dictionary = gs.parse_combat_result("D1r2d1")
	check("D1r2d1 defender loss", p2["def_loss"], 1)
	check("D1r2d1 defender retreat", p2["def_retreat"], 2)
	var p3: Dictionary = gs.parse_combat_result("D1r2d1", true)
	check("alt result uses d#", p3["def_loss"], 1)
	check("alt result drops retreat", p3["def_retreat"], 0)
	check("alt result flagged", p3["alternate"], true)
	check("alt D2r6d4 steps", gs.parse_combat_result("D2r6d4", true)["def_loss"], 4)
	# 结果串本身没印 d# 的守方段，替代口径下 D# 与 r# 一起作废（守方不吃损失）。
	var p4: Dictionary = gs.parse_combat_result("A1D1", true)
	check("alt A1D1 attacker loss kept", p4["atk_loss"], 1)
	check("alt A1D1 defender takes nothing", p4["def_loss"], 0)
	check("alt A1D1 flagged", p4["alternate"], true)
	check("rostov plain D1r2", gs.parse_combat_result("D1r2")["def_retreat"], 2)
	var tec_fake := {"terrains": {
		"City": {"combat": {"alternate": true}},
		"Clear": {"combat": {"alternate": false}},
	}}
	check("City asks for alternate", p.alternate_result_applies(["City"], tec_fake), true)
	check("Clear does not", p.alternate_result_applies(["Clear"], tec_fake), false)

	# 接到真实地图上：INS 城市格（Clear+City）走替代结果，纯 Clear 格不走。
	var ins_gs := GameState.new()
	check("ins state loads", ins_gs.load_work("it-never-snows"), true)
	check("map city hex asks alternate", ins_gs.alternate_result("A.49.6"), true)
	check("map clear hex does not", ins_gs.alternate_result("E_Top.1.35"), false)
	check("INS overrun cost comes from series", ins_gs.overrun_cost(), 2.0)
	check("INS Polder overrun halves attackers",
		ins_gs.profile.overrun_attack_multiplier(["Polder"], ins_gs.tec), 0.5)
	check("INS Clear overrun is not halved",
		ins_gs.profile.overrun_attack_multiplier(["Clear"], ins_gs.tec), 1.0)
	check("INS full hex bridge is a terrain name",
		ins_gs.profile.is_full_hex_bridge_hex("A.48.5", ins_gs.hexes["A.48.5"]), true)
	# Full Hex Bridge note (c)：战斗预判也要带上作品位移，不能只看 DEFENDER SHIFT。
	var bridge_gs := GameState.new()
	check("bridge preview state loads", bridge_gs.load_work("it-never-snows", "5.1"), true)
	for bid in bridge_gs.unit_state:
		bridge_gs.unit_state[bid]["eliminated"] = true
	var b_atk := ""
	var b_def := ""
	for bid in bridge_gs.unit_state:
		var bd: Dictionary = bridge_gs.unit_def(str(bid))
		if b_atk == "" and int(bd.get("attack", 0)) > 0:
			b_atk = str(bid)
		elif b_def == "" and int(bd.get("defense", 0)) > 0 and str(bid) != b_atk:
			b_def = str(bid)
	if b_atk != "" and b_def != "":
		bridge_gs.unit_state[b_atk]["eliminated"] = false
		bridge_gs.unit_state[b_atk]["hex"] = "C.61.5"
		bridge_gs.unit_state[b_def]["eliminated"] = false
		bridge_gs.unit_state[b_def]["hex"] = "C.60.5"
		var bpv: Dictionary = bridge_gs.preview_combat("C.60.5", [b_atk])
		check("bridge preview carries note c right 1 shift",
			int(bpv.get("shift", 0)), 1)
		bridge_gs.unit_state[b_atk]["hex"] = "C.60.5"
		bridge_gs.unit_state[b_def]["hex"] = "C.61.5"
		var bpv2: Dictionary = bridge_gs.preview_combat("C.61.5", [b_atk])
		check("attack out of bridge preview carries Polder/note c shift",
			int(bpv2.get("shift", 0)), -3)
	else:
		check("bridge preview units found", false, true)
	check("INS skips combat-time overstack", ins_gs.profile.checks_overstack_at_combat(), false)
	check("SCS base skips combat-time overstack", WorkProfile.new().checks_overstack_at_combat(), false)
	check("Rostov checks any combat instant", WorkRegistry.create("rostov-41").checks_overstack_at_combat(), true)
	check("INS checks stack only after movement/exploitation",
		ins_gs.profile.overstack_check_phases("allied"), ["movement", "exploitation"])
	check("SCS base checks every phase", WorkProfile.new().overstack_check_phases("x").is_empty(), true)
	check("Rostov checks stack only at turn end (ROS 1.2a)",
		WorkRegistry.create("rostov-41").overstack_check_phases("x"), ["cleanup"])
	# INS-1.8a：断补不能攻击，值是作品层覆盖，编译后出处应落 work。
	check("INS OOS attack is 0", ins_gs.series.value_of("effects.oos.attack"), 0.0)
	check("INS OOS attack origin is work",
		str(ins_gs.series.origin("effects.oos.attack").get("layer", "")), "work")
	check("INS OOS defense stays half", ins_gs.series.oos_defense_multiplier(), 0.5)
	# 一份口径只留一处：profile.json 不再抄 oos 块，InsRules 不再有平行 getter。
	check("INS profile.json has no oos block",
		FileAccess.get_file_as_string("res://data/works/ins/profile.json").contains("\"oos\""), false)
	check("INS rules has no parallel oos getter",
		ins_gs.profile.rules.has_method("oos_defense_multiplier"), false)

	if fails == 0:
		print("ALL INS SPECIAL-RULE TESTS PASS")
		quit(0)
	else:
		print("FAILURES: ", fails)
		quit(1)
