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
	var t: Dictionary = s.tec
	check("Open clear", RostovTables.terrain_mp(t, "Open", "clear"), 1.0)
	check("Hills clear", RostovTables.terrain_mp(t, "Hills", "clear"), 2.0)
	check("Hills mud foot", RostovTables.terrain_mp(t, "Hills", "mud", false), 2.0)
	check("Hills mud motor", RostovTables.terrain_mp(t, "Hills", "mud", true), 4.0)
	check("Swamp freeze foot", RostovTables.terrain_mp(t, "Swamp", "freeze", false), 2.0)
	check("Swamp freeze motor", RostovTables.terrain_mp(t, "Swamp", "freeze", true), 2.0)
	check("Swamp clear motor prohibited", RostovTables.terrain_mp(t, "Swamp", "clear", true) >= s.INF, true)
	check("Major river normal prohibited", RostovTables.terrain_mp(t, "Major River", "clear"), s.INF)
	check("Major river freeze", RostovTables.terrain_mp(t, "Major River", "freeze"), 2.0)
	check("Sea whole hex prohibited", RostovTables.terrain_mp(t, "Sea", "clear"), s.INF)
	check("Sea combat no shift", RostovTables.combat_shift("Sea", t), 0)
	check("Road clear", RostovTables.terrain_mp(t, "Road", "clear"), 0.25)
	check("Road mud", RostovTables.terrain_mp(t, "Road", "mud"), 0.5)
	check("Track clear", RostovTables.terrain_mp(t, "Track", "clear"), 0.5)
	check("Railroad clear", RostovTables.terrain_mp(t, "Railroad", "clear"), 0.5)
	check("Hills shift", RostovTables.combat_shift("Hills", t), -1)
	check("City shift", RostovTables.combat_shift("City", t), -1)
	check("City barrage", RostovTables.barrage_mod("City", t), 1)
	check("Open shift", RostovTables.combat_shift("Open", t), 0)
	check("Road overrun ot", RostovTables.overrun_state("Road", t), -1)
	check("Village overrun no", RostovTables.overrun_state("Village", t), 0)
	check("Open overrun yes", RostovTables.overrun_state("Open", t), 1)

	var crt: Dictionary = s.crt
	check("CRT rows", crt["rows"].size(), 11)
	check("CRT columns incl die", crt["columns"].size(), 8)
	check("CRT 4:1 column", crt["columns"][6], "4:1")
	check("CRT 5:1+ column", crt["columns"][7], "5:1+")

	var one := 0
	var two := 0
	var missing_back := 0
	for uid in s.unit_defs:
		if s.unit_steps(uid) == 1:
			one += 1
		else:
			two += 1
		if s.has_back_image(uid):
			missing_back += 1
	check("one-step units", one, 115)
	check("two-step units", two, 47)
	check("units with actual back image", missing_back, 47)

	if fails == 0:
		print("ALL TABLE/STEP TESTS PASS")
		quit(0)
	else:
		print("FAILURES: ", fails)
		quit(1)
