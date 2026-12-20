extends SceneTree

## 联机增援入场复用单人增援窗：
##  - 裁判视图带本席增援态、对手不可见，镜像恢复后同一张窗能直接渲染；
##  - 联机 UI 就是单人 `reinf_window`，不再出现自造的“进入入场格/顺/逆”三按钮面板；
##  - 人工放置、回手、自动入场、顺/逆区与确认都走 answer 通道；
##  - Rostov/FJ（无移区）整组放完仍需确认；INS（3.3 移区）放完自动收尾。

const SessionScript = preload("res://scripts/net/match_session.gd")
const ViewMirror = preload("res://scripts/net/view_mirror.gd")
const Proto = preload("res://scripts/net/protocol.gd")
const GAME_SCENE = preload("res://main.tscn")

var fails := 0
var pass_n := 0


class FakeClient:
	var seq := 0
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
	var answers: Array = []
	var submits: Array = []

	func poll() -> void:
		pass

	func answer(kind: String, choice: Dictionary) -> Dictionary:
		answers.append({"kind": kind, "choice": choice.duplicate(true)})
		return {"ok": true}

	func submit(kind: String, payload: Dictionary) -> Dictionary:
		submits.append({"kind": kind, "payload": payload.duplicate(true)})
		return {"ok": true}


func check(label: String, got, want) -> void:
	if got == want:
		pass_n += 1
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _other_side(st, side: String) -> String:
	for s in st.profile.side_ids():
		if str(s) != side:
			return str(s)
	return ""


func _make_session(work: String, scen: String, side: String, turn: int) -> Dictionary:
	var st := GameState.new()
	if not st.load_work(work, scen, 12345):
		return {}
	st.setup_active = false
	st.dz_active = false
	st.turn = turn
	st.active_side = side
	st.phase = GameState.Phase.REINFORCEMENT
	st.begin_phase()
	var other := _other_side(st, side)
	var s = SessionScript.new()
	var started: Dictionary = s.setup_new(st, {"a": side, "b": other}, null, work, scen)
	if not bool(started.get("ok", false)):
		print("  session setup failed: ", work, " ", scen, " ", started.get("error", ""))
		return {}
	return {"s": s, "st": st, "other": other}


func _answer(s, seat: String, choice: Dictionary) -> Dictionary:
	var dec: Dictionary = s.decision
	return s.submit(Proto.make_answer(seat, str(dec.get("id", "")), int(s.seq),
		str(dec.get("kind", "")), choice))


func _first_valid_hex(st, index: int, uid: String) -> String:
	for hx in st.reinforcement_entry_hexes(index):
		var chk: Dictionary = st.can_place_reinforcement(index, str(hx), uid)
		if bool(chk.get("ok", false)):
			return str(hx)
	return ""


func _run() -> void:
	await _run_view_mirror()
	_run_rostov_flow()
	_run_fj_flow()
	_run_ins_flow()
	_run_afb_none()
	await _run_ui_parity()
	print("\nNET REINF UI  %s  (%d passed, %d fails)" % [
		"PASS" if fails == 0 else "FAIL", pass_n, fails])
	quit(0 if fails == 0 else 1)


