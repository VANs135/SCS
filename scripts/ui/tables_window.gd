extends Control

## 「表格」窗：右上角设置菜单 → 表格。顶部一行页签，一页 = 该作印刷表里的一张表。
## 表名与表头按各作自己的图表库落地：四作的 TEC 列不一样（AFB 分苏/德 MP、FJ 单 MP 带备注、
## INS 是移动/战斗/弹幕/突袭/空降、Rostov 另有泥泞列），所以出表只认 data/works/<作> 的数据，
## 不套用别作的地形口径；CRT 四作同构（columns + rows），结果串原样印，代号在表下注里解释。
## 只看不用：本窗不参与任何规则判定。
## 非模态：窗只占右上角一小块、不做背景变暗，盘面照旧可点可看（一边查表一边决定打不打）；
## 窗只由玩家主动关闭（关闭键 / Esc），点窗外的地图不关也不挡。

signal closed

const TerrainNames = preload("res://scripts/core/terrain_names.gd")

const C_TEXT := Color(0.92, 0.89, 0.83)
const C_MUTED := Color(0.66, 0.61, 0.53)
const C_AMBER := Color(0.95, 0.72, 0.36)
const C_LINE := Color(0.40, 0.33, 0.22)
const C_ROW := Color(0.16, 0.14, 0.12, 0.55)

const HEAD_SIZE := 7.5
const CELL_SIZE := 7.5
## 列宽按内容实测（表头与各格文字量最宽的那个）再加这点留白；
## 上限只用来兜住 FJ 备注这类长句，超出的走 tooltip，不把整张表撑宽。
const CELL_PAD := 6.0
const COL_MAX := 148.0
const COL_MIN := 26.0

var _built := false
var _card: PanelContainer
var _title_label: Label
var _subtitle_label: Label
var _tabs: HBoxContainer
var _scroll: ScrollContainer
var _page_box: VBoxContainer
var _note_label: Label
var _close_button: Button
var _specs: Array = []
var _tab_buttons: Array = []
var _page := 0
var _fit_rev := 0
var _dragging := false
var _drag_off := Vector2.ZERO
## 玩家拖过窗就以拖到的位置为准（关窗再开回默认右上角）；(-1,-1) = 没拖过。
var _pinned := Vector2(-1.0, -1.0)
## 打开时同步量出的本作最宽一页的窗宽：用来定窗的左上角，保证换页时页签和表头不挪窝。
var _max_page_w := 0.0
## 量页宽时先别触发重排定位（这时窗还没摆好）。
var _measuring := false
## 本轮打开是否已经落过位：落位后换页保持左上角不动，没落位就按最宽一页贴右上角。
var _placed := false
## 该作的工作档案（可能为 null）：只用来给「炮击 / 空袭」页采样专规判定。
var _profile = null


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# 窗外一律透过去：不做背景压暗，盘面照旧能点、能看。
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	z_index = 130
	set_process_unhandled_input(true)
	visible = false
	_build()


func _build() -> void:
	if _built:
		return
	_built = true

	var card := PanelContainer.new()
	card.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	var card_style := StyleBoxFlat.new()
	card_style.bg_color = Color(0.098, 0.086, 0.075, 0.97)
	card_style.border_width_left = 1
	card_style.border_width_right = 1
	card_style.border_width_top = 1
	card_style.border_width_bottom = 1
	card_style.border_color = C_LINE
	card_style.set_corner_radius_all(6)
	card_style.shadow_color = Color(0, 0, 0, 0.45)
	card_style.shadow_size = 8
	card.add_theme_stylebox_override("panel", card_style)
	_card = card
	add_child(card)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 5)
	margin.add_theme_constant_override("margin_right", 5)
	margin.add_theme_constant_override("margin_top", 3)
	margin.add_theme_constant_override("margin_bottom", 3)
	card.add_child(margin)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 1)
	margin.add_child(root)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 5)
	# 标题行就是窗把手：按住拖走整张卡（页签、表体、关闭键各管各的）。
	head.mouse_filter = Control.MOUSE_FILTER_STOP
	head.mouse_default_cursor_shape = Control.CURSOR_DRAG
	head.gui_input.connect(_on_head_gui_input)
	root.add_child(head)

	var title_box := HBoxContainer.new()
	title_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_box.add_theme_constant_override("separation", 5)
	title_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(title_box)

	_title_label = Label.new()
	_title_label.text = "表格"
	_title_label.add_theme_font_size_override("font_size", 10)
	_title_label.add_theme_color_override("font_color", C_AMBER)
	_title_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title_box.add_child(_title_label)

	# 副标题与标题同一行：省一整行高度，留白只留字间那一点。
	_subtitle_label = Label.new()
	_subtitle_label.add_theme_font_size_override("font_size", 7)
	_subtitle_label.add_theme_color_override("font_color", C_MUTED)
	_subtitle_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_subtitle_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	title_box.add_child(_subtitle_label)

	_close_button = Button.new()
	_close_button.text = "关闭"
	_close_button.focus_mode = Control.FOCUS_NONE
	_close_button.flat = true
	_close_button.custom_minimum_size = Vector2(32, 16)
	_close_button.add_theme_font_size_override("font_size", 7.5)
	_close_button.add_theme_color_override("font_color", C_TEXT)
	_close_button.add_theme_color_override("font_hover_color", Color.WHITE)
	_close_button.pressed.connect(close)
	head.add_child(_close_button)

	var rule := ColorRect.new()
	rule.color = C_LINE
	rule.custom_minimum_size = Vector2(0, 1)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(rule)

	_tabs = HBoxContainer.new()
	_tabs.add_theme_constant_override("separation", 1)
	root.add_child(_tabs)

	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_scroll.mouse_filter = Control.MOUSE_FILTER_PASS
	root.add_child(_scroll)

	_page_box = VBoxContainer.new()
	_page_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_page_box.add_theme_constant_override("separation", 0)
	_scroll.add_child(_page_box)

	_note_label = Label.new()
	_note_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_note_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_note_label.add_theme_font_size_override("font_size", 6.5)
	_note_label.add_theme_color_override("font_color", C_MUTED)
	_note_label.add_theme_constant_override("line_spacing", 0)
	root.add_child(_note_label)


