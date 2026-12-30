extends Control

const Portrait = preload("res://scripts/ui/staff_portrait.gd")
const Bubble = preload("res://scripts/ui/staff_bubble.gd")
const Links = preload("res://scripts/ui/location_links.gd")
const LocationText = preload("res://scripts/ui/location_text.gd")
const Desk = preload("res://scripts/ai/ai_command_desk.gd")
const Objective = preload("res://scripts/ai/staff_objective.gd")
const Campaign = preload("res://scripts/ai/staff_campaign.gd")
const Goal = preload("res://scripts/ai/staff_goal.gd")
const Intent = preload("res://scripts/ai/staff_intent.gd")
const Courses = preload("res://scripts/ai/staff_courses.gd")
var _paused: Goal
var limits := {}
var _limit := OptionButton.new()
var _issue := {}
var _reserve := {}
var _decision_row := HBoxContainer.new()
var _option_button: Button
var _answer_button: Button
var _change_button: Button
var _take_button: Button
var archive := preload("res://scripts/ai/staff_archive.gd").new()
var _save_button: Button
var _recovery := {}
var _recovery_row := HBoxContainer.new()
var _resume_button: Button
var _revise_button: Button
var _amend: Button
var _goal_button: Button
var _order_button: Button
var _situation: Button
var _interpret_button: Button
var missions := {}
var _receipts := {}
var _cancel_mission: Button
var _report: Button
var _draft_button: Button
var _first: Button
var _review_button: Button
const Staff = preload("res://scripts/ai/ai_staff.gd")
const Orders = preload("res://scripts/ai/ai_staff_orders.gd")
const INK := Color("#201c17")
const GOLD := Color("#ebc983")
const PAPER := Color("#fff1d5")
const MUTED := Color("#c7b498")
const MINT := Color("#b4e1c1")
var portrait := Portrait.new()
var card := Bubble.new()
var input := LineEdit.new()
var response := LocationText.new()
var _links := Links.new()
var _host
var _desk := Desk.new()
var _side := Label.new()
var _body := VBoxContainer.new()
var _scroll := ScrollContainer.new()
var _moves := LocationText.new()
var _support_button: Button
var _support := {}
var _comparison := []
var _note := Label.new()
var _quick := HBoxContainer.new()
var _actions := HBoxContainer.new()
var _compose := HBoxContainer.new()
var _review := VBoxContainer.new()
var _key := LineEdit.new()
var _disclosure := Label.new()
var _status := Label.new()
var _send: Button
var _forget: Button
var _next: Button
var _locate_button: Button
var _route_index := 0
var _confirm: Button
var _withdraw: Button
var _auto := HBoxContainer.new()
var _auto_phase: Button
var _auto_turn: Button
var _stop: Button
var _formation_row := HBoxContainer.new()
var _form_pick: OptionButton
var _form_assign: Button
var _form_ids: Array = []
var _form_sig := ""
var _form_status := Label.new()
var _auto_ui := false
var _auto_sig := ""
var _http: HTTPRequest
var _plans := []
var _index := 0
var _checkpoint := []
var _command := ""
var _busy := false
var _compare_id := 0
var _preview_hex := ""
var _speech := Timer.new()
var _portrait_key := ""


func _box(bg: Color, edge: Color, radius := 5) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = edge
	style.set_border_width_all(1)
	style.set_corner_radius_all(radius)
	style.content_margin_left = 7
	style.content_margin_right = 7
	style.content_margin_top = 3
	style.content_margin_bottom = 3
	return style


func _text(parent: Control, label: Label, tint: Color, point: int, wrap := true) -> Label:
	label.add_theme_font_size_override("font_size", point)
	label.add_theme_color_override("font_color", tint)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if wrap:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(label)
	return label


func _link_text(parent: Control, label: LocationText, tint: Color, point: int) -> LocationText:
	label.configure(_links, func(): return _host.state if _host != null else null, tint, point, _focus_location)
	parent.add_child(label)
	return label


## 参谋文本里的格号/地名/番号点击后定位并标出该格或单位；不动游戏状态。
func _focus_location(hx: String) -> void:
	if _host == null or _host.state == null:
		return
	if hx.begins_with("unit:"):
		_preview_hex = ""
		_host._locate_victory(hx.trim_prefix("unit:"), "")
		return
	if not _host.state.hexes.has(hx):
		return
	_preview_hex = ""
	_host._locate_victory("", hx)


func _button(parent: Control, caption: String, cb: Callable, accent := false) -> Button:
	var b := Button.new()
	b.text = caption
	b.focus_mode = Control.FOCUS_NONE
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.custom_minimum_size.y = 23
	b.add_theme_font_size_override("font_size", 10)
	b.add_theme_color_override("font_color", PAPER if accent else GOLD)
	b.add_theme_stylebox_override("normal", _box(Color("#316346") if accent else Color("#362d21"),
			Color("#65986f") if accent else Color("#695239")))
	b.add_theme_stylebox_override("hover", _box(Color("#407c55") if accent else Color("#51402a"), GOLD))
	b.add_theme_stylebox_override("pressed", _box(Color("#191610"), GOLD))
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


func _field(parent: Control, field: LineEdit, hint: String) -> void:
	field.placeholder_text = hint
	field.custom_minimum_size = Vector2(80, 26)
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	field.add_theme_font_size_override("font_size", 11)
	field.add_theme_stylebox_override("normal", _box(Color("#14120f"), Color("#68553a")))
	field.add_theme_stylebox_override("focus", _box(Color("#14120f"), GOLD))
	field.add_theme_color_override("font_color", PAPER)
	field.add_theme_color_override("font_placeholder_color", Color("#b4a284"))
	field.clear_button_enabled = true
	parent.add_child(field)