func _run_view_mirror() -> void:
	var cases := [
		["rostov-41", "2.2", "axis", 2],
		["fallschirmjaeger", "5.1", "allied", 3],
		["it-never-snows", "5.12", "german", 1],
	]
	for c in cases:
		var work := str(c[0])
		var scen := str(c[1])
		var side := str(c[2])
		var tag := "%s %s" % [work, scen]
		var ctx := _make_session(work, scen, side, int(c[3]))
		check("%s 会话开局" % tag, not ctx.is_empty(), true)
		if ctx.is_empty():
			continue
		var s = ctx["s"]
		var st = ctx["st"]
		check("%s 单人同局也会开增援窗" % tag, bool(st.reinforcement_hold_pending), true)
		var va: Dictionary = s.view_for("a")
		var vb: Dictionary = s.view_for("b")
		check("%s 本席待选是增援" % tag,
			va.get("decision", {}).get("kind", ""), "reinforcement")
		check("%s 本席 decision.mine" % tag,
			bool(va.get("decision", {}).get("mine", false)), true)
		check("%s 本席视图带增援态" % tag,
			bool(va.get("reinf", {}).get("hold", false)), true)
		check("%s 本席视图有可选组" % tag,
			(va.get("reinf", {}).get("choices", []) as Array).size() > 0, true)
		check("%s 对手待选是增援" % tag,
			vb.get("decision", {}).get("kind", ""), "reinforcement")
		check("%s 对手 decision.mine=false" % tag,
			bool(vb.get("decision", {}).get("mine", true)), false)
		check("%s 对手视图无增援态" % tag,
			bool(vb.get("reinf", {}).get("hold", true)), false)
		check("%s 对手视图不泄露选项" % tag,
			(vb.get("reinf", {}).get("choices", [1]) as Array).size(), 0)

		var mirror := GameState.new()
		mirror.load_work(work, scen, 12345)
		ViewMirror.apply(mirror, va)
		check("%s 客机镜像恢复增援态" % tag, bool(mirror.reinforcement_hold_pending), true)
		check("%s 客机镜像选项数一致" % tag,
			mirror.reinforcement_choices.size(),
			(va.get("reinf", {}).get("choices", []) as Array).size())
		check("%s 客机镜像能算出同一张窗的分页组" % tag,
			mirror.reinforcement_groups_for(side).size(), mirror.reinforcement_choices.size())
		ViewMirror.apply(mirror, vb)
		check("%s 对手镜像清掉增援态" % tag, bool(mirror.reinforcement_hold_pending), false)
		check("%s 对手镜像清掉选项" % tag, mirror.reinforcement_choices.size(), 0)


func _run_rostov_flow() -> void:
	var ctx := _make_session("rostov-41", "2.2", "axis", 2)
	if ctx.is_empty():
		check("Rostov 增援会话", false, true)
		return
	var s = ctx["s"]
	var st = ctx["st"]
	var group: Dictionary = st.reinforcement_choices[0]
	var idx := int(group.get("index", -1))
	var batch: Dictionary = st.due_reinforcements[idx]
	var uid := str((batch.get("units", []) as Array)[0].get("unitId", ""))
	var hx := _first_valid_hex(st, idx, uid)
	check("Rostov 找到可落格", hx != "", true)
	var wrong: Dictionary = _answer(s, "b", {"index": idx, "action": "place",
		"hex": hx, "uids": [uid]})
	check("Rostov 对手不能代放", bool(wrong.get("ok", true)), false)
	var place: Dictionary = _answer(s, "a", {"index": idx, "action": "place",
		"hex": hx, "uids": [uid]})
	check("Rostov 裁判接受逐枚放置", bool(place.get("ok", false)), true)
	check("Rostov 放置落盘", str(st.unit_state.get(uid, {}).get("hex", "")), hx)
	check("Rostov 放一枚仍在增援窗", bool(st.reinforcement_hold_pending), true)
	var va2: Dictionary = s.view_for("a")
	check("Rostov 新视图仍带增援态", bool(va2.get("reinf", {}).get("hold", false)), true)
	check("Rostov 对手视图仍无增援态",
		bool(s.view_for("b").get("reinf", {}).get("hold", true)), false)

	var back: Dictionary = _answer(s, "a", {"index": idx, "action": "unplace", "uid": uid})
	check("Rostov 裁判接受回手", bool(back.get("ok", false)), true)
	check("Rostov 回手后算子离图", st.unit_state.has(uid), false)
	check("Rostov 回手后 entered 归零",
		int((st.due_reinforcements[idx] as Dictionary).get("entered", -1)), 0)
	var again: Dictionary = _answer(s, "a", {"index": idx, "action": "place",
		"hex": hx, "uids": [uid]})
	check("Rostov 可再次放置", bool(again.get("ok", false)), true)
	var enter: Dictionary = _answer(s, "a", {"index": idx, "action": "enter"})
	check("Rostov 自动入场收完本组", bool(enter.get("ok", false)), true)
	check("Rostov 自动入场后仍停在窗里等确认", bool(st.reinforcement_hold_pending), true)
	var confirm: Dictionary = _answer(s, "a", {"index": 0, "action": "confirm"})
	check("Rostov 确认收尾", bool(confirm.get("ok", false)), true)
	check("Rostov 确认后关闭增援态", bool(st.reinforcement_hold_pending), false)
	check("Rostov 确认后本席视图关闭",
		bool(s.view_for("a").get("reinf", {}).get("hold", true)), false)
	check("Rostov 确认后待选不再是增援",
		str(s.decision.get("kind", "")) != "reinforcement", true)


