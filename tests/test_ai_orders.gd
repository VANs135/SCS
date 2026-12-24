extends SceneTree

## 局部对局，验证真实出手、结算顺序和交通阻击。不使用网络。
const Commander = preload("res://scripts/ai/ai_commander.gd")
const StaffOrders = preload("res://scripts/ai/ai_staff_orders.gd")
const Routes = preload("res://scripts/ai/ai_exit_routes.gd")
const A := "E_Bot.36.15"
const B := "E_Bot.37.15"
const GREN := "INS-0495"
const KLEMM := "INS-0263"
const FJ := "INS-0062"
const JUNCTION := "E_Bot.23.14"
var s := GameState.new()
var fails := 0


func _init() -> void:
	call_deferred("_run")


func check(label: String, ok: bool) -> void:
	print("PASS  " if ok else "FAIL  ", label)
	if not ok:
		fails += 1


func _reset(side: String, phase: int) -> void:
	s.unit_state.clear()
	s.eliminated.clear()
	s.exit_log.clear()
	s.exit_steps.clear()
	s.active_side = side
	s.phase = phase
	s.turn = 3
	s.invalidate_zoc()
	s.begin_phase()


func _ai(level := "veteran"):
	s.invalidate_zoc()
	var ai := Commander.new()
	ai.setup(s, s.active_side, level)
	ai.begin_half_turn()
	return ai


func _battle() -> void:
	_reset("allied", GameState.Phase.COMBAT)
	var flank := [GREN, "INS-0521"]
	var main := ["INS-0498", "INS-0499", "INS-0500"]
	s._place_unit(FJ, B, false)
	s._place_unit(KLEMM, A, false)
	for uid in flank:
		s._place_unit(uid, "E_Bot.36.14", false)
	for uid in main:
		s._place_unit(uid, "E_Bot.38.16", false)
	var ai = _ai()
	var ev = ai.brain.evaluator
	var first: Dictionary = ev.combat_expected(A, flank)
	var second: Dictionary = ev.combat_expected(B, main)
	var losses: Array = ev.combat_loss_values([GREN, main[0]], "attack", 9)
	check("one loss falls on the highest printed attack alone", s.printed_attack(main[0]) > s.printed_attack(GREN) \
		and is_equal_approx(losses[1], ev.step_value(main[0])))
	check("spread later losses and cap at actual strength", losses.size() == 1 + s.loss_capacity(GREN) + s.loss_capacity(main[0]) \
		and is_equal_approx(losses[2], ev.step_value(main[0]) + ev.step_value(GREN)) \
		and is_equal_approx(losses.back(), ev.unit_value(main[0]) + ev.unit_value(GREN)))
	check("standalone EV favors attacking B first", first.ev < second.ev and ev.blocker_score(A) <= ev.blocker_score(B))
	var rev := s.state_revision
	var rng_before := s.rng.state
	var positions := s.unit_state.duplicate(true)
	var zoc := s.zoc_hexes("allied").duplicate()
	var opts := s.retreat_next_hexes(FJ, B)
	var view := s.retreat_projection("allied", {GREN: A, "INS-0521": A})
	var later := s.retreat_next_hexes(FJ, B, B, view)
	check("A advance closes a real safe escape", opts.any(func(h):return not zoc.has(h)) \
		and not later.is_empty() and later.all(func(h):return view.zoc.has(h)))
	var pick: Dictionary = ai.brain.combat_choice()
	check("two-battle order chooses flank first", pick.get("h") == A and pick.get("follow") == B \
		and is_equal_approx(float(pick.get("extra_steps", -1)), 0.625))
	check("projection is read only", s.rng.state == rng_before and s.state_revision == rev \
		and positions == s.unit_state and s.zoc_hexes("allied") == zoc)
	ai.defer_moves = true
	var result: Dictionary = ai.step()
	check("live roll only consumes the first group", result.acted and ai.pending_combat.get("target") == A \
		and main.all(func(u):return not s.unit_state[u].attacked) and flank.all(func(u):return s.unit_state[u].attacked))
	var detail: Dictionary = ai.pending_combat
	if not detail.is_empty():
		s.apply_combat(detail, {"skip_advance":true})
		s.finish_combat_advance(detail, ai.choose_advance_units(A, flank))
		ai.pending_combat = {}
		check("real outcome re-evaluated", ai.brain.combat_choice().get("h") == B)
		s.unit_state[FJ].eliminated = true
		s.invalidate_zoc()
		check("no stale queued attack on departed defenders", ai.brain.combat_choice().is_empty())


