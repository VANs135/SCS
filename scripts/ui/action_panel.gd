class_name ActionPanel
extends PanelContainer

signal action_pressed(action: String)
signal unit_pressed(uid: String)
signal fire_pressed
signal barrage_air_pressed

## 左侧单位窗：按 Pixso 指派窗的深蓝底 + 星标标题 + 算子格 + 勾选角标。
## 只做单位显示与点选，功能入口仍由盘面与底部按钮承担。
const C_BG := Color(0.063, 0.102, 0.141, 0.97)
const C_PANEL := Color(0.086, 0.129, 0.176, 1.0)
const C_INSET := Color(0.055, 0.086, 0.118, 0.96)
const C_INSET_LINE := Color(0.145, 0.216, 0.290, 1.0)
const C_LINE := Color(0.180, 0.263, 0.345, 1.0)
const C_ACCENT := Color(0.486, 0.212, 0.137, 0.98)
const C_TEXT := Color(0.93, 0.94, 0.95, 1.0)
const C_MUTED := Color(0.49, 0.545, 0.60, 1.0)
const C_DIM := Color(0.35, 0.40, 0.45, 1.0)
const C_AMBER := Color(0.878, 0.698, 0.353, 1.0)
const C_RED := Color(0.718, 0.263, 0.180, 1.0)

var state
var counter_textures: Dictionary = {}
var selected_hex := ""
var selected_units: Array = []
## 这一格里真正「选中」的单位：其余是玩家剔出或本阶段已行动完的，贴图置灰。
var active_units: Array = []
var selected_unit := ""
var stack_expanded := false
## 入场区不是普通堆叠：标题写“入场单位”，active_units 可为空，让玩家
## 先看到整批、默认不勾选，自己挑一枚道路行军。
var entry_mode := false
var barrage_target := ""
var barrage_candidates: Array = []
var barrage_picked: Array = []
var barrage_can_add_air := false
var barrage_air_selected := false
var mode := "normal"
## 战斗阶段同时圈了几处堆叠；>1 时标题改成「N 处堆叠」。
var stack_groups := 1

var content: VBoxContainer
var body: VBoxContainer
var rows_box: GridContainer


func setup(game_state, counters: Dictionary = {}) -> void:
	state = game_state
	counter_textures = counters
	var s := StyleBoxFlat.new()
	s.bg_color = C_BG
	s.border_width_left = 1
	s.border_width_right = 1
	s.border_width_top = 1
	s.border_width_bottom = 1
	s.border_color = C_LINE
	s.corner_radius_top_left = 8
	s.corner_radius_top_right = 8
	s.corner_radius_bottom_left = 8
	s.corner_radius_bottom_right = 8
	s.content_margin_left = 0
	s.content_margin_right = 0
	s.content_margin_top = 0
	s.content_margin_bottom = 4
	s.shadow_color = Color(0, 0, 0, 0.45)
	s.shadow_size = 8
	add_theme_stylebox_override("panel", s)
	mouse_filter = Control.MOUSE_FILTER_STOP

	content = VBoxContainer.new()
	content.add_theme_constant_override("separation", 0)
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(content)


func unit_rows() -> Array:
	var out := []
	if rows_box == null:
		return out
	for c in rows_box.get_children():
		if c is PanelContainer:
			out.append(c)
	return out


func _clear() -> void:
	for c in content.get_children():
		content.remove_child(c)
		c.queue_free()
	body = null
	rows_box = null


func _style(bg: Color, border: Color = C_LINE, radius: int = 4) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_width_left = 1
	s.border_width_right = 1
	s.border_width_top = 1
	s.border_width_bottom = 1
	s.border_color = border
	s.corner_radius_top_left = radius
	s.corner_radius_top_right = radius
	s.corner_radius_bottom_left = radius
	s.corner_radius_bottom_right = radius
	s.content_margin_left = 5
	s.content_margin_right = 5
	s.content_margin_top = 3
	s.content_margin_bottom = 3
	return s


func _label(text_value: String, size: int, color: Color, weight: String = "") -> Label:
	var l := Label.new()
	l.text = text_value
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.35))
	l.add_theme_constant_override("shadow_offset_x", 1)
	l.add_theme_constant_override("shadow_offset_y", 1)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if weight == "bold":
		l.add_theme_font_override("font", ThemeDB.fallback_font)
		l.add_theme_color_override("font_color", color)
	return l


