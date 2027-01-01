extends SceneTree

const MenuIconScript = preload("res://scripts/ui/menu_icon.gd")
const AiDifficultyScript = preload("res://scripts/ai/ai_difficulty.gd")

## Front-menu flow: main menu -> mode -> work -> scenario -> board, plus the
## settings round-trip and the "map missing" gate for It Never Snows.

var fails := 0


func check(label: String, got, want) -> void:
	var ok: bool = got == want
	if ok:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _collect_icons(node: Node, out: Array) -> void:
	if node.get_script() == MenuIconScript:
		out.append(node)
	for c in node.get_children():
		_collect_icons(c, out)


func _find_scroll(node: Node) -> ScrollContainer:
	if node is ScrollContainer:
		return node
	for c in node.get_children():
		var found := _find_scroll(c)
		if found != null:
			return found
	return null


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	check("project boots into the menu",
		ProjectSettings.get_setting("application/run/main_scene"), "res://home.tscn")

	var home = load("res://home.tscn").instantiate()
	root.add_child(home)
	await process_frame
	check("menu opens on the main page", home.page, "main")
	check("menu lists every registered work", home._works.size(), WorkRegistry.ids().size())

	# 图标错位回归：主菜单三个按钮各有一个矢量图标，而且都画在自己的小方框里、
	# 方框不越出卡片（旧版「设置」卡固定 12,12 会把 34px 方框顶出 44px 卡片下沿）。
	var icons: Array = []
	_collect_icons(home.page_root, icons)
	check("main menu draws five card icons", icons.size(), 5)
	var placed := true
	for ic in icons:
		var box: Control = ic.get_parent()
		var card: Control = box.get_parent()
		if not box.get_global_rect().encloses(ic.get_global_rect()):
			placed = false
		if not card.get_global_rect().encloses(box.get_global_rect()):
			placed = false
	check("card icons stay inside their box and the card", placed, true)

	# 主菜单说明按钮：打开通用操作说明覆盖层，关闭后仍回主菜单。
	home._open_general_manual()
	await process_frame
	check("main menu opens the operations guide", home.guide_window.visible, true)
	var guide_text := ""
	for l in home.guide_window.find_children("*", "Label", true, false):
		guide_text += l.text + "\n"
	check("general guide carries the board basics", guide_text.contains("看盘面"), true)
	check("general guide does not point at a work section", guide_text.contains("本作操作"), false)
	home.guide_window.close()
	await process_frame
	check("guide closes without leaving the menu", home.page, "main")
	check("guide overlay is hidden after close", home.guide_window.visible, false)

	var rostov: Dictionary = home._work_by_id("rostov-41")
	check("rostov is playable", rostov.get("playable"), true)
	check("rostov ships four scenarios", (rostov.get("scenarios", []) as Array).size(), 4)
	var ins: Dictionary = home._work_by_id("it-never-snows")
	check("ins is playable with the terrain map", ins.get("playable"), true)
	check("ins ships twelve scenarios", (ins.get("scenarios", []) as Array).size(), 12)
	# work.json 没写 mapHexCount，格数要从 map.json 的 meta.hex_count 回读，
	# 否则作品卡会显示「0 格」。
	check("ins hex count falls back to the map meta", int(ins.get("hexCount", 0)), 11006)
	var ins55: Dictionary = home._scenario_by_id(ins.get("scenarios", []), "5.5")
	check("INS 5.5 carries its win condition", (ins55.get("victoryObjectives", []) as Array).size(), 1)
	var ins54: Dictionary = home._scenario_by_id(ins.get("scenarios", []), "5.4")
	check("INS 5.4 keeps the main-victory note", str(ins54.get("victoryText", "")) != "", true)
	# 5.1–5.4 只写「参考 4.0」时，剧本页要直接给 4.0 的胜负条件。
	for sid in ["5.1", "5.2", "5.3", "5.4"]:
		var sc: Dictionary = home._scenario_by_id(ins.get("scenarios", []), sid)
		var summary := str(sc.get("victorySummary", ""))
		check("INS %s shows the 4.0 Allied win condition" % sid,
			summary.find("XXX 军补给线") >= 0 and summary.find("阿纳姆") >= 0, true)

	# 单人主流程：主菜单 → 作品 → 剧本（同页选阵营），不再经过 SOLO/PVE 与选边页。
	home._enter_solo()
	check("solo entry lands on the work pick", home.page, "works")
	check("solo entry clears the mode", home.mode_name, "")
	check("work pick returns to the main menu", home._mode_back_page(), "main")

	home._goto("solo")
	check("solo page opens", home.page, "solo")
	home._choose_mode("solo", "SOLO")
	check("mode choice lands on work pick", home.page, "works")

	# PVE asks for a side first; the AI takes whichever one is left.
	home._goto("solo")
	home._choose_mode("solo", "PVE")
	check("pve asks which side you take", home.page, "side")
	check("pve side page offers all AI tiers",
		home.page_root.find_children("AiDiff_*", "Panel", true, false).size(),
		AiDifficultyScript.ORDER.size())
	# 档位数量与名称跟 AiDifficulty.ORDER 走：加档后这里不再失效。
	for d in AiDifficultyScript.ORDER:
		check("pve side page has tier " + str(d),
			home.page_root.find_child("AiDiff_" + str(d), true, false) != null, true)
	home._set_ai_difficulty("ace")
	check("pve difficulty is selectable before launch", home.ai_difficulty, "ace")
	home._choose_side("axis")
	check("side choice lands on work pick", home.page, "works")
	check("player side recorded", home.player_side, "axis")
	check("pve mode recorded", home.mode_name, "PVE")
	check("works page returns to the side pick", home._mode_back_page(), "side")
	home._choose_mode("solo", "SOLO")
	home._choose_mode("multi", "单人 PVE")
	check("multi pve asks for a side too", home.page, "side")
	home._choose_side("soviet")
	home.mode_name = "SOLO"
	home.mode_group = "solo"

	home._select_work("it-never-snows")
	check("INS opens its scenario picker", home.page, "scenarios")
	check("INS work id recorded", home.work_id, "it-never-snows")
	check("INS defaults to 5.4", home.selected_scenario, "5.4")
	check("INS maps the Soviet seat to allied",
		home._resolve_player_side("it-never-snows", "soviet"), "allied")
	check("INS maps the Axis seat to german",
		home._resolve_player_side("it-never-snows", "axis"), "german")

	# INS 有 12 本剧本，列表需要滚动。点下面一本时不能把滚动条弹回顶端。
	await process_frame
	await process_frame
	var list_scroll := _find_scroll(home.page_root)
	check("scenario picker has a scroll", list_scroll != null, true)
	if list_scroll != null:
		list_scroll.scroll_vertical = 140
		await process_frame
		check("scenario list can scroll", list_scroll.scroll_vertical, 140)
		var list := list_scroll.get_child(0)
		var row := list.get_child(5)
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = true
		row.emit_signal("gui_input", click)
		await process_frame
		var one := _find_scroll(home.page_root)
		check("selecting a scenario does not jump for one frame",
			one.scroll_vertical if one != null else -1, 140)
		await process_frame
		await process_frame
		var after := _find_scroll(home.page_root)
		check("selecting a scenario keeps the list scroll",
			after.scroll_vertical if after != null else -1, 140)
		var brief_text := ""
		for c in home.scenario_brief_host.get_children():
			for l in c.find_children("*", "Label", true, false):
				brief_text += l.text + "\n"
		check("INS brief drops the empty VP table", brief_text.contains("VP 地点"), false)
		check("INS brief states the win condition", brief_text.contains("胜利条件"), true)
		# 滚到最下方选最后一本剧本，再切 AI 难度：只原地刷新难度块，不能重建整页
		# 把剧本列表的 ScrollContainer 重造回顶端，造成可见的跳动。
		var bottom_pos := int(maxf(0.0,
			list_scroll.get_v_scroll_bar().max_value - list_scroll.size.y))
		list_scroll.scroll_vertical = bottom_pos
		await process_frame
		var bottom_scroll := _find_scroll(home.page_root)
		var bottom_pos_now := bottom_scroll.scroll_vertical if bottom_scroll != null else -1
		var bottom_list := bottom_scroll.get_child(0) if bottom_scroll != null else null
		if bottom_list != null:
			var last_row := bottom_list.get_child(bottom_list.get_child_count() - 1)
			last_row.emit_signal("gui_input", click)
			await process_frame
		var picked_scroll := _find_scroll(home.page_root)
		check("selecting the bottom scenario keeps the list scroll",
			picked_scroll.scroll_vertical if picked_scroll != null else -1, bottom_pos_now)
		var panel_before: Node = home.page_root.find_child("AiDifficultyPanel", true, false)
		var panel_before_id: int = panel_before.get_instance_id() if panel_before != null else 0
		home.ai_difficulty = "veteran"
		home._set_ai_difficulty("ace")
		await process_frame
		var after_ai := _find_scroll(home.page_root)
		check("changing AI difficulty keeps the scenario scroll node",
			after_ai == picked_scroll, true)
		check("changing AI difficulty does not jump the scenario list",
			after_ai.scroll_vertical if after_ai != null else -1, bottom_pos_now)
		var panel_after: Node = home.page_root.find_child("AiDifficultyPanel", true, false)
		check("AI difficulty panel refreshes in place",
			panel_after != null and panel_after.get_instance_id() != panel_before_id, true)
	check("Rostov keeps the Axis seat",
		home._resolve_player_side("rostov-41", "axis"), "axis")

	home._select_work("rostov-41")
	check("playable work opens scenarios", home.page, "scenarios")
	check("work id recorded", home.work_id, "rostov-41")
	check("profile default is preselected", home.selected_scenario, "2.4")
	var rostov_scens: Array = home._work_by_id("rostov-41").get("scenarios", [])
	var ids: Array = []
	for s in rostov_scens:
		ids.append(str(s.get("id", "")))
	check("the picker lists every scenario", ids, ["2.1", "2.2", "2.3", "2.4"])
	var brief: Dictionary = home._scenario_by_id(rostov_scens, "2.1")
	check("briefing counts axis units", int(brief["unitsBySide"].get("axis", 0)), 36)
	check("briefing counts soviet units", int(brief["unitsBySide"].get("soviet", 0)), 32)
	check("briefing lists vp targets", (brief["targets"] as Array).size(), 14)
	check("briefing sums vp", int(brief["vpTotal"]), 53)
	check("briefing carries victory bands", (brief["bands"] as Array).size(), 7)
	check("briefing keeps the weather", brief["weather"], "clear")
	check("briefing keeps the initiative", brief["initiative"], "soviet")
	check("briefing names the first target", str((brief["targets"] as Array)[0]["name"]), "Rostov")
	var short: Dictionary = home._scenario_by_id(rostov_scens, "2.2")
	check("2.2 is a four turn scenario", int(short["lastTurn"]), 4)
	check("2.2 has its own two-band victory", (short["bands"] as Array).size(), 2)
	check("2.3 starts on turn seven", int((home._scenario_by_id(rostov_scens, "2.3"))["firstTurn"]), 7)
	check("picking alone does not arm the start", home.scenario_id, "")
	home._render_scenarios()
	check("scenario page redraws", home.page, "scenarios")
	check("nothing to start before a scenario is picked", home.can_start(), false)

	# 大厅路径：模式与席位已在房间内确定，剧本页只确认剧本。
	home.mode_from_room = true
	home.mode_name = "PVE"
	home._render_scenarios()
	check("room path still renders the scenario page", home.page, "scenarios")
	home.mode_from_room = false
	home.mode_name = "SOLO"

	# 剧本页选阵营即开局：玩家执所选一方，AI 执另一方。
	home._launch_side("axis")
	await process_frame
	await process_frame
	var pve_app = home.get_node_or_null("Main")
	check("side button launches the board", pve_app != null, true)
	if pve_app != null:
		check("side button sets the ai mode", pve_app.game_mode, "PVE")
		check("side button hands the picked side to the player", pve_app.player_side, "axis")
		check("side button hands the selected AI difficulty", pve_app.ai_difficulty, "ace")
	home._on_back_to_menu()
	await process_frame
	check("back from the board lands on the main menu", home.page, "main")
	check("back from the board clears the mode", home.mode_name, "")
	home.mode_name = "SOLO"
	home.mode_group = "solo"

	home._start_game("rostov-41", "2.4")
	await process_frame
	await process_frame
	var app = home.get_node_or_null("Main")
	check("board scene created", app != null, true)
	if app != null:
		check("board got the work id", app.work_id, "rostov-41")
		check("board got the scenario id", app.scenario_id, "2.4")
		check("board got the mode", app.game_mode, "SOLO")
		check("board loaded the scenario", int(app.state.turn), 11)
		check("opening view sits on the biggest active stack",
			app.selected_units.size(), 3)
		check("opening stack belongs to the first side",
			app.state.unit_side(str(app.selected_units[0])), "soviet")
		check("menu is hidden behind the board", home.page_root.visible, false)
		home._on_back_to_menu()
		await process_frame
		check("board leaves on exit", home.get_node_or_null("Main"), null)
		check("menu comes back", home.page, "main")

	# 回归测试使用独立文件，避免写入玩家的全屏、缩放与填色偏好。
	AppSettings.settings_path = OS.get_environment("TEMP").path_join("scs-settings-%d-%d.cfg" % [OS.get_process_id(),Time.get_ticks_usec()])
	AppSettings.set_ui_scale(1.25)
	AppSettings.set_fullscreen(true)
	AppSettings.set_fill_style("bold")
	AppSettings.load_settings()
	check("ui scale round-trips", AppSettings.ui_scale, 1.25)
	check("fullscreen round-trips", AppSettings.fullscreen, true)
	check("fill style round-trips", AppSettings.fill_style, "bold")
	AppSettings.set_fill_style("没有这一档")
	check("unknown fill style falls back to clear", AppSettings.fill_style, "clear")
	AppSettings.reset()
	AppSettings.load_settings()
	check("reset restores the defaults", AppSettings.ui_scale, 1.0)
	check("reset restores the default fill style", AppSettings.fill_style, "clear")

	# 设置页：填色三档各有一个分段按钮；选档后要能落盘并重读。
	home._goto("settings")
	await process_frame
	for n in ["FillStyle_soft", "FillStyle_clear", "FillStyle_bold"]:
		check("settings shows the fill style segment %s" % n,
			home.page_root.find_child(n, true, false) != null, true)
	check("settings default fill style is clear", AppSettings.fill_style, "clear")
	AppSettings.set_fill_style("bold")
	AppSettings.load_settings()
	check("chosen fill style survives a reload", AppSettings.fill_style, "bold")
	home._render()
	await process_frame
	check("settings page survives a style change", home.page, "settings")

	# 盘面填色跟着设置走：未显式指定档位时取设置里的那一档。
	var probe = load("res://scripts/ui/board.gd").new()
	check("board follows the settings style", probe.fill_style_key(), "bold")
	check("bold boosts harder and thickens the edge",
		[snappedf(probe.fill_alpha(0.2), 0.01), probe.fill_edge_width()], [0.52, 2.4])
	AppSettings.set_fill_style("clear")
	check("board picks up a new style without a restart", probe.fill_style_key(), "clear")
	check("clear boosts the base alpha", snappedf(probe.fill_alpha(0.2), 0.01), 0.38)
	probe.fill_style = "soft"
	check("an explicit style wins over the settings", probe.fill_style_key(), "soft")
	probe.free()
	AppSettings.reset()
	DirAccess.remove_absolute(AppSettings.settings_path)
	AppSettings.settings_path = AppSettings.PATH
	home._goto("main")

	# 统一联机大厅：合并原“联机大厅”和“服务器大厅”，服务器信息自动填写/连接。
	# 本测试不连公网：清空内置默认服务器，只验证统一页面结构；本机房间逻辑仍可直达验证。
	var LobbyRoomData = load("res://scripts/net/lobby.gd")
	LobbyRoomData.clear_rooms()
	home.lobby_default_server = {}
	home._goto("multi")
	check("multi page opens", home.page, "multi")
	home._goto("lobby")
	await process_frame
	check("lobby page opens", home.page, "lobby")
	check("merged lobby has reconnect button",
		home.find_child("LobbyReconnectBtn", true, false) != null, true)
	check("merged lobby shows server address",
		home.find_child("LobbyServerAddress", true, false) != null, true)
	check("merged lobby drops old server-hall button",
		home.find_child("LobbyConnectServerBtn", true, false) == null, true)
	check("merged lobby has no manual cert editor",
		home.page_root.find_children("*", "TextEdit", true, false).is_empty(), true)
	var lobby_text := ""
	for l in home.page_root.find_children("*", "Label", true, false):
		lobby_text += l.text + "\n"
	check("merged lobby mentions cross-platform play", lobby_text.contains("安卓 / PC"), true)
	check("lobby starts with no local rooms", LobbyRoomData.rooms.size(), 0)

	home.room_name_input = "第 11 回合"
	home._create_room()
	check("creating a room enters it", home.page, "room")
	check("room registered in the hall", LobbyRoomData.rooms.size(), 1)
	check("room name kept", home.room.room_name, "第 11 回合")
	check("room code is six digits", home.room.code.length(), 6)
	check("room has work config", home.room.work_id != "", true)
	check("room has scenario config", home.room.scenario_id != "", true)
	check("host side comes from the work sides", home.room.sides.has(home.room.host_seat), true)
	check("guest seat is the other side", home.room.guest_seat() != home.room.host_seat, true)
	check("seat starts empty", home.room.seat_filled(), false)
	check("room page has three pickers",
		home.page_root.find_children("*", "OptionButton", true, false).size(), 3)
	home._start_from_room(home.room)
	check("empty room cannot start", home.page, "room")

	home._fill_seat("ai")
	check("ai fills the guest seat", home.room.guest_label(), "AI")
	check("ai seat makes it pve", home.room.mode(), "PVE")
	# 房间内改阵营：房主选另一方后，对手自动变成另一侧。
	var old_side := str(home.room.host_seat)
	for raw_sid in home.room.sides:
		if str(raw_sid) != old_side:
			home.room.host_seat = str(raw_sid)
			break
	check("changing side flips guest side", home.room.guest_seat(), old_side)
	home._start_from_room(home.room)
	await process_frame
	await process_frame
	var room_app = home.get_node_or_null("Main")
	check("filled room starts the board", room_app != null, true)
	if room_app != null:
		check("room mode carried over", room_app.game_mode, "PVE")
		check("host plays the side chosen in room", room_app.player_side,
			home._resolve_player_side(home.room.work_id, home.room.host_seat))
		check("room work carries over", room_app.work_id, home.room.work_id)
		check("room scenario carries over", room_app.scenario_id, home.room.scenario_id)
		check("room AI keeps the selected difficulty", room_app.ai_difficulty, "ace")
	home._on_back_to_menu()
	await process_frame
	check("back from room board lands on the main menu", home.page, "main")
	home._goto("room")
	home.room.guest_kind = "local"
	check("local seat makes it pvp", home.room.mode(), "PVP")
	home._leave_room(home.room)
	check("leaving returns to the hall", home.page, "lobby")
	check("room removed from the hall", LobbyRoomData.rooms.size(), 0)
	check("no room left", home.room, null)
	LobbyRoomData.clear_rooms()

	print("FAILS ", fails)
	quit(1 if fails > 0 else 0)
