extends Control

## Front end: SCS launcher. Owns the main menu, mode choice, work pick, scenario
## pick and settings, then hands one launch context to the board shell
## (main.tscn) and waits for it to come back with Esc.

const MENU_BG_MAP := "res://assets/map/rostov.png"
const GAME_SCENE := preload("res://main.tscn")
## headless 下 class_name 缓存不一定已经刷新，房间类和盘面脚本一样走 preload。
const LobbyRoomData = preload("res://scripts/net/lobby.gd")
## 菜单图标：字体缺字形会落到 emoji 字体、位置不可控，统一改成矢量画。
const MenuIconScript = preload("res://scripts/ui/menu_icon.gd")

const C_BG := Color(0.043, 0.035, 0.027)
const C_CARD := Color(0.098, 0.082, 0.063, 0.98)
const C_CARD2 := Color(0.129, 0.106, 0.082, 0.98)
const C_INSET := Color(0.070, 0.059, 0.043, 0.95)
const C_LINE := Color(0.267, 0.212, 0.133)
const C_TEXT := Color(0.93, 0.89, 0.82)
const C_MUTED := Color(0.60, 0.55, 0.46)
const C_DIM := Color(0.435, 0.392, 0.329)
const C_AMBER := Color(0.85, 0.64, 0.29)
const C_RED := Color(0.486, 0.212, 0.137)
const C_RED_LINE := Color(0.694, 0.329, 0.227)
const C_GREEN := Color(0.18, 0.42, 0.24)
const C_GREEN_LINE := Color(0.275, 0.573, 0.353)

var page := "main"
var mode_group := "solo"
var mode_name := ""
var work_id := ""
var scenario_id := ""
var selected_scenario := ""   # 剧本页里高亮的那一个，开局才写进 scenario_id
## 剧本页列表的滚动位置。点剧本会整页重绘，重绘后要回到原来的位置。
var scenario_scroll := 0.0
## PVE：玩家执的一方，AI 自动执另一方。
var player_side := "soviet"
## 联机大厅：当前所在房间、建房时选的席位、是否从房间进入剧本流程。
var room = null   # LobbyRoomData 实例，当前所在房间
var lobby_seat := "axis"
var mode_from_room := false
var room_name_input := "罗斯托夫 · 对战"

var _works: Array = []
var _loading_covers := {}
var _selected_map: Texture2D
var _bg: TextureRect
var _dim: ColorRect
var page_root: Control


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	AppSettings.load_settings()
	AppSettings.apply(get_window())
	_works = WorkCatalog.entries()

	_bg = TextureRect.new()
	_request_cover(_bg, MENU_BG_MAP)
	_bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_bg.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_bg)

	_dim = ColorRect.new()
	_dim.color = Color(C_BG.r, C_BG.g, C_BG.b, 0.92)
	_dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_dim)

	page_root = Control.new()
	page_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	page_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(page_root)

	_render()


# ------------------------------------------------------------------ plumbing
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


func _label(text_value: String, font_size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text_value
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


func _add(parent: Control, ctrl: Control, pos: Vector2, sz: Vector2) -> Control:
	ctrl.position = pos
	ctrl.size = sz
	parent.add_child(ctrl)
	return ctrl


## 把一个矢量图标铺满它的小方框；居中由 MenuIcon 自己按矩形算。
func _icon(parent: Control, kind: String, color := Color(0.96, 0.91, 0.82)) -> Control:
	var ic = MenuIconScript.new(kind, color)
	return _add(parent, ic, Vector2.ZERO, parent.size)


func _panel(parent: Control, pos: Vector2, sz: Vector2, style: StyleBoxFlat,
		clip: bool = false) -> Panel:
	var p := Panel.new()
	p.add_theme_stylebox_override("panel", style)
	p.clip_contents = clip
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return _add(parent, p, pos, sz) as Panel


func _hit(c: Control, cb: Callable, normal: StyleBoxFlat = null,
		hover: StyleBoxFlat = null) -> void:
	c.mouse_filter = Control.MOUSE_FILTER_STOP
	c.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	if hover != null:
		c.mouse_entered.connect(func(): c.add_theme_stylebox_override("panel", hover))
		c.mouse_exited.connect(func(): c.add_theme_stylebox_override("panel", normal))
	c.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and ev.button_index == MOUSE_BUTTON_LEFT \
				and (ev as InputEventMouseButton).pressed:
			# 翻页会把当前页整批释放；在 gui_input 里同步 free 会撞上
			# 「Attempted to free a locked object」把游戏弄崩，推到下一帧再切。
			cb.call_deferred())


## 地图由资源加载线程解码。切页时可能还有旧卡片在等同一张图。
func _request_cover(target: TextureRect, path: String) -> void:
	if _loading_covers.has(path):
		_loading_covers[path].append(target)
	elif ResourceLoader.load_threaded_request(path, "Texture2D") == OK:
		_loading_covers[path] = [target]
		set_process(true)


func _process(_delta: float) -> void:
	for path in _loading_covers.keys():
		if ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			continue
		var texture := ResourceLoader.load_threaded_get(path) as Texture2D
		for target in _loading_covers[path]:
			if is_instance_valid(target):
				target.texture = texture
		if page == "scenarios" and _work_by_id(work_id).get("map_image") == path:
			_selected_map = texture
		_loading_covers.erase(path)
	set_process(not _loading_covers.is_empty())


func _goto(next: String) -> void:
	page = next
	_render()


func _work_by_id(id: String) -> Dictionary:
	for w in _works:
		if str(w.get("id", "")) == id:
			return w
	return {}


## The side page is shared by both works, but their ids differ. Keep the
## familiar Soviet/Axis choice and translate it to the work's own ids.
func _resolve_player_side(work: String, picked: String) -> String:
	var ids: Array = _work_by_id(work).get("sides", [])
	if ids.is_empty() or ids.has(picked):
		return picked
	var pairs := {"axis": "german", "soviet": "allied", "german": "axis", "allied": "soviet"}
	var mapped := str(pairs.get(picked, ""))
	return mapped if ids.has(mapped) else picked


func _has_work() -> bool:
	return not _work_by_id(work_id).is_empty()


