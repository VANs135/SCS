extends SceneTree

## FJ 2.5 飘散窗：无落点格时红字“无法降落，必须返航”；
## 有落点格时每个候选格给“定位落点”，点击把视角对到该格中央。

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _count_focus_buttons(app) -> int:
	var n := 0
	for child in app.air_list.get_children():
		if child is GridContainer:
			for b in child.get_children():
				if b is Button and str(b.text) == "定位落点":
					n += 1
	return n


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var app = load("res://main.tscn").instantiate()
	app.work_id = "fallschirmjaeger"
	app.scenario_id = "5.1"
	app.game_mode = "SOLO"
	root.add_child(app)
	await process_frame
	await process_frame
	var s = app.state
	s.setup_active = false
	s.active_side = "axis"
	s.phase = GameState.Phase.AIR_DROP
	s.begin_phase()
	var mod = s.airdrop_mod
	# 取地图中部一格做飘散中心，避开边界夹取，保证“正中”断言可复现。
	var center := ""
	var best := 1e20
	var mw := float(s.map.get("meta", {}).get("width", 0))
	var mh := float(s.map.get("meta", {}).get("height", 0))
	for hx in s.hexes.keys():
		var rec: Dictionary = s.hexes[hx]
		var d: float = absf(float(rec["cx"]) - mw * 0.5) + absf(float(rec["cy"]) - mh * 0.5)
		if d < best:
			best = d
			center = str(hx)
	var options: Array = [center]
	for nb in HexGrid.neighbors(center):
		if s.hexes.has(nb):
			options.append(nb)
		if options.size() >= 5:
			break
	var l: Dictionary = mod._ledger()
	# 走真实飘散入口：盘面高亮与“定位落点”只保留可降落格；无合法格时两者都为空。
	mod._queue_scatter({"uid": "", "hex": center, "mode": "paradrop", "special": "",
		"cost": 0, "capacityHex": ""}, "aa")
	var rolled: Dictionary = mod._ledger()["pending"]
	check("飘散 pending 带合法落点键", rolled.has("landing_options"), true)
	check("盘面高亮只保留合法落点", rolled["options"] == rolled["landing_options"], true)
	check("飘散保留原 3 格范围供排查", (rolled.get("all_options", []) as Array).size()
		>= (rolled["landing_options"] as Array).size(), true)
	# 与 _queue_scatter 一致：pending 同时带全部高亮格与过滤后的合法落点。
	var water_hex := ""
	for hx in s.hexes.keys():
		if mod._on_map(str(hx)) and bool(s.hexes[hx].get("water", false)):
			water_hex = str(hx)
			break
	if water_hex != "":
		var para_order := {"mode": "paradrop", "special": "", "capacityHex": "", "cost": 0}
		var legal: Array = mod._scatter_legal_hexes(para_order, [water_hex, center])
		check("伞降飘散过滤水面格", legal.has(water_hex), false)
		check("伞降飘散保留陆格", legal.has(center), not mod._enemy_here(center))
	l["pending"] = {"type": "scatter", "kind": "aa", "uid": "", "hex": center,
		"options": options, "landing_options": options, "index": 0, "title": "伞兵飘散：选择落点"}
	app._air_sig = ""
	app._refresh()
	check("飘散窗打开", app.air_window.visible, true)
	check("有落点时按候选格给定位按钮", _count_focus_buttons(app), options.size())
	var first_btn: Button = null
	for child in app.air_list.get_children():
		if child is GridContainer:
			for b in child.get_children():
				if b is Button and str(b.text) == "定位落点":
					first_btn = b
					break
		if first_btn != null:
			break
	check("找到第一个定位落点按钮", first_btn != null, true)
	if first_btn != null:
		first_btn.emit_signal("pressed")
		await process_frame
		var want := Vector2(float(s.hexes[options[0]]["cx"]), float(s.hexes[options[0]]["cy"]))
		check("定位后视角到该格中央", app.board.view_center.is_equal_approx(want), true)

	# 图外/无合法格：红字 + 返航。
	l["pending"] = {"type": "scatter", "kind": "aa", "uid": "", "hex": "OFFMAP",
		"options": [], "index": 0, "title": "伞兵飘散：无落点"}
	app._air_sig = ""
	app._refresh()
	check("无落点红字提示", app.air_pending_label.text.contains("无法降落，必须返航"), true)
	check("红字颜色", app.air_pending_label.get_theme_color("font_color"),
		Color(0.98, 0.34, 0.30))
	check("无落点时中止键改为返航", app.air_plan_pass.text, "返航")
	check("无落点时不生成定位按钮", _count_focus_buttons(app), 0)

	print("FJ scatter window FAILS=", fails)
	quit(1 if fails > 0 else 0)
