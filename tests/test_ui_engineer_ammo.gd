extends SceneTree

## 1.15 工兵盘面交互 + 2.1g 弹药点入口：这两项内核早已在，这里只验壳。
##  - 工兵态：进态铺格边、点候选边就作业、点了别处只提示、cancel 退态；
##  - 架桥：掷骰卡出现，成功则单位寄存成桥标、盘面撤算子；
##  - 弹药点：花 1 枚滑翔点、池子 +1 或丢失、结果卡出来。
## 运行：godot --headless --path . --script tests/test_ui_engineer_ammo.gd

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _find_unit_def(caps_have: String, caps_not: String) -> Dictionary:
	var f := FileAccess.open("res://data/works/ins/units.json", FileAccess.READ)
	var data = JSON.parse_string(f.get_as_text())
	var pool: Array = data["units"] if data is Dictionary and data.get("units") is Array else data
	for d in pool:
		if not (d is Dictionary):
			continue
		if str(d.get("side", "")) != "allied":
			continue
		var caps: Array = d.get("capabilities", [])
		if caps.has(caps_have) and (caps_not == "" or not caps.has(caps_not)):
			return d
	return {}


func _find_button(node: Node, text: String) -> Button:
	if node == null:
		return null
	for c in node.get_children():
		if c is Button and (c as Button).text == text:
			return c as Button
		var deep := _find_button(c, text)
		if deep != null:
			return deep
	return null


func _find_self_full_ferry_hex(st) -> Dictionary:
	for hx in st.hexes:
		var hxs := str(hx)
		var dirs: Dictionary = st._dir_of.get(hxs, {})
		for d in ["N", "NE", "SE"]:
			var opp := str(HexGrid.OPPOSITE.get(str(d), ""))
			var a := ""
			var b := ""
			for nb in dirs.keys():
				var nd := str(dirs[nb])
				if nd == str(d):
					a = str(nb)
				elif nd == opp:
					b = str(nb)
			if a == "" or b == "":
				continue
			if not str(st.edge_kind(hxs, a)).to_lower().contains("sea_line") \
					or not str(st.edge_kind(hxs, b)).to_lower().contains("sea_line"):
				continue
			if st.is_full_hex_water(a) or st.is_full_hex_water(b):
				continue
			if not st.engineer_work_for(hxs, a).is_empty() \
					or not st.engineer_work_for(hxs, b).is_empty():
				continue
			if not st.engineer_ferry_links(hxs).is_empty():
				continue
			return {"hex": hxs, "a": a, "b": b}
	return {}