func setup(host) -> void:
	_host = host
	name = "StaffDock"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(portrait)
	portrait.pressed.connect(toggle)
	portrait.actor_changed.connect(_place)
	add_child(card)
	card.name = "Briefing"
	card.hide()
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 6)
	card.add_child(col)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 7)
	col.add_child(head)
	_text(head, Label.new(), GOLD, 13, false).text = "作战参谋"
	_text(head, _side, MUTED, 10, false)
	_side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_side.clip_text = true
	head.add_child(_limit)
	_limit.add_theme_font_size_override("font_size",10)
	_limit.tooltip_text="本方授权上限。仍需批准方案才会下令。"
	for label in ["仅建议","限编制","可整方"]:
		_limit.add_item(label)
	_limit.select(2)
	_limit.item_selected.connect(_set_limit)
	_save_button = _button(head,"存档",_save_archive)
	_save_button.tooltip_text = "保存本机战局和已批准命令，保留本剧本上一份备份。"
	_cancel_mission = _button(head, "撤令", _revoke)
	_cancel_mission.hide()
	var close_btn := _button(head, "×", close)
	close_btn.tooltip_text = "收起参谋室  Esc"
	close_btn.add_theme_font_size_override("font_size", 14)
	close_btn.custom_minimum_size.x = 24
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.custom_minimum_size.y = 54
	col.add_child(_scroll)
	_scroll.add_child(_body)
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", 5)
	_link_text(_body, response, PAPER, 12)
	_support_button = _button(_body,"批准工兵支援",_approve_support,true)
	_support_button.hide()
	_link_text(_body, _moves, GOLD, 11)
	_text(_body, _note, MUTED, 10)
	col.add_child(_decision_row)
	_option_button=_button(_decision_row,"投入预备队",_answer.bind("support"),true)
	_answer_button=_button(_decision_row,"继续",_answer.bind("continue"))
	_change_button=_button(_decision_row,"改令",_answer.bind("change"))
	_take_button=_button(_decision_row,"自行指挥",_answer.bind("take"))
	_decision_row.hide()
	col.add_child(_recovery_row)
	_resume_button=_button(_recovery_row,"恢复指挥",_resume_archive,true)
	_revise_button=_button(_recovery_row,"修改原令",_resume_archive.bind(true))
	_button(_recovery_row,"自行指挥",close)
	_recovery_row.hide()
	col.add_child(_quick)
	_report = _button(_quick, "军情", _brief)
	_button(_quick, "向前推进", _shortcut.bind("推进"))
	_button(_quick, "接防", _shortcut.bind("接防"))
	_withdraw = _button(_quick, "北撤", _shortcut.bind("优先北撤"))
	col.add_child(_actions)
	_next = _button(_actions, "下一案", _cycle)
	_locate_button = _button(_actions, "定位", _locate)
	_review_button = _button(_actions, "研判", _preview)
	_review_button.tooltip_text = "预览发给 DeepSeek 的内容"
	_first = _button(_actions, "仅首支", _approve.bind(true))
	_first.tooltip_text = "只批准第一支部队的行军"
	_confirm = _button(_actions, "批准执行", _approve, true)
	_confirm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_goal_button = _button(_actions,"按目标执行",_approve_goal,true)
	_goal_button.tooltip_text = "授权全军行动、交战和切换阶段，达成目标即交还指挥"
	_goal_button.hide()
	_actions.hide()
	col.add_child(_compose)
	_field(_compose, input, "输入目标，如「夺取埃因霍温」")
	input.max_length = 480
	input.text_submitted.connect(func(_str): _draft())
	input.text_changed.connect(_changed)
	_interpret_button = _button(_compose, "AI 拟令", _interpret)
	_interpret_button.tooltip_text = "请 DeepSeek 把原令整理成备选命令，发送前可核对"
	_draft_button = _button(_compose, "推荐方案", _draft, true)
	_draft_button.custom_minimum_size.x = 50
	_draft_button.tooltip_text = "本地拟案，等待您批准；留空则推荐方案"
	col.add_child(_auto)
	_situation = _button(_auto, "态势", _show_situation)
	_situation.tooltip_text = "查看本地战场态势，不发送军情"
	_order_button = _button(_auto, "下令", _write_order)
	_auto_phase = _button(_auto, "托管阶段", _start_auto.bind("phase"))
	_auto_phase.tooltip_text = "由参谋代管当前阶段"
	_auto_turn = _button(_auto, "托管回合", _start_auto.bind("turn"))
	_auto_turn.tooltip_text = "由参谋代管当前行动方剩余阶段，直到换手"
	_amend = _button(_auto, "暂停改令", _pause_goal)
	_amend.tooltip_text = "中止当前授权并保留原目标供续令，关闭窗口后清除"
	_amend.hide()
	_stop = _button(_auto, "结束托管", _stop_auto, true)
	_stop.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_stop.hide()
	col.add_child(_formation_row)
	_text(_formation_row, Label.new(), MUTED, 10, false).text = "编制"
	_form_pick = OptionButton.new()
	_form_pick.focus_mode = Control.FOCUS_NONE
	_form_pick.fit_to_longest_item = false
	_form_pick.clip_text = true
	_form_pick.custom_minimum_size.y = 23
	_form_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_form_pick.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_form_pick.add_theme_font_size_override("font_size", 10)
	_form_pick.add_theme_color_override("font_color", GOLD)
	_form_pick.add_theme_stylebox_override("normal", _box(Color("#362d21"), Color("#695239")))
	_form_pick.add_theme_stylebox_override("hover", _box(Color("#51402a"), GOLD))
	_form_pick.add_theme_stylebox_override("pressed", _box(Color("#191610"), GOLD))
	_form_pick.item_selected.connect(func(_i): _update_formation_buttons())
	_formation_row.add_child(_form_pick)
	_form_assign = _button(_formation_row, "指派 AI", _toggle_formation)
	_form_assign.custom_minimum_size.x = 60
	_formation_row.hide()
	_text(col, _form_status, MINT, 10)
	_form_status.hide()
	col.add_child(_review)
	_text(_review, _disclosure, MUTED, 10)
	if not _host._staff_client.site_managed():
		_field(_review, _key, "DeepSeek API Key（仅本局使用）")
		_key.secret = true
		_key.context_menu_enabled = false
		_key.max_length = 256
	else:
		_key.free()
		_key = null
	var buttons := HBoxContainer.new()
	_review.add_child(buttons)
	_button(buttons, "返回方案", _back)
	_send = _button(buttons, "发送研判", _request, true)
	if _key != null:
		_forget = _button(buttons, "清除本局密钥", _clear_key)
	_review.hide()
	_text(col, _status, MINT, 10)
	_status.hide()
	add_child(_speech)
	_speech.one_shot = true
	_speech.timeout.connect(func(): portrait.set_speaking(false))
	resized.connect(_place)
	# 换页时自动换行的标签需在容器完成排版后重新计算最小高度。
	card.minimum_size_changed.connect(_place, CONNECT_DEFERRED)
	_host.end_button.resized.connect(_place)
	_sync_portrait()
	_sync_draft_label()
	_place()


func _sync_portrait() -> void:
	if _host == null or _host.state == null:
		return
	var state: GameState = _host.state
	var wid := str(state.profile.work_id) if state.profile != null else ""
	var sid := str(state.scenario.get("scenarioId", "")) if state.scenario is Dictionary else ""
	if sid == "":
		var host_sid = _host.get("scenario_id")
		sid = str(host_sid) if host_sid != null else ""
	var side := ""
	if _host.has_method("_viewer_side"):
		side = str(_host._viewer_side())
	if side == "":
		side = str(state.active_side)
	var seed_value := int(state.seed_value)
	var key := "%s|%s|%s|%d" % [wid, sid, side, seed_value]
	if key == _portrait_key:
		return
	_portrait_key = key
	portrait.set_portrait(Portrait.select_id(wid, sid, side, seed_value))


func _refresh_formations() -> void:
	if _host == null or _host.state == null or not _host.has_method("_formation_list_for_active_side"):
		_form_ids.clear()
		_form_pick.clear()
		_form_sig = ""
		_formation_row.hide()
		_form_status.hide()
		return
	var list: Array = _host._formation_list_for_active_side()
	var parts: Array = []
	for item in list:
		if not (item is Dictionary):
			continue
		parts.append("%s|%s|%d" % [str(item.get("id", "")), str(item.get("label", "")),
			(item.get("unit_ids", []) as Array).size()])
	var sig := ";".join(parts)
	if sig != _form_sig:
		var prev_id := ""
		if _form_pick.selected >= 0 and _form_pick.selected < _form_ids.size():
			prev_id = str(_form_ids[_form_pick.selected])
		_form_sig = sig
		_form_ids.clear()
		_form_pick.clear()
		for item in list:
			if not (item is Dictionary):
				continue
			var fid := str(item.get("id", ""))
			if fid == "":
				continue
			_form_ids.append(fid)
			var units: Array = item.get("unit_ids", [])
			var label := str(item.get("label", fid))
			if fid in ["82abn","101abn"] and not units.is_empty() and units.all(func(u):
					return "assigned_to_us_airborne" in _host.state.unit_def(u).get("capabilities",[])):
				label = label.trim_suffix(" 空降师")+"师配属装甲"
			_form_pick.add_item("%s（%d）" % [label, units.size()])
		var pick := _form_ids.find(prev_id)
		if not _form_ids.is_empty():
			_form_pick.select(pick if pick >= 0 else 0)
	_update_formation_buttons()


func _update_formation_buttons() -> void:
	if _host == null or _host.state == null or _form_ids.is_empty():
		_form_status.text = ""
		_form_status.hide()
		return
	if _form_pick.selected < 0 or _form_pick.selected >= _form_ids.size():
		_form_pick.select(0)
	var fid := str(_form_ids[_form_pick.selected])
	var side := str(_host.state.active_side)
	var assigned: bool = _host._formation_ai_assigned(side, fid)
	_form_assign.text = "收回 AI" if assigned else "指派 AI"
	_form_assign.tooltip_text = "参谋室收起后由 AI 只指挥该编制；玩家仍可操作其他编制" \
		if not assigned else "收回该编制的 AI 指挥"
	_form_pick.tooltip_text = _form_pick.get_item_text(_form_pick.selected)
	var names: Array = _host._formation_ai_names(side)
	_form_status.text = ("AI 指挥：" + "、".join(names)) if not names.is_empty() else ""
	_form_status.visible = _formation_row.visible and _form_status.text != "" \
		and not _auto_ui and not _review.visible
	_place()


func _sync_formation_panel() -> void:
	_refresh_formations()
	_formation_row.visible = not _auto_ui and not _review.visible and not _form_ids.is_empty()
	_update_formation_buttons()
	_place()


func _toggle_formation() -> void:
	if _host == null or not permits(1) or _form_ids.is_empty():
		return
	var idx := _form_pick.selected
	if idx < 0 or idx >= _form_ids.size():
		return
	_host._toggle_formation_ai(str(_form_ids[idx]))
	_update_formation_buttons()


func _place() -> void:
	if not is_inside_tree() or _host == null:
		return
	var open := card.visible
	var actor := portrait.actor_slot.get_child_count() > 0
	var extent := Vector2(96, 158) if actor else Vector2(96, 144)
	var raise: bool = open or actor or _host.end_button.get_global_rect().end.x + 6 > size.x - extent.x - 11
	portrait.size = extent
	portrait.position = size - extent - Vector2(11, 37 if raise else 6)
	if open:
		var height := 182
		if _review.visible:
			height = 262
		elif _auto_ui:
			height = 268 if _host._staff_auto_mode=="goal" else 190
		elif _moves.visible and _plans.is_empty():
			height = 318
		elif not _plans.is_empty():
			height = 211 + 18 * _plans[_index].moves.size()
			if _plans[_index].has("course"):
				height = 368
			elif _plans[_index].has("directives") or _plans[_index].has("goal"):
				height = 320
		if _auto.visible:
			height += 30
		if _formation_row.visible:
			height += 30
		if _form_status.visible:
			height += 18
		if _status.visible:
			height += 24
		card.size = Vector2(minf(318, portrait.position.x - 21), minf(size.y - 94, height))
		card.position = (Vector2(portrait.position.x - 11, size.y - 37) - card.size).round()
		card.set_tail_from_bottom(extent.y - 52.0)


