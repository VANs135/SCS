class_name BoardView
extends Control

signal hex_clicked(hex_key: String)
signal hex_double_clicked(hex_key: String)
## 右键或触摸长按：补充当前堆叠的上下文菜单。at 是视口坐标，供弹出菜单定位。
signal hex_long_pressed(hex_key: String, at: Vector2)
signal hex_hovered(hex_key: String)
signal march_finished
signal turn_cell_clicked(turn: int)
signal track_info_clicked(key: String, anchor: Vector2, turn: int)
## 联机协作覆盖层的本机动作：stroke / marker / erase / cursor，由外壳转发给裁判。
signal overlay_action(op: String, payload: Dictionary)

const NetProto = preload("res://scripts/net/protocol.gd")


## 覆盖层独立绘制子层：把光标/画笔/橡皮从盘面主画布拆出来，
## 光标移动与落笔只重画轻量覆盖层，不再连带整张地图和算子每帧重绘。
class OverlayLayer:
	extends Control
	var board = null
	var static_layer := false
	var bucket := -1

	func _draw() -> void:
		if board != null:
			board._draw_overlay_layer(self, static_layer, bucket)

## 地图层小标记（持续炮击/工兵作业等）相对格半径的尺寸：压在格角，不盖住算子。
const WORK_MARKER_SCALE := 0.53

var state
var map_texture: Texture2D
## 剧本战场范围之外的格心（地图坐标）。这些格在盘面上整片压灰，玩家一眼能看出
## 哪块地图本剧本不参战。空数组表示整图都在范围内。
var _out_area: Array[Vector2] = []
## 压灰遮罩：按 1/6 地图分辨率把范围外格烘成一张 RGBA 贴图，_draw 只画一张
## 贴图。INS 5.5 有 10896 个范围外格，逐格画多边形会把每帧顶到 16ms 以上。
var _out_mask: ImageTexture
var counter_textures: Dictionary = {}
var _pick_cells := {}
var _map_size := Vector2.ZERO

var selected_hex: String = ""
var selected_unit: String = ""
var selected_units: Array = []
## 战斗阶段可以同时圈中多堆叠：每个 hex 画一圈琥珀色选择环。
var selected_hexes: Array = []
var target_hex: String = ""
var selection_color := Color(1.0, 0.82, 0.25)
## Movement uses a green wash with no perimeter frame; the old amber outline made
## the range look like a selected target instead of a walkable area.
const MOVE_RANGE_FILL := Color(0.36, 0.80, 0.40, 0.20)
const MOVE_SELECT_COLOR := Color(0.62, 0.92, 0.36, 0.95)
var highlights: Dictionary = {}  # hex -> Color
## 工兵作业的格边标记：每项 {a, b, col}，沿 a、b 两格的共享边画一条粗线。
var edge_marks: Array = []
## 格边上的贴图标记：每项 {a, b, texture}，图面箭头默认朝上，绘制时旋到 b 格方向。
var edge_image_markers: Array = []
## 战斗阶段可打的敌格：单独存一份，环压在算子之上，带守军的格子也能一眼看出。
var combat_hexes: Array = []
## INS 2.1: DZ/LZ 标记（格 -> {kind, sel, image}），以及选中标记的历史格提示。
var dz_marks: Dictionary = {}
var dz_ghost := ""
## 历史 DZ 原文有「A or B」两格时，把可选的格都压一层金色，点哪格选哪格。
var dz_choices: Array = []
## DZ/LZ 原版标记贴图缓存：res 路径 -> Texture2D。
var dz_mark_textures: Dictionary = {}
## Initial setup: legal hexes for the selected `w/i N` group. Lime wash + ring,
## matching the Smolensk setup highlighting instead of the amber movement range.
var setup_hexes: Dictionary = {}
## Initial setup: every counter that belongs to a movable `w/i N` group on the
## current side. These stacks get a lime halo so the whole setup pool is visible
## before the player opens one of them.
var setup_units: Dictionary = {}
## Counters that have already acted in the current phase. Their stack is dimmed
## until `begin_phase()` resets the side's movement/attack/shot records.
var done_units: Dictionary = {}
## 移动范围：可达格整片淡绿填充，不画黄色外轮廓。
var range_hexes: Dictionary = {}
## 2.5 离图炮兵覆盖：炮台不在盘上，所以只在能被覆盖的敌格上压一层琥珀。
var offmap_hexes: Array = []
## 移动中可突袭的目标格（红环），以及进击阶段还能动的本单位格（琥珀小点）。
var overrun_hexes: Array = []
var exploit_hexes: Array = []
## 战后选择：撤退可选落点（青环）、可推进单位所在格（蓝环）。
var choice_hexes: Array = []
var advance_hexes: Array = []
## 战后选择窗里当前点选/聚焦的那处堆叠：只在窗口未确认时亮一圈亮金环。
var choice_focus_hex: String = ""
## 2.1d 滑翔机修正：散落格与它的六邻格（含散落格本身 = 不修正）。
var dz_adjust_hexes: Array = []
var dz_adjust_from: String = ""
## INS 3.3：被玩家延迟的德军增援组，沿地图外缘摆出来给对手看。
var held_reinf: Array = []
## 地图上印刷的回合记录轨：几何（地图像素）、双方回合标记贴图、每格援军数量。
var turn_track: Dictionary = {}
const PrintedTracks = preload("res://scripts/ui/printed_tracks.gd")
var printed_tracks: PrintedTracks
## INS 1.8b：印刷图 D 幅上的 0–9 炮兵弹药记录轨；四组标记（德军/1AB/82/101）共用同一条轨。
var ammo_track_view: PrintedTracks
var turn_marker_textures: Dictionary = {}
var status_marker_textures: Dictionary = {}
var track_reinf: Dictionary = {}  # 回合数 -> {"<side>_units": [uid...]}，键是作品侧别
var mode: String = "normal"

## 逐格行进：把一个算子沿路径插值画出来，走完再发信号让外壳落子。
var march_uid: String = ""
var march_path: Array = []
var march_group: Array = []
var march_step_time := 0.085
var _march_t := 0.0
## host uid -> [{uid, anchor}]：被携带者缩小贴到携带者算子上。
var carried_badges: Dictionary = {}
## 联机花色只显示己方算子：由 app 设为当前视角方；空串（单机）不做限制。
var viewer_side := ""

## 联机协作覆盖层：其他玩家光标（花色符号）+ 可擦除画笔/标记。
## 全部用地图归一化坐标保存，仅本机渲染，不进入 GameState/选格/移动/战斗。
const OVERLAY_MAX_POINTS := 256
const OVERLAY_MAX_ITEMS := 256
## 已落账笔画按 id 分桶画在多个静态子层：新增/擦除一条只重画它所属的桶，
## 画了很多线条后落笔不再重画全部线条。
const OVERLAY_STATIC_BUCKETS := 8
const OVERLAY_CURSOR_TTL_MS := 12000
const OVERLAY_CURSOR_INTERVAL_MS := 140
const OVERLAY_CURSOR_KEEPALIVE_MS := 3000
const OVERLAY_MARKER_TTL_MS := 3000
## 橡皮擦半径（屏幕像素）：可调大小，小可点擦单条，大可成片扫除。
const OVERLAY_ERASE_MIN_RADIUS := 8.0
const OVERLAY_ERASE_RADIUS := 46.0
const OVERLAY_ERASE_MAX_RADIUS := 96.0
## 画笔可选色：黑、红、蓝、绿、橙、紫、青、品红。
const OVERLAY_PALETTE := [
	Color(0.12, 0.11, 0.10, 1.0),
	Color(0.84, 0.20, 0.15, 1.0),
	Color(0.12, 0.48, 0.88, 1.0),
	Color(0.16, 0.64, 0.32, 1.0),
	Color(0.92, 0.50, 0.08, 1.0),
	Color(0.56, 0.26, 0.82, 1.0),
	Color(0.08, 0.66, 0.66, 1.0),
	Color(0.88, 0.20, 0.60, 1.0),
]
var overlay_enabled := false
var overlay_local_suit := -1
var overlay_local_seat := ""
var overlay_tool := ""          # "" / paint / mark / erase
var overlay_items: Array = []   # [{id, kind, seat, suit, points|x,y}|{id, kind, seat, suit, x, y, expires}]
var overlay_cursors: Dictionary = {}  # seat -> {x, y, suit, active, seen}
var overlay_paint_color := 0
var _overlay_color_picked := false
var overlay_erase_radius := OVERLAY_ERASE_RADIUS
var _overlay_stroke_active := false
var _overlay_stroke_points: Array = []
var _overlay_stroke_id := ""
var _overlay_stroke_suit := 0
var _overlay_stroke_color := 0
var _overlay_pointer_down := false
var _overlay_touch_index := -1
var _overlay_touch_pos := Vector2.ZERO
var _overlay_erase_hover := ""
var _overlay_erase_pos := Vector2(-1.0, -1.0)
var _overlay_seq := 0
var _overlay_cursor_sent_ms := 0
var _overlay_cursor_sent_pos := Vector2(-1.0, -1.0)
var _overlay_static_layer: Control = null
var _overlay_static_layers: Array = []
var _overlay_dynamic_layer: Control = null
var _overlay_layer_sig := ""
var _overlay_bbox_cache: Dictionary = {}  # id -> Rect2 归一化包围盒，供橡皮擦快速排除

## 空降落盘：单位先出现在格子上方，再落到格里。按 hex 记录已经过的动画时间。
const LANDING_TIME := 0.50
var landing_anims: Dictionary = {}

var _unit_bucket := {}

## Player-switchable overlays pushed by the shell. Both control areas are shown
## at once: `overlay_zoc` is the first side, `overlay_zoc_alt` the second, drawn
## slightly inset so a hex held by both sides shows one wash inside the other.
var overlay_zoc: Dictionary = {}
var overlay_zoc_alt: Dictionary = {}
var overlay_supply: Dictionary = {}
## INS 1.12a(d): enemy 3-hex road-march exclusion, shown only while air-dropping.
var airdrop_warn: Dictionary = {}
var work_markers: Array = []
## 空中弹幕已安排的飞机：{hex, texture}。贴在目标格下沿，避免只剩琥珀框看不出机种。
var air_orders: Array = []
## 伞降批次还没落地时的跳伞小人占位：{hex, texture}，一个算子一枚。
var para_markers: Array = []
## AA Fired 标记单独压在最上层：防空炮已开火后，该标记不能被算子正面盖住。
var aa_markers: Array = []
var show_vp: bool = true
const VictoryBadge = preload("res://scripts/ui/victory_badge.gd")
var victory_marks := {}
var victory_focus := ""
var victory_route: Array = []
var objective_sides: Dictionary = {}
## VP 目标格缓存：剧本目标格在整局内不变，避免每次重绘都重新解析/计算。
var _vp_hexes_cache: Array = []
var _vp_cache_ready := false

var zoom: float = 3.2
var view_center := Vector2(2805.0, 1815.0)
var _fit_scale: float = 0.1
var _drag_start := Vector2.ZERO
var _drag_last := Vector2.ZERO
var _dragging := false
var _moved := false
var _press_time := 0.0
var _suppress_click := false
var _last_tap_msec := 0
var _last_tap_hex := ""
var _touches: Dictionary = {}       # touch index -> position, for pinch zoom
var _pinch_dist := 0.0
var _last_touch_at := 0            # ms; keeps emulated mouse from double-handling
## 触摸长按 550 ms 后弹上下文菜单；用递增 token 取消已经松手/开始拖动的等待。
var _long_press_seq := 0
## 鼠标当前压在哪个格上；预判卡跟着它走，触屏没有悬停时由调用方退回首目标。
var _hover_hex := ""
var battle_fx: BattleFx = null

const BOARD_BG := Color(0.043, 0.035, 0.027)
const GRID_COLOR := Color(0.08, 0.07, 0.05, 0.20)
const EXIT_FILL := Color(0.30, 0.52, 0.86, 0.30)
const EXIT_EDGE := Color(0.62, 0.80, 1.00, 0.95)
const EXIT_TEXT := Color(0.90, 0.95, 1.00, 0.95)
const TARGET_COLOR := Color(0.72, 0.26, 0.18)
## 填色格的对比度档位：可移动范围、可放增援格、撤离格、撤退/推进落点共用一套。
## 扫描图本身米黄+草绿就杂，弱alpha的绿/琥珀几乎看不出；这里按档位整体抬不透明度
## 并给填色格补一道同色描边，让「能去哪、能放哪」和地形底色分开。
## soft = 旧观感（只抬一点）；clear = 默认；bold = 更重、带更粗描边。
const FILL_STYLES := {
	"soft": {"boost": 1.25, "edge_alpha": 0.0, "edge_width": 0.0},
	"clear": {"boost": 1.9, "edge_alpha": 0.85, "edge_width": 1.6},
	"bold": {"boost": 2.6, "edge_alpha": 1.0, "edge_width": 2.4},
}
var fill_style := ""  # 空串 = 跟随设置里选的档位（AppSettings.fill_style），测试/探针可强制指定
var reinf_hexes: Array = []  # 可放增援的格（外壳按选中算子铺，绘制走 fill_style）
## 战场范围遮罩的分辨率除数（越小越清，内存越大）。烘一次后缓存到 user://，
## 换剧本/换作品靠 _mask_cache_path() 里的键区分。
const MASK_DIV := 6.0


func setup(game_state, texture: Texture2D, counters: Dictionary) -> void:
	state = game_state
	map_texture = texture
	# 算子、轨道和格心使用同一套原图坐标，贴图可用任意分辨率。
	var meta: Dictionary = state.map.get("meta", {})
	var wh: Array = meta.get("image_wh", [])
	_map_size = texture.get_size() if texture != null else Vector2.ZERO
	if wh.size() == 2:
		_map_size = Vector2(wh[0], wh[1])
	elif meta.has("image_w") and meta.has("image_h"):
		_map_size = Vector2(meta["image_w"], meta["image_h"])
	_pick_cells.clear()
	var span := _hex_r() * 2.0
	for hx in state.hexes:
		var h: Dictionary = state.hexes[hx]
		var center := Vector2(h["cx"], h["cy"])
		var cell := Vector2i((center / span).floor())
		_pick_cells.get_or_add(cell, []).append(hx)
	counter_textures = counters
	printed_tracks = null
	if state.profile != null and state.profile.has_method("printed_tracks"):
		printed_tracks = PrintedTracks.new(state.profile.printed_tracks(state), dz_texture)
	ammo_track_view = null
	if state.profile != null and state.profile.has_method("ammo_track_layout"):
		ammo_track_view = PrintedTracks.new(state.profile.ammo_track_layout(state), dz_texture)
	_out_area.clear()
	if state.profile != null and state.profile.has_method("in_play_area"):
		for hx in state.hexes:
			var h: Dictionary = state.hexes[hx]
			if h.is_empty() or not h.has("cx"):
				continue
			if not bool(state.profile.in_play_area(str(hx))):
				_out_area.append(Vector2(float(h["cx"]), float(h["cy"])))
	if not _out_area.is_empty():
		_out_mask = _load_cached_mask()
		if _out_mask == null:
			var img := _build_out_mask_image(MASK_DIV)
			if img != null:
				_save_cached_mask(img)
				_out_mask = ImageTexture.create_from_image(img)
	else:
		_out_mask = null
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true
	_vp_hexes_cache.clear()
	_vp_cache_ready = false
	_recalc_fit()
	if battle_fx == null:
		battle_fx = BattleFx.new()
		battle_fx.name = "BattleFx"
		add_child(battle_fx)
	_ensure_overlay_layers()
	battle_fx.setup(self)
	battle_fx.reset()


func zoom_in() -> void:
	_zoom_at(size * 0.5, 1.18)


func zoom_out() -> void:
	_zoom_at(size * 0.5, 1.0 / 1.18)


func _hex_r() -> float:
	if state != null:
		return float(state.map.get("meta", {}).get("size_R", 59.7))
	return 59.7


func _logical_size() -> Vector2:
	return _map_size


## 当前生效档位：显式指定的优先，否则取设置页里玩家选的那一档。
func fill_style_key() -> String:
	if fill_style != "" and FILL_STYLES.has(fill_style):
		return fill_style
	return str(AppSettings.fill_style)


## 填色格按当前档位算不透明度：基准值 × boost，封顶 0.85 免得整格糊成实色。
func fill_alpha(base: float) -> float:
	var st: Dictionary = FILL_STYLES.get(fill_style_key(), FILL_STYLES["clear"])
	return clampf(base * float(st.get("boost", 1.0)), 0.0, 0.85)


## 填色格要不要描边、描多粗（描边颜色沿用填色的色相，只是不透明）。
func fill_edge_alpha() -> float:
	var st: Dictionary = FILL_STYLES.get(fill_style_key(), FILL_STYLES["clear"])
	return float(st.get("edge_alpha", 0.0))


func fill_edge_width() -> float:
	var st: Dictionary = FILL_STYLES.get(fill_style_key(), FILL_STYLES["clear"])
	return float(st.get("edge_width", 0.0))


## 缓存键：作品 + 剧本 + 范围字段 + 范围外格数 + 地图尺寸 + 除数。
## 剧本或地图一改，键就变，旧缓存自然失效，不会画出上一版的灰区。
func _mask_cache_path() -> String:
	var work_id := str(state.profile.work_id) if state != null and state.profile != null else ""
	var sid := ""
	var area := ""
	if state != null and state.scenario is Dictionary:
		sid = str(state.scenario.get("scenarioId", ""))
		area = JSON.stringify(state.scenario.get("playAreaSheets", state.scenario.get("playingArea", {})))
	var ts := _logical_size()
	var raw := "%s|%s|%s|%d|%d|%d|%.0f" % [work_id, sid, area, _out_area.size(),
		int(ts.x), int(ts.y), MASK_DIV]
	if work_id == "":
		return ""
	return "user://area_mask/%s.png" % raw.md5_text()


