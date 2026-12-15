extends SceneTree

## INS 12 剧本联机终局 UI 验收：
## 裁判会话真跑到 game_over 后，把各席位 view 通过真实 _net_poll / ViewMirror
## 下发到两个独立盘面实例，确认不靠手动调 _show_game_over 也会自动弹出
## 同一份胜负结论，标题/正文/按钮/回主菜单动作一致。
##
## 运行：godot --headless --path . --script res://tests/test_net_ins_all_terminal_ui.gd
## 可只跑部分剧本：... -- 5.1 5.4 5.8

const SessionScript = preload("res://scripts/net/match_session.gd")
const Proto = preload("res://scripts/net/protocol.gd")

const WORK := "it-never-snows"
const ALL_SCENARIOS := ["5.1", "5.2", "5.3", "5.4", "5.5", "5.6",
	"5.7", "5.8", "5.9", "5.10", "5.11", "5.12"]

var fails := 0
var passes := 0


class FakeClient:
	var seq := 1
	var last_error := ""
	var seat := "a"
	var side := "allied"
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


func _make_app(sid: String, seat: String, side: String) -> Dictionary:
	var app = load("res://main.tscn").instantiate()
	var fake = FakeGuest.new()
	fake.seat = seat
	fake.client.seat = seat
	fake.client.side = side
	app.work_id = WORK
	app.scenario_id = sid
	app.game_mode = "NET"
	app.net_guest = fake
	app.local_side = side
	root.add_child(app)
	await process_frame
	await process_frame
	return {"app": app, "fake": fake}


func _run() -> void:
	var wanted: Array = []
	for arg in OS.get_cmdline_user_args():
		if ALL_SCENARIOS.has(str(arg)):
			wanted.append(str(arg))
	if wanted.is_empty():
		wanted = ALL_SCENARIOS
	for sid in wanted:
		print("\n=== INS %s 联机终局 UI ===" % str(sid))
		await _check_scenario(str(sid))
	print("\n%d passed, %d failed" % [passes, fails])
	quit(0 if fails == 0 else 1)


func _check_scenario(sid: String) -> void:
	var seed_value := 5000 + int(sid.replace(".", ""))
	var session: Dictionary = _run_to_game_over(sid, seed_value)
	check("INS %s 裁判推进到终局" % sid, bool(session.get("ok", false)), true)
	if not bool(session.get("ok", false)):
		print("  session error=", session.get("error", ""))
		return
	var s = session["session"]
	var st: GameState = s.state
	var summary := str(st.vp_summary())
	check("INS %s 终局结论非进行中" % sid,
		summary != "" and not summary.begins_with("进行中"), true)

	for side_info in [["a", "allied"], ["b", "german"]]:
		var seat := str(side_info[0])
		var side := str(side_info[1])
		var made: Dictionary = await _make_app(sid, seat, side)
		var app = made["app"]
		var fake = made["fake"]
		var view: Dictionary = s.view_for(seat)
		check("INS %s %s 终局视图带 gameOver" % [sid, side],
			bool(view.get("gameOver", false)), true)
		fake.client.seq = int(s.seq)
		fake.client.view = view
		fake.client.decision = (view.get("decision", {}) as Dictionary).duplicate(true)
		app._net_reset_view_cache()
		app._net_poll()
		await process_frame
		check("INS %s %s 自动弹出终局窗" % [sid, side], app.dialog.visible, true)
		check("INS %s %s 终局标题" % [sid, side],
			str(app.dialog_title.text).begins_with("★ 游戏结束"), true)
		check("INS %s %s 正文等于比分结论" % [sid, side],
			str(app.dialog_body.text), summary)
		check("INS %s %s 只留回主菜单" % [sid, side], app.dialog_ok.text, "回主菜单")
		check("INS %s %s 确认动作回主菜单" % [sid, side], bool(app._dialog_exits), true)
		check("INS %s %s 盘面镜像为终局" % [sid, side], bool(app.state.game_over), true)
		print("GAME_OVER_RECORD INS %s work=%s scenario=%s side=%s summary=%s" % [
			sid, WORK, sid, side, summary.replace("\n", " / ")])
		app.queue_free()
		await process_frame
		await process_frame