func can_start() -> bool:
	return work_id != "" and scenario_id != "" and _has_work()


func _render() -> void:
	if page != "scenarios":
		_selected_map = null
	for c in page_root.get_children():
		page_root.remove_child(c)
		c.queue_free()
	match page:
		"solo", "multi":
			_render_modes()
		"lobby":
			_render_lobby()
		"room":
			_render_room()
		"side":
			_render_side()
		"works":
			_render_works()
		"scenarios":
			_render_scenarios()
		"settings":
			_render_settings()
		_:
			_render_main()


# ------------------------------------------------------------------ shared bits
func _header(title: String, back_page: String, right_text: String = "") -> void:
	var back := _panel(page_root, Vector2(10, 8), Vector2(30, 26), _style(C_CARD, C_LINE, 6))
	_hit(back, func(): _goto(back_page))
	var arrow := _label("←", 13, C_TEXT)
	arrow.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_add(back, arrow, Vector2.ZERO, back.size)
	_add(page_root, _label(title, 13, C_TEXT), Vector2(50, 8), Vector2(300, 26))
	if right_text != "":
		var r := _label(right_text, 9, C_AMBER)
		r.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		_add(page_root, r, Vector2(450, 8), Vector2(200, 26))


func _hint(text_value: String, pos := Vector2(10, 46), width := 420.0) -> void:
	_add(page_root, _label(text_value, 8.5, C_MUTED), pos, Vector2(width, 16))


func _menu_card(pos: Vector2, sz: Vector2, title: String, sub: String, icon_kind: String,
		cb: Callable, icon_bg: Color = C_RED) -> void:
	var normal := _style(C_CARD, C_LINE, 6)
	var hover := _style(C_CARD2, C_AMBER, 6)
	var card := _panel(page_root, pos, sz, normal)
	_hit(card, cb, normal, hover)
	# 图标方框跟着卡片高度居中：矮卡片（设置）不能再用固定 12,12 顶出下沿。
	var box := 34.0 if sz.y >= 50.0 else sz.y - 12.0
	var ib := _panel(card, Vector2(12.0 + (34.0 - box) * 0.5, (sz.y - box) * 0.5),
		Vector2(box, box),
		_style(icon_bg, C_RED_LINE if icon_bg == C_RED else C_LINE, 5))
	_icon(ib, icon_kind)
	if sub == "":
		_add(card, _label(title, 11, C_TEXT), Vector2(58, 0), Vector2(sz.x - 92, sz.y))
	else:
		_add(card, _label(title, 12, C_TEXT), Vector2(58, 8), Vector2(sz.x - 92, 22))
		_add(card, _label(sub, 9, C_MUTED), Vector2(58, 30), Vector2(sz.x - 84, 16))
	var chevron := _label("›", 15, C_AMBER)
	chevron.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_add(card, chevron, Vector2(sz.x - 30, 0), Vector2(20, sz.y))


# ------------------------------------------------------------------ main
func _render_main() -> void:
	var chip := _panel(page_root, Vector2(10, 10), Vector2(64, 22), _style(C_CARD, C_LINE, 6))
	var chip_label := _label("SCS 1.8", 9, C_MUTED)
	chip_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_add(chip, chip_label, Vector2.ZERO, chip.size)

	_add(page_root, _label("SCS", 54, C_TEXT), Vector2(40, 86), Vector2(300, 72))
	_add(page_root, _label("二战营级战役", 13, C_AMBER), Vector2(44, 164), Vector2(320, 22))
	_add(page_root, _label("Standard Combat Series · 多作品合集", 9, C_MUTED),
		Vector2(44, 190), Vector2(340, 16))

	_menu_card(Vector2(556, 118), Vector2(318, 58), "单人游戏", "作品 → 剧本 → 阵营", "play",
		func(): _enter_solo())
	_menu_card(Vector2(556, 186), Vector2(318, 58), "多人游戏",
		"单人 PVE / PVP / 多 PVE / 组队 PVP", "swords",
		func(): _goto("multi"), C_CARD2)
	_menu_card(Vector2(556, 254), Vector2(318, 44), "设置", "", "gear",
		func(): _goto("settings"), C_CARD2)

	var names: Array = []
	for w in _works:
		names.append(str(w.get("nameZh", w.get("name", ""))))
	var installed := _label("已装作品：" + " · ".join(names), 8, C_DIM)
	installed.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_add(page_root, installed, Vector2(556, 318), Vector2(318, 16))
	_add(page_root, _label("v0.2 · Godot 4.7 · 896×414", 8, C_DIM),
		Vector2(10, 392), Vector2(400, 14))


# ------------------------------------------------------------------ modes
func _render_modes() -> void:
	var solo := page == "solo"
	_header("单人游戏" if solo else "多人游戏", "main")
	_hint("选择对局模式" if solo else "选择联机模式")

	if solo:
		_mode_card(Vector2(56, 92), "SOLO", "独自掌控双方",
			"同时操作苏德两军，适合练规则与推演", "circle", "SOLO", true)
		_mode_card(Vector2(456, 92), "PVE", "你对 AI",
			"选一方自己指挥，AI 执另一方：它会自己炮击、推进、进攻并结束阶段", "flag", "PVE", false)
		_add(page_root, _label("选好模式后进入作品与剧本选择", 8, C_DIM),
			Vector2(10, 392), Vector2(400, 14))
		return

	_menu_card(Vector2(56, 92), Vector2(784, 84), "联机大厅",
		"建房、占席位、准备与开局都在房间里完成", "home",
		func(): _goto("lobby"), C_RED)
	_menu_card(Vector2(56, 186), Vector2(784, 84), "PVP 同机",
		"两位玩家共用一台设备，按阶段交替操作", "swords",
		func(): _choose_mode("multi", "PVP"), C_CARD2)
	_add(page_root, _label("联机传输未接入：大厅里的空席位由 AI 或本机第二位玩家补位", 8, C_DIM),
		Vector2(56, 288), Vector2(768, 16))