func _run_fj_flow() -> void:
	var ctx := _make_session("fallschirmjaeger", "5.1", "allied", 3)
	if ctx.is_empty():
		check("FJ 增援会话", false, true)
		return
	var s = ctx["s"]
	var st = ctx["st"]
	var ok: Dictionary = _answer(s, "a", {"action": "confirm"})
	check("FJ 确认收尾", bool(ok.get("ok", false)), true)
	check("FJ 确认后关闭增援态", bool(st.reinforcement_hold_pending), false)
	check("FJ 确认后批次自动入场",
		(st.reinforcement_log as Array).size() > 0 or st.unit_state.size() > 0, true)


func _run_ins_flow() -> void:
	# 1) 3.3 顺/逆区走 answer 通道：用 5.11 有可移区的组验证（5.12 只打 E 图，
	#    图上能到的邻区为空，顺/逆按钮灰着属于规则口径）。
	var shift_ctx := _make_session("it-never-snows", "5.11", "german", 1)
	if shift_ctx.is_empty():
		check("INS 移区会话", false, true)
		return
	var s1 = shift_ctx["s"]
	var st1 = shift_ctx["st"]
	var g1: Dictionary = {}
	for c in st1.reinforcement_choices:
		if not (c.get("cw", []) as Array).is_empty() \
				or not (c.get("ccw", []) as Array).is_empty():
			g1 = c
			break
	check("INS 5.11 有可移区组", not g1.is_empty(), true)
	if not g1.is_empty():
		var idx1 := int(g1.get("index", -1))
		var shift_action := "cw" if not (g1.get("cw", []) as Array).is_empty() else "ccw"
		var cw: Dictionary = _answer(s1, "a", {"index": idx1, "action": shift_action})
		check("INS 裁判接受移区", bool(cw.get("ok", false)), true)
		var moved: Dictionary = st1._batch_at(idx1)
		check("INS 批次改到下回合", int(moved.get("turn", -1)), 2)
		check("INS 批次记录方向", str(moved.get("dir", "")), shift_action)
		var still_listed := false
		for c in st1.reinforcement_choices:
			if int(c.get("index", -1)) == idx1:
				still_listed = true
		check("INS 移区后该组从本回合待选消失", still_listed, false)
		check("INS 还有其他组时窗口不提前关闭", bool(st1.reinforcement_hold_pending), true)

	# 2) 3.3 作品手动逐枚放完：整组落完自动收尾，不需要再按确认。
	var ctx := _make_session("it-never-snows", "5.12", "german", 1)
	if ctx.is_empty():
		check("INS 放置会话", false, true)
		return
	var s = ctx["s"]
	var st = ctx["st"]
	var idx := int(st.reinforcement_choices[0].get("index", -1))
	var first_place: Dictionary = {}
	for round_i in range(20):
		if not bool(st.reinforcement_hold_pending) \
				or str(s.decision.get("kind", "")) != "reinforcement":
			break
		var batch: Dictionary = st._batch_at(idx)
		if batch.is_empty() or (batch.get("units", []) as Array).is_empty():
			break
		var uid := str((batch.get("units", []) as Array)[0].get("unitId", ""))
		var hx := _first_valid_hex(st, idx, uid)
		check("INS 第 %d 枚找到可落格" % (round_i + 1), hx != "", true)
		if hx == "":
			break
		first_place = _answer(s, "a", {"index": idx, "action": "place",
			"hex": hx, "uids": [uid]})
		check("INS 第 %d 枚放置成功" % (round_i + 1), bool(first_place.get("ok", false)), true)
		if not bool(first_place.get("ok", false)):
			break
	check("INS 整组放完自动关闭增援态", bool(st.reinforcement_hold_pending), false)
	check("INS 放完后本席视图关闭",
		bool(s.view_for("a").get("reinf", {}).get("hold", true)), false)
	check("INS 放完后待选不再是增援",
		str(s.decision.get("kind", "")) != "reinforcement", true)