func _find_adjacent_enclosed_pair(st) -> Dictionary:
	for target in st.hexes:
		var tx := str(target)
		if not st.is_enclosed_hex(tx):
			continue
		for nb in HexGrid.neighbors(tx):
			var hx := str(nb)
			if hx == "" or not st.hexes.has(hx) or st.is_full_hex_water(hx):
				continue
			if not str(st.edge_kind(tx, hx)).to_lower().contains("sea_line"):
				continue
			var away := str(HexGrid.direction_between(tx, hx))
			var opp := str(HexGrid.neighbor_key(tx, str(HexGrid.OPPOSITE.get(away, ""))))
			if away == "" or opp == "" or not st.hexes.has(opp) \
					or st.is_full_hex_water(opp):
				continue
			if not str(st.edge_kind(tx, opp)).to_lower().contains("sea_line"):
				continue
			if not st.engineer_work_for(tx, hx).is_empty() \
					or not st.engineer_work_for(tx, opp).is_empty():
				continue
			return {"target": tx, "bank": hx, "opp": opp}
	return {}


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
	st.phase = GameState.Phase.MOVEMENT
	st.begin_phase()

	# ---- 找一条素净的双岸海线格边 -----------------------------------------
	var sea_a := ""
	var sea_b := ""
	for hx in st.hexes:
		var hxs := str(hx)
		for to in (st._dir_of.get(hxs, {}) as Dictionary).keys():
			var kind := str(st.edge_kind(hxs, str(to))).to_lower()
			if not kind.contains("sea_line") or kind.contains("ferry") or kind.contains("bridge"):
				continue
			if not bool(st.hexes.get(str(to), {}).get("on_map", true)):
				continue
			sea_a = hxs
			sea_b = str(to)
			break
		if sea_a != "":
			break
	check("map has a plain sea-line hexside", sea_a != "" and sea_b != "", true)
	if sea_a == "":
		print("FAILS=", fails)
		quit(1)
		return

	var eng_def := _find_unit_def("engineer_emplace", "bridging_unit")
	var brg_def := _find_unit_def("bridging_unit", "")
	check("data has an engineer", not eng_def.is_empty(), true)
	check("data has a bridging unit", not brg_def.is_empty(), true)
	st.unit_defs["T-ENG"] = eng_def
	st.unit_defs["T-BRG"] = brg_def
	st._place_unit("T-ENG", sea_a, false)
	st._place_unit("T-BRG", sea_a, false)

	# ---- 工兵态：进态铺格边，点候选边就造渡口 -----------------------------
	app.selected_hex = sea_a
	app.selected_units = ["T-ENG"]
	app.selected_unit = "T-ENG"
	app._refresh_work_rule_menu()
	var rule_labels: Array = []
	for a in app._work_rule_actions:
		rule_labels.append(str(a.get("label", "")))
	check("right-click menu offers the ferry", rule_labels.has("造渡口"), true)
	check("acceptance: action panel no longer repeats the engineer buttons",
		_find_button(app.panel, "渡口"), null)
	app._on_hex_long_pressed(sea_a, Vector2(40, 40))
	check("right-click / long press opens the action menu", app.rule_popup.visible, true)
	check("the menu carries the ferry action", app.rule_popup.item_count, 1)
	app.rule_popup.hide()
	app._start_engineer("ferry")
	check("engineer mode opens", app._eng_mode, true)
	check("engineer mode drives the board", app.board.mode, "engineer")
	check("candidate edge is marked", app.board.edge_marks.size() > 0, true)
	check("candidate hex is washed", app.board.highlights.has(sea_b), true)
	check("engineer keeps its own hex unwashed", app.board.highlights.has(sea_a), false)
	app._on_hex_clicked(sea_b)
	check("clicking the edge builds the ferry", st.engineer_works.size(), 1)
	check("ferry kind", str(st.engineer_works[0].get("kind", "")), "ferry")
	check("ferry mode closes after the work", app._eng_mode, false)
	check("edge marks are cleared", app.board.edge_marks.size(), 0)

	# 撤单边渡口：本岸也是候选，点本岸就留在原地。
	app._start_engineer("ferry_down")
	var has_own := false
	var has_other := false
	for c in app._eng_cands:
		if str(c.get("hex", "")) == sea_a:
			has_own = true
		if str(c.get("hex", "")) == sea_b:
			has_other = true
	check("single ferry offers the original bank", has_own, true)
	check("single ferry offers the opposite bank", has_other, true)
	app._on_hex_clicked(sea_a)
	check("taking down a single ferry removes it", st.engineer_works.size(), 0)
	check("single ferry stays on the chosen original bank",
		str(st.unit_state["T-ENG"]["hex"]), sea_a)
	st.unit_state["T-ENG"]["mp_spent"] = 0.0
	st.unit_state["T-ENG"]["moved"] = false

	# ---- 工兵态：点自己所在格退态、点别处只提示、cancel 退态 -------------
	app._start_engineer("ferry")
	app._on_hex_clicked(sea_a)
	check("clicking the engineer's own hex keeps the two-click ferry mode", app._eng_mode, true)
	app._on_hex_clicked(sea_b)
	check("second click on the target builds the ferry", st.engineer_works.size(), 1)
	app._exit_engineer()
	st.engineer_works.clear()
	st.unit_state["T-ENG"]["mp_spent"] = 0.0
	st.unit_state["T-ENG"]["moved"] = false
	app._start_engineer("ferry")
	var far := ""
	for nb in HexGrid.neighbors(sea_a):
		if str(nb) != sea_b and st.hexes.has(str(nb)):
			far = str(nb)
			break
	if far != "":
		app._on_hex_clicked(far)
		check("a stray click keeps the engineer mode", app._eng_mode, true)
	app._on_action("cancel")
	check("cancel leaves the engineer mode", app._eng_mode, false)
	check("cancel clears the edge marks", app.board.edge_marks.size(), 0)

	# ---- 初设特例：工兵初设就在封锁格内，点目标岸预置渡口 ----------------
	var full := _find_self_full_ferry_hex(st)
	check("map has a self-anchored full-hex ferry pair", not full.is_empty(), true)
	if not full.is_empty():
		st.unit_state["T-ENG"]["hex"] = str(full["hex"])
		st.unit_state["T-ENG"]["mp_spent"] = 0.0
		st.unit_state["T-ENG"]["moved"] = false
		st.setup_active = true
		st.setup_side = "allied"
		st.scenario["setupEngineerFerry"] = {"uid": "T-ENG"}
		app.selected_hex = str(full["hex"])
		app.selected_units = ["T-ENG"]
		app.selected_unit = "T-ENG"
		app._start_setup_ferry()
		check("setup ferry mode opens", app._eng_mode, true)
		var has_setup_target := false
		for c in app._eng_cands:
			if str(c.get("hex", "")) == str(full["b"]):
				has_setup_target = true
		check("setup ferry offers the far bank as a target", has_setup_target, true)
		if has_setup_target:
			app._on_hex_clicked(str(full["b"]))
			var last: Dictionary = st.engineer_works[-1] if not st.engineer_works.is_empty() else {}
			check("clicking the far bank preplaces the full ferry", str(last.get("kind", "")), "ferry")
			check("setup full ferry keeps both spans", (last.get("spans", []) as Array).size(), 2)
			check("setup ferry is marked as setup", bool(last.get("setup", false)), true)
			check("engineer stays in the anchor hex",
				str(st.unit_state["T-ENG"]["hex"]), str(full["hex"]))
			check("setup ferry counts as placed", st.setup_engineer_ferry_placed(), true)
		st.setup_active = false
		st.scenario.erase("setupEngineerFerry")
		st.engineer_works.clear()
		st.unit_state["T-ENG"]["hex"] = sea_a
		st.unit_state["T-ENG"]["mp_spent"] = 0.0
		st.unit_state["T-ENG"]["moved"] = false

	# ---- 普通移动：工兵自身站在有两组相对海线的格内，跨两海线 -----------------
	if not full.is_empty():
		st.setup_active = false
		st.active_side = "allied"
		st.phase = GameState.Phase.MOVEMENT
		st.begin_phase()
		st.engineer_works.clear()
		st.unit_state["T-ENG"]["hex"] = str(full["hex"])
		st.unit_state["T-ENG"]["mp_spent"] = 0.0
		st.unit_state["T-ENG"]["moved"] = false
		app.selected_hex = str(full["hex"])
		app.selected_units = ["T-ENG"]
		app.selected_unit = "T-ENG"
		app._start_engineer("ferry")
		var has_normal_self := false
		var has_paired_single := false
		for c in app._eng_cands:
			if str(c.get("hex", "")) == str(full["b"]) and bool(c.get("full_hex", false)):
				has_normal_self = true
			if str(c.get("hex", "")) == str(full["a"]) and not bool(c.get("full_hex", false)):
				has_paired_single = true
		check("normal movement offers a self-anchored full-hex target", has_normal_self, true)
		check("a paired bank is not offered as a single-edge ferry", has_paired_single, false)
		if has_normal_self:
			app._on_hex_clicked(str(full["b"]))
			var normal_last: Dictionary = st.engineer_works[-1] if not st.engineer_works.is_empty() else {}
			check("normal self ferry keeps two spans", (normal_last.get("spans", []) as Array).size(), 2)
			check("normal self ferry stays in the anchor hex",
				str(st.unit_state["T-ENG"]["hex"]), str(full["hex"]))
		st.engineer_works.clear()
		st.unit_state["T-ENG"]["hex"] = sea_a
		st.unit_state["T-ENG"]["mp_spent"] = 0.0
		st.unit_state["T-ENG"]["moved"] = false

	# ---- 工兵在封锁格旁：跨整格造渡口，工兵进格；撤渡口选一侧岸 ----------
	var adj := _find_adjacent_enclosed_pair(st)
	check("map has an enclosed hex with two land banks", not adj.is_empty(), true)
	if not adj.is_empty():
		st.unit_state["T-ENG"]["hex"] = str(adj["bank"])
		st.unit_state["T-ENG"]["mp_spent"] = 0.0
		st.unit_state["T-ENG"]["moved"] = false
		app.selected_hex = str(adj["bank"])
		app.selected_units = ["T-ENG"]
		app.selected_unit = "T-ENG"
		app._refresh_work_rule_menu()
		app._start_engineer("ferry")
		var has_adj := false
		for c in app._eng_cands:
			if str(c.get("hex", "")) == str(adj["opp"]) and bool(c.get("full_hex", false)):
				has_adj = true
		check("engineer beside the enclosed hex gets the full-hex target", has_adj, true)
		if has_adj:
			app._on_hex_clicked(str(adj["opp"]))
			check("full ferry from the bank enters the enclosed hex",
				str(st.unit_state["T-ENG"]["hex"]), str(adj["target"]))
			var last_adj: Dictionary = st.engineer_works[-1]
			check("full ferry from the bank keeps two spans",
				(last_adj.get("spans", []) as Array).size(), 2)
			app._refresh_work_rule_menu()
			app._start_engineer("ferry_down")
			var has_adj_bank := false
			var has_adj_opp := false
			for c in app._eng_cands:
				if str(c.get("hex", "")) == str(adj["bank"]):
					has_adj_bank = true
				if str(c.get("hex", "")) == str(adj["opp"]):
					has_adj_opp = true
			check("take-down beside the enclosed hex offers the near bank", has_adj_bank, true)
			check("take-down beside the enclosed hex offers the far bank", has_adj_opp, true)
			app._on_hex_clicked(str(adj["opp"]))
			check("engineer leaves the enclosed hex on the chosen bank",
				str(st.unit_state["T-ENG"]["hex"]), str(adj["opp"]))
			st.unit_state["T-ENG"]["hex"] = sea_a
			st.unit_state["T-ENG"]["mp_spent"] = 0.0
			st.unit_state["T-ENG"]["moved"] = false

	# ---- 架桥：掷骰卡 + 单位寄存成桥标 -----------------------------------
	st.profile.rules.profile_data["engineers"]["bridgeSuccessRolls"] = [1, 6]
	app.selected_hex = sea_a
	app.selected_units = ["T-BRG"]
	app.selected_unit = "T-BRG"
	st.unit_state["T-BRG"]["hex"] = sea_a
	st.unit_state["T-BRG"]["mp_spent"] = 0.0
	st.unit_state["T-BRG"]["moved"] = false
	st.unit_state["T-BRG"].erase("bridge_try_turn")
	app._start_engineer("bridge")
	check("bridge mode opens", app._eng_mode, true)
	app._on_hex_clicked(sea_b)
	check("bridge is built", st.is_full_hex_bridge(sea_b) or st.engineer_work_index(sea_a, sea_b) >= 0, true)
	check("bridging unit leaves the map", st.unit_state.has("T-BRG"), false)
	check("bridge roll card shows up", app.result_card.visible, true)
	check("bridge mode closes", app._eng_mode, false)
	app._hide_result_card()

	# ---- 2.1g 弹药点：花 1 枚滑翔点、结果卡出来 --------------------------
	check("scenario has air-drop points", st.air_no_points, false)
	# 第 1 回合常常只发空投点、滑翔点还没到；这里补一枚滑翔点，专测「换弹药」这条路。
	if st.airdrop_available_points("glider") <= 0:
		st.air_points["glider"] = 2
		st.air_spent["glider"] = 0
	var avail: int = int(st.airdrop_available_points("glider"))
	check("some glider points are left", avail > 0, true)
	var marker_id := ""
	for m in st.dz_markers:
		if str(m.get("kind", "")) == "LZ/DZ":
			if str(m.get("hex", "")) == "":
				m["hex"] = sea_a
			marker_id = str(m.get("id", ""))
			break
	check("apron LZ/DZ marker available", marker_id != "", true)
	if marker_id != "" and avail > 0:
		var ammo_before := 0
		for k in st.ammo.keys():
			ammo_before += int(st.ammo[k])
		app._drop_ammo_point(marker_id)
		check("ammo drop spends one glider point",
			st.airdrop_available_points("glider"), avail - 1)
		var ammo_after := 0
		for k in st.ammo.keys():
			ammo_after += int(st.ammo[k])
		check("ammo pool grows or the point is lost", ammo_after >= ammo_before, true)
		check("ammo card shows up", app.result_card.visible, true)

	# 空降名册上要真出现「＋弹药」这枚按钮，否则玩家没有入口。
	st.phase = GameState.Phase.AIR_DROP
	app._air_open = true
	app._air_sig = ""
	app._refresh_air_window()
	var ammo_btn := _find_button(app.air_list, "＋弹药")
	if ammo_btn == null:
		print("  air window off: has_work=", st.airdrop_has_work(),
			" phase=", st.phase, " setup=", st.setup_active, " dz=", st.dz_active,
			" rows=", st.airdrop_rows().size())
	check("air window offers the ammunition drop", ammo_btn != null, true)

	print("FAILS=", fails)
	quit(1 if fails > 0 else 0)
