extends SceneTree

## 联机 UI/同步回归（本轮三条）：
##   1) FJ 空降标记是盘面公开事实：安排完订单后，盟军客机也要画得出伞降/机降/Ju-52 标记。
##   2) FJ 防空窗按席位开：防空待选归盟军时只有盟军看到同一套防空窗，轴心只看到等待。
##   3) 战斗交互：防守方席位拿到 combat_loss 待选，作答后两端盘面一致，阶段结束后不回退。

const SessionScript = preload("res://scripts/net/match_session.gd")
const Proto = preload("res://scripts/net/protocol.gd")
const ViewMirror = preload("res://scripts/net/view_mirror.gd")
const Flow = preload("res://scripts/core/decision_flow.gd")

var fails := 0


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

	func submit(kind: String, payload: Dictionary) -> Dictionary:
		submits.append({"kind": kind, "payload": payload.duplicate(true)})
		return {"ok": true}

	func answer(kind: String, choice: Dictionary) -> Dictionary:
		answers.append({"kind": kind, "choice": choice.duplicate(true)})
		return {"ok": true}


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	await _test_combat_defender_ui()
	await _test_fj_para_markers_mirror()
	await _test_fj_aa_window()
	print("\nNET UI SYNC  %s  fails=%d" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(0 if fails == 0 else 1)


# ---------------------------------------------------------------- 战斗

func _rostov_fight() -> Dictionary:
	var st := GameState.new()
	if not st.load_work("rostov-41", "2.1"):
		return {}
	st.setup_active = false
	st.turn = 1
	st.active_side = "axis"
	st.phase = GameState.Phase.COMBAT
	var axis := ""
	var soviet := ""
	for uid in st.unit_state:
		if not st.is_alive(str(uid)):
			continue
		var side := str(st.unit_side(str(uid)))
		if side == "axis" and axis == "" and st.regular_combat_unit(str(uid)):
			axis = str(uid)
		elif side == "soviet" and soviet == "" and st.regular_combat_unit(str(uid)):
			soviet = str(uid)
	if axis == "" or soviet == "":
		return {}
	var target := str(st.unit_state[soviet]["hex"])
	var from := ""
	for n in HexGrid.neighbors(target):
		if str(n) != "" and not st.unit_state.has(str(n)):
			from = str(n)
			break
	if from == "":
		return {}
	st.unit_state[axis]["hex"] = from
	var s = SessionScript.new()
	if not bool(s.setup_new(st, {"a": "axis", "b": "soviet"}, null, "rostov-41", "2.1").get("ok", false)):
		return {}
	return {"session": s, "axis": axis, "soviet": soviet, "target": target}


func _test_combat_defender_ui() -> void:
	var f := _rostov_fight()
	check("罗斯托夫装配战斗", not f.is_empty(), true)
	if f.is_empty():
		return
	var s = f["session"]
	var soviet := str(f["soviet"])
	# 手工摆一份“守方要减 1 步”的战果，绕开掷骰随机性。
	var d := {"ok": true, "target": str(f["target"]), "attack_side": "axis",
		"defender_ids": [soviet], "attacker_ids": [str(f["axis"])],
		"def_loss": 1, "def_retreat": 0, "atk_loss": 0, "atk_retreat": 0,
		"attack": 4.0, "defense": 1.0, "shift": 2, "column": 4, "roll": 7,
		"result": "A1"}
	s.combat = {"d": d, "stage": Flow.ST_DEF_LOSS, "plan": {}}
	s._refresh_decision()
	check("守方拿到战斗减损待选", str(s.decision.get("kind", "")), Flow.K_COMBAT_LOSS)
	check("待选归属守方", str(s.decision.get("owner", "")), "soviet")
	var vb: Dictionary = s.view_for("b")
	check("客机视图标出本席可答", bool(vb.get("decision", {}).get("mine", false)), true)
	check("客机视图带守方单位选项",
		((vb.get("decision", {}).get("options", {}) as Dictionary).get("units", []) as Array).size() >= 1, true)
	var va: Dictionary = s.view_for("a")
	check("攻方视图不给守方选项", bool(va.get("decision", {}).get("mine", true)), false)
	check("攻方视图不泄露单位选项",
		((va.get("decision", {}).get("options", {}) as Dictionary).get("units", []) as Array).size(), 0)

	# 客机 App：守方席位弹出战斗减损面板；攻方只有等待条。
	var guest_app = load("res://main.tscn").instantiate()
	var fake = FakeGuest.new()
	fake.client.seat = "b"
	fake.client.side = "soviet"
	fake.client.seq = int(s.seq) + 1
	fake.client.view = vb
	fake.client.decision = vb.get("decision", {})
	guest_app.work_id = "rostov-41"
	guest_app.scenario_id = "2.1"
	guest_app.game_mode = "NET"
	guest_app.net_guest = fake
	root.add_child(guest_app)
	await process_frame
	await process_frame
	await process_frame
	check("客机载入战斗盘面", guest_app.state != null, true)
	check("客机弹出战斗交互面板", guest_app.choice_card.visible, true)
	check("战斗减损复用单人窗口标题",
		str(guest_app.choice_title.text).ends_with("指派守方损失"), true)
	check("面板给出可点单位",
		guest_app.choice_card.find_child("loss_cell_" + str(f["soviet"]), true, false) != null, true)
	check("客机弹出同一张战斗结算卡", guest_app.result_card.visible, true)
	guest_app.queue_free()
	await process_frame

	var host_app = load("res://main.tscn").instantiate()
	var fake2 = FakeGuest.new()
	fake2.client.seat = "a"
	fake2.client.side = "axis"
	fake2.client.seq = int(s.seq) + 1
	fake2.client.view = va
	fake2.client.decision = va.get("decision", {})
	host_app.work_id = "rostov-41"
	host_app.scenario_id = "2.1"
	host_app.game_mode = "NET"
	host_app.net_guest = fake2
	root.add_child(host_app)
	await process_frame
	await process_frame
	await process_frame
	check("攻方只看等待条", host_app._net_decision_panel.visible, true)
	check("等待条是屏幕中上方小窗", host_app._net_decision_panel.size.y <= 80.0, true)
	check("等待条标题", str(host_app._net_decision_title.text), "等待对手")
	check("攻方没有可点单位", host_app._net_decision_body.find_children("*", "Button", true, false).size(), 0)
	host_app.queue_free()
	await process_frame

	# 守方作答，两端镜像后与裁判一致；再走完阶段，盘面不回退。
	var ans: Dictionary = s.submit(Proto.make_answer("b", str(s.decision.get("id", "")),
		s.seq, Flow.K_COMBAT_LOSS, {"steps": 0, "units": [soviet]}))
	check("守方作答被接受", bool(ans.get("ok", false)), true)
	var judge = s.state
	var mirror := GameState.new()
	mirror.load_work("rostov-41", "2.1")
	ViewMirror.apply(mirror, s.view_for("b"))
	var sov_state: Dictionary = judge.unit_state.get(soviet, {})
	var sov_mirror: Dictionary = mirror.unit_state.get(soviet, {})
	check("减损后客机步数同裁判", bool(sov_mirror.get("step_loss", false)),
		bool(sov_state.get("step_loss", false)))
	check("减损后客机位置同裁判", str(sov_mirror.get("hex", "")), str(sov_state.get("hex", "")))
	check("客机存活同裁判", mirror.is_alive(soviet), judge.is_alive(soviet))

	# 攻方推进（可选空推进），再结束阶段。
	var guard := 0
	while not s.decision.is_empty() and guard < 8:
		guard += 1
		var owner := str(s.decision.get("owner", ""))
		var seat := "a" if owner == "axis" else "b"
		var kind := str(s.decision.get("kind", ""))
		var choice := {}
		if kind == Flow.K_ADVANCE:
			choice = {"units": []}
		elif kind == Flow.K_COMBAT_LOSS:
			choice = {"steps": 0, "units": []}
		elif kind == Flow.K_RETREAT_HOP:
			choice = {"units": []}
		else:
			break
		var r: Dictionary = s.submit(Proto.make_answer(seat, str(s.decision.get("id", "")),
			s.seq, kind, choice))
		if not bool(r.get("ok", false)):
			print("  作答失败 kind=", kind, " owner=", owner, " ", r)
			break
	check("战斗收束", s.decision.is_empty(), true)
	check("战斗对象已清", s.combat.is_empty(), true)
	var before_phase := int(judge.phase)
	var ep: Dictionary = s.submit(Proto.make_command("a", Proto.new_command_id(),
		s.seq, "end_phase", {}))
	check("战斗结束后可结束阶段", bool(ep.get("ok", false)), true)
	check("阶段确实推进", int(judge.phase) != before_phase, true)
	ViewMirror.apply(mirror, s.view_for("b"))
	check("阶段结束后客机阶段同裁判", int(mirror.phase), int(judge.phase))
	check("阶段结束后客机行动方同裁判", str(mirror.active_side), str(judge.active_side))
	check("阶段结束后客机回合同裁判", int(mirror.turn), int(judge.turn))
	check("阶段结束后客机守方仍在原位", str(mirror.unit_state.get(soviet, {}).get("hex", "")),
		str(judge.unit_state.get(soviet, {}).get("hex", "")))


# ---------------------------------------------------------------- FJ 空降标记

func _test_fj_para_markers_mirror() -> void:
	var st := GameState.new()
	check("FJ 5.1 载入", st.load_work("fallschirmjaeger", "5.1"), true)
	st.setup_active = false
	st.active_side = "axis"
	st.phase = GameState.Phase.AIR_DROP
	st.turn = 3
	st.begin_phase()
	var s = SessionScript.new()
	check("FJ 联机开局", bool(s.setup_new(st, {"a": "axis", "b": "allied"},
		null, "fallschirmjaeger", "5.1").get("ok", false)), true)
	var plan_uid := ""
	var plan_hex := ""
	var plan_choice := ""
	for raw in st.airdrop_mod.airdrop_roster():
		var candidate := str(raw) if not raw is Dictionary else str((raw as Dictionary).get("uid", ""))
		if candidate == "":
			continue
		var choices: Dictionary = st.airdrop_mod.airdrop_choices(candidate)
		if choices.is_empty():
			continue
		for mode in choices:
			for test_hex in st.hexes:
				var placed: Dictionary = st.airdrop_mod.placement(candidate, str(test_hex),
					str(mode).trim_suffix("_reduced"), str(mode).ends_with("_reduced"))
				if bool(placed.get("ok", false)):
					plan_uid = candidate
					plan_hex = str(test_hex)
					plan_choice = str(mode)
					break
			if plan_uid != "":
				break
		if plan_uid != "":
			break
	check("找到可安排的空降算子", plan_uid != "", true)
	if plan_uid == "":
		return
	var r: Dictionary = s.submit(Proto.make_command("a", Proto.new_command_id(), s.seq,
		"air_plan", {"uid": plan_uid, "hex": plan_hex, "choice": plan_choice}))
	check("轴心安排被接受", bool(r.get("ok", false)), true)
	check("裁判账本有订单", not (s.state.airdrop_mod._ledger().get("orders", {}) as Dictionary).is_empty(), true)

	var vb: Dictionary = s.view_for("b")
	var ledger_b: Dictionary = (vb.get("air", {}) as Dictionary).get("ledger", {})
	check("盟军拿到公开空降订单（盘面标记）",
		not (ledger_b.get("orders", {}) as Dictionary).is_empty(), true)
	check("盟军拿不到规划待选", (ledger_b.get("pending", {}) as Dictionary).is_empty(), true)
	check("盟军拿不到空运余量风险字段（只给公开数）",
		ledger_b.has("remaining"), true)

	var mirror := GameState.new()
	check("盟军客机载入", mirror.load_work("fallschirmjaeger", "5.1"), true)
	ViewMirror.apply(mirror, vb)
	var marks: Array = mirror.airdrop_mod.map_markers() if mirror.airdrop_mod != null else []
	var para := 0
	for m in marks:
		if m is Dictionary and str(m.get("kind", "")) in ["para", "airland"]:
			para += 1
	check("盟军客机画得出空降占位标记", para > 0, true)

	# 轴心自己也要看得到（回归）。
	var mirror_a := GameState.new()
	mirror_a.load_work("fallschirmjaeger", "5.1")
	ViewMirror.apply(mirror_a, s.view_for("a"))
	var marks_a: Array = mirror_a.airdrop_mod.map_markers()
	var para_a := 0
	for m in marks_a:
		if m is Dictionary and str(m.get("kind", "")) in ["para", "airland"]:
			para_a += 1
	check("轴心画得出空降占位标记", para_a > 0, true)


# ---------------------------------------------------------------- FJ 防空窗

func _test_fj_aa_window() -> void:
	var st := GameState.new()
	check("FJ 防空载入", st.load_work("fallschirmjaeger", "5.1"), true)
	st.setup_active = false
	st.active_side = "axis"
	st.phase = GameState.Phase.AIR_DROP
	st.turn = 3
	st.begin_phase()
	var pending := {"type": "aaGuns", "hex": "H10", "side": "allied",
		"uid": "C272", "options": ["C501", "C502"], "title": "防空选炮"}
	st.vp_ledger["airlift"] = {
		"turn": 3, "stage": "resolving", "remaining": 4, "flown": 1, "lost": 0,
		"wrecks": {}, "heads": {}, "destroyedHeads": {}, "damage": {},
		"attempted": {}, "orders": {}, "pending": pending,
	}
	var app = load("res://main.tscn").instantiate()
	var fake = FakeGuest.new()
	fake.client.seat = "b"
	fake.client.side = "allied"
	fake.client.view = {"turn": 3, "phase": int(GameState.Phase.AIR_DROP),
		"activeSide": "axis", "air": {"mode": "fj_planning", "planner": "airlift",
			"ledger": st.vp_ledger["airlift"]}}
	app.work_id = "fallschirmjaeger"
	app.scenario_id = "5.1"
	app.game_mode = "NET"
	app.net_guest = fake
	root.add_child(app)
	await process_frame
	await process_frame
	await process_frame
	check("盟军客机载入防空局", app.state != null, true)
	app.local_side = "allied"
	app._refresh()
	check("盟军客机打开防空窗", app.air_aa_window.visible, true)
	check("防空窗是同一套开火按钮", app.air_aa_fire.visible, true)
	check("防空窗文案同单机", str(app.air_aa_pass.text), "放弃本格")

	app.local_side = "axis"
	app._refresh()
	check("轴心看不到盟军防空窗", app.air_aa_window.visible, false)
	app.queue_free()
	await process_frame
