extends SceneTree

## 联机等待室「自选换边 + 房主踢人」回归：
## - 非房主可凭原席位凭证直接换到对面阵营空席（保留凭证、清空准备、推进 rev）；
## - 对面是 AI 或已满席时拒绝，旧 rev 拒绝，房主不能用自选换边接口；
## - 房主仍可逐席踢人，被踢席位凭证失效；
## - 等待室自己席位行显示「换边」、房主其他席位行显示「踢人」，不可换边时不出现按钮。

const ServiceScript = preload("res://scripts/net/lobby_service.gd")

const WORK := "rostov-41"
const SCEN := "2.2"
const SIDE_A := "axis"
const SIDE_B := "soviet"

var fails := 0


class FakeLobbyClient:
	var opened := true
	var last_error := ""
	var last_rtt_ms := 12
	var switch_calls: Array = []
	var update_calls: Array = []
	var req_seq := 1

	func poll() -> Array:
		return []

	func close() -> void:
		opened = false

	func hello(_work_filter: String = "") -> String:
		return ""

	func ping() -> String:
		return ""

	func room_info(_code: String, _token: String = "") -> String:
		return ""

	func switch_side(token: String, rev: int) -> String:
		switch_calls.append({"token": token, "rev": rev})
		var rid := "sw_%d" % req_seq
		req_seq += 1
		return rid

	func update_room(token: String, patch: Dictionary, rev: int) -> String:
		update_calls.append({"token": token, "patch": patch, "rev": rev})
		var rid := "upd_%d" % req_seq
		req_seq += 1
		return rid


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _labels_contain(node: Node, needle: String) -> bool:
	for raw in node.find_children("*", "Label", true, false):
		var t = (raw as Label).get("text")
		if t is String and (t as String).contains(needle):
			return true
	return false