## data_dir = 该作 data/works/<作>/ 前缀；缺哪张表就不开哪一页。work_name 只写副标题。
## profile = 该作的工作档案：炮击 / 空袭页的判定按它的专规实现采样，不另写规则。
func open(data_dir: String, work_name: String = "", profile = null) -> void:
	if not _built:
		_build()
	# 防串作：档案必须是这作自己的档案，对不上就宁可不画炮击页，也不借别作的专规。
	if profile != null and _norm_dir(str(profile.data_dir)) != _norm_dir(data_dir):
		push_warning("表格窗：档案 %s 不属于 %s，忽略其专规" % [profile.data_dir, data_dir])
		profile = null
	_profile = profile
	_specs = _specs_from_dir(data_dir)
	if _specs.is_empty():
		return
	_subtitle_label.text = "印刷表格 · 中文"
	if work_name != "":
		_subtitle_label.text += " · " + work_name
	_rebuild_tabs()
	_dragging = false
	_pinned = Vector2(-1.0, -1.0)
	# 作废还没落地的旧适配，免得旧的一轮把摆好的窗又挪回去。
	_fit_rev += 1
	var was_open: bool = visible and _card != null and _card.visible
	# 先把各页同步排一遍量宽（只量宽不测高，宽是现成的），取最宽一页来定左上角：
	# 之后换页只改右/下边，页签和表头始终留在原地，不会换一页就挪到鼠标外面去。
	_measuring = true
	_max_page_w = 0.0
	for i in _specs.size():
		_show_page(i)
		_max_page_w = maxf(_max_page_w, _card.get_combined_minimum_size().x)
	_measuring = false
	# 刚打开时先透明到落位那一刻（不能设 visible=false：隐藏的子控件不参与排版，
	# 折行说明文字量不到高度，窗会被撑成一长条）。这样也不会先在左上角闪两帧。
	_placed = was_open
	if not was_open:
		_card.modulate = Color(1.0, 1.0, 1.0, 0.0)
	visible = true
	_show_page(0)


func close() -> void:
	if not visible:
		return
	visible = false
	closed.emit()


func page_count() -> int:
	return _specs.size()


func page_titles() -> Array:
	var out: Array = []
	for spec in _specs:
		out.append(str(spec.get("tab", spec.get("title", ""))))
	return out


func current_page() -> int:
	return _page


## 当前页的表头与行（测试和目检都从这里读，别去翻节点树）。
func page_table(index: int = -1) -> Dictionary:
	var i := _page if index < 0 else index
	if i < 0 or i >= _specs.size():
		return {}
	return _specs[i]


func show_page(index: int) -> void:
	if index >= 0 and index < _specs.size():
		_show_page(index)


