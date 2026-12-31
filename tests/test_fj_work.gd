extends SceneTree

var failures := 0


func _init() -> void:
	call_deferred("_run")


func check(label: String, actual: Variant, expected: Variant) -> void:
	if actual == expected:
		print("PASS ", label)
	else:
		failures += 1
		print("FAIL ", label, ": got ", actual, ", expected ", expected)


func _match(sid: String) -> GameState:
	var state := GameState.new()
	check(sid + " loads", state.load_work("fallschirmjaeger", sid, 3401), true)
	return state


func _advance_air(state: GameState) -> bool:
	for i in 3:
		if state.phase == GameState.Phase.AIR_DROP:
			return true
		state.end_phase()
	return state.phase == GameState.Phase.AIR_DROP


func _choose_all(state: GameState, shoot: bool) -> int:
	var air = state.airdrop_mod
	var decisions := 0
	while decisions < 100:
		var pending: Dictionary = air.controls()["pending"]
		if pending.is_empty():
			break
		var hex := ""
		if pending["type"] == "terrainLoss":
			hex = str(pending["units"][0])
		elif pending["type"] == "aa" and shoot:
			hex = str(pending["options"][0])
		check("air choice accepted", air.confirm_choice(hex)["ok"], true)
		decisions += 1
	return decisions