func _run() -> void:
	var svc = ServiceScript.new()
	var cr: Dictionary = svc.create_room("房主", WORK, SCEN, "digest-A", SIDE_A,
		"换边测试", true, 0, 4)
	check("4V4 建房成功", bool(cr.get("ok", false)), true)
	var code := str((cr.get("room", {}) as Dictionary).get("code", ""))
	var host_token := str(cr.get("token", ""))
	var jb: Dictionary = svc.join_room(code, "客B", "", "digest-A", SIDE_B)
	var ja2: Dictionary = svc.join_room(code, "队友A2", "", "digest-A", SIDE_A)
	check("b 席入席", str(jb.get("seat", "")), "b")
	check("a2 席入席", str(ja2.get("seat", "")), "a2")
	var b_token := str(jb.get("token", ""))
	var a2_token := str(ja2.get("token", ""))

	# 先设一个准备，验证换边会清空全员准备并推进 rev。
	var rev0 := int(svc.get_by_code(code).get("rev", 0))
	svc.set_ready(host_token, true, rev0)
	svc.set_ready(b_token, true, rev0)
	rev0 = int(svc.get_by_code(code).get("rev", 0))
	var sw: Dictionary = svc.switch_side(a2_token, rev0)
	check("队友 a2 可自选换到对面 b2", bool(sw.get("ok", false)), true)
	check("换边回执带新席位 b2", str(sw.get("seat", "")), "b2")
	check("换边回执带原席位 a2", str(sw.get("from", "")), "a2")
	check("换边回执目标阵营", str(sw.get("side", "")), SIDE_B)
	var room_after: Dictionary = (sw.get("room", {}) as Dictionary)
	var seats_after: Dictionary = room_after.get("seats", {})
	check("原 a2 席已空", (seats_after.get("a2", {"x": 1}) as Dictionary).is_empty(), true)
	var b2 := seats_after.get("b2", {}) as Dictionary
	check("b2 席是原队友", str(b2.get("player", "")), "队友A2")
	check("b2 席阵营变为对面", str(b2.get("side", "")), SIDE_B)
	check("换边后全员准备清空",
		bool((seats_after.get("a", {}) as Dictionary).get("ready", true)) == false
		and bool(b2.get("ready", true)) == false, true)
	check("换边推进 rev", int(room_after.get("rev", 0)), rev0 + 1)
	# 原凭证仍指向本人新席位。
	var rev1 := int(room_after.get("rev", 0))
	var rdy: Dictionary = svc.set_ready(a2_token, true, rev1)
	check("原席位凭证换边后仍有效", bool(rdy.get("ok", false)), true)
	check("换边后按新席玩家名仍可准备",
		str(((rdy.get("room", {}) as Dictionary).get("seats", {}) as Dictionary).get("b2", {}).get("player", "")),
		"队友A2")

	# 客席 b 换到房主方空出的 a2。
	var rev2 := int((rdy.get("room", {}) as Dictionary).get("rev", 0))
	var sw_b: Dictionary = svc.switch_side(b_token, rev2)
	check("客席 b 可自选换到对面 a2", bool(sw_b.get("ok", false)), true)
	check("客席 b 新席位 a2", str(sw_b.get("seat", "")), "a2")
	check("客席 b 换边后目标阵营", str(sw_b.get("side", "")), SIDE_A)
	var seats_b: Dictionary = (sw_b.get("room", {}) as Dictionary).get("seats", {})
	check("原 b 席已空", (seats_b.get("b", {"x": 1}) as Dictionary).is_empty(), true)
	check("a2 席仍不是房主身份", bool((seats_b.get("a2", {}) as Dictionary).get("host", true)), false)

	# 房主不能走自选换边接口，旧 rev 被拒。
	var rev3 := int((sw_b.get("room", {}) as Dictionary).get("rev", 0))
	check("房主不能走自选换边", str(svc.switch_side(host_token, rev3).get("code", "")), "NOT_GUEST")
	check("旧 rev 换边被拒", str(svc.switch_side(b_token, rev2).get("code", "")), "REV_MISMATCH")

	# 房主踢人：可踢 a2，被踢凭证失效，房主 a 不可踢。
	var kick: Dictionary = svc.kick_guest(host_token, "a2")
	check("房主可踢走 a2", bool(kick.get("ok", false)), true)
	check("被踢凭证失效", bool(svc.set_online(b_token, true).get("ok", false)), false)
	check("房主自己不可被踢", str(svc.kick_guest(host_token, "a").get("code", "")), "BAD_SEAT")

	# 对面是 AI：不允许自选换边。
	var ai_svc = ServiceScript.new()
	var ai_cr: Dictionary = ai_svc.create_room("房主", WORK, SCEN, "digest-A", SIDE_A,
		"PVE 换边", true, 0, 4, {SIDE_B: "recruit"})
	var ai_code := str((ai_cr.get("room", {}) as Dictionary).get("code", ""))
	var ai_join: Dictionary = ai_svc.join_room(ai_code, "队友", "", "digest-A", SIDE_A)
	check("AI 房同方队友落在 a2", str(ai_join.get("seat", "")), "a2")
	var ai_rev := int(ai_svc.get_by_code(ai_code).get("rev", 0))
	check("对面是 AI 时换边被拒",
		str(ai_svc.switch_side(str(ai_join.get("token", "")), ai_rev).get("code", "")), "BAD_SIDE")
	# 房主整队换边要保留 PVE：AI 跟随到新的对手方。
	var ai_host_sw: Dictionary = ai_svc.update_room(str(ai_cr.get("token", "")),
		{"hostSide": SIDE_B}, int(ai_svc.get_by_code(ai_code).get("rev", 0)))
	check("AI 房房主自选换边成功", bool(ai_host_sw.get("ok", false)), true)
	check("AI 房换边后房主方翻转",
		str((ai_host_sw.get("room", {}) as Dictionary).get("hostSide", "")), SIDE_B)
	check("AI 房换边后 AI 跟随到新对手方",
		str(((ai_host_sw.get("room", {}) as Dictionary).get("aiSides", {}) as Dictionary).get(SIDE_A, "")),
		"recruit")

	# 1V1 对面无空席：拒绝换边（房主仍可通过整队换边提议）。
	var one_svc = ServiceScript.new()
	var one_cr: Dictionary = one_svc.create_room("房主", WORK, SCEN, "digest-A", SIDE_A,
		"1V1 换边", true, 0, 1)
	var one_code := str((one_cr.get("room", {}) as Dictionary).get("code", ""))
	var one_join: Dictionary = one_svc.join_room(one_code, "对手", "", "digest-A", SIDE_B)
	var one_rev := int(one_svc.get_by_code(one_code).get("rev", 0))
	check("1V1 对面无空席换边被拒",
		str(one_svc.switch_side(str(one_join.get("token", "")), one_rev).get("code", "")), "SIDE_FULL")

	# 多人选 PVE：对手方已有真人时，自动把真人并到同方空席再设 AI，模式不弹回 PVP。
	var pve_svc = ServiceScript.new()
	var pve_cr: Dictionary = pve_svc.create_room("房主", WORK, SCEN, "digest-A", SIDE_A,
		"多人PVE", true, 0, 4)
	var pve_code := str((pve_cr.get("room", {}) as Dictionary).get("code", ""))
	var pve_guest: Dictionary = pve_svc.join_room(pve_code, "客B", "", "digest-A", SIDE_B)
	check("PVE 前客席在 b", str(pve_guest.get("seat", "")), "b")
	var pve_rev := int(pve_svc.get_by_code(pve_code).get("rev", 0))
	var pve_ai: Dictionary = pve_svc.update_room(str(pve_cr.get("token", "")),
		{"aiSides": {SIDE_B: "veteran"}}, pve_rev)
	check("多人选 PVE 设 AI 成功", bool(pve_ai.get("ok", false)), true)
	var pve_room: Dictionary = (pve_ai.get("room", {}) as Dictionary).duplicate(true)
	var pve_seats: Dictionary = pve_room.get("seats", {})
	check("PVE 模式保留在对手方",
		str((pve_room.get("aiSides", {}) as Dictionary).get(SIDE_B, "")), "veteran")
	check("PVE 并席后客席落同方 a2",
		str((pve_seats.get("a2", {}) as Dictionary).get("player", "")), "客B")
	check("PVE 并席后对手方席位被 AI 隐藏", pve_seats.has("b"), false)
	check("PVE 并席后原凭证仍指向 a2",
		pve_svc.seat_in_room(pve_code, str(pve_guest.get("token", ""))), "a2")
	# 同方无空席（1V1 房）时不能并席，明确拒绝设 AI 且不动原席位。
	var pve_one_svc = ServiceScript.new()
	var pve_one_cr: Dictionary = pve_one_svc.create_room("房主", WORK, SCEN, "digest-A", SIDE_A,
		"1V1多人PVE", true, 0, 1)
	var pve_one_code := str((pve_one_cr.get("room", {}) as Dictionary).get("code", ""))
	var pve_one_guest: Dictionary = pve_one_svc.join_room(pve_one_code, "客B", "", "digest-A", SIDE_B)
	check("1V1 房客席在 b", str(pve_one_guest.get("seat", "")), "b")
	var pve_one_ai: Dictionary = pve_one_svc.update_room(str(pve_one_cr.get("token", "")),
		{"aiSides": {SIDE_B: "veteran"}},
		int(pve_one_svc.get_by_code(pve_one_code).get("rev", 0)))
	check("1V1 房同方无空席设 AI 被拒", str(pve_one_ai.get("code", "")), "SEAT_TAKEN")
	check("1V1 房原客席仍在 b",
		pve_one_svc.seat_in_room(pve_one_code, str(pve_one_guest.get("token", ""))), "b")

	# ---- 等待室 UI ----
	var home = load("res://home.tscn").instantiate()
	root.add_child(home)
	await process_frame
	var fake := FakeLobbyClient.new()
	home.lobby_client = fake
	home.page = "net_wait"

	var room := {
		"code": "ROOM01", "name": "换边房", "state": "waiting",
		"workId": WORK, "scenarioId": SCEN, "rev": 7,
		"hostSide": SIDE_A, "guestSide": SIDE_B, "maxPerSide": 4,
		"seats": {
			"a": {"side": SIDE_A, "host": true, "player": "房主", "online": true},
			"a2": {"side": SIDE_A, "player": "队友", "online": true},
			"a3": {}, "a4": {},
			"b": {}, "b2": {}, "b3": {}, "b4": {},
		},
		"aiSides": {}, "public": true,
	}
	home.lobby_token = "tok_host"
	home.lobby_match_seat = "a"
	home.lobby_room_data = room
	home._render()
	check("房主自己行有换边按钮", home.find_child("WaitSwitch_a", true, false) != null, true)
	var host_suit_badge = home.find_child("WaitMySuit", true, false)
	check("等待室房主看到自己的花色 ♠", int(host_suit_badge.suit) if host_suit_badge != null else -1, 0)
	var mate_row_badge = home.find_child("WaitSeatSuit_a2", true, false)
	check("等待室房主能看到己方队友 a2 的花色 ♥",
		int(mate_row_badge.suit) if mate_row_badge != null else -1, 1)
	check("自己的席位行不重复显示花色",
		home.find_child("WaitSeatSuit_a", true, false) == null, true)
	# 对手席位即使入席也不显示花色。
	var opp_room := room.duplicate(true)
	opp_room["seats"]["b"] = {"side": SIDE_B, "player": "对手", "online": true}
	home.lobby_room_data = opp_room
	home._render()
	check("对手席位不显示花色", home.find_child("WaitSeatSuit_b", true, false) == null, true)
	var opp_mate_badge = home.find_child("WaitSeatSuit_a2", true, false)
	check("对手入席时仍看到己方队友花色 ♥",
		int(opp_mate_badge.suit) if opp_mate_badge != null else -1, 1)
	home.lobby_room_data = room
	home._render()
	var suits4: Dictionary = home._lobby_seat_suits({"seats": {
		"a": {"player": "H"}, "a2": {"player": "M"},
		"b": {"player": "G"}, "b2": {"player": "G2"}}})
	check("四玩家花色映射与裁判一致",
		[int(suits4.get("a", -1)), int(suits4.get("a2", -1)),
			int(suits4.get("b", -1)), int(suits4.get("b2", -1))], [0, 1, 2, 3])
	var kick_a2 := home.find_child("WaitKick_a2", true, false) as Control
	check("房主看队友席有踢人按钮", kick_a2 != null, true)
	var kick_txt := ""
	if kick_a2 != null:
		for raw_ch in kick_a2.get_children():
			if raw_ch is Label:
				kick_txt = (raw_ch as Label).text
	check("踢人按钮文案", kick_txt, "踢人")

	# 客席 a2 自己看等待室：应出现自己的换边按钮，房主操作不出现。
	home.lobby_token = "tok_a2"
	home.lobby_match_seat = "a2"
	home._render()
	check("队友 a2 自己行有换边按钮", home.find_child("WaitSwitch_a2", true, false) != null, true)
	var mate_suit_badge = home.find_child("WaitMySuit", true, false)
	check("等待室队友看到自己的花色 ♥", int(mate_suit_badge.suit) if mate_suit_badge != null else -1, 1)
	var host_row_badge = home.find_child("WaitSeatSuit_a", true, false)
	check("等待室队友能看到己方房主的花色 ♠",
		int(host_row_badge.suit) if host_row_badge != null else -1, 0)
	check("队友自己的席位行不重复显示花色",
		home.find_child("WaitSeatSuit_a2", true, false) == null, true)
	check("非房主看不到踢人按钮", home.find_child("WaitKick_a2", true, false) == null, true)

	# 点换边 → 发 switch_side 请求并登记回执；回执把席位号与房间更新。
	fake.switch_calls.clear()
	home._lobby_switch_side()
	check("客席换边发出请求", fake.switch_calls.size(), 1)
	check("换边请求带当前 token 与 rev",
		"%s/%d" % [str((fake.switch_calls[0] as Dictionary).get("token", "")),
			int((fake.switch_calls[0] as Dictionary).get("rev", 0))], "tok_a2/7")
	var sw_rid := str(home.lobby_pending_req)
	var moved_room := room.duplicate(true)
	moved_room["rev"] = 8
	moved_room["seats"]["a2"] = {}
	moved_room["seats"]["b"] = {"side": SIDE_B, "player": "队友", "online": true}
	home._lobby_on_result({"reqId": sw_rid, "ok": true, "room": moved_room,
		"seat": "b", "from": "a2", "side": SIDE_B})
	await process_frame
	check("换边回执更新自己的席位号", home.lobby_match_seat, "b")
	check("换边后提示成功并请重新准备", home.lobby_server_status.contains("已换到"), true)
	check("换边后在新席位行仍有换边按钮",
		home.find_child("WaitSwitch_b", true, false) != null, true)

	# 对面是 AI 时不出现换边按钮。
	var ai_room := room.duplicate(true)
	ai_room["aiSides"] = {SIDE_B: "veteran"}
	ai_room["seats"] = {"a": ai_room["seats"]["a"], "a2": ai_room["seats"]["a2"]}
	home.lobby_token = "tok_a2"
	home.lobby_match_seat = "a2"
	home.lobby_room_data = ai_room
	home._render()
	check("对面是 AI 时不显示换边按钮", home.find_child("WaitSwitch_a2", true, false) == null, true)

	# 客机房间轮询回包带个人新席位 a2：应更新自己的席位号，而不是误判被房主踢出。
	home.lobby_token = str(pve_guest.get("token", ""))
	home.lobby_match_seat = "b"
	home.page = "net_wait"
	var prev_room := pve_room.duplicate(true)
	prev_room["rev"] = int(pve_room.get("rev", 0)) + 1
	home.lobby_room_data = prev_room
	home.lobby_req["room_moved"] = "room"
	home._lobby_on_result({"reqId": "room_moved", "ok": true,
		"room": pve_room.duplicate(true), "seat": "a2"})
	await process_frame
	check("房间轮询个人席位变更更新到 a2", home.lobby_match_seat, "a2")
	check("个人席位变更不会被误踢回大厅", home.page, "net_wait")

	# 房主改剧本/作品：客户端 update 请求继续携带当前 PVE 配置，不因重选作品/剧本掉回 PVP。
	home.lobby_token = "tok_host"
	home.lobby_match_seat = "a"
	home.page = "net_wait"
	home.lobby_room_data = pve_room.duplicate(true)
	var other_scen := ""
	for raw_sc in home._lobby_scenario_options(WORK):
		var sid := str((raw_sc as Dictionary).get("id", ""))
		if sid != str(home.lobby_room_data.get("scenarioId", "")):
			other_scen = sid
			break
	if other_scen != "":
		fake.update_calls.clear()
		home._lobby_change_scenario(other_scen)
		check("改剧本请求携带 PVE 配置",
			bool(fake.update_calls.size() > 0
				and ((fake.update_calls.back() as Dictionary).get("patch", {}) as Dictionary)
					.get("aiSides", {}).has(SIDE_B)), true)
	if home._works.size() > 1:
		var next_work := ""
		for raw_w in home._works:
			var wid := str((raw_w as Dictionary).get("id", ""))
			if wid != WORK and bool((raw_w as Dictionary).get("playable", false)):
				next_work = wid
				break
		if next_work != "":
			fake.update_calls.clear()
			home._lobby_change_work(next_work)
			check("改作品请求携带 PVE 配置",
				bool(fake.update_calls.size() > 0
					and not ((fake.update_calls.back() as Dictionary).get("patch", {}) as Dictionary)
						.get("aiSides", {}).is_empty()), true)

	home.queue_free()
	await process_frame
	print("\nSELF SWITCH/KICK  %s  fails=%d" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(0 if fails == 0 else 1)
