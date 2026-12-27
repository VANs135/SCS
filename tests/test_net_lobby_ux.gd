extends SceneTree

## 联机大厅 / 等待室体验优化回归：
## 公开房翻页与排序、桌面玩家称呼、邀请串打包解析、自动刷新、等待室 4V4 不溢出、私房/公开房邀请文案。

var fails := 0


class FakeLobbyClient:
	var opened := true
	var last_error := ""
	var last_rtt_ms := 12
	var list_calls: Array = []
	var join_calls: Array = []
	var update_calls: Array = []
	var invite_calls: Array = []
	var leave_calls: Array = []
	var req_seq := 1

	func poll() -> Array:
		return []

	func close() -> void:
		opened = false

	func ping() -> String:
		return ""

	func list_rooms(_query: String) -> String:
		var rid := "auto_%d" % req_seq
		req_seq += 1
		list_calls.append(rid)
		return rid

	func join_room(code: String, player_id: String, invite_token: String, digest: String) -> String:
		join_calls.append({"code": code, "player": player_id, "invite": invite_token,
			"digest": digest})
		var rid := "join_%d" % req_seq
		req_seq += 1
		return rid

	func room_info(_code: String, _token: String) -> String:
		var rid := "room_%d" % req_seq
		req_seq += 1
		return rid

	func update_room(token: String, patch: Dictionary, rev: int) -> String:
		update_calls.append({"token": token, "patch": patch, "rev": rev})
		var rid := "upd_%d" % req_seq
		req_seq += 1
		return rid

	func invite_for_host(token: String) -> String:
		invite_calls.append(token)
		var rid := "inv_%d" % req_seq
		req_seq += 1
		return rid

	func leave_room(token: String) -> String:
		leave_calls.append(token)
		var rid := "leave_%d" % req_seq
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
		var ctrl = raw
		var t = ctrl.get("text")
		if t is String and (t as String).contains(needle):
			return true
	return false


func _wait_room(extra := {}) -> Dictionary:
	var rd := {
		"code": "ROOM01", "name": "测试房", "state": "waiting",
		"workId": "rostov-41", "scenarioId": "2.2", "rev": 1,
		"hostSide": "soviet", "guestSide": "axis", "maxPerSide": 4,
		"seats": {
			"a": {"side": "soviet", "host": true, "player": "房主", "online": true},
			"a2": {"side": "soviet", "player": "队友二", "online": true},
			"a3": {"side": "soviet", "player": "队友三", "online": true},
			"a4": {"side": "soviet", "player": "队友四", "online": true},
			"b": {"side": "axis", "player": "对手", "online": true},
			"b2": {"side": "axis", "player": "对手二", "online": true},
			"b3": {"side": "axis", "player": "对手三", "online": true},
			"b4": {"side": "axis", "player": "对手四", "online": true},
		},
		"aiSides": {}, "public": false,
	}
	for k in extra.keys():
		rd[k] = extra[k]
	return rd


