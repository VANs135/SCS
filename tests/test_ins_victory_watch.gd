extends SceneTree

## test5 的节点在当前剧本重算。旧日志中的 E62.14 和旧版反事实 E62.15 均不可用。
const Staff = preload("res://scripts/ai/ai_staff.gd")
const Orders = preload("res://scripts/ai/ai_staff_orders.gd")
const DeepSeek = preload("res://scripts/ai/deepseek_staff.gd")
const SiteStaff = preload("res://scripts/ai/web_staff.gd")
const Badge = preload("res://scripts/ui/victory_badge.gd")
const Commander = preload("res://scripts/ai/ai_commander.gd")
const GREN := "INS-0495"
const WELSH := "INS-0487"
const GUN := "INS-0106"
const PARA := "INS-0448"
const GAP := "E_Top.42.21"
const START := "E_Bot.50.17"
const EXPOSED := "E_Bot.50.16"
var app
var s: GameState
var fails := 0


## 不读取用户密钥，不启动网络。经由实际按钮和响应处理测试接口。
class OfflineStaff extends DeepSeek:
	var calls := 0
	var sent := {}
	var auth_ok := false

	func has_key() -> bool:
		return has_session_key()

	func _post(_http: HTTPRequest, headers: PackedStringArray, body: String) -> Error:
		calls += 1
		auth_ok = headers.has("Authorization: Bearer offline-placeholder")
		sent = JSON.parse_string(body)
		return OK


func _init() -> void:
	call_deferred("_run")


func check(label: String, ok: bool) -> void:
	print("PASS  " if ok else "FAIL  ", label)
	if not ok:
		fails += 1


func _reset(turn: int, phase: int) -> void:
	s.unit_state.clear()
	s.eliminated.clear()
	s.exit_log.clear()
	s.exit_steps.clear()
	s.active_side = "allied"
	s.turn = turn
	s.phase = phase
	for h in s.profile.vp_map_hexes(s):
		s.set_control(h, "allied")
	s.invalidate_zoc()
	app._select_hex("", false)


func _start() -> void:
	s.invalidate_zoc()
	s.begin_phase()
	app._refresh()


func _click(label: String) -> bool:
	for b in app.guide_window._body.find_children("*", "Button", true, false):
		if label in b.text:
			b.pressed.emit()
			return true
	return false


func _open() -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	app.vp_label.get_parent().gui_input.emit(ev)


func _ask() -> bool:
	app.staff_dock.toggle()
	app.staff_dock._report.pressed.emit()
	return app.guide_window.visible and app.guide_window._title_label.text == "参谋室"


