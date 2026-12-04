extends SceneTree

func _init() -> void:
	var s := GameState.new()
	s.load_all()
	var cases := [
		[3.0, 4.0, "1:1"], [5.0, 2.0, "3:1"], [9.0, 6.0, "2:1"], [11.0, 8.0, "1:1"],
		[1.0, 2.0, "1:2"], [1.0, 4.0, "自动"], [4.0, 1.0, "4:1"],
	]
	for c in cases:
		var r := s.attack_column(c[0], c[1])
		print(c[0], ":", c[1], " -> ", r["odds"], " (", r["index"], ") expect ", c[2])
	# Hex geometry checks: 47.09 and its six neighbours.
	var k := "47.09"
	print("distance self ", HexGrid.distance(k, k))
	for nb in HexGrid.neighbors(k):
		print("nb ", nb, " dist ", HexGrid.distance(k, nb))
	# Terrain TEC samples.
	for hx in ["47.09", "30.31", "36.16", "51.13"]:
		print("terrain ", hx, " ", s.hexes[hx]["terrain"], " mp ", s.terrain_mp(hx), " shift ", s.defender_shift(hx))
	quit()
