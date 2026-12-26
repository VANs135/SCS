extends SceneTree

## INS 5.11 可选增援（第 13 回合起盟军两个近卫旅，各 forfeit 2VP）：
##  - reinforcementTable 行级 optional / vp_cost 必须下传到每个拆分后的组批次；
##  - 盟军第 13 回合必须停窗逐组询问（此前非移区方直接自动入场）；
##  - 分别接受/拒绝/都放弃/读档后逐组计费，出图不退分，不重复计费；
##  - 界面显示当前方扣分（盟军 −2 VP），不能写死德军加分。

const GAME_SCENE = preload("res://main.tscn")
const SimpleAIScript = preload("res://scripts/ai/simple_ai.gd")

var fails := 0
var pass_n := 0


func check(label: String, got, want) -> void:
	var ok: bool = got == want
	if ok:
		pass_n += 1
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _clear_vp(gs) -> void:
	gs.state_revision += 1
	gs.profile._vp_cache.clear()
	gs.profile._vp_key = ""


## 固定其他得分 = 16（近卫撤出 2 + 14 回合补给 14；环控条件不参与，
## 本轮只验证可选增援组扣分）。可选全入场 = 12、选一组 = 14、都放弃 = 16。
func _stage_other_vp(gs) -> void:
	var pool: Dictionary = gs.profile._exit_unit_pool(gs, "allied",
		["Guards Armoured Division"], ["Irish", "HHC"])
	for uid in pool.keys():
		gs.unit_state[str(uid)] = {
			"hex": "", "step_loss": false, "dg": false, "oos": false,
			"mp_spent": 0.0, "moved": false, "attacked": false,
			"defended": false, "defend_exempt": false, "air_dropped_turn": -1,
			"entry_turn": -1, "no_move_turn": -1, "barraged_turn": -1,
			"start_in_ezoc": false, "eliminated": false, "exited": true,
		}
		gs.exit_log.append({"uid": str(uid), "turn": 5, "steps": 1})
	for t in range(3, 17):
		gs.vp_ledger["ins_supply:supply_per_turn:%d" % t] = 1


func _fresh(keep_other_vp := false) -> GameState:
	var gs: GameState = load("res://scripts/core/game_state.gd").new()
	gs.load_work("it-never-snows", "5.11", 511)
	gs.setup_active = false
	gs.dz_active = false
	gs.due_reinforcements = gs.due_reinforcements.filter(
		func(b): return int(b.get("turn", 1)) >= 13)
	if keep_other_vp:
		_stage_other_vp(gs)
	gs.turn = 13
	gs.active_side = "allied"
	gs.phase = GameState.Phase.REINFORCEMENT
	gs.begin_phase()
	return gs


func _refresh_choices(gs) -> void:
	gs.reinforcement_choices = gs.reinforcement_groups_for(str(gs.active_side))


func _placed_group_count(gs, from_turn := 13) -> int:
	var n := 0
	for e in gs.reinforcement_log:
		if e is Dictionary and str(e.get("side", "")) == "allied" \
				and int(e.get("turn", 0)) >= from_turn:
			n += int(e.get("groups", 0))
	return n


func _run() -> void:
	_check_table_flags()
	_check_window_and_accept()
	_check_decline_and_mixed()
	_check_manual_once()
	_check_snapshot_roundtrip()
	_check_simple_ai()
	await _check_ui_label()
	print("\nINS 5.11 OPTIONAL REINF  %s  (%d passed, %d fails)" % [
		"PASS" if fails == 0 else "FAIL", pass_n, fails])
	quit(0 if fails == 0 else 1)


func _check_table_flags() -> void:
	var gs: GameState = _fresh()
	var batches: Array = gs.table_reinforcement_batches()
	var t13: Array = []
	var bad_other := 0
	for b in batches:
		if str(b.get("side", "")) == "allied" and int(b.get("turn", 0)) == 13:
			t13.append(b)
		elif bool(b.get("optional", false)) or int(b.get("vpCost", 0)) != 0:
			bad_other += 1
	check("5.11 盟军第 13 回合拆成两个组批次", t13.size(), 2)
	var names: Array = []
	for b in t13:
		names.append(str(b.get("formation", "")))
		check("%s 可选标记" % str(b.get("formation", "")), bool(b.get("optional", false)), true)
		check("%s 每组代价 2VP" % str(b.get("formation", "")), int(b.get("vpCost", 0)), 2)
	names.sort()
	check("5.11 两组为 Coldstream/Gren", names, ["Coldstream Gds Bde", "Gren Gds Bde"])
	check("5.11 非可选行不误带 optional/vpCost", bad_other, 0)


