extends SceneTree

## INS 5.12 盟军第一回合：离图炮兵接入 + 先压“卡入场公路/补给线”的拦路德军。
## 只推进到炮击阶段并检查选靶，不跑整局 selfplay。

const Commander = preload("res://scripts/ai/ai_commander.gd")

var fails := 0


func check(label: String, ok: bool) -> void:
	print("PASS  " if ok else "FAIL  ", label)
	if not ok:
		fails += 1


func _advance_to_barrage(ai, s: GameState) -> void:
	ai.begin_half_turn()
	var guard := 0
	while guard < 120 and s.turn == 1 and s.phase != GameState.Phase.BARRAGE:
		guard += 1
		var r: Dictionary = ai.step()
		if bool(r.get("waiting", false)):
			break
		if not bool(r.get("acted", false)):
			s.end_phase()


func _barrage_logs(ai, s: GameState) -> Array:
	ai.begin_half_turn()
	var guard := 0
	while guard < 40 and s.phase == GameState.Phase.BARRAGE:
		guard += 1
		var r: Dictionary = ai.step()
		if not bool(r.get("acted", false)):
			break
	return ai.log_lines.duplicate()


func _run() -> void:
	var s := GameState.new()
	check("ins 5.12 loads", s.load_work("it-never-snows", "5.12", 1944))
	s.setup_auto_all()
	var ai := Commander.new()
	ai.setup(s, "allied", "veteran")
	_advance_to_barrage(ai, s)
	check("allied reaches turn-1 barrage", s.turn == 1 and s.phase == GameState.Phase.BARRAGE)

	var ev = ai.brain.evaluator
	ev.ensure()
	check("entry-road blocker outranks remote enemy",
		ev.blocker_score("E_Bot.4.14") > ev.blocker_score("E_Top.4.18"))
	check("south corridor blockers are recognized",
		ev.blocker_score("E_Bot.6.15") > 1.0 and ev.blocker_score("E_Bot.7.14") > 1.0
		and ev.blocker_score("E_Bot.7.13") > 1.0)
	check("remote Krause battery is not a turn-1 road blocker",
		ev.blocker_score("E_Bot.13.15") <= 0.01)

	var logs := _barrage_logs(ai, s)
	var offmap_hits := 0
	var hit_blockers := {}
	var key_blockers := ["E_Bot.4.14", "E_Bot.6.15", "E_Bot.7.14", "E_Bot.7.13"]
	for line in logs:
		var ln := str(line)
		if ln.begins_with("离图炮击"):
			offmap_hits += 1
		if ln.begins_with("空袭") or ln.begins_with("离图炮击"):
			for hx in key_blockers:
				if ln.contains(hx):
					hit_blockers[hx] = true
	check("AI uses off-map artillery in turn-1 barrage", offmap_hits >= 1)
	check("AI suppresses the south road blockers before remote targets",
		hit_blockers.size() >= 3 and not hit_blockers.has("E_Top.55.25"))
	check("off-map guns are consumed after firing", s.offmap_units_for_target("E_Bot.6.15", "allied").is_empty()
		or int(ai.counts.get("barrage", 0)) == 5)
	var blockers_open := true
	for hx in key_blockers:
		for raw_u in s.enemy_units_at(hx, "allied"):
			if not bool(s.unit_state.get(str(raw_u), {}).get("dg", false)):
				blockers_open = false
	check("south road blockers are DG or eliminated", blockers_open)
	check("south entry road is supplied after barrage", s.supply_map("allied").has("E_Bot.6.14"))

	# 新兵档（SimpleAI 基线）也必须会走离图炮兵，而不是 0 炮击。
	var s2 := GameState.new()
	s2.load_work("it-never-snows", "5.12", 1944)
	s2.setup_auto_all()
	var ai2 := Commander.new()
	ai2.setup(s2, "allied", "recruit")
	_advance_to_barrage(ai2, s2)
	var logs2 := _barrage_logs(ai2, s2)
	var any_off := false
	for line in logs2:
		if str(line).begins_with("离图炮击"):
			any_off = true
			break
	check("recruit brain also fires off-map artillery", any_off)

	s.airdrop_mod = null
	s.bridges_mod = null
	s2.airdrop_mod = null
	s2.bridges_mod = null
	if fails > 0:
		print("FAILED ", fails)
		quit(1)
	else:
		print("ALL PASS")
		quit(0)


func _init() -> void:
	call_deferred("_run")