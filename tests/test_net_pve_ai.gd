extends SceneTree

## 联机 PVE 回归：房主执德军（axis，席位 a），对手方苏军（soviet）由裁判核里的 AI 代打。
## 验证：AI 方开局直接行动（移动 / 战斗 / 结束阶段），每一步都像人类提交一样落盘并广播给人类席位；
## 归属 AI 的待选自动作答，归属人类的待选停表等人；整段过程不报错、不卡死；
## 存档续局保留 aiSides 并继续由 AI 代打。

const StoreScript = preload("res://scripts/net/match_store.gd")
const SessionScript = preload("res://scripts/net/match_session.gd")
const ProtoScript = preload("res://scripts/net/protocol.gd")

var fails := 0


## 可注入失败的对局日志包装：用来验证 AI 提交落盘失败的上报与停表。
class FlakyStore extends RefCounted:
	var inner = null
	var match_id := ""
	var fail_append := false

	func write_checkpoint(seq: int, snap: Dictionary) -> Dictionary:
		return inner.write_checkpoint(seq, snap)

	func append_commit(seq: int, snap: Dictionary, receipt: Dictionary) -> Dictionary:
		if fail_append:
			return {"ok": false, "error": "模拟磁盘已满"}
		return inner.append_commit(seq, snap, receipt)


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var mid := "m_pve_%d" % (int(Time.get_unix_time_from_system() * 1000.0) % 1000000)
	var store = StoreScript.new()
	store.setup("user://net_tests", mid)
	var st := GameState.new()
	check("罗斯托夫 2.2 载入", st.load_work("rostov-41", "2.2", 23), true)
	var s = SessionScript.new()
	var started: Dictionary = s.setup_new(st, {"a": "axis"}, store, "rostov-41", "2.2",
		{"soviet": "recruit"})
	check("联机 PVE 开局写入", bool(started.get("ok", false)), true)
	check("AI 方先手", str(s.state.active_side), "soviet")
	check("AI 方不占人类席位", s.seats.has("soviet") || s.seats.has("b"), false)
	check("裁判核登记了 AI 方", s.has_ai_side(), true)

	# 人类席位不在线/未就绪不影响 AI 推进：AI 一拍拍走完它这一手，把行动权交回人类。
	var acted := 0
	var beats := 0
	var error_note := ""
	var stalled := false
	var saw_move := false
	var saw_combat := false
	var saw_phase_end := false
	var handover := false
	while beats < 400:
		var before_side := str(s.state.active_side)
		var before_phase := int(s.state.phase)
		var seq_before := int(s.seq)
		var r: Dictionary = s.pump_ai_beat()
		beats += 1
		if not bool(r.get("ok", false)):
			error_note = str(r.get("detail", "pump error"))
			stalled = bool(s._ai_stalled)
			break
		if not bool(r.get("acted", false)):
			break
		acted += 1
		var seq_now := int(r.get("seq", -1))
		if seq_now != int(s.seq) or seq_now != seq_before + 1:
			error_note = "AI 提交序号不连续（%d / seq=%d / before=%d）" % [seq_now, int(s.seq), seq_before]
			break
		var msgs: Dictionary = r.get("messages", {})
		if not msgs.has("a"):
			error_note = "AI 提交没有广播给人类席位"
			break
		var env: Dictionary = msgs["a"]
		if int(env.get("seq", -1)) != seq_now:
			error_note = "广播给人类席位的序号不一致"
			break
		if str(env.get("type", "")) != ProtoScript.T_COMMITTED:
			error_note = "广播给人类席位的消息类型不是 committed"
			break
		if not (env.get("view", {}) is Dictionary):
			error_note = "广播给人类席位的视图缺失"
			break
		var events: Array = r.get("events", [])
		for raw in events:
			var e := str(raw)
			if e.contains("移动"):
				saw_move = true
			if e.contains("战斗") or e.contains("突袭") or e.contains("炮击"):
				saw_combat = true
		if str(s.state.active_side) != before_side or int(s.state.phase) != before_phase:
			saw_phase_end = true
		# 轮到人类，或挂出了归属人类的待选：AI 停表等人（pump 下一拍会返回 acted=false）。
		if str(s.state.active_side) != "soviet" or not s.decision.is_empty():
			handover = true
			break
	check("AI 驱动无报错", error_note, "")
	check("AI 没有停表", stalled, false)
	check("AI 确实行动了（拍了 %d 步）" % acted, acted > 0, true)
	check("AI 走完至少一个阶段", saw_phase_end, true)
	check("AI 会移动单位或开火", saw_move or saw_combat, true)
	check("行动权回到人类或挂出人类待选", handover, true)
	# 停表后再拍一拍必须立刻返回 acted=false，不会空转烧 CPU。
	var idle: Dictionary = s.pump_ai_beat()
	check("停表空转一拍无动作", bool(idle.get("acted", false)), false)
	check("停表空转不报错", bool(idle.get("ok", true)), true)

	# 轮到人类：若是待选归人类作答，否则由人类结束阶段把行动权交回去，AI 应继续接手。
	var human_acts := 0
	if s.decision.is_empty() and str(s.state.active_side) == "axis" and not bool(s.state.game_over):
		var guard := 0
		while guard < 12 and str(s.state.active_side) == "axis" and s.decision.is_empty() \
				and not bool(s.state.game_over):
			var r2: Dictionary = s.submit(ProtoScript.make_command("a",
				ProtoScript.new_command_id(), s.seq, "end_phase", {}))
			if not bool(r2.get("ok", false)):
				break
			human_acts += 1
			guard += 1
		check("人类结束阶段后轮到 AI 或出待选",
			str(s.state.active_side) == "soviet" or not s.decision.is_empty(), true)
		if str(s.state.active_side) == "soviet" and s.decision.is_empty():
			var again: Dictionary = s.pump_ai_beat()
			check("换手后 AI 重新接手行动", bool(again.get("ok", false)) and bool(again.get("acted", false)), true)

	# 存档续局：aiSides 原样恢复，AI 驱动能重新挂上。
	var restored: Dictionary = SessionScript.resume(store, mid)
	check("带 AI 的续局恢复成功", bool(restored.get("ok", false)), true)
	var s2 = restored.get("session")
	check("续局保留 aiSides", s2.ai_sides.get("soviet", ""), "recruit")
	check("续局保留人类席位", s2.seats.get("a", ""), "axis")
	check("续局重建 AI 驱动", s2._ai.has("soviet"), true)
	check("续局序号一致", int(s2.seq), int(s.seq))
	# 上一手 AI 报告与序号进快照：裁判进程重启续局后芯片/提示里的「上一行动」不丢。
	check("联机 PVE 已有上一手报告", str(s.ai_report) != "", true)
	check("续局保留 AI 上一手报告", str(s2.ai_report), str(s.ai_report))
	check("续局保留 AI 报告序号", int(s2.ai_report_seq), int(s.ai_report_seq))
	check("续局视图仍下发 AI 报告", str(s2.view_for("a").get("aiReport", "")), str(s.ai_report))
	check("续局视图仍下发 AI 报告序号",
		int(s2.view_for("a").get("aiReportSeq", -1)), int(s.ai_report_seq))
	_test_setup_gate()
	_test_ai_reinforcement_settle()
	_test_ai_commit_store_fail()
	print("  PVE 汇总：AI 步数=%d 人类步数=%d 回合=%d 阶段=%d" % [acted, human_acts,
		int(s.state.turn), int(s.state.phase)])
	print("FAILS ", fails)
	quit(1 if fails > 0 else 0)


