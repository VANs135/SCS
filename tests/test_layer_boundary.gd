extends SceneTree

## Guards the 通规/专规 boundary.
##
## SCS 1.8 (通规) owns the common sequence, ZOC, movement, stacking, overrun,
## combat, losses, retreat, advance, exploitation, supply and control.
## Barrage, air strike, DG, weather, reconstruction and VP are work special
## rules (专规). They must not acquire a "common" default just because two
## works happen to share an implementation.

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
	var base := WorkProfile.new()
	check("base has no side default", base.side_ids(), [])
	check("base has no objective side", base.objective_side(), "")
	check("base has no weather default", base.default_weather(), "")
	# 基类不持有阶段表：通规 §1.0 的四段住在通规集（见 test_series_rules），
	# 专规阶段由具体作品覆写。基类返回空即「按通规集」。
	check("base phase default is empty", base.phase_order("x"), [])
	# 6.0/6.0c 的 2MP 是通规数值，基类不复制一份，-1 = 按通规集回答。
	check("base has no overrun cost default", base.overrun_cost_mp(), -1.0)
	check("base has no overrun terrain cap default", base.overrun_max_target_terrain_mp(), -1.0)
	check("base has no barrage phase", base.barrage_phases("x"), [])
	check("base has no air phase", base.air_strike_phases("x"), [])
	check("base has no air rating", base.air_strike_rating("x"), 0)
	check("base has no spotter rule", base.air_strike_requires_spotter("x"), false)
	check("base has no barrage target cap", base.barrage_max_per_target(), 0)
	check("base has no barrage spotter", base.barrage_requires_spotter("x"), false)
	check("base has no artillery cap", base.artillery_cap("x", "clear", 0), 0)
	check("base has no air limit", base.air_strike_limit("x", "clear"), 0)
	var neutral: Dictionary = base.barrage_result({}, 4, 1, 0)
	check("base barrage is neutral", [neutral["dg"], neutral["step"]], [false, false])
	var neutral_air: Dictionary = base.air_strike_result("x", 4, 1, 0)
	check("base air is neutral", [neutral_air["dg"], neutral_air["step"]], [false, false])
	check("base overstack is SCS 4.0a", base.overstack_effect("phase"), "destroy")
	check("base retreat defers", base.overstack_effect("retreat"), "defer")
	check("base turn end off", base.overstack_check_turn_end(), false)
	check("base DG is neutral", [
		base.dg_attack_multiplier(), base.dg_defense_multiplier(),
		base.dg_movement_multiplier(), base.dg_barrage_multiplier(),
	], [1.0, 1.0, 1.0, 1.0])
	check("base DG keeps ZOC/exploit", [base.dg_has_zoc(), base.dg_can_exploit()], [true, true])
	check("base river has no weather rule", [
		base.edge_cost("minor_river", "mud"), base.edge_cost("major_river", "freeze"),
	], [1.0, base.IMPASSABLE])
	check("base major river attack blocked", base.can_attack_across_edge("major_river", "clear"), false)
	check("base minor river attack full", [
		base.can_attack_across_edge("minor_river", "clear"),
		base.attack_across_edge_multiplier("minor_river", "clear"),
	], [true, 1.0])
	check("base multi terrain has no rule", [
		base.hex_combat_shift(["Clear", "Woods"], {}),
		base.hex_barrage_mod(["Clear", "City"], {}),
	], [0, 0])

	var r := RostovProfile.new()
	check("rostov axis phase order", r.phase_order("axis"), [
		"reinforcement", "preBarrage", "movement", "barrage",
		"combat", "exploitation", "supply", "cleanup",
	])
	check("rostov barrage is work rule", r.barrage_phases("axis"), ["preBarrage", "barrage"])
	check("rostov air is work rule", r.air_strike_phases("axis"), [
		"preBarrage", "barrage", "movement", "exploitation",
	])
	check("rostov air rating soviet", r.air_strike_rating("soviet"), 3)
	check("rostov air rating axis", r.air_strike_rating("axis"), 4)
	check("rostov air spotter", r.air_strike_requires_spotter("soviet"), true)
	check("rostov air spotter radius", r.air_strike_spotter_radius("soviet"), 3)
	check("rostov barrage cap", r.barrage_max_per_target(), 3)
	check("rostov barrage spotter", r.barrage_requires_spotter("soviet"), true)
	check("rostov overstack is DG", r.overstack_effect("end"), "dg")
	check("rostov turn end checks stacking", r.overstack_check_turn_end(), true)
	check("rostov DG is half", [
		r.dg_attack_multiplier(), r.dg_defense_multiplier(),
		r.dg_movement_multiplier(), r.dg_barrage_multiplier(),
	], [0.5, 0.5, 0.5, 0.5])
	check("rostov DG loses ZOC/exploit", [r.dg_has_zoc(), r.dg_can_exploit()], [false, false])
	check("rostov freeze major river", r.edge_cost("major_river", "freeze"), 2.0)
	check("rostov clear major river", r.edge_cost("major_river", "clear"), r.IMPASSABLE)
	check("rostov mud minor river", r.edge_cost("minor_river", "mud"), 2.0)
	check("rostov major river attack blocked", r.can_attack_across_edge("major_river", "clear"), false)
	check("rostov major river attack freeze", r.can_attack_across_edge("major_river", "freeze"), true)
	check("rostov minor river attack half", [
		r.can_attack_across_edge("minor_river", "clear"),
		r.attack_across_edge_multiplier("minor_river", "clear"),
	], [true, 0.5])
	check("rostov bridge attack half", [
		r.can_attack_across_edge("major_river_bridge", "clear"),
		r.attack_across_edge_multiplier("major_river_bridge", "clear"),
	], [true, 0.5])
	check("rostov sea hexside blocked", [
		r.edge_cost("sea_hexside", "clear"),
		r.can_attack_across_edge("sea_hexside", "clear"),
		r.attack_across_edge_multiplier("sea_hexside", "clear"),
	], [r.IMPASSABLE, false, 0.0])
	var rostov_tec := {
		"terrains": {
			"Clear": {"combat": "-", "barrage": "-"},
			"Woods": {"combat": "Left 1", "barrage": "-1"},
			"City": {"combat": "Left 1", "barrage": "+1"},
		},
	}
	check("rostov multi terrain best defense", r.hex_combat_shift(["Clear", "Woods"], rostov_tec), -1)
	check("rostov multi terrain best barrage", r.hex_barrage_mod(["Clear", "City"], rostov_tec), 1)
	var r_dg: Dictionary = r.barrage_result({}, 4, 4, 0)
	var r_step: Dictionary = r.barrage_result({}, 4, 2, 0)
	check("rostov barrage DG", [r_dg["dg"], r_dg["step"]], [true, false])
	check("rostov barrage step", [r_step["dg"], r_step["step"]], [true, true])
	# 1.6e 声明门已开，炮击流程改为左侧列表多选 + 确认后逐门结算；
	# 1.6b 由 app 层用空袭按钮插入，作品层只负责放行。
	check("rostov declaration gate is open", r.barrage_declaration_required(), true)
	check("interrupt side is the work's own id", r.air_strike_interrupt_side(), "axis")
	check("rostov has no bridge blast rule", r.bridge_blast_side(), "")
	check("rostov pve defaults to the soviets", r.default_player_side(), "soviet")
	check("rostov has no road march gate", r.road_march_enemy_distance(), -1)
	check("rostov side colors", [
		r.side_color("axis"), r.side_color("soviet"), r.side_color("german"),
	], [
		Color(0.42, 0.44, 0.35), Color(0.63, 0.29, 0.22), Color(0.55, 0.55, 0.55),
	])

	var i := InsProfile.new()
	check("ins sides", i.side_ids(), ["allied", "german"])
	check("ins has no interrupting air", i.air_strike_interrupt_side(), "")
	check("ins has no pve side preference", i.default_player_side(), "")
	check("ins bridge blast side", i.bridge_blast_side(), "german")
	check("ins prepared span stop side", i.prepared_span_stop_side(), "allied")
	check("ins road march enemy distance", i.road_march_enemy_distance(), 3)
	check("ins air dropped road march cap", i.road_march_air_dropped_max_hexes(), 12)
	check("ins side colors", [
		i.side_color("allied"), i.side_color("german"), i.side_color("soviet"),
	], [
		Color(0.30, 0.45, 0.62), Color(0.42, 0.44, 0.35), Color(0.55, 0.55, 0.55),
	])
	check("ins phase label", i.phase_label("airDrop"), "空降")
	check("ins default weather", i.default_weather(), "clear")
	check("ins barrage phase", i.barrage_phases("allied"), ["barrage"])
	check("ins air phase", i.air_strike_phases("allied"), ["barrage"])
	check("ins allied air max", i.air_strike_limit("allied", "clear"), 10)
	check("ins german air max", i.air_strike_limit("german", "clear"), 5)
	check("ins barrage spotter", i.barrage_requires_spotter("allied"), true)
	check("ins end overstack", i.overstack_effect("end"), "none")
	check("ins retreat overstack", i.overstack_effect("retreat"), "dg_defer")
	check("ins DG is half", [
		i.dg_attack_multiplier(), i.dg_defense_multiplier(),
		i.dg_movement_multiplier(), i.dg_barrage_multiplier(),
	], [0.5, 0.5, 0.5, 0.5])
	check("ins DG loses ZOC/exploit", [i.dg_has_zoc(), i.dg_can_exploit()], [false, false])
	check("ins river attack half", [
		i.can_attack_across_edge("river", "clear"),
		i.attack_across_edge_multiplier("river", "clear"),
	], [true, 0.5])
	check("ins sea line attack blocked", [
		i.can_attack_across_edge("sea_line", "clear"),
		i.attack_across_edge_multiplier("sea_line", "clear"),
	], [false, 0.0])
	var ins_tec := {
		"terrains": {
			"Clear": {"combat": {"shift": 0}, "barrage": {"mod": 0}},
			"Woods": {"combat": {"shift": -1}, "barrage": {"mod": -1}},
			"City": {"combat": {"shift": -1}, "barrage": {"mod": 2}},
		},
	}
	check("ins multi terrain best defense", i.hex_combat_shift(["Clear", "Woods"], ins_tec), -1)
	check("ins multi terrain best barrage", i.hex_barrage_mod(["Clear", "City"], ins_tec), 2)
	var i_pending: Dictionary = i.barrage_result({}, 4, 1, 0)
	check("ins raw 1 always DG", i_pending["dg"], true)
	check("ins modified roll DG", i.barrage_result({}, 4, 4, 0)["dg"], true)
	check("ins failed barrage", i.barrage_result({}, 4, 5, 0)["dg"], false)
	check("ins air strike is barrage", i.air_strike_result("allied", 4, 1, 0)["dg"], true)
	check("ins air kill is yellow", i.air_strike_kill_rule("allied")["success"], [4, 5, 6])
	check("ins kill can remove last step", i.barrage_can_eliminate_last_step(), true)
	check("base kill keeps last step", base.barrage_can_eliminate_last_step(), false)
	check("ins yellow kill", i.barrage_kill_rule({"art_class": "yellow_coded"})["success"], [4, 5, 6])
	check("ins 75/88 chooser", i.barrage_kill_rule({"art_class": "gun_75_88"})["chooser"], "firing")
	check("ins other kill", i.barrage_kill_rule({"art_class": "other"})["success"], [6])
	check("base has no kill rule", base.barrage_kill_rule({}), {})

	var series = JSON.parse_string(FileAccess.get_file_as_string("res://data/series/scs-1.8.json"))
	check("series data parses", typeof(series) == TYPE_DICTIONARY, true)
	if series is Dictionary:
		var reg: Dictionary = series.get("values", {}) if series.get("values", null) is Dictionary else {}
		check("series has no barrage phase", (reg.get("phases.standard", {}) as Dictionary).get("value", []), [
			"movement", "combat", "exploitation", "supply",
		])
		check("series has no german extra barrage", series.has("phases"), false)
		check("series has no stacking default", series.has("stacking_default"), false)
		check("series has no DG effects", series.has("effects"), false)

	# 条款登记表：值只能住在 values 里，旧扁平键不得回流（否则会出现两份真值）。
	var values: Variant = series.get("values", null)
	check("series has values registry", values is Dictionary and not (values as Dictionary).is_empty(), true)
	check("no legacy zoc_mp_cost", series.has("zoc_mp_cost"), false)
	check("no legacy overrun_mp_cost", series.has("overrun_mp_cost"), false)
	check("no legacy rounding", series.has("rounding"), false)
	check("no legacy zoc block", series.has("zoc"), false)
	check("no legacy effects block", series.has("effects"), false)
	check("no legacy resultKinds", series.has("resultKinds"), false)

	# 结构层：core 不得直接装载某个作品的模块，也不得写死作品编成名。
	var core_text := FileAccess.get_file_as_string("res://scripts/core/game_state.gd")
	var app_text := FileAccess.get_file_as_string("res://scripts/app.gd")
	check("core does not preload ins module", core_text.contains("res://scripts/works/ins/"), false)
	check("core does not preload rostov module", core_text.contains("res://scripts/works/rostov/"), false)
	check("core has no INS division names", core_text.contains("1st British Airborne Division"), false)
	check("core has no INS ammo pools", core_text.contains("AMMO-1ABN"), false)
	# 侧别 id 属于作品：内核不许出现作品侧别字面量（2026-12-08 清理后应保持 0 处）。
	for literal in ["\"allied\"", "\"german\"", "\"axis\"", "\"soviet\"", "\"allies\"", "\"germans\""]:
		check("core has no side literal " + literal, core_text.contains(literal), false)
	check("app has no INS division names", app_text.contains("1st British Airborne Division"), false)
	check("base has no ammo pools", base.ammo_pools("allied"), [])
	check("base overrides no series value", base.rules_overlay(), {})
	check("base has no airdrop module", base.make_airdrop(null), null)
	check("base has no bridge module", base.make_bridges(null), null)
	check("base has no prepared span stop side", base.prepared_span_stop_side(), "")
	check("base has no offmap module", base.make_offmap(null), null)
	check("base has no division label", base.division_label("x"), "")
	check("base has no division order", base.division_order(), [])
	check("base has no shift side", base.reinforcement_shift_side(), "")
	check("base has no table side keys", base.reinforcement_table_sides().is_empty(), true)
	check("ins shift side is german", i.reinforcement_shift_side(), "german")
	check("ins table keys", i.reinforcement_table_sides(), {"allies": "allied", "germans": "german"})
	check("rostov has no shift side", r.reinforcement_shift_side(), "")
	check("rostov has no table side keys", r.reinforcement_table_sides().is_empty(), true)

	if fails == 0:
		print("ALL 通规/专规 BOUNDARY TESTS PASS")
		quit(0)
	else:
		print("FAILURES: ", fails)
		quit(1)
