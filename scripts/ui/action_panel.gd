class_name ActionPanel
extends PanelContainer

const VictoryBadge = preload("res://scripts/ui/victory_badge.gd")
var victory_marks := {}
## 当前作品各方的状态标记贴图（status[side][tag]，目前用于 DG）。
var status_marker_textures: Dictionary = {}
## FJ 装载/携带时贴在主算子上的缩略图列表：uid -> [{uid, anchor}]。
var carried_badges: Dictionary = {}


signal action_pressed(action: String)
signal unit_pressed(uid: String)
## 右键堆叠窗里的主单位：和盘面右键同一套作品动作（上车/下车/黄金等）。
signal unit_context(uid: String, at: Vector2)
signal fire_pressed
signal standing_pressed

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
## 作品层给出的可见行：FJ 的卡车/乘客/黄金并进一组后只留主图这一行。
var display_units: Array = []
## 本阶段规则上不能行动的单位：uid -> 拦截原因。贴图压暗且不可点选。
var blocked_units: Dictionary = {}
var selected_unit := ""
var stack_expanded := false
## 堆叠窗右上角的作品堆叠上限；入场单位窗口不写，A 区可豁免。
var stack_limit_text := ""
## 入场区不是普通堆叠：标题写“入场单位”，active_units 可为空，让玩家
## 先看到整批、默认不勾选，自己挑一枚或几枚再移动。
var entry_mode := false
var barrage_target := ""
var barrage_candidates: Array = []
var barrage_picked: Array = []
## 1.6b/1.6e：目标已宣布、尚未掷骰的联机两段炮击窗。
var barrage_pending := false
var barrage_pending_locked := false
var barrage_pending_aux: Dictionary = {}
## 这一格能并进炮击的空军项（一枚空袭标记一项），和炮兵同列表多选。
var barrage_air_picks: Array = []
## 当前选中的炮里，按 1.7b 可以布设持续炮击（预设炮火）的 uid。
var standing_ready: Array = []
var air_tex: Texture2D = null
var air_rating := 0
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


func _header(title: String, _subtitle: String = "", limit_text: String = "") -> void:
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
	# 右上角补本作品的堆叠上限，超堆叠结算前看一眼就能想起上限。
	if limit_text != "":
		var lim := _label(limit_text, 9, C_AMBER, "bold")
		lim.size_flags_horizontal = Control.SIZE_SHRINK_END
		lim.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		row.add_child(lim)
	var close := Button.new()
	close.text = "×"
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
	var face: Dictionary = state.unit_state.get(uid, {})
	# 战俘和卸货船翻面不损步。标记也可能直接给出 res:// 路径。
	if face.get("face_back", false) or face.get("step_loss", false):
		var back := str(def.get("back_image", "")).get_file().get_basename()
		if back != "" and counter_textures.has(back):
			return counter_textures[back] as Texture2D
	var front := str(def.get("image", "")).get_file().get_basename()
	return counter_textures.get(front, null) as Texture2D


func _mark_counter(pic: Control, uid: String) -> void:
	if not victory_marks.has(uid):
		return
	var star := VictoryBadge.new()
	star.rank = int(victory_marks[uid])
	star.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pic.add_child(star)
	star.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