func _shared_front() -> void:
	_reset("allied",GameState.Phase.COMBAT)
	s._place_unit(FJ,B,false)
	s._place_unit(KLEMM,A,false)
	var ids := ["INS-0498","INS-0499","INS-0500","INS-0507"]
	var start := "E_Bot.36.16"
	for uid in ids:
		s._place_unit(uid,start,false)
	var ai = _ai()
	var before := s.rng.state
	var pick: Dictionary = ai.brain.combat_choice()
	var later: Array = pick.get("follow_ids",[])
	check("shared stack can split 2+2",pick.ids.size()==2 and later.size()==2 and not later.any(func(u):return u in pick.ids))
	if not later.is_empty():
		check("both forecasts reach adjusted 4:1",pick.ex.col>=5 and ai.brain.evaluator.combat_expected(pick.follow,later).col>=5)
	check("split does not roll",s.rng.state==before)
	var fire := preload("res://scripts/ai/ai_fire_support.gd")
	var plan := fire.prepare(s,"allied",{},[],{ids[0]:true})
	check("fire respects formation scope",plan.size()==1 and plan.values()[0].attackers==[ids[0]])
	s.phase = GameState.Phase.EXPLOITATION
	for u in ids:
		s.unit_state[u].attacked = true
	var assault := preload("res://scripts/ai/ins_assault.gd")
	var job := {"line":[A],"targets":[A,"E_Top.41.20"]}
	var stops := ids.filter(func(u):return assault.exploit_goal(s,u,job,{},{start:4})==start)
	check("one live screen even after all attacked",stops.size()==1)
	for u in ids.slice(1):
		s.unit_state.erase(u)
	s.invalidate_zoc()
	check("last screen stays",assault.exploit_goal(s,ids[0],job,{},{start:1})==start)


func _roads() -> void:
	_reset("german", GameState.Phase.MOVEMENT)
	s._place_unit(GREN, "E_Bot.18.13", false)
	s._place_unit(KLEMM, "E_Bot.23.13", false)
	var ai = _ai()
	var roads = ai.brain.planner.traffic
	var point: Dictionary = roads.points[JUNCTION]
	check("four-way junction, march interrupted but supply detour exists", point.degree == 4 \
		and point.south.cut and not point.supply.cut and point.supply.detour == 23)
	check("weak unit takes the road junction in live play", ai.step().acted and s.unit_state[KLEMM].hex == JUNCTION)
	var field := s.walk_field(KLEMM)
	check("no second blocker or overstack needed", s.stack_count(JUNCTION, "german") == 1 \
		and s.overstack_owner_picks("german").is_empty())
	s.phase = GameState.Phase.ROAD_MARCH
	check("road march does not abandon the post", roads.interdict(s, KLEMM, JUNCTION, {JUNCTION: 0}, {}) == JUNCTION)
	s.phase = GameState.Phase.MOVEMENT
	s.turn = int(s.scenario.lastTurn)
	check("no late diversion", roads.interdict(s, KLEMM, JUNCTION, field.get("dist", {}), {}) == "")
	s.turn = 3
	s.active_side = "allied"
	var ally = _ai()
	var plan: Dictionary = ally.plan_state()
	check("supply survives, bypass isolated post", plan.roads[JUNCTION].action == "bypass" \
		and plan.roads[JUNCTION].linked and not ally.brain.planner.corridor.cuts.has(JUNCTION))
	s._place_unit(KLEMM, "E_Bot.5.14", false)
	s.unit_state[KLEMM].dg = true
	s.invalidate_zoc()
	plan = ally.plan_state()
	check("occupied supply choke must be cleared", plan.roads["E_Bot.5.14"].action == "clear" \
		and not plan.roads["E_Bot.5.14"].linked)
	s._place_unit(KLEMM, "E_Bot.5.15", false)
	s.invalidate_zoc()
	plan = ally.plan_state()
	check("ZOC-only cut warrants a screen", plan.roads["E_Bot.5.14"].action == "screen")
	s._place_unit("INS-0491", "E_Bot.5.14", false)
	s.invalidate_zoc()
	plan = ally.plan_state()
	check("friendly monitoring restores connection", plan.roads["E_Bot.5.14"].action == "cover" \
		and plan.roads["E_Bot.5.14"].linked)
	for b in s.bridges:
		if b.id == "E55.25":
			b.status = "gone"
	s.invalidate_bridge_index()
	s.invalidate_zoc()
	check("bridge change updates northern traffic analysis", ally.plan_state().road_points.get("E_Top.56.25", {}).has("north"))


