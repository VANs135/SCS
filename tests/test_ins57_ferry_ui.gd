extends SceneTree

## 5.7 奈梅亨：B.22.33 是被 Sea Line 围住的封锁格，两侧分别是
## 南岸 B.21.33 与北岸 B.23.34。从南岸造跨整格渡口时，候选必须
## 找这一对岸，不能把旁边的全格桥格（B.22.34 / B.23.33）当对岸。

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
	app.scenario_id = "5.7"
	root.add_child(app)
	for i in 6:
		await process_frame
	var st = app.state
	check("5.7 loads", st != null, true)
	if st == null:
		print("FAILS=", fails)
		quit(1)
		return
	st.setup_active = false
	st.dz_active = false
	st.active_side = "allied"
	st.phase = GameState.Phase.MOVEMENT
	st.begin_phase()
	var uid := "INS-0361"
	st._place_unit(uid, "B.21.33", false)
	st.unit_state[uid]["moved"] = false
	st.unit_state[uid]["mp_spent"] = 0.0
	app.selected_hex = "B.21.33"
	app.selected_units = [uid]
	app.selected_unit = uid
	app._start_engineer("ferry")

	var found := {}
	for c in app._eng_cands:
		if str(c.get("middle", "")) == "B.22.33":
			found = c
	check("封锁格渡口候选存在", not found.is_empty(), true)
	if not found.is_empty():
		check("渡口对岸是北岸 B.23.34", str(found.get("hex", "")), "B.23.34")
		check("渡口锚格是封锁格 B.22.33", str(found.get("middle", "")), "B.22.33")
		check("两岸是一对相对格边", (found.get("spans", []) as Array).size(), 2)
	for c in app._eng_cands:
		check("不把全格桥 B.22.34 当渡口对岸", str(c.get("hex", "")) == "B.22.34", false)
		check("不把全格桥 B.23.33 当渡口对岸", str(c.get("hex", "")) == "B.23.33", false)
		check("不把桥格当渡口锚格", str(c.get("middle", "")) == "B.22.34", false)

	# 南岸 B.21.34 跨 B.22.33 到北侧的 B.23.33（全格桥格）。
	# 这里必须是跨整格渡口，不能再退化成「只跨一边」进 B.22.33。
	app._exit_engineer()
	st._place_unit(uid, "B.21.34", false)
	st.unit_state[uid]["moved"] = false
	st.unit_state[uid]["mp_spent"] = 0.0
	app.selected_hex = "B.21.34"
	app.selected_units = [uid]
	app.selected_unit = uid
	app._start_engineer("ferry")
	var west := {}
	for c in app._eng_cands:
		if str(c.get("middle", "")) == "B.22.33":
			west = c
	check("B.21.34 的封锁格渡口候选存在", not west.is_empty(), true)
	if not west.is_empty():
		check("B.21.34 对岸是 B.23.33", str(west.get("hex", "")), "B.23.33")
		check("B.21.34 渡口是跨整格", bool(west.get("full_hex", false)), true)
		check("B.21.34 渡口两跳", (west.get("spans", []) as Array).size(), 2)
		var sp: Array = west.get("spans", [])
		check("B.21.34 渡口两跳都从锚格出发",
			str((sp[0] as Array)[0]) == "B.22.33" and str((sp[1] as Array)[0]) == "B.22.33", true)
		app._on_hex_clicked("B.23.33")
		check("B.21.34 能实际造出跨整格渡口", st.engineer_works.size(), 1)
		var made: Dictionary = st.engineer_works[0] if st.engineer_works.size() > 0 else {}
		check("造出的渡口锚在封锁格", str(made.get("hex", "")), "B.22.33")
		check("工兵下水到封锁格", str(st.unit_state[uid]["hex"]), "B.22.33")

	# 全格桥 B.22.34 本身有六条海线，桥的存在不禁止再架跨整格渡口（1.15b）。
	app._exit_engineer()
	st._place_unit(uid, "B.21.34", false)
	st.unit_state[uid]["moved"] = false
	st.unit_state[uid]["mp_spent"] = 0.0
	app.selected_hex = "B.21.34"
	app.selected_units = [uid]
	app.selected_unit = uid
	app._start_engineer("ferry")
	var over_bridge := {}
	for c in app._eng_cands:
		if str(c.get("middle", "")) == "B.22.34":
			over_bridge = c
	check("全格桥格能作为跨整格渡口中锚", not over_bridge.is_empty(), true)
	if not over_bridge.is_empty():
		check("全格桥格对岸是 B.23.35", str(over_bridge.get("hex", "")), "B.23.35")
		check("全格桥格渡口是跨整格", bool(over_bridge.get("full_hex", false)), true)
		app._on_hex_clicked("B.23.35")
		check("全格桥格能实际造出渡口", st.engineer_works.size(), 1)
		check("工兵进入全格桥格摆渡", str(st.unit_state[uid]["hex"]), "B.22.34")

	# 1.13：全格桥被炸毁后桥已不存在，B.22.34 退回 Enclosed，必须能摆渡。
	app._exit_engineer()
	st.engineer_works.clear()
	for wb in st.bridges:
		if str(wb.get("id", "")) == "B22.34":
			wb["status"] = "blown"
	check("炸毁后 B.22.34 不再算全格桥", st.is_full_hex_bridge("B.22.34"), false)
	check("炸毁后 B.22.34 按 Enclosed 处理", st.is_enclosed_hex("B.22.34"), true)
	st._place_unit(uid, "B.21.34", false)
	st.unit_state[uid]["moved"] = false
	st.unit_state[uid]["mp_spent"] = 0.0
	app.selected_hex = "B.21.34"
	app.selected_units = [uid]
	app.selected_unit = uid
	app._start_engineer("ferry")
	var blown_full := {}
	for c in app._eng_cands:
		if str(c.get("middle", "")) == "B.22.34":
			blown_full = c
	check("炸毁桥格能作为跨整格渡口中锚", not blown_full.is_empty(), true)
	if not blown_full.is_empty():
		check("炸毁桥格对岸是 B.23.35", str(blown_full.get("hex", "")), "B.23.35")
		check("炸毁桥格渡口是跨整格", bool(blown_full.get("full_hex", false)), true)
		app._on_hex_clicked("B.23.35")
		check("炸毁桥格能实际造出渡口", st.engineer_works.size(), 1)
		check("工兵进入炸毁桥格摆渡", str(st.unit_state[uid]["hex"]), "B.22.34")

	# 5.7 实战：工兵走到 A.21.2（Waal 南岸），东北侧的 A.22.2 是
	# 「北岸土地 + 其余临水」的水格，不是六边全 Enclosed。1.15b 只要求
	# 跨整格用一对相对海线，不能因为中间格没收死就退化成单边渡口。
	app._exit_engineer()
	st.engineer_works.clear()
	st._place_unit(uid, "A.21.2", false)
	st.unit_state[uid]["moved"] = false
	st.unit_state[uid]["mp_spent"] = 0.0
	app.selected_hex = "A.21.2"
	app.selected_units = [uid]
	app.selected_unit = uid
	app._start_engineer("ferry")
	var partial := {}
	for c in app._eng_cands:
		if str(c.get("middle", "")) == "A.22.2":
			partial = c
	check("非全封闭水格 A.22.2 也能跨整格摆渡", not partial.is_empty(), true)
	if not partial.is_empty():
		check("A.21.2 对岸是 A.23.3", str(partial.get("hex", "")), "A.23.3")
		check("A.22.2 渡口是跨整格", bool(partial.get("full_hex", false)), true)
		check("A.22.2 不被当成单边渡口落点", partial.get("hex", "") == "A.22.2", false)
		app._on_hex_clicked("A.23.3")
		check("A.21.2 能实际造出跨整格渡口", st.engineer_works.size(), 1)
		check("工兵进入 A.22.2 摆渡", str(st.unit_state[uid]["hex"]), "A.22.2")
		check("A.21.2 与 A.23.3 直连", st.engineer_ferry_links("A.21.2").has("A.23.3"), true)

	print("FAILS=", fails)
	quit(1 if fails > 0 else 0)
