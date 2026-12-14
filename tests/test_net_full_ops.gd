extends SceneTree

## 罗斯托夫 2.2 带实战操作的全四回合：第 1 回合苏军先做一次真实移动，
## 再在 28.11 发起战斗，由两席分别完成战损、逐格撤退和推进，之后继续
## 推进到终局。用来补上 test_net_full_scenario 只结束阶段的空白。

const SessionScript = preload("res://scripts/net/match_session.gd")
const StoreScript = preload("res://scripts/net/match_store.gd")
const Proto = preload("res://scripts/net/protocol.gd")

const TARGET := "28.11"
const ATTACKERS := ["C121", "C122", "C123"]
const DEFENDER := "C004"
const WORK := "rostov-41"
const SCENARIO := "2.2"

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


func _occupied(state) -> Dictionary:
	var out := {}
	for uid in state.unit_state:
		if state.is_alive(str(uid)):
			out[str(state.unit_state[uid].get("hex", ""))] = true
	return out


func _run() -> void:
	var mid := "m_fullops_%d" % int(Time.get_ticks_msec())
	var store = StoreScript.new()
	store.setup("user://net_full_ops", mid)
	var game := GameState.new()
	check("罗斯托夫 2.2 载入", game.load_work(WORK, SCENARIO, 23), true)
	var s = SessionScript.new()
	var started: Dictionary = s.setup_new(game, {"a": "soviet", "b": "axis"},
		store, WORK, SCENARIO)
	check("开局快照写入", bool(started.get("ok", false)), true)
	check("首回合先手", str(s.state.active_side), "soviet")

	# ---- 真实移动：找一个不会撞上敌军/友军堆叠的苏军单位 -----------------
	var moved_uid := ""
	var moved_to := ""
	var occupied: Dictionary = _occupied(s.state)
	for uid in s.state.unit_state:
		if moved_uid != "":
			break
		var raw := str(uid)
		if not s.state.is_alive(raw) or str(s.state.unit_side(raw)) != "soviet":
			continue
		if ATTACKERS.has(raw):
			continue
		var from := str(s.state.unit_state[raw].get("hex", ""))
		for hx in s.state.reachable(raw):
			var to := str(hx)
			if to == from or occupied.has(to):
				continue
			if not s.state.enemy_units_at(to, "soviet").is_empty():
				continue
			moved_uid = raw
			moved_to = to
			break
	if moved_uid != "":
		var mv: Dictionary = s.submit(Proto.make_command("a", Proto.new_command_id(),
			s.seq, "move", {"target": moved_to, "unitIds": [moved_uid]}))
		check("苏军真实移动被接受", bool(mv.get("ok", false)), true)
		check("移动后单位在新格", str(s.state.unit_state[moved_uid].get("hex", ""))
			if bool(mv.get("ok", false)) else "", moved_to)
	else:
		print("SKIP  没有可用的空地移动目标")

	# ---- 推进到苏军战斗阶段 -------------------------------------------------
	var guard := 0
	while guard < 12 and not (str(s.state.active_side) == "soviet" \
			and int(s.state.phase) == GameState.Phase.COMBAT):
		var seat := s.side_seat(str(s.state.active_side))
		var r: Dictionary = s.submit(Proto.make_command(seat,
			Proto.new_command_id(), s.seq, "end_phase", {}))
		check("推进到战斗 #%d" % guard, bool(r.get("ok", false)), true)
		if not bool(r.get("ok", false)):
			break
		guard += 1
	check("到达苏军战斗阶段", int(s.state.phase), GameState.Phase.COMBAT)

	# ---- 真实战斗：与 M1 相同的 28.11 攻击 --------------------------------
	var seq_before := int(s.seq)
	var combat: Dictionary = s.submit(Proto.make_command("a",
		Proto.new_command_id(), s.seq, "combat",
		{"target": TARGET, "attackers": ATTACKERS}))
	check("战斗命令被接受", bool(combat.get("ok", false)), true)
	check("战斗推进序号", s.seq, seq_before + 1)
	if not bool(combat.get("ok", false)):
		print("\n%d passed, %d failed" % [pass_n, fail_n])
		quit(1)
		return

	var dec: Dictionary = s.decision.duplicate(true)
	check("战斗产生守方待选", str(dec.get("kind", "")), "combat_loss")
	check("待选归德军席", str(dec.get("owner", "")), "axis")
	if str(dec.get("kind", "")) == "combat_loss":
		var ans: Dictionary = s.submit(Proto.make_answer("b", str(dec.get("id", "")),
			s.seq, "combat_loss", {"units": [DEFENDER], "steps": 2}))
		check("守方战损答复被接受", bool(ans.get("ok", false)), true)
		check("C004 减损一面", bool(s.state.unit_state[DEFENDER].get("step_loss", false)), true)

	var hops := 0
	while hops < 4 and str(s.decision.get("kind", "")) == "retreat_hop":
		var one: Dictionary = s.decision.get("options", {}).get("units", [])[0]
		var uid := str(one.get("uid", ""))
		var origin := str(s.decision.get("options", {}).get("origin", ""))
		var cands: Array = one.get("hexes", [])
		var hex := str(cands[0]) if not cands.is_empty() else ""
		if int(s.decision.get("options", {}).get("step", 0)) + 1 \
				< int(s.decision.get("options", {}).get("steps", 0)):
			for c in cands:
				if str(c) != hex and not s.state.retreat_next_hexes(uid, origin, str(c)).is_empty():
					hex = str(c)
					break
		var hr: Dictionary = s.submit(Proto.make_answer("b", str(s.decision.get("id", "")),
			s.seq, "retreat_hop", {"paths": {uid: hex}}))
		check("逐格撤退第 %d 步" % (hops + 1), bool(hr.get("ok", false)), true)
		hops += 1
		if str(s.decision.get("kind", "")) == "retreat_loss":
			var rl: Dictionary = s.decision.duplicate(true)
			var order: Array = []
			for u in rl.get("options", {}).get("units", []):
				for i in int(u.get("capacity", 0)):
					if order.size() < int(rl.get("options", {}).get("count", 0)):
						order.append(str(u.get("uid", "")))
			var rr: Dictionary = s.submit(Proto.make_answer("b", str(rl.get("id", "")),
				s.seq, "retreat_loss", {"order": order}))
			check("撤退折损答复被接受", bool(rr.get("ok", false)), true)
	check("战斗撤退走完两格", hops, 2)
	check("C004 已离开目标格", str(s.state.unit_state[DEFENDER].get("hex", "")) != TARGET, true)

	if str(s.decision.get("kind", "")) == "advance":
		var adv_units: Array = s.decision.get("options", {}).get("units", [])
		var pick := str((adv_units[0] as Dictionary).get("uid", "")) if not adv_units.is_empty() else ""
		var ar: Dictionary = s.submit(Proto.make_answer("a", str(s.decision.get("id", "")),
			s.seq, "advance", {"units": [] if pick == "" else [pick]}))
		check("攻方推进被接受", bool(ar.get("ok", false)), true)
		if pick != "":
			check("推进进入目标格", str(s.state.unit_state[pick].get("hex", "")), TARGET)
	else:
		check("本场战斗没有可推进部队", true, true)
	check("战斗收束", s.combat.is_empty(), true)
	check("战斗后无残留待选", s.decision.is_empty(), true)

	# ---- 轴心回合的真实炮击：找一个当前可打的炮，完成一次宣告+结算 ------
	guard = 0
	var reinforcements := 0
	var barrage_done := false
	while guard < 100 and not bool(s.state.game_over):
		if not s.decision.is_empty():
			if str(s.decision.get("kind", "")) == "step_loss":
				var su: Array = s.decision.get("options", {}).get("units", [])
				if not su.is_empty():
					var sres: Dictionary = s.submit(Proto.make_answer(
						str(s.side_seat(str(s.decision.get("owner", "")))),
						str(s.decision.get("id", "")), s.seq, "step_loss",
						{"unit": str((su[0] as Dictionary).get("uid", ""))}))
					check("炮击减损选择被接受", bool(sres.get("ok", false)), true)
					continue
			check("后续待选仍是增援", str(s.decision.get("kind", "")), "reinforcement")
			var groups: Array = (s.decision.get("options", {}) as Dictionary).get("groups", [])
			check("增援有可答组", not groups.is_empty(), true)
			if groups.is_empty():
				break
			var ans: Dictionary = s.submit(Proto.make_answer(
				str(s.side_seat(str(s.decision.get("owner", "")))), str(s.decision.get("id", "")),
				s.seq, "reinforcement", {"index": int(groups[0].get("index", 0)),
				"action": "enter"}))
			check("后续增援进场", bool(ans.get("ok", false)), true)
			if not bool(ans.get("ok", false)):
				break
			reinforcements += 1
			continue
		if not barrage_done and str(s.state.active_side) == "axis" \
				and int(s.state.phase) in [GameState.Phase.PRE_BARRAGE, GameState.Phase.BARRAGE]:
			var gun := ""
			var btarget := ""
			for uid in s.state.unit_state:
				var raw := str(uid)
				if not s.state.is_alive(raw) or str(s.state.unit_side(raw)) != "axis":
					continue
				var bt: Array = s.state.barrage_targets(raw)
				if not bt.is_empty():
					gun = raw
					btarget = str(bt[0])
					break
			if gun != "" and btarget != "":
				var br: Dictionary = s.submit(Proto.make_command("b",
					Proto.new_command_id(), s.seq, "barrage",
					{"target": btarget, "units": [gun]}))
				check("轴心炮击被接受", bool(br.get("ok", false)), true)
				barrage_done = bool(br.get("ok", false))
			else:
				print("SKIP  当前炮击阶段没有可用炮")
				barrage_done = true
			continue
		var seat := str(s.side_seat(str(s.state.active_side)))
		var r: Dictionary = s.submit(Proto.make_command(seat, Proto.new_command_id(),
			s.seq, "end_phase", {}))
		check("终局推进 #%d" % guard, bool(r.get("ok", false)), true)
		if not bool(r.get("ok", false)):
			break
		guard += 1
	check("全四回合推进完成", bool(s.state.game_over), true)
	check("后续增援有处理", reinforcements > 0, true)
	check("终局无残留待选", s.decision.is_empty(), true)
	check("终局 VP 可算", not s.state.compute_vp().is_empty(), true)
	var vp: Dictionary = s.state.compute_vp()
	check("终局有胜负结论", str(s.state.vp_summary()) != "" and
		not str(s.state.vp_summary()).begins_with("进行中"), true)
	check("终局按剧本回合结束", int(s.state.turn) >= int(s.state.scenario.get("lastTurn", 4)), true)

	var loaded: Dictionary = store.load_latest()
	check("长局存档可读", int(loaded.get("seq", -1)), int(s.seq))
	var again: Dictionary = SessionScript.resume(store, mid)
	check("终局存档可恢复", bool(again.get("ok", false)), true)
	if bool(again.get("ok", false)):
		var s2 = again.get("session")
		check("恢复后仍终局", bool(s2.state.game_over), true)
		check("恢复后回合一致", int(s2.state.turn), int(s.state.turn))
		check("恢复后无残留待选", s2.decision.is_empty(), true)

	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
