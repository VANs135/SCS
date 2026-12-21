extends SceneTree

const Commander = preload("res://scripts/ai/ai_commander.gd")
const Ops = preload("res://scripts/ai/ai_operations.gd")
const Corridor = preload("res://scripts/ai/ai_corridor_plan.gd")
var failures := 0


func _init() -> void:
	call_deferred("_run")


func check(label: String, ok: bool) -> void:
	print("PASS  " if ok else "FAIL  ", label)
	if not ok:
		failures += 1


func _work(wid: String, sid: String) -> void:
	var s := GameState.new()
	if not s.load_work(wid, sid, 1944):
		check(wid + " loads", false)
		return
	s.setup_auto_all()
	s.setup_active = false
	s.set_undo_enabled(false)
	for side in s.profile.side_ids():
		s.active_side = side
		s.phase = GameState.Phase.MOVEMENT
		s.invalidate_zoc()
		var ai := Commander.new()
		var before := s.rng.state
		var revision := s.state_revision
		var positions := s.unit_state.duplicate(true)
		ai.setup(s, side, "veteran")
		ai.begin_half_turn()
		var p = ai.brain.planner
		var opening: Dictionary = ai.plan_state().operations
		var key := wid + " " + str(side)
		check(key + " grounded alternatives", opening.focus != "" and opening.alternatives.size() >= 2 \
			and opening.alternatives.all(func(r):return s.hexes.has(r.target) and not s.is_exit_hex(r.target) \
				and r.has("immediate") and r.has("follow_up") and r.has("opposition")))
		check(key + " no rule or dice writes", before == s.rng.state and revision == s.state_revision and positions == s.unit_state)
		check(key + " assigns own deployed units only", opening.tasks.keys().all(func(u):return s.is_on_map(u) and s.unit_side(u) == side))
		var original := str(opening.focus)
		opening.alternatives.clear()
		p.invalidate()
		var copy: Dictionary = ai.plan_state().operations
		check(key + " snapshot isolated, repaint does not replan", copy.revision == opening.revision and not copy.alternatives.is_empty())
		s.phase = GameState.Phase.COMBAT
		var combat: Dictionary = ai.plan_state().operations
		check(key + " phase change preserves direction", original == combat.focus and combat.plan == opening.plan)
		if not combat.tasks.is_empty():
			var unit := str(combat.tasks.keys()[0])
			var oos: bool = s.is_oos(unit)
			s.unit_state[unit].oos = not oos
			s.invalidate_zoc()
			var supply: Dictionary = ai.plan_state().operations
			check(key + " supply event", supply.revision > combat.revision and "supply_changed" in supply.events)
			s.unit_state[unit].oos = oos
			s.invalidate_zoc()
		if wid == "it-never-snows" and side == "allied":
			var status := str(s.bridges[0].status)
			s.bridges[0].status = "gone" if status != "gone" else "intact"
			s.invalidate_bridge_index()
			s.invalidate_zoc()
			check(key + " bridge event", "bridge_changed" in ai.plan_state().operations.events)
			s.bridges[0].status = status
			s.invalidate_bridge_index()
			s.invalidate_zoc()
		s.turn += 1
		ai.begin_half_turn()
		var next: Dictionary = ai.plan_state().operations
		check(key + " history survives next command", next.revision > opening.revision and next.history[0].to == original)
		s.turn -= 1
		ai.setup(s, side, "veteran")
		check(key + " fresh match has fresh orders", ai.plan_state().operations.history.size() == 1)
	s.airdrop_mod = null
	s.bridges_mod = null


func _choice() -> void:
	var s := GameState.new()
	if not s.load_work("it-never-snows", "5.12", 1944):
		check("5.12 fixture", false)
		return
	s.setup_auto_all()
	s.setup_active = false
	s.unit_state.clear()
	s.phase = GameState.Phase.MOVEMENT
	s.active_side = "allied"
	var a := "E_Top.42.21"
	var b := "E_Top.42.20"
	var uid := "INS-0448"
	s._place_unit(uid, "E_Top.43.20", false)
	s.invalidate_zoc()
	var ops := Ops.new()
	var corridor := Corridor.new()
	var plan := {"id": "both", "requires": []}
	var goals := {a: 1.2, b: 1.0}
	ops.update(s, "allied", plan, {}, goals, {}, {}, corridor, [])
	check("clear preferred objective", ops.focus == a and ops.preference(uid, a) > 1.0)
	s.phase = GameState.Phase.EXPLOITATION
	goals[b] = 1.25
	ops.update(s, "allied", plan, {}, goals, {}, {}, corridor, [])
	check("small advantage does not redirect the column", ops.focus == a)
	s.set_control(a, "allied")
	ops.update(s, "allied", plan, {}, {b: 1.25}, {a: 1.0}, {}, corridor, [])
	check("secured objective releases column to next target", ops.focus == b and ops.tasks[uid].target == b \
		and "objectives_changed" in ops.snapshot().events)
	s._place_unit("INS-0106", "E_Top.43.21", false)
	s.invalidate_zoc()
	ops.update(s, "allied", plan, {}, {b: 1.25}, {a: 1.0}, {}, corridor, [])
	check("enemy approach releases a mobile reserve to cover a vacant objective",
		"enemy_contact" in ops.snapshot().events and ops.relief_target(uid) == a and ops.focus == b)
	s._place_unit("INS-0106", "E_Top.55.25", false)
	s.invalidate_zoc()
	ops.update(s, "allied", plan, {}, {b: 1.25}, {a: 1.0}, {}, corridor, [])
	check("after danger passes reserve rejoins main effort", ops.relief_target(uid) == "" and ops.tasks[uid].target == b)
	s.eliminate_unit(uid)
	ops.update(s, "allied", plan, {}, {b: 1.25}, {a: 1.0}, {}, corridor, [])
	check("loss removes task and triggers review", ops.tasks.is_empty() and "losses" in ops.snapshot().events)
	s.airdrop_mod = null
	s.bridges_mod = null


func _run() -> void:
	for spec in [["rostov-41", "2.1"], ["autumn-for-barbarossa", "5.0"], ["fallschirmjaeger", "5.2"], ["it-never-snows", "5.12"]]:
		_work(spec[0], spec[1])
	_choice()
	print("Operations failures ", failures)
	quit(int(failures > 0))
