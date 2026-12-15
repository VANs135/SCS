extends SceneTree

## INS 5.1 / 5.2 / 5.3 / 5.8 联机验收（裁判会话层）：
## 先处理各自不同的开局门禁（5.1 自由 DZ/LZ 放置、5.2/5.3 波兰旅历史二选一、
## 5.8 无 DZ 直接确认初设），再推进完整回合，核对增援/场外盒、VP、
## 中途与终局存档恢复摘要。

const SessionScript = preload("res://scripts/net/match_session.gd")
const StoreScript = preload("res://scripts/net/match_store.gd")
const Proto = preload("res://scripts/net/protocol.gd")

const WORK := "it-never-snows"

var pass_n := 0
var fail_n := 0


func _init() -> void:
	call_deferred("_run")


func check(label: String, got, want) -> void:
	if got == want:
		pass_n += 1
		print("PASS  ", label)
	else:
		fail_n += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _cmd(s, seat: String, kind: String, payload: Dictionary) -> Dictionary:
	return s.submit(Proto.make_command(seat, Proto.new_command_id(), s.seq, kind, payload))


func _run() -> void:
	for cfg in [
		{"id": "5.1", "seed": 5101, "last": 17, "dz": "free"},
		{"id": "5.2", "seed": 5201, "last": 17, "dz": "pol_alt"},
		{"id": "5.3", "seed": 5301, "last": 17, "dz": "pol_alt"},
		{"id": "5.8", "seed": 5801, "last": 17, "dz": "none"},
	]:
		var ok := await _accept(str(cfg["id"]), int(cfg["seed"]), int(cfg["last"]), str(cfg["dz"]))
		if not ok:
			check("INS %s 验收流程走完" % str(cfg["id"]), false, true)
	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)


