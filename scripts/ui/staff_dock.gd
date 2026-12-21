extends Control

const Portrait = preload("res://scripts/ui/staff_portrait.gd")
const Desk = preload("res://scripts/ai/ai_command_desk.gd")
const Staff = preload("res://scripts/ai/ai_staff.gd")
const Orders = preload("res://scripts/ai/ai_staff_orders.gd")
const INK := Color("#201c17")
const GOLD := Color("#ebc983")
const PAPER := Color("#fff1d5")
const MUTED := Color("#c7b498")
const MINT := Color("#b4e1c1")
var portrait := Portrait.new()
var card := PanelContainer.new()
var input := LineEdit.new()
var response := Label.new()
var _host
var _desk := Desk.new()
var _side := Label.new()
var _body := VBoxContainer.new()
var _scroll := ScrollContainer.new()
var _moves := Label.new()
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
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	card.mouse_force_pass_scroll_events = false
	var bg := _box(INK, Color("#ac8750"), 9)
	bg.set_content_margin_all(10)
	bg.shadow_color = Color("#00000066")
	bg.shadow_size = 5
	bg.shadow_offset = Vector2(0, 2)
	card.add_theme_stylebox_override("panel", bg)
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
	_text(_body, response, PAPER, 12)
	_text(_body, _moves, GOLD, 11)
	_text(_body, _note, MUTED, 10)
	col.add_child(_quick)
	_button(_quick, "军情", _shortcut.bind("汇报军情"))
	_button(_quick, "推荐方案", _shortcut.bind("请拟案"))
	_button(_quick, "向前推进", _shortcut.bind("推进"))
	_button(_quick, "接防", _shortcut.bind("接防"))
	_withdraw = _button(_quick, "北撤", _shortcut.bind("优先北撤"))
	col.add_child(_actions)
	_next = _button(_actions, "下一案", _cycle)
	_locate_button = _button(_actions, "定位", _locate)
	_button(_actions, "DeepSeek 研判", _preview)
	_confirm = _button(_actions, "批准执行", _approve, true)
	_confirm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_actions.hide()
	col.add_child(_compose)
	_field(_compose, input, "输入命令，例如「向前推进」")
	input.max_length = 160
	input.text_submitted.connect(func(_str): _draft())
	input.text_changed.connect(_changed)
	var send := _button(_compose, "拟案", _draft, true)
	send.custom_minimum_size.x = 50
	send.tooltip_text = "本地拟案，等待您批准"
	col.add_child(_auto)
	_auto_phase = _button(_auto, "托管阶段", _start_auto.bind("phase"))
	_auto_phase.tooltip_text = "由参谋代管当前阶段"
	_auto_turn = _button(_auto, "托管回合", _start_auto.bind("turn"))
	_auto_turn.tooltip_text = "由参谋代管当前行动方剩余阶段，直到换手"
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
			var n := (item.get("unit_ids", []) as Array).size()
			_form_pick.add_item("%s（%d）" % [str(item.get("label", fid)), n])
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
	if _host == null or _form_ids.is_empty():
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
			height = 190
		elif not _plans.is_empty():
			height = 211 + 18 * _plans[_index].moves.size()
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
	queue_redraw()


func _draw() -> void:
	if not card.visible:
		return
	var tip := card.position + Vector2(card.size.x, card.size.y - 39)
	draw_colored_polygon(PackedVector2Array([tip + Vector2(-1,-7),tip + Vector2(10,2),tip + Vector2(-1,6)]), INK)
	draw_polyline(PackedVector2Array([tip + Vector2(0,-7),tip + Vector2(10,2),tip + Vector2(0,6)]), Color("#ac8750"), 1.0, true)


func _state_checkpoint() -> Array:
	var s: GameState = _host.state
	return [s.state_revision, s.turn, s.phase, s.active_side]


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


func _say(line: String) -> void:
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


func _show_briefing() -> void:
	if _host == null or _host.state == null:
		return
	card.show()
	var s: GameState = _host.state
	_checkpoint = _state_checkpoint()
	_withdraw.visible = Orders.available(s)
	_clear_plan()
	var march_ok: bool = _host._can_draft_march()
	_auto_ui = false
	_auto_sig = ""
	_auto.show()
	_auto_phase.show()
	_auto_turn.show()
	_stop.hide()
	_sync_formation_panel()
	_say(_desk.report(s, _host.selected_unit))
	_note.text = "" if march_ok else "各阶段可查看建议；点「托管阶段」或「托管回合」由我代管。"
	_note.visible = _note.text != ""
	_quick.visible = march_ok
	_compose.visible = march_ok
	_place()
	if _compose.visible and not DisplayServer.is_touchscreen_available():
		input.grab_focus()