func _protect_guards() -> void:
	_reset("allied", GameState.Phase.MOVEMENT)
	var welsh := "INS-0491"
	var para := "INS-0448"
	for u in [GREN, welsh, para]:
		s._place_unit(u, "E_Top.41.20", false)
		if s.loss_capacity(u) > 1:
			s.unit_state[u].step_loss = true
	var ai = _ai()
	check("choice of loss protects the first Guards casualty", ai.choose_step_loss([GREN, welsh, para]) == para)
	check("protect core when only Guards can take a loss", ai.choose_step_loss([GREN, welsh]) == welsh)
	check("never substitute an ineligible unit", ai.choose_step_loss([GREN]) == GREN)
	s.eliminate_unit(welsh)
	check("after a loss still protect the withdrawal list", ai.choose_step_loss([GREN, para]) == para \
		and ai.plan_state().primary.id == "major_guards_all")


func _fork() -> void:
	_reset("allied", GameState.Phase.MOVEMENT)
	for h in s.profile.vp_map_hexes(s):
		s.set_control(h, "allied")
	s._place_unit(KLEMM, "E_Bot.5.15", false)
	s._place_unit(GREN, "E_Top.41.20", false)
	s._place_unit("INS-0491", "E_Bot.4.14", false)
	var ai = _ai()
	var brain = ai.brain
	brain._build_queue(brain._move_targets())
	var early: Dictionary = ai.decision_history().back()
	check("time available, a column can cover the road", early.local_choice == "split_and_advance" \
		and early.candidates.size() == 2 and brain.planner.corridor.orders["INS-0491"].role == "screen")
	check("local preferences stay out of the model request", not ai.campaign_options().has("local_scores") \
		and early.local_scores.size() == 2 and early.candidates.all(func(c):return c.has("screens") and c.has("attack_ratios")))
	s.turn = 4
	s.invalidate_zoc()
	brain._build_queue(brain._move_targets())
	var late: Dictionary = ai.decision_history().back()
	check("same road, little time, preserve the column", late.local_choice == "rush_exit" \
		and late.time_estimates["INS-0491"].slack == 1 and brain.planner.corridor.orders["INS-0491"].role == "exit")
	var posts := ["INS-0449", "INS-0450"]
	for uid in posts:
		s._place_unit(uid, "E_Bot.4.14", false)
	s.invalidate_zoc()
	brain._build_queue(brain._move_targets())
	check("choose the inexpensive screen", brain.planner.corridor.orders[posts[0]].role == "screen" \
		and brain.planner.corridor.orders["INS-0491"].role == "exit")
	s.finish_move([posts[0]])
	brain._build_queue(brain._move_targets())
	check("a spent adjacent unit cannot fill the gap", brain.planner.corridor.orders[posts[1]].role == "screen")
	check("screen executes and restores the real supply trace", ai.step().acted \
		and s.unit_state[posts[1]].hex == "E_Bot.5.14" and s.profile.unit_in_supply(s, GREN) \
		and ai.reserved_units().has(posts[1]))