func _run() -> void:
	_check_map_sources()
	var catalog := WorkCatalog.entry("fallschirmjaeger")
	check("FJ offers three local scenarios", [catalog["preview"], catalog["playable"],
		catalog["scenarios"].size()], [false, true, 3])
	for scenario in catalog["scenarios"]:
		check(scenario["id"] + " has the correct release flags",
			[scenario["preview"], scenario["playable"], scenario["localOnly"]], [false, true, false])
	check("registry default remains Rostov", WorkRegistry.default_id(), "rostov-41")
	var counts := {"5.1": [24, 24], "5.2": [18, 36], "5.3": [60, 72]}
	for sid in counts:
		var state := _match(sid)
		check(sid + " retains the original definitions and their printed copies", state.unit_defs.size(), 416)
		check(sid + " has 1916 playable map records", state.hexes.size(), 1916)
		check(sid + " unit setup resolves", state.unit_state.size(), state.scenario["units"].size())
		var air = state.airdrop_mod
		var seen := {}
		var loaded := true
		var refs: Array = state.scenario["units"].duplicate()
		for batch in state.scenario["reinforcements"]:
			refs.append_array(batch["units"])
		for row in refs:
			var uid: String = row["unitId"]
			loaded = loaded and state.unit_defs.has(uid) and not seen.has(uid)
			seen[uid] = true
		for key in ["paradrop", "paradropSupport", "air_landing", "seaplane"]:
			for row in air.scenario[key]:
				var uid: String = row["unitId"]
				var unit := state.unit_def(uid)
				if seen.has(uid) or unit.get("nation") != "ge":
					loaded = false
				if key == "paradrop" and unit.get("type") != "fj":
					loaded = false
				seen[uid] = true
		for row in air.scenario.get("conditionalAirLanding", {}).get("units", []):
			var uid: String = row["unitId"]
			loaded = loaded and state.unit_def(uid).get("nation") == "ge" and not seen.has(uid)
			seen[uid] = true
		check(sid + " setup, reinforcements and German air reserves use unique counters", loaded, true)
		check(sid + " printed platoon pool size", air.scenario["paradrop"].size(), counts[sid][0])
		check(sid + " scenario turns omit supply at start",
			[state.phase_sequence("axis").has(GameState.Phase.SUPPLY),
			state.phase_sequence("allied").has(GameState.Phase.SUPPLY)], [false, false])
		check(sid + " Dutch turn omits air insertion",
			state.phase_sequence("allied").has(GameState.Phase.AIR_DROP), false)
		check(sid + " reaches air insertion from air barrage", _advance_air(state), true)
		check(sid + " uses printed opening transport allocation",
			state.airdrop_available_points("airDrop"), counts[sid][1])

	var state := _match("5.1")
	var air = state.airdrop_mod
	# 2.1a 原文：The Germans have no Supply Phase on turns 1 and 2.
	# 没有补给阶段＝不判定，不是"断补给"（断补给只有判失败才会有）。
	check("2.1a no German supply phase means no out-of-supply judgement before turn three",
		[state.profile.unit_in_supply(state, "C272"), state.profile.supply_map_for(state, "axis")], [true, {}])
	_advance_air(state)
	var ids: Array = air.scenario["paradrop"]
	var one: String = ids[0]["unitId"]
	check("ordinary city drop rejected", air.queue_order(one, "13.18", "paradrop")["ok"], false)
	check("full-hex bridge rejected", air.queue_order(one, "6.25", "paradrop")["ok"], false)
	for i in 4:
		check("step within landing limit", air.queue_order(ids[i]["unitId"], "9.20", "paradrop")["ok"], true)
	check("fifth step rejected", air.queue_order(ids[4]["unitId"], "9.20", "paradrop")["ok"], false)
	for i in 4:
		air.cancel_order(ids[i]["unitId"])
	check("cancelling all orders releases transport capacity", air.airdrop_available_points("airDrop"), 24)
	check("historical setup queues 24 separate platoons", air.queue_historical(), 24)
	check("first two Village platoons go to Dordrecht",
		[air.airdrop_hex_for("C276"), air.airdrop_hex_for("C276-2")], ["12.18", "12.18"])
	check("third platoon uses its separate historical hex", air.airdrop_hex_for("C276-3"), "15.20")
	check("historical setup allocates 24 printed transport points", air.airdrop_available_points("airDrop"), 0)
	state.end_phase()
	check("unresolved orders hold the phase", state.phase, GameState.Phase.AIR_DROP)
	check("batch can be resolved", air.resolve_orders(), true)
	check("Dutch AA may choose its targets", _choose_all(state, false) > 0, true)
	check("all 24 historical platoons placed when AA is waived", state.air_done.size(), 24)
	check("repeated batch resolution rejected", air.resolve_orders(), false)
	state.end_phase()
	check("5.1 can enter movement", state.phase, GameState.Phase.MOVEMENT)
	var start: String = state.unit_state[one]["hex"]
	var reachable := state.reachable(one)
	check("jumpers have a one-hex move", reachable.size() > 1 and
		reachable.keys().all(func(hx): return HexGrid.distance(start, hx) <= 1), true)
	for hx in reachable:
		if hx != start:
			check("jumpers can move once", state.move_unit(one, hx), true)
			break
	check("jumpers have no second move", state.profile.movement_hex_limit(state, one), 0)
	check("jumpers cannot exploit", state.cannot_exploit(one), true)
	check("stacked AA cap", state.profile.rules.aa_points_capped(8), 4)
	check("miss is decided by the hit roll",
		state.profile.rules.aa_result(4, 5, 6)["scatter"], false)
	var aa: Dictionary = state.profile.rules.aa_result(4, 4, 6)
	check("loss uses its own roll", [aa["scatter"], aa["ju52_loss"], aa["step_loss"]], [true, 1, 1])
	check("city and village scatter losses are distinct",
		[state.profile.rules.scatter_step_loss("City"), state.profile.rules.scatter_step_loss("Village")], [2, 1])
	state.turn = 2
	state.phase = GameState.Phase.AIR_DROP
	state.begin_phase()
	check("turn two only uses leftover transport", air.airdrop_available_points("airDrop"), 0)
	state.turn = 3
	state.phase = GameState.Phase.AIR_DROP
	state.begin_phase()
	check("turn three restores the available transport fleet", air.airdrop_available_points("airDrop"), 24)
	check("turn three restores supply phase",
		[state.phase_sequence("axis").has(GameState.Phase.SUPPLY),
		state.phase_sequence("allied").has(GameState.Phase.SUPPLY)], [true, true])
	check("early landing restrictions expire", state.cannot_exploit(one), false)

	state = _match("5.3")
	air = state.airdrop_mod
	check("combined scenario reaches air stage", _advance_air(state), true)
	check("seaplanes land in partial water",
		air.queue_order("C299", "31.19", "seaplane")["ok"], true)
	check("seaplanes do not use the transport pool", air.airdrop_available_points("airDrop"), 72)
	check("full water hex is not an airport",
		air.queue_order("C292", "6.25", "air_landing")["ok"], false)
	var field := "58.21"
	var transports: Array = air.scenario["air_landing"]
	var blocked_uid := ""
	for uid in state.unit_defs:
		if not state.unit_state.has(uid) and state.unit_side(uid) == "allied":
			blocked_uid = uid
			break
	state._place_unit(blocked_uid, field, false)
	check("airport occupied by Allied units rejected",
		air.queue_order(transports[0]["unitId"], field, "air_landing")["ok"], false)
	state.unit_state.erase(blocked_uid)
	state.invalidate_zoc()
	for i in 8:
		check("accept load within Ockenburg Max",
			air.queue_order(transports[i]["unitId"], field, "air_landing")["ok"], true)
	check("reaching Max is allowed even if above normal CAP", air.airdrop_available_points("airDrop"), 64)
	check("airport Max is a hard cap",
		air.queue_order(transports[8]["unitId"], field, "air_landing")["ok"], false)
	check("combined batch starts resolution", air.resolve_orders(), true)
	check("over-CAP airport has a penalty", air.air_landing_modifier(field) <= -2, true)
	_choose_all(state, true)
	check("AA allocation and scatter complete", air.controls()["pending"].is_empty(), true)
	check("seaplanes join the land battle", state.is_alive("C299"), true)
	check("seaplane infantry can move normally", state.profile.movement_hex_limit(state, "C299"), -1)
	state.turn = 5
	state.phase = GameState.Phase.AIR_DROP
	state.begin_phase()
	check("night skips air activity", state.phase, GameState.Phase.MOVEMENT)

	state = _match("5.2")
	_advance_air(state)
	air = state.airdrop_mod
	state.turn = 3
	state.phase = GameState.Phase.AIR_DROP
	state.begin_phase()
	check("turn-three jumper scheduled",
		air.queue_order("C273", "50.16", "paradrop")["ok"], true)
	air.resolve_orders()
	var pending: Dictionary = air.controls()["pending"]
	check("daytime late-wave scatter precedes AA", pending.get("kind"), "initial")
	check("FJ 伞兵散落译作飘散", str(pending.get("title", "")).contains("飘散"), true)
	check("FJ 散落标签为飘散", state.profile.scatter_label(), "飘散")
	check("late-wave abort is allowed", air.confirm_choice("")["ok"], true)
	check("abort returns unit to reserve", not state.unit_state.has("C273"), true)
	check("abort disallows retry this turn", not air.airdrop_roster().has("C273"), true)
	state.turn = 4
	state.phase = GameState.Phase.AIR_DROP
	state.begin_phase()
	check("aborted jumper returns on next day turn", air.airdrop_roster().has("C273"), true)

	_check_landing_losses()
	_check_airdrop_overstack_checked()
	_check_support_barrage()
	_check_scatter_field_load()
	_check_airlanding_control()
	state = _match("5.3")
	state.turn = 4
	state.active_side = "allied"
	state.phase = GameState.Phase.REINFORCEMENT
	state.begin_phase()
	var groups := state.reinforcement_groups_for("allied")
	var paid: Dictionary = groups.filter(func(group): return group["optional"])[0]
	var before := int(state.compute_vp()["axis"])
	check("allied player can take optional reinforcements",
		state.resolve_reinforcement(paid["index"], "enter"), true)
	check("taking one optional group awards its cost once",
		int(state.compute_vp()["axis"]) - before, 2)
	state.turn = 5
	state.phase = GameState.Phase.REINFORCEMENT
	state.begin_phase()
	groups = state.reinforcement_groups_for("allied")
	paid = groups.filter(func(group): return group["optional"])[0]
	before = int(state.compute_vp()["axis"])
	check("allied player can decline an optional group",
		state.resolve_reinforcement(paid["index"], "decline"), true)
	check("declining a group costs no VP", int(state.compute_vp()["axis"]), before)
	state.turn = 6
	state.phase = GameState.Phase.MOVEMENT
	state.unit_state["C029"]["hex"] = "56.32"
	check("Queen can evacuate from a printed port", state.profile.evacuate(state, "C029"), true)
	check("May 11 evacuation is worth one German VP", int(state.compute_vp()["axis"]) - before, 1)
	check("scenario tracks all five victory bands", state.scenario["victory"]["thresholds"].size(), 5)
	state.turn = 15
	state.active_side = "axis"
	state.phase = GameState.Phase.DG_REMOVAL
	state.reinforcement_hold_pending = false
	state.end_phase()
	check("no Dutch player turn on turn 15", state.game_over, true)

	await _check_preview_ui()
	print("FJ WORK fails=", failures)
	quit(1 if failures else 0)