func _state_checkpoint() -> Array:
	var s: GameState = _host.state
	return [s.get_instance_id(), s.state_revision, s.turn, s.phase, s.active_side]


func _process(_delta: float) -> void:
	if _host == null or _host.state == null:
		return
	_sync_portrait()
	var running: bool = bool(_host.get("_staff_auto_running"))
	var show_dock: bool = _host._staff_dock_available()
	if not show_dock and card.visible:
		close()
	if visible != show_dock:
		visible = show_dock
		if visible:
			_place()
	if running:
		if card.visible:
			if not _auto_ui:
				_enter_auto_ui()
			else:
				var s: GameState = _host.state
				var sig := "%d/%s/%d" % [int(s.turn), str(s.active_side), int(s.phase)]
				if _host._staff_auto_mode=="goal" and _host._staff_goal!=null:
					sig += _host._staff_goal.progress+str(_host._staff_waiting_enemy)
				if sig != _auto_sig:
					_update_auto_ui()
			_checkpoint = _state_checkpoint()
		return
	if _auto_ui:
		_leave_auto_ui()
		return
	if card.visible and _checkpoint != _state_checkpoint():
		close()


func _input(event: InputEvent) -> void:
	if not visible or not card.visible:
		return
	if event.is_action_pressed("ui_cancel"):
		close()
		get_viewport().set_input_as_handled()


## 每个席位独立的授权上限。放宽上限不等于下令，仍须点相应批准按钮。
func permits(level: int) -> bool:
	if _host==null or _host.state==null:
		return false
	return int(limits.get(_host.state.active_side,2))>=level


func _set_limit(level: int) -> void:
	if level not in [0,1,2] or _auto_ui or not _recovery.is_empty() or not _issue.is_empty() or _busy:
		_sync_limit()
		return
	var side: String=_host.state.active_side
	if level==0 and (missions.has(side) or not _host._formation_ai.get(side,{}).is_empty() or (side=="allied" and _host.campaign.has_commands())):
		_say("请先撤销当前任务和编制托管，再切换为仅建议。")
	else:
		limits[side]=level
		_host._toast(["仅提供建议，不执行命令","仅执行指定部队的命令，换阶段由您决定","可批准整方指挥，仍需逐令授权"][level])
	_sync_limit()


func _sync_limit() -> void:
	_limit.select(limits.get(_host.state.active_side,2))
	_limit.visible=not _auto_ui and _recovery.is_empty() and _issue.is_empty() and not _review.visible
	_auto_turn.disabled=not permits(2)
	_auto_phase.disabled=not permits(2)
	_goal_button.disabled=not permits(2)
	for b in [_confirm,_first,_form_assign,_support_button]:
		b.disabled=not permits(1)


func ask_formation(manual := false) -> bool:
	var s: GameState=_host.state
	if s.active_side!="allied" or not _host.campaign.has_commands() or not permits(1):
		return false
	for fid in _host.campaign.orders:
		var q := Goal.Decisions.campaign(s,_host.campaign,fid)
		if q.is_empty():
			continue
		var memory: Dictionary=_host.campaign.orders[fid].back().watch
		if not manual and memory.get("shown","")==q.key:
			continue
		if not manual:
			s.log_event("编制请示　"+q.text)
		memory.shown=q.key
		ask(null,q)
		return true
	return false


func ask(g: Goal, q: Dictionary) -> void:
	var s: GameState=_host.state
	_auto_ui=false
	_amend.hide()
	_paused=g
	_issue=q.duplicate(true)
	_checkpoint=_state_checkpoint()
	card.show()
	_clear_plan()
	for box in [_auto,_quick,_compose,_formation_row,_form_status,_cancel_mission,_limit]:
		box.hide()
	_decision_row.show()
	_side.text="待您决断"
	_answer_button.text={"stall":"再试一次","lost":"批准反攻","route":"重排部署","weak":"按原令推进","bridge":"继续集结"}.get(q.kind,"按原令继续")
	_take_button.text="收回该部" if g==null else "自行指挥"
	_change_button.visible=g!=null and g.mission!=null
	_option_button.hide()
	_support={}
	_reserve={}
	var lines := []
	if g!=null:
		lines.append(g.title+" · "+("全军" if g.mission!=null else "整方指挥"))
		if g.progress!="":
			lines.append(g.progress)
	if q.kind=="bridge":
		var commands = g.orders if g!=null else _host.campaign
		_support=commands.support_offer(s)
		if not _support.is_empty() and _support.fid==q.fid:
			_option_button.text="派工兵"
			_option_button.show()
			lines.append("可调第30军的%s前往%s桥岸，架桥地点由您确认。"%[s.unit_name(_support.uid),_support.label])
	elif q.kind=="flank" and g!=null:
		_answer_button.text="维持原部署"
		_reserve=Goal.Mission.Reaction.support(s,g,q.hex)
		if _reserve.is_empty():
			lines.append("暂无能安全增援的机动部队。可按原令继续，或暂停改令。")
		else:
			_option_button.text="增援侧翼"
			_option_button.show()
			lines.append("建议调 %s 至 %s 掩护，守至本次己方行动结束。主攻目标和原留守部队不变。"%[s.unit_name(_reserve.uid),Desk.location(_reserve.to)])
	elif q.kind=="weak" and g!=null:
		_reserve=Goal.Decisions.reserve(s,g,q.hex)
		if not _reserve.is_empty():
			_option_button.text="投入预备队"
			_option_button.show()
			lines.append("可调%s至%s，预计修正后达到%s。"%[s.unit_name(_reserve.uid),Desk.location(_reserve.to),_reserve.odds])
	elif q.kind=="route":
		lines.append("重新安排尚未完成的部署，已执行的行动保留。")
	elif q.kind=="supply" and g!=null and g.mission!=null:
		lines.append("可改令「主力继续，留一部护路」，另行核对可用部队。")
	_moves.text="\n".join(lines)
	_moves.show()
	_note.text="关闭后暂停该编制，其他部队照常行动。" if g==null else "期限不变。关闭窗口由您接手。"
	_note.show()
	_say("司令，"+q.text)
	if g==null and q.kind=="bridge" and _option_button.visible:
		_option_button.hide()
		_support_button.show()
	_place()


func _end_question() -> void:
	_issue={}
	_reserve={}
	_support={}
	_decision_row.hide()


func _answer(action: String) -> void:
	if _issue.is_empty() or _checkpoint!=_state_checkpoint() or not _host._staff_dock_available():
		return
	var s: GameState=_host.state
	var g:=_paused
	var q:=_issue
	if not permits(1 if g==null else 2):
		return
	if g==null:
		if not _host.campaign.orders.has(q.fid) or Goal.Decisions.campaign(s,_host.campaign,q.fid)!=q:
			_say("当前任务已变化，请重新核对。")
			return
	elif g.question!=q or not _host._can_start_staff_goal():
		_say("当前无法恢复，请复核部署。")
		return
	if action=="take":
		if g==null:
			_host.campaign.remove(q.fid)
			_host._sync_commands()
		s.log_event("参谋交还指挥　"+q.text)
		close()
		return
	if action=="change" and g!=null and g.mission!=null:
		_end_question()
		_show_briefing()
		_paused=g
		_write_order()
		_say("司令，已暂停"+g.title+"。请下达续令，原期限不变。")
		return
	var commands = _host.campaign if g==null else g.orders
	if action=="support":
		if not _reserve.is_empty() and g!=null:
			var row:=_reserve
			if q.kind=="flank" and Goal.Mission.Reaction.support(s,g,q.hex)!=row:
				_say("警戒阵位已变化，请重新核对。")
				return
			var verified := Courses.check_step(s,row)
			if verified.is_empty() or not s.move_unit(row.uid,row.to,verified.field.dist,verified.field):
				_say("预备队路线已失效，请重新部署。")
				return
			if q.kind=="flank":
				g.mission.spec.flank_post={"uid":row.uid,"hex":row.to,"turn":s.turn}
			else:
				g.mission.spec.reserve_post={"uid":row.uid,"hex":row.to,"turn":s.turn,"phase":s.phase}
			s.log_event("参谋增援　%s → %s"%[s.unit_name(row.uid),row.to])
		elif _support.is_empty() or not commands.approve_support(s,_support):
			_say("支援条件已变化，请重新核对。")
			return
	elif action!="continue":
		return
	s.log_event("参谋获准　"+(_option_button.text if action=="support" else _answer_button.text)+"　"+q.text)
	if g==null:
		Goal.Decisions.accept(commands.orders[q.fid].back().watch,q)
		_host._sync_commands()
		close()
		return
	g.acknowledge(s)
	_end_question()
	if _host._start_staff_auto("goal",{},g):
		_enter_auto_ui()
	else:
		_show_briefing()
		_say("局面已变化，请重新下令。")


