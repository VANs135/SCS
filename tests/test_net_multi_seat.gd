extends SceneTree

## 多人同方（每方 1–4 席，最多 4V4，共享指挥）回归：
## 1) 大厅：每方 4 席建房 / 加入选边 / 满席 ROOM_FULL / 逐席清空 / 同方任一对家席位可答换边提议 / 联机 PVE 的 AI 方配置；
## 2) 裁判核：同方全席拿到同一份待选（mine=true），任意一席先提交先生效，后提交被拒；
## 3) 存档续局：4 席席位表与 aiSides 原样恢复。

const ServiceScript = preload("res://scripts/net/lobby_service.gd")
const StoreScript = preload("res://scripts/net/match_store.gd")
const SessionScript = preload("res://scripts/net/match_session.gd")
const ProtoScript = preload("res://scripts/net/protocol.gd")

const TARGET := "28.11"
const ATTACKERS := ["C121", "C122", "C123"]
const DEFENDER := "C004"

var fails := 0


class _DummyLobbyClient extends RefCounted:
	var called := false
	var last_error := ""

	func reply_side(_token: String, _accept: bool, _rev: int) -> String:
		called = true
		return ""


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_lobby()
	_test_resize_lobby()
	_test_session()
	print("FAILS ", fails)
	quit(1 if fails > 0 else 0)


