extends SceneTree

## 通规 7.2d / 9.0b：
##  - 同一格在一方战斗阶段只能被攻击一次，撤进该格的单位不再替它防守；
##  - 撤退能退几格就退几格，退不动的每一格都各损 1 步（不是整堆只损 1 步）。
## 运行：godot --headless --path . --script tests/test_combat_phase_rules.gd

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
	app.scenario_id = "2.2"
	app.game_mode = "SOLO"
	root.add_child(app)
	for i in 10:
		await process_frame
	var s: GameState = app.state

	# ---- 9.0b：退不动的格数逐格折损 -------------------------------------
	var suid := ""
	for uid in s.unit_state:
		if s.is_alive(uid) and s.unit_side(uid) == "soviet":
			suid = str(uid)
			break
	check("a soviet unit exists", suid != "", true)
	if suid != "":
		var keep := str(s.unit_state[suid]["hex"])
		s.unit_state[suid]["hex"] = "99.99"  # 图外格，四邻都不在图内
		var hits := {"ezoc": {}, "blocked": {}}
		s._retreat_one(suid, "99.99", 3, hits)
		# 9.0b 按「被挡的格 → 未完成格数」记，单单位时就是 3。
		var lack := 0
		for hx in hits.get("blocked_at", {}):
			lack += int(hits["blocked_at"][hx])
		check("every uncompleted retreat hex counts", lack, 3)
		s.unit_state[suid]["hex"] = keep

	# ---- 7.2d：同一格一阶段只挨一次打 -----------------------------------
	s.phase = GameState.Phase.COMBAT
	s.begin_phase()
	s.active_side = "axis"
	var target := ""
	var attacker := ""
	for uid in s.unit_state:
		if not s.is_alive(uid) or s.unit_side(uid) != "axis":
			continue
		for nb in HexGrid.neighbors(str(s.unit_state[uid]["hex"])):
			if s.enemy_units_at(nb, "axis").is_empty():
				continue
			if not s.can_attack_from(str(uid), str(nb)):
				continue
			target = str(nb)
			attacker = str(uid)
			break
		if target != "":
			break
	check("found an attackable defender hex", target != "", true)
	if target != "":
		var d: Dictionary = s.roll_combat(target, [attacker])
		check("first attack resolves", bool(d.get("ok", false)), true)
		s.apply_combat(d)
		s.invalidate_zoc()
		check("hex marked as defended", s.hex_defended(target), true)
		check("no more attackers for it", s.attackers_for(target, "axis").is_empty(), true)
		var again: Dictionary = s.roll_combat(target, [attacker])
		check("second attack is refused", bool(again.get("ok", true)), false)
		check("and it is not in targets", s.combat_targets_for(attacker).has(target), false)

	if fails == 0:
		print("ALL COMBAT PHASE RULE TESTS PASS")
		quit(0)
	else:
		quit(1)
