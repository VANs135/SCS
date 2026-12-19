extends SceneTree

## P2/P3/P4 AI 优化验收：三档调度、四作 ai_brief 简报、评估器目标价值、
## 王牌超预算降级。只做脚本化局面断言，不跑整局 selfplay。

const Commander = preload("res://scripts/ai/ai_commander.gd")
const Evaluator = preload("res://scripts/ai/ai_evaluator.gd")
const Tactical = preload("res://scripts/ai/tactical_ai.gd")

var fails := 0


func check(label: String, ok: bool) -> void:
	print("PASS  " if ok else "FAIL  ", label)
	if not ok:
		fails += 1


func _brief_of(work_id: String, scenario_id: String, seed_value: int, side: String) -> Dictionary:
	var s := GameState.new()
	if not s.load_work(work_id, scenario_id, seed_value):
		return {"error": "load failed"}
	var b = s.profile.ai_brief(s, side)
	return b if b is Dictionary else {}


func _brief_hexes(b: Dictionary) -> Array:
	var out: Array = []
	for item in b.get("targets", []):
		if item is Dictionary:
			out.append(str(item.get("hex", "")))
	return out


func _run() -> void:
	# 基类保持空默认；四作各自从剧本原文给出非空目标格。
	check("base profile brief stays empty", WorkProfile.new().ai_brief(null, "axis").is_empty())
	var ros := _brief_of("rostov-41", "2.1", 1234, "soviet")
	check("rostov brief lists targets", not _brief_hexes(ros).is_empty())
	check("rostov brief keeps notes", not (ros.get("notes", []) as Array).is_empty())
	var afb := _brief_of("autumn-for-barbarossa", "5.0", 2024, "german")
	check("afb brief lists targets", not _brief_hexes(afb).is_empty())
	var fj := _brief_of("fallschirmjaeger", "5.1", 3401, "axis")
	check("fj brief lists targets", not _brief_hexes(fj).is_empty())
	var ins := _brief_of("it-never-snows", "5.12", 1944, "allied")
	var ins_hexes := _brief_hexes(ins)
	check("ins 5.12 brief covers the control ring", ins_hexes.has("E_Top.41.20"))
	var ins_axis := _brief_of("it-never-snows", "5.12", 1944, "german")
	check("ins brief works for german side too", not _brief_hexes(ins_axis).is_empty())

	# 评估器走作品简报，目标价值落到了 control ring 中心格。
	var s := GameState.new()
	if not s.load_work("it-never-snows", "5.12", 1944):
		check("ins 5.12 loads", false)
		quit(1)
		return
	var ev = Evaluator.new()
	ev.setup(s, "allied", "veteran")
	check("evaluator consumes ai_brief", ev.brief_source == "ai_brief")
	check("evaluator sees the control ring centre", ev.target_weight("E_Top.41.20") > 0.0)
	check("evaluator pull is positive near the objective", ev.target_pull("E_Top.40.20") > 0.0)
	check("evaluator unit value is positive", ev.unit_value("INS-0498") > 0.0)

	# 三档调度：新兵=SimpleAI，老兵/王牌=TacticalAI；同壳换档会换脑。
	var ai := Commander.new()
	ai.setup(s, "allied", "recruit")
	check("recruit uses SimpleAI brain", ai.brain != null and not (ai.brain is Tactical))
	ai.setup(s, "allied", "veteran")
	check("veteran uses TacticalAI brain", ai.brain is Tactical)
	check("veteran evaluator is attached", ai.brain.evaluator != null)
	ai.setup(s, "allied", "ace")
	check("ace uses TacticalAI brain", ai.brain is Tactical and ai.brain.difficulty == "ace")
	ai.setup(s, "allied", "recruit")
	check("switching back to recruit restores SimpleAI", not (ai.brain is Tactical))

	# 王牌降级开关：强制超预算后仍能完成道路行军决策，并计数降级次数。
	var s2 := GameState.new()
	s2.load_work("it-never-snows", "5.12", 1944)
	s2.set_undo_enabled(false)
	s2.setup_active = false
	s2.unit_state.clear()
	s2.invalidate_zoc()
	s2.active_side = "allied"
	s2.turn = 1
	s2.due_reinforcements = s2.table_reinforcement_batches().filter(
		func(b): return b.side == "allied" and int(b.turn) == 1)
	for uid in ["INS-0498", "INS-0499"]:
		s2._place_unit(uid, "E_Bot.1.13", false)
		s2.unit_state[uid].entry_turn = 1
	var ace := Commander.new()
	ace.setup(s2, "allied", "ace")
	ace.begin_half_turn()
	ace.brain.force_budget_fallback = true
	s2.phase = GameState.Phase.ROAD_MARCH
	s2.begin_phase()
	var acted := 0
	for i in 40:
		if s2.phase != GameState.Phase.ROAD_MARCH or not ace.step().get("acted", false):
			break
		acted += 1
	check("ace fallback still marches units", acted >= 2)
	check("ace budget fallback is counted", int(ace.brain.ace_fallbacks) > 0)

	if fails > 0:
		print("FAILED ", fails)
		quit(1)
	else:
		print("ALL PASS")
		quit(0)


func _init() -> void:
	call_deferred("_run")