func _check_window_and_accept() -> void:
	var gs: GameState = _fresh(true)
	check("第 13 回合盟军停窗", bool(gs.reinforcement_hold_pending), true)
	check("待决定 2 组", gs.reinforcement_choices.size(), 2)
	for g in gs.reinforcement_choices:
		check("待决定组 %s 为可选" % str(g.get("formation", "")), bool(g.get("optional", false)), true)
		check("待决定组 %s 带 2VP" % str(g.get("formation", "")), int(g.get("vpCost", 0)), 2)
		check("待决定组 %s 未入场" % str(g.get("formation", "")), int(g.get("entered", 0)), 0)
	_clear_vp(gs)
	var before_vp := int(gs.compute_vp().get("vp", 0))
	check("其他得分基线 16", before_vp, 16)
	var first_idx := int(gs.reinforcement_choices[0]["index"])
	var first_name := str(gs.reinforcement_choices[0]["formation"])
	var batch_units: Array = (gs.due_reinforcements[first_idx]["units"] as Array).duplicate(true)
	var before_units := gs.unit_state.size()
	check("接受第一组", gs.resolve_reinforcement(first_idx, "enter"), true)
	check("第一组 9 枚到场", gs.unit_state.size() - before_units, 9)
	check("第一组记 1 组 forfeit", _placed_group_count(gs), 1)
	_refresh_choices(gs)
	check("还剩 1 组可选", gs.reinforcement_choices.size(), 1)
	check("剩组仍为可选", bool(gs.reinforcement_choices[0].get("optional", false)), true)
	_clear_vp(gs)
	check("选一组得分 14", int(gs.compute_vp().get("vp", 0)), 14)
	var second_idx := int(gs.reinforcement_choices[0]["index"])
	check("接受第二组", gs.resolve_reinforcement(second_idx, "enter"), true)
	_refresh_choices(gs)
	check("两组决定完待选清空", gs.reinforcement_choices.size(), 0)
	check("两组共记 2 组 forfeit", _placed_group_count(gs), 2)
	_clear_vp(gs)
	check("两组全入场得分 12", int(gs.compute_vp().get("vp", 0)), 12)
	# 出图不退分：已入场组撤出后 forfeit 仍在。
	var exited_any := false
	for uid in batch_units:
		var id := str(uid.get("unitId", ""))
		if gs.unit_state.has(id):
			gs.unit_state[id]["exited"] = true
			exited_any = true
	check("第一组确有算子可出图", exited_any, true)
	_clear_vp(gs)
	check("出图后仍扣 4VP（得分 12）", int(gs.compute_vp().get("vp", 0)), 12)
	check("出图后 forfeit 组数不变", _placed_group_count(gs), 2)
	print("  (先接受 %s)" % first_name)


func _check_decline_and_mixed() -> void:
	var gs: GameState = _fresh(true)
	var indices: Array = []
	for g in gs.reinforcement_choices:
		indices.append(int(g["index"]))
	indices.sort()
	indices.reverse()
	for idx in indices:
		check("放弃第 %d 组" % int(idx), gs.resolve_reinforcement(int(idx), "decline"), true)
		_refresh_choices(gs)
	check("都放弃后待选清空", gs.reinforcement_choices.size(), 0)
	check("放弃不记 forfeit", _placed_group_count(gs), 0)
	_clear_vp(gs)
	check("两组都放弃得分 16", int(gs.compute_vp().get("vp", 0)), 16)

	var gm: GameState = _fresh(true)
	var idx0 := int(gm.reinforcement_choices[0]["index"])
	check("混合：接受一组", gm.resolve_reinforcement(idx0, "enter"), true)
	_refresh_choices(gm)
	check("混合：剩一组可放弃", gm.reinforcement_choices.size(), 1)
	var idx1 := int(gm.reinforcement_choices[0]["index"])
	check("混合：放弃另一组", gm.resolve_reinforcement(idx1, "decline"), true)
	_refresh_choices(gm)
	check("混合：都决定完", gm.reinforcement_choices.size(), 0)
	check("混合：只记 1 组 forfeit", _placed_group_count(gm), 1)
	_clear_vp(gm)
	check("混合：选一组得分 14", int(gm.compute_vp().get("vp", 0)), 14)


