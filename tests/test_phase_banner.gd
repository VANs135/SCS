extends SceneTree

## 四作共用的换手/换阶段轻提示：只有一行文字、无按钮、无模态窗。

const CASES := [
	["autumn-for-barbarossa", "5.0"],
	["fallschirmjaeger", "5.1"],
	["it-never-snows", "5.1"],
	["rostov-41", "2.1"],
]

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _buttons(n: Node) -> int:
	var out := 0
	for c in n.get_children():
		if c is Button:
			out += 1
		out += _buttons(c)
	return out


func _run() -> void:
	for row in CASES:
		var work := str(row[0])
		var scenario := str(row[1])
		var app = load("res://main.tscn").instantiate()
		app.work_id = work
		app.scenario_id = scenario
		app.game_mode = "SOLO"
		root.add_child(app)
		await process_frame
		await process_frame
		var s = app.state
		s.setup_active = false
		s.phase = GameState.Phase.MOVEMENT
		s.begin_phase()
		app._phase_banner_sig = ""
		app._sync_phase_banner(true)
		await process_frame
		check("%s 换阶段提示可见" % work, app.phase_banner.visible, true)
		check("%s 文字带行动方" % work,
			app.phase_banner_label.text.contains(s.side_name(s.active_side)), true)
		check("%s 文字带移动阶段" % work,
			app.phase_banner_label.text.contains("移动阶段"), true)
		check("%s 只有文字没有按钮" % work, _buttons(app.phase_banner), 0)
		check("%s 不再弹出旧换手窗" % work, app.dialog.visible, false)
		check("%s 高度不超过 32px" % work, app.phase_banner.size.y <= 32.0, true)

		s.phase = GameState.Phase.COMBAT
		s.begin_phase()
		app._sync_phase_banner()
		await process_frame
		check("%s 换到战斗阶段刷新文字" % work,
			app.phase_banner_label.text.contains("战斗阶段"), true)

		app.queue_free()
		await process_frame
	print("PHASE banner FAILS=", fails)
	quit(1 if fails > 0 else 0)


func _init() -> void:
	call_deferred("_run")
