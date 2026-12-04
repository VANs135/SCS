extends SceneTree

## PVE responder: it has to take the AI side's whole half-turn by itself, hand
## the board back to the player, and never touch the player's units.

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


func _hexes_of(app, side: String) -> Dictionary:
	var out := {}
	for uid in app.state.unit_state:
		if app.state.unit_side(str(uid)) != side or not app.state.is_alive(str(uid)):
			continue
		out[str(uid)] = str(app.state.unit_state[uid].get("hex", ""))
	return out


func _moved_since(app, before: Dictionary) -> int:
	var n := 0
	for uid in before:
		var now := str(app.state.unit_state.get(uid, {}).get("hex", ""))
		if now != str(before[uid]):
			n += 1
	return n


func _run() -> void:
	var app = load("res://main.tscn").instantiate()
	app.game_mode = "PVE"
	app.ai_delay = 0.0
	root.add_child(app)
	await process_frame
	await process_frame

	check("pve mode detected", app._is_pve(), true)
	check("player keeps the soviets", app.player_side, "soviet")
	check("ai sits on the axis", app.ai_side, "axis")
	check("ai is wired up", app.ai != null, true)
	check("board opens on the player's half", app.state.active_side, "soviet")
	check("ai waits when it is not its turn", bool(app.ai.step().get("acted", false)), false)

	var axis_before := _hexes_of(app, "axis")
	var soviet_before := _hexes_of(app, "soviet")
	var turn_before: int = app.state.turn

	app.state.active_side = "axis"
	app.state.phase = GameState.Phase.REINFORCEMENT
	app.state.begin_phase()
	await app._ai_turn()

	check("ai finishes its half-turn", app.state.active_side, "soviet")
	check("ai advances the turn", app.state.turn, turn_before + 1)
	check("ai loop stops", app._ai_running, false)
	check("ai moved its own units", _moved_since(app, axis_before) > 0, true)
	# Player counters only shift when a combat result pushed them (retreat or
	# advance); the AI never issues orders for them.
	var player_shift: int = _moved_since(app, soviet_before)
	check("player units only move as a combat result",
		player_shift == 0 or int(app.ai.counts["combat"]) + int(app.ai.counts["overrun"]) > 0, true)
	check("ai did something worth reporting", app.ai.report() != "", true)
	check("report names the actions", app.ai.report().contains("移动"), true)
	check("report comes back as a window", app.dialog.visible, true)
	check("report window names the side", app.dialog_title.text.contains("德军"), true)
	app.dialog.visible = false

	# The end button must not let the player end an AI phase by hand.
	check("player can end their own phase", app.end_button.disabled, false)

	# A second request while the half-turn is over must not replay it.
	var turn_now: int = app.state.turn
	app.state.active_side = "soviet"
	await app._ai_turn()
	check("ai stays put when it is the player's turn", app.state.turn, turn_now)

	if fails == 0:
		print("ALL AI TESTS PASS")
	else:
		print("FAILURES ", fails)
	quit()