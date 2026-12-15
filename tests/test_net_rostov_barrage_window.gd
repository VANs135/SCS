extends SceneTree

## ROS 1.6b/1.6e：苏军先宣布炮击（不掷骰），德军可在此期间点空军栏插入空袭；
## 插入结束后苏军再结算。覆盖命令锁、直接空袭被拒、快照恢复与结算。
##
## 运行：godot --headless --path . --script tests/test_net_rostov_barrage_window.gd

const SessionScript = preload("res://scripts/net/match_session.gd")
const ProtoScript = preload("res://scripts/net/protocol.gd")
const HexGridScript = preload("res://scripts/core/hexgrid.gd")

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _cmd(s, seat: String, kind: String, payload: Dictionary = {}) -> Dictionary:
	return s.submit(ProtoScript.make_command(seat, ProtoScript.new_command_id(),
		s.seq, kind, payload))


func _answer_decisions(s) -> int:
	var answered := 0
	while not s.decision.is_empty() and answered < 20:
		var kind := str(s.decision.get("kind", ""))
		var owner := str(s.decision.get("owner", ""))
		var seat := str(s.side_seat(owner))
		var options: Dictionary = s.decision.get("options", {})
		var choice := {}
		if kind == "step_loss":
			var units: Array = options.get("units", [])
			if units.is_empty():
				break
			choice = {"unit": str((units[0] as Dictionary).get("uid", ""))}
		else:
			break
		var r: Dictionary = s.submit(ProtoScript.make_answer(seat,
			str(s.decision.get("id", "")), s.seq, kind, choice))
		if not bool(r.get("ok", false)):
			break
		answered += 1
	return answered


func _find_soviet_gun(state) -> Array:
	for raw in state.unit_state:
		var uid := str(raw)
		if not state.is_alive(uid) or state.unit_side(uid) != "soviet":
			continue
		var targets: Array = state.barrage_targets(uid)
		if not targets.is_empty():
			return [uid, str(targets[0])]
	return ["", ""]


## 2.2 开局苏军炮兵离德军较远；把一枚德军算子挪到苏军炮兵相邻格，
## 让 1.6b 反应窗测试不必依赖剧本固定初设的距离。
func _place_axis_adjacent(state) -> String:
	var gun := ""
	for raw in state.unit_state:
		var uid := str(raw)
		if state.is_alive(uid) and state.unit_side(uid) == "soviet" \
				and state.effective_barrage(uid) > 0:
			gun = uid
			break
	var axis_uid := ""
	for raw in state.unit_state:
		var uid := str(raw)
		if state.is_alive(uid) and state.unit_side(uid) == "axis":
			axis_uid = uid
			break
	if gun == "" or axis_uid == "":
		return ""
	var gun_hx := str(state.unit_state[gun].get("hex", ""))
	var all_hexes: Array = state.hexes.keys() if state.hexes is Dictionary else []
	for raw in all_hexes:
		var hx := str(raw)
		if HexGridScript.distance(gun_hx, hx) == 1:
			state.unit_state[axis_uid]["hex"] = hx
			state.drop_zoc_cache()
			if not state.barrage_targets(gun).is_empty():
				return gun
	return ""


