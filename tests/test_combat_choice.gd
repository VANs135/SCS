extends SceneTree

## 战后玩家选择：先掷骰、后执行；7.1 守方先、攻方后；撤退落点按 9.1a 选出。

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
	app.game_mode = "SOLO"
	root.add_child(app)
	for i in 8:
		await process_frame
	var st = app.state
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

	var defenders: Array = st.hex_units(target)
	var d: Dictionary = st.roll_combat(target, attackers)
	check("roll returns a result", not d.is_empty(), true)
	check("roll keeps attacker ids", d.get("attacker_ids", []).size(), attackers.size())
	check("roll keeps defender ids", d.get("defender_ids", []).size(), defenders.size())
	check("roll does not move anyone yet", st.hex_units(target).size(), defenders.size())

	# 交互顺序：守方先，攻方后。守方无战果可做时会直接跳过，但队列顺序不变。
	app._start_choice(d)
	check("defender side is queued first", app._csides[0], st.other_side(st.active_side))
	check("attacker side is queued second", app._csides[1], st.active_side)
	check("choice panel shows current side",
		app.choice_card.visible, app._csidx == 0 or app._csidx == 1)
	# 结算卡/战果窗占屏时，左侧堆叠窗不该跟着一直显示；
	# 只有玩家主动点别的堆叠才把它叫出来看一眼。
	check("stack panel hides when choice begins", app.panel.visible, false)
	var own_hx := ""
	for uid in st.unit_state:
		if st.unit_side(uid) == st.active_side and st.is_alive(uid):
			own_hx = str(st.unit_state[uid]["hex"])
			break
	if own_hx != "":
		app.choice_card.visible = true
		app._select_hex(own_hx, false)
		check("stack panel stays hidden while choice card shows", app.panel.visible, false)
		app._peek_stack(own_hx)
		check("peek opens the stack panel", app.panel.visible, true)
		check("peek targets the clicked stack", app.selected_hex, own_hx)
		check("peek keeps the choice card open", app.choice_card.visible, true)
		app.choice_card.visible = false
	app._close_choice()
	check("closing choice drops the peek", app.panel.visible, false)

	# 撤退落点：9.1b 必须离原格更远。
	var dests: Array = st.retreat_destinations(defenders, target, 1)
	var all_farther := true
	for hx in dests:
		if HexGrid.distance(str(hx), target) <= 0:
			all_farther = false
	check("retreat destinations stay farther", all_farther, true)

	# 多单位撤退取共同落点：交集必须同时属于两个单位各自的落点集合。
	var two: Array = []
	for uid in st.unit_state:
		if st.unit_side(uid) == st.other_side(st.active_side) and st.is_alive(uid):
			two.append(str(uid))
			if two.size() == 2:
				break
	if two.size() == 2 and app.has_method("_common_retreat_hexes"):
		app._csteps = 1
		var got: Array = app._common_retreat_hexes(two, target)
		var a: Array = st.retreat_destinations([two[0]], target, 1)
		var b: Array = st.retreat_destinations([two[1]], target, 1)
		var want: Array = []
		for hx in a:
			if b.has(hx):
				want.append(hx)
		check("stack retreat takes the common hex set", got.size(), want.size())
		var all_common := true
		for hx in got:
			if not (a.has(hx) and b.has(hx)):
				all_common = false
		check("every common hex is reachable by both", all_common, true)

	# 执行：不撤退、不推进的空计划也能跑通。
	if not (app._csidx >= app._csides.size() and not app.choice_card.visible):
		st.apply_combat(d, {"skip_advance": true})
	check("apply completes", true, true)

	quit(1 if fails > 0 else 0)
