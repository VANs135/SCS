extends Control

## SCS: Rostov '41 — landscape shell.
## Full-bleed map with a compact top status strip, a bottom command strip and a
## contextual stack panel on the left. The old fixed right column is gone.

var state: GameState
var board: BoardView
var panel: ActionPanel

## Launch context handed over by the front menu (home.tscn) before this scene
## enters the tree. Empty values fall back to the default work/scenario so the
## scene can still be opened on its own for tests.
var work_id := ""
var scenario_id := ""
var game_mode := ""

signal exit_to_menu

var top_bar: PanelContainer
var bottom_bar: PanelContainer
var mode_banner: PanelContainer
var mode_banner_label: Label
var turn_label: Label
var vp_label: Label
var phase_chip: PanelContainer
var phase_chip_label: Label
var air_chip: PanelContainer
var air_chip_label: Label
var barrage_chip_label: Label
var bottom_status: Label
var bottom_sub: Label
var odds_label: Label
var zoom_label: Label
var end_button: Button

var dialog: PanelContainer
var dialog_title: Label
var dialog_body: RichTextLabel

var mode := "normal"          # normal | move | combat | overrun | air | barrage_target
var selected_hex := ""
var selected_units: Array = []
var selected_unit := ""
var stack_expanded := false
var barrage_target := ""
var barrage_candidates: Array = []
var barrage_unit := ""

var _movement_targets: Array = []
var _combat_targets: Array = []
var _overrun_targets: Array = []
var _air_targets: Array = []
var _air_mode := false
var _combat_previews: Dictionary = {}


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg := ColorRect.new()
	bg.color = Color(0.043, 0.035, 0.027)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	_build_board()
	_build_top_bar()
	_build_mode_banner()
	_build_panel()
	_build_bottom_bar()
	_build_dialog()

	state = GameState.new()
	if work_id == "":
		work_id = WorkRegistry.default_id()
	if not state.load_work(work_id, scenario_id):
		_show_message("数据加载失败", "检查作品目录下的 JSON 是否完整，或回主菜单换一个剧本。")
		return
	var map_path := ""
	if state.profile != null:
		map_path = state.profile.map_image
	var map_tex := _load_texture(map_path, 4096) if map_path != "" else null
	if map_tex == null:
		_show_message("地图缺失", "该作品还没有地图，无法开局。")
		return
	var counters := _load_counters()
	board.setup(state, map_tex, counters)
	board.hex_clicked.connect(_on_hex_clicked)
	board.hex_double_clicked.connect(_on_hex_double_clicked)
	panel.setup(state, counters)
	panel.action_pressed.connect(_on_action)
	panel.unit_pressed.connect(_on_panel_unit)
	var start := _start_hex()
	if start != "":
		_select_hex(start, false)
		board.focus_hex(start)
	_refresh()


## The scenario file's `units` hexes are the source of truth, so the opening
## view centres on the hex that holds most of the active side rather than a
## coordinate hardcoded for one work.
func _start_hex() -> String:
	if state == null:
		return ""
	var best := ""
	var best_count := -1
	var best_dist := 1.0e9
	var centre := _map_centre()
	var counts := {}
	for uid in state.unit_state:
		var info: Dictionary = state.unit_state[uid]
		var hx := str(info.get("hex", ""))
		if hx == "" or bool(info.get("eliminated", false)):
			continue
		if state.unit_side(str(uid)) != state.active_side:
			continue
		counts[hx] = int(counts.get(hx, 0)) + 1
	for hx in counts:
		var n := int(counts[hx])
		var p := _hex_point(str(hx))
		var d := p.distance_squared_to(centre)
		if n > best_count or (n == best_count and (d < best_dist \
				or (d == best_dist and str(hx) < best))):
			best_count = n
			best_dist = d
			best = str(hx)
	if best != "":
		return best
	for uid in state.unit_state:
		var hx2 := str(state.unit_state[uid].get("hex", ""))
		if hx2 != "":
			return hx2
	return ""


