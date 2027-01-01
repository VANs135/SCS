extends Control

## Front end: SCS launcher. Owns the main menu, mode choice, work pick, scenario
## pick and settings, then hands one launch context to the board shell
## (main.tscn) and waits for it to come back with Esc.

const MENU_BG_MAP := "res://assets/map/rostov.png"
const GAME_SCENE := preload("res://main.tscn")
## 背景音乐走 autoload 起的唯一实例；静态入口调用，不依赖 class_name 全局缓存。
const BgmPlayerScript = preload("res://scripts/ui/bgm_player.gd")
const NetArchiveScript = preload("res://scripts/net/net_archive.gd")
var archive := preload("res://scripts/ai/staff_archive.gd").new()
var net_archive = NetArchiveScript.new()
## 内置默认大厅信息（与本机 lobby_info.json 同格式；换正式服务器时替换此文件）。
const DEFAULT_LOBBY_INFO_PATH := "res://data/net/default_lobby.json"
## 跨境链路对 443 的 SYN 丢包可达一半，且会成片断流：单次只等 12 秒
## （足够覆盖 Windows 两轮 SYN 重传），失败就退避重来，一路重到链路恢复为止。
## 30 次 × 12 秒约六分钟，用户点“断开”可随时停。
## 每条入口连打几次再换下一条：12 秒 × 3 = 36 秒还没通，就说明这条路当下不通，
## 换备用入口比在同一地址上空打更划算。
const LOBBY_ENTRY_ATTEMPTS_PER_ENTRY := 3
const LOBBY_CONNECT_TIMEOUT_MS := 12000
const LOBBY_CONNECT_MAX_ATTEMPTS := 30
const LOBBY_RETRY_GAP_MS := 700
## 退避上限：越试越慢，避免断流期把次数烧光。
const LOBBY_RETRY_GAP_MAX_MS := 3000
## 已经进过大厅（拿到 hello）之后掉线，不算“首连失败”：重连要走独立的配额，
## 10 分钟左右一直重连，退避封顶 3 秒。上游隧道重启换域名时靠这段窗口撑过去。
const LOBBY_RECONNECT_MAX_ATTEMPTS := 200
## 公开房列表每页条数；大厅页每隔几秒自动刷新一次公开房（输入框聚焦或有请求在途时跳过）。
const LOBBY_ROOM_PAGE_SIZE := 4
const LOBBY_AUTO_LIST_MS := 4000
## 桌面私房“复制邀请”把房号和一次性邀请凭证打包成一条可粘贴邀请串，
## 对方把整串粘到房号栏（或邀请栏）即可加入，不用再分别讨要房号和邀请码。
const LOBBY_INVITE_PREFIX := "SCS-LOBBY:"
## 本机玩家称呼落盘位置：大厅与席位里显示，桌面端也能改。
const LOBBY_PROFILE_PATH := "user://scs_lobby_profile.json"
const LOBBY_PLAYER_DEFAULT := "指挥官"
## headless 下 class_name 缓存不一定已经刷新，房间类和盘面脚本一样走 preload。
const LobbyRoomData = preload("res://scripts/net/lobby.gd")
const DirectMatchScript = preload("res://scripts/net/direct_match.gd")
const LobbyClientScript = preload("res://scripts/net/lobby_client.gd")
const WebLobbyClientScript = preload("res://scripts/net/web_lobby_client.gd")
const LobbyServiceScript = preload("res://scripts/net/lobby_service.gd")
const ContentManifest = preload("res://scripts/net/content_manifest.gd")
const NetCaps = preload("res://scripts/net/net_caps.gd")
## 菜单图标：字体缺字形会落到 emoji 字体、位置不可控，统一改成矢量画。
const MenuIconScript = preload("res://scripts/ui/menu_icon.gd")
const SuitBadgeScript = preload("res://scripts/ui/suit_badge.gd")
const AiDifficultyScript = preload("res://scripts/ai/ai_difficulty.gd")
const GuideWindowScript = preload("res://scripts/ui/guide_window.gd")
const OrientationGuardScript = preload("res://scripts/ui/orientation_guard.gd")

## 首页背景与作品卡封面只做屏幕尺寸的压暗底图，不按原图 5610×3630 整张上传：
## 原图会超过部分安卓 GPU 的 4096 纹理上限，也白占几十 MB 显存。
const COVER_MAX_BG := 1400
const COVER_MAX_CARD := 900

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
## 剧本页的行视图：sid -> {card, accent, id}。点选只改这些控件和右/下两块，
## 不重建整页，避免列表先跳回顶端再恢复。
var scenario_rows: Dictionary = {}
var scenario_brief_host: Control
var scenario_footer_host: Control
## 剧本页列表的滚动位置。进入本页或换作品时整页重建，重建后要回到原来的位置；
## 点选剧本不再重建列表（见 _on_scenario_pick）。
var scenario_scroll := 0.0
## 列表拖动滚动：ScrollContainer 默认只能拖滚动条/滚轮，网页和安卓触屏上不能
## 按住内容直接上下滑。这里接管作品/剧本列表区域里的左键（触摸模拟鼠标）拖动；
## 没超过阈值的轻点仍把按下事件转回原卡片，保持 _hit 的点击语义。
var _drag_scroll: ScrollContainer = null
var _drag_press_pos := Vector2.ZERO
var _drag_last_pos := Vector2.ZERO
var _drag_target: Control = null
var _drag_moved := false
const DRAG_SCROLL_DEADZONE := 6.0
## PVE：玩家执的一方，AI 自动执另一方。
var player_side := "soviet"
## PVE 难度档位。默认老兵；只在开局前选择，盘面内不提供切换。
var ai_difficulty := "veteran"
var model_opponent := false
## 联机大厅：当前所在房间、是否从房间进入剧本流程。房主在房间内选择作品、
## 剧本与阵营，建房页只收房名。
var room = null   # LobbyRoomData 实例，当前所在房间
var mode_from_room := false
## 联机固定席位：只有远端真人补位时才写；同机 PVP/SOLO 保持空值跟随行动方。
var fixed_local_side := ""
var room_name_input := "对战房间"
## 好友直连：房主/客机门面都留在菜单进程里，进入盘面前的连接、邀请和重连
## 状态在这里展示；盘面适配由 app.gd 下一层接。
var net_host = null
## 当前中继房是否由联机存档恢复，以及对应的存档/席位签名；用于重试复用与区分新开局。
var net_host_archive_sig := ""
var net_guest = null
var net_host_resume = null
var net_invite := ""
## 邀请里的地址：朋友必须能访问到它。默认取本机非回环 IPv4，房主可改成
## 路由器端口映射后的公网地址或局域网地址。
var net_lan_host := "127.0.0.1"
## 0 表示让系统挑空闲端口；默认 7777 与方案一致，被占用时玩家可改。
var net_direct_port := 7777
var net_status := ""
var net_address := ""
var net_guest_input := ""
var net_status_label: Label
var net_invite_edit: TextEdit
## 直连页上一次渲染时的"能否进盘面"状态；变了才重建页面。
var _direct_gate_shown := ""

## M3 服务器大厅：客户端只连一个大厅，房间与对局凭证由服务端分号。
## 连接成功后，房间列表、等待室和“我的对局”都从同一个 LobbyClient 取回。
var lobby_client = null
var lobby_default_server: Dictionary = {}
## 备用入口（default_lobby.json 的 fallbacks）：主入口连不上时按顺序轮换，
## 主入口走 Cloudflare 隧道、备用走固定 IP 直连，两条路径互不依赖。
var lobby_default_fallbacks: Array = []
var lobby_connect_ms := 0
var lobby_connect_auto_retry := false
var lobby_connect_attempt := 0
## 退避重试的落地时刻：此刻到点才真正发起下一次连接，避免连打空枪。
var lobby_retry_at_ms := 0
var lobby_server_host := "127.0.0.1"
var lobby_server_port := "7799"
var lobby_server_cert := ""
var lobby_server_cn := "SCS Lobby"
var lobby_server_status := ""
var lobby_rtt_ms := -1
var lobby_ping_ms := 0
var lobby_servers: Array = []
var lobby_server_welcomed := false
## 进过大厅后掉线：置真后走重连配额（不影响首连的 30 次），连上即自动回原席。
var lobby_reconnect_wanted := false
var lobby_reconnect_attempt := 0
var lobby_rooms: Array = []
var lobby_rooms_page := 0
var lobby_list_ms := 0
var _lobby_rooms_sig := ""
var lobby_room_data: Dictionary = {}
var lobby_token := ""
var lobby_rejoin_pending := false
var lobby_match_seat := ""
var lobby_code_input := ""
var lobby_invite_input := ""
var lobby_create_work := ""
var lobby_create_scenario := ""
var lobby_create_side := "soviet"
var lobby_create_name := ""
var lobby_create_public := false
## 网页大厅：玩家ID（大厅/席位里显示的名字）与建房密码（可选）。
var lobby_player_id := LOBBY_PLAYER_DEFAULT
var lobby_create_password := ""
var lobby_req := {}
var lobby_pending_action := ""
var lobby_pending_req := ""
var lobby_update_intent := ""
## 连续改作品/剧本/阵营/模式时，后一次请求可能带着旧 rev 被大厅拒绝（REV_MISMATCH）。
## 这里按 reqId 记下用户这次更改的意图，刷新房间后按新 rev 自动重试，不让选择被弹回。
var lobby_update_intents := {}
var lobby_update_retry: Array = []
var lobby_update_retry_n := 0
var lobby_side_reply_accept := false
var lobby_ready_on := false
var lobby_ready_wanted := false
var lobby_room_poll_ms := 0
var lobby_online_ms := 0
var lobby_last_match := {}
var lobby_match_requested := false
var lobby_start_error := ""
var lobby_host_invite := ""
var lobby_matches: Array = []
## 网页房主开局请求在途标记：防止重复点击/重试重复建中继房。
var lobby_start_inflight := false
## 等待室当前房间快照签名：轮询结果没变化时不再整页重建。
var _lobby_room_sig := ""

var _works: Array = []
## key = "path|max_dim" -> {path, orig_path, max_dim, targets}；完成后缩到 max_dim 再缓存。
var _loading_covers := {}
var _cover_cache := {}
## 存档扫描缓存：文件集合与「修改时间+大小」没变就复用，主菜单只要份数，不必每次重读整份存档。
var _saves_cache: Array = []
var _saves_key := ""
var _bg: TextureRect
var _dim: ColorRect
var page_root: Control
var guide_window


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	AppSettings.load_settings()
	AppSettings.apply(get_window())
	# 音乐在 autoload 里已经起播，等本机设置读回来后再对齐一次音量。
	BgmPlayerScript.menu()
	BgmPlayerScript.volume_refresh()
	_works = WorkCatalog.entries()
	ai_difficulty = AiDifficultyScript.normalize(ai_difficulty)
	if not _is_web():
		net_lan_host = _default_lan_host()
	_lobby_load_default_server()
	if _is_web():
		# 网页版大厅由本站中继提供：不走内置的 Godot 大厅服务器，地址取当前页面域名。
		var origin := _relay_origin()
		var host := origin.replace("https://", "").replace("http://", "").trim_suffix("/")
		if host == "":
			host = "本站中继"
		lobby_default_server = {"name": "SCS 网页大厅", "host": host, "port": 443,
			"cert": "", "cn": host}
		lobby_default_fallbacks = []
		_lobby_apply_server(lobby_default_server)
		# 网页大厅以公开房为主：建房默认勾选公开房，便于在大厅列表被看到。
		lobby_create_public = true
	_lobby_load_matches()
	_lobby_load_servers()
	_lobby_load_profile()

	_bg = TextureRect.new()
	_request_cover(_bg, MENU_BG_MAP, COVER_MAX_BG)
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
	var guard = OrientationGuardScript.new()
	guard.name = "OrientationGuard"
	add_child(guard)
	set_process(true)
	if _is_web():
		_begin_web_host_resume()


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


func _line_edit(parent: Control, pos: Vector2, sz: Vector2, text_value: String,
		placeholder: String = "") -> LineEdit:
	var e := LineEdit.new()
	e.text = text_value
	e.placeholder_text = placeholder
	e.custom_minimum_size = sz
	e.add_theme_font_size_override("font_size", 9)
	e.add_theme_color_override("font_color", C_TEXT)
	e.add_theme_color_override("font_placeholder_color", C_DIM)
	e.add_theme_stylebox_override("normal", _style(C_INSET, C_LINE, 5))
	e.add_theme_stylebox_override("focus", _style(C_INSET, C_AMBER, 5))
	_add(parent, e, pos, sz)
	return e


## 下拉选项框统一入口：关掉 OptionButton 默认的"按最长条目自适应宽度"。
## 开着这个开关，条目文字长短一变（换作品后剧本名变长变短），控件就被撑宽收窄，
## 同一个面板里的三个下拉会跟着左右挪——看上去就是选项卡在跳。
## 这里把宽度钉死，超长文字靠 clip_text 裁掉，另配 tooltip 看全名。
func _option(parent: Control, pos: Vector2, sz: Vector2, node_name: String = "",
		tip: String = "", font_size: float = 8.0) -> OptionButton:
	var o := OptionButton.new()
	if node_name != "":
		o.name = node_name
	o.fit_to_longest_item = false
	o.clip_text = true
	o.custom_minimum_size = sz
	if tip != "":
		o.tooltip_text = tip
	o.add_theme_font_size_override("font_size", font_size)
	_add(parent, o, pos, sz)
	o.size = sz
	return o


func _text_edit(parent: Control, pos: Vector2, sz: Vector2, text_value: String,
		placeholder: String = "") -> TextEdit:
	var e := TextEdit.new()
	e.text = text_value
	e.placeholder_text = placeholder
	e.custom_minimum_size = sz
	e.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	e.add_theme_font_size_override("font_size", 8)
	e.add_theme_color_override("font_color", C_TEXT)
	e.add_theme_color_override("font_placeholder_color", C_DIM)
	e.add_theme_stylebox_override("normal", _style(C_INSET, C_LINE, 5))
	e.add_theme_stylebox_override("focus", _style(C_INSET, C_AMBER, 5))
	_add(parent, e, pos, sz)
	return e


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


## 预生成的降采样封面：assets/map/covers/<作品>_<max_dim>.png。
## 不能先 load 原图再在运行时缩：安卓/网页 GPU 纹理上限 4096，超过上限的图
## 在 Texture2D 创建阶段就失败，get_image() 回读到的会是花屏/色带。
func _cover_asset_path(path: String, max_dim: int) -> String:
	if max_dim <= 0:
		return ""
	var base := path.get_file().get_basename()
	var cand := "res://assets/map/covers/%s_%d.png" % [base, max_dim]
	if ResourceLoader.exists(cand):
		return cand
	return ""


## 封面图由资源加载线程解码。优先直接读预生成封面；缺失时才回退原图并运行时降采样。
func _request_cover(target: TextureRect, path: String, max_dim: int = 0) -> void:
	var key := "%s|%d" % [path, max_dim]
	if _cover_cache.has(key):
		target.texture = _cover_cache[key]
		return
	if _loading_covers.has(key):
		(_loading_covers[key]["targets"] as Array).append(target)
		return
	var load_path := _cover_asset_path(path, max_dim)
	var load_max := 0
	if load_path == "":
		load_path = path
		load_max = max_dim
	if ResourceLoader.load_threaded_request(load_path, "Texture2D") == OK:
		_loading_covers[key] = {"path": load_path, "orig_path": path, "max_dim": load_max, "targets": [target]}
		set_process(true)


func _downscale_cover(tex: Texture2D, key: String, max_dim: int) -> Texture2D:
	if _cover_cache.has(key):
		return _cover_cache[key]
	if max_dim <= 0 or tex == null:
		return tex
	var longest := maxi(tex.get_width(), tex.get_height())
	if longest <= max_dim:
		return tex
	var src: Image = tex.get_image()
	if src == null:
		return tex
	# get_image() 可能返回纹理内部共享的 Image；必须先复制再 resize，否则会污染原图，
	# 同一张图第二次请求时按原尺寸算比例、却作用在已缩小的图上（如 900 变 224）。
	var img: Image = src.duplicate()
	var ratio := float(max_dim) / float(longest)
	img.resize(maxi(1, int(img.get_width() * ratio)), maxi(1, int(img.get_height() * ratio)),
		Image.INTERPOLATE_LANCZOS)
	return ImageTexture.create_from_image(img)


func _process(_delta: float) -> void:
	# 盘面已经接管 HostSeat/GuestSeat 的 poll；菜单层不能再抢消息。
	if get_node_or_null("Main") != null:
		set_process(false)
		return
	if net_host_resume != null:
		if net_host_resume.status == "ready":
			var resumer = net_host_resume
			net_host_resume = null
			_finish_web_host_resume(resumer.host_doc)
		elif net_host_resume.status == "error":
			var resumer_err = net_host_resume
			net_host_resume = null
			_fail_web_host_resume(resumer_err)
	if net_host != null:
		net_host.poll()
	if net_guest != null:
		net_guest.poll()
	# 退避到点：上一轮连接没成，这里补发下一次尝试。等待间隙 lobby_client 为空，
	# 所以不能只靠下面的 _lobby_poll 驱动，否则重试永远等不到执行者。
	if lobby_client == null and lobby_retry_at_ms > 0 \
			and Time.get_ticks_msec() >= lobby_retry_at_ms:
		lobby_retry_at_ms = 0
		_lobby_open_connection()
	if lobby_client != null:
		_lobby_poll()
	if net_guest != null and net_guest.status == "ready" and page == "net_wait" \
			and get_node_or_null("Main") == null:
		_start_net_game()
		return
	if page == "net_direct":
		# 直连页的"进入联机盘面"按钮是按 render 时的席位状态画的：房主先建房时对手
		# 还没来，按钮就是灰的"等待对手连接"，对手连上后如果只改状态文字、不重建，
		# 房主会一直以为不能点（客机那边有自动进入，房主没有，于是"房主进不去"）。
		# 这里只在状态真的变了时重建一次，避免每帧重建整页。
		if _direct_gate_state() != _direct_gate_shown:
			_direct_gate_shown = _direct_gate_state()
			call_deferred("_render")
			return
		# 纯客机进程入席完成后直接进盘面，跟大厅等待室的行为一致：
		# 房主那边一定是先点进去（他是裁判），客机不用再点一次。
		if net_host == null and net_guest != null and net_guest.status == "ready" \
				and get_node_or_null("Main") == null:
			_start_net_game()
			return
	if page == "net_direct" and is_instance_valid(net_status_label):
		net_status_label.text = _net_status_text()
	if (page == "lobby" or page == "net_server") and is_instance_valid(net_status_label):
		net_status_label.text = lobby_server_status
	if page == "net_wait" and is_instance_valid(net_status_label):
		net_status_label.text = _lobby_wait_text()
	for key in _loading_covers.keys():
		var entry: Dictionary = _loading_covers[key]
		var path := str(entry.get("path", ""))
		if ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			continue
		var texture := ResourceLoader.load_threaded_get(path) as Texture2D
		texture = _downscale_cover(texture, str(key), int(entry.get("max_dim", 0)))
		if texture != null:
			_cover_cache[str(key)] = texture
		for target in entry.get("targets", []):
			if is_instance_valid(target):
				target.texture = texture
		_loading_covers.erase(key)
	set_process(not _loading_covers.is_empty() or net_host != null or net_guest != null \
		or net_host_resume != null or lobby_client != null or lobby_retry_at_ms > 0)


func _goto(next: String) -> void:
	page = next
	if next == "lobby":
		# 进入统一联机大厅：内置官方服务器自动填写并自动连接。
		# 已有自定义服务器的活动连接（测试/兼容路径）不被官方默认覆盖。
		var active: bool = lobby_client != null \
			and (lobby_client.opened or lobby_connect_ms > 0) \
			or lobby_retry_at_ms > 0
		var keep_custom := false
		if active:
			keep_custom = not _lobby_is_builtin_entry(lobby_server_host, int(lobby_server_port))
		if not keep_custom:
			_lobby_connect_default(false)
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


## 网页版（Godot Web 导出）：浏览器没有 TCPServer，也没有自签证书直连；
## 好友联机改走站点的 /relay/* HTTP 中继，房主浏览器裁定，见 relay_client.gd。
func _is_web() -> bool:
	return OS.has_feature("web")


## 网页版中继地址取当前页面同源 origin；桌面端返回空串（需显式传入）。
func _relay_origin() -> String:
	if not _is_web():
		return ""
	var v = JavaScriptBridge.eval("location.origin", true)
	if v is String and str(v).strip_edges() != "":
		return str(v).strip_edges().trim_suffix("/")
	return ""


## 直连邀请默认填本机可被朋友访问的地址。回环地址只适合本机自测；真正
## 两台电脑联机时，房主要么填局域网 IPv4，要么填路由器映射后的公网地址。
## Windows 上 IP.get_local_addresses() 会带出 WSL/Hyper-V/Docker 的虚拟网卡
## （典型是 172.16–172.31 与 vEthernet 的 192.168），那些地址朋友连不到，
## 所以这里排掉 172.16–31，并按"家用网段优先"排序。
func _lan_candidates() -> Array:
	var list: Array = []
	for entry in _lan_entries():
		list.append(str((entry as Dictionary).get("addr", "")))
	return list


## 带网卡名的地址清单。Radmin VPN 这类虚拟局域网排最前：两人都在同一虚拟
## 局域网里时，走隧道比跨境直连稳得多，而这台机器的 Radmin 网段是 26.x，
## 排在普通网段后面房主根本翻不到。
func _lan_entries() -> Array:
	var radmin: Array = []
	var home: Array = []
	var other: Array = []
	var seen := {}
	var raw_ifaces: Array = IP.get_local_interfaces()
	for raw in raw_ifaces:
		if not raw is Dictionary:
			continue
		var iface_name := str((raw as Dictionary).get("name", "")).strip_edges()
		var addrs: Array = (raw as Dictionary).get("addresses", [])
		for a in addrs:
			var addr := str(a).strip_edges()
			if addr == "" or addr.contains(":") or addr.begins_with("127.") \
					or addr == "0.0.0.0" or addr.begins_with("169.254."):
				continue
			if addr.begins_with("172."):
				var parts := addr.split(".")
				if parts.size() == 4:
					var second := int(parts[1])
					if second >= 16 and second <= 31:
						continue
			if seen.has(addr):
				continue
			seen[addr] = true
			var entry := {"addr": addr, "iface": iface_name}
			var lower := iface_name.to_lower()
			if lower.contains("radmin") or lower.contains("zerotier") \
					or lower.contains("tailscale") or lower.contains("hamachi"):
				radmin.append(entry)
			elif addr.begins_with("192.168.") or addr.begins_with("10."):
				home.append(entry)
			else:
				other.append(entry)
	if radmin.is_empty() and home.is_empty() and other.is_empty():
		# 老接口兜底：拿不到网卡名时至少还能给出地址。
		for raw in IP.get_local_addresses():
			var addr := str(raw).strip_edges()
			if addr == "" or addr.contains(":") or addr.begins_with("127.") \
					or addr == "0.0.0.0" or addr.begins_with("169.254."):
				continue
			var entry := {"addr": addr, "iface": ""}
			if addr.begins_with("192.168.") or addr.begins_with("10."):
				home.append(entry)
			else:
				other.append(entry)
	return radmin + home + other


func _lan_entry_for(addr: String) -> Dictionary:
	for entry in _lan_entries():
		if str((entry as Dictionary).get("addr", "")) == addr:
			return entry
	return {}


## 直连页地址栏上方的提示：把当前选中地址属于哪张网卡写清楚，
## 房主才知道自己发出去的是局域网地址、Radmin 隧道地址还是公网地址。
func _lan_host_hint() -> String:
	var entry := _lan_entry_for(net_lan_host.strip_edges())
	if entry.is_empty():
		return "朋友访问地址（局域网 IP / 公网地址 / 虚拟局域网地址）"
	var iface := str(entry.get("iface", ""))
	if iface == "":
		return "朋友访问地址（局域网 IP / 公网地址 / 虚拟局域网地址）"
	return "朋友访问地址 · 当前网卡 %s" % iface


func _default_lan_host() -> String:
	var list := _lan_candidates()
	if not list.is_empty():
		return str(list[0])
	return "127.0.0.1"


## 多网卡机器（有线+无线+虚拟网卡）从 IP 列表猜不准哪张卡在通，就直接让房主## 挨个切：换地址时若已建房，顺手按新地址重发邀请，不用再点一次"换发"。
func _cycle_lan_host() -> void:
	var list := _lan_entries()
	if list.is_empty():
		return
	var cur := net_lan_host.strip_edges()
	var at := -1
	for i in list.size():
		if str((list[i] as Dictionary).get("addr", "")) == cur:
			at = i
			break
	var nxt_entry: Dictionary = list[(at + 1) % list.size()] if at >= 0 else list[0]
	var nxt := str(nxt_entry.get("addr", ""))
	var iface := str(nxt_entry.get("iface", ""))
	net_lan_host = nxt
	if net_host != null:
		net_invite = net_host.invite_text("b", nxt)
		if iface != "":
			net_status = "已切换到 %s（%s），邀请按新地址重发" % [nxt, iface]
		else:
			net_status = "已切换到 %s，邀请按新地址重发" % nxt
	_render()


## 直连页"能不能进盘面"的当前判定，只用来判断是否需要重建页面。
## 房主看对手席位是否在线；客机看自己是否入席完成。
func _direct_gate_state() -> String:
	if net_host != null:
		var online: bool = net_host.host != null and net_host.host.is_seat_online("b")
		return "host:1" if online else "host:0"
	if net_guest != null:
		return "guest:" + str(net_guest.status)
	return "idle"


func _has_work() -> bool:
	return not _work_by_id(work_id).is_empty()


func can_start() -> bool:
	return work_id != "" and scenario_id != "" and _has_work()


func _input(event: InputEvent) -> void:
	if get_node_or_null("Main") != null:
		return
	if page != "works" and page != "scenarios":
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		var mb := event as InputEventMouseButton
		if mb.pressed:
			if _drag_scroll != null:
				return
			var scroll := _scroll_at(mb.position)
			if scroll == null:
				return
			var target := _stop_control_at(scroll, mb.position)
			# 原生按钮/输入框留给引擎自己处理，不拦截。
			if target is BaseButton or target is LineEdit or target is TextEdit \
					or target is Range or target is OptionButton:
				return
			_drag_scroll = scroll
			_drag_press_pos = mb.position
			_drag_last_pos = mb.position
			_drag_moved = false
			_drag_target = target if target != scroll else null
			get_viewport().set_input_as_handled()
			return
		if _drag_scroll == null:
			return
		var sc := _drag_scroll
		var target2 := _drag_target
		var moved := _drag_moved
		_drag_scroll = null
		_drag_target = null
		_drag_moved = false
		get_viewport().set_input_as_handled()
		if not moved and target2 != null and is_instance_valid(target2) \
				and target2.is_visible_in_tree() and not (target2 is ScrollContainer):
			var click := InputEventMouseButton.new()
			click.button_index = MOUSE_BUTTON_LEFT
			click.pressed = true
			click.position = _drag_press_pos
			click.global_position = _drag_press_pos
			target2.gui_input.emit(click)
		return
	if event is InputEventMouseMotion and _drag_scroll != null:
		var mm := event as InputEventMouseMotion
		if (mm.button_mask & MOUSE_BUTTON_MASK_LEFT) == 0:
			_drag_scroll = null
			_drag_target = null
			_drag_moved = false
			return
		if not _drag_moved:
			if mm.position.distance_to(_drag_press_pos) < DRAG_SCROLL_DEADZONE:
				get_viewport().set_input_as_handled()
				return
			_drag_moved = true
			_drag_last_pos = _drag_press_pos
		var dy := mm.position.y - _drag_last_pos.y
		_drag_last_pos = mm.position
		if is_instance_valid(_drag_scroll):
			var bar := _drag_scroll.get_v_scroll_bar()
			var min_v := bar.min_value
			var max_v := maxf(min_v, bar.max_value - bar.page)
			_drag_scroll.scroll_vertical = int(round(clampf(
				float(_drag_scroll.scroll_vertical) - dy, min_v, max_v)))
		get_viewport().set_input_as_handled()


func _scroll_at(pos: Vector2) -> ScrollContainer:
	return _find_scroll(page_root, pos)


func _find_scroll(n: Node, pos: Vector2) -> ScrollContainer:
	var kids := n.get_children()
	for i in range(kids.size() - 1, -1, -1):
		var c := kids[i]
		if c is ScrollContainer:
			var sc: ScrollContainer = c
			if not sc.is_visible_in_tree() or not sc.get_global_rect().has_point(pos):
				continue
			var bar := sc.get_v_scroll_bar()
			if bar == null or not bar.visible or bar.max_value <= bar.page + 0.5:
				return null
			if bar.get_global_rect().has_point(pos):
				return null
			return sc
		if c is Control and (c as Control).is_visible_in_tree():
			var found := _find_scroll(c, pos)
			if found != null:
				return found
	return null


func _stop_control_at(root: Control, pos: Vector2) -> Control:
	var kids := root.get_children()
	for i in range(kids.size() - 1, -1, -1):
		var c := kids[i]
		if not (c is Control):
			continue
		var ctrl: Control = c
		if not ctrl.is_visible_in_tree() or not ctrl.get_global_rect().has_point(pos):
			continue
		if ctrl is ScrollBar:
			continue
		var deeper := _stop_control_at(ctrl, pos)
		if deeper != null:
			return deeper
		if ctrl.mouse_filter == Control.MOUSE_FILTER_STOP:
			return ctrl
	return null