## 预算好的遮罩（上一局烘过就直接读，INS 5.12 这种大范围剧本省 0.2–0.4 s）。
func _load_cached_mask() -> ImageTexture:
	var path := _mask_cache_path()
	if path == "" or not FileAccess.file_exists(path):
		return null
	var img := Image.load_from_file(ProjectSettings.globalize_path(path))
	if img == null:
		return null
	return ImageTexture.create_from_image(img)


func _save_cached_mask(img: Image) -> void:
	var path := _mask_cache_path()
	if path == "" or img == null:
		return
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("user://area_mask"))
	img.save_png(ProjectSettings.globalize_path(path))


func _recalc_fit() -> void:
	if map_texture == null:
		return
	var ts := _logical_size()
	if ts.x <= 0 or ts.y <= 0:
		return
	_fit_scale = min(size.x / ts.x, size.y / ts.y)
	_clamp_view()
	queue_redraw()


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		_recalc_fit()
	elif what == NOTIFICATION_MOUSE_EXIT:
		_overlay_emit_cursor(Vector2.ZERO, false)
		if _overlay_erase_pos.x >= 0.0 or _overlay_erase_hover != "":
			_overlay_erase_pos = Vector2(-1.0, -1.0)
			_overlay_erase_hover = ""
			_overlay_dynamic_dirty()


func _scale() -> float:
	return _fit_scale * zoom


func map_to_screen(p: Vector2) -> Vector2:
	return (p - view_center) * _scale() + size * 0.5


func screen_to_map(p: Vector2) -> Vector2:
	return (p - size * 0.5) / _scale() + view_center


## 3.2 炸桥标记的落点：取第一条桥跨两端格心的中点，正好压在格边上。
## 全格桥没有跨两端的问题，调用方仍用格心。
func _bridge_edge_anchor(b: Dictionary, fallback: Vector2) -> Vector2:
	for sp in b.get("spans", []):
		if not (sp is Array) or sp.size() < 2:
			continue
		var a := str(sp[0])
		var c := str(sp[1])
		if not state.hexes.has(a) or not state.hexes.has(c):
			continue
		var ha: Dictionary = state.hexes[a]
		var hc: Dictionary = state.hexes[c]
		return (map_to_screen(Vector2(float(ha["cx"]), float(ha["cy"])))
			+ map_to_screen(Vector2(float(hc["cx"]), float(hc["cy"])))) * 0.5
	return fallback


func focus_hex(hx: String) -> void:
	if state == null or not state.hexes.has(hx):
		return
	var h = state.hexes[hx]
	view_center = Vector2(float(h["cx"]), float(h["cy"]))
	_clamp_view()
	queue_redraw()


func _click_track(pos: Vector2) -> bool:
	var turn := pick_track_turn(pos)
	if printed_tracks != null:
		var key := "turn" if turn > 0 else printed_tracks.key_at(screen_to_map(pos))
		if key != "":
			track_info_clicked.emit(key, position + pos, turn)
			return true
	elif turn > 0:
		turn_cell_clicked.emit(turn)
		return true
	return false


func set_highlights(d: Dictionary) -> void:
	# 拷贝一份：clear_selection 会就地 clear 这个字典，若与调用方共享引用，
	# 调用方后填的高亮会被一起清掉（战斗目标格点完就不亮）。
	highlights = d.duplicate()
	queue_redraw()


func clear_selection_highlights() -> void:
	highlights.clear()
	combat_hexes.clear()
	range_hexes.clear()
	offmap_hexes.clear()
	overrun_hexes.clear()
	exploit_hexes.clear()
	choice_hexes.clear()
	advance_hexes.clear()
	choice_focus_hex = ""
	dz_adjust_hexes.clear()
	dz_adjust_from = ""
	dz_choices.clear()


## 格边标记（工兵可选作业边）：只换不叠，每次进/退工兵态整批替换。
func set_edge_marks(marks: Array) -> void:
	edge_marks = marks.duplicate(true)
	queue_redraw()


func clear_selection() -> void:
	selected_hex = ""
	selected_unit = ""
	selected_units.clear()
	selected_hexes.clear()
	target_hex = ""
	mode = "normal"
	highlights.clear()
	combat_hexes.clear()
	setup_hexes.clear()
	range_hexes.clear()
	offmap_hexes.clear()
	overrun_hexes.clear()
	exploit_hexes.clear()
	choice_hexes.clear()
	advance_hexes.clear()
	choice_focus_hex = ""
	dz_adjust_hexes.clear()
	dz_adjust_from = ""
	dz_choices.clear()
	edge_marks.clear()
	edge_image_markers.clear()
	queue_redraw()


# ---------------------------------------------------------------- march
## 逐格行进：路径是 hex 列表（含起点）。外壳等 march_finished 再真正改状态。
func start_march(unit_id: String, path: Array, step_time := 0.085, group: Array = []) -> void:
	if path.size() < 2:
		march_finished.emit()
		return
	march_uid = unit_id
	march_path = path.duplicate()
	march_group = group.duplicate() if not group.is_empty() else [unit_id]
	march_step_time = maxf(0.03, step_time)
	_march_t = 0.0
	if battle_fx != null:
		battle_fx.on_march_start(unit_id, march_path)
	set_process(true)
	queue_redraw()


func cancel_march() -> void:
	if march_path.is_empty():
		return
	march_path.clear()
	march_group.clear()
	march_uid = ""
	_march_t = 0.0
	if battle_fx != null:
		battle_fx.on_march_end()
	set_process(not landing_anims.is_empty() or not overlay_cursors.is_empty())
	queue_redraw()


func is_marching() -> bool:
	return not march_path.is_empty()


## 空降落盘：该格的算子从上方约 2.6 格高落下，带地面阴影和一圈淡绿冲击环。
## 调用方（GameState.unit_air_dropped 的外壳）在 `resolve_air_drop()` 之后调用。
func play_landing(hx: String) -> void:
	if state == null or not state.hexes.has(hx):
		return
	landing_anims[hx] = {"t": 0.0}
	set_process(true)
	queue_redraw()


func _landing_progress(hx: String) -> float:
	if not landing_anims.has(hx):
		return -1.0
	return clampf(float(landing_anims[hx].get("t", 0.0)) / LANDING_TIME, 0.0, 1.0)


func _process(delta: float) -> void:
	if not march_path.is_empty():
		_march_t += delta / march_step_time
		if _march_t >= float(march_path.size() - 1):
			march_path.clear()
			march_uid = ""
			_march_t = 0.0
			if battle_fx != null:
				battle_fx.on_march_end()
			queue_redraw()
			march_finished.emit()
	if not landing_anims.is_empty():
		var finished: Array = []
		for hx in landing_anims:
			var anim: Dictionary = landing_anims[hx]
			anim["t"] = float(anim.get("t", 0.0)) + delta
			if float(anim["t"]) >= LANDING_TIME:
				finished.append(hx)
		for hx in finished:
			landing_anims.erase(hx)
		queue_redraw()
	var now_ms := Time.get_ticks_msec()
	if not overlay_cursors.is_empty():
		if _overlay_prune_cursors(now_ms):
			_overlay_dynamic_dirty()
	if _overlay_prune_items(now_ms):
		_overlay_static_dirty()
	# A march_finished handler may immediately start another march; only stop
	# processing after both animation queues are truly empty.
	set_process(not march_path.is_empty() or not landing_anims.is_empty() \
		or not overlay_cursors.is_empty() or _overlay_has_markers())


func _march_point() -> Vector2:
	if march_path.is_empty() or state == null:
		return Vector2.ZERO
	var i := clampi(int(floor(_march_t)), 0, march_path.size() - 2)
	var f := clampf(_march_t - float(i), 0.0, 1.0)
	f = f * f * (3.0 - 2.0 * f)
	var a := _hex_center(str(march_path[i]))
	var b := _hex_center(str(march_path[i + 1]))
	return a.lerp(b, f)


func _hex_center(hx: String) -> Vector2:
	var h = state.hexes.get(hx, {})
	if h.is_empty():
		return Vector2.ZERO
	return map_to_screen(Vector2(float(h["cx"]), float(h["cy"])))


## Ground contact for a landing counter: a soft elliptical shadow, a low green
## wash and an expanding ring. Drawn before the counter so the latter stays on top.
func _draw_landing_effects(c3: Vector2, r: float, w: float, p: float) -> void:
	var q := clampf(p, 0.0, 1.0)
	var shadow_a := lerpf(0.12, 0.42, q) * (1.0 - 0.18 * q)
	draw_set_transform(c3 + Vector2(0, w * 0.46), 0.0, Vector2(1.0, 0.34))
	draw_circle(Vector2.ZERO, w * 0.58, Color(0.02, 0.02, 0.01, shadow_a))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	if q > 0.22:
		var wash := clampf((q - 0.22) / 0.78, 0.0, 1.0)
		draw_colored_polygon(HexGrid.hex_corners(c3, r * 0.94),
			Color(0.46, 0.82, 0.46, 0.14 * (1.0 - wash)))
	if q > 0.08:
		var k := clampf((q - 0.08) / 0.92, 0.0, 1.0)
		var ring_r := w * (0.52 + 1.15 * k)
		var ring_a := (1.0 - k) * 0.78
		draw_set_transform(c3 + Vector2(0, w * 0.16), 0.0, Vector2(1.0, 0.40))
		draw_arc(Vector2.ZERO, ring_r, 0.0, TAU, 40,
			Color(0.58, 0.94, 0.62, ring_a), maxf(1.8, w * 0.065), true)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	if q > 0.72:
		var impact := clampf((q - 0.72) / 0.28, 0.0, 1.0)
		draw_set_transform(c3 + Vector2(0, w * 0.16), 0.0, Vector2(1.0, 0.40))
		draw_arc(Vector2.ZERO, w * (0.48 + 0.35 * impact), 0.0, TAU, 40,
			Color(0.86, 0.96, 0.72, 0.50 * (1.0 - impact)),
			maxf(1.4, w * 0.045), true)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	if q > 0.50:
		var d := clampf((q - 0.50) / 0.50, 0.0, 1.0)
		for i in 4:
			var ang := TAU * float(i) / 4.0 + 0.35
			var dist := w * (0.55 + 0.75 * d)
			var mote := c3 + Vector2(cos(ang), sin(ang) * 0.38) * dist
			draw_circle(mote, maxf(0.9, w * 0.05 * (1.0 - d)),
				Color(0.90, 0.84, 0.58, 0.52 * (1.0 - d)))


func _gui_input(event: InputEvent) -> void:
	if state == null:
		return
	# Android emits magnify gestures for pinch when pan/scale gestures are on.
	if event is InputEventMagnifyGesture:
		var mg := event as InputEventMagnifyGesture
		_zoom_at(mg.position, mg.factor)
		accept_event()
		return
	# Touch already handled below: drop the mouse events the engine synthesises
	# from it so a swipe does not pan twice.
	if (event is InputEventMouseButton or event is InputEventMouseMotion) \
			and Time.get_ticks_msec() - _last_touch_at < 60:
		return
	if overlay_enabled and overlay_tool != "":
		if _overlay_handle_tool_input(event):
			accept_event()
			return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_zoom_at(mb.position, 1.18)
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_zoom_at(mb.position, 1.0 / 1.18)
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed and mb.double_click:
				_suppress_click = true
				var hx_double := pick_hex(mb.position)
				if hx_double != "":
					# 双击只在初设阶段有意义（开这一格的堆叠窗）。移动/战斗里
					# 第二下必须当普通点击走，否则连点两下会被吞掉，看起来像
					# "点了没反应，得再点一次"。
					if state != null and state.setup_active:
						hex_double_clicked.emit(hx_double)
					else:
						hex_clicked.emit(hx_double)
				accept_event()
			elif mb.pressed:
				_suppress_click = false
				_drag_start = mb.position
				_drag_last = mb.position
				_dragging = true
				_moved = false
				_press_time = 0.0
			else:
				if _dragging and not _moved and not _suppress_click:
					if not _click_track(mb.position):
						var hx := pick_hex(mb.position)
						if hx != "":
							hex_clicked.emit(hx)
				_dragging = false
				_suppress_click = false
				accept_event()
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			var hx2 := pick_hex(mb.position)
			if hx2 != "":
				hex_long_pressed.emit(hx2, get_viewport().get_mouse_position())
	elif event is InputEventMouseMotion and _dragging:
		var mm := event as InputEventMouseMotion
		_overlay_emit_cursor(mm.position)
		if mm.position.distance_to(_drag_start) > 12.0:
			_moved = true
		if _moved:
			view_center -= mm.relative / _scale()
			_clamp_view()
			queue_redraw()
			accept_event()
	elif event is InputEventMouseMotion:
		var hover_pos := (event as InputEventMouseMotion).position
		_overlay_emit_cursor(hover_pos)
		var hover := pick_hex(hover_pos)
		if hover != _hover_hex:
			_hover_hex = hover
			hex_hovered.emit(hover)
	elif event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		_last_touch_at = Time.get_ticks_msec()
		if st.pressed:
			_touches[st.index] = st.position
			if _touches.size() >= 2:
				_long_press_seq += 1
				_dragging = false
				_moved = true
				_pinch_dist = _touch_distance()
				accept_event()
				return
			_drag_start = st.position
			_drag_last = st.position
			_dragging = true
			_moved = false
			_suppress_click = false
			_long_press_seq += 1
			_schedule_long_press(st.position, _long_press_seq)
		else:
			_long_press_seq += 1
			_touches.erase(st.index)
			if _touches.size() < 2:
				_pinch_dist = 0.0
			if _touches.size() == 0 and _dragging and not _moved:
				if _click_track(st.position):
					_last_tap_hex = ""
					_last_tap_msec = 0
					_dragging = false
					accept_event()
					return
				var hx3 := pick_hex(st.position)
				if hx3 != "":
					var now := Time.get_ticks_msec()
					if hx3 == _last_tap_hex and now - _last_tap_msec <= 320:
						_last_tap_hex = ""
						_last_tap_msec = 0
						# 同上：只有初设阶段把这一下当双击开堆叠窗，其它时候
						# 照常当一次点击，别让连点吞掉第二下。
						if state != null and state.setup_active:
							hex_double_clicked.emit(hx3)
						else:
							hex_clicked.emit(hx3)
					else:
						_last_tap_hex = hx3
						_last_tap_msec = now
						hex_clicked.emit(hx3)
			if _touches.size() == 0:
				_dragging = false
			accept_event()
	elif event is InputEventScreenDrag:
		var sd := event as InputEventScreenDrag
		_last_touch_at = Time.get_ticks_msec()
		_touches[sd.index] = sd.position
		if _touches.size() >= 2:
			_long_press_seq += 1
			# Two fingers: pinch zoom around the midpoint, no panning.
			var d := _touch_distance()
			if _pinch_dist > 1.0 and d > 1.0:
				_zoom_at(_touch_mid(), d / _pinch_dist)
			_pinch_dist = d
			_dragging = false
			_moved = true
			accept_event()
			return
		if _dragging:
			if sd.position.distance_to(_drag_start) > 12.0:
				_moved = true
				_long_press_seq += 1
			if _moved:
				view_center -= sd.relative / _scale()
				_clamp_view()
				queue_redraw()
				accept_event()


func _schedule_long_press(local_pos: Vector2, token: int) -> void:
	await get_tree().create_timer(0.55).timeout
	if not is_inside_tree() or state == null or token != _long_press_seq:
		return
	if _touches.size() != 1 or _moved:
		return
	var hx := pick_hex(local_pos)
	if hx == "":
		return
	# 长按已经弹出上下文菜单：抬手时不要再补一次左键单击。
	_suppress_click = true
	_dragging = false
	_touches.clear()
	hex_long_pressed.emit(hx, get_global_transform_with_canvas() * local_pos)


func _touch_mid() -> Vector2:
	var sum := Vector2.ZERO
	for k in _touches:
		sum += _touches[k]
	return sum / float(_touches.size())


func _touch_distance() -> float:
	var keys := _touches.keys()
	if keys.size() < 2:
		return 0.0
	return (_touches[keys[0]] as Vector2).distance_to(_touches[keys[1]] as Vector2)


func _zoom_at(pos: Vector2, factor: float) -> void:
	var before := screen_to_map(pos)
	zoom = clampf(zoom * factor, 0.8, 8.0)
	var after := screen_to_map(pos)
	view_center += before - after
	_clamp_view()
	queue_redraw()


func _clamp_view() -> void:
	if map_texture == null:
		return
	var ts := _logical_size()
	# 地图缩到视口以内时也允许继续拖动：把中心锁在正中会让玩家在缩小时
	# 完全推不动地图，必须放大才能看角落。这里始终只把中心限制在地图内，
	# 缩小时同样能把地图边缘拖到屏幕中间。
	view_center.x = clampf(view_center.x, 0.0, ts.x)
	view_center.y = clampf(view_center.y, 0.0, ts.y)


## 点在地图印刷的回合记录轨上时，返回格号 1..N；否则 0。
func pick_track_turn(pos: Vector2) -> int:
	if turn_track.is_empty() or state == null:
		return 0
	var mp := screen_to_map(pos)
	if printed_tracks != null and not printed_tracks.in_card_area(mp):
		return 0
	return track_turn_at(turn_track, mp)