## P1：INS 5.4–5.7/5.12、5.8 这类「初设方是人类、行动方是 AI」的剧本，
## 人类初设没确认完之前 AI 必须停表，不能先动再被 _begin_turn() 重置重来。
func _test_setup_gate() -> void:
	var cases := [
		["it-never-snows", "5.4", "german", "allied"],
		["it-never-snows", "5.8", "allied", "german"],
		["it-never-snows", "5.12", "german", "allied"],
	]
	for raw in cases:
		var c: Array = raw
		var work := str(c[0])
		var sid := str(c[1])
		var human_side := str(c[2])
		var ai_side := str(c[3])
		var mid2 := "m_gate_%s_%d" % [sid.replace(".", "_"), int(Time.get_ticks_msec())]
		var st2 = StoreScript.new()
		st2.setup("user://net_tests", mid2)
		var g := GameState.new()
		check("初设门禁 %s 载入" % sid, g.load_work(work, sid, 23), true)
		var s2 = SessionScript.new()
		var r0: Dictionary = s2.setup_new(g, {"a": human_side}, st2, work, sid,
			{ai_side: "recruit"})
		check("初设门禁 %s 开局" % sid, bool(r0.get("ok", false)), true)
		check("初设门禁 %s 开局待人类初设" % sid,
			bool(s2.state.setup_active) and str(s2.state.setup_side) == human_side, true)
		var seq0 := int(s2.seq)
		var phase0 := int(s2.state.phase)
		var active0 := str(s2.state.active_side)
		var blocked := true
		for i in 6:
			var br: Dictionary = s2.pump_ai_beat()
			if not bool(br.get("ok", true)) or bool(br.get("acted", false)):
				blocked = false
		check("初设门禁 %s 人类确认前 AI 不动" % sid, blocked, true)
		check("初设门禁 %s 人类确认前序号不涨" % sid, int(s2.seq), seq0)
		check("初设门禁 %s 人类确认前局面不变" % sid,
			int(s2.state.phase) == phase0 and str(s2.state.active_side) == active0
			and bool(s2.state.setup_active) and str(s2.state.setup_side) == human_side, true)
		# 人类自动落位并确认初设；若初设还有对方那一轮（AI 方），由 pump 走完。
		var human_done := false
		for round_i in 3:
			if not bool(s2.state.setup_active):
				human_done = true
				break
			if str(s2.state.setup_side) == human_side:
				var a1: Dictionary = s2.submit(ProtoScript.make_command("a",
					ProtoScript.new_command_id(), s2.seq, "setup_auto", {}))
				var a2: Dictionary = s2.submit(ProtoScript.make_command("a",
					ProtoScript.new_command_id(), s2.seq, "setup_confirm", {}))
				check("初设门禁 %s 人类初设 #%d" % [sid, round_i],
					bool(a1.get("ok", false)) and bool(a2.get("ok", false)), true)
			elif str(s2.state.setup_side) == ai_side:
				for j in 12:
					var ar: Dictionary = s2.pump_ai_beat()
					if not bool(ar.get("ok", false)) or not bool(ar.get("acted", false)):
						break
			else:
				break
		if not human_done:
			human_done = not bool(s2.state.setup_active)
		check("初设门禁 %s 初设已结束" % sid, human_done, true)
		# 初设完成后 AI 必须重新接手（行动方是 AI 时走动，或轮到人类则等人类）。
		var resumed := false
		for k in 40:
			var rr: Dictionary = s2.pump_ai_beat()
			if bool(rr.get("ok", false)) and bool(rr.get("acted", false)):
				resumed = true
				break
			if not bool(rr.get("ok", true)):
				break
			if not s2.decision.is_empty() and str(s2.decision.get("owner", "")) != ai_side:
				break
			if not s2.decision.is_empty() and str(s2.decision.get("owner", "")) == ai_side:
				# 归属 AI 的待选本就该由 AI 拍作答，继续下一拍。
				continue
			if str(s2.state.active_side) != ai_side:
				break
		check("初设门禁 %s 人类初设完毕后 AI 才接手" % sid, resumed, true)