func _enter_auto_ui() -> void:
	_auto_ui = true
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
	var what := "本阶段" if mode == "phase" else "本回合"
	_side.text = "%s · 参谋托管" % s.side_name(s.active_side)
	_note.text = "正在代管%s：%s" % [what, s.phase_name()]
	_note.show()
	_auto_sig = "%d/%s/%d" % [int(s.turn), str(s.active_side), int(s.phase)]
	_place()


func _leave_auto_ui() -> void:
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


func _stop_auto() -> void:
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
	_cancel()
	_clear_route()
	_speech.stop()
	portrait.set_speaking(false)
	input.release_focus()
	card.hide()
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
	_clear_route()
	_side.text = _host.state.side_name(_host.state.active_side) + "  ·  本地研判"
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
	if _plans.is_empty():
		return
	_clear_plan()
	_say("命令已变更，等您确认新的意图后我再拟案。")
	_place()


func _current() -> bool:
	return card.visible and _host._staff_dock_available() and _host._can_draft_march() \
		and _checkpoint == _state_checkpoint()


func _shortcut(text: String) -> void:
	input.text = text
	_draft()


func _draft() -> void:
	if not _current() or _busy or _review.visible:
		return
	_clear_plan()
	_command = input.text.strip_edges()
	if _command == "":
		_command = "请拟案"
	var data := _desk.draft(_host.state, _host.selected_unit, _command)
	_plans = data.plans
	if _plans.is_empty():
		_say(data.reply)
		_place()
	else:
		_show_plan()


func _show_plan(brief := "") -> void:
	var plan: Dictionary = _plans[_index]
	var lines := PackedStringArray()
	for m in plan.moves:
		lines.append(str(m.line))
	_moves.text = "\n".join(lines)
	_moves.show()
	_note.text = "批准后按上列路线行军，到达即停止。"
	_note.show()
	_side.text = "%s  ·  %d / %d" % [plan.title, _index + 1, _plans.size()]
	_quick.hide()
	_review.hide()
	_compose.show()
	_auto.show()
	_auto_phase.show()
	_auto_turn.show()
	_stop.hide()
	_actions.show()
	_next.visible = _plans.size() > 1
	_sync_formation_panel()
	_route_index = 0
	_locate_button.text = "定位首支" if plan.moves.size() > 1 else "定位"
	_status.hide()
	_say(brief if brief != "" else Staff.reply(Desk.fact(plan)))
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
	var move: Dictionary = moves[_route_index]
	if moves.size() > 1:
		_route_index = (_route_index + 1) % moves.size()
		_locate_button.text = "定位第%d支" % (_route_index + 1)
	_preview_hex = move.focus
	_host.board.focus_hex(move.focus)
	_host.board.victory_focus = move.focus
	_host.board.victory_route = move.path.duplicate()
	_host.board.queue_redraw()


func _approve() -> void:
	if not _current() or _plans.is_empty() or _busy or _review.visible:
		return
	var plan: Dictionary = _plans[_index]
	close()
	_host._execute_staff_orders(plan, false, true)


func _facts() -> Array:
	return _plans.map(func(p):return Desk.fact(p))


func _preview() -> void:
	if not _current() or _plans.is_empty() or _review.visible:
		return
	_clear_route()
	input.release_focus()
	var lines := PackedStringArray()
	for e in _facts():
		lines.append("%d. %s（%d 支） %s → %s%s" % [lines.size() + 1, Desk.TITLES[e.aim], e.count, e.at, e.destination, "，邻敌" if e.caution else ""])
	_say("请核对发给 DeepSeek 的行军意图与备选方向。")
	_moves.text = "意图　" + _command + "\n" + "\n".join(lines)
	_note.hide()
	_actions.hide()
	_compose.hide()
	_auto.hide()
	_formation_row.hide()
	_form_status.hide()
	_review.show()
	_status.hide()
	if _key != null:
		_key.visible = not _host._staff_client.has_key()
		_forget.visible = _host._staff_client.has_session_key()
	_disclosure.text = "仅发送意图与各案首支部队的行军摘要，消耗%s。请勿填写个人信息。" % ("站点额度" if _key == null else "您的账户额度")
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
	_show_plan()


func _request() -> void:
	if _busy or not _current() or not _review.visible:
		return
	_http = HTTPRequest.new()
	add_child(_http)
	_http.request_completed.connect(_complete.bind(_http))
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
		_status.text = reply.error
		return
	_index = reply.index
	_show_plan(reply.brief)
	_status.text = "DeepSeek 已选案" + (" · 使用本地简报" if reply.fallback else "")
	_status.show()
	_place()
