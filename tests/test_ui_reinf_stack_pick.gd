extends SceneTree

## 增援堆叠默认不选：
## - 非字母入场格（5.11 近卫旅的 C31.09）的增援到场后，移动阶段点该堆叠
##   应打开“入场单位”窗、默认一个不选，由玩家自己挑要离开的单位；
## - 该单位离开后，目的地不再算增援堆叠；
## - 过了增援当回合，该格恢复普通堆叠（整堆默认选中）；
## - 增援到场标记随状态快照保存与恢复。

var fails := 0
var pass_n := 0


func check(label: String, got, want) -> void:
	var ok: bool = got == want
	if ok:
		pass_n += 1
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var packed = load("res://main.tscn")
	var app = packed.instantiate()
	app.work_id = "it-never-snows"
	app.scenario_id = "5.11"
	root.add_child(app)
	await process_frame
	await process_frame

	var s = app.state
	s.setup_active = false
	s.dz_active = false
	s.due_reinforcements = s.due_reinforcements.filter(
		func(b): return int(b.get("turn", 1)) >= 13)
	s.turn = 13
	s.active_side = "allied"
	s.phase = GameState.Phase.REINFORCEMENT
	s.begin_phase()
	app._refresh()
	await process_frame
	await process_frame
	check("5.11 第 13 回合盟军增援窗打开", app.reinf_window.visible, true)
	check("5.11 可选增援停窗给玩家决定", s.reinforcement_choices.size(), 2)
	if s.reinforcement_choices.is_empty():
		print("RESULT fails=", fails)
		quit(1)
		return

	# 直接接受第一组：9 枚全部落在非字母入场格 C31.09。
	var idx := int(s.reinforcement_choices[0]["index"])
	check("接受第一组可选增援", s.resolve_reinforcement(idx, "enter"), true)
	var here: Array = s.hex_units_side("C.31.9", "allied")
	check("9 枚近卫旅全部到达 C31.09", here.size(), 9)
	check("C31.09 不是字母入场区", s.is_entry_hex("C.31.9"), false)
	check("核心识别 C31.09 为本回合增援到场格",
		s.has_reinforcement_arrival_at("C.31.9", "allied"), true)
	check("对手方不误认该格增援堆叠",
		s.has_reinforcement_arrival_at("C.31.9", "german"), false)
	var first_uid := str(here[0])
	check("到场单位记录增援回合", int(s.unit_state[first_uid].get("reinf_turn", -1)), 13)
	check("到场单位记录增援落格", str(s.unit_state[first_uid].get("reinf_hex", "")), "C.31.9")
	check("非字母入场格不获得 1.12a 入场区标记",
		int(s.unit_state[first_uid].get("entry_turn", -1)), -1)

	# 快照保存与恢复保留标记。
	var snap: Dictionary = s._capture_state()
	var restored: GameState = load("res://scripts/core/game_state.gd").new()
	restored.load_work("it-never-snows", "5.11", 511)
	restored._restore_state(snap)
	check("快照恢复后仍识别增援堆叠",
		restored.has_reinforcement_arrival_at("C.31.9", "allied"), true)

	# 联机镜像：裁判 view 的 reinfTurn / reinfHex 下发到客机后同样识别。
	var client_gs: GameState = load("res://scripts/core/game_state.gd").new()
	client_gs.load_work("it-never-snows", "5.11", 511)
	var view_units := {}
	for raw in here:
		view_units[str(raw)] = {
			"hex": "C.31.9", "side": "allied", "reinfTurn": 13, "reinfHex": "C.31.9",
		}
	NetViewMirror.apply(client_gs, {
		"turn": 13, "phase": GameState.Phase.MOVEMENT, "activeSide": "allied",
		"units": view_units,
	})
	check("联机客机镜像后仍识别增援堆叠",
		client_gs.has_reinforcement_arrival_at("C.31.9", "allied"), true)

	# 进入移动阶段，关掉增援窗，点 C31.09 堆叠。
	s.reinforcement_hold_pending = false
	s.reinforcement_choices.clear()
	s.phase = GameState.Phase.MOVEMENT
	app._refresh()
	await process_frame
	await process_frame
	if app.result_card != null:
		app.result_card.visible = false
	check("移动阶段增援窗关闭", app.reinf_window.visible, false)
	check("进入移动阶段", s.phase, GameState.Phase.MOVEMENT)
	check("刷新后仍识别增援到场格", s.has_reinforcement_arrival_at("C.31.9", "allied"), true)
	check("移动阶段属于可移动阶段", app._is_phased_move(), true)
	app._select_hex("C.31.9", false)
	check("增援堆叠打开入场单位窗", app.entry_pick_open, true)
	check("增援堆叠默认不选", app.selected_units.size(), 0)
	check("增援堆叠仍列出整堆", app.stack_all.size(), 9)
	check("增援堆叠面板可见", app.panel.visible, true)
	check("增援堆叠面板为入场模式", app.panel.entry_mode, true)
	check("增援堆叠面板无默认高亮", app.panel.active_units.size(), 0)

	# 自己选哪些单位离开：点一枚选中，再点多选，取消仍可单个点回。
	app._on_panel_unit(first_uid)
	check("点第一枚只选中这一枚", app.selected_units, [first_uid])
	check("面板高亮所选单位", app.panel.active_units, [first_uid])
	var second_uid := ""
	for raw in here:
		if str(raw) != first_uid:
			second_uid = str(raw)
			break
	app._on_panel_unit(second_uid)
	check("移动阶段可多选要离开的单位", app.selected_units, [first_uid, second_uid])
	app._on_panel_unit(first_uid)
	check("再点一次取消该单位", app.selected_units, [second_uid])

	# 只走选中的那一枚，未选中的留在增援堆叠。
	var dest := ""
	for raw in app.board.range_hexes:
		var hx := str(raw)
		if hx != "C.31.9" and s.hex_units(hx).is_empty():
			dest = hx
			break
	check("选中的增援单位有可走落点", dest != "", true)
	if dest != "":
		await app._walk_to(dest, true)
		check("只移动选中的单位", str(s.unit_state[second_uid]["hex"]), dest)
		check("未选中的单位留在原地", str(s.unit_state[first_uid]["hex"]), "C.31.9")
		check("目的地不再算增援堆叠", s.has_reinforcement_arrival_at(dest, "allied"), false)
		if app.result_card != null:
			app.result_card.visible = false
		app._select_hex(dest, false)
		check("点已离开单位的目的地不开入场窗", app.entry_pick_open, false)
		check("已离开单位按普通堆叠选中", app.selected_units.has(second_uid), true)
		# 原格仍有未离开的增援单位，重新点开仍是默认不选。
		app._select_hex("C.31.9", false)
		check("原增援格仍有增援单位时仍默认不选", app.entry_pick_open, true)
		check("原增援格再选仍为空选中", app.selected_units.size(), 0)

	# 下一回合恢复普通堆叠：整堆默认选中。
	s.turn = 14
	app._select_hex("C.31.9", false)
	check("非增援当回合不再开入场窗", app.entry_pick_open, false)
	check("普通堆叠仍默认全选", app.selected_units.size(), app.stack_all.size())
	check("普通堆叠仍选中有单位", app.selected_units.size() > 0, true)

	if is_instance_valid(app):
		app.queue_free()
	print("\nUI REINF STACK PICK  %s  (%d passed, %d fails)" % [
		"PASS" if fails == 0 else "FAIL", pass_n, fails])
	quit(0 if fails == 0 else 1)