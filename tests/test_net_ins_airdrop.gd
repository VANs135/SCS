extends SceneTree

## INS 5.4 历史空投的联机首片：
##   - FJ 与 INS 走不同能力口，FJ 不会被误放进联机；
##   - 5.4 的投送由裁判掷骰，客户端只提交 uid；
##   - 德军席能看到盟军的 DZ/LZ 盘面标记，但看不到放置/滑翔机待定与投送私有状态。

const Caps = preload("res://scripts/net/net_caps.gd")
const SessionScript = preload("res://scripts/net/match_session.gd")
const ProtoScript = preload("res://scripts/net/protocol.gd")
const ViewMirror = preload("res://scripts/net/view_mirror.gd")
const ServiceScript = preload("res://scripts/net/lobby_service.gd")

const SID := "5.4"
const UID := "INS-0448"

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
	# 1) 能力表：FJ 与 INS 不是同一套空降。
	check("FJ 是空运规划模式", Caps.air_mode("fallschirmjaeger"), Caps.AIR_FJ_PLANNING)
	check("FJ 5.3 开放", bool(Caps.scenario_gate("fallschirmjaeger", "5.3").get("ok", false)), true)
	check("INS 5.4 开放", bool(Caps.scenario_gate("it-never-snows", "5.4").get("ok", false)), true)
	check("INS 5.9 已开放",
		bool(Caps.scenario_gate("it-never-snows", "5.9").get("ok", false)), true)

	var svc = ServiceScript.new()
	var fj_room: Dictionary = svc.create_room("fj-host", "fallschirmjaeger", "5.3",
		"digest-fj", "axis", "FJ 5.3", false)
	check("大厅允许 FJ 5.3 房", bool(fj_room.get("ok", false)), true)
	var ins_room: Dictionary = svc.create_room("ins-host", "it-never-snows", "5.4",
		"digest-ins", "allied", "INS 5.4", false)
	check("大厅允许 INS 5.4", bool(ins_room.get("ok", false)), true)

	# 2) 裁判会话：5.4 载入即处于空降阶段。
	var st := GameState.new()
	check("INS 5.4 载入", st.load_work("it-never-snows", SID, 23), true)
	check("5.4 是历史落点", st.dz_active, false)
	check("5.4 无空投点", st.air_no_points, true)
	check("5.4 已有历史 DZ", st.dz_markers.size(), 3)
	check("5.4 初始在空降阶段", int(st.phase), GameState.Phase.AIR_DROP)
	check("5.4 先手盟军", str(st.active_side), "allied")
	check("名册含测试算子", st.airdrop_roster().any(
		func(e): return str((e as Dictionary).get("uid", "")) == UID), true)

	var s = SessionScript.new()
	var started: Dictionary = s.setup_new(st, {"a": "allied", "b": "german"}, null,
		"it-never-snows", SID)
	check("空投会话开局", bool(started.get("ok", false)), true)
	var va: Dictionary = s.view_for("a")
	var vb: Dictionary = s.view_for("b")
	check("盟军视图有空投块", str((va.get("air", {}) as Dictionary).get("mode", "")),
		Caps.AIR_INS_HISTORICAL)
	check("盟军看到历史 DZ", int((va.get("air", {}) as Dictionary).get("markers", []).size()), 3)
	check("德军也看到历史 DZ 标记", int((vb.get("air", {}) as Dictionary).get("markers", []).size()), 3)
	check("德军不拿 DZ 选中态",
		(vb.get("air", {}) as Dictionary).has("dzSelected"), false)
	check("德军不拿空投点数",
		(vb.get("air", {}) as Dictionary).has("points"), false)

	# 3) 席位与阶段门禁：德军不能替盟军投。
	var wrong: Dictionary = s.submit(ProtoScript.make_command("b",
		ProtoScript.new_command_id(), s.seq, "air_drop", {"uid": UID}))
	check("德军投送被拒", bool(wrong.get("ok", true)), false)
	check("拒绝码是席位", str(wrong.get("code", "")), ProtoScript.ERR_WRONG_SEAT)

	# 4) 盟军投送：裁判自己掷骰并推进序号。
	var seq_before := int(s.seq)
	var cid := ProtoScript.new_command_id()
	var drop: Dictionary = s.submit(ProtoScript.make_command("a", cid, seq_before,
		"air_drop", {"uid": UID}))
	check("盟军投送被接受", bool(drop.get("ok", false)), true)
	check("投送推进序号", int(s.seq), seq_before + 1)
	check("算子已落图", bool(s.state.unit_state.has(UID)), true)
	check("记录已投送", bool(s.state.air_done.get(UID, false)), true)
	var last: Dictionary = s.last_air
	check("结果带投送类型", str(last.get("kind", "")), "air_drop")
	check("结果带算子", str(last.get("uid", "")), UID)
	check("结果带序号", int(last.get("seq", -1)), seq_before + 1)
	var msg_a: Dictionary = drop.get("messages", {}).get("a", {})
	var air_a: Dictionary = (msg_a.get("view", {}) as Dictionary).get("air", {})
	check("盟军视图收到结果", str((air_a.get("last", {}) as Dictionary).get("uid", "")), UID)
	check("盟军视图清空选中", str(air_a.get("dropSelected", "")), "")
	var msg_b: Dictionary = drop.get("messages", {}).get("b", {})
	var air_b: Dictionary = (msg_b.get("view", {}) as Dictionary).get("air", {})
	check("德军视图收到公开结果", str((air_b.get("last", {}) as Dictionary).get("uid", "")), UID)
	check("德军结果不带滑翔机选项",
		((air_b.get("last", {}) as Dictionary).get("result", {}) as Dictionary).has("options"), false)
	var guest_b := GameState.new()
	check("德军客机载入同剧本", guest_b.load_work("it-never-snows", SID, 23), true)
	ViewMirror.apply(guest_b, msg_b.get("view", {}) as Dictionary)
	check("德军客机保留公开 DZ", guest_b.dz_markers.size(), 3)
	check("德军客机不保留已投送名册", guest_b.air_done.size(), 0)

	# 5) 重复命令返回原回执，不重复投送。
	var dup: Dictionary = s.submit(ProtoScript.make_command("a", cid, seq_before,
		"air_drop", {"uid": UID}))
	check("重发返回重复", bool(dup.get("duplicate", false)), true)
	check("重发不推进序号", int(s.seq), seq_before + 1)

	# 5.5) 断线恢复必须带着已投送名册，不能重连后再投一次。
	var snap: Dictionary = s.snapshot()
	var resumed = SessionScript.new()
	resumed.state = GameState.new()
	resumed.state.load_work("it-never-snows", SID, 23)
	resumed._restore(snap)
	check("恢复已投送名册", bool(resumed.state.air_done.get(UID, false)), true)
	check("恢复历史 DZ", resumed.state.dz_markers.size(), 3)
	check("恢复空投方", str(resumed.state.dz_side), "allied")

	# 6) 客机本地局面镜像：只同步盟军可见的 DZ 和已投送记录。
	var guest := GameState.new()
	check("客机载入同剧本", guest.load_work("it-never-snows", SID, 23), true)
	ViewMirror.apply(guest, msg_a.get("view", {}) as Dictionary)
	check("客机镜像 DZ 数", guest.dz_markers.size(), 3)
	check("客机镜像已投送", bool(guest.air_done.get(UID, false)), true)
	check("客机镜像落图", str(guest.unit_state.get(UID, {}).get("hex", "")),
		str(s.state.unit_state.get(UID, {}).get("hex", "")))

	print("NET INS 5.4 AIRDROP fails=", fails)
	quit(1 if fails > 0 else 0)