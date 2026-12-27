extends SceneTree

## 来自 INS_test4_12_GEWIN 的局部回归。只执行单步或一个移动阶段。
const Commander = preload("res://scripts/ai/ai_commander.gd")
const IRISH := "INS-0507"
const WELSH := "INS-0487"
const HHC := "INS-0521"
const PARA := "INS-0448"
const BLOCKER := "INS-0062"
const LAST := "E_Top.42.21"
const STACKS := {
	"E_Top.41.20": ["INS-0523", "INS-0522", "INS-0498", "INS-0520"],
	"E_Top.42.20": ["INS-0506", "INS-0509", "INS-0502", "INS-0503"],
	"E_Top.40.20": ["INS-0507", "INS-0496", "INS-0486", "INS-0483"],
	"E_Top.41.21": ["INS-0508", "INS-0504", "INS-0505", "INS-0521"],
	"E_Top.41.19": ["INS-0499", "INS-0500", "INS-0488", "INS-0484"],
	"E_Top.40.21": ["INS-0497", "INS-0487", "INS-0485", "INS-0489"],
}

var s := GameState.new()
var fails := 0


func _init() -> void:
	call_deferred("_run")


func check(label: String, ok: bool) -> void:
	print("PASS  " if ok else "FAIL  ", label)
	if not ok:
		fails += 1


func _reset(t := 3) -> void:
	s.unit_state.clear()
	s.eliminated.clear()
	s.exit_log.clear()
	s.exit_steps.clear()
	s.active_side = "allied"
	s.turn = t
	s.phase = GameState.Phase.MOVEMENT
	for h in s.profile.vp_map_hexes(s):
		s.set_control(h, "allied")
	s.invalidate_zoc()
	s.begin_phase()


func _ai(level := "veteran"):
	s.invalidate_zoc()
	var ai := Commander.new()
	ai.setup(s, "allied", level)
	ai.begin_half_turn()
	return ai


func _supply() -> void:
	_reset()
	s._place_unit(HHC, "E_Top.41.20", false)
	s._place_unit(PARA, "E_Top.41.20", false)
	var ai = _ai()
	var ev = ai.brain.evaluator
	check("XXX reaches Guards on clear road", ev.in_supply("E_Top.41.20", HHC))
	s._place_unit(BLOCKER, "E_Bot.5.14", false)
	s.unit_state[BLOCKER].dg = true
	s.invalidate_zoc()
	check("DG occupant cuts XXX but not DZ", not ev.in_supply("E_Top.41.20", HHC)
		and ev.in_supply("E_Top.41.20", PARA) and not s.profile.unit_in_supply(s, HHC)
		and s.profile.unit_in_supply(s, PARA))
	check("corridor requires clearance", ai.brain.planner.corridor.cuts.get("E_Bot.5.14") == "clear")
	s._place_unit(BLOCKER, "E_Bot.5.15", false)
	s.invalidate_zoc()
	ai.plan_state()
	check("ZOC alone calls for a screen", ai.brain.planner.corridor.cuts.get("E_Bot.5.14") == "screen")
	var staff := preload("res://scripts/ai/staff_campaign.gd").new()
	var order := staff.parse(s,"三十军快速向松镇桥推进，保障补给线")
	check("road assessment shared with staff",staff.facts(order,s)[0].field.road=="screen")
	staff.install(s,order)
	staff.refresh(s)
	check("press keeps sole lead element forward",staff.task(HHC).get("sector","")!="road")
	var plans := staff.followup(s,"三十军比较方案")
	check("compares different road assignments",plans.size()==2 and plans[0].alternatives[0].uncovered==1 and plans[0].alternatives[1].screen==1)
	check("preview retains active order",staff.task(HHC).get("sector","")!="road")
	check("approve revised posture",plans.size()>1 and staff.install(s,plans[1]) and not staff.install(s,plans[0]))
	staff.refresh(s)
	check("revised order assigns guard",staff.task(HHC).get("sector","")=="road")
	var steady := preload("res://scripts/ai/staff_campaign.gd").new()
	steady.install(s,steady.parse(s,"三十军稳步向松镇桥推进，保障补给线"))
	steady.refresh(s)
	check("secure assigns screen to restore supply",steady.task(HHC).get("sector","")=="road")
	s._place_unit("INS-0491", "E_Bot.5.14", false)
	s.invalidate_zoc()
	check("friendly screen restores XXX", ev.in_supply("E_Top.41.20", HHC)
		and s.profile.unit_in_supply(s, HHC))
	check("screen stays while its departure would reopen the cut", ai.reserved_units().has("INS-0491"))
	staff.refresh(s)
	check("commander retains screen and releases main column",staff.task("INS-0491").get("sector","")=="road" and staff.task(HHC).get("sector","")!="road")
	check("open route reported",staff.facts(order,s)[0].field.road=="open")


