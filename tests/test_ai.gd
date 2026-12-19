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


# 模拟守方玩家阅读战果、逐点分配损失和选择撤退，生产 AI 不能代点这些窗口。
func _answer_defender(app) -> void:
	if not app._pending_choice.is_empty():
		app._hide_result_card()
	elif app.choice_card.visible:
		match app._cstage:
			"loss":
				var taken: Dictionary = app._closs[app._cprefix]
				var candidates: Array = app.state.loss_candidates(app._side_ids(), "defense", taken)
				if not candidates.is_empty():
					app._assign_loss(candidates[0])
				if not app.choice_ok.disabled:
					app._choice_primary()
			"retreat":
				var missing: Array = app._retreat_missing()
				if missing.is_empty():
					app._choice_primary()
				else:
					app._pick_retreat(missing[0])
					app._on_choice_hex(app._retreat_options(missing[0])[0])
			"retloss":
				for uid in app.state.retreat_loss_pending[0].ids:
					app._retloss_add(uid)
				app._choice_primary()


func _wait_idle(app, max_frames := 5000) -> void:
	var n := 0
	while app._ai_running and n < max_frames:
		n += 1
		_answer_defender(app)
		await process_frame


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
	check("ai marches at a visible pace", app.ai_march_step > 0.0, true)
	app.ai_march_step = 0.001

	var axis_before := _hexes_of(app, "axis")
	var soviet_before := _hexes_of(app, "soviet")
	var turn_before: int = app.state.turn

	app.state.active_side = "axis"
	app.state.phase = GameState.Phase.REINFORCEMENT
	app.state.begin_phase()
	app._ai_turn()
	await _wait_idle(app)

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
	check("report shows as a line, not a window", app.dialog.visible, false)
	check("report line is on screen", app.toast.visible, true)
	check("report line names the side", app.toast_label.text.contains("德军"), true)
	check("report line names the actions", app.toast_label.text.contains("移动"), true)
	app.toast.visible = false

	# The end button must not let the player end an AI phase by hand.
	check("player can end their own phase", app.end_button.disabled, false)

	# 1.6b/移动动画：AI 把起落交回外壳逐格走，半回合收尾后这两处状态都要复位。
	check("ai stops handing back moves", app.ai.defer_moves, false)
	check("ai leaves no pending march", app.ai.pending_move.is_empty(), true)

	# A second request while the half-turn is over must not replay it.
	var turn_now: int = app.state.turn
	app.state.active_side = "soviet"
	await app._ai_turn()
	check("ai stays put when it is the player's turn", app.state.turn, turn_now)

	# Picking the axis flips the roles: the AI opens the game as the soviets.
	var app2 = load("res://main.tscn").instantiate()
	app2.game_mode = "PVE"
	app2.player_side = "axis"
	app2.ai_side = "soviet"
	app2.ai_delay = 0.0
	app2.ai_march_step = 0.001
	root.add_child(app2)
	await process_frame
	await _wait_idle(app2)
	check("axis player keeps the axis", app2.player_side, "axis")
	check("ai takes the other side", app2.ai_side, "soviet")
	check("ai opens the game as the soviets", app2.state.active_side, "axis")
	check("ai already played its half", app2.ai.report() != "", true)
	check("view stays with the human", app2._viewer_side(), "axis")
	var soviet_hex := ""
	for hx in app2.state.hexes:
		if not app2.state.enemy_units_at(str(hx), "axis").is_empty():
			soviet_hex = str(hx)
			break
	if soviet_hex != "":
		app2._select_hex(soviet_hex, true)
		check("enemy stack stays closed for the axis player", app2.panel.visible, false)

	if fails == 0:
		print("ALL AI TESTS PASS")
	else:
		print("FAILURES ", fails)
	quit(1 if fails else 0)
