extends SceneTree

## 6.0b：目标格只有单个守军时，只能由发起格中的一枚单位突袭；
## 同格有多枚可突袭单位时，必须由玩家点选，不能自动取“主单位”。

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var app = load("res://main.tscn").instantiate()
	app.game_mode = "SOLO"
	root.add_child(app)
	for i in 8:
		await process_frame
	var st := GameState.new()
	st.load_all()
	st.phase = GameState.Phase.MOVEMENT
	app.state = st
	var origin := ""
	var target := ""
	var uid0 := ""
	var total := 0.0
	for uid in st.unit_state:
		if st.unit_side(uid) != st.active_side or not st.is_alive(uid) or st.is_artillery(uid):
			continue
		var hx := str(st.unit_state[uid]["hex"])
		if st._stack_limit_at(hx, st.active_side) < st.stack_count(hx, st.active_side) + 1:
			continue
		for nb in HexGrid.neighbors(hx):
			if not st.hexes.has(nb):
				continue
			if st.hex_units(nb).size() != 1:
				continue
			if st.unit_side(str(st.hex_units(nb)[0])) == st.active_side:
				continue
			if st.terrain_mp_for(uid, nb) > 2.0:
				continue
			var need: float = st.overrun_total_cost(uid, nb)
			if st.effective_ma(uid) < need:
				continue
			st.unit_state[uid]["start_in_ezoc"] = false
			st.unit_state[uid]["mp_spent"] = 0.0
			if not st.overrun_targets_for(str(uid)).has(nb):
				continue
			origin = hx
			target = str(nb)
			uid0 = str(uid)
			total = need
			break
		if origin != "":
			break
	if origin == "":
		print("SKIP no overrun setup with room for a second attacker")
		quit(0)
		return
	var buddy := ""
	for uid in st.unit_state:
		if str(uid) == uid0 or st.unit_side(uid) != st.active_side:
			continue
		if not st.is_alive(uid) or st.is_artillery(uid):
			continue
		if str(st.unit_state[uid]["hex"]) == origin:
			continue
		if st.profile != null and not st.profile.unit_may_attack(st, str(uid)):
			continue
		if st.effective_ma(uid) < total:
			continue
		buddy = str(uid)
		break
	if buddy == "":
		print("SKIP no second attacker can pay the overrun cost")
		quit(0)
		return
	st.unit_state[buddy]["hex"] = origin
	st.unit_state[buddy]["mp_spent"] = 0.0
	st.unit_state[buddy]["start_in_ezoc"] = false
	st.invalidate_zoc()
	var cands: Array = st.overrun_single_candidates(origin, target)
	if cands.size() < 2:
		print("SKIP second attacker not eligible against this target")
		quit(0)
		return
	app.selected_hex = origin
	app.selected_units = st.hex_units_side(origin, st.active_side)
	app.selected_unit = str(cands[0])
	app._resolve_overrun_target(target)
	check("6.0b choice opens for multiple candidates", app.choice_card.visible, true)
	check("6.0b choice stage is overrun pick", app._cstage, "overrun_pick")
	check("6.0b candidates are listed", app._orp_ids.size() >= 2, true)
	check("6.0b no automatic pick", app._orp_pick, "")
	check("6.0b confirm waits for a pick", app.choice_ok.disabled, true)
	app._orp_pick = str(cands[0])
	app._refresh_overrun_pick()
	check("6.0b confirm enables after pick", app.choice_ok.disabled, false)
	app._commit_overrun_pick()
	check("6.0b choice closes after commit", app.choice_card.visible, false)
	if fails == 0:
		print("ALL OVERRUN PICK TESTS PASS")
		quit(0)
	else:
		quit(1)
