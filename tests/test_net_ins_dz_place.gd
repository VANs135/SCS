extends SceneTree

## INS 全剧本联机门禁 + DZ/LZ 放置命令：
##   - 5.1 自由放置；5.2 历史「A45.05 or A39.11」二选一；
##   - 5.9 自由/历史二选一，5.10 历史方案直接收口；
##   - 只有空降方能改自己的标记；敌方能看到已落下的标记，但看不到落格操作详情。

const Caps = preload("res://scripts/net/net_caps.gd")
const SessionScript = preload("res://scripts/net/match_session.gd")
const ProtoScript = preload("res://scripts/net/protocol.gd")
const ViewMirror = preload("res://scripts/net/view_mirror.gd")

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _cmd(s, seat: String, kind: String, payload: Dictionary) -> Dictionary:
	return s.submit(ProtoScript.make_command(seat, ProtoScript.new_command_id(),
		int(s.seq), kind, payload))


func _run() -> void:
	for sid in ["5.1", "5.2", "5.3", "5.4", "5.5", "5.6",
			"5.7", "5.8", "5.9", "5.10", "5.11", "5.12"]:
		check("INS %s 联机开放" % sid,
			bool(Caps.scenario_gate("it-never-snows", sid).get("ok", false)), true)
		var st_all := GameState.new()
		check("INS %s 可载入" % sid, st_all.load_work("it-never-snows", sid, 23), true)
		var s_all = SessionScript.new()
		check("INS %s 可开局" % sid, bool(s_all.setup_new(st_all,
			{"a": "allied", "b": "german"}, null, "it-never-snows", sid).get("ok", false)), true)

	# 1) 5.1：自由放置，敌方不能代替盟军下命令。
	var st := GameState.new()
	check("5.1 载入", st.load_work("it-never-snows", "5.1", 23), true)
	check("5.1 进入 DZ/LZ 放置", st.dz_active, true)
	check("5.1 是自由放置", str(st.dz_mode), "planned")
	var s = SessionScript.new()
	check("5.1 会话开局", bool(s.setup_new(st, {"a": "allied", "b": "german"}, null,
		"it-never-snows", "5.1").get("ok", false)), true)
	var marker := "1ABN-DIV"
	var hx := str(st.dz_marker(marker).get("historicalHex", ""))
	check("5.1 有历史参考格", hx != "", true)
	var wrong: Dictionary = _cmd(s, "b", "air_dz_place", {"marker": marker, "hex": hx})
	check("5.1 德军不能放置盟军 DZ", bool(wrong.get("ok", true)), false)
	check("5.1 拒绝码是席位", str(wrong.get("code", "")), ProtoScript.ERR_WRONG_SEAT)
	var choose_bad: Dictionary = _cmd(s, "a", "air_dz_choose", {"choice": "free"})
	check("5.1 自由放置不弹二选一", bool(choose_bad.get("ok", true)), false)
	# 分幅格号带下划线（E_Top）也必须能走协议校验，否则 101 师 DZ 无法手放。
	var top_hex := str(st.dz_marker("101-DIV").get("historicalHex", ""))
	check("5.1 101 师历史格带下划线", top_hex.contains("_"), true)
	var top_place: Dictionary = _cmd(s, "a", "air_dz_place", {"marker": "101-DIV", "hex": top_hex})
	check("5.1 带下划线和格号可放置", bool(top_place.get("ok", false)), true)
	var place: Dictionary = _cmd(s, "a", "air_dz_place", {"marker": marker, "hex": hx})
	check("5.1 盟军放置被接受", bool(place.get("ok", false)), true)
	check("5.1 标记落到指定格", str(s.state.dz_marker(marker).get("hex", "")), hx)
	var unplace: Dictionary = _cmd(s, "a", "air_dz_unplace", {"marker": marker})
	check("5.1 盟军可回手 DZ", bool(unplace.get("ok", false)), true)
	check("5.1 回手后标记清空", str(s.state.dz_marker(marker).get("hex", "")), "")
	var unplace_wrong: Dictionary = _cmd(s, "b", "air_dz_unplace", {"marker": marker})
	check("5.1 德军不能回手盟军 DZ", bool(unplace_wrong.get("ok", true)), false)
	var place_again: Dictionary = _cmd(s, "a", "air_dz_place", {"marker": marker, "hex": hx})
	check("5.1 回手后可重放", bool(place_again.get("ok", false)), true)
	check("5.1 重放后标记回到原格", str(s.state.dz_marker(marker).get("hex", "")), hx)
	var confirm_early: Dictionary = _cmd(s, "a", "air_dz_confirm", {})
	check("5.1 未放完不能确认", bool(confirm_early.get("ok", true)), false)
	var msg_a: Dictionary = place.get("messages", {}).get("a", {})
	var air_a: Dictionary = (msg_a.get("view", {}) as Dictionary).get("air", {})
	check("5.1 盟军视图带放置结果", str((air_a.get("last", {}) as Dictionary).get("hex", "")), hx)
	var msg_b: Dictionary = place.get("messages", {}).get("b", {})
	var air_b: Dictionary = (msg_b.get("view", {}) as Dictionary).get("air", {})
	check("5.1 德军看到 DZ 标记", (air_b.get("markers", []) as Array).size() > 0, true)
	check("5.1 德军看不到落格操作详情", (air_b.get("last", {}) as Dictionary).has("hex"), false)
	check("5.1 德军结果里也没有落格",
		((air_b.get("last", {}) as Dictionary).get("result", {}) as Dictionary).has("hex"), false)
	var guest := GameState.new()
	check("5.1 客机载入", guest.load_work("it-never-snows", "5.1", 23), true)
	ViewMirror.apply(guest, msg_a.get("view", {}) as Dictionary)
	check("5.1 客机镜像落格", str(guest.dz_marker(marker).get("hex", "")), hx)
	# 回手/改选后，客机必须拿到裁判选中的标记，否则下一次点盘面会放错标记。
	var msg_un: Dictionary = unplace.get("messages", {}).get("a", {})
	var air_un: Dictionary = (msg_un.get("view", {}) as Dictionary).get("air", {})
	check("5.1 回手视图带重选标记", str(air_un.get("dzSelected", "")), marker)
	ViewMirror.apply(guest, msg_un.get("view", {}) as Dictionary)
	check("5.1 客机镜像回手重选", str(guest.dz_selected), marker)

	# 1b) 5.1 也可以一次按历史格铺满，再确认进入初设。
	var sth := GameState.new()
	check("5.1 历史铺满载入", sth.load_work("it-never-snows", "5.1", 24), true)
	var sh = SessionScript.new()
	check("5.1 历史铺满会话", bool(sh.setup_new(sth, {"a": "allied", "b": "german"}, null,
		"it-never-snows", "5.1").get("ok", false)), true)
	var hist_all: Dictionary = _cmd(sh, "a", "air_dz_historical", {})
	check("5.1 按历史格铺满", bool(hist_all.get("ok", false)), true)
	check("5.1 全部标记已放置", int(sh.state.dz_placed_count()), int(sh.state.dz_markers.size()))
	var confirm_all: Dictionary = _cmd(sh, "a", "air_dz_confirm", {})
	check("5.1 全部放置后可确认", bool(confirm_all.get("ok", false)), true)
	check("5.1 确认后离开放置步", bool(sh.state.dz_active), false)
	check("5.1 确认后进入初设", bool(sh.state.setup_active), true)

	# 2) 5.2：历史方案的波兰旅两格二选一。
	var st2 := GameState.new()
	check("5.2 载入", st2.load_work("it-never-snows", "5.2", 23), true)
	check("5.2 保留二选一窗", st2.dz_active, true)
	check("5.2 待选标记是波兰旅", str(st2.dz_alt_marker), "POL")
	check("5.2 高亮两格", (st2.dz_alt_options as Array).size(), 2)
	var s2 = SessionScript.new()
	check("5.2 会话开局", bool(s2.setup_new(st2, {"a": "allied", "b": "german"}, null,
		"it-never-snows", "5.2").get("ok", false)), true)
	var alt_hx := str((st2.dz_alt_options as Array)[1])
	var alt: Dictionary = _cmd(s2, "a", "air_dz_place", {"marker": "POL", "hex": alt_hx})
	check("5.2 盟军选历史格", bool(alt.get("ok", false)), true)
	check("5.2 选完自动确认", bool(s2.state.dz_active), false)
	check("5.2 波兰旅落到所选格", str(s2.state.dz_marker("POL").get("hex", "")), alt_hx)
	# 原文多选格在初设结束前可改选；固定历史格仍被状态层拒绝。
	check("5.2 选完进入初设", bool(s2.state.setup_active), true)
	var rechoose: Dictionary = _cmd(s2, "a", "air_dz_unplace", {"marker": "POL"})
	check("5.2 多选 DZ 可收回", bool(rechoose.get("ok", false)), true)
	check("5.2 收回后重开二选一", bool(s2.state.dz_active), true)
	check("5.2 收回后待选仍是 POL", str(s2.state.dz_alt_marker), "POL")
	var other_hx := str((s2.state.dz_alt_options as Array)[0])
	var replace: Dictionary = _cmd(s2, "a", "air_dz_place", {"marker": "POL", "hex": other_hx})
	check("5.2 可改选另一历史格", bool(replace.get("ok", false)), true)
	check("5.2 改选后重新关门", bool(s2.state.dz_active), false)
	check("5.2 波兰旅改落另一格", str(s2.state.dz_marker("POL").get("hex", "")), other_hx)

	# 3) 5.10：历史方案无需玩家逐格放，直接收口并免空投点。
	var st10 := GameState.new()
	check("5.10 载入", st10.load_work("it-never-snows", "5.10", 23), true)
	check("5.10 先二选一", str(st10.dz_mode), "choice")
	var s10 = SessionScript.new()
	check("5.10 会话开局", bool(s10.setup_new(st10, {"a": "allied", "b": "german"}, null,
		"it-never-snows", "5.10").get("ok", false)), true)
	var hist: Dictionary = _cmd(s10, "a", "air_dz_choose", {"choice": "historical"})
	check("5.10 选历史方案", bool(hist.get("ok", false)), true)
	check("5.10 历史方案已收口", bool(s10.state.dz_active), false)
	check("5.10 历史方案免空投点", bool(s10.state.air_no_points), true)

	# 4) 5.9：自由方案继续进入 2.1b 放置。
	var st9 := GameState.new()
	check("5.9 载入", st9.load_work("it-never-snows", "5.9", 23), true)
	var s9 = SessionScript.new()
	check("5.9 会话开局", bool(s9.setup_new(st9, {"a": "allied", "b": "german"}, null,
		"it-never-snows", "5.9").get("ok", false)), true)
	var bypass_hx := str(st9.dz_marker("1ABN-DIV").get("historicalHex", ""))
	var bypass_place: Dictionary = _cmd(s9, "a", "air_dz_place",
		{"marker": "1ABN-DIV", "hex": bypass_hx})
	check("5.9 未选方案不能直接放置", bool(bypass_place.get("ok", true)), false)
	var bypass_hist: Dictionary = _cmd(s9, "a", "air_dz_historical", {})
	check("5.9 未选方案不能铺历史格", bool(bypass_hist.get("ok", true)), false)
	var free: Dictionary = _cmd(s9, "a", "air_dz_choose", {"choice": "free"})
	check("5.9 选自由方案", bool(free.get("ok", false)), true)
	check("5.9 自由方案继续放置", bool(s9.state.dz_active), true)
	check("5.9 自由方案回到 planned", str(s9.state.dz_mode), "planned")

	# 5) 重新进入 5.10，验证历史选择不能改。
	var again: Dictionary = _cmd(s10, "a", "air_dz_choose", {"choice": "free"})
	check("5.10 已选不能改", bool(again.get("ok", true)), false)

	print("NET INS DZ PLACE fails=", fails)
	quit(1 if fails > 0 else 0)