func _render() -> void:
	_drag_scroll = null
	_drag_target = null
	_drag_moved = false
	for c in page_root.get_children():
		page_root.remove_child(c)
		c.queue_free()
	match page:
		"solo", "multi":
			_render_modes()
		"lobby", "net_server":
			_render_lobby()
		"net_direct":
			_render_net_direct()
		"net_create":
			_render_net_create()
		"net_wait":
			_render_net_wait()
		"net_mine":
			_render_net_mine()
		"room":
			_render_room()
		"side":
			_render_side()
		"works":
			_render_works()
		"scenarios":
			_render_scenarios()
		"saves":
			_render_saves()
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

	_menu_card(Vector2(556, 102), Vector2(318, 52), "单人游戏", "作品 → 剧本 → 阵营", "play",
		func(): _enter_solo())
	_menu_card(Vector2(556, 160), Vector2(318, 52), "多人游戏",
		"单人 PVE / PVP / 多 PVE / 组队 PVP", "swords",
		func(): _goto("multi"), C_CARD2)
	var save_slots := _archive_entries().size()
	_menu_card(Vector2(556, 218), Vector2(318, 50), "读取存档",
		"已存 %d 份 · 单机续局 / 联机开房" % save_slots if save_slots > 0 else "暂无存档 · 查看存档列表",
		"folder", func(): _goto("saves"), C_CARD2)
	_menu_card(Vector2(556, 274), Vector2(318, 40), "设置", "", "gear",
		func(): _goto("settings"), C_CARD2)
	_menu_card(Vector2(556, 320), Vector2(318, 40), "操作说明", "", "book",
		func(): _open_general_manual(), C_CARD2)

	var names: Array = []
	for w in _works:
		names.append(str(w.get("nameZh", w.get("name", ""))))
	var installed := _label("已装作品：" + " · ".join(names), 8, C_DIM)
	installed.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_add(page_root, installed, Vector2(556, 374), Vector2(318, 16))
	var app_version := str(ProjectSettings.get_setting("application/config/version", "0.0.0"))
	if app_version == "":
		app_version = "0.0.0"
	_add(page_root, _label("v%s · Godot 4.7 · 896×414" % app_version, 8, C_DIM),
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

	var lobby_sub := "自动连接官方大厅；公开房或房号入席，安卓 / PC 同服互通"
	if _is_web():
		lobby_sub = "网页大厅 · 公开房直接加入，私房凭房号与密码；房主浏览器裁定"
	_menu_card(Vector2(56, 92), Vector2(784, 84), "联机大厅", lobby_sub, "home",
		func(): _goto("lobby"), C_RED)
	_menu_card(Vector2(56, 186), Vector2(784, 84), "PVP 同机",
		"两位玩家共用一台设备，按阶段交替操作", "swords",
		func(): _choose_mode("multi", "PVP"), C_CARD2)
	if _is_web():
		_add(page_root, _label("网页大厅由本站中继提供；对局由房主浏览器裁定，房主需保持页面打开", 8, C_DIM),
			Vector2(56, 382), Vector2(768, 16))
	else:
		_menu_card(Vector2(56, 280), Vector2(784, 84), "好友直连",
			"创建邀请或粘贴邀请，房主电脑裁定；WSS 直连，不经过公共大厅", "flag",
			func(): _goto("net_direct"), C_CARD2)
		_add(page_root, _label("大厅里的本机空席仍可由 AI 或本机第二位玩家补位", 8, C_DIM),
			Vector2(56, 382), Vector2(768, 16))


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
	_ai_difficulty_panel(page_root, Vector2(56, 286), 768.0, true, true)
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


## PVE 难度选择。选边页用完整块，剧本页/房间页用同一块压成一行，
## 避免为了一个档位再加一层弹窗。AI 逻辑当前仍是基线；这里只负责入口。
func _ai_difficulty_panel(parent: Control, pos: Vector2, width: float, detailed: bool, with_model := false) -> Control:
	var height := 88.0 if detailed else 34.0
	var card := _panel(parent, pos, Vector2(width, height), _style(C_CARD, C_LINE, 7))
	card.name = "AiDifficultyPanel"
	card.set_meta("ai_panel_pos", pos)
	card.set_meta("ai_panel_width", width)
	card.set_meta("ai_panel_detailed", detailed)
	card.set_meta("ai_model_option",with_model)
	var x := 14.0
	var btn_w := 0.0
	var y := 0.0
	var btn_h := 0.0
	if detailed:
		_add(card, _label("AI 难度", 9.5, C_TEXT), Vector2(14, 5), Vector2(100, 18))
		_add(card, _label("老兵和王牌可开启模型指挥，每次敌方机动最多调用一次。史实档按历史方向行动。", 8, C_MUTED),
			Vector2(14, 23), Vector2(width - 28, 14))
		x = 14.0
		y = 43.0
		btn_h = 26.0
		btn_w = (width - 28.0 - 6.0 * (AiDifficultyScript.ORDER.size() - 1)) / AiDifficultyScript.ORDER.size()
	else:
		if not with_model:
			_add(card, _label("AI", 8.5, C_MUTED), Vector2(10, 0), Vector2(22, height))
		x = 6.0 if with_model else 36.0
		y = 5.0
		btn_h = 24.0
		btn_w = (width - (75.0 if with_model else 46.0) - 4.0 * (AiDifficultyScript.ORDER.size() - 1)) / AiDifficultyScript.ORDER.size()
	for d in AiDifficultyScript.ORDER:
		var active := AiDifficultyScript.normalize(ai_difficulty) == str(d)
		var st := _style(C_CARD2 if active else C_INSET, C_AMBER if active else C_LINE, 5)
		var hover := _style(C_CARD2, C_AMBER, 5)
		var seg := _panel(card, Vector2(x, y), Vector2(btn_w, btn_h), st)
		seg.name = "AiDiff_" + str(d)
		seg.tooltip_text = "%s：%s" % [AiDifficultyScript.label(d),
			AiDifficultyScript.hint(d)]
		var lb := _label(AiDifficultyScript.label(d), 8.5, C_AMBER if active else C_MUTED)
		lb.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_add(seg, lb, Vector2.ZERO, seg.size)
		_hit(seg, _set_ai_difficulty.bind(str(d)), st, hover)
		x += btn_w + (6.0 if detailed else 4.0)
	if with_model:
		var enabled := ai_difficulty in ["veteran","ace"]
		var on := enabled and model_opponent
		var size := Vector2(126,26) if detailed else Vector2(57,24)
		var box:=_panel(card,Vector2(width-size.x-(14 if detailed else 6),10 if detailed else y),size,
			_style(C_CARD2 if on else C_INSET,C_AMBER if on else C_LINE,5))
		box.name="ModelOpponent"
		box.tooltip_text="老兵和王牌可选。每次敌方机动前最多使用一次模型额度，仅发送汇总军情与候选方案，无响应时本地指挥。"
		var title:=_label(("模型指挥 " if detailed else "模型")+("开" if on else "关"),8.5,C_AMBER if on else (C_MUTED if enabled else C_DIM))
		title.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
		_add(box,title,Vector2.ZERO,size)
		if enabled:
			_hit(box,func():
				model_opponent=not model_opponent
				_refresh_ai_difficulty_panels())
	return card


func _set_ai_difficulty(value) -> void:
	var next := AiDifficultyScript.normalize(value)
	if next == ai_difficulty:
		return
	ai_difficulty = next
	# 只原地刷新难度块，不整页重建；否则剧本列表的 ScrollContainer 会被重造，
	# 滚动位置回弹造成画面跳动。
	_refresh_ai_difficulty_panels()


func _refresh_ai_difficulty_panels() -> void:
	if not is_instance_valid(page_root):
		return
	var panels: Array = page_root.find_children("AiDifficultyPanel", "Panel", true, false)
	for old in panels:
		if not is_instance_valid(old):
			continue
		var parent: Control = old.get_parent() as Control
		if parent == null:
			continue
		var pos: Vector2 = old.get_meta("ai_panel_pos", old.position)
		var width: float = float(old.get_meta("ai_panel_width", old.size.x))
		var detailed: bool = bool(old.get_meta("ai_panel_detailed", false))
		var idx: int = old.get_index()
		var with_model: bool=old.get_meta("ai_model_option",false)
		parent.remove_child(old)
		old.queue_free()
		var fresh := _ai_difficulty_panel(parent, pos, width, detailed, with_model)
		parent.move_child(fresh, idx)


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
		_request_cover(strip, path, COVER_MAX_CARD)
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

	scenario_rows.clear()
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

	# 简报与底部按钮各挂一个宿主：点选剧本只换这两块内容和行高亮，
	# 列表与滚动容器原地不动。
	scenario_brief_host = Control.new()
	scenario_brief_host.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_add(page_root, scenario_brief_host, Vector2.ZERO, page_root.size)
	scenario_footer_host = Control.new()
	scenario_footer_host.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_add(page_root, scenario_footer_host, Vector2.ZERO, page_root.size)

	var pick := _scenario_by_id(scens, selected_scenario)
	_scenario_brief(scenario_brief_host, Vector2(340, 66), Vector2(500, 250), pick)
	_scenario_footer(scenario_footer_host, pick)


## 底部：VP 阈值、预览/本地双边提示与三个开局按钮。
func _scenario_footer(host: Control, pick: Dictionary) -> void:
	var bands_text := _bands_text(pick)
	if bands_text != "" and pick.get("victorySummary", "") == "":
		_add(host, _label(bands_text, 8, C_MUTED), Vector2(56, 320), Vector2(800, 16))

	# 阵营与开局合并到本页：点哪一方就执哪一方，AI 接手另一边；最后一个按钮是 SOLO。
	var ready := not pick.is_empty()
	if ready and not mode_from_room and archive.exists(work_id,selected_scenario):
		var offset := 570 if pick.get("localOnly",false) or pick.get("preview",false) else 284
		_launch_button(Vector2(offset,340),136,"继续存档 →",true,_continue_archive,false,host)
	if bool(pick.get("preview", false)):
		_add(host, _label("部分专规待完成 · 双方由同一玩家操作", 8, C_DIM),
			Vector2(56, 348), Vector2(350, 16))
		_launch_button(Vector2(718, 340), 136, "本地预览 →", ready, _launch_solo, true, host)
		return
	ready = ready and bool(pick.get("playable", false))
	if bool(pick.get("localOnly", false)):
		_add(host, _label("本地双边对局 · 双方由同一玩家操作", 8, C_DIM),
			Vector2(56, 348), Vector2(350, 16))
		_launch_button(Vector2(718, 340), 136, "本地开局 →", ready, _launch_solo, true, host)
		return
	if mode_from_room:
		# 从大厅进来：模式与席位已在房间内确定，这里只确认剧本。
		_add(host, _label("阵营已在房间内确定 · 选好剧本即开局", 8, C_DIM),
			Vector2(56, 348), Vector2(340, 16))
		_launch_button(Vector2(718, 340), 136, "开始游戏 →", ready,
			func(): _start_game(work_id, selected_scenario), true, host)
		return
	# PVE 直开：难度和阵营在同一行，阵营按钮留在右侧；不另占一行，地图是主体。
	if bands_text == "" and ready:
		_add(host, _label("选阵营即开局 · 另一方由 AI 接手", 8, C_DIM),
			Vector2(56, 320), Vector2(340, 16))
	_ai_difficulty_panel(host, Vector2(56, 340), 220.0, false, true)
	if not ready:
		_add(host, _label("先选一个剧本", 8, C_DIM), Vector2(56, 320), Vector2(340, 16))
	var ids: Array = _work_sides()
	var side_a := str(ids[0])
	var side_b := str(ids[1])
	_launch_button(Vector2(430, 340), 136, "我执" + _side_name(side_a), ready,
		func(): _launch_side(side_a), true, host)
	_launch_button(Vector2(574, 340), 136, "我执" + _side_name(side_b), ready,
		func(): _launch_side(side_b), true, host)
	_launch_button(Vector2(718, 340), 136, "双方都我操作", ready,
		func(): _launch_solo(), false, host)


func _work_sides() -> Array:
	var ids: Array = _work_by_id(work_id).get("sides", [])
	if ids.size() < 2:
		ids = ["axis", "soviet"]
	return ids


func _launch_button(pos: Vector2, w: float, text_value: String, ready: bool, cb: Callable,
		primary := true, parent: Control = null) -> void:
	var host: Control = parent if parent != null else page_root
	var st := _style(C_INSET, C_LINE, 5)
	if ready:
		st = _style(C_GREEN, C_GREEN_LINE, 5) if primary else _style(C_CARD2, C_AMBER, 5)
	var b := _panel(host, pos, Vector2(w, 34), st)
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

	var id_label := _label(sid, 9.5, C_AMBER if on else C_MUTED)
	_add(card, id_label, Vector2(12, 6), Vector2(40, 14))
	var status := ""
	if bool(s.get("localOnly", false)) and bool(s.get("playable", false)):
		status = "本地可玩"
	elif bool(s.get("preview", false)):
		status = "预览"
	if status != "":
		var badge := _label(status, 7.5, C_MUTED)
		badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		_add(card, badge, Vector2(145, 6), Vector2(85, 14))
	var name_zh := str(s.get("nameZh", ""))
	var name_orig := str(s.get("name", ""))
	_add(card, _label(name_zh if name_zh != "" else name_orig, 9, C_TEXT),
		Vector2(12, 22), Vector2(218, 14))
	if name_zh != "" and name_orig != "" and name_zh != name_orig:
		var sub_name := _label(name_orig, 8, C_MUTED)
		sub_name.clip_text = true
		sub_name.tooltip_text = name_orig
		_add(card, sub_name, Vector2(12, 38), Vector2(142, 14))
	var turn_text := "%d–%d" % [int(s.get("firstTurn", 1)), int(s.get("lastTurn", 1))]
	var turns := _label(turn_text, 7.5, C_DIM)
	turns.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_add(card, turns, Vector2(160, 38), Vector2(70, 14))
	scenario_rows[sid] = {"card": card, "accent": accent, "id": id_label}
	_hit(card, func(): _on_scenario_pick(sid, scroll))


## 点选剧本：只换高亮与右/下两块，不重建列表，滚动位置不会先跳回顶端。
func _on_scenario_pick(sid: String, scroll: ScrollContainer) -> void:
	if sid == selected_scenario:
		return
	if is_instance_valid(scroll):
		scenario_scroll = float(scroll.scroll_vertical)
	selected_scenario = sid
	_refresh_scenario_selection()


func _refresh_scenario_selection() -> void:
	for key in scenario_rows:
		var view: Dictionary = scenario_rows[key]
		var on := str(key) == selected_scenario
		var card = view.get("card")
		if is_instance_valid(card):
			card.add_theme_stylebox_override("panel",
				_style(C_CARD2 if on else C_INSET, C_AMBER if on else C_LINE, 6))
		var accent = view.get("accent")
		if is_instance_valid(accent):
			accent.color = C_AMBER if on else C_DIM
		var id_label = view.get("id")
		if is_instance_valid(id_label):
			id_label.add_theme_color_override("font_color", C_AMBER if on else C_MUTED)
	if not is_instance_valid(scenario_brief_host) or not is_instance_valid(scenario_footer_host):
		return
	_clear_host(scenario_brief_host)
	_clear_host(scenario_footer_host)
	var pick := _scenario_by_id(_work_by_id(work_id).get("scenarios", []), selected_scenario)
	_scenario_brief(scenario_brief_host, Vector2(340, 66), Vector2(500, 250), pick)
	_scenario_footer(scenario_footer_host, pick)


func _clear_host(host: Control) -> void:
	for c in host.get_children():
		host.remove_child(c)
		c.queue_free()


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


## 大厅房间的作品可能与单机页当前 work_id 不同，阵营名必须按房间/建房所选作品取。
func _work_side_name(work: String, side: String) -> String:
	var names: Dictionary = _work_by_id(work).get("sideNames", {})
	var shown := str(names.get(side, ""))
	return shown if shown != "" else _side_text(side)


func _scenario_brief(parent: Control, pos: Vector2, sz: Vector2, s: Dictionary) -> void:
	var panel := _panel(parent, pos, sz, _style(C_CARD, C_LINE, 7), true)
	if s.is_empty():
		_add(panel, _label("没有剧本数据", 9, C_DIM), Vector2(18, 14), Vector2(240, 16))
		return

	_add(panel, _label(str(s.get("id", "")), 17, C_AMBER), Vector2(18, 10), Vector2(56, 24))
	var name_zh := str(s.get("nameZh", ""))
	var name_orig := str(s.get("name", ""))
	var main_name := name_zh if name_zh != "" else name_orig
	_add(panel, _label(main_name, 11.5, C_TEXT), Vector2(72, 12), Vector2(400, 18))
	if name_zh != "" and name_orig != "" and name_zh != name_orig:
		var sub_name := _label(name_orig, 8.5, C_MUTED)
		sub_name.clip_text = true
		sub_name.tooltip_text = name_orig
		_add(panel, sub_name, Vector2(72, 31), Vector2(400, 14))
	var background := str(s.get("background", ""))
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
		var brief := _label(summary, 9.2, C_TEXT)
		brief.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		brief.vertical_alignment = VERTICAL_ALIGNMENT_TOP
		_add(panel, brief, Vector2(186, 101), Vector2(293, 44))
		var line := 146.0
		for target in s.get("targets", []):
			var caption := "%s   %s" % [target["name"], " / ".join(target["hexes"])]
			_add(panel, _label(caption, 8.5, C_MUTED), Vector2(186, line), Vector2(293, 13))
			line += 14.0
		if background != "":
			var bg_top := line + 4.0
			_scenario_background(panel, Vector2(186, bg_top), Vector2(293, 248.0 - bg_top), background)
		return

	var targets: Array = s.get("targets", [])
	# 按 VP 差值判胜的剧本（FJ 5.3）：右栏直接铺全部计分项，桥/机场只是其中一条，
	# 不拿「N 处 · 合计 M VP」把俘获、交通线、增援、损失、撤离都概括掉。
	# 剧本页这块只有 293×149，所以取作品的紧凑版；格号清单与算式细节在局内胜利窗看。
	var score_lines: Array = s.get("victoryScorePreview", [])
	if score_lines.is_empty():
		score_lines = s.get("victoryScoreLines", [])
	if not score_lines.is_empty():
		_add(panel, _label("计分项", 9, C_AMBER), Vector2(186, 81), Vector2(280, 14))
		# Label 会按自身最小尺寸撑高，超出卡片就压到下面的按钮区；套一层裁剪容器兜住。
		var clip := Control.new()
		clip.clip_contents = true
		clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_add(panel, clip, Vector2(186, 95), Vector2(293, 149))
		var score_body := _label("\n".join(PackedStringArray(score_lines)), 7, C_TEXT)
		score_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		score_body.vertical_alignment = VERTICAL_ALIGNMENT_TOP
		score_body.add_theme_constant_override("line_spacing", 0)
		_add(clip, score_body, Vector2.ZERO, Vector2(293, 149))
		if background != "":
			_scenario_background(panel, Vector2(18, 188), Vector2(158, 60), background)
		return
	if targets.is_empty():
		# 没有单列 VP 地点的剧本（INS 的 5.x 用 4.0 主胜利条件）：右侧写胜负条件，
		# 不再留一块只有标题的空表。
		_add(panel, _label("胜利条件", 9, C_AMBER), Vector2(186, 81), Vector2(280, 16))
		var objectives: Array = s.get("victoryObjectives", [])
		if not objectives.is_empty():
			var oy := 103.0
			var row_step := 25.0 if objectives.size() >= 4 else 27.0
			for ob in objectives:
				var od: Dictionary = ob
				var text := str(od.get("label", ""))
				var side_name := _side_name(str(od.get("side", "")))
				if side_name != "" and not text.begins_with(side_name):
					text = side_name + " · " + text
				var row := _label(text, 8.5, C_TEXT)
				row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				row.vertical_alignment = VERTICAL_ALIGNMENT_TOP
				_add(panel, row, Vector2(186, oy), Vector2(293, 26))
				oy += row_step
			if background != "":
				var bg_top := oy + 2.0
				_scenario_background(panel, Vector2(186, bg_top), Vector2(293, 248.0 - bg_top), background)
			return
		var win_text := str(s.get("victoryText", "")).strip_edges()
		if win_text.to_lower().begins_with("use main victory conditions"):
			win_text = "按主胜利条件（4.0）判定。"
		if win_text == "":
			win_text = "按主胜利条件（4.0）；本剧本不单列 VP 地点。"
		var win_label := _label(win_text, 9, C_TEXT)
		win_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		win_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
		_add(panel, win_label, Vector2(186, 103), Vector2(293, 132))
		return

	# VP 目标数量放到右列标题，左列下方留给战场背景；右列表整体右移，给背景留出更宽栏位。
	_add(panel, _label("VP 地点", 8, C_MUTED), Vector2(260, 82), Vector2(50, 12))
	_add(panel, _label("%d 处 · 合计 %d VP" % [
		targets.size(), int(s.get("vpTotal", 0))], 8, C_AMBER),
		Vector2(308, 82), Vector2(172, 12))
	if background != "":
		_scenario_background(panel, Vector2(18, 188), Vector2(234, 60), background)
	var row_h := 11.0 if targets.size() > 12 else 12.0
	var y := 96.0
	for t in targets:
		var td: Dictionary = t
		_add(panel, _label(str(td.get("name", "")), 7.8, C_TEXT), Vector2(260, y), Vector2(176, row_h))
		var vp := _label(str(int(td.get("vp", 0))), 7.8, C_AMBER)
		vp.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		_add(panel, vp, Vector2(440, y), Vector2(40, row_h))
		y += row_h
		if y + row_h > 234.0:
			break


func _scenario_background(panel: Control, pos: Vector2, sz: Vector2, text: String) -> void:
	if text.strip_edges() == "" or sz.y < 18.0:
		return
	_add(panel, _label("战场背景", 8, C_AMBER), pos, Vector2(sz.x, 12))
	var body_y := pos.y + 14.0
	var body_h := maxf(8.0, sz.y - 14.0)
	# 右列宽裕时用 8pt；左列窄栏或目标行占满后的剩余区用 7pt，避免挤压标题或溢出面板。
	var font := 8 if sz.x >= 240.0 and body_h >= 40.0 else 7
	var body := _label(text, font, Color(0.80, 0.76, 0.67))
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	body.add_theme_constant_override("line_spacing", 0 if font <= 7 else 1)
	_add(panel, body, Vector2(pos.x, body_y), Vector2(sz.x, body_h))


func _bands_text(s: Dictionary) -> String:
	var bands: Array = s.get("bands", [])
	if bands.is_empty():
		return str(s.get("victorySummary", ""))
	var parts: Array[String] = []
	for b in bands:
		var bd: Dictionary = b
		var has_min := bd.has("min") and int(bd["min"]) > -999
		var has_max := bd.has("max") and int(bd["max"]) < 999
		var head := ""
		if has_min and has_max:
			var mn := int(bd["min"])
			var mx := int(bd["max"])
			head = "%d" % mn if mn == mx else "%d–%d" % [mn, mx]
		elif has_min:
			head = "≥%d" % int(bd["min"])
		elif has_max:
			head = "≤%d" % int(bd["max"])
		else:
			head = "其余"
		parts.append("%s %s" % [head, str(bd.get("text", ""))])
	return "VP 阈值：" + " · ".join(parts)


# ------------------------------------------------------------------ settings
func _open_general_manual() -> void:
	if guide_window == null or not is_instance_valid(guide_window):
		guide_window = GuideWindowScript.new()
		add_child(guide_window)
	guide_window.open_general()


func _render_settings() -> void:
	_header("设置", "main")
	_hint("显示偏好会自动保存在本机", Vector2(10, 46), 500.0)

	var row := _settings_row(Vector2(56, 92), "全屏", "无边框铺满屏幕")
	_toggle(row, Vector2(690, 16), AppSettings.fullscreen, func():
		AppSettings.set_fullscreen(not AppSettings.fullscreen)
		AppSettings.apply(get_window())
		_render())

	row = _settings_row(Vector2(56, 158), "界面缩放", "菜单与盘面一起缩放", 384.0, 122.0)
	for i in AppSettings.SCALES.size():
		var scale_value := float(AppSettings.SCALES[i])
		var on := absf(scale_value - AppSettings.ui_scale) < 0.01
		var seg := _panel(row, Vector2(148 + i * 66, 14), Vector2(60, 28),
			_style(C_RED if on else C_CARD2, C_RED_LINE if on else C_LINE, 5))
		var seg_label := _label("%d%%" % int(round(scale_value * 100.0)), 9,
			Color(0.96, 0.91, 0.82) if on else C_MUTED)
		seg_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_add(seg, seg_label, Vector2.ZERO, seg.size)
		_hit(seg, func():
			AppSettings.set_ui_scale(scale_value)
			AppSettings.apply(get_window())
			_render())

	# 盘面填色档位：可移动范围、可放增援格、撤离格、撤退/推进落点共用这一档。
	row = _settings_row(Vector2(456, 158), "盘面填色", "范围/增援/落点浓度", 384.0, 122.0)
	for i in AppSettings.FILL_STYLES.size():
		var style_key := str(AppSettings.FILL_STYLES[i])
		var style_on := style_key == AppSettings.fill_style
		var style_seg := _panel(row, Vector2(148 + i * 66, 14), Vector2(60, 28),
			_style(C_RED if style_on else C_CARD2, C_RED_LINE if style_on else C_LINE, 5))
		style_seg.name = "FillStyle_" + style_key
		var style_label := _label(str(AppSettings.FILL_STYLE_LABELS.get(style_key, style_key)), 9,
			Color(0.96, 0.91, 0.82) if style_on else C_MUTED)
		style_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_add(style_seg, style_label, Vector2.ZERO, style_seg.size)
		_hit(style_seg, func():
			AppSettings.set_fill_style(style_key)
			_render())

	# 音乐音量：歌单按作品与阵营随机轮播，这里只调音量（改完立刻生效并保存）。
	var music_row := _settings_row(Vector2(456, 92), "音乐音量", "按阵营随机播放；拖动滑条调节",
		384.0, 300.0)
	var music_label := _label("%d%%" % int(AppSettings.bgm_volume), 9, C_TEXT)
	music_label.name = "BgmVolumeLabel"
	music_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_add(music_row, music_label, Vector2(300, 14), Vector2(48, 28))
	var vol := HSlider.new()
	vol.name = "BgmVolumeSlider"
	vol.min_value = 0.0
	vol.max_value = 100.0
	vol.step = 5.0
	vol.value = float(AppSettings.bgm_volume)
	vol.focus_mode = Control.FOCUS_NONE
	vol.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	var track_style := _style(C_CARD2, C_LINE, 4)
	track_style.content_margin_top = 2
	track_style.content_margin_bottom = 2
	var fill_style := _style(C_AMBER, Color(0, 0, 0, 0), 4)
	var grab := _style(Color(0.96, 0.91, 0.82), Color(0, 0, 0, 0), 6)
	grab.content_margin_left = 5
	grab.content_margin_right = 5
	grab.content_margin_top = 5
	grab.content_margin_bottom = 5
	vol.add_theme_stylebox_override("slider", track_style)
	vol.add_theme_stylebox_override("grabber_area", fill_style)
	vol.add_theme_stylebox_override("grabber_area_highlight", fill_style)
	vol.add_theme_stylebox_override("grabber", grab)
	vol.add_theme_stylebox_override("grabber_highlight", grab)
	_add(music_row, vol, Vector2(112, 14), Vector2(180, 28))
	vol.value_changed.connect(func(v: float) -> void:
		AppSettings.set_bgm_volume(v)
		music_label.text = "%d%%" % int(AppSettings.bgm_volume)
		BgmPlayerScript.volume_refresh())

	row = _settings_row(Vector2(56, 224), "重置", "全屏关、缩放回 100%%、填色回清晰、音乐音量回 %d%%"
		% AppSettings.DEFAULT_BGM_VOLUME)
	var reset := _panel(row, Vector2(636, 14), Vector2(116, 28), _style(C_CARD2, C_LINE, 5))
	var reset_label := _label("恢复默认", 9, C_TEXT)
	reset_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_add(reset, reset_label, Vector2.ZERO, reset.size)
	_hit(reset, func():
		AppSettings.reset()
		AppSettings.apply(get_window())
		BgmPlayerScript.volume_refresh()
		_render())

	var api := not _is_web() and OS.has_feature("windows")
	if api:
		row = _settings_row(Vector2(56, 290), "AI 参谋  ·  DeepSeek", "管理本机 API Key，保存后各作共用")
		var edit := _panel(row, Vector2(636, 14), Vector2(116, 28), _style(C_CARD2, C_LINE, 5))
		edit.name = "StaffKeySettings"
		var caption := _label("配置 API", 10, C_TEXT)
		caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_add(edit, caption, Vector2.ZERO, edit.size)
		_hit(edit, _open_staff_settings)

	var done := _panel(page_root, Vector2(700, 356), Vector2(140, 32),
		_style(C_GREEN, C_GREEN_LINE, 5))
	var done_label := _label("完成", 10, Color(0.92, 0.95, 0.89))
	done_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_add(done, done_label, Vector2.ZERO, done.size)
	_hit(done, func(): _goto("main"))


func _open_staff_settings() -> void:
	if _is_web() or not OS.has_feature("windows"):
		return
	if not is_instance_valid(guide_window):
		guide_window = GuideWindowScript.new()
		add_child(guide_window)
	preload("res://scripts/ui/staff_settings.gd").open(guide_window)


func _settings_row(pos: Vector2, title: String, note: String,
		width: float = 784.0, note_width: float = 460.0) -> Panel:
	var row := _panel(page_root, pos, Vector2(width, 56), _style(C_CARD, C_LINE, 6))
	_add(row, _label(title, 11, C_TEXT), Vector2(18, 8), Vector2(minf(300.0, width - 36.0), 24))
	_add(row, _label(note, 8.5, C_MUTED), Vector2(18, 32), Vector2(note_width, 16))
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


# ------------------------------------------------------------------ direct net
## 好友直连准备室：先把邀请/入席状态接到可见界面，盘面入口仍由 app.gd 的
## 联机适配层使用同一份 HostSeat / GuestSeat。
func _render_net_direct() -> void:
	var web := _is_web()
	if web:
		_header("网页联机", "multi", "站点中继 · 房主裁定")
		_hint("创建房间后把邀请复制给朋友，朋友打开同一网页粘贴即可加入；对局由房主浏览器裁定，房主需保持页面打开。",
			Vector2(56, 48), 760.0)
	else:
		_header("好友直连", "multi", "WSS · 房主裁定")
		_hint("创建后复制邀请给朋友；朋友粘贴邀请即可加入。直连要求两台机器在同一局域网（或房主已做公网端口映射），手机 4G、跨城跨网连不上，那种情况请用服务器大厅。Windows 首次监听需要在防火墙放行弹窗里允许，端口见建房后提示。",
			Vector2(56, 48), 760.0)
	if net_host == null:
		_init_direct_pick()
	var seat_work := work_id
	var seat_side := _resolve_player_side(work_id, player_side)
	if net_host != null and net_host.session != null:
		seat_work = str(net_host.session.work_id)
		if net_host.client != null:
			seat_side = str(net_host.client.side)

	var host_panel := _panel(page_root, Vector2(56, 76), Vector2(382, 368),
		_style(C_CARD, C_LINE, 7))
	_add(host_panel, _label("我是房主", 11, C_TEXT), Vector2(16, 10), Vector2(180, 20))
	_add(host_panel, _label("本机席位：" + _work_side_name(seat_work, seat_side), 8.5, C_MUTED),
		Vector2(16, 32), Vector2(200, 16))

	if net_host == null:
		# 直连也必须在建房前选作品/剧本，不能悄悄用上次单机的残留选择。
		_add(host_panel, _label("作品", 8, C_MUTED), Vector2(16, 52), Vector2(50, 14))
		var work_opt := _option(host_panel, Vector2(16, 66), Vector2(350, 24),
			"DirectWorkOpt", "", 8.5)
		for raw_work in _works:
			var wd: Dictionary = raw_work
			if not bool(wd.get("playable", false)):
				continue
			if not NetCaps.work_has_open_scenario(str(wd.get("id", "")),
					wd.get("scenarios", []) as Array):
				continue
			var shown := str(wd.get("nameZh", ""))
			if shown == "":
				shown = str(wd.get("name", wd.get("id", "")))
			work_opt.add_item(shown)
			work_opt.set_item_metadata(work_opt.item_count - 1, str(wd.get("id", "")))
			if str(wd.get("id", "")) == work_id:
				work_opt.select(work_opt.item_count - 1)
		work_opt.item_selected.connect(func(i: int):
			work_id = str(work_opt.get_item_metadata(i))
			selected_scenario = ""
			_init_direct_pick()
			# 下拉信号处理中不能立刻释放按钮自己，等这一帧信号走完再重建。
			call_deferred("_render"))

		_add(host_panel, _label("剧本", 8, C_MUTED), Vector2(16, 96), Vector2(50, 14))
		var scen_opt := _option(host_panel, Vector2(16, 110), Vector2(350, 24),
			"DirectScenarioOpt", "", 8.5)
		for raw_scen in _work_by_id(work_id).get("scenarios", []):
			var sd: Dictionary = raw_scen
			if not bool(sd.get("playable", false)):
				continue
			var sid := str(sd.get("id", ""))
			if sid == "":
				continue
			if not bool(NetCaps.scenario_gate(work_id, sid).get("ok", false)):
				continue
			var shown := str(sd.get("nameZh", ""))
			if shown == "":
				shown = str(sd.get("name", sid))
			scen_opt.add_item("%s  %s" % [sid, shown])
			scen_opt.set_item_metadata(scen_opt.item_count - 1, sid)
			if sid == selected_scenario:
				scen_opt.select(scen_opt.item_count - 1)
		scen_opt.item_selected.connect(func(i: int):
			selected_scenario = str(scen_opt.get_item_metadata(i)))

		_add(host_panel, _label("本机阵营", 8, C_MUTED), Vector2(16, 140), Vector2(50, 14))
		var side_opt := _option(host_panel, Vector2(16, 154), Vector2(350, 24),
			"DirectSideOpt", "", 8.5)
		var side_ids: Array = _work_by_id(work_id).get("sides", [])
		if side_ids.size() < 2:
			side_ids = ["axis", "soviet"]
		var host_side := _resolve_player_side(work_id, player_side)
		for raw_side in side_ids:
			var side_id := str(raw_side)
			side_opt.add_item(_work_side_name(work_id, side_id))
			side_opt.set_item_metadata(side_opt.item_count - 1, side_id)
			if side_id == host_side:
				side_opt.select(side_opt.item_count - 1)
		side_opt.item_selected.connect(func(i: int):
			player_side = str(side_opt.get_item_metadata(i))
			call_deferred("_render"))

		if not web:
			_add(host_panel, _label(_lan_host_hint(), 8, C_MUTED),
				Vector2(16, 184), Vector2(340, 14))
			var host_edit := LineEdit.new()
			host_edit.text = net_lan_host
			host_edit.custom_minimum_size = Vector2(350, 24)
			host_edit.add_theme_font_size_override("font_size", 9)
			host_edit.add_theme_color_override("font_color", C_TEXT)
			host_edit.add_theme_stylebox_override("normal", _style(C_INSET, C_LINE, 5))
			host_edit.text_changed.connect(func(): net_lan_host = host_edit.text.strip_edges())
			_add(host_panel, host_edit, Vector2(16, 198), Vector2(258, 24))
			var cands := _lan_candidates()
			if cands.size() > 1:
				var cycle := _panel(host_panel, Vector2(280, 198), Vector2(86, 24),
					_style(C_INSET, C_LINE, 5))
				var cycle_label := _label("换地址", 8.5, C_MUTED)
				cycle_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
				_add(cycle, cycle_label, Vector2.ZERO, cycle.size)
				_hit(cycle, func(): _cycle_lan_host())

			_add(host_panel, _label("监听端口（0 = 自动挑空闲端口）", 8, C_MUTED),
				Vector2(16, 228), Vector2(340, 14))
			var port_edit := LineEdit.new()
			port_edit.name = "DirectPortEdit"
			port_edit.text = str(net_direct_port)
			port_edit.custom_minimum_size = Vector2(140, 24)
			port_edit.add_theme_font_size_override("font_size", 9)
			port_edit.add_theme_color_override("font_color", C_TEXT)
			port_edit.add_theme_stylebox_override("normal", _style(C_INSET, C_LINE, 5))
			port_edit.text_changed.connect(func():
				var txt := port_edit.text.strip_edges()
				net_direct_port = int(txt) if txt.is_valid_int() else -1)
			_add(host_panel, port_edit, Vector2(16, 242), Vector2(140, 24))

		var create_y := 186.0 if web else 278.0
		var has_net_archive: bool = net_archive.exists(work_id, selected_scenario)
		var create_w := 168.0 if has_net_archive else 350.0
		var create := _panel(host_panel, Vector2(16, create_y), Vector2(create_w, 34),
			_style(C_GREEN, C_GREEN_LINE, 5))
		var create_label := _label("创建中继房 →" if web else "创建直连 →", 10, Color(0.92, 0.95, 0.89))
		create_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_add(create, create_label, Vector2.ZERO, create.size)
		_hit(create, func(): _create_direct_host())
		if has_net_archive:
			var load_btn := _panel(host_panel, Vector2(192, create_y), Vector2(174, 34),
				_style(C_CARD2, C_AMBER, 5))
			load_btn.name = "DirectLoadArchive"
			var load_label := _label("读取联机档 →", 9.5, C_TEXT)
			load_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			_add(load_btn, load_label, Vector2.ZERO, load_btn.size)
			_hit(load_btn, func(): _resume_direct_archive())
		_add(host_panel, _label("作品、剧本和阵营在创建时锁进邀请，客机必须同版本。", 7.5, C_DIM),
			Vector2(16, create_y + 42.0), Vector2(350, 14))
	else:
		if not web:
			_add(host_panel, _label("朋友访问地址（局域网 IP 或公网地址）", 8, C_MUTED),
				Vector2(16, 52), Vector2(340, 14))
			var host_edit := LineEdit.new()
			host_edit.text = net_lan_host
			host_edit.custom_minimum_size = Vector2(350, 26)
			host_edit.add_theme_font_size_override("font_size", 9)
			host_edit.add_theme_color_override("font_color", C_TEXT)
			host_edit.add_theme_stylebox_override("normal", _style(C_INSET, C_LINE, 5))
			host_edit.text_changed.connect(func(): net_lan_host = host_edit.text.strip_edges())
			_add(host_panel, host_edit, Vector2(16, 68), Vector2(258, 26))
			var cands2 := _lan_candidates()
			if cands2.size() > 1:
				var cycle2 := _panel(host_panel, Vector2(280, 68), Vector2(86, 26),
					_style(C_INSET, C_LINE, 5))
				var cycle2_label := _label("换地址", 8.5, C_MUTED)
				cycle2_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
				_add(cycle2, cycle2_label, Vector2.ZERO, cycle2.size)
				_hit(cycle2, func(): _cycle_lan_host())
		var invite_label_y := 52.0 if web else 100.0
		var invite_y := 68.0 if web else 116.0
		var copy_y := 176.0 if web else 200.0
		var start_y := 216.0 if web else 232.0
		var close_y := 252.0 if web else 264.0
		_add(host_panel, _label("邀请（复制给朋友）", 8.5, C_MUTED),
			Vector2(16, invite_label_y), Vector2(340, 16))
		net_invite_edit = TextEdit.new()
		net_invite_edit.text = net_invite
		net_invite_edit.editable = false
		net_invite_edit.custom_minimum_size = Vector2(350, 76)
		net_invite_edit.add_theme_font_size_override("font_size", 8)
		net_invite_edit.add_theme_color_override("font_color", C_TEXT)
		net_invite_edit.add_theme_stylebox_override("normal", _style(C_INSET, C_LINE, 5))
		_add(host_panel, net_invite_edit, Vector2(16, invite_y), Vector2(350, 76))
		var copy := _panel(host_panel, Vector2(16, copy_y), Vector2(350 if web else 168, 28),
			_style(C_CARD2, C_AMBER, 5))
		var copy_label := _label("复制邀请", 9, C_TEXT)
		copy_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_add(copy, copy_label, Vector2.ZERO, copy.size)
		_hit(copy, func(): _copy_direct_invite())
		if not web:
			var regen := _panel(host_panel, Vector2(198, 200), Vector2(168, 28),
				_style(C_INSET, C_LINE, 5))
			var regen_label := _label("按新地址换发", 9, C_MUTED)
			regen_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			_add(regen, regen_label, Vector2.ZERO, regen.size)
			_hit(regen, func(): _regenerate_direct_invite())
		var start_host := _panel(host_panel, Vector2(16, start_y), Vector2(350, 28),
			_style(C_GREEN, C_GREEN_LINE, 5) if net_host.host.is_seat_online("b") else _style(C_INSET, C_LINE, 5))
		var start_label := _label("进入联机盘面 →" if net_host.host.is_seat_online("b") else "等待对手连接",
			9, Color(0.92, 0.95, 0.89) if net_host.host.is_seat_online("b") else C_MUTED)
		start_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_add(start_host, start_label, Vector2.ZERO, start_host.size)
		_hit(start_host, func(): _start_net_game())
		var close_host := _panel(host_panel, Vector2(16, close_y), Vector2(350, 28),
			_style(C_INSET, C_LINE, 5))
		var close_label := _label("关闭直连", 9, C_MUTED)
		close_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_add(close_host, close_label, Vector2.ZERO, close_host.size)
		_hit(close_host, func(): _close_direct())

	var guest_panel := _panel(page_root, Vector2(458, 76), Vector2(382, 300),
		_style(C_CARD, C_LINE, 7))
	_add(guest_panel, _label("我是客机 / 加入", 11, C_TEXT), Vector2(16, 12), Vector2(220, 20))
	if net_guest == null:
		_add(guest_panel, _label("粘贴朋友发来的 SCS1: 邀请", 8.5, C_MUTED),
			Vector2(16, 38), Vector2(340, 16))
		var invite_edit := TextEdit.new()
		invite_edit.text = net_guest_input
		invite_edit.placeholder_text = "SCS1:..."
		invite_edit.custom_minimum_size = Vector2(350, 100)
		invite_edit.add_theme_font_size_override("font_size", 8)
		invite_edit.add_theme_color_override("font_color", C_TEXT)
		invite_edit.add_theme_stylebox_override("normal", _style(C_INSET, C_LINE, 5))
		invite_edit.text_changed.connect(func(): net_guest_input = invite_edit.text)
		_add(guest_panel, invite_edit, Vector2(16, 58), Vector2(350, 100))
		var join := _panel(guest_panel, Vector2(16, 174), Vector2(350, 34),
			_style(C_GREEN, C_GREEN_LINE, 5))
		var join_label := _label("粘贴并加入 →", 10, Color(0.92, 0.95, 0.89))
		join_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_add(join, join_label, Vector2.ZERO, join.size)
		_hit(join, func(): _join_direct())
		_add(guest_panel, _label("入席后席位固定；连接中断时保留原席，房主重启后可用续局凭证回来。",
			7.8, C_DIM), Vector2(16, 218), Vector2(350, 44))
	else:
		_add(guest_panel, _label("客机状态", 8.5, C_MUTED), Vector2(16, 44), Vector2(120, 16))
		_add(guest_panel, _label(_guest_state_text(), 10,
			C_AMBER if net_guest.status == "ready" else C_TEXT),
			Vector2(16, 64), Vector2(350, 20))
		_add(guest_panel, _label("席位：" + str(net_guest.invite.get("seat", "")) +
			" · 对局：" + str(net_guest.invite.get("matchId", "")), 8, C_MUTED),
			Vector2(16, 88), Vector2(350, 16))
		var start_guest := _panel(guest_panel, Vector2(16, 124), Vector2(350, 30),
			_style(C_GREEN, C_GREEN_LINE, 5) if net_guest.status == "ready" else _style(C_INSET, C_LINE, 5))
		var sg_label := _label("进入联机盘面 →" if net_guest.status == "ready" else "等待入席完成",
			9, Color(0.92, 0.95, 0.89) if net_guest.status == "ready" else C_MUTED)
		sg_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_add(start_guest, sg_label, Vector2.ZERO, start_guest.size)
		_hit(start_guest, func(): _start_net_game())
		var leave_guest := _panel(guest_panel, Vector2(16, 176), Vector2(168, 30),
			_style(C_INSET, C_LINE, 5))
		var lg_label := _label("断开连接", 9, C_MUTED)
		lg_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_add(leave_guest, lg_label, Vector2.ZERO, leave_guest.size)
		_hit(leave_guest, func(): _close_guest())

	net_status_label = _label(_net_status_text(), 9, C_AMBER)
	_add(page_root, net_status_label, Vector2(56, 452), Vector2(784, 18))
	_add(page_root, _label("盘面接入后，双方将使用同一裁判与固定席位；本页只负责连接、邀请和席位。",
		7.8, C_DIM), Vector2(56, 468), Vector2(784, 16))
	# 跨网/手机流量的玩家直连必然失败，给一条明路，别让他们在防火墙和 IP 里打转。
	# 网页版没有服务器大厅入口，这条不再显示。
	if not web:
		var to_lobby := _panel(page_root, Vector2(56, 488), Vector2(240, 26),
			_style(C_CARD2, C_AMBER, 5))
		var tl_label := _label("跨网连不上？改用服务器大厅 →", 8.5, C_TEXT)
		tl_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_add(to_lobby, tl_label, Vector2.ZERO, to_lobby.size)
		_hit(to_lobby, func():
			_close_direct()
			_close_guest()
			_goto("lobby"))
	# 记下这一帧画出来的门槛状态，_process 里只在它变化时才重建。
	_direct_gate_shown = _direct_gate_state()


func _init_direct_pick() -> void:
	var first_work := ""
	for raw_work in _works:
		var wd: Dictionary = raw_work
		if not bool(wd.get("playable", false)):
			continue
		if not NetCaps.work_has_open_scenario(str(wd.get("id", "")),
				wd.get("scenarios", []) as Array):
			continue
		if first_work == "":
			first_work = str(wd.get("id", ""))
		if str(wd.get("id", "")) == work_id:
			first_work = work_id
			break
	if first_work == "":
		work_id = ""
		selected_scenario = ""
		return
	if _work_by_id(work_id).is_empty() or not bool(_work_by_id(work_id).get("playable", false)) \
			or not NetCaps.work_has_open_scenario(work_id,
				_work_by_id(work_id).get("scenarios", []) as Array):
		work_id = first_work
		selected_scenario = ""
	var wd := _work_by_id(work_id)
	var scens: Array = wd.get("scenarios", [])
	var chosen := ""
	if selected_scenario != "":
		var cur := _scenario_by_id(scens, selected_scenario)
		if not cur.is_empty() and bool(cur.get("playable", false)) \
				and bool(NetCaps.scenario_gate(work_id, selected_scenario).get("ok", false)):
			chosen = selected_scenario
	if chosen == "":
		var def_sid := str(wd.get("defaultScenario", ""))
		var def := _scenario_by_id(scens, def_sid)
		if not def.is_empty() and bool(def.get("playable", false)) \
				and bool(NetCaps.scenario_gate(work_id, def_sid).get("ok", false)):
			chosen = def_sid
	if chosen == "":
		for raw_scen in scens:
			var sd: Dictionary = raw_scen
			if not bool(sd.get("playable", false)):
				continue
			if not bool(NetCaps.scenario_gate(work_id, str(sd.get("id", ""))).get("ok", false)):
				continue
			chosen = str(sd.get("id", ""))
			if chosen != "":
				break
	selected_scenario = chosen
	var side_ids: Array = wd.get("sides", [])
	if not side_ids.is_empty():
		var resolved := _resolve_player_side(work_id, player_side)
		if not side_ids.has(resolved):
			resolved = str(side_ids[0])
		player_side = resolved


func _ensure_net_work() -> bool:
	if work_id == "" or not _has_work() \
			or not NetCaps.work_has_open_scenario(work_id,
				_work_by_id(work_id).get("scenarios", []) as Array):
		work_id = ""
		for raw in _works:
			var cand: Dictionary = raw
			if bool(cand.get("playable", false)) \
					and NetCaps.work_has_open_scenario(str(cand.get("id", "")),
						cand.get("scenarios", []) as Array):
				work_id = str(cand.get("id", ""))
				break
	if work_id == "":
		return false
	var scens: Array = _work_by_id(work_id).get("scenarios", [])
	if selected_scenario == "" or _scenario_by_id(scens, selected_scenario).is_empty() \
			or not bool(NetCaps.scenario_gate(work_id, selected_scenario).get("ok", false)):
		selected_scenario = ""
		for raw in scens:
			var sd: Dictionary = raw
			if bool(sd.get("playable", false)) \
					and bool(NetCaps.scenario_gate(work_id, str(sd.get("id", ""))).get("ok", false)):
				selected_scenario = str(sd.get("id", ""))
				break
	return selected_scenario != ""


func _create_direct_host() -> void:
	_init_direct_pick()
	if not _ensure_net_work():
		net_status = "没有可用的作品或剧本"
		_render()
		return
	var host_side := _resolve_player_side(work_id, player_side)
	var sides: Array = _work_by_id(work_id).get("sides", [])
	if sides.size() < 2:
		sides = ["axis", "soviet"]
	if not sides.has(host_side):
		host_side = str(sides[0])
	var guest_side := str(sides[1]) if host_side == str(sides[0]) else str(sides[0])
	if _is_web():
		# 网页版没有 TCPServer：创建中继房，邀请带站点中继地址与房间密钥。
		var origin := _relay_origin()
		if origin == "":
			net_status = "无法获取网页地址，无法创建中继房"
			_render()
			return
		var rres: Dictionary = DirectMatchScript.create_relay_host(work_id, selected_scenario, 0,
			{"a": host_side, "b": guest_side}, "a", "user://net_matches_ui", "", self, origin)
		if not bool(rres.get("ok", false)):
			net_status = str(rres.get("error", "创建中继房失败"))
			_render()
			return
		net_host = rres.get("host")
		net_host_archive_sig = ""
		DirectMatchScript.save_web_host_identity(net_host)
		net_invite = net_host.invite_text("b", "")
		net_status = "中继房已创建，等待朋友加入"
		set_process(true)
		_render()
		return
	var host_addr := net_lan_host.strip_edges()
	if host_addr == "":
		net_status = "先填写朋友可访问的地址"
		_render()
		return
	if net_direct_port < 0 or net_direct_port > 65535:
		net_status = "监听端口必须是 0–65535"
		_render()
		return
	var res: Dictionary = DirectMatchScript.create_host(work_id, selected_scenario, 0,
		{"a": host_side, "b": guest_side}, net_direct_port, "a", "user://net_matches_ui", "")
	if not bool(res.get("ok", false)) and str(res.get("code", "")) == "PORT_BUSY" \
			and net_direct_port != 0:
		# 上一次直连的端口还没释放（进程残留或被别的程序占着）时不要直接失败：
		# 玩家看到“端口无法监听”只会以为直连连不上，改成自动挑一个空闲端口重试。
		res = DirectMatchScript.create_host(work_id, selected_scenario, 0,
			{"a": host_side, "b": guest_side}, 0, "a", "user://net_matches_ui", "")
		if bool(res.get("ok", false)):
			net_status = "端口 %d 被占用，已改用空闲端口" % net_direct_port
			net_direct_port = int(res.get("port", 0))
	if not bool(res.get("ok", false)):
		net_status = str(res.get("error", "创建直连失败"))
		_render()
		return
	net_host = res.get("host")
	net_host_archive_sig = ""
	net_invite = net_host.invite_text("b", host_addr)
	net_status = "直连已创建 · 端口 %d，等待朋友加入" % int(net_host.port)
	# 菜单空闲时 _process 会被关掉（封面加载完就关）。建房后必须重新打开，
	# 否则房主不 poll，客机的 TLS/WS 握手永远推不动，表现为"直连连不上"。
	set_process(true)
	_render()


func _copy_direct_invite() -> void:
	if net_invite != "":
		DisplayServer.clipboard_set(net_invite)
		net_status = "邀请已复制到剪贴板"
		if is_instance_valid(net_status_label):
			net_status_label.text = _net_status_text()


func _regenerate_direct_invite() -> void:
	if net_host == null:
		return
	var host_addr := net_lan_host.strip_edges()
	if host_addr == "":
		net_status = "先填写朋友可访问的地址"
	else:
		net_invite = net_host.invite_text("b", host_addr)
		net_status = "已按 " + host_addr + " 换发新邀请"
	_render()


func _join_direct() -> void:
	if net_guest_input.strip_edges() == "":
		net_status = "先粘贴邀请"
		_render()
		return
	var res: Dictionary = DirectMatchScript.join_text(net_guest_input, "", "", {}, Callable(), self)
	if not bool(res.get("ok", false)):
		net_status = str(res.get("error", "邀请无法识别"))
		_render()
		return
	net_guest = res.get("guest")
	net_status = "正在连接房主"
	# 同上：握手要靠菜单层 _process 里的 poll，空闲时它是关着的。
	set_process(true)
	_render()


func _guest_state_text() -> String:
	if net_guest == null:
		return ""
	match str(net_guest.status):
		"connecting": return "连接中…"
		"joining": return "已连上，正在入席…"
		"ready": return "已就绪 · " + str(net_guest.client.side if net_guest.client != null else "")
		"reconnecting": return "重连中 · " + str(net_guest.error)
		"error": return "失败 · " + str(net_guest.error)
	return str(net_guest.status)


func _net_status_text() -> String:
	if net_guest != null:
		var inv: Dictionary = net_guest.invite
		var guest_work := str(inv.get("workId", ""))
		var guest_scen := str(inv.get("scenarioId", ""))
		var guest_pick := ""
		if guest_work != "":
			guest_pick = " · " + _work_label(guest_work)
			if guest_scen != "":
				guest_pick += " · " + _scenario_label(guest_work, guest_scen)
		return "客机：" + _guest_state_text() + guest_pick
	if net_host != null:
		var guest_on := bool(net_host.host.is_seat_online("b")) if net_host.host != null else false
		var pick := ""
		if net_host.session != null:
			var host_work := str(net_host.session.work_id)
			var host_scen := str(net_host.session.scenario_id)
			pick = " · " + _work_label(host_work) + " · " + _scenario_label(host_work, host_scen)
		return ("房主：已开房 · 对手已连接" if guest_on else "房主：已开房 · 等待对手连接") + \
			pick + " · 本席序号 " + str(int(net_host.client.seq) if net_host.client != null else 0)
	return net_status if net_status != "" else "尚未创建或加入直连"


func _close_guest() -> void:
	if net_guest != null:
		net_guest.stop()
	net_guest = null
	net_status = "已断开客机连接"
	_render()


func _close_direct() -> void:
	DirectMatchScript.clear_web_host_identity()
	if net_host_resume != null:
		net_host_resume.cancel()
		net_host_resume = null
	if net_host != null:
		net_host.stop()
	net_host = null
	net_host_archive_sig = ""
	net_invite = ""
	net_status = "已关闭直连"
	_render()


## 直连页读取联机存档：新建中继/直连房，按当前作品、剧本与所选阵营重新分配席位，
## 存档只恢复对局局面，换一批玩家拿新邀请继续。
func _resume_direct_archive() -> void:
	_init_direct_pick()
	if not _ensure_net_work():
		net_status = "没有可用的作品或剧本"
		_render()
		return
	var host_side := _resolve_player_side(work_id, player_side)
	var sides: Array = _work_by_id(work_id).get("sides", [])
	if sides.size() < 2:
		sides = ["axis", "soviet"]
	if not sides.has(host_side):
		host_side = str(sides[0])
	var guest_side := str(sides[1]) if host_side == str(sides[0]) else str(sides[0])
	var loaded: Dictionary = net_archive.load_game(work_id, selected_scenario)
	if loaded.has("error"):
		net_status = str(loaded.error)
		_render()
		return
	var seats := {"a": host_side, "b": guest_side}
	if _is_web():
		var origin := _relay_origin()
		if origin == "":
			net_status = "无法获取网页地址，无法读取联机存档"
			_render()
			return
		var rres: Dictionary = DirectMatchScript.create_relay_host_from_archive(loaded,
			seats, {}, "a", "user://net_matches_ui", "", self, origin)
		if not bool(rres.get("ok", false)):
			net_status = "读联机档失败：" + str(rres.get("error", "创建中继房失败"))
			_render()
			return
		net_host = rres.get("host")
		net_host_archive_sig = "archive_direct|%s|%s|%s|%s" % [work_id,
			selected_scenario, JSON.stringify(seats), str(int(loaded.get("savedAt", 0)))]
		DirectMatchScript.save_web_host_identity(net_host)
		net_invite = net_host.invite_text("b", "")
		net_status = "已读取联机存档，等待不同玩家加入"
		set_process(true)
		_render()
		return
	var host_addr := net_lan_host.strip_edges()
	if host_addr == "":
		net_status = "先填写朋友可访问的地址"
		_render()
		return
	if net_direct_port < 0 or net_direct_port > 65535:
		net_status = "监听端口必须是 0–65535"
		_render()
		return
	var res: Dictionary = DirectMatchScript.create_host_from_archive(loaded, seats, {},
		net_direct_port, "a", "user://net_matches_ui", "")
	var final_status := ""
	if not bool(res.get("ok", false)) and str(res.get("code", "")) == "PORT_BUSY" \
			and net_direct_port != 0:
		res = DirectMatchScript.create_host_from_archive(loaded, seats, {},
			0, "a", "user://net_matches_ui", "")
		if bool(res.get("ok", false)):
			final_status = "端口 %d 被占用，已改用空闲端口 %d · 已读取联机存档" % [
				net_direct_port, int(res.get("port", 0))]
			net_direct_port = int(res.get("port", 0))
	if not bool(res.get("ok", false)):
		net_status = "读联机档失败：" + str(res.get("error", "创建直连失败"))
		_render()
		return
	net_host = res.get("host")
	net_host_archive_sig = "archive_direct|%s|%s|%s|%s" % [work_id,
		selected_scenario, JSON.stringify(seats), str(int(loaded.get("savedAt", 0)))]
	net_invite = net_host.invite_text("b", host_addr)
	net_status = final_status if final_status != "" \
		else "已读取联机存档 · 端口 %d，等待不同玩家加入" % int(net_host.port)
	set_process(true)
	_render()


## 网页房主刷新后恢复原中继房：读取 localStorage 身份向中继取回检查点，再以原房原 key 续开。
func _begin_web_host_resume() -> void:
	if net_host != null or net_host_resume != null or net_guest != null:
		return
	var identity: Dictionary = DirectMatchScript.load_web_host_identity()
	if identity.is_empty():
		return
	var origin := _relay_origin()
	if origin == "":
		origin = str(identity.get("origin", ""))
	var resumer = DirectMatchScript.RelayHostResume.new()
	var r: Dictionary = resumer.begin(self, identity, origin)
	if not bool(r.get("ok", false)):
		DirectMatchScript.clear_web_host_identity()
		return
	net_host_resume = resumer
	set_process(true)


func _fail_web_host_resume(resumer) -> void:
	var err_code := str(resumer.error_code) if resumer != null else ""
	if err_code in ["ROOM_GONE", "NO_HOSTSTATE", "BAD_KEY", "BAD_STATE",
			"BAD_IDENTITY", "CANCELLED", "PACK_MISMATCH"]:
		DirectMatchScript.clear_web_host_identity()
	if resumer != null and str(resumer.error) != "":
		net_status = "恢复上次中继房失败：" + str(resumer.error)


func _finish_web_host_resume(doc: Dictionary) -> void:
	if net_host != null:
		return
	var origin := _relay_origin()
	if origin == "":
		origin = str(doc.get("origin", ""))
	var res: Dictionary = DirectMatchScript.resume_relay_host(doc, self, origin)
	if not bool(res.get("ok", false)):
		var err_code := str(res.get("code", ""))
		if err_code in ["PACK_MISMATCH", "UNSUPPORTED"] \
				or str(res.get("error", "")).contains("检查点"):
			DirectMatchScript.clear_web_host_identity()
		net_status = "恢复上次中继房失败：" + str(res.get("error", "未知错误"))
		return
	net_host = res.get("host")
	DirectMatchScript.save_web_host_identity(net_host)
	net_invite = net_host.invite_text("b", "")
	net_status = "已恢复上次中继房，等待朋友重连"
	if page != "net_direct":
		page = "net_direct"
	_render()


# ------------------------------------------------------------------ unified lobby
func _render_lobby() -> void:
	var connected: bool = lobby_client != null and lobby_client.opened
	var connected_text := "已连接" if connected else ("连接中…" if lobby_client != null else "未连接")
	var rtt := _lobby_rtt_text()
	if rtt != "":
		connected_text += " · " + rtt
	_header("联机大厅", "multi", connected_text)
	if _is_web():
		_hint("网页大厅 · 公开房直接加入，私房凭房号与密码；对局由房主浏览器裁定",
			Vector2(56, 52), 660.0)
	else:
		_hint("官方大厅已自动填写并连接 · 安卓 / PC 同服互通；公开房直接加入，私房凭房号或邀请",
			Vector2(56, 52), 660.0)

	var left := _panel(page_root, Vector2(56, 78), Vector2(420, 300), _style(C_CARD, C_LINE, 7))
	_add(left, _label("官方大厅", 8.5, C_MUTED), Vector2(14, 10), Vector2(120, 16))
	var srv_name := "SCS 官方大厅"
	if not lobby_default_server.is_empty():
		srv_name = str(lobby_default_server.get("name", srv_name))
	_add(left, _label(srv_name, 12, C_AMBER), Vector2(14, 28), Vector2(390, 20))
	var addr := "未内置服务器"
	if lobby_server_host != "":
		addr = "%s:%s" % [lobby_server_host, lobby_server_port]
	var addr_label := _label(addr, 9.5, C_TEXT)
	addr_label.name = "LobbyServerAddress"
	_add(left, addr_label, Vector2(14, 52), Vector2(390, 16))
	_add(left, _label("地址与端口由当前网页自动填写；两端共用同一网页大厅" if _is_web() \
		else "地址、端口与 TLS 证书自动填写；两端共用同一服务器大厅", 8, C_MUTED),
		Vector2(14, 72), Vector2(390, 14))

	var info := _panel(left, Vector2(14, 96), Vector2(392, 74), _style(C_INSET, C_LINE, 5))
	_add(info, _label("连接状态", 8, C_MUTED), Vector2(10, 6), Vector2(100, 14))
	net_status_label = _label(lobby_server_status if lobby_server_status != "" \
		else "准备连接官方大厅…", 8.8, C_AMBER)
	net_status_label.name = "LobbyServerStatus"
	net_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	net_status_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	_add(info, net_status_label, Vector2(10, 24), Vector2(372, 44))

	# 只留一个连接入口：未连接时是“连接服务器”，连接中是“连接中…”，连上后
	# 变成“刷新大厅”。右侧列表不再另放一个“刷新”，避免同一页两个连接/刷新按钮。
	var reconnect_caption := "刷新大厅"
	if lobby_client == null or not lobby_client.opened:
		if lobby_retry_at_ms > 0:
			reconnect_caption = "重试中…"
		elif lobby_client != null and lobby_client.last_error != "":
			reconnect_caption = "重新连接"
		elif lobby_connect_ms > 0:
			reconnect_caption = "连接中…"
		else:
			reconnect_caption = "连接服务器"
	var reconnect := _panel(left, Vector2(14, 182), Vector2(136, 32),
		_style(C_GREEN, C_GREEN_LINE, 5))
	reconnect.name = "LobbyReconnectBtn"
	var reconnect_label := _label(reconnect_caption, 9, Color(0.92, 0.95, 0.89))
	reconnect_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_add(reconnect, reconnect_label, Vector2.ZERO, reconnect.size)
	_hit(reconnect, func():
		if connected and lobby_server_welcomed:
			_lobby_list_rooms()
			lobby_server_status = "正在刷新公开房…"
			_render()
		elif lobby_retry_at_ms > 0:
			lobby_server_status = "正在重试连接大厅（第 %d/%d 次）…" % [
				maxi(1, lobby_connect_attempt), LOBBY_CONNECT_MAX_ATTEMPTS]
			_render()
		elif lobby_connect_ms > 0 and not connected:
			lobby_server_status = "正在连接内置服务器…"
			_render()
		else:
			_lobby_reconnect_default())

	var close_btn := _panel(left, Vector2(160, 182), Vector2(76, 32),
		_style(C_INSET, C_LINE, 5))
	var close_label := _label("断开", 9, C_MUTED)
	close_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_add(close_btn, close_label, Vector2.ZERO, close_btn.size)
	_hit(close_btn, func():
		lobby_connect_auto_retry = false
		lobby_connect_attempt = 0
		_lobby_disconnect()
		_render())

	# 离开房间后凭证仍有效：给一个明确的“回到房间”入口，
	# 不必让房主踢掉这个席位再重新加入。
	if lobby_token != "" and not lobby_room_data.is_empty():
		var back_btn := _panel(left, Vector2(246, 182), Vector2(160, 32),
			_style(C_CARD2, C_LINE, 5))
		back_btn.name = "LobbyRejoinBtn"
		var back_label := _label("回到房间 " + str(lobby_room_data.get("code", "")), 8.5, C_AMBER)
		back_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_add(back_btn, back_label, Vector2.ZERO, back_btn.size)
		_hit(back_btn, func(): _lobby_rejoin_room())

	if _is_web():
		_add(left, _label("玩家ID（大厅与席位里显示的名字）", 8, C_MUTED),
			Vector2(14, 228), Vector2(300, 14))
		var pid_edit := _line_edit(left, Vector2(14, 244), Vector2(200, 26), lobby_player_id, "玩家ID")
		pid_edit.name = "LobbyPlayerIdEdit"
		pid_edit.max_length = 16
		pid_edit.text_changed.connect(func(t: String): lobby_player_id = t)
		pid_edit.focus_exited.connect(func(): _lobby_save_profile())
		_add(left, _label("网页大厅由本站中继提供；对局由房主浏览器裁定。", 7.8, C_DIM),
			Vector2(14, 276), Vector2(390, 14))
	else:
		_add(left, _label("你的称呼（大厅与席位里显示的名字）", 8, C_MUTED),
			Vector2(14, 228), Vector2(300, 14))
		var pid_edit := _line_edit(left, Vector2(14, 244), Vector2(200, 26),
			lobby_player_id, LOBBY_PLAYER_DEFAULT)
		pid_edit.name = "LobbyPlayerIdEdit"
		pid_edit.max_length = 16
		pid_edit.text_changed.connect(func(t: String): lobby_player_id = t)
		pid_edit.focus_exited.connect(func(): _lobby_save_profile())
		_add(left, _label("安卓 / PC 跨平台互通", 8, C_AMBER),
			Vector2(224, 250), Vector2(176, 14))
		_add(left, _label("公开房或凭房号 / 邀请入席，开局由服务器裁判裁定。", 7.8, C_DIM),
			Vector2(14, 276), Vector2(390, 14))

	var right := _panel(page_root, Vector2(490, 78), Vector2(350, 300),
		_style(C_CARD2, C_LINE, 7))
	if lobby_client == null or not lobby_client.opened:
		var tip_text := "官方大厅尚未连接。\n点左侧“重新连接”自动连接内置服务器后即可浏览公开房。"
		if lobby_retry_at_ms > 0:
			tip_text = "正在重试连接大厅（第 %d/%d 次）…\n跨境链路丢包时首次握手常失败，程序会自动重来。" % [
				maxi(1, lobby_connect_attempt), LOBBY_CONNECT_MAX_ATTEMPTS]
		elif lobby_client != null:
			if lobby_client.last_error != "":
				tip_text = "连接失败：%s\n请检查网络后点左侧“重新连接”。" % lobby_client.last_error
			else:
				tip_text = "正在连接 %s:%s…\n连接后可浏览公开房、输入六位房号，或创建房间。" % [
					lobby_server_host, lobby_server_port]
		var tip := _label(tip_text, 10, C_MUTED)
		tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		tip.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_add(right, tip, Vector2(18, 92), Vector2(314, 100))
		return

	_add(right, _label("公开房", 8.5, C_MUTED), Vector2(14, 10), Vector2(60, 16))
	# 刷新只保留左侧那一个按钮（连接状态机与刷新合在同一位），这里不再重复；
	# 停留在大厅页时 _lobby_poll 会定时自动刷新公开房（见 LOBBY_AUTO_LIST_MS）。
	var rooms_sorted := _lobby_public_rooms_sorted()
	var page_count := maxi(1, int(ceil(float(rooms_sorted.size()) / float(LOBBY_ROOM_PAGE_SIZE))))
	lobby_rooms_page = clampi(lobby_rooms_page, 0, page_count - 1)
	if not rooms_sorted.is_empty():
		_add(right, _label("共 %d 个 · 等待中优先" % rooms_sorted.size(), 7.8, C_DIM),
			Vector2(66, 11), Vector2(170, 14))
	if page_count > 1:
		var prev_on := lobby_rooms_page > 0
		var prev_btn := _panel(right, Vector2(246, 6), Vector2(24, 18),
			_style(C_CARD2 if prev_on else C_INSET, C_LINE, 4))
		prev_btn.name = "LobbyRoomsPrev"
		var pl := _label("‹", 9, C_TEXT if prev_on else C_DIM)
		pl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_add(prev_btn, pl, Vector2.ZERO, prev_btn.size)
		if prev_on:
			_hit(prev_btn, func(): _lobby_rooms_set_page(lobby_rooms_page - 1))
		var page_label := _label("%d/%d" % [lobby_rooms_page + 1, page_count], 7.8, C_MUTED)
		page_label.name = "LobbyRoomsPage"
		page_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_add(right, page_label, Vector2(272, 8), Vector2(42, 14))
		var next_on := lobby_rooms_page < page_count - 1
		var next_btn := _panel(right, Vector2(316, 6), Vector2(24, 18),
			_style(C_CARD2 if next_on else C_INSET, C_LINE, 4))
		next_btn.name = "LobbyRoomsNext"
		var nl := _label("›", 9, C_TEXT if next_on else C_DIM)
		nl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_add(next_btn, nl, Vector2.ZERO, next_btn.size)
		if next_on:
			_hit(next_btn, func(): _lobby_rooms_set_page(lobby_rooms_page + 1))

	var y := 36.0
	if rooms_sorted.is_empty():
		_add(right, _label("暂无公开房；可创建房间或用房号加入", 8.5, C_DIM),
			Vector2(14, y), Vector2(320, 16))
		y += 24.0
	else:
		var page_start: int = lobby_rooms_page * LOBBY_ROOM_PAGE_SIZE
		for raw in rooms_sorted.slice(page_start, page_start + LOBBY_ROOM_PAGE_SIZE):
			var rd: Dictionary = raw
			var row := _panel(right, Vector2(10, y), Vector2(330, 40),
				_style(C_INSET, C_LINE, 5))
			var title := str(rd.get("name", "房间"))
			if bool(rd.get("hasPassword", false)):
				title += " · 需密码"
			var room_work := str(rd.get("workId", ""))
			var room_scen := str(rd.get("scenarioId", ""))
			var waiting := str(rd.get("state", "")) == "waiting"
			var title_label := _label(title, 9, C_TEXT)
			title_label.clip_text = true
			_add(row, title_label, Vector2(10, 3), Vector2(190, 16))
			var seats_dict: Dictionary = rd.get("seats", {})
			var used_seats := 0
			for sid in seats_dict.keys():
				if not (seats_dict[sid] as Dictionary).is_empty():
					used_seats += 1
			var meta := "%s · %s · %s/%s · %d/%d 人" % [
				_work_label(room_work),
				_scenario_label(room_work, room_scen),
				_work_side_name(room_work, str(rd.get("hostSide", ""))),
				_work_side_name(room_work, str(rd.get("guestSide", ""))),
				used_seats, seats_dict.size()]
			if not (rd.get("aiSides", {}) as Dictionary).is_empty():
				meta += " · 对手AI"
			var host_player := str(((rd.get("seats", {}) as Dictionary).get("a", {}) as Dictionary).get("player", ""))
			if host_player != "":
				meta += " · 房主 " + host_player
			var meta_label := _label(meta, 7.4, C_MUTED)
			meta_label.clip_text = true
			_add(row, meta_label, Vector2(10, 21), Vector2(236, 14))
			var own_room := lobby_token != "" and not lobby_room_data.is_empty() \
				and str(rd.get("code", "")) == str(lobby_room_data.get("code", ""))
			var join_caption := "加入" if waiting else "已开局"
			if own_room:
				join_caption = "回到"
			var join := _panel(row, Vector2(252, 8), Vector2(68, 24),
				_style(C_GREEN if (waiting or own_room) else C_INSET,
					C_GREEN_LINE if (waiting or own_room) else C_LINE, 5))
			var jl := _label(join_caption, 8.2,
				Color(0.92, 0.95, 0.89) if (waiting or own_room) else C_MUTED)
			jl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			_add(join, jl, Vector2.ZERO, join.size)
			if own_room:
				_hit(join, func(): _lobby_rejoin_room())
			elif waiting:
				var code := str(rd.get("code", ""))
				_hit(join, func(): _lobby_join_code(code))
			y += 42.0

	_add(right, _label("房号 / 密码加入" if _is_web() else "房号或邀请加入", 8.5, C_TEXT),
		Vector2(14, 206), Vector2(140, 14))
	var code_edit := _line_edit(right, Vector2(14, 222), Vector2(100, 24),
		lobby_code_input, "六位房号" if _is_web() else "房号/邀请")
	code_edit.text_changed.connect(func(t: String): lobby_code_input = t.strip_edges())
	var invite_edit := _line_edit(right, Vector2(122, 222), Vector2(128, 24),
		lobby_invite_input, "密码（可选）" if _is_web() else "私房邀请（可留空）")
	invite_edit.text_changed.connect(func(t: String): lobby_invite_input = t.strip_edges())
	var join_btn := _panel(right, Vector2(258, 222), Vector2(78, 24),
		_style(C_GREEN, C_GREEN_LINE, 5))
	var join_label := _label("加入", 8.5, Color(0.92, 0.95, 0.89))
	join_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_add(join_btn, join_label, Vector2.ZERO, join_btn.size)
	_hit(join_btn, func(): _lobby_join_code(lobby_code_input))

	var create_btn := _panel(right, Vector2(10, 258), Vector2(154, 30),
		_style(C_RED, C_RED_LINE, 5))
	var create_label := _label("创建房间 →", 9.5, Color(0.96, 0.91, 0.82))
	create_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_add(create_btn, create_label, Vector2.ZERO, create_btn.size)
	_hit(create_btn, func(): _goto("net_create"))
	var mine_btn := _panel(right, Vector2(176, 258), Vector2(160, 30),
		_style(C_CARD2, C_LINE, 5))
	var mine_label := _label("我的对局 →", 9.5, C_TEXT)
	mine_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_add(mine_btn, mine_label, Vector2.ZERO, mine_btn.size)
	_hit(mine_btn, func(): _goto("net_mine"))


func _render_net_create() -> void:
	_header("创建房间", "lobby", "联机大厅")
	_hint("先建房；作品、剧本和阵营进入等待室后再由房主选择。", Vector2(56, 52), 620.0)
	_init_lobby_create_pick()
	var panel := _panel(page_root, Vector2(56, 78), Vector2(784, 260),
		_style(C_CARD, C_LINE, 7))
	_add(panel, _label("房名", 8.5, C_TEXT), Vector2(18, 18), Vector2(80, 14))
	var name_edit := _line_edit(panel, Vector2(18, 36), Vector2(560, 30),
		lobby_create_name, "例如：周末好友局（留空自动命名）")
	name_edit.text_changed.connect(func(t: String): lobby_create_name = t)
	if _is_web():
		_add(panel, _label("房间密码（可选）", 8.5, C_TEXT), Vector2(600, 18), Vector2(160, 14))
		var pw_edit := _line_edit(panel, Vector2(600, 36), Vector2(160, 30),
			lobby_create_password, "留空则无密码")
		pw_edit.max_length = 32
		pw_edit.text_changed.connect(func(t: String): lobby_create_password = t.strip_edges())
	var pub_check := CheckBox.new()
	pub_check.text = "公开房（大厅列表可见；私房凭房号加入）" if _is_web() \
		else "公开房（大厅列表可见；私房凭邀请加入）"
	pub_check.button_pressed = lobby_create_public
	pub_check.add_theme_font_size_override("font_size", 9)
	pub_check.add_theme_color_override("font_color", C_TEXT)
	_add(panel, pub_check, Vector2(18, 82), Vector2(520, 28))
	pub_check.toggled.connect(func(on: bool): lobby_create_public = on)

	# 建房页只收房名和公开范围；作品/剧本/阵营统一在等待室配置，避免
	# 这里先让玩家选一遍、进房后又选一遍。
	var info := _panel(panel, Vector2(18, 126), Vector2(748, 74),
		_style(C_INSET, C_LINE, 5))
	info.name = "LobbyCreateInfo"
	_add(info, _label("进入等待室后再配置对局", 10, C_AMBER), Vector2(14, 8), Vector2(300, 18))
	_add(info, _label("房主可选作品、剧本、阵营；客机入席后自动同步。", 8.5, C_MUTED),
		Vector2(14, 28), Vector2(500, 16))
	var open_summary := _lobby_open_summary()
	if open_summary != "":
		_add(info, _label(open_summary, 7.8, C_DIM), Vector2(14, 48), Vector2(700, 16))
	var can_create := lobby_create_work != "" and lobby_create_scenario != ""
	if not can_create:
		_add(panel, _label("当前没有可联机的作品/剧本，暂时不能建房。", 8.5, C_RED_LINE),
			Vector2(18, 208), Vector2(500, 16))
	var create := _panel(panel, Vector2(590, 208), Vector2(176, 38),
		_style(C_GREEN if can_create else C_INSET,
			C_GREEN_LINE if can_create else C_LINE, 5))
	var cl := _label("创建并进入等待室", 9.5,
		Color(0.92, 0.95, 0.89) if can_create else C_MUTED)
	cl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_add(create, cl, Vector2.ZERO, create.size)
	if can_create:
		_hit(create, func(): _lobby_create_room())


## 建房页只给一行“当前哪些作品可联机”，具体剧本留给等待室。
func _lobby_open_summary() -> String:
	var names: Array = []
	for raw in _works:
		var wd: Dictionary = raw
		if not bool(wd.get("playable", false)):
			continue
		if not NetCaps.work_has_open_scenario(str(wd.get("id", "")),
				wd.get("scenarios", []) as Array):
			continue
		names.append(_work_label(str(wd.get("id", ""))))
	if names.is_empty():
		return ""
	return "当前可联机：" + " · ".join(names)


func _init_lobby_create_pick() -> void:
	var wd := _work_by_id(lobby_create_work)
	if wd.is_empty() or not bool(wd.get("playable", false)) \
			or not NetCaps.work_has_open_scenario(lobby_create_work,
				wd.get("scenarios", []) as Array):
		lobby_create_work = ""
		for w in _works:
			var candidate: Dictionary = w
			if bool(candidate.get("playable", false)) \
					and NetCaps.work_has_open_scenario(str(candidate.get("id", "")),
						candidate.get("scenarios", []) as Array):
				lobby_create_work = str(candidate.get("id", ""))
				break
		wd = _work_by_id(lobby_create_work)
	var scens: Array = wd.get("scenarios", [])
	if lobby_create_scenario == "" or _scenario_by_id(scens, lobby_create_scenario).is_empty() \
			or not bool(NetCaps.scenario_gate(lobby_create_work, lobby_create_scenario).get("ok", false)):
		lobby_create_scenario = ""
		for s in scens:
			var sc: Dictionary = s
			if bool(sc.get("playable", false)) \
					and bool(NetCaps.scenario_gate(lobby_create_work, str(sc.get("id", ""))).get("ok", false)):
				lobby_create_scenario = str(sc.get("id", ""))
				break
	# 阵营随作品变化：INS 是 allied/german，FJ 是 axis/allied，不能写死苏/德。
	var side_ids: Array = wd.get("sides", [])
	if side_ids.is_empty():
		side_ids = ["axis", "soviet"]
	if not side_ids.has(lobby_create_side):
		lobby_create_side = str(side_ids[0])


func _render_net_mine() -> void:
	_header("我的对局", "lobby", "%d 条记录" % lobby_matches.size())
	_hint("只保存本机最近在大厅加入过的对局与邀请；邀请过期后需向房主重发", Vector2(56, 52), 660.0)
	if lobby_matches.is_empty():
		_add(page_root, _label("还没有大厅对局记录。", 10, C_DIM),
			Vector2(56, 90), Vector2(700, 20))
		return
	var y := 82.0
	for raw in lobby_matches.slice(0, 6):
		var m: Dictionary = raw
		var row := _panel(page_root, Vector2(56, y), Vector2(784, 44),
			_style(C_CARD, C_LINE, 5))
		_add(row, _label(str(m.get("code", "")) + " · " + str(m.get("workId", "")) + "/" +
			str(m.get("scenarioId", "")), 9.5, C_TEXT), Vector2(12, 4), Vector2(400, 16))
		_add(row, _label(str(m.get("matchId", "")) + " · 席位 " + str(m.get("seat", "")) +
			" · " + Time.get_datetime_string_from_unix_time(int(m.get("at", 0))), 7.8, C_MUTED),
			Vector2(12, 22), Vector2(500, 14))
		var rejoin := _panel(row, Vector2(680, 8), Vector2(90, 26),
			_style(C_GREEN, C_GREEN_LINE, 5))
		var rl := _label("重连", 9, Color(0.92, 0.95, 0.89))
		rl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_add(rejoin, rl, Vector2.ZERO, rejoin.size)
		var record: Dictionary = m
		_hit(rejoin, func(): _lobby_reconnect(record))
		y += 48.0


func _lobby_reconnect(record: Dictionary) -> void:
	var invite := str(record.get("invite", ""))
	if invite == "":
		lobby_server_status = "这条记录没有可用邀请"
		_render()
		return
	lobby_match_seat = str(record.get("seat", ""))
	lobby_room_data = {"code": str(record.get("code", "")),
		"workId": str(record.get("workId", "")), "scenarioId": str(record.get("scenarioId", "")),
		"matchId": str(record.get("matchId", "")), "seats": {}, "state": "playing"}
	_lobby_begin_match(invite, record, str(record.get("resume", "")),
		_lobby_record_link_info(record))


func _lobby_sync_resume() -> void:
	if net_guest == null or net_guest.client == null:
		return
	var token := str(net_guest.client.auth.get("token", ""))
	if token == "":
		return
	var mid := str(net_guest.invite.get("matchId", ""))
	var changed := false
	for raw in lobby_matches:
		if raw is Dictionary and str((raw as Dictionary).get("matchId", "")) == mid:
			if str((raw as Dictionary).get("resume", "")) != token:
				(raw as Dictionary)["resume"] = token
				changed = true
	if changed:
		_lobby_write_matches()


func _lobby_write_matches() -> void:
	DirAccess.make_dir_recursive_absolute("user://net_lobby_client")
	var f := FileAccess.open("user://net_lobby_client/matches.json", FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(lobby_matches, "  "))
		f.close()


func _lobby_load_matches() -> void:
	lobby_matches = []
	var path := "user://net_lobby_client/matches.json"
	if not FileAccess.file_exists(path):
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	if parsed is Array:
		for raw in parsed:
			if raw is Dictionary:
				lobby_matches.append(raw)


func _lobby_record_match(match_data: Dictionary, invite: String) -> void:
	if invite == "":
		return
	var mid := str(match_data.get("matchId", ""))
	var seat := str(match_data.get("seat", lobby_match_seat))
	var code := str((lobby_room_data.get("code", "")))
	var resume := str(match_data.get("resume", ""))
	if resume == "" and net_guest != null:
		resume = str(net_guest.resume_token)
	var rec := {"matchId": mid, "code": code,
		"workId": str(match_data.get("workId", lobby_room_data.get("workId", ""))),
		"scenarioId": str(match_data.get("scenarioId", lobby_room_data.get("scenarioId", ""))),
		"seat": seat, "invite": invite, "resume": resume,
		"at": int(Time.get_unix_time_from_system())}
	var link_info := _lobby_record_link_info(match_data)
	if link_info.is_empty():
		link_info = _lobby_current_link_info(mid)
	if not link_info.is_empty():
		rec["lobbyHost"] = str(link_info.get("host", ""))
		rec["lobbyPort"] = int(link_info.get("port", 0))
		rec["lobbyCert"] = str(link_info.get("cert", ""))
		rec["lobbyCn"] = str(link_info.get("cn", "SCS Lobby"))
		rec["lobbyToken"] = str(link_info.get("token", ""))
	var next: Array = []
	for raw in lobby_matches:
		if raw is Dictionary and str((raw as Dictionary).get("matchId", "")) != mid:
			next.append(raw)
	next.push_front(rec)
	lobby_matches = next.slice(0, 8)
	_lobby_write_matches()


func _render_net_wait() -> void:
	_header("等待室", "lobby", "对局准备")
	var rd := lobby_room_data
	if rd.is_empty():
		_hint("还没有加入房间", Vector2(56, 52), 500.0)
		return
	var room_work := str(rd.get("workId", ""))
	var room_scen := str(rd.get("scenarioId", ""))
	var host_side := str(rd.get("hostSide", ""))
	var guest_side := str(rd.get("guestSide", ""))
	var seat_map: Dictionary = rd.get("seats", {})
	var my_seat: Dictionary = (seat_map.get(lobby_match_seat, {}) as Dictionary)
	var ai_sides: Dictionary = rd.get("aiSides", {})
	var guest_ai := ai_sides.has(guest_side)
	var is_host: bool = lobby_match_seat == "a" or bool(my_seat.get("host", false))
	var room_state := str(rd.get("state", "waiting"))
	var can_config: bool = is_host and room_state == "waiting"
	var per_side := maxi(1, int(rd.get("maxPerSide", 1)))
	var host_opt_hint := ""
	if is_host:
		host_opt_hint = "；房主可选择几V几与模式（PVP 真人 / PVE AI）"
	# 896×414 逻辑画布：下方还要放满 4 排席位、邀请条与状态行，头部压到 100 高、
	# 席位行压到 38 高（4 排共 180），整页底边不超过 414，手机与默认窗口都不裁切。
	_hint("房号 %s · %dV%d 共享指挥，同方任一人在线即可%s" % [
		str(rd.get("code", "")), per_side, per_side, host_opt_hint],
		Vector2(56, 42), 784.0)
	var head := _panel(page_root, Vector2(56, 62), Vector2(784, 100), _style(C_CARD, C_LINE, 7))
	_add(head, _label("房号", 8, C_MUTED), Vector2(18, 6), Vector2(60, 12))
	_add(head, _label(str(rd.get("code", "")), 23, C_TEXT), Vector2(16, 18), Vector2(220, 36))
	_add(head, _label(str(rd.get("name", "")), 11, C_AMBER), Vector2(260, 6), Vector2(300, 18))

	if can_config:
		var work_opt := _option(head, Vector2(260, 28), Vector2(170, 22), "WaitWorkOpt",
			"房主改作品；剧本和阵营会一起校验", 8.0)
		for w in _works:
			var wd: Dictionary = w
			if not bool(wd.get("playable", false)):
				continue
			if not NetCaps.work_has_open_scenario(str(wd.get("id", "")),
					wd.get("scenarios", []) as Array):
				continue
			work_opt.add_item("作品 · " + _work_label(str(wd.get("id", ""))))
			work_opt.set_item_metadata(work_opt.item_count - 1, str(wd.get("id", "")))
			if str(wd.get("id", "")) == room_work:
				work_opt.select(work_opt.item_count - 1)
		work_opt.item_selected.connect(func(i: int):
			_lobby_change_work(str(work_opt.get_item_metadata(i))))

		var scen_opt := _option(head, Vector2(438, 28), Vector2(170, 22), "WaitScenarioOpt",
			"房主改剧本；双方会重新准备", 8.0)
		for raw_scen in _lobby_scenario_options(room_work):
			var sd: Dictionary = raw_scen
			var sid := str(sd.get("id", ""))
			var shown := str(sd.get("nameZh", ""))
			if shown == "":
				shown = str(sd.get("name", sid))
			scen_opt.add_item("剧本 · %s %s" % [sid, shown])
			scen_opt.set_item_metadata(scen_opt.item_count - 1, sid)
			if sid == room_scen:
				scen_opt.select(scen_opt.item_count - 1)
		scen_opt.item_selected.connect(func(idx: int):
			var picked := str(scen_opt.get_item_metadata(idx))
			if picked != "" and picked != str(lobby_room_data.get("scenarioId", "")):
				_lobby_change_scenario(picked))

		var side_ids: Array = _work_by_id(room_work).get("sides", [])
		if side_ids.size() < 2:
			side_ids = ["axis", "soviet"]
		var side_opt := _option(head, Vector2(616, 28), Vector2(148, 22), "WaitSideOpt",
			"房主选阵营；对手自动执另一方", 8.0)
		for raw_sid in side_ids:
			var sid := str(raw_sid)
			side_opt.add_item("阵营 · " + _work_side_name(room_work, sid))
			side_opt.set_item_metadata(side_opt.item_count - 1, sid)
			if sid == host_side:
				side_opt.select(side_opt.item_count - 1)
		side_opt.item_selected.connect(func(idx: int):
			var picked := str(side_opt.get_item_metadata(idx))
			if picked != "" and picked != str(lobby_room_data.get("hostSide", "")):
				_lobby_change_side(picked))

		# 模式 = 真人对战（PVP）或对手方 AI 代打（联机 PVE，按难度分档）。
		var per_opt := _option(head, Vector2(260, 52), Vector2(170, 20), "WaitPerSideOpt",
			"每方人数：1V1 / 2V2 / 3V3 / 4V4（同方最多 4 人共享指挥）", 8.0)
		for n in range(1, 5):
			per_opt.add_item("人数 · %dV%d" % [n, n])
			per_opt.set_item_metadata(per_opt.item_count - 1, n)
			if n == per_side:
				per_opt.select(per_opt.item_count - 1)
		per_opt.item_selected.connect(func(idx: int):
			var picked := int(per_opt.get_item_metadata(idx))
			if picked != int(lobby_room_data.get("maxPerSide", 1)):
				_lobby_change_per_side(picked))
		var mode_opt := _option(head, Vector2(438, 52), Vector2(322, 20), "WaitModeOpt",
			"房主选对局模式：PVP 真人对战，或联机 PVE（AI 代打对手方，按难度分档）", 8.0)
		mode_opt.add_item("模式 · PVP 真人")
		mode_opt.set_item_metadata(0, "")
		for raw_diff in AiDifficultyScript.ORDER:
			var diff := str(raw_diff)
			mode_opt.add_item("模式 · PVE " + AiDifficultyScript.label(diff))
			mode_opt.set_item_metadata(mode_opt.item_count - 1, diff)
			if guest_ai and str(ai_sides.get(guest_side, "")) == diff:
				mode_opt.select(mode_opt.item_count - 1)
		if not guest_ai:
			mode_opt.select(0)
		mode_opt.item_selected.connect(func(idx: int):
			var picked := str(mode_opt.get_item_metadata(idx))
			var cur := str((lobby_room_data.get("aiSides", {}) as Dictionary).get(
				str(lobby_room_data.get("guestSide", "")), ""))
			if picked != cur:
				_lobby_set_ai(picked))
	else:
		_add(head, _label("作品 · " + _work_label(room_work), 8.5, C_TEXT),
			Vector2(260, 30), Vector2(170, 16))
		_add(head, _label("剧本 · " + _scenario_label(room_work, room_scen), 8.5, C_TEXT),
			Vector2(438, 30), Vector2(170, 16))
		_add(head, _label("你的阵营 · " + _work_side_name(room_work,
			str(my_seat.get("side", ""))), 8.5, C_TEXT),
			Vector2(616, 30), Vector2(148, 16))
		_add(head, _label("人数 · %dV%d" % [per_side, per_side], 8.5, C_TEXT),
			Vector2(260, 54), Vector2(170, 16))
		var mode_text := "模式 · PVP 真人"
		if guest_ai:
			mode_text = "模式 · PVE " + AiDifficultyScript.label(
				str(ai_sides.get(guest_side, "")))
		_add(head, _label(mode_text, 8.5, C_TEXT), Vector2(438, 54), Vector2(322, 16))

	var seat_name := _seat_title(lobby_match_seat, false)
	if seat_name == "":
		seat_name = "未入席"
	var seat_label := _label("你的席位 · " + seat_name + " · " +
		_work_side_name(room_work, str(my_seat.get("side", ""))), 8.0, C_TEXT)
	seat_label.clip_text = true
	_add(head, seat_label, Vector2(16, 60), Vector2(222, 14))
	# 联机等待室：玩家能看到自己的花色（与开局后算子角标同一套映射）。
	var seat_suits := _lobby_seat_suits(rd)
	var my_suit := int(seat_suits.get(lobby_match_seat, -1))
	if my_suit >= 0 and lobby_match_seat != "":
		var suit_badge = SuitBadgeScript.new()
		suit_badge.suit = my_suit
		suit_badge.name = "WaitMySuit"
		suit_badge.tooltip_text = "你的花色"
		_add(head, suit_badge, Vector2(240, 58), Vector2(18, 18))
	var proposal: Dictionary = rd.get("swapProposal", {})
	if not proposal.is_empty():
		var ph := _work_side_name(room_work, str(proposal.get("hostSide", "")))
		var pg := _work_side_name(room_work, str(proposal.get("guestSide", "")))
		if can_config:
			_add(head, _label("换边提议：房主 %s / 对方 %s，等待对方同意" % [ph, pg],
				8, C_AMBER), Vector2(260, 76), Vector2(340, 14))
			var cancel := _panel(head, Vector2(616, 74), Vector2(148, 20),
				_style(C_INSET, C_LINE, 5))
			cancel.name = "WaitCancelSide"
			var cl2 := _label("取消换边提议", 8, C_MUTED)
			cl2.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			_add(cancel, cl2, Vector2.ZERO, cancel.size)
			_hit(cancel, func(): _lobby_cancel_side_proposal())
		elif not is_host and lobby_match_seat.begins_with("b"):
			_add(head, _label("房主提议换边：房主 %s / 你 %s" % [ph, pg],
				8, C_AMBER), Vector2(260, 74), Vector2(280, 16))
			var yes := _panel(head, Vector2(548, 72), Vector2(64, 20),
				_style(C_GREEN, C_GREEN_LINE, 5))
			yes.name = "WaitSideAccept"
			var yl := _label("同意", 8.5, Color(0.92, 0.95, 0.89))
			yl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			_add(yes, yl, Vector2.ZERO, yes.size)
			_hit(yes, func(): _lobby_reply_side(true))
			var no := _panel(head, Vector2(618, 72), Vector2(64, 20),
				_style(C_INSET, C_LINE, 5))
			no.name = "WaitSideReject"
			var nl := _label("拒绝", 8.5, C_MUTED)
			nl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			_add(no, nl, Vector2.ZERO, no.size)
			_hit(no, func(): _lobby_reply_side(false))
	if can_config and proposal.is_empty() and _is_web() and not lobby_start_inflight \
			and _lobby_can_start(rd) and net_archive.exists(room_work, room_scen):
		var archive_btn := _panel(head, Vector2(616, 74), Vector2(148, 20),
			_style(C_CARD2, C_AMBER, 5))
		archive_btn.name = "WaitLoadArchive"
		var archive_label := _label("读联机档开局", 8.5, C_TEXT)
		archive_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_add(archive_btn, archive_label, Vector2.ZERO, archive_btn.size)
		_hit(archive_btn, func(): _web_lobby_start_match(true))

	# 席位表：左列房主方（a / a2..a4），右列对手方（b / b2..b4，或单个 AI 席）。
	# 席位槽由大厅按每方最多 4 席发，空槽显示“等待加入”，房主可逐席清空。
	var a_ids: Array = []
	var b_ids: Array = []
	for raw_sid in seat_map.keys():
		var sid_txt := str(raw_sid)
		if sid_txt.begins_with("a"):
			a_ids.append(sid_txt)
		elif sid_txt.begins_with("b"):
			b_ids.append(sid_txt)
	a_ids.sort()
	b_ids.sort()
	var seat_rows := 1 if guest_ai else b_ids.size()
	seat_rows = maxi(maxi(1, a_ids.size()), seat_rows)
	var seats_h: float = maxf(108.0, 8.0 + float(seat_rows) * 42.0 + 4.0)
	var seats := _panel(page_root, Vector2(56, 164), Vector2(500, seats_h), _style(C_CARD, C_LINE, 7))
	var my_side_wait := str(my_seat.get("side", ""))
	for i in a_ids.size():
		_wait_seat_row(seats, Vector2(10, 8 + i * 42), str(a_ids[i]), seat_map, room_work,
			can_config, seat_suits, my_side_wait)
	if guest_ai:
		var ai_row := _panel(seats, Vector2(256, 8), Vector2(234, 38), _style(C_INSET, C_LINE, 5))
		_add(ai_row, _label("对手 · AI（%s）" % AiDifficultyScript.label(ai_sides.get(guest_side, "")),
			8.5, C_TEXT), Vector2(8, 2), Vector2(218, 16))
		_add(ai_row, _label("由裁判进程代打 · 无需准备", 8, C_MUTED), Vector2(8, 19), Vector2(218, 14))
	else:
		for i in b_ids.size():
			_wait_seat_row(seats, Vector2(256, 8 + i * 42), str(b_ids[i]), seat_map, room_work,
				can_config, seat_suits, my_side_wait)

	var actions := _panel(page_root, Vector2(572, 164), Vector2(268, 108),
		_style(C_CARD2, C_LINE, 7))
	lobby_ready_on = bool(my_seat.get("ready", false))
	var ready := _panel(actions, Vector2(14, 8), Vector2(240, 28),
		_style(C_GREEN if lobby_ready_on else C_INSET, C_GREEN_LINE if lobby_ready_on else C_LINE, 5))
	var rl := _label("取消准备" if lobby_ready_on else "我准备好了", 9.5,
		Color(0.92, 0.95, 0.89) if lobby_ready_on else C_TEXT)
	rl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_add(ready, rl, Vector2.ZERO, ready.size)
	_hit(ready, func(): _lobby_set_ready(not lobby_ready_on))

	if is_host:
		if room_state == "playing":
			var host_guest_on: bool = _web_host_seats_joined()
			_add(actions, _label("已开局，等待对手入席…" if (_is_web() and not host_guest_on) \
				else "已开局，即将进入盘面…", 9, C_AMBER), Vector2(14, 44), Vector2(240, 20))
		else:
			var can_start: bool = _lobby_can_start(rd)
			var start := _panel(actions, Vector2(14, 42), Vector2(240, 28),
				_style(C_GREEN if can_start else C_INSET, C_GREEN_LINE if can_start else C_LINE, 5))
			var start_caption := "开局 →" if _is_web() else "开局并启动裁判"
			var start_label := start_caption if can_start \
				else ("正在开局…" if lobby_start_inflight else _lobby_start_hint(rd))
			var sl := _label(start_label, 9.5,
				Color(0.92, 0.95, 0.89) if can_start else C_MUTED)
			sl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			_add(start, sl, Vector2.ZERO, start.size)
			if can_start:
				_hit(start, func(): _lobby_start_match())
	else:
		_add(actions, _label(_lobby_guest_wait_hint(rd), 9, C_MUTED), Vector2(14, 44), Vector2(240, 20))

	var leave := _panel(actions, Vector2(14, 76), Vector2(240, 24),
		_style(C_INSET, C_LINE, 5))
	var ll := _label("关闭房间" if (_is_web() and is_host) else "离开房间", 8.5, C_MUTED)
	ll.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_add(leave, ll, Vector2.ZERO, leave.size)
	_hit(leave, func(): _lobby_leave_room())

	var invite_y: float = 164.0 + seats_h + 8.0
	var invite_panel := _panel(page_root, Vector2(56, invite_y), Vector2(784, 32),
		_style(C_INSET, C_LINE, 5))
	var room_code := str(rd.get("code", ""))
	var room_public := bool(rd.get("public", false))
	var invite_text := ""
	# 对手是 AI 时没有对手方席位可邀，私房邀请只能拉同方队友（a2..a4）进房共管。
	var invite_peer := "同方队友" if guest_ai else "对手"
	if is_host:
		if _is_web():
			if room_state == "playing":
				invite_text = "房号 %s · 已开局，等待对手入席…" % room_code
			else:
				invite_text = "房号 %s · %s凭房号（与密码）加入" % [room_code, invite_peer]
		elif room_public:
			# 公开房直接在大厅公开列表可见，不再显示“私房邀请生成中”的死文案。
			invite_text = "公开房 · 房号 %s · 已在大厅公开列表，可直接加入" % room_code
		else:
			# 桌面私房：邀请凭证与房号打包在“复制邀请”里，对方粘贴房号栏即可加入。
			var shown_invite := "已生成，点右侧“复制邀请”发给%s" % invite_peer
			if lobby_host_invite == "":
				shown_invite = "仅邀请房生成中…"
			invite_text = "私房邀请（复制给%s）：%s" % [invite_peer, shown_invite]
	else:
		if room_state == "playing":
			invite_text = "房号 %s · 已开局，正在进入盘面…" % room_code
		else:
			invite_text = "房号 %s · 等待房主开局" % room_code
	var invite_label := _label(invite_text, 8, C_MUTED)
	invite_label.clip_text = true
	_add(invite_panel, invite_label, Vector2(12, 7), Vector2(580, 18))
	var copy_btn := _panel(invite_panel, Vector2(600, 4), Vector2(80, 24),
		_style(C_CARD2, C_LINE, 5))
	copy_btn.name = "WaitCopyCode"
	var copy_label := _label("复制房号", 8.5, C_TEXT)
	copy_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_add(copy_btn, copy_label, Vector2.ZERO, copy_btn.size)
	_hit(copy_btn, func():
		DisplayServer.clipboard_set(str(rd.get("code", "")))
		lobby_server_status = "房号已复制")
	if is_host and not _is_web() and not room_public:
		var invite_btn := _panel(invite_panel, Vector2(687, 4), Vector2(85, 24),
			_style(C_CARD2, C_LINE, 5))
		invite_btn.name = "WaitCopyInvite"
		var il := _label("复制邀请", 8.5, C_TEXT)
		il.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_add(invite_btn, il, Vector2.ZERO, invite_btn.size)
		_hit(invite_btn, func():
			var share_text := _lobby_invite_share_text()
			if share_text == "":
				lobby_server_status = "私房邀请尚未生成，请稍候"
				return
			DisplayServer.clipboard_set(share_text)
			lobby_server_status = "私房邀请已复制（对方粘贴到房号栏即可）")
	net_status_label = _label(_lobby_wait_text(), 8.5, C_AMBER)
	net_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	# 自动换行的 Label 最小高约 24（预留两行），放在邀请条下 2px 处，底边 410 不超出 414。
	_add(page_root, net_status_label, Vector2(56, invite_y + 34.0), Vector2(784, 24))


## 等待室里的单个席位行（234×38）：标题行 + 阵营/在线，右侧准备状态；
## 自己的席位在等待阶段可点「换边」自选阵营；房主可点其他席位的「踢人」把人移出房间。
func _wait_seat_row(parent: Control, pos: Vector2, seat_id: String, seat_map: Dictionary,
		work_id: String, can_config: bool, seat_suits: Dictionary = {},
		my_side: String = "") -> void:
	var s: Dictionary = seat_map.get(seat_id, {})
	var row := _panel(parent, pos, Vector2(234, 38), _style(C_INSET, C_LINE, 5))
	var occupied: bool = not s.is_empty()
	var title := _seat_title(seat_id, seat_id == lobby_match_seat) + " · " + \
		(str(s.get("player", "")) if occupied else "空席")
	var title_label := _label(title, 8.5, C_TEXT)
	title_label.clip_text = true
	# 己方队友（不含自己，自己的角标在头部“你的席位”旁）显示同映射花色；
	# 对手席位不显示花色，与开局后花色仅己方可见一致。
	var show_mate_suit := occupied and seat_id != lobby_match_seat \
		and my_side != "" and str(s.get("side", "")) == my_side \
		and seat_suits.has(seat_id)
	# 标题占 8..162（有花色角标时让出 164..180），右侧 188 起是“换边/踢人”按钮区。
	_add(row, title_label, Vector2(8, 2), Vector2(154 if show_mate_suit else 176, 16))
	if show_mate_suit:
		var suit_badge = SuitBadgeScript.new()
		suit_badge.suit = int(seat_suits[seat_id])
		suit_badge.name = "WaitSeatSuit_" + seat_id
		suit_badge.tooltip_text = "队友花色"
		_add(row, suit_badge, Vector2(164, 1), Vector2(16, 16))
	var side_txt := _work_side_name(work_id, str(s.get("side", "")))
	if side_txt == "":
		side_txt = "空席"
	var online_txt := "在线" if bool(s.get("online", false)) else "离线"
	if not occupied:
		online_txt = "等待加入"
	_add(row, _label(side_txt + " · " + online_txt, 8, C_MUTED), Vector2(8, 19), Vector2(124, 14))
	if occupied:
		var ready_on := bool(s.get("ready", false))
		var st := _label("已准备" if ready_on else "未准备", 8, C_GREEN_LINE if ready_on else C_MUTED)
		st.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		_add(row, st, Vector2(132, 19), Vector2(54, 14))
		if seat_id == lobby_match_seat and _lobby_can_switch_side(seat_id):
			var sw := _panel(row, Vector2(188, 10), Vector2(40, 18), _style(C_CARD2, C_LINE, 4))
			sw.name = "WaitSwitch_" + seat_id
			var swl := _label("换边", 7.5, C_AMBER)
			swl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			_add(sw, swl, Vector2.ZERO, sw.size)
			_hit(sw, func():
				if seat_id == "a":
					_lobby_swap_sides()
				else:
					_lobby_switch_side())
		elif can_config and seat_id != "a":
			var kick := _panel(row, Vector2(188, 10), Vector2(40, 18), _style(C_CARD2, C_LINE, 4))
			kick.name = "WaitKick_" + seat_id
			var kl := _label("踢人", 7.5, C_AMBER)
			kl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			_add(kick, kl, Vector2.ZERO, kick.size)
			_hit(kick, func(): _lobby_kick_guest(seat_id))


## 自己的席位能否自选换边：等待阶段、非房主时，对面阵营不是 AI 且还有空席位。
## 房主自己走 _lobby_swap_sides() 的整队换边（有真人对家时仍需对方同意）。
## 等待室玩家花色：已入席人类席位按席位号排序，依次 0♠ 1♥ 2♣ 3♦，
## 与裁判开局后给算子标的映射一致（AI 方不占席位，不参与排序）。
func _lobby_seat_suits(rd: Dictionary) -> Dictionary:
	var seats: Dictionary = rd.get("seats", {})
	var keys: Array = []
	for raw in seats.keys():
		if not (seats[raw] as Dictionary).is_empty():
			keys.append(str(raw))
	keys.sort()
	var out := {}
	for i in keys.size():
		out[keys[i]] = i % 4
	return out


func _lobby_can_switch_side(seat_id: String) -> bool:
	if lobby_token == "" or str(lobby_room_data.get("state", "")) != "waiting":
		return false
	if seat_id == "" or seat_id != lobby_match_seat:
		return false
	if seat_id == "a":
		return true
	var seats: Dictionary = lobby_room_data.get("seats", {})
	var my_seat: Dictionary = seats.get(seat_id, {})
	if my_seat.is_empty():
		return false
	var my_side := str(my_seat.get("side", ""))
	var host_side := str(lobby_room_data.get("hostSide", ""))
	var guest_side := str(lobby_room_data.get("guestSide", ""))
	var target_side := guest_side if my_side == host_side else host_side
	if target_side == "" or target_side == my_side:
		return false
	if (lobby_room_data.get("aiSides", {}) as Dictionary).has(target_side):
		return false
	var target_prefix := "a" if target_side == host_side else "b"
	for raw_slot in seats.keys():
		var slot := str(raw_slot)
		if slot == "a" or not slot.begins_with(target_prefix):
			continue
		if (seats[raw_slot] as Dictionary).is_empty():
			return true
	return false


## 席位短名：a=房主 A；a2..=队友 A2…；b=客席 B；b2..=对手 B2…。
func _seat_title(seat_id: String, mine: bool) -> String:
	var base := ""
	if seat_id == "a":
		base = "房主 A"
	elif seat_id.begins_with("a"):
		base = "队友 " + seat_id.to_upper()
	elif seat_id == "b":
		base = "客席 B"
	elif seat_id.begins_with("b"):
		base = "对手 " + seat_id.to_upper()
	if base == "":
		return ""
	if mine:
		return "你 · " + base
	return base


## 等待室开局条件（与大厅 start_match 一致）：对手方是 AI 时免在座；
## 其余已入席的玩家席位全部在线且已准备，且没有待同意的换边提议。
## 开局按钮不可用时的具体挡因：别让玩家对着“所有玩家在线且准备后开局”猜
## 现在到底是等对手、等房主准备、等别人准备，还是换边提议没人答。
func _lobby_start_hint(rd: Dictionary) -> String:
	if str(rd.get("state", "")) != "waiting":
		return "等待开局…"
	if not (rd.get("swapProposal", {}) as Dictionary).is_empty():
		return "换边提议等待对方回应"
	var seats: Dictionary = rd.get("seats", {})
	var ai: Dictionary = rd.get("aiSides", {})
	var host_side := str(rd.get("hostSide", ""))
	var guest_side := str(rd.get("guestSide", ""))
	var host_ready := false
	var host_online := false
	var guest_humans := 0
	var other_unready := 0
	for seat_id in seats.keys():
		var s: Dictionary = seats[seat_id]
		if s.is_empty():
			continue
		var side := str(s.get("side", ""))
		if ai.has(side):
			continue
		if str(seat_id) == "a" or bool(s.get("host", false)):
			host_ready = bool(s.get("ready", false))
			host_online = bool(s.get("online", false))
			continue
		if side == guest_side:
			guest_humans += 1
		if not bool(s.get("ready", false)) or not bool(s.get("online", false)):
			other_unready += 1
	if not ai.has(guest_side) and guest_humans == 0:
		return "等待对手加入"
	if not host_online:
		return "你不在线，请重新进入房间"
	if not host_ready:
		return "准备好后才能开局"
	if other_unready > 0:
		return "等待其他玩家准备"
	return "所有玩家在线且准备后开局"


## 客席在等待室按钮位显示的状态：等待房主准备 / 等待回应换边 / 自己先准备。
func _lobby_guest_wait_hint(rd: Dictionary) -> String:
	if not (rd.get("swapProposal", {}) as Dictionary).is_empty():
		return "等待你回应换边提议…" if lobby_match_seat.begins_with("b") else "等待对方回应换边提议…"
	var seats: Dictionary = rd.get("seats", {})
	var my_seat: Dictionary = seats.get(lobby_match_seat, {})
	if not my_seat.is_empty() and not bool(my_seat.get("ready", false)):
		return "准备后等待房主开局…"
	var host_seat: Dictionary = seats.get("a", {})
	if not host_seat.is_empty() and not bool(host_seat.get("ready", false)):
		return "等待房主准备…"
	return "等待房主开局…"


func _lobby_can_start(rd: Dictionary) -> bool:
	if lobby_start_inflight or str(rd.get("state", "")) != "waiting":
		return false
	if not (rd.get("swapProposal", {}) as Dictionary).is_empty():
		return false
	var seats: Dictionary = rd.get("seats", {})
	var ai: Dictionary = rd.get("aiSides", {})
	var host_side := str(rd.get("hostSide", ""))
	var guest_side := str(rd.get("guestSide", ""))
	var host_humans := 0
	var guest_humans := 0
	for seat_id in seats.keys():
		var s: Dictionary = seats[seat_id]
		if s.is_empty():
			continue
		var side := str(s.get("side", ""))
		if ai.has(side):
			continue
		if side == host_side:
			host_humans += 1
		elif side == guest_side:
			guest_humans += 1
		if not bool(s.get("ready", false)) or not bool(s.get("online", false)):
			return false
	if host_humans == 0:
		return false
	if not ai.has(guest_side) and guest_humans == 0:
		return false
	return true


func _work_label(id: String) -> String:
	var wd := _work_by_id(id)
	if wd.is_empty():
		return id
	var shown := str(wd.get("nameZh", ""))
	if shown == "":
		shown = str(wd.get("name", id))
	return shown


func _scenario_label(work_id: String, scenario_id: String) -> String:
	var sd := _scenario_by_id(_work_by_id(work_id).get("scenarios", []), scenario_id)
	var shown := str(sd.get("nameZh", ""))
	if shown == "":
		shown = str(sd.get("name", ""))
	if shown == "":
		return scenario_id
	return "%s（%s）" % [shown, scenario_id]


func _lobby_scenario_options(work_id: String) -> Array:
	var out: Array = []
	if work_id == "":
		return out
	var current := str(lobby_room_data.get("scenarioId", ""))
	for raw in _work_by_id(work_id).get("scenarios", []):
		if not raw is Dictionary:
			continue
		var s: Dictionary = raw
		var sid := str(s.get("id", ""))
		if sid == "":
			continue
		if not bool(NetCaps.scenario_gate(work_id, sid).get("ok", false)) and sid != current:
			continue
		if bool(s.get("playable", false)) or sid == current:
			out.append(s)
	return out


func _lobby_change_work(work_id: String) -> void:
	if lobby_client == null or lobby_token == "" or lobby_match_seat != "a":
		return
	if str(lobby_room_data.get("state", "")) != "waiting":
		return
	if work_id == "" or work_id == str(lobby_room_data.get("workId", "")):
		return
	var wd := _work_by_id(work_id)
	if wd.is_empty():
		return
	if not NetCaps.work_has_open_scenario(work_id, wd.get("scenarios", []) as Array):
		var why := "该作品暂无开放的联机剧本"
		for raw in wd.get("scenarios", []):
			var probe: Dictionary = raw
			var g: Dictionary = NetCaps.scenario_gate(work_id, str(probe.get("id", "")))
			if not bool(g.get("ok", true)):
				why = str(g.get("reason", why))
				break
		lobby_server_status = why
		# 错误提示由 _process 原地刷到状态行，不重建整页：重建会让正在操作的下拉消失。
		return
	var default_scen := str(wd.get("defaultScenario", ""))
	var scenario := ""
	for raw in wd.get("scenarios", []):
		var sd: Dictionary = raw
		if bool(sd.get("playable", false)) and str(sd.get("id", "")) == default_scen \
				and bool(NetCaps.scenario_gate(work_id, default_scen).get("ok", false)):
			scenario = default_scen
			break
	if scenario == "":
		for raw in wd.get("scenarios", []):
			var sd_any: Dictionary = raw
			if bool(sd_any.get("playable", false)) \
					and bool(NetCaps.scenario_gate(work_id, str(sd_any.get("id", ""))).get("ok", false)):
				scenario = str(sd_any.get("id", ""))
				break
	if scenario == "":
		lobby_server_status = "该作品没有可玩的联机剧本"
		return
	var side_ids: Array = wd.get("sides", [])
	var side := str(lobby_room_data.get("hostSide", ""))
	if side_ids.size() < 2:
		side_ids = ["axis", "soviet"]
	if not side_ids.has(side):
		# 旧阵营 id 不在新作品里时按同阵营语义映射（soviet ↔ allied、axis ↔ german），
		# 不能直接落到新作品第一方导致自己站到对手那边。
		side = _resolve_player_side(work_id, side)
	if not side_ids.has(side):
		side = str(side_ids[0])
	_lobby_apply_config(work_id, scenario, side, _lobby_ai_difficulty(),
		_other_side_for(work_id, side))


func _lobby_ai_difficulty() -> String:
	var guest_side := str(lobby_room_data.get("guestSide", ""))
	if guest_side == "":
		return ""
	return str((lobby_room_data.get("aiSides", {}) as Dictionary).get(guest_side, ""))


func _lobby_apply_config(work_id: String, scenario_id: String, host_side: String,
		ai_diff: String = "", ai_guest: String = "") -> void:
	if lobby_client == null or lobby_token == "" or lobby_match_seat != "a":
		return
	var digest := str(ContentManifest.build(work_id, scenario_id).get("digest", ""))
	if digest == "":
		lobby_server_status = "当前作品/剧本没有可用的内容摘要"
		return
	var patch := {"workId": work_id, "scenarioId": scenario_id,
		"contentDigest": digest, "hostSide": host_side}
	# 改作品/剧本时把当前 PVE 模式一起带过去（AI 跟到新作品的对手方），避免掉回 PVP。
	if ai_diff != "" and ai_guest != "":
		patch["aiSides"] = {ai_guest: ai_diff}
	var rev := int(lobby_room_data.get("rev", -1))
	var req: String = lobby_client.update_room(lobby_token, patch, rev)
	lobby_update_intent = "work" if req != "" else ""
	_lobby_track(req, "update")
	if req != "":
		_lobby_remember_update(req, "work", work_id, rev)
		lobby_server_status = "正在更改作品与剧本…"
	# 不发 _render：等服务器 room_info 回包再重建一次，避免选完就整页闪一下。


func _lobby_change_side(side: String) -> void:
	if lobby_client == null or lobby_token == "" or lobby_match_seat != "a":
		return
	if str(lobby_room_data.get("state", "")) != "waiting":
		return
	var work_id := str(lobby_room_data.get("workId", ""))
	var side_ids: Array = _work_by_id(work_id).get("sides", [])
	if not side_ids.has(side):
		return
	if side == str(lobby_room_data.get("hostSide", "")):
		return
	var rev := int(lobby_room_data.get("rev", -1))
	var guest_present: bool = _lobby_has_other_players()
	var req: String = lobby_client.update_room(lobby_token, {"hostSide": side}, rev)
	lobby_update_intent = "side_propose" if guest_present else "side"
	_lobby_track(req, "update")
	if req != "":
		_lobby_remember_update(req, "side", side, rev)
		lobby_server_status = "正在发出换边提议…" if guest_present else "正在更改阵营…"
	# 等 room_info 回包再重建。


func _lobby_cancel_side_proposal() -> void:
	if lobby_client == null or lobby_token == "" or lobby_match_seat != "a":
		return
	if (lobby_room_data.get("swapProposal", {}) as Dictionary).is_empty():
		return
	var rev := int(lobby_room_data.get("rev", -1))
	var host_side := str(lobby_room_data.get("hostSide", ""))
	var req: String = lobby_client.update_room(lobby_token, {"hostSide": host_side}, rev)
	lobby_update_intent = "side_cancel" if req != "" else ""
	_lobby_track(req, "update")
	if req != "":
		_lobby_remember_update(req, "side_cancel", "", rev)
		lobby_server_status = "正在取消换边提议…"
	# 等 room_info 回包再重建。


func _lobby_reply_side(accept: bool) -> void:
	if lobby_client == null or lobby_token == "" or not lobby_match_seat.begins_with("b"):
		return
	if (lobby_room_data.get("swapProposal", {}) as Dictionary).is_empty():
		return
	lobby_side_reply_accept = accept
	var rev := int(lobby_room_data.get("rev", -1))
	var req: String = lobby_client.reply_side(lobby_token, accept, rev)
	_lobby_track(req, "side_reply")
	if req != "":
		_lobby_remember_update(req, "side_reply", accept, rev)
		lobby_server_status = "正在回应换边提议…"
	# 等 room_info 回包再重建。


func _lobby_change_scenario(scenario_id: String) -> void:
	if lobby_client == null or lobby_token == "" or lobby_match_seat != "a":
		return
	if str(lobby_room_data.get("state", "")) != "waiting":
		return
	if scenario_id == "" or scenario_id == str(lobby_room_data.get("scenarioId", "")):
		return
	var work_id := str(lobby_room_data.get("workId", ""))
	var digest := str(ContentManifest.build(work_id, scenario_id).get("digest", ""))
	if work_id == "" or digest == "":
		lobby_server_status = "当前剧本没有可用的内容摘要"
		# 这个函数由等待室的 OptionButton 直接触发，不重建整页，等 room_info 纠正。
		return
	var patch := {"scenarioId": scenario_id, "contentDigest": digest}
	# 改剧本保留当前 PVE 模式，不因一次布局更新掉回 PVP。
	var ai_diff := _lobby_ai_difficulty()
	var guest_side := str(lobby_room_data.get("guestSide", ""))
	if ai_diff != "" and guest_side != "":
		patch["aiSides"] = {guest_side: ai_diff}
	var rev := int(lobby_room_data.get("rev", -1))
	var req: String = lobby_client.update_room(lobby_token, patch, rev)
	lobby_update_intent = "scenario" if req != "" else ""
	_lobby_track(req, "update")
	if req != "":
		_lobby_remember_update(req, "scenario", scenario_id, rev)
		lobby_server_status = "正在更改剧本…"
	# 等 room_info 回包再重建。


## 房主在等待室改每方人数（1V1 / 2V2 / 3V3 / 4V4），网页与桌面大厅同口径。
func _lobby_change_per_side(n: int) -> void:
	if lobby_client == null or lobby_token == "" or lobby_match_seat != "a":
		return
	if str(lobby_room_data.get("state", "")) != "waiting":
		return
	if n < 1 or n > 4:
		return
	if n == int(lobby_room_data.get("maxPerSide", 1)):
		return
	var rev := int(lobby_room_data.get("rev", -1))
	var req: String = lobby_client.update_room(lobby_token, {"maxPerSide": n}, rev)
	lobby_update_intent = "per_side" if req != "" else ""
	_lobby_track(req, "update")
	if req != "":
		_lobby_remember_update(req, "per_side", n, rev)
		lobby_server_status = "正在更改对局人数…"
	# 等 room_info 回包再重建。


func _lobby_rtt_text() -> String:
	if lobby_client == null or not lobby_client.opened:
		return ""
	if lobby_rtt_ms < 0:
		return "往返测量中"
	var quality := "良好" if lobby_rtt_ms <= 80 else ("一般" if lobby_rtt_ms <= 200 else "较差")
	return "往返 %d ms · %s" % [lobby_rtt_ms, quality]


func _lobby_wait_text() -> String:
	var match_error := str(lobby_room_data.get("matchError", ""))
	if match_error != "":
		return "裁判：" + match_error
	if net_guest != null:
		match str(net_guest.status):
			"connecting": return "裁判：连接中…"
			"joining": return "裁判：已连上，正在入席…"
			"ready": return "裁判：已就绪"
			"reconnecting": return "裁判：断线重连中…"
			"error": return "裁判：失败 · " + str(net_guest.error)
	var text := lobby_server_status
	var rtt := _lobby_rtt_text()
	if rtt != "":
		text += " · " + rtt
	return text


## 内置默认大厅（data/net/default_lobby.json）：启动即填好地址、端口与证书，
## 玩家在联机大厅点“连接服务器”即可一键直连。
func _lobby_load_default_server() -> void:
	lobby_default_server = {}
	lobby_default_fallbacks = []
	if not FileAccess.file_exists(DEFAULT_LOBBY_INFO_PATH):
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(DEFAULT_LOBBY_INFO_PATH))
	if not parsed is Dictionary:
		return
	var info: Dictionary = parsed
	var main := _lobby_parse_server_entry(info, "SCS 官方大厅")
	if main.is_empty():
		return
	lobby_default_server = main
	var raws = info.get("fallbacks", [])
	if raws is Array:
		for raw in raws:
			if not raw is Dictionary:
				continue
			var fb := _lobby_parse_server_entry(raw, "SCS 备用大厅")
			if fb.is_empty():
				continue
			if str(fb.get("host", "")) == str(main.get("host", "")) \
					and int(fb.get("port", 0)) == int(main.get("port", 0)):
				continue
			lobby_default_fallbacks.append(fb)
	_lobby_apply_server(lobby_default_server)


