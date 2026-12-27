extends SceneTree

## 采用 test6 开局的空降部署，验证抽调阻援分队及其移动。
const Campaign = preload("res://scripts/ai/staff_campaign.gd")
const Commander = preload("res://scripts/ai/ai_commander.gd")
var fails := 0


func _init() -> void:
	call_deferred("_run")


func check(label: String, ok: bool) -> void:
	print("PASS  " if ok else "FAIL  ",label)
	if not ok:
		fails += 1


func _run() -> void:
	await _replay()
	quit(int(fails>0))

func _replay() -> void:
	var app = load("res://main.tscn").instantiate()
	app.work_id = "it-never-snows"
	app.scenario_id = "5.12"
	app.game_mode = "PVE"
	app.player_side = "allied"
	app.ai_side = "german"
	app.game_seed = -3801301117573338305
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
	s.end_phase()
	var c: Campaign = app.campaign
	var dock = app.staff_dock
	app._refresh()
	dock.toggle()
	var request := "101师抽调一部兵力迟滞德军增援"
	var posts := c.followup(s,request)
	check("interdict local options",not posts.is_empty() and posts[0].has("post_base"))
	if not posts.is_empty() and posts[0].has("post_base"):
		var candidate: Dictionary = posts[0].directives["101abn"].post
		check("interdict approval required",c.orders.is_empty() and s.reachable(candidate.uid).has(candidate.point))
		dock._shortcut(request)
		check("interdict shows detachment",dock._confirm.text=="批准阻援" and candidate.point in dock._moves.text and s.unit_name(candidate.uid) in dock._moves.text)
		dock._locate()
		check("interdict preview route",app.board.victory_focus==candidate.point and app.board.victory_route.back()==candidate.point)
		var standby := Campaign.new()
		standby.install(s,standby.parse(s,"101师夺取松镇桥"))
		standby.refresh(s)
		check("interdict stale proposal rejected",not standby.install(s,posts[0]))
		var extra := standby.followup(s,"抽调一部兵力迟滞德军增援")
		check("interdict main objective retained",extra[0].has("post_base") and extra[0].directives["101abn"].tasks[0].code=="son")
		if extra[0].has("post_base"):
			standby.install(s,extra[0])
			standby.refresh(s)
			check("interdict only one assigned",standby.groups["101abn"].filter(func(u):return standby.task(u).get("sector","")=="interdict").size()==1)
		var before := s.unit_state.duplicate(true)
		dock._confirm.pressed.emit()
		check("interdict scope",app._formation_ai.allied["101abn"].unit_ids==[candidate.uid])
		var acted: bool = app._formation_ai_step("allied","101abn")
		app._sync_commands()
		check("interdict reaches assigned post",acted and s.unit_state[candidate.uid].hex==candidate.point)
		check("interdict main body untouched",before.keys().all(func(u):return u==candidate.uid or before[u].hex==s.unit_state[u].hex))
		check("interdict respects stacking",s.overstack_owner_picks("allied").is_empty())
		s.turn+=1
		app._sync_commands()
		check("interdict returns command",not app._formation_ai_assigned("allied","101abn"))
		standby.refresh(s)
		check("interdict restores original order",standby.orders["101abn"].size()==1 and standby.orders["101abn"][0].tasks.size()==1)
		s.phase = GameState.Phase.COMBAT
		check("interdict no illegal phase",c.followup(s,request)[0].has("error"))
	s.airdrop_mod=null
	s.bridges_mod=null
	app.queue_free()
	await process_frame
