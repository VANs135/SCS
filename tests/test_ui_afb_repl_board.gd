extends SceneTree

## AFB 1.11：补充兵盘面交互。死杯按“抽取所需数量→逐枚落地”处理；窗口
## 不再承担结束阶段，结束只走右下角绿色按钮。没有可抽/可补对象时窗口显示
## “保留 N 点补员”。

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
		app._on_hex_clicked(stack_hx)
		app._refresh()
		await process_frame
		await process_frame
		check("点堆叠后堆叠栏露出", app.panel.visible, true)
		check("展开的是刚点的堆叠", app.selected_hex, stack_hx)
		check("堆叠栏里只有该堆的算子",
			app.stack_all, s.hex_units_side(stack_hx, "axis"))
		check("堆叠栏只在补充兵窗下方",
			app.panel.position.y >= app.repl_window.position.y + app.repl_window.size.y, true)
		var row := _find_unit_row(app.panel, s.unit_name(stack_uid))
		check("找到受损单位行", row != null, true)
		if row != null:
			check("受损行不被补充兵窗挡住",
				row.get_global_rect().intersects(app.repl_window.get_global_rect()), false)
		check("堆叠里不直接点盘面补", app._on_repl_unit_hex(stack_hx), false)
		check("盘面点击后堆叠仍减损", bool(s.unit_state[stack_uid].get("step_loss", false)), true)
		check("堆叠里的受损行可点", app._repl_unit_can_toggle(stack_uid), true)
		app._on_panel_unit(stack_uid)
		check("堆叠栏点击后补满", bool(s.unit_state[stack_uid].get("step_loss", true)), false)
		app._on_panel_unit(stack_uid)
		check("堆叠栏再点撤销", bool(s.unit_state[stack_uid].get("step_loss", false)), true)

	# 死杯：一次抽出应放的数量，再逐枚落地；回栏只回待放栏，不回死杯。
	for uid in s.unit_state:
		if s.unit_side(str(uid)) == "axis":
			s.unit_state[uid]["step_loss"] = false
	s.eliminated.clear()
	var dead_uid := ""
	for uid in s.unit_state:
		if s.is_alive(str(uid)) and s.unit_side(str(uid)) == "axis":
			dead_uid = str(uid)
			break
	check("找到可用于死杯的德军算子", dead_uid != "", true)
	if dead_uid == "":
		quit(1)
		return
	s.eliminated.append({"id": dead_uid, "side": "axis", "name": s.unit_name(dead_uid)})
	s.unit_state.erase(dead_uid)
	s.profile._repl_left["axis"] = 3
	s.profile._repl_drawn["axis"] = []
	s.profile._repl_drawn_rec["axis"] = {}
	s.profile._repl_placed["axis"] = {}
	app._repl_drawn_sel.clear()
	app._repl_undo.clear()
	app._refresh()
	var choices: Dictionary = s.profile.replacement_choices(s, "axis")
	check("死杯有 1 枚可抽", (choices.get("dead", []) as Array).size(), 1)
	check("有合法落点", (choices.get("hexes", []) as Array).size() > 0, true)
	check("窗口列出待放栏前为空", (choices.get("drawn", []) as Array).size(), 0)
	check("窗口有抽取按钮", _has_text(app.repl_list, "抽取单位"), true)
	app._repl_draw_all()
	check("抽取后点数扣 1", int(s.profile.replacement_left(s, "axis")), 2)
	check("抽出 1 枚待放", (s.profile.replacement_choices(s, "axis").get("drawn", []) as Array).size(), 1)
	check("抽出的就是死杯那枚", s.profile.replacement_is_drawn(s, "axis", dead_uid), true)
	check("抽出后死杯清空", (s.profile.replacement_choices(s, "axis").get("dead", []) as Array).size(), 0)
	check("抽出后不再出现抽取按钮", _has_text(app.repl_list, "抽取单位"), false)
	check("待放栏用算子图展示", _count_type(app.repl_list, "TextureButton") > 0, true)
	check("窗口无勾选符号", _has_text(app.repl_list, "☐") or _has_text(app.repl_list, "☑"), false)
	check("落点高亮已铺开", app._repl_hexes.size() > 0, true)
	check("盘面高亮已落到格子", app.board.highlights.has(str(app._repl_hexes[0])), true)
	var place_hx := ""
	for hx in app._repl_hexes:
		if int(s.stack_count(str(hx), "axis")) == 0:
			place_hx = str(hx)
			break
	check("找到空格落点", place_hx != "", true)
	if place_hx == "":
		quit(1)
		return
	check("点高亮格放置", app._on_repl_pick_hex(place_hx), true)
	check("算子已上盘", s.is_alive(dead_uid), true)
	check("落点正确", str(s.unit_state[dead_uid].get("hex", "")), place_hx)
	check("放入后从待放栏移除", s.profile.replacement_is_drawn(s, "axis", dead_uid), false)
	check("放入后登记可回栏", s.profile.replacement_is_placed(s, "axis", dead_uid), true)
	check("单枚盘面点击回栏", app._on_repl_unit_hex(place_hx), true)
	check("回栏后离开盘面", s.is_alive(dead_uid), false)
	check("回栏后回到待放栏", s.profile.replacement_is_drawn(s, "axis", dead_uid), true)
	check("回栏不回死杯", (s.profile.replacement_choices(s, "axis").get("dead", []) as Array).size(), 0)
	check("回栏不回死杯、点数不再增加", int(s.profile.replacement_left(s, "axis")), 2)
	# 再放一次，避免结束阶段时仍有待放算子。
	app._repl_drawn_sel = [dead_uid]
	app._on_repl_pick_hex(place_hx)
	check("再次放置成功", s.is_alive(dead_uid), true)

	# 没有可抽、也没有可补：只写保留点数，结束走右下角绿色按钮。
	for uid in s.unit_state:
		if s.unit_side(str(uid)) == "axis":
			s.unit_state[uid]["step_loss"] = false
	s.eliminated.clear()
	s.profile._repl_drawn["axis"] = []
	s.profile._repl_drawn_rec["axis"] = {}
	s.profile._repl_placed["axis"] = {}
	s.profile._repl_left["axis"] = 2
	s.barrage.air_split_set["axis"] = true
	app._repl_drawn_sel.clear()
	app._repl_undo.clear()
	app._refresh()
	check("无可补对象时补充兵窗仍在", app.repl_window.visible, true)
	check("窗口写保留点数", app.repl_hint.text.contains("保留 2 点补员"), true)
	check("窗口不再有结束增援按钮", _has_text(app.repl_list, "结束增援"), false)
	check("窗口不再有二级确认", _has_text(app.repl_list, "点数没用完，是否确认"), false)
	app._on_action("end")
	await process_frame
	check("绿色按钮确认后离开增援阶段", s.phase != GameState.Phase.REINFORCEMENT, true)

	print("AFB repl board FAILS=", fails)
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


func _has_text(node: Node, needle: String) -> bool:
	if node is Button and (node as Button).text.contains(needle):
		return true
	for child in node.get_children():
		if _has_text(child, needle):
			return true
	return false


func _count_type(node: Node, cls: String) -> int:
	var n := 1 if node.get_class() == cls else 0
	for child in node.get_children():
		n += _count_type(child, cls)
	return n