func _routes() -> void:
	_reset("allied", GameState.Phase.MOVEMENT)
	var start := "E_Top.60.27"
	s._place_unit(GREN, start, false)
	s.invalidate_zoc()
	var routes := Routes.new()
	routes.refresh(s, "allied")
	var near := routes.field(s, GREN, start).duplicate()
	var south := routes.field(s, GREN, "E_Bot.5.14").duplicate()
	var full := routes.field(s, GREN)
	check("incremental search yields only settled costs", near.has(start) and near.size() < south.size() \
		and south.has("E_Bot.5.14") and near.keys().all(func(h):return near[h] == south[h]) \
		and south.keys().all(func(h):return south[h] == full[h]))
	var unrestricted := {"heap": [], "dist": {}, "settled": {}}
	for h in s.exit_hexes:
		unrestricted.dist[h] = 0.0
		s._heap_push(unrestricted.heap, [0.0, h])
	routes._reverse(s, GREN, unrestricted, "", false)
	var inside := {}
	for h in unrestricted.settled:
		if s.profile.hex_within_xxx_boundary(h) or s.is_exit_hex(h):
			inside[h] = unrestricted.settled[h]
	check("all XXX-bound route costs match unrestricted search", inside == full and inside.size() < unrestricted.settled.size())


func _approval() -> void:
	_reset("allied", GameState.Phase.MOVEMENT)
	s._place_unit(GREN, "E_Top.60.27", false)
	s.invalidate_zoc()
	var staff := StaffOrders.new()
	var options := staff.propose(s)
	check("single legal withdrawal available", options.size() == 1)
	if options.is_empty():
		return
	var job: Dictionary = options[0].moves[0]
	var cost := float(s.walk_field(GREN).dist[job.to])
	check("exit preserves actual expenditure", StaffOrders.execute(s, options[0]).done == 1 \
		and s.is_exited(GREN) and cost < s.effective_ma(GREN) and is_equal_approx(s.unit_state[GREN].mp_spent, cost))
	var frozen: Dictionary = s.unit_state[GREN].duplicate(true)
	check("duplicate approval and fresh plans leave departed troops alone", StaffOrders.execute(s, options[0]).done == 0 \
		and staff.propose(s).is_empty() and s.unit_state[GREN] == frozen and s.exit_log.size() == 1)
	_reset("allied", GameState.Phase.MOVEMENT)
	var dest := "E_Top.53.22"
	for uid in ["INS-0498", "INS-0499", "INS-0500"]:
		s._place_unit(uid, dest, false)
	var pool := []
	for uid in [GREN, "INS-0521"]:
		s._place_unit(uid, "E_Top.52.22", false)
		pool.append({"uid": uid, "to": dest, "role": "exit", "priority": false})
	options = []
	StaffOrders._bundle(s, options, "北撤", pool)
	check("only one order can reserve the last place", s.stack_room_at(dest, "allied") == 1 \
		and options.size() == 1 and options[0].moves.size() == 1)


func _run() -> void:
	if not s.load_work("it-never-snows", "5.12", 1944):
		quit(1)
		return
	s.setup_auto_all()
	s.set_undo_enabled(false)
	s.setup_active = false
	_battle()
	_shared_front()
	_protect_guards()
	_fork()
	_routes()
	_roads()
	_approval()
	s.airdrop_mod = null
	s.bridges_mod = null
	print("AI orders failures ", fails)
	quit(int(fails > 0))
