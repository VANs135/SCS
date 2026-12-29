extends SceneTree

## 联机 PVE 回归：FJ 由 AI 轴心进攻（人类盟军防守）时，空降飘散/地形损失等
## 没有 side 字段的规划器待选归轴心；AI 必须自己作答，不能因为 owner 判空
## 而一直返回 acted=false 让主机卡在「AI 行动中」。
##
## 运行：godot --headless --path . --script tests/test_net_pve_fj_ai_axis.gd

const SessionScript = preload("res://scripts/net/match_session.gd")
const Proto = preload("res://scripts/net/protocol.gd")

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
		print("FAIL  ", label, "  got=", str(got), " want=", str(want))


func _run() -> void:
	var st := GameState.new()
	check("FJ 5.1 载入", st.load_work("fallschirmjaeger", "5.1", 5101), true)
	st.setup_active = false
	st.active_side = "axis"
	st.phase = GameState.Phase.AIR_DROP
	# 第 3 回合起结算会先进入 initial 飘散阶段（第 1 回合是 allocate 防空）。
	st.turn = 3
	st.begin_phase()
	var planner = st.airdrop_mod
	# 手工排一单伞降：结算时会先产生无 side 字段的飘散待选（归轴心）。
	var queued := false
	for raw in planner.airdrop_roster():
		var cand := str(raw)
		if planner.heads.has(cand):
			continue
		for choice in planner.airdrop_choices(cand):
			var mode := str(choice).trim_suffix("_reduced")
			if mode != "paradrop":
				continue
			for test_hex in st.hexes:
				var placed: Dictionary = planner.queue_order(cand, str(test_hex), str(choice))
				if bool(placed.get("ok", false)):
					queued = true
					break
			if queued:
				break
		if queued:
			break
	check("排入一单伞降", queued, true)
	if not queued:
		_finish()
		return
	var session = SessionScript.new()
	var sr: Dictionary = session.setup_new(st, {"a": "allied"}, null,
		"fallschirmjaeger", "5.1", {"axis": "recruit"})
	check("联机 PVE 开局", bool(sr.get("ok", false)), true)

	var saw_axis_pending := false
	var answered := 0
	var stalled := ""
	for i in 80:
		var pending: Dictionary = planner.controls().get("pending", {})
		if not pending.is_empty():
			var owner := str(pending.get("side", "axis"))
			if owner == "axis":
				saw_axis_pending = true
			else:
				# 人类盟军作答防空：直接放弃这一项，继续推进。
				var hr: Dictionary = session.submit(Proto.make_command("a",
					Proto.new_command_id(), session.seq, "air_choice", {"choice": ""}))
				if not bool(hr.get("ok", false)):
					stalled = "盟军防空作答被拒"
					break
				continue
		var r: Dictionary = session.pump_ai_beat()
		if not bool(r.get("ok", false)):
			stalled = str(r.get("detail", ""))
			break
		if bool(r.get("acted", false)):
			if not pending.is_empty() and str(pending.get("side", "axis")) == "axis":
				answered += 1
		if str(st.phase_key()) != "air_drop" and str(st.active_side) != "axis":
			break
		if pending.is_empty() and not bool(r.get("acted", false)) \
				and str(st.active_side) != "axis":
			break
	check("AI 轴心处理到了自己名下的空中待选", saw_axis_pending, true)
	check("AI 轴心作答成功不失败", stalled, "")
	check("AI 轴心处理了空中待选", answered >= 1, true)
	check("AI 未停表", session._ai_stalled, false)
	_finish()


func _finish() -> void:
	print("FJ PVE AI AXIS  PASS=%d  FAIL=%d" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