func _watch() -> void:
	var marks: Dictionary = app.board.victory_marks
	var w: Dictionary = app._victory_watch()
	check("complete formation including future arrivals", marks.size() == 53 and w.core == 17 and w.waiting == 32 \
		and w.core_waiting + w.pending.size() == 17 and w.done == 0)
	check("hidden core outranks other Guards", Badge.highest(marks, [PARA, WELSH, GREN]) == 2 \
		and Badge.highest(marks, [PARA, WELSH]) == 1 and not marks.has(GUN))
	check("stack uses same marks", app.panel.victory_marks == marks)
	_reset(6, GameState.Phase.MOVEMENT)
	for u in marks:
		if u == GREN:
			continue
		s._place_unit(u, "E_Top.62.28", false)
		s.unit_state[u].hex = ""
		s.unit_state[u].exited = true
		s.exit_log.append({"uid": u, "turn": 6, "side": "allied"})
	s._place_unit(GREN, "E_Top.53.22", false)
	s._place_unit(PARA, "E_Top.53.22", false)
	s.set_control(GAP, "german")
	_start()
	w = app._victory_watch()
	check("last outstanding Guard identified", w.pending == [GREN] and w.done == 52 and w.waiting == 0)
	check("held, vacant and missing are distinct", w.held == 6 and w.empty.size() == 6 and w.missing == [GAP])
	check("live chip", "16/17" in app.vp_label.text and "6/7" in app.vp_label.text)
	_open()
	check("click common chip opens guide", app.guide_window.visible)
	check("select only the requested unit", _click("3/1 Gren") and app.selected_units == [GREN] and not app.guide_window.visible)
	check("live legal exit preview", app.board.victory_focus == "E_Top.53.22" and not app.board.victory_route.is_empty() \
		and s.is_exit_hex(app.board.victory_route[-1]))
	_open()
	check("locate an unheld position", _click("E42.21") and app.board.victory_focus == GAP and app.board.victory_route.is_empty())
	s.eliminate_unit(GREN)
	w = app._victory_watch()
	check("first loss reduces both survivor rosters", w.lost == 1 and w.core == 16 and w.core_done == 16 \
		and w.pending.is_empty() and w.total == 52 and w.done == 52)
	_reset(6, GameState.Phase.MOVEMENT)
	s._place_unit(GREN, "E_Top.53.22", false)
	s.eliminate_unit(GREN)
	s._place_unit(WELSH, "E_Top.60.27", false)
	_start()
	w = app._victory_watch()
	check("one loss still prompts withdrawal of other Guards", Staff.closing_events(s, w).any(
		func(e):return e.get("uid") == WELSH and e.kind == "withdraw"))
	check("consultation can name a non-core survivor", Staff.consultation(s, w, WELSH).any(
		func(e):return e.get("uid") == WELSH))
	var items: Array = preload("res://scripts/ui/victory_watch.gd").sections(s, w, app._locate_victory, true)[0].items
	check("rule text describes both surviving rosters", "全部幸存近卫" in items[0] and "大胜已无可能" not in items[0])


func _test5() -> void:
	_reset(5, GameState.Phase.EXPLOITATION)
	s._place_unit(GREN, START, false)
	s._place_unit(WELSH, START, false)
	s._place_unit(GUN, "E_Bot.50.15", false)
	_start()
	var path := Staff.direct_route(s, GREN)
	check("legal withdrawal before enemy fire", not path.is_empty() and s.is_exit_hex(path[-1]) and s.path_steps_passable(GREN, path))
	check("old exits never recommended", not s.is_exit_hex("EXIT.E_Bot.62.14.NE") and not s.is_exit_hex("EXIT.E_Bot.62.15.SE"))
	var risk := Staff.risks(s, app._victory_watch())
	check("weapon unit can disrupt core", risk.fire.get(START, {}).get("uid") == GUN)
	var rev := s.state_revision
	var rng_state := s.rng.state
	var report := Staff.diversion(s, [WELSH, GREN], EXPOSED, app.board.victory_marks, {}, false)
	check("warn before committing to exposed ground", report.get("kind") == "exposure" and report.get("uid") == GREN)
	if not report.is_empty():
		var local := Staff.reply(report)
		check("natural staff text with operational details", "3/1 Gren" in local and "E50.16" in local and "E62." in local \
			and "回合" not in local and "胜" not in local)
		for word in ["回合", "小胜", "大胜", "阶段", "DG", "VP"]:
			check("reject " + word, Staff.reply(report, local + word) == local)
		check("admit grounded wording", Staff.reply(report, "报告，" + local) == "报告，" + local)
	if path.size() > 1:
		check("no prompt for continuing the route", Staff.diversion(s, [GREN], path[1], app.board.victory_marks, {}, false).is_empty())
	check("advice is read-only", s.rng.state == rng_state and s.state_revision == rev)
	app._select_hex(START, true)
	app._walk_to(EXPOSED, true)
	check("intercept human order before animation", app.guide_window.visible and not app._marching and s.unit_state[GREN].hex == START)
	check("detach the core only", _click("3/1 Gren") and app.selected_units == [GREN] and app.board.victory_route == path)
	app._walk_to(EXPOSED, true)
	s.invalidate_zoc()
	check("expired confirmation ignored", _click("仍按原令") and not app._marching)
	app._walk_to(EXPOSED, true)
	check("commander can override", _click("仍按原令") and app._marching)
	if app._marching:
		await app.board.march_finished
		await process_frame
	check("original order executed only once", s.unit_state[GREN].hex == EXPOSED and s.unit_state[WELSH].hex == START)
	_reset(6, GameState.Phase.MOVEMENT)
	s._place_unit(GREN, EXPOSED, false)
	s.unit_state[GREN].dg = true
	s._place_unit(GUN, "E_Top.45.21", false)
	_start()
	check("no fictitious late rescue", Staff.direct_route(s, GREN).is_empty())
	var w: Dictionary = app._victory_watch()
	risk = Staff.risks(s, w)
	check("zero attack exploitation can occupy empty objective", risk.grabs.get(GAP, {}).get("uid") == GUN)
	var events := Staff.closing_events(s, w)
	check("end warning points out a vacancy", events.any(func(e): return e.kind == "vacancy") \
		and not events.any(func(e): return e.kind == "withdraw"))
	app._on_action("end")
	check("end awaits commander", app.guide_window.visible and s.phase == GameState.Phase.MOVEMENT)
	app.guide_window.close()
	check("closing cancels", s.phase == GameState.Phase.MOVEMENT)
	app._on_action("end")
	check("one confirmation advances phase", _click("确认结束") and s.phase != GameState.Phase.MOVEMENT)