## 解析一条大厅入口：host/port/certPem/commonName。
## certPem 允许留空——公有 CA 入口（Cloudflare 隧道）没有可固定的自签证书，
## 这类入口改走系统根证书链校验，只有自签直连才需要 PEM。
func _lobby_parse_server_entry(info: Dictionary, fallback_name: String) -> Dictionary:
	var host := str(info.get("host", info.get("commonName", ""))).strip_edges()
	var port := int(info.get("port", 443))
	var cert := str(info.get("certPem", info.get("cert", ""))).strip_edges()
	var cn := str(info.get("commonName", info.get("cn", host))).strip_edges()
	if host == "" or port <= 0:
		return {}
	return {
		"name": str(info.get("name", fallback_name)),
		"host": host, "port": port, "cert": cert, "cn": cn,
	}
	_lobby_apply_server(lobby_default_server)


func _lobby_apply_server(server: Dictionary) -> void:
	lobby_server_host = str(server.get("host", ""))
	lobby_server_port = str(int(server.get("port", 7799)))
	lobby_server_cert = str(server.get("cert", ""))
	lobby_server_cn = str(server.get("cn", "SCS Lobby"))


## 按重试次数挑入口：主入口连打 LOBBY_ENTRY_ATTEMPTS_PER_ENTRY 次不成就换备用，
## 备用用尽再从主入口重来。
func _lobby_pick_entry(attempt: int) -> Dictionary:
	var entries: Array = []
	if not lobby_default_server.is_empty():
		entries.append(lobby_default_server)
	for fb in lobby_default_fallbacks:
		if fb is Dictionary:
			entries.append(fb)
	if entries.is_empty():
		return {}
	var step: int = int(maxi(1, attempt) - 1) / LOBBY_ENTRY_ATTEMPTS_PER_ENTRY
	var idx: int = step % entries.size()
	return entries[idx]