# ---------------------------------------------------------------- layout
## 窗只占屏幕右上角一小块：宽按当前页内容收（不拉满屏），高按内容收、
## 超过八成就把超出的行交给滚动框。盘面既不变暗也不被整块挡住。
## 打开时按本作最宽一页摆好左上角；之后换页只让窗从右边/下边伸缩，页签和表头原地不动。
func _fit_card() -> void:
	if _card == null:
		return
	_fit_rev += 1
	var rev := _fit_rev
	await get_tree().process_frame
	await get_tree().process_frame
	if rev != _fit_rev or not visible or _card == null:
		return
	var vp := get_viewport_rect().size
	if vp.x <= 1.0 or vp.y <= 1.0:
		vp = Vector2(1280, 900)
	var cap_h := maxf(200.0, vp.y - 96.0)
	_scroll.custom_minimum_size.y = 0.0
	var fixed_h := _card.get_combined_minimum_size().y
	var rows_h := _page_box.get_combined_minimum_size().y
	var room := rows_h
	if fixed_h + rows_h > cap_h:
		# 行数多的那一页（FJ 地形 23 行）：只把滚动框压到剩下这点高度，
		# 窗高封在八成屏内，不会一路撑到屏幕底。
		room = maxf(60.0, cap_h - fixed_h)
	_scroll.custom_minimum_size.y = room
	var need := _card.get_combined_minimum_size()
	# 实际排出来的宽度可能比打开时量到的大一点（竖向滚动条），跟着记进最宽一页。
	_max_page_w = maxf(_max_page_w, need.x)
	var w := minf(need.x, vp.x - 24.0)
	var h := minf(need.y, cap_h)
	var left_x := _card.position.x
	_card.size = Vector2(w, h)
	if _pinned.x >= 0.0:
		_card.position = _clamp_pos(_pinned, vp)
	elif _placed and left_x > 0.0:
		# 换页：左上角留在原地，只从右/下边伸缩（超右边距才向左收）。
		_card.position = Vector2(
			clampf(left_x, 12.0, maxf(12.0, vp.x - w - 14.0)), 52.0)
	else:
		# 打开：按本作最宽的一页贴右上角，往后换到窄页也不挪左上角。
		var anchor_w := minf(_max_page_w, vp.x - 24.0)
		_card.position = Vector2(maxf(12.0, vp.x - anchor_w - 14.0), 52.0)
	_placed = true
	_card.modulate = Color(1.0, 1.0, 1.0, 1.0)


## 拖动时不许把窗拖出屏：至少留 44 宽的标题能抓回来。
func _clamp_pos(p: Vector2, vp: Vector2) -> Vector2:
	var w := _card.size.x if _card != null else 0.0
	var h := _card.size.y if _card != null else 0.0
	var keep := minf(44.0, w)
	return Vector2(
		clampf(p.x, keep - w, maxf(keep - w, vp.x - keep)),
		clampf(p.y, 0.0, maxf(0.0, vp.y - minf(24.0, h))))


## 标题行上的拖动：按下记下抓点偏移，移动时整卡跟着鼠标走。
func _on_head_gui_input(event: InputEvent) -> void:
	if _card == null:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			_dragging = true
			_drag_off = get_global_mouse_position() - _card.global_position
		else:
			_dragging = false
		accept_event()
	elif event is InputEventMouseMotion and _dragging:
		_move_card_to(get_global_mouse_position() - _drag_off)
		accept_event()


func _move_card_to(global_top_left: Vector2) -> void:
	if _card == null:
		return
	var vp := get_viewport_rect().size
	var local := global_top_left - global_position
	_pinned = _clamp_pos(local, vp)
	_card.position = _pinned


## 测试与外部摆位用：直接给窗的左上角（本控件坐标系）。
func move_card_to(pos: Vector2) -> void:
	if _card == null:
		return
	var vp := get_viewport_rect().size
	_pinned = _clamp_pos(pos, vp)
	_card.position = _pinned


func card_position() -> Vector2:
	return _card.position if _card != null else Vector2.ZERO


func _rebuild_tabs() -> void:
	for c in _tabs.get_children():
		_tabs.remove_child(c)
		c.queue_free()
	_tab_buttons = []
	for i in _specs.size():
		var spec: Dictionary = _specs[i]
		var b := Button.new()
		b.text = str(spec.get("tab", spec.get("title", "")))
		b.focus_mode = Control.FOCUS_NONE
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		# 页签行高按好点来定：旧版只有字高（13px），鼠标稍一偏就点空。
		b.custom_minimum_size = Vector2(0, 18)
		b.add_theme_font_size_override("font_size", 8)
		b.pressed.connect(_show_page.bind(i))
		_tabs.add_child(b)
		_tab_buttons.append(b)
	_restyle_tabs()


func _restyle_tabs() -> void:
	for i in _tab_buttons.size():
		var b: Button = _tab_buttons[i]
		if b == null or not is_instance_valid(b):
			continue
		var active := i == _page
		var style := StyleBoxFlat.new()
		style.bg_color = C_LINE if active else Color(0.13, 0.115, 0.10, 0.75)
		style.border_color = C_AMBER if active else Color(C_LINE, 0.55)
		style.set_border_width_all(1)
		style.set_corner_radius_all(3)
		style.content_margin_left = 3
		style.content_margin_right = 3
		style.content_margin_top = 0
		style.content_margin_bottom = 0
		b.add_theme_stylebox_override("normal", style)
		var hover := style.duplicate() as StyleBoxFlat
		hover.bg_color = C_LINE.lightened(0.12) if active else C_LINE.darkened(0.15)
		b.add_theme_stylebox_override("hover", hover)
		b.add_theme_stylebox_override("pressed", hover)
		b.add_theme_color_override("font_color", Color(1.0, 0.96, 0.88) if active else C_MUTED)
		b.add_theme_color_override("font_hover_color", Color(1.0, 0.96, 0.88))


