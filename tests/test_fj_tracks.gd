extends SceneTree
## Printed panels, counters and the three local scenarios. FJR2026 2.1b, 2.3a, 4.0.

var failures := 0


func _init() -> void:
	call_deferred("_run")


func check(label: String, actual: Variant, expected: Variant) -> void:
	if actual == expected:
		print("PASS ", label)
	else:
		failures += 1
		print("FAIL ", label, ": got ", actual, ", expected ", expected)


func _run() -> void:
	for sid in ["5.1", "5.2", "5.3"]:
		var app = load("res://main.tscn").instantiate()
		app.game_mode = "SOLO"
		app.work_id = "fallschirmjaeger"
		app.scenario_id = sid
		root.add_child(app)
		await process_frame
		await process_frame
		var b: BoardView = app.board
		var tracks = b.printed_tracks
		var start: int = {"5.1": 24, "5.2": 36, "5.3": 72}[sid]
		check(sid + " printed start box", tracks.start_hint.contains(sid) and
			tracks.start_hint.contains(str(start)), true)
		check(sid + " remaining before air phase", _value(b, "remaining"), start)
		check(sid + " all ten original faces", tracks.markers.size() == 10 and
			tracks.markers.all(func(m): return m["texture"] is Texture2D), true)
		check(sid + " marker geometry", _separated(b), true)
		if sid == "5.3":
			_navigation(app)
			_air(app)
			_score(app)
			_hex_markers(app)
		app.queue_free()
		await process_frame
		await process_frame
	print("FJ TRACKS fails=", failures)
	quit(1 if failures else 0)


func _value(board: BoardView, metric: String) -> int:
	var count := 0
	var total := 0
	for token in board.printed_tracks.markers:
		if token["metric"] == metric:
			count += 1
			total += int(token["digit"]) * int(token["multiple"])
	return total if count == 2 else -1


func _separated(board: BoardView) -> bool:
	var occupied: Array[Rect2] = []
	for token in board.printed_tracks.markers:
		var rect: Rect2 = token["rect"]
		if not token["cell"].encloses(rect) or not rect.has_area():
			return false
		for prior in occupied:
			if rect.intersects(prior):
				return false
		occupied.append(rect)
	return true


func _click(label: Label) -> void:
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	label.get_parent().gui_input.emit(click)


func _navigation(app) -> void:
	var board: BoardView = app.board
	var old := [board.view_center, board.zoom, app.selected_hex]
	_click(app.vp_label)
	check("score inspector opens", [board.inspecting, app._track_back.visible], ["score", true])
	var area := Rect2(Vector2.ZERO, board.size)
	for group in ["score", "airlift"]:
		if group == "airlift":
			_click(app._lift_label)
		var bounds: Rect2 = board.printed_tracks.groups[group]
		check(group + " entirely in view", area.has_point(board.map_to_screen(bounds.position)) and
			area.has_point(board.map_to_screen(bounds.end)), true)
		var valid := true
		for token in board.printed_tracks.markers:
			if token["group"] == group:
				var center: Vector2 = board.map_to_screen(token["rect"].get_center())
				valid = valid and board.pick_hex(center) == "" and board._get_tooltip(center) != ""
		check(group + " inspection cannot click through to a map hex", valid, true)
	_click(app.turn_label)
	var cards: Array = board.turn_track["cards"]
	var correct := cards.size() == 15
	for card in cards:
		var cell := BoardView.PrintedTracks.box(card["rect"])
		correct = correct and board.pick_track_turn(board.map_to_screen(cell.get_center())) == int(card["turn"])
	check("all fifteen calibrated turn cards pick correctly", correct, true)
	check("both player-turn faces loaded", board.turn_marker_textures.size(), 2)
	app._track_back.pressed.emit()
	check("switching tracks and returning restores exact view and selection",
		[board.view_center, board.zoom, app.selected_hex], old)


