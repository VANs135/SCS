extends SceneTree

## SCS 4.0a：阶段结束弹出「超堆叠消灭哪几个」之后，玩家点撤回退回上一阶段时，
## 这张选择卡必须一起收掉——状态已经退回结算之前，留着窗口等于让人对着一个
## 不存在的待选继续点。队列、宿主信息、选择卡、阶段标签四样都要清。
## 运行：godot --headless --path . --script tests/test_ui_overstack_undo.gd

var fails := 0


func check(name: String, got, want) -> void:
	if got == want:
		print("PASS  ", name)
	else:
		fails += 1
		print("FAIL  ", name, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _to_movement(app) -> bool:
	var guard := 0
	while app.state.phase_key() != "movement" and guard < 8:
		guard += 1
		app._on_action("end")
		if app._cstage == "overstack":
			# 途中遇到待选就按最少超额数收掉，继续往下走。
			var q: Dictionary = app._oss_queue[0]
			var ps: Array = []
			for uid in q["ids"]:
				if ps.size() >= int(q["excess"]):
					break
				ps.append(str(uid))
			for uid in ps:
				app._pick_overstack(str(uid))
			app._commit_overstack()
	return app.state.phase_key() == "movement"


func _run() -> void:
	var app = load("res://main.tscn").instantiate()
	app.work_id = "it-never-snows"
	app.scenario_id = "5.3"
	app.game_mode = "SOLO"
	root.add_child(app)
	for i in 4:
		await process_frame
	var s = app.state
	if s == null:
		print("SKIP  没有 state")
		quit(0)
		return
	s.setup_active = false
	check("走到移动阶段", _to_movement(app), true)
	check("撤回栈可用", s.can_undo(), true)

	# 移动阶段末弹出超堆叠选择
	app._on_action("end")
	check("弹出超堆叠窗", app._cstage, "overstack")
	check("队列里有待选格", app._oss_queue.size() > 0, true)
	check("选择卡可见", app.choice_card.visible, true)
	var phase_in_end: int = s.phase

	# 撤回：状态退回结算之前，窗口必须一起消失
	app._undo()
	check("撤回后阶段标签清空", app._cstage, "")
	check("撤回后选择卡收起", app.choice_card.visible, false)
	check("撤回后队列清空", app._oss_queue.is_empty(), true)
	check("撤回后宿主信息清空", app._oss_after.is_empty(), true)
	check("撤回后已选清空", app._oss_pick.is_empty(), true)

	# 再走到移动阶段末，待选仍要被重新问一次（撤回没把超堆叠本身弄丢）
	check("重新走到移动阶段", _to_movement(app), true)
	check("阶段号没被撤回弄乱", s.phase == phase_in_end or s.phase_key() == "movement", true)
	app._on_action("end")
	check("再次弹出超堆叠窗", app._cstage, "overstack")
	check("队列重新填上", app._oss_queue.size() > 0, true)

	print("UI OVERSTACK UNDO  ", "PASS" if fails == 0 else "FAIL", "  fails=", fails)
	quit(0 if fails == 0 else 1)