## ON-MAP centroid, so the opening camera lands inside the playable area when
## several hexes tie on unit count.
func _map_centre() -> Vector2:
	var sum := Vector2.ZERO
	var n := 0
	for hx in state.hexes:
		var info: Dictionary = state.hexes[hx]
		if not bool(info.get("on_map", true)):
			continue
		sum += _hex_point(str(hx))
		n += 1
	return sum / float(n) if n > 0 else Vector2.ZERO


func _hex_point(hx: String) -> Vector2:
	var parts := hx.split(".")
	if parts.size() != 2:
		return Vector2.ZERO
	return Vector2(float(parts[0]), float(parts[1]))


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		exit_to_menu.emit()


func _build_board() -> void:
	board = BoardView.new()
	board.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(board)


func _style(bg: Color, border: Color = Color(0, 0, 0, 0), radius: int = 0) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	if border.a > 0.0:
		s.border_width_left = 1
		s.border_width_right = 1
		s.border_width_top = 1
		s.border_width_bottom = 1
		s.border_color = border
	s.corner_radius_top_left = radius
	s.corner_radius_top_right = radius
	s.corner_radius_bottom_left = radius
	s.corner_radius_bottom_right = radius
	return s


func _label(text_value: String, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text_value
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	return l


func _chip(text_value: String, width: float, color: Color) -> Dictionary:
	var p := PanelContainer.new()
	p.custom_minimum_size = Vector2(width, 26)
	var s := StyleBoxFlat.new()
	s.bg_color = Color(0.141, 0.118, 0.090, 0.97)
	s.border_width_left = 1
	s.border_width_right = 1
	s.border_width_top = 1
	s.border_width_bottom = 1
	s.border_color = Color(0.267, 0.212, 0.133, 1.0)
	s.corner_radius_top_left = 6
	s.corner_radius_top_right = 6
	s.corner_radius_bottom_left = 6
	s.corner_radius_bottom_right = 6
	p.add_theme_stylebox_override("panel", s)
	var l := _label(text_value, 9, color)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(l)
	return {"panel": p, "label": l}


func _build_top_bar() -> void:
	top_bar = PanelContainer.new()
	top_bar.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	top_bar.offset_bottom = 42
	top_bar.add_theme_stylebox_override("panel", _top_style())
	add_child(top_bar)

	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 6)
	h.alignment = BoxContainer.ALIGNMENT_BEGIN
	top_bar.add_child(h)

	var weather := _chip("☀", 30, Color(0.85, 0.64, 0.29))
	(weather["label"] as Label).add_theme_font_size_override("font_size", 13)
	h.add_child(weather["panel"])

	var turn := _chip("第 11 / 14 回合", 94, Color(0.93, 0.89, 0.82))
	turn_label = turn["label"]
	h.add_child(turn["panel"])

	var vp := _chip("★ 0", 58, Color(0.85, 0.64, 0.29))
	(vp["label"] as Label).add_theme_font_size_override("font_size", 9)
	vp_label = vp["label"]
	h.add_child(vp["panel"])

	phase_chip = PanelContainer.new()
	phase_chip.custom_minimum_size = Vector2(92, 26)
	var ps := StyleBoxFlat.new()
	ps.bg_color = Color(0.486, 0.212, 0.137, 0.98)
	ps.border_width_left = 1
	ps.border_width_right = 1
	ps.border_width_top = 1
	ps.border_width_bottom = 1
	ps.border_color = Color(0.694, 0.329, 0.227, 1.0)
	ps.corner_radius_top_left = 6
	ps.corner_radius_top_right = 6
	ps.corner_radius_bottom_left = 6
	ps.corner_radius_bottom_right = 6
	phase_chip.add_theme_stylebox_override("panel", ps)
	h.add_child(phase_chip)
	phase_chip_label = _label("★ 移动", 9, Color(0.96, 0.91, 0.82))
	phase_chip_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	phase_chip.add_child(phase_chip_label)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(spacer)

	var air := _chip("✈ 1", 48, Color(0.60, 0.55, 0.46))
	air_chip = air["panel"]
	air_chip.mouse_filter = Control.MOUSE_FILTER_STOP
	air_chip.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	air_chip.gui_input.connect(_on_air_chip_input)
	h.add_child(air_chip)
	air_chip_label = air["label"]
	var barrage := _chip("◎ ∞", 58, Color(0.60, 0.55, 0.46))
	h.add_child(barrage["panel"])
	barrage_chip_label = barrage["label"]


