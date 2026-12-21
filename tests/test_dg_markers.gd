extends SceneTree
## 四作 DG 标记：各用本作品印制的混乱标记图覆盖在盘面算子与左侧堆叠栏上。

var failures := 0


func _init() -> void:
	call_deferred("_run")


func check(label: String, actual: Variant, expected: Variant) -> void:
	if actual == expected:
		print("PASS ", label)
	else:
		failures += 1
		print("FAIL ", label, " got=", actual, " expected=", expected)


func _run() -> void:
	var works := [
		{"id": "autumn-for-barbarossa", "dir": "afb", "scenario": "5.0",
			"dg": {"axis": "GE_DG.png", "soviet": "SU_DG.png"}},
		{"id": "fallschirmjaeger", "dir": "fj", "scenario": "5.1",
			"dg": {"axis": "misc_DG_Germ.png", "allied": "misc_DG_dutch.png"}},
		{"id": "it-never-snows", "dir": "ins", "scenario": "5.4",
			"dg": {"allied": "Allied_DG-UK-US.png", "german": "AxisDG.png"}},
		{"id": "rostov-41", "dir": "rostov", "scenario": "2.4",
			"dg": {"axis": "GE_DG.png", "soviet": "SU_DG.png"}},
	]
	var home = load("res://home.tscn").instantiate()
	root.add_child(home)
	await process_frame
	home.mode_name = "SOLO"
	for entry in works:
		home._start_game(str(entry["id"]), str(entry["scenario"]))
		await process_frame
		await process_frame
		var app = home.get_node_or_null("Main")
		check("%s board created" % entry["id"], app != null, true)
		if app == null:
			continue
		var g = app.state
		var dir := str(entry["dir"])
		var expected: Dictionary = entry["dg"]
		var side_textures := {}
		for side in g.profile.side_ids():
			var file := str(expected.get(str(side), ""))
			check("%s %s configured DG art exists" % [entry["id"], side],
				file != "" and FileAccess.file_exists("res://assets/markers/%s/%s" % [dir, file]), true)
			var bds = app.board.status_marker_textures.get(side, {})
			var pds = app.panel.status_marker_textures.get(side, {})
			check("%s %s board has work DG texture" % [entry["id"], side],
				bds is Dictionary and bds.get("dg", null) is Texture2D, true)
			check("%s %s panel has work DG texture" % [entry["id"], side],
				pds is Dictionary and pds.get("dg", null) is Texture2D, true)
			if pds is Dictionary:
				check("%s %s board/panel share the DG texture" % [entry["id"], side],
					pds.get("dg", null) == app.board.status_marker_textures.get(side, {}).get("dg", null), true)
				side_textures[str(side)] = pds.get("dg", null)
		if side_textures.size() >= 2:
			var values: Array = side_textures.values()
			check("%s two sides use distinct DG art" % entry["id"], values[0] != values[1], true)

		# 堆叠栏单行：DG 单位必须压上本作品的 DG 标记贴图，而不是靠红色遮罩。
		for side in g.profile.side_ids():
			var uid := _first_counter_unit(app, str(side))
			check("%s %s has a counter unit" % [entry["id"], side], uid != "", true)
			if uid == "":
				continue
			g.unit_state[uid]["dg"] = true
			var grid := GridContainer.new()
			root.add_child(grid)
			app.panel._unit_row(uid, true, false, false, grid)
			var row := grid.get_child(0)
			var mark := row.find_child("混乱标记", true, false)
			var want_tex = app.board.status_marker_textures.get(side, {}).get("dg", null)
			check("%s %s stack row overlays work DG texture" % [entry["id"], side],
				mark is TextureRect and mark.texture == want_tex, true)
			if mark != null:
				check("%s %s stack row DG mark belongs to the unit" % [entry["id"], side],
					str(mark.get_meta("uid", "")) == uid, true)
			check("%s %s stack row tooltip mentions DG" % [entry["id"], side],
				row.tooltip_text.contains("混乱"), true)
			grid.free()

		# 贴图缺失时也不能退回红色遮罩：应出现黑底白字 DG 角标。
		if str(entry["dir"]) == "rostov":
			var fallback_uid := _first_counter_unit(app, "soviet")
			if fallback_uid != "":
				g.unit_state[fallback_uid]["dg"] = true
				var saved: Dictionary = app.panel.status_marker_textures
				app.panel.status_marker_textures = {}
				var grid2 := GridContainer.new()
				root.add_child(grid2)
				app.panel._unit_row(fallback_uid, true, false, false, grid2)
				var mark2 := grid2.get_child(0).find_child("混乱标记", true, false)
				check("missing DG art falls back to a readable DG badge",
					mark2 != null and mark2.get_child_count() > 0 \
					and (mark2.get_child(0) as Label).text == "DG", true)
				grid2.free()
				app.panel.status_marker_textures = saved

		home._on_back_to_menu()
		await process_frame
		await process_frame
		home.mode_name = "SOLO"
	home.queue_free()
	await process_frame
	print("DG MARKERS fails=", failures)
	quit(int(failures > 0))


func _first_counter_unit(app, side: String) -> String:
	var g = app.state
	for raw in g.unit_state:
		var uid := str(raw)
		if not g.is_alive(uid) or g.unit_side(uid) != side:
			continue
		if g.unit_def(uid).is_empty():
			continue
		if app.panel._counter_texture(uid) != null:
			return uid
	# 空降开局等剧本里某一方还在待空投池、盘面没有落子；仍可用于渲染单行测试。
	for raw in g.unit_defs:
		var uid := str(raw)
		if g.unit_side(uid) != side or g.unit_def(uid).is_empty():
			continue
		if app.panel._counter_texture(uid) != null:
			if not g.unit_state.has(uid):
				g.unit_state[uid] = {"hex": "", "controller": side}
			return uid
	return ""