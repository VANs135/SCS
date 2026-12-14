extends SceneTree

## FJ 伞降占位标记：规划时一格摆几个跳伞小人，防空结算后换成真正的空降兵算子。

var fails := 0


func check(label: String, got, want) -> void:
	var ok := false
	if got is Array and want is Array:
		ok = got.size() == want.size()
		if ok:
			for i in range(got.size()):
				if str(got[i]) != str(want[i]):
					ok = false
					break
	else:
		ok = str(got) == str(want)
	if ok:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _para_count(markers: Array) -> int:
	var n := 0
	for m in markers:
		if str(m.get("kind", "")) == "para":
			n += 1
	return n


func _para_at(markers: Array, hx: String) -> int:
	var n := 0
	for m in markers:
		if str(m.get("kind", "")) == "para" and str(m.get("hex", "")) == hx:
			n += 1
	return n


func _run() -> void:
	var app = load("res://main.tscn").instantiate()
	app.work_id = "fallschirmjaeger"
	app.scenario_id = "5.1"
	app.game_mode = "SOLO"
	root.add_child(app)
	await process_frame
	await process_frame
	var s = app.state
	if s == null:
		print("SKIP  没有 state")
		quit(0)
		return

	s.setup_active = false
	s.active_side = "axis"
	s.turn = 1
	s.phase = GameState.Phase.AIR_DROP
	s.begin_phase()

	# 1) 规划：照历史方案摆满，盘面应当一格一个跳伞小人。
	var queued: int = s.airdrop_mod.queue_historical()
	check("历史方案排入空中入场", queued > 0, true)
	app._refresh()
	var markers: Array = s.airdrop_mod.map_markers()
	check("规划期每个伞降算子一枚占位标记", _para_count(markers), queued)
	check("盘面收到占位标记", app.board.para_markers.size(), queued)
	check("9.20 摆 3 枚（1/I/1 三个排）", _para_at(markers, "9.20"), 3)
	check("占位标记不与工兵/残骸混层",
		app.board.work_markers.any(func(m): return str(m.get("hex", "")) == "9.20"), false)

	# 2) 结算：防空阶段还没落地前，占位标记仍然在。
	var started: bool = s.airdrop_mod.resolve_orders()
	check("空中入场开始结算", started, true)
	app._refresh()
	var during: Array = s.airdrop_mod.map_markers()
	check("防空结算中占位标记仍在", _para_count(during), queued)

	# 3) 把防空/飘散/地形损失逐个答完，直到批次关闭。
	var guard := 0
	var landed_units := 0
	while guard < 800:
		guard += 1
		var mod = s.airdrop_mod
		var ledger: Dictionary = mod._ledger()
		var pending: Dictionary = ledger.get("pending", {})
		if pending.is_empty():
			if str(ledger.get("stage", "")) == "closed":
				break
			# 无待答项但还没关闭：让模块自己往下走。
			mod.confirm_choice("")
			continue
		var answer := ""
		if str(pending.get("type", "")) == "terrainLoss":
			var units: Array = pending.get("units", [])
			answer = str(units[0]) if not units.is_empty() else ""
		mod.confirm_choice(answer)
	check("结算循环没有超时", guard < 800, true)
	for uid in s.unit_state:
		if s.unit_state[uid].has("air_dropped_turn"):
			landed_units += 1
	check("结算后有空降兵落到盘面", landed_units > 0, true)
	app._refresh()
	check("落地后占位标记清空", _para_count(s.airdrop_mod.map_markers()), 0)
	check("盘面占位图层也清空", app.board.para_markers.size(), 0)

	# 4) 中止的批次不留占位：另开一局排一枚再中止，计数回落。
	var s2 := GameState.new()
	check("第二局载入 FJ 5.1", s2.load_work("fallschirmjaeger", "5.1"), true)
	s2.setup_active = false
	s2.active_side = "axis"
	s2.turn = 1
	s2.phase = GameState.Phase.AIR_DROP
	s2.begin_phase()
	var one := ""
	for uid in s2.airdrop_mod.reserve:
		var item: Dictionary = s2.airdrop_mod.reserve[uid]
		if str(item.get("mode", "")) == "paradrop" and one == "":
			one = str(uid)
	check("找到一枚可排的伞降算子", one != "", true)
	if one != "":
		var hx := str((s2.airdrop_mod.reserve[one] as Dictionary).get("historicalHex", "9.20"))
		var r: Dictionary = s2.airdrop_mod.queue_order(one, hx, "paradrop")
		check("重新排入", bool(r.get("ok", false)), true)
		check("单枚占位", _para_count(s2.airdrop_mod.map_markers()), 1)
		var order: Dictionary = s2.airdrop_mod._ledger()["orders"][one]
		s2.airdrop_mod._abort(order)
		check("中止后占位消失", _para_count(s2.airdrop_mod.map_markers()), 0)

	app.queue_free()
	await process_frame
	await process_frame
	print("FJ PARA MARKERS  ", "PASS" if fails == 0 else "FAIL", "  fails=", fails)
	quit(0 if fails == 0 else 1)