func _top_style() -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = Color(0.090, 0.075, 0.059, 0.97)
	s.border_width_bottom = 1
	s.border_color = Color(0.267, 0.212, 0.133, 1.0)
	s.content_margin_left = 8
	s.content_margin_right = 8
	s.content_margin_top = 7
	s.content_margin_bottom = 8
	return s


func _build_mode_banner() -> void:
	mode_banner = PanelContainer.new()
	mode_banner.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	mode_banner.position = Vector2(10, 334)
	mode_banner.size = Vector2(300, 26)
	var s := StyleBoxFlat.new()
	s.bg_color = Color(0.141, 0.106, 0.180, 0.98)
	s.border_width_left = 1
	s.border_width_right = 1
	s.border_width_top = 1
	s.border_width_bottom = 1
	s.border_color = Color(0.478, 0.353, 0.659, 1.0)
	s.corner_radius_top_left = 6
	s.corner_radius_top_right = 6
	s.corner_radius_bottom_left = 6
	s.corner_radius_bottom_right = 6
	s.content_margin_left = 8
	s.content_margin_right = 4
	s.content_margin_top = 2
	s.content_margin_bottom = 2
	mode_banner.add_theme_stylebox_override("panel", s)
	mode_banner.visible = false
	mode_banner.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(mode_banner)

	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 6)
	mode_banner.add_child(h)
	var icon := _label("✈", 11, Color(0.78, 0.71, 0.91))
	icon.custom_minimum_size = Vector2(14, 0)
	h.add_child(icon)
	mode_banner_label = _label("空袭模式 · 点击紫色目标", 9, Color(0.93, 0.89, 0.96))
	mode_banner_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(mode_banner_label)
	var close := Button.new()
	close.text = "×"
	close.focus_mode = Control.FOCUS_NONE
	close.flat = true
	close.custom_minimum_size = Vector2(18, 18)
	close.add_theme_font_size_override("font_size", 12)
	close.add_theme_color_override("font_color", Color(0.72, 0.65, 0.82))
	close.pressed.connect(_exit_air_mode)
	h.add_child(close)


func _build_panel() -> void:
	panel = ActionPanel.new()
	panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	panel.position = Vector2(10, 52)
	panel.size = Vector2(262, 240)
	panel.custom_minimum_size = Vector2(262, 0)
	panel.visible = false
	add_child(panel)