## 混乱（DG）：把作品自己的 DG 标记图盖在算子左上角，堆叠栏和盘面用同一张；
## 找不到贴图时画黑底白字 DG 角标，不再用只有颜色差别的遮罩。
func _mark_status(host: Control, uid: String, mark_size: float, inset: float = 0.0) -> void:
	if state == null or host == null or not state.has_method("is_dg") or not state.is_dg(uid):
		return
	var side := str(state.unit_side(uid))
	var per = status_marker_textures.get(side, {})
	var tex: Texture2D = per.get("dg", null) if per is Dictionary else null
	if tex != null:
		var mark := TextureRect.new()
		mark.name = "混乱标记"
		mark.texture = tex
		mark.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		mark.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		mark.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
		mark.anchor_left = 0.0
		mark.anchor_top = 0.0
		mark.anchor_right = 0.0
		mark.anchor_bottom = 0.0
		mark.offset_left = inset
		mark.offset_top = inset
		mark.offset_right = inset + mark_size
		mark.offset_bottom = inset + mark_size
		mark.set_meta("uid", uid)
		host.add_child(mark)
		return
	var tag := Panel.new()
	tag.name = "混乱标记"
	tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var ts := StyleBoxFlat.new()
	ts.bg_color = Color(0.05, 0.06, 0.07, 0.96)
	ts.border_width_left = 1
	ts.border_width_right = 1
	ts.border_width_top = 1
	ts.border_width_bottom = 1
	ts.border_color = Color(0.95, 0.78, 0.38, 0.96)
	ts.corner_radius_top_left = 2
	ts.corner_radius_top_right = 2
	ts.corner_radius_bottom_left = 2
	ts.corner_radius_bottom_right = 2
	tag.add_theme_stylebox_override("panel", ts)
	tag.anchor_left = 0.0
	tag.anchor_top = 0.0
	tag.anchor_right = 0.0
	tag.anchor_bottom = 0.0
	tag.offset_left = inset
	tag.offset_top = inset
	tag.offset_right = inset + mark_size
	tag.offset_bottom = inset + mark_size
	tag.set_meta("uid", uid)
	host.add_child(tag)
	var lbl := Label.new()
	lbl.text = "DG"
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl.add_theme_font_size_override("font_size", int(round(maxf(7.0, mark_size * 0.48))))
	lbl.add_theme_color_override("font_color", Color(1.0, 0.94, 0.76))
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tag.add_child(lbl)
	lbl.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


## FJ 装载/携带缩略：贴在堆叠栏主算子右下角，最多 3 枚；与盘面缩略一致。
func _mark_carried(host: Control, uid: String, host_size: float, inset: float = 1.0) -> void:
	if state == null or host == null or carried_badges.is_empty():
		return
	var raw_list = carried_badges.get(uid, [])
	if not (raw_list is Array) or raw_list.is_empty():
		return
	var badges: Array = raw_list
	var shown := mini(badges.size(), 3)
	var bw := maxf(9.0, host_size * 0.31)
	var gap := maxf(1.0, host_size * 0.025)
	for i in shown:
		var item = badges[i]
		var child_uid := str(item.get("uid", "")) if item is Dictionary else str(item)
		if child_uid == "":
			continue
		var box := Panel.new()
		box.name = "携带缩略%d" % i
		box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var st := StyleBoxFlat.new()
		st.bg_color = Color(0.05, 0.04, 0.03, 0.96)
		st.border_width_left = 1
		st.border_width_right = 1
		st.border_width_top = 1
		st.border_width_bottom = 1
		st.border_color = C_AMBER
		st.corner_radius_top_left = 2
		st.corner_radius_top_right = 2
		st.corner_radius_bottom_left = 2
		st.corner_radius_bottom_right = 2
		box.add_theme_stylebox_override("panel", st)
		box.anchor_left = 1.0
		box.anchor_right = 1.0
		box.anchor_top = 1.0
		box.anchor_bottom = 1.0
		var off := inset + float(i) * (bw + gap)
		box.offset_right = -off
		box.offset_left = -off - bw
		box.offset_bottom = -inset
		box.offset_top = -inset - bw
		box.set_meta("uid", child_uid)
		host.add_child(box)
		var tex := _counter_texture(child_uid)
		if tex != null:
			var thumb := TextureRect.new()
			thumb.texture = tex
			thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			thumb.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
			thumb.mouse_filter = Control.MOUSE_FILTER_IGNORE
			box.add_child(thumb)
			thumb.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			thumb.offset_left = 1.0
			thumb.offset_top = 1.0
			thumb.offset_right = -1.0
			thumb.offset_bottom = -1.0
		else:
			var tag := Label.new()
			tag.text = "?"
			tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			tag.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			tag.add_theme_font_size_override("font_size", 7)
			tag.add_theme_color_override("font_color", C_AMBER)
			tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
			box.add_child(tag)
			tag.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if badges.size() > shown:
		var more := Label.new()
		more.name = "携带缩略更多"
		more.text = "+%d" % (badges.size() - shown)
		more.add_theme_font_size_override("font_size", 6)
		more.add_theme_color_override("font_color", C_AMBER)
		more.mouse_filter = Control.MOUSE_FILTER_IGNORE
		more.anchor_left = 0.0
		more.anchor_top = 1.0
		more.anchor_right = 0.0
		more.anchor_bottom = 1.0
		more.offset_left = inset + 1.0
		more.offset_right = inset + 16.0
		more.offset_top = -inset - 11.0
		more.offset_bottom = -inset
		host.add_child(more)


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
		_mark_counter(badge, uid)
		_mark_status(badge, uid, 13.0)
		_mark_carried(badge, uid, 30.0)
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
	_mark_counter(pic, uid)
	_mark_status(pic, uid, 13.0)
	_mark_carried(pic, uid, 30.0)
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
	if victory_marks.has(uid):
		b.tooltip_text += "\n核心撤离部队" if victory_marks[uid] == 2 else "\n与撤离目标有关"
	if state != null and state.has_method("is_dg") and state.is_dg(uid):
		b.tooltip_text += "\n混乱（DG）"
	var blocked_reason := str(blocked_units.get(str(uid), ""))
	var blocked := blocked_reason != ""
	if blocked:
		# 规则上不能行动：比“未选中”的压暗更暗，并且不再接收点击。
		b.tooltip_text += "\n" + blocked_reason
	b.mouse_filter = Control.MOUSE_FILTER_STOP
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if not disabled and not blocked else Control.CURSOR_ARROW
	var done: bool = state != null and state.has_method("unit_phase_done") \
		and state.unit_phase_done(uid)
	# 通用表现：没被选中、或这一阶段已经行动完的单位，贴图压暗。
	if blocked:
		b.modulate = Color(0.30, 0.30, 0.28, 0.62)
	elif dim and (done or not selected):
		b.modulate = Color(0.36, 0.36, 0.36, 0.80)
	if not disabled and not blocked:
		b.gui_input.connect(func(e):
			if e is InputEventMouseButton and e.pressed:
				if e.button_index == MOUSE_BUTTON_LEFT:
					unit_pressed.emit(uid)
				elif e.button_index == MOUSE_BUTTON_RIGHT:
					unit_context.emit(uid, get_global_mouse_position()))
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
		_mark_counter(pic, uid)
		_mark_status(pic, uid, 18.0)
		_mark_carried(pic, uid, 42.0)
	else:
		var badge := Label.new()
		badge.text = "%d-%d" % [state.printed_attack(uid), state.printed_defense(uid)]
		badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		badge.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		badge.add_theme_font_size_override("font_size", 9)
		badge.add_theme_color_override("font_color", Color(0.97, 0.91, 0.80))
		badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(badge)
		_mark_counter(badge, uid)
		_mark_status(badge, uid, 18.0)
		_mark_carried(badge, uid, 42.0)
	if selected:
		var tick := _label("✓", 8, C_AMBER)
		tick.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		tick.vertical_alignment = VERTICAL_ALIGNMENT_TOP
		tick.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(tick)


