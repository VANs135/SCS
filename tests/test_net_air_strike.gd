extends SceneTree

## 联机空袭入口：裁判接受 air_strike 命令，点名、结算、回执去重都走同一套
## 命令通道；非行动方不能在没有 1.6b 打断权时越席空袭。

const SessionScript = preload("res://scripts/net/match_session.gd")
const ProtoScript = preload("res://scripts/net/protocol.gd")

const WORK := "autumn-for-barbarossa"
const SCENARIO := "5.0"
const SEED := 2024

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
	var st := GameState.new()
	check("AFB 5.0 载入", st.load_work(WORK, SCENARIO, SEED), true)
	st.setup_active = false
	st.active_side = "axis"
	st.phase = GameState.Phase.REINFORCEMENT
	st.begin_phase()
	st.phase = GameState.Phase.MOVEMENT
	st.begin_phase()
	check("德军运动阶段可空袭", st.air_targets("axis").size() > 0, true)

	var s = SessionScript.new()
	var started: Dictionary = s.setup_new(st, {"a": "soviet", "b": "axis"}, null,
		WORK, SCENARIO)
	check("开局快照", bool(started.get("ok", false)), true)

	var target := ""
	var targets: Array = st.air_targets("axis")
	if not targets.is_empty():
		target = str(targets[0])
	check("有空袭目标", target != "", true)
	if target == "":
		print("ALL AIR-STRIKE TESTS FAIL" if fails > 0 else "ALL AIR-STRIKE TESTS PASS")
		quit(1 if fails > 0 else 0)
		return

	# 非行动方没有 1.6b 打断权，不能替德军空袭。
	var wrong: Dictionary = s.submit(ProtoScript.make_command("a",
		ProtoScript.new_command_id(), 0, "air_strike",
		{"target": target, "count": 1}))
	check("非行动方空袭被拒", str(wrong.get("code", "")), ProtoScript.ERR_WRONG_SEAT)
	check("拒绝不推进序号", s.seq, 0)

	var before := int(st.barrage.air_used.get("axis", 0))
	var cid := ProtoScript.new_command_id()
	var cmd: Dictionary = ProtoScript.make_command("b", cid, s.seq, "air_strike",
		{"target": target, "count": 1})
	var r: Dictionary = s.submit(cmd)
	check("空袭命令被接受", bool(r.get("ok", false)), true)
	check("空袭推进序号", s.seq, 1)
	check("空袭计入本回合额度",
		int(st.barrage.air_used.get("axis", 0)) - before, 1)
	check("回执下发本席视图", r.get("messages", {}).has("b"), true)
	check("视图带空袭快照",
		int(r.get("messages", {}).get("b", {}).get("view", {}).get("barrage", {})
			.get("air_used", {}).get("axis", -1)), before + 1)

	var dup: Dictionary = s.submit(cmd)
	check("同命令重发命中回执", bool(dup.get("duplicate", false)), true)
	check("重发不重复空袭", s.seq, 1)
	check("重发不重复耗额度",
		int(st.barrage.air_used.get("axis", 0)) - before, 1)

	var bad_count: Dictionary = ProtoScript.validate_payload("air_strike",
		{"target": target, "count": 0, "breakdown": "no"})
	check("空袭载荷类型校验", bool(bad_count.get("ok", true)), false)

	# 1.9b 拆分是增援阶段的独立命令，不能只在本机改 barrage 状态。
	var sp := GameState.new()
	check("AFB 拆分状态载入", sp.load_work(WORK, SCENARIO, 3031), true)
	sp.setup_active = false
	sp.active_side = "axis"
	sp.phase = GameState.Phase.REINFORCEMENT
	sp.begin_phase()
	var ss = SessionScript.new()
	check("拆分会话开局", bool(ss.setup_new(sp, {"a": "soviet", "b": "axis"}, null,
		WORK, SCENARIO).get("ok", false)), true)
	if ss.seq == 0:
		var sr: Dictionary = ss.submit(ProtoScript.make_command("b",
			ProtoScript.new_command_id(), 0, "air_split", {"count": 1}))
		check("空袭拆分命令被接受", bool(sr.get("ok", false)), true)
		check("拆分落在裁判状态", int(sp.barrage.air_split_of("axis")), 1)
		check("拆分推进序号", ss.seq, 1)
	var bad_split: Dictionary = ProtoScript.validate_payload("air_split",
		{"count": "one"})
	check("拆分载荷类型校验", bool(bad_split.get("ok", true)), false)

	# 炮击命令仍走原路径；同批带空袭标时，裁判先检查空袭资格再动炮兵。
	var rb := GameState.new()
	check("罗斯托夫 2.2 载入", rb.load_work("rostov-41", "2.2", 23), true)
	rb.setup_active = false
	rb.active_side = "axis"
	rb.phase = GameState.Phase.BARRAGE
	rb.begin_phase()
	var rs = SessionScript.new()
	var rstart: Dictionary = rs.setup_new(rb, {"a": "soviet", "b": "axis"}, null,
		"rostov-41", "2.2")
	check("炮击会话开局", bool(rstart.get("ok", false)), true)
	var gun := "C005"
	var btargets: Array = rb.barrage_targets(gun)
	check("有炮击目标", btargets.size() > 0, true)
	if not btargets.is_empty():
		var btarget := str(btargets[0])
		var counts_before := int(rb.barrage.counts.get(btarget, 0))
		var br: Dictionary = rs.submit(ProtoScript.make_command("b",
			ProtoScript.new_command_id(), 0, "barrage",
			{"target": btarget, "units": [gun]}))
		check("普通炮击仍被接受", bool(br.get("ok", false)), true)
		check("普通炮击推进序号", rs.seq, 1)
		check("普通炮击计入次数",
			int(rb.barrage.counts.get(btarget, 0)) - counts_before, 1)
		var bad_air: Dictionary = rs.submit(ProtoScript.make_command("b",
			ProtoScript.new_command_id(), rs.seq, "barrage",
			{"target": btarget, "units": [gun, "air_strike"]}))
		check("无空袭额度时同批空袭被拒", str(bad_air.get("code", "")),
			ProtoScript.ERR_ILLEGAL)
		check("拒绝不推进序号", rs.seq, 1)

	# 同一炮击批次只带空袭标时，也应由裁判完成点名与结算。
	var ab := GameState.new()
	check("罗斯托夫空袭会话载入", ab.load_work("rostov-41", "2.2", 23), true)
	ab.setup_active = false
	ab.active_side = "axis"
	ab.phase = GameState.Phase.BARRAGE
	ab.begin_phase()
	ab.barrage.air_available["axis"] = 1
	var atargets: Array = ab.air_targets("axis")
	check("同批空袭目标存在", atargets.size() > 0, true)
	if not atargets.is_empty():
		var asess = SessionScript.new()
		check("同批空袭会话开局", bool(asess.setup_new(ab, {"a": "soviet", "b": "axis"},
			null, "rostov-41", "2.2").get("ok", false)), true)
		var atarget := str(atargets[0])
		var air_before := int(ab.barrage.air_used.get("axis", 0))
		var abr: Dictionary = asess.submit(ProtoScript.make_command("b",
			ProtoScript.new_command_id(), 0, "barrage",
			{"target": atarget, "units": ["air_strike"]}))
		check("只带空袭标的炮击批次被接受", bool(abr.get("ok", false)), true)
		check("同批空袭计入额度",
			int(ab.barrage.air_used.get("axis", 0)) - air_before, 1)

	print("ALL AIR-STRIKE TESTS PASS" if fails == 0 else "ALL AIR-STRIKE TESTS FAIL")
	quit(1 if fails > 0 else 0)
