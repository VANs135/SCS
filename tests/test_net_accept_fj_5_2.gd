extends SceneTree

## FJ 5.2 联机验收（裁判会话层）：
## 从开局推到第 10 回合终局，途中由轴心提交 Ju-52 空运、结算，
## 再按待选归属提交 air_choice；最后核对 VP、存档序号和恢复摘要。
##
## 直连/大厅建房、真实 UI 点击与断线重连仍由各自的专项测试覆盖。

const SessionScript = preload("res://scripts/net/match_session.gd")
const StoreScript = preload("res://scripts/net/match_store.gd")
const Proto = preload("res://scripts/net/protocol.gd")

const WORK := "fallschirmjaeger"
const SCEN := "5.2"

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
	var mid := "m_accept_fj_5_1_%d" % int(Time.get_ticks_msec())
	var store = StoreScript.new()
	store.setup("user://net_accept_fj_5_2", mid)
	var game := GameState.new()
	check("载入 FJ 5.2", game.load_work(WORK, SCEN, 5201), true)
	check("开盘无待选", game.setup_active, false)

	var s = SessionScript.new()
	var started: Dictionary = s.setup_new(game, {"a": "axis", "b": "allied"}, store, WORK, SCEN)
	check("开局快照写入", bool(started.get("ok", false)), true)
	if not bool(started.get("ok", false)):
		quit(1)
		return

	var phases := 0
	var answers := 0
	var air_orders := 0
	var air_resolves := 0
	var mid_resume_done := false
	while phases + answers < 600 and not bool(s.state.game_over):
		if not s.decision.is_empty():
			if not _answer_decision(s):
				break
			answers += 1
			continue

		# FJ 空降阶段：先由裁判处理空运订单和待选，不能直接 end_phase。
		if int(s.state.phase) == GameState.Phase.AIR_DROP:
			var c = s.state.airdrop_mod
			if c != null:
				var ctl: Dictionary = c.controls()
				var pending: Dictionary = ctl.get("pending", {})
				if not pending.is_empty():
					if not _answer_air_choice(s, pending):
						break
					answers += 1
					continue
				if bool(ctl.get("planning", false)):
					var order := _find_air_order(s)
					if not order.is_empty():
						var r: Dictionary = s.submit(Proto.make_command("a",
							Proto.new_command_id(), s.seq, "air_plan", order))
						check("空运安排被接受", bool(r.get("ok", false)), true)
						if not bool(r.get("ok", false)):
							print("  code=", r.get("code", ""), " detail=", r.get("detail", ""))
							break
						air_orders += 1
						# 再排一单，覆盖多单结算；没有第二单就结算现有订单。
						var order2 := _find_air_order(s)
						if not order2.is_empty():
							var r2: Dictionary = s.submit(Proto.make_command("a",
								Proto.new_command_id(), s.seq, "air_plan", order2))
							check("第二单空运被接受", bool(r2.get("ok", false)), true)
							if bool(r2.get("ok", false)):
								air_orders += 1
						var resolved: Dictionary = s.submit(Proto.make_command("a",
							Proto.new_command_id(), s.seq, "air_plan_resolve", {}))
						check("空运结算被接受", bool(resolved.get("ok", false)), true)
						if not bool(resolved.get("ok", false)):
							print("  code=", resolved.get("code", ""),
								" detail=", resolved.get("detail", ""))
							break
						air_resolves += 1
						continue

		var side := str(s.state.active_side)
		var seat := str(s.side_seat(side))
		var r3: Dictionary = s.submit(Proto.make_command(seat,
			Proto.new_command_id(), s.seq, "end_phase", {}))
		if not bool(r3.get("ok", false)):
			check("结束阶段 第%d回合 %s" % [int(s.state.turn), side], false, true)
			print("  code=", r3.get("code", ""), " detail=", r3.get("detail", ""))
			break
		phases += 1

		# 第 1 回合推进后做一次中途恢复，验证 FJ 账本跟着快照走。
		if not mid_resume_done and int(s.state.turn) >= 2:
			var again_mid: Dictionary = SessionScript.resume(store, mid)
			check("中途存档可恢复", bool(again_mid.get("ok", false)), true)
			if bool(again_mid.get("ok", false)):
				var s_mid = again_mid.get("session")
				check("中途恢复账本一致",
					str(Proto.digest(s_mid.snapshot().get("state", {}))),
					str(Proto.digest(s.snapshot().get("state", {}))))
				mid_resume_done = true

	check("推进到终局", bool(s.state.game_over), true)
	check("回合推进到剧本末", int(s.state.turn) >= 10, true)
	check("过程中有阶段推进", phases > 0, true)
	check("过程中有空运安排", air_orders > 0, true)
	check("过程中有空运结算", air_resolves > 0, true)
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
	print("  阶段 %d、待选 %d、空运单 %d/%d、序号 %d" % [
		phases, answers, air_orders, air_resolves, int(s.seq)])
	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)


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


func _answer_air_choice(s, pending: Dictionary) -> bool:
	var owner := str(pending.get("side", ""))
	if owner == "":
		owner = "axis"
	var seat := str(s.side_seat(owner))
	var choice := ""
	if str(pending.get("type", "")) == "terrainLoss":
		var units: Array = pending.get("units", [])
		if not units.is_empty():
			choice = str(units[0])
	else:
		var options: Array = pending.get("options", [])
		if not options.is_empty():
			choice = str(options[0])
	var payload := {"choice": choice}
	if pending.get("type", "") == "aaGuns":
		payload = {"choice": "", "choices": [choice]}
	var r: Dictionary = s.submit(Proto.make_command(seat, Proto.new_command_id(), s.seq,
		"air_choice", payload))
	check("空降待选作答 %s" % str(pending.get("type", "")), bool(r.get("ok", false)), true)
	if not bool(r.get("ok", false)):
		print("  code=", r.get("code", ""), " detail=", r.get("detail", ""))
	return bool(r.get("ok", false))


func _find_air_order(s) -> Dictionary:
	var c = s.state.airdrop_mod
	if c == null:
		return {}
	var planned: Dictionary = c.controls().get("planned", {})
	for raw in c.airdrop_roster():
		var uid := str(raw)
		if planned.has(uid):
			continue
		var choices: Dictionary = c.airdrop_choices(uid)
		if choices.is_empty():
			continue
		for mode in choices:
			var mode_id := str(mode)
			for raw_hex in s.state.hexes:
				var hx := str(raw_hex)
				var placed: Dictionary = c.placement(uid, hx,
					mode_id.trim_suffix("_reduced"), mode_id.ends_with("_reduced"))
				if bool(placed.get("ok", false)):
					return {"uid": uid, "hex": hx, "choice": mode_id}
	return {}