func _check_landing_losses() -> void:
	var state := _match("5.3")
	_advance_air(state)
	state.unit_state.clear()
	state.control.clear()
	state.invalidate_zoc()
	var air = state.airdrop_mod
	var probe := RandomNumberGenerator.new()
	for seed in range(1, 100):
		probe.seed = seed
		if probe.randi_range(1, 6) == 1:
			state.rng.seed = seed
			break
	check("isolated airfield accepts the transport",
		air.queue_order("C292", "30.24", "air_landing")["ok"], true)
	air.resolve_orders()
	var ledger: Dictionary = state.vp_ledger["airlift"]
	check("Air Landing Table records a transport loss", ledger["lost"], 1)
	check("unsuccessful roll on an airport places a wreck", ledger["wrecks"].has("30.24"), true)
	check("wreck affects the next airport landing roll", air.air_landing_modifier("30.24"), -1)
	check("table-driven repeat scatter is offered", air.controls()["pending"].get("kind"), "landing")
	check("player can abort a diverting transport", air.confirm_choice("")["ok"], true)
	check("Air Landing Table itself causes no troop losses", state.unit_state.has("C292"), false)

	state = _match("5.1")
	_advance_air(state)
	state.unit_state.clear()
	state.control.clear()
	state._place_unit("C004", "9.22", false)
	state._place_unit("C008", "9.22", false)
	state.invalidate_zoc()
	air = state.airdrop_mod
	for seed in range(1, 100):
		probe.seed = seed
		if probe.randi_range(1, 6) <= 4 and probe.randi_range(1, 6) >= 5:
			state.rng.seed = seed
			break
	check("AA test jumper can target an adjacent landing hex",
		air.queue_order("C272", "9.20", "paradrop")["ok"], true)
	air.resolve_orders()
	check("first gun allocates to the landing hex", air.confirm_choice("9.20")["ok"], true)
	check("second gun allocates to the same hex", air.confirm_choice("9.20")["ok"], true)
	check("two guns stack up to four points on the hex", air.aa_rating("9.20"), 4)
	check("successful AA records the transport loss", state.vp_ledger["airlift"]["lost"], 1)
	check("successful AA can eliminate the jumper before placement", not state.is_alive("C272"), true)
	state.active_side = "allied"
	state.phase = GameState.Phase.BARRAGE
	state.begin_phase()
	state._place_unit("C044", "10.18", false)
	state._place_unit("C274", "10.21", false)
	state.invalidate_zoc()
	check("FJ ranged artillery can fire in the ground barrage phase",
		state.barrage_targets("C044").has("10.21"), true)