func _approve_support() -> void:
	if not _issue.is_empty():
		_answer("support")
		return
	if not permits(1) or _busy or not _current() or not _campaign_available() or not _host.campaign.approve_support(_host.state,_support):
		_say("司令，情况有变，请重新查看任务进展。")
		return
	_host._sync_commands()
	close()
	_host._toast("支援命令已下达，架桥地点仍请您确认。")


func _say(line: String) -> void:
	_support_button.hide()
	response.text = line
	portrait.set_speaking(true)
	_speech.start(clampf(line.length() / 12.0, 1.5, 6.0))
	_scroll.scroll_vertical = 0


func toggle() -> void:
	if card.visible:
		close()
		return
	if not _host._staff_dock_available():
		return
	_sync_portrait()
	if bool(_host.get("_staff_auto_running")):
		card.show()
		_enter_auto_ui()
		return
	_show_briefing()


func _save_archive() -> void:
	if _busy or _review.visible or not _recovery.is_empty():
		_host._toast("请先完成当前研判或交接。")
		return
	var error := archive.save(_host)
	if error!="":
		_host._toast(error)
		return
	_host._toast("已保存本机进度。可在本剧本选择页继续存档。")


func review_archive(saved: Dictionary) -> void:
	var s: GameState = _host.state
	var staff: Dictionary = saved.staff
	var goal: Goal = saved.goal
	limits=staff.get("limits",{}).duplicate()
	_recovery={"staff":staff,"goal":goal}
	_checkpoint=_state_checkpoint()
	card.show()
	_clear_plan()
	_save_button.hide()
	_quick.hide()
	_compose.hide()
	_auto.hide()
	_formation_row.hide()
	_form_status.hide()
	_cancel_mission.hide()
	_recovery_row.show()
	var pending: bool = goal!=null or staff.scope!="" or not staff.missions.is_empty() or not staff.campaign.orders.is_empty() \
		or not staff.campaign.pending.is_empty() or not staff.groups.is_empty()
	_resume_button.visible=pending
	_revise_button.visible=goal!=null and goal.mission!=null and staff.groups.is_empty() and staff.missions.is_empty() \
		and staff.campaign.orders.is_empty() and staff.campaign.pending.is_empty()
	var lines := [s.side_name(s.active_side)+" · "+s.phase_name()]
	if staff.scope!="":
		lines.append("托管至当前阶段结束" if staff.scope=="phase" else "托管至本方交接")
	if goal!=null:
		if not goal.question.is_empty():
			lines.append("未决请示　"+goal.question.text)
		if staff.paused:
			lines.append("存档时已暂停改令，沿用此前批准的目标和期限。")
		if goal.mission!=null:
			lines.append(Intent.summary(goal))
			var m := goal.mission
			if not m.course.is_empty():
				lines.append("%s　已完成部署 %d/%d"%[Courses.TITLES[m.course.style],m.cursor,m.course.rows.size()])
				if m.course.facts.has("trial"):
					lines.append("选案时的估计"+Courses.Trial.summary(m.course.facts))
				for i in m.course.rows.size():
					var r: Dictionary=m.course.rows[i]
					lines.append(("已执行 " if i<m.cursor else "待复核 ")+s.unit_name(r.uid)+" → "+Desk.location(r.to))
			if m.spec.has("post"):
				lines.append("分遣　"+s.unit_name(m.spec.post.uid)+" → "+Desk.location(m.spec.post.hex))
			if m.spec.has("flank_post") and m.spec.flank_post.turn==s.turn:
				lines.append("侧翼增援　"+s.unit_name(m.spec.flank_post.uid)+" → "+Desk.location(m.spec.flank_post.hex))
			if m.blocked!="" and goal.question.get("kind")!="route":
				lines.append(m.blocked)
				_resume_button.hide()
		else:
			lines.append("全军授权 · "+goal.title)
			lines.append(archive.orders_text(goal.orders.orders,goal.orders.pending))
		if goal.progress!="":
			lines.append(goal.progress)
	if staff.missions.has(s.active_side):
		lines.append("行军　"+Objective.title(staff.missions[s.active_side]))
	if s.active_side=="allied":
		var commands := archive.orders_text(staff.campaign.orders,staff.campaign.pending)
		if commands!="":
			lines.append(commands)
		lines.append_array(staff.campaign.notes.slice(-2))
	if not staff.groups.is_empty():
		for side in staff.groups:
			lines.append("%s · 编制托管 %d 支"%[s.side_name(side),staff.groups[side].size()])
	if staff.receipts.has(s.active_side):
		lines.append(staff.receipts[s.active_side])
	if not pending:
		for i in range(s.all_log_lines.size()-1,-1,-1):
			if "参谋交还指挥" in s.all_log_lines[i]:
				lines.append(s.all_log_lines[i])
				break
	_moves.text="\n".join(lines)
	_moves.show()
	_note.text="关闭窗口由您自行指挥，本机存档仍保留。" if pending else "当前没有待续命令。"
	_note.show()
	_say(("主档损坏，已读取上一次备份。" if saved.get("backup",false) else "")+("司令，已恢复战局，请核对授权后再继续。" if pending else "司令，战局已恢复，等候指示。"))
	_place()


func _resume_archive(revise := false) -> void:
	if _recovery.is_empty() or _checkpoint!=_state_checkpoint() or not _host._staff_dock_available():
		_host._toast("局面已变化，请重新下令。")
		return
	var goal: Goal=_recovery.goal
	var staff: Dictionary=_recovery.staff
	if revise:
		if not _revise_button.visible:
			return
		_finish_review()
		_show_briefing()
		_paused=goal
		_write_order()
		_say("司令，原令为"+Intent.summary(goal)+"。请下达续令。")
		return
	if not _resume_button.visible:
		return
	if goal!=null and not _host._can_start_staff_goal():
		_say("请先处理当前局面。")
		return
	_finish_review()
	missions=staff.missions
	_receipts=staff.receipts
	archive._assign(_host.campaign,staff.campaign,archive.COMMAND_FIELDS)
	for side in staff.groups:
		for fid in staff.groups[side]:
			_host._assign_formation(side,fid)
	_host._sync_commands()
	update_mission()
	if goal!=null and not goal.question.is_empty():
		ask(goal,goal.question)
	elif goal!=null or staff.scope!="":
		if _host._start_staff_auto("goal" if goal!=null else staff.scope,{},goal):
			_enter_auto_ui()
		else:
			_show_briefing()
			_say("当前无法续行，请复核任务后重新下令。")
	elif not ask_formation(true):
		close()
		_host._toast("已恢复批准的任务。")


func _finish_review() -> void:
	_recovery={}
	_recovery_row.hide()
	_save_button.show()


func _show_briefing() -> void:
	if _host == null or _host.state == null:
		return
	card.show()
	var s: GameState = _host.state
	_checkpoint = _state_checkpoint()
	_withdraw.visible = Orders.available(s)
	_report.text = "军情研判" if _host._may_ask_model() else "军情"
	input.placeholder_text = "输入目标，如「夺取埃因霍温」" if _withdraw.visible else ("如「下回合82师抢占奈梅亨大桥」" if _campaign_available() else "输入命令，如「前往 地名」")
	_sync_draft_label()
	_clear_plan()
	_interpret_button.visible = _campaign_available() or _host._can_start_staff_goal()
	var march_ok: bool = _host._can_draft_march()
	_order_button.visible = not march_ok and (_campaign_available() or _host._can_start_staff_goal())
	_auto_ui = false
	_auto_sig = ""
	_sync_limit()
	_auto.show()
	_auto_phase.show()
	_auto_turn.show()
	_stop.hide()
	_sync_formation_panel()
	var job: Dictionary = missions.get(s.active_side,{})
	var active: bool = _campaign_available() and _host.campaign.has_commands()
	if active and ask_formation(true):
		return
	if active or (_campaign_available() and not _host.campaign.notes.is_empty()):
		_say("司令，各部任务进展如下。")
		_support = _host.campaign.support_offer(s)
		if not _support.is_empty():
			_say("司令，%s已毁。建议抽调第30军的%s前往桥岸，主力继续原任务。架桥地点请您确认。" % [_support.label,s.unit_name(_support.uid)])
			_support_button.show()
		_moves.text = _host.campaign.report()
		if active:
			input.placeholder_text = "如「三十军比较方案」「下一阶段三十军扫清当面之敌」"
			if _support.is_empty() and _host.campaign.orders.has("xxx_corps"):
				var current: Dictionary = _host.campaign._current.get("xxx_corps",{})
				if not current.get("supplied",true):
					_say("司令，第30军先头补给未通。可输入「三十军比较方案」，核对分兵与推进的取舍。")
		if not job.is_empty():
			_moves.text += "\n"+Objective.report(s,job)
		if not active:
			_host.campaign.notes.clear()
		_moves.show()
	elif not job.is_empty():
		_say(Objective.report(s,job))
	elif _receipts.has(s.active_side):
		_say(_receipts[s.active_side])
		_receipts.erase(s.active_side)
	else:
		_say(_desk.report(s, _host.selected_unit))
	_quick.visible = march_ok and not active
	_compose.visible = march_ok or active
	if active:
		_order_button.hide()
		_form_status.hide()
	_place()
	if _compose.visible and not DisplayServer.is_touchscreen_available():
		input.grab_focus()