func _mode_card(pos: Vector2, title: String, sub: String, desc: String, icon: String,
		mode: String, accent: bool) -> void:
	var normal := _style(C_CARD, C_AMBER if accent else C_LINE, 7)
	var hover := _style(C_CARD2, C_AMBER, 7)
	var card := _panel(page_root, pos, Vector2(368, 186), normal)
	_hit(card, func(): _choose_mode("solo", mode), normal, hover)
	var ib := _panel(card, Vector2(20, 20), Vector2(44, 44), _style(C_RED, C_RED_LINE, 6))
	_icon(ib, icon)
	_add(card, _label(title, 20, C_TEXT), Vector2(20, 76), Vector2(240, 32))
	_add(card, _label(sub, 10.5, C_AMBER), Vector2(20, 110), Vector2(300, 20))
	var body := _label(desc, 8.5, C_MUTED)
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_add(card, body, Vector2(20, 136), Vector2(320, 36))
	var enter := _label("进入 →", 9, C_AMBER)
	enter.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_add(card, enter, Vector2(264, 20), Vector2(84, 20))


func _multi_card(pos: Vector2, title: String, sub: String) -> void:
	var normal := _style(C_CARD, C_LINE, 6)
	var hover := _style(C_CARD2, C_AMBER, 6)
	var card := _panel(page_root, pos, Vector2(368, 84), normal)
	_hit(card, func(): _choose_mode("multi", title), normal, hover)
	var ib := _panel(card, Vector2(14, 14), Vector2(34, 34), _style(C_CARD2, C_LINE, 5))
	_icon(ib, "swords", C_AMBER)
	_add(card, _label(title, 11.5, C_TEXT), Vector2(58, 14), Vector2(230, 20))
	_add(card, _label(sub, 8.5, C_MUTED), Vector2(58, 36), Vector2(250, 16))
	var arrow := _label("→", 13, C_AMBER)
	arrow.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_add(card, arrow, Vector2(322, 30), Vector2(20, 24))


func _choose_mode(group: String, mode: String) -> void:
	mode_group = group
	mode_name = mode
	mode_from_room = false
	# PVE 必须先点一方：玩家执一方，AI 执另一方。
	page = "side" if mode.contains("PVE") else "works"
	_render()


## ------------------------------------------------------------------ side
## 选边页：和斯摩棱斯克的 PVE 口径一致——只选玩家一方，AI 自动执另一方，
## 之后进作品与剧本；中途返回仍回到模式页。
func _render_side() -> void:
	_header("选择阵营", "solo" if mode_group == "solo" else "multi")
	_hint("你执一方，AI 执另一方")
	_side_card(Vector2(56, 92), "盟军 / 苏军", "你指挥盟军（罗斯托夫为苏军），AI 打德军", "star", "soviet", false)
	_side_card(Vector2(456, 92), "德军 / 轴心", "你指挥德军，AI 打盟军（罗斯托夫为苏军）", "cross", "axis", false)
	_add(page_root, _label("选好阵营后进入作品与剧本选择", 8, C_DIM),
		Vector2(10, 392), Vector2(400, 14))


func _side_card(pos: Vector2, title: String, desc: String, icon: String, side: String,
		accent: bool) -> void:
	var normal := _style(C_CARD, C_AMBER if accent else C_LINE, 7)
	var hover := _style(C_CARD2, C_AMBER, 7)
	var card := _panel(page_root, pos, Vector2(368, 186), normal)
	_hit(card, func(): _choose_side(side), normal, hover)
	var ib := _panel(card, Vector2(20, 20), Vector2(44, 44), _style(C_RED, C_RED_LINE, 6))
	_icon(ib, icon)
	_add(card, _label(title, 20, C_TEXT), Vector2(20, 76), Vector2(240, 32))
	_add(card, _label("你的阵营", 10.5, C_AMBER), Vector2(20, 110), Vector2(300, 20))
	var body := _label(desc, 8.5, C_MUTED)
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_add(card, body, Vector2(20, 136), Vector2(320, 36))
	var enter := _label("进入 →", 9, C_AMBER)
	enter.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_add(card, enter, Vector2(264, 20), Vector2(84, 20))


func _choose_side(side: String) -> void:
	player_side = side
	mode_name = "PVE"
	page = "works"
	_render()


func _mode_back_page() -> String:
	if mode_from_room:
		return "room"
	# 单人主流程不再经过 SOLO/PVE 与选边页：作品页直接回主菜单。
	if mode_name == "":
		return "main"
	if mode_name.contains("PVE"):
		return "side"
	return "solo" if mode_group == "solo" else "multi"


## 单人入口：作品 → 剧本（剧本页同页选阵营）→ 开局。
func _enter_solo() -> void:
	mode_group = "solo"
	mode_name = ""
	mode_from_room = false
	page = "works"
	_render()


# ------------------------------------------------------------------ works
func _render_works() -> void:
	_header("选择作品", _mode_back_page(), mode_name)
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_add(page_root, scroll, Vector2(50, 51), Vector2(814, 349))
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 16)
	grid.add_theme_constant_override("v_separation", 14)
	scroll.add_child(grid)
	for work in _works:
		_work_card(grid, work)


func _work_card(parent: Control, work: Dictionary) -> void:
	var scenarios: Array = work["scenarios"]
	var ready := scenarios.filter(func(s): return s["playable"]).size()
	var available := bool(work["playable"]) or bool(work["preview"])
	var card := Panel.new()
	card.custom_minimum_size = Vector2(388, 161)
	card.clip_contents = true
	var normal := _style(C_CARD if available else C_INSET, C_LINE, 7)
	card.add_theme_stylebox_override("panel", normal)
	parent.add_child(card)
	if available:
		_hit(card, func(): _select_work(work["id"]), normal, _style(C_CARD2, C_AMBER, 7))

	var path := str(work.get("map_image", ""))
	if work["has_map"] and path != "":
		var strip := TextureRect.new()
		strip.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		strip.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_add(card, strip, Vector2.ONE, Vector2(386, 66))
		_request_cover(strip, path)
		var shade := ColorRect.new()
		shade.color = Color(C_BG, 0.26)
		shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_add(card, shade, Vector2.ONE, Vector2(386, 66))

	var status := "待完成"
	if work["playable"]:
		status = "%d 个可玩" % ready if work["preview"] else "可开局"
	elif work["preview"]:
		status = "本地预览"
	var badge_style := _style(C_GREEN, C_GREEN_LINE, 5) if work["playable"] else _style(C_CARD2, C_LINE, 5)
	var badge := _panel(card, Vector2(293, 78), Vector2(80, 22), badge_style)
	var badge_label := _label(status, 9, C_TEXT)
	badge_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_add(badge, badge_label, Vector2.ZERO, badge.size)
	_add(card, _label(work["nameZh"], 15, C_TEXT), Vector2(14, 76), Vector2(274, 23))
	_add(card, _label(work["name"], 10, C_AMBER), Vector2(14, 102), Vector2(355, 17))
	var meta := "%s %s    ·    %d 个剧本    ·    %d 格" % [
		work["series"], work["seriesVersion"], scenarios.size(), work["hexCount"]]
	if not work["has_map"]:
		meta = "%d 个剧本    ·    地图待导入" % scenarios.size()
	_add(card, _label(meta, 9, C_MUTED), Vector2(14, 128), Vector2(340, 18))
	if available:
		_add(card, _label("→", 14, C_AMBER), Vector2(354, 128), Vector2(22, 18))