func _build_bottom_bar() -> void:
	bottom_bar = PanelContainer.new()
	bottom_bar.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	bottom_bar.offset_top = -38
	var bs := StyleBoxFlat.new()
	bs.bg_color = Color(0.090, 0.075, 0.059, 0.97)
	bs.border_width_top = 1
	bs.border_color = Color(0.267, 0.212, 0.133, 1.0)
	bs.content_margin_left = 10
	bs.content_margin_right = 10
	bs.content_margin_top = 6
	bs.content_margin_bottom = 6
	bottom_bar.add_theme_stylebox_override("panel", bs)
	add_child(bottom_bar)

	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 7)
	bottom_bar.add_child(h)

	bottom_status = _label("移动阶段", 9, Color(0.85, 0.64, 0.29))
	bottom_status.custom_minimum_size = Vector2(96, 0)
	h.add_child(bottom_status)

	bottom_sub = _label("", 8, Color(0.60, 0.55, 0.46))
	bottom_sub.custom_minimum_size = Vector2(200, 0)
	bottom_sub.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	h.add_child(bottom_sub)

	odds_label = _label("", 8, Color(0.95, 0.78, 0.36))
	odds_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	odds_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	odds_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	h.add_child(odds_label)

	var zoom_box := PanelContainer.new()
	zoom_box.custom_minimum_size = Vector2(84, 24)
	var zs := StyleBoxFlat.new()
	zs.bg_color = Color(0.070, 0.059, 0.043, 0.95)
	zs.border_width_left = 1
	zs.border_width_right = 1
	zs.border_width_top = 1
	zs.border_width_bottom = 1
	zs.border_color = Color(0.231, 0.180, 0.133, 1.0)
	zs.corner_radius_top_left = 5
	zs.corner_radius_top_right = 5
	zs.corner_radius_bottom_left = 5
	zs.corner_radius_bottom_right = 5
	zoom_box.add_theme_stylebox_override("panel", zs)
	h.add_child(zoom_box)
	var zh := HBoxContainer.new()
	zh.add_theme_constant_override("separation", 0)
	zoom_box.add_child(zh)

	var zoom_out := Button.new()
	zoom_out.text = "−"
	zoom_out.focus_mode = Control.FOCUS_NONE
	zoom_out.flat = true
	zoom_out.custom_minimum_size = Vector2(24, 22)
	zoom_out.add_theme_font_size_override("font_size", 13)
	zoom_out.add_theme_color_override("font_color", Color(0.60, 0.55, 0.46))
	zoom_out.pressed.connect(func(): board.zoom_out(); _update_zoom())
	zh.add_child(zoom_out)

	zoom_label = _label("100%", 8, Color(0.60, 0.55, 0.46))
	zoom_label.custom_minimum_size = Vector2(32, 0)
	zoom_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	zh.add_child(zoom_label)

	var zoom_in := Button.new()
	zoom_in.text = "＋"
	zoom_in.focus_mode = Control.FOCUS_NONE
	zoom_in.flat = true
	zoom_in.custom_minimum_size = Vector2(24, 22)
	zoom_in.add_theme_font_size_override("font_size", 11)
	zoom_in.add_theme_color_override("font_color", Color(0.60, 0.55, 0.46))
	zoom_in.pressed.connect(func(): board.zoom_in(); _update_zoom())
	zh.add_child(zoom_in)

	end_button = Button.new()
	end_button.text = "结束阶段  →"
	end_button.focus_mode = Control.FOCUS_NONE
	end_button.custom_minimum_size = Vector2(150, 24)
	end_button.add_theme_font_size_override("font_size", 9)
	end_button.add_theme_stylebox_override("normal", _style(
		Color(0.18, 0.42, 0.24), Color(0.275, 0.573, 0.353), 5))
	end_button.add_theme_stylebox_override("hover", _style(
		Color(0.22, 0.52, 0.29), Color(0.32, 0.64, 0.40), 5))
	end_button.add_theme_stylebox_override("pressed", _style(
		Color(0.14, 0.34, 0.19), Color(0.275, 0.573, 0.353), 5))
	end_button.add_theme_color_override("font_color", Color(0.92, 0.95, 0.89))
	end_button.pressed.connect(func(): _on_action("end"))
	h.add_child(end_button)