## 单行轨（罗斯托夫）与双行轨（INS：1–9 在上、10–17 在下）共用。
## `step_x/step_y` 是格距，含格间印刷缝隙；`cols/rows` 缺省为单行。
static func track_turn_at(track: Dictionary, mp: Vector2) -> int:
	if track.has("cards"):
		for card in track["cards"]:
			if PrintedTracks.box(card["rect"]).has_point(mp):
				return int(card["turn"])
		return 0
	var x0 := float(track.get("x", 12.0))
	var y0 := float(track.get("y", 3299.0))
	var cw := float(track.get("cell_w", 173.2))
	var chh := float(track.get("cell_h", 282.0))
	var turns := int(track.get("turns", 14))
	var cols := maxi(1, int(track.get("cols", turns)))
	var rows := maxi(1, int(track.get("rows", 1)))
	var sx := maxf(1.0, float(track.get("step_x", cw)))
	var sy := maxf(1.0, float(track.get("step_y", chh)))
	if mp.x < x0 or mp.y < y0:
		return 0
	var col := int(floor((mp.x - x0) / sx))
	var row := int(floor((mp.y - y0) / sy))
	if col < 0 or col >= cols or row < 0 or row >= rows:
		return 0
	if mp.x > x0 + col * sx + cw or mp.y > y0 + row * sy + chh:
		return 0
	var idx := row * cols + col
	if idx < 0 or idx >= turns:
		return 0
	return idx + 1


## 命中打分：同一位置可能既有出图虚拟格、又有图外图幅上的真格（5.12 的
## E 幅 col 62 外侧正对 C/D 幅 col 1）。真格不可用，不能抢走出图格的点选；
## 战场内的真格仍按距离优先，避免北缘格上半部误点成离图。
static func hex_pick_score(d2: float, exit_hex: bool, off_play: bool = false) -> float:
	if exit_hex:
		return d2
	if off_play:
		return d2 * 4.0
	return d2


func pick_hex(pos: Vector2) -> String:
	if state == null:
		return ""
	var mp := screen_to_map(pos)
	if printed_tracks != null and (printed_tracks.key_at(mp) != "" \
			or (printed_tracks.in_card_area(mp) and track_turn_at(turn_track, mp) > 0)):
		return ""
	var best := ""
	var radius := _hex_r()
	var best_score := radius * radius
	# 命中半径与格心均按地图像素计算。只查鼠标周围的空间索引。
	# 出图虚拟格与图外图幅上的真格几乎同心（补在邻幅 col 1 的位置），
	# 纯按距离会被真格抢走命中，看起来就是"点了没反应"；给虚拟格加权。
	var span := 2.0 * radius
	var first := Vector2i(((mp - Vector2.ONE * radius) / span).floor())
	var last := Vector2i(((mp + Vector2.ONE * radius) / span).floor())
	for x in range(first.x, last.x + 1):
		for y in range(first.y, last.y + 1):
			for hx in _pick_cells.get(Vector2i(x, y), []):
				var h: Dictionary = state.hexes[hx]
				var d := mp.distance_squared_to(Vector2(h["cx"], h["cy"]))
				var is_exit: bool = state.is_exit_hex(hx)
				var off_play: bool = not is_exit and state.profile != null \
						and not state.profile.in_play_area(hx)
				var score := hex_pick_score(d, is_exit, off_play)
				if score <= best_score:
					best_score = score
					best = hx
	return best


func _draw_wash(hexes: Dictionary, ratio: float, view_rect: Rect2, ring: bool) -> void:
	var r := _hex_r() * _scale() * ratio
	for hx in hexes:
		if not state.hexes.has(hx):
			continue
		var h = state.hexes[hx]
		var c := map_to_screen(Vector2(float(h["cx"]), float(h["cy"])))
		if not view_rect.has_point(c):
			continue
		var col: Color = hexes[hx]
		draw_colored_polygon(HexGrid.hex_corners(c, r), col)
		if ring:
			draw_polyline(HexGrid.hex_polyline(c, r), Color(col.r, col.g, col.b, 0.72), 1.8, true)


# ---------------------------------------------------------------- draw
func _side_color(side: String) -> Color:
	if state != null and state.profile != null:
		return state.profile.side_color(side)
	return Color(0.55, 0.55, 0.55)


func _vp_color(side: String) -> Color:
	if state != null and state.profile != null and state.profile.has_method("vp_color"):
		return state.profile.vp_color(side)
	return _side_color(side)


func _unit_texture(uid: String) -> Texture2D:
	var tex: Texture2D = counter_textures.get(uid, null)
	var img := str(state.unit_def(uid).get("image", "")).get_file().get_basename()
	var face: Dictionary = state.unit_state.get(uid, {})
	if bool(face.get("step_loss", false)) or bool(face.get("face_back", false)):
		var back := str(state.unit_def(uid).get("back_image", "")).get_file().get_basename()
		if back != "" and counter_textures.has(back):
			return counter_textures[back] as Texture2D
	if img != "" and counter_textures.has(img):
		return counter_textures[img] as Texture2D
	return tex


## 网格是可选叠加层，默认关闭：扫描图本身已印六角网格，直接用原图更清楚。
## 开启时只画视口内的格，避免 2156/11006 格的全图线段在拖动时掉帧。
## `visible` 里每项是 [hex_id, 屏幕格心, 世界格心]，世界格心直接用于变换后的绘制。
var show_grid: bool = false


func _grid_segments(visible: Array) -> PackedVector2Array:
	if visible.is_empty():
		return PackedVector2Array()
	var local := HexGrid.hex_corners(Vector2.ZERO, _hex_r())
	var pts := PackedVector2Array()
	for item in visible:
		var c: Vector2 = item[2]
		for i in 6:
			pts.append(c + local[i])
			pts.append(c + local[(i + 1) % 6])
	return pts


## 两格共享格边的两个端点：格心连线的中点，沿垂直方向各取半个边长。
## 六角格的边心距是 √3/2·r、边长正好 r，所以这样画出来的线段就压在格界上。
func _edge_segment(a: String, b: String, r: float) -> PackedVector2Array:
	var ha: Dictionary = state.hexes.get(a, {})
	var hb: Dictionary = state.hexes.get(b, {})
	if ha.is_empty() or hb.is_empty():
		return PackedVector2Array()
	var ca := map_to_screen(Vector2(float(ha["cx"]), float(ha["cy"])))
	var cb := map_to_screen(Vector2(float(hb["cx"]), float(hb["cy"])))
	var dv := cb - ca
	if dv.length() < 1.0:
		return PackedVector2Array()
	var mid := (ca + cb) * 0.5
	var perp := Vector2(-dv.y, dv.x).normalized() * (r * 0.5)
	return PackedVector2Array([mid - perp, mid + perp])


## 候选作业边：压在格界上的粗线 + 白色亮芯，画在算子之前。
func _draw_engineer_marks(r: float, view_rect: Rect2) -> void:
	if state == null:
		return
	for m in edge_marks:
		var seg := _edge_segment(str(m.get("a", "")), str(m.get("b", "")), r)
		if seg.size() < 2:
			continue
		var mid := (seg[0] + seg[1]) * 0.5
		if not view_rect.has_point(mid):
			continue
		var col: Color = m.get("col", Color(0.95, 0.78, 0.28, 0.92))
		draw_line(seg[0], seg[1], Color(0.04, 0.04, 0.05, col.a), maxf(3.0, r * 0.44), true)
		draw_line(seg[0], seg[1], col, maxf(2.0, r * 0.26), true)
		# 亮芯：印刷海线本身就是青色细线，没有一根更亮的芯会和底图糊在一起。
		var dv0 := seg[1] - seg[0]
		if dv0.length() > 1.0:
			var n0 := Vector2(-dv0.y, dv0.x).normalized()
			draw_line(seg[0] + n0 * maxf(0.5, r * 0.05), seg[1] + n0 * maxf(0.5, r * 0.05),
				Color(1, 1, 1, 0.9), maxf(1.0, r * 0.08), true)
## 已成事实的渡口/桥：画在最后（算子和选中环之后），否则选中单位的绿环正好压在格界上把它盖掉。
## 低倍视图里单条格边只有十几像素，所以边上再加一枚菱形标记，缩到最小也认得出。
func _draw_engineer_works(r: float, view_rect: Rect2) -> void:
	if state == null:
		return
	for w in state.engineer_works:
		var is_bridge := str(w.get("kind", "")) == "bridge"
		var wcol := Color(0.98, 0.94, 0.84, 0.96) if is_bridge else Color(0.86, 0.42, 0.96, 0.96)
		for sp in w.get("spans", []):
			if not sp is Array or sp.size() < 2:
				continue
			var seg2 := _edge_segment(str(sp[0]), str(sp[1]), r)
			if seg2.size() < 2:
				continue
			var mid2 := (seg2[0] + seg2[1]) * 0.5
			if not view_rect.has_point(mid2):
				continue
			draw_line(seg2[0], seg2[1], Color(0.04, 0.04, 0.05, 0.92), maxf(3.2, r * 0.40), true)
			draw_line(seg2[0], seg2[1], wcol, maxf(2.6, r * 0.22), true)
			if is_bridge:
				var dv := seg2[1] - seg2[0]
				var off := Vector2(-dv.y, dv.x).normalized() * maxf(1.6, r * 0.10)
				draw_line(seg2[0] + off, seg2[1] + off, wcol, maxf(1.4, r * 0.07), true)
			var dm := maxf(4.0, r * 0.16)
			var dia := PackedVector2Array([
				mid2 + Vector2(0, -dm), mid2 + Vector2(dm, 0),
				mid2 + Vector2(0, dm), mid2 + Vector2(-dm, 0)])
			draw_colored_polygon(dia, Color(0.04, 0.04, 0.05, 0.94))
			var dm2 := maxf(2.6, dm * 0.62)
			var dia2 := PackedVector2Array([
				mid2 + Vector2(0, -dm2), mid2 + Vector2(dm2, 0),
				mid2 + Vector2(0, dm2), mid2 + Vector2(-dm2, 0)])
			draw_colored_polygon(dia2, wcol)


## 格边贴图：桥标压在共享边上，图里的向上箭头旋到 b 格方向，表示“从 a 架向 b”。
func _draw_edge_image_markers(r: float, view_rect: Rect2) -> void:
	if edge_image_markers.is_empty() or state == null:
		return
	for m in edge_image_markers:
		var a := str(m.get("a", ""))
		var b := str(m.get("b", ""))
		var tex = m.get("texture", null)
		if tex == null or a == "" or b == "":
			continue
		var seg := _edge_segment(a, b, r)
		if seg.size() < 2:
			continue
		var mid := (seg[0] + seg[1]) * 0.5
		if not view_rect.has_point(mid):
			continue
		var ha: Dictionary = state.hexes.get(a, {})
		var hb: Dictionary = state.hexes.get(b, {})
		if ha.is_empty() or hb.is_empty():
			continue
		var ca := map_to_screen(Vector2(float(ha["cx"]), float(ha["cy"])))
		var cb := map_to_screen(Vector2(float(hb["cx"]), float(hb["cy"])))
		var dir := cb - ca
		if dir.length() < 1.0:
			continue
		var size := maxf(14.0, r * 0.56)
		var angle := Vector2.UP.angle_to(dir.normalized())
		draw_set_transform(mid, angle, Vector2.ONE)
		draw_texture_rect(tex, Rect2(Vector2(-size, -size) * 0.5, Vector2(size, size)), false)
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## 把范围外格烘成 1/MASK_DIV 地图分辨率的遮罩：每格盖一枚六边形图章，图章略大于格
## （半径 ×1.04）以保证相邻格接缝被填满；放大后线性过滤会把边缘抹平。
## 结果按 _mask_cache_path() 缓存，_draw 每帧只画一张贴图。
func _build_out_mask_image(div: float) -> Image:
	var ts := _logical_size()
	if ts.x <= 0.0 or ts.y <= 0.0:
		return null
	var DIV := maxf(1.0, div)
	var mw := maxi(1, ceili(ts.x / DIV))
	var mh := maxi(1, ceili(ts.y / DIV))
	var img := Image.create(mw, mh, false, Image.FORMAT_RGBA8)
	img.fill(Color(1.0, 1.0, 1.0, 0.0))
	var white := Color(1.0, 1.0, 1.0, 1.0)
	# 六角格网格覆盖不到的地图边角同样不是战场，先按网格外接矩形把四周压灰，
	# 否则地图图片在格网之外的留白会露出一条亮边。
	var gx0 := INF
	var gy0 := INF
	var gx1 := -INF
	var gy1 := -INF
	for h in state.hexes.values():
		gx0 = minf(gx0, float(h["cx"]))
		gy0 = minf(gy0, float(h["cy"]))
		gx1 = maxf(gx1, float(h["cx"]))
		gy1 = maxf(gy1, float(h["cy"]))
	if gx0 < INF:
		var r := _hex_r()
		var bx0 := clampi(floori((gx0 - r) / DIV), 0, mw)
		var bx1 := clampi(ceili((gx1 + r) / DIV), 0, mw)
		var by0 := clampi(floori((gy0 - r * 0.8660254) / DIV), 0, mh)
		var by1 := clampi(ceili((gy1 + r * 0.8660254) / DIV), 0, mh)
		if bx0 > 0:
			img.fill_rect(Rect2i(0, 0, bx0, mh), white)
		if bx1 < mw:
			img.fill_rect(Rect2i(bx1, 0, mw - bx1, mh), white)
		if by0 > 0:
			img.fill_rect(Rect2i(0, 0, mw, by0), white)
		if by1 < mh:
			img.fill_rect(Rect2i(0, by1, mw, mh - by1), white)
	var hr := _hex_r() / DIV * 1.04
	var sw := maxi(4, ceili(hr * 2.0) + 2)
	var sh := maxi(4, ceili(hr * 1.732) + 2)
	var stamp := Image.create(sw, sh, false, Image.FORMAT_RGBA8)
	stamp.fill(Color(1.0, 1.0, 1.0, 0.0))
	var cx := float(sw) * 0.5
	var cy := float(sh) * 0.5
	var lim_y := hr * 0.8660254
	for y in sh:
		var dy := absf(float(y) + 0.5 - cy)
		if dy > lim_y:
			continue
		var half := hr - dy / 1.7320508
		var x0 := maxi(0, ceili(cx - half))
		var x1 := mini(sw - 1, floori(cx + half))
		if x1 >= x0:
			stamp.fill_rect(Rect2i(x0, y, x1 - x0 + 1, 1), Color(1.0, 1.0, 1.0, 1.0))
	for center in _out_area:
		var at := Vector2i(roundi(center.x / DIV) - sw / 2, roundi(center.y / DIV) - sh / 2)
		img.blend_rect(stamp, Rect2i(0, 0, sw, sh), at)
	return img


## 战场范围之外整片压灰：一张遮罩贴图盖住地图，透明处就是战场。
func _draw_out_area(origin: Vector2, s: float) -> void:
	if _out_mask == null:
		return
	draw_texture_rect(_out_mask, Rect2(origin, _logical_size() * s), false,
		Color(0.09, 0.09, 0.10, 0.58))


## VP 目标格只在 setup() 后算一次：剧本 locations 或作品层的 objectives 整局不变。
## 与胜利条件有关的格子都要标出来，不限于剧本点名的少数触发格：
## locations 收 `hex` 单格（AFB）与 `hexes` 多格（ROS/FJ），INS 走作品层 objectives，
## 作品层另有补充格时再由 `vp_extra_hexes()` 补（如 FJ 的桥/机场）。
func _build_vp_hex_list() -> Array:
	var out: Array = []
	if state == null:
		return out
	var seen := {}
	var victory = state.scenario.get("victory", {})
	var vp_locs: Array = victory.get("locations", []) if victory is Dictionary else []
	if not vp_locs.is_empty():
		for loc in vp_locs:
			if not loc is Dictionary:
				continue
			if bool(loc.get("entryOnly", false)):
				continue
			var one := str(loc.get("hex", ""))
			if one != "" and state.hexes.has(one) and not seen.has(one):
				seen[one] = true
				out.append(one)
			for hx in loc.get("hexes", []):
				var key := str(hx)
				if key != "" and state.hexes.has(key) and not seen.has(key):
					seen[key] = true
					out.append(key)
	elif state.profile != null and state.profile.has_method("vp_map_hexes"):
		for hx in state.profile.vp_map_hexes(state):
			var key2 := str(hx)
			if not seen.has(key2):
				seen[key2] = true
				out.append(key2)
	if state.profile != null and state.profile.has_method("vp_extra_hexes"):
		for hx in state.profile.vp_extra_hexes(state):
			var key3 := str(hx)
			if state.hexes.has(key3) and not seen.has(key3):
				seen[key3] = true
				out.append(key3)
	return out


## 胜利条件相关格清单（只读副本，供 UI 与测试读）。
func vp_hexes() -> Array:
	if state == null:
		return []
	if not _vp_cache_ready:
		_vp_hexes_cache = _build_vp_hex_list()
		_vp_cache_ready = true
	return _vp_hexes_cache.duplicate()