## 1.10：守备队拆分只走盘面右键菜单，操作面板不再放按钮。
## 保留空函数只为兼容旧引用；不要在这里恢复按钮。
func _garrison_button() -> void:
	return


func _work_stack_limit_text() -> String:
	if state == null or not state.has_method("stacking_limit"):
		return ""
	var n := int(state.stacking_limit())
	if n <= 0:
		return ""
	return "上限 %d" % n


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
		stack_limit_text = _work_stack_limit_text()
		_header("堆叠", "STACK · %d 处" % stack_groups, stack_limit_text)
		_count_row("总战力 %.0f" % _stack_power(), "%d 单位" % selected_units.size())
		_stack_split_rows()
		reset_size()
		return
	elif entry_mode:
		stack_limit_text = ""
		_header("入场单位", "ENTRY · %s · %s" % [selected_hex, side_name])
		_count_row("战力 %.0f" % _stack_power(), "已选 %d" % _shown_active_count())
	elif state != null and state.setup_active:
		stack_limit_text = _work_stack_limit_text()
		_header("初设堆叠", "SETUP STACK · %s · %s" % [selected_hex, side_name],
			stack_limit_text)
		_count_row("战力 %.0f" % _stack_power(),
			"已选 %d/%d" % [_shown_active_count(), _visible_rows().size()])
	else:
		stack_limit_text = _work_stack_limit_text()
		_header("堆叠", "STACK · %s · %s" % [selected_hex, side_name], stack_limit_text)
		_count_row("战力 %.0f" % _stack_power(), "已选 %d" % _shown_active_count())
	for uid in _visible_rows():
		var is_sel: bool = active_units.has(str(uid))
		# 入场窗默认不选；不能把“未选中”一律压暗，否则分不清“可走但没选”
		# 与“本阶段规则上不能走”。不可行动的行由 blocked_units 单独压暗。
		_unit_row(uid, is_sel, false, not entry_mode)
	_garrison_button()
	reset_size()


