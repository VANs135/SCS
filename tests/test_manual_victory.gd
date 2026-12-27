extends SceneTree

## 四作盘面菜单：操作说明入口、当前作品说明合并、胜利条件芯片打开详情窗。

var fails := 0
var works := [
	["autumn-for-barbarossa", "5.0", "AFB", "苏军", ["最后进入或穿过"]],
	["fallschirmjaeger", "5.1", "FJ", "计分桥", ["计分桥（4 座）", "鹿特丹桥梁", "多德雷赫特公路／铁路桥", "穆尔代克铁路桥", "穆尔代克公路桥"]],
	["it-never-snows", "5.1", "INS", "XXX 军补给线", ["4.0 主胜利条件", "最后一个盟军补给阶段记录"]],
	["rostov-41", "2.1", "ROS", "罗斯托夫", ["VP 地点表"]],
]
var never := {
	"rostov-41": "没有单独印出的胜利条件文本",
}


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _text_of(node: Node) -> String:
	var out := ""
	for l in node.find_children("*", "Label", true, false):
		out += l.text + "\n"
	for r in node.find_children("*", "RichTextLabel", true, false):
		out += r.get_parsed_text() + "\n"
	return out


func _click() -> InputEventMouseButton:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	return ev


func _case(work_id: String, sid: String, tag: String, win_mark: String, extras: Array) -> void:
	var app = load("res://main.tscn").instantiate()
	app.work_id = work_id
	app.scenario_id = sid
	app.game_mode = "SOLO"
	root.add_child(app)
	for i in 8:
		await process_frame
	app.state.setup_active = false

	check(tag + " 菜单第一项是操作说明", app.menu_popup.get_item_text(0), "操作说明")
	check(tag + " 回主菜单仍是最后一项",
		app.menu_popup.get_item_text(app.menu_popup.get_item_index(2)), "回主菜单")
	app._on_menu_id(0)
	await process_frame
	check(tag + " 菜单能打开说明窗", app.guide_window.visible, true)
	var guide_text := _text_of(app.guide_window)
	check(tag + " 说明窗同时载入通用说明", guide_text.contains("看盘面"), true)
	check(tag + " 说明窗载入当前作品说明", guide_text.contains("本作操作"), true)
	check(tag + " 说明窗写出作品名", guide_text.contains(app.guide_window._subtitle_label.text), true)
	app.guide_window.close()
	await process_frame
	check(tag + " 说明窗关闭后不挡盘面", app.guide_window.visible, false)

	app._track_input(_click(), "score", app.vp_label.get_parent())
	await process_frame
	check(tag + " 胜利条件芯片点开详情窗", app.guide_window.visible, true)
	check(tag + " 详情窗标题是胜利条件", app.guide_window._title_label.text, "胜利条件")
	var win_text := _text_of(app.guide_window)
	check(tag + " 详情窗含当前局面", win_text.contains("当前局面"), true)
	check(tag + " 详情窗载入本剧本条件", win_text.contains(win_mark), true)
	for extra in extras:
		check(tag + " 详情窗含 " + str(extra), win_text.contains(str(extra)), true)
	if never.has(work_id):
		check(tag + " 不误报没有条件原文", win_text.contains(str(never[work_id])), false)
	app.guide_window.close()
	await process_frame

	app.queue_free()
	await process_frame


func _run() -> void:
	for w in works:
		await _case(w[0], w[1], w[2], w[3], w[4])
	print("MANUAL VICTORY FAILS=", fails)
	quit(1 if fails > 0 else 0)


func _init() -> void:
	call_deferred("_run")