## P2：AFB 联机 PVE，AI 方增援阶段强制收尾：1.9b 拆分默认不拆、1.11 补充兵自动落地。
func _test_ai_reinforcement_settle() -> void:
	var mid := "m_afb_ai_%d" % int(Time.get_ticks_msec())
	var st = StoreScript.new()
	st.setup("user://net_tests", mid)
	var g := GameState.new()
	check("AFB 5.0 载入（联机 PVE）", g.load_work("autumn-for-barbarossa", "5.0", 23), true)
	# 找一个苏军有补充兵额度的回合。
	var target_turn := 0
	for t in range(1, 11):
		g.turn = t
		g.profile.on_turn_begin(g)
		if int(g.profile.replacements_for_turn("soviet")) > 0:
			target_turn = t
			break
	check("AFB 找到苏军有补充兵的回合", target_turn > 0, true)
	g.turn = 1
	g.profile.on_turn_begin(g)
	var s = SessionScript.new()
	var started: Dictionary = s.setup_new(g, {"a": "axis"}, st, "autumn-for-barbarossa", "5.0",
		{"soviet": "recruit"})
	check("AFB PVE 开局（人类德军 / AI 苏军）", bool(started.get("ok", false)), true)
	# 走完初设：人类德军自动落位 + 确认；若轮到 AI 初设由 pump 走。
	for i in 4:
		if not bool(s.state.setup_active):
			break
		if str(s.state.setup_side) == "axis":
			s.submit(ProtoScript.make_command("a", ProtoScript.new_command_id(), s.seq,
				"setup_auto", {}))
			s.submit(ProtoScript.make_command("a", ProtoScript.new_command_id(), s.seq,
				"setup_confirm", {}))
		else:
			for j in 12:
				var ar: Dictionary = s.pump_ai_beat()
				if not bool(ar.get("ok", false)) or not bool(ar.get("acted", false)):
					break
	check("AFB PVE 初设结束", bool(s.state.setup_active), false)
	check("AFB PVE 轮到人类德军先手", str(s.state.active_side), "axis")
	# 构造 AI 方（苏军）的增援阶段：本回合有补充兵额度、死杯里有苏军阵亡、空袭待拆分。
	s.state.turn = target_turn
	s.state.profile.on_turn_begin(s.state)
	s.state.barrage.begin_turn(s.state)
	s.state.active_side = "soviet"
	s.state.phase = GameState.Phase.REINFORCEMENT
	# 1.11 空袭掷骰在增援阶段开始时进行；直接置位相当于掷出了 2 次空袭（上限内）。
	s.state.barrage.air_available["soviet"] = 2
	s.state.barrage.air_used["soviet"] = 0
	s.state.barrage.air_breakdown_used["soviet"] = 0
	s.state.barrage.air_split["soviet"] = 0
	s.state.barrage.air_split_set["soviet"] = false
	var dead_uid := ""
	for raw_uid in s.state.unit_defs.keys():
		var uid := str(raw_uid)
		var def: Dictionary = s.state.unit_def(uid)
		if str(def.get("side", "")) != "soviet":
			continue
		if str(def.get("type", "")) == "garrison":
			continue
		if s.state.is_alive(uid):
			continue
		dead_uid = uid
		break
	check("找到可进死杯的苏军单位", dead_uid != "", true)
	s.state.eliminated.append({"side": "soviet", "id": dead_uid,
		"name": s.state.unit_name(dead_uid)})
	var prof = s.state.profile
	var need_before := bool(prof.replacement_need_choice(s.state, "soviet"))
	var air_pending := int(s.state.air_remaining("soviet")) > 0 \
		and int(s.state.air_split_max("soviet")) > 0 \
		and not bool(s.state.barrage.air_split_set.get("soviet", false))
	check("构造的 AI 增援阶段确有待用补充兵", need_before, true)
	check("构造的 AI 增援阶段确有 1.9b 拆分待决", air_pending, true)
	# 一拍拍推到增援阶段结束（AI 可能先落增援组，再轮到收尾）。
	var done := false
	var err := ""
	for i in 40:
		var r: Dictionary = s.pump_ai_beat()
		if not bool(r.get("ok", false)):
			err = str(r.get("detail", "pump error"))
			break
		if int(s.state.phase) != GameState.Phase.REINFORCEMENT \
				or str(s.state.active_side) != "soviet":
			done = true
			break
		if not bool(r.get("acted", false)):
			break
	check("AI 增援阶段收尾无报错：%s" % err, err, "")
	check("AI 走完增援阶段", done, true)
	prof = s.state.profile
	check("AI 补充兵已自动落地", bool(prof.replacement_need_choice(s.state, "soviet")), false)
	check("AI 补充兵额度清零", int(prof.replacement_left(s.state, "soviet")), 0)
	check("AI 空袭拆分已按不拆置位",
		bool(s.state.barrage.air_split_set.get("soviet", false)), true)


