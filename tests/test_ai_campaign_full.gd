extends SceneTree

## 新 AI 文档（SCS-AI-战役意图与判胜对照.md）验收：
## 1) 四作 20 剧本 × 3 档 AI 的计划可用性；
## 2) §六 四组对照（INS 5.8 / 5.10 / 5.12、FJ 5.2、AFB 5.0）与封退路顺序；
## 3) 规则核对（FJ 4.0a 机场防空覆盖不算控制；5.12 整组损失上限）。

const Planner = preload("res://scripts/ai/ai_campaign_planner.gd")
const Commander = preload("res://scripts/ai/ai_commander.gd")
const Evaluator = preload("res://scripts/ai/ai_evaluator.gd")

const ALL_SCENARIOS := [
	["it-never-snows", "5.1"], ["it-never-snows", "5.2"],
	["it-never-snows", "5.3"], ["it-never-snows", "5.4"],
	["it-never-snows", "5.5"], ["it-never-snows", "5.6"],
	["it-never-snows", "5.7"], ["it-never-snows", "5.8"],
	["it-never-snows", "5.9"], ["it-never-snows", "5.10"],
	["it-never-snows", "5.11"], ["it-never-snows", "5.12"],
	["fallschirmjaeger", "5.1"], ["fallschirmjaeger", "5.2"],
	["fallschirmjaeger", "5.3"],
	["rostov-41", "2.1"], ["rostov-41", "2.2"],
	["rostov-41", "2.3"], ["rostov-41", "2.4"],
	["autumn-for-barbarossa", "5.0"],
]

var fails := 0


func check(label: String, ok: bool) -> void:
	print("PASS  " if ok else "FAIL  ", label)
	if not ok:
		fails += 1


func _load(work_id: String, sid: String, seed_value := 1234) -> GameState:
	var s := GameState.new()
	if not s.load_work(work_id, sid, seed_value):
		return null
	return s


func _find_path(victory: Dictionary, pid: String) -> Dictionary:
	for p in victory.get("paths", []):
		if p is Dictionary and str(p.get("id", "")) == pid:
			return p
	return {}


func _run() -> void:
	_test_all_scenarios_three_difficulties()
	_test_ins_58_uden_emergency()
	_test_ins_510_exit_and_stop()
	_test_ins_512_loss_switch()
	_test_fj_52_airfield_aa()
	_test_afb_22_vs_23()
	_test_review_regressions()
	_test_seal_retreat_order()
	print("ALL PASS" if fails == 0 else "FAILS=%d" % fails)
	quit(0 if fails == 0 else 1)


func _test_all_scenarios_three_difficulties() -> void:
	for spec in ALL_SCENARIOS:
		var wid: String = spec[0]
		var sid: String = spec[1]
		var s := _load(wid, sid)
		check("%s %s loads" % [wid, sid], s != null)
		if s == null:
			continue
		for side in s.profile.side_ids():
			var pl = Planner.new()
			pl.setup(s, side, "veteran")
			var prim: Dictionary = pl.primary_plan()
			check("%s %s %s planner primary" % [wid, sid, side],
				not prim.is_empty() and str(prim.get("owner", "")) == side)
			check("%s %s %s plan summary" % [wid, sid, side],
				pl.summary() != "" and not str(prim.get("id", "")).is_empty())
			for diff in ["recruit", "veteran", "ace"]:
				var cmd = Commander.new()
				cmd.setup(s, side, diff)
				var txt: String = cmd.plan_summary()
				check("%s %s %s %s summary" % [wid, sid, side, diff],
					txt != "" and not txt.contains("无战役计划"))
				if diff != "recruit":
					check("%s %s %s %s evaluator planner" % [wid, sid, side, diff],
						cmd.brain.evaluator != null and cmd.brain.evaluator.planner != null)