## 当前地址是否属于内置入口（主入口或任一备用）：属于就说明"这不是玩家自填的服务器"，
## 切页时不该把它当成自定义连接保留，也不该把它当成外来地址覆盖掉。
func _lobby_is_builtin_entry(host: String, port: int) -> bool:
	var want_host := host.strip_edges()
	if want_host == "":
		return false
	if not lobby_default_server.is_empty() \
			and want_host == str(lobby_default_server.get("host", "")) \
			and port == int(lobby_default_server.get("port", 0)):
		return true
	for fb in lobby_default_fallbacks:
		if fb is Dictionary \
				and want_host == str(fb.get("host", "")) \
				and port == int(fb.get("port", 0)):
			return true
	return false


## 统一联机大厅：进入即自动应用内置官方服务器（地址/端口/证书）并开始连接。
## 已连同一大厅时不重复握手，只刷新公开房列表。
func _lobby_connect_default(render_now: bool = true) -> void:
	if lobby_default_server.is_empty():
		lobby_server_status = "未内置默认服务器，无法自动连接"
		if page != "lobby" and page != "net_server":
			page = "lobby"
		if render_now:
			_render()
		return
	var same: bool = _lobby_is_builtin_entry(lobby_server_host, int(lobby_server_port))
	var already: bool = lobby_client != null and lobby_client.opened and same
	var inflight: bool = lobby_client != null and not lobby_client.opened and same \
		and lobby_connect_ms > 0 and lobby_client.last_error == ""
	if not already and not inflight:
		_lobby_apply_server(lobby_default_server)
		lobby_connect_auto_retry = true
		lobby_connect_attempt = 1
		_lobby_open_connection(false)
	if page != "lobby" and page != "net_server":
		page = "lobby"
	if already and lobby_server_welcomed:
		_lobby_list_rooms()
	if render_now:
		_render()