func _relief() -> void:
	_reset(6, GameState.Phase.MOVEMENT)
	s._place_unit(GUN, "E_Top.45.21", false)
	s._place_unit(PARA, "E_Top.43.20", false)
	s._place_unit(GREN, "E_Top.53.22", false)
	_start()
	var ai := Commander.new()
	ai.setup(s, "allied", "veteran")
	ai.begin_half_turn()
	var orders: Dictionary = ai.plan_state().orders
	check("relief separate from withdrawal", orders.get(PARA, {}).get("role") == "relieve" and orders.get(GREN, {}).get("role") == "exit")
	s._place_unit(WELSH, "E_Top.53.22", false)
	s._place_unit("INS-0507", "E_Top.60.27", false)
	s._place_unit(GUN, "E_Top.53.23", false)
	s.invalidate_zoc()
	ai.plan_state()
	var plan = ai.brain.planner.corridor
	check("prioritize exposed core for evacuation", plan.priority(GREN) < plan.priority("INS-0507") \
		and plan.priority("INS-0507") < plan.priority(WELSH))
	app.game_mode = "PVE"
	app.player_side = "german"
	check("never interrupt AI for orders", not app._can_consult_staff())
	app.game_mode = "SOLO"


func _response(data: Dictionary, finish := "stop") -> PackedByteArray:
	return JSON.stringify({"choices": [{"finish_reason": finish, "message": {
		"content": JSON.stringify(data), "reasoning_content": "private"}}]}).to_utf8_buffer()