func _handle_open_gate(sid: String, seed_value: int) -> Dictionary:
	var game := GameState.new()
	if not game.load_work(WORK, sid, seed_value):
		return {"ok": false, "error": "load_work"}
	var s = SessionScript.new()
	var started: Dictionary = s.setup_new(game, {"a": "allied", "b": "german"}, null, WORK, sid)
	if not bool(started.get("ok", false)):
		return {"ok": false, "error": str(started.get("error", "setup"))}
	if bool(s.state.dz_active):
		if str(s.state.dz_mode) == "planned":
			var h: Dictionary = _cmd(s, "a", "air_dz_historical", {})
			if not bool(h.get("ok", false)):
				return {"ok": false, "error": "air_dz_historical"}
			var c: Dictionary = _cmd(s, "a", "air_dz_confirm", {})
			if not bool(c.get("ok", false)):
				return {"ok": false, "error": "air_dz_confirm"}
		elif str(s.state.dz_alt_marker) != "":
			var opts: Array = s.state.dz_alt_options
			if opts.is_empty():
				return {"ok": false, "error": "dz_alt_options empty"}
			var p: Dictionary = _cmd(s, "a", "air_dz_place",
				{"marker": str(s.state.dz_alt_marker), "hex": str(opts[1])})
			if not bool(p.get("ok", false)):
				return {"ok": false, "error": "air_dz_place"}
		elif str(s.state.dz_mode) == "choice":
			var ch: Dictionary = _cmd(s, "a", "air_dz_choose", {"choice": "historical"})
			if not bool(ch.get("ok", false)):
				return {"ok": false, "error": "air_dz_choose"}
			if bool(s.state.dz_active) and str(s.state.dz_alt_marker) != "":
				var opts2: Array = s.state.dz_alt_options
				if opts2.is_empty():
					return {"ok": false, "error": "dz_alt_options empty after choice"}
				var p2: Dictionary = _cmd(s, "a", "air_dz_place",
					{"marker": str(s.state.dz_alt_marker), "hex": str(opts2[1])})
				if not bool(p2.get("ok", false)):
					return {"ok": false, "error": "air_dz_place after choice"}
	return {"ok": true, "session": s}


func _run_to_game_over(sid: String, seed_value: int) -> Dictionary:
	var gate: Dictionary = _handle_open_gate(sid, seed_value)
	if not bool(gate.get("ok", false)):
		return {"ok": false, "error": str(gate.get("error", "gate"))}
	var s = gate["session"]
	var guard := 0
	while guard < 1800 and not bool(s.state.game_over):
		guard += 1
		if not s.decision.is_empty():
			if not _answer_decision(s):
				return {"ok": false, "error": "decision"}
			continue
		if int(s.state.phase) == GameState.Phase.AIR_DROP \
				and str(s.state.active_side) == "allied":
			var air_seq := int(s.seq)
			_handle_ins_air(s)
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
	return {"ok": bool(s.state.game_over), "session": s}


func _cmd(s, seat: String, kind: String, payload: Dictionary) -> Dictionary:
	return s.submit(Proto.make_command(seat, Proto.new_command_id(), s.seq, kind, payload))


func _handle_ins_air(s) -> bool:
	if str(s.state.active_side) != "allied":
		return true
	var pend: Dictionary = s.state.airdrop_pending()
	if not pend.is_empty():
		var options: Array = pend.get("options", [])
		if not options.is_empty():
			_cmd(s, "a", "air_adjust", {"hex": str(options[0])})
		return true
	var roster: Array = s.state.airdrop_roster()
	if not roster.is_empty():
		# 首项可能本回合还不到场；投不了就交给后面的 end_phase 收阶段，
		# 不在终局准备测试里被空降细节卡死（空降过程另有专项验收）。
		_cmd(s, "a", "air_drop", {"uid": _roster_uid(roster[0])})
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
			return {"index": int((groups[0] as Dictionary).get("index", 0)), "action": "enter"}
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


func _roster_uid(raw) -> String:
	if raw is Dictionary:
		return str((raw as Dictionary).get("uid", ""))
	return str(raw)