func _show_page(index: int) -> void:
	if index < 0 or index >= _specs.size():
		return
	_page = index
	_restyle_tabs()
	for c in _page_box.get_children():
		_page_box.remove_child(c)
		c.queue_free()
	var spec: Dictionary = _specs[index]
	var header: Array = spec.get("header", [])
	var widths: Array = spec.get("widths", [])
	var rows: Array = spec.get("rows", [])
	# 列宽按内容实测：每列取表头与各格文字里最宽的那个，只加一点内边距，
	# 不留整块空白（玩家要一边看表一边点盘面，窗越窄越好）。
	var tight := _tight_widths(header, rows, widths)
	_page_box.add_child(_make_row(header, tight, true))
	for i in rows.size():
		_page_box.add_child(_make_row(rows[i], tight, false, i % 2 == 1))
	var notes: Array = spec.get("notes", [])
	_note_label.text = "\n".join(PackedStringArray(notes))
	if _scroll != null:
		_scroll.scroll_vertical = 0
	if visible and not _measuring:
		_fit_card()


## 实测列宽：表头与各格都用同一字号量一遍，取最宽再补 CELL_PAD。
## fallback 只是列数下限的兜底（列数以备料列/表头列数取大者）。
func _tight_widths(header: Array, rows: Array, fallback: Array) -> Array:
	var font := ThemeDB.fallback_font
	var cols: int = maxi(header.size(), (fallback as Array).size() if not fallback.is_empty() else 0)
	for row in rows:
		cols = maxi(cols, (row as Array).size())
	var out: Array = []
	for i in cols:
		var widest := 0.0
		if i < header.size():
			widest = font.get_string_size(str(header[i]), HORIZONTAL_ALIGNMENT_LEFT, -1, HEAD_SIZE).x
		for row in rows:
			var arr: Array = row
			if i < arr.size():
				widest = maxf(widest, font.get_string_size(
					str(arr[i]), HORIZONTAL_ALIGNMENT_LEFT, -1, CELL_SIZE).x)
		out.append(clampf(widest + CELL_PAD, COL_MIN, COL_MAX))
	return out


func _make_row(cells: Array, widths: Array, is_head: bool, striped: bool = false) -> Control:
	var holder := PanelContainer.new()
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if is_head or striped:
		var bg := StyleBoxFlat.new()
		bg.bg_color = C_ROW if not is_head else Color(0.20, 0.165, 0.115, 0.92)
		bg.set_corner_radius_all(2)
		bg.content_margin_left = 1
		bg.content_margin_right = 1
		bg.content_margin_top = 0
		bg.content_margin_bottom = 0
		holder.add_theme_stylebox_override("panel", bg)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 5)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.add_child(row)
	for i in cells.size():
		var w: float = float(widths[i]) if i < widths.size() else 64.0
		var label := Label.new()
		label.text = str(cells[i])
		label.custom_minimum_size = Vector2(w, 0)
		label.size_flags_horizontal = Control.SIZE_FILL
		label.add_theme_font_size_override("font_size", HEAD_SIZE if is_head else CELL_SIZE)
		label.add_theme_color_override("font_color", C_AMBER if is_head else C_TEXT)
		if not is_head:
			# 塞不下的格子改成折行，不把字截掉（长备注只多占一行，窗不加宽）。
			var need := label.get_theme_default_font().get_string_size(
				label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, CELL_SIZE).x
			if need > w - 2.0:
				label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			else:
				label.clip_text = true
			label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			var tip := str(cells[i]).strip_edges()
			if tip.length() > 0:
				label.tooltip_text = tip
		row.add_child(label)
	return holder


func _unhandled_input(event: InputEvent) -> void:
	if visible and event.is_action_pressed("ui_cancel"):
		close()
		get_viewport().set_input_as_handled()


# ---------------------------------------------------------------- 表数据 → 页面
func _load_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var text := f.get_as_text()
	f.close()
	var parsed = JSON.parse_string(text)
	return parsed if parsed is Dictionary else {}


func _specs_from_dir(dir: String) -> Array:
	var out: Array = []
	var tec := _load_json(dir + "tec.json")
	if not tec.is_empty():
		var tec_spec := _tec_spec(tec)
		tec_spec["source"] = dir + "tec.json"
		out.append(tec_spec)
	var crt := _load_json(dir + "crt.json")
	if not crt.is_empty():
		var crt_spec := _crt_spec(crt)
		crt_spec["source"] = dir + "crt.json"
		out.append(crt_spec)
	var barrage := _barrage_spec()
	if not barrage.is_empty():
		barrage["source"] = _norm_dir(str(_profile.data_dir)) + "（专规实现）"
		out.append(barrage)
	return out


## 取该页的数据来源（测试用来核「每作只读自己那份资源」）。
func page_source(index: int = -1) -> String:
	var i := _page if index < 0 else index
	if i < 0 or i >= _specs.size():
		return ""
	return str((_specs[i] as Dictionary).get("source", ""))


