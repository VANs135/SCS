extends SceneTree

var fails := 0


func check(label: String, got, want) -> void:
	var ok: bool = got == want
	if ok:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _first_unit(state, side: String) -> String:
	for uid in state.unit_state:
		if state.unit_side(str(uid)) == side and state.is_alive(str(uid)):
			return str(uid)
	return ""


func _run() -> void:
	var app = load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	await process_frame
	var st = app.state
	st.setup_active = false
	st.active_side = "soviet"

	var uid := _first_unit(st, "soviet")
	var foe := _first_unit(st, "axis")
	check("a soviet unit exists", uid != "", true)
	check("an axis unit exists", foe != "", true)

	for u in st.unit_state:
		st.unit_state[u]["moved"] = false
		st.unit_state[u]["mp_spent"] = 0.0
		st.unit_state[u]["attacked"] = false
		st.unit_state[u]["barraged_turn"] = -1

	# Movement / exploitation end when MP is exhausted. Merely having moved one
	# hex is not "done".
	st.phase = GameState.Phase.MOVEMENT
	st.unit_state[uid]["moved"] = true
	check("a moved unit with MP left is not done", st.unit_phase_done(uid), false)
	st.unit_state[uid]["mp_spent"] = st.effective_ma(uid)
	check("spending all MP marks movement done", st.unit_phase_done(uid), true)
	app._refresh()
	check("board dims the finished unit", app.board.done_units.has(uid), true)
	check("board leaves the other side alone", app.board.done_units.has(foe), false)

	# A rule bar (Polder landing, ferry upkeep, no MA) dims like a spent unit
	# even though it still has MP on paper.
	st.unit_state[uid]["mp_spent"] = 0.0
	st.unit_state[uid]["no_move_turn"] = st.turn
	check("rule-barred unit is done in movement", st.unit_phase_done(uid), true)
	check("reason is exposed for the UI", st.movement_block_reason(uid), "polder")
	app._refresh()
	check("board dims the rule-barred unit", app.board.done_units.has(uid), true)
	st.unit_state[uid]["no_move_turn"] = -1
	check("clearing the bar restores movement", st.unit_phase_done(uid), false)
	app._refresh()
	check("board clears the rule dim", app.board.done_units.has(uid), false)

	# Entering combat clears movement-based dimming and starts from attacked.
	st.unit_state[uid]["mp_spent"] = 0.0
	st.unit_state[uid]["moved"] = false
	st.phase = GameState.Phase.COMBAT
	st.begin_phase()
	check("combat clears movement dimming", st.unit_phase_done(uid), false)
	app._refresh()
	check("board clears the movement dim", app.board.done_units.has(uid), false)
	st.unit_state[uid]["attacked"] = true
	check("attacker is done in combat", st.unit_phase_done(uid), true)
	app._refresh()
	check("board dims the attacker", app.board.done_units.has(uid), true)

	# Barrage is tracked per turn, not by attack/moved.
	st.phase = GameState.Phase.BARRAGE
	st.begin_phase()
	check("barrage phase clears combat dimming", st.unit_phase_done(uid), false)
	st.unit_state[uid]["barraged_turn"] = st.turn
	check("gun is done after firing", st.unit_phase_done(uid), true)
	st.unit_state[uid]["barraged_turn"] = st.turn - 1
	check("last turn's shot does not dim this turn", st.unit_phase_done(uid), false)
	st.unit_state[uid]["barraged_turn"] = st.turn

	# The pre-barrage phase shares the same per-turn gun marker.
	st.phase = GameState.Phase.PRE_BARRAGE
	check("pre-barrage uses the same gun marker", st.unit_phase_done(uid), true)

	# Phases without an action marker never dim anyone.
	st.phase = GameState.Phase.SUPPLY
	check("supply phase dims nobody", st.unit_phase_done(uid), false)
	app._refresh()
	check("board is clean in supply", app.board.done_units.is_empty(), true)

	if fails == 0:
		print("ALL PHASE DONE TESTS PASS")
	else:
		print("FAILURES ", fails)
	quit()
