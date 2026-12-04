extends Control

## SCS: Rostov '41 — Android landscape shell.
## One board, one action panel, one message overlay. No mode tabs.

var state: GameState
var board: BoardView
var panel: ActionPanel

var top_status: Label
var title_label: Label
var dialog: PanelContainer
var dialog_title: Label
var dialog_body: RichTextLabel

var mode := "normal"
var selected_hex := ""
var selected_unit := ""

var _current_targets: Array = []


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg := ColorRect.new()
	bg.color = Color(0.055, 0.06, 0.065)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	_build_top_bar()
	_build_board()
	_build_panel()
	_build_dialog()

	state = GameState.new()
	if not state.load_all():
		_show_message("数据加载失败", "检查当前作品目录下的 JSON 是否完整。")
		return
	title_label.text = "SCS 1.8 / " + str(state.work.get("name", ""))

	var map_tex := _load_texture("res://assets/map/rostov.png", 4096)
	var counters := _load_counters()
	board.setup(state, map_tex, counters)
	panel.setup(state)
	board.hex_clicked.connect(_on_hex_clicked)
	panel.action_pressed.connect(_on_action)
	_select_hex("46.07")
	_refresh()


func _build_top_bar() -> void:
	var bar := PanelContainer.new()
	bar.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	bar.offset_bottom = 34
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.075, 0.08, 0.09)
	style.border_width_bottom = 1
	style.border_color = Color(0.2, 0.21, 0.23)
	bar.add_theme_stylebox_override("panel", style)
	add_child(bar)

	var h := HBoxContainer.new()
	h.offset_left = 10
	h.offset_right = -10
	h.offset_top = 4
	h.offset_bottom = -4
	h.add_theme_constant_override("separation", 12)
	bar.add_child(h)

	title_label = Label.new()
	title_label.text = "SCS 1.8"
	title_label.add_theme_font_size_override("font_size", 13)
	title_label.add_theme_color_override("font_color", Color(0.95, 0.86, 0.62))
	h.add_child(title_label)

	top_status = Label.new()
	top_status.add_theme_font_size_override("font_size", 11)
	top_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(top_status)

	var hint := Label.new()
	hint.text = "拖动 · 缩放"
	hint.add_theme_font_size_override("font_size", 9)
	hint.add_theme_color_override("font_color", Color(0.5, 0.52, 0.55))
	h.add_child(hint)


func _build_board() -> void:
	board = BoardView.new()
	board.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	board.offset_top = 34
	board.offset_right = -304
	add_child(board)


func _build_panel() -> void:
	panel = ActionPanel.new()
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.anchor_left = 1.0
	panel.anchor_right = 1.0
	panel.offset_left = -304
	panel.offset_right = 0
	panel.offset_top = 34
	panel.offset_bottom = 0
	add_child(panel)


func _build_dialog() -> void:
	dialog = PanelContainer.new()
	dialog.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	dialog.offset_left = -250
	dialog.offset_right = 250
	dialog.offset_top = -150
	dialog.offset_bottom = 150
	dialog.visible = false
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.1, 0.105, 0.115, 0.98)
	style.border_width_left = 1
	style.border_width_right = 1
	style.border_width_top = 1
	style.border_width_bottom = 1
	style.border_color = Color(0.45, 0.4, 0.28)
	style.corner_radius_top_left = 6
	style.corner_radius_top_right = 6
	style.corner_radius_bottom_left = 6
	style.corner_radius_bottom_right = 6
	style.content_margin_left = 14
	style.content_margin_right = 14
	style.content_margin_top = 12
	style.content_margin_bottom = 12
	dialog.add_theme_stylebox_override("panel", style)
	add_child(dialog)

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	dialog.add_child(v)

	dialog_title = Label.new()
	dialog_title.add_theme_font_size_override("font_size", 18)
	dialog_title.add_theme_color_override("font_color", Color(0.95, 0.86, 0.62))
	v.add_child(dialog_title)

	dialog_body = RichTextLabel.new()
	dialog_body.add_theme_font_size_override("normal_font_size", 13)
	dialog_body.fit_content = true
	dialog_body.custom_minimum_size = Vector2(0, 150)
	dialog_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(dialog_body)

	var ok := Button.new()
	ok.text = "确定"
	ok.custom_minimum_size = Vector2(0, 40)
	ok.add_theme_font_size_override("font_size", 15)
	ok.pressed.connect(func(): dialog.visible = false)
	v.add_child(ok)