func _norm_dir(dir: String) -> String:
	var s := dir.strip_edges()
	if not s.ends_with("/"):
		s += "/"
	return s


## 炮击 / 空袭表：按该作专规的实际实现逐格采样，不是另抄一张表。
## 列 = 炮击（空袭）值 1–6，行 = 骰点 1–6；地形修正加到骰点上。
func _barrage_spec() -> Dictionary:
	if _profile == null or not _profile.has_method("barrage_table_kind"):
		return {}
	var kind := str(_profile.barrage_table_kind())
	if kind == "":
		return {}
	var header: Array = ["骰点（含修正）"]
	var widths: Array = [96.0]
	for value in range(1, 7):
		header.append("值 %d" % value)
		widths.append(54.0)
	var rows: Array = []
	for roll in range(1, 7):
		var cells: Array = [str(roll)]
		for value in range(1, 7):
			var probe := _barrage_probe(kind, value, roll)
			var text := "—"
			if bool(probe.get("dg", false)):
				text = "DG"
				if bool(probe.get("step", false)):
					text = "DG·步"
			cells.append(text)
		rows.append(cells)
	var notes: Array = ["列 = 炮击值（空袭值），行 = 1d6 + 地形修正；值大于 6 时整表全 DG。"]
	notes.append_array(_profile.barrage_table_notes())
	return {
		"tab": "空袭表" if kind == "air" else "炮击表",
		"title": "空袭判定表" if kind == "air" else "炮击判定表",
		"header": header,
		"widths": widths,
		"rows": rows,
		"notes": notes,
	}


## 取该作自己的判定（各作专规实现），不在此另写规则。
func _barrage_probe(kind: String, value: int, roll: int) -> Dictionary:
	if not _profile.has_method("barrage_table_cell"):
		return {}
	return _profile.barrage_table_cell(kind, value, roll, 0)


## 四作 TEC 是两种落法：AFB/FJ 用 rows[] 固定列，INS/Rostov 用 terrains{} 嵌套。
## 表头与列数跟着数据自己的列定义走，不把某一作的地形口径套到别作上。
func _tec_spec(tec: Dictionary) -> Dictionary:
	if tec.has("rows"):
		var rows_any: Array = tec.get("rows", [])
		if not rows_any.is_empty() and (rows_any[0] as Dictionary).has("mp_soviet"):
			return _tec_rows_afb(tec)
		return _tec_rows_fj(tec)
	if tec.has("columns_zh"):
		return _tec_nested_ins(tec)
	return _tec_nested_ros(tec)


func _tec_rows_afb(tec: Dictionary) -> Dictionary:
	var rows: Array = []
	for row in tec.get("rows", []):
		if not row is Dictionary:
			continue
		rows.append([
			_terrain(str(row.get("terrain", ""))),
			_mp_text(str(row.get("mp_soviet", ""))),
			_mp_text(str(row.get("mp_german", ""))),
			_combat_text(str(row.get("combat", ""))),
			_barrage_text(str(row.get("barrage", ""))),
			_yes_no(row.get("overrun", "")),
		])
	var notes: Array = [
		"P = 禁止通行（非空运单位除经渡口 / 道路 / 铁路外不得跨该格边，也不得跨该格边攻击）；ot = 依格内其他地形取价（窄列写作「依格内」）；+n = 在该格消耗上再加 n 点。",
		"战斗栏：左移 n 列 = 该地形向守方移 n 列；攻 ×½ = 攻方战力减半；— = 无效果。",
		"炮击栏的 +1 / −1 加到炮击掷骰上，不加到战斗掷骰上。",
	]
	return {
		"tab": "地形效果",
		"title": "地形效果表",
		"header": ["地形类型", "苏军 MP", "德军 MP", "战斗", "炮击", "突袭"],
		"widths": [96.0, 66.0, 66.0, 84.0, 46.0, 56.0],
		"rows": rows,
		"notes": notes,
	}


