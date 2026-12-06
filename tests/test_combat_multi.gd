extends SceneTree

## 战斗阶段点堆叠：默认累加，不用按 Shift；再点同一处才取消。
## 多堆叠时只亮共同相邻的敌格，单堆叠时亮它自己能打的格。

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
	app.scenario_id = "2.2"
	app.game_mode = "SOLO"
	root.add_child(app)
	for i in 10:
		await process_frame
	var s: GameState = app.state
	s.phase = GameState.Phase.COMBAT
	s.active_side = "axis"

	var stacks: Array = []
	for uid in s.unit_state:
		if not s.is_alive(uid) or s.unit_side(uid) != "axis":
			continue
		var hx := str(s.unit_state[uid]["hex"])
		if not stacks.has(hx) and s.hex_units_side(hx, "soviet").is_empty():
			stacks.append(hx)
		if stacks.size() >= 3:
			break
	check("scenario has two own stacks", stacks.size() >= 2, true)
	if stacks.size() < 2:
		quit(1)
		return

	app._on_hex_clicked(str(stacks[0]))
	check("first click selects a stack", app.selected_stacks.size(), 1)
	check("first click opens the panel", app.panel.visible, true)
	check("first stack enters combat mode", app.mode, "combat")

	app._on_hex_clicked(str(stacks[1]))
	check("second stack adds without Shift", app.selected_stacks.size(), 2)
	var union: Array = []
	for hx in app.selected_stacks:
		for uid in s.hex_units_side(str(hx), "axis"):
			union.append(uid)
	check("panel shows both stacks", app.selected_units.size(), union.size())

	app._on_hex_clicked(str(stacks[1]))
	check("clicking the same stack removes it", app.selected_stacks.size(), 1)
	check("panel keeps the remaining stack", app.selected_units.size() > 0, true)

	app._on_hex_clicked(str(stacks[0]))
	check("clicking the last stack clears the selection", app.selected_stacks.size(), 0)

	if fails == 0:
		print("ALL COMBAT MULTI TESTS PASS")
		quit(0)
	else:
		quit(1)