## 胜利格的归属：格号 → 阵营。逐层取，前面取到就不再往下：
##  1. `objectiveSides`（作品层按规则派生的目标归属，如 FJ 的机场/桥控方）；
##     键在即作品层对此格已有结论，值为空表示该目标当前不计分
##     （FJ 4.0a 桥两侧各占对岸、机场被敌 AA 压制），此时到此为止，
##     不再按 control 兜底，否则灰色「未计分」环会被红/蓝控制环盖掉。
##  2. 作品层 `vp_side()`（各作胜利原文的「控制/占据」口径）；
##  3. `state.control`（最后一次进入或穿过该格的一方）；
##  4. 作品层 `default_control()`（空城按国别/剧本初设兜底，四作都不存在中立格）。
func vp_control_sides() -> Dictionary:
	var out := {}
	if state == null:
		return out
	for hx in vp_hexes():
		var key := str(hx)
		if objective_sides.has(key):
			var given := str(objective_sides[key])
			if given != "":
				out[key] = given
			continue
		var owner := ""
		if state.profile != null and state.profile.has_method("vp_side"):
			owner = str(state.profile.vp_side(state, key))
		if owner == "":
			owner = str(state.control_of(key))
		if owner == "" and state.profile != null \
				and state.profile.has_method("default_control"):
			owner = str(state.profile.default_control(state, key))
		if owner != "":
			out[key] = owner
	return out


## 胜利格的控制环：沿格边画一圈（外白内色），画在算子之后。
## 算子几乎占满整格，环落在算子外的格边留白上，不压算子图面；
## 德军红、盟军/苏军蓝，一格一眼看出归谁。
func _draw_vp_control_rings(r: float, view_rect: Rect2, owners: Dictionary) -> void:
	if owners.is_empty():
		return
	for hx in owners:
		if not state.hexes.has(str(hx)):
			continue
		var h: Dictionary = state.hexes[str(hx)]
		var c := map_to_screen(Vector2(float(h["cx"]), float(h["cy"])))
		if not view_rect.has_point(c):
			continue
		var ring := HexGrid.hex_polyline(c, r * 0.99)
		draw_polyline(ring, Color(1.0, 1.0, 1.0, 0.9), maxf(3.0, r * 0.1), true)
		draw_polyline(ring, _vp_color(str(owners[hx])), maxf(2.0, r * 0.062), true)


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), BOARD_BG)
	if map_texture == null or state == null:
		return
	var s := _scale()
	var ts := _logical_size()
	var origin := map_to_screen(Vector2.ZERO)
	draw_texture_rect(map_texture, Rect2(origin, ts * s), false)
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.04, 0.03, 0.02, 0.05))

	var view_rect := Rect2(Vector2.ZERO, size).grow(40.0)
	var r := _hex_r() * s

	# 剧本战场范围之外整格压灰：只压地形底图，算子和标记仍画在上面。
	if not _out_area.is_empty():
		_draw_out_area(origin, s)

	# 出图格：剧本声明的那一排（5.10 是 A.42.7 单格，5.11/5.12 是 E_Top
	# 北缘外补的一排）。始终画淡蓝底与 EXIT 字样，不依赖"显示网格"开关。
	if not state.exit_hexes.is_empty():
		for ehx in state.exit_hexes:
			var eh = state.hexes.get(ehx, {})
			if eh.is_empty():
				continue
			var ec := map_to_screen(Vector2(float(eh["cx"]), float(eh["cy"])))
			if not view_rect.has_point(ec):
				continue
			draw_colored_polygon(HexGrid.hex_corners(ec, r * 0.96),
				Color(EXIT_FILL.r, EXIT_FILL.g, EXIT_FILL.b, fill_alpha(EXIT_FILL.a)))
			draw_polyline(HexGrid.hex_polyline(ec, r * 0.96), EXIT_EDGE,
				maxf(2.0, fill_edge_width() + 0.8))
			draw_string(ThemeDB.fallback_font, ec + Vector2(-r * 0.55, r * 0.12),
				"EXIT", HORIZONTAL_ALIGNMENT_LEFT, -1, maxf(9.0, r * 0.34), EXIT_TEXT)

	# 网格默认关闭：扫描图已印网格。只有显式开启时才筛可见格并画叠加层。
	var visible: Array = []
	if show_grid and zoom >= 3.4:
		for hx in state.hexes:
			var h = state.hexes[hx]
			var wc := Vector2(float(h["cx"]), float(h["cy"]))
			var c := map_to_screen(wc)
			if view_rect.has_point(c):
				visible.append([hx, c, wc])
		draw_set_transform(size * 0.5 - view_center * s, 0.0, Vector2(s, s))
		draw_multiline(_grid_segments(visible), GRID_COLOR, 1.0 / maxf(s, 0.0001))
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	# 可达格整片淡绿填充：强度按 fill_style，默认档加一道同色描边，
	# 和地图草绿分开；命中仍是整片，不画成「已选中目标」的黄环。
	# 只遍历 range_hexes 本身，不再为了几十个可达格扫全图 11006 格。
	if not range_hexes.is_empty():
		var range_fill := Color(MOVE_RANGE_FILL.r, MOVE_RANGE_FILL.g, MOVE_RANGE_FILL.b,
			fill_alpha(MOVE_RANGE_FILL.a))
		var range_edge := fill_edge_width()
		var range_edge_col := Color(MOVE_RANGE_FILL.r, MOVE_RANGE_FILL.g, MOVE_RANGE_FILL.b,
			fill_edge_alpha())
		for rhx in range_hexes:
			if highlights.has(rhx) or reinf_hexes.has(rhx):
				continue
			var rh = state.hexes.get(rhx, {})
			if rh.is_empty():
				continue
			var rc := map_to_screen(Vector2(float(rh["cx"]), float(rh["cy"])))
			if not view_rect.has_point(rc):
				continue
			draw_colored_polygon(HexGrid.hex_corners(rc, r * 0.96), range_fill)
			if range_edge > 0.0:
				draw_polyline(HexGrid.hex_polyline(rc, r * 0.96), range_edge_col, range_edge, true)

	# 可放增援的格：琥珀填色（和可移动范围的绿、撤退的青、撤离的蓝都分开），
	# 同样走 fill_style 的强度与描边。
	if not reinf_hexes.is_empty():
		var reinf_fill := Color(1.0, 0.82, 0.32, fill_alpha(0.26))
		var reinf_edge := fill_edge_width()
		var reinf_edge_col := Color(1.0, 0.82, 0.32, fill_edge_alpha())
		for phx in reinf_hexes:
			var ph = state.hexes.get(phx, {})
			if ph.is_empty():
				continue
			var pc := map_to_screen(Vector2(float(ph["cx"]), float(ph["cy"])))
			if not view_rect.has_point(pc):
				continue
			draw_colored_polygon(HexGrid.hex_corners(pc, r * 0.96), reinf_fill)
			if reinf_edge > 0.0:
				draw_polyline(HexGrid.hex_polyline(pc, r * 0.96), reinf_edge_col, reinf_edge, true)

	# 2.5 离图炮：炮台不在盘上，能被覆盖的敌格描一圈琥珀细环 —— 只画格边，
	# 不压整格底色，免得和地图的米黄、草绿糊成一片，也不挡算子图面。
	if not offmap_hexes.is_empty():
		for ohx in offmap_hexes:
			var oh = state.hexes.get(ohx, {})
			if oh.is_empty():
				continue
			var oc := map_to_screen(Vector2(float(oh["cx"]), float(oh["cy"])))
			if not view_rect.has_point(oc):
				continue
			draw_polyline(HexGrid.hex_polyline(oc, r * 0.90),
				Color(0.99, 0.62, 0.16, 0.85), 1.8, true)

	# 可达范围 / 目标格高亮。只遍历 highlights 本身。
	for hx in highlights:
		var hh = state.hexes.get(hx, {})
		if hh.is_empty():
			continue
		var c := map_to_screen(Vector2(float(hh["cx"]), float(hh["cy"])))
		if not view_rect.has_point(c):
			continue
		var col: Color = highlights[hx]
		draw_colored_polygon(HexGrid.hex_corners(c, r * 0.98), col)
		draw_polyline(HexGrid.hex_polyline(c, r * 0.98),
			Color(col.r, col.g, col.b, clampf(col.a * 2.1, 0.16, 0.92)), 1.5, true)

	# 工兵候选格边：压在算子下面，不挡堆叠。已建成的渡口/桥在最后画。
	if not edge_marks.is_empty():
		_draw_engineer_marks(r, view_rect)

	# Player overlays (ZOC / supply) sit under the counters.
	_draw_wash(overlay_zoc, 0.97, view_rect, true)
	_draw_wash(overlay_zoc_alt, 0.85, view_rect, true)
	for hx in overlay_supply:
		if not state.hexes.has(hx):
			continue
		var hsu = state.hexes[hx]
		var csu := map_to_screen(Vector2(float(hsu["cx"]), float(hsu["cy"])))
		if not view_rect.has_point(csu):
			continue
		draw_colored_polygon(HexGrid.hex_corners(csu, r * 0.97), overlay_supply[hx])

	# 空降阶段：德军 3 格警戒圈（1.12a(d) 道路行军起点限制）。只提示落点
	# 后续会受什么影响，不把该格判成不可空投。
	if not airdrop_warn.is_empty():
		_draw_wash(airdrop_warn, 0.94, view_rect, false)

	# Initial setup: the selected group's legal `w/i N` hexes. This is a live
	# choice set, so it sits above the terrain overlays and below the counters.
	if not setup_hexes.is_empty():
		for shx in setup_hexes:
			var hs = state.hexes.get(shx, {})
			if hs.is_empty():
				continue
			var cs := map_to_screen(Vector2(float(hs["cx"]), float(hs["cy"])))
			if not view_rect.has_point(cs):
				continue
			draw_colored_polygon(HexGrid.hex_corners(cs, r * 0.94),
				Color(0.58, 0.90, 0.32, 0.20))
			var ring := HexGrid.hex_polyline(cs, r * 0.94)
			draw_polyline(ring, Color(0.72, 0.96, 0.40, 0.95), 2.0, true)
			draw_circle(cs, maxf(1.5, r * 0.045), Color(0.78, 0.98, 0.44, 0.85))

	# VP markers. 有 locations 的剧本照旧用 locations；INS 没有 locations，
	# 从 victory.objectives 的 control_hexes / control_ring 反推目标格。
	if show_vp:
		# 归属逐层取（objectiveSides → vp_side → control → default_control），
		# 环与格心圆点用同一份，避免两处颜色各说各话。
		var vp_owners := vp_control_sides()
		for hx in vp_hexes():
			if not state.hexes.has(hx):
				continue
			var h2 = state.hexes[hx]
			var c2 := map_to_screen(Vector2(float(h2["cx"]), float(h2["cy"])))
			if not view_rect.has_point(c2):
				continue
			# Some objectives need more than last occupation. Draw a rim so
			# the rule-derived status remains visible under a stack.
			if objective_sides.has(hx):
				var owner: String = objective_sides[hx]
				var rim := _vp_color(owner) if owner != "" else Color("#51545a")
				draw_polyline(HexGrid.hex_polyline(c2, r * 0.96), Color(1, 1, 1, 0.9), 3.4, true)
				draw_polyline(HexGrid.hex_polyline(c2, r * 0.96), rim, 2.0, true)
				continue
			# 胜利点不能显示成中立：归属取不到就不画圆点，别涂错阵营色。
			var vp_side := str(vp_owners.get(hx, ""))
			if vp_side == "":
				continue
			var vc := _vp_color(vp_side)
			var r2 := r
			draw_circle(c2, maxf(3.0, r2 * 0.16), Color(vc.r, vc.g, vc.b, 0.88))
			draw_polyline(HexGrid.hex_polyline(c2, maxf(3.0, r2 * 0.16)),
				Color(1.0, 1.0, 1.0, 0.55), 1.3, true)
			if s > 0.14:
				draw_string(ThemeDB.fallback_font, c2 + Vector2(-r2 * 0.22, r2 * 0.08), "VP",
					HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(8, int(r2 * 0.26)), Color(1, 1, 1, 0.95))
		# 胜利格的控制环：格边外白内色，德红、盟/苏蓝。算子占满格心也不挡，
		# 目标格上压着堆叠时仍能看出这格归谁。
		_draw_vp_control_rings(r, view_rect, vp_owners)

	# DZ/LZ 标记：用原版标记贴图（75×75）贴到格心，选中加黄环；历史格给一圈细环。
	if dz_ghost != "" and state.hexes.has(dz_ghost):
		var hg = state.hexes[dz_ghost]
		var cg := map_to_screen(Vector2(float(hg["cx"]), float(hg["cy"])))
		if view_rect.has_point(cg):
			draw_polyline(HexGrid.hex_polyline(cg, r * 0.96), Color(0.55, 0.62, 0.78, 0.55), 1.2, true)
	# 历史 DZ 的「A or B」：两格都给金色底 + 粗边，玩家点其中一格即选定。
	for hx in dz_choices:
		if not state.hexes.has(hx):
			continue
		var hc = state.hexes[hx]
		var cc := map_to_screen(Vector2(float(hc["cx"]), float(hc["cy"])))
		if not view_rect.has_point(cc):
			continue
		draw_colored_polygon(HexGrid.hex_corners(cc, r * 0.90), Color(1.0, 0.82, 0.30, 0.22))
		draw_polyline(HexGrid.hex_polyline(cc, r * 0.96), Color(1.0, 0.84, 0.38, 0.95), 2.8, true)
		draw_string(ThemeDB.fallback_font, cc + Vector2(-r * 0.30, r * 0.08), "DZ",
			HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(8, int(r * 0.26)), Color(1, 0.92, 0.70, 0.95))
	for hx in dz_marks:
		if not state.hexes.has(hx):
			continue
		var hm = state.hexes[hx]
		var cm := map_to_screen(Vector2(float(hm["cx"]), float(hm["cy"])))
		if not view_rect.has_point(cm):
			continue
		var info: Dictionary = dz_marks[hx]
		var mark_w := maxf(14.0, r * 1.30)
		var mark_tex := dz_texture(str(info.get("image", "")))
		if mark_tex != null:
			draw_texture_rect(mark_tex, Rect2(cm - Vector2(mark_w, mark_w) * 0.5,
				Vector2(mark_w, mark_w)), false)
		else:
			var is_lz := str(info.get("kind", "DZ")) == "LZ"
			var col := Color(0.52, 0.74, 1.0, 0.95) if is_lz else Color(1.0, 0.70, 0.24, 0.95)
			draw_colored_polygon(HexGrid.hex_corners(cm, r * 0.50), Color(col.r, col.g, col.b, 0.20))
			draw_polyline(HexGrid.hex_polyline(cm, r * 0.54), Color(col.r, col.g, col.b, 0.85), 1.4, true)
			draw_string(ThemeDB.fallback_font, cm + Vector2(-r * 0.38, r * 0.26),
				"LZ" if is_lz else "DZ", HORIZONTAL_ALIGNMENT_LEFT, -1,
				maxi(8, int(r * 0.42)), Color(col.r, col.g, col.b, 0.95))
		if bool(info.get("sel", false)):
			draw_polyline(HexGrid.hex_polyline(cm, r * 0.99), Color(1.0, 0.88, 0.35, 0.98), 2.6, true)


	# 3.2 桥标记：Prepared 面朝上就摆桥计数器，Blown 面朝上换成通用 Bridge Blown 背面。
	if state != null and not state.bridges.is_empty():
		for b in state.bridges:
			var st := str(b.get("status", "prepared"))
			if st == "gone":
				continue
			var hx := str(b.get("hex", ""))
			if not state.hexes.has(hx):
				continue
			var hbr = state.hexes[hx]
			var cb := map_to_screen(Vector2(float(hbr["cx"]), float(hbr["cy"])))
			if not view_rect.has_point(cb):
				continue
			var bw := maxf(16.0, r * 1.42)
			var path := ""
			if st == "blown":
				path = "res://assets/markers/ins/" + str(state.bridge_data.get("blownImage", "Misc_BridgeBlown.png"))
			else:
				path = "res://assets/markers/ins/" + str(b.get("image", ""))
			var btex := dz_texture(path)
			var anchor := cb
			# 3.2：炸桥标记贴到桥跨的格边上，别盖住格内算子；全格桥仍留格心。
			if st == "blown" and not bool(b.get("fullHex", false)):
				anchor = _bridge_edge_anchor(b, cb)
			if btex != null:
				draw_texture_rect(btex, Rect2(anchor - Vector2(bw, bw) * 0.5, Vector2(bw, bw)), false)
			else:
				draw_rect(Rect2(anchor - Vector2(bw, bw) * 0.5, Vector2(bw, bw)),
					Color(0.86, 0.82, 0.70, 0.95), true)
			if bool(b.get("highlight", false)):
				draw_polyline(HexGrid.hex_polyline(cb, r * 0.99), Color(0.95, 0.55, 0.30, 0.98), 2.6, true)
	if state != null and state.pontoon_ready and str(state.pontoon_hex) != "":
		var pon_hx := str(state.pontoon_hex)
		if state.hexes.has(pon_hx):
			var hp = state.hexes[pon_hx]
			var cp := map_to_screen(Vector2(float(hp["cx"]), float(hp["cy"])))
			if view_rect.has_point(cp):
				var pw := maxf(16.0, r * 1.42)
				var pon_img := "res://assets/markers/ins/" + str(
					(state.bridge_data.get("pontoon", {}) as Dictionary).get("image", "Pont_Comp.png"))
				var ptex := dz_texture(pon_img)
				if ptex != null:
					draw_texture_rect(ptex, Rect2(cp - Vector2(pw, pw) * 0.5, Vector2(pw, pw)), false)

	# Units: 一次遍历单位生成 hex -> ids 桶，别再对 2044 格逐个 hex_units()。
	var bucket := {}
	for uid in state.unit_state:
		if not state.is_alive(uid):
			continue
		if march_uid != "" and march_group.has(uid):
			continue
		var hv := str(state.unit_state[uid].get("hex", ""))
		if hv == "":
			continue
		if battle_fx != null and (battle_fx.is_hex_hidden(hv) or battle_fx.is_unit_hidden(uid, hv)):
			continue
		if not bucket.has(hv):
			bucket[hv] = []
		bucket[hv].append(uid)

	for hx in bucket:
		if not state.hexes.has(hx):
			continue
		var h3 = state.hexes[hx]
		var c3 := map_to_screen(Vector2(float(h3["cx"]), float(h3["cy"])))
		if not view_rect.has_point(c3):
			continue
		var ids: Array = bucket[hx]
		# 顶着被携带缩略的算子先画：卡车组的主图是乘员，不是空战力卡车。
		var top: String = state.stack_top(ids,carried_badges)
		# 直接按本格桶统计堆叠数：state.stack_count() 每次都会遍历全部单位。
		var top_side := str(state.unit_side(top))
		var count_stacking: bool = state.profile != null \
			and state.profile.has_method("counts_for_stacking")
		var stack_n := 0
		for id in ids:
			var uid_s := str(id)
			if str(state.unit_side(uid_s)) != top_side:
				continue
			if count_stacking and not bool(state.profile.counts_for_stacking(state.unit_def(uid_s))):
				continue
			stack_n += 1
		var has_setup := false
		for id in ids:
			if setup_units.has(str(id)):
				has_setup = true
				break
		var all_done := true
		for id in ids:
			if not done_units.has(str(id)):
				all_done = false
				break
		var w: float = maxf(14.0, r * 1.35)
		var land_p := _landing_progress(hx)
		var draw_c := c3
		var draw_w := w
		var fade := 1.0
		if land_p >= 0.0 and battle_fx == null:
			_draw_landing_effects(c3, r, w, land_p)
			var fall := pow(1.0 - land_p, 2.0)
			draw_c = c3 + Vector2(0, -r * 2.60 * fall)
			var grow := 1.0 - pow(1.0 - land_p, 3.0)
			draw_w = w * (0.84 + 0.16 * grow)
			if land_p > 0.84:
				draw_w *= 1.0 + 0.045 * sin(((land_p - 0.84) / 0.16) * PI)
			fade = clampf(land_p / 0.12, 0.0, 1.0)
		var rect := Rect2(draw_c - Vector2(draw_w, draw_w) * 0.5, Vector2(draw_w, draw_w))
		var setup_glow := maxf(2.0, r * 0.09)
		if has_setup:
			draw_rect(rect.grow(setup_glow), Color(0.58, 0.90, 0.32, 0.28 * fade), true)
		var tex := _unit_texture(top)
		if tex != null:
			var tint := Color(1.0, 1.0, 1.0, fade)
			if all_done:
				tint = Color(0.62, 0.62, 0.62, 0.58 * fade)
			draw_texture_rect(tex, rect, false, tint)
		else:
			var empty_col := Color(0.34, 0.34, 0.34) if all_done else Color(0.4, 0.4, 0.4)
			empty_col.a *= fade
			draw_rect(rect, empty_col)
		if all_done:
			draw_rect(rect, Color(0.48, 0.48, 0.48, 0.30 * fade), true)
		var side_col := _side_color(state.unit_side(top))
		if all_done:
			side_col = Color(0.46, 0.46, 0.46, 0.95)
		side_col.a *= fade
		draw_rect(rect, side_col, false, maxf(1.0, r * 0.06))
		if has_setup:
			draw_rect(rect.grow(setup_glow), Color(0.72, 0.96, 0.40, 0.95 * fade), false,
				maxf(1.2, r * 0.045))
		var rank := VictoryBadge.highest(victory_marks, ids) if show_vp else 0
		if bool(state.unit_state[top].get("step_loss", false)):
			# 有背面图就换背面；缺背面时红点仍能标出减损（不再另加步数点）。
			var loss_x := draw_w * 0.39 if rank > 0 else maxf(3.0, r * 0.16)
			draw_circle(rect.position + Vector2(loss_x, maxf(3.0, r * 0.16)),
				maxf(2.5, r * 0.12), Color(0.95, 0.3, 0.2, fade))
		if top == selected_unit or selected_units.has(top):
			draw_rect(rect.grow(maxf(1.5, r * 0.08)), selection_color, false, maxf(1.5, r * 0.08))
		if state.is_dg(top):
			if not _draw_status_marker(top, "dg", rect.position, draw_w, fade):
				_draw_dg_fallback_badge(rect.position, draw_w, fade)
		_draw_carried_badges(top, rect, draw_w, fade)
		# 联机：最后动这枚算子的玩家花色标在算子右上角（扑克牌角标）。
		var mover_suit := int(state.unit_state[top].get("mover_suit", -1))
		if viewer_side != "" and str(state.unit_side(top)) != viewer_side:
			mover_suit = -1
		if mover_suit >= 0:
			_draw_mover_suit_badge(mover_suit, rect, draw_w, fade)
		if exploit_hexes.has(hx):
			# 进击阶段还能行动的单位：算子顶上、格子里点一颗小琥珀珠，
			# 不压算子图面（右下角是移动力数值）。
			var pip := draw_c + Vector2(0, -r * 0.88)
			var pr := maxf(2.6, r * 0.06)
			draw_circle(pip, pr + maxf(1.0, r * 0.03), Color(0.06, 0.05, 0.03, 0.9 * fade))
			draw_circle(pip, pr, Color(1.0, 0.82, 0.25, fade))
		if stack_n > 1:
			# 右上角让给玩家花色角标：堆叠数圆点左移，别互相压住。
			var badge_x := draw_w * (0.04 if mover_suit >= 0 else 0.42)
			var badge := draw_c + Vector2(badge_x, -draw_w * 0.42)
			draw_circle(badge, maxf(4.0, r * 0.18), Color(0.08, 0.08, 0.09, 0.9 * fade))
			draw_string(ThemeDB.fallback_font, badge + Vector2(-maxf(2.5, r * 0.12), maxf(2.5, r * 0.1)),
				str(stack_n), HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(8, int(r * 0.24)),
				Color(1, 1, 1, fade))
		if state.is_oos(top) and s > 0.12:
			if not _draw_status_marker(top, "oos", Vector2(rect.position.x, rect.end.y - draw_w * 0.35), draw_w, fade):
				draw_string(ThemeDB.fallback_font, draw_c + Vector2(-draw_w * 0.5, draw_w * 0.65), "OOS",
					HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(7, int(r * 0.22)), Color(1.0, 0.55, 0.2, fade))

		VictoryBadge.paint(self, rect, rank, fade)

	if victory_focus != "" and state.hexes.has(victory_focus):
		var accent := Color(0.38, 1.0, 0.91)
		var points := PackedVector2Array()
		for h in victory_route:
			if state.hexes.has(h):
				points.append(_hex_center(h))
		if points.size() >= 2:
			draw_polyline(points, Color(0.02, 0.14, 0.14, 0.8), 4.0, true)
			draw_polyline(points, accent, 2.0, true)
			draw_circle(points[-1], 4, accent)
		var outline := HexGrid.hex_polyline(_hex_center(victory_focus), r * 0.99)
		draw_polyline(outline, Color(0.02, 0.14, 0.14, 0.8), 5.0, true)
		draw_polyline(outline, accent, 2.5, true)

	# 移动中的突袭目标：红环画在算子外面，和普通战斗目标区分开。
	for hx in overrun_hexes:
		if not state.hexes.has(hx):
			continue
		var ho = state.hexes[hx]
		var co := map_to_screen(Vector2(float(ho["cx"]), float(ho["cy"])))
		draw_polyline(HexGrid.hex_polyline(co, r * 0.99), Color(0.95, 0.28, 0.16, 0.55), 5.0, true)
		draw_polyline(HexGrid.hex_polyline(co, r * 0.86), Color(1.0, 0.42, 0.22, 0.95), 2.2, true)

	# 2.1d 滑翔机修正：散落格与六邻格都描一圈，点哪落哪；点散落格 = 不修正。
	for hx in dz_adjust_hexes:
		if not state.hexes.has(hx):
			continue
		var hj = state.hexes[hx]
		var cj := map_to_screen(Vector2(float(hj["cx"]), float(hj["cy"])))
		draw_colored_polygon(HexGrid.hex_corners(cj, r * 0.90), Color(0.30, 0.85, 1.0, 0.16))
		draw_polyline(HexGrid.hex_polyline(cj, r * 0.96), Color(0.35, 0.90, 1.0, 0.95), 2.6, true)
	if dz_adjust_from != "" and state.hexes.has(dz_adjust_from):
		var hf = state.hexes[dz_adjust_from]
		var cf := map_to_screen(Vector2(float(hf["cx"]), float(hf["cy"])))
		draw_polyline(HexGrid.hex_polyline(cf, r * 1.02), Color(1.0, 0.88, 0.35, 1.0), 3.2, true)

	# 战后选择：撤退落点青填色+青粗环、可推进落点蓝填色+蓝环；填色强度走 fill_style。
	for hx in choice_hexes:
		if not state.hexes.has(hx):
			continue
		var hc = state.hexes[hx]
		var cc := map_to_screen(Vector2(float(hc["cx"]), float(hc["cy"])))
		draw_colored_polygon(HexGrid.hex_corners(cc, r * 0.94),
			Color(0.25, 0.9, 0.85, fill_alpha(0.24)))
		draw_polyline(HexGrid.hex_polyline(cc, r * 0.97), Color(0.25, 0.95, 0.88, 1.0), 4.0, true)
	for hx in advance_hexes:
		if not state.hexes.has(hx):
			continue
		var ha = state.hexes[hx]
		var ca := map_to_screen(Vector2(float(ha["cx"]), float(ha["cy"])))
		draw_colored_polygon(HexGrid.hex_corners(ca, r * 0.94),
			Color(0.45, 0.62, 1.0, fill_alpha(0.16)))
		draw_polyline(HexGrid.hex_polyline(ca, r * 1.01), Color(0.45, 0.62, 1.0, 0.95), 3.0, true)

	# 多堆叠选择：每处圈一道琥珀环，和单格选择区分开。
	for hx in selected_hexes:
		if not state.hexes.has(hx):
			continue
		var hs = state.hexes[hx]
		var cs := map_to_screen(Vector2(float(hs["cx"]), float(hs["cy"])))
		draw_colored_polygon(HexGrid.hex_corners(cs, r * 0.99), Color(1.0, 0.82, 0.25, 0.14))
		draw_polyline(HexGrid.hex_polyline(cs, r * 1.01), Color(1.0, 0.82, 0.25, 0.95), 3.0, true)

	# Draw the selected/target hex outline last so counters do not hide it.
	if target_hex != "" and state.hexes.has(target_hex):
		var ht = state.hexes[target_hex]
		var ct := map_to_screen(Vector2(float(ht["cx"]), float(ht["cy"])))
		draw_polyline(HexGrid.hex_polyline(ct, r), TARGET_COLOR, 2.8, true)
	if selected_hex != "" and state.hexes.has(selected_hex) and not selected_hexes.has(selected_hex):
		var hs2 = state.hexes[selected_hex]
		var cs2 := map_to_screen(Vector2(float(hs2["cx"]), float(hs2["cy"])))
		draw_polyline(HexGrid.hex_polyline(cs2, r), selection_color, 2.4, true)

	# 战后选择窗当前点到的堆叠：亮金双环，和“多堆叠参战”的普通琥珀环区分。
	if choice_focus_hex != "" and state.hexes.has(choice_focus_hex):
		var hf2 = state.hexes[choice_focus_hex]
		var cf2 := map_to_screen(Vector2(float(hf2["cx"]), float(hf2["cy"])))
		draw_colored_polygon(HexGrid.hex_corners(cf2, r * 0.96), Color(1.0, 0.93, 0.58, 0.10))
		draw_polyline(HexGrid.hex_polyline(cf2, r * 1.03), Color(1.0, 0.93, 0.58, 1.0), 4.0, true)
		draw_polyline(HexGrid.hex_polyline(cf2, r * 0.91), Color(1.0, 0.86, 0.42, 0.95), 1.8, true)

	# 战斗阶段可打的敌格：填充 + 环都压在算子之上，带守军的格子也能一眼看出。
	for hx in combat_hexes:
		var hh2 = state.hexes.get(hx, {})
		if hh2.is_empty():
			continue
		var ch2 := map_to_screen(Vector2(float(hh2["cx"]), float(hh2["cy"])))
		if not view_rect.has_point(ch2):
			continue
		draw_colored_polygon(HexGrid.hex_corners(ch2, r * 0.97), Color(0.96, 0.40, 0.18, 0.16))
		draw_polyline(HexGrid.hex_polyline(ch2, r * 0.99), Color(0.98, 0.45, 0.18, 0.95), 2.6, true)

	# 行进中的算子：沿剩余路径滑动，原格不再画它。
	if march_uid != "" and not march_path.is_empty():
		var tail := PackedVector2Array()
		var from := clampi(int(floor(_march_t)), 0, march_path.size() - 1)
		tail.append(_march_point())
		for i in range(from + 1, march_path.size()):
			tail.append(_hex_center(str(march_path[i])))
		if tail.size() >= 2:
			draw_polyline(tail, Color(0.95, 0.78, 0.36, 0.55), 2.0, true)
		var p := _march_point()
		var wm: float = maxf(14.0, r * 1.35)
		var rmove := Rect2(p - Vector2(wm, wm) * 0.5, Vector2(wm, wm))
		draw_circle(p + Vector2(1.5, 3.0), wm * 0.55, Color(0, 0, 0, 0.35))
		var texm := _unit_texture(march_uid)
		if texm != null:
			draw_texture_rect(texm, rmove, false)
		else:
			draw_rect(rmove, Color(0.45, 0.42, 0.35))
		_draw_carried_badges(march_uid, rmove, wm, 1.0)
		draw_rect(rmove.grow(1.5), Color(1.0, 0.88, 0.45, 0.95), false, 2.0)
		if show_vp:
			VictoryBadge.paint(self, rmove, VictoryBadge.highest(victory_marks, march_group))

	# 空中弹幕：已安排的飞机把机种贴图贴在目标格下沿，上半仍露出算子战力。
	# 同格多架横向排开；超过 4 架只画前四架并补一个数字，避免图标挤出格边。
	var air_by_hex := {}
	for entry in air_orders:
		var ahx := str(entry.get("hex", ""))
		var atex = entry.get("texture", null)
		if ahx == "" or atex == null or not state.hexes.has(ahx):
			continue
		if not air_by_hex.has(ahx):
			air_by_hex[ahx] = []
		air_by_hex[ahx].append(atex)
	for ahx in air_by_hex:
		var hah = state.hexes[ahx]
		var cah := map_to_screen(Vector2(float(hah["cx"]), float(hah["cy"])))
		if not view_rect.has_point(cah):
			continue
		var texs: Array = air_by_hex[ahx]
		var shown := mini(texs.size(), 4)
		var iw := r * 0.92
		if shown >= 2:
			iw = r * 0.78
		if shown >= 3:
			iw = r * 0.68
		if shown >= 4:
			iw = r * 0.60
		iw = maxf(15.0, iw)
		var gap := iw * 0.52
		var start_x := -gap * float(shown - 1) * 0.5
		var icon_y := cah.y + r * 0.42
		for i in shown:
			var icx := cah.x + start_x + gap * i
			var irect := Rect2(Vector2(icx, icon_y) - Vector2(iw, iw) * 0.5, Vector2(iw, iw))
			draw_rect(irect.grow(2.0), Color(0.05, 0.04, 0.03, 0.82), true)
			draw_texture_rect(texs[i], irect, false)
			draw_rect(irect, Color(1.0, 0.82, 0.30, 0.95), false, maxf(1.0, r * 0.04))
		if texs.size() > shown:
			var more := "+%d" % (texs.size() - shown)
			draw_string(ThemeDB.fallback_font,
				Vector2(cah.x + start_x + gap * shown - iw * 0.22, icon_y + iw * 0.55),
				more, HORIZONTAL_ALIGNMENT_LEFT, -1, maxi(7, int(r * 0.22)),
				Color(1.0, 0.92, 0.65, 1.0))

	_draw_work_markers(r, view_rect)
	_draw_para_markers(r, view_rect)
	_draw_aa_markers(r, view_rect)
	_draw_engineer_works(r, view_rect)
	_draw_edge_image_markers(r, view_rect)
	if printed_tracks != null:
		printed_tracks.draw_on(self, view_rect)
	if ammo_track_view != null:
		ammo_track_view.draw_on(self, view_rect)
	_draw_turn_track()
	_draw_held_reinf(_scale(), view_rect)
	_overlay_sync_layers()
	if battle_fx != null:
		battle_fx.queue_redraw()


