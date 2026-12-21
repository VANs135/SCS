extends RefCounted

## 共用行军校验与执行。propose 负责 INS 5.12 盟军的纵队、接防和分兵。
const Planner = preload("res://scripts/ai/ai_campaign_planner.gd")
const Evaluator = preload("res://scripts/ai/ai_evaluator.gd")
const Staff = preload("res://scripts/ai/ai_staff.gd")
const LIMIT := 3
const TASKS := {"exit": "北撤", "relieve": "接防", "screen": "掩护补给线",
	"clear": "接近阻击点", "assault": "向要地推进", "observe": "监视敌军"}
var _planner := Planner.new()


static func available(s: GameState) -> bool:
	return can_march(s) and s.active_side == "allied" \
		and s.profile.work_id == "it-never-snows" and s.scenario.get("scenarioId") == "5.12"


static func can_march(s: GameState) -> bool:
	return not s.game_over and not s.setup_active and s.phase in [GameState.Phase.MOVEMENT, GameState.Phase.EXPLOITATION] \
		and s.bridge_pending().is_empty() and not s.reinforcement_hold_pending


static func _ready_unit(s: GameState, uid: String) -> bool:
	if not s.is_on_map(uid) or s.unit_side(uid) != s.active_side or s.movement_block_reason(uid) != "" \
			or float(s.unit_state[uid].get("mp_spent", 0)) > 0.001:
		return false
	return not s.profile.has_method("movement_bundle") or s.profile.movement_bundle(s, uid) == [uid]


static func _matches(uid: String, goal: String, priority: Dictionary) -> bool:
	if priority.get("uid", "") != "":
		return priority.uid == uid
	return goal != "" and priority.get("hex", "") == goal


func _draft(s: GameState, uid: String, occupied: Dictionary, evaluator, priority: Dictionary) -> Dictionary:
	var plan = _planner.corridor
	var start := str(s.unit_state[uid].hex)
	var job: Dictionary = plan.orders[uid]
	var field := s.walk_field(uid)
	var reach: Dictionary = field.get("dist", {})
	var dest := ""
	if plan.is_column(uid):
		var direct := Staff.direct_route(s, uid, field)
		if not direct.is_empty():
			dest = direct.back()
	if dest == "":
		dest = plan.destination(uid, start, reach, occupied, false, evaluator)
	if dest == "" or (not s.is_exit_hex(dest) and s.stack_room_at(dest, s.active_side) < 1):
		return {}
	var path := s.path_from(field, dest)
	if path.size() < 2 or not s.path_steps_passable(uid, path):
		return {}
	var focus := str(path[-2]) if s.is_exit_hex(dest) else dest
	var stop := Staff.place_label(s, focus) + (" 撤离战区" if s.is_exit_hex(dest) else "")
	var task := str(TASKS[job.role])
	if job.target != "" and job.target != dest:
		task += " " + Staff.place_label(s, job.target)
	return {"uid": uid, "from": start, "to": dest, "path": path, "focus": focus,
		"priority": _matches(uid, job.target, priority), "role": job.role,
		"line": "%s　%s → %s　·　%s" % [s.unit_name(uid), Staff.place_label(s, start), stop, task]}


## 一组命令预留共享落点的名额，不借用尚未离开的友军位置。
static func _bundle(s: GameState, options: Array, title: String, pool: Array, mixed := false) -> void:
	var moves := []
	var slots := {}
	var ids := []
	for m in pool:
		if not s.is_exit_hex(m.to):
			var used := int(slots.get(m.to, 0))
			if used >= s.stack_room_at(m.to, s.active_side):
				continue
			slots[m.to] = used + 1
		moves.append(m)
		ids.append(m.uid)
		if moves.size() >= LIMIT:
			break
	if moves.is_empty() or (mixed and not (moves.any(func(m): return m.role == "exit") \
			and moves.any(func(m): return m.role != "exit"))):
		return
	# 每支部队只拟一条路径，部队相同的方案不重复列出。
	ids.sort()
	if options.any(func(o): return o.ids == ids):
		return
	var aim := "split" if mixed else ("withdraw" if moves[0].role == "exit" else "cover")
	for m in moves:
		m.caution = not s.is_exit_hex(m.to) and s.is_enemy_zoc(m.to, s.active_side)
	options.append({"title": title, "aim":aim, "moves": moves, "ids": ids, "priority": moves[0].priority, "side": s.active_side,
		"revision": s.state_revision, "turn": s.turn, "phase": s.phase})


func propose(s: GameState, priority := {}, eligible := Callable()) -> Array:
	if not available(s):
		return []
	if _planner.state != s:
		_planner = Planner.new()
		_planner.setup(s, s.active_side)
	else:
		_planner.ensure()
	var plan = _planner.corridor
	if not plan.active:
		return []
	plan.update_timing(_planner.reserves)
	var evaluator := Evaluator.new()
	evaluator.setup(s, s.active_side)
	evaluator.set_planner(_planner)
	evaluator.ensure()
	var occupied := {}
	var units := []
	for uid in plan.orders:
		var h := str(s.unit_state[uid].hex)
		occupied[h] = int(occupied.get(h, 0)) + 1
		if TASKS.has(plan.orders[uid].role) and _ready_unit(s, uid) and (not eligible.is_valid() or eligible.call(uid)):
			units.append(uid)
	units.sort_custom(func(a, b):
		var pa := _matches(a, plan.target(a), priority)
		var pb := _matches(b, plan.target(b), priority)
		if pa != pb:
			return pa
		if plan.priority(a) != plan.priority(b):
			return plan.priority(a) < plan.priority(b)
		return a < b)
	var columns := []
	var cover := []
	for uid in units:
		var group := columns if plan.is_column(uid) else cover
		if group.size() >= LIMIT:
			continue
		var order := _draft(s, uid, occupied, evaluator, priority)
		if not order.is_empty():
			group.append(order)
	var options := []
	_bundle(s, options, "优先北撤", columns)
	_bundle(s, options, "接防与护路", cover)
	if not columns.is_empty() and not cover.is_empty():
		var first := columns if columns[0].priority else cover
		var second := cover if columns[0].priority else columns
		_bundle(s, options, "分兵推进", [first[0], second[0]] + columns.slice(1) + cover.slice(1), true)
	if options.size() > 1 and options[1].priority:
		options.push_front(options.pop_at(1))
	return options


## 批准后逐条重算，出现桥梁决策、容量不足或路线变化立即交还指挥权。
static func execute(s: GameState, plan: Dictionary, first_only := false) -> Dictionary:
	var result := {"done": 0, "focus": "", "reason": ""}
	if not can_march(s) or plan.get("side") != s.active_side or s.state_revision != plan.revision \
			or s.turn != plan.turn or s.phase != plan.phase:
		result.reason = "局面已变，请重新拟案"
		return result
	for m in plan.moves:
		var uid := str(m.uid)
		if not _ready_unit(s, uid) or s.unit_state[uid].hex != m.from:
			result.reason = "部队状态已变"
			break
		var field := s.walk_field(uid)
		if s.path_from(field, m.to) != m.path or (not s.is_exit_hex(m.to) and s.stack_room_at(m.to, s.active_side) < 1) \
				or not s.move_unit(uid, m.to, field.dist, field):
			result.reason = "原路线或落点不可用"
			break
		if s.is_on_map(uid):
			s.finish_move([uid])
		result.done += 1
		result.focus = m.focus
		if not s.bridge_pending().is_empty():
			result.reason = "请先处理桥梁判定"
			break
		if first_only or s.game_over:
			break
	return result
