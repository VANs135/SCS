extends SceneTree

## AFB 1.11：补员改为盘面/堆叠栏点选；再点一次撤销；没有可补对象时
## 左侧窗口仍留「结束增援」，未用点数要二级确认后留存。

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
	s.profile.begin_replacements(s, "axis")
	app._refresh()

	var supply: Dictionary = s.supply_map("axis")
	var per_hex: Dictionary = {}
	for uid in s.unit_state:
		if s.is_alive(str(uid)) and s.unit_side(str(uid)) == "axis":
			var h := str(s.unit_state[uid].get("hex", ""))
			per_hex[h] = int(per_hex.get(h, 0)) + 1
	var lone_uid := ""
	var lone_hx := ""
	for uid in s.unit_state:
		if not s.is_alive(str(uid)) or s.unit_side(str(uid)) != "axis":
			continue
		var hx := str(s.unit_state[uid].get("hex", ""))
		if hx == "" or not supply.has(hx):
			continue
		if int(per_hex.get(hx, 0)) == 1:
			lone_uid = str(uid)
			lone_hx = hx
			break
	check("找到单枚受损可用算子", lone_uid != "", true)
	if lone_uid == "":
		quit(1)
		return
	s.unit_state[lone_uid]["step_loss"] = true
	app._refresh()
	check("盘面高亮受损单位", app.board.setup_units.has(lone_uid), true)
	var before := int(s.profile.replacement_left(s, "axis"))
	check("单枚盘面点击补员", app._on_repl_unit_hex(lone_hx), true)
	check("补员后恢复满编", bool(s.unit_state[lone_uid].get("step_loss", true)), false)
	check("补员后保留撤销高亮", app.board.setup_units.has(lone_uid), true)
	check("补员扣 1 点", int(s.profile.replacement_left(s, "axis")), before - 1)

	check("再点同一枚可撤销", app._on_repl_unit_hex(lone_hx), true)
	check("撤销后回到减损面", bool(s.unit_state[lone_uid].get("step_loss", false)), true)
	check("撤销后退回 1 点", int(s.profile.replacement_left(s, "axis")), before)
	check("撤销后清掉撤销表", app._repl_undo.has(lone_uid), false)

	# 堆叠栏点受损那一枚，不要求盘面直接点。
	var stack_hx := ""
	var stack_uid := ""
	var stack_ids: Array = []
	for uid in s.unit_state:
		if s.is_alive(str(uid)) and s.unit_side(str(uid)) == "axis":
			var h := str(s.unit_state[uid].get("hex", ""))
			if int(per_hex.get(h, 0)) >= 2 and supply.has(h):
				if h != stack_hx:
					stack_hx = h
					stack_ids.clear()
				stack_ids.append(str(uid))
	if not stack_ids.is_empty():
		stack_uid = str(stack_ids[0])
	if stack_uid != "":
		s.unit_state[stack_uid]["step_loss"] = true
		app._refresh()
		check("堆叠里不直接点盘面补", app._on_repl_unit_hex(stack_hx), false)
		check("盘面点击后堆叠仍减损", bool(s.unit_state[stack_uid].get("step_loss", false)), true)
		check("堆叠里的受损行可点", app._repl_unit_can_toggle(stack_uid), true)
		app._on_panel_unit(stack_uid)
		check("堆叠栏点击后补满", bool(s.unit_state[stack_uid].get("step_loss", true)), false)
		app._on_panel_unit(stack_uid)
		check("堆叠栏再点撤销", bool(s.unit_state[stack_uid].get("step_loss", false)), true)

	# 没有可补对象：窗口不消失，结束增援需要二级确认。
	for uid in s.unit_state:
		if s.unit_side(str(uid)) == "axis":
			s.unit_state[uid]["step_loss"] = false
	s.eliminated.clear()
	s.barrage.air_split_set["axis"] = true
	s.profile._repl_left["axis"] = 2
	app._repl_undo.clear()
	app._repl_end_confirm = false
	app._refresh()
	check("无可补对象时补充兵窗仍在", app.repl_window.visible, true)
	check("结束增援按钮可见", app.repl_end_button.visible, true)
	app._repl_request_end()
	check("首次结束只进入二级确认", app._repl_end_confirm, true)
	check("二级确认按钮显示", app.repl_confirm_button.visible, true)
	check("二级确认可取消", app.repl_cancel_button.visible, true)
	check("此时还留在增援阶段", s.phase, GameState.Phase.REINFORCEMENT)
	app._repl_cancel_end()
	check("取消后回到结束增援", app.repl_end_button.visible, true)
	check("取消后确认键收起", app.repl_confirm_button.visible, false)
	app._repl_request_end()
	app._repl_confirm_end()
	await process_frame
	check("确认后离开增援阶段", s.phase != GameState.Phase.REINFORCEMENT, true)

	print("AFB repl board FAILS=", fails)
	quit(1 if fails > 0 else 0)