func _tec_rows_fj(tec: Dictionary) -> Dictionary:
	var rows: Array = []
	for row in tec.get("rows", []):
		if not row is Dictionary:
			continue
		var memo: Array = []
		var mp_note := str(row.get("mp_note", "") if row.get("mp_note") != null else "")
		if mp_note == "P for Armor":
			memo.append("装甲禁止通行")
		elif mp_note != "":
			memo.append(mp_note)
		var combat_note := str(row.get("combat_note", "") if row.get("combat_note") != null else "")
		if combat_note == "No Overruns":
			memo.append("不可突袭")
		elif combat_note == "in Overrun":
			memo.append("仅突袭时适用")
		elif combat_note.begins_with("Dx1/4 when the defender"):
			memo.append("守方在该格时守 ×¼；攻方自该格进攻时攻 ×¼")
		elif combat_note != "":
			memo.append(combat_note)
		rows.append([
			_terrain(str(row.get("terrain", ""))),
			_mp_text(str(row.get("mp", ""))),
			_combat_text(str(row.get("combat", ""))),
			_barrage_text(str(row.get("barrage", "") if row.get("barrage") != null else "")),
			"；".join(PackedStringArray(memo)) if not memo.is_empty() else "—",
		])
	var notes: Array = [
		"P = 禁止通行；ot = 依格内其他地形（窄列写作「依格内」）；1/3、1/2 = 该段的移动消耗；+n = 在该格消耗上再加 n 点。",
		"战斗栏：守 ×n = 守方战力 ×n；攻 ×½ / ×¼ = 攻方战力折半 / 取四分之一；— / ne = 无效果。",
		"炮击栏的 ±n DRM 加到炮击（含空中弹幕）掷骰上。",
	]
	return {
		"tab": "地形效果",
		"title": "地形效果表",
		"header": ["地形类型", "移动", "战斗", "炮击", "备注"],
		"widths": [104.0, 58.0, 66.0, 54.0, 236.0],
		"rows": rows,
		"notes": notes,
	}


func _tec_nested_ins(tec: Dictionary) -> Dictionary:
	var rows: Array = []
	for key in tec.get("terrains", {}):
		var rec: Dictionary = tec["terrains"][key]
		if not rec is Dictionary:
			continue
		rows.append([
			_terrain(str(rec.get("terrain", key))),
			_ins_mp(rec.get("mp", {})),
			_ins_combat(rec.get("combat", {})),
			_ins_barrage(rec.get("barrage", {})),
			_ins_overrun(rec.get("overrun", {})),
			_ins_air_drop(rec.get("air_drop", {})),
		])
	var notes: Array = [
		"P = 禁止通行（除沿道路外不得移动与战斗；被迫进入无道路的该地形者消灭）。ot = 依格内其他地形（窄列写作「依格内」）。NE = 无效果。",
		"A ×½ = 攻方战力减半；跨格边桥进攻时改按 A ×½（注 a）。",
		"注 a：跨格边桥进攻按 A ×½；全格桥见注 c。",
		"注 b：−1 只用于炮兵弹幕，空中弹幕不吃这个 −1。",
		"注 c：只从全格桥格打出去按左移 2 列；桥格部队与该岸部队合击按左移 1 列；不在桥格、沿路打进桥格的攻方按右移 1 列。",
		"注 d：印面 MA 小于 8 或装备 DUKW 用 2；MA 为 8 及以上且无 DUKW 用 5。",
		"注 e：装备 DUKW 的单位按该格位的第二个数值（+1）计移动，未装备的按 +2。",
		"注 f：突袭圩田格允许发起，但除左移 1 列外再加 A ×½。",
	]
	return {
		"tab": "地形效果",
		"title": "地形效果表",
		"header": ["地形类型", "移动 MP", "对战斗的影响", "对弹幕的影响", "可突袭", "空降等级"],
		"widths": [104.0, 104.0, 96.0, 62.0, 48.0, 52.0],
		"rows": rows,
		"notes": notes,
	}


func _tec_nested_ros(tec: Dictionary) -> Dictionary:
	var rows: Array = []
	for key in tec.get("terrains", {}):
		var rec: Dictionary = tec["terrains"][key]
		if not rec is Dictionary:
			continue
		rows.append([
			_terrain(str(rec.get("terrain", key))),
			_ros_mp(rec.get("mp", {})),
			_ros_mp(rec.get("mp_mud", {})),
			_ros_text(str(rec.get("combat", ""))),
			_barrage_text(str(rec.get("barrage", ""))),
			_yes_no(rec.get("overrun", "")),
		])
	var notes: Array = [
		"移动 / 泥泞移动两列是进该格的消耗；禁止通行 = 不可进；依格内 = 依格内其他地形取值；+n = 在该格消耗上再加 n 点。",
		"战斗栏：左移 n 列 = 该地形向守方移 n 列；攻 ×½ = 攻方战力减半；— = 无效果。",
		"方括号 [n] 与注 (a)(b)(c) 按规则书地形效果表原印，本表只照库内格位取值、不改印面口径。",
	]
	return {
		"tab": "地形效果",
		"title": "地形效果表",
		"header": ["地形类型", "移动", "泥泞移动", "战斗", "炮击", "突袭"],
		"widths": [92.0, 60.0, 68.0, 104.0, 46.0, 56.0],
		"rows": rows,
		"notes": notes,
	}