## SCS 4.0a：堆叠只在移动/进击阶段末拆。FJ 空降落场叠出来的超额不在空降阶段末
## 消灭，要到本方移动阶段末才由拥有者拆分（同 INS 1.5、AFB 1.5 口径）。
func _check_airdrop_overstack_checked() -> void:
	var state := _match("5.3")
	_advance_air(state)
	check("air drop phase reached", state.phase, GameState.Phase.AIR_DROP)
	state.unit_state.clear()
	state.control.clear()
	state.invalidate_zoc()
	for uid in ["C272", "C273", "C274", "C275", "C276", "C277"]:
		state._place_unit(uid, "57.04", false)
	state.invalidate_zoc()
	state.end_phase()
	check("air drop end leaves the landing overstack alone",
		[state.phase_key(), state.has_overstack_pending("axis")], ["movement", false])
	state.end_phase()
	check("movement end asks to split the landing overstack",
		[state.phase_key(), state.has_overstack_pending("axis")], ["movement", true])


## FJ 伞降/机降重武器带 abilities.barrage 与弹幕值，但数据上不是正规炮兵；
## 弹幕入口必须把它们当作可弹幕单位，同时不改变其普通战斗/突袭资格。
func _check_support_barrage() -> void:
	var state := _match("5.3")
	state.unit_state.clear()
	state.control.clear()
	state.invalidate_zoc()
	state.active_side = "axis"
	state.phase = GameState.Phase.BARRAGE
	state.turn = 2
	state.begin_phase()
	state._place_unit("C303", "20.20", false)
	state._place_unit("C100", "20.22", false)
	state.invalidate_zoc()
	check("FJ support weapon is not a regular artillery counter", [state.is_artillery("C303"), state.can_barrage("C303")], [false, true])
	check("FJ airborne support weapon can barrage in range",
		[state.barrage_targets("C303").has("20.22"),
		state.barrage_units_for_target("20.22", "axis").has("C303")], [true, true])