func _run_afb_none() -> void:
	var st := GameState.new()
	st.load_work("autumn-for-barbarossa", "5.0", 12345)
	st.setup_active = false
	st.turn = 1
	st.active_side = "axis"
	st.phase = GameState.Phase.REINFORCEMENT
	st.begin_phase()
	check("AFB 单机无地面增援窗", bool(st.reinforcement_hold_pending), false)
	var s = SessionScript.new()
	var started: Dictionary = s.setup_new(st, {"a": "soviet", "b": "axis"}, null,
		"autumn-for-barbarossa", "5.0")
	check("AFB 联机会话开局", bool(started.get("ok", false)), true)
	if bool(started.get("ok", false)):
		var v: Dictionary = s.view_for("b")
		check("AFB 联机不误开地面增援窗",
			bool(v.get("reinf", {}).get("hold", true)), false)
		check("AFB 联机对手同样无增援态",
			bool(s.view_for("a").get("reinf", {}).get("hold", true)), false)


func _run_ui_parity() -> void:
	var cases := [
		["rostov-41", "2.2", "axis", 2, false],
		["fallschirmjaeger", "5.1", "allied", 3, false],
		["it-never-snows", "5.12", "german", 1, true],
	]
	for c in cases:
		var work := str(c[0])
		var scen := str(c[1])
		var side := str(c[2])
		var tag := "%s %s" % [work, scen]
		var ctx := _make_session(work, scen, side, int(c[3]))
		check("%s UI 会话" % tag, not ctx.is_empty(), true)
		if ctx.is_empty():
			continue
		var s = ctx["s"]
		var view: Dictionary = s.view_for("a")
		var fake := FakeGuest.new()
		fake.client.seat = "a"
		fake.client.seq = int(s.seq)
		fake.client.side = side
		fake.client.view = view
		fake.client.decision = view.get("decision", {})
		var app = GAME_SCENE.instantiate()
		app.work_id = work
		app.scenario_id = scen
		app.game_mode = "NET"
		app.net_guest = fake
		root.add_child(app)
		await process_frame
		await process_frame
		app._net_poll()
		await process_frame
		await process_frame
		check("%s 联机打开单人增援窗" % tag, app.reinf_window.visible, true)
		check("%s 联机不再打开自造待选面板" % tag, app._net_decision_panel.visible, false)
		check("%s 联机无旧三按钮" % tag,
			app._net_decision_body.find_children("*", "Button", true, false).is_empty(), true)
		check("%s 增援窗标题" % tag,
			str(app.reinf_title.text).find("增援") >= 0, true)
		check("%s 增援窗有算子格" % tag,
			app.reinf_list.find_children("*", "PanelContainer", true, false).size() > 0, true)
		var auto_btn: Button = null
		var shift_btn: Button = null
		for b in app.reinf_window.find_children("*", "Button", true, false):
			if str(b.text).begins_with("自动入场"):
				auto_btn = b
			if str(b.text).begins_with("顺 "):
				shift_btn = b
		check("%s 增援窗带自动入场" % tag, auto_btn != null, true)
		check("%s 移区按钮按作品出现" % tag, shift_btn != null, bool(c[4]))
		if not bool(c[4]):
			check("%s 无移区作品不显示顺/逆按钮" % tag, shift_btn == null, true)
		check("%s 联机初始不显示增援收起按钮" % tag, app.reinf_open_button.visible, false)
		var close_btn: Button = null
		for b in app.reinf_window.find_children("*", "Button", true, false):
			if str(b.text) == "×":
				close_btn = b
				break
		check("%s 增援窗有关闭按钮" % tag, close_btn != null, true)
		if close_btn != null:
			await _click(close_btn)
			check("%s 点 X 收起增援窗" % tag, app.reinf_window.visible, false)
			check("%s 收起后显示增援单位按钮" % tag, app.reinf_open_button.visible, true)
			check("%s 收起按钮文案" % tag, app.reinf_open_button.text, "增援单位")
			check("%s 收起按钮与空降入口同位置" % tag,
				app.reinf_open_button.get_global_rect() == app.air_open_button.get_global_rect(), true)
			app._refresh()
			await process_frame
			check("%s 联机刷新后仍保持收起" % tag,
				app.reinf_window.visible == false and app.reinf_open_button.visible == true, true)
			await _click(app.reinf_open_button)
			check("%s 点增援单位按钮重新展开" % tag, app.reinf_window.visible, true)
			check("%s 重新展开后收起按钮隐藏" % tag, app.reinf_open_button.visible, false)
			check("%s 重新展开后仍无自造待选面板" % tag,
				app._net_decision_panel.visible, false)
			for b in app.reinf_window.find_children("*", "Button", true, false):
				if str(b.text).begins_with("自动入场"):
					auto_btn = b
					break

		if work == "rostov-41":
			# 点单机窗的「自动入场」→ 联机 answer；再喂真实裁判回执验证窗保持同步。
			if auto_btn != null:
				await _click(auto_btn)
			var ans: Dictionary = fake.answers[-1] if not fake.answers.is_empty() else {}
			check("Rostov UI 自动入场发出 answer", ans.get("kind", ""), "reinforcement")
			check("Rostov UI 自动入场动作",
				ans.get("choice", {}).get("action", ""), "enter")
			check("Rostov UI 提交后先收起窗口", app.reinf_window.visible, false)
			var res: Dictionary = _answer(s, "a", ans.get("choice", {}))
			check("Rostov 真实裁判接受 UI 答复", bool(res.get("ok", false)), true)
			var v2: Dictionary = s.view_for("a")
			fake.client.seq = int(s.seq)
			fake.client.view = v2
			fake.client.decision = v2.get("decision", {})
			app._net_poll()
			await process_frame
			await process_frame
			check("Rostov 回执后窗仍复用单机窗", app.reinf_window.visible, true)
			check("Rostov 回执后组数减少", app.state.reinforcement_choices.size(), 1)
			var foot: Button = null
			for b in app.reinf_window.find_children("*", "Button", true, false):
				if str(b.text) == "确认":
					foot = b
					break
			check("Rostov 单人窗底部确认按钮", foot != null, true)
			if foot != null:
				await _click(foot)
			var ans2: Dictionary = fake.answers[-1] if not fake.answers.is_empty() else {}
			check("Rostov 底部确认走 answer", ans2.get("choice", {}), {"action": "confirm"})
			fake.client.seq = int(s.seq)
			# 用真实裁判落账确认，再刷新视图。
			if not bool(res.get("ok", false)):
				pass
			var res2: Dictionary = _answer(s, "a", ans2.get("choice", {}))
			check("Rostov 裁判接受确认", bool(res2.get("ok", false)), true)
			var v3: Dictionary = s.view_for("a")
			fake.client.seq = int(s.seq)
			fake.client.view = v3
			fake.client.decision = v3.get("decision", {})
			app._net_poll()
			await process_frame
			await process_frame
			check("Rostov 确认后增援窗关闭", app.reinf_window.visible, false)
			check("Rostov 确认后待选不再压着",
				app._net_decision_kind == "reinforcement", false)
		app.queue_free()
		await process_frame
		await process_frame


func _click(ctrl: Control) -> void:
	var pos := ctrl.get_global_rect().get_center()
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = pos
	press.global_position = pos
	root.push_input(press, true)
	await process_frame
	var rel := InputEventMouseButton.new()
	rel.button_index = MOUSE_BUTTON_LEFT
	rel.pressed = false
	rel.position = pos
	rel.global_position = pos
	root.push_input(rel, true)
	await process_frame
	await process_frame