extends SceneTree

## INS 4.0：末次盟军补给检查与游戏结束之间，德军仍有一个玩家回合。
const Session = preload("res://scripts/net/match_session.gd")
const Mirror = preload("res://scripts/net/view_mirror.gd")
const PARA := "INS-0622"
const BLOCKER := "INS-0098"
const ARNHEM := "A.49.6"
var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	for sid in ["5.1", "5.2", "5.3", "5.4"]:
		var s := GameState.new()
		if not s.load_work("it-never-snows", sid, 1944):
			check(sid + " 载入", false, true)
			continue
		# 只保留城内伞兵及已赶到的 XXX 工兵，排除初设阻击、待炸桥和增援。
		s.unit_state.clear()
		s.bridges.clear()
		s.engineer_works.clear()
		s.invalidate_bridge_index()
		s.setup_active = false
		s.dz_active = false
		s.reinforcement_hold_pending = false
		s.due_reinforcements.clear()
		s.pending_reinforcements.clear()
		s.active_side = "allied"
		s.first_side = "allied"
		s.turn = int(s.scenario["lastTurn"]) - 1
		s._place_unit(PARA, ARNHEM, false)
		s._place_unit("INS-0470", ARNHEM, false)
		s.phase = GameState.Phase.MOVEMENT
		s.begin_phase()
		s.phase = GameState.Phase.SUPPLY
		s.begin_phase()
		check(sid + " 末回合前通补只算进度", s.compute_vp()["vp"], 1)
		s.turn += 1
		s.phase = GameState.Phase.EXPLOITATION
		s.begin_phase()
		var before := s._capture_state()
		for supplied in [false, true]:
			s._restore_state(before)
			_play_last_turn(s, sid, supplied)
		if sid == "5.4":
			s._restore_state(before)
			_check_missing_airborne(s)
	print("INS CAMPAIGN VICTORY fails=", fails)
	quit(0 if fails == 0 else 1)


func _set_route(s: GameState, open: bool) -> void:
	if open:
		s.unit_state.erase(BLOCKER)
	else:
		s._place_unit(BLOCKER, "E_Bot.1.13", false)
	s.invalidate_zoc()


func _play_last_turn(s: GameState, sid: String, supplied: bool) -> void:
	var label := sid + (" 先通后断" if supplied else " 先断后通")
	var session := Session.new()
	_set_route(s, supplied)
	check(label + " 进击阶段实时预览", s.compute_vp()["vp"], int(supplied))
	s.end_phase()
	check(label + " 到达盟军补给阶段", s.phase, GameState.Phase.SUPPLY)
	check(label + " 城内伞兵的实际补给", s.is_oos(PARA), not supplied)
	check(label + " 不提前结束", s.game_over, false)
	check(label + " 不提前宣胜", s.compute_vp()["allied_win"], false)
	check(label + " 不提前判德军胜", s.compute_vp()["german_win"], false)
	if sid == "5.4":
		check(label + " 可撤回进击阶段", s.undo(), true)
		_set_route(s, not supplied)
		check(label + " 撤回后恢复实时判定", s.compute_vp()["vp"], int(not supplied))
		_set_route(s, supplied)
		s.end_phase()
	s.end_phase()
	s.end_phase()
	check(label + " 德军仍正常行动", s.active_side, "german")
	_set_route(s, not supplied)
	check(label + " 补给线已经反转", s.profile._xxx_trace_to(s, ARNHEM), not supplied)
	check(label + " 德军行动中仍用记录的分数", s.compute_vp()["vp"], int(supplied))
	if sid == "5.4":
		check(label + " 裁判会话", session.setup_new(s, {"a": "allied", "b": "german"})["ok"], true)
		var snap: Dictionary = JSON.parse_string(JSON.stringify(session.snapshot()))
		s.vp_ledger.clear()
		s.profile._linked_divisions.clear()
		session._restore(snap)
		check(label + " 读档保留空降师会师状态", s.profile._linked_divisions.has(s.unit_def(PARA)["division"]), true)
	for i in s.phase_sequence("german").size():
		if s.game_over:
			break
		s.end_phase()
	check(label + " 正常终局", s.game_over, true)
	var vp := s.compute_vp()
	check(label + " 终局分数", vp["vp"], int(supplied))
	check(label + " 终局保持补给记录", vp.get("arnhem_supplied"), supplied)
	check(label + " 盟军胜负", vp["allied_win"], supplied)
	check(label + " 德军胜负", vp.get("german_win"), not supplied)
	check(label + " 终局摘要", s.vp_summary().contains("盟军胜利" if supplied else "德军胜利"), true)
	if sid == "5.4":
		var guest := GameState.new()
		guest.load_work("it-never-snows", sid, 1944)
		check(label + " 客机镜像", Mirror.apply(guest, session.view_for("b")), true)
		check(label + " 客机保留空降师会师状态", guest.profile._linked_divisions.has(s.unit_def(PARA)["division"]), true)
		check(label + " 客机和裁判一致", guest.vp_summary(), s.vp_summary())


func _check_missing_airborne(s: GameState) -> void:
	s.unit_state.erase(PARA)
	s.invalidate_zoc()
	s.end_phase()
	check("只有 XXX 工兵时补给线仍通到阿纳姆", s.profile._xxx_trace_to(s, ARNHEM), true)
	check("城内缺少空降单位不得分", s.compute_vp()["vp"], 0)
	s._place_unit(PARA, ARNHEM, false)
	s.invalidate_zoc()
	s.begin_phase()
	check("重入补给阶段不会覆盖原记录", s.compute_vp()["vp"], 0)
	check("判定原因保留空降单位缺席的事实", str(s.compute_vp()["details"][0]).contains("无盟军空降单位"), true)

	var legacy := s._capture_state()
	legacy["vp_ledger"] = {}
	legacy["game_over"] = true
	s._restore_state(legacy)
	var vp := s.compute_vp()
	check("旧档缺少记录时需要人工核对", vp.get("provisional"), true)
	check("旧档不从当前通补推定盟军胜", vp["allied_win"], false)
	check("旧档不直接判德军胜", vp["german_win"], false)
	check("旧档摘要说明缺少记录", s.vp_summary().contains("缺少最后一个盟军补给阶段的记录"), true)