## 战斗表：四作同构（columns[0] = die，其余是战力比列），结果串原样印，代号在注里解释。
func _crt_spec(crt: Dictionary) -> Dictionary:
	var cols: Array = crt.get("columns", [])
	var header: Array = ["骰点"]
	var widths: Array = [30.0]
	for i in cols.size():
		if i == 0:
			continue
		header.append(_odds(str(cols[i])))
		widths.append(58.0)
	var rows: Array = []
	for row in crt.get("rows", []):
		if not row is Dictionary:
			continue
		var cells: Array = [_whole(row.get("die", ""))]
		for i in cols.size():
			if i == 0:
				continue
			cells.append(_dash(str(row.get(str(cols[i]), ""))))
		rows.append(cells)
	var notes: Array = [
		"两骰求和（+ DRM）查行、按修正后的战力比查列。",
		"A# = 攻方损 # 步；D# = 守方损 # 步；r# = 守方退 # 格；d# = 替代结果时守方追加损失。",
		"战力比不足表列最低值时按规则直接记 A1，不查表。",
	]
	return {
		"tab": "战斗表",
		"title": "战斗结果表",
		"header": header,
		"widths": widths,
		"rows": rows,
		"notes": notes,
	}


# ---------------------------------------------------------------- 单元格中文
func _terrain(raw: String) -> String:
	var s := raw.strip_edges()
	if s.begins_with("Ferry (hex "):
		var inner := s.substr(11).strip_edges()
		if inner.ends_with(")"):
			inner = inner.substr(0, inner.length() - 1)
		return "渡口（%s 格）" % inner
	return TerrainNames.zh(s)


func _mp_text(raw: String) -> String:
	var s := raw.strip_edges()
	match s:
		"":
			return "—"
		"-":
			return "—"
		"P":
			return "禁止通行"
		"ot":
			return "依格内"
		"All":
			return "全部"
		"as printed":
			return "按印值"
	if s.begins_with("+"):
		return "额外 %s" % s
	return s


func _combat_text(raw: String) -> String:
	var s := raw.strip_edges()
	match s:
		"":
			return "—"
		"-":
			return "—"
		"ot":
			return "依格内其他地形"
		"NE":
			return "无效果"
		"ne":
			return "无效果"
		"P":
			return "禁止通行"
		"Left 1 Shift":
			return "左移 1 列"
		"Left 2 Shift":
			return "左移 2 列"
		"Right 1 Shift":
			return "右移 1 列"
		"Left 1 Shift & Alternate Result":
			return "左移 1 列 · 替代结果"
		"A x ½":
			return "攻 ×½"
		"A x1/2":
			return "攻 ×½"
		"Ax1/2":
			return "攻 ×½"
		"A x1/4":
			return "攻 ×¼"
		"Ax1/4":
			return "攻 ×¼"
		"x1/4":
			return "×¼"
		"Dx2":
			return "守 ×2"
		"Dx3":
			return "守 ×3"
		"Dx4":
			return "守 ×4"
	if s.begins_with("P("):
		# ROS 主要河流：禁止通行 + 跨格边进攻减半。
		var alt := "禁止通行"
		if s.find("[Ax1/2]") >= 0:
			alt += "（跨格边攻 ×½）"
		if s.find("(b)") >= 0:
			alt += " 注 b"
		return alt
	if s.begins_with("+"):
		return "格内 %s" % s
	if s.begins_with("-"):
		return "格内 %s" % s
	return s


func _barrage_text(raw: String) -> String:
	var s := raw.strip_edges()
	if s == "" or s == "-":
		return "—"
	if s.begins_with("+"):
		return "修正 %s" % s
	if s.begins_with("-"):
		return "修正 %s" % s
	return s


func _yes_no(value) -> String:
	if value is bool:
		return "可" if value else "不可"
	var s := str(value).strip_edges()
	match s:
		"":
			return "—"
		"true", "Yes":
			return "可"
		"false", "No":
			return "不可"
		"ot":
			return "依格内"
	return s


func _ins_mp(mp) -> String:
	if not mp is Dictionary:
		return "—"
	var kind := str(mp.get("kind", ""))
	var value = mp.get("value", 0)
	match kind:
		"flat":
			return _num(value)
		"fraction":
			return str(mp.get("raw", "")).strip_edges()
		"add":
			var extra := "额外 +%s" % _num(value)
			if mp.has("dukw_value"):
				extra += "（注 e）"
			return extra
		"other_terrain":
			return "依格内其他地形"
		"prohibited":
			var p := "禁止通行"
			if mp.has("dukw_value"):
				p += "（注 e）"
			return p
		"special":
			var sp := "%s ／ %s（注 d）" % [_num(value), _num(mp.get("high_ma_value", value))]
			return sp
	return _raw_line(str(mp.get("raw", "")))


func _ins_combat(combat) -> String:
	if not combat is Dictionary:
		return "—"
	if bool(combat.get("prohibited", false)):
		return "禁止通行"
	var parts: Array = []
	var shift := int(combat.get("shift", 0))
	if shift < 0:
		parts.append("左移 %d 列" % absi(shift))
	elif shift > 0:
		parts.append("右移 %d 列" % shift)
	if bool(combat.get("attacker_half", false)):
		parts.append("攻 ×½")
	if bool(combat.get("alternate", false)):
		parts.append("替代结果")
	if not parts.is_empty():
		return " · ".join(PackedStringArray(parts))
	var raw := str(combat.get("raw", "")).strip_edges()
	if raw == "NE" or raw == "ne":
		return "无效果"
	if raw == "ot":
		return "依格内其他地形"
	if raw == "-":
		return "—"
	return _raw_line(raw)