## FJ 2.6a：飘散改到别的机场 / 非机场格，或中止/被击毁时，原机场的 Ju-52 容量预占应归还。
func _check_scatter_field_load() -> void:
	var state := _match("5.3")
	_advance_air(state)
	state.unit_state.clear()
	state.control.clear()
	state.invalidate_zoc()
	var air = state.airdrop_mod
	var probe := RandomNumberGenerator.new()
	var seed6 := 0
	for seed in range(1, 200):
		probe.seed = seed
		if probe.randi_range(1, 6) == 6:
			seed6 = seed
			break
	check("found roll-6 seed", seed6 > 0, true)
	var ledger: Dictionary = state.vp_ledger["airlift"]
	ledger["fieldLoad"] = {"58.21": 6}
	ledger["wrecks"] = {}
	ledger["fieldLoad"]["30.24"] = 0
	var order := {"uid": "C292", "hex": "30.24", "mode": "air_landing", "special": "",
		"cost": 2, "capacityHex": "58.21", "aborted": false, "landed": false, "gone": false}
	state.rng.seed = seed6
	air._resolve_air_landing(order)
	check("diverted transport lands at new airfield", bool(order.get("landed", false)), true)
	check("diverted transport releases old airfield load and claims new one",
		[int(ledger["fieldLoad"]["58.21"]), int(ledger["fieldLoad"]["30.24"])], [4, 2])
	var order2 := {"uid": "C293", "hex": "20.20", "mode": "air_landing", "special": "",
		"cost": 2, "capacityHex": "58.21", "aborted": false, "landed": false, "gone": false}
	state.rng.seed = seed6
	air._resolve_air_landing(order2)
	check("transport landed off-airfield releases airfield load",
		[int(ledger["fieldLoad"]["58.21"]), bool(order2.get("landed", false))], [2, true])
	var order3 := {"uid": "C294", "hex": "58.21", "mode": "air_landing", "special": "",
		"cost": 2, "capacityHex": "58.21", "aborted": false, "landed": false, "gone": false}
	air._abort(order3)
	check("aborted transport releases airfield load", int(ledger["fieldLoad"]["58.21"]), 0)