func _select_work(id: String) -> void:
	var w := _work_by_id(id)
	if w.is_empty() or not (bool(w.get("playable", false)) or bool(w.get("preview", false))):
		return
	work_id = id
	scenario_scroll = 0.0
	# 剧本选择期间保留这一张贴图，开局时可复用已解码的资源。
	_selected_map = ResourceLoader.get_cached_ref(w["map_image"]) as Texture2D
	var scens: Array = w.get("scenarios", [])
	selected_scenario = str(w.get("defaultScenario", ""))
	if selected_scenario == "" and not scens.is_empty():
		selected_scenario = str((scens[0] as Dictionary).get("id", ""))
	var known := false
	for s in scens:
		if str((s as Dictionary).get("id", "")) == selected_scenario:
			known = true
			break
	if not known and not scens.is_empty():
		selected_scenario = str((scens[0] as Dictionary).get("id", ""))
	page = "scenarios"
	_render()


# ------------------------------------------------------------------ scenarios
## 剧本选择：左边剧本列表，右边本剧本的简报（回合段、天气、先手、兵力、空袭、
## VP 目标表、胜负阈值）。数据全部来自剧本 JSON，简报里不写规则说明。
func _render_scenarios() -> void:
	var w := _work_by_id(work_id)
	var work_name := str(w.get("nameZh", w.get("name", "")))
	_header("选择剧本", "works", work_name)
	var scens: Array = w.get("scenarios", [])
	if selected_scenario == "" and not scens.is_empty():
		selected_scenario = str((scens[0] as Dictionary).get("id", ""))
	_hint("%s · %d 个剧本" % [work_name, scens.size()], Vector2(56, 44), 500.0)

	var list_panel := _panel(page_root, Vector2(56, 66), Vector2(268, 250), _style(C_CARD, C_LINE, 7))
	if scens.is_empty():
		_add(list_panel, _label("此作品没有剧本", 9, C_DIM), Vector2(14, 14), Vector2(240, 16))
	else:
		var scroll := ScrollContainer.new()
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		_add(list_panel, scroll, Vector2(8, 8), Vector2(252, 234))
		var list := VBoxContainer.new()
		list.add_theme_constant_override("separation", 6)
		list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		scroll.add_child(list)
		for s in scens:
			_scenario_row(list, s, scroll)
		_restore_scenario_scroll(scroll)

	var pick := _scenario_by_id(scens, selected_scenario)
	_scenario_brief(Vector2(340, 66), Vector2(500, 250), pick)

	var bands_text := _bands_text(pick)
	if bands_text != "" and pick.get("victorySummary", "") == "":
		_add(page_root, _label(bands_text, 8, C_MUTED), Vector2(56, 320), Vector2(800, 16))

	# 阵营与开局合并到本页：点哪一方就执哪一方，AI 接手另一边；最后一个按钮是 SOLO。
	var ready := not pick.is_empty()
	if bool(pick.get("preview", false)):
		_add(page_root, _label("部分专规待完成 · 双方由同一玩家操作", 8, C_DIM),
			Vector2(56, 348), Vector2(350, 16))
		_launch_button(Vector2(718, 340), 136, "本地预览 →", ready, _launch_solo)
		return
	ready = ready and bool(pick.get("playable", false))
	if bool(pick.get("localOnly", false)):
		_add(page_root, _label("本地双边对局 · 双方由同一玩家操作", 8, C_DIM),
			Vector2(56, 348), Vector2(350, 16))
		_launch_button(Vector2(718, 340), 136, "本地开局 →", ready, _launch_solo)
		return
	if mode_from_room:
		# 从大厅进来：模式与席位已在房间内确定，这里只确认剧本。
		_add(page_root, _label("阵营已在房间内确定 · 选好剧本即开局", 8, C_DIM),
			Vector2(56, 348), Vector2(340, 16))
		_launch_button(Vector2(718, 340), 136, "开始游戏 →", ready,
			func(): _start_game(work_id, selected_scenario))
		return
	_add(page_root, _label("选阵营即开局 · 另一方由 AI 接手" if ready else "先选一个剧本",
		8, C_DIM), Vector2(56, 348), Vector2(340, 16))
	var ids: Array = w.get("sides", [])
	if ids.size() < 2:
		ids = ["axis", "soviet"]
	var side_a := str(ids[0])
	var side_b := str(ids[1])
	_launch_button(Vector2(430, 340), 136, "我执" + _side_name(side_a), ready,
		func(): _launch_side(side_a))
	_launch_button(Vector2(574, 340), 136, "我执" + _side_name(side_b), ready,
		func(): _launch_side(side_b))
	_launch_button(Vector2(718, 340), 136, "双方都我操作", ready,
		func(): _launch_solo(), false)


func _launch_button(pos: Vector2, w: float, text_value: String, ready: bool, cb: Callable,
		primary := true) -> void:
	var st := _style(C_INSET, C_LINE, 5)
	if ready:
		st = _style(C_GREEN, C_GREEN_LINE, 5) if primary else _style(C_CARD2, C_AMBER, 5)
	var b := _panel(page_root, pos, Vector2(w, 34), st)
	var lb := _label(text_value, 8.5, Color(0.92, 0.95, 0.89) if ready else C_DIM)
	lb.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_add(b, lb, Vector2.ZERO, b.size)
	if ready:
		_hit(b, cb)


