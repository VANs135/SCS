extends SceneTree

## ROS 1.6b：德军在苏军阶段插入空袭时，裁判先把苏军的命令锁住；
## 德军打完/放弃后恢复。覆盖席位、阶段、锁与自动释放。

const SessionScript = preload("res://scripts/net/match_session.gd")
const ProtoScript = preload("res://scripts/net/protocol.gd")

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _make_state(seed_value: int, air: int) -> GameState:
	var st := GameState.new()
	st.load_work("rostov-41", "2.2", seed_value)
	st.setup_active = false
	st.active_side = "soviet"
	st.phase = GameState.Phase.MOVEMENT
	st.begin_phase()
	st.barrage.air_available["axis"] = air
	st.barrage.air_used["axis"] = 0
	st.barrage.air_used_key = ""
	return st


func _run() -> void:
	var st := _make_state(2024, 2)
	var s = SessionScript.new()
	var started: Dictionary = s.setup_new(st, {"a": "soviet", "b": "axis"}, null,
		"rostov-41", "2.2")
	check("会话开局", bool(started.get("ok", false)), true)

	# 行动方自己不能“插入”自己的阶段。
	var self_begin: Dictionary = s.submit(ProtoScript.make_command("a",
		ProtoScript.new_command_id(), s.seq, "air_interrupt_begin", {}))
	check("苏军不能自己开插入", str(self_begin.get("code", "")), ProtoScript.ERR_WRONG_SEAT)

	# 德军点空军栏：进入插入态。
	var begin: Dictionary = s.submit(ProtoScript.make_command("b",
		ProtoScript.new_command_id(), s.seq, "air_interrupt_begin", {}))
	check("德军插入被接受", bool(begin.get("ok", false)), true)
	check("插入命令推进序号", s.seq, 1)
	check("插入态已建立", s.interrupt.is_empty(), false)
	check("插入方是德军", str(s.interrupt.get("side", "")), "axis")
	check("插入态随提交下发",
		str(begin.get("messages", {}).get("b", {}).get("view", {})
			.get("interrupt", {}).get("side", "")), "axis")

	# 苏军的阶段命令被锁住，序号不推进。
	var locked_seq := int(s.seq)
	var locked: Dictionary = s.submit(ProtoScript.make_command("a",
		ProtoScript.new_command_id(), s.seq, "end_phase", {}))
	check("插入期间苏军结束阶段被拒", bool(locked.get("ok", true)), false)
	check("插入期间苏军命令不推进序号", s.seq, locked_seq)

	# 德军空袭第一枚；还有额度，插入态继续。
	var targets: Array = s.state.air_targets("axis")
	check("德军有可打击目标", targets.is_empty(), false)
	if targets.is_empty():
		print("ALL INTERRUPT TESTS FAIL")
		quit(1)
		return
	var strike: Dictionary = s.submit(ProtoScript.make_command("b",
		ProtoScript.new_command_id(), s.seq, "air_strike",
		{"target": str(targets[0]), "count": 1}))
	check("插入期间德军空袭被接受", bool(strike.get("ok", false)), true)
	check("仍有余量时插入态保持", s.interrupt.is_empty(), false)

	# 苏军不能替德军结束插入。
	var wrong_end: Dictionary = s.submit(ProtoScript.make_command("a",
		ProtoScript.new_command_id(), s.seq, "air_interrupt_end", {}))
	check("苏军不能结束德军插入", str(wrong_end.get("code", "")), ProtoScript.ERR_WRONG_SEAT)

	# 德军主动结束插入，苏军恢复。
	var end: Dictionary = s.submit(ProtoScript.make_command("b",
		ProtoScript.new_command_id(), s.seq, "air_interrupt_end", {}))
	check("德军结束插入", bool(end.get("ok", false)), true)
	check("插入态已清空", s.interrupt.is_empty(), true)
	var resume: Dictionary = s.submit(ProtoScript.make_command("a",
		ProtoScript.new_command_id(), s.seq, "end_phase", {}))
	check("苏军恢复后可结束阶段", bool(resume.get("ok", false)), true)

	# 只有 1 枚时，空袭结算完自动放开，客户端不必再补 end。
	var st1 := _make_state(77, 1)
	var s1 = SessionScript.new()
	s1.setup_new(st1, {"a": "soviet", "b": "axis"}, null, "rostov-41", "2.2")
	s1.submit(ProtoScript.make_command("b", ProtoScript.new_command_id(), s1.seq,
		"air_interrupt_begin", {}))
	var one_targets: Array = s1.state.air_targets("axis")
	if not one_targets.is_empty():
		s1.submit(ProtoScript.make_command("b", ProtoScript.new_command_id(), s1.seq,
			"air_strike", {"target": str(one_targets[0]), "count": 1}))
	check("额度用完自动放开插入", s1.interrupt.is_empty(), true)
	var after: Dictionary = s1.submit(ProtoScript.make_command("a",
		ProtoScript.new_command_id(), s1.seq, "end_phase", {}))
	check("自动放开后苏军可操作", bool(after.get("ok", false)), true)

	print("\n%d failed" % fails)
	quit(0 if fails == 0 else 1)