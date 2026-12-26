extends SceneTree

## INS 审查修复回归：剧本空袭规则、历史方案弹药空投、1.12a 入场当回合道路行军。
## 只使用真实 data/works/ins 与 GameState，不另造规则值。

var fails := 0


func _init() -> void:
	call_deferred("_run")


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


func load_scenario(sid: String, turn := 1):
	var gs = load("res://scripts/core/game_state.gd").new()
	gs.load_work("it-never-snows", sid, 0)
	gs.turn = turn
	return gs


func expected_roll(seed: int, dice: int, divisor: int) -> int:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var raw := 0
	for i in dice:
		raw += rng.randi_range(1, 6)
	return int(floor(float(raw) / float(divisor)))


func _run() -> void:
	# 5.5–5.12：骰数、除数、单方限制与 1.11 基线。
	var cases := [
		{"sid": "5.5", "ad": 1, "gd": 1, "adiv": 2, "gdiv": 2, "aok": true, "gok": true},
		{"sid": "5.6", "ad": 1, "gd": 1, "adiv": 3, "gdiv": 3, "aok": true, "gok": true},
		{"sid": "5.7", "ad": 1, "gd": 1, "adiv": 2, "gdiv": 2, "aok": true, "gok": true},
		{"sid": "5.8", "ad": 2, "gd": 2, "adiv": 3, "gdiv": 3, "aok": true, "gok": true},
		{"sid": "5.9", "ad": 2, "gd": 1, "adiv": 3, "gdiv": 3, "aok": false, "gok": true},
		{"sid": "5.10", "ad": 2, "gd": 1, "adiv": 2, "gdiv": 2, "aok": true, "gok": true},
		{"sid": "5.11", "ad": 2, "gd": 1, "adiv": 3, "gdiv": 3, "aok": true, "gok": false},
		{"sid": "5.12", "ad": 2, "gd": 1, "adiv": 2, "gdiv": 2, "aok": true, "gok": false},
	]
	for c in cases:
		var gs = load_scenario(str(c["sid"]))
		check(str(c["sid"]) + " allied dice", gs.profile.air_strike_dice("allied"), int(c["ad"]))
		check(str(c["sid"]) + " german dice", gs.profile.air_strike_dice("german"), int(c["gd"]))
		check(str(c["sid"]) + " allied divisor", gs.profile.air_strike_divisor("allied"), int(c["adiv"]))
		check(str(c["sid"]) + " german divisor", gs.profile.air_strike_divisor("german"), int(c["gdiv"]))
		check(str(c["sid"]) + " allied allowed", gs.profile.air_strike_side_allowed("allied"), bool(c["aok"]))
		check(str(c["sid"]) + " german allowed", gs.profile.air_strike_side_allowed("german"), bool(c["gok"]))
		# 真实掷骰入口，而不是只测 profile 查询。
		gs.air_rng.seed = 7123
		if bool(c["aok"]):
			gs._roll_air_strikes("allied")
			check(str(c["sid"]) + " allied rolled", int(gs.barrage.air_available.get("allied", 0)),
				mini(expected_roll(7123, int(c["ad"]), int(c["adiv"])), 10))
		else:
			gs._roll_air_strikes("allied")
			check(str(c["sid"]) + " allied blocked", int(gs.barrage.air_available.get("allied", 0)), 0)
		gs.air_rng.seed = 9911
		if bool(c["gok"]):
			gs._roll_air_strikes("german")
			check(str(c["sid"]) + " german rolled", int(gs.barrage.air_available.get("german", 0)),
				mini(expected_roll(9911, int(c["gd"]), int(c["gdiv"])), 5))
		else:
			gs._roll_air_strikes("german")
			check(str(c["sid"]) + " german blocked", int(gs.barrage.air_available.get("german", 0)), 0)

	# 没有 airStrikeRule 的剧本保持 1.11 基线。
	var base = load_scenario("5.1")
	check("5.1 baseline allied dice", base.profile.air_strike_dice("allied"), 2)
	check("5.1 baseline german dice", base.profile.air_strike_dice("german"), 1)
	check("5.1 baseline divisor", base.profile.air_strike_divisor("allied"), 1)

	# 5.9/5.10/5.11 历史方案 T4+：名册空了仍要有仅弹药窗口与可投点。
	var gs = load_scenario("5.9", 4)
	check("5.9 choose historical", gs.dz_choose("historical"), true)
	check("5.9 historical no points", gs.air_no_points, true)
	check("5.9 T4 ammo-only window", gs.airdrop_ammo_only_window(), true)
	gs.air_schedule = []
	check("5.9 empty roster still has work", gs.airdrop_has_work(), true)
	check("5.9 synthetic ammo row", gs.airdrop_rows().any(
		func(r): return bool(r.get("ammoOnly", false))), true)
	gs.air_points = {"airDrop": 1, "glider": 0}
	gs.air_spent = {"airDrop": 0, "glider": 0}
	var ammo: Dictionary = gs.airdrop_ammo_point("airDrop", "1ABN-DIV", 1, 2, 3)
	check("5.9 ammo drop accepted", bool(ammo.get("ok", false)), true)
	check("5.9 ammo point spent", int(gs.air_spent.get("airDrop", 0)), 1)

	# 5.12 / 5.2 没有“历史方案仅弹药”原文，不能凭空开窗口。
	var gs12 = load_scenario("5.12", 4)
	gs12.air_schedule = []
	check("5.12 no ammo-only window", gs12.airdrop_ammo_only_window(), false)
	check("5.12 no empty airdrop phase", gs12.airdrop_has_work(), false)
	var gs2 = load_scenario("5.2", 4)
	gs2.air_schedule = []
	check("5.2 no ammo-only window", gs2.airdrop_ammo_only_window(), false)
	check("5.2 no empty airdrop phase", gs2.airdrop_has_work(), false)

	# 1.12a：入场区堆叠只有入场当回合可逐个道路行军。
	var gs4 = load_scenario("5.4", 6)
	check("5.4 has entry area A", gs4.entry_areas.has("A"), true)
	var ahx := str((gs4.entry_areas["A"].get("hexes", []) as Array)[0])
	check("5.4 area A is road", gs4._hex_has_road(ahx), true)
	var picked: Array = []
	for uid in gs4.unit_defs:
		if picked.size() >= 2:
			break
		var d: Dictionary = gs4.unit_defs[uid]
		if str(d.get("side", "")) != "allied":
			continue
		if bool(d.get("movement_na", false)) or str(d.get("movement", "")).to_lower() == "na":
			continue
		if gs4.unit_state.has(uid):
			continue
		picked.append(str(uid))
	check("5.4 picked two allied units", picked.size(), 2)
	for uid in picked:
		gs4._place_unit(uid, ahx, false)
		gs4._mark_reinforcement_arrival(uid, ahx)
	check("5.4 entry turn recorded", int(gs4.unit_state[picked[0]]["entry_turn"]), int(gs4.turn))
	check("5.4 stack at A", gs4.stack_count(ahx, "allied"), 2)
	gs4.active_side = "allied"
	gs4.phase = gs4.Phase.ROAD_MARCH
	check("5.4 entry-turn unit not stacked-blocked",
		gs4.road_march_blockers(str(picked[0])).has("stacked"), false)
	check("5.4 entry-turn unit has path", gs4.reachable(str(picked[0])).is_empty(), false)
	gs4.unit_state[picked[0]]["entry_turn"] = int(gs4.turn) - 1
	check("5.4 later-turn unit stacked-blocked",
		gs4.road_march_blockers(str(picked[0])).has("stacked"), true)
	check("5.4 later-turn unit no road march", gs4.reachable(str(picked[0])).is_empty(), true)

	# 真实增援批次入口：_place_batch 落位时同样要记入场回合。
	var gsu = load_scenario("5.4", 7)
	var batch: Dictionary = (gsu.scenario.get("reinforcements", []) as Array)[0]
	gsu.turn = 7
	var landed: Dictionary = gsu._place_batch(batch, "allied")
	check("5.4 actual batch landed", int(landed.get("placed", 0)) > 0, true)
	if int(landed.get("placed", 0)) > 0:
		var brid := str((landed.get("landed", []) as Array)[0])
		check("5.4 actual batch entry turn", int(gsu.unit_state[brid].get("entry_turn", -1)), 7)
		check("5.4 actual batch is in entry area", gsu._in_entry_area("allied",
			str(gsu.unit_state[brid].get("hex", ""))), true)

	print("RESULT fails=", fails)
	quit(0 if fails == 0 else 1)
