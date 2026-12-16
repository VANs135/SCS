extends SceneTree

## INS 5.4：historical 固定 DZ 没有 2.1b 放置流程，dz_active 为 false；
## 盘面仍应画出固定 DZ/LZ，不能因为 dz_side 丢失把 3 枚标记全藏掉。

var fails := 0


func check(label: String, got, want) -> void:
	var ok: bool = got == want
	if ok:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var app = load("res://main.tscn").instantiate()
	app.work_id = "it-never-snows"
	app.scenario_id = "5.4"
	app.game_mode = "SOLO"
	app.player_side = "allied"
	root.add_child(app)
	for i in 10:
		await process_frame
	var st = app.state
	check("5.4 固定历史 DZ", st.dz_mode, "historical")
	check("5.4 不走放置窗", st.dz_active, false)
	check("5.4 DZ 窗关闭", app.dz_window.visible, false)
	check("5.4 保留 DZ 归属方", st.dz_side, "allied")
	check("5.4 3 枚固定标记", st.dz_markers.size(), 3)
	check("5.4 盘面 3 枚 DZ 标记", app.board.dz_marks.size(), 3)
	for m in st.dz_markers:
		var hx := str(m.get("hex", ""))
		check("固定标记有格 %s" % str(m.get("id", "")), hx != "", true)
		check("盘面画出 %s" % str(m.get("id", "")), app.board.dz_marks.has(hx), true)

	print("RESULT fails=", fails)
	quit(1 if fails > 0 else 0)