func _check_map_sources() -> void:
	for sid in ["5.1", "5.2", "5.3"]:
		var g := _match(sid)
		var profile = g.profile
		var expected := 0
		var symmetric := true
		for crossing in profile._ferry_records:
			var a: String = profile._editor_hex(crossing["hex_a"])
			var b: String = profile._editor_hex(crossing["hex_b"])
			if profile.in_play_area(a) and profile.in_play_area(b):
				expected += 2
				symmetric = symmetric and profile._printed_ferry(a, b) == crossing \
					and profile._printed_ferry(b, a) == crossing
		var actual := 0
		for links in profile._ferries.values():
			actual += links.size()
		check(sid + " loads every in-area ferry in both directions", [actual, symmetric], [expected, true])
		if sid == "5.1":
			var city_names := 0
			var airfield_names := 0
			var fort_names := 0
			for cell in g.hexes.values():
				if str(cell.get("city_name", "")) != "":
					city_names += 1
				if str(cell.get("airfield_name", "")) != "":
					airfield_names += 1
				if str(cell.get("fort_name", "")) != "":
					fort_names += 1
			check("map preserves source place names",
				[city_names, airfield_names, g.hexes["12.17"].get("city_name", ""),
				g.hexes["30.24"].get("airfield_name", "")],
				[250, 4, "Dordrecht", "Waalhaven Airfield"])
			check("map preserves source fort names only",
				[fort_names, g.hexes["8.33"].get("fort_name", ""),
				g.hexes["16.35"].get("fort_name", ""), g.hexes["56.32"].get("fort_name", "")],
				[1, "Fort Noordschans", "", ""])
		if sid != "5.3":
			continue
		check("old scenario ferry overrides are absent", g.scenario.has("additionalFerries"), false)
		# §5.3 荷兰初设把 2-10-6 AA (Z/Wa/2) 摆在 32.23。该格须是地面可进攻进入的陆地
		# 格（2026-12-16 用户定：Open + 2 封锁边 + 3 大河边，不是自动阈值判出的整水格）。
		check("32.23 is land with a red major-river bank, not full water",
			[g.hexes["32.23"]["terrain"], g.hexes["32.23"].get("water", false),
				profile._ship_side(g, "32.23", "NW")], ["Open", false, true])
		check("the Dutch AA printed at 32.23 can be attacked",
			[g.unit_state["C014"]["hex"], profile.attack_entry_allowed(g, "", "", "32.23")],
			["32.23", true])
		# 2026-12-16 用户目检：29.21、32.19 的红边压在市区街块/码头岸线上，实际没有河，
		# 不能当航道，但红边本身保留（地面仍按禁止通行）。
		check("red sides over dry city blocks do not make ships navigable",
			[profile._ship_water(g, "29.21"), profile._ship_water(g, "32.19"),
				profile._ship_side(g, "29.21", "SE"), profile._ship_side(g, "32.19", "SW")],
			[false, false, false, false])
		var train: Dictionary = g.due_reinforcements.filter(func(b): return b.has("railEntryArea"))[0]
		var ship: Dictionary = g.due_reinforcements.filter(func(b): return b.has("entryZone"))[0]
		# Test the input contract on a private map, independent of any particular export.
		g.hexes = g.hexes.duplicate()
		g.hexes["9.20"] = {"hexsides": {"N": "railroad"}}
		g.hexes["9.21"] = {"hexsides": {"S": "railroad", "W": "major_river"}, "partial_water": true}
		g.hexes["9.22"] = {"hexsides": {"N": "canal"}, "water": true}
		g.hexes["9.23"] = {"hexsides": {"S": "canal"}}
		g.entry_areas[train["railEntryArea"]]["hexes"] = ["9.20", "9.23"]
		profile._map_features[ship["entryZone"]] = ["9.20", "9.21", "9.22", "9.23"]
		profile._bind_map_features(g)
		check("train needs rail, ships accept whole and partial water but not a canal",
			[train["hexes"], ship["hexes"]], [["9.20"], ["9.21", "9.22"]])
		check("open water excludes ground, partial water permits ground",
			[profile.attack_entry_allowed(g, "", "", "9.22"), profile.attack_entry_allowed(g, "", "", "9.21")],
			[false, true])
		g.hexes["9.22"]["full_hex_bridge"] = true
		check("a bridge deck carries ground units", profile.attack_entry_allowed(g, "", "", "9.22"), true)
		# §3.4a：De Twee Gezusters 第 9 回合只能进 8.28 或 15.35（印面增援表写 Any Sea hex，
		# 专门条文优先），Christian Cornelis 仍按 Any Sea hex。
		var twee: Array = g.due_reinforcements.filter(func(b):
			return str(b.get("entryZone", "")) == "deTweeBerths")
		check("3.4a De Twee Gezusters berths at 8.28 or 15.35",
			[twee.size(), (twee[0]["hexes"] as Array) if not twee.is_empty() else []],
			[1, ["8.28", "15.35"]])
		check("Christian Cornelis keeps Any Sea hex", g.due_reinforcements.any(func(b):
			return str(b.get("entryZone", "")) == "northSea" and (b.get("units", []) as Array).any(
				func(u): return str(u["unitId"]) == "C021")), true)


