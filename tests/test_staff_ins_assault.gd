extends SceneTree

## 重放 INS_test6 / INS_test7 的空降和炮火准备，然后由参谋指挥。
## 只运行到盟军补给检查。后面的局部测试用孤立阵地，不依赖对手随机决策。
const Campaign = preload("res://scripts/ai/staff_campaign.gd")
const Commander = preload("res://scripts/ai/ai_commander.gd")
const ORDER := "82师一部占领son桥，另一部向best前进迟滞德军增援部队。三十军向埃因霍温推进，前进时务必扫清当面之敌"
const OBJECTIVE := "三十军向埃因霍温推进，前进时务必扫清当面之敌"
var fails := 0


func _init() -> void:
	call_deferred("_run")


func check(label: String, ok: bool) -> void:
	print("PASS  " if ok else "FAIL  ",label)
	if not ok:
		fails += 1


func _run() -> void:
	await _replay(6)
	await _replay(7)
	_local_actions()
	print("INS assault failures ",fails)
	quit(int(fails>0))


func _replay(n: int) -> void:
	var app = load("res://main.tscn").instantiate()
	app.work_id = "it-never-snows"
	app.scenario_id = "5.12"
	app.game_mode = "PVE"
	app.player_side = "allied"
	app.ai_side = "german"
	app.game_seed = -3801301117573338305 if n==6 else 7162741661096185781
	root.add_child(app)
	for i in 6:
		await process_frame
	var s: GameState = app.state
	s.setup_auto_all()
	var prep := Commander.new()
	prep.setup(s,"allied","veteran")
	prep.begin_half_turn()
	for i in 120:
		if s.phase == GameState.Phase.BARRAGE:
			break
		if not prep.step().get("acted",false):
			s.end_phase()
	# 空袭次数有独立随机源，按战报固定额度。投弹、炮击及战斗正常掷骰。
	s.barrage.air_available["allied"] = 4 if n==6 else 1
	if n==6:
		for p in ["4.14","7.14","6.15","7.13"]:
			var h := "E_Bot."+str(p)
			s.declare_air_strike("allied",h,1)
			prep.brain._ai_finish_barrage_result(s.resolve_air_strike("allied",h))
	else:
		s.declare_air_strike("allied","E_Bot.6.15",1)
	var guns := ["6.15","4.14","4.14","7.13","7.14"] if n==6 else ["4.14","6.15","air","7.14","7.14"]
	for p in guns:
		if p=="air":
			prep.brain._ai_finish_barrage_result(s.resolve_air_strike("allied","E_Bot.6.15"))
			continue
		var h := "E_Bot."+str(p)
		var can := s.offmap_units_for_target(h,"allied")
		if not can.is_empty():
			prep.brain._ai_finish_barrage_result(s.offmap_fire(can[0],h))
	s.end_phase()
	check("test%d original road and gun positions"%n,s.phase==GameState.Phase.MOVEMENT and not s.is_alive("INS-0069")
		and s.is_alive("INS-0062")== (n==6) and s.is_step_lost("INS-0061") and s.is_dg("INS-0063")== (n==6))
	app.formation_ai_delay = 0.0
	app._select_hex("",false)
	app._refresh()
	var dock = app.staff_dock
	var c: Campaign = app.campaign
	dock.toggle()
	if n==6:
		var trial := Campaign.new()
		var mission := trial.parse(s,"三十军寻找薄弱地段，集中兵力实施突破，随后向埃因霍温推进")
		check("breach plus onward objective",mission.has("directives") and mission.directives.xxx_corps.tasks.size()==2)
		if mission.has("directives"):
			trial.install(s,mission)
			trial.refresh(s)
			var line: Array = trial._current.xxx_corps.line
			check("breach one accessible target",line.size()==1 and not s.visible_defenders(line[0],"allied").is_empty())
	dock._shortcut(ORDER if n==6 else OBJECTIVE)
	check("preview holds the order",not dock._plans.is_empty() and app._formation_ai.is_empty() and c.orders.is_empty())
	if dock._plans.is_empty():
		quit(1)
		return
	var plan: Dictionary = dock._plans[0]
	var order: Dictionary = plan.directives.xxx_corps
	check("clear and advance both retained",order.tasks[0].code=="clear" and order.tasks[1].place.name=="Eindhoven")
	check("model cannot bypass required assault",Campaign.priority_index(order,1)==0)
	if n==6:
		check("reassignment visible before approval","改派" in dock._confirm.text and "第82师" in dock._moves.text)
		check("bridge and delaying force",Campaign.facts(plan)[0].tasks==["son","delay"] and "Best" in dock._moves.text)
	dock._confirm.pressed.emit()
	var ids: Array = c.groups.xxx_corps
	check("first wave has 21 Guards",ids.size()==21 and ids.all(func(u):return s.unit_def(u).exploit))
	if n==6:
		check("two separate detachments",c.groups["101abn"].filter(func(u):return c.task(u).get("sector")=="delay").size()==8)
	var results := []
	for phase in [GameState.Phase.MOVEMENT,GameState.Phase.COMBAT,GameState.Phase.EXPLOITATION]:
		var start := s.all_log_lines.size()
		for i in 180:
			await process_frame
			if not app._formation_ai_ticking:
				break
		var actions: Array = s.all_log_lines.slice(start)
		var fights: Array = actions.filter(func(l):return " 战斗 E_Bot." in l)
		results.append(fights.size())
		check("test%d %d phase and stacks legal"%[n,phase],s.phase==phase and s.overstack_owner_picks("allied").is_empty())
		if phase==GameState.Phase.MOVEMENT:
			check("stage overruns before combat",fights.size()==(2 if n==6 else 1) and not s.is_alive("INS-0064"))
			check("enemy not forgotten after scouts advance",c.orders.has("xxx_corps") and "E_Bot.6.15" in c.task(ids[0]).line)
			if n==6:
				check("blocked road keeps main force close",ids.all(func(u):return s.hexes[s.unit_state[u].hex].col<12))
			else:
				check("covered road releases scouts",["E_Bot.13.15","E_Bot.23.14"].all(func(h):return s.attackers_for(h,"allied").size()>=2))
		elif phase==GameState.Phase.COMBAT:
			check("shared attackers retained for second fight",fights.any(func(l):return "6.15：" in l))
			check("attacks on both flanks",fights.size()>=(4 if n==6 else 6))
		else:
			check("exploit after fighting",ids.any(func(u):return s.is_on_map(u) and s.hexes[s.unit_state[u].hex].col>=21))
		s.end_phase()
		app._refresh()
	var oos := ids.filter(func(u):return s.is_on_map(u) and s.is_oos(u)).size()
	check("supply corridor survives",oos==0)
	print("test%d overruns %d, battles %d, Guards OOS %d"%[n,results[0],results[1],oos])
	if "--trace" in OS.get_cmdline_user_args():
		print(s.log_text(true).split("— 盟军：炮击")[-1])
	s.airdrop_mod = null
	s.bridges_mod = null
	for list in [app.air_pick_list,app.air_split_list]:
		if is_instance_valid(list) and list.get_parent()==null:
			list.free()
	app.queue_free()
	await process_frame