func _lobby_reconnect_default() -> void:
	lobby_connect_auto_retry = false
	lobby_connect_attempt = 0
	_lobby_disconnect()
	if lobby_default_server.is_empty():
		lobby_server_status = "未内置默认服务器，无法自动连接"
		_render()
		return
	_lobby_connect_default(true)


func _lobby_load_servers() -> void:
	var path := "user://scs_lobby_servers.json"
	lobby_servers = []
	if not FileAccess.file_exists(path):
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not parsed is Array:
		return
	for raw in parsed:
		if not raw is Dictionary:
			continue
		var p: Dictionary = raw
		var host := str(p.get("host", "")).strip_edges()
		var port := int(p.get("port", 0))
		var cert := str(p.get("cert", "")).strip_edges()
		if host == "" or port <= 0 or cert == "":
			continue
		if not lobby_default_server.is_empty() \
				and host == str(lobby_default_server.get("host", "")) \
				and port == int(lobby_default_server.get("port", 0)):
			continue
		lobby_servers.append({"host": host, "port": port, "cert": cert,
			"cn": str(p.get("cn", "SCS Lobby"))})
		if lobby_servers.size() >= 8:
			break


func _lobby_save_server(host: String, port: int, cert_pem: String,
		common_name: String) -> void:
	var cert := cert_pem.strip_edges()
	if host.strip_edges() == "" or port <= 0 or cert == "":
		return
	if not lobby_default_server.is_empty() \
			and host.strip_edges() == str(lobby_default_server.get("host", "")) \
			and port == int(lobby_default_server.get("port", 0)):
		return
	var entry := {"host": host.strip_edges(), "port": port, "cert": cert,
		"cn": common_name}
	var rest: Array = []
	for raw in lobby_servers:
		var p: Dictionary = raw
		if str(p.get("host", "")) == entry["host"] and int(p.get("port", 0)) == port:
			continue
		rest.append(p)
	rest.push_front(entry)
	lobby_servers = rest.slice(0, 8)
	var path := "user://scs_lobby_servers.json"
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify(lobby_servers, "  "))
	f.close()


