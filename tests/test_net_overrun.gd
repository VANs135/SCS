extends SceneTree

## 联机突袭（6.0）回归：
## 突袭必须交给裁判掷骰并走战果待选，不能在进攻方本机直接结算，
## 也不能把防御方当成非人类方自动分配损失/撤退。

const SessionScript = preload("res://scripts/net/match_session.gd")
const ProtoScript = preload("res://scripts/net/protocol.gd")
const Flow = preload("res://scripts/core/decision_flow.gd")


class FakeClient:
	extends RefCounted
	var seq := 1
	var last_error := ""
	var seat := "b"
	var side := "soviet"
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


var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _find_overrun(st) -> Dictionary:
	# 扫描所有可移动相邻组合，挑胜算最高的一组，保证能掷出守方战果。
	var best := {}
	var best_col := -1
	for raw in st.unit_state:
		var uid := str(raw)
		if not st.is_alive(uid) or st.unit_side(uid) != st.active_side or st.is_artillery(uid):
			continue
		for ax in st.unit_state:
			var ax_id := str(ax)
			if st.unit_side(ax_id) == st.active_side or not st.is_alive(ax_id):
				continue
			var thx := str(st.unit_state[ax_id]["hex"])
			for nb in HexGrid.neighbors(thx):
				var hx := str(nb)
				if hx == "" or not st.hexes.has(hx) or not st.hex_units(hx).is_empty():
					continue
				if st.terrain_mp_for(uid, hx) > 2.0:
					continue
				var prev := str(st.unit_state[uid]["hex"])
				st.unit_state[uid]["hex"] = hx
				st.unit_state[uid]["mp_spent"] = 0.0
				st.unit_state[uid]["start_in_ezoc"] = false
				st.drop_zoc_cache()
				if st.overrun_targets_for(uid).has(thx):
					var pv: Dictionary = st.preview_combat(thx, [uid], true)
					var col := int(pv.get("column", -1))
					if col > best_col:
						best_col = col
						best = {"uid": uid, "target": thx, "from": hx}
				st.unit_state[uid]["hex"] = prev
				st.drop_zoc_cache()
	if best.is_empty():
		return {}
	st.unit_state[str(best["uid"])]["hex"] = str(best["from"])
	st.unit_state[str(best["uid"])]["mp_spent"] = 0.0
	st.unit_state[str(best["uid"])]["start_in_ezoc"] = false
	st.drop_zoc_cache()
	return {"uid": str(best["uid"]), "target": str(best["target"])}


func _find_advance_pair(st) -> Dictionary:
	for raw in st.unit_state:
		var a1 := str(raw)
		if not st.is_alive(a1) or not st.regular_combat_unit(a1) or st.is_artillery(a1):
			continue
		var from := str(st.unit_state[a1].get("hex", ""))
		if from == "":
			continue
		for raw2 in st.unit_state:
			var a2 := str(raw2)
			if a2 == a1 or not st.is_alive(a2) or not st.regular_combat_unit(a2) or st.is_artillery(a2):
				continue
			if st.unit_side(a2) != st.unit_side(a1):
				continue
			for nb in HexGrid.neighbors(from):
				var hx := str(nb)
				if hx == "" or not st.hexes.has(hx) or not st.hex_units(hx).is_empty():
					continue
				if not st._advance_ok(a1, from, hx):
					continue
				var prev := str(st.unit_state[a2].get("hex", ""))
				st.unit_state[a2]["hex"] = from
				st.invalidate_zoc()
				var ok2: bool = st._advance_ok(a2, from, hx) \
					and st._stack_limit_at(hx, str(st.unit_side(a1))) >= 2
				if ok2:
					return {"a1": a1, "a2": a2, "from": from, "target": hx}
				st.unit_state[a2]["hex"] = prev
				st.invalidate_zoc()
	return {}


