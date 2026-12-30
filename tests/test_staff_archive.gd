extends "res://tests/test_staff_auto.gd"
const Archive = preload("res://scripts/ai/staff_archive.gd")
const Goal = preload("res://scripts/ai/staff_goal.gd")
const RAW = "先用部队侦察维捷布斯克城外部队，然后空袭削弱，再用装甲单位突袭，务必在本回合打下维捷布斯克，别的方向也要拿装甲部队打突破，然后步兵去维持战线完整"
var archive := Archive.new()
var home


func _open(wid: String, sid: String, side: String, mode := "SOLO") -> void:
	await _mount_work(wid,sid,side,mode)
	dock.archive=archive
	s.phase=GameState.Phase.MOVEMENT
	s.dz_active=false
	s.begin_phase()
	s.invalidate_zoc()
	app._refresh()
	await _settle()
	dock.toggle()
	print(wid," save guard ",Archive.blocked(app)," / ",s.scenario.get("scenarioId")," ",s.active_side)


func _fingerprint(board: GameState) -> Array:
	return [board.unit_state.duplicate(true),board.control.duplicate(),board.turn,board.phase,board.active_side,
		board.bridges.duplicate(true),board.vp_ledger.duplicate(true),board.all_log_lines.duplicate(),board.rng.state,
		board.air_rng.state,board.ammo_rng.state,board.weather_rng.state,board.initiative_rng.state,board.overrun_units.duplicate()]


func _cleanup(wid: String, sid: String) -> void:
	for suffix in ["",".bak",".tmp"]:
		var path: String = archive.path_for(wid,sid)+suffix
		if path.get_file().begins_with("test-archive-") and FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)


func _roundtrip(wid: String, sid: String, side: String) -> void:
	await _open(wid,sid,side)
	dock.input.text="未批准的命令"
	var before := _fingerprint(s)
	var err := archive.save(app)
	check(wid+" save succeeds "+err,err=="")
	var result := archive.load_game(wid,sid)
	check(wid+" reload "+result.get("error",""),result.has("state"))
	if result.has("state"):
		check(wid+" board, log and five streams",before==_fingerprint(result.state))
		check(wid+" isolated and read-only",before==_fingerprint(s) and result.state!=s and not result.state.can_undo())
		check(wid+" no unapproved orders",result.goal==null and result.staff.missions.is_empty() and "未批准的命令" not in str(result.staff))
		result.state.airdrop_mod=null
		result.state.bridges_mod=null
	if wid=="fallschirmjaeger":
		for kind in ["phase","turn"]:
			check("start "+kind,app._start_staff_auto(kind))
			var window:=Archive.capture(app)
			check("scope preserved "+kind,Archive.blocked(app)=="" and window.staff.scope==kind)
			app._stop_staff_auto(false)
	if wid=="rostov-41":
		var data := Archive.capture(app)
		check("wrong scenario",Archive.restore(data,wid,"2.4").has("error"))
		check("wrong work",Archive.restore(data,"fallschirmjaeger",sid).has("error"))
		for k in ["manifest","version","side"]:
			var altered:=data.duplicate()
			altered[k]="wrong"
			check("reject "+k,Archive.restore(altered,wid,sid).has("error"))
		s.retreat_loss_pending.append({})
		check("no save in unresolved retreat",archive.save(app)!="")
		s.retreat_loss_pending.clear()
		check("save again",archive.save(app)=="")
		s.log_event("第三次存档")
		check("rotate previous backup",archive.save(app)=="")
		var file := FileAccess.open(archive.path_for(wid,sid),FileAccess.WRITE)
		file.store_string("broken")
		file.close()
		var backup := archive.load_game(wid,sid)
		check("corrupt slot falls back",backup.backup and backup.has("state") and before==_fingerprint(backup.state))
	_cleanup(wid,sid)


func _reopen(wid: String, sid: String) -> bool:
	if app!=null:
		app.queue_free()
		await _settle()
	home=load("res://home.tscn").instantiate()
	root.add_child(home)
	await _settle()
	home.archive=archive
	home.work_id=wid
	home.selected_scenario=sid
	home._continue_archive()
	await _settle(5)
	app=home.get_node_or_null("Main")
	check("home launches saved "+wid,app!=null)
	if app==null:
		return false
	s=app.state
	dock=app.staff_dock
	app.staff_auto_delay=0
	dock.archive=archive
	return true