## 玩家称呼清洗：去首尾空白与换行，限 16 字，空则回默认“指挥官”。
func _lobby_clean_player(raw: String) -> String:
	var t := raw.strip_edges().replace("\n", " ").replace("\r", " ")
	if t.length() > 16:
		t = t.substr(0, 16)
	return t if t != "" else LOBBY_PLAYER_DEFAULT


func _lobby_player_name() -> String:
	return _lobby_clean_player(lobby_player_id)


func _lobby_load_profile() -> void:
	if not FileAccess.file_exists(LOBBY_PROFILE_PATH):
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(LOBBY_PROFILE_PATH))
	if parsed is Dictionary:
		lobby_player_id = _lobby_clean_player(str((parsed as Dictionary).get("player", "")))


func _lobby_save_profile() -> void:
	lobby_player_id = _lobby_player_name()
	var f := FileAccess.open(LOBBY_PROFILE_PATH, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify({"player": lobby_player_id}))
	f.close()


## 公开房排序：等待中的房排前，同组按房号稳定排序；只影响页面展示不改正本。
func _lobby_public_rooms_sorted() -> Array:
	var out: Array = lobby_rooms.duplicate()
	out.sort_custom(func(a, b):
		var aw := str((a as Dictionary).get("state", "")) == "waiting"
		var bw := str((b as Dictionary).get("state", "")) == "waiting"
		if aw != bw:
			return aw
		return str((a as Dictionary).get("code", "")) < str((b as Dictionary).get("code", "")))
	return out


func _lobby_rooms_set_page(next_page: int) -> void:
	var sorted_rooms := _lobby_public_rooms_sorted()
	var page_count := maxi(1, int(ceil(float(sorted_rooms.size()) / float(LOBBY_ROOM_PAGE_SIZE))))
	lobby_rooms_page = clampi(next_page, 0, page_count - 1)
	_render()


## 桌面私房邀请串：一条文本同时带房号与一次性邀请凭证（SCS-LOBBY:<房号>:<凭证>）。
func _lobby_invite_share_text() -> String:
	var code := str(lobby_room_data.get("code", "")).strip_edges()
	var token := lobby_host_invite.strip_edges()
	if code == "" or token == "":
		return ""
	return "%s%s:%s" % [LOBBY_INVITE_PREFIX, code, token]


## 解析房号栏 / 邀请栏：整条邀请串粘在任意一栏都能拆出房号与凭证；
## 老用法（房号 + 单独邀请凭证）原样保留。
func _lobby_parse_invite(code_raw: String, invite_raw: String) -> Dictionary:
	var code := code_raw.strip_edges()
	var invite := invite_raw.strip_edges()
	# 房号栏自带的整条邀请串优先解析；否则看邀请栏的整条邀请串，
	# 但显式房号（手填或点公开房“加入”）优先于邀请栏里的房号。
	var code_embedded := _lobby_split_invite(code)
	if not code_embedded.is_empty():
		return code_embedded
	var invite_embedded := _lobby_split_invite(invite)
	if not invite_embedded.is_empty():
		# 显式房号（手填或点公开房“加入”）优先：邀请栏里若是别的房的旧邀请串就忽略，
		# 只有房号栏为空或两者房号一致时才采用邀请串里的房号/凭证。
		if code == "" or str(invite_embedded.get("code", "")) == code:
			return invite_embedded
		return {"code": code, "invite": ""}
	return {"code": code, "invite": invite}


## 从一条文本里拆出 `SCS-LOBBY:<房号>:<凭证>`；不含前缀或格式不全返回 {}。
func _lobby_split_invite(text: String) -> Dictionary:
	var at := text.find(LOBBY_INVITE_PREFIX)
	if at < 0:
		return {}
	var body := text.substr(at + LOBBY_INVITE_PREFIX.length()).strip_edges()
	var stop := body.find(" ")
	if stop >= 0:
		body = body.substr(0, stop)
	var parts := body.split(":", true, 1)
	if parts.size() == 2 and str(parts[0]).strip_edges() != "":
		return {"code": str(parts[0]).strip_edges(), "invite": str(parts[1]).strip_edges()}
	return {}


## 等待室收到房主改配置时给其他席位的提示文案（只报配置变化，不报准备状态变化）。
func _lobby_room_change_note(old_room: Dictionary, new_room: Dictionary) -> String:
	if str(old_room.get("workId", "")) != str(new_room.get("workId", "")):
		return "房主更换了作品与剧本，请重新准备"
	if str(old_room.get("scenarioId", "")) != str(new_room.get("scenarioId", "")):
		return "房主更换了剧本，请重新准备"
	if int(old_room.get("maxPerSide", 1)) != int(new_room.get("maxPerSide", 1)):
		return "房主更改了对局人数，请重新准备"
	if JSON.stringify(old_room.get("aiSides", {})) != JSON.stringify(new_room.get("aiSides", {})):
		return "房主更改了对手设置，请重新准备"
	if str(old_room.get("hostSide", "")) != str(new_room.get("hostSide", "")) \
			or str(old_room.get("guestSide", "")) != str(new_room.get("guestSide", "")):
		return "房主更改了阵营，请重新准备"
	return ""


func _lobby_has_pending(action: String) -> bool:
	for rid in lobby_req.keys():
		if str(lobby_req[rid]) == action:
			return true
	return false


func _lobby_reset_update_retry() -> void:
	lobby_update_intents.clear()
	lobby_update_retry.clear()
	lobby_update_retry_n = 0


## 记下本次配置更新的用户意图与发出时的房间 rev；只有被 REV_MISMATCH 拒绝时才会用到。
func _lobby_remember_update(req: String, kind: String, value, rev: int) -> void:
	if req == "":
		return
	lobby_update_intents[req] = {"kind": kind, "value": value, "rev": rev}


## 房间刷新后按顺序重放被旧 rev 拒绝的更改（重放时按最新房间数据重新生成 patch）。
func _lobby_flush_update_retries() -> void:
	if lobby_client == null:
		return
	while not lobby_update_retry.is_empty():
		if _lobby_has_pending("update") or _lobby_has_pending("switch_side") \
				or _lobby_has_pending("side_reply") or _lobby_has_pending("ready"):
			return
		if str(lobby_room_data.get("state", "")) != "waiting":
			lobby_update_retry.clear()
			return
		var intent: Dictionary = lobby_update_retry.pop_front()
		var kind := str(intent.get("kind", ""))
		var value = intent.get("value", "")
		match kind:
			"work":
				_lobby_change_work(str(value))
			"scenario":
				_lobby_change_scenario(str(value))
			"side":
				_lobby_change_side(str(value))
			"side_cancel":
				_lobby_cancel_side_proposal()
			"ai":
				_lobby_set_ai(str(value))
			"per_side":
				_lobby_change_per_side(int(value))
			"switch_side":
				_lobby_switch_side()
			"side_reply":
				_lobby_reply_side(bool(value))
			"ready":
				_lobby_set_ready(bool(value))
			_:
				pass
		# 该意图若没有真正发出请求（与当前房间一致等），继续重放队列里下一条。


func _lobby_input_focused() -> bool:
	var vp := get_viewport()
	if vp == null:
		return false
	var focused := vp.gui_get_focus_owner()
	return focused is LineEdit or focused is TextEdit


func _lobby_rooms_sig_of(rooms: Array) -> String:
	return JSON.stringify(rooms)


func _lobby_use_server(index: int) -> void:
	if index < 0 or index >= lobby_servers.size():
		return
	_lobby_apply_server(lobby_servers[index])
	lobby_server_status = "已载入服务器 %s:%s；点“连接大厅”重连" % [
		lobby_server_host, lobby_server_port]


func _lobby_load_local_info() -> void:
	var path := "user://lobby_info.json"
	if not FileAccess.file_exists(path):
		lobby_server_status = "没有找到 user://lobby_info.json；请从管理员处取得服务器证书"
		_render()
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not parsed is Dictionary:
		lobby_server_status = "本机大厅信息无法解析"
		_render()
		return
	var info: Dictionary = parsed
	lobby_server_port = str(int(info.get("port", 7799)))
	lobby_server_cert = str(info.get("certPem", ""))
	lobby_server_cn = str(info.get("commonName", "SCS Lobby"))
	lobby_server_status = "已读取本机大厅信息；地址仍按上面的主机名"
	_render()


func _lobby_connect() -> void:
	lobby_connect_auto_retry = false
	lobby_connect_attempt = 1
	lobby_reconnect_wanted = false
	lobby_reconnect_attempt = 0
	_lobby_open_connection()


func _lobby_open_connection(render_now: bool = true) -> void:
	lobby_retry_at_ms = 0
	_lobby_disconnect()
	if _is_web():
		# 网页版：大厅就是本站中继（/relay/lobby/req），HTTP 长轮询，不用 TLS/WebSocket。
		var origin := _relay_origin()
		if origin == "":
			lobby_server_status = "无法获取网页地址，网页大厅不可用"
			if render_now:
				_render()
			return
		lobby_client = WebLobbyClientScript.new()
		var wr: Dictionary = lobby_client.open_lobby(origin, self)
		if not bool(wr.get("ok", false)):
			lobby_server_status = str(wr.get("error", "网页大厅连接失败"))
			lobby_client = null
			lobby_connect_ms = 0
			if render_now:
				_render()
			return
		lobby_server_welcomed = false
		lobby_connect_ms = Time.get_ticks_msec()
		lobby_server_status = "正在连接网页大厅…"
		set_process(true)
		if render_now:
			_render()
		return
	if lobby_connect_auto_retry or lobby_reconnect_wanted:
		# 掉线重连同样轮换入口：上游隧道重启会换域名，钉死原地址只会一直空打。
		var pick_attempt := lobby_reconnect_attempt if lobby_reconnect_wanted \
			else lobby_connect_attempt
		var entry: Dictionary = _lobby_pick_entry(pick_attempt)
		if not entry.is_empty():
			_lobby_apply_server(entry)
	var host := lobby_server_host.strip_edges()
	var port := int(lobby_server_port)
	if host == "" or port <= 0:
		lobby_server_status = "大厅服务器信息不完整，无法连接"
		if render_now:
			_render()
		return
	lobby_client = LobbyClientScript.new()
	var r: Dictionary = lobby_client.open_lobby(host, port, lobby_server_cert,
		lobby_server_cn)
	if not bool(r.get("ok", false)):
		lobby_server_status = str(r.get("error", "大厅连接失败"))
		lobby_client = null
		lobby_connect_ms = 0
		if render_now:
			_render()
		return
	lobby_server_welcomed = false
	lobby_connect_ms = Time.get_ticks_msec()
	var connect_text: String = "正在连接 %s:%d…" % [host, port]
	if lobby_connect_auto_retry and lobby_connect_attempt > 1:
		connect_text += "（第 %d/%d 次尝试）" % [
			lobby_connect_attempt, LOBBY_CONNECT_MAX_ATTEMPTS]
	lobby_server_status = connect_text
	# 菜单封面加载完后 _process 会自动关闭；开始连接时必须重新打开才能 poll 握手。
	set_process(true)
	if render_now:
		_render()


func _lobby_disconnect() -> void:
	if lobby_client != null:
		lobby_client.close()
	lobby_client = null
	lobby_retry_at_ms = 0
	lobby_connect_ms = 0
	lobby_server_welcomed = false
	lobby_rooms = []
	_lobby_rooms_sig = ""
	lobby_rooms_page = 0
	lobby_list_ms = 0
	# 断开大厅不等于离房：房号与席位凭证留着，重连后可以直接回到原席。
	# 服务端 90 秒内没人会回收房间，过期后 rejoin 会明确提示“席位已失效”。
	lobby_match_seat = ""
	lobby_match_requested = false
	lobby_online_ms = 0
	lobby_pending_action = ""
	lobby_pending_req = ""
	lobby_req.clear()
	lobby_update_intent = ""
	_lobby_reset_update_retry()
	lobby_rtt_ms = -1
	lobby_ping_ms = 0
	lobby_server_status = "已断开大厅"


func _lobby_retry_if_possible() -> bool:
	# 两条配额分开算：
	# · 首连（从没 welcomed 过）—— 受 LOBBY_CONNECT_MAX_ATTEMPTS 约束，用户点“断开”即停；
	# · 掉线重连（welcomed 过）—— 独立配额，退避封顶 3 秒，一直撑到上游恢复。
	var gap_index := 0
	if lobby_reconnect_wanted:
		if lobby_reconnect_attempt >= LOBBY_RECONNECT_MAX_ATTEMPTS:
			return false
		lobby_reconnect_attempt += 1
		gap_index = lobby_reconnect_attempt
	elif not lobby_connect_auto_retry or lobby_server_welcomed:
		return false
	elif lobby_connect_attempt >= LOBBY_CONNECT_MAX_ATTEMPTS:
		return false
	else:
		lobby_connect_attempt += 1
		gap_index = lobby_connect_attempt
	# 先关掉这一轮的半成品连接，退避一小会儿再重开：连续空打只会把重试次数烧光。
	if lobby_client != null:
		lobby_client.close()
	lobby_client = null
	lobby_req.clear()
	lobby_connect_ms = 0
	lobby_server_welcomed = false
	var gap: int = mini(LOBBY_RETRY_GAP_MS * gap_index, LOBBY_RETRY_GAP_MAX_MS)
	lobby_retry_at_ms = Time.get_ticks_msec() + gap
	if lobby_reconnect_wanted:
		lobby_server_status = "大厅连接中断，第 %d 次重连…（约 %d 秒内自动恢复）" % [
			lobby_reconnect_attempt, int(LOBBY_RECONNECT_MAX_ATTEMPTS * LOBBY_RETRY_GAP_MAX_MS / 1000)]
	else:
		lobby_server_status = "第 %d/%d 次尝试连接大厅…（跨境链路丢包，稍后自动重来）" % [
			lobby_connect_attempt, LOBBY_CONNECT_MAX_ATTEMPTS]
	if page == "lobby" or page == "net_server" or page == "net_wait":
		call_deferred("_render")
	return true


func _lobby_poll() -> void:
	if lobby_client == null:
		return
	var messages: Array = lobby_client.poll()
	lobby_rtt_ms = int(lobby_client.last_rtt_ms)
	for raw in messages:
		if raw is Dictionary:
			if str((raw as Dictionary).get("type", "")) == "lobby_pong":
				continue
			_lobby_on_result(raw)
	if lobby_client.last_error != "":
		# 已经连上过大厅（拿到 hello）又断：这是掉线，不是首连失败。
		# 保留房号与席位凭证，走重连配额一直重试；连上后 hello 回包会自动回原席。
		if lobby_server_welcomed:
			lobby_reconnect_wanted = true
			lobby_rejoin_pending = lobby_token != ""
		if _lobby_retry_if_possible():
			return
		lobby_reconnect_wanted = false
		var err_value: String = str(lobby_client.last_error)
		var err_text: String
		if lobby_connect_auto_retry:
			lobby_connect_auto_retry = false
			err_text = "连接失败：%s（已尝试 %d 次）" % [
				err_value, maxi(1, lobby_connect_attempt)]
		else:
			err_text = "大厅：" + err_value
		if lobby_server_status != err_text:
			lobby_server_status = err_text
			if page == "lobby" or page == "net_server":
				call_deferred("_render")
	if not lobby_client.opened:
		if lobby_client.last_error == "" and lobby_connect_ms > 0:
			var waited: int = Time.get_ticks_msec() - lobby_connect_ms
			if waited > LOBBY_CONNECT_TIMEOUT_MS:
				if _lobby_retry_if_possible():
					return
				var timed_out_auto := lobby_connect_auto_retry
				var attempts: int = maxi(1, lobby_connect_attempt)
				lobby_client.close()
				lobby_client = null
				lobby_connect_ms = 0
				lobby_server_welcomed = false
				lobby_connect_auto_retry = false
				if timed_out_auto:
					lobby_server_status = \
						"连接超时：%d 秒内未连上大厅，已尝试 %d 次，请检查网络后重试" % [
							int(LOBBY_CONNECT_TIMEOUT_MS / 1000), attempts]
				else:
					lobby_server_status = "连接超时：%d 秒内未连上大厅，请检查网络后重试" % \
						int(LOBBY_CONNECT_TIMEOUT_MS / 1000)
				if page == "lobby" or page == "net_server":
					call_deferred("_render")
			elif waited >= 3000:
				var slow_text: String = "正在连接 %s:%s…" % [
					lobby_server_host, lobby_server_port]
				if lobby_connect_auto_retry and lobby_connect_attempt > 1:
					slow_text += "（第 %d/%d 次尝试）" % [
						lobby_connect_attempt, LOBBY_CONNECT_MAX_ATTEMPTS]
				slow_text += "（网络较慢，已等待 %d 秒）" % int(waited / 1000)
				if lobby_server_status != slow_text:
					lobby_server_status = slow_text
		return
	lobby_connect_ms = 0
	lobby_connect_auto_retry = false
	lobby_connect_attempt = 0
	if not lobby_server_welcomed:
		lobby_server_welcomed = true
		# 这一轮连上了：重连配额与标志复位，下一次掉线还能重新撑满窗口。
		lobby_reconnect_wanted = false
		lobby_reconnect_attempt = 0
		_lobby_save_server(lobby_server_host, int(lobby_server_port),
			lobby_server_cert, lobby_server_cn)
		_lobby_track(lobby_client.hello(""), "hello")
	if net_guest != null and net_guest.status == "ready":
		# 欢迎消息里的续局凭证只在入席后产生，必须落到“最近对局”记录；
		# 否则下一次只能拿已被消耗的一次性邀请去重连。
		_lobby_sync_resume()
		if page == "net_wait" and get_node_or_null("Main") == null:
			_start_net_game()
			return
	if _is_web() and page == "net_wait" and net_host != null and net_host.host != null \
			and net_host.host.relay_mode \
			and str(lobby_room_data.get("state", "")) == "playing" \
			and _web_host_seats_joined() and get_node_or_null("Main") == null:
		# 网页版房主浏览器裁定：开局确认且对方席位（含同方队友）经中继入席后自动进盘面；
		# PVE 只有房主一人时无需等客席，直接进盘面。
		_start_net_game()
		return
	var now := Time.get_ticks_msec()
	if lobby_server_welcomed and now - lobby_ping_ms > 3000:
		lobby_ping_ms = now
		lobby_client.ping()
	# 大厅 / 服务器页自动刷新公开房列表（4 秒一次；正在输入房号/邀请时不抢刷新）。
	# lobby_list_ms 为 0 表示还没刷过，即使刚启动也要立刻拉一次，不能白等 4 秒。
	if lobby_server_welcomed and (page == "lobby" or page == "net_server") \
			and (lobby_list_ms <= 0 or now - lobby_list_ms > LOBBY_AUTO_LIST_MS) \
			and not _lobby_has_pending("list") and not _lobby_has_pending("list_auto") \
			and not _lobby_input_focused():
		lobby_list_ms = now
		_lobby_track(lobby_client.list_rooms(""), "list_auto")
	if page == "net_wait" and not lobby_room_data.is_empty():
		var code := str(lobby_room_data.get("code", ""))
		# 网页大厅是单请求串行的 HTTPRequest；上一轮 room_info 还没回来时不再叠新请求，
		# 否则手机弱网 RTT 超过 1 秒会把准备/开局请求排到积压后面。
		var room_pending := false
		for rid in lobby_req.keys():
			if str(lobby_req[rid]) == "room":
				room_pending = true
				break
		if code != "" and not room_pending and (lobby_room_poll_ms <= 0 or now - lobby_room_poll_ms > 1000):
			lobby_room_poll_ms = now
			_lobby_track(lobby_client.room_info(code, lobby_token), "room")
		# 裁判租约失效或大厅重启后，服务端会先把两席置离线；仍在本页的
		# 客户端必须重新声明在线，否则房主会被 OFFLINE 挡住或对着空席开局。
		if str(lobby_room_data.get("state", "")) == "waiting" and lobby_token != "" \
				and now - lobby_online_ms > 1500:
			var seats_data: Dictionary = lobby_room_data.get("seats", {})
			var mine: Dictionary = seats_data.get(lobby_match_seat, {})
			if not bool(mine.get("online", true)):
				lobby_online_ms = now
				_lobby_track(lobby_client.set_online(lobby_token, true), "online")
		if str(lobby_room_data.get("state", "")) == "playing" and not lobby_match_requested \
				and not (_is_web() and lobby_match_seat == "a"):
			lobby_match_requested = true
			_lobby_track(lobby_client.match_info(lobby_token), "match")


func _lobby_track(req: String, action: String) -> void:
	if req == "":
		if lobby_client != null and lobby_client.last_error != "":
			lobby_server_status = lobby_client.last_error
		return
	lobby_req[req] = action
	lobby_pending_req = req
	lobby_pending_action = action


## 房间配置签名：晚到的旧 rev 轮询快照只有配置不同时才丢弃；
## 配置相同（如仅个人席位号变化）仍接受，避免误伤席位迁移。
func _room_config_sig(rd: Dictionary) -> String:
	return JSON.stringify([
		str(rd.get("state", "")), str(rd.get("workId", "")),
		str(rd.get("scenarioId", "")), str(rd.get("hostSide", "")),
		str(rd.get("guestSide", "")), int(rd.get("maxPerSide", 1)),
		rd.get("aiSides", {}),
	])


func _room_view_sig(rd: Dictionary) -> String:
	return JSON.stringify([
		str(rd.get("state", "")), int(rd.get("rev", 0)),
		str(rd.get("workId", "")), str(rd.get("scenarioId", "")),
		str(rd.get("hostSide", "")), str(rd.get("guestSide", "")),
		str(rd.get("matchError", "")), rd.get("seats", {}), rd.get("swapProposal", {}),
		int(rd.get("maxPerSide", 1)), rd.get("aiSides", {}),
	])