func _accept(sid: String, seed_value: int, last_turn: int, dz_kind: String) -> bool:
	print("\n=== INS %s ===" % sid)
	var mid := "m_accept_ins_%s_%d" % [sid, int(Time.get_ticks_msec())]
	var game := GameState.new()
	check("%s 载入" % sid, game.load_work(WORK, sid, seed_value), true)
	if dz_kind == "free":
		check("5.1 自由放置窗口", game.dz_active and str(game.dz_mode) == "planned", true)
		check("5.1 有 12 枚 DZ/LZ", game.dz_markers.size(), 12)
	elif dz_kind == "pol_alt":
		check("%s 历史方案波兰旅二选一" % sid,
			game.dz_active and str(game.dz_mode) == "historical" \
				and str(game.dz_alt_marker) == "POL" \
				and (game.dz_alt_options as Array).size() == 2, true)
	else:
		check("5.8 无 DZ 窗口", bool(game.dz_active), false)
		check("5.8 初设为盟军", bool(game.setup_active) and str(game.setup_side) == "allied", true)

	var s = SessionScript.new()
	# 5.2/5.3 单位多、回合长；逐条命令落盘会把验收拖到几十分钟，
	# 这里主循环不挂盘，中途/终局各写一次检查点验收恢复链路。
	var started: Dictionary = s.setup_new(game, {"a": "allied", "b": "german"}, null, WORK, sid)
	check("%s 开局快照写入" % sid, bool(started.get("ok", false)), true)
	if not bool(started.get("ok", false)):
		return false

	# 开局门禁：DZ/LZ 放置或历史二选一，然后确认初设。
	var dz_actions := 0
	if dz_kind == "free":
		# 5.1 的按历史格铺满会同时落下 101 师相邻的历史标记（原文历史细节），
		# 逐枚手放受 2.1b 相邻限制；这里验验收流程用“按历史格铺满”按钮同款命令。
		var all_hist: Dictionary = _cmd(s, "a", "air_dz_historical", {})
		check("5.1 按历史格铺满", bool(all_hist.get("ok", false)), true)
		if not bool(all_hist.get("ok", false)):
			print("  code=", all_hist.get("code", ""), " detail=", all_hist.get("detail", ""))
			return false
		check("5.1 全部标记落格", int(s.state.dz_placed_count()), int(s.state.dz_markers.size()))
		dz_actions += int(s.state.dz_placed_count())
		var c: Dictionary = _cmd(s, "a", "air_dz_confirm", {})
		check("5.1 放完后确认", bool(c.get("ok", false)), true)
		check("5.1 确认后离开放置步", bool(s.state.dz_active), false)
	elif dz_kind == "pol_alt":
		var alt_hx := str((s.state.dz_alt_options as Array)[1])
		var a: Dictionary = _cmd(s, "a", "air_dz_place", {"marker": "POL", "hex": alt_hx})
		check("%s 波兰旅选历史格" % sid, bool(a.get("ok", false)), true)
		check("%s 选完离开放置步" % sid, bool(s.state.dz_active), false)
		check("%s 波兰旅落到所选格" % sid,
			str(s.state.dz_marker("POL").get("hex", "")), alt_hx)
		dz_actions += 1

	# 双方初设确认（初设组已落在印刷锚格，只需确认）。
	var setup_confirms := 0
	var guard := 0
	while s.state.setup_active and guard < 4:
		var setup_side := str(s.state.setup_side)
		var setup_seat := str(s.side_seat(setup_side))
		var cr: Dictionary = _cmd(s, setup_seat, "setup_confirm", {})
		check("%s 确认 %s 初设" % [sid, setup_side], bool(cr.get("ok", false)), true)
		if not bool(cr.get("ok", false)):
			print("  code=", cr.get("code", ""), " detail=", cr.get("detail", ""))
			return false
		setup_confirms += 1
		guard += 1
	check("%s 离开初设" % sid, bool(s.state.setup_active), false)

	var phases := 0
	var answers := 0
	var mid_resume_done := false
	while phases + answers < 1600 and not bool(s.state.game_over):
		if not s.decision.is_empty():
			if not _answer_decision(s):
				return false
			answers += 1
			continue
		var side := str(s.state.active_side)
		var seat := str(s.side_seat(side))
		var r: Dictionary = _cmd(s, seat, "end_phase", {})
		if not bool(r.get("ok", false)):
			check("%s 结束阶段 第%d回合 %s" % [sid, int(s.state.turn), side], false, true)
			print("  code=", r.get("code", ""), " detail=", r.get("detail", ""))
			return false
		phases += 1

		if not mid_resume_done and int(s.state.turn) >= 2:
			var store_mid = _fresh_store("mid", sid, mid)
			store_mid.write_checkpoint(int(s.seq), s.snapshot())
			var again_mid: Dictionary = SessionScript.resume(store_mid, mid)
			check("%s 中途存档可恢复" % sid, bool(again_mid.get("ok", false)), true)
			if bool(again_mid.get("ok", false)):
				var s_mid = again_mid.get("session")
				check("%s 中途恢复状态一致" % sid,
					str(Proto.digest(s_mid.snapshot().get("state", {}))),
					str(Proto.digest(s.snapshot().get("state", {}))))
				mid_resume_done = true

	check("%s 推进到终局" % sid, bool(s.state.game_over), true)
	check("%s 回合推进到剧本末" % sid, int(s.state.turn) >= last_turn, true)
	check("%s 过程中有阶段推进" % sid, phases > 0, true)
	check("%s 终局无残留待选" % sid, s.decision.is_empty(), true)
	var vp: Dictionary = s.state.compute_vp()
	check("%s 终局能算 VP" % sid, vp is Dictionary and not vp.is_empty(), true)
	check("%s 终局有胜负结论" % sid, not str(s.state.vp_summary()).begins_with("进行中"), true)

	var store_end = _fresh_store("end", sid, mid)
	store_end.write_checkpoint(int(s.seq), s.snapshot())
	var loaded: Dictionary = store_end.load_latest()
	check("%s 存档序号与裁判一致" % sid, int(loaded.get("seq", -1)), int(s.seq))
	var digest_before := str(Proto.digest(s.snapshot().get("state", {})))
	var again: Dictionary = SessionScript.resume(store_end, mid)
	check("%s 终局存档可恢复" % sid, bool(again.get("ok", false)), true)
	if bool(again.get("ok", false)):
		var s2 = again.get("session")
		check("%s 恢复后状态摘要一致" % sid,
			str(Proto.digest(s2.snapshot().get("state", {}))), digest_before)
		check("%s 恢复后仍终局" % sid, bool(s2.state.game_over), true)
		check("%s 恢复后回合一致" % sid, int(s2.state.turn), int(s.state.turn))
		check("%s 恢复后无残留待选" % sid, s2.decision.is_empty(), true)
	print("  阶段 %d、待选 %d、DZ 动作 %d、初设确认 %d、序号 %d" % [
		phases, answers, dz_actions, setup_confirms, int(s.seq)])
	return int(s.state.turn) >= last_turn and bool(s.state.game_over)


func _fresh_store(tag: String, sid: String, mid: String):
	var store = StoreScript.new()
	store.setup("user://net_accept_ins_%s_%s_%d" % [sid, tag, int(Time.get_ticks_msec())], mid)
	return store


func _answer_decision(s) -> bool:
	var kind := str(s.decision.get("kind", ""))
	var owner := str(s.decision.get("owner", ""))
	var seat := str(s.side_seat(owner))
	var payload := _decision_payload(kind, s.decision.get("options", {}))
	if payload.is_empty():
		check("待选类型可处理 %s" % kind, false, true)
		return false
	var ans: Dictionary = s.submit(Proto.make_answer(seat, str(s.decision.get("id", "")),
		s.seq, kind, payload))
	check("答复 %s" % kind, bool(ans.get("ok", false)), true)
	if not bool(ans.get("ok", false)):
		print("  code=", ans.get("code", ""), " detail=", ans.get("detail", ""))
	return bool(ans.get("ok", false))


func _decision_payload(kind: String, opts: Dictionary) -> Dictionary:
	match kind:
		"reinforcement":
			var groups: Array = opts.get("groups", [])
			if groups.is_empty():
				return {"action": "hold"}
			return {"index": int((groups[0] as Dictionary).get("index", 0)), "action": "enter"}
		"overstack":
			var picked: Array = []
			var excess := int(opts.get("excess", 0))
			for u in (opts.get("units", []) as Array):
				if picked.size() >= excess:
					break
				picked.append(str((u as Dictionary).get("uid", "")))
			return {"units": picked}
		"bridge":
			return {"blow": false}
	return {}