## 剧本页直接开局：PVE 时玩家执 side，AI 执另一边。
func _launch_side(side: String) -> void:
	if selected_scenario == "" or _scenario_by_id(_work_by_id(work_id).get("scenarios", []), selected_scenario).is_empty():
		return
	mode_group = "solo"
	mode_name = "PVE"
	player_side = side
	_start_game(work_id, selected_scenario)


## SOLO：双方都由玩家操作，不设玩家阵营。
func _launch_solo() -> void:
	if selected_scenario == "" or _scenario_by_id(_work_by_id(work_id).get("scenarios", []), selected_scenario).is_empty():
		return
	mode_group = "solo"
	mode_name = "SOLO"
	_start_game(work_id, selected_scenario)


func _scenario_by_id(scens: Array, sid: String) -> Dictionary:
	for s in scens:
		if str((s as Dictionary).get("id", "")) == sid:
			return s
	return {}


func _scenario_row(parent: Control, s: Dictionary, scroll: ScrollContainer) -> void:
	var sid := str(s.get("id", ""))
	var on: bool = sid == selected_scenario
	var card := Panel.new()
	card.custom_minimum_size = Vector2(238, 58)
	card.add_theme_stylebox_override("panel",
		_style(C_CARD2 if on else C_INSET, C_AMBER if on else C_LINE, 6))
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	parent.add_child(card)
	var accent := ColorRect.new()
	accent.color = C_AMBER if on else C_DIM
	accent.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_add(card, accent, Vector2.ZERO, Vector2(3, 58))

	_add(card, _label(sid, 9.5, C_AMBER if on else C_MUTED), Vector2(12, 6), Vector2(40, 14))
	var status := ""
	if bool(s.get("localOnly", false)) and bool(s.get("playable", false)):
		status = "本地可玩"
	elif bool(s.get("preview", false)):
		status = "预览"
	if status != "":
		var badge := _label(status, 7.5, C_MUTED)
		badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		_add(card, badge, Vector2(145, 6), Vector2(85, 14))
	_add(card, _label(str(s.get("name", "")), 9, C_TEXT), Vector2(12, 22), Vector2(218, 14))
	if s.get("nameZh", "") != s.get("name", ""):
		_add(card, _label(str(s.get("nameZh", "")), 8, C_MUTED), Vector2(12, 38), Vector2(150, 14))
	var turn_text := "%d–%d" % [int(s.get("firstTurn", 1)), int(s.get("lastTurn", 1))]
	var turns := _label(turn_text, 7.5, C_DIM)
	turns.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_add(card, turns, Vector2(160, 38), Vector2(70, 14))
	_hit(card, func():
		# 点击后整页重绘；先记下当前滚动位置，重绘后再恢复，避免列表跳回顶端。
		scenario_scroll = float(scroll.scroll_vertical)
		selected_scenario = sid
		_render())


func _restore_scenario_scroll(scroll: ScrollContainer) -> void:
	if scenario_scroll <= 0.0:
		return
	var target := int(scenario_scroll)
	# 新列表刚挂上树时内容高度还没算完，直接写会被夹回 0；等布局落定再恢复。
	await get_tree().process_frame
	await get_tree().process_frame
	if is_instance_valid(scroll):
		scroll.scroll_vertical = target


func _side_name(side: String) -> String:
	return str(_work_by_id(work_id).get("sideNames", {}).get(side, side))


func _scenario_brief(pos: Vector2, sz: Vector2, s: Dictionary) -> void:
	var panel := _panel(page_root, pos, sz, _style(C_CARD, C_LINE, 7))
	if s.is_empty():
		_add(panel, _label("没有剧本数据", 9, C_DIM), Vector2(18, 14), Vector2(240, 16))
		return

	_add(panel, _label(str(s.get("id", "")), 17, C_AMBER), Vector2(18, 10), Vector2(56, 24))
	_add(panel, _label(str(s.get("name", "")), 11.5, C_TEXT), Vector2(72, 12), Vector2(400, 18))
	_add(panel, _label(str(s.get("nameZh", "")), 8.5, C_MUTED), Vector2(72, 31), Vector2(300, 14))
	var meta := "第 %d–%d 回合 · %d 回合 · %s · %s先手" % [
		int(s.get("firstTurn", 1)), int(s.get("lastTurn", 1)),
		maxi(1, int(s.get("lastTurn", 1)) - int(s.get("firstTurn", 1)) + 1),
		WorkCatalog.weather_name(str(s.get("weather", ""))),
		_side_name(str(s.get("initiative", "")))]
	_add(panel, _label(meta, 8.5, C_MUTED), Vector2(18, 52), Vector2(440, 14))

	var rule := ColorRect.new()
	rule.color = C_LINE
	rule.color.a = 0.55
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_add(panel, rule, Vector2(18, 72), Vector2(464, 1))

	var by: Dictionary = s.get("unitsBySide", {})
	var sides_list: Array = _work_by_id(work_id).get("sides", [])
	if sides_list.size() < 2:
		sides_list = ["axis", "soviet"]
	var side_a := str(sides_list[0])
	var side_b := str(sides_list[1])
	_add(panel, _label("开局在图兵力", 8, C_MUTED), Vector2(18, 82), Vector2(100, 12))
	_add(panel, _label("%s %d" % [_side_name(side_a), int(by.get(side_a, 0))], 10, C_TEXT),
		Vector2(18, 96), Vector2(120, 16))
	_add(panel, _label("%s %d" % [_side_name(side_b), int(by.get(side_b, 0))], 10, C_TEXT),
		Vector2(18, 114), Vector2(120, 16))
	var reinf := int(s.get("reinforcements", 0))
	_add(panel, _label("增援 %d 批" % reinf if reinf > 0 else "无增援", 8, C_DIM),
		Vector2(18, 134), Vector2(140, 14))
	var air: Dictionary = s.get("air", {})
	_add(panel, _label("空中支援", 8, C_MUTED), Vector2(18, 156), Vector2(60, 12))
	var support := str(s.get("airSummary", ""))
	if support == "":
		support = "%s %d · %s %d" % [_side_name(side_a), int(air.get(side_a, 0)),
			_side_name(side_b), int(air.get(side_b, 0))]
	_add(panel, _label(support, 9, C_TEXT), Vector2(18, 170), Vector2(165, 14))
	var summary := str(s.get("victorySummary", ""))
	if summary != "":
		_add(panel, _label("胜利条件", 11, C_AMBER), Vector2(186, 81), Vector2(280, 16))
		var brief := _label(summary, 10, C_TEXT)
		brief.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		brief.vertical_alignment = VERTICAL_ALIGNMENT_TOP
		_add(panel, brief, Vector2(186, 103), Vector2(293, 72))
		var line := 178
		for target in s.get("targets", []):
			var caption := "%s   %s" % [target["name"], " / ".join(target["hexes"])]
			_add(panel, _label(caption, 9, C_MUTED), Vector2(186, line), Vector2(293, 14))
			line += 15
		return
	_add(panel, _label("VP 目标", 8, C_MUTED), Vector2(18, 192), Vector2(70, 12))
	_add(panel, _label("%d 处 · 合计 %d VP" % [
		(s.get("targets", []) as Array).size(), int(s.get("vpTotal", 0))], 8.5, C_AMBER),
		Vector2(18, 206), Vector2(160, 14))

	# VP 地点表：名称左、分值右。2.1/2.3 有 14 条（含「进入罗斯托夫」），行距压到 11。
	_add(panel, _label("VP 地点", 8, C_MUTED), Vector2(200, 82), Vector2(120, 12))
	var targets: Array = s.get("targets", [])
	var row_h := 11.0 if targets.size() > 12 else 12.0
	var y := 96.0
	for t in targets:
		var td: Dictionary = t
		_add(panel, _label(str(td.get("name", "")), 7.8, C_TEXT), Vector2(200, y), Vector2(238, row_h))
		var vp := _label(str(int(td.get("vp", 0))), 7.8, C_AMBER)
		vp.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		_add(panel, vp, Vector2(440, y), Vector2(40, row_h))
		y += row_h
		if y + row_h > 234.0:
			break


