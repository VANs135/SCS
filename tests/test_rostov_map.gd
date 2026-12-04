extends SceneTree

var fails := 0


func check(label: String, got, want) -> void:
	var ok := false
	if got is float or want is float:
		ok = is_equal_approx(float(got), float(want))
	else:
		ok = got == want
	if ok:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	var s := GameState.new()
	s.load_all()

	check("map hex count", s.hexes.size(), 2044)
	var counts := {}
	var playable := 0
	for hx in s.hexes:
		var h: Dictionary = s.hexes[hx]
		var name := str(h.get("terrain", ""))
		counts[name] = int(counts.get(name, 0)) + 1
		if bool(h.get("playable", false)):
			playable += 1
	check("playable count", playable, 2026)
	check("Open count", int(counts.get("Open", 0)), 1751)
	check("Hills count", int(counts.get("Hills", 0)), 163)
	check("Swamp count", int(counts.get("Swamp", 0)), 52)
	check("Sea count", int(counts.get("Sea", 0)), 78)

	# 38.04 is Rostov: the city modifier comes from terrains_present while the
	# primary movement terrain remains Open.
	check("Rostov terrains", s.hexes["38.04"]["terrains"], ["Open", "City"])
	check("Rostov city shift", s.defender_shift("38.04"), -1)
	check("Rostov city barrage", s.terrain_barrage_mod("38.04"), 1)

	# A record-box cell is present for map geometry but must not be enterable.
	check("deco is off map", s.hexes["28.01"]["on_map"], false)
	check("deco is not playable", s.hexes["28.01"]["playable"], false)

	# The imported edge strings are combined tags, not just one river code.
	check("Don edge is major", s.hexes["38.04"]["hexsides"]["NW"], "major_river")
	check("sea edge blocks", s.profile.edge_cost("sea_hexside", "clear") >= s.INF, true)
	check("track edge recognised", s.road_kind("38.04", "39.05"), "Track")

	if fails == 0:
		print("ALL ROSTOV MAP TESTS PASS")
		quit(0)
	else:
		print("FAILURES: ", fails)
		quit(1)
