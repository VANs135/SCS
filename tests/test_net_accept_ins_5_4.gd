extends SceneTree

## INS 5.4 联机验收（裁判会话层）：
## 从历史空投阶段开始，由盟军席逐枚 air_drop / 滑翔机 air_adjust，
## 之后推进完整 12 回合，处理增援、超堆叠、爆桥等通用待选；
## 最后核对 VP、存档序号与中途/终局恢复摘要。

const SessionScript = preload("res://scripts/net/match_session.gd")
const StoreScript = preload("res://scripts/net/match_store.gd")
const Proto = preload("res://scripts/net/protocol.gd")

const WORK := "it-never-snows"
const SCEN := "5.4"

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
	var mid := "m_accept_ins_5_4_%d" % int(Time.get_ticks_msec())
	var store = StoreScript.new()
	store.setup("user://net_accept_ins_5_4", mid)
	var game := GameState.new()
	check("载入 INS 5.4", game.load_work(WORK, SCEN, 5401), true)
	check("5.4 无空投点", game.air_no_points, true)
	check("5.4 历史 DZ 三处", game.dz_markers.size(), 3)

	var s = SessionScript.new()
	var started: Dictionary = s.setup_new(game, {"a": "allied", "b": "german"}, store, WORK, SCEN)
	check("开局快照写入", bool(started.get("ok", false)), true)
	if not bool(started.get("ok", false)):
		quit(1)
		return

	var phases := 0
	var drops := 0
	var adjusts := 0
	var answers := 0
	var mid_resume_done := false
	while phases + answers + drops + adjusts < 1200 and not bool(s.state.game_over):
		if not s.decision.is_empty():
			if not _answer_decision(s):
				break
			answers += 1
			continue
		if int(s.state.phase) == GameState.Phase.AIR_DROP:
			var pend: Dictionary = s.state.airdrop_pending()
			if not pend.is_empty():
				var options: Array = pend.get("options", [])
				if options.is_empty():
					check("滑翔机待选有落点", false, true)
					break
				var hx := str(options[0])
				var adj: Dictionary = s.submit(Proto.make_command("a",
					Proto.new_command_id(), s.seq, "air_adjust", {"hex": hx}))
				check("滑翔机修正被接受", bool(adj.get("ok", false)), true)
				if not bool(adj.get("ok", false)):
					print("  code=", adj.get("code", ""), " detail=", adj.get("detail", ""))
					break
				adjusts += 1
				continue
			var roster: Array = s.state.airdrop_roster()
			if not roster.is_empty():
				var uid := _roster_uid(roster[0])
				var drop: Dictionary = s.submit(Proto.make_command("a",
					Proto.new_command_id(), s.seq, "air_drop", {"uid": uid}))
				check("盟军投送被接受", bool(drop.get("ok", false)), true)
				if not bool(drop.get("ok", false)):
					print("  code=", drop.get("code", ""), " detail=", drop.get("detail", ""))
					break
				drops += 1
				continue

		var side := str(s.state.active_side)
		var seat := str(s.side_seat(side))
		var r: Dictionary = s.submit(Proto.make_command(seat,
			Proto.new_command_id(), s.seq, "end_phase", {}))
		if not bool(r.get("ok", false)):
			check("结束阶段 第%d回合 %s" % [int(s.state.turn), side], false, true)
			print("  code=", r.get("code", ""), " detail=", r.get("detail", ""))
			break
		phases += 1

		if not mid_resume_done and int(s.state.turn) >= 2:
			var again_mid: Dictionary = SessionScript.resume(store, mid)
			check("中途存档可恢复", bool(again_mid.get("ok", false)), true)
			if bool(again_mid.get("ok", false)):
				var s_mid = again_mid.get("session")
				check("中途恢复状态一致",
					str(Proto.digest(s_mid.snapshot().get("state", {}))),
					str(Proto.digest(s.snapshot().get("state", {}))))
				mid_resume_done = true

	check("推进到终局", bool(s.state.game_over), true)
	check("回合推进到剧本末", int(s.state.turn) >= 12, true)
	check("过程中有阶段推进", phases > 0, true)
	check("过程中有盟军投送", drops > 0, true)
	check("过程中有空降待选", adjusts > 0, true)
	check("终局无残留待选", s.decision.is_empty(), true)
	var vp: Dictionary = s.state.compute_vp()
	check("终局能算 VP", vp is Dictionary and not vp.is_empty(), true)
	check("终局有胜负结论", not str(s.state.vp_summary()).begins_with("进行中"), true)

	var loaded: Dictionary = store.load_latest()
	check("存档序号与裁判一致", int(loaded.get("seq", -1)), int(s.seq))
	var digest_before := str(Proto.digest(s.snapshot().get("state", {})))
	var again: Dictionary = SessionScript.resume(store, mid)
	check("终局存档可恢复", bool(again.get("ok", false)), true)
	if bool(again.get("ok", false)):
		var s2 = again.get("session")
		check("恢复后状态摘要一致",
			str(Proto.digest(s2.snapshot().get("state", {}))), digest_before)
		check("恢复后仍终局", bool(s2.state.game_over), true)
		check("恢复后回合一致", int(s2.state.turn), int(s.state.turn))
		check("恢复后无残留待选", s2.decision.is_empty(), true)
	print("  阶段 %d、投送 %d、滑翔机 %d、待选 %d、序号 %d" % [
		phases, drops, adjusts, answers, int(s.seq)])
	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)


func _roster_uid(raw) -> String:
	if raw is Dictionary:
		return str((raw as Dictionary).get("uid", ""))
	return str(raw)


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