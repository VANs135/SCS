extends SceneTree
## 5-08 (2001) pp. 2–4, 9, 16 and both sides of FJ_PlayerAid.
## Use private fixtures for terrain. No assertion prescribes the editor's map.

const SOURCE := "9.21"
const TARGET := "9.20"
const FLANK := "9.19"
var fails := 0
var g := GameState.new()


func check(label: String, actual: Variant, expected: Variant) -> void:
	if actual == expected:
		print("PASS ", label)
	else:
		fails += 1
		print("FAIL ", label, ": got ", actual, ", expected ", expected)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	check("load FJ campaign", g.load_work("fallschirmjaeger", "5.3", 1), true)
	var edition: Dictionary = g.profile.work_data["rulesEdition"]
	check("5-08 combat, terrain and scenario use the same game-specific rules",
		[edition["game"], g.profile._tec.meta.rules_sha256, g.profile._crt.meta.rules_sha256,
		g.scenario.source.rules_sha256], ["5-08", edition.rules_sha256, edition.rules_sha256, edition.rules_sha256])
	# Isolate the three test records from the loaded map.
	g.hexes = g.hexes.duplicate()
	g.phase = GameState.Phase.COMBAT
	g.active_side = "axis"
	g.turn = 3
	_terrain()
	_airborne_overruns()
	_combat()
	_air()
	_victory()
	_para_motorcycle()
	print("FJ TABLES fails=", fails)
	quit(int(fails > 0))


func _fixture(edge := "", target := ["Open"], origin := ["Open"]) -> void:
	g.unit_state.clear()
	g.control.clear()
	g.defended_hexes.clear()
	for hx in [SOURCE, TARGET, FLANK]:
		g.hexes[hx] = {"terrains": ["Open"], "hexsides": {}}
	g.hexes[TARGET]["terrains"] = target
	g.hexes[SOURCE]["terrains"] = origin
	g.hexes[SOURCE]["hexsides"][g._dir_of[SOURCE][TARGET]] = edge
	g.hexes[TARGET]["hexsides"][g._dir_of[TARGET][SOURCE]] = edge
	g._place_unit("C284", SOURCE, false)
	g._place_unit("C100", TARGET, false)
	g.invalidate_zoc()


func _force_roll(total: int) -> void:
	for n in range(1, 1000):
		g.rng.seed = n
		if g.roll_2d6() == total:
			g.rng.seed = n
			return
	check("seed for " + str(total), false, true)


func _terrain() -> void:
	var p := g.profile
	for pair in [["railroad", 1.0], ["road", 0.5], ["road_highway", 1.0 / 3], ["road+railroad", 0.5]]:
		_fixture(pair[0])
		g.unit_state.erase("C100")
		g.invalidate_zoc()
		check("connected " + pair[0] + " MP", g.step_cost("C284", SOURCE, TARGET), pair[1])
	check("armor cannot enter Marsh", p.terrain_mp(g.tec, "Marsh", "", true, {"class": "armor"}), GameState.INF)
	check("motorized non-armor uses 3 MP", p.terrain_mp(g.tec, "Marsh", "", true, {"class": "transport"}), 3.0)
	check("armor cannot cross Canal", p.edge_cost("canal", "", {"class": "armor"}), GameState.INF)
	_fixture("canal", ["Open", "Marsh", "Village"])
	check("mixed hex uses worst MP, best defense and one barrage DRM",
		[g.terrain_mp(TARGET), g.defense_strength(TARGET), g.terrain_barrage_mod(TARGET)], [3.0, 9.0, 1])
	check("canal MP and overrun-only half strength, with assault doubling",
		[g.edge_cost(SOURCE, TARGET), g.attack_strength("C284", TARGET), g.attack_strength("C284", TARGET, true)],
		[1.0, 3.0, 3.0])
	_fixture("bridge+canal")
	check("canal bridge removes surcharge and overrun penalty",
		[g.edge_cost(SOURCE, TARGET), g.attack_strength("C284", TARGET, true)], [0.0, 6.0])
	for pair in [["major_river", 0.75], ["prohibited", 0.75], ["river", 1.5]]:
		_fixture(pair[0])
		check(pair[0] + " allows regular attacks and ZOC",
			[g.can_attack_from("C284", TARGET), g.is_enemy_zoc(TARGET, "allied"), g.attack_strength("C284", TARGET)],
			[true, true, pair[1]])
		check(pair[0] + " blocks movement, overrun and advance",
			[g.step_cost("C284", SOURCE, TARGET), g.roll_combat(TARGET, ["C284"], true).ok,
				g.can_enter_for_zoc("C284", SOURCE, TARGET)], [GameState.INF, false, false])
	_fixture("", ["Open", "Full-Hex Bridge"], ["Open", "Full-Hex Bridge"])
	check("full-hex bridge loss of strength and negative DRM",
		[g.attack_strength("C284", TARGET), g.defense_strength(TARGET), g.terrain_barrage_mod(TARGET)], [0.75, 0.75, -2])
	_fixture("", ["City", "Full-Hex Bridge"], ["City", "Full-Hex Bridge"])
	check("city plus full-hex bridge cancels all three modifiers",
		[g.attack_strength("C284", TARGET), g.defense_strength(TARGET), g.terrain_barrage_mod(TARGET)], [3.0, 3.0, 0])
	_fixture("field_works")
	check("field works across the attacked edge", g.preview_combat(TARGET, ["C284"]).defense, 6.0)
	g._place_unit("C276", FLANK, false)
	var mixed := g.preview_combat(TARGET, ["C284", "C276"])
	check("only the force crossing field works is affected", [mixed.attack, mixed.defense], [4.5, 3.0])
	_fixture()
	g.hexes[TARGET]["fort"] = true
	check("fort terrain flag confers Dx3", g.defense_strength(TARGET), 9.0)
	g.hexes[TARGET]["terrains"] = ["City"]
	check("city and fort use best defense, once", [g.defense_strength(TARGET), g.terrain_barrage_mod(TARGET)], [12.0, 2])


