extends SceneTree

## 参谋全阶段建议 + 阶段/回合托管 + 中途结束托管。

const Desk = preload("res://scripts/ai/ai_command_desk.gd")

var fails := 0
var app
var dock
var s: GameState


func _init() -> void:
	call_deferred("_run")


func check(label: String, ok: bool) -> void:
	print("PASS  " if ok else "FAIL  ", label)
	if not ok:
		fails += 1


func _settle(n := 4) -> void:
	for i in n:
		await process_frame


func _wait_auto(max_frames := 6000) -> void:
	var n := 0
	while bool(app._staff_auto_running) and n < max_frames:
		n += 1
		await process_frame
	if bool(app._staff_auto_running):
		app._stop_staff_auto(false)


func _advice_checks() -> void:
	var state := GameState.new()
	check("rostov loads", state.load_work("rostov-41", "2.1", 1944))
	state.setup_auto_all()
	state.setup_active = false
	state.active_side = "axis"
	var desk := Desk.new()
	var before := state.unit_state.duplicate(true)
	var rng0: int = state.rng.state
	var rev0 := int(state.state_revision)
	var specs := [
		[GameState.Phase.REINFORCEMENT, "增援"],
		[GameState.Phase.PRE_BARRAGE, "炮击"],
		[GameState.Phase.BARRAGE, "炮击"],
		[GameState.Phase.ROAD_MARCH, "道路行军"],
		[GameState.Phase.AIR_DROP, "空降"],
		[GameState.Phase.COMBAT, "战斗"],
		[GameState.Phase.REORGANIZATION, "重整"],
		[GameState.Phase.SUPPLY, "补给"],
		[GameState.Phase.CLEANUP, "自动结算"],
	]
	for spec in specs:
		state.phase = int(spec[0])
		var line := desk.report(state, "")
		check("advice phase %d" % int(spec[0]), line.begins_with("司令，") and str(spec[1]) in line)
	state.phase = GameState.Phase.COMBAT
	var drafted := desk.draft(state, "", "请拟案")
	check("non-march draft returns phase advice", drafted.plans.is_empty() and "战斗" in str(drafted.reply))
	check("advice is read-only", state.unit_state == before and state.rng.state == rng0 and int(state.state_revision) == rev0)
	state.airdrop_mod = null
	state.bridges_mod = null
	state = null

	var fj := GameState.new()
	check("FJ loads", fj.load_work("fallschirmjaeger", "5.1", 1944))
	fj.setup_auto_all()
	fj.setup_active = false
	fj.active_side = "axis"
	var fdesk := Desk.new()
	fj.phase = GameState.Phase.PRE_BARRAGE
	var line1 := fdesk.report(fj, "")
	check("FJ air barrage advice", line1.begins_with("司令，") and "空中弹幕" in line1)
	fj.phase = GameState.Phase.AIR_DROP
	var line2 := fdesk.report(fj, "")
	check("FJ airdrop advice", line2.begins_with("司令，") and "空降" in line2)
	fj.airdrop_mod = null
	fj.bridges_mod = null
	fj = null


func _mount_work(wid: String, scenario: String, side: String, mode := "SOLO") -> void:
	if app != null:
		if s != null:
			s.airdrop_mod = null
			s.bridges_mod = null
		app.queue_free()
		await _settle()
	app = load("res://main.tscn").instantiate()
	app.work_id = wid
	app.scenario_id = scenario
	app.game_mode = mode
	app.player_side = side
	app.game_seed = 1944
	app.ai_delay = 0.0
	app.staff_auto_delay = 0.0
	root.add_child(app)
	await _settle(5)
	dock = app.staff_dock
	s = app.state
	s.setup_auto_all()
	s.setup_active = false
	s.active_side = side
	s.invalidate_zoc()
	app._refresh()
	await _settle()