func _run() -> void:
	var home = load("res://home.tscn").instantiate()
	root.add_child(home)
	await process_frame

	# ---- 纯函数：邀请串 / 称呼 / 配置变更提示 ----
	home.lobby_room_data = {"code": "482913"}
	home.lobby_host_invite = "tok_abc"
	check("邀请串打包房号与凭证", home._lobby_invite_share_text(), "SCS-LOBBY:482913:tok_abc")
	check("邀请串缺失凭证返回空", _share_missing(home), true)
	var p1: Dictionary = home._lobby_parse_invite("SCS-LOBBY:654321:tok777", "")
	check("整条邀请粘房号栏解析出房号", str(p1.get("code", "")), "654321")
	check("整条邀请粘房号栏解析出凭证", str(p1.get("invite", "")), "tok777")
	var p2: Dictionary = home._lobby_parse_invite("", "SCS-LOBBY:111222:xyz")
	check("整条邀请粘邀请栏也解析", "%s/%s" % [str(p2.get("code", "")), str(p2.get("invite", ""))], "111222/xyz")
	var p3: Dictionary = home._lobby_parse_invite("111222", "xyz")
	check("旧式房号+邀请分填兼容", "%s/%s" % [str(p3.get("code", "")), str(p3.get("invite", ""))], "111222/xyz")
	var p4: Dictionary = home._lobby_parse_invite("123456", "SCS-LOBBY:654321:tok")
	check("显式房号不被邀请栏旧邀请串覆盖", str(p4.get("code", "")), "123456")
	check("显式房号不同则忽略旧邀请凭证", str(p4.get("invite", "")), "")
	var p5: Dictionary = home._lobby_parse_invite("654321", "SCS-LOBBY:654321:tok")
	check("房号与邀请栏房号一致时采用凭证", "%s/%s" % [str(p5.get("code", "")), str(p5.get("invite", ""))], "654321/tok")
	check("称呼去空白限 16 字", home._lobby_clean_player("  abc  "), "abc")
	check("称呼为空回落默认", home._lobby_clean_player("   "), "指挥官")
	check("称呼过长截到 16 字", home._lobby_clean_player("一二三四五六七八九十一二三四五六七八").length(), 16)

	var old_room := {"workId": "a", "scenarioId": "1", "hostSide": "soviet", "guestSide": "axis", "aiSides": {}}
	var same_as_old := {"workId": "a", "scenarioId": "1", "hostSide": "soviet", "guestSide": "axis", "aiSides": {}}
	check("仅座位变化不提示配置变更", home._lobby_room_change_note(old_room, same_as_old), "")
	check("换剧本有提示", home._lobby_room_change_note(old_room,
		{"workId": "a", "scenarioId": "2", "hostSide": "soviet", "guestSide": "axis", "aiSides": {}}),
		"房主更换了剧本，请重新准备")
	check("换作品有提示", home._lobby_room_change_note(old_room,
		{"workId": "b", "scenarioId": "2", "hostSide": "soviet", "guestSide": "axis", "aiSides": {}}),
		"房主更换了作品与剧本，请重新准备")
	check("设置 AI 对手有提示", home._lobby_room_change_note(old_room,
		{"workId": "a", "scenarioId": "1", "hostSide": "soviet", "guestSide": "axis",
		"aiSides": {"axis": "veteran"}}), "房主更改了对手设置，请重新准备")
	check("换阵营有提示", home._lobby_room_change_note(old_room,
		{"workId": "a", "scenarioId": "1", "hostSide": "axis", "guestSide": "soviet", "aiSides": {}}),
		"房主更改了阵营，请重新准备")
	check("改对局人数有提示", home._lobby_room_change_note(old_room,
		{"workId": "a", "scenarioId": "1", "hostSide": "soviet", "guestSide": "axis",
		"maxPerSide": 2, "aiSides": {}}), "房主更改了对局人数，请重新准备")
	check("人数未变不提示", home._lobby_room_change_note(
		{"workId": "a", "scenarioId": "1", "hostSide": "soviet", "guestSide": "axis",
		"maxPerSide": 4, "aiSides": {}},
		{"workId": "a", "scenarioId": "1", "hostSide": "soviet", "guestSide": "axis",
		"maxPerSide": 4, "aiSides": {}}), "")

	# ---- 大厅页：玩家称呼 + 公开房排序 / 翻页 / 占用 / AI ----
	var fake := FakeLobbyClient.new()
	home.lobby_client = fake
	home.lobby_server_welcomed = true
	home.lobby_player_id = "老李"
	home.lobby_rooms = [
		{"code": "C00001", "name": "已开局房", "state": "playing", "workId": "rostov-41",
			"scenarioId": "2.2", "hostSide": "soviet", "guestSide": "axis",
			"seats": {"a": {"player": "甲", "side": "soviet", "host": true}, "a2": {}, "b": {}, "b2": {}},
			"aiSides": {}},
		{"code": "A00005", "name": "等待五号", "state": "waiting", "workId": "rostov-41",
			"scenarioId": "2.2", "hostSide": "soviet", "guestSide": "axis",
			"seats": {"a": {"player": "乙", "side": "soviet", "host": true}, "b": {}},
			"aiSides": {}},
		{"code": "A00002", "name": "等待二号", "state": "waiting", "workId": "rostov-41",
			"scenarioId": "2.2", "hostSide": "soviet", "guestSide": "axis",
			"seats": {"a": {"player": "丙", "side": "soviet", "host": true}, "a2": {}, "b": {}, "b2": {}},
			"aiSides": {"axis": "veteran"}},
		{"code": "A00004", "name": "等待四号", "state": "waiting", "workId": "rostov-41",
			"scenarioId": "2.2", "hostSide": "soviet", "guestSide": "axis",
			"seats": {"a": {"player": "丁", "side": "soviet", "host": true}, "b": {}},
			"aiSides": {}},
		{"code": "A00003", "name": "等待三号", "state": "waiting", "workId": "rostov-41",
			"scenarioId": "2.2", "hostSide": "soviet", "guestSide": "axis",
			"seats": {"a": {"player": "戊", "side": "soviet", "host": true}, "b": {}},
			"aiSides": {}},
	]
	home.page = "lobby"
	home._render()
	check("大厅页控件不超出 414 高", _max_bottom(home.page_root) <= 414.0, true)
	check("大厅页有玩家称呼输入", home.find_child("LobbyPlayerIdEdit", true, false) != null, true)
	check("大厅页第一页显示页码 1/2", (home.find_child("LobbyRoomsPage", true, false) as Label).text, "1/2")
	check("公开房列表第一页有等待房二号", _labels_contain(home, "等待二号"), true)
	check("公开房列表第一页含第 4 个等待房", _labels_contain(home, "等待五号"), true)
	check("已开局房排到第二页", _labels_contain(home, "已开局房"), false)
	check("公开房 meta 显示人数占用", _labels_contain(home, "1/4 人"), true)
	check("公开房 meta 显示对手AI", _labels_contain(home, "对手AI"), true)
	home._lobby_rooms_set_page(1)
	check("翻到第二页显示页码 2/2", (home.find_child("LobbyRoomsPage", true, false) as Label).text, "2/2")
	check("第二页显示之前被挤出的已开局房", _labels_contain(home, "已开局房"), true)
	check("第二页不再显示等待房", _labels_contain(home, "等待二号"), false)
	home._lobby_rooms_set_page(0)

	# ---- hello / list_auto / 自动刷新 ----
	# 首连时页面先停在“正在连接…”提示层；hello 自带 rooms 必须重建大厅页显示房间。
	home.page = "lobby"
	home.lobby_rooms = []
	home._lobby_rooms_sig = ""
	fake.opened = false
	home._render()
	check("未连接时大厅页显示连接提示", _labels_contain(home, "连接后可浏览公开房"), true)
	fake.opened = true
	home.lobby_req["h1"] = "hello"
	home._lobby_on_result({"reqId": "h1", "ok": true,
		"rooms": [{"code": "A00002", "state": "waiting", "name": "直填房"}]})
	await process_frame
	check("hello 带 rooms 直接填充列表", home.lobby_rooms.size(), 1)
	check("hello 带 rooms 状态写公开房数", home.lobby_server_status.begins_with("公开房 1 个"), true)
	check("hello 带 rooms 不再补发 list", fake.list_calls.size(), 0)
	check("hello 带 rooms 后大厅页显示房间行", _labels_contain(home, "直填房"), true)
	check("hello 带 rooms 后不再停留在连接提示", _labels_contain(home, "连接后可浏览公开房"), false)

	home.lobby_server_status = "保持原样"
	home.lobby_req["auto_fail"] = "list_auto"
	home._lobby_on_result({"reqId": "auto_fail", "ok": false, "error": "timeout"})
	check("自动刷新失败静默不改状态行", home.lobby_server_status, "保持原样")

	# 自动刷新回包迟到（已切到等待室）不能覆盖等待室状态行。
	home.page = "net_wait"
	home.lobby_server_status = "已进入房间 123456"
	home.lobby_req["auto_late"] = "list_auto"
	home._lobby_on_result({"reqId": "auto_late", "ok": true,
		"rooms": [{"code": "NEW001", "state": "waiting", "name": "新房"}]})
	check("list_auto 迟到不覆盖等待室状态", home.lobby_server_status, "已进入房间 123456")
	await process_frame

	fake.list_calls.clear()
	home.page = "lobby"
	home.lobby_req.clear()
	home.lobby_list_ms = 0
	home.lobby_ping_ms = Time.get_ticks_msec()
	home._lobby_poll()
	check("大厅页轮询触发自动刷新", fake.list_calls.size(), 1)
	check("自动刷新登记为 list_auto", str(home.lobby_req.get(str(fake.list_calls[0]), "")), "list_auto")
	home.lobby_req.clear()

	# ---- 等待室：4V4 不溢出 + 公开/私房/开局文案 ----
	home.page = "net_wait"
	home.lobby_match_seat = "a"
	home.lobby_host_invite = "tok123"
	home.lobby_room_data = _wait_room({"public": true})
	home._render()
	var max_bottom := 0.0
	for raw in home.page_root.get_children():
		if raw is Control:
			var c := raw as Control
			max_bottom = maxf(max_bottom, c.position.y + c.size.y)
	check("4V4 等待室全部控件不超过 414 高", max_bottom <= 414.0, true)
	check("4V4 等待室底边留有状态行空间", max_bottom <= 410.0, true)
	check("公开房不显示私房复制邀请", home.find_child("WaitCopyInvite", true, false) == null, true)
	check("公开房邀请条说明在公开列表", _labels_contain(home, "公开房 · 房号 ROOM01"), true)
	check("4V4 等待室没有修订调试字样", _labels_contain(home, "修订 "), false)
	check("等待室隐藏复制邀请时不漏状态", _labels_contain(home, "可直接加入"), true)
	var per_opt := home.find_child("WaitPerSideOpt", true, false) as OptionButton
	var mode_opt := home.find_child("WaitModeOpt", true, false) as OptionButton
	check("等待室有房主改几V几下拉", per_opt != null, true)
	check("几V几下拉含 1V1–4V4 四档", per_opt.item_count if per_opt != null else 0, 4)
	check("几V几当前选中 4V4", per_opt.get_item_text(per_opt.selected) if per_opt != null else "", "人数 · 4V4")
	check("等待室有房主改模式下拉", mode_opt != null, true)
	check("模式下拉含 PVP + 四档 PVE", mode_opt.item_count if mode_opt != null else 0, 5)
	check("模式当前选中 PVP 真人", mode_opt.get_item_text(mode_opt.selected) if mode_opt != null else "",
		"模式 · PVP 真人")
	check("几V几控件不压住顶部作品下拉", (per_opt.position.y >= 52.0) if per_opt != null else false, true)
	# 房主点几V几 → 发送 maxPerSide 补丁，状态行给出人数变更提示。
	home.lobby_client = fake
	home.lobby_token = "tok_host"
	home.lobby_match_seat = "a"
	fake.update_calls.clear()
	home.lobby_room_data = _wait_room({"public": true, "rev": 1})
	home._lobby_change_per_side(2)
	check("选 2V2 发送 maxPerSide=2",
		int(((fake.update_calls[0] as Dictionary).get("patch", {}) as Dictionary).get("maxPerSide", 0)), 2)
	check("选 2V2 记下更新意图", home.lobby_update_intent, "per_side")
	var req_per_side := "upd_%d" % (fake.req_seq - 1)
	home.lobby_req[req_per_side] = "update"
	var shrunk := _wait_room({"public": true, "rev": 2, "maxPerSide": 2})
	shrunk["seats"] = {"a": shrunk["seats"]["a"], "a2": shrunk["seats"]["a2"],
		"b": shrunk["seats"]["b"], "b2": shrunk["seats"]["b2"]}
	home._lobby_on_result({"reqId": req_per_side, "ok": true, "room": shrunk})
	await process_frame
	check("改人数成功提示 2V2", home.lobby_server_status, "对局人数已改为 2V2，请双方重新准备")
	check("改人数后等待室只剩 2 列席位", _labels_contain(home, "队友三"), false)
	var per_opt2 := home.find_child("WaitPerSideOpt", true, false) as OptionButton
	check("改人数后几V几下拉选中 2V2",
		per_opt2.get_item_text(per_opt2.selected) if per_opt2 != null else "", "人数 · 2V2")
	# 大厅拒绝缩小人数时，下拉要回到服务端值，不能停在被拒选项上。
	home.lobby_room_data = _wait_room({"public": true, "rev": 5, "maxPerSide": 4})
	home._render()
	home._lobby_change_per_side(1)
	var fail_rid := "upd_%d" % (fake.req_seq - 1)
	home.lobby_req[fail_rid] = "update"
	home.lobby_update_intent = "per_side"
	home._lobby_on_result({"reqId": fail_rid, "ok": false, "code": "SEAT_TAKEN",
		"error": "席位 A2 还有玩家在座，不能缩小人数"})
	await process_frame
	var per_opt3 := home.find_child("WaitPerSideOpt", true, false) as OptionButton
	check("缩小被拒后下拉回到 4V4",
		per_opt3.get_item_text(per_opt3.selected) if per_opt3 != null else "", "人数 · 4V4")
	check("缩小被拒后状态行保留原因", home.lobby_server_status.contains("还有玩家在座"), true)
	# 联机 PVE 模式：下拉显示 AI 难度，右列只展示 AI 席。
	var ai_room := _wait_room({"public": true, "rev": 3, "maxPerSide": 2,
		"aiSides": {"axis": "veteran"}})
	ai_room["seats"] = {"a": ai_room["seats"]["a"], "a2": ai_room["seats"]["a2"]}
	home.lobby_room_data = ai_room
	home._render()
	var mode_opt2 := home.find_child("WaitModeOpt", true, false) as OptionButton
	check("PVE 模式下拉显示 AI 老兵",
		mode_opt2.get_item_text(mode_opt2.selected) if mode_opt2 != null else "", "模式 · PVE 老兵")
	check("PVE 等待室显示 AI 对手席", _labels_contain(home, "对手 · AI（老兵）"), true)
	home.lobby_room_data = _wait_room({"public": true})
	var kick_ctrl := home.find_child("WaitKick_a2", true, false) as Control
	var kick_clear := false
	if kick_ctrl != null:
		for raw_ch in kick_ctrl.get_parent().get_children():
			if raw_ch is Label:
				# 标题 Label 水平止于“清空”按钮左侧，长昵称被裁剪也不会压到按钮。
				var title_lbl := raw_ch as Label
				kick_clear = title_lbl.position.x + title_lbl.size.x <= kick_ctrl.position.x
				break
	check("席位清空按钮不与标题文字区重叠", kick_ctrl != null and kick_clear, true)

	home.lobby_room_data = _wait_room({"public": false})
	home._render()
	check("私房显示复制邀请", home.find_child("WaitCopyInvite", true, false) != null, true)
	check("私房文案保留同方队友/对手前缀", _labels_contain(home, "私房邀请（复制给对手）"), true)
	check("私房复制按钮取打包邀请串", home._lobby_invite_share_text(), "SCS-LOBBY:ROOM01:tok123")

	home.lobby_room_data = _wait_room({"public": true, "state": "playing"})
	home._render()
	check("等待室已开局房主提示", _labels_contain(home, "已开局"), true)
	home.lobby_match_seat = "b"
	home.lobby_room_data = _wait_room({"public": true, "state": "playing"})
	home._render()
	check("等待室已开局客机提示", _labels_contain(home, "已开局，正在进入盘面"), true)
	home.lobby_match_seat = "a"

	# 旧版大厅不认识 maxPerSide，会回“没有可改的配置”；客户端要指出是服务端版本旧。
	home.page = "lobby"
	home.lobby_room_data = {}
	home.lobby_match_requested = false
	home.lobby_update_intent = "per_side"
	home.lobby_req["upd_old_srv"] = "update"
	home._lobby_on_result({"reqId": "upd_old_srv", "ok": false, "code": "BAD_CONFIG",
		"error": "没有可改的配置"})
	await process_frame
	check("旧服务端拒绝改人数时提示升级服务端",
		home.lobby_server_status.contains("服务端版本较旧"), true)

	# 等待室房主离开 = 关闭房间：清空本地席位凭证，不再提供“回到房间”。
	home.page = "net_wait"
	home.lobby_client = fake
	home.lobby_token = "tok_host"
	home.lobby_match_seat = "a"
	home.lobby_host_invite = "tok123"
	home.lobby_room_data = _wait_room({"public": true})
	fake.leave_calls.clear()
	home._lobby_leave_room()
	var leave_rid := "leave_%d" % (fake.req_seq - 1)
	home.lobby_req[leave_rid] = "leave"
	home._lobby_on_result({"reqId": leave_rid, "ok": true, "closed": true, "kept": false,
		"room": {"code": "ROOM01", "state": "closed"}})
	await process_frame
	check("房主等待室离房后回到大厅", home.page, "lobby")
	check("房主等待室离房后清空凭证", home.lobby_token, "")
	check("房主等待室离房后清空房间数据", home.lobby_room_data.is_empty(), true)
	check("房主等待室离房提示关闭房间", home.lobby_server_status.contains("关闭房间"), true)

	# 房主关房后，仍在等待室的客席收到房号不存在也应立刻回大厅。
	home.page = "net_wait"
	home.lobby_token = "tok_guest"
	home.lobby_match_seat = "b"
	home.lobby_room_data = _wait_room({"public": true})
	home.lobby_req["room_gone"] = "room"
	home._lobby_on_result({"reqId": "room_gone", "ok": false, "code": "NO_ROOM",
		"error": "房号不存在"})
	await process_frame
	check("房间被关闭后客席退回大厅", home.page, "lobby")
	check("房间被关闭后客席清空凭证", home.lobby_token, "")
	check("客席看到房主关闭房间提示", home.lobby_server_status.contains("房主已关闭房间"), true)
	home.lobby_match_seat = "a"

	# ---- 加入：粘贴整条邀请直接解析，称呼清洗并落盘 ----
	var profile_path := "user://scs_lobby_profile.json"
	var had_profile := FileAccess.file_exists(profile_path)
	var saved_profile := FileAccess.get_file_as_string(profile_path) if had_profile else ""
	fake.join_calls.clear()
	home.lobby_client = fake
	home.lobby_code_input = "SCS-LOBBY:654321:tok777"
	home.lobby_invite_input = ""
	home.lobby_player_id = " 老李 "
	home._lobby_join_code(home.lobby_code_input)
	check("粘贴邀请加入带出房号", str((fake.join_calls[0] as Dictionary).get("code", "")), "654321")
	check("粘贴邀请加入带出凭证", str((fake.join_calls[0] as Dictionary).get("invite", "")), "tok777")
	check("加入时玩家称呼已清洗", str((fake.join_calls[0] as Dictionary).get("player", "")), "老李")
	check("称呼落盘文件生成", FileAccess.file_exists(profile_path), true)
	home._lobby_save_profile()
	home.lobby_player_id = ""
	home._lobby_load_profile()
	check("称呼可从本地档恢复", home.lobby_player_id, "老李")
	home.lobby_req.clear()
	# 恢复测试前的本地档，避免污染真实用户称呼。
	if had_profile:
		var f := FileAccess.open(profile_path, FileAccess.WRITE)
		if f != null:
			f.store_string(saved_profile)
			f.close()
	elif FileAccess.file_exists(profile_path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(profile_path))

	# ---- 断开清理公开房翻页状态 ----
	home.lobby_rooms = [{"code": "X"}]
	home._lobby_rooms_sig = "sig"
	home.lobby_rooms_page = 2
	home.lobby_list_ms = 123
	home._lobby_disconnect()
	check("断开清空公开房缓存签名", home._lobby_rooms_sig, "")
	check("断开重置公开房页码", home.lobby_rooms_page, 0)
	check("断开重置列表刷新时间", home.lobby_list_ms, 0)

	home.queue_free()
	await process_frame
	print("NET LOBBY UX  %s  (%d fails)" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(1 if fails > 0 else 0)


func _max_bottom(node: Node) -> float:
	var max_bottom := 0.0
	for raw in node.get_children():
		if raw is Control:
			var c := raw as Control
			max_bottom = maxf(max_bottom, c.position.y + c.size.y)
	return max_bottom


func _share_missing(home) -> bool:
	home.lobby_host_invite = ""
	var went_empty: bool = home._lobby_invite_share_text() == ""
	home.lobby_host_invite = "tok_abc"
	return went_empty