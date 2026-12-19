extends SceneTree

## FJ 5.1：没有独立增援阶段，增援窗在移动阶段开头打开。
## 回归两件事：
## 1. AI 必须先落增援，并在同一移动阶段内操作这些增援；
## 2. 己方胜利路径已全部达成（_goal_w 为空）时，兜底追击敌军目标不能整军停摆。
const Commander = preload("res://scripts/ai/ai_commander.gd")

var s := GameState.new()
var ai := Commander.new()
var failures := 0


func _init() -> void:
	call_deferred("_run")


func check(label: String, ok: bool) -> void:
	print("PASS  " if ok else "FAIL  ", label)
	if not ok:
		failures += 1


func _run() -> void:
	if not s.load_work("fallschirmjaeger", "5.1", 5101):
		quit(1)
		return
	s.set_undo_enabled(false)
	s.setup_active = false

	# 德军占住穆尔代克两座桥，让盟军胜利路径保留未达成目标（_goal_w 非空）。
	var axis_ids: Array = []
	for uid in s.unit_defs:
		if str(s.unit_defs[uid].get("side", "")) == "axis":
			axis_ids.append(uid)
	var bridge_hexes := ["5.26", "6.25", "7.25", "5.27", "6.26", "7.26"]
	s.unit_state.clear()
	s.eliminated.clear()
	# 穆尔代克两座桥归德军：盟军胜利路径保留未达成目标（_goal_w 非空）。
	var bc: Dictionary = s.vp_ledger.get_or_add("bridgeControl", {})
	for bridge in s.scenario.get("victory", {}).get("bridges", []):
		var path: Array = bridge.get("path", [])
		if path.size() == 3 and str(path[0]) in bridge_hexes:
			bc["|".join(path)] = "axis"
	for i in bridge_hexes.size():
		if i < axis_ids.size():
			s._place_unit(str(axis_ids[i]), str(bridge_hexes[i]), false)
	s.invalidate_zoc()
	if s.due_reinforcements.is_empty():
		s._prepare_reinforcements()
	s.due_reinforcements = s.due_reinforcements.filter(
		func(b): return str(b.get("side", "")) == "allied" and int(b.get("turn", 0)) == 3)
	var batch: Dictionary = s.due_reinforcements[0] if not s.due_reinforcements.is_empty() else {}
	var reinf_ids: Array = []
	for u in batch.get("units", []):
		reinf_ids.append(str(u.get("unitId", "")))
	check("turn 3 allied reinforcement batch has 3 units", reinf_ids.size() == 3)

	s.turn = 3
	s.active_side = "allied"
	s.phase = GameState.Phase.MOVEMENT
	ai.setup(s, "allied")
	ai.begin_half_turn()
	ai.defer_moves = false
	s.begin_phase()
	check("FJ movement phase opens the reinforcement window", s.reinforcement_hold_pending)

	var guard := 0
	while guard < 200:
		guard += 1
		var r: Dictionary = ai.step()
		if not bool(r.get("acted", false)):
			break
	check("AI handles the window during MOVEMENT, not by end_phase fallback",
		int(ai.counts.get("reinforcement", 0)) > 0 and not s.reinforcement_hold_pending)
	check("AI stays in the movement phase while using reinforcements",
		s.phase == GameState.Phase.MOVEMENT)
	var moved_reinf := 0
	for uid in reinf_ids:
		if not s.unit_state.has(uid):
			continue
		var st: Dictionary = s.unit_state[uid]
		if bool(st.get("moved", false)) or float(st.get("mp_spent", 0.0)) > 0.0:
			moved_reinf += 1
	check("all 3 reinforcements are placed and operated in the same movement phase",
		moved_reinf == 3)

	# 己方胜利路径全部达成后，_goal_w 为空，兜底目标（敌军格）仍应可评分。
	s.unit_state.clear()
	s.eliminated.clear()
	s.due_reinforcements.clear()
	for bridge in s.scenario.get("victory", {}).get("bridges", []):
		var path: Array = bridge.get("path", [])
		if not path.is_empty():
			bc["|".join(path)] = "axis"
	ai.setup(s, "axis")
	var ev = ai.brain.evaluator
	ev.ensure()
	# 全部胜利路径已达成后，目标权重转为守备权重：goal_hexes 返回守备格而不是空集。
	var hold_hx: Array = ev.goal_hexes("")
	check("met victory paths become hold targets", hold_hx.has("13.19") and hold_hx.has("7.26"))
	check("fallback enemy target remains scorable after victory paths met",
		ev.goal_priority("C231", "12.19", "14.19") > -1e20)

	s.airdrop_mod = null
	s.bridges_mod = null
	quit(1 if failures else 0)