## 地图小标记（预设炮击、工兵作业等）：画在算子之后，缩到格半径 53%，
## 压在格右上角，目标格有守军时也看得见。
func _draw_work_markers(r: float, view_rect: Rect2) -> void:
	if work_markers.is_empty() or state == null:
		return
	var counts := {}
	for marker in work_markers:
		var hx := str(marker.get("hex", ""))
		var tex = marker.get("texture", null)
		var h: Dictionary = state.hexes.get(hx, {})
		if h.is_empty() or tex == null:
			continue
		var center := map_to_screen(Vector2(float(h["cx"]), float(h["cy"])))
		if not view_rect.has_point(center):
			continue
		var index := int(counts.get(hx, 0))
		var size := maxf(11.0, r * WORK_MARKER_SCALE)
		var offset := Vector2(r * 0.69 - size * (index + 1), -r * 0.72)
		draw_texture_rect(tex, Rect2(center + offset, Vector2.ONE * size), false)
		counts[hx] = index + 1


## AA Fired 标记：画在算子之上、格右上角，避免被正面算子盖住；同格多炮横排。
func _draw_aa_markers(r: float, view_rect: Rect2) -> void:
	if aa_markers.is_empty() or state == null:
		return
	var counts := {}
	for entry in aa_markers:
		var hx := str(entry.get("hex", ""))
		var tex = entry.get("texture", null)
		var h: Dictionary = state.hexes.get(hx, {})
		if h.is_empty() or tex == null:
			continue
		var center := map_to_screen(Vector2(float(h["cx"]), float(h["cy"])))
		if not view_rect.has_point(center):
			continue
		var index := int(counts.get(hx, 0))
		var size := maxf(14.0, r * 0.62)
		var offset := Vector2(r * 0.58 - size * index, -r * 0.84)
		var rect := Rect2(center + offset, Vector2.ONE * size)
		draw_rect(rect.grow(1.5), Color(0.05, 0.04, 0.03, 0.88), true)
		draw_texture_rect(tex, rect, false)
		counts[hx] = index + 1


