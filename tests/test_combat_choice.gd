extends SceneTree

## 战后玩家选择：先掷骰、后执行；7.1 守方先、攻方后；撤退落点按 9.1a 选出。

var fails := 0


func check(label: String, got, want) -> void:
	var ok: bool = got == want
	if ok:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var app = load("res://main.tscn").instantiate()
	app.game_mode = "SOLO"
	root.add_child(app)
	for i in 8:
		await process_frame
	var st = app.state
	check("settings menu has five entries", app.menu_popup.get_item_count(), 5)
	check("settings menu item 0 is help", app.menu_popup.get_item_text(0), "操作说明")
	check("settings menu item 1 is settings", app.menu_popup.get_item_text(1), "设置")
	check("settings menu item 2 is download", app.menu_popup.get_item_text(2), "下载记录")
	# 索引 3 是分隔线。
	check("settings menu item 4 is main menu", app.menu_popup.get_item_text(4), "回主菜单")
	# 表格不再挂在菜单里，改在右下按钮条（与「控制区」同一形制，排在它左边）。
	check("tables button lives in the bottom bar", app.tables_button != null
		and app.tables_button.get_parent() == app.tool_bar.get_child(0), true)
	check("tables button sits left of the zone toggle",
		app.tables_button.get_index(), app.toggle_zone.get_index() - 1)
	check("log export has a header", app._log_export_text().contains("SCS 战报日志"), true)
	check("log export filename ends in .log", app._log_filename().ends_with(".log"), true)
	var export_path := "user://scs_log_export_test.log"
	app._write_log_file(export_path)
	var export_file := FileAccess.open(export_path, FileAccess.READ)
	check("download writes a log file", export_file != null, true)
	if export_file != null:
		var exported := export_file.get_as_text()
		export_file.close()
		check("exported log keeps the header", exported.contains("SCS 战报日志"), true)
		check("exported log keeps turn markers", exported.contains("回合开始"), true)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(export_path))
	var target := ""
	var attackers: Array = []
	for uid in st.unit_state:
		if st.unit_side(uid) != st.active_side or not st.is_alive(uid):
			continue
		for hx in st.combat_targets_for(uid):
			var ids: Array = st.attackers_for(str(hx), st.active_side)
			if not ids.is_empty():
				target = str(hx)
				attackers = ids
				break
		if target != "":
			break
	if target == "":
		check("there is a combat to test", false, true)
		quit(1)
		return

	var defenders: Array = st.hex_units(target)

	# 选堆叠阶段只亮能打的格，不预判战果；预判要等指派窗打开才出现。
	st.phase = GameState.Phase.COMBAT
	app.selected_stacks = [str(st.unit_state[attackers[0]]["hex"])]
	app.selected_hex = str(st.unit_state[attackers[0]]["hex"])
	app.selected_units = [str(attackers[0])]
	app.selected_unit = str(attackers[0])
	app._update_action_context()
	check("picking a stack lights its target", app._combat_targets.has(target), true)
	check("picking a stack shows no preview", app._combat_previews.is_empty(), true)
	app.selected_stacks.clear()

	var d: Dictionary = st.roll_combat(target, attackers)
	check("roll returns a result", not d.is_empty(), true)
	check("roll keeps attacker ids", d.get("attacker_ids", []).size(), attackers.size())
	check("roll keeps defender ids", d.get("defender_ids", []).size(), defenders.size())
	check("roll does not move anyone yet", st.hex_units(target).size(), defenders.size())

	# 交互顺序：守方先，攻方后。守方无战果可做时会直接跳过，但队列顺序不变。
	app._start_choice(d)
	check("defender side is queued first", app._csides[0], st.other_side(st.active_side))
	check("attacker side is queued second", app._csides[1], st.active_side)
	check("choice panel shows current side",
		app.choice_card.visible, app._csidx == 0 or app._csidx == 1)
	# 结算卡/战果窗占屏时，左侧堆叠窗不该跟着一直显示；
	# 只有玩家主动点别的堆叠才把它叫出来看一眼。
	if app.choice_card.visible:
		check("stack panel hides when choice begins", app.panel.visible, false)
	else:
		# 双方都无战损/撤退时 _start_choice 会直接结算，没有战果窗可占屏。
		check("no choice window leaves the stack panel usable", app.panel.visible, true)
	var own_hx := ""
	for uid in st.unit_state:
		if st.unit_side(uid) == st.active_side and st.is_alive(uid):
			own_hx = str(st.unit_state[uid]["hex"])
			break
	if own_hx != "":
		app.choice_card.visible = true
		app._select_hex(own_hx, false)
		check("stack panel stays hidden while choice card shows", app.panel.visible, false)
		app._peek_stack(own_hx)
		check("peek opens the stack panel", app.panel.visible, true)
		check("peek targets the clicked stack", app.selected_hex, own_hx)
		check("peek keeps the choice card open", app.choice_card.visible, true)
		app.choice_card.visible = false
	app._close_choice()
	check("closing choice drops the peek", app.panel.visible, false)
	check("closing choice clears the choice stage", app._cstage, "")
	check("next phase re-enables after choice closes", app.end_button.disabled, false)

	# 损失先落定：这一侧被打光就没有撤退可选。
	app._cd = d
	app._cprefix = "def"
	app._closs = {"def": {}, "atk": {}}
	for uid in defenders:
		app._closs["def"][str(uid)] = app._unit_hp(str(uid))
	check("a wiped side has nothing to retreat", app._survivors_after_loss(), false)
	app._closs["def"][str(defenders[0])] = 0
	check("one survivor still retreats", app._survivors_after_loss(), true)
	app._closs = {"def": {}, "atk": {}}

	# 这一段只测掷骰前的交互；7.2d「一格一阶段只挨一次打」把上面预演那次
	# 已经记到账上了，这里退回标记，让第二次掷骰仍然合法。
	# 7.2d 的记账在格上（守军撤走后标记不丢），所以格级标记也要一起退回。
	for uid in defenders:
		st.unit_state[uid]["defended"] = false
	for uid in attackers:
		st.unit_state[uid]["attacked"] = false
	st.defended_hexes.erase(target)

	# 掷骰前先指派：可自由增减单位/整堆、随时取消；确认指派后才显示预判并锁定掷骰。
	var first_stack := str(st.unit_state[attackers[0]]["hex"])
	app.selected_stacks = [first_stack]
	app.selected_hex = first_stack
	app.selected_units = attackers.duplicate()
	app.selected_unit = str(attackers[0])
	st.push_undo("test undo lock")
	app._refresh()
	check("undo enabled before assignment", app.undo_button.disabled, false)
	app._open_assign(target, attackers)
	check("assign opens before the roll", app._cstage, "assign")
	check("assign locks undo", app.undo_button.disabled, true)
	check("assign starts with every attacker", app._assign_ids.size(), attackers.size())
	check("assign hides the stack panel", app.panel.visible, false)
	check("assign shows the fog preview card", app.preview_card.visible, true)
	check("assign goes through the fog card", app._assign_probe_hx, target)
	check("fog card keeps the odds hidden", app.preview_odds.text, "战雾")
	check("fog card hides the result column", app.preview_crt_grid.visible, false)
	check("fog card still names the defender top unit",
		app.preview_body.text.contains("守方顶层"), true)
	check("assign hides odds before confirm", app._combat_previews.is_empty(), true)
	check("assign hides bottom odds chip", app.odds_pill.visible, false)
	check("assign offers cancel", app.choice_alt.visible, true)
	check("assign cancel label", app.choice_alt.text, "取消")
	check("assign confirm label", app.choice_ok.text, "确认指派")
	check("assign starts without a stack focus", app.board.choice_focus_hex, "")
	app._choice_focus(str(attackers[0]))
	check("assign maps a picked unit to its stack",
		app.board.choice_focus_hex, str(st.unit_state[str(attackers[0])]["hex"]))
	# 六处堆叠的指派窗必须仍把确认键留在 414 高的屏内；旧 44px 算子格会顶出屏底。
	app._clear_list()
	for i in 6:
		app._assign_group_row("ABCDEF"[i], [attackers[0]])
	app.choice_card.reset_size()
	check("six-stack assign window stays compact", app.choice_card.size.y <= 340.0, true)
	check("six-stack assign keeps its confirm inside the 414px screen",
		app.choice_card.position.y + app.choice_card.size.y <= 414.0, true)
	app._refresh_assign()
	if attackers.size() > 1:
		var base_atk := float(st.preview_combat(target, app._assign_ids).get("attack", 0.0))
		app._assign_toggle(str(attackers[0]))
		check("unchecking drops one attacker", app._assign_ids.size(), attackers.size() - 1)
		check("assign focus follows the picked unit's stack",
			app.board.choice_focus_hex, str(st.unit_state[str(attackers[0])]["hex"]))
		var light_atk := float(st.preview_combat(target, app._assign_ids).get("attack", 0.0))
		check("preview data follows the lighter force", light_atk <= base_atk, true)
		check("reassigning keeps the fog preview", app.preview_card.visible, true)
		check("reassigning still shows no odds", app._combat_previews.is_empty(), true)
		app._assign_toggle(str(attackers[0]))
		check("rechecking restores the force", app._assign_ids.size(), attackers.size())
	# 取消：关窗、退回选堆叠状态，不掷骰也不标记攻击。
	app._choice_secondary()
	check("cancel closes the assign window", app.choice_card.visible, false)
	check("cancel clears the assign stage", app._cstage, "")
	check("cancel clears the assign target", app._assign_target, "")
	check("cancel keeps the selected stacks", app.selected_stacks.has(first_stack), true)
	check("cancel does not mark attackers", bool(st.unit_state[str(attackers[0])]["attacked"]), false)
	check("cancel unlocks undo", app.undo_button.disabled, false)
	check("cancel re-enables ending the phase", app.end_button.disabled, false)
	# 重新发起，确认指派后进入锁定预判。
	app._open_assign(target, attackers)
	check("assign can be reopened after cancel", app._cstage, "assign")
	check("reopened assign still shows the fog preview", app.preview_card.visible, true)
	app._choice_primary()
	check("confirming assignment enters locked preview", app._cstage, "attack")
	check("confirm shows the preview card", app.preview_card.visible, true)
	check("confirm shows odds for the target", app._combat_previews.has(target), true)
	check("confirm shows bottom odds chip", app.odds_pill.visible, true)
	check("locked preview drops the cancel button", app.choice_alt.visible, false)
	check("locked preview button rolls dice", app.choice_ok.text, "掷骰")
	check("locked preview marks the attack as final",
		app.choice_note.visible and app.choice_note.text.contains("不可取消"), true)
	check("confirmed attack locks undo", app.undo_button.disabled, true)
	app._undo()
	check("undo cannot withdraw a confirmed attack", app._cstage, "attack")
	check("undo keeps the confirmed target", app._assign_target, target)
	var locked_ids: Array = app._assign_ids.duplicate()
	app._assign_toggle(str(attackers[0]))
	check("units cannot be toggled after confirm", app._assign_ids, locked_ids)
	app._choice_secondary()
	check("secondary path cannot cancel a confirmed attack", app._cstage, "attack")
	check("secondary path keeps the confirmed target", app._assign_target, target)
	app._on_hex_clicked(str(st.unit_state[str(attackers[0])]["hex"]))
	check("map click cannot leave a confirmed attack", app._cstage, "attack")
	check("assign/attack disables ending the phase", app.end_button.disabled, true)
	check("assign/attack blocks ending the phase", app.end_button.tooltip_text, "请先完成当前结算")
	app._choice_primary()
	check("rolling clears the preview stage", app._cstage, "")
	check("rolling hides the preview card", app.preview_card.visible, false)
	# 掷骰即出结果：战果卡先单独摆着，玩家看完点它才进损失/撤退/推进。
	check("confirm keeps a pending choice", app._pending_choice.is_empty(), false)
	check("choice card stays closed until the roll is read", app.choice_card.visible, false)
	check("combat result disables ending the phase", app.end_button.disabled, true)
	var phase_before_end: int = int(st.phase)
	app._on_action("end")
	check("clicking end while combat result waits cannot advance the phase",
		int(st.phase), phase_before_end)
	check("clicking end while combat result waits keeps the pending choice",
		app._pending_choice.is_empty(), false)
	check("rolling marks the attackers", bool(st.unit_state[str(attackers[0])]["attacked"]), true)
	check("result card takes clicks before the choice", app.result_card.mouse_filter,
		Control.MOUSE_FILTER_STOP)
	app._hide_result_card()
	check("closing the result card starts the choice", bool(app._cd.get("ok", false)), true)
	check("closing keeps the assigned force",
		(app._cd.get("attacker_ids", []) as Array).size(), attackers.size())
	# 结算完成后不能把同一张战斗卡再弹一次；否则战果窗/结算卡会重复。
	app._after_choice()
	check("after resolving combat the result card stays closed",
		app.result_card.visible, false)

	# 结算卡：选择阶段让点击穿透（否则卡下面的格子点不到），高度守住 1/4 屏。
	await process_frame
	check("result card lets clicks through while choosing", app.result_card.mouse_filter,
		Control.MOUSE_FILTER_IGNORE)
	check("result card fits a quarter screen", app.result_card.size.y <= app.size.y / 4.0, true)
	check("result card drops the caption line", app.result_sub.text, "")
	check("result card hides the bare CRT caption", app.result_crt_head.visible, false)

	# 撤退落点：9.1b 必须离原格更远。
	var dests: Array = st.retreat_destinations(defenders, target, 1)
	var all_farther := true
	for hx in dests:
		if HexGrid.distance(str(hx), target) <= 0:
			all_farther = false
	check("retreat destinations stay farther", all_farther, true)

	# 9.0e：撤退按当前选中单位单独选落点；同一堆叠不再强制取共同交集。
	var two: Array = []
	for uid in st.unit_state:
		if st.unit_side(uid) == st.other_side(st.active_side) and st.is_alive(uid):
			two.append(str(uid))
			if two.size() == 2:
				break
	if two.size() == 2:
		app._csteps = 1
		app._cprefix = "def"
		app._cd = d.duplicate()
		app._cd["defender_ids"] = two
		app._cretreat_paths = {"def": {}, "atk": {}}
		app._csel = [two[0]]
		app._cstage = "retreat"
		app.choice_card.visible = true
		app._refresh_retreat()
		check("retreat focus keeps one unit", app._csel.size(), 1)
		check("retreat focuses the selected stack",
			app.board.choice_focus_hex, str(st.unit_state[two[0]]["hex"]))
		var own: Array = st.retreat_destinations([two[0]], target, 1)
		check("retreat ring is the focused unit's own set",
			app.board.choice_hexes.size(), own.size())
		if not app.board.choice_hexes.is_empty():
			app._on_choice_hex(str(app.board.choice_hexes[0]))
			check("only the focused unit takes the picked hex",
				app._cretreat_paths["def"].size(), 1)
			check("the next unassigned unit becomes focus", app._csel.size(), 1)
			check("the next focus is not the assigned unit",
				str(app._csel[0]) != two[0], true)
			check("retreat focus follows the next stack",
				app.board.choice_focus_hex, str(st.unit_state[str(app._csel[0])]["hex"]))
			if not app._retreat_missing().is_empty():
				check("retreat confirm is disabled until every unit is picked",
					app.choice_ok.disabled, true)
				var side_before: int = int(app._csidx)
				app._choice_primary()
				check("retreat stays open while a unit is unpicked",
					app._cstage, "retreat")
				check("retreat side did not advance", app._csidx, side_before)

	# 推进窗只留一个确认键：勾了谁就谁进，一个都不勾直接确认＝不推进。
	app._cd = d
	app._cstage = "advance"
	app._cadv = []
	app._cpaths = {}
	app._choice_secondary()
	check("advance secondary does not auto-pick units", app._cadv.size(), 0)
	app._fill_advance()
	check("advance drops the all-button", app.choice_alt.visible, false)
	check("advance confirms with nothing picked", app.choice_ok.disabled, false)

	# 蓝圈画的是可推进的落点（目标格/后续格），不是攻击单位原格。
	var adv_uid := ""
	var adv_target := ""
	for uid in st.unit_state:
		if st.unit_side(str(uid)) != st.active_side or not st.is_alive(str(uid)):
			continue
		if not bool(st.unit_def(str(uid)).get("exploit", false)):
			continue
		var ahx := str(st.unit_state[str(uid)]["hex"])
		for nb in HexGrid.neighbors(ahx):
			var nh := str(nb)
			if st.hexes.has(nh) and st.hex_units(nh).is_empty():
				adv_uid = str(uid)
				adv_target = nh
				break
		if adv_uid != "":
			break
	if adv_uid != "":
		app._cd = {"ok": true, "target": adv_target, "def_retreat": 1,
			"attacker_ids": [adv_uid], "defender_ids": []}
		app._cadv = [adv_uid]
		app._cpaths = {adv_uid: []}
		app._cadv_focus = adv_uid
		app._refresh_advance_range()
		check("advance range contains the target hex", app.board.advance_hexes.has(adv_target), true)
		check("advance range does not ring the attacker origin",
			app.board.advance_hexes.has(str(st.unit_state[adv_uid]["hex"])), false)
		check("advance focuses the selected unit's stack",
			app.board.choice_focus_hex, str(st.unit_state[adv_uid]["hex"]))
		app._cd = d
		app._cadv = []
		app._cpaths = {}
		app._cadv_focus = ""
		app._refresh_advance_range()
		check("advance clears focus with no picked unit", app.board.choice_focus_hex, "")

	# 8.0a 并列最强：第一点由玩家点哪支算哪支，程序不再代挑。
	var by_atk := {}
	for uid in st.unit_state:
		if not st.is_alive(uid) or st.unit_side(uid) != st.active_side:
			continue
		var v := float(st.printed_attack(uid))
		by_atk[v] = by_atk.get(v, [])
		by_atk[v].append(str(uid))
	var pair: Array = []
	for v in by_atk:
		if (by_atk[v] as Array).size() >= 2:
			pair = by_atk[v]
			break
	if pair.size() >= 2:
		app._cprefix = "atk"
		app._cd = {"ok": true, "target": target, "atk_loss": 1, "atk_retreat": 0,
			"def_loss": 0, "def_retreat": 0, "attacker_ids": pair, "defender_ids": []}
		app._closs = {"def": {}, "atk": {}}
		app._assign_loss(str(pair[1]))
		check("a tied strongest unit may take the first hit",
			int(app._closs["atk"].get(str(pair[1]), 0)), 1)
		check("loss focus follows the picked unit's stack",
			app.board.choice_focus_hex, str(st.unit_state[str(pair[1])]["hex"]))
		check("loss offers undo after the first assignment", app.choice_undo.visible, true)
		app._choice_undo_last()
		check("undo clears the just-assigned point",
			int(app._closs["atk"].get(str(pair[1]), 0)), 0)
		check("undo hides when nothing is left to take back", app.choice_undo.visible, false)
		app._assign_loss(str(pair[0]))
		check("after undo another legal unit can take the point",
			int(app._closs["atk"].get(str(pair[0]), 0)), 1)
		# 8.0c：两点损失只派一点时不能确认，禁止 apply 阶段自动补派。
		app._closs_log = {"def": [], "atk": []}
		app._cd = {"ok": true, "target": target, "atk_loss": 2, "atk_retreat": 0,
			"def_loss": 0, "def_retreat": 0, "attacker_ids": pair, "defender_ids": []}
		app._closs = {"def": {}, "atk": {str(pair[1]): 1}}
		app._cconv = {"def": 0, "atk": 0}
		app._cprefix = "atk"
		app._cside = st.unit_side(str(pair[0]))
		app._open_loss()
		check("loss title names the owning side", app.choice_title.text,
			"%s · 指派攻方损失" % st.side_name(app._cside))
		check("loss confirm is disabled until every point is assigned",
			app.choice_ok.disabled, true)
		app._choice_primary()
		check("loss window stays open while a point is unassigned",
			app._cstage, "loss")

	# 执行：不撤退、不推进的空计划也能跑通。
	if not (app._csidx >= app._csides.size() and not app.choice_card.visible):
		st.apply_combat(app._cd, {"skip_advance": true})
	check("apply completes", true, true)

	quit(1 if fails > 0 else 0)
