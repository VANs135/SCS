extends SceneTree

## Every Rostov '41 scenario must load, start on its own first turn, carry its
## own weather/initiative/air strikes, and bring its reinforcements in.

var fails := 0
const GS = preload("res://scripts/core/game_state.gd")


func check(label: String, got, want) -> void:
	var ok: bool = got == want
	if ok:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _on_map(gs) -> int:
	var n := 0
	for uid in gs.unit_state:
		if gs.is_alive(uid) and str(gs.unit_state[uid]["hex"]) != "":
			n += 1
	return n


func _run() -> void:
	var expected := {
		"2.1": {"turn": 1, "last": 14, "weather": "clear", "init": "soviet",
			"units": 68, "axis": 36, "soviet": 32, "air": 0, "bands": 7},
		"2.2": {"turn": 1, "last": 4, "weather": "clear", "init": "soviet",
			"units": 68, "axis": 36, "soviet": 32, "air": 0, "bands": 2},
		# 2.3 从第 7 回合开局，Turn Record Chart 上第 7 回合是 Mud。
		"2.3": {"turn": 7, "last": 14, "weather": "mud", "init": "axis",
			"units": 119, "axis": 58, "soviet": 61, "air": 3, "bands": 7},
		"2.4": {"turn": 11, "last": 14, "weather": "freeze", "init": "soviet",
			"units": 138, "axis": 61, "soviet": 77, "air": 1, "bands": 7},
	}

	for sid in ["2.1", "2.2", "2.3", "2.4"]:
		var want: Dictionary = expected[sid]
		var gs = GS.new()
		var ok: bool = gs.load_work("rostov-41", sid, 12345)
		check("%s loads" % sid, ok, true)
		if not ok:
			continue
		check("%s starts on its first turn" % sid, gs.turn, int(want["turn"]))
		check("%s last turn" % sid, int(gs.scenario.get("lastTurn", 0)), int(want["last"]))
		check("%s weather" % sid, gs.weather, str(want["weather"]))
		check("%s initiative" % sid, gs.first_side, str(want["init"]))
		check("%s units on map" % sid, _on_map(gs), int(want["units"]))
		var axis := 0
		var soviet := 0
		for uid in gs.unit_state:
			if not gs.is_alive(uid):
				continue
			if gs.unit_side(uid) == "axis":
				axis += 1
			else:
				soviet += 1
		check("%s axis counters" % sid, axis, int(want["axis"]))
		check("%s soviet counters" % sid, soviet, int(want["soviet"]))
		var air: Dictionary = gs.barrage.air_available
		check("%s air strikes on the initiative side" % sid,
			int(air.get(str(want["init"]), -1)), int(want["air"]))
		check("%s victory bands" % sid,
			(gs.scenario.get("victory", {}).get("thresholds", []) as Array).size(), int(want["bands"]))
		check("%s vp starts from the printed map" % sid, gs.compute_vp()["vp"] >= 0, true)

	# 2.1: the turn-2 batches must enter on the axis half of turn 2.
	var g1 = GS.new()
	g1.load_work("rostov-41", "2.1", 12345)
	var before := _on_map(g1)
	var guard := 0
	while g1.turn == 1 and guard < 40:
		g1.end_phase()
		guard += 1
	check("2.1 reached turn 2", g1.turn, 2)
	check("2.1 turn 2 begins with the soviet half", g1.active_side, "soviet")
	var after_soviet := _on_map(g1)
	# 罗斯托夫把增援摆进窗口：回合开局先停住，玩家确认后才落子。
	check("2.1 soviet turn-2 reinforcements wait for the window",
		g1.reinforcement_hold_pending, true)
	g1.finish_reinforcement_decisions()
	after_soviet = _on_map(g1)
	check("2.1 soviet turn-2 reinforcements arrive", after_soviet > before, true)
	check("2.1 reinforcement log", g1.log_text().contains("增援到场"), true)
	guard = 0
	while g1.turn == 2 and g1.active_side == "soviet" and guard < 40:
		g1.end_phase()
		guard += 1
	if g1.reinforcement_hold_pending:
		g1.finish_reinforcement_decisions()
	var after_axis := _on_map(g1)
	check("2.1 axis turn-2 reinforcements arrive", after_axis > after_soviet, true)

	# No counter may arrive twice: every placed counter id appears once.
	var seen := {}
	var dup := 0
	for batch in g1.scenario.get("reinforcements", []):
		for u in batch.get("units", []):
			var uid := str(u.get("unitId", ""))
			if seen.has(uid):
				dup += 1
			seen[uid] = true
	check("2.1 reinforcement list has no duplicates", dup, 0)
	for uid in g1.unit_state:
		if not g1.is_alive(uid):
			continue
		var hx := str(g1.unit_state[uid]["hex"])
		check("2.1 %s sits on a real hex" % uid, g1.hexes.has(hx), true)
		if fails > 12:
			break

	# 2.3 inherits 2.1's reinforcements but must not re-arrive counters that are
	# already printed in its setup.
	var g3 = GS.new()
	g3.load_work("rostov-41", "2.3", 12345)
	var setup_ids := {}
	for u in g3.scenario.get("units", []):
		setup_ids[str(u.get("unitId", ""))] = true
	var overlap := 0
	for batch in g3.scenario.get("reinforcements", []):
		for u in batch.get("units", []):
			if setup_ids.has(str(u.get("unitId", ""))):
				overlap += 1
	check("2.3 does not re-arrive setup counters", overlap, 0)
	check("2.3 keeps the late 2.1 batches", (g3.scenario.get("reinforcements", []) as Array).size(), 12)

	# 2.2 inherits 2.1's setup but stops at turn 4.
	var g2 = GS.new()
	g2.load_work("rostov-41", "2.2", 12345)
	var turns := {}
	for batch in g2.scenario.get("reinforcements", []):
		turns[int(batch.get("turn", 0))] = true
	check("2.2 only inherits turns 2 and 3", turns.keys(), [2, 3])
	check("2.2 keeps the entry objective", _entry_only(g2), true)

	print("FAILS ", fails)
	quit()


func _entry_only(gs) -> bool:
	for loc in gs.scenario.get("victory", {}).get("locations", []):
		if bool(loc.get("entryOnly", false)):
			return true
	return false
