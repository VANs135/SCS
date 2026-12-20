extends SceneTree

## P0-7：联机盘面待选窗的真实指针事件回归。
##
## 用假席位记录 UI 真正发出的命令/答复，按钮用 InputEventMouseButton 经
## Viewport.push_input 命中（不是直接 emit pressed）。覆盖：
## 初设确认、炮击、空袭、战斗损失、撤退逐格、撤退折损、推进、超堆叠、
## 爆桥、增援、炮击减损。
##
## 运行：godot --headless --path . --script tests/test_net_ui_clicks.gd

const GAME_SCENE = preload("res://main.tscn")

var fails := 0


class FakeClient:
	extends RefCounted
	var seq := 1
	var last_error := ""
	var seat := "b"
	var side := "axis"
	var view: Dictionary = {}
	var decision: Dictionary = {}

	func poll() -> void:
		pass


class FakeGuest:
	extends RefCounted
	var status := "ready"
	var seat := "b"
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
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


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


func _select_option(opt: OptionButton, idx: int) -> void:
	opt.select(idx)
	opt.item_selected.emit(idx)
	await process_frame


func _panel_buttons(app) -> Array:
	var out: Array = []
	for ch in app._net_decision_body.get_children():
		if ch is Button:
			out.append(ch)
	return out


func _button_with(app, needle: String) -> Button:
	for b in _panel_buttons(app):
		if str(b.text).find(needle) >= 0:
			return b
	return null


func _button_prefix(app, prefix: String) -> Button:
	for b in _panel_buttons(app):
		if str(b.text).begins_with(prefix):
			return b
	return null


func _options(app) -> Array:
	# 撤退逐格把 OptionButton 放在每个单位行里，必须递归找。
	return app._net_decision_body.find_children("*", "OptionButton", true, false)


func _show(app, fake, d: Dictionary) -> void:
	app._net_last_seq = int(fake.client.seq)
	app._net_last_decision_id = str(d.get("id", ""))
	fake.client.decision = d
	app._net_show_decision(d)
	await process_frame
	await process_frame


func _last_answer(fake) -> Dictionary:
	return fake.answers[fake.answers.size() - 1] if not fake.answers.is_empty() else {}


