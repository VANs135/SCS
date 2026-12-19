extends SceneTree

## Headless checks for the imported It Never Snows data layer.
## The map is intentionally absent: this test loads units/scenarios/TEC/CRT
## directly and never asks GameState to start a scenario.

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


func _read_json(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var parsed = JSON.parse_string(f.get_as_text())
	return parsed if parsed is Dictionary else {}


func _init() -> void:
	var units_data := _read_json("res://data/works/ins/units.json")
	var units: Array = units_data.get("units", [])
	check("units parse", not units.is_empty(), true)
	check("unit count 686", units.size(), 686)
	check("allied count", units.filter(func(u): return str(u.get("side", "")) == "allied").size(), 327)
	check("german count", units.filter(func(u): return str(u.get("side", "")) == "german").size(), 359)
	var ids := {}
	var ranged := 0
	var na_move := 0
	var bad_side := 0
	for u in units:
		var uid := str(u.get("id", ""))
		ids[uid] = true
		if not ["allied", "german"].has(str(u.get("side", ""))):
			bad_side += 1
		if bool(u.get("artillery", false)):
			ranged += 1
			if int(u.get("attack", 0)) != 0:
				bad_side += 1
		if str(u.get("movement_raw", "")) == "Na":
			na_move += 1
	check("unique unit ids", ids.size(), 686)
	check("sides normalised", bad_side, 0)
	check("ranged units counted as artillery", ranged, 100)
	check("MA Na count", na_move, 13)
	check("ranged has no attack strength", units.filter(func(u): return bool(u.get("artillery", false)) and int(u.get("attack", 0)) != 0).size(), 0)
	check("all units have image", units.filter(func(u): return str(u.get("image", "")) == "").size(), 0)
	check("two-step units", units.filter(func(u): return int(u.get("steps", 1)) == 2).size(), 463)

	var scenarios := {}
	for sid in ["5.1", "5.2", "5.3", "5.4", "5.5", "5.6", "5.7", "5.8", "5.9", "5.10", "5.11", "5.12"]:
		scenarios[sid] = _read_json("res://data/works/ins/scenario_%s.json" % sid.replace(".", "_"))
	check("scenario files", scenarios.size(), 12)
	check("5.1 loads", not scenarios["5.1"].is_empty(), true)
	check("5.1 exact units", scenarios["5.1"].get("units", []).size(), 12)
	check("5.1 pending setup kept", scenarios["5.1"].get("pendingSetup", []).size(), 23)
	check("5.8 first half-turn German", scenarios["5.8"].get("initialActiveSide", ""), "german")
	check("5.8 subsequent turns start Allied", scenarios["5.8"].get("initiative", ""), "allied")
	check("5.4 duplicate refs resolved", scenarios["5.4"].get("duplicateSetupRefs", []).size(), 0)
	check("all scenarios rules-complete", scenarios.values().all(func(s): return str(s.get("status", "")) == "map-ready-rules-complete"), true)
	# 4 项：1ABN 的 Glider & Div Troops LZ/DZ（A48.22，开局德军控制，1.8a 是
	# "currently occupied" 才不能用，夺回后恢复）、波兰旅、82、101。
	check("5.4 fixed airborne DZ count", scenarios["5.4"].get("supply", {}).get("airborne_dz", []).size(), 4)
	check("5.4 XXX Corps entry is A", str(scenarios["5.4"].get("supply", {}).get("xxx_corps_entry", "")), "A")
	check("5.4 XXX Corps road reach is five hexes", int(scenarios["5.4"].get("supply", {}).get("xxx_corps_max_hexes_to_road", 0)), 5)
	check("5.4 reinforcement batches", scenarios["5.4"].get("reinforcements", []).size(), 21)
	check("5.4 reinforcement batches all dated", scenarios["5.4"].get("reinforcements", []).all(func(r): return int(r.get("turn", 0)) >= 6), true)
	check("5.8 trace source is the printed C1.13",
		scenarios["5.8"]["supply"].get("xxx_corps_sources", []), ["C.1.13"])
	check("5.5 XXX Corps uses A42.14", scenarios["5.5"]["supply"]["xxx_corps_sources"], ["A.42.14"])
	check("5.5 Airborne starts and remains out of supply",
		scenarios["5.5"]["supply"]["airborne_out_of_supply"], true)
	check("5.6 Allied trace uses A46.15", scenarios["5.6"]["supply"]["allied_sources"], ["A.46.15"])
	var gs6_sources: Array = scenarios["5.6"]["supply"]["german_sources"]
	for hx in ["A.54.10", "A.54.7", "A.54.3", "A.51.3"]:
		check("5.6 German trace keeps printed %s" % hx, gs6_sources.has(hx), true)
	for col in range(46, 55):
		check("5.6 south edge A%d.03 is a German source" % col,
			gs6_sources.has("A.%d.3" % col), true)
	check("5.7 Allied trace uses the south edge",
		scenarios["5.7"]["supply"]["xxx_corps_sources"].all(func(hx): return str(hx).split(".")[1] == "17"), true)
	check("5.7 German trace uses the north edge",
		scenarios["5.7"]["supply"]["german_sources"].all(func(hx): return str(hx).split(".")[1] == "36"), true)
	check("5.9 XXX Corps uses roads on A34.xx",
		scenarios["5.9"]["supply"]["xxx_corps_sources"].all(func(hx): return str(hx).begins_with("A.34.")), true)
	check("5.10 XXX Corps uses C48.07", scenarios["5.10"]["supply"]["xxx_corps_sources"], ["C.48.7"])
	check("5.11 XXX Corps uses E36.17 on the stitched map",
		scenarios["5.11"]["supply"]["xxx_corps_sources"], ["E_Bot.36.17"])
	check("5.12 XXX Corps uses Entry Area A", scenarios["5.12"]["supply"]["xxx_corps_entry"], "A")
	# 5.7 的五个地名格与 5.6/5.9 的安恒全桥格已写进胜利条件，不再是纯文本。
	check("5.7 five named places are control hexes",
		scenarios["5.7"]["victory"]["objectives"][0].get("hexes", []),
		["B.23.33", "B.24.33", "A.26.5", "B.32.33", "A.34.7"])
	check("scenario turns ordered", scenarios.values().all(func(s): return int(s.get("firstTurn", 0)) <= int(s.get("lastTurn", 0))), true)

	var tec := _read_json("res://data/works/ins/tec.json")
	check("tec parse", not tec.get("terrains", {}).is_empty(), true)
	check("tec terrain count", tec.get("terrains", {}).size(), 13)
	var p := InsProfile.new()
	check("clear MP", p.terrain_mp(tec, "Clear", "clear"), 1.0)
	check("woods MP", p.terrain_mp(tec, "Woods", "clear"), 2.0)
	check("polder low-MA MP", p.terrain_mp(tec, "Polder", "clear"), 2.0)
	check("village uses other terrain", p.terrain_mp(tec, "Village", "clear"), 1.0)
	check("sea line impassable", p.terrain_mp(tec, "Sea Line", "clear") >= p.IMPASSABLE, true)
	check("road MP", p.road_mp(tec, "Primary or Secondary Road", "clear"), 0.5)
	check("railroad MP", p.road_mp(tec, "Railroad", "clear"), 1.0)
	check("woods left shift", p.combat_shift("Woods", tec), -1)
	check("city left shift", p.combat_shift("City", tec), -1)
	check("woods barrage -1", p.barrage_mod("Woods", tec), -1)
	check("city barrage +2", p.barrage_mod("City", tec), 2)
	check("polder overrun", p.overrun_state("Polder", tec), 1)
	check("woods no overrun", p.overrun_state("Woods", tec), 0)
	check("river edge +2", p.edge_cost("river", "clear"), 2.0)
	check("sea line edge blocked", p.edge_cost("sea_line", "clear") >= p.IMPASSABLE, true)
	check("bridge edge free", p.edge_cost("full_hex_bridge", "clear"), 0.0)

	var crt := _read_json("res://data/works/ins/crt.json")
	check("crt rows", crt.get("rows", []).size(), 11)
	check("crt columns", crt.get("columns", []).size(), 8)
	check("crt first cell", crt["rows"][0]["1:3"], "A1r2")
	check("crt last cell", crt["rows"][10]["5:1+"], "D2r6d4")

	var ooa := _read_json("res://data/works/ins/ooa.json")
	check("ooa german rows", ooa.get("german", []).size(), 39)
	check("ooa allied rows", ooa.get("allied", []).size(), 10)
	check("ooa no count mismatch", ooa.get("countMismatch", []).size(), 0)

	var work := _read_json("res://data/works/ins/work.json")
	check("work status", work.get("status", ""), "map-ready-rules-complete")
	check("work scenarios", work.get("scenarios", []).size(), 12)
	check("work unit count", int(work.get("unitCount", 0)), 686)
	check("work rules ready", bool(work.get("rulesReady", false)), true)
	check("work entry areas ready", bool(work.get("entryAreasReady", false)), true)
	check("work reinforcements ready", bool(work.get("reinforcementsReady", false)), true)
	check("work supply ready", bool(work.get("supplyReady", false)), true)

	var areas: Dictionary = _read_json("res://data/works/ins/entry_areas.json").get("areas", {})
	check("entry areas A-L", areas.size(), 12)
	check("entry area B uses the three user-marked hexes",
		areas.get("B", {}).get("hexes", []),
		["E_Top.49.37", "E_Top.51.37", "E_Top.53.37"])
	check("entry area B is no longer inferred",
		bool(areas.get("B", {}).get("inferred", false)), false)
	var map: Dictionary = _read_json("res://data/works/ins/map.json")
	# 2026-12-13 user map-db update: B.12.27 no longer a road hex.
	check("map road adjacency", int(map.get("meta", {}).get("road_nb", 0)), 3556)
	check("map bridge hexes", int(map.get("meta", {}).get("bridge_nb", 0)), 367)

	print("INS DATA: %d units, %d scenarios, %d terrains, %d CRT rows" % [
		units.size(), scenarios.size(), tec.get("terrains", {}).size(), crt.get("rows", []).size()])
	if fails == 0:
		print("ALL INS DATA TESTS PASS")
		quit(0)
	else:
		print("FAILURES: ", fails)
		quit(1)