func _bands_text(s: Dictionary) -> String:
	var bands: Array = s.get("bands", [])
	if bands.is_empty():
		return str(s.get("victorySummary", ""))
	var parts: Array[String] = []
	for b in bands:
		var bd: Dictionary = b
		var mx := int(bd.get("max", 0))
		var head := "其余" if mx >= 999 else "≤%d" % mx
		if bd.has("min") and int(bd["min"]) > -999:
			var mn := int(bd["min"])
			head = "≥%d" % mn if mx >= 999 else ("%d" % mn if mn == mx else "%d–%d" % [mn, mx])
		parts.append("%s %s" % [head, str(bd.get("text", ""))])
	return "VP 阈值：" + " · ".join(parts)


# ------------------------------------------------------------------ settings
func _render_settings() -> void:
	_header("设置", "main")
	_hint("本地设置 · 保存到 user://settings.cfg", Vector2(10, 46), 500.0)

	var row := _settings_row(Vector2(56, 92), "全屏", "无边框铺满屏幕")
	_toggle(row, Vector2(690, 16), AppSettings.fullscreen, func():
		AppSettings.set_fullscreen(not AppSettings.fullscreen)
		AppSettings.apply(get_window())
		_render())

	row = _settings_row(Vector2(56, 158), "界面缩放", "适配不同屏幕：盘面与菜单一起缩放")
	for i in AppSettings.SCALES.size():
		var scale_value := float(AppSettings.SCALES[i])
		var on := absf(scale_value - AppSettings.ui_scale) < 0.01
		var seg := _panel(row, Vector2(536 + i * 66, 14), Vector2(60, 28),
			_style(C_RED if on else C_CARD2, C_RED_LINE if on else C_LINE, 5))
		var seg_label := _label("%d%%" % int(round(scale_value * 100.0)), 9,
			Color(0.96, 0.91, 0.82) if on else C_MUTED)
		seg_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_add(seg, seg_label, Vector2.ZERO, seg.size)
		_hit(seg, func():
			AppSettings.set_ui_scale(scale_value)
			AppSettings.apply(get_window())
			_render())

	row = _settings_row(Vector2(56, 224), "重置", "全屏关、缩放回到 100%")
	var reset := _panel(row, Vector2(636, 14), Vector2(116, 28), _style(C_CARD2, C_LINE, 5))
	var reset_label := _label("恢复默认", 9, C_TEXT)
	reset_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_add(reset, reset_label, Vector2.ZERO, reset.size)
	_hit(reset, func():
		AppSettings.reset()
		AppSettings.apply(get_window())
		_render())

	var done := _panel(page_root, Vector2(700, 330), Vector2(140, 32),
		_style(C_GREEN, C_GREEN_LINE, 5))
	var done_label := _label("完成", 10, Color(0.92, 0.95, 0.89))
	done_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_add(done, done_label, Vector2.ZERO, done.size)
	_hit(done, func(): _goto("main"))


func _settings_row(pos: Vector2, title: String, note: String) -> Panel:
	var row := _panel(page_root, pos, Vector2(784, 56), _style(C_CARD, C_LINE, 6))
	_add(row, _label(title, 11, C_TEXT), Vector2(18, 8), Vector2(300, 24))
	_add(row, _label(note, 8.5, C_MUTED), Vector2(18, 32), Vector2(460, 16))
	return row


func _toggle(parent: Control, pos: Vector2, on: bool, cb: Callable) -> void:
	var track := _panel(parent, pos, Vector2(44, 24),
		_style(C_GREEN if on else C_INSET, C_GREEN_LINE if on else C_LINE, 12))
	_knob(track, on)
	_hit(track, cb)


func _knob(track: Control, on: bool) -> void:
	var knob := _panel(track, Vector2(22 if on else 4, 3), Vector2(18, 18),
		_style(Color(0.92, 0.95, 0.89) if on else C_MUTED, Color(0, 0, 0, 0), 9))
	knob.size = Vector2(18, 18)