func _air(app) -> void:
	var s: GameState = app.state
	var b: BoardView = app.board
	var air = s.airdrop_mod
	s.set_seed(9)
	app._on_action("end")
	app._on_action("end")
	check("real air phase", s.phase_key(), "airDrop")
	check("reserve a transport", air.queue_order("C272", "9.20", "paradrop")["ok"], true)
	app._refresh()
	check("planned is not flown", [_value(b, "remaining"), _value(b, "flown"),
		b.printed_tracks.values["reserved"]], [71, 0, 1])
	air.cancel_order("C272")
	app._refresh()
	check("cancellation restores the counter", _value(b, "remaining"), 72)
	app._undo()
	check("undo restores the reservation", _value(b, "remaining"), 71)
	app._undo()
	check("undo the original order", _value(b, "remaining"), 72)
	app.air_plan_history.pressed.emit()
	check("seaplanes do not consume transport points", _value(b, "remaining"), 18)
	app.air_plan_resolve.pressed.emit()
	for i in 120:
		var pending: Dictionary = air.controls()["pending"]
		if pending.is_empty():
			break
		if pending["type"] == "terrainLoss":
			app.air_list.get_child(0).pressed.emit()
		else:
			app.air_plan_pass.pressed.emit()
	check("54 points flown and plans cleared", [_value(b, "remaining"), _value(b, "flown"),
		b.printed_tracks.values["reserved"]], [18, 54, 0])
	air._lose_ju52(13, "C272")
	app._refresh()
	check("cumulative losses and Dutch VP use different scales",
		[_value(b, "lost"), _value(b, "allied"), _value(b, "remaining")], [13, 2, 18])
	check("vertical track puts 9 above 0", b.printed_tracks._tracks["track.ju52"]["cells"][9].position.y <
		b.printed_tracks._tracks["track.ju52"]["cells"][0].position.y, true)
	s.turn = 2
	s.phase = GameState.Phase.REORGANIZATION
	app._refresh()
	check("second turn carryover before air", [_value(b, "remaining"), _value(b, "flown")], [18, 0])
	s.phase = GameState.Phase.AIR_DROP
	s.begin_phase()
	app._refresh()
	check("second turn air phase", _value(b, "remaining"), 18)
	s.turn = 3
	s.begin_phase()
	app._refresh()
	check("third turn starts at original less losses", [_value(b, "remaining"), _value(b, "lost")], [59, 13])
	s.vp_ledger["airlift"]["lost"] = 0
	s.vp_ledger["airlift"]["remaining"] = 0
	app._refresh()
	check("six markers on zero are all visible", _separated(b) and b.printed_tracks.markers.size() == 10, true)


func _score(app) -> void:
	var s: GameState = app.state
	var b: BoardView = app.board
	s.vp_ledger["airlift"]["lost"] = 5
	s.vp_ledger["destroyedRefinery"] = []
	s.vp_ledger["bridgeControl"] = {}
	for bridge in s.scenario["victory"]["bridges"]:
		s.vp_ledger["bridgeControl"]["|".join(bridge["path"])] = "axis"
	app._refresh()
	var high := s.compute_vp()
	check("German VP track uses gross double-digit points",
		_value(b, "axis") == int(high["axis"]) and int(high["axis"]) >= 10 and
		_value(b, "axis") != int(high["vp"]), true)
	s.profile.on_unit_path_entered(s, "C173", ["32.18", "31.19", "30.18"])
	app._refresh()
	check("losing Rotterdam shifts markers back five", _value(b, "axis"), int(high["axis"]) - 5)
	s.vp_ledger["airlift"]["lost"] = 53
	app._refresh()
	check("Dutch VP tens use the Dutch row", _value(b, "allied"), int(s.compute_vp()["allied"]))
	s.game_over = true
	app._refresh()
	check("game-end rounds losses and counts final awards",
		[_value(b, "axis"), _value(b, "allied")], [int(s.compute_vp()["axis"]), int(s.compute_vp()["allied"])])


func _hex_markers(app) -> void:
	var s: GameState = app.state
	s.game_over = false
	s.vp_ledger["destroyedRefinery"] = ["36.28", "37.28"]
	s.phase = GameState.Phase.PRE_BARRAGE
	s.profile.fire_support.commit_aa("allied", "C014", "31.19")
	var faces: Array = s.airdrop_mod.map_markers()
	check("destroyed refinery faces", faces.filter(func(m): return m["image"].ends_with("misc_destroyed_f.png")).size(), 2)
	check("firing AA face on the gun", faces.any(func(m):
		return m["hex"] == s.unit_state["C014"]["hex"] and m["image"].ends_with("du_AA-Fired_b.png")), true)
	s.phase = GameState.Phase.MOVEMENT
	check("AA face recovered before movement", s.airdrop_mod.map_markers().any(
		func(m): return m["image"].ends_with("du_AA-Fired_b.png")), false)