func _airborne_overruns() -> void:
	# 通规 6.0：移动阶段凡有印刷攻击力、非炮兵的战斗单位都能突袭，与突击箭头、入场方式无关。
	# 专规 2.2：只有突击单位自身攻击力翻倍，且全部参战者都是突击单位时才 +2。
	# 通规 6.1a / 11.0：进击阶段只有可进击单位能突袭；空输步兵没有黄条，进击阶段不得突袭。
	var platoons := 0
	var invalid: Array = []
	for uid in g.airdrop_mod.reserve:
		var u := g.unit_def(uid)
		var para: bool = u.side == "axis" and str(u.formation).ends_with("FJR") \
			and u["class"] == "infantry" and u.type == "fj"
		# FJ-2.2 箭头按印面、不按入场方式：C299 水上飞机排（11/III/16）印面有白箭头，
		# §2.4b 允许落地当回合移动/突袭/战斗，是空降储备中唯一非 FJR 的突击单位。
		var arrow: bool = para or uid.begins_with("C299")
		if para:
			platoons += 1
		var eligible: bool = u.artillery != true and str(u["class"]) != "transport" \
			and int(u.attack) >= 1 and u.get("aa") == null
		var rules: Dictionary = u.capabilities.rules
		if [u.assault, u.abilities.assault_bonus, u.abilities.overrun,
				rules.assault_bonus.value, rules.overrun.value] != [arrow, arrow, eligible, arrow, eligible]:
			invalid.append(uid)
	check("air reserve keeps 6.0 overrun eligibility and printed assault arrows (FJR + C299)",
		[g.airdrop_mod.reserve.size(), platoons, invalid], [127, 60, []])
	_fixture()
	g.phase = GameState.Phase.MOVEMENT
	g._place_unit("C291", SOURCE, false)
	g._place_unit("C101", TARGET, false)
	g.unit_state["C284"]["air_dropped_turn"] = g.turn
	g.invalidate_zoc()
	check("air-landed rifle may initiate an overrun (6.0)",
		g.overrun_attackers("C291", TARGET).has("C291"), true)
	var both := g.overrun_attackers("C284", TARGET)
	var mixed := g.preview_combat(TARGET, both, true)
	check("stack overrun doubles only the assault unit and drops the all-assault +2",
		[both.size(), mixed.get("attack"), mixed.get("roll_modifier")], [2, 14.0, 0])
	check("plain 22LL rifle may also roll overrun alone", g.roll_combat(TARGET, ["C291"], true).ok, true)
	check("ordinary attack still available to air-landed infantry", g.can_attack_from("C291", TARGET), true)
	check("air-landing and support counters without an arrow do not double", ["C267", "C265", "C266", "C291"].all(
		func(id): return g.profile.overrun_unit_multiplier(g.unit_def(id)) == 1.0), true)
	check("seaplane 11/III/16 with the printed arrow doubles in overrun (FJ-2.2, §2.4b)",
		g.profile.overrun_unit_multiplier(g.unit_def("C299")), 2.0)
	g.phase = GameState.Phase.EXPLOITATION
	check("6.1a blocks exploitation overrun without an exploit box",
		[g.overrun_targets_for("C291").is_empty(), g.overrun_targets_for("C284").is_empty()], [true, true])
	g.phase = GameState.Phase.COMBAT