func _ui_checks() -> void:
	await _mount_work("rostov-41", "2.1", "axis")
	s.phase = GameState.Phase.MOVEMENT
	s.begin_phase()
	app._refresh()
	await _settle()
	check("dock visible on movement", dock.visible and not dock.card.visible)
	dock.toggle()
	await _settle()
	check("briefing shows delegate buttons", dock.card.visible and dock._auto_phase.visible and dock._auto_turn.visible and not dock._stop.visible)
	check("briefing has phase advice", dock.response.text.begins_with("司令，"))

	# 中途结束托管：已做动作保留，之后不再自动前进。
	app.staff_auto_delay = 0.04
	var before_side := str(s.active_side)
	dock._start_auto("turn")
	check("turn delegation starts", app._staff_auto_running and app._ai_running and dock._stop.visible and not dock._auto_turn.visible)
	await create_timer(0.11).timeout
	dock._stop_auto()
	var snap := [int(s.state_revision), int(s.phase), int(s.turn), str(s.active_side)]
	await create_timer(0.18).timeout
	await _settle(2)
	check("stop hands control back without further moves",
		not app._staff_auto_running and not app._ai_running and snap == [int(s.state_revision), int(s.phase), int(s.turn), str(s.active_side)])
	check("dock returns to briefing after stop", dock.card.visible and dock._auto_turn.visible and not dock._stop.visible and dock.response.text.begins_with("司令，"))
	check("stopped on original side", str(s.active_side) == before_side)

	# 托管一整个阶段：阶段推进后停下，仍由本方行动。
	app.staff_auto_delay = 0.0
	s.phase = GameState.Phase.MOVEMENT
	s.begin_phase()
	app._refresh()
	await _settle()
	var phase0 := int(s.phase)
	if not dock.card.visible:
		dock.toggle()
	dock._start_auto("phase")
	await _wait_auto()
	await _settle(3)
	check("phase delegation advances one phase", not app._staff_auto_running and int(s.phase) != phase0 and str(s.active_side) == before_side)
	check("phase delegation leaves command usable", not app._ai_running and not app.end_button.disabled)
	check("phase delegation refreshes advice", dock.card.visible and dock.response.text.begins_with("司令，") and dock._auto_phase.visible and not dock._stop.visible)

	# 托管一整个回合：换手即停，不替对手继续走。
	s.phase = GameState.Phase.EXPLOITATION
	s.begin_phase()
	app._refresh()
	await _settle()
	if not dock.card.visible:
		dock.toggle()
	var turn0 := int(s.turn)
	var side0 := str(s.active_side)
	dock._start_auto("turn")
	await _wait_auto()
	await _settle(3)
	check("turn delegation runs to handover", not app._staff_auto_running
		and (str(s.active_side) != side0 or bool(s.game_over)))
	check("turn delegation hands back after opponent swap or game over", not app._ai_running
		and (bool(s.game_over) or int(s.turn) > turn0 or str(s.active_side) != side0))


func _afb_auto_checks() -> void:
	await _mount_work("autumn-for-barbarossa", "5.0", "axis")
	s.phase = GameState.Phase.REINFORCEMENT
	s.turn = 1
	s.begin_phase()
	app._refresh()
	await _settle()
	app._start_staff_auto("phase")
	await _wait_auto()
	await _settle(3)
	check("AFB reinforcement delegation settles split/replacements and leaves phase",
		not app._staff_auto_running and str(s.active_side) == "axis"
		and int(s.phase) != GameState.Phase.REINFORCEMENT)
	check("AFB air split decided without hanging", s.barrage == null or bool(s.barrage.air_split_set.get("axis", false))
		or int(s.air_remaining("axis")) <= 0 or int(s.air_split_max("axis")) <= 0)


func _pve_auto_checks() -> void:
	await _mount_work("rostov-41", "2.1", "axis", "PVE")
	s.phase = GameState.Phase.EXPLOITATION
	s.begin_phase()
	app._refresh()
	await _settle()
	if not dock.card.visible:
		dock.toggle()
	dock._start_auto("turn")
	await _wait_auto()
	var ai_started := bool(app._ai_running)
	await _settle(2)
	if ai_started:
		var n := 0
		while bool(app._ai_running) and n < 6000:
			n += 1
			await process_frame
	check("PVE turn delegation runs opponent AI then returns", ai_started and not app._ai_running
		and not app._staff_auto_running and (bool(s.game_over) or str(s.active_side) == "axis"))


func _run() -> void:
	_advice_checks()
	await _ui_checks()
	await _pve_auto_checks()
	await _afb_auto_checks()
	if app != null:
		if s != null:
			s.airdrop_mod = null
			s.bridges_mod = null
		app.queue_free()
	if fails == 0:
		print("ALL STAFF AUTO TESTS PASS")
	else:
		print("STAFF AUTO FAILURES ", fails)
	quit(1 if fails else 0)