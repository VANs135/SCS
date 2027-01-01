extends SceneTree

## 联机 PVE 回归：FJ 5.1 人类轴心（含同方队友）结算空中弹幕时，盟军 AI 作防守方
## 必须自动应答防空待选；否则 phase_end_block 一直拦着，主机/客机都会卡在“空中弹幕”。

const StoreScript = preload("res://scripts/net/match_store.gd")
const SessionScript = preload("res://scripts/net/match_session.gd")
const Proto = preload("res://scripts/net/protocol.gd")

var pass_n := 0
var fail_n := 0

func check(label: String, got, want) -> void:
	if got == want:
		pass_n += 1
		print("PASS  ", label)
	else:
		fail_n += 1
		print("FAIL  ", label, "  got=", got, " want=", want)

func _cmd(s, seat: String, kind: String, payload: Dictionary, tag: String) -> Dictionary:
	var msg: Dictionary = Proto.make_command(seat, "probe_%s_%d" % [tag, Time.get_ticks_usec()],
		int(s.seq), kind, payload)
	return s.submit(msg)

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var store = StoreScript.new()
	store.setup("user://net_tests", "m_fj_pve_air_%d" % Time.get_ticks_usec())
	var st = GameState.new()
	st.load_work("fallschirmjaeger", "5.1", 5101)
	var s = SessionScript.new()
	var sr: Dictionary = s.setup_new(st, {"a": "axis", "a2": "axis"}, store,
		"fallschirmjaeger", "5.1", {"allied": "recruit"})
	check("FJ 5.1 双人 PVE 开局", bool(sr.get("ok", false)), true)
	var r1: Dictionary = _cmd(s, "a", "end_phase", {}, "reorg")
	check("同方 a 锁定重整结束", bool(r1.get("ok", false)), true)
	check("单席锁定不推进", s.state.phase_key(), "reorganization")
	var r1b: Dictionary = _cmd(s, "a2", "end_phase", {}, "reorg2")
	check("同方 a2 补锁重整结束", bool(r1b.get("ok", false)), true)
	check("重整结束进入空中弹幕", s.state.phase_key(), "preBarrage")
	var planner = s.state.profile.get("air_support")
	var rows: Array = planner.airdrop_rows()
	var reserve: Array = rows[0]["units"] if not rows.is_empty() else []
	check("空中弹幕有可用飞机", reserve.is_empty(), false)
	var target := ""
	for uid in planner.fire.aa_units("allied"):
		target = str(s.state.unit_state[uid]["hex"])
		break
	check("剧本里盟军有防空单位", target != "", true)
	# 队友 a2 安排弹幕，房主 a 结算 -> 盟军 AI 防守方产生防空待选。
	var r2: Dictionary = _cmd(s, "a2", "air_plan",
		{"uid": str(reserve[0]), "hex": target, "choice": "barrage"}, "plan")
	check("队友安排空中弹幕", bool(r2.get("ok", false)), true)
	var r3: Dictionary = _cmd(s, "a", "air_plan_resolve", {}, "resolve")
	check("房主结算空中弹幕", bool(r3.get("ok", false)), true)
	var pending: Dictionary = planner.controls().get("pending", {})
	check("AI 防守方产生防空待选", str(pending.get("side", "")), "allied")
	var block: String = str(s.state.profile.phase_end_block(s.state))
	check("防空待选未答时阶段被拦住", block != "", true)

	var answered := 0
	var last_messages := {}
	for i in 10:
		if planner.controls().get("pending", {}).is_empty():
			break
		var ar: Dictionary = s.pump_ai_beat()
		check("AI 应答防空拍 %d 成功" % i, bool(ar.get("ok", false)), true)
		if bool(ar.get("acted", false)):
			answered += 1
			last_messages = ar.get("messages", {})
	check("AI 至少答应了防空", answered >= 1, true)
	check("防空待选清零", planner.controls().get("pending", {}), {})
	check("防空结清后阶段不再被拦", str(s.state.profile.phase_end_block(s.state)), "")
	var guest_view: Dictionary = (last_messages.get("a2", {}) as Dictionary).get("view", {})
	var guest_air: Dictionary = (guest_view.get("air", {}) as Dictionary).get("ledger", {})
	check("同方队友广播视图里待选也已清空", guest_air.get("pending", {}), {})
	var r4: Dictionary = _cmd(s, "a2", "end_phase", {}, "end")
	check("队友 a2 锁定结束阶段", bool(r4.get("ok", false)), true)
	check("单席锁定不推进阶段", s.state.phase_key(), "preBarrage")
	var r5: Dictionary = _cmd(s, "a", "end_phase", {}, "end2")
	check("房主 a 补锁后推进", bool(r5.get("ok", false)), true)
	check("阶段推进到空降", s.state.phase_key(), "airDrop")
	var end_msg: Dictionary = (r5.get("messages", {}) as Dictionary).get("a2", {})
	var end_logs: Array = end_msg.get("logs", [])
	check("结束阶段随 committed 下发新增战报行", end_logs.is_empty(), false)
	check("新增战报行含空降阶段标题", str(end_logs[end_logs.size() - 1]).contains("空降"), true)

	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
