extends SceneTree

## 罗斯托夫 2.2 全四回合端到端：从开局连续推进到剧本终局。
## 本脚本不投骰打战斗，只把每个半回合的增援窗按“进场”答完，
## 再逐阶段结束；用来验证回合推进、增援待选清理、终局判定与长局存档。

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
	var mid := "m_full_%d" % int(Time.get_ticks_msec())
	var store = StoreScript.new()
	store.setup("user://net_full_scenario", mid)
	var game := GameState.new()
	check("罗斯托夫 2.2 载入", game.load_work("rostov-41", "2.2", 23), true)
	var s = SessionScript.new()
	var started: Dictionary = s.setup_new(game, {"a": "soviet", "b": "axis"},
		store, "rostov-41", "2.2")
	check("开局快照写入", bool(started.get("ok", false)), true)
	check("首回合先手", str(s.state.active_side), "soviet")

	var guard := 0
	var reinforcements := 0
	while guard < 100 and not bool(s.state.game_over):
		if not s.decision.is_empty():
			check("待选类型是增援", str(s.decision.get("kind", "")), "reinforcement")
			var owner := str(s.decision.get("owner", ""))
			var groups: Array = (s.decision.get("options", {}) as Dictionary).get("groups", [])
			check("增援有可答组", not groups.is_empty(), true)
			if groups.is_empty():
				break
			var answer: Dictionary = s.submit(Proto.make_answer(
				str(s.side_seat(owner)), str(s.decision.get("id", "")), s.seq,
				"reinforcement", {"index": int(groups[0].get("index", 0)),
				"action": "enter"}))
			check("增援进场答复被接受", bool(answer.get("ok", false)), true)
			if not bool(answer.get("ok", false)):
				break
			reinforcements += 1
			# 答复后待选组数必须下降；同一组不能原样重复出现。
			var next_groups: Array = (s.decision.get("options", {}) as Dictionary).get("groups", [])
			if not s.decision.is_empty():
				check("已答增援组从待选移除", next_groups.size() < groups.size(), true)
			continue
		var seat := str(s.side_seat(str(s.state.active_side)))
		var r: Dictionary = s.submit(Proto.make_command(seat,
			Proto.new_command_id(), s.seq, "end_phase", {}))
		check("结束阶段 #%d" % guard, bool(r.get("ok", false)), true)
		if not bool(r.get("ok", false)):
			break
		guard += 1

	check("全四回合推进完成", bool(s.state.game_over), true)
	check("推进到终局", int(s.state.turn) >= int(s.state.scenario.get("lastTurn", 4)), true)
	check("增援窗全部处理", reinforcements > 0, true)
	check("终局没有残留待选", s.decision.is_empty(), true)
	check("结束时序号连续", int(s.seq) >= guard + reinforcements, true)
	var vp: Dictionary = s.state.compute_vp()
	check("终局能算 VP", vp is Dictionary and not vp.is_empty(), true)
	check("终局有胜负结论", str(s.state.vp_summary()) != "" and
		not str(s.state.vp_summary()).begins_with("进行中"), true)

	var loaded: Dictionary = store.load_latest()
	check("长局存档可读", int(loaded.get("seq", -1)), int(s.seq))
	var cp: Dictionary = store._read_checkpoint()
	check("阶段检查点已推进", int(cp.get("seq", -1)), int(s.seq))
	check("检查点带完整快照", not (cp.get("snapshot", {}) as Dictionary).is_empty(), true)
	var again: Dictionary = SessionScript.resume(store, mid)
	check("终局存档可恢复", bool(again.get("ok", false)), true)
	var s2 = again.get("session")
	check("恢复后仍终局", bool(s2.state.game_over), true)
	check("恢复后回合一致", int(s2.state.turn), int(s.state.turn))
	check("恢复后没有残留待选", s2.decision.is_empty(), true)

	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