func _test_ins_58_uden_emergency() -> void:
	var s0 := _load("it-never-snows", "5.8")
	var s3 := _load("it-never-snows", "5.8")
	if s0 == null or s3 == null:
		check("5.8 loads", false)
		return
	var first := int(s0.scenario.get("firstTurn", 1))
	s0.turn = first + 2
	s3.turn = first + 2
	for t in range(first, first + 3):
		s3.vp_ledger["ins_blocked_supply:minor:%d" % t] = true
	var pl0 = Planner.new()
	pl0.setup(s0, "allied", "veteran")
	var pl3 = Planner.new()
	pl3.setup(s3, "allied", "veteran")
	check("5.8 duel no emergency at 0 streak", not pl0.is_emergency())
	check("5.8 ally emergency at 3 streak", pl3.is_emergency())
	check("5.8 emergency multiplier is 3x", is_equal_approx(pl3.supply_priority_mult(), 3.0))
	var uden := "C.31.9"
	var w0: float = maxf(float(pl0.goal_weights().get(uden, 0.0)), float(pl0.hold_weights().get(uden, 0.0)))
	var w3: float = maxf(float(pl3.goal_weights().get(uden, 0.0)), float(pl3.hold_weights().get(uden, 0.0)))
	check("5.8 Uden objective weight rises ~3x at streak 3 (%.2f -> %.2f)" % [w0, w3], w3 >= w0 * 2.5)
	# 德军一侧：连续 3 回合后优先保 minor_streak，而不是改打终局目标。
	var g3 = Planner.new()
	g3.setup(s3, "german", "veteran")
	check("5.8 german picks minor_streak at streak 3", str(g3.primary_plan().get("id", "")) == "minor_streak")
	# 盟军评估器目标权重也明显上升。
	var ev0 = Evaluator.new()
	ev0.setup(s0, "allied", "veteran")
	ev0.set_planner(pl0)
	var tw0: float = ev0.target_weight(uden)
	var ev3 = Evaluator.new()
	ev3.setup(s3, "allied", "veteran")
	ev3.set_planner(pl3)
	var tw3: float = ev3.target_weight(uden)
	check("5.8 evaluator raises Uden target weight at streak 3 (%.2f -> %.2f)" % [tw0, tw3], tw3 > tw0 * 1.5)
	check("5.8 plan summary reports emergency", pl3.summary().contains("紧急"))


func _test_ins_510_exit_and_stop() -> void:
	var s := _load("it-never-snows", "5.10")
	if s == null:
		check("5.10 loads", false)
		return
	var armor_uid := ""
	var armor_div := ""
	for uid in s.unit_defs:
		var u := str(uid)
		var ud: Dictionary = s.unit_def(u)
		if str(ud.get("side", "")) != "allied":
			continue
		var div := str(ud.get("division", ""))
		if div != "Guards Armoured Division" and div != "43rd (Wessex) Infantry Division":
			continue
		if bool(s.profile._is_armored_step_unit(ud, u)):
			armor_uid = u
			armor_div = div
			break
	check("5.10 finds armored step unit", armor_uid != "")
	if armor_uid == "":
		return
	var div := armor_div
	# 真实出场日志：9 步 vs 10 步，退出步数按谱系累加。
	for i in 9:
		s.exit_log.append({"uid": armor_uid, "side": "allied", "division": div, "steps": 1, "turn": 1})
	s.state_revision += 1
	var v9: Dictionary = s.profile.ai_victory(s, "allied")
	var p9 := _find_path(v9, "exit_armor")
	check("5.10 exit armor progress 9/10", int((p9.get("progress", {}) as Dictionary).get("got", -1)) == 9 and not bool(p9.get("met", true)))
	s.exit_log.append({"uid": armor_uid, "side": "allied", "division": div, "steps": 1, "turn": 1})
	s.state_revision += 1
	var v10: Dictionary = s.profile.ai_victory(s, "allied")
	var p10 := _find_path(v10, "exit_armor")
	check("5.10 exit armor progress 10/10", int((p10.get("progress", {}) as Dictionary).get("got", -1)) == 10)
	# 白盒验证：拿到 10 步且 trace 通 → exit_goal_reached；trace 断则继续。
	var pl = Planner.new()
	pl.state = s
	pl.side = "allied"
	pl.victory = {"last_turn": 17, "remaining_turns": 3}
	pl.plans = [{"id": "exit_armor_trace", "owner": "allied", "side": "allied",
		"mode": "all", "requires": ["exit_armor", "trace"], "tier": 2, "latest_turn": 17,
		"label": "5.10 exit"}]
	pl.primary = pl.plans[0]
	pl._paths_meta = {
		"exit_armor": {"id": "exit_armor", "side": "allied", "hexes": ["A.42.7"],
			"weight": 3.0, "met": false, "exit_path": true, "kind": "exit_steps",
			"progress": {"got": 10, "need": 10}},
		"trace": {"id": "trace", "side": "allied", "hexes": ["A.42.7", "C.48.7"],
			"weight": 1.8, "met": false, "kind": "supply_trace",
			"progress": {"supplied": false}},
	}
	pl._goal_w.clear()
	pl._hold_w.clear()
	pl.exit_goal_met = false
	pl._build_goals()
	check("5.10 trace cut keeps exit goal unreached", not pl.exit_goal_met)
	pl._paths_meta["trace"]["met"] = true
	pl._paths_meta["exit_armor"]["met"] = true
	pl._goal_w.clear()
	pl._hold_w.clear()
	pl.exit_goal_met = false
	pl._build_goals()
	check("5.10 10 armor + supplied trace reaches exit goal", pl.exit_goal_met)
	# 缓存签名与 state 对齐，走公开接口确认。
	pl._rev = s.state_revision
	pl._turn = int(s.turn)
	pl._phase = int(s.phase)
	pl._elim_n = s.eliminated.size()
	pl._exit_n = s.exit_log.size()
	check("5.10 public exit_goal_reached true", pl.exit_goal_reached())


