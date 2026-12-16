extends SceneTree

## FJ 2.9 运河桥：右键工兵进架桥态后，候选格高亮、点格在共享边施工；
## 施工/完工桥标都压到格边（走 edge_image_markers，而不是格心 work marker）。
## 运行：godot --headless --path . -s tests/test_fj_bridge_edge_ui.gd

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
	app.work_id = "fallschirmjaeger"
	app.scenario_id = "5.3"
	app.game_mode = "SOLO"
	root.add_child(app)
	for i in 6:
		await process_frame
	var st = app.state
	check("scenario 5.3 loads", st != null, true)
	st.setup_active = false
	st.turn = 10
	st.active_side = "axis"
	st.phase = GameState.Phase.MOVEMENT
	st._place_unit("C261", "2.31", false)
	st.begin_phase()
	# 右键菜单传的是被右击的工兵 uid，即使它不是当前选中单位也应能进架桥态。
	app.selected_unit = ""
	app._start_engineer("canal_bridge", "C261")
	await process_frame
	check("engineer mode now owns C261", app._eng_uid, "C261")
	check("candidate canal hex is highlighted", app.board.highlights.has("2.32"), true)
	check("candidate shared edge is drawn", app.board.edge_marks.size() > 0, true)
	app._engineer_click("2.32")
	await process_frame
	var eng = st.profile.engineers
	var marks: Array = eng.markers()
	check("construction marker is on the shared edge",
		[marks.size(), str(marks[0].get("a", "")), str(marks[0].get("b", ""))],
		[1, "2.31", "2.32"])
	app._refresh()
	await process_frame
	check("board puts the construction counter on the edge",
		app.board.edge_image_markers.size(), 1)
	check("construction counter is not a hex-centre work marker",
		app.board.work_markers.size(), 0)
	check("edge marker carries a texture",
		app.board.edge_image_markers[0]["texture"] != null, true)
	# 下一回合移动阶段完工，换成完工桥贴图。
	st.turn = 11
	st.active_side = "axis"
	st.phase = GameState.Phase.MOVEMENT
	st.begin_phase()
	app._refresh()
	await process_frame
	check("completion removes the construction marker",
		app.board.edge_image_markers.size(), 1)
	check("completion swaps in the finished bridge counter",
		app.board.edge_image_markers[0]["texture"].resource_path.get_file(),
		"ge_bridge_f.png")
	print("FJ BRIDGE EDGE UI fails=", fails)
	quit()