## 伞降占位：同格有几枚没落地的伞降批次就画几个跳伞小人；超过 4 个补数字。
func _draw_para_markers(r: float, view_rect: Rect2) -> void:
	if para_markers.is_empty() or state == null:
		return
	var by_hex := {}
	for entry in para_markers:
		var hx := str(entry.get("hex", ""))
		var tex = entry.get("texture", null)
		if hx == "" or tex == null or not state.hexes.has(hx):
			continue
		if not by_hex.has(hx):
			by_hex[hx] = []
		by_hex[hx].append(tex)
	for hx in by_hex:
		if battle_fx != null and battle_fx.is_para_marker_hidden(hx):
			continue
		var rec: Dictionary = state.hexes[hx]
		var center := map_to_screen(Vector2(float(rec["cx"]), float(rec["cy"])))
		if not view_rect.has_point(center):
			continue
		var texs: Array = by_hex[hx]
		var shown := mini(texs.size(), 4)
		var iw := r * 0.95
		if shown >= 2:
			iw = r * 0.78
		if shown >= 3:
			iw = r * 0.66
		if shown >= 4:
			iw = r * 0.56
		iw = maxf(16.0, iw)
		var gap := iw * 0.68
		var start_x := -gap * float(shown - 1) * 0.5
		var icon_y := center.y - r * 0.06
		for i in shown:
			var icx := center.x + start_x + gap * i
			var rect := Rect2(Vector2(icx, icon_y) - Vector2(iw, iw) * 0.5, Vector2(iw, iw))
			draw_rect(rect.grow(2.0), Color(0.05, 0.04, 0.03, 0.78), true)
			draw_texture_rect(texs[i], rect, false)
			draw_rect(rect, Color(0.86, 0.92, 1.0, 0.92), false, maxf(1.0, r * 0.035))
		if texs.size() > shown:
			draw_string(ThemeDB.fallback_font,
				Vector2(center.x + start_x + gap * shown - iw * 0.20, icon_y + iw * 0.62),
				"+%d" % (texs.size() - shown), HORIZONTAL_ALIGNMENT_LEFT, -1,
				maxi(7, int(r * 0.22)), Color(0.92, 0.96, 1.0, 1.0))


## DZ/LZ 贴图：先走 res://，编辑器没导入时用 Image.load_from_file 兜底（headless 也能读）。
func dz_texture(path: String) -> Texture2D:
	if path == "":
		return null
	if dz_mark_textures.has(path):
		return dz_mark_textures[path] as Texture2D
	var tex: Texture2D = null
	if ResourceLoader.exists(path):
		var res = load(path)
		if res is Texture2D:
			tex = res
	if tex == null:
		var img := Image.load_from_file(ProjectSettings.globalize_path(path))
		if img != null:
			tex = ImageTexture.create_from_image(img)
	dz_mark_textures[path] = tex
	return tex


## 被携带者缩略：卡车贴乘员、黄金/战俘贴承运者/护卫。沿算子底边排开，
## 最右一枚正压移动力位置；多枚向左让位，不额外改写算子战力。
func _draw_carried_badges(host_uid: String, host_rect: Rect2, width: float, fade: float) -> void:
	var list: Array = carried_badges.get(host_uid, [])
	if list.is_empty():
		return
	var bw := maxf(8.0, width * 0.31)
	var gap := maxf(1.0, width * 0.025)
	var cy := host_rect.end.y - bw * 0.5 - width * 0.015
	var shown := mini(list.size(), 3)
	for i in shown:
		var item: Dictionary = list[i]
		var uid := str(item.get("uid", ""))
		var x := host_rect.end.x - bw * 0.5 - width * 0.015 - float(i) * (bw + gap)
		var br := Rect2(Vector2(x - bw * 0.5, cy - bw * 0.5), Vector2(bw, bw))
		draw_rect(br.grow(maxf(1.0, width * 0.025)), Color(0.06, 0.05, 0.03, 0.88 * fade), true)
		var tex := _unit_texture(uid)
		if tex != null:
			draw_texture_rect(tex, br, false, Color(1.0, 1.0, 1.0, fade))
		else:
			draw_rect(br, Color(0.36, 0.32, 0.24, fade), true)
		draw_rect(br, Color(1.0, 0.82, 0.25, 0.92 * fade), false, maxf(1.0, width * 0.028))
	if list.size() > shown:
		draw_string(ThemeDB.fallback_font, Vector2(host_rect.position.x + width * 0.10, cy + bw * 0.35),
			"+%d" % (list.size() - shown), HORIZONTAL_ALIGNMENT_LEFT, -1,
			maxi(7, int(width * 0.22)), Color(1.0, 0.86, 0.45, fade))


## 联机玩家花色角标（0♠ 1♥ 2♣ 3♦）：奶白圆底 + 红/黑花色矢量图形，
## 不依赖字体是否带扑克牌符号；贴在算子右上角，大小随算子缩放。
func _draw_mover_suit_badge(suit: int, rect: Rect2, width: float, fade: float) -> void:
	if suit < 0 or suit > 3:
		return
	var r := maxf(5.0, width * 0.165)
	var c := Vector2(rect.end.x - width * 0.155, rect.position.y + width * 0.155)
	draw_circle(c, r + maxf(1.2, width * 0.045), Color(0.05, 0.04, 0.03, 0.92 * fade))
	draw_circle(c, r, Color(0.97, 0.94, 0.86, 0.97 * fade))
	var red := suit == 1 or suit == 3
	var col := Color(0.74, 0.12, 0.10, fade) if red else Color(0.12, 0.10, 0.08, fade)
	_draw_suit_shape(suit, c, r, col)


func _draw_suit_shape(suit: int, c: Vector2, r: float, col: Color, ci: CanvasItem = self) -> void:
	if suit < 0 or suit > 3:
		return
	var k := r * 0.84
	match suit:
		0:
			ci.draw_circle(c + Vector2(-0.32 * k, 0.10 * k), 0.42 * k, col)
			ci.draw_circle(c + Vector2(0.32 * k, 0.10 * k), 0.42 * k, col)
			ci.draw_colored_polygon(PackedVector2Array([
				c + Vector2(-0.62 * k, 0.02 * k), c + Vector2(0.62 * k, 0.02 * k),
				c + Vector2(0, -0.80 * k)]), col)
			ci.draw_colored_polygon(PackedVector2Array([
				c + Vector2(-0.12 * k, 0.42 * k), c + Vector2(0.12 * k, 0.42 * k),
				c + Vector2(0.30 * k, 0.82 * k), c + Vector2(-0.30 * k, 0.82 * k)]), col)
		1:
			ci.draw_circle(c + Vector2(-0.34 * k, -0.18 * k), 0.40 * k, col)
			ci.draw_circle(c + Vector2(0.34 * k, -0.18 * k), 0.40 * k, col)
			ci.draw_colored_polygon(PackedVector2Array([
				c + Vector2(-0.72 * k, -0.05 * k), c + Vector2(0.72 * k, -0.05 * k),
				c + Vector2(0, 0.78 * k)]), col)
		2:
			ci.draw_circle(c + Vector2(0, -0.40 * k), 0.36 * k, col)
			ci.draw_circle(c + Vector2(-0.44 * k, 0.16 * k), 0.36 * k, col)
			ci.draw_circle(c + Vector2(0.44 * k, 0.16 * k), 0.36 * k, col)
			ci.draw_colored_polygon(PackedVector2Array([
				c + Vector2(-0.10 * k, 0.10 * k), c + Vector2(0.10 * k, 0.10 * k),
				c + Vector2(0.28 * k, 0.82 * k), c + Vector2(-0.28 * k, 0.82 * k)]), col)
		3:
			ci.draw_colored_polygon(PackedVector2Array([
				c + Vector2(0, -0.82 * k), c + Vector2(0.62 * k, 0),
				c + Vector2(0, 0.82 * k), c + Vector2(-0.62 * k, 0)]), col)


## 独立绘制子层的初始化与重绘入口。
func _ensure_overlay_layers() -> void:
	if _overlay_static_layers.is_empty():
		for b in OVERLAY_STATIC_BUCKETS:
			var layer := OverlayLayer.new()
			layer.board = self
			layer.static_layer = true
			layer.bucket = b
			layer.name = "OverlayStatic%d" % b
			layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
			layer.clip_contents = true
			add_child(layer)
			layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			_overlay_static_layers.append(layer)
		_overlay_static_layer = _overlay_static_layers[0]
	if _overlay_dynamic_layer == null or not is_instance_valid(_overlay_dynamic_layer):
		_overlay_dynamic_layer = OverlayLayer.new()
		_overlay_dynamic_layer.board = self
		_overlay_dynamic_layer.static_layer = false
		_overlay_dynamic_layer.name = "OverlayDynamic"
		_overlay_dynamic_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_overlay_dynamic_layer.clip_contents = true
		add_child(_overlay_dynamic_layer)
		_overlay_dynamic_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# 压在 battle_fx 之下（battle_fx 若已存在则把所有层按顺序移到它前面）。
	if battle_fx != null and is_instance_valid(battle_fx) and battle_fx.get_parent() == self:
		for layer in _overlay_static_layers:
			move_child(layer, clampi(battle_fx.get_index(), 0, get_child_count() - 1))
		move_child(_overlay_dynamic_layer, clampi(battle_fx.get_index(), 0, get_child_count() - 1))


func _overlay_bucket_for(id: String) -> int:
	return absi(id.hash()) % OVERLAY_STATIC_BUCKETS


func _overlay_static_dirty_for(id: String) -> void:
	var b := _overlay_bucket_for(id)
	if b < _overlay_static_layers.size():
		var layer = _overlay_static_layers[b]
		if layer != null and is_instance_valid(layer):
			layer.queue_redraw()


func _overlay_static_dirty() -> void:
	for layer in _overlay_static_layers:
		if layer != null and is_instance_valid(layer):
			layer.queue_redraw()


func _overlay_dynamic_dirty() -> void:
	if _overlay_dynamic_layer != null and is_instance_valid(_overlay_dynamic_layer):
		_overlay_dynamic_layer.queue_redraw()


func _overlay_refresh_layers() -> void:
	_overlay_static_dirty()
	_overlay_dynamic_dirty()


## 盘面主画布重绘时同步覆盖层坐标：只有缩放/平移/尺寸真的变了才重画覆盖层。
func _overlay_sync_layers() -> void:
	if _overlay_static_layer == null or _overlay_dynamic_layer == null:
		return
	var sig := "%.5f|%.3f|%.3f|%.1f|%.1f" % [_scale(), view_center.x, view_center.y, size.x, size.y]
	if _overlay_layer_sig == sig:
		return
	_overlay_layer_sig = sig
	_overlay_refresh_layers()


# ---------------------------------------------------------------- 联机协作覆盖层
func set_overlay_context(enabled: bool, suit: int, seat: String) -> void:
	if overlay_enabled == enabled and overlay_local_suit == suit and overlay_local_seat == seat:
		return
	overlay_enabled = enabled
	overlay_local_suit = suit
	overlay_local_seat = seat
	if not _overlay_color_picked:
		overlay_paint_color = 1 if suit == 1 or suit == 3 else 0
	if not enabled:
		overlay_tool = ""
		_overlay_abort_pointer()
		_overlay_erase_hover = ""
		overlay_cursors.clear()
		mouse_default_cursor_shape = Control.CURSOR_ARROW
	_overlay_refresh_layers()


## 画笔调色板（供外壳画色块）与当前颜色。
func overlay_paint_palette() -> Array:
	return OVERLAY_PALETTE


func overlay_paint_color_value() -> Color:
	return OVERLAY_PALETTE[clampi(overlay_paint_color, 0, OVERLAY_PALETTE.size() - 1)]


func set_overlay_paint_color(idx: int) -> void:
	var c := clampi(idx, 0, OVERLAY_PALETTE.size() - 1)
	_overlay_color_picked = true
	if c == overlay_paint_color:
		return
	overlay_paint_color = c
	_overlay_dynamic_dirty()


func set_overlay_erase_radius(r: float) -> void:
	var v := clampf(r, OVERLAY_ERASE_MIN_RADIUS, OVERLAY_ERASE_MAX_RADIUS)
	if is_equal_approx(v, overlay_erase_radius):
		return
	overlay_erase_radius = v
	_overlay_erase_hover = ""
	_overlay_dynamic_dirty()


func overlay_erase_radius_range() -> Vector2:
	return Vector2(OVERLAY_ERASE_MIN_RADIUS, OVERLAY_ERASE_MAX_RADIUS)


func _overlay_erase_reach() -> float:
	return overlay_erase_radius


func set_overlay_tool(tool: String) -> void:
	var t := tool if tool in ["paint", "mark", "erase"] else ""
	if t != "" and not overlay_enabled:
		t = ""
	if t == overlay_tool:
		return
	_overlay_abort_pointer()
	overlay_tool = t
	_overlay_erase_hover = ""
	_overlay_erase_pos = Vector2(-1.0, -1.0)
	mouse_default_cursor_shape = Control.CURSOR_CROSS if t != "" else Control.CURSOR_ARROW
	_overlay_dynamic_dirty()


## 一键全清：先清本机，再广播 clear 让其他席位同步清空。
func overlay_clear_all() -> void:
	overlay_items.clear()
	_overlay_bbox_cache.clear()
	_overlay_erase_hover = ""
	_overlay_erase_pos = Vector2(-1.0, -1.0)
	_overlay_abort_pointer()
	_overlay_refresh_layers()
	overlay_action.emit("clear", {})


func apply_overlay_snapshot(snap) -> void:
	overlay_items.clear()
	_overlay_bbox_cache.clear()
	overlay_cursors.clear()
	_overlay_erase_hover = ""
	if snap is Dictionary:
		var d: Dictionary = snap
		var raw_items = d.get("items", [])
		if raw_items is Array:
			for raw in raw_items:
				if raw is Dictionary:
					var item := _overlay_parse_item(raw, "")
					if not item.is_empty():
						_overlay_upsert_item(item)
		var raw_cursors = d.get("cursors", {})
		if raw_cursors is Dictionary:
			for raw_seat in raw_cursors.keys():
				var cd = raw_cursors[raw_seat]
				if cd is Dictionary:
					_overlay_store_cursor(str(raw_seat), float(cd.get("x", 0.0)),
						float(cd.get("y", 0.0)), int(cd.get("suit", 0)),
						bool(cd.get("active", true)))
	_overlay_refresh_layers()


func apply_overlay_op(op: String, data) -> void:
	if not data is Dictionary:
		return
	var d: Dictionary = data
	match op:
		"stroke", "marker":
			var item := _overlay_parse_item(d, op)
			if not item.is_empty():
				_overlay_upsert_item(item)
		"erase":
			var raw_ids = d.get("ids", [])
			if raw_ids is Array:
				for raw in raw_ids:
					_overlay_remove_item(str(raw))
			_overlay_dynamic_dirty()
		"clear":
			overlay_items.clear()
			_overlay_bbox_cache.clear()
			_overlay_erase_hover = ""
			_overlay_erase_pos = Vector2(-1.0, -1.0)
			_overlay_static_dirty()
			_overlay_dynamic_dirty()
		"cursor":
			var seat := str(d.get("seat", ""))
			if seat != "" and seat != overlay_local_seat:
				_overlay_store_cursor(seat, float(d.get("x", 0.0)), float(d.get("y", 0.0)),
					int(d.get("suit", 0)), bool(d.get("active", true)))


func _overlay_parse_item(raw: Dictionary, kind_hint: String) -> Dictionary:
	var kind := str(raw.get("kind", kind_hint))
	var id := str(raw.get("id", ""))
	if id == "" or not kind in ["stroke", "marker"]:
		return {}
	var out := {"id": id, "kind": kind, "seat": str(raw.get("seat", "")),
		"suit": clampi(int(raw.get("suit", 0)), 0, 3)}
	if kind == "marker":
		var mx := float(raw.get("x", 0.0))
		var my := float(raw.get("y", 0.0))
		if is_nan(mx) or is_nan(my):
			return {}
		out["x"] = clampf(mx, 0.0, 1.0)
		out["y"] = clampf(my, 0.0, 1.0)
		var ttl := OVERLAY_MARKER_TTL_MS
		if raw.has("ttl"):
			ttl = clampi(int(raw.get("ttl", OVERLAY_MARKER_TTL_MS)), 1, OVERLAY_MARKER_TTL_MS)
		out["expires"] = Time.get_ticks_msec() + ttl
		return out
	var ci := int(raw.get("color", -1))
	out["color"] = ci if ci >= 0 and ci < OVERLAY_PALETTE.size() else -1
	var pts: Array = []
	var raw_packed = raw.get("packed", null)
	if raw_packed is String and str(raw_packed) != "":
		pts = NetProto.unpack_overlay_points(str(raw_packed))
		if pts.size() > OVERLAY_MAX_POINTS * 2:
			pts = pts.slice(0, OVERLAY_MAX_POINTS * 2)
	else:
		var raw_pts = raw.get("points", [])
		if not raw_pts is Array:
			return {}
		var rp: Array = raw_pts
		var max_n := mini(rp.size(), OVERLAY_MAX_POINTS * 2)
		var i := 0
		while i + 1 < max_n:
			pts.append(clampf(float(rp[i]), 0.0, 1.0))
			pts.append(clampf(float(rp[i + 1]), 0.0, 1.0))
			i += 2
	if pts.size() < 4:
		return {}
	out["points"] = pts
	return out


