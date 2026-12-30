extends SceneTree

## 罗斯托夫开局胜利点归属：地点级整组同属一方，盘面用红/蓝识别。

var fails := 0


func _init() -> void:
	call_deferred("_run")


func check(label: String, got, want) -> void:
	var ok: bool = got == want
	if ok:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _assert_locations(gs, expected: Dictionary) -> void:
	var locs: Array = gs.scenario.get("victory", {}).get("locations", [])
	var seen := 0
	for loc in locs:
		if bool(loc.get("entryOnly", false)):
			continue
		var name := str(loc.get("name", ""))
		if not expected.has(name):
			fails += 1
			print("FAIL  unexpected location ", name)
			continue
		seen += 1
		for hx in loc.get("hexes", []):
			check("%s %s" % [name, hx], gs.control_of(str(hx)), expected[name])
	check("locations checked", seen > 0, true)


func _assert_holders(gs, expected: Dictionary) -> void:
	var owner_by_hex := {}
	var locs: Array = gs.scenario.get("victory", {}).get("locations", [])
	for loc in locs:
		if bool(loc.get("entryOnly", false)):
			continue
		var name := str(loc.get("name", ""))
		if not expected.has(name):
			continue
		for hx_raw in loc.get("hexes", []):
			owner_by_hex[str(hx_raw)] = expected[name]
	for uid in gs.unit_state.keys():
		var hx := str(gs.unit_state[uid].get("hex", ""))
		if owner_by_hex.has(hx):
			check("holder %s %s" % [uid, hx], gs.unit_side(str(uid)), owner_by_hex[hx])


func _run() -> void:
	var gs = load("res://scripts/core/game_state.gd").new()

	var all_soviet := {}
	for name in ["Rostov", "Bataysk", "Novocherkassk", "Taganrog", "Stalino",
			"Malochistyakovo", "Kuybyschevo", "Uspenskaya", "Bolshekrepinskaya",
			"Krasny Luch", "Shakhty", "Novoshakhtinsk", "Sverdlovsk"]:
		all_soviet[name] = "soviet"
	all_soviet["Krym"] = "soviet"

	check("load 2.1", gs.load_work("rostov-41", "2.1"), true)
	_assert_locations(gs, all_soviet)
	_assert_holders(gs, all_soviet)
	check("load 2.2", gs.load_work("rostov-41", "2.2"), true)
	_assert_locations(gs, all_soviet)
	_assert_holders(gs, all_soviet)

	var owners_23 := {
		"Rostov": "soviet", "Bataysk": "soviet", "Novocherkassk": "soviet",
		"Taganrog": "axis", "Stalino": "axis", "Malochistyakovo": "axis",
		"Kuybyschevo": "axis", "Uspenskaya": "axis",
		"Bolshekrepinskaya": "axis", "Krasny Luch": "soviet",
		"Shakhty": "soviet", "Novoshakhtinsk": "soviet", "Sverdlovsk": "soviet",
	}
	check("load 2.3", gs.load_work("rostov-41", "2.3"), true)
	_assert_locations(gs, owners_23)
	_assert_holders(gs, owners_23)

	# 2.4 苏军反攻：罗斯托夫一带与西侧归德军；Novocherkassk(54.13) 与
	# Shakhty/Novoshakhtinsk/Sverdlovsk 在苏军战线后方，按 initialOwner 归苏军。
	var owners_24 := {
		"Rostov": "axis", "Bataysk": "soviet", "Novocherkassk": "soviet",
		"Taganrog": "axis", "Stalino": "axis", "Malochistyakovo": "axis",
		"Kuybyschevo": "axis", "Uspenskaya": "axis",
		"Bolshekrepinskaya": "axis", "Krasny Luch": "soviet",
		"Shakhty": "soviet", "Novoshakhtinsk": "soviet", "Sverdlovsk": "soviet",
	}
	check("load 2.4", gs.load_work("rostov-41", "2.4"), true)
	_assert_locations(gs, owners_24)
	_assert_holders(gs, owners_24)

	# 四作统一口径：德军（axis）红、苏军（soviet）蓝。
	check("axis VP is red", gs.profile.vp_color("axis"), Color(0.78, 0.16, 0.16))
	check("soviet VP is blue", gs.profile.vp_color("soviet"), Color(0.12, 0.36, 0.78))

	print("TOTAL FAIL=", fails)
	quit(0 if fails == 0 else 1)