func _para_motorcycle() -> void:
	# C264 的进击资格与 FJR 突击资格分开。用实际落地逻辑验证 §2.5b 与 §2.6c。
	const KRAD := "C264"
	var unit := g.unit_def(KRAD)
	check("Krad / 7Flg can exploit and overrun without assault bonuses", [unit.desig, unit.formation, unit.exploit,
		unit.abilities.overrun, unit.assault, unit.abilities.assault_bonus],
		["Krad", "7Flg", true, true, false, false])
	_fixture()
	g.phase = GameState.Phase.MOVEMENT
	g._place_unit(KRAD, SOURCE, false)
	g._place_unit("C101", TARGET, false)
	g.invalidate_zoc()
	var attackers := g.overrun_attackers(KRAD, TARGET)
	var mixed := g.preview_combat(TARGET, attackers, true)
	check("mixed overrun doubles only FJR and loses the all-assault +2",
		[attackers.size(), mixed.get("attack"), mixed.get("roll_modifier")], [2, 8.0, 0])
	for mode in ["paradrop", "air_landing"]:
		_fixture()
		g.unit_state.clear()
		g.overrun_targets.clear()
		g.overrun_stacks.clear()
		g.overrun_units.clear()
		g.phase = GameState.Phase.AIR_DROP
		g.airdrop_mod._land({"mode": mode, "special": ""}, KRAD, SOURCE)
		if mode == "paradrop":
			g._place_unit("C100", TARGET, false)
			g.invalidate_zoc()
			g.phase = GameState.Phase.MOVEMENT
			check("Krad can use its one hex for a movement overrun", g.overrun_targets_for(KRAD).has(TARGET), true)
			g.phase = GameState.Phase.EXPLOITATION
			check("the drop turn blocks both exploitation movement and its overrun",
				[g.reachable(KRAD).is_empty(), g.overrun_targets_for(KRAD).is_empty()], [true, true])
			g.unit_state.erase("C100")
			g.invalidate_zoc()
			g.turn += 1
		g.phase = GameState.Phase.EXPLOITATION
		check("Krad can move normally in exploitation after " + mode, g.move_unit(KRAD, TARGET), true)
		g._place_unit("C100", SOURCE, false)
		g.invalidate_zoc()
		var roll := g.resolve_overrun(KRAD, SOURCE, true)
		check("Krad can overrun at printed strength in exploitation after " + mode,
			[roll.get("ok"), roll.get("attack"), roll.get("roll_modifier")], [true, 2.0, 0])
		g.air_done.erase(KRAD)


