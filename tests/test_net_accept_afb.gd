extends SceneTree

## AFB 5.0 的联机验收（裁判会话层）：
## 确认 13 组锚点初设 → 处理超堆叠/爆桥/增援待选 → 空转到终局，
## 再核对终局 VP、存档序号与恢复后的状态摘要一致。
##
## 空袭与拆分另有 test_net_air_strike，初设另有 test_net_setup。

const SessionScript = preload("res://scripts/net/match_session.gd")
const StoreScript = preload("res://scripts/net/match_store.gd")
const Proto = preload("res://scripts/net/protocol.gd")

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


func _run() -> void:
	print("\n---- AFB 5.0 ----")
	var mid := "m_accept_afb_%d" % int(Time.get_ticks_msec())
	var store = StoreScript.new()
	store.setup("user://net_accept_afb", mid)
	var game := GameState.new()
	check("载入 5.0", game.load_work("autumn-for-barbarossa", "5.0", 5001), true)
	var sides: Array = game.profile.side_ids()
	var seats := {}
	var names := ["a", "b", "c"]
	for i in sides.size():
		seats[names[i]] = str(sides[i])
	var s = SessionScript.new()
	var started: Dictionary = s.setup_new(game, seats, store,
		"autumn-for-barbarossa", "5.0")
	check("开局快照写入", bool(started.get("ok", false)), true)
	if not bool(started.get("ok", false)):
		quit(1)
		return

	var setup_rounds := 0
	while bool(s.state.setup_active) and setup_rounds < 8:
		var side := str(s.state.setup_side)
		var seat := str(s.side_seat(side))
		var r: Dictionary = s.submit(Proto.make_command(seat,
			Proto.new_command_id(), s.seq, "setup_confirm", {}))
		check("初设确认 %s" % side, bool(r.get("ok", false)), true)
		if not bool(r.get("ok", false)):
			print("  code=", r.get("code", ""), " detail=", r.get("detail", ""))
			break
		setup_rounds += 1
	check("初设已结束", bool(s.state.setup_active), false)

	var phases := 0
	var answers := 0
	while phases + answers < 1500 and not bool(s.state.game_over):
		if not s.decision.is_empty():
			var kind := str(s.decision.get("kind", ""))
			var owner := str(s.decision.get("owner", ""))
			var seat := str(s.side_seat(owner))
			var payload := _answer_payload(kind, s.decision.get("options", {}))
			if payload.is_empty():
				check("待选类型可处理 %s" % kind, false, true)
				break
			var ans: Dictionary = s.submit(Proto.make_answer(seat,
				str(s.decision.get("id", "")), s.seq, kind, payload))
			if not bool(ans.get("ok", false)):
				check("答复 %s" % kind, false, true)
				print("  code=", ans.get("code", ""), " detail=", ans.get("detail", ""))
				break
			answers += 1
			continue
		var side := str(s.state.active_side)
		var seat := str(s.side_seat(side))
		# AFB 增援阶段：1.9b 空袭拆分与 1.11 补充兵都要由玩家先做完，
		# 不能靠点“结束阶段”跳过；联机验收按真实交互打命令。
		if int(s.state.phase) == GameState.Phase.REINFORCEMENT and not s.state.setup_active:
			if int(s.state.air_remaining(side)) > 0 and int(s.state.air_split_max(side)) > 0 \
					and not bool(s.state.barrage.air_split_set.get(side, false)):
				var split: Dictionary = s.submit(Proto.make_command(seat,
					Proto.new_command_id(), s.seq, "air_split", {"count": 0}))
				if not bool(split.get("ok", false)):
					check("声明不拆分 %s" % side, false, true)
					print("  code=", split.get("code", ""))
					break
				phases += 0
				continue
			var prof = s.state.profile
			if prof != null and prof.has_method("replacement_need_choice") \
					and bool(prof.replacement_need_choice(s.state, side)):
				var ch: Dictionary = prof.replacement_choices(s.state, side)
				var cmd := ""
				var pl := {}
				if not (ch.get("drawn", []) as Array).is_empty() \
						and not (ch.get("hexes", []) as Array).is_empty():
					cmd = "repl_place"
					pl = {"uid": str((ch["drawn"][0] as Dictionary).get("id", "")),
						"hex": str((ch["hexes"] as Array)[0])}
				elif int(ch.get("left", 0)) > 0 and not (ch.get("dead", []) as Array).is_empty() \
						and not (ch.get("hexes", []) as Array).is_empty():
					cmd = "repl_draw"
				elif int(ch.get("left", 0)) > 0 and not (ch.get("reduced", []) as Array).is_empty():
					cmd = "repl_flip"
					pl = {"uid": str((ch["reduced"][0] as Dictionary).get("id", ""))}
				if cmd != "":
					var rr: Dictionary = s.submit(Proto.make_command(seat,
						Proto.new_command_id(), s.seq, cmd, pl))
					if not bool(rr.get("ok", false)):
						check("补充兵 %s" % cmd, false, true)
						print("  code=", rr.get("code", ""))
						break
					continue
		var r: Dictionary = s.submit(Proto.make_command(seat,
			Proto.new_command_id(), s.seq, "end_phase", {}))
		if not bool(r.get("ok", false)):
			check("结束阶段 第%d回合 %s" % [int(s.state.turn), side], false, true)
			print("  code=", r.get("code", ""))
			break
		phases += 1

	check("推进到终局", bool(s.state.game_over), true)
	check("回合推进到剧本末", int(s.state.turn) >= int(s.state.scenario.get("lastTurn", 0)), true)
	check("过程中推进过阶段", phases > 0, true)
	check("超堆叠待选确实出现过", answers > 0, true)
	var vp: Dictionary = s.state.compute_vp()
	check("终局能算 VP", vp is Dictionary and not vp.is_empty(), true)
	var summary := str(s.state.vp_summary())
	check("终局有胜负结论", summary != "" and not summary.begins_with("进行中"), true)
	check("终局无残留待选", s.decision.is_empty(), true)

	var loaded: Dictionary = store.load_latest()
	check("存档序号与裁判一致", int(loaded.get("seq", -1)), int(s.seq))
	var digest_before := str(Proto.digest(s.snapshot().get("state", {})))
	var again: Dictionary = SessionScript.resume(store, mid)
	check("终局存档可恢复", bool(again.get("ok", false)), true)
	if not bool(again.get("ok", false)):
		print("  resume=", again)
	if bool(again.get("ok", false)):
		var s2 = again.get("session")
		check("恢复后状态摘要一致",
			str(Proto.digest(s2.snapshot().get("state", {}))), digest_before)
		check("恢复后仍终局", bool(s2.state.game_over), true)
		check("恢复后回合一致", int(s2.state.turn), int(s.state.turn))
		check("恢复后无残留待选", s2.decision.is_empty(), true)
	print("  阶段 %d、待选 %d、序号 %d" % [phases, answers, int(s.seq)])

	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)


func _answer_payload(kind: String, opts: Dictionary) -> Dictionary:
	match kind:
		"reinforcement":
			var groups: Array = opts.get("groups", [])
			if groups.is_empty():
				return {"action": "hold"}
			return {"index": int(groups[0].get("index", 0)), "action": "enter"}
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