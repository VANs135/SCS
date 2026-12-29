class_name AiCommander
extends RefCounted

## Stable shell-facing contract for a PVE commander.
##
## SimpleAI and TacticalAI share the campaign planner. A custom brain can be
## dropped in with `set_brain()` as long as it keeps the same four decisions:
## `begin_half_turn()`, `step()`, `report()` and `choose_step_loss()`.
##
## The commander never writes to GameState itself. Its step result follows the
## player-facing `{acted, waiting}` shape, and all rule checks still run inside
## GameState / the work profile.

const SimpleAIScript = preload("res://scripts/ai/simple_ai.gd")
const TacticalAIScript = preload("res://scripts/ai/tactical_ai.gd")
const AiDifficultyScript = preload("res://scripts/ai/ai_difficulty.gd")

## 旁观者接收快照副本。没有监听者时无需等待或调用网络服务。
signal campaign_options_ready(snapshot: Dictionary)
var _sent_options := 0

var state: GameState
var side := ""
var difficulty := AiDifficultyScript.DEFAULT
var brain
var _custom_brain := false
## Mirrored after each step so the shell and existing tests can read the same
## surface SimpleAI exposes. The fields are also settable, because the shell
## clears them after presenting a move or combat result.
var counts: Dictionary = {}
var log_lines: Array[String] = []
var _pending_move: Dictionary = {}
var _pending_combat: Dictionary = {}


func setup(p_state: GameState, p_side: String, p_difficulty = AiDifficultyScript.DEFAULT) -> void:
	_sent_options = 0
	state = p_state
	side = p_side
	difficulty = AiDifficultyScript.normalize(p_difficulty)
	# 各档只在这里切换：新兵 = 现 SimpleAI 基线；老兵/王牌/史实 = 评分脑 TacticalAI
	# （王牌在老兵评分上做有限前瞻 + 超预算降级）。set_brain() 注入的自定义脑保留。
	if not _custom_brain:
		var want = SimpleAIScript if difficulty == AiDifficultyScript.RECRUIT else TacticalAIScript
		if brain == null or brain.get_script() != want:
			if difficulty == AiDifficultyScript.RECRUIT:
				brain = SimpleAIScript.new()
			else:
				brain = TacticalAIScript.new(difficulty)
	# 换档位时同一只脑也同步（外壳重开一局会复用 AiCommander 时用得到）。
	if brain.has_method("set_difficulty"):
		brain.set_difficulty(difficulty)
	brain.setup(state, side)
	_reset_mirror()


## Swap the decision core without changing the shell contract. The baseline
## brain is SimpleAI; a future evaluator/planner can replace it here.
func set_brain(p_brain) -> void:
	brain = p_brain
	_custom_brain = p_brain != null
	if brain != null and state != null:
		brain.setup(state, side)
	_reset_mirror()


func begin_half_turn() -> void:
	if brain == null:
		return
	brain.begin_half_turn()
	_reset_mirror()


func step() -> Dictionary:
	if brain == null:
		return {"acted": false}
	var result: Dictionary = brain.step()
	_mirror_brain()
	if brain is SimpleAIScript and brain.planner.corridor.history.size() > _sent_options:
		_sent_options = brain.planner.corridor.history.size()
		if campaign_options_ready.has_connections():
			campaign_options_ready.emit(campaign_options())
	return result


func battlefield_snapshot() -> Dictionary:
	if brain is SimpleAIScript and brain.planner!=null:
		return brain.planner.battlefield_snapshot()
	return {}


func campaign_options() -> Dictionary:
	if brain is SimpleAIScript and brain.planner != null:
		return brain.planner.corridor.request_snapshot()
	return {}


func decision_history() -> Array:
	if brain is SimpleAIScript and brain.planner != null:
		var frames: Array = brain.planner.corridor.history.duplicate(true)
		if difficulty == AiDifficultyScript.HISTORICAL:
			frames.append_array(brain.planner.historical.history.duplicate(true))
		return frames
	return []


## 只比较同一快照的候选，不执行外部指令。回复可晚于该次移动，不能跨请求复用。
func record_shadow_choice(reply: Dictionary) -> bool:
	if not (brain is SimpleAIScript) or brain.planner == null:
		return false
	var history: Array = brain.planner.corridor.history
	if history.is_empty():
		return false
	var frame: Dictionary = history.back()
	if frame.has("shadow_choice") or not valid_shadow_choice(frame, reply):
		return false
	frame.shadow_choice = {"plan_id": reply.plan_id, "recheck_on": reply.get("recheck_on", []).duplicate()}
	return true


static func valid_shadow_choice(frame: Dictionary, reply: Dictionary) -> bool:
	if not (reply.get("request_id") is String) or not (reply.get("plan_id") is String) \
			or typeof(reply.get("state_revision")) not in [TYPE_FLOAT, TYPE_INT]:
		return false
	if reply.request_id != frame.request_id or reply.state_revision != frame.state_revision:
		return false
	for key in reply:
		if key not in ["request_id", "state_revision", "plan_id", "recheck_on"]:
			return false
	var events = reply.get("recheck_on", [])
	if not (events is Array) or events.size() > 4:
		return false
	for event in events:
		if not (event is String) or event not in ["corridor_cut", "ring_lost", "guards_loss", "bridge_changed"]:
			return false
	for candidate in frame.candidates:
		if candidate.plan_id == reply.plan_id:
			return true
	return false