# ------------------------------------------------------------------ lobby
## 大厅照斯摩棱斯克那一套：房号 + 房名 + 两席（房主执一方、对手执另一方），
## 席位填满才允许房主开局。区别在于传输层：那边是 Node 服务端 + 轮询 seq，
## 这里还没有网络，房间存在本机进程里，空席位用 AI 或本机玩家补位。
func _side_text(side: String) -> String:
	if side == "axis":
		return "德军"
	if side == "soviet":
		return "苏军"
	return side
func _render_lobby() -> void:
	_header("联机大厅", "multi", "%d 个房间" % LobbyRoomData.rooms.size())
	_hint("传输层未接入：房间只在本机，空席位由 AI 或本机第二位玩家补位",
		Vector2(56, 52), 520.0)

	var list_panel := _panel(page_root, Vector2(56, 84), Vector2(500, 268), _style(C_CARD, C_LINE, 7))
	_add(list_panel, _label("房间", 8.5, C_MUTED), Vector2(14, 10), Vector2(120, 16))
	if LobbyRoomData.rooms.is_empty():
		var empty := _label("还没有房间，先在右侧建一间", 9.5, C_DIM)
		empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_add(list_panel, empty, Vector2(0, 108), Vector2(500, 20))
	else:
		var y := 34.0
		for r in LobbyRoomData.rooms:
			_room_row(list_panel, r, y)
			y += 44.0

	var side_panel := _panel(page_root, Vector2(572, 84), Vector2(268, 268),
		_style(C_CARD2, C_LINE, 7))
	_add(side_panel, _label("创建房间", 8.5, C_MUTED), Vector2(14, 10), Vector2(140, 16))
	_add(side_panel, _label("房名", 8.5, C_TEXT), Vector2(14, 34), Vector2(80, 14))
	var name_edit := LineEdit.new()
	name_edit.text = room_name_input
	name_edit.custom_minimum_size = Vector2(240, 26)
	name_edit.add_theme_font_size_override("font_size", 9)
	name_edit.add_theme_color_override("font_color", C_TEXT)
	name_edit.add_theme_color_override("font_placeholder_color", C_DIM)
	name_edit.add_theme_stylebox_override("normal", _style(C_INSET, C_LINE, 5))
	name_edit.add_theme_stylebox_override("focus", _style(C_INSET, C_AMBER, 5))
	name_edit.text_changed.connect(func(t: String): room_name_input = t)
	_add(side_panel, name_edit, Vector2(14, 50), Vector2(240, 26))

	_add(side_panel, _label("你的席位", 8.5, C_TEXT), Vector2(14, 86), Vector2(100, 14))
	var seat_defs := [["德军", "axis"], ["苏军", "soviet"]]
	for i in seat_defs.size():
		var on: bool = lobby_seat == str(seat_defs[i][1])
		var pill := _panel(side_panel, Vector2(14 + i * 66, 104), Vector2(60, 26),
			_style(C_RED if on else C_INSET, C_RED_LINE if on else C_LINE, 5))
		var pill_label := _label(str(seat_defs[i][0]), 9,
			Color(0.96, 0.91, 0.82) if on else C_MUTED)
		pill_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_add(pill, pill_label, Vector2.ZERO, pill.size)
		_hit(pill, func():
			lobby_seat = str(seat_defs[i][1])
			_render())

	_add(side_panel, _label("房主执所选席位，对手执另一方", 8, C_DIM),
		Vector2(14, 138), Vector2(240, 14))

	var create := _panel(side_panel, Vector2(14, 196), Vector2(240, 32),
		_style(C_GREEN, C_GREEN_LINE, 5))
	var create_label := _label("创建房间 →", 10, Color(0.92, 0.95, 0.89))
	create_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_add(create, create_label, Vector2.ZERO, create.size)
	_hit(create, func(): _create_room())
	_add(side_panel, _label("对局从房间里进入作品与剧本", 8, C_DIM),
		Vector2(14, 236), Vector2(240, 14))


func _room_row(parent: Control, r, y: float) -> void:
	var here: bool = r == room
	var normal := _style(C_INSET, C_AMBER if here else C_LINE, 6)
	var card := _panel(parent, Vector2(12, y), Vector2(476, 38), normal)
	_hit(card, func():
		room = r
		_goto("room"), normal, _style(C_CARD2, C_AMBER, 6))
	_add(card, _label(r.room_name, 10.5, C_TEXT), Vector2(12, 4), Vector2(250, 18))
	var meta := "%s · 房主 %s · %s" % [r.code, _side_text(r.host_seat),
		r.guest_label()]
	_add(card, _label(meta, 8, C_MUTED), Vector2(12, 22), Vector2(300, 14))
	var state_text := "你在房间" if here else ("已满" if r.seat_filled() else "可加入")
	var state := _label(state_text, 8.5, C_AMBER if here else C_MUTED)
	state.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_add(card, state, Vector2(348, 4), Vector2(116, 18))
	var seats := _label("%s / %s" % [_side_text(r.host_seat), _side_text(r.guest_seat())],
		8, C_DIM)
	seats.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_add(card, seats, Vector2(348, 22), Vector2(116, 14))


func _create_room() -> void:
	room = LobbyRoomData.new()
	room.setup(room_name_input, lobby_seat)
	LobbyRoomData.rooms.append(room)
	mode_from_room = false
	_goto("room")


