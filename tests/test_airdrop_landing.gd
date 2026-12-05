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


func _run() -> void:
	var app = load("res://main.tscn").instantiate()
	app.work_id = "it-never-snows"
	app.scenario_id = "5.4"
	app.game_mode = "SOLO"
	app.player_side = "german"
	root.add_child(app)
	await process_frame
	await process_frame
	var st = app.state
	st.setup_active = false
	st.active_side = "allied"
	st.phase = GameState.Phase.AIR_DROP

	var seen := {}
	st.unit_air_dropped.connect(func(uid, hx): seen[str(uid)] = str(hx))
	var drop: Dictionary = st.resolve_air_drop("INS-0670", "A.45.5", 1, 2, 6)
	check("drop unit survives the landing", st.is_alive("INS-0670"), true)
	check("air drop resolves", bool(drop.get("ok", false)), true)
	var landing := str(drop.get("landing", ""))
	check("landing is on the map", st.hexes.has(landing), true)
	check("drop signal carries the landing hex", str(seen.get("INS-0670", "")), landing)
	check("board starts a landing animation", app.board.landing_anims.has(landing), true)

	app.board._process(0.15)
	check("landing animation is still in the air", app.board.landing_anims.has(landing), true)
	check("landing progress is partial", app.board._landing_progress(landing) < 1.0, true)
	app.board._process(0.50)
	check("landing animation clears after impact", app.board.landing_anims.has(landing), false)

	if fails == 0:
		print("ALL AIRDROP LANDING TESTS PASS")
	else:
		print("FAILURES ", fails)
	quit()
