extends SceneTree

## INS 2.1：DZ/LZ 是双方可见的盘面标记。
## 回归 5.12 德军 PVE：盟军空降后，德军席必须看到盟军三个历史 LZ/DZ。
## 同时确认放置窗仍然只属于空降方，不会因为标记公开而把操作权也给德军。

var fails := 0


func check(label: String, got, want) -> void:
	if str(got) == str(want):
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var app = load("res://main.tscn").instantiate()
	app.work_id = "it-never-snows"
	app.scenario_id = "5.12"
	app.game_mode = "PVE"
	app.player_side = "german"
	root.add_child(app)
	for i in 12:
		await process_frame
	var st = app.state
	if st == null:
		print("SKIP  no state")
		quit(0)
		return
	check("5.12 德军 PVE 载入", st.scenario.get("scenarioId", ""), "5.12")
	check("5.12 三个盟军 DZ/LZ", st.dz_markers.size(), 3)
	check("5.12 德军席盘面画出三个标记", app.board.dz_marks.size(), 3)
	check("5.12 德军席不弹盟军放置窗", app.dz_window.visible, false)
	for m in st.dz_markers:
		var hx := str(m.get("hex", ""))
		check("标记 %s 有落格" % str(m.get("id", "")), hx != "", true)
		check("德军席看到 %s" % str(m.get("id", "")), app.board.dz_marks.has(hx), true)
	# 德军点标记不能收回盟军 DZ。
	check("德军不能收回盟军 DZ", app._on_dz_unplace_hex(
		str(st.dz_markers[0].get("hex", ""))), false)

	# 计划模式同样公开：5.1 手动铺满后，德军席也应看到 12 个标记。
	app.queue_free()
	await process_frame
	var p = load("res://main.tscn").instantiate()
	p.work_id = "it-never-snows"
	p.scenario_id = "5.1"
	p.game_mode = "PVE"
	p.player_side = "german"
	root.add_child(p)
	for i in 12:
		await process_frame
	var ps = p.state
	if ps == null:
		print("SKIP  no 5.1 state")
		quit(1 if fails > 0 else 0)
		return
	ps.dz_place_historical()
	p._refresh()
	check("5.1 计划模式铺满 12 个", ps.dz_placed_count(), 12)
	check("5.1 德军席看到 12 个标记", p.board.dz_marks.size(), 12)
	check("5.1 德军席不弹放置窗", p.dz_window.visible, false)

	print("INS DZ PUBLIC MARKS fails=", fails)
	quit(1 if fails > 0 else 0)
