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
	var packed = load("res://main.tscn")
	var app = packed.instantiate()
	root.add_child(app)
	await process_frame
	await process_frame
	check("main scene has state", app.state != null, true)
	check("map board is full-bleed", app.board.offset_right, 0.0)
	check("right action panel removed", app.panel.position.x, 8.0)

	app._on_hex_double_clicked("46.07")
	check("double click expands stack", app.stack_expanded, true)
	check("stack keeps all units selected", app.selected_units.size(), 3)
	check("expanded panel visible", app.panel.visible, true)

	app.state.phase = GameState.Phase.BARRAGE
	app.state.active_side = "soviet"
	var target := ""
	for hx in app.state.hexes:
		if app.state.enemy_units_at(hx, "soviet").is_empty():
			continue
		if not app.state.barrage_units_for_target(hx, "soviet").is_empty():
			target = hx
			break
	check("target-first target exists", target != "", true)
	if target != "":
		app._select_barrage_target(target)
		check("barrage target selected", app.barrage_target, target)
		check("barrage candidate listed", app.barrage_candidates.size() > 0, true)
		check("barrage panel visible", app.panel.visible, true)

	if fails == 0:
		print("ALL UI SMOKE TESTS PASS")
	else:
		print("FAILURES ", fails)
	quit()