func _consult() -> void:
	_reset(6, GameState.Phase.MOVEMENT)
	s._place_unit(GREN, "E_Top.53.22", false)
	s._place_unit(WELSH, "E_Top.53.22", false)
	s._place_unit(GUN, "E_Top.45.21", false)
	_start()
	var fake := OfflineStaff.new()
	fake.store._path = "user://unused-test-api-key"
	app._staff_client = fake
	_open()
	check("victory window only tracks progress and locations", not _click("咨询 DeepSeek") and not _click("推演行军方案"))
	app.guide_window.close()
	check("DeepSeek opens only by explicit request", _ask() and fake.calls == 0)
	var ui = app.guide_window._body.get_child(0)
	if not ui.has_method("_request"):
		check("consultation panel ready", false)
		return
	var rev := s.state_revision
	var intent := "优先让近卫北上"
	ui._intent.text = intent
	ui._key.text = "offline-placeholder"
	check("masked input", ui._key.secret)
	ui._intent.text = ui._key.text
	ui._send.pressed.emit()
	check("prevent accidental key disclosure", fake.calls == 0)
	ui._intent.text = intent
	ui._send.pressed.emit()
	ui._send.pressed.emit()
	var body := JSON.stringify(fake.sent)
	check("no duplicated calls", fake.calls == 1 and ui._key.text == "" and ui._send.disabled)
	check("bearer authentication and no redirects", fake.auth_ok and ui._http.max_redirects == 0 and ui._http.timeout > 0)
	check("minimal context only", intent in body and "offline-placeholder" not in body and "state_revision" not in body \
		and "INS-" not in body and "api_key" not in body and "exit_log" not in body)
	var first_user: Dictionary = JSON.parse_string(str(fake.sent.messages[1].content))
	check("per-game context attached", first_user.get("context", {}).get("作品", "") == "不下雪" \
		and first_user.context.get("剧本", "") == "5.12" and first_user.context.get("指挥方", "") == "盟军" \
		and not first_user.context.has("此前对话"))
	check("official model and JSON mode", fake.sent.model == "deepseek-flash" and fake.sent.response_format.type == "json_object" \
		and fake.sent.thinking.type == "disabled")
	check("JSON-mode prompts declare JSON output", "json" in DeepSeek.INTERPRET.to_lower() \
		and "json" in DeepSeek.OPERATION.to_lower() and "json" in DeepSeek.INSTRUCTIONS.to_lower())
	var events: Array = ui._events
	var response := {"choice": 1, "brief": "报告，" + Staff.reply(events[0])}
	var ok := HTTPRequest.RESULT_SUCCESS
	ui._http.request_completed.emit(ok, 200, PackedStringArray(), _response(response))
	check("brief only, no reasoning or action", ui._answer.text == response.brief and ui._focus.visible and rev == s.state_revision)
	for bad in [{"choice": 0, "brief": "x"}, {"choice": 1.5, "brief": "x"}, {"choice": 99, "brief": "x"},
			{"choice": 1, "brief": "x", "move": "E42.21"}, {"choice": 1, "brief": []}]:
		check("reject invalid action or index", DeepSeek.decode(ok, 200, _response(bad), events).has("error"))
	check("reject empty and incomplete", DeepSeek.decode(ok, 200, PackedByteArray(), events).has("error") \
		and DeepSeek.decode(ok, 200, _response(response, "length"), events).has("error"))
	check("network failure", DeepSeek.decode(HTTPRequest.RESULT_TIMEOUT, 0, PackedByteArray(), events).has("error"))
	for code in [401, 402, 429, 503]:
		var err := DeepSeek.decode(ok, code, "sensitive".to_utf8_buffer(), events)
		check("redacted error %d" % code, err.has("error") and "sensitive" not in str(err))
	for term in ["小胜", "回合", "E62.14"]:
		var bad := {"choice": 1, "brief": response.brief + term}
		var corrected := DeepSeek.decode(ok, 200, _response(bad), events)
		check("use local fallback for " + term, corrected.fallback and corrected.brief == Staff.reply(events[0]))
	ui._focus.pressed.emit()
	check("advice only locates", app.board.victory_focus != "" and not app.guide_window.visible and rev == s.state_revision)
	_ask()
	ui = app.guide_window._body.get_child(0)
	ui._send.pressed.emit()
	check("session key reused in same match", fake.calls == 2 and fake.auth_ok)
	var follow_user: Dictionary = JSON.parse_string(str(fake.sent.messages[1].content))
	check("same match history follows up", follow_user.get("context", {}).get("此前对话", []).size() == 1 \
		and follow_user.context.此前对话[0].get("指挥官意图", "") == intent)
	ui._http.request_completed.emit(ok, 401, PackedStringArray(), PackedByteArray())
	check("auth failure clears session and offers input", not fake.has_key() and ui._key.visible and not ui._send.disabled)
	ui._key.text = "offline-placeholder"
	ui._send.pressed.emit()
	s.invalidate_zoc()
	ui._http.request_completed.emit(ok, 200, PackedStringArray(), _response(response))
	check("outdated model result ignored", not ui._focus.visible and ui._answer.text == "" and ui._send.disabled)
	ui._forget.pressed.emit()
	check("explicit forget", not fake.has_session_key())
	app.guide_window.close()
	check("discard draft on close", ui._key.text == "" and ui._intent.text == "")