func _header(title: String, _subtitle: String = "") -> void:
	var bar := PanelContainer.new()
	bar.name = "标题栏"
	var bs := StyleBoxFlat.new()
	bs.bg_color = C_PANEL
	bs.corner_radius_top_left = 8
	bs.corner_radius_top_right = 8
	bs.content_margin_left = 7
	bs.content_margin_right = 4
	bs.content_margin_top = 3
	bs.content_margin_bottom = 3
	bar.add_theme_stylebox_override("panel", bs)
	content.add_child(bar)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 5)
	bar.add_child(row)
	var star := _label("★", 10, C_AMBER)
	star.custom_minimum_size = Vector2(15, 0)
	star.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	star.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	row.add_child(star)
	var titles := VBoxContainer.new()
	titles.add_theme_constant_override("separation", 0)
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(titles)
	titles.add_child(_label(title, 10, C_TEXT, "bold"))
	# 副标（堆叠格号/方名）不再显示：盘面高亮与算子本身已经给了。
	var close := Button.new()
	close.text = "✕"
	close.focus_mode = Control.FOCUS_NONE
	close.flat = true
	close.custom_minimum_size = Vector2(16, 16)
	close.add_theme_font_size_override("font_size", 9)
	close.add_theme_color_override("font_color", Color(0.62, 0.68, 0.74))
	close.pressed.connect(func(): action_pressed.emit("cancel"))
	row.add_child(close)
	var line := ColorRect.new()
	line.color = C_LINE
	line.custom_minimum_size = Vector2(0, 1)
	content.add_child(line)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 5)
	margin.add_theme_constant_override("margin_right", 5)
	margin.add_theme_constant_override("margin_top", 4)
	margin.add_theme_constant_override("margin_bottom", 0)
	content.add_child(margin)
	body = VBoxContainer.new()
	body.add_theme_constant_override("separation", 3)
	margin.add_child(body)
	rows_box = null


## 小标题行：左是这一摞的合计战力，右是本方/处数，字号压到说明级。
func _count_row(left: String, right: String) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	body.add_child(row)
	row.add_child(_label(left, 8, C_TEXT))
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sp.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(sp)
	if right != "":
		row.add_child(_label(right, 7, C_MUTED))


## 这一摞的合计攻击力，写在计数行左边，和指派窗的“进攻总兵力”同义。
func _stack_power() -> float:
	var total := 0.0
	if state == null:
		return total
	# 只算真正参与的单位：窗里点掉的那几枚不计战力。
	var ids: Array = active_units if not active_units.is_empty() else selected_units
	for uid in ids:
		total += float(state.printed_attack(str(uid)))
	return total


func _counter_texture(uid: String) -> Texture2D:
	if state == null or state.unit_def(uid).is_empty():
		return null
	var def: Dictionary = state.unit_def(uid)
	if bool(state.unit_state.get(uid, {}).get("step_loss", false)):
		var back := str(def.get("back_image", "")).get_basename()
		if back != "" and counter_textures.has(back):
			return counter_textures[back] as Texture2D
	var front := str(def.get("image", "")).get_basename()
	return counter_textures.get(front, null) as Texture2D


func _add_counter_thumb(h: HBoxContainer, uid: String, side: String, selected: bool = false) -> void:
	var tex := _counter_texture(uid)
	if tex == null:
		var badge := Label.new()
		badge.text = "%d-%d" % [state.printed_attack(uid), state.printed_defense(uid)]
		badge.custom_minimum_size = Vector2(32, 32)
		badge.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		badge.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		badge.add_theme_font_size_override("font_size", 9)
		badge.add_theme_color_override("font_color", Color(0.97, 0.91, 0.80))
		var side_col := Color(0.55, 0.55, 0.55)
		if state != null and state.profile != null:
			side_col = state.profile.side_color(side)
		var bs := _style(side_col, Color(0.72, 0.56, 0.35), 3)
		bs.content_margin_left = 2
		bs.content_margin_right = 2
		badge.add_theme_stylebox_override("normal", bs)
		h.add_child(badge)
		return
	var frame := PanelContainer.new()
	frame.custom_minimum_size = Vector2(32, 32)
	frame.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var fs := _style(Color(0.06, 0.05, 0.04, 0.95), C_AMBER if selected else C_INSET_LINE, 3)
	fs.content_margin_left = 1
	fs.content_margin_right = 1
	fs.content_margin_top = 1
	fs.content_margin_bottom = 1
	frame.add_theme_stylebox_override("panel", fs)
	var pic := TextureRect.new()
	pic.texture = tex
	pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	pic.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.add_child(pic)
	h.add_child(frame)