func _loss_and_relief() -> void:
	_reset(4)
	s._place_unit(IRISH, LAST, false)
	s._place_unit(HHC, "E_Top.51.17", false)
	s._place_unit(WELSH, "E_Top.40.21", false)
	s._place_unit("INS-0263", "E_Top.43.21", false)
	var ai = _ai()
	var ev = ai.brain.evaluator
	check("initial major roster includes arrivals", ai.plan_state().required_exit.size() == 53 and ev.unit_may_exit(HHC))
	s.eliminate_unit(WELSH)
	var ps: Dictionary = ai.plan_state()
	check("first loss leaves all 52 survivors eligible", ps.primary.id == "major_guards_all"
		and ps.required_exit.size() == 52 and ps.required_exit.has(IRISH) and ps.required_exit.has(HHC))
	check("tactical filter keeps both groups", ev.unit_may_exit(IRISH)
		and ev.unit_may_exit(HHC) and ev.goal_hexes(HHC).any(func(h): return s.is_exit_hex(h)))
	check("defender waits while under threat", ai.reserved_units().has(IRISH))
	s._place_unit(PARA, LAST, false)
	s.invalidate_zoc()
	check("relief releases core unit", ai.reserved_units().has(PARA)
		and ai.plan_state().orders[IRISH].role == "exit")
	s.eliminate_unit(IRISH)
	check("eliminated core removed", ai.plan_state().required_exit.size() == 51 and not ai.plan_state().required_exit.has(IRISH))


func _handoff() -> void:
	_reset(4)
	for h in s.profile.vp_map_hexes(s):
		s.set_control(h,"allied")
	s._place_unit(IRISH,LAST,false)
	s._place_unit("INS-0263","E_Top.43.21",false)
	s._place_unit(PARA,"E_Top.41.21",false)
	s._place_unit("INS-0449","E_Top.42.20",false)
	s.turn=3
	var ai = _ai()
	var preview: Dictionary = ai.plan_state()
	check("forecast uses next wave without releasing guard",preview.expected_relief.get("INS-0462",{}).get("target")==LAST and preview.orders[IRISH].role=="hold" and not preview.orders.has("INS-0462"))
	check("dedicated bridge team stays free",not preview.expected_relief.has("INS-0470"))
	s.turn=4
	for u in ["INS-0470","INS-0462","INS-0474"]:
		s._place_unit(u,"E_Bot.1.13",false)
		s.unit_state[u].entry_turn=4
	s.phase=GameState.Phase.ROAD_MARCH
	s.begin_phase()
	s.invalidate_zoc()
	ai.begin_half_turn()
	ai.plan_state()
	var c = ai.brain.planner.corridor
	check("distant relief starts at entry",c.target("INS-0462")==LAST and c.orders["INS-0462"].get("eta_turn",99)<=6)
	check("bridging unit is not relief",c.orders["INS-0470"].role!="relieve")
	var gap := false
	for phase in [GameState.Phase.ROAD_MARCH,GameState.Phase.MOVEMENT,GameState.Phase.EXPLOITATION]:
		if s.phase!=phase:
			s.phase=phase
			s.begin_phase()
		for i in 10:
			var acted: bool = ai.step().get("acted",false)
			gap = gap or s.hex_units_side(LAST,"allied").is_empty()
			if not acted:
				break
		if phase==GameState.Phase.ROAD_MARCH:
			check("staging is not handoff",s.unit_state[IRISH].hex==LAST and s.unit_state["INS-0462"].hex!=LAST and c.target("INS-0462")==LAST)
		check("handoff without overstack",s.overstack_owner_picks("allied").is_empty())
	check("relief occupies before guard leaves",not gap and s.unit_state["INS-0462"].hex==LAST and s.unit_state[IRISH].hex!=LAST)