func _site_consult() -> void:
	_reset(6, GameState.Phase.MOVEMENT)
	s._place_unit(GREN, "E_Top.53.22", false)
	s._place_unit(GUN, "E_Top.45.21", false)
	_start()
	var service := SiteStaff.new()
	app._staff_client = service
	check("site-managed consultation entry", _ask())
	var ui = app.guide_window._body.get_child(0)
	check("site never creates a secret field", ui._key == null and ui._forget == null and not service.has_key() \
		and ui.find_children("*", "LineEdit", true, false).size() == 1)
	var facts: Array = ui._events
	var request := SiteStaff.site_payload(facts, "请掩护撤退")
	var json := JSON.stringify(request)
	check("site sends only facts and intent", request.size() == 2 and request.events.size() == facts.size() \
		and request.intent == "请掩护撤退" and "INS-" not in json and "model" not in json and "message" not in json \
		and "E_Top" not in json and "Authorization" not in json and "API_KEY" not in json)
	var site_ctx := SiteStaff.site_payload(facts, "请掩护撤退", {"work": "it-never-snows", "scenario": "5.12", "side": "allied"})
	check("site forwards per-game context", site_ctx.size() == 3 and site_ctx.context.work == "it-never-snows" \
		and site_ctx.context.scenario == "5.12" and site_ctx.context.side == "allied")
	check("site blocks misplaced credentials", service.send(ui._http, "", "sk-placeholder", facts).contains("密钥"))
	check("no desktop key fallback for missing site origin", service.send(ui._http, "", "", facts) != "" \
		and ui._http.get_http_client_status() == HTTPClient.STATUS_DISCONNECTED)
	for status in [401, 429, 503]:
		ui._busy = true
		ui._http.request_completed.emit(HTTPRequest.RESULT_SUCCESS, status, PackedStringArray(), "raw".to_utf8_buffer())
		check("site errors do not prompt for keys %d" % status, ui._key == null and "密钥" not in ui._status.text \
			and "raw" not in ui._status.text and not ui._send.disabled)
	var daily := service.receive(HTTPRequest.RESULT_SUCCESS, 429, '{"error":"DAILY_LIMIT"}'.to_utf8_buffer(), facts)
	check("site budget message", "今日" in daily.error)
	var answer := {"choice": 1, "brief": "报告，" + Staff.reply(facts[0])}
	ui._busy = true
	ui._http.request_completed.emit(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(), JSON.stringify(answer).to_utf8_buffer())
	check("site answer localized", ui._answer.text == answer.brief and ui._focus.visible)
	var fallback := service.receive(HTTPRequest.RESULT_SUCCESS, 200, '{"choice":1,"brief":""}'.to_utf8_buffer(), facts)
	check("site fallback keeps original local advice", fallback.fallback and fallback.brief == Staff.reply(facts[0]))
	var rev := s.state_revision
	ui._plan.pressed.emit()
	check("site suggestion opens local plans without moving", app.staff_dock.card.visible and not app.guide_window.visible \
		and s.state_revision == rev and not s.is_exited(GREN) and not ui._busy)
	app.staff_dock.close()


func _order_position() -> void:
	_reset(6, GameState.Phase.MOVEMENT)
	s._place_unit(GUN, "E_Top.45.21", false)
	s._place_unit(PARA, "E_Top.43.20", false)
	s._place_unit(GREN, "E_Top.53.22", false)
	s._place_unit("INS-0507", "E_Top.60.27", false)
	_start()


