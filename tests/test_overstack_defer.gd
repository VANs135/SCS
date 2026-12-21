extends SceneTree

## Guards SCS 4.0a retreat deferral and the per-work overstack contracts.

var fails := 0


func check(label: String, got, want) -> void:
	var ok := str(got) == str(want)
	if ok:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _pick_units(s, side: String, count: int, spot: String) -> Array:
	var picked: Array = []
	for uid in s.unit_state:
		if picked.size() >= count:
			break
		if s.unit_side(str(uid)) != side or not s.is_alive(str(uid)):
			continue
		if s._stacking_units([str(uid)]).is_empty():
			continue
		picked.append(str(uid))
	for uid in picked:
		s.unit_state[uid]["hex"] = spot
		s.unit_state[uid]["dg"] = false
		s.unit_state[uid]["eliminated"] = false
	return picked


func _empty_spot(s, side: String, limit: int) -> String:
	for hx in s.hexes:
		var h := str(hx)
		if not s.hex_units_side(h, "axis").is_empty():
			continue
		if not s.hex_units_side(h, "allied").is_empty():
			continue
		if not s.hex_units_side(h, "soviet").is_empty():
			continue
		if s._stack_limit_at(h, side) == limit:
			return h
	return ""


func _init() -> void:
	var base := WorkProfile.new()
	check("base retreat defers", base.overstack_effect("retreat"), "defer")
	check("base end is none", base.overstack_effect("end"), "none")
	check("base turn end off", base.overstack_check_turn_end(), false)

	var fj := WorkRegistry.create("fallschirmjaeger")
	check("fj air drop end has no overstack check", fj.overstack_check_phases("axis").has("airDrop"), false)
	check("fj other phases keep overstack checks", fj.overstack_check_phases("axis").has("movement"), true)
	check("fj retreat defers", fj.overstack_effect("retreat"), "defer")
	check("fj end is none", fj.overstack_effect("end"), "none")
	check("fj turn end off", fj.overstack_check_turn_end(), false)

	var afb := WorkRegistry.create("autumn-for-barbarossa")
	check("afb retreat dg then defer", afb.overstack_effect("retreat"), "dg_defer")
	check("afb end is none", afb.overstack_effect("end"), "none")
	check("afb turn end off", afb.overstack_check_turn_end(), false)

	var ins := WorkRegistry.create("it-never-snows")
	check("ins retreat dg then defer", ins.overstack_effect("retreat"), "dg_defer")
	check("ins end is none", ins.overstack_effect("end"), "none")
	check("ins turn end off", ins.overstack_check_turn_end(), false)

	var ros := WorkRegistry.create("rostov-41")
	check("ros retreat dg", ros.overstack_effect("retreat"), "dg")
	check("ros end dg", ros.overstack_effect("end"), "dg")
	check("ros turn end on", ros.overstack_check_turn_end(), true)

	var s := GameState.new()
	check("fj scenario loads", s.load_work("fallschirmjaeger", "5_1"), true)
	var spot := _empty_spot(s, "allied", 4)
	check("fj empty spot", spot != "", true)
	if spot == "":
		print("FAILURES: ", fails)
		quit(1)
		return
	var ids := _pick_units(s, "allied", 5, spot)
	check("five axis units", ids.size(), 5)
	s.turn = 1
	s.active_side = "allied"
	s.phase = GameState.Phase.COMBAT
	var deferred: Dictionary = s.apply_overstack("allied", "retreat")
	check("fj retreat returns ok", deferred.get("ok", false), true)
	check("fj retreat deferred", s.overstack_deferred.has("allied"), true)
	check("fj retreat keeps five", s.hex_units_side(spot, "allied").size(), 5)
	check("fj no pending on retreat", s.has_overstack_pending("allied"), false)
	var snap: Dictionary = s._capture_state()
	check("deferral is captured", snap.has("overstack_deferred"), true)
	s._restore_state(snap)
	check("deferral is restored", s.overstack_deferred.has("allied"), true)

	# 同一回合后续阶段不再提前结算。
	check("fj same-turn phase skips", s.overstack_owner_picks("allied", "phase").size(), 0)
	s.apply_overstack("allied", "phase")
	check("fj same-turn keeps five", s.hex_units_side(spot, "allied").size(), 5)

	# 下一个友军移动阶段末才进入选择。
	s.turn = 2
	s.phase = GameState.Phase.MOVEMENT
	var picks: Array = s.overstack_owner_picks("allied", "phase")
	check("fj next movement offers pick", picks.size() > 0, true)
	s.apply_overstack("allied", "phase")
	check("fj pending at next movement", s.has_overstack_pending("allied"), true)
	var pick_ids: Array = []
	for e in s.overstack_pending:
		if str(e.get("side", "")) == "allied" and str(e.get("hex", "")) == spot:
			pick_ids = e.get("ids", [])
	check("fj pending has five", pick_ids.size(), 5)
	s.resolve_overstack_choice(spot, "allied", [pick_ids[0]])
	check("fj next movement destroys excess", s.hex_units_side(spot, "allied").size(), 4)

	# FJ 4.0a: every phase end checks; turn end itself is not a check.
	var extra := ""
	for uid in s.unit_state:
		if str(uid) in ids:
			continue
		if s.unit_side(str(uid)) != "allied" or not s.is_alive(str(uid)):
			continue
		if s._stacking_units([str(uid)]).is_empty():
			continue
		extra = str(uid)
		break
	if extra != "":
		s.unit_state[extra]["hex"] = spot
		s.turn = 3
		s.phase = GameState.Phase.AIR_DROP
		s.apply_overstack("allied", "end")
		check("fj turn end is not a check", s.has_overstack_pending("allied"), false)
		s.apply_overstack("allied", "phase")
		check("fj air drop phase skips overstack", s.overstack_owner_picks("allied", "phase").is_empty(), true)
		s.phase = GameState.Phase.MOVEMENT
		check("fj movement phase catches overstack", s.overstack_owner_picks("allied", "phase").size() > 0, true)

	# AFB 1.5: retreat overstack is DG, never destroy, and has no pending.
	var a := GameState.new()
	check("afb scenario loads", a.load_work("autumn-for-barbarossa"), true)
	var aspot := _empty_spot(a, "axis", 3)
	var aids := _pick_units(a, "axis", 4, aspot)
	check("four axis units", aids.size(), 4)
	if aspot != "" and aids.size() == 4:
		a.turn = 1
		a.active_side = "axis"
		a.phase = GameState.Phase.COMBAT
		a.apply_overstack("axis", "retreat")
		var all_dg := true
		for uid in aids:
			if not a.is_dg(uid):
				all_dg = false
		check("afb retreat DGs the stack", all_dg, true)
		check("afb retreat leaves four alive", a.hex_units_side(aspot, "axis").size(), 4)
		check("afb retreat has no pending", a.has_overstack_pending("axis"), false)
		a.phase = GameState.Phase.MOVEMENT
		a.apply_overstack("axis", "phase")
		check("afb same-turn movement keeps the DG stack", a.hex_units_side(aspot, "axis").size(), 4)
		a.turn = 2
		a.apply_overstack("axis", "phase")
		check("afb next movement starts the destroy choice", a.has_overstack_pending("axis"), true)

	# INS 1.5: retreat overstack is DG; turn end is not a stacking check.
	var ins_state := GameState.new()
	check("ins scenario loads", ins_state.load_work("it-never-snows", "5_1"), true)
	var ispot := _empty_spot(ins_state, "german", 4)
	var iids := _pick_units(ins_state, "german", 5, ispot)
	check("five german units", iids.size(), 5)
	if ispot != "" and iids.size() == 5:
		ins_state.turn = 1
		ins_state.active_side = "german"
		ins_state.phase = GameState.Phase.COMBAT
		ins_state.apply_overstack("german", "retreat")
		var ins_dg := true
		for uid in iids:
			if not ins_state.is_dg(uid):
				ins_dg = false
		check("ins retreat DGs the stack", ins_dg, true)
		check("ins retreat has no pending", ins_state.has_overstack_pending("german"), false)

	# Old saves: a retreat pending becomes the new defer/DG outcome, not a stuck window.
	var m := GameState.new()
	check("migration scenario loads", m.load_work("fallschirmjaeger", "5_1"), true)
	var mspot := _empty_spot(m, "allied", 4)
	var mids := _pick_units(m, "allied", 5, mspot)
	if mspot != "" and mids.size() == 5:
		m.overstack_pending = [{
			"side": "allied", "hex": mspot, "ids": mids,
			"excess": 1, "context": "retreat",
		}]
		m._migrate_overstack_state()
		check("old retreat pending clears", m.overstack_pending.is_empty(), true)
		check("old retreat pending becomes defer", m.overstack_deferred.has("allied"), true)
		m.overstack_pending = [{
			"side": "allied", "hex": mspot, "ids": mids,
			"excess": 1, "context": "end",
		}]
		m._migrate_overstack_state()
		check("old end pending drops when turn end is off", m.overstack_pending.is_empty(), true)

	print("FAILURES: ", fails)
	quit(0 if fails == 0 else 1)
