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


func _pick_units(s, side: String, count: int, spot: String, skip: Array = []) -> Array:
	var picked: Array = []
	for uid in s.unit_state:
		if picked.size() >= count:
			break
		if skip.has(str(uid)):
			continue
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


func _empty_spot(s, side: String, limit: int, exclude: String = "") -> String:
	for hx in s.hexes:
		var h := str(hx)
		if h == exclude:
			continue
		if not s.hex_units_side(h, "axis").is_empty():
			continue
		if not s.hex_units_side(h, "allied").is_empty():
			continue
		if not s.hex_units_side(h, "soviet").is_empty():
			continue
		if not s.hex_units_side(h, "german").is_empty():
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
	check("fj air drop end does not check overstack", fj.overstack_check_phases("axis").has("airDrop"), false)
	check("fj movement end still checks overstack", fj.overstack_check_phases("axis").has("movement"), true)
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
	check("ros retreat does not DG immediately (1.2a)", ros.overstack_effect("retreat"), "none")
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

	# FJ 4.0a：只在移动/进击阶段末查；回合末与空降阶段末都不查。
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
		check("fj turn end itself is not a check", s.has_overstack_pending("allied"), false)
		check("fj air drop phase leaves overstack alone", s.overstack_owner_picks("allied", "phase").size(), 0)
		s.phase = GameState.Phase.MOVEMENT
		check("fj movement phase also catches overstack", s.overstack_owner_picks("allied", "phase").size() > 0, true)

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

	# 4.0a: 后手在第一玩家回合撤退，其移动阶段就在同一游戏回合，不能延到下一回合。
	var same := GameState.new()
	check("same-turn scenario loads", same.load_work("fallschirmjaeger", "5_1"), true)
	var same_spot := _empty_spot(same, "allied", 4)
	var same_ids := _pick_units(same, "allied", 5, same_spot)
	check("same-turn five units", same_ids.size(), 5)
	if same_spot != "" and same_ids.size() == 5:
		same.turn = 1
		same.first_side = "axis"
		same.active_side = "axis"
		same.phase = GameState.Phase.COMBAT
		same.apply_overstack("allied", "retreat", [], [same_spot])
		same.active_side = "allied"
		same.phase = GameState.Phase.MOVEMENT
		check("second player same-turn movement offers pick",
			same.overstack_owner_picks("allied", "phase").size() > 0, true)

	# 4.0a: 撤退只检查本次撤退落脚的格，别处已超堆叠的格不能被牵连。
	var scope := GameState.new()
	check("scope scenario loads", scope.load_work("autumn-for-barbarossa"), true)
	var scope_a := _empty_spot(scope, "axis", 3)
	var scope_b := _empty_spot(scope, "axis", 3, scope_a)
	var scope_ids_a := _pick_units(scope, "axis", 4, scope_a)
	var scope_ids_b := _pick_units(scope, "axis", 4, scope_b, scope_ids_a)
	check("scope two overstacked hexes", [scope_ids_a.size(), scope_ids_b.size()], [4, 4])
	if scope_ids_a.size() == 4 and scope_ids_b.size() == 4:
		scope.turn = 1
		scope.active_side = "axis"
		scope.phase = GameState.Phase.COMBAT
		scope.apply_overstack("axis", "retreat", [], [scope_a])
		var dg_a := true
		for uid in scope_ids_a:
			if not scope.is_dg(uid):
				dg_a = false
		var dg_b := false
		for uid in scope_ids_b:
			if scope.is_dg(uid):
				dg_b = true
		check("retreat hex is DG", dg_a, true)
		check("unrelated overstacked hex is untouched", dg_b, false)

	# AFB 1.5: 同一格在延后期内再次撤退，新退进来的单位也必须立即 DG。
	var again := GameState.new()
	check("repeat retreat scenario loads", again.load_work("autumn-for-barbarossa"), true)
	var again_spot := _empty_spot(again, "axis", 3)
	var again_ids := _pick_units(again, "axis", 4, again_spot)
	check("repeat retreat four units", again_ids.size(), 4)
	if again_spot != "" and again_ids.size() == 4:
		again.turn = 1
		again.active_side = "axis"
		again.phase = GameState.Phase.COMBAT
		again.apply_overstack("axis", "retreat", [], [again_spot])
		var late_ids := _pick_units(again, "axis", 1, again_spot, again_ids)
		check("repeat retreat late unit placed", late_ids.size(), 1)
		if late_ids.size() == 1:
			var late := str(late_ids[0])
			again.apply_overstack("axis", "retreat", [], [again_spot])
			check("repeat retreat DGs the newcomer", again.is_dg(late), true)

	# ROS 1.2a/1.4: 撤退不当场 DG；清理阶段保留/补超堆叠 DG；回合末查双方。
	var ros_state := GameState.new()
	check("ros scenario loads", ros_state.load_work("rostov-41", "2.1"), true)
	var ros_spot := _empty_spot(ros_state, "soviet", 3)
	var ros_ids := _pick_units(ros_state, "soviet", 4, ros_spot)
	check("ros four units", ros_ids.size(), 4)
	if ros_spot != "" and ros_ids.size() == 4:
		ros_state.turn = 1
		ros_state.first_side = "axis"
		ros_state.active_side = "axis"
		ros_state.phase = GameState.Phase.COMBAT
		ros_state.apply_overstack("soviet", "retreat", [], [ros_spot])
		var ros_any_dg := false
		for uid in ros_ids:
			if ros_state.is_dg(uid):
				ros_any_dg = true
		check("ros retreat does not DG immediately", ros_any_dg, false)
		var normal_spot := _empty_spot(ros_state, "soviet", 3, ros_spot)
		var normal_ids := _pick_units(ros_state, "soviet", 1, normal_spot, ros_ids)
		if normal_ids.size() == 1:
			ros_state.unit_state[str(normal_ids[0])]["dg"] = true
		ros_state.cleanup("soviet")
		var ros_all_dg := true
		for uid in ros_ids:
			if not ros_state.is_dg(uid):
				ros_all_dg = false
		check("ros cleanup adds DG to overstacked stack", ros_all_dg, true)
		if normal_ids.size() == 1:
			check("ros cleanup clears non-overstacked DG", ros_state.is_dg(str(normal_ids[0])), false)
		# 回合末检查：当前是德军回合，苏军超堆叠也必须被 DG。
		for uid in ros_ids:
			ros_state.unit_state[uid]["dg"] = false
		ros_state.first_side = "axis"
		ros_state.active_side = "axis"
		ros_state.phase = GameState.Phase.CLEANUP
		ros_state._end_player_turn()
		var ros_end_dg := true
		for uid in ros_ids:
			if not ros_state.is_dg(uid):
				ros_end_dg = false
		check("ros player-turn end checks non-active side too", ros_end_dg, true)

	# FJ 1.3：卡车/将领/金库/桥/海军/装甲列车不占堆叠，也不该吃掉堆叠容量
	# （AI 的落点判断走 stack_room_at，口径必须与 stack_count 一致）。
	var cap := GameState.new()
	check("capacity scenario loads", cap.load_work("fallschirmjaeger", "5_3"), true)
	var cap_spot := _empty_spot(cap, "allied", 4)
	var cap_ground := _pick_units(cap, "allied", 3, cap_spot)
	var cap_truck: Array = []
	for uid in cap.unit_state:
		if str(cap.unit_def(str(uid)).get("class", "")) != "transport":
			continue
		if cap.unit_side(str(uid)) != "allied" or not cap.is_alive(str(uid)):
			continue
		if cap_ground.has(str(uid)):
			continue
		cap.unit_state[str(uid)]["hex"] = cap_spot
		cap_truck = [str(uid)]
		break
	check("capacity three ground + truck", [cap_ground.size(), cap_truck.size()], [3, 1])
	if cap_spot != "" and cap_ground.size() == 3 and cap_truck.size() == 1:
		check("capacity counts three", cap.stack_count(cap_spot, "allied"), 3)
		check("capacity leaves one slot", cap.stack_room_at(cap_spot, "allied"), 1)

	# 待选清单里的单位被消灭后不能把阶段永久卡住（超额数按现盘重算）。
	var stale := GameState.new()
	check("stale scenario loads", stale.load_work("autumn-for-barbarossa"), true)
	var stale_spot := _empty_spot(stale, "axis", 3)
	var stale_ids := _pick_units(stale, "axis", 4, stale_spot)
	check("stale four units", stale_ids.size(), 4)
	if stale_spot != "" and stale_ids.size() == 4:
		stale.turn = 2
		stale.active_side = "axis"
		stale.phase = GameState.Phase.MOVEMENT
		stale.apply_overstack("axis", "phase")
		check("stale pending raised", stale.has_overstack_pending("axis"), true)
		stale.eliminate_unit(str(stale_ids[0]))
		check("stale pending self-heals", stale.has_overstack_pending("axis"), false)
		check("stale stack legal", stale.stack_count(stale_spot, "axis"), 3)

	print("FAILURES: ", fails)
	quit(0 if fails == 0 else 1)