func _build_dialog() -> void:
	dialog = PanelContainer.new()
	dialog.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	dialog.offset_left = -250
	dialog.offset_right = 250
	dialog.offset_top = -150
	dialog.offset_bottom = 150
	dialog.visible = false
	dialog.add_theme_stylebox_override("panel", _style(
		Color(0.095, 0.08, 0.062, 0.99), Color(0.72, 0.55, 0.25, 1.0), 6))
	add_child(dialog)

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	dialog.add_child(v)
	dialog_title = _label("", 17, Color(0.85, 0.64, 0.29))
	v.add_child(dialog_title)
	dialog_body = RichTextLabel.new()
	dialog_body.add_theme_font_size_override("normal_font_size", 12)
	dialog_body.fit_content = true
	dialog_body.custom_minimum_size = Vector2(0, 150)
	dialog_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(dialog_body)
	var ok := Button.new()
	ok.text = "确定"
	ok.custom_minimum_size = Vector2(0, 36)
	ok.add_theme_font_size_override("font_size", 12)
	ok.add_theme_stylebox_override("normal", _style(
		Color(0.85, 0.64, 0.29), Color(0.85, 0.64, 0.29), 4))
	ok.add_theme_color_override("font_color", Color(0.09, 0.07, 0.04))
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


func _enemy_at(hx: String) -> bool:
	return state != null and not state.enemy_units_at(hx, state.active_side).is_empty()


func _is_barrage_phase() -> bool:
	return state != null and (state.phase == GameState.Phase.BARRAGE or state.phase == GameState.Phase.PRE_BARRAGE)


func _on_hex_clicked(hx: String) -> void:
	if state == null or state.game_over:
		return
	if _air_mode:
		if _air_targets.has(hx):
			_resolve_air_target(hx)
			return
		_select_hex(hx, false)
		return
	if _is_barrage_phase() and _enemy_at(hx):
		_select_barrage_target(hx)
		return
	if selected_unit != "" and state.unit_side(selected_unit) == state.active_side:
		if (state.phase == GameState.Phase.MOVEMENT or state.phase == GameState.Phase.EXPLOITATION) \
				and _overrun_targets.has(hx):
			_resolve_overrun_target(hx)
			return
		if (state.phase == GameState.Phase.MOVEMENT or state.phase == GameState.Phase.EXPLOITATION) \
				and _movement_targets.has(hx):
			_move_selected_step(hx)
			return
		if state.phase == GameState.Phase.COMBAT and _combat_targets.has(hx):
			_resolve_combat_target(hx)
			return
	_select_hex(hx, false)


func _on_hex_double_clicked(hx: String) -> void:
	if state == null or state.game_over:
		return
	if _air_mode:
		if _air_targets.has(hx):
			_resolve_air_target(hx)
			return
		_select_hex(hx, false)
		return
	if _is_barrage_phase() and _enemy_at(hx):
		_select_barrage_target(hx)
		return
	_select_hex(hx, true)


func _on_air_chip_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		if _air_mode:
			_exit_air_mode()
			return
		_start_air_mode()


func _exit_air_mode() -> void:
	if not _air_mode:
		return
	_air_mode = false
	_air_targets.clear()
	mode = "normal"
	board.mode = "normal"
	board.clear_selection_highlights()
	board.queue_redraw()
	_refresh()


func _start_air_mode() -> void:
	if state == null or state.game_over:
		return
	var targets: Array = state.air_targets(state.active_side)
	if targets.is_empty():
		_show_message("无空袭", "当前阶段没有可执行空袭的目标：需要剩余空袭架次，且目标在友军侦察范围内。")
		return
	_air_mode = true
	_air_targets = targets
	mode = "air"
	_combat_previews.clear()
	barrage_target = ""
	barrage_candidates.clear()
	barrage_unit = ""
	selected_hex = ""
	selected_units.clear()
	selected_unit = ""
	stack_expanded = false
	board.clear_selection()
	panel.visible = false
	var highlights := {}
	for hx in _air_targets:
		highlights[hx] = Color(0.52, 0.40, 0.78, 0.42)
	board.set_highlights(highlights)
	board.mode = "air"
	board.queue_redraw()
	_refresh()


func _resolve_air_target(hx: String) -> void:
	var d: Dictionary = state.resolve_air_strike(state.active_side, hx)
	_show_result("空袭", d, "barrage")
	_end_mode()
	_select_hex(hx, false)