func _lobby_on_result(msg: Dictionary) -> void:
	var req_id := str(msg.get("reqId", ""))
	var action := str(lobby_req.get(req_id, ""))
	lobby_req.erase(req_id)
	if action == "start":
		lobby_start_inflight = false
	if not bool(msg.get("ok", false)):
		if action == "list_auto":
			# 自动刷新静默失败，不把“大厅：xxx”糊到状态行上（下一轮会自动重试）。
			return
		var err_text := str(msg.get("error", msg.get("code", "请求失败")))
		if action == "update" and lobby_update_intent == "per_side" \
				and str(msg.get("code", "")) == "BAD_CONFIG" \
				and err_text == "没有可改的配置":
			# 旧版大厅不认 maxPerSide，会当成空 patch 拒绝；明确提示是服务端版本问题。
			err_text = "当前大厅服务端版本较旧，暂不支持改人数，请更新大厅服务端"
		lobby_server_status = "大厅：" + err_text
		if action == "start":
			var failed_room = msg.get("room", {})
			if failed_room is Dictionary and not (failed_room as Dictionary).is_empty():
				lobby_room_data = (failed_room as Dictionary).duplicate(true)
				_lobby_room_sig = _room_view_sig(lobby_room_data)
			lobby_match_requested = false
			# 只有大厅明确拒绝时才拆中继房；请求超时/网络失败结果不确定，
			# 保留中继房等房主重试（服务端 duplicate 分支会沿用/更新同一邀请）。
			if _is_web() and net_host != null \
					and str(msg.get("code", "")) != "HTTP_ERROR":
				net_host.stop()
				net_host = null
				net_invite = ""
			if page == "net_wait":
				call_deferred("_render")
		if action == "match":
			lobby_match_requested = false
		if action == "rejoin":
			# 席位已被回收（房主解散、空房超时关闭或房主清席）：只能重新加入。
			lobby_token = ""
			lobby_room_data = {}
			lobby_match_seat = ""
			_lobby_room_sig = ""
			lobby_start_inflight = false
			lobby_server_status = "原席位已失效（房间已关闭或被清席），请用房号或邀请重新加入"
			if page == "lobby" or page == "net_server":
				call_deferred("_render")
		if action == "room" and str(msg.get("code", "")) in ["NO_ROOM", "ROOM_CLOSED"]:
			# 房主离开等待室会关闭房间：客席立刻退出等待室回到大厅，不留在已解散的房间里。
			if net_guest != null:
				net_guest.stop()
				net_guest = null
			if net_host != null:
				net_host.stop()
				net_host = null
				net_invite = ""
			lobby_token = ""
			lobby_room_data = {}
			lobby_match_seat = ""
			lobby_host_invite = ""
			lobby_ready_wanted = false
			lobby_match_requested = false
			lobby_online_ms = 0
			_lobby_room_sig = ""
			lobby_start_inflight = false
			lobby_server_status = "房主已关闭房间，房间已解散"
			if page == "net_wait":
				_goto("lobby")
			else:
				call_deferred("_render")
			return
		if action in ["update", "switch_side", "side_reply", "ready"] \
				and str(msg.get("code", "")) == "REV_MISMATCH":
			# 房间刚被另一笔更新推进了 rev（例如刚切完作品就点模式）：别把用户这次选择丢掉，
			# 刷新到最新房间后按新 rev 重放；已有更新回包推进了本地 rev 时可直接重放。
			var failed_intent: Dictionary = lobby_update_intents.get(req_id, {})
			lobby_update_intents.erase(req_id)
			lobby_update_intent = ""
			if not failed_intent.is_empty() and lobby_update_retry_n < 3:
				lobby_update_retry_n += 1
				lobby_update_retry.append(failed_intent)
				lobby_server_status = "房间配置刚变化，正在重试…"
				var need_refresh: bool = int(lobby_room_data.get("rev", -1)) <= int(failed_intent.get("rev", -1))
				var code_refresh := str(lobby_room_data.get("code", ""))
				if need_refresh and code_refresh != "" and not _lobby_has_pending("room"):
					_lobby_track(lobby_client.room_info(code_refresh, lobby_token), "room")
					return
				_lobby_flush_update_retries()
				return
		if action in ["ready", "update", "side_reply", "switch_side"] \
				and str(msg.get("code", "")) == "REV_MISMATCH":
			lobby_server_status = "房间配置已变化，正在刷新准备状态"
			var code := str(lobby_room_data.get("code", ""))
			if code != "":
				_lobby_track(lobby_client.room_info(code, lobby_token), "room")
		if action == "update":
			lobby_update_intents.erase(req_id)
			lobby_update_intent = ""
			lobby_update_retry_n = 0
			# 配置被大厅拒绝（如缩小人数时高番号席位还有人）要重建等待室，
			# 让刚点过的下拉框回到服务端真实值，而不是停在被拒的选项上。
			if page == "net_wait":
				call_deferred("_render")
			_lobby_flush_update_retries()
		elif action in ["ready", "side_reply"]:
			lobby_update_intents.erase(req_id)
			lobby_update_retry_n = 0
			if page == "net_wait":
				call_deferred("_render")
			_lobby_flush_update_retries()
		return
	var hello_filled_rooms := false
	match action:
		"hello":
			var hello_rooms = msg.get("rooms", null)
			if hello_rooms is Array:
				lobby_rooms = (hello_rooms as Array).duplicate(true)
				_lobby_rooms_sig = _lobby_rooms_sig_of(lobby_rooms)
				lobby_list_ms = Time.get_ticks_msec()
				lobby_rooms_page = 0
				hello_filled_rooms = true
				lobby_server_status = "公开房 %d 个" % lobby_rooms.size()
			else:
				lobby_server_status = "大厅已连接"
		"list", "list_auto":
			var next_rooms: Array = (msg.get("rooms", []) as Array).duplicate(true)
			var next_rooms_sig := _lobby_rooms_sig_of(next_rooms)
			var rooms_changed := next_rooms_sig != _lobby_rooms_sig
			lobby_rooms = next_rooms
			_lobby_rooms_sig = next_rooms_sig
			lobby_list_ms = Time.get_ticks_msec()
			var on_lobby := page == "lobby" or page == "net_server"
			if (action == "list" or rooms_changed) and on_lobby:
				lobby_server_status = "公开房 %d 个" % lobby_rooms.size()
			if rooms_changed and on_lobby:
				call_deferred("_render")
		"create", "join":
			lobby_code_input = ""
			lobby_invite_input = ""
			lobby_room_data = (msg.get("room", {}) as Dictionary).duplicate(true)
			_lobby_room_sig = _room_view_sig(lobby_room_data)
			lobby_start_inflight = false
			lobby_token = str(msg.get("token", ""))
			lobby_match_seat = str(msg.get("seat", "a"))
			lobby_match_requested = false
			lobby_online_ms = Time.get_ticks_msec()
			lobby_host_invite = ""
			lobby_ready_wanted = false
			lobby_update_intent = ""
			_lobby_reset_update_retry()
			lobby_server_status = "已进入房间 " + str(lobby_room_data.get("code", ""))
			if bool(msg.get("tookOver", false)):
				lobby_server_status = "已接管对手留下的离线席位（房号 %s）" % str(lobby_room_data.get("code", ""))
			if action == "create" and not bool(lobby_room_data.get("public", true)) and not _is_web():
				_lobby_track(lobby_client.invite_for_host(lobby_token), "invite")
			_goto("net_wait")
		"invite":
			lobby_host_invite = str(msg.get("inviteToken", ""))
			lobby_server_status = "私房邀请已生成，可复制给对手"
			if page == "net_wait":
				call_deferred("_render")
		"ready":
			lobby_update_intents.erase(req_id)
			lobby_update_retry_n = 0
			lobby_room_data = (msg.get("room", {}) as Dictionary).duplicate(true)
			_lobby_room_sig = _room_view_sig(lobby_room_data)
			lobby_server_status = "准备状态已更新"
			if page == "net_wait":
				call_deferred("_render")
			_lobby_flush_update_retries()
		"update":
			lobby_update_intents.erase(req_id)
			lobby_update_retry_n = 0
			lobby_room_data = (msg.get("room", {}) as Dictionary).duplicate(true)
			_lobby_room_sig = _room_view_sig(lobby_room_data)
			if lobby_update_intent == "scenario":
				lobby_server_status = "剧本已改为 %s，请双方重新准备" % \
					str(lobby_room_data.get("scenarioId", ""))
			elif lobby_update_intent == "work":
				lobby_server_status = "作品与剧本已更新，请双方重新准备"
			elif lobby_update_intent == "side_propose":
				lobby_server_status = "换边提议已发出，等待对方同意"
			elif lobby_update_intent == "side_cancel":
				lobby_server_status = "换边提议已取消"
			elif lobby_update_intent == "side":
				lobby_server_status = "阵营已更新，请双方重新准备"
			elif lobby_update_intent == "ai":
				var ai_set: Dictionary = lobby_room_data.get("aiSides", {})
				var gs := str(lobby_room_data.get("guestSide", ""))
				if ai_set.has(gs):
					lobby_server_status = "对手方已设为 AI（%s），由裁判进程代打；请重新准备" % \
						AiDifficultyScript.label(ai_set.get(gs, ""))
				else:
					lobby_server_status = "对手方已改回真人，请重新准备"
			elif lobby_update_intent == "per_side":
				var ps := int(lobby_room_data.get("maxPerSide", 1))
				lobby_server_status = "对局人数已改为 %dV%d，请双方重新准备" % [ps, ps]
				# 私房在满席/清席后旧邀请可能已吊销；改人数后重新向大厅取一张可用邀请，
				# 避免房主点“复制邀请”发出去的是失效凭证。
				if not _is_web() and not bool(lobby_room_data.get("public", false)):
					var invite_req: String = lobby_client.invite_for_host(lobby_token)
					if invite_req != "":
						_lobby_track(invite_req, "invite")
			else:
				lobby_server_status = "阵营已交换，请双方重新准备"
			lobby_update_intent = ""
			if page == "net_wait":
				call_deferred("_render")
			_lobby_flush_update_retries()
		"side_reply":
			lobby_update_intents.erase(req_id)
			lobby_update_retry_n = 0
			lobby_room_data = (msg.get("room", {}) as Dictionary).duplicate(true)
			_lobby_room_sig = _room_view_sig(lobby_room_data)
			lobby_server_status = "已同意换边，双方重新准备" if lobby_side_reply_accept \
				else "已拒绝换边，保持原阵营"
			if page == "net_wait":
				call_deferred("_render")
			_lobby_flush_update_retries()
		"switch_side":
			lobby_update_intents.erase(req_id)
			lobby_update_retry_n = 0
			lobby_room_data = (msg.get("room", {}) as Dictionary).duplicate(true)
			_lobby_room_sig = _room_view_sig(lobby_room_data)
			lobby_match_seat = str(msg.get("seat", lobby_match_seat))
			lobby_ready_wanted = false
			lobby_host_invite = str(msg.get("inviteToken", lobby_host_invite))
			var switched_side := _work_side_name(str(lobby_room_data.get("workId", "")),
				str(msg.get("side", "")))
			lobby_server_status = "已换到%s方，请重新准备" % switched_side \
				if switched_side != "" else "已换边，请重新准备"
			if page == "net_wait":
				call_deferred("_render")
		"online":
			var seats_data: Dictionary = lobby_room_data.get("seats", {})
			var mine: Dictionary = seats_data.get(lobby_match_seat, {})
			if not mine.is_empty():
				mine["online"] = true
			lobby_online_ms = Time.get_ticks_msec()
			if page == "net_wait":
				call_deferred("_render")
		"room":
			var next_room: Dictionary = (msg.get("room", {}) as Dictionary).duplicate(true)
			# 晚到的旧轮询快照不能覆盖更新的配置回包（避免下拉/模式被旧 rev 弹回）。
			if not lobby_room_data.is_empty() \
					and int(next_room.get("rev", -1)) >= 0 \
					and int(next_room.get("rev", -1)) < int(lobby_room_data.get("rev", -1)) \
					and _room_config_sig(next_room) != _room_config_sig(lobby_room_data):
				return
			# 设 AI 时服务端可能把对手方真人并到同方空席（b→a2…）：个人席位号以回包为准，
			# 先更新自己的席位号，避免把“旧席空出”误判成被房主踢出。
			var seat_now := str(msg.get("seat", ""))
			if seat_now != "" and seat_now != lobby_match_seat:
				lobby_match_seat = seat_now
				lobby_ready_wanted = false
				lobby_online_ms = Time.get_ticks_msec()
			# 房主清空某席后，该席的席位凭证已被服务端移除；room_info 仍会回房，
			# 这里必须自己发现“我的席位没了”，退回大厅并说明原因，不能留在等待室。
			var my_seat_after: Dictionary = (next_room.get("seats", {}) as Dictionary).get(
				lobby_match_seat, {})
			if lobby_match_seat != "" and lobby_match_seat != "a" and my_seat_after.is_empty():
				if net_guest != null:
					net_guest.stop()
					net_guest = null
				if net_host != null:
					net_host.stop()
					net_host = null
					net_invite = ""
				lobby_token = ""
				lobby_room_data = {}
				lobby_match_seat = ""
				lobby_host_invite = ""
				lobby_ready_wanted = false
				lobby_match_requested = false
				lobby_online_ms = 0
				lobby_start_inflight = false
				_lobby_room_sig = ""
				lobby_server_status = "你已被房主移出房间"
				if page == "net_wait":
					_goto("lobby")
				else:
					call_deferred("_render")
				return
			var next_sig := _room_view_sig(next_room)
			var room_changed := next_sig != _lobby_room_sig
			var prev_room := lobby_room_data
			var prev_sig := _lobby_room_sig
			lobby_room_data = next_room
			_lobby_room_sig = next_sig
			if next_sig != prev_sig and prev_sig != "" \
					and str(prev_room.get("state", "")) == "waiting" \
					and str(next_room.get("state", "")) == "waiting" \
					and lobby_update_intent == "":
				var change_note := _lobby_room_change_note(prev_room, next_room)
				if change_note != "":
					lobby_server_status = change_note
			if str(lobby_room_data.get("state", "")) == "playing" and not lobby_match_requested \
					and not (_is_web() and lobby_match_seat == "a"):
				lobby_match_requested = true
				_lobby_track(lobby_client.match_info(lobby_token), "match")
			elif page == "net_wait":
				if lobby_ready_wanted:
					var seats_data: Dictionary = lobby_room_data.get("seats", {})
					var mine: Dictionary = seats_data.get(lobby_match_seat, {})
					var mine_ready := bool(mine.get("ready", false))
					if not mine_ready and str(lobby_room_data.get("state", "")) == "waiting":
						_lobby_set_ready(true)
				# 每秒一次的 room_info 若内容没变就不重建整页，避免等待室闪烁/占 CPU。
				if room_changed:
					call_deferred("_render")
			# 旧 rev 被拒后刷新回的房间到了：按最新 rev 重放用户刚才的更改。
			_lobby_flush_update_retries()
		"start":
			lobby_room_data = (msg.get("room", {}) as Dictionary).duplicate(true)
			_lobby_room_sig = _room_view_sig(lobby_room_data)
			if _is_web():
				# 网页版由房主浏览器裁定：开局成功只等对手经中继入席，自动进盘面。
				lobby_server_status = "已开局，等待对手入席…"
				if page == "net_wait":
					call_deferred("_render")
				return
			lobby_server_status = "裁判已启动"
			var invites = msg.get("invites", {})
			var own := ""
			if invites is Dictionary:
				own = str((invites as Dictionary).get(lobby_match_seat, ""))
			if own == "":
				lobby_server_status = "裁判已启动，等待本席邀请"
				lobby_match_requested = true
				_lobby_track(lobby_client.match_info(lobby_token), "match")
			else:
				_lobby_begin_match(own, msg)
		"match":
			lobby_last_match = msg.duplicate(true)
			var invite := str(msg.get("invite", ""))
			if invite == "":
				lobby_server_status = "裁判邀请为空"
				lobby_match_requested = false
			else:
				# 退回主菜单后再回房时，一次性 join token 已经用掉，必须带本席续局凭证重入席。
				_lobby_begin_match(invite, msg,
					_lobby_resume_for(str(msg.get("matchId", ""))))
		"leave":
			_lobby_reset_update_retry()
			if _is_web():
				if net_host != null:
					net_host.stop()
					net_host = null
					net_invite = ""
				if net_guest != null:
					net_guest.stop()
					net_guest = null
			# 席位凭证留在本地：误点离开可以直接“回到房间”，不用房主踢人。
			var left_code := str(lobby_room_data.get("code", ""))
			if bool(msg.get("closed", false)):
				# 等待室房主离开即解散房间：清掉本地席位，避免回大厅后还能“回到房间”。
				lobby_token = ""
				lobby_room_data = {}
				lobby_match_seat = ""
				lobby_host_invite = ""
				lobby_ready_wanted = false
				lobby_match_requested = false
				lobby_online_ms = 0
				lobby_start_inflight = false
				lobby_update_intent = ""
				_lobby_reset_update_retry()
				_lobby_room_sig = ""
				lobby_server_status = "已离开并关闭房间 %s" % left_code
				_goto("lobby")
				return
			lobby_server_status = "已离开房间 %s；90 秒内可回到原席" % left_code
			lobby_match_seat = ""
			lobby_host_invite = ""
			lobby_ready_wanted = false
			lobby_match_requested = false
			lobby_online_ms = 0
			lobby_start_inflight = false
			_goto("lobby")
		"close_room":
			_lobby_reset_update_retry()
			if net_host != null:
				net_host.stop()
				net_host = null
				net_invite = ""
			if net_guest != null:
				net_guest.stop()
				net_guest = null
			lobby_token = ""
			lobby_room_data = {}
			lobby_match_seat = ""
			lobby_host_invite = ""
			lobby_ready_wanted = false
			lobby_match_requested = false
			lobby_online_ms = 0
			lobby_start_inflight = false
			_lobby_room_sig = ""
			lobby_server_status = "房间已关闭"
			if page == "net_wait" or page == "net_server":
				_goto("lobby")
			else:
				call_deferred("_render")
		"rejoin":
			lobby_room_data = (msg.get("room", {}) as Dictionary).duplicate(true)
			_lobby_room_sig = _room_view_sig(lobby_room_data)
			lobby_start_inflight = false
			lobby_match_seat = str(msg.get("seat", lobby_match_seat))
			lobby_token = str(msg.get("token", lobby_token))
			lobby_ready_wanted = false
			lobby_match_requested = false
			lobby_online_ms = Time.get_ticks_msec()
			lobby_server_status = "已回到房间 " + str(lobby_room_data.get("code", ""))
			_goto("net_wait")
		"kick":
			var kicked_room = msg.get("room", {})
			if kicked_room is Dictionary and not (kicked_room as Dictionary).is_empty():
				lobby_room_data = (kicked_room as Dictionary).duplicate(true)
				_lobby_room_sig = _room_view_sig(lobby_room_data)
			lobby_ready_wanted = false
			var kicked_seat := str(msg.get("seat", "b"))
			var kicked_title := _seat_title(kicked_seat, false)
			if kicked_title == "":
				kicked_title = "对手"
			var kick_invite := str(msg.get("inviteToken", ""))
			if kick_invite != "":
				# 私房踢人后服务端轮换了邀请：缓存新凭证，复制出去的不再是旧邀请。
				lobby_host_invite = kick_invite
				lobby_server_status = "已踢出 %s，新邀请已生成，可复制给新玩家" % kicked_title
			elif not bool(lobby_room_data.get("public", true)) and not _is_web():
				# 兼容尚未随踢人回传新邀请的旧服务端：主动再取一张可用邀请。
				lobby_server_status = "已踢出 %s，正在刷新邀请…" % kicked_title
				var kick_invite_req: String = lobby_client.invite_for_host(lobby_token)
				if kick_invite_req != "":
					_lobby_track(kick_invite_req, "invite")
			else:
				lobby_server_status = "已踢出 %s，可把房号给新玩家" % kicked_title
			if page == "net_wait":
				call_deferred("_render")
	if action == "hello":
		# 连上大厅后先把“回到房间”的待办补上（断开过大厅再回房也是这条路）。
		if lobby_rejoin_pending and lobby_token != "":
			lobby_rejoin_pending = false
			_lobby_rejoin_room()
			return
		if page == "lobby" or page == "net_server":
			if hello_filled_rooms:
				# 首连/重连时页面还停在“正在连接…”提示层：hello 自带公开房列表后必须重建一次。
				call_deferred("_render")
			else:
				# 旧版服务端 hello 不带列表时才补发一条 list。
				_lobby_list_rooms()


func _lobby_list_rooms() -> void:
	if lobby_client == null:
		return
	lobby_list_ms = Time.get_ticks_msec()
	_lobby_track(lobby_client.list_rooms(""), "list")


func _lobby_create_room() -> void:
	if lobby_client == null:
		lobby_server_status = "先连接大厅"
		_render()
		return
	_init_lobby_create_pick()
	if lobby_create_work == "" or lobby_create_scenario == "":
		lobby_server_status = "当前没有可联机的作品/剧本"
		_render()
		return
	var side_ids: Array = _work_by_id(lobby_create_work).get("sides", [])
	if not side_ids.has(lobby_create_side):
		lobby_server_status = "当前作品的阵营配置不匹配，请重新选阵营"
		_render()
		return
	var digest := str(ContentManifest.build(lobby_create_work,
		lobby_create_scenario).get("digest", ""))
	if digest == "":
		lobby_server_status = "当前作品/剧本没有可用的内容摘要"
		_render()
		return
	var room_name := lobby_create_name.strip_edges()
	if room_name == "":
		room_name = _work_label(lobby_create_work) + " · 好友对局"
	var player_id := _lobby_player_name()
	_lobby_save_profile()
	var req: String = ""
	# 桌面与网页大厅统一每方 4 席（1–4 人共享指挥，最多 8 席）；网页私房另带可选密码。
	if _is_web():
		req = lobby_client.create_room(player_id, lobby_create_work,
			lobby_create_scenario, digest, lobby_create_side,
			room_name, lobby_create_public, 0, 4, {},
			lobby_create_password.strip_edges())
	else:
		req = lobby_client.create_room(player_id, lobby_create_work,
			lobby_create_scenario, digest, lobby_create_side,
			room_name, lobby_create_public, 0, 4)
	_lobby_track(req, "create")
	lobby_server_status = "正在创建房间…"
	_render()


func _lobby_join_code(code: String) -> void:
	if lobby_client == null:
		lobby_server_status = "先连接大厅"
		_render()
		return
	# 房号栏里粘整条邀请串（SCS-LOBBY:<房号>:<凭证>）也能直接加入，兼容旧的房号+邀请分填。
	var parsed := _lobby_parse_invite(code, lobby_invite_input)
	var c := str(parsed.get("code", ""))
	var invite := str(parsed.get("invite", ""))
	if c == "":
		lobby_server_status = "先填六位房号，或粘贴房主发来的邀请"
		_render()
		return
	var player_id := _lobby_player_name()
	_lobby_save_profile()
	var req: String = lobby_client.join_room(c, player_id, invite, "")
	_lobby_track(req, "join")
	lobby_server_status = "正在加入房间…"
	_render()


func _lobby_swap_sides() -> void:
	if lobby_client == null or lobby_token == "" or lobby_match_seat != "a":
		return
	if str(lobby_room_data.get("state", "")) != "waiting":
		return
	var now_host := str(lobby_room_data.get("hostSide", ""))
	var next_side := _other_side_for(str(lobby_room_data.get("workId", "")), now_host)
	var rev := int(lobby_room_data.get("rev", -1))
	var guest_present: bool = _lobby_has_other_players()
	var req: String = lobby_client.update_room(lobby_token, {"hostSide": next_side}, rev)
	lobby_update_intent = "side_propose" if guest_present else "side"
	_lobby_track(req, "update")
	if req != "":
		lobby_server_status = "正在发出换边提议…" if guest_present else "正在交换阵营…"
	_render()


## 等待室换边同意：对手方（b 系席位）是否有真人在座。同方队友 a2..a4 不参与换边同意，
## 与大厅 _has_guest 同口径。
func _lobby_has_other_players() -> bool:
	var seats: Dictionary = lobby_room_data.get("seats", {})
	for seat_id in seats.keys():
		if not str(seat_id).begins_with("b"):
			continue
		if not (seats[seat_id] as Dictionary).is_empty():
			return true
	return false


## 房主把对手方设为 AI（difficulty=="" 改回真人）。由大厅校验后写入 aiSides，
## 开局后裁判进程按该难度替对手方行动（联机 PVE）。
func _lobby_set_ai(difficulty: String) -> void:
	if lobby_client == null or lobby_token == "" or lobby_match_seat != "a":
		return
	if str(lobby_room_data.get("state", "")) != "waiting":
		return
	var guest_side := str(lobby_room_data.get("guestSide", ""))
	if guest_side == "":
		lobby_server_status = "尚未选定阵营，不能设置 AI 对手"
		return
	var ai := {}
	if difficulty != "":
		ai[guest_side] = difficulty
	var rev := int(lobby_room_data.get("rev", -1))
	var req: String = lobby_client.update_room(lobby_token, {"aiSides": ai}, rev)
	lobby_update_intent = "ai" if req != "" else ""
	_lobby_track(req, "update")
	if req != "":
		_lobby_remember_update(req, "ai", difficulty, rev)
		lobby_server_status = "正在更改 AI 对手…" if difficulty != "" else "正在改回真人对手…"
	# 等 room_info 回包再重建。


func _lobby_set_ready(on: bool) -> void:
	if lobby_client == null or lobby_token == "":
		return
	lobby_ready_wanted = on
	var rev := int(lobby_room_data.get("rev", -1))
	var ready_req: String = lobby_client.set_ready(lobby_token, on, rev)
	_lobby_track(ready_req, "ready")
	if ready_req != "":
		_lobby_remember_update(ready_req, "ready", on, rev)
	lobby_server_status = "正在更新准备状态…"
	_render()


func _lobby_start_match() -> void:
	if lobby_client == null or lobby_token == "":
		return
	if _is_web():
		_web_lobby_start_match()
		return
	_lobby_track(lobby_client.start_match(lobby_token), "start")
	lobby_server_status = "正在启动裁判…"
	_render()


## 网页版开局：房主浏览器先建好中继房（DirectHost 中继模式），再把给客席的邀请
## 随 lobby_start 交给大厅登记；客席轮询房间发现已开局后取邀请经中继入席。
## use_archive=true 时从本机联机存档恢复局面，席位与 AI 方仍按当前等待室配置重建，
## 生成新房间与新邀请给当前玩家，存档本身不保存任何玩家归属。
func _web_lobby_start_match(use_archive: bool = false) -> void:
	if lobby_match_seat != "a" or str(lobby_room_data.get("state", "")) != "waiting":
		return
	# 开局请求在途时忽略重复点击：重复建中继房会把首个房间关掉，而服务端
	# duplicate 开局仍保留首个邀请，客机会拿到失效邀请。
	if lobby_start_inflight:
		return
	var origin := _relay_origin()
	if origin == "":
		lobby_server_status = "无法获取网页地址，开局失败"
		_render()
		return
	var w := str(lobby_room_data.get("workId", ""))
	var s := str(lobby_room_data.get("scenarioId", ""))
	var host_side := str(lobby_room_data.get("hostSide", ""))
	var guest_side := str(lobby_room_data.get("guestSide", ""))
	if guest_side == "":
		guest_side = _other_side_for(w, host_side)
	if w == "" or s == "" or host_side == "" or guest_side == "":
		lobby_server_status = "房间配置不完整，无法开局"
		_render()
		return
	# 只把已入席的人类席位交给房主浏览器裁判；AI 方不进席位表，由 DirectHost 代打。
	var ai_map: Dictionary = (lobby_room_data.get("aiSides", {}) as Dictionary).duplicate(true)
	var human_seats := {}
	var seats_data: Dictionary = lobby_room_data.get("seats", {})
	for raw_seat in seats_data.keys():
		var sid := str(raw_seat)
		var sdata: Dictionary = seats_data[raw_seat]
		if sdata.is_empty():
			continue
		var side := str(sdata.get("side", ""))
		if side == "":
			side = host_side if sid.begins_with("a") else guest_side
		if ai_map.has(side):
			continue
		human_seats[sid] = side
	if not human_seats.has("a"):
		lobby_server_status = "房间还没有可开局的玩家席位"
		_render()
		return
	var loaded_archive := {}
	if use_archive:
		loaded_archive = net_archive.load_game(w, s)
		if loaded_archive.has("error"):
			lobby_server_status = "读联机档失败：" + str(loaded_archive.error)
			_render()
			return
	var archive_sig := ""
	if use_archive:
		archive_sig = "archive|%s|%s|%s|%s|%s" % [w, s, JSON.stringify(human_seats),
			JSON.stringify(ai_map), str(int(loaded_archive.get("savedAt", 0)))]
	if net_host != null:
		var same_seats: bool = net_host.session != null \
			and net_host_archive_sig == archive_sig \
			and JSON.stringify(net_host.session.seats) == JSON.stringify(human_seats) \
			and JSON.stringify(net_host.session.ai_sides) == JSON.stringify(ai_map)
		if not same_seats:
			net_host.stop()
			net_host = null
			net_host_archive_sig = ""
			net_invite = ""
	if net_host == null:
		var rres: Dictionary
		if use_archive:
			rres = DirectMatchScript.create_relay_host_from_archive(loaded_archive,
				human_seats, ai_map, "a", "user://net_matches_ui", "", self, origin)
		else:
			rres = DirectMatchScript.create_relay_host(w, s, 0,
				human_seats, "a", "user://net_matches_ui", "", self, origin, ai_map)
		if not bool(rres.get("ok", false)):
			lobby_server_status = ("读联机档开局失败：" if use_archive else "开局失败：") \
				+ str(rres.get("error", "中继开房失败"))
			_render()
			return
		net_host = rres.get("host")
		net_host_archive_sig = archive_sig
	# 重试时复用已创建的中继房；给每个远端人类席位各生成一张中继邀请。
	var invites := {}
	for raw_seat in human_seats.keys():
		var sid := str(raw_seat)
		if sid == "a":
			continue
		var invite: String = str(net_host.invite_text(sid, ""))
		if invite != "":
			invites[sid] = invite
	net_invite = str(invites.get("b", ""))
	if net_invite == "" and not invites.is_empty():
		net_invite = str(invites.values()[0])
	var req := ""
	if lobby_client.has_method("start_match_with_invites"):
		req = lobby_client.start_match_with_invites(lobby_token, invites)
	elif lobby_client.has_method("start_match_with_invite"):
		req = lobby_client.start_match_with_invite(lobby_token, net_invite)
	else:
		req = lobby_client.start_match(lobby_token)
	if req == "":
		lobby_server_status = lobby_client.last_error if lobby_client != null else "大厅连接未就绪"
		_render()
		return
	lobby_start_inflight = true
	_lobby_track(req, "start")
	lobby_server_status = "正在开局…"
	_render()


## 网页房主中继局：除房主自己外还需入席的远端人类席位（AI 方不在 session.seats 里）。
func _web_host_remote_seats() -> Array:
	var out: Array = []
	if net_host == null or net_host.host == null or net_host.host.session == null:
		return out
	var host_seat := str(net_host.host.local_seat)
	if host_seat == "" and net_host.client != null:
		host_seat = str(net_host.client.seat)
	if host_seat == "":
		host_seat = "a"
	for raw in (net_host.host.session.seats as Dictionary).keys():
		var sid := str(raw)
		if sid != host_seat:
			out.append(sid)
	return out


## 房主中继局是否所有远端人类席位都已入席（PVE 仅房主一人时视为已齐）。
func _web_host_seats_joined() -> bool:
	if net_host == null or net_host.host == null:
		return false
	for raw in _web_host_remote_seats():
		if not net_host.host.is_seat_online(str(raw)):
			return false
	return true


func _lobby_leave_room() -> void:
	if lobby_client == null or lobby_token == "":
		_goto("lobby")
		return
	if _is_web() and lobby_match_seat == "a":
		# 网页版由房主浏览器裁定：房主离开即解散房间，不在大厅留下可被误加的死房。
		_lobby_track(lobby_client.close_room(lobby_token), "close_room")
		lobby_server_status = "正在关闭房间…"
		_render()
		return
	_lobby_track(lobby_client.leave_room(lobby_token), "leave")
	lobby_server_status = "正在离开房间…"
	_render()


## 误离/切后台后凭原凭证回原席；凭证失效才需要重新用房号或邀请加入。
func _lobby_rejoin_room() -> void:
	if lobby_token == "" or lobby_room_data.is_empty():
		lobby_server_status = "没有可回的席位，请用房号或邀请重新加入"
		_render()
		return
	if lobby_client == null or not lobby_client.opened:
		# 先连大厅，连上后自动回房，玩家不用再点一次。
		lobby_rejoin_pending = true
		lobby_server_status = "正在连接大厅，连上后回到房间 %s…" % \
			str(lobby_room_data.get("code", ""))
		_lobby_connect_default(true)
		return
	_lobby_track(lobby_client.rejoin_room(lobby_token), "rejoin")
	lobby_server_status = "正在回到原房间…"
	_render()


