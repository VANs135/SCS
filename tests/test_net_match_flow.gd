extends SceneTree

## M1 验收：罗斯托夫 2.2，种子 23。
## 苏军第 1 回合在 28.11 攻击德军 C004，掷出 D1r2：
##   进攻方提交 → 裁判掷骰并落盘 → 守方（德军席）断线 →
##   从原席恢复，仍由他选损失与撤退 → 攻方推进 → 双方读到同一序号。
##
## 这一条验证裁判、存档、去重回执、选择归属与断线续选五件事。

const StoreScript = preload("res://scripts/net/match_store.gd")
const SessionScript = preload("res://scripts/net/match_session.gd")
const ProtoScript = preload("res://scripts/net/protocol.gd")

const MATCH_PREFIX := "m_m1"
const TARGET := "28.11"
const ATTACKERS := ["C121", "C122", "C123"]
const DEFENDER := "C004"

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
	var mid := "%s_%d" % [MATCH_PREFIX, int(Time.get_unix_time_from_system() * 1000.0) % 1000000]
	var store := StoreScript.new()
	store.setup("user://net_tests", mid)

	var st := GameState.new()
	check("罗斯托夫 2.2 载入", st.load_work("rostov-41", "2.2", 23), true)

	var s = SessionScript.new()
	var started: Dictionary = s.setup_new(st, {"a": "soviet", "b": "axis"}, store,
		"rostov-41", "2.2")
	check("开局快照写入", bool(started.get("ok", false)), true)
	check("开局序号", s.seq, 0)
	check("第 1 回合苏军先手", str(s.state.active_side), "soviet")
	check("视图带初设快照字段", s.view_for("a").has("setup"), true)
	check("视图带弹药动态", s.view_for("a").has("ammo"), true)
	check("视图带炮击动态", s.view_for("a").has("barrage"), true)
	check("视图带增援批次", s.view_for("a").has("reinfDue"), true)

	# ---- 推进到苏军战斗阶段 -------------------------------------------------
	var guard := 0
	while guard < 12 and not (str(s.state.active_side) == "soviet" \
			and int(s.state.phase) == GameState.Phase.COMBAT):
		var seat := s.side_seat(str(s.state.active_side))
		var r: Dictionary = s.submit(ProtoScript.make_command(seat,
			ProtoScript.new_command_id(), s.seq, "end_phase", {}))
		check("结束阶段 #%d" % guard, bool(r.get("ok", false)), true)
		guard += 1
	check("到达战斗阶段", int(s.state.phase), GameState.Phase.COMBAT)
	check("推进中没有私待选", s.decision.is_empty(), true)

	# ---- 进攻方提交 ---------------------------------------------------------
	var seq_before: int = int(s.seq)
	var combat_id := ProtoScript.new_command_id()
	var rc: Dictionary = s.submit(ProtoScript.make_command("a", combat_id, s.seq,
		"combat", {"target": TARGET, "attackers": ATTACKERS}))
	check("进攻方命令被接受", bool(rc.get("ok", false)), true)
	check("掷骰后序号 +1", s.seq, seq_before + 1)
	check("掷出守方战果", str(s.combat.get("d", {}).get("result", "")), "D1r2")

	var dec_b: Dictionary = rc.get("messages", {}).get("b", {}).get("decision", {})
	check("待选归守方（德军席）", str(dec_b.get("owner", "")), "axis")
	check("守方拿到选项", bool(dec_b.get("mine", false)), true)
	check("待选类型是战斗减损", str(dec_b.get("kind", "")), "combat_loss")
	check("待选损失点", int(dec_b.get("options", {}).get("loss", -1)), 1)
	check("待选撤退格", int(dec_b.get("options", {}).get("retreat", -1)), 2)
	var options_b: Dictionary = dec_b.get("options", {})
	var has_defender := false
	for u in options_b.get("units", []):
		if str(u.get("uid", "")) == DEFENDER:
			has_defender = true
	var dec_a: Dictionary = rc.get("messages", {}).get("a", {}).get("decision", {})
	check("攻方只看到等待", bool(dec_a.get("mine", true)), false)
	check("攻方拿不到守方选项", dec_a.has("options"), false)
	check("C004 在候选里", has_defender, true)

	# ---- 同一命令重发：回执原样返回，不重复掷骰 ----------------------------
	var seq_after_combat: int = int(s.seq)
	var rng_after := str(s.state.rng.state)
	var dup: Dictionary = s.submit(ProtoScript.make_command("a", combat_id, s.seq,
		"combat", {"target": TARGET, "attackers": ATTACKERS}))
	check("重发命中回执", bool(dup.get("duplicate", false)), true)
	check("重发不推进序号", s.seq, seq_after_combat)
	check("重发不消耗骰子", str(s.state.rng.state), rng_after)

	# ---- 越权与旧序号 -------------------------------------------------------
	var wrong_seat: Dictionary = s.submit(ProtoScript.make_answer("a", str(dec_b.get("id", "")),
		s.seq, "combat_loss", {"units": [DEFENDER], "steps": 2}))
	check("非决定者不能代答", str(wrong_seat.get("code", "")), ProtoScript.ERR_NOT_DECIDER)
	check("越权不推进序号", s.seq, seq_after_combat)
	var stale: Dictionary = s.submit(ProtoScript.make_command("a", ProtoScript.new_command_id(),
		s.seq - 1, "end_phase", {}))
	check("旧序号被拒", str(stale.get("code", "")), ProtoScript.ERR_STALE_SEQ)

	# ---- 守方断线：原席位从存档恢复 -----------------------------------------
	var rng_state_before := str(s.state.rng.state)
	var restored: Dictionary = SessionScript.resume(store, mid)
	check("存档可恢复", bool(restored.get("ok", false)), true)
	var s2 = restored.get("session")
	check("恢复后序号一致", s2.seq, s.seq)
	check("恢复后待选编号一致", str(s2.decision.get("id", "")), str(dec_b.get("id", "")))
	check("恢复后待选仍归守方", str(s2.decision.get("owner", "")), "axis")
	check("恢复后 C004 还没减损", bool(s2.state.unit_state[DEFENDER].get("step_loss", false)), false)
	check("恢复后随机数位置一致", str(s2.state.rng.state), rng_state_before)
	check("恢复后仍是同一回合", int(s2.state.turn), int(s.state.turn))

	# ---- 守方选损失与撤退：损失 1 点，撤退 2 格（9.2 不把撤退改判成损失）----
	var answer_id := str(dec_b.get("id", ""))
	var ans: Dictionary = s2.submit(ProtoScript.make_answer("b", answer_id, s2.seq,
		"combat_loss", {"units": [DEFENDER], "steps": 2}))
	check("守方答复被接受", bool(ans.get("ok", false)), true)
	check("C004 减损一面", bool(s2.state.unit_state[DEFENDER].get("step_loss", false)), true)

	var hop_dec: Dictionary = s2.decision.duplicate(true)
	check("进入撤退落点待选", str(hop_dec.get("kind", "")), "retreat_hop")
	check("撤退仍由守方选", str(hop_dec.get("owner", "")), "axis")

	var hops := 0
	while hops < 4 and str(s2.decision.get("kind", "")) == "retreat_hop":
		var units_opt: Array = s2.decision.get("options", {}).get("units", [])
		var one: Dictionary = units_opt[0]
		var uid := str(one.get("uid", ""))
		var origin := str(s2.decision.get("options", {}).get("origin", ""))
		var cands: Array = one.get("hexes", [])
		var hex := str(cands[0]) if not cands.is_empty() else ""
		# 选一条还有下一步的格子，保证“退两格”是真的走完而不是走进死路。
		if int(s2.decision.get("options", {}).get("step", 0)) + 1 \
				< int(s2.decision.get("options", {}).get("steps", 0)):
			for c in cands:
				if str(c) != hex and not s2.state.retreat_next_hexes(uid, origin, str(c)).is_empty():
					hex = str(c)
					break
		var hid := str(s2.decision.get("id", ""))
		var hr: Dictionary = s2.submit(ProtoScript.make_answer("b", hid, s2.seq,
			"retreat_hop", {"paths": {uid: hex}}))
		check("撤退第 %d 步" % (hops + 1), bool(hr.get("ok", false)), true)
		hops += 1
		if str(s2.decision.get("kind", "")) == "retreat_loss":
			var rl: Dictionary = s2.decision.duplicate(true)
			var order: Array = []
			for u in rl.get("options", {}).get("units", []):
				for i in int(u.get("capacity", 0)):
					if order.size() < int(rl.get("options", {}).get("count", 0)):
						order.append(str(u.get("uid", "")))
			var rr: Dictionary = s2.submit(ProtoScript.make_answer("b", str(rl.get("id", "")),
				s2.seq, "retreat_loss", {"order": order}))
			check("撤退折损由拥有者派", bool(rr.get("ok", false)), true)
	check("撤退走了两格", hops, 2)
	check("C004 不在原格", str(s2.state.unit_state[DEFENDER].get("hex", "")) != TARGET, true)

	# ---- 攻方推进 -----------------------------------------------------------
	var adv_id := str(s2.decision.get("id", ""))
	if str(s2.decision.get("kind", "")) == "advance":
		check("待选归攻方", str(s2.decision.get("owner", "")), "soviet")
		var adv_units: Array = s2.decision.get("options", {}).get("units", [])
		var pick := str((adv_units[0] as Dictionary).get("uid", "")) if not adv_units.is_empty() else ""
		var ar: Dictionary = s2.submit(ProtoScript.make_answer("a", adv_id, s2.seq,
			"advance", {"units": [] if pick == "" else [pick]}))
		check("攻方推进被接受", bool(ar.get("ok", false)), true)
		if pick != "":
			check("推进进入了目标格", str(s2.state.unit_state[pick].get("hex", "")), TARGET)
	else:
		check("这场战斗没有可推进部队", true, true)

	check("战斗已收束", s2.combat.is_empty(), true)
	check("战斗后没有残留待选", s2.decision.is_empty(), true)

	# ---- 存档日志完整，且能再恢复 -------------------------------------------
	var loaded: Dictionary = store.load_latest()
	check("日志没有坏尾", int(loaded.get("truncated", -1)), 0)
	check("日志没有中间损坏", int(loaded.get("damaged", -1)), 0)
	check("日志序号与内存一致", int(loaded.get("seq", -1)), s2.seq)
	var again: Dictionary = SessionScript.resume(store, mid)
	check("结算后可再恢复", bool(again.get("ok", false)), true)
	check("再恢复序号一致", int(again.get("session").seq), s2.seq)
	check("再恢复 C004 仍是减损面",
		bool(again.get("session").state.unit_state[DEFENDER].get("step_loss", false)), true)

	# ---- 截尾日志：恢复时应先截掉半行，后续提交才能继续被看见 -----------------
	var tail := FileAccess.open(store.log_path(), FileAccess.READ_WRITE)
	check("日志可追加半行", tail != null, true)
	if tail != null:
		tail.seek(tail.get_length())
		tail.store_string("{\"seq\":")
		tail.flush()
		tail.close()
	var fixed: Dictionary = SessionScript.resume(store, mid)
	check("半行日志可恢复", bool(fixed.get("ok", false)), true)
	check("恢复报告截尾", int(fixed.get("truncated", 0)) > 0, true)
	var after_repair: Dictionary = store.load_latest()
	check("修复后无坏尾", int(after_repair.get("truncated", -1)), 0)
	check("修复后序号不变", int(after_repair.get("seq", -1)), s2.seq)

	# ---- 继续推进一步，确认不是靠停在待选里 ---------------------------------
	var seat2: String = str(s2.side_seat(str(s2.state.active_side)))
	var next: Dictionary = s2.submit(ProtoScript.make_command(seat2,
		ProtoScript.new_command_id(), s2.seq, "end_phase", {}))
	check("结算后还能结束阶段", bool(next.get("ok", false)), true)

	# ---- 协议信封 -----------------------------------------------------------
	check("坏版本被拒", bool(ProtoScript.validate({"protocol": 99, "type": "command"}).get("ok", true)), false)
	check("未知类型被拒", bool(ProtoScript.validate({"protocol": 1, "type": "zap"}).get("ok", true)), false)
	check("多余字段被拒", bool(ProtoScript.validate_payload("end_phase", {"x": 1}).get("ok", true)), false)
	check("脚本路径样载荷被拒",
		bool(ProtoScript.validate_payload("move", {"unitIds": ["../x.gd"], "target": "1.1"}).get("ok", true)), false)

	quit(1 if fails > 0 else 0)
