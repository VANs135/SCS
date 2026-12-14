extends SceneTree

## UI-PVE-1：PVE 下 AI 侧多候选减损不由玩家点窗；AI 先弃已减损，
## 再按低防御、低攻击、低移动排序。SOLO 仍由玩家点选。

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _empty_hex(state: GameState) -> String:
	for hx in state.hexes:
		if state.hex_units(str(hx)).is_empty():
			return str(hx)
	return ""


func _axis_ids(state: GameState, count: int) -> Array:
	var out: Array = []
	for uid in state.unit_state:
		if state.unit_side(str(uid)) != "axis" or not state.is_alive(str(uid)):
			continue
		out.append(str(uid))
		if out.size() >= count:
			break
	return out


func _put(state: GameState, ids: Array, hx: String) -> void:
	for uid in ids:
		state.unit_state[uid]["hex"] = hx
		state.unit_state[uid]["step_loss"] = false
		state.unit_state[uid]["eliminated"] = false


func _expected_by_stats(state: GameState, ids: Array) -> String:
	var best := ""
	var best_red := 0
	var best_def := 0
	var best_atk := 0
	var best_move := 0
	for uid in ids:
		var red := 1 if state.is_step_lost(str(uid)) else 0
		var def := state.printed_defense(str(uid))
		var atk := state.printed_attack(str(uid))
		var mov := state.printed_movement(str(uid))
		var better := best == "" \
			or red > best_red \
			or (red == best_red and def < best_def) \
			or (red == best_red and def == best_def and atk < best_atk) \
			or (red == best_red and def == best_def and atk == best_atk and mov < best_move)
		if better:
			best = str(uid)
			best_red = red
			best_def = def
			best_atk = atk
			best_move = mov
	return best


func _lost_id(state: GameState, ids: Array) -> String:
	for uid in ids:
		if bool(state.unit_state[uid].get("step_loss", false)) or not state.is_alive(uid):
			return str(uid)
	return ""


func _run() -> void:
	var app = load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	await process_frame
	var state: GameState = app.state
	check("default work has a barrage system", state.barrage != null, true)

	app.game_mode = "PVE"
	app.player_side = "soviet"
	app.ai_side = "axis"
	app.local_side = ""
	app.ai.setup(state, "axis")

	var hx := _empty_hex(state)
	check("found an empty hex", hx != "", true)
	var ids := _axis_ids(state, 2)
	check("found two AI units", ids.size(), 2)
	_put(state, ids, hx)
	var expected := _expected_by_stats(state, ids)
	var pending_res: Dictionary = state.barrage.begin_step_loss(state, hx, "target", "测试", true)
	var pending: Dictionary = pending_res.get("pending", {})
	check("multi-candidate pending is produced", not pending.is_empty(), true)
	app._br_choices = [{"slot": "step", "pending": pending, "holder": {}, "target": hx}]
	app._open_step_loss_choice()
	check("PVE AI side does not open the choice card", app.choice_card.visible, false)
	check("AI took the step from the expected unit", _lost_id(state, ids), expected)

	# 已减损优先：两枚都完整时先弃哪一枚由 stats 决定；其中一枚先掉一步后，
	# AI 应该继续弃它，而不是换一枚完整的。
	var ids2 := _axis_ids(state, 4)
	if ids2.size() >= 4:
		var hx2 := _empty_hex(state)
		_put(state, [ids2[0], ids2[1]], hx2)
		state.unit_state[ids2[0]]["step_loss"] = true
		var already: String = str(app.ai.choose_step_loss([ids2[0], ids2[1]]))
		check("AI prefers the already reduced unit", already, ids2[0])

	# SOLO 仍由玩家点选：同一类 pending 要开选择窗。
	app.game_mode = "SOLO"
	app.local_side = ""
	var ids3 := _axis_ids(state, 6)
	if ids3.size() >= 6:
		var hx3 := _empty_hex(state)
		_put(state, [ids3[4], ids3[5]], hx3)
		var p3: Dictionary = state.barrage.begin_step_loss(state, hx3, "target", "测试", true)
		if not p3.get("pending", {}).is_empty():
			app._br_choices = [{"slot": "step", "pending": p3["pending"], "holder": {}, "target": hx3}]
			app._open_step_loss_choice()
			check("SOLO opens the choice card", app.choice_card.visible, true)
			app._close_choice()

	print("AI STEP LOSS fails=%d" % fails)
	quit(1 if fails > 0 else 0)
