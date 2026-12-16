extends SceneTree

## INS 1.10a：炮击 Kill Roll 落在同格两枚敌军时，界面必须停下来问「谁吃这一步」，
## 点完才续算并出结果卡。走的是 main.tscn 的真实盘面流程。
## 运行：godot --headless --path . --script tests/test_ui_step_loss.gd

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
	app.scenario_id = "5.4"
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
	s.active_side = "allied"
	s.phase = GameState.Phase.BARRAGE
	s.begin_phase()
	s.barrage.begin_turn(s)   # 炮兵额度是回合开始掷的，测试直接起一回合

	# 5.4 首回合的炮兵没有现成目标：把一门盟军炮和两枚德军摆到相邻格上。
	var gun := ""
	var hx := ""
	var germans: Array = []
	for uid in s.unit_state:
		if s.unit_side(uid) == "german" and s.is_alive(uid):
			germans.append(str(uid))
	check("场上有两枚德军可搬", germans.size() >= 2, true)
	if germans.size() < 2:
		quit(1)
		return
	for uid in s.unit_state:
		if gun != "":
			break
		if s.unit_side(uid) != "allied" or not s.is_artillery(uid) or not s.is_alive(uid):
			continue
		var home := str(s.unit_state[uid]["hex"])
		if str(s.unit_def(uid).get("art_class", "")).contains("yellow"):
			continue
		for nb in s._nb_list.get(home, []):
			if not s.hexes.has(nb) or not bool(s.hexes[nb].get("on_map", true)):
				continue
			s._place_unit(germans[0], str(nb), false)
			s._place_unit(germans[1], str(nb), false)
			if s.barrage_targets(uid).has(str(nb)):
				gun = str(uid)
				hx = str(nb)
				break
	check("找得到可炮击的一格", gun != "" and hx != "", true)
	if gun == "" or hx == "":
		quit(1)
		return
	check("目标格有两枚德军", s.enemy_units_at(hx, "allied").size() >= 2, true)

	# INS 结果表：原始骰 1 必 DG；非黄炮 Kill Roll 只认 6。
	# DG 本身只挂 Disrupted，不产生步损；步损来自 Kill —— 所以要「首骰 1、次骰 6」。
	var seed_ok := -1
	for k in range(1, 6000):
		var probe := RandomNumberGenerator.new()
		probe.seed = k
		if probe.randi_range(1, 6) == 1 and probe.randi_range(1, 6) == 6:
			seed_ok = k
			break
	check("找到 DG+Kill 都命中的种子", seed_ok > 0, true)
	if seed_ok < 0:
		quit(1)
		return
	s.rng.seed = seed_ok
	app.barrage_target = hx
	app.barrage_picked = [gun]
	app._resolve_barrage()

	check("1.10a 多单位格先开选择窗", app._cstage, "steploss")
	check("1.10a 候选是两枚", (app._sl_choice.get("candidates", []) as Array).size(), 2)
	check("1.10a 还没替玩家落步", bool(s.unit_state[germans[0]].get("step_loss", false)), false)
	check("1.10a 未点选时确认键是灰的", app.choice_ok.disabled, true)

	app._pick_steploss(germans[1])
	check("1.10a 点选后确认键可用", app.choice_ok.disabled, false)
	check("1.10a 点选后可撤回", app.choice_undo.visible, true)
	app._choice_undo_last()
	check("1.10a 撤回清空暂定减损", app._sl_pick, "")
	check("1.10a 撤回后确认键再次变灰", app.choice_ok.disabled, true)
	app._pick_steploss(germans[1])
	app._choice_primary()

	check("1.10a 点选后关窗", app._cstage, "")
	check("1.10a 点的那枚吃减损", bool(s.unit_state[germans[1]].get("step_loss", false)), true)
	check("1.10a 另一枚不动", bool(s.unit_state[germans[0]].get("step_loss", false)), false)

	# 9.0b/d 撤退折损：点选同样先记在窗口里，确认前可撤回最近一次。
	s.retreat_loss_pending = [{"ids": [germans[0], germans[1]], "count": 1, "side": "german"}]
	app._cside = "german"
	app._cprefix = "def"
	app._open_retreat_loss()
	check("撤退折损窗打开", app._cstage, "retloss")
	app._retloss_add(germans[0])
	check("撤退折损点选记 1 点", int(app._retloss_pick.get(germans[0], 0)), 1)
	check("撤退折损可撤回", app.choice_undo.visible, true)
	app._choice_undo_last()
	check("撤回后撤退折损点清零", int(app._retloss_pick.get(germans[0], 0)), 0)
	check("撤回后按钮收起", app.choice_undo.visible, false)

	print("UI STEP-LOSS  ", "PASS" if fails == 0 else "FAIL", "  fails=", fails)
	quit(0 if fails == 0 else 1)