func _afb() -> void:
	var wid:="autumn-for-barbarossa"
	await _open(wid,"5.0","axis","PVE")
	dock._shortcut(RAW)
	await dock._preview()
	var selected: Dictionary=dock._plans[0].course
	dock._approve_goal()
	for i in 90:
		if app._staff_goal==null or app._staff_goal.mission.cursor==1:
			break
		await process_frame
	check("exactly one relief move executed",app._staff_goal!=null and app._staff_goal.mission.cursor==1)
	if app._staff_goal==null:
		return
	var goal: Goal=app._staff_goal
	var before:=_fingerprint(s)
	print("save during goal ",Archive.blocked(app))
	dock._save_button.pressed.emit()
	check("real save button",archive.exists(wid,"5.0"))
	app._stop_staff_auto(false)
	if not await _reopen(wid,"5.0"):
		return
	check("restored PVE on hold",app.game_mode=="PVE" and not app._staff_auto_running and dock._resume_button.is_visible_in_tree() and before==_fingerprint(s))
	var restored: Goal=dock._recovery.goal
	check("deadline and progress preserved",restored.expires==goal.expires and restored.mission.cursor==1 and restored.mission.attempts==goal.mission.attempts and restored.mission.course.board==s.get_instance_id())
	check("loaded without artificial entry choice",not app.entry_pick_open and app._can_start_staff_goal())
	dock._resume_button.pressed.emit()
	for i in 12:
		if not app._staff_auto_running or restored.mission.cursor==2:
			break
		await process_frame
	print("result ",restored.mission.cursor," blocked ",restored.mission.blocked," ",dock.response.text," last ",s.all_log_lines.slice(-6))
	check("next move proceeds",restored.mission.cursor==2 and s.unit_state[selected.rows[1].uid].hex==selected.rows[1].to)
	check("approved order not replayed",s.all_log_lines.filter(func(l):return "参谋受令" in l).size()==1 and s.all_log_lines.filter(func(l):return "参谋部署" in l).size()==2)
	check("no repeated air or scout",s.all_log_lines.filter(func(l):return "参谋侦察" in l or "空袭" in l)==before[7].filter(func(l):return "参谋侦察" in l or "空袭" in l))
	dock._pause_goal()
	check("pause can be archived",dock._paused!=null and archive.save(app)=="")
	home.queue_free()
	await _settle()
	app=null
	if not await _reopen(wid,"5.0"):
		return
	check("pause remains visible",dock._revise_button.visible and "暂停改令" in dock._moves.text)
	dock._resume_archive(true)
	dock._shortcut("主力继续，留一部护路")
	check("amendment keeps deadline without activation",not app._staff_auto_running and not dock._plans.is_empty() and dock._plans[0].get("expires",-2)==goal.expires)
	home.queue_free()
	await _settle()
	app=null
	_cleanup(wid,"5.0")


func _ins() -> void:
	var wid:="it-never-snows"
	await _open(wid,"5.12","allied")
	var cmd: Dictionary=app.campaign.parse(s,"三十军向埃因霍温推进，下一战斗阶段101师夺取松镇桥")
	check("standing + scheduled approved "+cmd.get("error",""),cmd.has("directives") and app.campaign.install(s,cmd))
	app._sync_commands()
	var orders: Dictionary=app.campaign.orders.duplicate(true)
	var later: Dictionary=app.campaign.pending.duplicate(true)
	var before:=_fingerprint(s)
	check("standing commands saved",archive.save(app)=="")
	if not await _reopen(wid,"5.12"):
		return
	check("review does not activate pending",not app.campaign.has_commands() and before==_fingerprint(s) and "预约" in dock._moves.text)
	dock._resume_archive()
	check("standing orders and scheduled phase preserved",app.campaign.pending==later and app.campaign.orders==orders and not later.is_empty())
	s.phase=GameState.Phase.COMBAT
	app._sync_commands()
	app._sync_commands()
	check("scheduled phase activates once",app.campaign.pending.is_empty() and s.all_log_lines.filter(func(l):return "参谋执行预约" in l).size()==1)
	home.queue_free()
	await _settle()
	app=null
	if not await _reopen(wid,"5.12"):
		return
	dock.close()
	await _settle(5)
	check("decline leaves player in charge",not app.campaign.has_commands() and not app._staff_auto_running and app._formation_ai.is_empty() and before==_fingerprint(s))
	home.queue_free()
	await _settle()
	app=null
	_cleanup(wid,"5.12")


func _run() -> void:
	create_timer(170).timeout.connect(func():quit(2))
	archive.prefix=ProjectSettings.globalize_path("res://_工作文件/test-archive-%d-"%OS.get_process_id())
	await _roundtrip("rostov-41","2.1","axis")
	await _roundtrip("fallschirmjaeger","5.1","axis")
	await _afb()
	await _ins()
	print("Archive failures ",fails)
	quit(1 if fails else 0)