func report() -> String:
	if brain == null:
		return ""
	return str(brain.report())


## INS 2.1b：AI 方初设前的 DZ/LZ 放置/二选一。
func resolve_dz() -> bool:
	if brain != null and brain.has_method("resolve_dz"):
		return bool(brain.resolve_dz())
	return false


## 作品层空中规划器（FJ 空中弹幕/空降等）的待选作答：与单机 AI 同一套选法。
func answer_air_pending(pending: Dictionary, mod) -> Dictionary:
	if brain != null and brain.has_method("_answer_air_pending"):
		return brain._answer_air_pending(pending, mod)
	return {"acted": false, "waiting": true}


func choose_advance_units(target_hx: String, attacker_ids: Array) -> Array:
	if brain != null and brain.has_method("choose_advance_units"):
		return brain.choose_advance_units(target_hx, attacker_ids)
	return attacker_ids.duplicate()


func choose_step_loss(candidates: Array) -> String:
	if brain == null or not brain.has_method("choose_step_loss"):
		return ""
	return str(brain.choose_step_loss(candidates))


## Optional work brief consumed by later evaluators. The default profile hook
## is empty, so this is a contract with no invented values today.
func brief() -> Dictionary:
	if state == null or state.profile == null:
		return {}
	if not state.profile.has_method("ai_brief"):
		return {}
	var value = state.profile.ai_brief(state, side)
	return value if value is Dictionary else {}


func difficulty_name() -> String:
	return AiDifficultyScript.label(difficulty)


## 当前计划摘要（判胜档位/剩余回合/待达路径数 + 战役计划/最晚时点/预留/改案）。
func plan_summary() -> String:
	if brain != null and brain.get("evaluator") != null:
		var ev = brain.evaluator
		if ev != null and ev.has_method("plan_summary"):
			return str(ev.plan_summary())
	if brain != null and brain.get("planner") != null:
		var p = brain.planner
		if p != null and p.has_method("summary"):
			return str(p.summary())
	return ""


func plan_state() -> Dictionary:
	if brain != null and brain.get("planner") != null:
		var p = brain.planner
		if p != null and p.has_method("plan_state"):
			var result: Dictionary = p.plan_state()
			if brain is TacticalAIScript:
				result["secondary"] = brain.secondary.orders.duplicate(true)
				result["encirclement"] = brain.ring.snapshot()
				result["breakthrough"] = {"attack":brain.breakthrough.attack.duplicate(true),
						"fought":brain.breakthrough.fought,"sweep":brain.breakthrough.sweep.duplicate(true)}
				result["perimeter"] = brain.defense.orders.duplicate(true)
				result["front"] = {"sectors":brain.front_sectors.sectors.duplicate(true),
						"priorities":brain.front_sectors.priorities.duplicate(true),
						"counter_battles":brain.line_screen.battles.duplicate(),"followups":brain.line_screen.followups.duplicate(true),
						"assignments":brain.front_sectors.orders.duplicate(true),"guards":brain.field_front.guards.duplicate(),
						"breaches":brain.line_screen.breaches.duplicate(true),"flanks":brain.line_screen.flanks.duplicate(),
						"posts":brain.line_screen.posts.duplicate(),"counter":brain.line_screen.orders.duplicate(true)}
			return result
	return {}


func latest_action_turns() -> Array:
	var ps := plan_state()
	return ps.get("latest_actions", [])


func reserved_units() -> Dictionary:
	var ps := plan_state()
	return ps.get("reserves", {})


func change_log_entries() -> Array:
	var ps := plan_state()
	return ps.get("change_log", [])


func best_abandoned_plan() -> Dictionary:
	var ps := plan_state()
	return ps.get("best_abandoned", {})


var defer_moves: bool:
	get:
		return bool(brain.defer_moves) if brain != null else false
	set(value):
		if brain != null:
			brain.defer_moves = value


var pending_move: Dictionary:
	get:
		return _pending_move
	set(value):
		_pending_move = value
		if brain != null:
			brain.pending_move = value


var pending_combat: Dictionary:
	get:
		return _pending_combat
	set(value):
		_pending_combat = value
		if brain != null:
			brain.pending_combat = value


func _reset_mirror() -> void:
	counts = {}
	log_lines.clear()
	_pending_move = {}
	_pending_combat = {}
	if brain != null:
		brain.pending_move = {}
		brain.pending_combat = {}


func _mirror_brain() -> void:
	counts = brain.counts.duplicate(true) if brain.counts is Dictionary else {}
	log_lines.clear()
	for line in brain.log_lines:
		log_lines.append(str(line))
	_pending_move = brain.pending_move.duplicate(true) if brain.pending_move is Dictionary else {}
	_pending_combat = brain.pending_combat.duplicate(true) if brain.pending_combat is Dictionary else {}
