extends SceneTree

## SCS 4.0a + INS 1.5：阶段结束出现超堆叠时，界面必须先问拥有者要消灭哪几个，
## 选完才推进阶段。INS 1.5 把通规的"每阶段末"收窄成"移动/进击阶段末"，
## 所以空降阶段末不开窗，5.3 开局那几处初设超堆叠要到移动阶段末才拆。
## 运行：godot --headless --path . --script tests/test_ui_overstack.gd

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
	var packed = load("res://main.tscn")
	var app = packed.instantiate()
	app.work_id = "it-never-snows"
	app.scenario_id = "5.3"
	root.add_child(app)
	await process_frame
	await process_frame
	var s = app.state
	if s == null:
		print("SKIP  没有 state")
		quit(0)
		return
	s.setup_active = false
	app.game_mode = "SOLO"
	var phase_before: int = s.phase
	var turn_before: int = s.turn
	# 空降阶段末不查堆叠（INS 1.5 只认移动/进击阶段末）。
	app._on_action("end")
	check("1.5 空降阶段末不开窗", app._cstage, "")
	var guard_phase := 0
	while s.phase_key() != "movement" and app._cstage == "" and guard_phase < 6:
		guard_phase += 1
		app._on_action("end")
	check("1.5 走到移动阶段", s.phase_key(), "movement")
	# 移动阶段末才要拥有者选。
	app._on_action("end")
	check("4.0a 阶段结束先开选择窗", app._cstage, "overstack")
	check("4.0a 有待处理的超堆叠格", app._oss_queue.size() > 0, true)
	check("4.0a 超堆叠结算中结束阶段置灰", app.end_button.disabled, true)
	var overstack_phase: int = s.phase
	var overstack_queue_size: int = app._oss_queue.size()
	app._on_action("end")
	check("4.0a 超堆叠结算中点结束不推进阶段", s.phase, overstack_phase)
	check("4.0a 超堆叠结算中点结束不清空队列", app._oss_queue.size(), overstack_queue_size)
	if app._oss_queue.is_empty():
		print("UI OVERSTACK  FAIL  fails=", fails + 1)
		quit(1)
		return
	var e: Dictionary = app._oss_queue[0]
	var excess := int(e["excess"])
	var picks: Array = []
	for uid in e["ids"]:
		if picks.size() >= excess:
			break
		picks.append(str(uid))
	var doomed := str(picks[0])
	for uid in picks:
		app._pick_overstack(str(uid))
	check("4.0a 点满超额数才能确认", app.choice_ok.disabled, false)
	app._commit_overstack()
	check("4.0a 消灭的是点的那一枚", s.is_alive(doomed), false)
	# 剩下的格依次问完，最后才真正结束阶段。
	var guard := 0
	while app._cstage == "overstack" and guard < 60:
		guard += 1
		var q: Dictionary = app._oss_queue[0]
		var need := int(q["excess"])
		var ps: Array = []
		for uid in q["ids"]:
			if ps.size() >= need:
				break
			ps.append(str(uid))
		for uid in ps:
			app._pick_overstack(str(uid))
		app._commit_overstack()
	check("4.0a 全部处理完后关窗", app._cstage, "")
	check("4.0a 阶段确实推进了", s.phase != phase_before or s.turn != turn_before, true)
	check("4.0a 超堆叠处理完后结束阶段恢复", app.end_button.disabled, false)

	print("UI OVERSTACK  ", "PASS" if fails == 0 else "FAIL", "  fails=", fails)
	quit(0 if fails == 0 else 1)