func _test_ins_512_loss_switch() -> void:
	var s := _load("it-never-snows", "5.12")
	if s == null:
		check("5.12 loads", false)
		return
	var pl = Planner.new()
	pl.setup(s, "allied", "veteran")
	check("5.12 starts major guards plan", str(pl.primary_plan().get("id", "")) == "major_guards_all")
	var guards_uids: Array = []
	for uid in s.unit_defs:
		var ud: Dictionary = s.unit_def(str(uid))
		if str(ud.get("side", "")) == "allied" and str(ud.get("division", "")) == "Guards Armoured Division":
			guards_uids.append(str(uid))
	check("5.12 finds Guards units", guards_uids.size() > 4)
	if guards_uids.is_empty():
		return
	s.eliminated.append({"id": guards_uids[0]})
	pl.invalidate()
	pl.ensure()
	var prim: Dictionary = pl.primary_plan()
	check("5.12 first loss still permits major", str(prim.get("id", "")) == "major_guards_all")
	check("5.12 no spurious abandonment after first loss", pl.change_log_entries().is_empty())
	var major_plan: Dictionary = {}
	for p in pl.plans:
		if str(p.get("id", "")) == "major_guards_all":
			major_plan = p
	check("5.12 major plan feasible with one lost", bool(major_plan.get("feasible", false)))
	# 再损失到第 4 枚：小胜损失上限 3 失效，不可行。
	for i in range(1, 4):
		s.eliminated.append({"id": guards_uids[i]})
	pl.invalidate()
	pl.ensure()
	var minor_plan: Dictionary = {}
	for p in pl.plans:
		if str(p.get("id", "")) == "minor_guards_core":
			minor_plan = p
	check("5.12 minor plan infeasible past 3 Guards losses", not bool(minor_plan.get("feasible", true)))
	check("5.12 major infeasible too", pl.plans.any(func(p): return p.id == "major_guards_all" and not p.feasible))