func _show_situation() -> void:
	if _busy or _review.visible or _auto_ui or not card.visible or not _host._staff_dock_available():
		return
	_say("司令，这是根据当前可见军情整理的战场态势。")
	_moves.text = _desk.battlefield_report(_host.state)
	_moves.show()
	_status.hide()
	_note.hide()
	_place()


func _write_order() -> void:
	_compose.show()
	_order_button.hide()
	input.grab_focus()
	_place()


func _enter_auto_ui() -> void:
	_limit.hide()
	_paused = null
	_support_button.hide()
	_auto_ui = true
	_situation.hide()
	_order_button.hide()
	_cancel_mission.hide()
	_clear_route()
	_speech.stop()
	portrait.set_speaking(false)
	input.release_focus()
	_plans.clear()
	_index = 0
	_command = ""
	_moves.hide()
	_note.hide()
	_status.hide()
	_review.hide()
	_actions.hide()
	_quick.hide()
	_compose.hide()
	_auto.show()
	_auto_phase.hide()
	_auto_turn.hide()
	_stop.show()
	_formation_row.hide()
	_form_status.hide()
	card.show()
	response.text = "司令，当前由我代管。您可随时点「结束托管」收回指挥。"
	_auto_sig = ""
	_update_auto_ui()
	_scroll.scroll_vertical = 0


func _update_auto_ui() -> void:
	if _host == null or _host.state == null:
		return
	var s: GameState = _host.state
	var mode := str(_host.get("_staff_auto_mode"))
	_amend.visible = mode=="goal" and _host._staff_goal!=null and _host._staff_goal.mission!=null \
		and not _host._staff_waiting_enemy and _host._staff_goal.side==s.active_side
	var what := "本阶段" if mode == "phase" else "本回合"
	_side.text = "%s · 参谋托管" % s.side_name(s.active_side)
	_note.text = "正在代管%s：%s" % [what, s.phase_name()]
	if mode=="goal" and _host._staff_goal!=null:
		var goal: Goal = _host._staff_goal
		_side.text = s.side_name(goal.side)+" · 按目标执行"
		response.text = "司令，正在"+goal.title+"。可随时结束托管。"
		if goal.job.get("verb")=="分进":
			response.text="司令，各部正按分工行动。可随时结束托管。"
		_note.text = "敌方正在行动，结束后继续。" if _host._staff_waiting_enemy else goal.progress
	_note.show()
	_auto_sig = "%d/%s/%d" % [int(s.turn), str(s.active_side), int(s.phase)]
	if mode=="goal" and _host._staff_goal!=null:
		_auto_sig += _host._staff_goal.progress+str(_host._staff_waiting_enemy)
	_place()


func _leave_auto_ui() -> void:
	_amend.hide()
	_auto_ui = false
	_auto_sig = ""
	_stop.hide()
	_auto_phase.show()
	_auto_turn.show()
	_auto.show()
	if not _host._staff_dock_available():
		close()
		return
	_show_briefing()


func _start_auto(kind: String) -> void:
	if _host == null or not card.visible or bool(_host.get("_staff_auto_running")):
		return
	if not _host._start_staff_auto(kind):
		_note.text = "当前无法开始托管。"
		_note.show()
		_place()
		return
	_checkpoint = []
	_enter_auto_ui()


func _pause_goal() -> void:
	if not _auto_ui or not _host._staff_auto_running or _host._staff_waiting_enemy:
		return
	var current: Goal = _host._staff_goal
	if current==null or current.mission==null or current.side!=_host.state.active_side:
		return
	_stop_auto()
	if not card.visible or not _current():
		return
	_paused = current
	input.clear()
	input.placeholder_text = "如「16装改往塔甘罗格，其他照旧」" if current.mission.spec.has("axes") else "如「主力继续，留一部护路」"
	_sync_draft_label()
	_write_order()
	_say("司令，已暂停"+current.title+"。续令沿用原期限，重新批准后执行。关闭窗口将放弃续令。")


func _stop_auto() -> void:
	_amend.hide()
	_paused = null
	if _host == null:
		return
	_host._stop_staff_auto()
	_auto_ui = false
	_auto_sig = ""
	_stop.hide()
	_auto_phase.show()
	_auto_turn.show()
	_auto.show()
	if not _host._staff_dock_available():
		close()
		return
	_show_briefing()


func close() -> void:
	_end_question()
	_finish_review()
	_paused = null
	_amend.hide()
	_cancel()
	_clear_route()
	_speech.stop()
	portrait.set_speaking(false)
	input.release_focus()
	card.hide()
	_comparison.clear()
	_plans.clear()
	_command = ""
	input.clear()
	_moves.text = ""
	_checkpoint = []
	_auto_ui = false
	_auto_sig = ""
	_stop.hide()
	_auto_phase.show()
	_auto_turn.show()
	_auto.show()
	_formation_row.hide()
	_form_status.hide()
	_place()
	if _host != null and _host.has_method("_kick_formation_ai"):
		_host._kick_formation_ai()


func _clear_plan() -> void:
	_sync_limit()
	_situation.show()
	_support_button.hide()
	_support = {}
	_clear_route()
	_cancel_mission.visible = missions.has(_host.state.active_side) or (_campaign_available() and _host.campaign.has_commands())
	_cancel_mission.text = "撤令"
	_side.text = _host.state.side_name(_host.state.active_side)
	_plans = []
	_index = 0
	_moves.hide()
	_note.hide()
	_status.hide()
	_review.hide()
	_actions.hide()
	_quick.show()
	_compose.show()
	_auto.show()
	_auto_phase.show()
	_auto_turn.show()
	_stop.hide()
	_sync_formation_panel()


func _changed(_text: String) -> void:
	_sync_draft_label()
	if _plans.is_empty():
		return
	_clear_plan()
	_say("命令已变更，等您确认新的意图后我再拟案。")
	_place()


func _current() -> bool:
	return card.visible and _host._staff_dock_available() and (_host._can_draft_march() or _campaign_available() or _host._can_start_staff_goal()) \
		and _checkpoint == _state_checkpoint()


func _campaign_available() -> bool:
	var s: GameState = _host.state
	return s.profile.work_id == "it-never-snows" and s.active_side == "allied" and not s.setup_active and _host._formation_ai_available()


func accept_mission(job: Dictionary) -> void:
	var s: GameState = _host.state
	job.last = [s.turn,s.phase]
	missions[job.side] = job
	_receipts.erase(job.side)
	update_mission()


func update_mission() -> void:
	var s: GameState = _host.state
	if not missions.has(s.active_side):
		return
	var job: Dictionary = missions[s.active_side]
	if job.get("expires",-1) >= 0 and s.turn > job.expires:
		_receipts[s.active_side] = "司令，%s 的命令已到期，后续行动请指示。" % Objective.title(job)
		missions.erase(s.active_side)
	elif Objective.pending(s,job).is_empty() or not job.ids.any(func(u):return s.is_on_map(u)):
		_receipts[s.active_side] = Objective.report(s,job)
		missions.erase(s.active_side)


func can_continue() -> bool:
	var s: GameState = _host.state
	return missions.has(s.active_side) and Orders.can_march(s) and missions[s.active_side].last != [s.turn,s.phase] \
		and not _host._selected_move_unfinished()


func continue_mission() -> bool:
	if not can_continue():
		return false
	var s: GameState = _host.state
	var job: Dictionary = missions[s.active_side]
	job.last = [s.turn,s.phase]
	var proposal := _desk.mission_plan(s,job)
	if proposal.plans.is_empty():
		_host._toast(proposal.reply)
		return false
	var result := Orders.execute(s,proposal.plans[0])
	if result.done > 0:
		_host.board.focus_hex(result.focus)
		_host._toast("%s · %d 支部队已行军" % [Objective.title(job),result.done])
	return result.done > 0


func _revoke() -> void:
	if _cancel_mission.text != "确认撤令":
		_cancel_mission.text = "确认撤令"
		_say("撤回本方全部任务和预约命令？")
		return
	missions.erase(_host.state.active_side)
	if _campaign_available():
		_host.campaign.clear()
		_host._sync_commands()
	_show_briefing()
	_say("司令，原令已撤回。")


func _shortcut(text: String) -> void:
	input.text = text
	_sync_draft_label()
	_draft()


func _sync_draft_label() -> void:
	if _draft_button == null:
		return
	_draft_button.text = "推荐方案" if input.text.strip_edges() == "" else "拟案"