func _last_submit(fake) -> Dictionary:
	return fake.submits[fake.submits.size() - 1] if not fake.submits.is_empty() else {}


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	root.size = Vector2i(960, 960)
	await process_frame

	# ---- 一个联机客机盘面，待选窗由假裁判视图驱动 ----
	var app = GAME_SCENE.instantiate()
	app.work_id = "rostov-41"
	app.scenario_id = "2.2"
	var fake = FakeGuest.new()
	app.net_guest = fake
	app.game_mode = "NET"
	root.add_child(app)
	await process_frame
	await process_frame
	check("客机盘面载入", app.state != null, true)
	if app.state == null:
		quit(1)
		return
	app._net_last_seq = int(fake.client.seq)

	# 1) 战斗损失：复用单人战果窗（算子格 + 剩余步数方片），撤退 2 格 + 承担 1 点。
	var d1 := {"id": "p7-combat", "kind": "combat_loss", "mine": true,
		"owner": "axis", "stage": "def",
		"options": {"loss": 1, "retreat": 2,
			"units": [{"uid": "C004", "name": "3-5-6 Mot Inf", "capacity": 1}]}}
	await _show(app, fake, d1)
	check("战斗损失复用单人战果窗", app.choice_card.visible, true)
	check("战斗损失窗标题", str(app.choice_title.text).ends_with("指派守方损失"), true)
	var pips: Node = app.choice_card.find_child("step_pips_C004", true, false)
	check("两点血只剩一点时只画一个方块",
		pips.get_child_count() if pips != null else -1, 1)
	check("战斗损失窗不再用下拉档位",
		app.choice_card.find_children("*", "OptionButton", true, false).size(), 0)
	app._net_toggle_count("C004", 1)
	check("战斗损失窗显示已派点数", str(app.choice_count.text), "1/1")
	check("战斗损失确认可点", not app.choice_ok.disabled, true)
	await _click(app.choice_ok)
	var a1 := _last_answer(fake)
	check("战斗损失发出答复", a1.get("kind", ""), "combat_loss")
	check("战斗损失负载", a1.get("choice", {}), {"steps": 2, "units": ["C004"]})

	# 2) 撤退逐格：每个单位都要由本席选落点，不预选第一格。
	var d2 := {"id": "p7-hop", "kind": "retreat_hop", "mine": true,
		"options": {"units": [
			{"uid": "A1", "name": "Rifle A", "hexes": ["10.01", "10.02"]},
			{"uid": "A2", "name": "Rifle B", "hexes": ["11.01"]}]}}
	await _show(app, fake, d2)
	check("撤退逐格窗可见", app._net_decision_panel.visible, true)
	var hop_picks := _options(app)
	check("撤退逐格不预选落点", hop_picks.size(), 2)
	if hop_picks.size() == 2:
		check("第一枚仍是占位项", hop_picks[0].selected, 0)
		check("第二枚仍是占位项", hop_picks[1].selected, 0)
	var hop_ok := _button_prefix(app, "确认撤退落点")
	check("未选落点时确认禁用", hop_ok != null and hop_ok.disabled, true)
	if hop_picks.size() == 2:
		await _select_option(hop_picks[0], 1)
	hop_picks = _options(app)
	if hop_picks.size() == 2:
		await _select_option(hop_picks[1], 1)
	hop_ok = _button_prefix(app, "确认撤退落点")
	check("两枚都选完后确认可点", hop_ok != null and not hop_ok.disabled, true)
	if hop_ok != null:
		await _click(hop_ok)
	var a2 := _last_answer(fake)
	check("撤退逐格发出答复", a2.get("kind", ""), "retreat_hop")
	check("撤退逐格负载", a2.get("choice", {}),
		{"paths": {"A1": "10.01", "A2": "11.01"}})

	# 3) 撤退折损：两枚各吃 1 点。
	var d3 := {"id": "p7-rloss", "kind": "retreat_loss", "mine": true,
		"options": {"count": 2, "units": [
			{"uid": "B1", "name": "Rifle C", "capacity": 1},
			{"uid": "B2", "name": "Rifle D", "capacity": 1}]}}
	await _show(app, fake, d3)
	check("撤退折损窗可见", app._net_decision_panel.visible, true)
	var b1 := _button_with(app, "Rifle C")
	var b2 := _button_with(app, "Rifle D")
	check("撤退折损有两个单位", b1 != null and b2 != null, true)
	if b1 != null:
		await _click(b1)
	# 点一次会重建面板，第二枚必须重新找。
	b2 = _button_with(app, "Rifle D")
	if b2 != null:
		await _click(b2)
	var rl_ok := _button_prefix(app, "确认折损")
	check("撤退折损确认可点", rl_ok != null and not rl_ok.disabled, true)
	if rl_ok != null:
		await _click(rl_ok)
	var a3 := _last_answer(fake)
	check("撤退折损发出答复", a3.get("kind", ""), "retreat_loss")
	check("撤退折损负载", a3.get("choice", {}).get("order", []).size(), 2)

	# 4) 推进：选第一枚后确认。
	var d4 := {"id": "p7-adv", "kind": "advance", "mine": true,
		"options": {"units": [
			{"uid": "D1", "name": "Panzer A"}, {"uid": "D2", "name": "Panzer B"}]}}
	await _show(app, fake, d4)
	check("推进窗可见", app._net_decision_panel.visible, true)
	var adv_unit := _button_with(app, "Panzer A")
	check("推进窗有单位", adv_unit != null, true)
	if adv_unit != null:
		await _click(adv_unit)
	var adv_ok := _button_prefix(app, "确认推进")
	check("推进确认可点", adv_ok != null and not adv_ok.disabled, true)
	if adv_ok != null:
		await _click(adv_ok)
	var a4 := _last_answer(fake)
	check("推进发出答复", a4.get("kind", ""), "advance")
	check("推进负载", a4.get("choice", {}), {"units": ["D1"]})

	# 5) 超堆叠：消灭 1 枚。
	var d5 := {"id": "p7-oss", "kind": "overstack", "mine": true,
		"options": {"hex": "12.03", "excess": 1, "units": [
			{"uid": "E1", "name": "Stug A"}, {"uid": "E2", "name": "Stug B"}]}}
	await _show(app, fake, d5)
	check("超堆叠窗可见", app._net_decision_panel.visible, true)
	var oss_unit := _button_with(app, "Stug A")
	if oss_unit != null:
		await _click(oss_unit)
	var oss_ok := _button_prefix(app, "确认消灭")
	check("超堆叠确认可点", oss_ok != null and not oss_ok.disabled, true)
	if oss_ok != null:
		await _click(oss_ok)
	var a5 := _last_answer(fake)
	check("超堆叠发出答复", a5.get("kind", ""), "overstack")
	check("超堆叠负载", a5.get("choice", {}), {"units": ["E1"]})

	# 6) 爆桥：点爆破。
	var d6 := {"id": "p7-bridge", "kind": "bridge", "mine": true,
		"options": {"name": "Waal Bridge", "hex": "14.02"}}
	await _show(app, fake, d6)
	check("爆桥窗可见", app._net_decision_panel.visible, true)
	var blow := _button_prefix(app, "爆破")
	check("爆桥有爆破按钮", blow != null, true)
	if blow != null:
		await _click(blow)
	var a6 := _last_answer(fake)
	check("爆桥发出答复", a6.get("kind", ""), "bridge")
	check("爆桥负载", a6.get("choice", {}), {"blow": true})

	# 7) 增援：直接复用单人增援窗（罗斯托夫 2.2 第 2 回合轴心）。
	var st7 = app.state
	st7.setup_active = false
	st7.dz_active = false
	st7.turn = 2
	st7.active_side = "axis"
	st7.phase = GameState.Phase.REINFORCEMENT
	st7.begin_phase()
	app._refresh()
	var d7 := {"id": "p7-reinf", "kind": "reinforcement", "mine": true,
		"owner": "axis", "options": {}}
	await _show(app, fake, d7)
	check("增援复用单人增援窗", app.reinf_window.visible, true)
	check("增援不再打开联机决策面板", app._net_decision_panel.visible, false)
	check("联机面板不再有旧增援按钮", _button_with(app, "进入入场格") == null, true)
	var auto_btn: Button = null
	for b in app.reinf_window.find_children("*", "Button", true, false):
		if str(b.text).begins_with("自动入场"):
			auto_btn = b
			break
	check("增援窗带单人自动入场按钮", auto_btn != null, true)
	if auto_btn != null:
		await _click(auto_btn)
	var a7 := _last_answer(fake)
	check("增援发出答复", a7.get("kind", ""), "reinforcement")
	check("增援负载动作", a7.get("choice", {}).get("action", ""), "enter")
	check("增援负载带组索引", int(a7.get("choice", {}).get("index", -1)) >= 0, true)
	st7.reinforcement_hold_pending = false
	st7.reinforcement_choices = []
	app.reinf_window.visible = false
	app._reinf_sig = ""

	# 8) 炮击减损：不预选第一枚，先点单位再确认。
	var d8 := {"id": "p7-step", "kind": "step_loss", "mine": true,
		"options": {"units": [
			{"uid": "F1", "name": "Gren A"}, {"uid": "F2", "name": "Gren B"}]}}
	await _show(app, fake, d8)
	check("炮击减损窗可见", app._net_decision_panel.visible, true)
	var step_ok := _button_prefix(app, "确认减损")
	check("未选单位时确认禁用", step_ok != null and step_ok.disabled, true)
	var step_a := _button_with(app, "Gren A")
	check("炮击减损有单位", step_a != null, true)
	if step_a != null:
		await _click(step_a)
	step_ok = _button_prefix(app, "确认减损")
	check("选中后可确认", step_ok != null and not step_ok.disabled, true)
	if step_ok != null:
		await _click(step_ok)
	var a8 := _last_answer(fake)
	check("炮击减损发出答复", a8.get("kind", ""), "step_loss")
	check("炮击减损负载", a8.get("choice", {}), {"unit": "F1"})

	# ---- 初设：AFB 5.0 的结束阶段按钮在初设态应发 setup_confirm ----
	var afb = GAME_SCENE.instantiate()
	afb.work_id = "autumn-for-barbarossa"
	afb.scenario_id = "5.0"
	var afb_fake = FakeGuest.new()
	afb.net_guest = afb_fake
	afb.game_mode = "NET"
	root.add_child(afb)
	await process_frame
	await process_frame
	check("AFB 盘面载入", afb.state != null, true)
	if afb.state != null:
		check("AFB 处于初设", afb.state.setup_active, true)
		afb.local_side = str(afb.state.setup_side)
		afb.player_side = afb.local_side
		afb_fake.client.side = afb.local_side
		afb_fake.client.seat = "b"
		afb._net_last_seq = int(afb_fake.client.seq)
		afb._refresh()
		await process_frame
		check("初设结束按钮可点", afb.end_button != null and not afb.end_button.disabled, true)
		if afb.end_button != null:
			await _click(afb.end_button)
		var s1 := _last_submit(afb_fake)
		check("初设发出确认", s1.get("kind", ""), "setup_confirm")

	# ---- 炮击：轴心炮击阶段找炮与目标 ----
	app.state.setup_active = false
	app.state.active_side = "axis"
	app.state.phase = GameState.Phase.PRE_BARRAGE
	app.state.begin_phase()
	app.local_side = "axis"
	app.player_side = "axis"
	fake.client.side = "axis"
	app._refresh()
	await process_frame
	var side := "axis"
	var gun := ""
	var target := ""
	for uid in app.state.unit_state:
		var bt: Array = app.state.barrage_targets(str(uid))
		if not bt.is_empty():
			gun = str(uid)
			target = str(bt[0])
			break
	if gun == "":
		app.state.phase = GameState.Phase.BARRAGE
		app.state.begin_phase()
		for uid in app.state.unit_state:
			var bt2: Array = app.state.barrage_targets(str(uid))
			if not bt2.is_empty():
				gun = str(uid)
				target = str(bt2[0])
				break
	check("找到可炮击的炮与目标", gun != "" and target != "", true)
	if gun != "" and target != "":
		app.state.setup_active = false
		app.state.active_side = side
		app.state.phase = GameState.Phase.PRE_BARRAGE
		app._select_barrage_target(target)
		await process_frame
		app.panel.move_to_front()
		await process_frame
		var gun_row: Control = null
		for n in app.panel.find_children("行", "PanelContainer", true, false):
			if n.is_visible_in_tree() and (n as Control).size.x >= 40:
				gun_row = n
				break
		check("炮击候选行存在", gun_row != null, true)
		if gun_row != null:
			# 本测试同时挂着罗斯托夫与 AFB 两个 Main；AFB 后加入，会盖住本实例。
			# 真实一局只有一个 Main，这里把待测实例提到最上层再点。
			root.move_child(app, -1)
			await process_frame
			await _click(gun_row)
		var fire_btn: Button = null
		for b in app.panel.find_children("*", "Button", true, false):
			if str(b.name) == "炮击按钮":
				fire_btn = b
				break
		check("炮击按钮存在且可点", fire_btn != null and not fire_btn.disabled, true)
		if fire_btn != null:
			await _click(fire_btn)
		var s2 := _last_submit(fake)
		check("炮击发出命令", s2.get("kind", ""), "barrage_begin")
		check("炮击携带目标", s2.get("payload", {}).get("target", ""), target)
		# 非行动方点同一目标：面板不打开、候选不外泄，也不发命令。
		app.local_side = "soviet"
		app.panel.visible = false
		app.panel.barrage_candidates = []
		app.panel.barrage_target = ""
		app._select_barrage_target(target)
		await process_frame
		check("对手不能打开炮击面板", app.panel.visible, false)
		check("对手看不到炮击候选", app.panel.barrage_candidates, [])
		check("对手炮击目标为空", app.panel.barrage_target, "")
		app.local_side = "axis"

	# ---- 空袭：AFB 5.0 点名窗点“投入 1 枚” ----
	if afb.state != null:
		afb.state.setup_active = false
		afb.state.active_side = "axis"
		afb.state.phase = GameState.Phase.REINFORCEMENT
		afb.state.begin_phase()
		afb.state.phase = GameState.Phase.MOVEMENT
		afb.state.begin_phase()
		var air_targets: Array = afb.state.air_targets("axis")
		check("AFB 有空袭目标", not air_targets.is_empty(), true)
		if not air_targets.is_empty():
			var at := str(air_targets[0])
			afb._open_air_pick("axis", at)
			await process_frame
			afb.air_window.move_to_front()
			afb.air_pick_window.move_to_front()
			root.move_child(afb, -1)
			await process_frame
			await process_frame
			check("空袭点名窗可见", afb.air_pick_window.visible, true)
			var pick: Button = null
			for b in afb.air_pick_grid.get_children():
				if b is Button:
					pick = b
					break
			check("空袭投入按钮存在", pick != null, true)
			if pick != null:
				await _click(pick)
			check("空袭投入按钮已选中", afb._air_pick_sels.size() > 0, true)
			if afb.air_pick_fire != null and not afb.air_pick_fire.disabled:
				await _click(afb.air_pick_fire)
			var s3 := _last_submit(afb_fake)
			check("空袭发出命令", s3.get("kind", ""), "air_strike")
			check("空袭携带目标", s3.get("payload", {}).get("target", ""), at)
			# 窗口隔离：换成对手席位后，同一入口既不能开窗，也不能提交。
			afb.local_side = "soviet"
			afb._open_air_pick("axis", at)
			check("对手不能打开空袭点名窗", afb.air_pick_window.visible, false)
			var before_iso: int = afb_fake.submits.size()
			afb._air_pick_hex = at
			afb._air_pick_side = "axis"
			afb._declare_air_pick(1, false)
			check("对手不能提交空袭点名", afb_fake.submits.size(), before_iso)
			afb.local_side = "axis"

	print("NET UI CLICKS  ", "PASS" if fails == 0 else "FAIL", "  fails=", fails)
	quit(0 if fails == 0 else 1)