func _test_fj_52_airfield_aa() -> void:
	var s := _load("fallschirmjaeger", "5.2")
	if s == null:
		check("FJ 5.2 loads", false)
		return
	var v_axis: Dictionary = s.profile.ai_victory(s, "axis")
	var victory: Dictionary = s.scenario.get("victory", {})
	var fields: Array = victory.get("airfields", [])
	var has_blocker := false
	for f in fields:
		var info: Dictionary = s.profile._fj_field_info(s, f)
		check("FJ 5.2 field %s effective = controlled && no AA" % str(f.get("name", "")),
			bool(info.get("effective", false)) == (bool(info.get("controlled", false))
				and (info.get("aa_blockers", []) as Array).is_empty()))
		if not (info.get("aa_blockers", []) as Array).is_empty():
			has_blocker = true
	# 规则 4.0a：机场受荷军 AA 覆盖时，机场路径不算德军达成。
	for p in v_axis.get("paths", []):
		if p is Dictionary and str(p.get("kind", "")) == "airfield":
			if not (p.get("aa_blockers", []) as Array).is_empty():
				check("FJ 5.2 AA-covered field path not met as axis", not bool(p.get("met", true)))
	# 计划层权重：带 AA blocker 的机场目标权重 ×0.7。
	var pl = Planner.new()
	pl.state = s
	pl.side = "axis"
	pl.victory = v_axis
	pl._paths_meta.clear()
	for p in v_axis.get("paths", []):
		if p is Dictionary:
			pl._paths_meta[str(p.get("id", ""))] = p
	var fh := str((fields[0] as Dictionary).get("hexes", [""])[0])
	pl._goal_w.clear()
	pl._add_goal({"kind": "airfield", "hexes": [fh], "weight": 4.0, "aa_blockers": []}, 4.0)
	var w_open: float = float(pl._goal_w.get(fh, 0.0))
	pl._goal_w.clear()
	pl._add_goal({"kind": "airfield", "hexes": [fh], "weight": 4.0, "aa_blockers": ["aa1"]}, 4.0)
	var w_blocked: float = float(pl._goal_w.get(fh, 0.0))
	check("FJ 5.2 AA-blocked airfield goal weight reduced (%.2f -> %.2f)" % [w_open, w_blocked],
		w_blocked < w_open and w_blocked > 0.0)


func _test_afb_22_vs_23() -> void:
	var s := _load("autumn-for-barbarossa", "5.0")
	if s == null:
		check("AFB 5.0 loads", false)
		return
	var v: Dictionary = s.profile.ai_victory(s, "axis")
	var bands: Array = v.get("bands", [])
	var pl = Planner.new()
	pl.victory = {"bands": bands}
	var r22: int = pl._band_rank(-22.0, bands)
	var r21: int = pl._band_rank(-21.0, bands)
	var in_german_win_band := false
	for i in range(r21, bands.size()):
		if str((bands[i] as Dictionary).get("text", "")).contains("德军"):
			in_german_win_band = true
	check("AFB 22 is draw band", str((bands[r22] as Dictionary).get("text", "")).contains("平"))
	check("AFB -21 is in German-win bands", in_german_win_band)
	# 末回合 21 分（德胜）时，付费 1 分掉到 22 平 → 不接受；20→21 仍同档 → 接受。
	var ev = Evaluator.new()
	ev.victory = {"score": -21, "bands": bands, "paths": [], "remaining_turns": 1}
	var d_drop: Dictionary = ev.optional_reinforcement_decision({"vpCost": 1})
	check("AFB 22-vs-23 declines reinforcement that drops win to draw", not bool(d_drop.get("accept", true)))
	ev.victory = {"score": -20, "bands": bands, "paths": [], "remaining_turns": 1}
	var d_keep: Dictionary = ev.optional_reinforcement_decision({"vpCost": 1})
	check("AFB keeps band accepts same-band reinforcement", bool(d_keep.get("accept", false)))
	# 德军历史突击为候选项且不是唯一主计划。
	var has_hist := false
	for wp in v.get("win_plans", []):
		if wp is Dictionary and str(wp.get("id", "")) == "historical_assault":
			has_hist = str(wp.get("owner", "")) == "axis"
	check("AFB historical assault plan owned by axis", has_hist)


