extends SceneTree

## FJ 5.1 的联机空运首片：
##   - FJ 5.1 进大厅，5.2/5.3 仍挡；
##   - 轴心安排 Ju-52，盟军看不到预定落点；
##   - 结算后待选按归属作答：防空盟军、飘散/地形损失轴心；
##   - 非作答方提交 air_choice 被裁判拒绝。

const Caps = preload("res://scripts/net/net_caps.gd")
const SessionScript = preload("res://scripts/net/match_session.gd")
const ProtoScript = preload("res://scripts/net/protocol.gd")
const ViewMirror = preload("res://scripts/net/view_mirror.gd")
const NetAirdropScript = preload("res://scripts/net/airdrop_net.gd")

const WORK := "fallschirmjaeger"
const SID := "5.1"

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	# 1) 能力表：只放 5.1，其他 FJ 剧本继续挡。
	check("FJ 5.1 开放", bool(Caps.scenario_gate(WORK, "5.1").get("ok", false)), true)
	check("FJ 5.2 仍挡", bool(Caps.scenario_gate(WORK, "5.2").get("ok", true)), false)
	check("FJ 5.3 仍挡", bool(Caps.scenario_gate(WORK, "5.3").get("ok", true)), false)

	# 2) 裁判会话：把 FJ 推进到空降阶段。
	var st := GameState.new()
	check("FJ 5.1 载入", st.load_work(WORK, SID), true)
	st.setup_active = false
	st.active_side = "axis"
	st.phase = GameState.Phase.AIR_DROP
	st.turn = 3
	st.begin_phase()
	check("FJ 进入空降阶段", int(st.phase), GameState.Phase.AIR_DROP)
	check("FJ 规划器在", st.airdrop_mod != null, true)
	check("FJ 名册非空", st.airdrop_mod.airdrop_roster().size() > 0, true)
	check("FJ 初始在规划", bool(st.airdrop_mod.controls().get("planning", false)), true)

	var s = SessionScript.new()
	var started: Dictionary = s.setup_new(st, {"axis": "axis", "allied": "allied"}, null, WORK, SID)
	check("FJ 会话开局", bool(started.get("ok", false)), true)
	var va: Dictionary = s.view_for("axis")
	var vb: Dictionary = s.view_for("allied")
	var aa: Dictionary = va.get("air", {})
	var ab: Dictionary = vb.get("air", {})
	check("轴心视图是 FJ 模式", str(aa.get("mode", "")), Caps.AIR_FJ_PLANNING)
	check("盟军视图是 FJ 模式", str(ab.get("mode", "")), Caps.AIR_FJ_PLANNING)
	check("轴心拿到完整账本", (aa.get("ledger", {}) as Dictionary).has("orders"), true)
	check("盟军不拿订单", ((ab.get("ledger", {}) as Dictionary).get("orders", {}) as Dictionary).is_empty(), true)

	# 3) 找一枚可安排的算子与合法落点，由轴心提交 air_plan。
	var uid := ""
	var hx := ""
	var choice := ""
	for raw in st.airdrop_mod.airdrop_roster():
		var candidate := str(raw) if not raw is Dictionary else str((raw as Dictionary).get("uid", ""))
		if candidate == "":
			continue
		var choices: Dictionary = st.airdrop_mod.airdrop_choices(candidate)
		if choices.is_empty():
			continue
		for mode in choices:
			for test_hex in st.hexes:
				var placed: Dictionary = st.airdrop_mod.placement(
					candidate, str(test_hex), str(mode).trim_suffix("_reduced"),
					str(mode).ends_with("_reduced"))
				if bool(placed.get("ok", false)):
					uid = candidate
					hx = str(test_hex)
					choice = str(mode)
					break
			if uid != "":
				break
		if uid != "":
			break
	check("找到可安排算子", uid != "", true)
	check("找到合法落点", hx != "", true)
	check("找到入场方式", choice != "", true)
	if uid != "":
		var alien: Dictionary = s.submit(ProtoScript.make_command("allied",
			ProtoScript.new_command_id(), s.seq, "air_plan",
			{"uid": uid, "hex": hx, "choice": choice}))
		check("盟军不能安排 Ju-52", bool(alien.get("ok", true)), false)
		check("拒绝码是席位", str(alien.get("code", "")), ProtoScript.ERR_WRONG_SEAT)

		var seq_before := int(s.seq)
		var cid := ProtoScript.new_command_id()
		var planned: Dictionary = s.submit(ProtoScript.make_command("axis", cid,
			seq_before, "air_plan", {"uid": uid, "hex": hx, "choice": choice}))
		check("轴心安排被接受", bool(planned.get("ok", false)), true)
		check("安排推进序号", int(s.seq), seq_before + 1)
		check("裁判记下订单", s.state.airdrop_mod.controls()["planned"].has(uid), true)
		var vb2: Dictionary = s.view_for("allied")
		check("盟军仍看不到订单",
				((vb2.get("air", {}).get("ledger", {}) as Dictionary).get("orders", {}) as Dictionary).is_empty(), true)

	# 4) 结算，检查第一个待选的归属并验证跨席拒绝。
		var resolved: Dictionary = s.submit(ProtoScript.make_command("axis",
			ProtoScript.new_command_id(), s.seq, "air_plan_resolve", {}))
		check("轴心结算被接受", bool(resolved.get("ok", false)), true)
		var pending: Dictionary = s.state.airdrop_mod.controls().get("pending", {})
		check("结算后出现待选", pending.is_empty(), false)
		if not pending.is_empty():
			var owner := str(pending.get("side", "axis"))
			var wrong_seat := "allied" if owner == "axis" else "axis"
			var options: Array = pending.get("options", [])
			var pick := ""
			if pending.get("type", "") == "terrainLoss":
				var units: Array = pending.get("units", [])
				if not units.is_empty():
					pick = str(units[0])
			elif not options.is_empty():
				pick = str(options[0])
			var wrong: Dictionary = s.submit(ProtoScript.make_command(wrong_seat,
				ProtoScript.new_command_id(), s.seq, "air_choice", {"choice": pick}))
			check("非作答方被拒", bool(wrong.get("ok", true)), false)
			var right: Dictionary = s.submit(ProtoScript.make_command(owner,
				ProtoScript.new_command_id(), s.seq, "air_choice", {"choice": pick}))
			check("作答方被接受", bool(right.get("ok", false)), true)
			check("待选推进", int(s.seq), seq_before + 3)
			var v_owner: Dictionary = s.view_for(owner)
			check("作答方视图有账本", (v_owner.get("air", {}) as Dictionary).has("ledger"), true)
			var after_pending: Dictionary = s.state.airdrop_mod.controls().get("pending", {})
			var after_owner := str(after_pending.get("side", "axis")) if not after_pending.is_empty() else ""
			var v_allied: Dictionary = s.view_for("allied")
			var allied_has_pending := (v_allied.get("air", {}).get("ledger", {}) as Dictionary).has("pending")
			if after_owner == "axis":
				check("盟军看不到轴心待选", allied_has_pending, false)
			elif after_owner == "allied":
				check("盟军收到自己的防空待选", allied_has_pending, true)

	# 5) 客机镜像：轴心账本落到客机 GameState，盟军只拿到公开账本。
		var mirror_st := GameState.new()
		check("客机载入同名剧本", mirror_st.load_work(WORK, SID), true)
		ViewMirror.apply(mirror_st, va)
		check("客机轴心有账本", (mirror_st.vp_ledger.get("airlift", {}) as Dictionary).has("orders"), true)
		ViewMirror.apply(mirror_st, vb)
		check("客机盟军没有订单", ((mirror_st.vp_ledger.get("airlift", {}) as Dictionary).get("orders", {}) as Dictionary).is_empty(), true)
		var ally_controls: Dictionary = mirror_st.airdrop_mod.controls()
		check("客机盟军账本可读", ally_controls.has("planning"), true)
		check("客机盟军没有预定单", (ally_controls.get("planned", {}) as Dictionary).is_empty(), true)

		# 6) air_choice 的席位门禁：防空待选归盟军，规划待选归轴心。
		var gate_st := GameState.new()
		gate_st.load_work(WORK, SID)
		gate_st.phase = GameState.Phase.AIR_DROP
		gate_st.vp_ledger["airlift"]["pending"] = {
			"type": "aa", "side": "allied", "uid": "C1", "options": [], "title": "test"}
		check("盟军可答防空", NetAirdropScript.side_can_act(gate_st, "allied", "air_choice"), true)
		check("轴心不能替盟军答防空", NetAirdropScript.side_can_act(gate_st, "axis", "air_choice"), false)
		gate_st.vp_ledger["airlift"]["pending"] = {"type": "scatter", "uid": "C272", "options": []}
		check("轴心可答飘散", NetAirdropScript.side_can_act(gate_st, "axis", "air_choice"), true)
		check("盟军不能替轴心答飘散", NetAirdropScript.side_can_act(gate_st, "allied", "air_choice"), false)

	print("FJ NET AIRDROP  ", "PASS" if fails == 0 else "FAIL", "  fails=", fails)
	quit(0 if fails == 0 else 1)