func _check_manual_once() -> void:
	var gs: GameState = _fresh(true)
	var idx := int(gs.reinforcement_choices[0]["index"])
	var units: Array = gs.due_reinforcements[idx]["units"]
	var uids: Array = []
	for u in units:
		uids.append(str(u.get("unitId", "")))
	check("手工路径：点第一枚落格", bool(gs.place_reinforcement_units(idx, "C.31.9", [uids[0]]).get("ok", false)), true)
	check("手工路径：第一枚即记 1 组", _placed_group_count(gs), 1)
	_clear_vp(gs)
	check("手工路径：第一枚扣 2VP（得分 14）", int(gs.compute_vp().get("vp", 0)), 14)
	var rest: Array = uids.slice(1)
	check("手工路径：余下 8 枚一次落完", bool(gs.place_reinforcement_units(idx, "C.31.9", rest).get("ok", false)), true)
	check("手工路径：整组仍只记 1 组", _placed_group_count(gs), 1)
	_clear_vp(gs)
	check("手工路径：整组只扣 2VP（得分 14）", int(gs.compute_vp().get("vp", 0)), 14)


func _check_snapshot_roundtrip() -> void:
	var gs: GameState = _fresh(true)
	var snap: Dictionary = gs._capture_state()
	var restored: GameState = _fresh(false)
	restored._restore_state(snap)
	check("读档：待入场仍 2 个可选组",
		restored.due_reinforcements.filter(func(b): return bool(b.get("optional", false)) and int(b.get("vpCost", 0)) == 2).size(), 2)
	restored.turn = 13
	restored.active_side = "allied"
	restored.phase = GameState.Phase.REINFORCEMENT
	restored.begin_phase()
	check("读档后重开仍停窗", bool(restored.reinforcement_hold_pending), true)
	check("读档后待决定 2 组", restored.reinforcement_choices.size(), 2)
	var idx := int(restored.reinforcement_choices[0]["index"])
	check("读档后接受一组", restored.resolve_reinforcement(idx, "enter"), true)
	check("读档后只记 1 组", _placed_group_count(restored), 1)
	_clear_vp(restored)
	check("读档后接受一组得分 14", int(restored.compute_vp().get("vp", 0)), 14)


func _check_simple_ai() -> void:
	var gs: GameState = _fresh(true)
	var ai = SimpleAIScript.new()
	ai.setup(gs, "allied")
	var acted: Dictionary = ai._step_reinforcement()
	check("AI 接受第一组可选增援", bool(acted.get("acted", false)), true)
	check("AI 第一组到场记 1 组", _placed_group_count(gs), 1)
	_refresh_choices(gs)
	if not gs.reinforcement_choices.is_empty():
		ai._step_reinforcement()
	check("AI 单格可选组不再被收尾当作放弃", _placed_group_count(gs), 2)
	_clear_vp(gs)
	check("AI 两组入场得分 12", int(gs.compute_vp().get("vp", 0)), 12)


func _ui_buttons(app) -> Array:
	var out: Array = []
	for b in app.reinf_window.find_children("*", "Button", true, false):
		out.append(str(b.text))
	return out


func _check_ui_label() -> void:
	var app = GAME_SCENE.instantiate()
	app.work_id = "it-never-snows"
	app.scenario_id = "5.11"
	root.add_child(app)
	await process_frame
	await process_frame
	var s = app.state
	s.setup_active = false
	s.dz_active = false
	s.due_reinforcements = s.due_reinforcements.filter(
		func(b): return int(b.get("turn", 1)) >= 13)
	_stage_other_vp(s)
	s.turn = 13
	s.active_side = "allied"
	s.phase = GameState.Phase.REINFORCEMENT
	s.begin_phase()
	app._refresh()
	await process_frame
	await process_frame
	check("UI 第 13 回合盟军增援窗打开", app.reinf_window.visible, true)
	var texts := _ui_buttons(app)
	check("UI 有盟军 -2VP 入场按钮（2 组）", texts.count("入场 · 盟军 −2 VP"), 2)
	check("UI 有放弃按钮（2 组）", texts.count("放弃"), 2)
	check("UI 不出现德军加分文案", texts.has("入场 · 德军 +2 VP"), false)
	check("UI 不出现盟军加分文案", texts.has("入场 · 盟军 +2 VP"), false)
	# 点一组入场按钮走单机路径：窗还在、记 1 组、扣 2VP。
	var btn: Button = null
	for b in app.reinf_window.find_children("*", "Button", true, false):
		if str(b.text) == "入场 · 盟军 −2 VP":
			btn = b
			break
	if btn != null:
		btn.pressed.emit()
		await process_frame
		await process_frame
	check("UI 点入场后仍剩 1 组可选", app.state.reinforcement_choices.size(), 1)
	check("UI 点入场后记 1 组 forfeit", _placed_group_count(app.state), 1)
	_clear_vp(app.state)
	check("UI 点一组入场后得分 14", int(app.state.compute_vp().get("vp", 0)), 14)
	if is_instance_valid(app):
		app.queue_free()