func _overlay_upsert_item(item: Dictionary) -> void:
	var id := str(item.get("id", ""))
	_overlay_bbox_cache.erase(id)
	_overlay_static_dirty_for(id)
	for i in overlay_items.size():
		if str((overlay_items[i] as Dictionary).get("id", "")) == id:
			overlay_items[i] = item
			if str(item.get("kind", "")) == "marker":
				set_process(true)
			return
	overlay_items.append(item)
	if str(item.get("kind", "")) == "marker":
		set_process(true)


## 3 秒标记到期清理；返回是否有变化（需要重绘）。
func _overlay_prune_items(now_ms: int) -> bool:
	var changed := false
	for i in range(overlay_items.size() - 1, -1, -1):
		var raw = overlay_items[i]
		if not raw is Dictionary:
			continue
		var it: Dictionary = raw
		if str(it.get("kind", "")) != "marker":
			continue
		if now_ms < int(it.get("expires", 0)):
			continue
		var id := str(it.get("id", ""))
		overlay_items.remove_at(i)
		if _overlay_erase_hover == id:
			_overlay_erase_hover = ""
		changed = true
	return changed


func _overlay_has_markers() -> bool:
	for raw in overlay_items:
		if raw is Dictionary and str((raw as Dictionary).get("kind", "")) == "marker":
			return true
	return false


func _overlay_remove_item(id: String) -> void:
	if id == "":
		return
	for i in range(overlay_items.size() - 1, -1, -1):
		if str((overlay_items[i] as Dictionary).get("id", "")) == id:
			overlay_items.remove_at(i)
			_overlay_bbox_cache.erase(id)
			_overlay_static_dirty_for(id)
			break
	if _overlay_erase_hover == id:
		_overlay_erase_hover = ""


func _overlay_find_item(id: String) -> Dictionary:
	if id == "":
		return {}
	for item in overlay_items:
		if str((item as Dictionary).get("id", "")) == id:
			return item
	return {}


func _overlay_store_cursor(seat: String, x: float, y: float, suit: int, active: bool) -> void:
	if seat == "" or seat == overlay_local_seat:
		return
	if not active:
		if overlay_cursors.erase(seat):
			_overlay_dynamic_dirty()
		return
	overlay_cursors[seat] = {"x": clampf(x, 0.0, 1.0), "y": clampf(y, 0.0, 1.0),
		"suit": clampi(suit, 0, 3), "active": true, "seen": Time.get_ticks_msec()}
	set_process(true)
	_overlay_dynamic_dirty()


func _overlay_prune_cursors(now_ms: int) -> bool:
	var changed := false
	for raw_seat in overlay_cursors.keys():
		var cur: Dictionary = overlay_cursors[raw_seat]
		if not bool(cur.get("active", true)) \
				or now_ms - int(cur.get("seen", now_ms)) > OVERLAY_CURSOR_TTL_MS:
			overlay_cursors.erase(raw_seat)
			changed = true
	return changed


func _overlay_emit_cursor(pos_screen: Vector2, active: bool = true) -> void:
	if not overlay_enabled:
		return
	if not active or not _overlay_in_map(pos_screen):
		if _overlay_cursor_sent_pos.x >= 0.0:
			_overlay_cursor_sent_pos = Vector2(-1.0, -1.0)
			overlay_action.emit("cursor", {"x": 0.0, "y": 0.0, "active": false})
		return
	var norm := _overlay_norm(pos_screen)
	var now := Time.get_ticks_msec()
	var moved := norm.distance_to(_overlay_cursor_sent_pos) >= 0.0006
	if not moved and now - _overlay_cursor_sent_ms < OVERLAY_CURSOR_KEEPALIVE_MS:
		return
	if moved and now - _overlay_cursor_sent_ms < OVERLAY_CURSOR_INTERVAL_MS:
		return
	_overlay_cursor_sent_ms = now
	_overlay_cursor_sent_pos = norm
	overlay_action.emit("cursor", {"x": norm.x, "y": norm.y, "active": true})


func _overlay_abort_pointer() -> void:
	_overlay_pointer_down = false
	_overlay_stroke_active = false
	_overlay_stroke_points = []
	_overlay_stroke_id = ""
	_overlay_touch_index = -1
	_overlay_touch_pos = Vector2.ZERO
	_overlay_dynamic_dirty()


func _overlay_new_id(prefix: String) -> String:
	_overlay_seq += 1
	var seat_part := overlay_local_seat if overlay_local_seat != "" else "x"
	return "%s_%s_%d_%d" % [prefix, seat_part, Time.get_ticks_msec(), _overlay_seq]


func _overlay_norm(pos_screen: Vector2) -> Vector2:
	var ts := _logical_size()
	if ts.x <= 0.0 or ts.y <= 0.0:
		return Vector2.ZERO
	var mp := screen_to_map(pos_screen)
	return Vector2(clampf(mp.x / ts.x, 0.0, 1.0), clampf(mp.y / ts.y, 0.0, 1.0))


func _overlay_screen(nx: float, ny: float) -> Vector2:
	var ts := _logical_size()
	return map_to_screen(Vector2(nx * ts.x, ny * ts.y))


func _overlay_in_map(pos_screen: Vector2) -> bool:
	var ts := _logical_size()
	if ts.x <= 0.0 or ts.y <= 0.0:
		return false
	var mp := screen_to_map(pos_screen)
	return mp.x >= 0.0 and mp.y >= 0.0 and mp.x <= ts.x and mp.y <= ts.y


func _overlay_handle_tool_input(event: InputEvent) -> bool:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP \
				or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			return false
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return true
		if mb.pressed:
			_overlay_start_at(mb.position)
		else:
			_overlay_end_at(mb.position)
		return true
	if event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		_overlay_emit_cursor(mm.position)
		if _overlay_pointer_down:
			_overlay_drag_at(mm.position)
		elif overlay_tool == "erase":
			_overlay_update_erase_hover(mm.position)
		return true
	if event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		_last_touch_at = Time.get_ticks_msec()
		# 双指捏合进行中：交给盘面缩放，不再拦截。
		if _touches.size() >= 2:
			return false
		if st.pressed:
			if not _overlay_pointer_down:
				_overlay_start_at(st.position)
				if _overlay_pointer_down:
					_overlay_touch_index = st.index
					_overlay_touch_pos = st.position
			elif st.index != _overlay_touch_index:
				# 第二根手指按下：放弃当前这一笔，把已按下的首指交给盘面进入捏合缩放。
				var first_index := _overlay_touch_index
				var first_pos := _overlay_touch_pos
				_overlay_abort_pointer()
				if first_index >= 0:
					_touches[first_index] = first_pos
				return false
		elif st.index == _overlay_touch_index:
			_overlay_touch_index = -1
			_overlay_end_at(st.position)
		return true
	if event is InputEventScreenDrag:
		var sd := event as InputEventScreenDrag
		_last_touch_at = Time.get_ticks_msec()
		if _touches.size() >= 2:
			return false
		if _overlay_pointer_down and sd.index == _overlay_touch_index:
			_overlay_drag_at(sd.position)
		return true
	return false


func _overlay_start_at(pos: Vector2) -> void:
	if not overlay_enabled or overlay_tool == "" or not _overlay_in_map(pos):
		return
	_overlay_abort_pointer()
	_overlay_pointer_down = true
	var norm := _overlay_norm(pos)
	match overlay_tool:
		"paint":
			_overlay_stroke_active = true
			_overlay_stroke_id = _overlay_new_id("s")
			_overlay_stroke_suit = maxi(0, overlay_local_suit)
			_overlay_stroke_color = overlay_paint_color
			_overlay_stroke_points = [norm]
			_overlay_dynamic_dirty()
		"mark":
			_overlay_place_marker(norm)
		"erase":
			_overlay_erase_at(pos)


func _overlay_drag_at(pos: Vector2) -> void:
	if not _overlay_pointer_down:
		return
	if overlay_tool == "paint" and _overlay_stroke_active:
		if not _overlay_in_map(pos):
			return
		var norm := _overlay_norm(pos)
		if _overlay_stroke_points.is_empty():
			_overlay_stroke_points.append(norm)
			_overlay_dynamic_dirty()
		elif _overlay_stroke_points.size() < OVERLAY_MAX_POINTS \
				and norm.distance_to(_overlay_stroke_points[-1]) >= 0.00035:
			_overlay_stroke_points.append(norm)
			_overlay_dynamic_dirty()
	elif overlay_tool == "erase":
		_overlay_erase_at(pos)


func _overlay_end_at(_pos: Vector2) -> void:
	if not _overlay_pointer_down:
		return
	_overlay_pointer_down = false
	_overlay_touch_index = -1
	if not _overlay_stroke_active:
		return
	_overlay_stroke_active = false
	var pts: Array = _overlay_stroke_points
	_overlay_stroke_points = []
	var sid := _overlay_stroke_id
	_overlay_stroke_id = ""
	if pts.is_empty() or overlay_items.size() >= OVERLAY_MAX_ITEMS:
		_overlay_dynamic_dirty()
		return
	if pts.size() == 1:
		pts.append(pts[0])
	var flat: Array = []
	for p in pts:
		flat.append(snappedf(p.x, 0.0001))
		flat.append(snappedf(p.y, 0.0001))
	var item := {"id": sid, "kind": "stroke", "seat": overlay_local_seat,
		"suit": _overlay_stroke_suit, "color": _overlay_stroke_color, "points": flat}
	_overlay_upsert_item(item)
	_overlay_dynamic_dirty()
	overlay_action.emit("stroke", {"id": sid, "packed": NetProto.pack_overlay_points(flat),
		"color": _overlay_stroke_color})


func _overlay_place_marker(norm: Vector2) -> void:
	if overlay_items.size() >= OVERLAY_MAX_ITEMS:
		return
	var mid := _overlay_new_id("m")
	var item := {"id": mid, "kind": "marker", "seat": overlay_local_seat,
		"suit": maxi(0, overlay_local_suit), "x": norm.x, "y": norm.y,
		"expires": Time.get_ticks_msec() + OVERLAY_MARKER_TTL_MS}
	_overlay_upsert_item(item)
	overlay_action.emit("marker", {"id": mid, "x": norm.x, "y": norm.y})


func _overlay_erase_at(pos: Vector2) -> void:
	if not _overlay_in_map(pos):
		_overlay_update_erase_hover(pos)
		return
	_overlay_erase_pos = pos
	var ids := _overlay_hit_items(pos)
	if ids.is_empty():
		if _overlay_erase_hover != "":
			_overlay_erase_hover = ""
			_overlay_dynamic_dirty()
		return
	for raw_id in ids:
		_overlay_remove_item(str(raw_id))
	_overlay_erase_hover = ""
	_overlay_dynamic_dirty()
	# 单条 erase 消息最多带 64 个 id（服务端上限），超出拆条发送。
	var idx := 0
	while idx < ids.size():
		var chunk: Array = ids.slice(idx, mini(idx + 64, ids.size()))
		overlay_action.emit("erase", {"ids": chunk})
		idx += 64


func _overlay_update_erase_hover(pos: Vector2) -> void:
	if not _overlay_in_map(pos):
		var was_visible := _overlay_erase_pos.x >= 0.0 or _overlay_erase_hover != ""
		_overlay_erase_pos = Vector2(-1.0, -1.0)
		_overlay_erase_hover = ""
		if was_visible:
			_overlay_dynamic_dirty()
		return
	_overlay_erase_pos = pos
	var hits := _overlay_hit_items(pos)
	var hid := str(hits[0]) if not hits.is_empty() else ""
	_overlay_erase_hover = hid
	_overlay_dynamic_dirty()


## 橡皮擦命中的全部条目：标记按圆心距离、线条按任一段到橡皮圆心的距离，半径可调。
## 先用归一化包围盒排除远离橡皮的整条线，命中候选再内联换算屏幕坐标逐段求距离，
## 画了很多线条时鼠标移动/橡皮悬停不再逐条扫全部线段。
func _overlay_hit_items(pos: Vector2) -> Array:
	var now_ms := Time.get_ticks_msec()
	var lim := _overlay_erase_reach()
	var out: Array = []
	if overlay_items.is_empty():
		return out
	var s := _scale()
	var ts := _logical_size()
	var use_bbox := s > 0.0001 and ts.x > 0.0 and ts.y > 0.0
	var cn := Vector2.ZERO
	var rx := 0.0
	var ry := 0.0
	var kx := 0.0
	var ky := 0.0
	var off := Vector2.ZERO
	if use_bbox:
		cn = _overlay_norm(pos)
		kx = ts.x * s
		ky = ts.y * s
		off = map_to_screen(Vector2.ZERO)
		rx = lim / kx
		ry = lim / ky
	for i in range(overlay_items.size() - 1, -1, -1):
		var item: Dictionary = overlay_items[i]
		var iid := str(item.get("id", ""))
		if str(item.get("kind", "")) == "marker":
			if now_ms >= int(item.get("expires", 0)):
				continue
			var mc := _overlay_screen(float(item.get("x", 0.0)), float(item.get("y", 0.0)))
			if mc.distance_to(pos) <= lim + 12.0:
				out.append(iid)
			continue
		var raw_pts = item.get("points", [])
		if not raw_pts is Array or (raw_pts as Array).size() < 4:
			continue
		var arr: Array = raw_pts
		if not use_bbox:
			var prev0 := _overlay_screen(float(arr[0]), float(arr[1]))
			var hit0 := prev0.distance_to(pos) <= lim
			for j in range(2, arr.size() - 1, 2):
				if hit0:
					break
				var cur0 := _overlay_screen(float(arr[j]), float(arr[j + 1]))
				if _overlay_dist_segment(pos, prev0, cur0) <= lim:
					hit0 = true
					break
				prev0 = cur0
			if hit0:
				out.append(iid)
			continue
		var bb := _overlay_item_bbox(iid, arr)
		var bx0 := bb.position.x
		var by0 := bb.position.y
		var bx1 := bx0 + bb.size.x
		var by1 := by0 + bb.size.y
		if cn.x < bx0 - rx or cn.x > bx1 + rx or cn.y < by0 - ry or cn.y > by1 + ry:
			continue
		var prev := Vector2(float(arr[0]) * kx + off.x, float(arr[1]) * ky + off.y)
		var hit := prev.distance_to(pos) <= lim
		for j in range(2, arr.size() - 1, 2):
			if hit:
				break
			var cur := Vector2(float(arr[j]) * kx + off.x, float(arr[j + 1]) * ky + off.y)
			if _overlay_dist_segment(pos, prev, cur) <= lim:
				hit = true
				break
			prev = cur
		if hit:
			out.append(iid)
	return out


func _overlay_item_bbox(id: String, arr: Array) -> Rect2:
	if _overlay_bbox_cache.has(id):
		return _overlay_bbox_cache[id]
	var minx := 1.0
	var miny := 1.0
	var maxx := 0.0
	var maxy := 0.0
	var j := 0
	while j + 1 < arr.size():
		var px := float(arr[j])
		var py := float(arr[j + 1])
		if px < minx:
			minx = px
		if px > maxx:
			maxx = px
		if py < miny:
			miny = py
		if py > maxy:
			maxy = py
		j += 2
	var bb := Rect2(minx, miny, maxx - minx, maxy - miny)
	_overlay_bbox_cache[id] = bb
	return bb


