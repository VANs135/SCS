extends SceneTree

## 阶段门禁：除「查看堆叠」外，每个阶段只干该阶段的事、只开该阶段的窗。
## 盘面点击是唯一用户入口，这里逐阶段点己方/敌方堆叠，检查露出的能力。

var fails := 0


func check(label: String, got, want) -> void:
	var ok: bool = got == want
	if ok:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _find(s: GameState, side: String) -> String:
	for uid in s.unit_state:
		if s.is_alive(uid) and s.unit_side(uid) == side:
			return str(uid)
	return ""


func _probe(app, s: GameState, phase: int) -> Dictionary:
	app._end_mode()
	app._select_hex("", false)
	app.panel.visible = false
	s.phase = phase
	s.active_side = "axis"
	var own := _find(s, "axis")
	var foe := _find(s, "soviet")
	var own_hx := str(s.unit_state[own]["hex"])
	var foe_hx := str(s.unit_state[foe]["hex"])
	app._on_hex_clicked(own_hx)
	var out := {
		"own_range": app.board.range_hexes.size(),
		"own_mode": app.mode,
		"own_panel": app.panel.visible,
		"own_barrage": app.barrage_target != "",
	}
	app._end_mode()
	app._select_hex("", false)
	app.panel.visible = false
	app._on_hex_clicked(foe_hx)
	out["foe_range"] = app.board.range_hexes.size()
	out["foe_barrage"] = app.barrage_target != ""
	out["foe_choice"] = app.choice_card.visible
	app._end_mode()
	app._select_hex("", false)
	return out


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var app = load("res://main.tscn").instantiate()
	app.scenario_id = "2.2"
	app.game_mode = "SOLO"
	root.add_child(app)
	for i in 10:
		await process_frame
	var s: GameState = app.state

	# 移动 / 进击：铺范围、进 move 态，点敌方格不铺范围也不开炮击
	for phase in [GameState.Phase.MOVEMENT, GameState.Phase.EXPLOITATION]:
		var m := _probe(app, s, phase)
		var tag := "MOVEMENT" if phase == GameState.Phase.MOVEMENT else "EXPLOITATION"
		check(tag + " paints a move range", m["own_range"] > 0, true)
		check(tag + " enters move mode", m["own_mode"], "move")
		check(tag + " enemy hex paints nothing", m["foe_range"], 0)
		check(tag + " enemy hex opens no barrage", m["foe_barrage"], false)

	# 炮击：点敌方格出候选，点己方格不铺范围
	for phase in [GameState.Phase.PRE_BARRAGE, GameState.Phase.BARRAGE]:
		var b := _probe(app, s, phase)
		var tag := "PRE_BARRAGE" if phase == GameState.Phase.PRE_BARRAGE else "BARRAGE"
		check(tag + " enemy hex opens the barrage card", b["foe_barrage"], true)
		check(tag + " own hex paints no range", b["own_range"], 0)
		check(tag + " own hex stays normal", b["own_mode"], "normal")

	# 战斗：进 combat 态、开堆叠窗，但不铺移动范围
	var c := _probe(app, s, GameState.Phase.COMBAT)
	check("COMBAT enters combat mode", c["own_mode"], "combat")
	check("COMBAT opens the stack panel", c["own_panel"], true)
	check("COMBAT paints no move range", c["own_range"], 0)
	check("COMBAT enemy hex opens no barrage", c["foe_barrage"], false)

	# 其余阶段：只有查看堆叠，没有范围、没有炮击、没有指派
	# 罗斯托夫没有 roadMarch 阶段（phaseOrder 里没这一项），这里不测它；
	# INS 的道路行军见 test_road_march.gd。
	var quiet := [
		[GameState.Phase.REINFORCEMENT, "REINFORCEMENT"],
		[GameState.Phase.AIR_DROP, "AIR_DROP"],
		[GameState.Phase.SUPPLY, "SUPPLY"],
		[GameState.Phase.DG_REMOVAL, "DG_REMOVAL"],
		[GameState.Phase.CLEANUP, "CLEANUP"],
	]
	for pair in quiet:
		var o := _probe(app, s, int(pair[0]))
		var tag := str(pair[1])
		check(tag + " paints no range", o["own_range"], 0)
		check(tag + " stays normal", o["own_mode"], "normal")
		check(tag + " still lets you look at a stack", o["own_panel"], true)
		check(tag + " enemy hex opens no barrage", o["foe_barrage"], false)
		check(tag + " enemy hex opens no assign", o["foe_choice"], false)

	if fails == 0:
		print("ALL PHASE GATE TESTS PASS")
		quit(0)
	else:
		quit(1)