func _brief() -> void:
	if _host._may_ask_model():
		close()
		_host._open_consultation()
	else:
		_shortcut("汇报军情")


func recommend_for(event: Dictionary) -> void:
	if not _host._can_draft_march():
		_host._toast("请先完成当前移动或待处理的判定")
		return
	_show_briefing()
	_command = "优先处理这项军情"
	input.text = _command
	_plans = _host._staff_orders.propose(_host.state, event)
	if _plans.is_empty():
		_say("司令，暂无可用于北撤、接防或护路的部队。")
		return
	_show_plan()
	if not _plans[0].priority:
		_note.text = "暂时没有直接对应的调动，请核对备选方案。"


func _followup(review: bool) -> bool:
	var choose := RegEx.create_from_string("^(?:按|选择|选)?第?([一二12])(?:方)?案(?:执行|办理)?[。！]?$").search(_command)
	if choose!=null:
		var i := 0 if choose.get_string(1) in ["一","1"] else 1
		if i>=_comparison.size():
			_say("请先比较方案，再选择对应的编号。")
			return true
		_plans = _comparison.duplicate()
		_index = i
		_show_plan("司令，已选定该案，请核对后批准。")
		return true
	_comparison.clear()
	if RegEx.create_from_string("^(大肥鱼[，, ]*)?(现在|目前)?(战况怎么样|战况如何|汇报战况|汇报进展|各部情况)[？?。]?$").search(_command):
		_show_briefing()
		if not _host.campaign.orders.is_empty():
			_say("司令，各部进展如下。要比较下一步部署，可点名询问，例如「请研判三十军是否应继续急进」。")
			for fid in _host.campaign.orders:
				var op: Dictionary = _host.campaign.orders[fid].back()
				var f: Dictionary = Campaign.facts({"directives":{fid:op}},_host.state)[0].field
				_moves.text += "\n%s　在场%d支，断补%d支，后续预定增援%d支" % [Campaign.NAMES[fid],f.present,f.oos,Campaign._arriving(_host.state,fid)]
		return true
	var plans: Array = _host.campaign.followup(_host.state,_command)
	if plans.is_empty():
		return false
	if plans[0].has("error"):
		_say(plans[0].error)
		_place()
		return true
	if plans[0].has("post_base") and plans[0].post_base.is_empty() and _host._formation_ai_assigned("allied",plans[0].directives.keys()[0]):
		_say("该编制已整建制托管。请先收回指挥，再单独派出阻援分队。")
		return true
	_plans = plans
	if plans[0].has("cancel_pending"):
		_show_plan("司令，请确认撤销下列预约。当前任务将继续执行。")
		return true
	_comparison = plans.duplicate()
	_show_plan()
	if review and not plans[0].has("post_base"):
		_preview()
	return true


func _interpret() -> void:
	if not _current() or _busy or _review.visible:
		return
	var raw := input.text.strip_edges()
	if raw == "" or "sk-" in raw.to_lower():
		_say("请写明作战意图，勿填写密钥。")
		return
	_clear_plan()
	_command = raw
	var priority:=Courses.Strategy.extract(raw)
	if priority.has("error"):
		_say(priority.error)
		return
	var field:=Intent.field_order(priority.get("text",raw),_paused)
	if field.has("error"):
		_say(field.error)
		return
	if field.is_empty() and _campaign_available() and _paused==null and _followup(true):
		return
	var changed:=Intent.amend_axes(_host.state,raw,_paused)
	if not changed.is_empty():
		if changed.has("error"):_say(changed.error)
		elif not _host._can_start_staff_goal():_say("请先完成当前操作，再批准续令。")
		else:
			_plans=[changed]
			_show_plan("司令，已在本机核对续令。请确认各部任务。")
		return
	if not field.is_empty() and _host._can_start_staff_goal():
		_plans = [{"interpret":true,"previous":Intent.summary(_paused),"moves":[]}]
	elif Goal.Mission.Axes.handles(_host.state,raw) and _host._can_start_staff_goal():
		if raw.length()>480:
			_say("请将各部任务合并在 480 字以内。")
			return
		_plans=[{"interpret":true,"axes":true,"moves":[]}]
	elif _campaign_available() and (_host.campaign.has_commands() or not Campaign._sources(raw).is_empty()):
		_plans = [{"interpret":true,"moves":[]}]
	elif _host._can_start_staff_goal():
		_plans = [{"interpret":true,"previous":Intent.summary(_paused),"moves":[]}]
	else:
		_say("请先处理原任务，再为全军拟令。")
		return
	_preview()


func _draft() -> void:
	if not _current() or _busy or _review.visible:
		return
	_sync_draft_label()
	_clear_plan()
	_command = input.text.strip_edges()
	if _command in ["战场态势","态势","汇报战场态势","分析战场态势"]:
		_show_situation()
		return
	if _command == "":
		_command = "请拟案"
	if _campaign_available() and _paused==null and Intent.field_order(_command,_paused).is_empty() and not Goal.Mission.Axes.handles(_host.state,_command):
		if _followup(false):
			return
		var directive: Dictionary = _host.campaign.parse(_host.state,_command)
		if directive.has("error"):
			_say(directive.error)
			_place()
			return
		if directive.has("directives"):
			_plans = [directive]
			_show_plan()
			return
	var goal := Intent.local(_host.state,_command,_paused)
	if goal.is_empty():
		goal = Goal.draft(_host.state,_command)
	if not goal.is_empty():
		if goal.has("error"):
			_say(goal.error)
		elif not _host._can_start_staff_goal():
			_say("请先完成当前操作或撤销原任务，再授权全军执行。")
		else:
			_present_goal(goal)
		return
	if Campaign.has_timing(_command):
		_say("预约请在 INS 盟军参谋处写明编制和目标，例如「下回合三十军向埃因霍温推进」。")
		return
	if not _host._can_draft_march():
		_say("请点明受令编制和目标，或在可以行军时再下达调动命令。")
		return
	if _command.length() > 160:
		_say("请将单项行军命令缩短至 160 字以内。")
		return
	var data := _desk.draft(_host.state, _host.selected_unit, _command)
	_plans = data.plans
	if _plans.is_empty():
		_say(data.reply)
		_place()
	else:
		_show_plan()


func _present_goal(plan: Dictionary) -> void:
	_plans=[plan]
	_index=0
	_show_plan()
	if Courses.Strategy.extract(_command).has("priority") and plan.intent.has("priority") and Courses.available(_host.state,plan):
		_preview()