func _combat() -> void:
	_fixture()
	check("odds below left edge, exact 1:3, rounding and cap",
		[g.attack_column(1, 4).auto, g.attack_column(1, 3).index, g.attack_column(5, 2).index,
			g.attack_column(8, 1).index], [true, 0, 4, 6])
	var regular := g.combat_outcome_spans(6)
	var assault := g.combat_outcome_spans(6, 2)
	check("2d6 ranges on combat cards", [regular.front()["from"], regular.back()["to"],
		assault.front()["from"], assault.back()["to"], assault.back().result], [2, 12, 4, 14, "D4r5"])
	check("mixed overrun loses +2", g.profile.combat_roll_modifier(g, ["C284", "C100"], true), 0)
	for bonus in [false, true]:
		for total in range(2, 13):
			_fixture()
			var preview := g.preview_combat(TARGET, ["C284"], bonus)
			_force_roll(total)
			var d := g.roll_combat(TARGET, ["C284"], bonus)
			var modifier := 2 if bonus else 0
			var col := "2:1" if bonus else "1:1"
			check("CRT " + col + " natural " + str(total), [preview.odds, preview.roll_modifier,
				d.roll, d.roll_modifier, d.result], [col, modifier, total, modifier, g.profile.tables.crt_result(total + modifier, col)])
	_fixture("", ["City"])
	for uid in ["C276", "C286", "C286-2"]:
		g._place_unit(uid, SOURCE, false)
	_force_roll(12)
	var defender := g.roll_combat(TARGET, ["C284", "C276", "C286", "C286-2"])
	check("city defender keeps losses and ignores retreat",
		[defender.result, defender.def_loss, defender.def_retreat], ["D2r2", 2, 0])
	_fixture("", ["Open"], ["City"])
	_force_roll(2)
	var attacker := g.roll_combat(TARGET, ["C284"])
	check("city attacker keeps losses and ignores retreat",
		[attacker.result, attacker.atk_loss, attacker.atk_retreat], ["A2r1", 2, 0])
	g._place_unit("C276", FLANK, false)
	check("mixed-origin retreat omits the city only", g.combat_retreat_units(["C284", "C276"]), ["C276"])


func _air() -> void:
	var rules = g.profile.rules
	check("barrage applies the terrain DRM only to the first die",
		[rules.barrage_hits(4, 3, 1), rules.barrage_hits(4, 3, 2),
			rules.barrage_step_loss(4), rules.barrage_step_loss(5)], [true, false, false, true])
	check("AA rating is capped and ties hit", [rules.aa_result(6, 5, 6).hit, rules.aa_result(6, 4, 1).hit], [false, true])
	for roll in range(1, 7):
		var aa: Dictionary = rules.aa_result(4, 4, roll)
		check("AA loss " + str(roll), [aa.scatter, aa.ju52_loss, aa.step_loss], [true, int(roll >= 3), int(roll >= 5)])
	for pair in [["road_highway", -1], ["railroad", -2], ["road+railroad", -1], ["", -2]]:
		_fixture(pair[0])
		g.unit_state.clear()
		g.invalidate_zoc()
		check("air landing on " + pair[0], g.airdrop_mod.air_landing_modifier(TARGET), pair[1])
	for terrain in ["Orchard", "Marsh", "Woods", "City", "Village"]:
		g.hexes[TARGET]["terrains"] = [terrain]
		check("forbidden air landing " + terrain, g.airdrop_mod.air_landing_modifier(TARGET), -99)
	for adjusted in [0, 1, 2, 3]:
		var landing: Dictionary = rules.air_landing_result(adjusted + 1, -1)
		check("modified landing " + str(adjusted), [landing.ju52_loss, landing.scatter], [int(adjusted <= 2), adjusted <= 1])
	var air = g.airdrop_mod
	air.data = air.data.duplicate(true)
	air.data.airfields = [{"hex": TARGET, "cap": 3, "max": 4}]
	g.hexes[TARGET] = {"terrains": ["Open"], "airfield": true}
	air._prepare_airdrop()
	check("an airfield symbol enables its capacity", air.fields[TARGET]["cap"], 3)
	g.hexes[TARGET]["airfield"] = false
	air._prepare_airdrop()
	check("capacity data cannot restore an absent airfield", air.fields.has(TARGET), false)


func _victory() -> void:
	check("geography and transport hold no scoring schedules",
		[g.profile._map_features.has("routes"), g.profile.air_data.airfields.any(func(f): return f.has("vp"))],
		[false, false])
	var scenarios: Array = WorkCatalog.entry("fallschirmjaeger").scenarios
	for menu in scenarios:
		var expected: Array = {"5.1": [3, 4], "5.2": [3, 12], "5.3": [8, 26]}[menu.id]
		check(menu.id + " menu follows the victory schedule", [menu.targets.size(), menu.vpTotal], expected)
	var field: Dictionary = g.scenario.victory.airfields[0]
	g.set_control(field.hexes[0], "axis")
	var before := int(g.compute_vp().axis)
	field.vp += 2
	check("award comes from the victory rule only", int(g.compute_vp().axis), before + 2)
	g.set_control(field.hexes[0], "allied")
	check("recapture removes the entire award", int(g.compute_vp().axis), before - 5)