func _check_airlanding_control() -> void:
	# 2.6：机降只禁止“机场内有敌军”；己方单位在场不够抵消敌军，敌防空射程也不拦机降。
	var s := _match("5.3")
	_advance_air(s)
	var air = s.airdrop_mod
	var german := ""
	for uid in s.unit_defs:
		if s.unit_side(str(uid)) == "axis" and not s.unit_state.has(str(uid)):
			german = str(uid)
			break
	s._place_unit(german, "49.16", false)
	var blocked: Dictionary = air.queue_order("Ypenburg", "49.16", "air_landing")
	check("2.6 air landing rejected while enemy still occupies the airfield",
		blocked["ok"], false)
	check("supply head enemy-occupied reason identifies control area",
		str(blocked.get("reason", "")).contains("控制区"), true)
	check("supply head enemy-occupied reason does not blame AA range",
		str(blocked.get("reason", "")).contains("防空"), false)
	for uid in s.hex_units("49.16"):
		if s.unit_side(uid) == "allied":
			s.unit_state[uid]["eliminated"] = true
	s.invalidate_zoc()
	check("friendly-held Ypenburg is still under Dutch AA range",
		air.field_controlled("49.16"), false)
	check("selecting a supply head targets its own airfield",
		[air.airdrop_hex_for("Ypenburg"), air.supply_head_info("Ypenburg").get("field")],
		["49.16", "Ypenburg"])
	var ypen: Dictionary = air.queue_order("Ypenburg", "49.16", "air_landing")
	check("2.6 air landing supply allowed with friendly unit despite enemy AA",
		ypen["ok"], true)
	check("AA-threatened supply head warns about 1.8b/2.7c AA effect",
		str(ypen.get("note", "")).contains("防空火力影响"), true)
	check("supply AA warning states automatic abort on hit",
		str(ypen.get("note", "")).contains("自动中止入场"), true)
	air.cancel_order("Ypenburg")
	var enemy_control: Dictionary = air.queue_order("Valkenburg", "57.04", "air_landing")
	check("2.6 enemy-controlled empty airfield is still usable",
		enemy_control["ok"], true)
	check("enemy-controlled empty landing explains control status",
		str(enemy_control.get("note", "")).contains("敌方控制"), true)
	air.cancel_order("Valkenburg")
	var wrong: Dictionary = air.queue_order("Ypenburg", "57.04", "air_landing")
	check("2.7b airfield supply head only lands at its own airfield",
		wrong["ok"], false)
	check("2.7b wrong-airfield reason names both the required and clicked fields",
		str(wrong.get("reason", "")).contains("Ypenburg（49.16）")
			and str(wrong.get("reason", "")).contains("Valkenburg（57.04）"), true)
	var probe_order := {"uid": "Ypenburg", "hex": "49.16", "mode": "air_landing",
		"cost": 10, "capacityHex": "", "aborted": false, "landed": false,
		"gone": false, "special": ""}
	air._abort(probe_order, "受敌方防空火力影响")
	check("AA-aborted supply head log names anti-aircraft fire",
		s.log_lines[-1].contains("受敌方防空火力影响"), true)
	# 5.2 明写 3 个机场补给站“all except Waalhaven”；普通 22 LL 机降仍可进 Waalhaven。
	var s2 := _match("5.2")
	_advance_air(s2)
	var air2 = s2.airdrop_mod
	check("5.2 has no Waalhaven air supply head", air2.heads.has("Waalhaven"), false)
	check("5.2 Ypenburg supply head cannot land at Waalhaven",
		air2.queue_order("Ypenburg", "30.24", "air_landing")["ok"], false)
	check("5.2 Waalhaven is outside the Den Haag play area", air2._on_map("30.24"), false)
	# 5.3 全图：Waalhaven 有机场补给站，且普通机降可落 Waalhaven。
	var s3 := _match("5.3")
	_advance_air(s3)
	var air3 = s3.airdrop_mod
	check("5.3 includes the Waalhaven air supply head", air3.heads.has("Waalhaven"), true)
	for uid in s3.hex_units("30.24"):
		if s3.unit_side(uid) == "allied":
			s3.unit_state[uid]["eliminated"] = true
	s3.invalidate_zoc()
	check("5.3 Waalhaven supply head lands at 30.24",
		air3.queue_order("Waalhaven", "30.24", "air_landing")["ok"], true)


