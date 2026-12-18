extends SceneTree

## 联机终局界面：FJ 5.2/5.3 与 INS 5.4 真跑到终局后，两个席位必须看到
## 同一份胜负结论；窗口标题、正文、按钮和“回主菜单”动作都要固定。
##
## 终局状态由 MatchSession 推进得到，不在 UI 里伪造 game_over；UI 只负责
## 把裁判给出的终局快照显示成同一张结算窗。

const SessionScript = preload("res://scripts/net/match_session.gd")
const StoreScript = preload("res://scripts/net/match_store.gd")
const Proto = preload("res://scripts/net/protocol.gd")

var fails := 0
var passes := 0


class FakeClient:
	var seq := 1
	var last_error := ""
	var seat := "a"
	var side := "axis"
	var view: Dictionary = {}
	var decision: Dictionary = {}

	func poll() -> void:
		pass


class FakeGuest:
	var status := "ready"
	var seat := "a"
	var client = FakeClient.new()

	func poll() -> void:
		pass

	func submit(_kind: String, _payload: Dictionary) -> Dictionary:
		return {"ok": true}

	func answer(_kind: String, _choice: Dictionary) -> Dictionary:
		return {"ok": true}


func check(label: String, got, want) -> void:
	if got == want:
		passes += 1
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _make_app(work: String, scenario: String, side: String) -> Dictionary:
	var app = load("res://main.tscn").instantiate()
	var fake = FakeGuest.new()
	app.work_id = work
	app.scenario_id = scenario
	app.game_mode = "NET"
	app.net_guest = fake
	app.local_side = side
	root.add_child(app)
	await process_frame
	await process_frame
	return {"app": app, "fake": fake}


func _record(label: String, work: String, scenario: String, side: String,
		body: String) -> void:
	var flat := body.replace("\n", " / ")
	print("GAME_OVER_RECORD %s work=%s scenario=%s side=%s summary=%s" % [
		label, work, scenario, side, flat])


func _run() -> void:
	var cases := [
		{"label": "FJ 5.1", "work": "fallschirmjaeger", "scenario": "5.1",
			"seats": {"a": "axis", "b": "allied"}, "sides": ["axis", "allied"], "seed": 5101},
		{"label": "FJ 5.2", "work": "fallschirmjaeger", "scenario": "5.2",
			"seats": {"a": "axis", "b": "allied"}, "sides": ["axis", "allied"], "seed": 5201},
		{"label": "FJ 5.3", "work": "fallschirmjaeger", "scenario": "5.3",
			"seats": {"a": "axis", "b": "allied"}, "sides": ["axis", "allied"], "seed": 5301},
		{"label": "INS 5.4", "work": "it-never-snows", "scenario": "5.4",
			"seats": {"a": "allied", "b": "german"}, "sides": ["allied", "german"], "seed": 5401},
	]
	for c in cases:
		var work := str(c["work"])
		var scenario := str(c["scenario"])
		var session: Dictionary = _run_to_game_over(work, scenario,
			c["seats"], int(c["seed"]))
		check("%s 裁判推进到终局" % str(c["label"]),
			bool(session.get("ok", false)), true)
		if not bool(session.get("ok", false)):
			print("  ", str(c["label"]), " session error=", session.get("error", ""))
			continue
		var st: GameState = session["state"]
		var made: Dictionary = await _make_app(work, scenario, str(c["sides"][0]))
		if made.is_empty():
			check("%s 终局盘面载入" % str(c["label"]), false, true)
			continue
		var app = made["app"]
		app.state = st
		app._show_game_over()
		var summary := str(st.vp_summary())
		check("%s 终局窗打开" % str(c["label"]), app.dialog.visible, true)
		check("%s 终局标题" % str(c["label"]),
			str(app.dialog_title.text).begins_with("★ 游戏结束"), true)
		check("%s 正文等于比分结论" % str(c["label"]),
			str(app.dialog_body.text), summary)
		check("%s 正文非进行中" % str(c["label"]),
			summary != "" and not summary.begins_with("进行中"), true)
		check("%s 只留回主菜单" % str(c["label"]), app.dialog_ok.text, "回主菜单")
		check("%s 确认动作回主菜单" % str(c["label"]), app._dialog_exits, true)
		_record(str(c["label"]), work, scenario, str(c["sides"][0]), summary)

		app.local_side = str(c["sides"][1])
		app._show_game_over()
		check("%s 另一席位同一结论" % str(c["label"]),
			str(app.dialog_body.text), summary)
		_record(str(c["label"]), work, scenario, str(c["sides"][1]),
			str(app.dialog_body.text))
		app.queue_free()
		await process_frame
		await process_frame

	print("\n%d passed, %d failed" % [passes, fails])
	quit(0 if fails == 0 else 1)