func _orders() -> void:
	_order_position()
	var original := s.unit_state.duplicate(true)
	var rev := s.state_revision
	var before := s.rng.state
	var options: Array = app._staff_orders.propose(s, {"hex": GAP})
	check("relief, column and combined orders", options.size() == 3 and options[0].priority \
		and options[0].moves[0].uid == PARA and options[0].moves[0].to == GAP and options[2].moves.size() == 3)
	var named: Array = app._staff_orders.propose(s, {"uid": "INS-0507"})
	check("commander's named column first", named[0].moves[0].uid == "INS-0507" and named[0].priority)
	var dock = app.staff_dock
	dock.toggle()
	dock._shortcut("请拟案")
	check("commander opens local plans", dock._plans.size()==3 and dock._actions.visible)
	dock.close()
	check("viewing or dismissing never moves or rolls", s.unit_state == original and rev == s.state_revision \
		and before == s.rng.state and s.exit_log.is_empty())
	dock.toggle()
	dock._shortcut("分兵推进")
	s.invalidate_zoc()
	dock._confirm.pressed.emit()
	check("outdated approval rejected by UI", dock.card.visible and s.unit_state == original)
	dock.close()
	check("outdated orders rejected by engine", Orders.execute(s, options[2]).done == 0)
	dock.toggle()
	dock._shortcut("优先北撤")
	dock._first.pressed.emit()
	check("approve first order only", s.is_exited(GREN) \
		and s.exit_log.size() == 1 and s.unit_state[PARA] == original[PARA] and not s.is_exited("INS-0507"))
	_order_position()
	app.game_mode = "PVE"
	app.player_side = "allied"
	dock.toggle()
	dock._shortcut("分兵推进")
	dock._confirm.pressed.emit()
	check("approve combined orders in PvE", s.unit_state[PARA].hex == GAP \
		and s.unit_phase_done(PARA) and s.is_exited(GREN) and s.is_exited("INS-0507"))
	check("no phase or combat automation", s.phase == GameState.Phase.MOVEMENT and s.turn == 6 \
		and s.active_side == "allied" and s.unit_state[GUN] == original[GUN] and s.overstack_owner_picks("allied").is_empty())
	app.game_mode = "SOLO"
	_order_position()
	var changed: Dictionary = app._staff_orders.propose(s, {"hex": GAP}).back().duplicate(true)
	changed.moves[1].path.remove_at(0)
	var partial := Orders.execute(s, changed)
	check("no silent rerouting or further orders", partial.done == 1 and partial.reason != "" \
		and s.unit_state[PARA].hex == GAP and s.exit_log.is_empty())
	_order_position()
	app._select_hex(s.unit_state[GREN].hex, false, [GREN])
	s.unit_state[GREN].mp_spent = 1.0
	check("never abandon an unfinished move", not app._can_draft_march())
	s.unit_state[GREN].mp_spent = 0.0
	s.phase = GameState.Phase.COMBAT
	check("no staff moves during combat", app._staff_orders.propose(s).is_empty())


func _run() -> void:
	app = load("res://main.tscn").instantiate()
	app.work_id = "it-never-snows"
	app.scenario_id = "5.12"
	app.game_mode = "SOLO"
	app.player_side = "allied"
	app.game_seed = 1944
	root.add_child(app)
	for i in 8:
		await process_frame
	s = app.state
	s.setup_auto_all()
	s.setup_active = false
	for b in s.bridges:
		if b.id == "E55.25":
			b.status = "gone"
	s.invalidate_bridge_index()
	_watch()
	await _test5()
	_relief()
	_consult()
	_site_consult()
	_orders()
	app.queue_free()
	await process_frame
	print("victory watch failures ", fails)
	quit(int(fails > 0))
