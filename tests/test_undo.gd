extends SceneTree

## 撤回：没掷骰子之前随便退，掷骰之后一步都不能退（落子无悔）。
## 同时验证撤回栈只拷贝可变状态，速度够用。

var fails := 0
const GS = preload("res://scripts/core/game_state.gd")


func check(label: String, got, want) -> void:
	var ok: bool = got == want
	if ok:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _first_mover(gs) -> String:
	for uid in gs.unit_state:
		if gs.unit_side(uid) != gs.active_side:
			continue
		var here := str(gs.unit_state[uid].get("hex", ""))
		for hx in gs.reachable(uid):
			if str(hx) != here:
				return str(uid)
	return ""


## `reachable()` 里带着原地（0 MP），走路要挑一个别的格。
func _step_dest(gs, uid: String, here: String) -> String:
	for hx in gs.reachable(uid):
		if str(hx) != here:
			return str(hx)
	return ""


func _run() -> void:
	var gs = GS.new()
	check("2.1 loads", gs.load_work("rostov-41", "2.1", 20261205), true)
	check("no undo at the start", gs.can_undo(), false)
	check("undo on an empty stack is a no-op", gs.undo(), false)

	var uid := _first_mover(gs)
	check("found a unit that can move", uid != "", true)
	var origin := str(gs.unit_state[uid]["hex"])
	var dest := _step_dest(gs, uid, origin)
	var dist: Dictionary = gs.reachable(uid)
	var legal_side: String = gs.active_side
	gs.active_side = gs.other_side(legal_side)
	check("3.3b refuses an enemy move even with a cached route", gs.move_unit(uid, dest, dist), false)
	gs.active_side = legal_side
	var legal_phase: int = gs.phase
	gs.phase = GameState.Phase.COMBAT
	check("3.3b refuses movement during combat", gs.move_unit(uid, dest, dist), false)
	gs.phase = legal_phase
	var spent: float = float(gs.unit_state[uid]["mp_spent"])
	gs.unit_state[uid]["mp_spent"] = gs.effective_ma(uid)
	check("a spent unit cannot reuse its cached route", gs.move_unit(uid, dest, dist), false)
	gs.unit_state[uid]["mp_spent"] = spent
	var moved: bool = gs.move_unit(uid, dest)
	check("unit moved", moved, true)
	check("it stands on the new hex", str(gs.unit_state[uid]["hex"]), dest)
	check("one step is undoable", gs.can_undo(), true)
	check("the step is labelled", gs.undo_label() != "", true)
	check("undo succeeds", gs.undo(), true)
	check("the unit is back", str(gs.unit_state[uid]["hex"]), origin)
	check("the stack is empty again", gs.can_undo(), false)
	check("undoing twice does nothing", gs.undo(), false)

	# 两步走完连退两步。
	var d1 := _step_dest(gs, uid, origin)
	gs.move_unit(uid, d1)
	var d2 := ""
	var reach2: Dictionary = gs.reachable(uid)
	for hx in reach2:
		if hx != d1:
			d2 = str(hx)
			break
	if d2 != "":
		gs.move_unit(uid, d2)
	check("two steps are on the stack", gs.can_undo(), true)
	gs.undo()
	gs.undo()
	check("both steps came back", str(gs.unit_state[uid]["hex"]), origin)

	# 掷骰即封存。
	gs.move_unit(uid, d1)
	check("a move is still undoable before the roll", gs.can_undo(), true)
	gs.roll_d6()
	check("rolling a d6 locks the stack", gs.can_undo(), false)
	check("undo after a roll fails", gs.undo(), false)
	check("the move stays", str(gs.unit_state[uid]["hex"]), d1)

	# 换阶段可以退（同一方、未掷骰）。
	check("we start in the movement phase", gs.phase, GS.Phase.MOVEMENT)
	gs.end_phase()
	check("the phase advanced", gs.phase, GS.Phase.BARRAGE)
	check("a phase change is undoable", gs.can_undo(), true)
	gs.undo()
	check("the phase came back", gs.phase, GS.Phase.MOVEMENT)

	# 换手之后、对面还没掷骰之前，上一阶段仍然可以收回来。
	var side_before: String = gs.active_side
	var phase_last: int = gs.phase
	var guard := 0
	while gs.active_side == side_before and guard < 20:
		phase_last = gs.phase
		gs.end_phase()
		guard += 1
	check("the other side took over", gs.active_side != side_before, true)
	check("the hand-over is still undoable", gs.can_undo(), true)
	gs.undo()
	check("undo hands the turn back", gs.active_side, side_before)
	check("undo restores the phase we left", gs.phase, phase_last)
	check("the previous phase is playable again", gs.can_undo(), true)
	# 对面一动骰子，连这扇门也关上。
	gs.roll_d6()
	check("a die roll by the next side locks it", gs.can_undo(), false)

	# 撤回要能把补给罩、日志、控制权一起还原。
	var gs2 = GS.new()
	gs2.load_work("rostov-41", "2.1", 777)
	var uid2 := _first_mover(gs2)
	var origin2 := str(gs2.unit_state[uid2]["hex"])
	var log_before: int = gs2.log_lines.size()
	var dest2 := _step_dest(gs2, uid2, origin2)
	var control_before: String = gs2.control_of(dest2)
	gs2.move_unit(uid2, dest2)
	check("a move writes a log line", gs2.log_lines.size(), log_before + 1)
	check("the move claims control", gs2.control_of(dest2), gs2.unit_side(uid2))
	gs2.undo()
	check("undo drops the log line", gs2.log_lines.size(), log_before)
	check("undo puts the unit back", str(gs2.unit_state[uid2]["hex"]), origin2)
	check("undo restores the old control", gs2.control_of(dest2), control_before)

	# 一次快照的成本。
	gs2.lock_undo()
	var t0 := Time.get_ticks_usec()
	for i in 20:
		gs2.push_undo("bench")
	var per := float(Time.get_ticks_usec() - t0) / 20.0 / 1000.0
	print("snapshot cost %.2f ms each, stack %d" % [per, gs2.undo_stack.size()])
	check("a snapshot stays under 8 ms", per < 8.0, true)
	check("the stack is capped", gs2.undo_stack.size(), 20)

	# AI 半回合：只停记录、不清栈；AI 没掷骰时玩家还能把交出去的阶段收回来。
	var gs3 = GS.new()
	gs3.load_work("rostov-41", "2.1", 4242)
	var uid3 := _first_mover(gs3)
	var origin3 := str(gs3.unit_state[uid3]["hex"])
	gs3.move_unit(uid3, _step_dest(gs3, uid3, origin3))
	var marks: int = gs3.undo_stack.size()
	gs3.set_undo_enabled(false)
	gs3.end_phase()
	gs3.end_phase()
	check("AI phases add no undo points", gs3.undo_stack.size(), marks)
	check("undo is off while the AI plays", gs3.can_undo(), false)
	gs3.set_undo_enabled(true)
	check("the player's points survived the AI half-turn", gs3.can_undo(), true)
	check("the label is still the player's move", gs3.undo_label().begins_with("移动"), true)
	gs3.roll_d6()
	check("an AI die roll wipes the player's points", gs3.can_undo(), false)
	check("the unit stays where it was", str(gs3.unit_state[uid3]["hex"]) != origin3, true)

	print("FAILS ", fails)
	quit()