func _test_review_regressions() -> void:
	# 1) FJ 5.1：盟军否定计划判定 + 桥路径目标/守备方向。
	var s1 := _load("fallschirmjaeger", "5.1")
	check("review FJ 5.1 loads", s1 != null)
	if s1 != null:
		var pl1 = Planner.new()
		pl1.setup(s1, "allied", "veteran")
		var prim1: Dictionary = pl1.primary_plan()
		check("review FJ 5.1 allied deny plan met at start",
			str(prim1.get("id", "")) == "deny_bridges" and bool(prim1.get("met", false))
			and (prim1.get("failed", []) as Array).is_empty())
		var bpaths: Array = []
		for pp in pl1._paths_meta.values():
			if str(pp.get("kind", "")) == "bridge":
				bpaths.append(pp)
		check("review FJ 5.1 finds bridge paths", bpaths.size() >= 3)
		if bpaths.size() >= 2:
			for bp in bpaths:
				for h in bp.get("hexes", []):
					var hx := str(h)
					check("review FJ 5.1 allied own bridge %s held not goal" % hx,
						pl1.hold_weights().has(hx) and not pl1.goal_weights().has(hx))
			var deny_plan: Dictionary = {}
			for pp in pl1.plans:
				if str(pp.get("id", "")) == "deny_bridges":
					deny_plan = pp
					break
			var p0: Dictionary = bpaths[0]
			var p1: Dictionary = bpaths[1]
			var h0 := str((p0.get("hexes", []) as Array)[0])
			var h1 := str((p1.get("hexes", []) as Array)[0])
			p0["met"] = false
			pl1._goal_w.clear()
			pl1._hold_w.clear()
			pl1.exit_goal_met = false
			pl1._build_goals()
			pl1._evaluate_plan(deny_plan)
			check("review FJ 5.1 one bridge lost still satisfy deny plan",
				bool(deny_plan.get("met", false)))
			check("review FJ 5.1 lost bridge becomes goal, safe bridge stays hold",
				pl1.goal_weights().has(h0) and not pl1.hold_weights().has(h0)
				and not pl1.goal_weights().has(h1) and pl1.hold_weights().has(h1))
			for bp in bpaths:
				bp["met"] = false
			pl1._evaluate_plan(deny_plan)
			check("review FJ 5.1 all bridges lost denies plan",
				not bool(deny_plan.get("met", true))
				and (deny_plan.get("failed", []) as Array).size() == bpaths.size())

	# 2) FJ 5.2：盟军机场/政治目标方向不应反向给己方已守目标加进攻权重。
	var s2 := _load("fallschirmjaeger", "5.2")
	check("review FJ 5.2 loads", s2 != null)
	if s2 != null:
		var pl2 = Planner.new()
		pl2.setup(s2, "allied", "veteran")
		var prim2: Dictionary = pl2.primary_plan()
		check("review FJ 5.2 allied deny plan met at start",
			str(prim2.get("id", "")) == "deny_axis" and bool(prim2.get("met", false)))
		var fpaths: Array = []
		for pp in pl2._paths_meta.values():
			if str(pp.get("kind", "")) == "airfield":
				fpaths.append(pp)
		check("review FJ 5.2 finds airfield paths", fpaths.size() >= 2)
		for fp in fpaths:
			var fhx := str((fp.get("hexes", []) as Array)[0])
			check("review FJ 5.2 allied safe airfield %s held not goal" % fhx,
				pl2.hold_weights().has(fhx) and not pl2.goal_weights().has(fhx))
		if not fpaths.is_empty():
			var f0: Dictionary = fpaths[0]
			var fh0 := str((f0.get("hexes", []) as Array)[0])
			f0["met"] = false
			pl2._goal_w.clear()
			pl2._hold_w.clear()
			pl2.exit_goal_met = false
			pl2._build_goals()
			check("review FJ 5.2 axis-controlled airfield becomes allied goal",
				pl2.goal_weights().has(fh0) and not pl2.hold_weights().has(fh0))

	# 3) INS 5.1：campaign_german 破任一盟军条件即达成。
	var s3 := _load("it-never-snows", "5.1")
	check("review INS 5.1 loads", s3 != null)
	if s3 != null:
		var pl3 = Planner.new()
		pl3.setup(s3, "german", "veteran")
		var gplan: Dictionary = {}
		for pp in pl3.plans:
			if str(pp.get("id", "")) == "campaign_german":
				gplan = pp
				break
		check("review INS 5.1 finds campaign_german", not gplan.is_empty())
		var air: Dictionary = pl3._paths_meta.get("arnhem_airborne", {})
		var sup: Dictionary = pl3._paths_meta.get("arnhem_supply", {})
		if not gplan.is_empty() and not air.is_empty() and not sup.is_empty():
			air["met"] = true
			sup["met"] = true
			pl3._evaluate_plan(gplan)
			check("review INS 5.1 german plan fails only when both allied conditions met",
				not bool(gplan.get("met", true)))
			sup["met"] = false
			pl3._evaluate_plan(gplan)
			check("review INS 5.1 german plan met when supply cut", bool(gplan.get("met", false)))
			sup["met"] = true
			air["met"] = false
			pl3._evaluate_plan(gplan)
			check("review INS 5.1 german plan met when airborne gone", bool(gplan.get("met", false)))

	# 4) 对手 score 计划按对手视角评分，不能用本方 top band 判达成。
	var s4 := _load("autumn-for-barbarossa", "5.0")
	check("review AFB 5.0 loads", s4 != null)
	if s4 != null:
		var pl4 = Planner.new()
		pl4.setup(s4, "soviet", "veteran")
		var opp4: Dictionary = pl4.opponent_primary_plan()
		check("review AFB soviet opponent score plan exists",
			not opp4.is_empty() and str(opp4.get("owner", "")) == "axis"
			and str(opp4.get("mode", "")) == "score")
		check("review AFB soviet opponent score plan not met at Soviet top band",
			not bool(opp4.get("met", true)))
	var plb = Planner.new()
	plb.state = s4
	plb.side = "soviet"
	plb.victory = {"score": 20.0, "bands": [
		{"min": -999, "max": 0, "text": "德军胜"},
		{"min": 1, "max": 999, "text": "苏军胜"}], "paths": [], "last_turn": 1, "remaining_turns": 1}
	var op_plan := {"id": "opp_score", "owner": "axis", "side": "axis",
		"mode": "score", "tier": 2, "latest_turn": 1}
	plb._evaluate_plan(op_plan)
	check("review opponent score plan not met while caller is top band",
		not bool(op_plan.get("met", true)))
	plb.victory["score"] = -5.0
	var op_plan2 := {"id": "opp_score2", "owner": "axis", "side": "axis",
		"mode": "score", "tier": 2, "latest_turn": 1}
	plb._evaluate_plan(op_plan2)
	check("review opponent score plan met while caller is bottom band",
		bool(op_plan2.get("met", false)))