func _ensure_inset() -> void:
	if rows_box != null:
		return
	var box := PanelContainer.new()
	box.name = "算子区"
	var s := StyleBoxFlat.new()
	s.bg_color = C_INSET
	s.border_width_left = 1
	s.border_width_right = 1
	s.border_width_top = 1
	s.border_width_bottom = 1
	s.border_color = C_INSET_LINE
	s.corner_radius_top_left = 5
	s.corner_radius_top_right = 5
	s.corner_radius_bottom_left = 5
	s.corner_radius_bottom_right = 5
	s.content_margin_left = 3
	s.content_margin_right = 3
	s.content_margin_top = 3
	s.content_margin_bottom = 3
	box.add_theme_stylebox_override("panel", s)
	body.add_child(box)
	rows_box = GridContainer.new()
	rows_box.name = "算子格"
	rows_box.columns = 4
	rows_box.add_theme_constant_override("h_separation", 2)
	rows_box.add_theme_constant_override("v_separation", 2)
	box.add_child(rows_box)


func _row_style(selected: bool) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = Color(0.16, 0.21, 0.26, 0.98) if selected else Color(0.043, 0.071, 0.098, 0.95)
	# 选中只用高亮边框表示，不动贴图明暗。
	var w := 2 if selected else 1
	s.border_width_left = w
	s.border_width_right = w
	s.border_width_top = w
	s.border_width_bottom = w
	s.border_color = C_AMBER if selected else C_INSET_LINE
	s.corner_radius_top_left = 3
	s.corner_radius_top_right = 3
	s.corner_radius_bottom_left = 3
	s.corner_radius_bottom_right = 3
	s.content_margin_left = 1
	s.content_margin_right = 1
	s.content_margin_top = 1
	s.content_margin_bottom = 1
	return s


## 堆叠卡里只放算子图面：攻防移都印在算子上了，不再另写文字行。
## 选中单位在算子右上角打一枚金色 ✓，跟指派窗一致。
func _unit_row(uid: String, selected: bool, disabled: bool = false, dim := true,
		into: GridContainer = null) -> void:
	if into == null:
		_ensure_inset()
		into = rows_box
	var b := PanelContainer.new()
	b.name = "行"
	b.add_theme_stylebox_override("panel", _row_style(selected))
	b.custom_minimum_size = Vector2(44, 44)
	b.tooltip_text = state.unit_name(uid)
	b.mouse_filter = Control.MOUSE_FILTER_STOP
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if not disabled else Control.CURSOR_ARROW
	var done: bool = state != null and state.has_method("unit_phase_done") \
		and state.unit_phase_done(uid)
	# 通用表现：没被选中、或这一阶段已经行动完的单位，贴图压暗。
	if dim and (done or not selected):
		b.modulate = Color(0.36, 0.36, 0.36, 0.80)
	if not disabled:
		b.gui_input.connect(func(e):
			if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT and e.pressed:
				unit_pressed.emit(uid))
	into.add_child(b)
	var tex := _counter_texture(uid)
	if tex != null:
		var pic := TextureRect.new()
		pic.texture = tex
		pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		pic.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(pic)
	else:
		var badge := Label.new()
		badge.text = "%d-%d" % [state.printed_attack(uid), state.printed_defense(uid)]
		badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		badge.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		badge.add_theme_font_size_override("font_size", 9)
		badge.add_theme_color_override("font_color", Color(0.97, 0.91, 0.80))
		badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(badge)
	if selected:
		var tick := _label("✓", 8, C_AMBER)
		tick.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		tick.vertical_alignment = VERTICAL_ALIGNMENT_TOP
		tick.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(tick)


## 1.15：选中能耗的工兵/桥接单位时，算子格下面直接给作业按钮；不能作业就不出现。
## 按钮只发动作名，候选格边与掷骰都交给盘面。
func _engineer_buttons() -> void:
	if state == null or selected_unit == "" or state.setup_active:
		return
	var uid := selected_unit
	if state.phase != GameState.Phase.MOVEMENT:
		return
	if state.unit_side(uid) != state.active_side:
		return
	var st: Dictionary = state.unit_state.get(uid, {})
	if st.is_empty() or bool(st.get("dg", false)) or bool(st.get("moved", false)):
		return
	if float(st.get("mp_spent", 0.0)) > 0.01:
		return
	var kinds: Array = []
	if state.is_bridge_engineer(uid):
		kinds.append(["engineer_ferry", "渡口"])
	if state.is_bridging_unit(uid):
		kinds.append(["engineer_bridge", "桥"])
	if _own_ferry_at(str(st.get("hex", ""))):
		kinds.append(["engineer_down", "撤渡"])
	if kinds.is_empty():
		return
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 3)
	body.add_child(row)
	for k in kinds:
		var b := Button.new()
		b.text = str(k[1])
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = Vector2(0, 20)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_font_size_override("font_size", 8)
		b.add_theme_color_override("font_color", C_TEXT)
		b.add_theme_stylebox_override("normal", _style(C_PANEL, C_LINE, 5))
		b.add_theme_stylebox_override("hover", _style(Color(0.16, 0.21, 0.26, 1.0), C_AMBER, 5))
		b.add_theme_stylebox_override("pressed", _style(Color(0.10, 0.13, 0.17, 1.0), C_AMBER, 5))
		var act := str(k[0])
		b.pressed.connect(func(): action_pressed.emit(act))
		row.add_child(b)