func _primary_unit(ids: Array, preferred: String = "") -> String:
	if ids.is_empty():
		return ""
	if preferred != "" and ids.has(preferred):
		return preferred
	var sorted := ids.duplicate()
	sorted.sort_custom(func(a, b): return state.printed_attack(a) > state.printed_attack(b))
	return str(sorted[0])


func _select_hex(hx: String, expand: bool) -> void:
	_air_mode = false
	_air_targets.clear()
	_combat_previews.clear()
	barrage_target = ""
	barrage_candidates.clear()
	barrage_unit = ""
	mode = "normal"
	var ids: Array = state.hex_units(hx)
	selected_hex = hx
	selected_units = ids.duplicate()
	selected_unit = _primary_unit(selected_units, selected_unit if ids.has(selected_unit) else "")
	stack_expanded = expand and selected_units.size() > 1
	board.selected_hex = hx
	board.selected_units = selected_units.duplicate()
	board.selected_unit = selected_unit
	board.selection_color = Color(1.0, 0.82, 0.25)
	board.target_hex = ""
	board.clear_selection_highlights()
	board.queue_redraw()
	panel.visible = not ids.is_empty()
	_update_action_context()
	_refresh()


func _select_barrage_target(hx: String) -> void:
	barrage_target = hx
	barrage_candidates = state.barrage_units_for_target(hx, state.active_side)
	barrage_unit = ""
	_combat_previews.clear()
	selected_hex = hx
	selected_units.clear()
	selected_unit = ""
	stack_expanded = false
	mode = "barrage_target"
	_movement_targets.clear()
	_combat_targets.clear()
	_overrun_targets.clear()
	board.selected_hex = ""
	board.selected_units.clear()
	board.selected_unit = ""
	board.target_hex = hx
	board.selection_color = Color(0.72, 0.26, 0.18)
	board.clear_selection_highlights()
	board.queue_redraw()
	panel.visible = true
	_refresh()


func _on_panel_unit(uid: String) -> void:
	if barrage_target != "":
		barrage_unit = uid
		_resolve_barrage()
		return
	if not selected_units.has(uid):
		return
	selected_units = [uid]
	selected_unit = uid
	stack_expanded = true
	board.selected_units = selected_units.duplicate()
	board.selected_unit = uid
	board.queue_redraw()
	_refresh()
	_update_action_context()


func _selected_ids() -> Array:
	if not selected_units.is_empty():
		return selected_units.duplicate()
	if selected_unit != "":
		return [selected_unit]
	return []


func _on_action(action: String) -> void:
	if state == null:
		return
	if action == "end":
		_end_mode()
		state.end_phase()
		if state.game_over:
			_show_message("游戏结束", state.vp_summary())
		_select_hex("", false)
		_refresh()
		return
	if action == "cancel":
		_end_mode()
		selected_hex = ""
		selected_units.clear()
		selected_unit = ""
		stack_expanded = false
		board.clear_selection()
		panel.visible = false
		_refresh()