func _lobby_kick_guest(target_seat: String = "b") -> void:
	if lobby_client == null or lobby_token == "":
		return
	_lobby_track(lobby_client.kick_guest(lobby_token, target_seat), "kick")
	lobby_server_status = "正在踢出席位…"
	_render()


## 非房主自选换边：把自己移到对面阵营的空席（席位凭证不变，由大厅回执更新席位号）。
func _lobby_switch_side() -> void:
	if lobby_client == null or lobby_token == "" or lobby_match_seat == "":
		return
	if str(lobby_room_data.get("state", "")) != "waiting":
		return
	if lobby_match_seat == "a":
		_lobby_swap_sides()
		return
	if not _lobby_can_switch_side(lobby_match_seat):
		return
	var rev := int(lobby_room_data.get("rev", -1))
	var req: String = lobby_client.switch_side(lobby_token, rev)
	if req != "":
		_lobby_track(req, "switch_side")
		_lobby_remember_update(req, "switch_side", "", rev)
		lobby_server_status = "正在换边…"
		_render()


## 最近对局记录里本局的续局凭证；重入同一局时带上去，避免拿已消耗的 join token 入席。
func _lobby_resume_for(match_id_text: String) -> String:
	if match_id_text == "":
		return ""
	for raw in lobby_matches:
		if raw is Dictionary and str((raw as Dictionary).get("matchId", "")) == match_id_text:
			return str((raw as Dictionary).get("resume", ""))
	return ""


func _lobby_begin_match(invite_text: String, match_data: Dictionary,
		resume_token: String = "", lobby_info: Dictionary = {}) -> void:
	if net_guest != null:
		net_guest.stop()
	net_host = null
	var link_info := lobby_info
	if link_info.is_empty():
		link_info = _lobby_current_link_info(str(match_data.get("matchId", "")))
	var res: Dictionary = DirectMatchScript.join_text(invite_text, "", resume_token, link_info, Callable(), self)
	if not bool(res.get("ok", false)):
		lobby_server_status = "裁判邀请无法加入：" + str(res.get("error", ""))
		lobby_match_requested = false
		_render()
		return
	net_guest = res.get("guest")
	lobby_match_seat = str(net_guest.invite.get("seat", lobby_match_seat))
	_lobby_record_match(match_data, invite_text)
	lobby_server_status = "已取得本席邀请，正在连接裁判…"
	lobby_match_requested = true
	if page != "net_wait":
		_goto("net_wait")
	else:
		_render()


## 大厅局交给 GuestSeat 的重连材料。只有带本席席位凭证和服务器证书时才启用，
## 避免好友直连或没有连接大厅的旧记录被误当成大厅局。
func _lobby_link_info(match_id: String) -> Dictionary:
	var cert := lobby_server_cert.strip_edges()
	var token := lobby_token
	if token == "" or cert == "" or match_id == "":
		return {}
	return {"host": lobby_server_host.strip_edges(),
		"port": int(lobby_server_port), "cert": cert,
		"cn": lobby_server_cn, "token": token, "matchId": match_id}


## 只把当前大厅房间的席位凭证交给同编号对局，防止从“最近对局”点旧局时
## 误拿另一个房间的 token 去向大厅要邀请。
func _lobby_current_link_info(match_id: String) -> Dictionary:
	if match_id == "" or str(lobby_room_data.get("matchId", "")) != match_id:
		return {}
	return _lobby_link_info(match_id)


func _lobby_record_link_info(record: Dictionary) -> Dictionary:
	var cert := str(record.get("lobbyCert", "")).strip_edges()
	var token := str(record.get("lobbyToken", ""))
	var host := str(record.get("lobbyHost", "")).strip_edges()
	var port := int(record.get("lobbyPort", 0))
	if token == "" or cert == "" or host == "" or port <= 0:
		return {}
	return {"host": host, "port": port, "cert": cert,
		"cn": str(record.get("lobbyCn", "SCS Lobby")), "token": token,
		"matchId": str(record.get("matchId", ""))}


# ------------------------------------------------------------------ lobby
## 大厅照斯摩棱斯克那一套：房号 + 房名 + 两席（房主执一方、对手执另一方），
## 席位填满才允许房主开局。区别在于传输层：那边是 Node 服务端 + 轮询 seq，
## 这里还没有网络，房间存在本机进程里，空席位用 AI 或本机玩家补位。
func _side_text(side: String) -> String:
	if side == "axis":
		return "德军"
	if side == "soviet":
		return "苏军"
	if side == "allied":
		return "盟军"
	if side == "german":
		return "德军"
	return side


func _other_side(side: String) -> String:
	if side == "axis":
		return "soviet"
	if side == "soviet":
		return "axis"
	if side == "allied":
		return "german"
	if side == "german":
		return "allied"
	return side


## FJ 用 axis/allied，不能按罗斯托夫的 axis/soviet 硬配。
func _other_side_for(work_id: String, side: String) -> String:
	for raw in _work_by_id(work_id).get("sides", []):
		var sid := str(raw)
		if sid != side:
			return sid
	return _other_side(side)


func _room_row(parent: Control, r, y: float) -> void:
	var here: bool = r == room
	var normal := _style(C_INSET, C_AMBER if here else C_LINE, 6)
	var card := _panel(parent, Vector2(12, y), Vector2(476, 38), normal)
	_hit(card, func():
		room = r
		_goto("room"), normal, _style(C_CARD2, C_AMBER, 6))
	_add(card, _label(r.room_name, 10.5, C_TEXT), Vector2(12, 4), Vector2(250, 18))
	var meta := "%s · 待配置作品/剧本/阵营" % r.code
	if r.has_config():
		meta = "%s · %s · %s" % [r.code, _work_label(r.work_id),
			_scenario_label(r.work_id, r.scenario_id)]
	_add(card, _label(meta, 8, C_MUTED), Vector2(12, 22), Vector2(300, 14))
	var state_text := "你在房间" if here else ("已满" if r.seat_filled() else "可加入")
	var state := _label(state_text, 8.5, C_AMBER if here else C_MUTED)
	state.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_add(card, state, Vector2(348, 4), Vector2(116, 18))
	var seats := _label("尚未选阵营" if not r.has_config() \
		else "%s / %s" % [_work_side_name(r.work_id, r.host_seat),
			_work_side_name(r.work_id, r.guest_seat())], 8, C_DIM)
	seats.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_add(card, seats, Vector2(348, 22), Vector2(116, 14))


func _create_room() -> void:
	room = LobbyRoomData.new()
	room.setup(room_name_input)
	_init_room_config(room)
	LobbyRoomData.rooms.append(room)
	mode_from_room = false
	_goto("room")


## 房间内的默认配置：只列已开放联机的作品/剧本，阵营取该作品两侧之一。
## 房主可在房间页改选；改作品时剧本与阵营一起回落，避免留下别的作品的 id。
func _init_room_config(r) -> void:
	if r == null:
		return
	var wd := _work_by_id(str(r.work_id))
	if wd.is_empty() or not bool(wd.get("playable", false)) \
			or not NetCaps.work_has_open_scenario(str(r.work_id),
				wd.get("scenarios", []) as Array):
		r.work_id = ""
		for raw in _works:
			var candidate: Dictionary = raw
			if bool(candidate.get("playable", false)) \
					and NetCaps.work_has_open_scenario(str(candidate.get("id", "")),
						candidate.get("scenarios", []) as Array):
				r.work_id = str(candidate.get("id", ""))
				break
		wd = _work_by_id(str(r.work_id))
	var scens: Array = wd.get("scenarios", [])
	var sid := str(r.scenario_id)
	if sid == "" or _scenario_by_id(scens, sid).is_empty() \
			or not bool(NetCaps.scenario_gate(str(r.work_id), sid).get("ok", false)):
		r.scenario_id = ""
		for raw in scens:
			var sc: Dictionary = raw
			if bool(sc.get("playable", false)) \
					and bool(NetCaps.scenario_gate(str(r.work_id), str(sc.get("id", ""))).get("ok", false)):
				r.scenario_id = str(sc.get("id", ""))
				break
	var side_ids: Array = wd.get("sides", [])
	if side_ids.size() < 2:
		side_ids = ["axis", "soviet"]
	r.sides = side_ids.duplicate()
	if not r.sides.has(str(r.host_seat)):
		r.host_seat = str(r.sides[0])


# ------------------------------------------------------------------ room
func _render_room() -> void:
	var r = room
	if r == null:
		_goto("lobby")
		return
	_init_room_config(r)
	_header("房间", "lobby", r.room_name)
	_hint("你是房主：在房间里选择作品、剧本与阵营；补上对手后即可开局",
		Vector2(56, 52), 560.0)

	var head := _panel(page_root, Vector2(56, 78), Vector2(784, 118), _style(C_CARD, C_LINE, 7))
	_add(head, _label("房号", 8.5, C_MUTED), Vector2(18, 10), Vector2(60, 14))
	_add(head, _label(r.code, 26, C_TEXT), Vector2(16, 26), Vector2(220, 40))
	_add(head, _label("把房号报给对手即可加入（本机大厅由 AI 或本机玩家补位）", 7.8, C_DIM),
		Vector2(18, 74), Vector2(230, 28))

	# 作品 / 剧本 / 阵营：与服务器等待室同一口径，只列开放联机的选项。
	var work_opt := _option(head, Vector2(260, 30), Vector2(170, 24), "RoomWorkOpt", "", 8.0)
	for raw in _works:
		var wd: Dictionary = raw
		if not bool(wd.get("playable", false)):
			continue
		if not NetCaps.work_has_open_scenario(str(wd.get("id", "")),
				wd.get("scenarios", []) as Array):
			continue
		work_opt.add_item("作品 · " + _work_label(str(wd.get("id", ""))))
		work_opt.set_item_metadata(work_opt.item_count - 1, str(wd.get("id", "")))
		if str(wd.get("id", "")) == r.work_id:
			work_opt.select(work_opt.item_count - 1)
	work_opt.item_selected.connect(func(i: int):
		r.work_id = str(work_opt.get_item_metadata(i))
		r.scenario_id = ""
		_init_room_config(r)
		call_deferred("_render"))

	var scen_opt := _option(head, Vector2(436, 30), Vector2(180, 24), "RoomScenarioOpt", "", 8.0)
	for raw_scen in _work_by_id(r.work_id).get("scenarios", []):
		var sd: Dictionary = raw_scen
		var sid := str(sd.get("id", ""))
		if not bool(sd.get("playable", false)):
			continue
		if not bool(NetCaps.scenario_gate(r.work_id, sid).get("ok", false)):
			continue
		var shown := str(sd.get("nameZh", ""))
		if shown == "":
			shown = str(sd.get("name", sid))
		scen_opt.add_item("剧本 · %s %s" % [sid, shown])
		scen_opt.set_item_metadata(scen_opt.item_count - 1, sid)
		if sid == str(r.scenario_id):
			scen_opt.select(scen_opt.item_count - 1)
	scen_opt.item_selected.connect(func(i: int):
		r.scenario_id = str(scen_opt.get_item_metadata(i))
		call_deferred("_render"))

	var side_opt := _option(head, Vector2(622, 30), Vector2(146, 24), "RoomSideOpt", "", 8.0)
	for raw_sid in r.sides:
		var side_id := str(raw_sid)
		side_opt.add_item("阵营 · " + _work_side_name(r.work_id, side_id))
		side_opt.set_item_metadata(side_opt.item_count - 1, side_id)
		if side_id == str(r.host_seat):
			side_opt.select(side_opt.item_count - 1)
	side_opt.item_selected.connect(func(i: int):
		r.host_seat = str(side_opt.get_item_metadata(i))
		call_deferred("_render"))

	var lineup: String = "我方 %s · 对手 %s" % [
		_work_side_name(r.work_id, r.host_seat),
		_work_side_name(r.work_id, r.guest_seat())] if r.has_config() else "请先选择作品、剧本与阵营"
	_add(head, _label(lineup, 9, C_AMBER), Vector2(260, 62), Vector2(508, 16))
	var mode_text: String = "模式待定 · 先补对手" if not r.seat_filled() \
		else ("模式 " + r.mode() + " · 开局后按阶段交替行动")
	_add(head, _label(mode_text, 8, C_MUTED), Vector2(260, 84), Vector2(508, 14))

	var seats := _panel(page_root, Vector2(56, 206), Vector2(500, 124), _style(C_CARD, C_LINE, 7))
	_add(seats, _label("席位", 8.5, C_MUTED), Vector2(14, 8), Vector2(80, 14))
	_seat_row(seats, 28.0, r.host_seat, "房主", "你", true, r.work_id)
	_seat_row(seats, 68.0, r.guest_seat(), "对手", r.guest_label(), r.seat_filled(), r.work_id)

	var acts := _panel(page_root, Vector2(572, 206), Vector2(268, 124),
		_style(C_CARD2, C_LINE, 7))
	_add(acts, _label("对手", 8.5, C_MUTED), Vector2(14, 8), Vector2(80, 14))
	var leave := _panel(acts, Vector2(190, 6), Vector2(64, 20), _style(C_INSET, C_LINE, 4))
	var leave_label := _label("离开", 8, C_MUTED)
	leave_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_add(leave, leave_label, Vector2.ZERO, leave.size)
	_hit(leave, func(): _leave_room(r))
	if not r.seat_filled():
		_fill_button(acts, Vector2(14, 28), "AI 补位", func(): _fill_seat("ai"))
		_fill_button(acts, Vector2(14, 62), "本机双人", func(): _fill_seat("local"))
		_add(acts, _label("AI 补位即 PVE，本机双人即同机 PVP", 8, C_DIM),
			Vector2(14, 100), Vector2(240, 14))
	else:
		_add(acts, _label("%s 占 %s 席" % [r.guest_label(),
			_work_side_name(r.work_id, r.guest_seat())], 9, C_TEXT),
			Vector2(14, 26), Vector2(240, 16))
		var swap := _panel(acts, Vector2(14, 54), Vector2(110, 28), _style(C_INSET, C_LINE, 5))
		var swap_label := _label("换对手", 8.5, C_MUTED)
		swap_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_add(swap, swap_label, Vector2.ZERO, swap.size)
		_hit(swap, func():
			r.guest_kind = ""
			room = r
			_render())
		var can_go: bool = r.has_config()
		var go := _panel(acts, Vector2(134, 54), Vector2(120, 28),
			_style(C_GREEN if can_go else C_INSET,
				C_GREEN_LINE if can_go else C_LINE, 5))
		var go_label := _label("开局 →", 9.5,
			Color(0.92, 0.95, 0.89) if can_go else C_DIM)
		go_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_add(go, go_label, Vector2.ZERO, go.size)
		if can_go:
			_hit(go, func(): _start_from_room(r))
		if str(r.guest_kind) == "ai":
			_ai_difficulty_panel(acts, Vector2(14, 86), 240.0, false)


func _seat_row(parent: Control, y: float, side: String, role: String, who: String,
		filled: bool, work: String = "") -> void:
	var row := _panel(parent, Vector2(12, y), Vector2(476, 36),
		_style(C_INSET, C_GREEN_LINE if filled else C_LINE, 6))
	var dot := _panel(row, Vector2(10, 14), Vector2(8, 8),
		_style(C_GREEN_LINE if filled else C_DIM, Color(0, 0, 0, 0), 4))
	dot.size = Vector2(8, 8)
	_add(row, _label(_work_side_name(work, side) if work != "" else _side_text(side),
		10.5, C_TEXT), Vector2(28, 3), Vector2(200, 18))
	_add(row, _label(role, 8, C_DIM), Vector2(28, 20), Vector2(200, 14))
	var who_label := _label(who, 9.5, C_MUTED if not filled else C_AMBER)
	who_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_add(row, who_label, Vector2(316, 0), Vector2(146, 36))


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
	if r == null or not r.seat_filled() or not r.has_config():
		return
	mode_group = "multi"
	mode_name = r.mode()
	mode_from_room = true
	player_side = r.host_seat
	# 联机入口接上后，远端真人补位的房间固定本机执房主席；本机双人仍按热座跟随行动方。
	fixed_local_side = r.host_seat if str(r.guest_kind) in ["remote", "net"] else ""
	_start_game(str(r.work_id), str(r.scenario_id))


func _leave_room(r) -> void:
	if r != null:
		LobbyRoomData.rooms.erase(r)
	if room == r:
		room = null
	_goto("lobby")


# ------------------------------------------------------------------ launch
## 好友直连进入盘面：把已经建立的 HostSeat/GuestSeat 直接交给 app.gd，
## 菜单层停止 poll，避免两边抢同一批 WebSocket 消息。
func _start_net_game() -> void:
	if net_host == null and net_guest == null:
		return
	if net_host != null and (net_host.host == null or not _web_host_seats_joined()):
		return
	if net_guest != null and net_guest.status != "ready":
		return
	var app: Variant = GAME_SCENE.instantiate()
	app.name = "Main"
	app.game_mode = "NET"
	if net_host != null:
		app.net_host = net_host
		app.work_id = str(net_host.session.work_id)
		app.scenario_id = str(net_host.session.scenario_id)
	else:
		app.net_guest = net_guest
		app.work_id = str(net_guest.invite.get("workId", ""))
		app.scenario_id = str(net_guest.invite.get("scenarioId", ""))
	add_child(app)
	app.exit_to_menu.connect(_on_back_to_menu)
	page_root.visible = false
	_dim.visible = false
	_bg.visible = false
	set_process(false)


## 主菜单「读取存档」：把已装作品的单机档（SOLO/PVE）与联机档列在一起。
## 单机档点一下直接续局；联机档落到直连页并选好作品/剧本，再由玩家选本机阵营开新房。
func _render_saves() -> void:
	_header("读取存档", "main")
	var entries := _archive_entries()
	var hint_text := "还没有存档：局内右上 ≡ 菜单点「存档」保存当前对局。" if entries.is_empty() \
		else "%d 份存档 · 单机档直接续局；联机档打开直连页，按当前阵营重新分席开新房" % entries.size()
	_hint(hint_text, Vector2(56, 42), 800.0)
	var panel := _panel(page_root, Vector2(56, 64), Vector2(784, 338), _style(C_CARD, C_LINE, 7))
	if entries.is_empty():
		_add(panel, _label("暂无存档", 12, C_MUTED), Vector2(24, 22), Vector2(300, 20))
		_add(panel, _label("本机对局（SOLO / PVE）和联机房主都能在局内右上 ≡ 菜单点「存档」保存。", 9, C_DIM),
			Vector2(24, 50), Vector2(680, 18))
		return
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_add(panel, scroll, Vector2(10, 10), Vector2(764, 318))
	var list := VBoxContainer.new()
	list.add_theme_constant_override("separation", 6)
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(list)
	for e in entries:
		_archive_row(list, e)


func _archive_row(parent: Control, e: Dictionary) -> void:
	var net := str(e.get("kind", "")) == "net"
	var wid := str(e.get("work", ""))
	var sid := str(e.get("scenario", ""))
	var card := Panel.new()
	card.custom_minimum_size = Vector2(736, 52)
	var normal := _style(C_INSET, C_LINE, 6)
	var hover := _style(C_CARD2, C_AMBER, 6)
	card.add_theme_stylebox_override("panel", normal)
	parent.add_child(card)
	var accent := ColorRect.new()
	accent.color = C_AMBER if net else C_GREEN_LINE
	accent.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_add(card, accent, Vector2.ZERO, Vector2(3, 52))
	var badge := _panel(card, Vector2(12, 8), Vector2(38, 18),
		_style(C_CARD2, C_AMBER if net else C_GREEN_LINE, 4))
	var kind_label := _label("联机" if net else "单机", 8, C_AMBER if net else C_TEXT)
	kind_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_add(badge, kind_label, Vector2.ZERO, badge.size)
	var title := "%s · %s" % [_work_label(wid), _scenario_label(wid, sid)]
	var title_label := _label(title, 10, C_TEXT)
	title_label.clip_text = true
	title_label.tooltip_text = title
	_add(card, title_label, Vector2(60, 6), Vector2(560, 20))
	_add(card, _label(_archive_meta_text(e), 8.5, C_MUTED), Vector2(60, 27), Vector2(430, 15))
	var time_label := _label(_archive_time_text(int(e.get("savedAt", 0))), 8, C_DIM)
	time_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_add(card, time_label, Vector2(492, 27), Vector2(160, 15))
	var go := _label("去开房 ›" if net else "读取 ›", 9.5, C_AMBER)
	go.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_add(card, go, Vector2(656, 0), Vector2(74, 52))
	_hit(card, func(): _load_archive_entry(e), normal, hover)


func _archive_meta_text(e: Dictionary) -> String:
	var wid := str(e.get("work", ""))
	var parts: Array = []
	if str(e.get("kind", "")) == "net":
		var net_side := str(e.get("activeSide", ""))
		parts.append("联机对局")
		if net_side != "":
			parts.append(_work_side_name(wid, net_side) + " 行动")
	else:
		var mode := str(e.get("mode", ""))
		if mode == "PVE":
			parts.append("PVE · 你执" + _work_side_name(wid, str(e.get("player", ""))))
		else:
			parts.append("SOLO · 双方同机")
		var side := str(e.get("activeSide", ""))
		if side != "":
			parts.append(_work_side_name(wid, side) + " 行动")
	parts.append("第 %d 回合" % int(e.get("turn", 0)))
	if bool(e.get("backup", false)):
		parts.append("主档损坏·读取备份")
	return " · ".join(parts)


func _archive_time_text(ts: int) -> String:
	if ts <= 0:
		return ""
	var d := Time.get_datetime_dict_from_unix_time(ts)
	return "%04d-%02d-%02d %02d:%02d" % [int(d.get("year", 0)), int(d.get("month", 0)),
		int(d.get("day", 0)), int(d.get("hour", 0)), int(d.get("minute", 0))]


## 扫已装作品的全部剧本找存档记录（只读记录头，不重建盘面），新的排前面。
## 主菜单的份数与存档页的列表都走这一处，两边口径不会分叉；扫描结果按文件指纹缓存。
func _archive_entries() -> Array:
	var key := _archive_files_key()
	if key == _saves_key:
		return _saves_cache
	var out: Array = []
	for raw_work in _works:
		var wd: Dictionary = raw_work
		var wid := str(wd.get("id", ""))
		if wid == "":
			continue
		for raw_scen in wd.get("scenarios", []):
			var sid := str((raw_scen as Dictionary).get("id", ""))
			if sid == "":
				continue
			if archive.exists(wid, sid):
				var local_info := archive.info(wid, sid)
				if not local_info.is_empty():
					out.append(local_info)
			if net_archive.exists(wid, sid):
				var net_info = net_archive.info(wid, sid)
				if net_info is Dictionary and not (net_info as Dictionary).is_empty():
					out.append(net_info)
	out.sort_custom(func(a, b):
		return int((a as Dictionary).get("savedAt", 0)) > int((b as Dictionary).get("savedAt", 0)))
	_saves_cache = out
	_saves_key = key
	return out


## 已装作品全部存档档位的指纹：路径 + 修改时间 + 大小，任一变化都会重新扫。
func _archive_files_key() -> String:
	var parts: PackedStringArray = []
	for raw_work in _works:
		var wd: Dictionary = raw_work
		var wid := str(wd.get("id", ""))
		if wid == "":
			continue
		for raw_scen in wd.get("scenarios", []):
			var sid := str((raw_scen as Dictionary).get("id", ""))
			if sid == "":
				continue
			parts.append("L" + _archive_stamp(archive, wid, sid))
			parts.append("N" + _archive_stamp(net_archive, wid, sid))
	return "|".join(parts)


func _archive_stamp(store, wid: String, sid: String) -> String:
	var path := str(store.path_for(wid, sid))
	# 主档和回退用的 .bak 都算进指纹：读档会在主档坏掉时改读 .bak。
	return wid + "/" + sid + "/" + _file_stamp(path) + "/" + _file_stamp(path + ".bak")


func _file_stamp(path: String) -> String:
	if not FileAccess.file_exists(path):
		return "-"
	return "%d:%d" % [FileAccess.get_modified_time(path), FileAccess.get_size(path)]


func _archive_warning(title: String, text: String) -> void:
	var warning := AcceptDialog.new()
	warning.title = title
	warning.dialog_text = text
	add_child(warning)
	warning.close_requested.connect(warning.queue_free)
	warning.confirmed.connect(warning.queue_free)
	warning.popup_centered()


func _load_archive_entry(e: Dictionary) -> void:
	if mode_from_room or get_node_or_null("Main") != null:
		return
	var wid := str(e.get("work", ""))
	var sid := str(e.get("scenario", ""))
	if str(e.get("kind", "")) == "net":
		_open_net_archive(wid, sid)
		return
	_load_local_archive(wid, sid)


func _load_local_archive(wid: String, sid: String) -> void:
	if mode_from_room or get_node_or_null("Main") != null:
		return
	var saved := archive.load_game(wid, sid)
	if saved.has("error"):
		_archive_warning("无法续局", str(saved.error))
		return
	_launch_archive(saved, wid, sid)


## 读联机档不在这里直接开房：先落到直连页并选好作品/剧本，玩家确认本机阵营、
## 地址和端口后再点「读取联机档 →」重建席位开新房（跟直连页原流程一致）。
func _open_net_archive(wid: String, sid: String) -> void:
	if net_host != null or net_guest != null:
		_archive_warning("已有联机房间", "当前已有联机房间在运行：请先在直连页关闭它或进入盘面，再读取联机存档。")
		return
	mode_from_room = false
	fixed_local_side = ""
	var prev_work := work_id
	var prev_scenario := selected_scenario
	work_id = wid
	selected_scenario = sid
	_init_direct_pick()
	if work_id != wid or selected_scenario != sid:
		work_id = prev_work
		selected_scenario = prev_scenario
		_archive_warning("无法读取联机档", "该存档的作品或剧本当前未开放联机。")
		return
	net_status = "已选中联机存档，选好本机阵营后点「读取联机档 →」开新房"
	page = "net_direct"
	_render()


func _continue_archive() -> void:
	if mode_from_room or get_node_or_null("Main")!=null:
		return
	var saved := archive.load_game(work_id,selected_scenario)
	if saved.has("error"):
		_archive_warning("无法续局", str(saved.error))
		return
	_launch_archive(saved, work_id, selected_scenario)


## 局内菜单「读档」：用本剧本最新本机存档重建盘面，不绕回主菜单。
func _on_resume_save_requested(saved: Dictionary) -> void:
	var old := get_node_or_null("Main")
	if old != null:
		remove_child(old)
		old.queue_free()
	_launch_archive(saved, str(saved.get("work", work_id)),
		str(saved.get("scenario", selected_scenario)))


func _launch_archive(saved: Dictionary, work: String, sid: String) -> void:
	mode_from_room = false
	mode_group = "solo"
	mode_name = str(saved.get("mode", "SOLO"))
	player_side = str(saved.get("player", player_side))
	fixed_local_side = ""
	work_id = work
	selected_scenario = sid
	_start_game(work, sid, saved)


func _start_game(work: String, sid: String, saved := {}) -> void:
	var entry := _work_by_id(work)
	if not entry.is_empty():
		var pick := _scenario_by_id(entry.get("scenarios", []), sid)
		if not bool(entry.get("has_map", false)) or pick.is_empty():
			return
		if not bool(pick.get("playable", false)) and not bool(pick.get("preview", false)):
			return
		if (bool(pick.get("localOnly", false)) or bool(pick.get("preview", false))) and mode_name != "SOLO":
			return
		if mode_name == "NET":
			var net_gate: Dictionary = NetCaps.scenario_gate(work, sid)
			if not bool(net_gate.get("ok", false)):
				var why := str(net_gate.get("reason", "本剧本未开放联机"))
				lobby_server_status = why
				net_status = why
				call_deferred("_render")
				return
	work_id = work
	scenario_id = sid
	var app: Variant = GAME_SCENE.instantiate()
	app.name = "Main"
	app.work_id = work
	app.scenario_id = sid
	app.game_mode = mode_name
	app.local_side = fixed_local_side
	if not saved.is_empty():
		app.local_resume = saved
		app.player_side = saved.player
		app.ai_difficulty = saved.difficulty
	if mode_name.contains("PVE"):
		app.player_side = _resolve_player_side(work, player_side)
		# The shell sets ai_side from the work profile; the two works use
		# different side ids (axis/soviet vs german/allied).
		app.ai_side = ""
		app.ai_difficulty = AiDifficultyScript.normalize(saved.get("difficulty",ai_difficulty))
		app.model_opponent=model_opponent and not mode_from_room and ai_difficulty in ["veteran","ace"] and app.ai_difficulty in ["veteran","ace"]
	# 本机固定席位只属于这一次启动；回菜单后同机 PVP/SOLO 不应继承。
	fixed_local_side = ""
	add_child(app)
	app.exit_to_menu.connect(_on_back_to_menu)
	app.resume_save_requested.connect(_on_resume_save_requested)
	page_root.visible = false
	_dim.visible = false
	_bg.visible = false


func _on_back_to_menu() -> void:
	var app := get_node_or_null("Main")
	var used_guest := app != null and app.net_guest != null
	if app != null:
		remove_child(app)
		app.queue_free()
	if _is_web() and net_host != null and lobby_token != "" and lobby_match_seat == "a" \
			and lobby_client != null and lobby_client.opened:
		# 网页版房主退出盘面即离开房间：通知大厅解散房间并断开中继，客席会显示房主已离开。
		_lobby_track(lobby_client.close_room(lobby_token), "close_room")
		if net_host != null:
			net_host.stop()
			net_host = null
			net_invite = ""
		if net_guest != null:
			net_guest.stop()
			net_guest = null
		lobby_token = ""
		lobby_room_data = {}
		lobby_match_seat = ""
		lobby_match_requested = false
		lobby_ready_wanted = false
		lobby_start_inflight = false
		_lobby_room_sig = ""
	else:
		# 客席（网页/桌面大厅）退回主菜单：必须停掉客席客户端，否则菜单层还在替它
		# 轮询/回心跳，房主会一直把离场客席当在线，对局卡死。保留房号与席位凭证，
		# 之后可从大厅“回到房间”凭续局凭证重入。桌面直连房主保留 HostSeat
		# （好友直连页仍可点“进入联机盘面”回到原局），不在这里停。
		if used_guest and net_guest != null:
			net_guest.stop()
			net_guest = null
			lobby_match_requested = false
			lobby_ready_wanted = false
			lobby_start_inflight = false
			lobby_online_ms = 0
	page_root.visible = true
	_dim.visible = true
	_bg.visible = true
	# 盘面退出后回到菜单歌单，不留着上一局那一方的曲子。
	BgmPlayerScript.menu()
	page = "main"
	mode_name = ""
	fixed_local_side = ""
	scenario_id = ""
	set_process(true)
	_render()
