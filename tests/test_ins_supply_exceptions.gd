extends SceneTree

## INS 剧本补给特例
##  - 5.6：完整战役里南岸可用渡口补给，剧本南岸地图边缘 Axx.03 整条视为德军补给线；
##    Grabner 与 4/216 75mm 开局不得断补。
##  - 5.10：B43.33 Huissen LW Flak Bty 是德军场外固定炮，不在战场范围内，但必须有补给。

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, " got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var s := GameState.new()
	check("5.6 loads", s.load_work("it-never-snows", "5.6"), true)
	var sources: Array = s.supply_sources("german")
	var south_edge := []
	for col in range(46, 55):
		south_edge.append("A.%d.3" % col)
	var missing := south_edge.filter(func(hx): return not sources.has(str(hx)))
	check("5.6 every south-edge hex is a German source", missing, [])
	for uid in ["INS-0190", "INS-0191", "INS-0002"]:
		check("%s is supplied" % uid, s.profile.unit_in_supply(s, uid), true)
	check("5.6 south bank is on the supply map", s.supply_map("german").has("A.47.5"), true)
	s.compute_supply("german")
	for uid in ["INS-0190", "INS-0191", "INS-0002"]:
		check("%s has no OOS flag" % uid, s.is_oos(uid), false)

	var t := GameState.new()
	check("5.10 loads", t.load_work("it-never-snows", "5.10"), true)
	check("5.10 off-map flak is outside the play area",
		t.profile.in_play_area("B.43.33"), false)
	check("5.10 off-map flak is always supplied",
		t.profile.unit_in_supply(t, "INS-0010"), true)
	check("5.10 off-map flak is on the supply map",
		t.supply_map("german").has("B.43.33"), true)
	t.compute_supply("german")
	check("5.10 off-map flak has no OOS flag", t.is_oos("INS-0010"), false)

	print("SUPPLY-EXCEPTIONS FAILS=", fails)
	quit(1 if fails > 0 else 0)