# ------------------------------------------------------------------ room
func _render_room() -> void:
	var r = room
	if r == null:
		_goto("lobby")
		return
	_header("房间", "lobby", r.room_name)
	_hint("房主 %s · 你是房主；席位填满后由你开局" % _side_text(r.host_seat),
		Vector2(56, 52), 520.0)

	var head := _panel(page_root, Vector2(56, 84), Vector2(784, 96), _style(C_CARD, C_LINE, 7))
	_add(head, _label("房号", 8.5, C_MUTED), Vector2(18, 12), Vector2(60, 14))
	_add(head, _label(r.code, 30, C_TEXT), Vector2(16, 32), Vector2(260, 46))
	_add(head, _label("把房号报给对手即可加入（传输层接入后）", 8, C_DIM),
		Vector2(18, 76), Vector2(320, 14))
	var mode_text: String = "模式待定 · 先补对手" if not r.seat_filled() else ("模式 " + r.mode())
	_add(head, _label(mode_text, 10, C_AMBER), Vector2(392, 16), Vector2(360, 18))
	_add(head, _label("%s 对 %s" % [_side_text(r.host_seat),
		_side_text(r.guest_seat())], 13, C_TEXT), Vector2(392, 40), Vector2(360, 22))
	_add(head, _label("开局后按阶段交替行动", 8, C_MUTED), Vector2(392, 66), Vector2(360, 14))

	var seats := _panel(page_root, Vector2(56, 192), Vector2(500, 134), _style(C_CARD, C_LINE, 7))
	_add(seats, _label("席位", 8.5, C_MUTED), Vector2(14, 10), Vector2(80, 14))
	_seat_row(seats, 32.0, r.host_seat, "房主", "你", true)
	_seat_row(seats, 78.0, r.guest_seat(), "对手", r.guest_label(), r.seat_filled())

	var acts := _panel(page_root, Vector2(572, 192), Vector2(268, 134),
		_style(C_CARD2, C_LINE, 7))
	_add(acts, _label("对手", 8.5, C_MUTED), Vector2(14, 10), Vector2(80, 14))
	var leave := _panel(acts, Vector2(190, 6), Vector2(64, 20), _style(C_INSET, C_LINE, 4))
	var leave_label := _label("离开", 8, C_MUTED)
	leave_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_add(leave, leave_label, Vector2.ZERO, leave.size)
	_hit(leave, func(): _leave_room(r))
	if not r.seat_filled():
		_fill_button(acts, Vector2(14, 32), "AI 补位", func(): _fill_seat("ai"))
		_fill_button(acts, Vector2(14, 66), "本机双人", func(): _fill_seat("local"))
		_add(acts, _label("AI 补位即 PVE，本机双人即同机 PVP", 8, C_DIM),
			Vector2(14, 102), Vector2(240, 14))
	else:
		_add(acts, _label("%s 占 %s 席" % [r.guest_label(),
			_side_text(r.guest_seat())], 9, C_TEXT), Vector2(14, 34), Vector2(240, 16))
		var swap := _panel(acts, Vector2(14, 58), Vector2(110, 26), _style(C_INSET, C_LINE, 5))
		var swap_label := _label("换对手", 8.5, C_MUTED)
		swap_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_add(swap, swap_label, Vector2.ZERO, swap.size)
		_hit(swap, func():
			r.guest_kind = ""
			room = r
			_render())
		var go := _panel(acts, Vector2(134, 58), Vector2(120, 26), _style(C_GREEN, C_GREEN_LINE, 5))
		var go_label := _label("开局 →", 9.5, Color(0.92, 0.95, 0.89))
		go_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_add(go, go_label, Vector2.ZERO, go.size)
		_hit(go, func(): _start_from_room(r))


func _seat_row(parent: Control, y: float, side: String, role: String, who: String,
		filled: bool) -> void:
	var row := _panel(parent, Vector2(12, y), Vector2(476, 38),
		_style(C_INSET, C_GREEN_LINE if filled else C_LINE, 6))
	var dot := _panel(row, Vector2(10, 15), Vector2(8, 8),
		_style(C_GREEN_LINE if filled else C_DIM, Color(0, 0, 0, 0), 4))
	dot.size = Vector2(8, 8)
	_add(row, _label(_side_text(side), 10.5, C_TEXT), Vector2(28, 4), Vector2(200, 18))
	_add(row, _label(role, 8, C_DIM), Vector2(28, 22), Vector2(200, 14))
	var who_label := _label(who, 9.5, C_MUTED if not filled else C_AMBER)
	who_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_add(row, who_label, Vector2(316, 0), Vector2(146, 38))


func _fill_button(parent: Control, pos: Vector2, text_value: String, cb: Callable) -> void:
	var b := _panel(parent, pos, Vector2(240, 30), _style(C_INSET, C_LINE, 5))
	var bl := _label(text_value, 9.5, C_TEXT)
	bl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_add(b, bl, Vector2.ZERO, b.size)
	_hit(b, cb, _style(C_INSET, C_LINE, 5), _style(C_CARD2, C_AMBER, 5))


func _fill_seat(kind: String) -> void:
	if room == null:
		return
	room.guest_kind = kind
	_render()


func _start_from_room(r) -> void:
	if r == null or not r.seat_filled():
		return
	mode_group = "multi"
	mode_name = r.mode()
	mode_from_room = true
	player_side = r.host_seat
	page = "works"
	_render()


func _leave_room(r) -> void:
	if r != null:
		LobbyRoomData.rooms.erase(r)
	if room == r:
		room = null
	_goto("lobby")


# ------------------------------------------------------------------ launch
func _start_game(work: String, sid: String) -> void:
	var entry := _work_by_id(work)
	if not entry.is_empty():
		var pick := _scenario_by_id(entry.get("scenarios", []), sid)
		if not bool(entry.get("has_map", false)) or pick.is_empty():
			return
		if not bool(pick.get("playable", false)) and not bool(pick.get("preview", false)):
			return
		if (bool(pick.get("localOnly", false)) or bool(pick.get("preview", false))) and mode_name != "SOLO":
			return
	work_id = work
	scenario_id = sid
	var app: Variant = GAME_SCENE.instantiate()
	app.name = "Main"
	app.work_id = work
	app.scenario_id = sid
	app.game_mode = mode_name
	if mode_name.contains("PVE"):
		app.player_side = _resolve_player_side(work, player_side)
		# The shell sets ai_side from the work profile; the two works use
		# different side ids (axis/soviet vs german/allied).
		app.ai_side = ""
	add_child(app)
	app.exit_to_menu.connect(_on_back_to_menu)
	page_root.visible = false
	_dim.visible = false
	_bg.visible = false


func _on_back_to_menu() -> void:
	var app := get_node_or_null("Main")
	if app != null:
		remove_child(app)
		app.queue_free()
	page_root.visible = true
	_dim.visible = true
	_bg.visible = true
	page = "main"
	mode_name = ""
	scenario_id = ""
	_render()