## 1.10：选中可拆步的算子时给「守备队」按钮；能不能拆由作品层判定。
func _garrison_button() -> void:
	if state == null or selected_unit == "" or state.setup_active:
		return
	if state.profile == null or not state.profile.has_method("can_create_garrison"):
		return
	var chk: Dictionary = state.profile.can_create_garrison(state, selected_unit)
	if not bool(chk.get("ok", false)):
		return
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 3)
	body.add_child(row)
	var b := Button.new()
	b.text = "守备队"
	b.tooltip_text = "拆掉一步，在本格放一枚 2 步 0-2-0 守备队"
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 20)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_theme_font_size_override("font_size", 8)
	b.add_theme_color_override("font_color", C_TEXT)
	b.add_theme_stylebox_override("normal", _style(C_PANEL, C_LINE, 5))
	b.add_theme_stylebox_override("hover", _style(Color(0.16, 0.21, 0.26, 1.0), C_AMBER, 5))
	b.add_theme_stylebox_override("pressed", _style(Color(0.10, 0.13, 0.17, 1.0), C_AMBER, 5))
	b.pressed.connect(func(): action_pressed.emit("garrison"))
	row.add_child(b)


## 脚边有没有自己造的临时渡口：有才给「撤渡」。
func _own_ferry_at(hx: String) -> bool:
	if state == null or hx == "":
		return false
	for w in state.engineer_works:
		if str(w.get("kind", "")) != "ferry":
			continue
		if str(w.get("side", "")) != state.active_side:
			continue
		for sp in w.get("spans", []):
			for x in sp:
				if str(x) == hx:
					return true
	return false


func _rebuild() -> void:
	if content == null:
		return
	_clear()
	if barrage_target != "":
		_rebuild_barrage()
		return
	if selected_hex == "":
		return

	var side_name := ""
	if state != null and selected_units.size() > 0:
		side_name = state.side_name(state.unit_side(str(selected_units[0])))
	if stack_groups > 1:
		# 这一步只是"圈了哪几处堆叠"，还没点敌格：标题别写成指派窗，
		# 一处堆叠一行，A/B/C 与点开后的指派窗组号对得上。
		_header("堆叠", "STACK · %d 处" % stack_groups)
		_count_row("总战力 %.0f" % _stack_power(), "%d 单位" % selected_units.size())
		_stack_split_rows()
		reset_size()
		return
	elif entry_mode:
		_header("入场单位", "ENTRY · %s · %s" % [selected_hex, side_name])
		_count_row("战力 %.0f" % _stack_power(), "已选 %d" % maxi(0, active_units.size()))
	elif state != null and state.setup_active:
		_header("初设堆叠", "SETUP STACK · %s · %s" % [selected_hex, side_name])
		_count_row("战力 %.0f" % _stack_power(), "%d 单位" % selected_units.size())
	else:
		_header("堆叠", "STACK · %s · %s" % [selected_hex, side_name])
		_count_row("战力 %.0f" % _stack_power(), "已选 %d" % maxi(0, active_units.size()))
	for uid in selected_units:
		var is_sel: bool = active_units.has(str(uid))
		_unit_row(uid, is_sel, false)
	_engineer_buttons()
	_garrison_button()
	reset_size()