func _load_texture(path: String, max_dim: int = 0) -> Texture2D:
	var tex = load(path)
	if tex is Texture2D:
		if max_dim <= 0:
			return tex
		var img: Image = tex.get_image()
		if img == null:
			return tex
		var longest := maxi(img.get_width(), img.get_height())
		if longest <= max_dim:
			return tex
		var ratio := float(max_dim) / float(longest)
		img.resize(maxi(1, int(img.get_width() * ratio)), maxi(1, int(img.get_height() * ratio)),
			Image.INTERPOLATE_LANCZOS)
		return ImageTexture.create_from_image(img)
	var abs_path := ProjectSettings.globalize_path(path)
	var img2 := Image.load_from_file(abs_path)
	if img2 != null:
		return ImageTexture.create_from_image(img2)
	push_error("Texture missing: " + path)
	return null


func _load_counters() -> Dictionary:
	var out := {}
	var dir := DirAccess.open("res://assets/counters")
	if dir == null:
		return out
	for f in dir.get_files():
		if not f.ends_with(".png"):
			continue
		var key := f.get_basename()
		var tex := _load_texture("res://assets/counters/" + f)
		if tex != null:
			out[key] = tex
	return out


func _on_hex_clicked(hx: String) -> void:
	if state == null or state.game_over:
		return
	if mode == "barrage" and _current_targets.has(hx):
		var d: Dictionary = state.resolve_barrage(selected_unit, hx)
		_show_result("炮击", d, "barrage")
		_end_mode()
		_refresh()
		return
	if mode == "air" and _current_targets.has(hx):
		var d2: Dictionary = state.resolve_air_strike(state.active_side, hx)
		_show_result("空袭", d2, "barrage")
		_end_mode()
		_refresh()
		return
	if mode == "overrun" and _current_targets.has(hx):
		var d3: Dictionary = state.resolve_overrun(selected_unit, hx)
		_show_result("突击", d3, "combat")
		_end_mode()
		_refresh()
		return
	if mode == "combat" and _current_targets.has(hx):
		var attackers: Array = state.attackers_for(hx, state.active_side)
		var d4: Dictionary = state.resolve_combat(hx, attackers)
		_show_result("战斗", d4, "combat")
		_end_mode()
		_refresh()
		return
	if mode == "move":
		if _current_targets.has(hx):
			if state.move_unit(selected_unit, hx):
				_current_targets = state.reachable(selected_unit).keys()
				if _current_targets.is_empty() or state.effective_ma(selected_unit) <= float(state.unit_state[selected_unit].get("mp_spent", 0.0)):
					_end_mode()
				else:
					_highlight_targets(Color(0.2, 0.85, 0.4, 0.32))
			_refresh()
			return
	_select_hex(hx)


func _select_hex(hx: String) -> void:
	var ids: Array = state.hex_units(hx)
	if hx == selected_hex and ids.size() > 1 and selected_unit != "":
		var idx := ids.find(selected_unit)
		selected_unit = ids[(idx + 1) % ids.size()]
	else:
		selected_unit = ""
	selected_hex = hx
	board.selected_hex = hx
	if selected_unit == "" and not ids.is_empty():
		ids.sort_custom(func(a, b): return state.printed_attack(a) > state.printed_attack(b))
		selected_unit = ids[0]
	board.selected_unit = selected_unit
	board.queue_redraw()
	panel.set_context(selected_hex, selected_unit)
	_refresh()


func _on_action(action: String) -> void:
	if state == null:
		return
	if action == "end":
		_end_mode()
		state.end_phase()
		if state.game_over:
			_show_message("游戏结束", state.vp_summary())
		_refresh()
		return
	if selected_unit == "" or state.unit_side(selected_unit) != state.active_side:
		_show_message("先选单位", "请点选当前行动方的一个单位。")
		return
	match action:
		"move":
			_start_move()
		"combat":
			_start_combat()
		"barrage":
			_start_barrage()
		"overrun":
			_start_overrun()
		"air":
			_start_air()


func _start_move() -> void:
	var reach: Dictionary = state.reachable(selected_unit)
	if reach.size() <= 1:
		_show_message("无法移动", "该单位没有可用移动力，或四周被敌军/地形封锁。")
		return
	mode = "move"
	_current_targets = reach.keys()
	_highlight_targets(Color(0.2, 0.85, 0.4, 0.32))
	board.mode = mode
	panel.refresh()


