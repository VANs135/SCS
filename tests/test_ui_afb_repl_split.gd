extends SceneTree

## AFB 1.1 / 1.9b / 1.11：同一个增援阶段里，顶栏空军按钮展开拆分窗，
## 同时补充兵窗仍按 1.11 可用，两窗不互相遮挡。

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
	app.work_id = "autumn-for-barbarossa"
	app.scenario_id = "5.0"
	root.add_child(app)
	await process_frame
	await process_frame
	var s = app.state
	s.setup_active = false
	s.turn = 2
	s.profile.on_turn_begin(s)
	s.active_side = "axis"
	s.phase = GameState.Phase.REINFORCEMENT
	s.begin_phase()
	# 制造一枚死杯单位，让 1.11 补充兵窗口必须出现。
	s.eliminate_unit("C071")
	app._refresh()
	check("补充兵窗在增援阶段打开", app.repl_window.visible, true)
	check("补员点数按专规可用", int(s.profile.replacement_left(s, "axis")) > 0, true)
	check("空军按钮可点", app._air_chip_clickable, true)

	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	app._on_air_chip_input(ev)
	check("拆分窗展开", app.air_split_window.visible, true)
	check("补充兵窗没有被拆掉", app.repl_window.visible, true)
	check("拆分窗在补充兵窗下方",
		app.air_split_window.position.y >= app.repl_window.position.y + app.repl_window.size.y,
		true)

	# 两个左侧窗口都展开时，点堆叠格仍要露出可点的堆叠栏。
	var supply: Dictionary = s.supply_map("axis")
	var per_hex := {}
	for uid in s.unit_state:
		if s.is_alive(str(uid)) and s.unit_side(str(uid)) == "axis":
			var h := str(s.unit_state[uid].get("hex", ""))
			per_hex[h] = int(per_hex.get(h, 0)) + 1
	var stack_uid := ""
	var stack_hx := ""
	for uid in s.unit_state:
		if not s.is_alive(str(uid)) or s.unit_side(str(uid)) != "axis":
			continue
		var hx := str(s.unit_state[uid].get("hex", ""))
		if hx != "" and supply.has(hx) and int(per_hex.get(hx, 0)) >= 2:
			stack_uid = str(uid)
			stack_hx = hx
			break
	check("找到可补满的堆叠受损单位", stack_uid != "", true)
	if stack_uid != "":
		s.unit_state[stack_uid]["step_loss"] = true
		app._refresh()
		app._on_hex_clicked(stack_hx)
		app._refresh()
		await process_frame
		await process_frame
		check("拆分子窗展开时点堆叠仍展开堆叠栏", app.panel.visible, true)
		check("展开的是刚点的堆叠", app.selected_hex, stack_hx)
		var row := _find_unit_row(app.panel, s.unit_name(stack_uid))
		check("找到堆叠里的受损行", row != null, true)
		if row != null:
			var rr: Rect2 = row.get_global_rect()
			check("受损行不被补充兵窗或拆分子窗遮挡",
				rr.intersects(app.repl_window.get_global_rect())
				or rr.intersects(app.air_split_window.get_global_rect()), false)
		app._on_panel_unit(stack_uid)
		check("堆叠栏点击后补满受损单位",
			bool(s.unit_state[stack_uid].get("step_loss", true)), false)

	print("AFB repl+split FAILS=", fails)
	quit(1 if fails > 0 else 0)


func _find_unit_row(node: Node, unit_name: String) -> Control:
	if node is PanelContainer \
			and (node as Control).tooltip_text.begins_with(unit_name):
		return node
	for child in node.get_children():
		var found := _find_unit_row(child, unit_name)
		if found != null:
			return found
	return null