## P3：AI 提交落盘失败时必须带 detail 并停表，`DirectHost._pump_ai` 才能报「AI 停表」。
func _test_ai_commit_store_fail() -> void:
	var mid := "m_ai_fail_%d" % int(Time.get_ticks_msec())
	var inner = StoreScript.new()
	inner.setup("user://net_tests", mid)
	var flaky := FlakyStore.new()
	flaky.inner = inner
	flaky.match_id = inner.match_id
	var g := GameState.new()
	check("落盘失败用例载入罗斯托夫 2.2", g.load_work("rostov-41", "2.2", 23), true)
	var s = SessionScript.new()
	var started: Dictionary = s.setup_new(g, {"a": "axis"}, flaky, "rostov-41", "2.2",
		{"soviet": "recruit"})
	check("落盘失败用例开局", bool(started.get("ok", false)), true)
	# 先正常走一拍，确认 AI 能动。
	var first: Dictionary = s.pump_ai_beat()
	check("落盘失败用例 AI 先正常走一拍",
		bool(first.get("ok", false)) and bool(first.get("acted", false)), true)
	flaky.fail_append = true
	var seq_before := int(s.seq)
	var r: Dictionary = s.pump_ai_beat()
	check("落盘失败时 pump 返回失败", bool(r.get("ok", true)), false)
	check("落盘失败带 detail（含落盘失败）",
		str(r.get("detail", "")).contains("落盘失败"), true)
	check("落盘失败后停表", bool(s._ai_stalled), true)
	check("落盘失败后序号回滚", int(s.seq), seq_before)
	# 停表后下一拍不再空转重试。
	flaky.fail_append = false
	var idle: Dictionary = s.pump_ai_beat()
	check("停表后不自动重试", bool(idle.get("acted", false)), false)
	# 清掉停表标记（人类提交成功或人工解表）后 AI 能继续推进。
	s._ai_stalled = false
	var again: Dictionary = s.pump_ai_beat()
	check("解表后 AI 继续推进",
		bool(again.get("ok", false)) and bool(again.get("acted", false)), true)