func _local_actions() -> void:
	var s := GameState.new()
	s.load_work("it-never-snows","5.12",1944)
	s.setup_auto_all()
	s.setup_active = false
	s.active_side = "allied"
	s.due_reinforcements.clear()
	s.reinforcement_hold_pending = false
	for turn in [2,3,4,5]:
		s.unit_state.clear()
		s.phase = GameState.Phase.MOVEMENT
		s.turn = turn
		var group := []
		if turn == 2:
			# 新到部队沿公路分格展开。前方哨兵限制行军，留下普通移动继续接敌。
			s.phase = GameState.Phase.ROAD_MARCH
			s._place_unit("INS-0230","E_Bot.12.15",false)
			group = ["INS-0486","INS-0487","INS-0488"]
			for u in group:
				s._place_unit(u,"E_Bot.1.13",false)
				s.unit_state[u].entry_turn = 2
		elif turn == 3:
			s._place_unit("INS-0014","E_Top.42.21",false)
			s.unit_state["INS-0014"].dg = true
			s._place_unit("INS-0507","E_Top.40.19",false)
			group = ["INS-0507"]
		elif turn == 4:
			for u in ["INS-0098","INS-0102"]:
				# 战报中防御合计 2.5。装甲连减损，两个连都处于断补与混乱。
				s._place_unit(u,"E_Top.49.18",u == "INS-0098")
				s.unit_state[u].dg = true
				s.unit_state[u].oos = true
			check("test7 stacked defense",is_equal_approx(s.defense_strength("E_Top.49.18"),2.5))
			group = ["INS-0506","INS-0502"]
			for u in group:
				s._place_unit(u,"E_Top.46.19",false)
		else:
			group = ["INS-0669"]
			s._place_unit("INS-0669","E_Top.60.30",false)
			s._place_unit("INS-0448","E_Top.58.30",false)
		s.invalidate_zoc()
		s.begin_phase()
		var ai := Commander.new()
		ai.setup(s,"allied","veteran")
		ai.brain.set_unit_scope(group)
		var c := Campaign.new()
		if turn < 5:
			c.install(s,c.parse(s,OBJECTIVE if turn==2 else "三十军扫清当面之敌"))
			ai.brain.staff_campaign = c
		else:
			check("attached armour starts locked",not s.profile.unit_may_attack(s,"INS-0669"))
		ai.begin_half_turn()
		for i in 10:
			c.refresh(s)
			if (turn<5 and c.orders.is_empty()) or not ai.step().get("acted",false):
				break
		if turn==2:
			var stops := {}
			for u in group:
				stops[s.unit_state[u].hex] = true
			check("fresh units use separate road march stops",stops.size()==3 and group.all(func(u):return s.unit_state[u].road_marched))
			s.end_phase()
			s.end_phase()
			check("march still permits normal movement",s.phase==GameState.Phase.MOVEMENT and group.all(func(u):return not s.unit_phase_done(u)))
		elif turn==3:
			check("suppressed ring defender attacked",ai.counts.overrun==1)
		elif turn==4:
			check("two-unit overrun of a stack",ai.counts.overrun==1 and s.overrun_units.size()==2)
		else:
			check("AI reaches own outside DZ, armour released",s.profile.unit_may_attack(s,"INS-0669"))
	s.airdrop_mod = null
	s.bridges_mod = null
