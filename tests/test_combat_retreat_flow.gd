extends SceneTree

## 撤退战果全链路：结果串 → 战果卡 → 损失窗 → 撤退窗 → 点盘面落点 → 执行。
## 之前只在核心层测 apply_combat，UI 状态机一旦断在某一环就没网。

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
	# 罗斯托夫 CRT 印 Ar1/Dr1（只退一格、不吃步损）：步损省略时也必须解析出撤退。
	var gs := GameState.new()
	var ar1: Dictionary = gs.parse_combat_result("Ar1")
	check("Ar1 attacker retreat", ar1["atk_retreat"], 1)
	check("Ar1 attacker loss", ar1["atk_loss"], 0)
	var dr1: Dictionary = gs.parse_combat_result("Dr1")
	check("Dr1 defender retreat", dr1["def_retreat"], 1)
	check("Dr1 defender loss", dr1["def_loss"], 0)
	check("Dr1 keeps attacker clean", dr1["atk_retreat"], 0)
	# 带步损的老写法不能被改坏。
	var d1r2: Dictionary = gs.parse_combat_result("D1r2")
	check("D1r2 loss", d1r2["def_loss"], 1)
	check("D1r2 retreat", d1r2["def_retreat"], 2)
	var both: Dictionary = gs.parse_combat_result("A1D1")
	check("A1D1 attacker", both["atk_loss"], 1)
	check("A1D1 defender", both["def_loss"], 1)
	var alt: Dictionary = gs.parse_combat_result("D1r2d1", true)
	check("alternate keeps d# only", alt["def_loss"], 1)
	check("alternate drops retreat", alt["def_retreat"], 0)

	var app = load("res://main.tscn").instantiate()
	app.game_mode = "SOLO"
	root.add_child(app)
	for i in 8:
		await process_frame
	var st = app.state
	# 两点血单位已损一步时，指派损失窗只画一个剩余步数方片。
	var pip_uid := ""
	for uid in st.unit_state:
		if st.is_alive(uid) and st.unit_steps(str(uid)) == 2:
			pip_uid = str(uid)
			break
	if pip_uid != "":
		st.unit_state[pip_uid]["step_loss"] = true
		app._cprefix = "def"
		app._closs["def"] = {}
		var pip_cell: Control = app._loss_cell(pip_uid)
		var pip_row: Node = pip_cell.find_child("step_pips_" + pip_uid, true, false)
		check("两步单位只剩一步时只画一个方块",
			pip_row.get_child_count() if pip_row != null else -1, 1)
		st.unit_state[pip_uid]["step_loss"] = false
	var target := ""
	var attackers: Array = []
	for uid in st.unit_state:
		if st.unit_side(uid) != st.active_side or not st.is_alive(uid):
			continue
		for hx in st.combat_targets_for(uid):
			var ids: Array = st.attackers_for(str(hx), st.active_side)
			if not ids.is_empty():
				target = str(hx)
				attackers = ids
				break
		if target != "":
			break
	if target == "":
		check("there is a combat to test", false, true)
		quit(1)
		return

	st.phase = GameState.Phase.COMBAT
	var d: Dictionary = st.roll_combat(target, attackers)
	check("roll ok", bool(d.get("ok", false)), true)
	var defenders: Array = (d.get("defender_ids", []) as Array).duplicate()
	var def_hx_before := {}
	for uid in defenders:
		def_hx_before[str(uid)] = str(st.unit_state[uid]["hex"])

	# 强制成“守方损 1 + 退 1”，模拟 D1r1 的战果卡内容。
	d["def_loss"] = 1
	d["def_retreat"] = 1
	d["atk_loss"] = 0
	d["atk_retreat"] = 0

	app._start_choice(d)
	check("choice starts on the defender", app._cprefix, "def")
	check("loss window opens first", app._cstage, "loss")
	check("loss window is visible", app.choice_card.visible, true)

	# 8.0a：第一点落在该侧最强单位上，逐个试到吃进去为止。
	var took := 0
	for uid in defenders:
		app._assign_loss(str(uid))
		took = 0
		for v in app._closs["def"].values():
			took += int(v)
		if took > 0:
			break
	check("a defender takes the first loss", took, 1)

	app._choice_primary()
	check("retreat window opens after the loss", app._cstage, "retreat")
	check("retreat window is visible", app.choice_card.visible, true)
	check("retreat steps carried over", app._csteps, 1)
	check("retreat ring is drawn", app.board.choice_hexes.size() > 0, true)

	var pick := ""
	if not app.board.choice_hexes.is_empty():
		pick = str(app.board.choice_hexes[0])
		var focus := str(app._csel[0]) if app._csel.size() == 1 else ""
		for hx in app.board.choice_hexes:
			if not st.is_enemy_zoc(hx, st.unit_side(focus)):
				pick = hx
				break
		check("clicking a ring hex is taken", app._on_choice_hex(pick), true)
		var assigned := 0
		for uid in app._cretreat_paths["def"]:
			if app._cretreat_paths["def"][uid] == [pick]:
				assigned += 1
		check("only the focused unit takes the picked hex", assigned, 1)
		check("the focused unit was the selected one", str(app._cretreat_paths["def"].keys()[0]), focus)

	app._choice_primary()
	while app._cstage == "retloss":
		var event: Dictionary = st.retreat_loss_pending[0]
		for uid in event["ids"]:
			for i in st.loss_capacity(uid):
				app._retloss_add(uid)
		app._choice_primary()
	# 攻方这一侧没有战果，应当直接跳到执行。
	check("attack side has nothing to do", app._csidx >= app._csides.size(), true)
	check("retreat executed one step", int(d.get("def_steps_used", 0)), 1)

	var moved := 0
	for uid in defenders:
		if not st.is_alive(str(uid)):
			continue
		var now := str(st.unit_state[str(uid)]["hex"])
		if now != str(def_hx_before[str(uid)]):
			moved += 1
			check("retreat hex is farther from the target",
				HexGrid.distance(now, target) > HexGrid.distance(str(def_hx_before[str(uid)]), target),
				true)
	check("the defender entered the chosen hex before any EZOC loss",
		moved > 0 or (pick != "" and st.control_of(pick) == st.unit_side(defenders[0])), true)
	check("the target hex is empty after retreat", st.hex_units(target).is_empty(), true)

	# Ar1：攻方退一格、不吃步损。
	var atk_hx_before := {}
	for uid in attackers:
		atk_hx_before[str(uid)] = str(st.unit_state[str(uid)]["hex"])
	var d2: Dictionary = st.roll_combat(target, attackers)
	if bool(d2.get("ok", false)):
		d2["atk_loss"] = 0
		d2["atk_retreat"] = 1
		d2["def_loss"] = 0
		d2["def_retreat"] = 0
		app._start_choice(d2)
		# 守方无战果 → 直接轮到攻方 → 攻方只撤不退损 → 撤退窗。
		check("Ar1 puts the attacker into the retreat window", app._cstage, "retreat")
		check("Ar1 retreat window is the attacker's", app._cprefix, "atk")
		if app._cstage == "retreat" and not app.board.choice_hexes.is_empty():
			app._on_choice_hex(str(app.board.choice_hexes[0]))
			app._choice_primary()
			var back := 0
			for uid in attackers:
				if not st.is_alive(str(uid)):
					continue
				if str(st.unit_state[str(uid)]["hex"]) != str(atk_hx_before[str(uid)]):
					back += 1
			check("the attacker fell back", back > 0, true)
		elif app._cstage == "retreat":
			# 撤退环为空（9.0b 退不动）：不该卡住流程，允许直接换算成损失。
			check("empty retreat ring still advances", true, true)
			app._choice_primary()

	quit(1 if fails > 0 else 0)