func _run() -> void:
	check("barrage_begin 载荷校验", bool(ProtoScript.validate_payload("barrage_begin",
		{"target": "28.19", "units": ["C005"]}).get("ok", false)), true)
	check("barrage_begin 缺单元被拒", bool(ProtoScript.validate_payload("barrage_begin",
		{"target": "28.19", "units": []}).get("ok", false)), false)
	check("barrage_resolve 空载荷通过", bool(ProtoScript.validate_payload("barrage_resolve",
		{}).get("ok", false)), true)
	check("barrage_resolve 多余键被拒", bool(ProtoScript.validate_payload("barrage_resolve",
		{"target": "28.19"}).get("ok", false)), false)

	var st := GameState.new()
	check("罗斯托夫 2.2 载入", st.load_work("rostov-41", "2.2", 2026), true)
	st.setup_active = false
	st.active_side = "soviet"
	st.phase = GameState.Phase.BARRAGE
	st.begin_phase()
	st.barrage.air_available["axis"] = 2
	st.barrage.air_used["axis"] = 0
	st.barrage.air_used_key = ""
	_place_axis_adjacent(st)
	var found := _find_soviet_gun(st)
	var gun := str(found[0])
	var target := str(found[1])
	check("苏军有可炮击的炮与目标", gun != "" and target != "", true)
	if gun == "" or target == "":
		print("\n%d failed" % fails)
		quit(1)
		return

	var s = SessionScript.new()
	check("会话开局", bool(s.setup_new(st, {"a": "soviet", "b": "axis"}, null,
		"rostov-41", "2.2").get("ok", false)), true)

	# 1) 苏军宣布炮击：只登记、不掷骰、不推进炮击计数。
	var before_counts := int(st.barrage.counts.get(target, 0))
	var begin: Dictionary = _cmd(s, "a", "barrage_begin",
		{"target": target, "units": [gun]})
	check("苏军宣布炮击被接受", bool(begin.get("ok", false)), true)
	check("宣布推进序号", s.seq, 1)
	check("宣布后尚未结算", int(st.barrage.counts.get(target, 0)), before_counts)
	check("裁判记录待结算炮击", str(s.pending_barrage.get("target", "")), target)
	check("待结算方是苏军", str(s.pending_barrage.get("side", "")), "soviet")
	var va: Dictionary = begin.get("messages", {}).get("a", {}).get("view", {})
	var vb: Dictionary = begin.get("messages", {}).get("b", {}).get("view", {})
	check("苏军视图带待结算炮击", str(va.get("pendingBarrage", {}).get("target", "")), target)
	check("德军视图带待结算炮击", str(vb.get("pendingBarrage", {}).get("target", "")), target)
	check("视图不泄露对手待选", (vb.get("decision", {}) as Dictionary).is_empty(), true)

	# 2) 尚未结算时，原行动方的其他命令全部锁住。
	var locked_end: Dictionary = _cmd(s, "a", "end_phase", {})
	check("待结算时苏军不能结束阶段", str(locked_end.get("code", "")), ProtoScript.ERR_ILLEGAL)
	var locked_again: Dictionary = _cmd(s, "a", "barrage_begin",
		{"target": target, "units": [gun]})
	check("待结算时不能重复宣布", str(locked_again.get("code", "")), ProtoScript.ERR_ILLEGAL)
	var wrong_resolve: Dictionary = _cmd(s, "b", "barrage_resolve", {})
	check("德军不能替苏军结算", str(wrong_resolve.get("code", "")), ProtoScript.ERR_WRONG_SEAT)

	# 3) 德军不经空军栏直接发 air_strike 被拒；先插入再打空袭才接受。
	var direct: Dictionary = _cmd(s, "b", "air_strike",
		{"target": target, "count": 1})
	check("待结算时德军直接空袭被拒", str(direct.get("code", "")), ProtoScript.ERR_ILLEGAL)
	var ins: Dictionary = _cmd(s, "b", "air_interrupt_begin", {})
	check("待结算时德军可插入空袭", bool(ins.get("ok", false)), true)
	check("插入态建立", str(s.interrupt.get("side", "")), "axis")
	check("待结算炮击在插入期间保留", str(s.pending_barrage.get("target", "")), target)
	var locked_resolve: Dictionary = _cmd(s, "a", "barrage_resolve", {})
	check("插入期间苏军不能结算炮击", str(locked_resolve.get("code", "")), ProtoScript.ERR_ILLEGAL)

	var air_targets: Array = s.state.air_targets("axis")
	check("德军有空袭目标", air_targets.is_empty(), false)
	var gun_hx := str(st.unit_state.get(gun, {}).get("hex", ""))
	check("德军可把宣布炮击的苏军炮兵格列为空袭目标", air_targets.has(gun_hx), true)
	var air_target := ""
	for raw in air_targets:
		if str(raw) != gun_hx:
			air_target = str(raw)
			break
	if air_target == "" and not air_targets.is_empty():
		air_target = str(air_targets[0])
	if air_target != "":
		var strike: Dictionary = _cmd(s, "b", "air_strike",
			{"target": air_target, "count": 1})
		check("插入期间空袭被接受", bool(strike.get("ok", false)), true)
		_answer_decisions(s)
	check("空袭不消耗待结算炮击", str(s.pending_barrage.get("target", "")), target)

	var end_ins: Dictionary = _cmd(s, "b", "air_interrupt_end", {})
	check("德军结束插入", bool(end_ins.get("ok", false)), true)
	check("插入态清空", s.interrupt.is_empty(), true)
	check("插入结束后待结算炮击仍在", str(s.pending_barrage.get("target", "")), target)

	# 4) 快照写入/恢复保留待结算炮击，避免断线重连丢反应窗。
	var snap: Dictionary = s.snapshot()
	check("快照带待结算炮击", str(snap.get("pendingBarrage", {}).get("target", "")), target)
	s.pending_barrage = {}
	s._restore(snap)
	check("恢复后待结算炮击仍在", str(s.pending_barrage.get("target", "")), target)
	check("恢复后序号一致", s.seq, int(snap.get("seq", -1)))

	# 5) 苏军点“结算炮击”才真正掷骰并清空待结算状态。
	var counts_pre := int(st.barrage.counts.get(target, 0))
	var resolve: Dictionary = _cmd(s, "a", "barrage_resolve", {})
	check("苏军结算炮击被接受", bool(resolve.get("ok", false)), true)
	check("结算后待结算清空", s.pending_barrage.is_empty(), true)
	check("结算推进序号", s.seq, 5)
	check("宣告的炮兵完成一发结算",
		int(st.barrage.counts.get(target, 0)) - counts_pre, 1)
	# 结算可能触发炮击减损待选；答完后苏军才能结束阶段。
	_answer_decisions(s)
	if s.decision.is_empty():
		var after: Dictionary = _cmd(s, "a", "end_phase", {})
		check("结算后苏军可继续行动", bool(after.get("ok", false)), true)

	# 6) 旧原子 barrage 命令保持兼容（非反应窗客户端仍可用）。
	var st2 := GameState.new()
	st2.load_work("rostov-41", "2.2", 2027)
	st2.setup_active = false
	st2.active_side = "soviet"
	st2.phase = GameState.Phase.BARRAGE
	st2.begin_phase()
	_place_axis_adjacent(st2)
	var found2 := _find_soviet_gun(st2)
	var s2 = SessionScript.new()
	s2.setup_new(st2, {"a": "soviet", "b": "axis"}, null, "rostov-41", "2.2")
	var legacy: Dictionary = s2.submit(ProtoScript.make_command("a",
		ProtoScript.new_command_id(), 0, "barrage",
		{"target": str(found2[1]), "units": [str(found2[0])]}))
	check("旧 barrage 原子命令仍可用", bool(legacy.get("ok", false)), true)
	check("旧命令不留下待结算", s2.pending_barrage.is_empty(), true)

	print("\n%d failed" % fails)
	quit(0 if fails == 0 else 1)


func _init() -> void:
	call_deferred("_run")