func _survivors() -> void:
	_reset(6)
	s._place_unit(WELSH, LAST, false)
	s.eliminate_unit(WELSH)
	for uid in s.unit_defs:
		if uid == WELSH or s.unit_def(uid).get("division", "") != "Guards Armoured Division":
			continue
		s._place_unit(uid, "E_Top.62.28", false)
		s.unit_state[uid].hex = ""
		s.unit_state[uid].exited = true
		s.exit_log.append({"uid": uid, "turn": 6, "side": "allied"})
	var ai = _ai()
	var ps: Dictionary = ai.plan_state()
	check("all surviving Guards left after one loss qualifies for major", ps.primary.id == "major_guards_all" \
		and ps.primary.met and ps.required_exit.is_empty())


## INS Additional Scenarios 5.12。两档都排除被消灭者，近卫全师共用三支上限。
func _final_results() -> void:
	var marks: Dictionary = s.profile.victory_counter_marks(s)
	var core := marks.keys().filter(func(u):return marks[u] == 2)
	var other := marks.keys().filter(func(u):return marks[u] == 1)
	for losses in [0, 1, 3, 4]:
		for all_survivors in [false, true]:
			_reset(6)
			var destroyed := ([core[0]] + other).slice(0, losses)
			for uid in marks:
				s._place_unit(uid, "E_Top.62.28", false)
				if uid in destroyed:
					s.eliminate_unit(uid)
				elif all_survivors or marks[uid] == 2:
					s.unit_state[uid].hex = ""
					s.unit_state[uid].exited = true
					s.exit_log.append({"uid": uid, "turn": 6, "side": "allied"})
			s.invalidate_zoc()
			var interim: Dictionary = s.profile.compute_vp(s)
			check("5.12 no premature victory %d %s" % [losses, all_survivors],
				not interim.allied_win and interim.victory_level == "")
			s.game_over = true
			var result: Dictionary = s.profile.compute_vp(s)
			var expected := ("major" if all_survivors else "minor") if losses <= 3 else ""
			check("5.12 actual result at %d losses, full=%s" % [losses, all_survivors],
				result.victory_level == expected and result.allied_win == (losses <= 3) and result.german_win == (losses > 3))
			s.set_control(LAST, "german")
			s.invalidate_zoc()
			var missing: Dictionary = s.profile.compute_vp(s)
			check("5.12 missing one ring hex denies both %d %s" % [losses, all_survivors],
				missing.victory_level == "" and missing.german_win)
			s.game_over = false


func _attack_and_march() -> void:
	_reset()
	s._place_unit("INS-0014", LAST, false)
	s._place_unit("INS-0263", "E_Top.43.22", false)
	s._place_unit("INS-0264", "E_Top.43.23", false)
	for hx in STACKS:
		for uid in STACKS[hx]:
			s._place_unit(uid, hx, false)
	var ai = _ai()
	var orders: Dictionary = ai.plan_state().orders
	for role in ["assault", "hold", "exit"]:
		check("counterattack threat keeps a separate " + role + " group",
			orders.values().any(func(o): return o.role == role))
	ai.brain._build_queue(ai.brain._move_targets())
	var options: Array = ai.campaign_options().candidates
	check("distinct allocation options", options.size() >= 2 and options[0].orders != options[1].orders)