func _show_plan(brief := "") -> void:
	var plan: Dictionary = _plans[_index]
	_review_button.text = "研判"
	_review_button.tooltip_text = "预览发给 DeepSeek 的内容"
	_review_button.visible = not plan.has("cancel_pending") and not plan.has("post_base")
	var lines := PackedStringArray()
	for m in plan.moves:
		lines.append(str(m.line))
	_moves.text = "\n".join(lines)
	_moves.show()
	_note.text = "批准后按上列路线行军，到达即停止。"
	_confirm.text = "批准任务" if plan.has("mission") else "批准执行"
	_confirm.visible = not plan.has("goal")
	_goal_button.visible = Goal.supports(plan) and _host._can_start_staff_goal()
	_first.visible = not plan.has("mission") and plan.moves.size() > 1
	_locate_button.visible = not plan.has("directives") or plan.has("post_base")
	if plan.has("directives"):
		_moves.text = Campaign.describe(plan)
		if plan.get("interpreted",false):
			_moves.text = "原令　" + _command + "\n拟令　" + _moves.text
		_confirm.text = "同意改派并指挥" if plan.get("correction","") != "" else "批准并指挥"
		_note.text = "批准后代管行军和交战。空降、工程与换阶段由您决定。"
		if plan.directives.values().any(func(o):return o.get("deferred",false)):
			_confirm.text = "批准预约" if plan.directives.values().all(func(o):return o.get("deferred",false)) else "批准全部命令"
			if plan.get("correction","")!="":
				_confirm.text = "同意改派并批准"
			_note.text = "预约生效前沿用原令。临时任务结束后恢复仍有效的原令。换阶段由您决定。"
		if brief == "":
			brief = "司令，请核对各部任务。各部将优先执行列在首位的任务。"
	if plan.has("base_order"):
		_moves.text += "\n"+plan.summary
		_confirm.text = "批准调整"
		_note.text = "只调整当前命令，保留原目标和期限。"
		if brief=="" or brief.begins_with("司令，请核对各部任务"):
			brief = "司令，原定目标不变。"+("可点下一案比较部署。" if _plans.size()>1 else "请核对调整。")
	if plan.has("post_base"):
		_confirm.text = "批准阻援"
		_note.text = "仅派出所列分队，守至本次行动结束。绕行估算只考虑道路，敌军仍可离路机动。"
		brief = "司令，建议在敌军可能的增援路线上设防。"+("可切换下一案比较阵位。" if _plans.size()>1 else "")
	if plan.has("cancel_pending"):
		_confirm.text = "确认撤销预约"
		_note.text = "仅取消这支部队的预约，保留当前任务。"
	if plan.has("mission"):
		var deadline := "到达为止" if plan.mission.get("expires",-1)<0 else "最迟第%d回合" % plan.mission.expires
		_note.text = ("替换当前任务，" if missions.has(plan.side) else "批准后") + "自动行军，%s，接敌请示。" % deadline
		if brief == "":
			var job: Dictionary = plan.mission
			var purpose := "夺取 %s 的 %d 处要点" % [job.name,job.points.size()] if job.verb == "夺取" else Objective.title(job)
			brief = "司令，建议由下列部队负责%s，先向 %s 推进。" % [purpose, Desk.place(_host.state, plan.moves[0].focus)]
			if plan.moves.any(func(m):return m.caution):
				brief += "前方有敌军，请安排掩护。"
	_note.show()
	if _goal_button.visible:
		var scope := "全军自动行军、交战和换阶段。"
		scope += "到期即停。" if plan.get("timing","")!="" else ("敌方行动后续行。" if _host._is_pve() else "换方即停。")
		if plan.has("goal"):
			_review_button.visible = Courses.available(_host.state,plan)
			if plan.has("course"):
				_review_button.visible = _plans.size()>1
				_review_button.text = "AI 选案"
			else:
				_review_button.text = "比较部署"
				_review_button.tooltip_text = "本地核对先头部队的路线、堆叠、补给和接敌条件，不会下令"
			_moves.text = Goal.Mission.describe(plan)
			if plan.get("interpreted",false):
				_moves.text = "原令　"+_command+"\n拟令　"+_moves.text
			if plan.has("amended"):
				_moves.text = "仅调整指定方向，其余任务和期限不变\n"+_moves.text
			if plan.has("resume"):
				_moves.text = "续行原目标，期限不变\n"+_moves.text
			_locate_button.visible = not plan.goal.points.is_empty()
			var limit := "达成即停，连续两次无进展请示"
			if plan.phase_only:
				limit = "限当前阶段"
			elif plan.expires>=0:
				limit = "限本次己方行动" if plan.expires==plan.turn else "限%d次己方行动，含当前行动"%(plan.expires-plan.turn+1)
			if plan.intent.has("axes"):
				scope="仅调动列出的部队，自动换阶段。"
			_note.text = scope+"\n"+limit
			if plan.has("course"):
				_moves.text = Courses.describe(_host.state,plan.course)+"\n原任务　"+_moves.text
				if plan.course.has("recommendation"):
					_moves.text="本地推荐　"+plan.course.recommendation+"\n"+_moves.text
					if brief=="":brief="司令，"+plan.course.recommendation+"请核对后批准。"
				if brief=="":
					brief = "司令，只有这一案通过核对。请确认部署。" if _plans.size()==1 else "司令，可切换方案并定位路线。批准后先按本案展开，随后继续原任务。"
			else:
				brief = "司令，请核对各部分工和期限。" if plan.intent.has("axes") else "司令，请核对全军任务和行动期限。"
		else:
			_note.text = "批准并指挥仅代管受令编制。按目标执行将授权"+scope
	_side.text = plan.title if _plans.size() == 1 else "%s  ·  %d / %d" % [plan.title, _index + 1, _plans.size()]
	_quick.hide()
	_review.hide()
	_compose.show()
	_auto.hide()
	_actions.show()
	_next.visible = _plans.size() > 1
	_formation_row.hide()
	_form_status.hide()
	_route_index = 0
	_locate_button.text = "定位阵位" if plan.has("post_base") else ("定位首支" if plan.moves.size() > 1 else "定位")
	if plan.has("course"):
		_locate_button.text = "路线"
	elif plan.get("intent",{}).has("axes"):
		_locate_button.text="定位任务"
	_status.hide()
	_say(brief if brief != "" else Staff.reply(Desk.fact(plan, _host.state)))
	_place()


func _cycle() -> void:
	if not _current() or _plans.is_empty() or _review.visible:
		return
	_clear_route()
	_index = (_index + 1) % _plans.size()
	_show_plan()


func _clear_route() -> void:
	if _preview_hex != "" and _host.board.victory_focus == _preview_hex:
		_host._clear_victory_focus()
	_preview_hex = ""


func _locate() -> void:
	if not _current() or _plans.is_empty() or _review.visible:
		return
	var moves: Array = _plans[_index].moves
	if _plans[_index].has("course"):
		var rows: Array = _plans[_index].course.rows
		var m: Dictionary = rows[_route_index%rows.size()]
		_route_index += 1
		_preview_hex = m.to
		_host.board.focus_hex(m.to)
		_host.board.victory_focus = m.to
		_host.board.victory_route = m.path.duplicate()
		_host.board.queue_redraw()
		return
	if _plans[_index].get("intent",{}).has("axes"):
		var axes: Array=_plans[_index].intent.axes
		var locations:=[]
		for branch in axes:
			locations.append(branch.points[0])
			if branch.has("follow"):locations.append(branch.follow.points[0])
		_focus_location(locations[_route_index%locations.size()])
		_route_index+=1
		_locate_button.text="定位任务%d"%(_route_index%locations.size()+1)
		return
	if _plans[_index].has("goal"):
		var points: Array = _plans[_index].goal.points.duplicate()
		var spec: Dictionary=_plans[_index].get("intent",{})
		if spec.has("push"):points.append(spec.push.from)
		if spec.has("post"):points.append(spec.post.hex)
		if spec.has("wing"):points.append(spec.wing.edge)
		if points.is_empty():
			return
		_focus_location(points[_route_index%points.size()])
		_route_index += 1
		return
	if moves.is_empty():
		return
	var move: Dictionary = moves[_route_index]
	if moves.size() > 1:
		_route_index = (_route_index + 1) % moves.size()
		_locate_button.text = "定位第%d支" % (_route_index + 1)
	_preview_hex = move.focus
	_host.board.focus_hex(move.focus)
	_host.board.victory_focus = move.focus
	_host.board.victory_route = move.path.duplicate()
	_host.board.queue_redraw()


func _approve_goal() -> void:
	if not permits(2) or not _current() or _plans.is_empty() or _busy or _review.visible or not _goal_button.visible:
		return
	if not _host._start_staff_auto("goal",_plans[_index]):
		_say("局面已经变化，请重新拟案。")
		return
	_receipts.erase(_host.state.active_side)
	_enter_auto_ui()


func _approve(first_only := false) -> void:
	if not permits(1) or not _current() or _plans.is_empty() or _busy or _review.visible:
		return
	var plan: Dictionary = _plans[_index]
	if plan.has("interpret") or plan.has("goal"):
		return
	if plan.has("directives"):
		if not _campaign_available() or not _host.campaign.install(_host.state,plan):
			_say("原令或战况已经变化，请重新拟案。")
			return
		_host._sync_commands()
		close()
		if plan.has("cancel_pending"):
			_host._toast("已撤销预约，当前任务不变")
		elif plan.directives.values().any(func(o):return o.get("deferred",false)):
			_host._toast("已登记预约，打开参谋可查看或撤令")
		else:
			_host._toast("命令已下达，打开参谋可查看进展或撤令")
		return
	close()
	_host._execute_staff_orders(plan, first_only)


func _facts() -> Array:
	if _plans[_index].has("course"):
		return _plans.map(func(p):return p.course.facts.duplicate())
	if _plans[_index].has("interpret"):
		if _plans[_index].has("axes"):
			return [{"kind":"axes"}]
		if _plans[_index].has("previous"):
			return [{"kind":"objective","previous":_plans[_index].previous}]
		return [{"kind":"interpret"}]
	if _plans[_index].has("directives"):
		return Campaign.facts(_plans[_index],_host.state)
	return _plans.map(func(p):return Desk.fact(p, _host.state))


