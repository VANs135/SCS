extends SceneTree

## 罗斯托夫四剧本的联机验收（裁判会话层）：
## 每个剧本从开局空转到终局，处理全部增援待选与超堆叠/爆桥待选，
## 再核对终局 VP、存档序号与恢复后的状态摘要一致。
##
## 本脚本不投骰打战斗，战斗与炮击/空袭的逐条验收另有
## test_net_full_ops / test_net_air_strike / test_net_board_move 覆盖。

const SessionScript = preload("res://scripts/net/match_session.gd")
const StoreScript = preload("res://scripts/net/match_store.gd")
const Proto = preload("res://scripts/net/protocol.gd")

const SCENARIOS := [
	["2.1", 2101],
	["2.2", 2102],
	["2.3", 2103],
	["2.4", 2104],
]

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
	for e in SCENARIOS:
		_accept(str(e[0]), int(e[1]))
	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)


func _accept(scen: String, seed_value: int) -> void:
	print("\n---- 罗斯托夫 %s ----" % scen)
	var mid := "m_accept_rostov_%s_%d" % [scen, int(Time.get_ticks_msec())]
	var store = StoreScript.new()
	store.setup("user://net_accept_rostov/%s" % scen, mid)
	var game := GameState.new()
	check("载入 %s" % scen, game.load_work("rostov-41", scen, seed_value), true)
	var sides: Array = game.profile.side_ids()
	var seats := {}
	var names := ["a", "b", "c"]
	for i in sides.size():
		seats[names[i]] = str(sides[i])
	var s = SessionScript.new()
	var started: Dictionary = s.setup_new(game, seats, store, "rostov-41", scen)
	check("开局快照写入", bool(started.get("ok", false)), true)
	if not bool(started.get("ok", false)):
		return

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
		var r: Dictionary = s.submit(Proto.make_command(seat,
			Proto.new_command_id(), s.seq, "end_phase", {}))
		if not bool(r.get("ok", false)):
			check("结束阶段 第%d回合 %s" % [int(s.state.turn), side], false, true)
			print("  code=", r.get("code", ""), " detail=", r.get("detail", ""))
			break
		phases += 1

	check("推进到终局", bool(s.state.game_over), true)
	check("回合推进到剧本末", int(s.state.turn) >= int(s.state.scenario.get("lastTurn", 0)), true)
	check("过程中推进过阶段", phases > 0, true)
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
	if bool(again.get("ok", false)):
		var s2 = again.get("session")
		check("恢复后状态摘要一致",
			str(Proto.digest(s2.snapshot().get("state", {}))), digest_before)
		check("恢复后仍终局", bool(s2.state.game_over), true)
		check("恢复后回合一致", int(s2.state.turn), int(s.state.turn))
		check("恢复后无残留待选", s2.decision.is_empty(), true)
	print("  阶段 %d、待选 %d、序号 %d" % [phases, answers, int(s.seq)])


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