extends SceneTree

## 5.7 奈梅亨：B.22.33 是被 Sea Line 围住的封锁格，两侧分别是
## 南岸 B.21.33 与北岸 B.23.34。从南岸造跨整格渡口时，候选必须
## 找这一对岸，不能把旁边的全格桥格（B.22.34 / B.23.33）当对岸。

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
	var app = load("res://main.tscn").instantiate()
	app.game_mode = "SOLO"
	app.work_id = "it-never-snows"
	app.scenario_id = "5.7"
	root.add_child(app)
	for i in 6:
		await process_frame
	var st = app.state
	check("5.7 loads", st != null, true)
	if st == null:
		print("FAILS=", fails)
		quit(1)
		return
	st.setup_active = false
	st.dz_active = false
	st.active_side = "allied"
	st.phase = GameState.Phase.MOVEMENT
	st.begin_phase()
	var uid := "INS-0361"
	st._place_unit(uid, "B.21.33", false)
	st.unit_state[uid]["moved"] = false
	st.unit_state[uid]["mp_spent"] = 0.0
	app.selected_hex = "B.21.33"
	app.selected_units = [uid]
	app.selected_unit = uid
	app._start_engineer("ferry")

	var found := {}
	for c in app._eng_cands:
		if str(c.get("middle", "")) == "B.22.33":
			found = c
	check("封锁格渡口候选存在", not found.is_empty(), true)
	if not found.is_empty():
		check("渡口对岸是北岸 B.23.34", str(found.get("hex", "")), "B.23.34")
		check("渡口锚格是封锁格 B.22.33", str(found.get("middle", "")), "B.22.33")
		check("两岸是一对相对格边", (found.get("spans", []) as Array).size(), 2)
	for c in app._eng_cands:
		check("不把全格桥 B.22.34 当渡口对岸", str(c.get("hex", "")) == "B.22.34", false)
		check("不把全格桥 B.23.33 当渡口对岸", str(c.get("hex", "")) == "B.23.33", false)
		check("不把桥格当渡口锚格", str(c.get("middle", "")) == "B.22.34", false)

	print("FAILS=", fails)
	quit(1 if fails > 0 else 0)
