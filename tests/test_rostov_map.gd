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
	# 26.09 is user-ruled Open with only its south-east/south/south-west sides
	# blocked; the three northern sides stay passable.  2026-12-13.
	check("Open count", int(counts.get("Open", 0)), 1752)
	check("Hills count", int(counts.get("Hills", 0)), 163)
	check("Swamp count", int(counts.get("Swamp", 0)), 52)
	check("Sea count", int(counts.get("Sea", 0)), 77)

	# 26.09 user ruling: Open terrain; north three sides passable, south three
	# sides are sea and blocked.
	check("26.09 terrain is Open", s.hexes["26.09"]["terrain"], "Open")
	check(
		"26.09 only south sides are sea",
		s.hexes["26.09"]["hexsides"],
		{"SE": "sea_hexside", "S": "sea_hexside", "SW": "sea_hexside"},
	)

	# 38.04 is Rostov: the city modifier comes from terrains_present while the
	# primary movement terrain remains Open.
	check("Rostov terrains", s.hexes["38.04"]["terrains"], ["Open", "City"])
	check("Rostov city shift", s.defender_shift("38.04"), -1)
	check("Rostov city barrage", s.terrain_barrage_mod("38.04"), 1)

	# A record-box cell is present for map geometry but must not be enterable.
	check("deco is off map", s.hexes["28.01"]["on_map"], false)
	check("deco is not playable", s.hexes["28.01"]["playable"], false)

	# 5.0: reinforcements are placed in the printed entry-area hex(es).
	# The letter discs mark individual hexes; no 2-ring neighbourhood.
	var anchors_only := true
	var entry_total := 0
	var want_entry := {"A": 1, "B": 1, "C": 1, "D": 1, "E": 1, "F": 3, "G": 2, "H": 3}
	for letter in s.entry_areas:
		var area: Dictionary = s.entry_areas[letter]
		var hexes_in_area: Array = area.get("hexes", [])
		var anchors: Array = area.get("anchors", [])
		entry_total += hexes_in_area.size()
		if hexes_in_area.size() != int(want_entry.get(letter, -1)):
			anchors_only = false
		for hx in hexes_in_area:
			if not anchors.has(hx):
				anchors_only = false
	check("entry areas are printed anchor hexes only", anchors_only, true)
	check("entry area hex total", entry_total, 13)
	check("A is one printed hex", s.entry_area_has_hex("A", "1.06"), true)
	check("A neighbourhood is not part of A", s.entry_area_has_hex("A", "1.05"), false)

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