func _visible_rows() -> Array:
	return display_units if not display_units.is_empty() else selected_units


func _shown_active_count() -> int:
	var n := 0
	for uid in _visible_rows():
		if active_units.has(str(uid)):
			n += 1
	return n


## 多堆叠：一处堆叠一行（左侧组号 + 这堆的算子），不把几处混排成一条。
func _stack_split_rows() -> void:
	var order: Array = []
	var by_hex := {}
	for uid in _visible_rows():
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
	# 1.11：空袭是黄圈炮击，和炮兵同阶段、同结算顺序，所以并进这一张列表，
	# 玩家一次把这一格的火力全选完，不再单开一个“加入空袭”的开关。
	_header("已宣布炮击" if barrage_pending else "可用炮兵\\空军",
		"BARRAGE TARGET · %s" % barrage_target)
	var target_card := PanelContainer.new()
	target_card.add_theme_stylebox_override("panel", _style(C_PANEL, C_LINE, 4))
	body.add_child(target_card)
	var tc := HBoxContainer.new()
	tc.add_theme_constant_override("separation", 5)
	target_card.add_child(tc)
	var defense := "D ?" if state.hex_units(barrage_target).size() > 1 else "D %s" % str(state.defense_strength(barrage_target))
	tc.add_child(_label(defense, 9, C_TEXT, "bold"))
	tc.add_child(_label("%d 单位 · %s" % [state.hex_units(barrage_target).size(),
		"/".join(state.terrain_names(barrage_target))], 8, C_MUTED))
	if barrage_pending:
		var note_text := "等待对手插入空袭（1.6b）" if barrage_pending_locked \
			else "尚未掷骰；德军可用空军栏插入空袭（1.6b）"
		body.add_child(_label(note_text, 8, C_AMBER))
	if barrage_candidates.is_empty() and barrage_air_picks.is_empty() \
			and int((barrage_pending_aux as Dictionary).get("air", 0)) <= 0:
		body.add_child(_label("没有可用的炮兵或空军", 9, C_RED))
	else:
		for uid in barrage_candidates:
			# 候选池里都是本回合还能开火的炮：只用高亮边框标选中，不压暗。
			_unit_row(uid, barrage_picked.has(uid), false, false)
		for air_id in barrage_air_picks:
			_air_row(str(air_id), barrage_picked.has(str(air_id)))
		if barrage_pending and int((barrage_pending_aux as Dictionary).get("air", 0)) > 0:
			body.add_child(_label("并入空袭 ×%d" % int((barrage_pending_aux as Dictionary).get("air", 0)),
				8, C_MUTED))
	if not standing_ready.is_empty() and not barrage_pending:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		body.add_child(row)
		var sb := Button.new()
		sb.name = "持续炮击按钮"
		sb.text = "持续炮击 ×%d" % standing_ready.size()
		sb.tooltip_text = "先按普通炮击结算，再在该格留下预设炮击标记（1.7b）"
		sb.focus_mode = Control.FOCUS_NONE
		sb.custom_minimum_size = Vector2(0, 22)
		sb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sb.add_theme_font_size_override("font_size", 8)
		sb.add_theme_stylebox_override("normal", _style(Color(0.24, 0.19, 0.10), C_AMBER, 6))
		sb.add_theme_stylebox_override("hover", _style(Color(0.32, 0.25, 0.12), C_AMBER, 6))
		sb.add_theme_stylebox_override("pressed", _style(Color(0.16, 0.12, 0.07), C_AMBER, 6))
		sb.add_theme_color_override("font_color", Color(0.96, 0.88, 0.66))
		sb.pressed.connect(func(): standing_pressed.emit())
		row.add_child(sb)
		_fire_button(not barrage_picked.is_empty() or barrage_pending, row)
	else:
		_fire_button(not barrage_picked.is_empty() or barrage_pending)
	reset_size()


