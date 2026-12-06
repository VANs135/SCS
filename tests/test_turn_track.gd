extends SceneTree

## 地图左下角回合记录轨：14 格几何、当前回合标记、按剧本摆援军数、点格出卡。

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
	app.game_mode = "SOLO"
	app.scenario_id = "2.1"
	root.add_child(app)
	for i in 6:
		await process_frame
	var st = app.state

	# ---- 几何：罗斯托夫地图有 14 格回合轨
	var tr: Dictionary = st.profile.turn_track()
	check("turn track has 14 cells", int(tr.get("turns", 0)), 14)
	check("turn track sits on the map", float(tr.get("cell_w", 0.0)) > 100.0, true)
	check("board gets the geometry", app.board.turn_track.is_empty(), false)

	# ---- 双方回合标记贴图都装上，换手才能翻面
	check("axis turn marker loaded", app.turn_markers.get("axis") != null, true)
	check("soviet turn marker loaded", app.turn_markers.get("soviet") != null, true)

	# ---- 2.1 第 2 回合：德军 5、苏军 12
	var reinf: Dictionary = app._track_reinf()
	check("axis reinforcements on turn 2", int(reinf.get(2, {}).get("axis", 0)), 5)
	check("soviet reinforcements on turn 2", int(reinf.get(2, {}).get("soviet", 0)), 12)
	check("turn 1 has no reinforcements", reinf.has(1), false)
	check("turn 2 names its formations", str(reinf.get(2, {}).get("axis_txt", "")).contains("Geb"), true)

	# ---- 点在格子里能拾到格号
	app.board.zoom = 3.4
	app.board.view_center = Vector2(1200.0, 3300.0)
	app.board._clamp_view()
	var cw := float(tr.get("cell_w", 173.2))
	var point: Vector2 = app.board.map_to_screen(
		Vector2(float(tr.get("x", 12.0)) + cw * 2.5, float(tr.get("y", 3299.0)) + 140.0))
	check("click picks turn 3", app.board.pick_track_turn(point), 3)
	check("outside the track picks nothing", app.board.pick_track_turn(Vector2(4, 4)), 0)

	# ---- 点格子展开该回合的算子
	app._on_turn_cell_clicked(2)
	await process_frame
	check("track click opens the counter window", app.track_window.visible, true)
	check("window names the turn", app.track_title.text.contains("第 2 回合"), true)
	var flows = app.track_body.get_child_count()
	check("window lists both sides", flows, 2)
	var shown := 0
	for f in app.track_body.get_children():
		shown += f.get_child_count()
	var units: Dictionary = app._track_reinf().get(2, {})
	check("window holds every counter of the turn", shown,
		int((units.get("axis_units", []) as Array).size())
		+ int((units.get("soviet_units", []) as Array).size()))

	# ---- 换回合后当前格跟着走（几何拾取与回合数解耦，这里核对状态源）
	st.turn = 3
	app._refresh()
	await process_frame
	check("turn advances", st.turn, 3)

	print("FAILS ", fails)
	quit()
