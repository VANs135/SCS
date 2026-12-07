extends SceneTree

## 2.5 离图炮兵的盘面入口（只验壳，内核见 test_ins_offmap_artillery.gd）：
##  - 炮击阶段自动把“打得到的敌格”压一层薄琥珀（炮台不在盘上，不给按钮不给说明）；
##  - 点这种格，离图炮和盘上炮兵并进同一张候选列表，选中后按同一个炮击键结算；
##  - 打完那门炮本回合就不能再打，覆盖层跟着缩小；第 3 回合没有观察员时覆盖层为空。
## 运行：godot --headless --path . --script tests/test_ui_offmap.gd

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
	app.game_mode = "SOLO"
	app.work_id = "it-never-snows"
	app.scenario_id = "5.1"
	root.add_child(app)
	for i in 6:
		await process_frame
	var st = app.state
	check("scenario loads", st != null, true)
	if st == null:
		print("FAILS=", fails)
		quit(1)
		return
	st.setup_active = false
	st.dz_active = false
	st.active_side = "allied"
	st.turn = 1
	st.phase = GameState.Phase.BARRAGE
	st.begin_phase()
	app._refresh()

	check("5.1 带离图炮池", st.offmap != null, true)
	check("炮击阶段有覆盖提示", app.board.offmap_hexes.size() > 0, true)
	var cov: Array = app.board.offmap_hexes.duplicate()
	check("覆盖格是敌格", st.enemy_units_at(str(cov[0]), "allied").is_empty(), false)

	# 点覆盖格：离图炮应当出现在候选列表里
	var hx := str(cov[0])
	app._select_barrage_target(hx)
	check("进入选炮态", app.mode, "barrage_target")
	check("候选里有离图炮", app.barrage_candidates.has("INS-0463"), true)
	app._on_panel_unit("INS-0463")
	check("选中离图炮", app.barrage_picked.has("INS-0463"), true)

	# 确认炮击：走 offmap_fire，不走盘上 resolve_barrage
	app._resolve_barrage()
	await process_frame
	check("离图炮已记射击", int(st.offmap.fired.get("INS-0463", 0)), 1)
	check("炮击后回普通态", app.mode, "normal")
	app._refresh()
	check("打完这门炮覆盖层缩小或清空",
		app.board.offmap_hexes.size() < cov.size(), true)

	# 第 3 回合：没有观察员，覆盖层为空
	st.turn = 3
	st.phase = GameState.Phase.BARRAGE
	st.begin_phase()
	app._refresh()
	check("第 3 回合无观察员无覆盖", app.board.offmap_hexes.size(), 0)

	# 非炮击阶段不画覆盖
	st.turn = 1
	st.phase = GameState.Phase.MOVEMENT
	st.begin_phase()
	app._refresh()
	check("移动阶段不画覆盖", app.board.offmap_hexes.size(), 0)

	print("")
	if fails == 0:
		print("TOTAL PASS (offmap ui)")
	else:
		print("TOTAL FAILS = ", fails)
	quit()
