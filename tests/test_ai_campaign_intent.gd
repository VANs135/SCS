extends SceneTree

## 新 AI 方案（SCS-AI-战役意图与判胜对照）的判胜对照层验收：
## 四作 ai_victory、目标路径并入评估器、有代价增援的掉档判断、末期紧迫度。

const Commander = preload("res://scripts/ai/ai_commander.gd")
const Evaluator = preload("res://scripts/ai/ai_evaluator.gd")

var fails := 0


func check(label: String, ok: bool) -> void:
	print("PASS  " if ok else "FAIL  ", label)
	if not ok:
		fails += 1


func _victory_of(work_id: String, scenario_id: String, seed_value: int, side: String) -> Dictionary:
	var s := GameState.new()
	if not s.load_work(work_id, scenario_id, seed_value):
		return {}
	var v = s.profile.ai_victory(s, side)
	return v if v is Dictionary else {}


func _run() -> void:
	check("base profile has no victory assessment", WorkProfile.new().ai_victory(null, "axis").is_empty())
	var ros_a := _victory_of("rostov-41", "2.1", 1234, "axis")
	check("rostov axis has bands", not (ros_a.get("bands", []) as Array).is_empty())
	check("rostov axis has paths", not (ros_a.get("paths", []) as Array).is_empty())
	check("rostov remaining turns uses lastTurn", int(ros_a.get("remaining_turns", 0)) == 14)
	var ros_s := _victory_of("rostov-41", "2.1", 1234, "soviet")
	check("rostov side scores mirror", int(ros_a.get("score", 0)) == -int(ros_s.get("score", 0)))
	check("rostov soviet bands sorted ascending",
		int((ros_s.get("bands", []) as Array)[0]["min"]) <= int((ros_s.get("bands", []) as Array)[-1]["min"]))
	var afb := _victory_of("autumn-for-barbarossa", "5.0", 2024, "soviet")
	check("afb has bands and paths", not (afb.get("bands", []) as Array).is_empty()
		and not (afb.get("paths", []) as Array).is_empty())
	var fj := _victory_of("fallschirmjaeger", "5.3", 3401, "axis")
	check("fj 5.3 has bands and paths", not (fj.get("bands", []) as Array).is_empty()
		and not (fj.get("paths", []) as Array).is_empty())
	var ins := _victory_of("it-never-snows", "5.12", 1944, "allied")
	var path_ids: Array = []
	for p in ins.get("paths", []):
		if p is Dictionary:
			path_ids.append(str(p.get("id", "")))
	check("ins 5.12 victory paths include control ring", path_ids.has("ring_e41_20"))
	check("ins 5.12 remaining turns is 6", int(ins.get("remaining_turns", 0)) == 6)

	# 评估器接入判胜对照：未达成路径并入目标，末期紧迫度抬高目标权重。
	var s := GameState.new()
	s.load_work("it-never-snows", "5.12", 1944)
	var ev = Evaluator.new()
	ev.setup(s, "allied", "veteran")
	check("evaluator consumes ai_victory", ev.victory_source == "ai_victory")
	var w_early: float = ev.target_weight("E_Top.41.20")
	check("target weight includes victory path", w_early > 0.0)
	s.turn = 6
	ev.ensure()
	var w_late: float = ev.target_weight("E_Top.41.20")
	check("deadline urgency raises target weight", w_late > w_early)
	check("plan summary names remaining turns", ev.plan_summary().contains("回合"))

	# 有代价增援：扣分不掉档才接受，掉档就拒绝。
	var bands := [
		{"min": -999, "max": 0, "text": "荷军大胜"},
		{"min": 1, "max": 5, "text": "荷军小胜"},
		{"min": 6, "max": 9, "text": "平局"},
		{"min": 10, "max": 24, "text": "德军小胜"},
		{"min": 25, "max": 999, "text": "德军大胜"},
	]
	ev.victory = {"score": 12, "bands": bands, "paths": [], "remaining_turns": 3}
	var d1: Dictionary = ev.optional_reinforcement_decision({"vpCost": 2})
	check("optional reinforcement accepted when band is kept", bool(d1.get("accept", false)))
	ev.victory = {"score": 11, "bands": bands, "paths": [], "remaining_turns": 3}
	var d2: Dictionary = ev.optional_reinforcement_decision({"vpCost": 2})
	check("optional reinforcement declined when cost drops a band", not bool(d2.get("accept", true)))
	ev.victory = {"score": 12, "bands": bands, "paths": [], "remaining_turns": 3}
	var d3: Dictionary = ev.optional_reinforcement_decision({"vpCost": 0})
	check("free reinforcement is always accepted", bool(d3.get("accept", false)))

	# 真实 FJ 5.3 的可选增援组带 vpCost，且指挥官可给出计划摘要。
	var s3 := GameState.new()
	s3.load_work("fallschirmjaeger", "5.3", 3401)
	var has_optional := false
	for b in s3.due_reinforcements:
		if bool(b.get("optional", false)) and int(b.get("vpCost", 0)) > 0:
			has_optional = true
	check("fj 5.3 has optional paid reinforcements", has_optional)
	var ai := Commander.new()
	ai.setup(s, "allied", "veteran")
	check("commander exposes plan summary", ai.plan_summary().contains("回合"))

	# 有代价增援的实机流程：扣分掉档时 TacticalAI 真的放弃该批。
	var st := GameState.new()
	st.load_work("fallschirmjaeger", "5.3", 3401)
	st.setup_active = false
	st.unit_state.clear()
	st.invalidate_zoc()
	var opt_batch: Dictionary = {}
	for b in st.due_reinforcements:
		if bool(b.get("optional", false)) and int(b.get("vpCost", 0)) > 0:
			opt_batch = b.duplicate(true)
			break
	st.due_reinforcements = [opt_batch]
	st.turn = int(opt_batch.get("turn", 1))
	st.active_side = "allied"
	var ai2 := Commander.new()
	ai2.setup(st, "allied", "veteran")
	ai2.begin_half_turn()
	st.phase = GameState.Phase.REINFORCEMENT
	st.begin_phase()
	# begin_phase() 会推进 state_revision；先让评估器对齐当前状态，再覆盖判胜数据，
	# 否则下一次 ensure() 会重建并把测试档位覆盖回去。
	ai2.brain.evaluator.ensure()
	ai2.brain.evaluator.victory = {"score": 4, "bands": [{"min": -999, "max": 3, "text": "荷军小胜"}, {"min": 4, "max": 999, "text": "荷军大胜"}],
		"paths": [], "remaining_turns": 4}
	var declined := false
	if st.reinforcement_hold_pending:
		ai2.step()
		declined = st.due_reinforcements.is_empty()
	check("tactical AI declines a cost that drops the victory band", declined)

	if fails > 0:
		print("FAILED ", fails)
		quit(1)
	else:
		print("ALL PASS")
		quit(0)


func _init() -> void:
	call_deferred("_run")