func _ins_barrage(barrage) -> String:
	if not barrage is Dictionary:
		return "—"
	var mod := int(barrage.get("mod", 0))
	if mod > 0:
		return "修正 +%d" % mod
	if mod < 0:
		return "修正 %d" % mod
	var raw := str(barrage.get("raw", "")).strip_edges()
	if raw == "" or raw == "-":
		return "—"
	return _raw_line(raw)


func _ins_overrun(overrun) -> String:
	if not overrun is Dictionary:
		return "—"
	var raw := str(overrun.get("raw", "")).strip_edges()
	if bool(overrun.get("allowed", false)):
		return "可"
	if raw == "ot" or int(overrun.get("state", -1)) == -1:
		return "依格内"
	if raw.begins_with("No"):
		return "不可"
	return _raw_line(raw)


func _ins_air_drop(air) -> String:
	if not air is Dictionary:
		return "—"
	var level := int(air.get("level", -1))
	if level >= 0:
		return str(level)
	var raw := str(air.get("raw", "")).strip_edges()
	if raw == "ot" or level == -1:
		return "依格内"
	return _raw_line(raw)


## 结构化字段不够用的那几格：截一行，把库存里的英文短语折成中文。
func _raw_line(raw: String) -> String:
	var s := raw.replace("\r", "").strip_edges()
	var lines := s.split("\n", false)
	var first := lines[0].strip_edges() if not lines.is_empty() else s
	var map := {
		"P w/o road": "无路时禁止通行",
		"See 1.14.": "见 1.14",
		"MPh only.": "只在移动阶段",
		"4 units max.": "最多 4 个单位",
		"See note a.": "见注 a",
	}
	if map.has(first):
		first = str(map[first])
	if first.begins_with("P w/o road"):
		first = "无路时禁止通行"
	return first


func _ros_mp(mp) -> String:
	if not mp is Dictionary:
		return "—"
	var kind := str(mp.get("kind", ""))
	var raw := str(mp.get("raw", "")).strip_edges()
	match kind:
		"flat":
			if raw.contains("[") or raw.contains("("):
				return _ros_text(raw)
			return _num(mp.get("value", 0))
		"fraction":
			return raw
		"add":
			return "额外 %s" % raw
		"other_terrain":
			return "依格内"
		"prohibited":
			return "禁止通行"
	return _ros_text(raw)


## ROS 印面格位带字母注与方括号（如 "4 [2](a)"、"P [+2]"、"P(b) [Ax1/2]"）。
## 只把可解读的词换中文，注字母与方括号数字照印，不替规则书猜含义。
func _ros_text(raw: String) -> String:
	var s := raw.strip_edges()
	if s == "" or s == "-":
		return "—"
	var out := s
	out = out.replace("Ax1/2", "攻 ×½").replace("Ax1/4", "攻 ×¼")
	out = out.replace("A x1/2", "攻 ×½").replace("A x1/4", "攻 ×¼")
	var nota := RegEx.new()
	nota.compile("\\(([a-z])\\)")
	out = nota.sub(out, "（注 $1）", true)
	var re_shift := RegEx.new()
	re_shift.compile("(Left|Right) (\\d) Shift")
	var m := re_shift.search(out)
	while m != null:
		var word := ""
		if m.get_string(1) == "Left":
			word = "左移 %s 列" % m.get_string(2)
		else:
			word = "右移 %s 列" % m.get_string(2)
		out = out.substr(0, m.get_start()) + word + out.substr(m.get_end())
		m = re_shift.search(out)
	var re_ot := RegEx.new()
	re_ot.compile("(?<![A-Za-z])ot(?![A-Za-z])")
	out = re_ot.sub(out, "依格内", true)
	if out.begins_with("P"):
		out = "禁止通行" + out.substr(1)
	return out.strip_edges()


func _dash(raw: String) -> String:
	var s := raw.strip_edges()
	return "—" if s == "-" or s == "" else s


func _odds(raw: String) -> String:
	var s := raw.strip_edges()
	if s.ends_with("+"):
		return s.substr(0, s.length() - 1).strip_edges() + " 及以上"
	if s.ends_with(" or more"):
		return s.substr(0, s.length() - 8).strip_edges() + " 及以上"
	if s.ends_with(" or less"):
		return s.substr(0, s.length() - 7).strip_edges() + " 及以下"
	return s


## JSON 数字在 Godot 里落地是 float，整数要按整数印（骰点 5，不是 5.0）。
func _whole(value) -> String:
	return _num(value)


func _num(value) -> String:
	if value is int:
		return str(value)
	if value is float:
		var f := float(value)
		if is_equal_approx(f, roundf(f)):
			return str(int(roundf(f)))
		return str(f)
	return str(value)