func _preview() -> void:
	if not _current() or _plans.is_empty() or _review.visible:
		return
	_clear_route()
	input.release_focus()
	var lines := PackedStringArray()
	if _busy:
		return
	if _plans[_index].has("goal") and not _plans[_index].has("course"):
		var courses := Courses.new()
		var draft: Dictionary = _plans[_index]
		_busy = true
		_compare_id+=1
		var ticket := _compare_id
		_say("司令，正在核对路线与补给，推演接战和敌军反应。")
		var work := {}
		while true:
			await get_tree().process_frame
			if ticket!=_compare_id:
				return
			if not _busy or not _current() or _plans.is_empty() or not is_same(_plans[_index],draft):
				_busy = false
				return
			if work.is_empty():
				work = courses.begin(_host.state,draft)
			if courses.advance(work):
				break
		var options: Array = work.get("results",[])
		_busy = false
		if options.is_empty():
			_say(courses.message+"仍可按原目标执行。")
			_place()
			return
		_plans = options
		_index = 0
		_show_plan()
		return
	if _plans[_index].has("course"):
		if _plans.size()<2:
			return
		for i in _plans.size():
			lines.append("%d. %s"%[i+1,Courses.summary(_plans[i].course)])
	elif _plans[_index].has("interpret"):
		if _plans[_index].get("previous","")!="":
			lines.append("暂停原令　"+_plans[_index].previous)
		lines.append("模型只拟案，核对批准前不调动部队。")
	elif _plans[_index].has("directives"):
		lines.append(Campaign.describe(_plans[_index]))
		if _plans[_index].has("base_order"):
			var old: Dictionary = _plans[_index].base_order
			lines.append("原令　"+Campaign.describe({"directives":{old.fid:old}}))
			for option in _plans:
				lines.append(option.title+"　"+option.summary)
		for e in _facts():
			var f: Dictionary = e.field
			if e.has("review"):
				lines.append("当面已标记敌阵%d处，己方减损%d支，未参战可攻兵力合计%s，下一批预定增援%d支" % [e.review.contacts,e.review.damaged,str(e.review.attack),e.review.incoming])
			var distances := []
			for i in e.tasks.size():
				var task: Dictionary = _plans[_index].directives[e.formation].tasks[i]
				if f.distance[i]>=0:
					distances.append("%s约%d格" % [task.label,f.distance[i]])
			var road: String = {"na":"","open":"，先头通补","clear":"，需清障","screen":"，可派兵监视","unknown":"，通路待查"}[f.road]
			lines.append("%s 在场%d支，断补%d支%s　%s" % [Campaign.NAMES[e.formation],f.present,f.oos,road,"、".join(distances)])
	else:
		for e in _facts():
			var at_text := str(e.get("at_label", Desk.place(_host.state, str(e.get("at", "")))))
			var dest_text := str(e.get("destination_label", Desk.place(_host.state, str(e.get("destination", "")))))
			lines.append("%d. %s（%d 支） %s → %s%s" % [lines.size() + 1, Desk.TITLES[e.aim], e.count, at_text, dest_text, "，邻敌" if e.caution else ""])
	_say("请核对发给 DeepSeek 的行军意图与备选方向。")
	_moves.text = "意图　" + _command + "\n" + "\n".join(lines)
	_note.hide()
	_actions.hide()
	_compose.hide()
	_auto.hide()
	_formation_row.hide()
	_form_status.hide()
	_review.show()
	_cancel_mission.hide()
	_status.hide()
	if _key != null:
		_key.visible = not _host._staff_client.has_key()
		_forget.visible = _host._staff_client.has_session_key()
	_disclosure.text = "仅发送意图、军情摘要和本局此前研判摘要，消耗%s。请勿填写个人信息。" % ("站点额度" if _key == null else "您的账户额度")
	if _plans[_index].has("course"):
		_say("司令，请核对各案摘要。模型只推荐编号，选定后仍需批准。")
		_disclosure.text = "发送本次指示和各案的兵力、距离、接敌、补给、牵制效果与战斗推演摘要。消耗%s。" % ("站点额度" if _key == null else "您的账户额度")
	elif _plans[_index].has("interpret"):
		var content := "本次分进原令" if _plans[_index].has("axes") else "原令和本局此前研判摘要"
		if _plans[_index].has("previous"):
			content = "当前指示" if _plans[_index].previous=="" else "当前指示及暂停原令摘要"
		_disclosure.text = "发送%s给 DeepSeek，消耗%s。请勿填写个人信息。" % [content,"站点额度" if _key == null else "您的账户额度"]
		_say("司令，请核对拟令内容和发送范围。")
	elif _plans[_index].has("directives"):
		_disclosure.text = "发送原令、编制任务与期限、在场与断补数量、目标状态和直线距离、道路判断及此前研判摘要。消耗%s。" % ("站点额度" if _key == null else "您的账户额度")
	_place()


func _clear_key() -> void:
	_host._staff_client.clear_key()
	_forget.hide()
	_key.clear()
	_key.visible = not _host._staff_client.has_key()
	_status.text = "本局输入的密钥已清除。"
	_status.show()
	_place()


func _cancel() -> void:
	_compare_id+=1
	_busy = false
	if _http != null:
		_http.cancel_request()
		_http.queue_free()
		_http = null
	if _key != null:
		_key.clear()
	_send.disabled = false


func _back() -> void:
	_cancel()
	if not _current() or _plans.is_empty():
		close()
		return
	if _plans[_index].has("interpret"):
		_clear_plan()
		_say("原令已保留，可修改后重新拟案。")
		_place()
		return
	_show_plan()


func _request() -> void:
	if _busy or not _current() or not _review.visible:
		return
	_http = HTTPRequest.new()
	add_child(_http)
	_http.request_completed.connect(_complete.bind(_http))
	_host._sync_staff_context()
	var error: String = _host._staff_client.send(_http, _key.text if _key != null else "", _command, _facts())
	if _key != null:
		_key.clear()
		_forget.visible = _host._staff_client.has_session_key()
		_key.visible = not _host._staff_client.has_key()
	_status.show()
	_place()
	if error != "":
		_status.text = error
		_cancel()
		return
	_busy = true
	_send.disabled = true
	_status.text = "参谋正在研判，您可以返回本地方案。"


func _local_split_preview() -> bool:
	if not _host._can_start_staff_goal():return false
	var draft:={}
	if _plans[_index].has("axes"):
		draft=Goal.Mission.split_order(_host.state,_command)
	elif _plans[_index].get("previous") == Intent.summary(_paused) and Intent.field_order(_command,_paused).has("tasks"):
		draft=Intent.local(_host.state,_command,_paused)
	if not draft.has("goal"):
		return false
	_plans=[draft]
	_index=0
	_show_plan()
	_say("司令，模型未能完整核对原令。以下为本地拟案，请核对各部任务。")
	return true


func _complete(result: int, status: int, _headers: PackedStringArray, body: PackedByteArray, source: HTTPRequest) -> void:
	if not _busy or source != _http:
		return
	_cancel()
	if not _current():
		close()
		return
	var reply: Dictionary = _host._staff_client.receive(result, status, body, _facts())
	if reply.has("error"):
		if status == 401 and _key != null:
			_host._staff_client.clear_key()
			_forget.hide()
			_key.show()
		if status!=401 and _local_split_preview():
			return
		_status.text = reply.error
		return
	if _plans[_index].has("axes"):
		if not reply.has("axes") or not _host._can_start_staff_goal():
			_status.text="当前无法批准分进任务，请重新核对。"
			return
		var axes_plan:=Goal.Mission.split_order(_host.state,_command,reply.axes)
		if axes_plan.has("error"):
			if _local_split_preview():
				return
			_status.text=axes_plan.error
			_status.show()
			_place()
			return
		axes_plan.interpreted=true
		_plans=[axes_plan]
		_index=0
		_show_plan()
		return
	if _plans[_index].has("previous"):
		if not reply.has("objective") or _plans[_index].previous!=Intent.summary(_paused) or not _host._can_start_staff_goal():
			_status.text = "拟令与当前授权不符，请重新拟案。"
			return
		var plan := Intent.compile_order(_host.state,_command,reply.objective,_paused)
		if not plan.has("goal"):
			if _local_split_preview():return
			_status.text = plan.get("error",Intent.CHECK)
			_status.show()
			_place()
			return
		plan.interpreted = true
		_present_goal(plan)
		return
	if reply.has("drafts"):
		var options: Array = _host.campaign.model_plans(_host.state,_command,reply.drafts)
		if options.is_empty():
			_status.text = "拟令未通过编制、目标或期限核对，请返回检查原令。"
			_status.show()
			_place()
			return
		_plans = options
		_index = 0
		_show_plan("司令，请核对原令与各部任务，选定后再批准。")
		return
	if reply.has("orders") and _plans[_index].has("base_order"):
		var style: String = reply.orders[0].posture
		var selected := _plans.find_custom(func(p):return p.directives.values()[0].posture==style)
		if selected<0:
			_status.text = "建议超出备选范围，请自行选择。"
			_status.show()
			return
		_index = selected
	elif reply.has("orders"):
		for item in reply.orders:
			var order: Dictionary = _plans[_index].directives[item.formation]
			order.first = Campaign.priority_index(order,int(item.first) - 1)
			order.posture = "hold" if order.tasks.any(func(t):return t.code=="stand") else item.posture
	if not reply.has("orders"):
		_index = reply.index
	_show_plan(reply.brief)
	_status.text = "DeepSeek 已选案" + (" · 使用本地简报" if reply.fallback else "")
	if _plans[0].get("course",{}).has("recommendation") and _index!=0:
		_status.text="DeepSeek 建议本案，本地首选"+Courses.TITLES[_plans[0].course.style]+"。可切换核对。"
	if reply.has("orders"):
		_status.text = ("DeepSeek 已推荐方案，请核对后批准。" if _plans[_index].has("base_order") else "DeepSeek 已排序，请核对后批准。") + (" · 本地简报" if reply.fallback else "")
	_status.show()
	_place()