## 多堆叠：一处堆叠一行（左侧组号 + 这堆的算子），不把几处混排成一条。
func _stack_split_rows() -> void:
	var order: Array = []
	var by_hex := {}
	for uid in selected_units:
		var hx := str(state.unit_state.get(str(uid), {}).get("hex", ""))
		if not by_hex.has(hx):
			by_hex[hx] = []
			order.append(hx)
		by_hex[hx].append(str(uid))
	var letters := "ABCDEFGH"
	for i in order.size():
		var tag := str(letters[i]) if i < letters.length() else str(i + 1)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 3)
		body.add_child(row)
		var lead := _label(tag, 8, C_AMBER)
		lead.custom_minimum_size = Vector2(9, 0)
		lead.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		row.add_child(lead)
		var grid := GridContainer.new()
		grid.columns = 4
		grid.add_theme_constant_override("h_separation", 2)
		grid.add_theme_constant_override("v_separation", 2)
		row.add_child(grid)
		for uid in by_hex[order[i]]:
			_unit_row(str(uid), active_units.has(str(uid)), false, true, grid)


func _rebuild_barrage() -> void:
	_header("炮击目标", "BARRAGE TARGET · %s" % barrage_target)
	var target_card := PanelContainer.new()
	target_card.add_theme_stylebox_override("panel", _style(C_PANEL, C_LINE, 4))
	body.add_child(target_card)
	var tc := HBoxContainer.new()
	tc.add_theme_constant_override("separation", 5)
	target_card.add_child(tc)
	tc.add_child(_label("D %.0f" % state.defense_strength(barrage_target), 9, C_TEXT, "bold"))
	tc.add_child(_label("%d 单位 · %s" % [state.hex_units(barrage_target).size(),
		"/".join(state.terrain_names(barrage_target))], 8, C_MUTED))
	if barrage_candidates.is_empty():
		body.add_child(_label("没有可用的炮兵", 9, C_RED))
	else:
		for uid in barrage_candidates:
			# 候选池里都是本回合还能开火的炮：只用高亮边框标选中，不压暗。
			_unit_row(uid, barrage_picked.has(uid), false, false)
	if barrage_can_add_air:
		var air := CheckButton.new()
		air.text = "加入空袭"
		air.set_pressed_no_signal(barrage_air_selected)
		air.toggled.connect(func(_on): barrage_air_pressed.emit())
		body.add_child(air)
	_fire_button(not barrage_picked.is_empty())
	reset_size()


## 1.6e：选中的炮兵先全部交齐，再按确认键一次性依次结算。按钮上直接写清
## 这一下会打出几门炮，省掉另写的说明。
func _fire_button(enabled: bool) -> void:
	var b := Button.new()
	b.name = "炮击按钮"
	var n := barrage_picked.size()
	b.text = ("确认炮击 ×%d  →" % n) if enabled else "先选炮兵"
	b.disabled = not enabled
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 22)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_theme_font_size_override("font_size", 8)
	b.add_theme_stylebox_override("normal", _style(C_ACCENT, Color(0.694, 0.329, 0.227), 6))
	b.add_theme_stylebox_override("hover", _style(Color(0.56, 0.25, 0.16), Color(0.76, 0.38, 0.26), 6))
	b.add_theme_stylebox_override("pressed", _style(Color(0.40, 0.17, 0.11), Color(0.694, 0.329, 0.227), 6))
	b.add_theme_stylebox_override("disabled", _style(Color(0.14, 0.12, 0.10), C_INSET_LINE, 6))
	b.add_theme_color_override("font_color", Color(0.95, 0.91, 0.85))
	b.add_theme_color_override("font_disabled_color", C_DIM)
	b.pressed.connect(func(): fire_pressed.emit())
	body.add_child(b)


func _target_label() -> String:
	if state == null:
		return ""
	for uid in state.hex_units(barrage_target):
		if state.unit_side(uid) != state.active_side:
			return state.side_name(state.unit_side(uid))
	return "目标"


func set_context(hx: String, units: Array, primary: String, expanded: bool, groups := 1,
		active: Array = [], entry_window: bool = false) -> void:
	selected_hex = hx
	selected_units = units.duplicate()
	entry_mode = entry_window
	active_units = active.duplicate() if (not active.is_empty() or entry_mode) else selected_units.duplicate()
	selected_unit = primary
	stack_expanded = expanded
	stack_groups = maxi(1, groups)
	barrage_target = ""
	barrage_candidates.clear()
	barrage_picked.clear()
	_rebuild()


func set_barrage_target(target_hx: String, candidates: Array, chosen: Array,
		can_add_air: bool = false, air_selected: bool = false) -> void:
	barrage_target = target_hx
	barrage_candidates = candidates.duplicate()
	barrage_picked = chosen.duplicate()
	barrage_can_add_air = can_add_air
	barrage_air_selected = air_selected
	selected_hex = target_hx
	selected_units.clear()
	selected_unit = ""
	stack_expanded = false
	_rebuild()


func set_mode(value: String) -> void:
	mode = value


func refresh() -> void:
	_rebuild()