func _update_action_context() -> void:
	_movement_targets.clear()
	_combat_targets.clear()
	_overrun_targets.clear()
	_combat_previews.clear()
	mode = "normal"
	board.mode = "normal"
	if state == null or selected_unit == "" \
			or state.unit_side(selected_unit) != state.active_side:
		board.set_highlights({})
		return
	var highlights := {}
	if state.phase == GameState.Phase.MOVEMENT or state.phase == GameState.Phase.EXPLOITATION:
		var ids := _selected_ids()
		var origin := str(state.unit_state.get(selected_unit, {}).get("hex", ""))
		var reach: Dictionary = state.reachable_stack(ids) if ids.size() > 1 else state.reachable(selected_unit)
		for nb in HexGrid.neighbors(origin):
			if reach.has(nb):
				_movement_targets.append(nb)
				highlights[nb] = Color(0.85, 0.60, 0.16, 0.44)
		for hx in state.overrun_targets_for(selected_unit):
			if not _overrun_targets.has(hx):
				_overrun_targets.append(hx)
				highlights[hx] = Color(0.80, 0.24, 0.14, 0.58)
		mode = "move"
	elif state.phase == GameState.Phase.COMBAT:
		for uid in _selected_ids():
			for hx in state.combat_targets_for(uid):
				if _combat_targets.has(hx):
					continue
				_combat_targets.append(hx)
				highlights[hx] = Color(0.80, 0.24, 0.14, 0.50)
				var preview: Dictionary = state.preview_combat(
					hx, state.attackers_for(hx, state.active_side))
				if not preview.is_empty():
					_combat_previews[hx] = preview
		mode = "combat"
	board.set_highlights(highlights)
	board.mode = mode


func _move_selected_step(hx: String) -> void:
	var ids := _selected_ids()
	var was_single := ids.size() == 1 and stack_expanded
	var ok := false
	if ids.size() > 1:
		ok = state.move_stack(ids, hx)
	elif ids.size() == 1:
		ok = state.move_unit(str(ids[0]), hx)
	if not ok:
		_show_message("无法移动", "选中的单位/整堆不能进入该格。")
		return
	_select_hex(hx, false)
	if was_single:
		var uid := str(ids[0])
		selected_units = [uid]
		selected_unit = uid
		stack_expanded = true
		board.selected_units = selected_units.duplicate()
		board.selected_unit = uid
		board.queue_redraw()
		_refresh()
		_update_action_context()


func _resolve_combat_target(hx: String) -> void:
	var attackers: Array = state.attackers_for(hx, state.active_side)
	if attackers.is_empty():
		_show_message("无法攻击", "该格没有可参加战斗的部队。")
		return
	var d: Dictionary = state.resolve_combat(hx, attackers)
	_show_result("战斗", d, "combat")
	_end_mode()
	_select_hex(hx, false)


func _resolve_overrun_target(hx: String) -> void:
	var d: Dictionary = state.resolve_overrun(selected_unit, hx)
	_show_result("突击", d, "combat")
	_end_mode()
	_select_hex(hx, false)


func _resolve_barrage() -> void:
	if barrage_unit == "" or barrage_target == "":
		_show_message("无可炮击单位", "目标格没有可用的炮兵。")
		return
	var target := barrage_target
	var d: Dictionary = state.resolve_barrage(barrage_unit, target)
	_show_result("炮击", d, "barrage")
	_end_mode()
	var stay := target
	if state.hex_units(stay).is_empty():
		stay = str(state.unit_state.get(barrage_unit, {}).get("hex", ""))
	_select_hex(stay, false)
	_refresh()


func _end_mode() -> void:
	mode = "normal"
	_air_mode = false
	_air_targets.clear()
	_movement_targets.clear()
	_combat_targets.clear()
	_overrun_targets.clear()
	_combat_previews.clear()
	barrage_target = ""
	barrage_candidates.clear()
	barrage_unit = ""
	board.mode = "normal"
	board.target_hex = ""
	board.clear_selection_highlights()
	board.selected_units = selected_units.duplicate()
	board.selected_unit = selected_unit
	board.queue_redraw()
	panel.refresh()


func _update_zoom() -> void:
	if zoom_label != null and board != null:
		zoom_label.text = "%d%%" % int(round(board.zoom * 100.0))


func _odds_text(p: Dictionary) -> String:
	var txt := str(p.get("odds", ""))
	if txt == "小于 1:3":
		txt = "A<1:3"
	elif txt.begins_with("自动"):
		txt = "A1"
	var shift := int(p.get("shift", 0))
	if shift != 0 and not bool(p.get("auto", false)):
		txt += " %+d" % shift
	return txt