func _overlay_dist_segment(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var len2 := ab.length_squared()
	if len2 <= 0.000001:
		return p.distance_to(a)
	var t := clampf((p - a).dot(ab) / len2, 0.0, 1.0)
	return p.distance_to(a + ab * t)


func _overlay_suit_color(suit: int, alpha: float, color_idx: int = -1) -> Color:
	if color_idx >= 0 and color_idx < OVERLAY_PALETTE.size():
		var base: Color = OVERLAY_PALETTE[color_idx]
		return Color(base.r, base.g, base.b, 0.95 * alpha)
	return Color(0.84, 0.20, 0.15, 0.95 * alpha) if suit == 1 or suit == 3 \
		else Color(0.12, 0.11, 0.10, 0.95 * alpha)


## 覆盖层子层绘制入口：static 层画已落账的线条/标记；dynamic 层画光标、落笔预览、
## 橡皮圆盘与悬停高亮。光标移动与落笔只触发 dynamic 重画，不再重画地图与算子。
func _draw_overlay_layer(ci: CanvasItem, static_layer: bool, bucket: int = -1) -> void:
	var now := Time.get_ticks_msec()
	if static_layer:
		for raw_item in overlay_items:
			if not raw_item is Dictionary:
				continue
			var item: Dictionary = raw_item
			var id := str(item.get("id", ""))
			if bucket >= 0 and _overlay_bucket_for(id) != bucket:
				continue
			if str(item.get("kind", "")) == "marker":
				if now < int(item.get("expires", 0)):
					_draw_overlay_marker(ci, item, 1.0)
			else:
				_draw_overlay_stroke(ci, item.get("points", []), int(item.get("suit", 0)), 1.0,
					int(item.get("color", -1)))
		return
	if overlay_tool == "erase" and _overlay_erase_pos.x >= 0.0:
		var er := _overlay_erase_reach()
		ci.draw_circle(_overlay_erase_pos, er, Color(0.95, 0.25, 0.20, 0.16))
		ci.draw_arc(_overlay_erase_pos, er, 0.0, TAU, 40,
			Color(0.95, 0.25, 0.20, 0.85), 2.0, true)
	if overlay_tool == "erase" and _overlay_erase_hover != "":
		var hover_item := _overlay_find_item(_overlay_erase_hover)
		if not hover_item.is_empty():
			_draw_overlay_erase_hover(ci, hover_item)
	if _overlay_stroke_active and not _overlay_stroke_points.is_empty():
		_draw_overlay_stroke_points(ci, _overlay_stroke_points, _overlay_stroke_suit, 1.0,
			_overlay_stroke_color)
	for raw_seat in overlay_cursors.keys():
		var cur: Dictionary = overlay_cursors[raw_seat]
		if not bool(cur.get("active", true)) \
				or now - int(cur.get("seen", now)) > OVERLAY_CURSOR_TTL_MS:
			continue
		var cpos := _overlay_screen(float(cur.get("x", 0.0)), float(cur.get("y", 0.0)))
		_draw_overlay_suit_badge(ci, cpos, 12.0, int(cur.get("suit", 0)), 0.96)


func _draw_overlay_stroke(ci: CanvasItem, points_raw, suit: int, alpha: float, color_idx: int = -1) -> void:
	if not points_raw is Array:
		return
	var arr: Array = points_raw
	if arr.size() < 4:
		return
	var pts := PackedVector2Array()
	var i := 0
	while i + 1 < arr.size():
		pts.append(_overlay_screen(float(arr[i]), float(arr[i + 1])))
		i += 2
	_draw_overlay_polyline(ci, pts, suit, alpha, color_idx)


func _draw_overlay_stroke_points(ci: CanvasItem, points: Array, suit: int, alpha: float, color_idx: int = -1) -> void:
	if points.is_empty():
		return
	if points.size() == 1:
		var p := _overlay_screen(points[0].x, points[0].y)
		ci.draw_circle(p, 4.5, Color(0.98, 0.96, 0.90, 0.88 * alpha))
		ci.draw_circle(p, 2.6, _overlay_suit_color(suit, alpha, color_idx))
		return
	# 落笔预览只画一条抽稀后的实线：拖线时每帧都重绘，网页/移动端上
	# 三层抗锯齿折线×256 点会把主线程拖死；松手后静态层再按完整样式补画。
	var pts := PackedVector2Array()
	var step := maxi(1, int(ceil(float(points.size()) / 96.0)))
	var i := 0
	while i < points.size():
		var pt = points[i]
		pts.append(_overlay_screen(pt.x, pt.y))
		i += step
	var last = points[points.size() - 1]
	var last_pt := _overlay_screen(last.x, last.y)
	if pts.is_empty() or pts[pts.size() - 1].distance_to(last_pt) > 0.1:
		pts.append(last_pt)
	ci.draw_polyline(pts, _overlay_suit_color(suit, alpha, color_idx), 3.4, false)


func _draw_overlay_polyline(ci: CanvasItem, pts: PackedVector2Array, suit: int, alpha: float, color_idx: int = -1) -> void:
	if pts.size() < 2:
		return
	var col := _overlay_suit_color(suit, alpha, color_idx)
	# 单击落下的点：两端重合时画成圆点，避免零长度折线什么都不显示。
	if pts.size() == 2 and pts[0].distance_to(pts[1]) < 0.5:
		ci.draw_circle(pts[0], 4.5, Color(0.98, 0.96, 0.90, 0.88 * alpha))
		ci.draw_circle(pts[0], 2.6, col)
		return
	# 已落账笔画改成两层非抗锯齿折线（深色描边 + 本色），静态桶重绘时在
	# 网页端不再生成三层抗锯齿几何；线条多时落笔也不会整桶卡住。
	ci.draw_polyline(pts, Color(0.05, 0.04, 0.03, 0.55 * alpha), 6.2, false)
	ci.draw_polyline(pts, col, 3.4, false)


func _draw_overlay_marker(ci: CanvasItem, item: Dictionary, alpha: float) -> void:
	var c := _overlay_screen(float(item.get("x", 0.0)), float(item.get("y", 0.0)))
	var suit := clampi(int(item.get("suit", 0)), 0, 3)
	ci.draw_circle(c + Vector2(0.0, 2.0), 15.0, Color(0.0, 0.0, 0.0, 0.28 * alpha))
	ci.draw_circle(c, 14.0, Color(0.06, 0.05, 0.04, 0.92 * alpha))
	ci.draw_circle(c, 11.6, Color(0.97, 0.94, 0.86, 0.98 * alpha))
	ci.draw_arc(c, 13.0, 0.0, TAU, 26, Color(0.96, 0.78, 0.30, 0.92 * alpha), 1.8, true)
	var red := suit == 1 or suit == 3
	var col := Color(0.74, 0.12, 0.10, alpha) if red else Color(0.12, 0.10, 0.08, alpha)
	_draw_suit_shape(suit, c, 10.2, col, ci)


func _draw_overlay_suit_badge(ci: CanvasItem, center: Vector2, radius: float, suit: int, alpha: float) -> void:
	if suit < 0 or suit > 3:
		return
	ci.draw_circle(center + Vector2(1.5, 2.5), radius + 2.0, Color(0.0, 0.0, 0.0, 0.35 * alpha))
	ci.draw_circle(center, radius + 1.5, Color(0.06, 0.05, 0.04, 0.92 * alpha))
	ci.draw_circle(center, radius, Color(0.97, 0.94, 0.86, 0.97 * alpha))
	var red := suit == 1 or suit == 3
	var col := Color(0.74, 0.12, 0.10, alpha) if red else Color(0.12, 0.10, 0.08, alpha)
	_draw_suit_shape(suit, center, radius * 0.80, col, ci)


func _draw_overlay_erase_hover(ci: CanvasItem, item: Dictionary) -> void:
	if str(item.get("kind", "")) == "marker":
		var c := _overlay_screen(float(item.get("x", 0.0)), float(item.get("y", 0.0)))
		ci.draw_arc(c, 19.0, 0.0, TAU, 28, Color(0.95, 0.25, 0.20, 0.95), 3.0, true)
		return
	var raw_pts = item.get("points", [])
	if not raw_pts is Array:
		return
	var arr: Array = raw_pts
	if arr.size() < 4:
		return
	var pts := PackedVector2Array()
	var i := 0
	while i + 1 < arr.size():
		pts.append(_overlay_screen(float(arr[i]), float(arr[i + 1])))
		i += 2
	if pts.size() >= 2:
		ci.draw_polyline(pts, Color(0.95, 0.25, 0.20, 0.85), 8.0, true)


func _draw_status_marker(uid: String, tag: String, pos: Vector2, width: float, fade: float = 1.0) -> bool:
	var texture: Texture2D = status_marker_textures.get(state.unit_side(uid), {}).get(tag, null)
	if texture == null:
		return false
	draw_texture_rect(texture, Rect2(pos, Vector2.ONE * width * 0.35), false, Color(1.0, 1.0, 1.0, fade))
	return true


## 缺作品贴图时的兜底：黑底白字 DG 角标（不靠红色遮罩，色弱也能读出）。
func _draw_dg_fallback_badge(pos: Vector2, width: float, fade: float) -> void:
	var box_w := maxf(12.0, width * 0.38)
	var box_h := maxf(9.0, width * 0.24)
	var box := Rect2(pos, Vector2(box_w, box_h))
	draw_rect(box, Color(0.05, 0.06, 0.07, 0.94 * fade), true)
	draw_rect(box, Color(0.95, 0.78, 0.38, fade), false, maxf(1.0, width * 0.025))
	var fs := maxi(7, int(round(width * 0.18)))
	draw_string(ThemeDB.fallback_font,
		Vector2(box.position.x + maxf(1.5, width * 0.045), box.position.y + box_h * 0.78),
		"DG", HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(1.0, 0.96, 0.82, fade))


## 地图左下角印刷的回合记录轨：当前回合格描琥珀框，双方回合标记按活动方翻面，
## 每格把当前剧本的援军到场数摆在印刷的「Reinforcements」图标位置。
func _draw_turn_track() -> void:
	if turn_track.is_empty() or state == null:
		return
	var s := _scale()
	if s <= 0.0001:
		return
	if turn_track.has("cards"):
		for card in turn_track["cards"]:
			if int(card["turn"]) == state.turn:
				var area := PrintedTracks.box(card["rect"])
				var screen := Rect2(map_to_screen(area.position), area.size * s)
				if screen.intersects(Rect2(Vector2.ZERO, size)):
					draw_rect(screen.grow(-1.0), Color(1.0, 0.82, 0.25, 0.95), false, 2.4)
					_draw_turn_face(screen, s)
				break
		return
	var x0 := float(turn_track.get("x", 12.0))
	var y0 := float(turn_track.get("y", 3299.0))
	var cw := float(turn_track.get("cell_w", 173.2))
	var chh := float(turn_track.get("cell_h", 282.0))
	var turns := int(turn_track.get("turns", 14))
	var cols := maxi(1, int(turn_track.get("cols", turns)))
	var rows := maxi(1, int(turn_track.get("rows", 1)))
	var sx := maxf(1.0, float(turn_track.get("step_x", cw)))
	var sy := maxf(1.0, float(turn_track.get("step_y", chh)))
	var show_band := bool(turn_track.get("reinf_band", true))
	var origin := map_to_screen(Vector2(x0, y0))
	var cell_size := Vector2(cw, chh) * s
	var strip_w := cw + sx * float(cols - 1)
	var strip_h := chh + sy * float(rows - 1)
	var strip := Rect2(origin, Vector2(strip_w, strip_h) * s)
	if not strip.intersects(Rect2(Vector2.ZERO, size).grow(40.0)):
		return
	var parch := Color(1.0, 0.973, 0.741)
	var sides: Array = state.profile.side_ids() if state != null and state.profile != null else []
	for i in turns:
		var col := i % cols
		var row := int(i / cols)
		var cell := Rect2(origin + Vector2(sx * col, sy * row) * s, cell_size)
		# 罗斯托夫轨上印着战役级援军图标，要盖掉换成当前剧本的到场算子；
		# INS 的格子里是日期和天气，没有援军图标，不能盖。
		if show_band:
			var band := Rect2(cell.position + Vector2(6.0, chh * 0.50) * s,
				Vector2(cw - 12.0, chh * 0.46) * s)
			draw_rect(band, parch)
			_draw_track_units(band, i + 1, s, sides)
		if i + 1 == state.turn:
			draw_rect(cell.grow(-1.0), Color(1.0, 0.82, 0.25, 0.95), false, 2.4)
	var idx := clampi(state.turn - 1, 0, turns - 1)
	var mrow := int(idx / cols)
	var mcol := idx % cols
	var mcell := Rect2(origin + Vector2(sx * mcol, sy * mrow) * s, cell_size)
	_draw_turn_face(mcell, s)


func _draw_turn_face(mcell: Rect2, s: float) -> void:
	var tex: Texture2D = turn_marker_textures.get(state.active_side, null)
	if tex != null:
		var mw := float(turn_track.get("marker_size", 38.0)) * s
		var mdx := float(turn_track.get("marker_dx", 0.0)) * s
		var mdy := float(turn_track.get("marker_dy", 0.0)) * s
		var mpos := Vector2(mcell.end.x - mw - 4.0 * s + mdx, mcell.end.y - mw - 4.0 * s + mdy)
		draw_circle(mpos + Vector2(mw * 0.5 + 1.5 * s, mw * 0.5 + 2.0 * s), mw * 0.44,
			Color(0.0, 0.0, 0.0, 0.22))
		draw_texture_rect(tex, Rect2(mpos, Vector2(mw, mw)), false)


## 回合格里的援军算子：每方一行、每行最多 4 枚，缩略也认得出兵种与数值。
func _draw_track_units(band: Rect2, turn_no: int, s: float, sides: Array) -> void:
	var info: Dictionary = track_reinf.get(turn_no, {})
	if info.is_empty():
		return
	var row_h := band.size.y * 0.5
	for idx in sides.size():
		var side := str(sides[idx])
		var ids: Array = info.get(side + "_units", [])
		if ids.is_empty():
			continue
		var top := band.position.y + (0.0 if idx == 0 else row_h)
		var n := mini(ids.size(), 4)
		var uw := minf(row_h - 1.5 * s, (band.size.x - 4.0 * s) / 4.0)
		for k in n:
			var rect := Rect2(
				Vector2(band.position.x + 2.0 * s + float(k) * (uw + 1.0 * s), top + 0.75 * s),
				Vector2(uw, uw))
			var tex := _unit_texture(str(ids[k]))
			if tex != null:
				draw_texture_rect(tex, rect, false)
			else:
				draw_rect(rect, Color(0.32, 0.30, 0.24))
			if show_vp and rect.size.x >= 12:
				VictoryBadge.paint(self, rect, int(victory_marks.get(ids[k], 0)), 1.0, true)
		if ids.size() > 4:
			# 还有没画下的：贴一条窄琥珀边，点开就是整列。
			draw_rect(Rect2(Vector2(band.end.x - 2.0 * s, top + 0.75 * s),
				Vector2(2.0 * s, row_h - 1.5 * s)), Color(0.95, 0.72, 0.28, 0.95))


## 3.3：待入场的组挂在对应入场区的地图外侧，标 区号 / 数量。
## 这是给对面看的提示，用屏幕尺寸而不是地图像素，缩到最小也读得出来。
func _draw_held_reinf(map_scale: float, view_rect: Rect2) -> void:
	if held_reinf.is_empty():
		return
	var s := clampf(0.55 + map_scale * 1.6, 0.75, 1.2)
	var ts := _logical_size()
	var origin := map_to_screen(Vector2.ZERO)
	var map_rect := Rect2(origin, ts * map_scale)
	var chip_w := 74.0 * s
	var chip_h := 17.0 * s
	var gap := 8.0 * s
	# 同一外缘可能堆好几组，按数量往下排，避免叠在一起。
	var slots := {}
	for m in held_reinf:
		var hx := str(m.get("hex", ""))
		var h: Dictionary = state.hexes.get(hx, {})
		if h.is_empty():
			continue
		var c := map_to_screen(Vector2(float(h["cx"]), float(h["cy"])))
		var d_l := c.x - map_rect.position.x
		var d_r := map_rect.end.x - c.x
		var d_t := c.y - map_rect.position.y
		var d_b := map_rect.end.y - c.y
		var least: float = minf(minf(d_l, d_r), minf(d_t, d_b))
		var dir := Vector2.ZERO
		if least == d_l:
			dir = Vector2(-1.0, 0.0)
		elif least == d_r:
			dir = Vector2(1.0, 0.0)
		elif least == d_t:
			dir = Vector2(0.0, -1.0)
		else:
			dir = Vector2(0.0, 1.0)
		var pos := _reinf_chip_at(c, dir, chip_w, chip_h, gap)
		# 顶栏与底部工具条会压住徽标：挂上去/挂下去要看得到，才反过来挂。
		var safe := Rect2(Vector2(4.0, 44.0),
			Vector2(maxf(8.0, size.x - 8.0), maxf(8.0, size.y - 44.0 - 38.0)))
		if not safe.encloses(Rect2(pos, Vector2(chip_w, chip_h))):
			pos = _reinf_chip_at(c, -dir, chip_w, chip_h, gap)
			pos.x = clampf(pos.x, safe.position.x,
				maxf(safe.position.x, safe.end.x - chip_w))
			pos.y = clampf(pos.y, safe.position.y,
				maxf(safe.position.y, safe.end.y - chip_h))
		var key := "%d,%d" % [int(pos.x / maxf(chip_h, 1.0)), int(pos.y / maxf(chip_h, 1.0))]
		var k := int(slots.get(key, 0))
		slots[key] = k + 1
		pos.y += float(k) * (chip_h + 2.0)
		var rect := Rect2(pos, Vector2(chip_w, chip_h))
		if not view_rect.intersects(rect):
			continue
		_draw_reinf_chip(rect, "%s 区·%d" % [str(m.get("area", "")), int(m.get("count", 0))],
			Color(0.56, 0.58, 0.49), s)


func _reinf_chip_at(c: Vector2, dir: Vector2, w: float, h: float, gap: float) -> Vector2:
	if dir.x < 0.0:
		return Vector2(c.x - w - gap, c.y - h * 0.5)
	if dir.x > 0.0:
		return Vector2(c.x + gap, c.y - h * 0.5)
	if dir.y < 0.0:
		return Vector2(c.x - w * 0.5, c.y - h - gap)
	return Vector2(c.x - w * 0.5, c.y + gap)


func _draw_reinf_chip(rect: Rect2, text: String, side_col: Color, s: float) -> void:
	draw_rect(rect, Color(0.12, 0.10, 0.075, 0.88))
	draw_rect(rect, Color(0.42, 0.35, 0.20, 0.90), false, maxf(1.0, 1.4 * s))
	draw_rect(Rect2(rect.position, Vector2(maxf(2.0, 4.0 * s), rect.size.y)),
		Color(side_col.r, side_col.g, side_col.b, 0.95))
	var fs := int(round(19.0 * s))
	if fs >= 7:
		draw_string(ThemeDB.fallback_font, rect.position + Vector2(10.0 * s, rect.size.y * 0.72),
			text, HORIZONTAL_ALIGNMENT_LEFT, rect.size.x - 12.0 * s, fs,
			Color(0.97, 0.93, 0.83))