func _test_lobby() -> void:
	var svc = ServiceScript.new()
	var cr: Dictionary = svc.create_room("房主", "rostov-41", "2.2", "digest-A", "axis",
		"多席测试", true, 0, 4)
	check("4 席房建房成功", bool(cr.get("ok", false)), true)
	var room0: Dictionary = cr.get("room", {})
	var code := str(room0.get("code", ""))
	var host_token := str(cr.get("token", ""))
	var seats0: Dictionary = room0.get("seats", {})
	check("每方 4 席共 8 槽", seats0.size(), 8)
	check("含 a2/a4/b2/b4",
		seats0.has("a2") and seats0.has("a4") and seats0.has("b2") and seats0.has("b4"), true)
	check("等待室拿到 maxPerSide=4", int(room0.get("maxPerSide", 0)), 4)
	check("默认无 AI 方", (room0.get("aiSides", {"x": 1}) as Dictionary).is_empty(), true)

	# 加入顺序：第 2 人先补对手方 b（兼容 1V1），之后哪边人少补哪边。
	var j2: Dictionary = svc.join_room(code, "玩家2", "", "digest-A")
	check("第 2 人先补对手方 b", str(j2.get("seat", "")), "b")
	var j3: Dictionary = svc.join_room(code, "玩家3", "", "digest-A")
	check("第 3 人补房主方队友 a2", str(j3.get("seat", "")), "a2")
	check("a2 与房主同阵营",
		str((j3.get("room", {}).get("seats", {}) as Dictionary).get("a2", {}).get("side", "")), "axis")
	var j4: Dictionary = svc.join_room(code, "玩家4", "", "digest-A", "soviet")
	check("指定对手方落到 b2", str(j4.get("seat", "")), "b2")
	var j5: Dictionary = svc.join_room(code, "玩家5", "", "digest-A", "axis")
	check("指定房主方落到 a3", str(j5.get("seat", "")), "a3")
	var j6: Dictionary = svc.join_room(code, "玩家6", "", "digest-A", "axis")
	check("第 6 人落到 a4", str(j6.get("seat", "")), "a4")
	var j7: Dictionary = svc.join_room(code, "玩家7", "", "digest-A", "soviet")
	check("第 7 人落到 b3", str(j7.get("seat", "")), "b3")
	var j8: Dictionary = svc.join_room(code, "玩家8", "", "digest-A", "soviet")
	check("第 8 人落到 b4", str(j8.get("seat", "")), "b4")
	check("8 席坐满", bool(j8.get("ok", false)), true)
	var j9: Dictionary = svc.join_room(code, "玩家9", "", "digest-A")
	check("第 9 人被拒 ROOM_FULL", str(j9.get("code", "")), "ROOM_FULL")
	var j_full_b: Dictionary = svc.join_room(code, "玩家9", "", "digest-A", "soviet")
	check("指定满员方被拒 ROOM_FULL", str(j_full_b.get("code", "")), "ROOM_FULL")
	var tokens := {"a2": str(j3.get("token", "")), "b3": str(j7.get("token", "")),
		"b4": str(j8.get("token", ""))}

	# 逐席清空：只清指定那一席，其余席位与凭证不受影响；房主席不能被清。
	var kicked: Dictionary = svc.kick_guest(host_token, "b4")
	check("房主可清空指定 b4 席", bool(kicked.get("ok", false)), true)
	check("清席回执带席位号", str(kicked.get("seat", "")), "b4")
	var room_now: Dictionary = svc.get_by_code(code)
	check("b4 已空", (room_now.get("seats", {}).get("b4", {}) as Dictionary).is_empty(), true)
	check("a2 仍在席", not (room_now.get("seats", {}).get("a2", {}) as Dictionary).is_empty(), true)
	check("b3 仍在席", not (room_now.get("seats", {}).get("b3", {}) as Dictionary).is_empty(), true)
	check("被踢席凭证失效", bool(svc.set_online(tokens["b4"], false).get("ok", false)), false)
	var kick_a: Dictionary = svc.kick_guest(host_token, "a")
	check("房主席不能被清", str(kick_a.get("code", "")), "BAD_SEAT")
	var j10: Dictionary = svc.join_room(code, "替补", "", "digest-A", "soviet")
	check("清席后新人可补 b4", str(j10.get("seat", "")), "b4")
	tokens["b4"] = str(j10.get("token", ""))

	# 换边提议：对家方任一席（这里用 b4，不是 b）同意都算数。
	var rev_prop := int(svc.get_by_code(code).get("rev", 0))
	var prop: Dictionary = svc.update_room(host_token, {"hostSide": "soviet"}, rev_prop)
	check("有对手在座时换边先成提议", bool(prop.get("ok", false)), true)
	check("提议未立即改阵营", str(prop.get("room", {}).get("hostSide", "")), "axis")
	check("提议内容 hostSide=soviet",
		str((prop.get("room", {}).get("swapProposal", {}) as Dictionary).get("hostSide", "")), "soviet")
	var rev_rep := int((prop.get("room", {}) as Dictionary).get("rev", 0))
	var rep: Dictionary = svc.reply_side(tokens["b4"], true, rev_rep)
	check("对家方 b4 席可同意换边", bool(rep.get("ok", false)), true)
	check("同意回执带席位号", str(rep.get("seat", "")), "b4")
	check("同意后房主改执苏军", str((rep.get("room", {}) as Dictionary).get("hostSide", "")), "soviet")
	var seats_swapped: Dictionary = (rep.get("room", {}) as Dictionary).get("seats", {})
	check("a2 随房主改执苏军", str(seats_swapped.get("a2", {}).get("side", "")), "soviet")
	check("b3 随客方改执德军", str(seats_swapped.get("b3", {}).get("side", "")), "axis")
	var rep_host: Dictionary = svc.reply_side(host_token, true, int((rep.get("room", {}) as Dictionary).get("rev", 0)))
	check("房主席不能回应换边提议", str(rep_host.get("code", "")), "NOT_GUEST")

	# 联机 PVE：房主把对手方设为 AI（不占人类席位、不能加入、免在座即可开局）。
	var cr2: Dictionary = svc.create_room("房主", "rostov-41", "2.2", "digest-A", "axis",
		"AI 测试房", true, 0, 4)
	var room_ai: Dictionary = cr2.get("room", {})
	var code2 := str(room_ai.get("code", ""))
	var t2 := str(cr2.get("token", ""))
	var set_ai: Dictionary = svc.update_room(t2, {"aiSides": {"soviet": "recruit"}},
		int(room_ai.get("rev", 0)))
	check("房主可把对手方设为 AI", bool(set_ai.get("ok", false)), true)
	check("room 记录 AI 方难度",
		str((set_ai.get("room", {}).get("aiSides", {}) as Dictionary).get("soviet", "")), "recruit")
	check("AI 方席位不出现在等待室",
		(set_ai.get("room", {}).get("seats", {}) as Dictionary).has("b"), false)
	check("AI 房仍保留队友槽 a2",
		(set_ai.get("room", {}).get("seats", {}) as Dictionary).has("a2"), true)
	var j_ai: Dictionary = svc.join_room(code2, "想进对手方", "", "digest-A", "soviet")
	check("AI 方不能加入", str(j_ai.get("code", "")), "BAD_SIDE")
	var j_team: Dictionary = svc.join_room(code2, "队友", "", "digest-A")
	check("AI 房里队友加入房主方 a2", str(j_team.get("seat", "")), "a2")
	check("队友未准备不能开局", str(svc.start_match(t2).get("code", "")), "NOT_READY")
	var t_team := str(j_team.get("token", ""))
	var r_team: Dictionary = svc.set_ready(t_team, true, int(svc.get_by_code(code2).get("rev", 0)))
	check("队友准备成功", bool(r_team.get("ok", false)), true)
	var r_host: Dictionary = svc.set_ready(t2, true, int(svc.get_by_code(code2).get("rev", 0)))
	check("房主准备成功", bool(r_host.get("ok", false)), true)
	var st_ai: Dictionary = svc.start_match(t2)
	check("AI 方无需在座即可开局", bool(st_ai.get("ok", false)), true)
	check("开局 seats 只含人类席位",
		st_ai.get("seats", {}) == {"a": "axis", "a2": "axis"}, true)
	check("开局带 aiSides", st_ai.get("aiSides", {}) == {"soviet": "recruit"}, true)

	# 对手方有真人时选 PVE：自动把对手方真人并到同方空席，再设对手方 AI（不再弹回 PVP）。
	var cr3: Dictionary = svc.create_room("房主", "rostov-41", "2.2", "digest-A", "axis",
		"占座测试", true, 0, 4)
	var code3 := str((cr3.get("room", {}) as Dictionary).get("code", ""))
	var j3b: Dictionary = svc.join_room(code3, "客", "", "digest-A")
	check("对手席已入席 b", str(j3b.get("seat", "")), "b")
	var t3b := str(j3b.get("token", ""))
	var set_ai_ok: Dictionary = svc.update_room(str(cr3.get("token", "")),
		{"aiSides": {"soviet": "recruit"}}, int(svc.get_by_code(code3).get("rev", 0)))
	check("对手方有真人时选 AI 成功", bool(set_ai_ok.get("ok", false)), true)
	var seats3: Dictionary = (set_ai_ok.get("room", {}) as Dictionary).get("seats", {})
	check("原 b 席已空出（AI 方席位隐藏）", seats3.has("b"), false)
	check("对手方真人并到同方 a2", str((seats3.get("a2", {}) as Dictionary).get("player", "")), "客")
	check("并席后设好对手方 AI", str((set_ai_ok.get("room", {}) as Dictionary).get("aiSides", {}).get("soviet", "")), "recruit")
	check("并席后原凭证仍有效且席位号变 a2", svc.seat_in_room(code3, t3b), "a2")
	# 同方没有空席（1V1）时仍拒绝：提示先调大人数。
	var cr3s: Dictionary = svc.create_room("房主", "rostov-41", "2.2", "digest-A", "axis",
		"占座测试1V1", true, 0, 1)
	var code3s := str((cr3s.get("room", {}) as Dictionary).get("code", ""))
	svc.join_room(code3s, "客", "", "digest-A")
	var set_ai_full: Dictionary = svc.update_room(str(cr3s.get("token", "")),
		{"aiSides": {"soviet": "recruit"}}, int(svc.get_by_code(code3s).get("rev", 0)))
	check("同方无空席设 AI 被拒", str(set_ai_full.get("code", "")), "SEAT_TAKEN")
	var cr4: Dictionary = svc.create_room("房主", "rostov-41", "2.2", "digest-A", "axis",
		"非法 AI 方", true, 0, 4)
	var set_ai_self: Dictionary = svc.update_room(str(cr4.get("token", "")),
		{"aiSides": {"axis": "recruit"}}, int((cr4.get("room", {}) as Dictionary).get("rev", 0)))
	check("房主所在方不能设为 AI", str(set_ai_self.get("code", "")), "BAD_SIDE")
	var set_ai_empty: Dictionary = svc.update_room(str(cr4.get("token", "")),
		{"aiSides": {"soviet": ""}}, int(svc.get_by_code(str((cr4.get("room", {}) as Dictionary).get("code", ""))).get("rev", 0)))
	check("AI 难度为空被拒", str(set_ai_empty.get("code", "")), "BAD_CONFIG")

	# 房主 + 同方队友 a2、对手方无真人（空席或 AI）：换边不挂提议，直接生效。
	# （旧逻辑把 a2..a4 也算竞对手方有人，提议挂起后没人能答，start_match 返回 SIDE_PENDING。）
	var cr5: Dictionary = svc.create_room("房主", "rostov-41", "2.2", "digest-A", "axis",
		"仅队友换边", true, 0, 4)
	var code5 := str((cr5.get("room", {}) as Dictionary).get("code", ""))
	var t5 := str(cr5.get("token", ""))
	var j5t: Dictionary = svc.join_room(code5, "队友", "", "digest-A", "axis")
	check("仅队友房队友入 a2", str(j5t.get("seat", "")), "a2")
	check("只有同方队友时 _has_guest 为假", svc._has_guest(svc.get_by_code(code5)), false)
	var chg: Dictionary = svc.update_room(t5, {"hostSide": "soviet"},
		int(svc.get_by_code(code5).get("rev", 0)))
	check("只有同方队友时换边直接生效", bool(chg.get("ok", false)), true)
	check("换边后 hostSide=soviet",
		str((chg.get("room", {}) as Dictionary).get("hostSide", "")), "soviet")
	check("换边不挂提议",
		((chg.get("room", {}) as Dictionary).get("swapProposal", {"x": 1}) as Dictionary).is_empty(), true)
	check("队友随房主改执苏军", str(((chg.get("room", {}) as Dictionary).get("seats", {})
		as Dictionary).get("a2", {}).get("side", "")), "soviet")
	# 换边后应能把对手方设为 AI 并正常开局（旧逻辑这里会 SIDE_PENDING）。
	var ai5: Dictionary = svc.update_room(t5, {"aiSides": {"axis": "recruit"}},
		int(svc.get_by_code(code5).get("rev", 0)))
	check("仅队友房换边后可设对手 AI", bool(ai5.get("ok", false)), true)
	check("设 AI 后 aiSides 为 axis",
		str((ai5.get("room", {}) as Dictionary).get("aiSides", {}).get("axis", "")), "recruit")
	svc.set_ready(t5, true, int(svc.get_by_code(code5).get("rev", 0)))
	svc.set_ready(str(j5t.get("token", "")), true, int(svc.get_by_code(code5).get("rev", 0)))
	var st5: Dictionary = svc.start_match(t5)
	check("仅队友房换边后不再 SIDE_PENDING",
		str(st5.get("code", "")) == "SIDE_PENDING", false)
	check("仅队友房换边后可开局", bool(st5.get("ok", false)), true)

	# AI 对手 + 同方队友：换边直接生效，AI 随对手方重映射到新的对手方，不残留挂起提议。
	var cr6: Dictionary = svc.create_room("房主", "rostov-41", "2.2", "digest-A", "axis",
		"AI+队友换边", true, 0, 4)
	var code6 := str((cr6.get("room", {}) as Dictionary).get("code", ""))
	var t6 := str(cr6.get("token", ""))
	var ai6: Dictionary = svc.update_room(t6, {"aiSides": {"soviet": "recruit"}},
		int(svc.get_by_code(code6).get("rev", 0)))
	check("AI 房设 AI 成功", bool(ai6.get("ok", false)), true)
	var j6t: Dictionary = svc.join_room(code6, "队友", "", "digest-A", "axis")
	check("AI 房队友入 a2", str(j6t.get("seat", "")), "a2")
	check("AI 对手 + 同方队友时 _has_guest 为假", svc._has_guest(svc.get_by_code(code6)), false)
	var chg6: Dictionary = svc.update_room(t6, {"hostSide": "soviet"},
		int(svc.get_by_code(code6).get("rev", 0)))
	check("AI 对手 + 同方队友时换边直接生效", bool(chg6.get("ok", false)), true)
	check("AI 房换边后 hostSide=soviet",
		str((chg6.get("room", {}) as Dictionary).get("hostSide", "")), "soviet")
	check("AI 房换边不挂提议",
		((chg6.get("room", {}) as Dictionary).get("swapProposal", {"x": 1}) as Dictionary).is_empty(), true)
	var ai6_after: Dictionary = (chg6.get("room", {}) as Dictionary).get("aiSides", {})
	check("AI 房换边后 AI 跟随到新对手方德军",
		str(ai6_after.get("axis", "")), "recruit")
	check("AI 房换边后旧苏军方不再挂 AI", ai6_after.has("soviet"), false)

	# 等待室守卫：同方队友 a2 不算换边同意方；b 系对手才算。
	var home = load("res://home.tscn").instantiate()
	home.lobby_room_data = {"seats": {"a": {"side": "axis"}, "a2": {"side": "axis"},
		"b": {}, "b2": {}}}
	check("只有同方队友时等待室不认为对手方有人", home._lobby_has_other_players(), false)
	home.lobby_room_data = {"seats": {"a": {"side": "axis"}, "a2": {"side": "axis"},
		"b": {}, "b2": {"side": "soviet"}},
		"swapProposal": {"hostSide": "soviet", "guestSide": "axis"}, "rev": 1}
	check("b2 有对手时等待室认为对手方有人", home._lobby_has_other_players(), true)
	var dummy_client := _DummyLobbyClient.new()
	home.lobby_client = dummy_client
	home.lobby_token = "tok"
	home.lobby_match_seat = "a2"
	home._lobby_reply_side(true)
	check("a2 席回应换边被守卫拦下", dummy_client.called, false)
	home.lobby_match_seat = "b2"
	home._lobby_reply_side(true)
	check("b2 席回应换边放行到大厅客户端", dummy_client.called, true)
	home.free()