## 用裁判会话把一局推到 game_over；只处理联机验收需要的通用待选和空降。
func _run_to_game_over(work: String, scenario: String, seats: Dictionary,
		seed: int) -> Dictionary:
	var mid := "m_game_over_%s_%s_%d" % [work, scenario, Time.get_ticks_usec()]
	var store = StoreScript.new()
	store.setup("user://net_game_over_ui", mid)
	var game := GameState.new()
	if not game.load_work(work, scenario, seed):
		return {"ok": false, "error": "load_work"}
	var s = SessionScript.new()
	var started: Dictionary = s.setup_new(game, seats, store, work, scenario)
	if not bool(started.get("ok", false)):
		return {"ok": false, "error": str(started.get("error", "setup"))}
	var guard := 0
	while guard < 1500 and not bool(s.state.game_over):
		guard += 1
		if not s.decision.is_empty():
			if not _answer_decision(s):
				return {"ok": false, "error": "decision"}
			continue
		if int(s.state.phase) == GameState.Phase.AIR_DROP:
			var air_seq := int(s.seq)
			var air_ok := true
			if work == "fallschirmjaeger":
				air_ok = _handle_fj_air(s)
			else:
				air_ok = _handle_ins_air(s)
			if not air_ok:
				return {"ok": false, "error": "air"}
			# 只有真的提交了空降/待选才继续循环；没有可做的动作就让
			# 后面的 end_phase 推进阶段，避免在 AIR_DROP 里空转。
			if int(s.seq) != air_seq:
				continue
		var side := str(s.state.active_side)
		var seat := str(s.side_seat(side))
		var r: Dictionary = s.submit(Proto.make_command(seat,
			Proto.new_command_id(), s.seq, "end_phase", {}))
		if not bool(r.get("ok", false)):
			print("  end_phase failed code=", r.get("code", ""),
				" detail=", r.get("detail", ""))
			return {"ok": false, "error": "end_phase"}
	store.release_lock()
	if not bool(s.state.game_over):
		var air_info := {}
		if s.state.airdrop_mod != null:
			air_info = s.state.airdrop_mod.controls()
		print("  guard stop turn=%d phase=%d side=%s decision=%s air=%s" % [
			int(s.state.turn), int(s.state.phase), str(s.state.active_side),
			str(s.decision.get("kind", "")), str(air_info)])
	return {"ok": bool(s.state.game_over), "state": s.state, "session": s}


func _handle_fj_air(s) -> bool:
	var c = s.state.airdrop_mod
	if c == null:
		return true
	var ctl: Dictionary = c.controls()
	var pending: Dictionary = ctl.get("pending", {})
	if not pending.is_empty():
		return _answer_air_choice(s, pending)
	if not bool(ctl.get("planning", false)):
		return true
	var order := _find_air_order(s)
	if order.is_empty():
		return true
	var r: Dictionary = s.submit(Proto.make_command("a",
		Proto.new_command_id(), s.seq, "air_plan", order))
	if not bool(r.get("ok", false)):
		print("  air_plan failed code=", r.get("code", ""),
			" detail=", r.get("detail", ""))
		return false
	# 尽量排第二单，覆盖多单结算；没有就结算现有订单。
	var order2 := _find_air_order(s)
	if not order2.is_empty():
		var r2: Dictionary = s.submit(Proto.make_command("a",
			Proto.new_command_id(), s.seq, "air_plan", order2))
		if not bool(r2.get("ok", false)):
			print("  air_plan2 failed code=", r2.get("code", ""),
				" detail=", r2.get("detail", ""))
			return false
	var resolved: Dictionary = s.submit(Proto.make_command("a",
		Proto.new_command_id(), s.seq, "air_plan_resolve", {}))
	if not bool(resolved.get("ok", false)):
		print("  air_plan_resolve failed code=", resolved.get("code", ""),
			" detail=", resolved.get("detail", ""))
		return false
	return true


func _handle_ins_air(s) -> bool:
	var pend: Dictionary = s.state.airdrop_pending()
	if not pend.is_empty():
		var options: Array = pend.get("options", [])
		if options.is_empty():
			return false
		var adj: Dictionary = s.submit(Proto.make_command("a",
			Proto.new_command_id(), s.seq, "air_adjust", {"hex": str(options[0])}))
		if not bool(adj.get("ok", false)):
			print("  air_adjust failed code=", adj.get("code", ""),
				" detail=", adj.get("detail", ""))
			return false
		return true
	var roster: Array = s.state.airdrop_roster()
	if not roster.is_empty():
		var drop: Dictionary = s.submit(Proto.make_command("a",
			Proto.new_command_id(), s.seq, "air_drop", {"uid": _roster_uid(roster[0])}))
		if not bool(drop.get("ok", false)):
			print("  air_drop failed code=", drop.get("code", ""),
				" detail=", drop.get("detail", ""))
			return false
	return true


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
	if not bool(ans.get("ok", false)):
		print("  answer ", kind, " failed code=", ans.get("code", ""),
			" detail=", ans.get("detail", ""))
		return false
	return true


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
		if units.is_empty():
			print("  terrainLoss pending has no units: ", pending)
			return false
		choice = str(units[0])
	else:
		var options: Array = pending.get("options", [])
		# 飘散/防空待选没有合法格时，空 choice 就是“中止/放弃”；
		# 有高亮格就选第一格。
		choice = str(options[0]) if not options.is_empty() else ""
	var payload := {"choice": choice}
	# 防空与本地一致：先点格进 aaGuns，再在炮卡窗整批开火。
	if str(pending.get("type", "")) == "aaGuns":
		payload = {"choice": "", "choices": pending.get("options", [])}
	var r: Dictionary = s.submit(Proto.make_command(seat, Proto.new_command_id(), s.seq,
		"air_choice", payload))
	if not bool(r.get("ok", false)):
		print("  air_choice failed code=", r.get("code", ""),
			" detail=", r.get("detail", ""))
		return false
	return true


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


func _roster_uid(raw) -> String:
	if raw is Dictionary:
		return str((raw as Dictionary).get("uid", ""))
	return str(raw)