func _check_preview_ui() -> void:
	var home = load("res://home.tscn").instantiate()
	root.add_child(home)
	await process_frame
	home._select_work("fallschirmjaeger")
	check("the tutorial is preselected in the home menu", home.selected_scenario, "5.1")
	home._launch_solo()
	await process_frame
	var app = home.get_node_or_null("Main")
	check("the local tutorial launches from the menu", app != null, true)
	if app == null:
		return
	check("the printed FJ turn-marker assets load", app.board.turn_marker_textures.size(), 2)
	app.state.end_phase()
	check("reorganization precedes the air-support phase",
		app.state.phase, GameState.Phase.PRE_BARRAGE)
	app._air_open = false
	app._refresh()
	await process_frame
	await process_frame
	check("air support is pinned even after a previous roster was closed",
		[app.air_window.visible, app.air_open_button.visible, app.air_close_button.visible], [true, false, false])
	check("compact support leaves space for two rows", [app.air_list.get_child(0).columns,
		app.air_list.get_parent().size.y >= 75, app.air_window.size.y < 190], [8, true, true])
	# 临时用满额机群检查第二行的选中框，随即恢复教学剧本的两架飞机。
	var ledger: Dictionary = app.state.profile.air_support._ledger()
	var reserve: Dictionary = ledger.reserve
	var budget: int = ledger.budget
	ledger.reserve = {}
	ledger.budget = 15
	for group in [["Ju-87b", 6], ["Ju-88a", 6], ["He-111h", 3]]:
		for i in group[1]:
			ledger.reserve["%s %d" % [group[0], i + 1]] = group[0]
	app._refresh()
	await process_frame
	await process_frame
	var compact_size: Vector2 = app.air_window.size
	app.state.profile.air_support.airdrop_select("He-111h 3")
	app._refresh()
	await process_frame
	await process_frame
	check("15 aircraft fit without a scrollbar when the last one is selected",
		[app._air_cells.size(), app.air_list.get_parent().get_v_scroll_bar().visible, app.air_window.size],
		[15, false, compact_size])
	ledger.reserve = reserve
	ledger.budget = budget
	app.state.profile.air_support.airdrop_select("Ju-87b 1")
	app._refresh()
	check("targeting a plane needs no method dropdown", app.air_plan_mode.visible, false)
	app._on_hex_clicked("4.26")
	check("an aircraft can be assigned to a map target through the UI",
		app.state.profile.air_support.controls()["planned"].get("Ju-87b 1", {}).get("hex"), "4.26")
	check("planned aircraft sprite sits in its target hex",
		app.board.air_orders.any(func(e): return str(e.get("hex", "")) == "4.26" \
			and e.get("texture", null) != null), true)
	check("air planning window is labelled as an air strike",
		app.air_points_label.text.begins_with("空袭"), true)
	app.air_plan_resolve.pressed.emit()
	var pending_clicked := false
	for i in 20:
		var pending: Dictionary = app.state.profile.air_support.controls()["pending"]
		if pending.is_empty():
			break
		if pending.get("type") == "aa":
			check("defender AA replaces the air-support window",
				[app.air_window.visible, app.air_aa_window.visible], [false, true])
			check("AA window is labelled for the defending side",
				app.air_aa_title.text.contains("防空"), true)
			check("AA window hides the point/hex explanation",
				app.air_aa_text.visible, false)
		var options: Array = pending.get("options", [])
		if pending.get("type") == "aaGuns":
			app.state.profile.air_support.commit_aa_guns(
				str(pending.get("hex", "")), options.duplicate())
		elif not pending_clicked and not options.is_empty():
			var before := pending.duplicate(true)
			app._on_hex_clicked(str(options[0]))
			pending_clicked = true
			check("air-support pending accepts a board click",
				app.state.profile.air_support.controls()["pending"] != before, true)
			var guns_pending: Dictionary = app.state.profile.air_support.controls()["pending"]
			if str(guns_pending.get("type", "")) == "aaGuns":
				check("air-support interception opens the same gun cards",
					app.air_aa_guns.get_child_count() > 0, true)
				check("air-support AA window stays on the left",
					app.air_aa_window.position.x <= 12.0, true)
				app._aa_toggle_gun(str(guns_pending["options"][0]))
				check("air-support selected AA gun is highlighted on the board",
					app.board.selected_units.has(str(guns_pending["options"][0])), true)
		elif pending.get("type") == "aa":
			app.air_aa_pass.pressed.emit()
		else:
			app.air_plan_pass.pressed.emit()
	check("air-support orders are resolved before transport",
		app.state.profile.air_support.end_phase_block(), "")
	check("FJ UI can enter air operations normally", _advance_air(app.state), true)
	app._air_open = true
	app._refresh()
	check("air planning window can be collapsed", [app.air_window.visible,
		app.air_close_button.visible, app.air_open_button.visible], [true, true, false])
	app.state.airdrop_select("C272")
	app._refresh()
	check("air method is available for map selection", app._air_plan_choice(), "paradrop")
	app._on_hex_clicked("9.20")
	check("clicking a hex records the planned landing",
		app.state.airdrop_mod.airdrop_hex_for("C272"), "9.20")
	var nxt := str(app.state.drop_selected)
	check("FJ 安排后自动选中下一枚", nxt != "" and nxt != "C272", true)
	check("FJ 自动选中的下一枚可继续安排",
		bool(app.state.airdrop_can_drop(nxt).get("ok", false)), true)
	app.air_plan_history.pressed.emit()
	app.air_plan_resolve.pressed.emit()
	var drop_clicked := false
	for i in 20:
		var pending: Dictionary = app.state.airdrop_mod.controls()["pending"]
		if pending.is_empty():
			break
		if pending["type"] == "terrainLoss":
			app.air_list.get_child(0).pressed.emit()
			continue
		var options: Array = pending.get("options", [])
		if not drop_clicked and pending["type"] == "scatter" and not options.is_empty():
			var before := pending.duplicate(true)
			app._on_hex_clicked(str(options[0]))
			drop_clicked = true
			check("airdrop pending accepts a board click",
				app.state.airdrop_mod.controls()["pending"] != before, true)
		else:
			app.air_plan_pass.pressed.emit()
	check("the UI resolves all 24 counters", app.state.air_done.size(), 24)
	home.queue_free()
	await process_frame
	await process_frame