## 房主在等待室改每方人数（1V1–4V4）：席位增删、满席拒绝、有人占高番号席位时禁止缩小、准备清空。
func _test_resize_lobby() -> void:
	var svc = ServiceScript.new()
	var cr: Dictionary = svc.create_room("房主", "rostov-41", "2.2", "digest-A", "axis",
		"改人数测试", true, 0, 4)
	var code := str((cr.get("room", {}) as Dictionary).get("code", ""))
	var t_host := str(cr.get("token", ""))
	var rev0 := int((cr.get("room", {}) as Dictionary).get("rev", 0))
	var r_ready: Dictionary = svc.set_ready(t_host, true, rev0)
	check("改人数前房主可准备", bool(r_ready.get("ok", false)), true)
	var rev1 := int((r_ready.get("room", {}) as Dictionary).get("rev", 0))
	var shrink: Dictionary = svc.update_room(t_host, {"maxPerSide": 1}, rev1)
	check("4V4 房可缩为 1V1", bool(shrink.get("ok", false)), true)
	var r1: Dictionary = shrink.get("room", {})
	check("缩为 1V1 后 maxPerSide=1", int(r1.get("maxPerSide", 0)), 1)
	check("1V1 只剩 a/b 两席", r1.get("seats", {}).keys().size(), 2)
	check("缩人数清空准备", bool((r1.get("seats", {}).get("a", {}) as Dictionary).get("ready", true)), false)
	check("改人数推进 rev", int(r1.get("rev", 0)) > rev1, true)

	var j_b: Dictionary = svc.join_room(code, "对手", "", "digest-A")
	check("1V1 对手入 b 席", str(j_b.get("seat", "")), "b")
	var j_full: Dictionary = svc.join_room(code, "第三人", "", "digest-A")
	check("1V1 第三个人被拒 ROOM_FULL", str(j_full.get("code", "")), "ROOM_FULL")
	var j_full_side: Dictionary = svc.join_room(code, "同方", "", "digest-A", "axis")
	check("1V1 同方也满员 ROOM_FULL", str(j_full_side.get("code", "")), "ROOM_FULL")

	var rev2 := int(svc.get_by_code(code).get("rev", 0))
	var grow: Dictionary = svc.update_room(t_host, {"maxPerSide": 3}, rev2)
	check("1V1 可扩为 3V3", bool(grow.get("ok", false)), true)
	var r3: Dictionary = grow.get("room", {})
	check("3V3 共 6 席", (r3.get("seats", {}) as Dictionary).keys().size(), 6)
	check("3V3 含 a2/a3/b2/b3",
		(r3.get("seats", {}) as Dictionary).has("a2")
		and (r3.get("seats", {}) as Dictionary).has("a3")
		and (r3.get("seats", {}) as Dictionary).has("b2")
		and (r3.get("seats", {}) as Dictionary).has("b3"), true)
	check("扩容后原 b 席还在",
		not ((r3.get("seats", {}) as Dictionary).get("b", {}) as Dictionary).is_empty(), true)
	var j_a2: Dictionary = svc.join_room(code, "队友", "", "digest-A")
	check("3V3 新玩家落同方 a2", str(j_a2.get("seat", "")), "a2")

	var rev3 := int(svc.get_by_code(code).get("rev", 0))
	var shrink2: Dictionary = svc.update_room(t_host, {"maxPerSide": 2}, rev3)
	check("a2 在座时 3V3 可缩为 2V2", bool(shrink2.get("ok", false)), true)
	check("2V2 保留在座的 a2",
		not (((shrink2.get("room", {}) as Dictionary).get("seats", {}) as Dictionary)
			.get("a2", {}) as Dictionary).is_empty(), true)
	check("2V2 共 4 席",
		((shrink2.get("room", {}) as Dictionary).get("seats", {}) as Dictionary).keys().size(), 4)
	var rev4 := int(svc.get_by_code(code).get("rev", 0))
	var shrink_bad: Dictionary = svc.update_room(t_host, {"maxPerSide": 1}, rev4)
	check("a2 有玩家在座不能缩为 1V1", str(shrink_bad.get("code", "")), "SEAT_TAKEN")
	check("被拒后人数保持 2",
		int((svc.get_by_code(code) as Dictionary).get("maxPerSide", 0)), 2)
	var rev4b := int(svc.get_by_code(code).get("rev", 0))
	var bad_zero: Dictionary = svc.update_room(t_host, {"maxPerSide": 0}, rev4b)
	check("每方 0 人被拒", str(bad_zero.get("code", "")), "BAD_CONFIG")
	var bad_five: Dictionary = svc.update_room(t_host, {"maxPerSide": 5}, rev4b)
	check("每方 5 人被拒", str(bad_five.get("code", "")), "BAD_CONFIG")

	# 联机 PVE：设 AI 后缩人数仍然可用，AI 方不占席不算占座。
	var cr2: Dictionary = svc.create_room("房主", "rostov-41", "2.2", "digest-A", "axis",
		"AI 改人数", true, 0, 4)
	var code2 := str((cr2.get("room", {}) as Dictionary).get("code", ""))
	var t2 := str(cr2.get("token", ""))
	var rev_ai := int((cr2.get("room", {}) as Dictionary).get("rev", 0))
	var ai_on: Dictionary = svc.update_room(t2, {"aiSides": {"soviet": "veteran"}}, rev_ai)
	check("AI 房设 AI 成功", bool(ai_on.get("ok", false)), true)
	var rev_ai2 := int((ai_on.get("room", {}) as Dictionary).get("rev", 0))
	var ai_shrink: Dictionary = svc.update_room(t2, {"maxPerSide": 2}, rev_ai2)
	check("AI 房可把 4V4 缩为 2V2", bool(ai_shrink.get("ok", false)), true)
	var ai_room: Dictionary = ai_shrink.get("room", {})
	check("AI 房 2V2 只展示房主方 a/a2 两槽",
		(ai_room.get("seats", {}) as Dictionary).has("a")
		and (ai_room.get("seats", {}) as Dictionary).has("a2")
		and not (ai_room.get("seats", {}) as Dictionary).has("a3"), true)
	check("AI 房 2V2 maxPerSide=2", int(ai_room.get("maxPerSide", 0)), 2)
	# 私房改人数后重新取邀请：满席吊销后仍能拿到可用邀请。
	var cr3: Dictionary = svc.create_room("房主", "rostov-41", "2.2", "digest-A", "axis",
		"私房改人数", false, 0, 4)
	var code3 := str((cr3.get("room", {}) as Dictionary).get("code", ""))
	var t3 := str(cr3.get("token", ""))
	var inv3 := str(svc.invite_for_host(t3).get("inviteToken", ""))
	check("私房初始邀请可用", inv3 != "", true)
	svc.update_room(t3, {"maxPerSide": 1}, int(svc.get_by_code(code3).get("rev", 0)))
	svc.join_room(code3, "对手", inv3, "digest-A")
	check("私房 1V1 坐满后邀请吊销", str(svc.invite_for_host(t3).get("inviteToken", "")) != inv3, true)
	svc.update_room(t3, {"maxPerSide": 2}, int(svc.get_by_code(code3).get("rev", 0)))
	var inv_new := str(svc.invite_for_host(t3).get("inviteToken", ""))
	var j_new: Dictionary = svc.join_room(code3, "新队友", inv_new, "digest-A")
	check("扩为 2V2 后新邀请可入席", bool(j_new.get("ok", false)), true)