## 空军项也占一格 44×44：贴作品自己的空袭标记，左下角写黄圈炮击值。
func _air_row(air_id: String, selected: bool) -> void:
	_ensure_inset()
	var b := PanelContainer.new()
	b.name = "行"
	b.add_theme_stylebox_override("panel", _row_style(selected))
	b.custom_minimum_size = Vector2(44, 44)
	var breakdown := air_id.ends_with("#b1") or air_id.contains("#b")
	b.tooltip_text = "拆分子 · 炮击值 %d · 不耗弹药（1.9b）" % air_rating if breakdown \
		else "空袭 · 炮击值 %d · 不耗弹药（1.11）" % air_rating
	b.mouse_filter = Control.MOUSE_FILTER_STOP
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.gui_input.connect(func(e):
		if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT and e.pressed:
			unit_pressed.emit(air_id))
	rows_box.add_child(b)
	if air_tex != null:
		var pic := TextureRect.new()
		pic.texture = air_tex
		pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		pic.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(pic)
	else:
		var badge := Label.new()
		badge.text = "空"
		badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		badge.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		badge.add_theme_font_size_override("font_size", 9)
		badge.add_theme_color_override("font_color", Color(0.97, 0.91, 0.80))
		badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(badge)
	if air_rating > 0:
		var rating := _label(str(air_rating), 8, C_AMBER, "bold")
		rating.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		rating.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
		rating.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(rating)
	if selected:
		var tick := _label("✓", 8, C_AMBER)
		tick.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		tick.vertical_alignment = VERTICAL_ALIGNMENT_TOP
		tick.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(tick)


## 1.6e：选中的炮兵先全部交齐，再按确认键一次性依次结算。按钮上直接写清
## 这一下会打出几门炮，省掉另写的说明。
func _fire_button(enabled: bool, into: Container = null) -> void:
	var b := Button.new()
	b.name = "炮击按钮"
	var n := barrage_picked.size()
	var has_air := false
	for pick in barrage_picked:
		if str(pick).begins_with("air_strike"):
			has_air = true
	var verb := "确认炮击/空袭" if has_air else "确认炮击"
	if barrage_pending:
		b.text = "等待对手空袭结束" if barrage_pending_locked else "结算炮击 →"
		b.disabled = barrage_pending_locked
	elif enabled:
		b.text = "%s ×%d  →" % [verb, n]
	else:
		b.text = "先选炮兵或空军"
		b.disabled = true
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
	if into != null:
		into.add_child(b)
	else:
		body.add_child(b)


func _target_label() -> String:
	if state == null:
		return ""
	for uid in state.hex_units(barrage_target):
		if state.unit_side(uid) != state.active_side:
			return state.side_name(state.unit_side(uid))
	return "目标"


func set_context(hx: String, units: Array, primary: String, expanded: bool, groups := 1,
		active: Array = [], entry_window: bool = false, visible: Array = [],
		blocked: Dictionary = {}) -> void:
	selected_hex = hx
	selected_units = units.duplicate()
	entry_mode = entry_window
	blocked_units = blocked.duplicate()
	if not visible.is_empty():
		display_units = visible.duplicate()
	else:
		display_units = selected_units.duplicate()
	if state != null and state.setup_active:
		# 初设窗允许 active 为空：打开堆叠时一个都不勾，玩家自己挑多枚。
		active_units = active.duplicate()
	elif active.is_empty():
		# 入场窗默认不选；移动阶段整堆都已动完/不可动时也保持 0。
		active_units = []
	else:
		active_units = active.duplicate()
	selected_unit = primary
	stack_expanded = expanded
	stack_groups = maxi(1, groups)
	barrage_target = ""
	barrage_candidates.clear()
	barrage_picked.clear()
	barrage_air_picks.clear()
	standing_ready.clear()
	barrage_pending = false
	barrage_pending_locked = false
	barrage_pending_aux = {}
	_rebuild()


func set_barrage_target(target_hx: String, candidates: Array, chosen: Array,
		air_picks: Array = [], air_texture: Texture2D = null, rating: int = 0,
		pending: bool = false, pending_locked: bool = false,
		pending_aux: Dictionary = {}, standing: Array = []) -> void:
	barrage_target = target_hx
	barrage_candidates = candidates.duplicate()
	barrage_picked = chosen.duplicate()
	barrage_air_picks = air_picks.duplicate()
	standing_ready = standing.duplicate()
	air_tex = air_texture
	air_rating = rating
	barrage_pending = pending
	barrage_pending_locked = pending_locked
	barrage_pending_aux = pending_aux.duplicate(true)
	blocked_units.clear()
	selected_hex = target_hx
	selected_units.clear()
	selected_unit = ""
	stack_expanded = false
	_rebuild()


func set_mode(value: String) -> void:
	mode = value


func refresh() -> void:
	_rebuild()