func _chip_style(bg: Color, border: Color) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_width_left = 1
	s.border_width_right = 1
	s.border_width_top = 1
	s.border_width_bottom = 1
	s.border_color = border
	s.corner_radius_top_left = 6
	s.corner_radius_top_right = 6
	s.corner_radius_bottom_left = 6
	s.corner_radius_bottom_right = 6
	return s


func _refresh() -> void:
	if state == null:
		return
	turn_label.text = "第 %d / %d 回合" % [state.turn, int(state.scenario.get("lastTurn", 14))]
	vp_label.text = "★ %d" % int(state.compute_vp()["vp"])
	phase_chip_label.text = "★   " + state.phase_name()
	phase_chip.add_theme_stylebox_override("panel", _chip_style(
		Color(0.486, 0.212, 0.137, 0.98), Color(0.694, 0.329, 0.227, 1.0)))
	air_chip_label.text = "✈ %d" % state.air_remaining(state.active_side)
	if air_chip != null:
		air_chip.add_theme_stylebox_override("panel", _chip_style(
			Color(0.141, 0.106, 0.180, 0.98) if _air_mode else Color(0.141, 0.118, 0.090, 0.97),
			Color(0.478, 0.353, 0.659, 1.0) if _air_mode else Color(0.267, 0.212, 0.133, 1.0)))
		air_chip_label.add_theme_color_override("font_color",
			Color(0.93, 0.89, 0.96) if _air_mode else Color(0.60, 0.55, 0.46))
		air_chip.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND \
			if _air_mode or state.air_remaining(state.active_side) > 0 else Control.CURSOR_ARROW
	var cap := state.artillery_cap_for(state.active_side)
	barrage_chip_label.text = "◎ ∞" if cap >= 999 else "◎ %d" % cap
	bottom_status.text = state.phase_name()
	if mode_banner != null:
		mode_banner.visible = _air_mode
	board.selected_hex = "" if barrage_target != "" else selected_hex
	board.selected_units = selected_units.duplicate()
	board.selected_unit = selected_unit
	board.target_hex = barrage_target
	board.queue_redraw()
	if barrage_target != "":
		panel.visible = true
		panel.set_barrage_target(barrage_target, barrage_candidates, barrage_unit)
	elif selected_hex != "" and not selected_units.is_empty():
		panel.visible = true
		panel.set_context(selected_hex, selected_units, selected_unit, stack_expanded)
	else:
		panel.visible = false
	var side := state.side_name(state.active_side)
	bottom_sub.text = "%s · %s · %s" % [side, state.weather_name(), selected_hex]
	if game_mode != "":
		bottom_sub.text += " · " + game_mode
	if _combat_previews.is_empty():
		odds_label.text = ""
	else:
		var parts: Array[String] = []
		for hx in _combat_previews:
			parts.append("%s %s" % [str(hx), _odds_text(_combat_previews[hx])])
		odds_label.text = "目标胜算  " + "  ·  ".join(parts)
	end_button.disabled = state.game_over
	_update_zoom()


func _show_result(title: String, d: Dictionary, kind: String) -> void:
	if not bool(d.get("ok", false)):
		_show_message(title + "失败", str(d.get("reason", "目标无效")))
		return
	var lines: Array[String] = []
	if kind == "combat":
		lines.append("攻方 %.1f / 守方 %.1f" % [float(d.get("attack", 0)), float(d.get("defense", 0))])
		lines.append("攻防比：%s（地形左移 %d）" % [str(d.get("odds", "")), int(d.get("shift", 0))])
		lines.append("骰子：%d" % int(d.get("roll", 0)))
		lines.append("战果：%s" % str(d.get("result", "")))
	else:
		lines.append("射击值：%d" % int(d.get("rating", 0)))
		lines.append("骰子：%d + 地形 %d = %d" % [
			int(d.get("roll", 0)), int(d.get("mod", 0)), int(d.get("modified", 0))])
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