func _start_combat() -> void:
	var targets: Array = state.combat_targets_for(selected_unit)
	if targets.is_empty():
		_show_message("无法攻击", "该单位不在战斗阶段，或没有可攻击的相邻敌军。")
		return
	mode = "combat"
	_current_targets = targets
	_highlight_targets(Color(0.95, 0.25, 0.18, 0.34))
	panel.refresh()


func _start_barrage() -> void:
	var targets: Array = state.barrage_targets(selected_unit)
	if targets.is_empty():
		_show_message("无法炮击", "该单位不是可用炮兵、已射击、断补/DG，或没有观察员/目标。")
		return
	mode = "barrage"
	_current_targets = targets
	_highlight_targets(Color(0.95, 0.65, 0.15, 0.34))
	panel.refresh()


func _start_overrun() -> void:
	var targets: Array = state.overrun_targets_for(selected_unit)
	if targets.is_empty():
		_show_message("无法突击", "突击只可在移动/进击阶段、对相邻 Open 格、且本阶段未突击过时执行。")
		return
	mode = "overrun"
	_current_targets = targets
	_highlight_targets(Color(0.9, 0.45, 0.15, 0.36))
	panel.refresh()


func _start_air() -> void:
	var targets: Array = state.air_targets(state.active_side)
	if targets.is_empty():
		_show_message("无空袭", "本回合空袭已用完，或目标 3 格内没有友军。")
		return
	mode = "air"
	_current_targets = targets
	_highlight_targets(Color(0.7, 0.55, 1.0, 0.32))
	panel.refresh()


func _highlight_targets(col: Color) -> void:
	var d := {}
	for hx in _current_targets:
		d[hx] = col
	board.set_highlights(d)
	board.queue_redraw()


func _end_mode() -> void:
	mode = "normal"
	_current_targets.clear()
	board.mode = "normal"
	board.set_highlights({})
	if selected_hex != "":
		board.selected_hex = selected_hex
	board.queue_redraw()


func _show_result(title: String, d: Dictionary, kind: String) -> void:
	if not bool(d.get("ok", false)):
		_show_message(title + "失败", str(d.get("reason", "目标无效")))
		return
	var lines: Array[String] = []
	if kind == "combat":
		lines.append("攻方 %.1f / 守方 %.1f" % [float(d.get("attack", 0)), float(d.get("defense", 0))])
		lines.append("攻防比：%s（地形左移 %d）" % [str(d.get("odds", "")), int(d.get("shift", 0))])
		if int(d.get("roll", 0)) > 0:
			lines.append("骰子：%d" % int(d.get("roll", 0)))
		else:
			lines.append("骰子：自动")
		lines.append("战果：%s" % str(d.get("result", "")))
	else:
		lines.append("射击值：%d" % int(d.get("rating", 0)))
		lines.append("骰子：%d + 地形 %d = %d" % [int(d.get("roll", 0)), int(d.get("mod", 0)), int(d.get("modified", 0))])
		lines.append("结果：%s%s" % [
			("目标 DG" if bool(d.get("dg", false)) else "无 DG"),
			("，并减损" if bool(d.get("step", false)) else "")])
		var kill: Dictionary = d.get("kill", {})
		if not kill.is_empty():
			if bool(kill.get("hit", false)):
				var killed := str(kill.get("unit", ""))
				lines.append("Kill Roll：%d → 命中%s" % [
					int(kill.get("roll", 0)),
					("，" + state.unit_name(killed)) if killed != "" else "，无可减损单位"])
			else:
				lines.append("Kill Roll：%d → 无效果" % int(kill.get("roll", 0)))
	_show_message(title, "\n".join(lines))


func _show_message(title: String, body: String) -> void:
	dialog_title.text = title
	dialog_body.text = body
	dialog.visible = true


func _refresh() -> void:
	if state == null:
		return
	var phase_text := "%s · %s" % [state.side_name(state.active_side), state.phase_name()]
	top_status.text = "第 %d/%d 回合   %s   天气 %s   VP %d" % [
		state.turn, int(state.scenario.get("lastTurn", 14)), phase_text,
		state.weather_name(), int(state.compute_vp()["vp"])]
	panel.set_context(selected_hex, selected_unit)