func _test_seal_retreat_order() -> void:
	# Rostov 2.3 开局即有相邻对峙：德军 C027@35.27（2 条退路），苏军 C140 在 35.28 可攻（1:1）。
	var s := _load("rostov-41", "2.3")
	if s == null:
		check("2.3 loads for seal test", false)
		return
	var eu := "C027"
	var ehx := "35.27"
	var attacker := "C140"
	check("2.3 seal fixtures alive",
		s.is_alive(eu) and s.is_alive(attacker) and s.unit_side(attacker) == "soviet"
		and str(s.unit_state.get(attacker, {}).get("hex", "")) == "35.28")
	if not s.is_alive(eu) or not s.is_alive(attacker):
		return
	var opts: Array = s.retreat_next_hexes(eu, ehx)
	check("2.3 defender has >1 retreat hex", opts.size() > 1)
	var ev = Evaluator.new()
	ev.setup(s, "soviet", "veteran")
	ev.ensure()
	ev._goal_w = {ehx: 10.0}
	ev._objective_w = {ehx: 10.0}
	ev._seal_rev = -999
	var seal_sum := 0.0
	for d in opts:
		seal_sum = maxf(seal_sum, ev.seal_setup_score(str(d)))
	check("seal setup score positive for retreat hex (%.2f)" % seal_sum, seal_sum > 0.0)
	var pv: Dictionary = s.preview_combat(ehx, [attacker])
	check("2.3 attacker has legal combat preview", not pv.is_empty())
	if pv.is_empty():
		return
	var dec_early: Dictionary = ev.seal_decision(ehx, [attacker])
	check("seal decision early game prefers seal flank", bool(dec_early.get("seal_first", false)))
	# 最后回合：直接夺控优先，不再分兵封退路。
	s.turn = int(s.scenario.get("lastTurn", s.turn))
	s.state_revision += 1
	ev.ensure()
	ev._goal_w = {ehx: 10.0}
	ev._objective_w = {ehx: 10.0}
	ev._seal_rev = -999
	var dec_last: Dictionary = ev.seal_decision(ehx, [attacker])
	check("seal decision last turn prefers main attack", not bool(dec_last.get("seal_first", true)))


func _init() -> void:
	call_deferred("_run")