func _ring() -> void:
	_reset()
	s._place_unit(BLOCKER, "E_Bot.5.14", false)
	s.unit_state[BLOCKER].dg = true
	s._place_unit("INS-0014", LAST, false)
	for hx in STACKS:
		for uid in STACKS[hx]:
			s._place_unit(uid, hx, false)
			s.unit_state[uid].oos = true
	var ai = _ai()
	var guard := 0
	while guard < 30 and ai.step().get("acted", false):
		guard += 1
	var north := 0
	var legal := true
	var watch := false
	for hx in STACKS:
		for uid in STACKS[hx]:
			var pos := str(s.unit_state[uid].hex)
			if s.is_exited(uid) or int(s.hexes[pos].col) >= 43:
				north += 1
			if pos != "":
				legal = legal and s.stack_count(pos, "allied") <= s.stacking_limit()
				watch = watch or HexGrid.distance(pos, LAST) == 1
	check("unresolved ring permits simultaneous advance (%d/24)" % north, north > 0 and north < 24)
	check("OOS troops keep watch without attacking", watch and ai.counts.overrun == 0)
	check("no overstack or infinite queue", legal and guard < 30)
	var frames: Array = ai.decision_history()
	check("frozen order history and result", frames.size() == 1 and frames[0].candidates[0].orders.size() == 24
		and frames[0].moves.size() == guard and frames[0].outcome.on_map == 24)


func _exit_and_advice(level: String) -> void:
	_reset(4)
	s._place_unit(IRISH, "E_Top.53.22", false)
	s.unit_state[IRISH].oos = true
	s._place_unit(WELSH, LAST, false)
	s.eliminate_unit(WELSH)
	s._place_unit(BLOCKER, "E_Bot.5.14", false)
	s.unit_state[BLOCKER].dg = true
	s._place_unit("INS-0067", LAST, false)
	var ai = _ai(level)
	var seen := []
	ai.campaign_options_ready.connect(func(r): seen.append(r))
	var old_rng := s.rng.state
	var moved: bool = ai.step().get("acted", false)
	check(level + " uses reachable exit at T4", moved and s.is_exited(IRISH) and s.exit_log.size() == 1)
	check(level + " exited counter gets no order", not ai.plan_state().orders.has(IRISH)
		and not ai.plan_state().required_exit.has(IRISH))
	check(level + " route MP includes last step", seen.size() == 1 and seen[0].time_estimates[IRISH].mp == 6.0)
	if seen.is_empty():
		return
	var req: Dictionary = seen[0]
	check(level + " blind shadow snapshot", not req.has("local_choice") and not req.has("moves"))
	var reply := {"request_id": req.request_id, "state_revision": req.state_revision, "plan_id": "foreign"}
	check(level + " rejects foreign plan", not ai.record_shadow_choice(reply))
	reply.plan_id = req.candidates[0].plan_id
	reply.state_revision -= 1
	check(level + " rejects mismatched version", not ai.record_shadow_choice(reply))
	reply.state_revision += 1
	var rev := s.state_revision
	check(level + " valid advice recorded once", ai.record_shadow_choice(reply) and not ai.record_shadow_choice(reply))
	req.candidates.clear()
	check(level + " isolated, no dice or game writes", ai.campaign_options().candidates.size() > 0
		and s.state_revision == rev and s.rng.state == old_rng)
	if level == "veteran":
		ai.step()
		var app = load("res://scripts/app.gd").new()
		app.state = s
		app.game_mode = "PVE"
		app.ai_side = "allied"
		app.ai = ai
		var body := str(app._log_export_text())
		var log_record = JSON.parse_string(body.strip_edges().split("\n")[-1])
		check("PVE export includes JSONL decisions, difficulty and seed", body.contains("1944")
			and body.contains("veteran") and log_record is Dictionary and log_record.outcome.exited_this_phase == 1)
		app.game_mode = "SOLO"
		check("SOLO export unchanged", not str(app._log_export_text()).contains("JSONL"))
		app.free()


func _run() -> void:
	if not s.load_work("it-never-snows", "5.12", 1944):
		quit(1)
		return
	s.setup_auto_all()
	s.set_undo_enabled(false)
	s.setup_active = false
	for b in s.bridges:
		if b.id == "E55.25":
			b.status = "gone"
	s.invalidate_bridge_index()
	_supply()
	_loss_and_relief()
	_handoff()
	_survivors()
	_final_results()
	_attack_and_march()
	_ring()
	for level in ["recruit", "veteran", "ace"]:
		_exit_and_advice(level)
	s.airdrop_mod = null
	s.bridges_mod = null
	print("RESULT fails=", fails)
	quit(0 if fails == 0 else 1)