func _find_multi_route(st) -> Dictionary:
	for raw in st.unit_state:
		var uid := str(raw)
		if not st.is_alive(uid) or not st.regular_combat_unit(uid) or not st.can_advance_multiple(uid):
			continue
		var start := str(st.unit_state[uid].get("hex", ""))
		if start == "" or not st.hexes.has(start):
			continue
		for nb in HexGrid.neighbors(start):
			var h1 := str(nb)
			if h1 == start or not st.hexes.has(h1) or not st.hex_units(h1).is_empty():
				continue
			if st.prepared_span_at_edge(start, h1) or not st._advance_ok(uid, start, h1):
				continue
			for nb2 in HexGrid.neighbors(h1):
				var h2 := str(nb2)
				if h2 == start or h2 == h1 or not st.hexes.has(h2) or not st.hex_units(h2).is_empty():
					continue
				if st.prepared_span_at_edge(h1, h2) or not st._advance_ok(uid, h1, h2):
					continue
				return {"uid": uid, "start": start, "h1": h1, "h2": h2}
	return {}


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	# 1) 裁判侧：overrun 命令进入裁判，守方拿待选，不自动吃损。
	var st := GameState.new()
	st.load_work("rostov-41", "2.1", 2)
	st.setup_active = false
	st.turn = 1
	st.active_side = "soviet"
	st.phase = GameState.Phase.MOVEMENT
	st.drop_zoc_cache()
	var pick := _find_overrun(st)
	check("找到可突袭目标", not pick.is_empty(), true)
	if pick.is_empty():
		quit(1)
		return
	var uid := str(pick["uid"])
	var target := str(pick["target"])
	check("协议接受突袭载荷", bool(ProtoScript.validate_payload("overrun",
		{"uid": uid, "target": target}).get("ok", false)), true)
	check("协议拒绝缺目标的突袭", bool(ProtoScript.validate_payload("overrun",
		{"uid": uid}).get("ok", true)), false)
	var s = SessionScript.new()
	var started: Dictionary = s.setup_new(st, {"a": "soviet", "b": "axis"}, null, "rostov-41", "2.1")
	check("开局", bool(started.get("ok", false)), true)
	var r: Dictionary = s.submit(ProtoScript.make_command("a", ProtoScript.new_command_id(),
		s.seq, "overrun", {"uid": uid, "target": target}))
	check("裁判接受突袭命令", bool(r.get("ok", false)), true)
	if not bool(r.get("ok", false)):
		print("  detail=", r.get("detail", r.get("error", "")))
		quit(1)
		return
	check("裁判记录突袭战斗", not s.combat.is_empty(), true)
	var d: Dictionary = s.combat.get("d", {})
	check("战果标记为突袭", bool(d.get("overrun", false)), true)
	check("突袭花费由裁判落账", float(s.state.unit_state[uid]["mp_spent"]) > 0.0, true)
	var def_need := int(d.get("def_loss", 0)) + int(d.get("def_retreat", 0))
	check("突袭掷出守方战果", def_need > 0, true)
	if def_need > 0:
		check("守方有战果时待选归守方", str(s.decision.get("owner", "")), "axis")
		check("守方待选为战斗减损", str(s.decision.get("kind", "")), Flow.K_COMBAT_LOSS)
		check("守方视图标出本席可答", bool(s._public_decision("b").get("mine", false)), true)
		check("攻方视图只看到等待", bool(s._public_decision("a").get("mine", true)), false)
		check("攻方视图不泄露守方选项", s._public_decision("a").has("options"), false)
		var def_ids: Array = d.get("defender_ids", [])
		if not def_ids.is_empty():
			check("守方战果未被自动应用",
				bool(s.state.unit_state[str(def_ids[0])].get("step_loss", false)), false)
	else:
		check("守方无战果时由攻方继续处理", str(s.decision.get("owner", "")) in ["soviet", ""], true)

	# 2) 联机盘面：点击突袭只提交 overrun，不在本机结算，也不开单机战果窗。
	var app = load("res://main.tscn").instantiate()
	app.work_id = "rostov-41"
	app.scenario_id = "2.1"
	var fake = FakeGuest.new()
	app.net_guest = fake
	app.game_mode = "NET"
	root.add_child(app)
	for i in 4:
		await process_frame
	check("客机盘面载入", app.state != null, true)
	if app.state == null:
		quit(1)
		return
	app.state.setup_active = false
	app.state.turn = 1
	app.state.active_side = "soviet"
	app.state.phase = GameState.Phase.MOVEMENT
	app.state.drop_zoc_cache()
	var pick2 := _find_overrun(app.state)
	check("盘面找到可突袭目标", not pick2.is_empty(), true)
	if pick2.is_empty():
		quit(1)
		return
	var uid2 := str(pick2["uid"])
	var target2 := str(pick2["target"])
	var units_before: int = app.state.hex_units(target2).size()
	app._run_overrun(uid2, target2)
	await process_frame
	await process_frame
	check("联机突袭提交 overrun", fake.submits.size(), 1)
	if not fake.submits.is_empty():
		check("突袭提交类型", str(fake.submits[0].get("kind", "")), "overrun")
		check("突袭载荷", fake.submits[0].get("payload", {}), {"uid": uid2, "target": target2})
	check("联机突袭不在本机开单机战果窗", app._pending_choice.is_empty(), true)
	check("联机突袭不在本机结算", app.state.hex_units(target2).size(), units_before)
	check("联机突袭不在本机扣 MP", float(app.state.unit_state[uid2].get("mp_spent", 0.0)), 0.0)
	app.queue_free()
	await process_frame

	# 3) 突袭战后推进与单机一致：不弹推进窗，裁判直接让全部参战单位推进 1 格；
	#    正常战斗仍保留玩家自选推进。
	var st3 := GameState.new()
	st3.load_work("rostov-41", "2.1", 23)
	st3.setup_auto_all()
	st3.setup_active = false
	st3.set_undo_enabled(false)
	st3.invalidate_zoc()
	var two := _find_advance_pair(st3)
	check("找到可验证突袭推进的两枚单位", not two.is_empty(), true)
	if not two.is_empty():
		var a1 := str(two["a1"])
		var a2 := str(two["a2"])
		var target3 := str(two["target"])
		var c_over := {"d": {"target": target3, "attacker_ids": [a1, a2], "def_retreat": 0,
			"overrun": true, "atk_steps_used": 0}, "stage": Flow.ST_ADVANCE, "plan": {}}
		Flow.settle_combat(st3, c_over)
		check("突袭推进自动收束", Flow.combat_done(c_over), true)
		check("突袭推进不产生待选", Flow.combat_decision(st3, c_over).is_empty(), true)
		check("突袭首枚自动进入目标格", str(st3.unit_state[a1]["hex"]), target3)
		check("突袭次枚自动进入目标格", str(st3.unit_state[a2]["hex"]), target3)

	var st4 := GameState.new()
	st4.load_work("rostov-41", "2.1", 23)
	st4.setup_auto_all()
	st4.setup_active = false
	st4.set_undo_enabled(false)
	st4.invalidate_zoc()
	var route := _find_multi_route(st4)
	check("找到可验证突袭多格推进的单位与路线", not route.is_empty(), true)
	if not route.is_empty():
		var mu := str(route["uid"])
		var mh1 := str(route["h1"])
		var c_multi := {"d": {"target": mh1, "attacker_ids": [mu], "def_retreat": 2,
			"overrun": true, "atk_steps_used": 0}, "stage": Flow.ST_ADVANCE, "plan": {}}
		Flow.settle_combat(st4, c_multi)
		check("突袭多格撤退仍不弹推进窗", Flow.combat_decision(st4, c_multi).is_empty(), true)
		check("突袭推进固定只进 1 格（与单机一致）", str(st4.unit_state[mu]["hex"]), mh1)
		check("突袭多格撤退推进后战斗结束", Flow.combat_done(c_multi), true)

	# 正常战斗仍要由玩家勾选推进单位与路径。
	var st5 := GameState.new()
	st5.load_work("rostov-41", "2.1", 23)
	st5.setup_auto_all()
	st5.setup_active = false
	st5.set_undo_enabled(false)
	st5.invalidate_zoc()
	var route5 := _find_multi_route(st5)
	check("找到正常战斗多格推进路线", not route5.is_empty(), true)
	if not route5.is_empty():
		var nu := str(route5["uid"])
		var nh1 := str(route5["h1"])
		var nh2 := str(route5["h2"])
		var c_norm := {"d": {"target": nh1, "attacker_ids": [nu], "def_retreat": 2,
			"overrun": false, "atk_steps_used": 0}, "stage": Flow.ST_ADVANCE, "plan": {}}
		Flow.settle_combat(st5, c_norm)
		var ndec: Dictionary = Flow.combat_decision(st5, c_norm)
		check("正常战斗仍产出推进待选", str(ndec.get("kind", "")), Flow.K_ADVANCE)
		var nans: Dictionary = Flow.apply_answer(st5, c_norm, ndec,
			{"units": [nu], "paths": {nu: [nh2]}})
		check("正常战斗推进按所选路径执行", bool(nans.get("ok", false)), true)
		check("正常战斗推进到达路径末格", str(st5.unit_state[nu]["hex"]), nh2)

	print("\nNET OVERRUN  %s  fails=%d" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(0 if fails == 0 else 1)