func _test_session() -> void:
	var mid := "m_ms_%d" % (int(Time.get_unix_time_from_system() * 1000.0) % 1000000)
	var store = StoreScript.new()
	store.setup("user://net_tests", mid)
	var st := GameState.new()
	check("罗斯托夫 2.2 载入", st.load_work("rostov-41", "2.2", 23), true)
	var s = SessionScript.new()
	var seat_map := {"a": "soviet", "a2": "soviet", "b": "axis", "b2": "axis"}
	var started: Dictionary = s.setup_new(st, seat_map, store, "rostov-41", "2.2")
	check("4 席同方开局快照写入", bool(started.get("ok", false)), true)
	check("同方席位列表", s.side_seats("soviet") == ["a", "a2"], true)
	check("对家席位列表", s.side_seats("axis") == ["b", "b2"], true)
	check("a2 视图可取", s.view_for("a2").has("setup"), true)

	# 队友 a2 与房主 a 交替结束阶段：同方任意席都能推进本方阶段。
	var guard := 0
	var prev_seq := int(s.seq)
	while guard < 12 and not (str(s.state.active_side) == "soviet" \
			and int(s.state.phase) == GameState.Phase.COMBAT):
		var seat := "a2" if guard % 2 == 0 else "a"
		var r: Dictionary = s.submit(ProtoScript.make_command(seat, ProtoScript.new_command_id(),
			s.seq, "end_phase", {}))
		check("同方队友结束阶段 #%d" % guard, bool(r.get("ok", false)), true)
		prev_seq = int(s.seq)
		guard += 1
	check("到达战斗阶段", int(s.state.phase), GameState.Phase.COMBAT)
	var stale: Dictionary = s.submit(ProtoScript.make_command("a", ProtoScript.new_command_id(),
		prev_seq - 1, "end_phase", {}))
	check("同方共享提交后旧序号被拒", str(stale.get("code", "")), ProtoScript.ERR_STALE_SEQ)

	# 队友 a2 发起进攻；掷骰后待选归德军，德军两席都拿到同一份选项。
	var rc: Dictionary = s.submit(ProtoScript.make_command("a2", ProtoScript.new_command_id(), s.seq,
		"combat", {"target": TARGET, "attackers": ATTACKERS}))
	check("队友 a2 可发起进攻", bool(rc.get("ok", false)), true)
	var msgs: Dictionary = rc.get("messages", {})
	check("四席都收到提交回执", msgs.has("a") and msgs.has("a2") and msgs.has("b") and msgs.has("b2"), true)
	var dec_b: Dictionary = (msgs.get("b", {}) as Dictionary).get("decision", {})
	var dec_b2: Dictionary = (msgs.get("b2", {}) as Dictionary).get("decision", {})
	var dec_a: Dictionary = (msgs.get("a", {}) as Dictionary).get("decision", {})
	var dec_a2: Dictionary = (msgs.get("a2", {}) as Dictionary).get("decision", {})
	check("守方 b 拿到选项", bool(dec_b.get("mine", false)), true)
	check("守方 b2 同样拿到选项", bool(dec_b2.get("mine", false)), true)
	check("同方两席看到同一待选编号", str(dec_b.get("id", "")), str(dec_b2.get("id", "")))
	check("守方两席选项一致", dec_b.get("options", {}) == dec_b2.get("options", {}), true)
	check("攻方 a 只看到等待", bool(dec_a.get("mine", true)), false)
	check("攻方 a2 拿不到守方选项", dec_a2.has("options"), false)

	# 非归属方不能作答。
	var wrong: Dictionary = s.submit(ProtoScript.make_answer("a2", str(dec_b.get("id", "")), s.seq,
		"combat_loss", {"units": [DEFENDER], "steps": 2}))
	check("非归属方不能代答", str(wrong.get("code", "")), ProtoScript.ERR_NOT_DECIDER)

	# 守方 b2 先提交先生效；b 拿旧待选再答被拒，序号不再增加。
	var seq_at_dec := int(s.seq)
	var dec_id := str(dec_b.get("id", ""))
	var ans: Dictionary = s.submit(ProtoScript.make_answer("b2", dec_id, seq_at_dec,
		"combat_loss", {"units": [DEFENDER], "steps": 2}))
	check("守方 b2 先提交先生效", bool(ans.get("ok", false)), true)
	var seq_after_answer := int(s.seq)
	check("作答后序号递增", seq_after_answer > seq_at_dec, true)
	var late: Dictionary = s.submit(ProtoScript.make_answer("b", dec_id, seq_at_dec,
		"combat_loss", {"units": [DEFENDER], "steps": 2}))
	check("同方后手拿旧待选再答被拒", bool(late.get("ok", true)), false)
	check("后手被拒不推进序号", int(s.seq), seq_after_answer)

	# 存档续局保留 4 席席位表与当前待选。
	var restored: Dictionary = SessionScript.resume(store, mid)
	check("续局恢复成功", bool(restored.get("ok", false)), true)
	var s2 = restored.get("session")
	check("续局保留队友 a2", str(s2.seats.get("a2", "")), "soviet")
	check("续局保留对家 b2", str(s2.seats.get("b2", "")), "axis")
	check("续局保留当前待选编号", str(s2.decision.get("id", "")), str(s.decision.get("id", "")))
	check("续局保留序号", int(s2.seq), int(s.seq))