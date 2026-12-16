extends SceneTree

## Exercises the work-layer barrage/air service through GameState delegates.
## Also guards that the old work counters no longer live in the core state.

var fails := 0


class FixedRng:
	var values: Array
	var cursor := 0
	func _init(values_in: Array) -> void:
		values = values_in
	func randi_range(_a: int, _b: int) -> int:
		var value := int(values[cursor % values.size()])
		cursor += 1
		return value


class FakeProfile:
	func side_ids() -> Array:
		return ["soviet"]
	func barrage_phases(_side: String) -> Array:
		return ["barrage"]
	func barrage_max_per_target() -> int:
		return 999
	func artillery_cap(_side: String, _weather: String, _roll: int) -> int:
		return 99
	func artillery_cap_roll_needed(_side: String, _weather: String) -> bool:
		return false
	func barrage_requires_spotter(_side: String) -> bool:
		return false
	func barrage_declaration_required() -> bool:
		return true
	func barrage_result(_unit: Dictionary, rating: int, roll: int, mod: int) -> Dictionary:
		return {"modified": roll + mod, "dg": roll <= rating, "step": false}
	func barrage_kill_rule(_unit: Dictionary) -> Dictionary:
		return {"success": [4, 5, 6], "chooser": "firing"}
	func barrage_can_eliminate_last_step() -> bool:
		return true
	func air_strike_limit(_side: String, _weather: String) -> int:
		return 0
	func air_strike_phases(_side: String) -> Array:
		return []
	func air_strike_rating(_side: String) -> int:
		return 0
	func air_strike_result(_side: String, rating: int, roll: int, mod: int) -> Dictionary:
		return {"modified": roll + mod, "dg": false, "step": false}
	func air_strike_kill_rule(_side: String) -> Dictionary:
		return {}


class FakeState:
	var profile = FakeProfile.new()
	var rng = FixedRng.new([1, 4])
	var turn := 1
	var weather := "clear"
	var def_steps := 2
	var hexes: Array = ["1.01", "1.02"]
	var unit_state := {
		"arty": {"hex": "1.01", "barraged_turn": -1},
		"def": {"hex": "1.02"},
	}
	func roll_d6() -> int:
		return rng.randi_range(1, 6)
	func phase_key() -> String:
		return "barrage"
	func is_artillery(uid: String) -> bool:
		return uid == "arty"
	func unit_side(uid: String) -> String:
		return "soviet" if uid == "arty" else "german"
	func unit_def(uid: String) -> Dictionary:
		if uid == "arty":
			return {"name": "Arty", "range": 99, "barrage": 4, "art_class": "yellow_coded"}
		return {"name": "Def", "defense": 5, "steps": 2}
	func effective_barrage(_uid: String) -> int:
		return 4
	func is_oos(_uid: String) -> bool:
		return false
	func is_enemy_zoc(_hx: String, _side: String) -> bool:
		return false
	func enemy_units_at(hx: String, _side: String) -> Array:
		return ["def"] if hx == "1.02" else []
	func hex_units_side(_hx: String, _side: String) -> Array:
		return []
	func hex_units(hx: String) -> Array:
		return ["def"] if hx == "1.02" else []
	func unit_steps(_uid: String) -> int:
		return def_steps
	func printed_defense(_uid: String) -> int:
		return 5
	func unit_name(uid: String) -> String:
		return str(uid)
	func unit_class(_uid: String) -> String:
		return "inf"
	func eliminate_unit(uid: String) -> void:
		unit_state[uid]["eliminated"] = true
	func is_alive(uid: String) -> bool:
		return not bool(unit_state.get(uid, {}).get("eliminated", false))
	func terrain_barrage_mod(_hx: String) -> int:
		return 0
	func log_event(_text: String) -> void:
		pass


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


func _init() -> void:
	var s := GameState.new()
	check("load rostov", s.load_all(), true)
	check("core has no barrage counter", s.get("barrage_counts"), null)
	check("core has no air counter", s.get("air_used"), null)
	check("core has no air stock", s.get("air_strikes"), null)
	check("core has no artillery cap", s.get("artillery_cap"), null)
	check("core has no barrage cap", s.get("barrages_turn"), null)
	check("core has no air target cache", s.get("air_targets_used"), null)
	check("barrage service is work layer", s.barrage is WorkBarrageSystem, true)
	check("scenario air stock", s.air_remaining("soviet"), 1)

	while s.phase != GameState.Phase.BARRAGE:
		s.end_phase()
	check("barrage phase", s.phase_name(), "炮击")

	var arty := ""
	var target := ""
	for uid in s.unit_state:
		if s.unit_side(uid) != "soviet" or not s.is_artillery(uid):
			continue
		var targets := s.barrage_targets(uid)
		if not targets.is_empty():
			arty = uid
			target = targets[0]
			break
	check("an artillery has a target", arty != "", true)
	if arty != "":
		var before := int(s.barrage.counts.get(target, 0))
		# 1.6e：罗斯托夫要求先交齐声明，再由外层逐门结算。
		s.declare_barrage(target, [arty])
		var shot := s.resolve_barrage(arty, target)
		check("barrage resolves", shot.get("ok", false), true)
		check("barrage rating", shot.get("rating", 0), int(s.effective_barrage(arty)))
		check("barrage counted", int(s.barrage.counts.get(target, 0)), before + 1)
		check("same artillery cannot repeat", s.barrage_targets(arty).has(target), false)

	var air_targets := s.air_targets("soviet")
	check("air has a target", not air_targets.is_empty(), true)
	if not air_targets.is_empty():
		var air := s.resolve_air_strike("soviet", air_targets[0])
		check("air resolves", air.get("ok", false), true)
		check("air is consumed", s.air_remaining("soviet"), 0)
		check("air target is spent", s.air_targets("soviet").is_empty(), true)

	var fake := FakeState.new()
	var wb := WorkBarrageSystem.new()
	wb.begin_turn(fake)
	wb.begin_phase(fake)
	check("required declaration rejects undeclared shot",
		wb.resolve_barrage(fake, "arty", "1.02").get("ok", false), false)
	var declared := wb.declare_barrage(fake, "1.02", ["arty"])
	check("declaration accepted", declared.get("ok", false), true)
	check("declaration stores unit", declared.get("uids", []), ["arty"])
	var shot := wb.resolve_barrage(fake, "arty", "1.02")
	check("declared shot resolves", shot.get("ok", false), true)
	check("barrage DG", shot.get("dg", false), true)
	check("kill roll made", shot.get("kill", {}).get("roll", 0), 4)
	check("kill roll hit", shot.get("kill", {}).get("hit", false), true)
	# 单候选（本格只有 def）：不挂窗，直接落步。
	check("single candidate auto-picks", shot.get("kill", {}).get("unit", ""), "def")
	check("picked unit takes the step", fake.unit_state["def"].get("step_loss", false), true)
	check("cannot add declaration after first shot",
		wb.declare_barrage(fake, "1.02", ["arty"]).get("ok", true), false)
	fake.def_steps = 1
	fake.unit_state["def"] = {"hex": "1.02"}
	fake.rng = FixedRng.new([4])
	var last_kill := wb._resolve_kill(fake, "1.02",
		{"success": [4, 5, 6], "chooser": "target"}, "炮击")
	check("last-step kill hits", last_kill.get("hit", false), true)
	check("last-step kill eliminates", fake.unit_state["def"].get("eliminated", false), true)

	print("ALL BARRAGE-SERVICE TESTS PASS" if fails == 0 else "%d FAILURES" % fails)
	quit(1 if fails > 0 else 0)
