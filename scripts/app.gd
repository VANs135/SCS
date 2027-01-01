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
## 0 = this game rolls a fresh dice seed; other values replay that sequence
## (used by tests, replays and later by the headless training env).
var game_seed := 0

## PVE: the human runs player_side, the responder runs ai_side. The AI plays its
## half-turns by itself once the player's half-turn is over.
## 外壳只认 AiCommander 这门面；当前门面里挂 SimpleAI 作基线决策核。
const AiCommanderScript = preload("res://scripts/ai/ai_commander.gd")
const AiDifficultyScript = preload("res://scripts/ai/ai_difficulty.gd")
const ViewMirror = preload("res://scripts/net/view_mirror.gd")
const NetCaps = preload("res://scripts/net/net_caps.gd")
const GuideWindowScript = preload("res://scripts/ui/guide_window.gd")
const TablesWindowScript = preload("res://scripts/ui/tables_window.gd")
const OrientationGuardScript = preload("res://scripts/ui/orientation_guard.gd")
const VictoryDetailsScript = preload("res://scripts/core/victory_details.gd")
const VictoryWatch = preload("res://scripts/ui/victory_watch.gd")
const Staff = preload("res://scripts/ai/ai_staff.gd")
const StaffConsult = preload("res://scripts/ui/staff_consult.gd")
const StaffOrders = preload("res://scripts/ai/ai_staff_orders.gd")
const StaffDock = preload("res://scripts/ui/staff_dock.gd")
const StaffArchive = preload("res://scripts/ai/staff_archive.gd")
const NetArchive = preload("res://scripts/net/net_archive.gd")
const StaffGoal = preload("res://scripts/ai/staff_goal.gd")
const HexTip = preload("res://scripts/ui/hex_tip.gd")
## 背景音乐走 autoload 起的唯一实例；静态入口调用，不依赖 class_name 全局缓存。
const BgmPlayerScript = preload("res://scripts/ui/bgm_player.gd")
const TerrainNames = preload("res://scripts/core/terrain_names.gd")
var staff_dock: StaffDock
var _hex_tip: HexTip
var _hex_tip_until := 0
var _staff_orders := StaffOrders.new()
const StaffClient = preload("res://scripts/ai/deepseek_staff.gd")
const WebStaffClient = preload("res://scripts/ai/web_staff.gd")
var _staff_client: StaffClient = WebStaffClient.new() if OS.has_feature("web") else StaffClient.new()
## 炮击窗里的空军按“一枚空袭标记一项”列出来，和炮兵一起多选：
## 正牌 `air_strike#r1`、`air_strike#r2`…，拆分子 `air_strike#b1`…（1.9b 只出现在
## 有拆分机制的作品；INS 的 1.11 没有拆分子）。旧值 `air_strike` 仍算正牌第 1 枚。
const BARRAGE_AIR := "air_strike"
# 06/08 两张战斗卡共用：中上、同宽，左边留给战果/撤退/推进窗。
const COMBAT_CARD_W := 272.0
const COMBAT_CARD_Y := 38.0
const TURN_NOTICE_W := 420.0
const TURN_NOTICE_H := 184.0
## 战后选择窗的算子格统一压到 36px，六处堆叠也能把确认键留在屏内。
const CHOICE_CELL := Vector2(36, 36)
## 撤退落点格再收一格：每枚算子下方还要放去向标签，六处堆叠也得留出底边。
const RETREAT_CELL := Vector2(32, 32)
## 推进窗同样要托住六处堆叠：算子格 30px，组号/已选数并到左侧窄列。
const ADVANCE_CELL := Vector2(30, 30)

# 侧别 id 属于作品数据；这里只存“人类选了哪一边”，开局时按 profile 补齐。
var player_side := ""
var ai_side := ""
## 本机固定席位：联机时由房间座位传入，不随 active_side 切视角。
## 空值表示“跟随当前行动方”，用于 SOLO 和同机 PVP/热座。
var local_side := ""
## 好友直连盘面：由一个 HostSeat 或 GuestSeat 注入；房主用裁判的 GameState，
## 客机用本地镜像 GameState，所有可见动作都走裁判命令/答复入口。
var net_host = null
var net_guest = null
var net_seat := ""
## 联机 PVE：AI 方 side -> 难度（裁判随视图下发；PVP 时为空）。有它就按单机 PVE
## 同一套界面流程走：AI 芯片、AI 行动中、上一行动报告；本机仍只做展示不代打。
var net_ai_sides: Dictionary = {}
var _net_ai_report_seq := -1
var _net_last_seq := -1
var _net_game_over_shown := false
var _net_last_error := ""
## 上一次处理过的拒绝事件序号（ClientSession.error_seq）：同文案的重复拒绝也要清理挂起态。
var _net_last_error_seq := 0
var _net_view_dirty_refresh := false
var _net_last_decision_id := ""
## 收到新回执/补同步/被拒时置真：下一次 poll 重新评估当前待选（同 id 也重开）。
var _net_decision_dirty := false
## 上一次看到的 welcome 计数：resync welcome 不改 seq，靠它判断“重连回来了”。
var _net_last_welcome := 0
## 视图 meta（撤销/阶段锁/花色）只在 seq 或 welcome 变化时重读，避免每帧深拷贝。
var _net_meta_seq := -2
var _net_meta_welcome := -2
## 房主 PVE 的 AI 视图同步节流：只在 AI 报告序号或 AI 方变化时重读。
var _net_host_ai_sig := -2
var _net_host_ai_sides_n := -1
var _net_last_combat_sig := ""
var _net_last_air_sig := ""
var _net_last_engineer_sig := ""
## 联机空投/规划提交前先记下所选算子所在的整排名册：裁判回执落地后，
## INS 名册会把刚落的算子过滤掉，回执后再反查就找不到这一排了。
var _net_air_pool_uid := ""
var _net_air_pool: Array = []
var _net_status_label: Label
var _net_status_last := ""
var _net_decision_panel: PanelContainer
var _net_decision_title: Label
var _net_decision_body: VBoxContainer
var _net_decision_id := ""
var _net_decision_kind := ""
var _net_decision_data: Dictionary = {}
var _net_interrupt: Dictionary = {}   # 1.6b 插入态（裁判下发）：{side, kind, ...}
var _net_interrupt_requested := ""    # 已发出 air_interrupt_begin、裁判视图尚未回来的插入方
var _net_pending_barrage: Dictionary = {}   # 1.6b/1.6e 已宣布未结算的炮击（裁判下发）
var _net_busy := false
## 联机界面自动刷新节流：网络局面变化先累计，非边界最多约 12.5Hz 刷新一次；
## 本席操作回执、待选/插入/炮击窗、重连补同步与终局仍立即刷新。
const NET_UI_REFRESH_MS := 80
var _net_refresh_due := false
var _net_refresh_force := false
var _net_refresh_last_ms := 0
var _net_refresh_count := 0
var _net_local_op_pending := false
var _net_in_process := false
## 联机撤销：可用性由裁判随本席视图下发（controller 本地镜像没有撤回栈）；
## 自己发出 undo 后在回执到达前先按 pending 锁住按钮，避免重复提交。
var _net_undo_info: Dictionary = {}
var _net_undo_pending := false
## 多人同方阶段锁定（裁判随本席视图下发）：active 方所有席位都锁定才推进；
## 本席锁定时按钮改为“再点取消”，其他提交先在本机拦住。
var _net_phase_locks: Dictionary = {}   # {seats: [...], need: n}
var _net_my_phase_locked := false
var _net_team_size := 1
## 本席花色（裁判随本席视图 seatSuit 下发），仅用于本地画笔/光标配色。
var _net_my_suit := -1
## 客机在途的 end_phase：避免回包前连点两次带旧 seq 被拒；-1 表示无在途。
var _net_end_pending_seq := -1
var _net_host_ai_error := ""
## 联机移动：客机点击落点后先把 move 交给裁判，等本席视图确认单位已到格
## 再回选落点；否则镜像会在下一次 poll 把本地移动覆盖掉。
var _net_move_pending: Dictionary = {}
var _net_pending_finish_ids: Array = []
## 联机终态（房主已离开/房间已关闭等）只弹一次“回主菜单”提示。
var _net_disconnect_shown := false
var ai
## PVE 对手的决策档位。主菜单在开局前写入；直接打开场景时回落到老兵。
var ai_difficulty := "veteran"
const Opponent = preload("res://scripts/ai/ai_opponent.gd")
var model_opponent := false
var _opponent_checked := []
var _opponent_status := ""
var ai_delay := 0.08
var ai_march_step := 0.075
var _ai_running := false
## 参谋托管：本地决策核代管当前行动方的一个阶段或整个回合，随时可停；
## 与联机/DeepSeek 无关，不发起任何联网请求。
var _staff_auto_running := false
var _staff_auto_mode := ""
var _staff_auto_origin := []
var _staff_auto_side := ""
var _staff_auto_token := 0
var _staff_auto_brain = null
var _staff_goal: StaffGoal
var local_resume := {}
var archive = StaffArchive.new()
var net_archive = NetArchive.new()
var _staff_waiting_enemy := false
var staff_auto_delay := 0.12
## 编制级 AI 指挥：按行动方存 {fid: {label, unit_ids, commander, core, sig, rev}}。
## 参谋室打开时暂停，收起后自动只操作被指派编制，玩家可同时操作其他编制。
var _formation_ai: Dictionary = {}
var campaign := preload("res://scripts/ai/staff_campaign.gd").new()
var _commanded := {}
var _formation_ai_ticking := false
var formation_ai_delay := 0.12

signal exit_to_menu
signal resume_save_requested(saved: Dictionary)

var top_bar: PanelContainer
var menu_chip: PanelContainer
var menu_popup: PopupMenu
var guide_window
var tables_window
## 底栏常驻的「表格」键（表格窗入口，不再藏在右上菜单里）。
var tables_button: Button
## 局内「设置」窗：全屏 / 界面缩放 / 盘面填色 / 恢复默认，改完即时生效并落盘。
var settings_window: PanelContainer
## 回主菜单的二次确认小窗：跟结算提示不是一只框，只摆一句提醒和两个按钮。
var exit_confirm: PanelContainer
var exit_confirm_body: Label
var exit_confirm_cancel: Button
var exit_confirm_go: Button
var log_dialog: FileDialog
var tool_bar: PanelContainer
## 联机协作工具：画笔 / 标记 / 擦除（仅联机盘面显示，不进入规则）。
var overlay_paint_button: Button
var overlay_mark_button: Button
var overlay_erase_button: Button
var overlay_clear_button: Button
var overlay_erase_size_button: Button
var overlay_color_button: Button
var overlay_palette: PopupPanel
var overlay_erase_palette: PopupPanel
var overlay_erase_size_slider: HSlider
var overlay_erase_size_label: Label
var weather_chip: PanelContainer
var weather_label: Label
var weather_icon: TextureRect
var weather_textures: Dictionary = {}
var weather_popup: PanelContainer
var weather_body: VBoxContainer
var odds_pill: PanelContainer
var mode_banner: PanelContainer
var mode_banner_label: Label
var mode_close: Button
## 回合/阶段切换的轻提示：只有一行文字，不挡盘面，也不用按钮关闭。
var phase_banner: PanelContainer
var phase_banner_label: Label
var phase_banner_timer: Timer
var _phase_banner_sig := ""
var turn_label: Label
var vp_label: Label
var _lift_label: Label
## 顶栏的空运点数芯片；防空交接时和进攻方控件一起收起。
var _lift_chip: Control
var _track_hint: Label
var _track_timer: Timer
var _track_key := ""
var _track_anchor := Vector2.ZERO
var _hint_turn := 0
var phase_chip: PanelContainer
var phase_chip_label: Label
var air_chip: PanelContainer
var ammo_chip: PanelContainer
var ammo_chip_row: HBoxContainer
## PVE 顶栏的只读 AI 状态；SOLO / NET 隐藏。它不提供规则查询或难度切换。
var ai_chip: PanelContainer
var ai_chip_label: Label
var _ai_last_report := ""
var air_marks: HBoxContainer
var odds_label: Label
var toggle_zone: Button
var toggle_vp: Button
var toggle_supply: Button
var undo_button: Button
var end_button: Button
var setup_auto_button: Button
var setup_ferry_button: Button
## INS 2.1: DZ 放置窗与空降名册窗。
var dz_window: PanelContainer
var dz_list: VBoxContainer
var dz_hint: Label
var dz_ok_button: Button
var dz_hist_button: Button
var air_window: PanelContainer
var air_list: VBoxContainer
var air_title: Label
var air_points_label: Label
## 散射/地形损失等本方盘面选格的补充文字，不和空袭安排混在同一段。
var air_pending_label: Label
## 飘散窗右侧的当前单位贴图示意；只在本方待选飘散时出现。
var air_body_row: HBoxContainer
var air_text_col: VBoxContainer
var air_scatter_preview_frame: PanelContainer
var air_scatter_preview: TextureRect
## 防空属于防守方，单独一张窗口；不能和进攻方空袭窗口共用。
var air_aa_window: PanelContainer
var air_aa_title: Label
var air_aa_text: Label
var air_aa_pass: Button
var air_aa_guns: GridContainer
var air_aa_scroll: ScrollContainer
var air_aa_fire: Button
var _aa_sel: Array = []
var _aa_buttons: Dictionary = {}
var _aa_sel_uid := ""
var _aa_sel_hex := ""
## 防空 pending 期间，进攻方的撤回与结束阶段按钮先挂起，不把进攻方操作交给防守方。
var _air_aa_hold := false
var _air_aa_hold_side := ""
var _aa_sig := ""
## PVE：防空属于 AI 时，由它自己决定，不把防守方的窗口交给玩家。
var _ai_aa_queued := false
var air_plan_mode: OptionButton
var air_plan_actions: HBoxContainer
var air_plan_resolve: Button
var air_plan_history: Button
var air_plan_focus: Button
var air_plan_pass: Button
var air_plan_review: Button
var _air_scatter_focus := ""
var _air_cells := {}
var _air_selected := ""
var _air_list_page := ""
var evacuate_button: Button
var _work_rule_actions: Array = []
## 1.7b 撤标后异地重放：先进入选格模式，盘面高亮射程内可放格，再点格落标。
var _standing_pick_uid := ""
var _standing_pick_hexes: Array = []
## 盘面右键 / 触摸长按弹出的作品专规动作菜单。只保留这一处入口。
var rule_popup: PopupMenu
var air_tabs: HBoxContainer
var air_open_button: Button
var air_close_button: Button
## 3.3: 德军增援入场区平移（入场 / 顺一区 / 逆一区）。按入场区分页，页内是算子图面。
var reinf_window: PanelContainer
var reinf_open_button: Button
var reinf_list: VBoxContainer
var reinf_tabs: HBoxContainer
var reinf_title: Label
var reinf_hint: Label
## 整个窗口只此一个「自动入场」：按当前入场区把该区待入场编制一次铺开。
var reinf_auto_button: Button
var _reinf_sig := ""
var _reinf_tab := ""
var _reinf_open := true
var _reinf_was_on := false
## 窗口里选中的算子与所属那组（选中后盘面高亮可入场格）。
var _reinf_sel: Array = []
var _reinf_sel_group := -1
var _reinf_hexes: Array = []
## 回合记录轨：点格子展开该回合的援军算子（不写字，直接看图面）。
var track_window: PanelContainer
var track_body: VBoxContainer
var track_title: Label
var _track_turn := 0
## 3.2 爆桥：德军在盟军进入桥端时决定爆不爆，窗口只有桥计数器与两个按钮。
var bridge_window: PanelContainer
var bridge_tex: TextureRect
var bridge_title: Label
var bridge_hint: Label
var bridge_blow_button: Button
var bridge_hold_button: Button
var bridge_counter_label: Label
var counters: Dictionary = {}
## 缩放后的贴图缓存：同一张标记图不必每次刷新都 get_image/resize/新建 ImageTexture。
var _tex_resize_cache: Dictionary = {}
## DZ/LZ 放置窗的重建签名：状态没变就不重摆按钮，避免点击时反复上传标记贴图。
var _dz_window_sig := ""
## 空降 1.12a(d) 警戒圈：按回合状态缓存，只在局面真的变化时重算。
var _airdrop_warn_key := ""
var _airdrop_warn_cache: Dictionary = {}
var _air_sig := ""
var _air_open := true
var _air_tab := ""

var _weather_timer: Timer
var _weather_hold: Timer
var _weather_held := false
var _weather_touch_was_open := false

## One-line, non-blocking note (AI half-turn report); disappears on its own.
var toast: PanelContainer
var toast_label: Label
var toast_timer: Timer

## Board overlays the player can switch on/off from the tool bar.
var show_zoc := false
var show_vp := true
var show_supply := false
var _auto_supply := false

var dialog: PanelContainer
var dialog_title: Label
var dialog_body: RichTextLabel
var dialog_ok: Button
var dialog_collapse: Button
## 收起结算窗后留的小入口，点一下把结算窗放回来。
var dialog_restore: Button
var _dialog_exits := false
## 玩家回合开始时的天气/时段变化信息框；只在状态相对本人上一回合变化时弹。
var turn_notice: PanelContainer
var turn_notice_title: Label
var turn_notice_change: Label
var turn_notice_body: RichTextLabel
var turn_notice_ok: Button
## side -> {"turn": int, "key": String}：每个玩家席各自的上次回合开始状态。
var _turn_notice_seen: Dictionary = {}
var _last_phase := -1
## 上一次算过移动范围/战斗目标的阶段：换阶段就把旧范围作废。
var _last_ctx_phase := -1

## 战斗/炮击结果走盘面上方的小卡片，不再开整屏模态框。
var result_card: PanelContainer
var result_title: Label
var result_sub: Label
var result_combat: VBoxContainer
var result_stats: HBoxContainer
var result_atk: Label
var result_atk_cap: Label
var result_odds: Label
var result_odds_cap: Label
var result_def: Label
var result_def_cap: Label
var result_body: RichTextLabel
var result_dice: HBoxContainer
var result_combat_dice: HBoxContainer
var result_dice_sum: Label
var result_result: Label
var result_result_hint: Label
var result_crt_head: Label
var result_crt_grid: GridContainer
var result_crt_note: Label
var result_timer: Timer
var result_card_tween: Tween
## 08 战斗预判卡：选中目标时贴右侧，和 06 结算卡同一套版式。
var preview_card: PanelContainer
var preview_title: Label
var preview_sub: Label
var preview_combat: VBoxContainer
var preview_atk: Label
var preview_atk_cap: Label
var preview_odds: Label
var preview_odds_cap: Label
var preview_def: Label
var preview_def_cap: Label
var preview_crt_head: Label
var preview_crt_grid: GridContainer
var preview_crt_note: Label
var preview_body: RichTextLabel
## 指派阶段（还没确认开打）那一次探测：胜算条不出、预判卡只写战雾口径。
var _assign_probe: Dictionary = {}
var _assign_probe_hx := ""

## 空袭芯片/模式条用双方自己的飞机贴图，不再画 ✈ 符号。
var mode_icon: TextureRect
var air_markers: Dictionary = {}
## 1.9b 拆分子不是正牌的缩小版：德军 2 点 / 苏军 1 点各有专用标记。
var air_breakdown_markers: Dictionary = {}
## 地图回合记录轨上的双方回合标记（GE_TURN / SU_TURN 贴图）。
var turn_markers: Dictionary = {}

## 一块面板里选中的多个堆叠（战斗阶段），以及可双击行进的整片范围。
var selected_stacks: Array = []
## 鼠标压住的目标格；预判卡优先跟它，触屏没有悬停时退回首目标。
var _preview_hex := ""
## 战后三段玩家选择：战果承受（损失/9.2 改判）→ 撤退落点 → 推进单位。
var choice_card: PanelContainer
var choice_title: Label
var choice_sub: Label
var choice_count: Label
var choice_list: VBoxContainer
var choice_note: Label
var choice_ok: Button
var choice_alt: Button
var choice_undo: Button
var _cd: Dictionary = {}
var _closs_log: Dictionary = {"def": [], "atk": []}   # prefix -> 按点击顺序记的每一“点”损失
var _retloss_log: Array = []
var _cplan: Dictionary = {}
var _cstage := ""
## 6.0b：单个目标只能出一枚，突袭单位由玩家在候选里指定。
var _orp_target := ""
var _orp_ids: Array = []
var _orp_pick := ""
## 9.0b/9.0d：撤退折损等待玩家指定承担单位。
var _retloss_pick: Dictionary = {}


## 结算流程阶段一开，结算卡就不能再吞点击：撤退/推进要点卡下面的格子。
## 收掉选择窗后恢复「点卡即关」。
func _set_cstage(value: String) -> void:
	_cstage = value
	if choice_undo != null and not ["loss", "retloss", "steploss"].has(value):
		choice_undo.visible = false
	_sync_result_card_mouse()
	_sync_end_button_state()


func _sync_result_card_mouse() -> void:
	if result_card == null:
		return
	result_card.mouse_filter = Control.MOUSE_FILTER_STOP if _cstage == "" and result_card.visible \
		else Control.MOUSE_FILTER_IGNORE
var _cside := ""
var _cprefix := ""
var _csides: Array = []
var _csidx := 0
var _closs: Dictionary = {}   # prefix -> {uid: 已承担步数}
var _cconv: Dictionary = {}   # prefix -> 改判成损失的格数
var _cretreat_paths := {}             # prefix -> {uid: 逐格撤退路径}
var _csteps := 0              # 本侧实际撤退格数
var _cactive := ""            # 撤退面板里正在选落点的单位
var _csel: Array = []         # 撤退时当前选中的一枚；同堆可逐个选不同落点
var _cadv: Array = []
var _cadv_focus := ""         # 推进面板里正在编辑路径的单位
var _cpaths: Dictionary = {}  # 10.0：uid -> 目标格之后的独立推进路径
var _oss_queue: Array = []    # 4.0a 待处理的超堆叠格 [{hex, ids, excess}]
var _oss_pick: Array = []     # 玩家点选要消灭的单位
var _oss_after: Dictionary = {}
## 1.10a：炮击/空袭的 Kill Roll 落在多单位格时，等玩家点选减损单位再续算。
var _br_target := ""
var _br_left: Array = []
var _br_results: Array = []
var _br_last := ""
var _br_choices: Array = []   # [{slot:"kill"|"step", pending:{...}, holder:{...}, target:""}]
var _sl_pick := ""
var _sl_choice: Dictionary = {}
var _sl_then := "barrage"   # 点选结束后回到哪条流程：barrage / air
var _air_step_after: Dictionary = {}
## 多枚空袭一次确认后的连续结算队列；每枚仍各自掷骰、各自点减损。
var _air_batch_after: Dictionary = {}
## 10.0：多格推进时每个单位各自从目标格往外的落点序列。
## 战果结算期间临时“看一眼”的堆叠格：只有它能让左侧堆叠窗在结算流程中重新出现。
var _peek_hex := ""
var _reachable_all := {}
# 选中那一刻算好的走法场：点击移动直接复用，省掉一次 20 ms 的 Dijkstra。
var _reach_field: Dictionary = {}
var _reach_sig: Dictionary = {}
var _reach_fields: Dictionary = {}   # uid -> walk field of every selected counter
## uid -> {sig, count, field}：选同一堆叠、状态没变时复用 Dijkstra 结果。
var _walk_field_cache: Dictionary = {}
var _marching := false
## Destination of the current march animation. A double-click can arrive while
## the first click is still animating; remember the target so the second click
## can turn the move into "arrive and stop" instead of being dropped.
var _march_dest := ""
var _stop_after_march := false
## 行进途中又点的格：这一段走完落位后再接着走，不把这一下点击丢掉。
var _pending_hex := ""
var _pending_stop := false
## 掷骰前的参战指派：目标格、全部可选单位、当前勾选。
var _assign_target := ""
var _assign_all: Array = []
var _assign_ids: Array = []
## 掷骰已出、战果卡还开着：等玩家看完（点卡）再进损失/撤退/推进。
var _pending_choice: Dictionary = {}

var mode := "normal"          # normal | move | combat | overrun | air | barrage_target | engineer
## 1.15 工兵作业态：选中的工兵、干什么（ferry / bridge / ferry_down）、可选格边。
var _eng_mode := false
var _eng_uid := ""
var _eng_kind := ""
var _eng_cands: Array = []
var selected_hex := ""
var selected_units: Array = []
## 这一格的全部本方单位（窗口要按它摆图面），selected_units 只是其中被选中的那些。
var stack_all: Array = []
var selected_unit := ""
var stack_expanded := false
## 道路行军/移动阶段点字母入场区（INS 印图 A–L）的堆叠，或移动阶段点
## 本回合增援到场格的堆叠：这里不是普通堆叠，左侧按“入场单位窗口”列全堆，
## 默认一个都不选；道路行军一次只挑一枚，移动阶段可自己多选后整批离开。
## 入场是挑选单位，不是整堆全选后逐个去掉。地图上的普通堆叠窗不变。
var entry_pick_open := false
var entry_single_pick := false
## During setup, double-clicking an anchor stack opens its counters. `true`
## means the floating stack panel is showing the setup stack at `selected_hex`.
var setup_stack_open := false
var barrage_target := ""
var barrage_candidates: Array = []
var barrage_picked: Array = []      # 1.6e 多选炮兵，确认后依次结算
## 这一格能并进炮击的空军项（一枚空袭标记一项），与炮兵一起在同一个窗里多选。
var barrage_air_picks: Array = []

var _movement_targets: Array = []
var _combat_targets: Array = []
var _overrun_targets: Array = []
var _air_targets: Array = []
var _air_mode := false
var _air_chip_clickable := false
var _air_for := ""                  # 进入空袭模式时锁定用谁的标记（1.6b 德军可插入）
var _air_resume: Dictionary = {}    # 插入式空袭前的选择，打完还回去
var _air_pick_hex := ""             # 1.9 点名窗当前格
var _air_pick_side := ""
var _air_pick_split := false         # 增援阶段拆分局（与点名窗共用一张窗）
var _air_pick_await_target := false  # AFB 连续空袭：上一格已结算，等玩家点下一个目标格
var _air_pick_busy := false          # 空袭已提交、正在结算/等待联机回包，暂禁重复点击
var _air_pick_last_hex := ""         # 连续空袭等待下一目标时提示上一格
var _air_pick_sync_sig := ""        # 联机同步刷新时判断点名窗卡面是否需要重建
var air_pick_window: PanelContainer
var air_pick_title: Label
var air_pick_hint: Label
var air_pick_grid: GridContainer
var air_pick_bd_grid: GridContainer
var air_pick_rows: VBoxContainer
var air_pick_unsp_label: Label
var air_pick_bd_label: Label
var air_pick_fire: Button
var air_pick_zero: Button
var air_pick_list: VBoxContainer
var _air_pick_sel := 0
var _air_pick_sels: Dictionary = {}      # 任意勾选的未拆分算子（不是前缀数量）
var _air_pick_bd := false
var _air_pick_bd_index := -1
var _air_pick_cards: Array = []
var _air_pick_bd_cards: Array = []
var _air_pick_bd_card: Button
var _air_pick_split_cap := 0
var air_split_window: PanelContainer
var air_split_title: Label
var air_split_list: VBoxContainer
var _air_split_closed: Dictionary = {}   # "turn/side" -> 本轮已经点过“不拆”
var _air_split_user_open := false        # 顶栏空军按钮点开拆分窗，不自动弹
var _air_split_open_key := ""
var repl_window: PanelContainer
var repl_title: Label
var repl_points: Label
var repl_scroll: ScrollContainer
var repl_list: VBoxContainer
var repl_hint: Label
var _repl_hexes: Array = []
var _repl_board_hexes: Array = []
var _repl_undo: Dictionary = {}     # 本回合由玩家点满、可再点一次撤销的算子
var _repl_drawn_sel: Array = []     # 死杯已抽出、窗口中正在选中的待放算子
var _repl_ui_key := ""
var _combat_previews: Dictionary = {}


## 骰子：手绘点面，翻滚一会儿再落地，不依赖字体里有没有 ⚀……⚅。
class DieFace:
	extends Control
	var value := 6
	var rolling := false
	var _elapsed := 0.0
	var _duration := 0.45
	var _target := 6
	signal landed

	func _init(px := 30.0) -> void:
		custom_minimum_size = Vector2(px, px)
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func roll(target: int, dur := 0.45, delay := 0.0) -> void:
		_target = clampi(target, 1, 6)
		_duration = dur
		_elapsed = -delay
		rolling = true
		pivot_offset = size * 0.5
		set_process(true)

	func _process(delta: float) -> void:
		if not rolling:
			return
		_elapsed += delta
		if _elapsed < 0.0:
			return
		value = randi_range(1, 6)
		# 翻滚时轻轻晃一下，落定时再弹回正位。
		rotation = sin(_elapsed * 42.0) * 0.10
		queue_redraw()
		if _elapsed >= _duration:
			rolling = false
			value = _target
			rotation = 0.0
			set_process(false)
			pivot_offset = size * 0.5
			scale = Vector2(1.3, 1.3)
			var tw := create_tween()
			tw.tween_property(self, "scale", Vector2.ONE, 0.16).set_trans(Tween.TRANS_BACK)
			queue_redraw()
			landed.emit()

	func _draw() -> void:
		var px := minf(size.x, size.y)
		var r := Rect2(Vector2(1.5, 1.5), Vector2(px, px) - Vector2(3, 3))
		draw_rect(r, Color(0.95, 0.90, 0.80, 1.0), true)
		draw_rect(r, Color(0.58, 0.44, 0.22, 1.0), false, 1.4)
		var c := r.position + r.size * 0.5
		var d := px * 0.24
		var dot := maxf(1.6, px * 0.085)
		var pts: Array = []
		match value:
			1:
				pts = [Vector2.ZERO]
			2:
				pts = [Vector2(-d, -d), Vector2(d, d)]
			3:
				pts = [Vector2(-d, -d), Vector2.ZERO, Vector2(d, d)]
			4:
				pts = [Vector2(-d, -d), Vector2(d, -d), Vector2(-d, d), Vector2(d, d)]
			5:
				pts = [Vector2(-d, -d), Vector2(d, -d), Vector2.ZERO,
					Vector2(-d, d), Vector2(d, d)]
			6:
				pts = [Vector2(-d, -d), Vector2(d, -d), Vector2(-d, 0.0),
					Vector2(d, 0.0), Vector2(-d, d), Vector2(d, d)]
		for p in pts:
			draw_circle(c + p, dot, Color(0.16, 0.12, 0.08))


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var bg := ColorRect.new()
	bg.color = Color(0.043, 0.035, 0.027)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var guard = OrientationGuardScript.new()
	guard.name = "OrientationGuard"
	add_child(guard)

	air_markers = _load_air_markers()
	turn_markers = _load_turn_markers()
	weather_textures = _load_weather_textures()
	_build_board()
	_build_hex_tip()
	_build_top_bar()
	_build_menu_chip()
	_build_setup_auto()
	_build_mode_banner()
	_build_phase_banner()
	_build_panel()
	_build_weather()
	_build_tools()
	_build_toast()
	_build_dialog()
	_build_turn_notice()
	_build_result_card()
	_build_dz_window()
	_build_air_window()
	_build_air_aa_window()
	_build_air_pick()
	_build_air_split()
	_build_reinf_window()
	_build_repl_window()
	_build_track_window()
	_build_bridge_window()

	state = GameState.new()
	_air_split_closed.clear()
	if work_id == "":
		work_id = WorkRegistry.default_id()
	if net_host != null:
		state = net_host.session.state
		work_id = str(net_host.session.work_id)
		scenario_id = str(net_host.session.scenario_id)
		net_seat = str(net_host.client.seat)
		local_side = str(net_host.session.seat_side(net_seat))
		player_side = local_side
		game_mode = "NET"
		var host_ai = net_host.session.get("ai_sides") if net_host.session != null else null
		if host_ai is Dictionary:
			net_ai_sides = (host_ai as Dictionary).duplicate()
	elif net_guest != null:
		net_seat = str(net_guest.client.seat)
		local_side = str(net_guest.client.side)
		player_side = local_side
		game_mode = "NET"
		if not state.load_work(work_id, scenario_id, game_seed):
			_show_message("数据加载失败", "检查作品目录下的 JSON 是否完整，或回主菜单换一个剧本。")
			return
		_net_apply_view(net_guest.client.view)
	elif not local_resume.is_empty():
		state = local_resume.state
		game_seed = state.seed_value
		_air_split_closed = local_resume.split
	else:
		if not state.load_work(work_id, scenario_id, game_seed):
			_show_message("数据加载失败", "检查作品目录下的 JSON 是否完整，或回主菜单换一个剧本。")
			return
	# 换作/换剧本后，表格窗不许留着上一作的表：关掉，玩家再打开时按当前 profile 重画。
	if tables_window != null and is_instance_valid(tables_window):
		tables_window.close()
	var map_path := ""
	if state.profile != null:
		map_path = state.profile.map_image
	# 网页/安卓端不能先加载原图再运行时缩：超过 GPU 纹理上限（常见 4096）时
	# Texture2D 创建就会失败，回读只会得到花屏。这里直接换用预生成的 4096 宽副本；
	# 桌面原生保持原图分辨率，不牺牲 PC 端的贴图质量。
	if map_path != "" and (OS.has_feature("web") or OS.get_name() == "Android"):
		var mobile_path := "res://assets/map/mobile/%s.png" % map_path.get_file().get_basename()
		if ResourceLoader.exists(mobile_path):
			map_path = mobile_path
	var map_tex := _load_texture(map_path) if map_path != "" else null
	if map_tex == null:
		_show_message("地图缺失", "该作品还没有地图，无法开局。")
		return
	var counters_loaded := _load_counters()
	counters = counters_loaded
	board.setup(state, map_tex, counters_loaded)
	if state.profile != null and state.profile.has_method("victory_counter_marks"):
		board.victory_marks = state.profile.victory_counter_marks(state)
	_reload_work_markers()
	board.turn_marker_textures = turn_markers
	state.unit_air_dropped.connect(_on_unit_air_dropped)
	state.fx_event.connect(_on_fx_event)
	board.hex_clicked.connect(_on_hex_clicked)
	board.hex_double_clicked.connect(_on_hex_double_clicked)
	board.hex_long_pressed.connect(_on_hex_long_pressed)
	board.hex_hovered.connect(_on_hex_hovered)
	board.mouse_exited.connect(func(): _on_hex_hovered(""))
	board.overlay_action.connect(_on_board_overlay_action)
	board.turn_cell_clicked.connect(_on_turn_cell_clicked)
	board.turn_track = state.profile.turn_track() if state.profile != null else {}
	if board.printed_tracks != null:
		_build_track_links()
	board.turn_marker_textures = turn_markers
	panel.setup(state, counters_loaded)
	panel.victory_marks = board.victory_marks
	panel.status_marker_textures = board.status_marker_textures
	panel.carried_badges = _carried_badges()
	panel.action_pressed.connect(_on_action)
	panel.unit_pressed.connect(_on_panel_unit)
	panel.unit_context.connect(_on_panel_unit_context)
	panel.fire_pressed.connect(_resolve_barrage)
	panel.standing_pressed.connect(_resolve_standing_barrage)
	var start := _start_hex()
	if start != "":
		if state.setup_active:
			_setup_focus_current()
		else:
			# 续局时镜头可以居中，但不能替玩家打开入场选择或选中尚有移动力的堆叠。
			if local_resume.is_empty():
				_select_hex(start, false)
			board.focus_hex(start)
	if _is_net():
		ai = null
		_net_build_overlay()
		if net_host != null:
			_net_sync_ai_view(_net_host_ai_view(), false)
		_sync_bgm()
		_refresh()
		_net_refresh_status()
		set_process(true)
		return
	ai = AiCommanderScript.new()
	ai_difficulty = AiDifficultyScript.normalize(ai_difficulty)
	var sides: Array = state.profile.side_ids() if state.profile != null else []
	if sides.is_empty():
		push_error("作品没有登记侧别: %s" % str(state.profile.work_id if state.profile != null else "?"))
		return
	if not sides.has(player_side):
		var pref := str(state.profile.default_player_side()) if state.profile != null else ""
		player_side = pref if sides.has(pref) else str(sides[0])
	ai_side = str(state.profile.opponent(player_side))
	ai.setup(state, ai_side, ai_difficulty)
	_sync_bgm()
	staff_dock = StaffDock.new()
	add_child(staff_dock)
	staff_dock.setup(self)
	_maybe_auto_setup_ai()
	if state.setup_active:
		_setup_focus_current()
	_refresh()
	if not local_resume.is_empty():
		staff_dock.review_archive(local_resume)
		local_resume = {}
	elif not state.setup_active and _is_pve() and state.active_side == ai_side:
		_ai_turn()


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
		if state.unit_side(str(uid)) != _viewer_side():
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
	# A side entering entirely from off-map has no friendly stack to frame.
	# Prefer a central objective over the first defender in file order.
	var victory = state.scenario.get("victory", {})
	if victory is Dictionary:
		for location in victory.get("locations", []):
			if not location is Dictionary:
				continue
			for hx in location.get("hexes", []):
				if not state.hexes.has(hx):
					continue
				var dist := _hex_point(hx).distance_squared_to(centre)
				if dist < best_dist:
					best_dist = dist
					best = hx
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
	if state != null and state.hexes.has(hx):
		var info: Dictionary = state.hexes[hx]
		return Vector2(float(info.get("cx", 0.0)), float(info.get("cy", 0.0)))
	var parts := hx.split(".")
	if parts.size() != 2:
		return Vector2.ZERO
	return Vector2(float(parts[0]), float(parts[1]))


func _input(event: InputEvent) -> void:
	if _hex_tip != null and _hex_tip.visible:
		if event is InputEventMouseButton:
			var tip_mb := event as InputEventMouseButton
			if tip_mb.pressed and tip_mb.button_index in [
					MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]:
				_hide_hex_tip()
		elif event is InputEventScreenTouch and (event as InputEventScreenTouch).pressed:
			_hide_hex_tip()
	if weather_popup == null or not weather_popup.visible:
		return
	var pressed := false
	var pos := Vector2.ZERO
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		pressed = mb.pressed and mb.button_index in [
			MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]
		pos = mb.position
	elif event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		pressed = st.pressed
		pos = st.position
	if not pressed:
		return
	if weather_chip != null and weather_chip.is_visible_in_tree() \
			and weather_chip.get_global_rect().has_point(pos):
		return
	if weather_popup.get_global_rect().has_point(pos):
		return
	_hide_weather()


func _unhandled_input(event: InputEvent) -> void:
	# 表格窗是非模态的：窗只占右上角一块，不压暗、不挡盘面，玩家要一边查表一边移动、
	# 决定打不打，所以这里只接 Esc 收窗，别的输入照常给盘面。
	if tables_window != null and is_instance_valid(tables_window) and tables_window.visible:
		if event.is_action_pressed("ui_cancel"):
			tables_window.close()
			get_viewport().set_input_as_handled()
			return
	if guide_window != null and is_instance_valid(guide_window) and guide_window.visible:
		if event.is_action_pressed("ui_cancel"):
			guide_window.close()
		get_viewport().set_input_as_handled()
		return
	if settings_window_open() and event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		_hide_settings()
		return
	if event is InputEventKey:
		var key := event as InputEventKey
		if key.pressed and not key.echo and key.ctrl_pressed and key.keycode == KEY_Z:
			get_viewport().set_input_as_handled()
			if _cstage == "assign" or _cstage == "attack":
				return
			_undo()
			return
	if event.is_action_pressed("ui_cancel"):
		# 确认窗开着时，Esc 等同「继续对局」：收窗，不再叠一层问。
		if exit_confirm_open():
			get_viewport().set_input_as_handled()
			_hide_exit_confirm()
			return
		if _cstage == "assign":
			get_viewport().set_input_as_handled()
			_cancel_assign()
			return
		if _cstage == "attack":
			# 指派已确认，攻击锁定为不可取消；Esc 也不能把这次攻击或整局撤掉。
			get_viewport().set_input_as_handled()
			return
		get_viewport().set_input_as_handled()
		# Esc 也是误退高发口：先弹二次确认，不在这里直接丢掉这一局。
		_show_exit_confirm()


func _build_board() -> void:
	board = BoardView.new()
	board.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(board)


func _build_hex_tip() -> void:
	_hex_tip = HexTip.new()
	_hex_tip.visible = false
	add_child(_hex_tip)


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


func _chip(text_value: String, width: float, color: Color, height: float = 24.0) -> Dictionary:
	var p := PanelContainer.new()
	p.custom_minimum_size = Vector2(width, height)
	var s := StyleBoxFlat.new()
	s.bg_color = Color(0.141, 0.118, 0.090, 1.0)
	s.border_width_left = 1
	s.border_width_right = 1
	s.border_width_top = 1
	s.border_width_bottom = 1
	s.border_color = Color(0.267, 0.212, 0.133, 1.0)
	s.corner_radius_top_left = 7
	s.corner_radius_top_right = 7
	s.corner_radius_bottom_left = 7
	s.corner_radius_bottom_right = 7
	p.add_theme_stylebox_override("panel", s)
	var l := _label(text_value, 10, color)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(l)
	return {"panel": p, "label": l}


func _build_top_bar() -> void:
	top_bar = PanelContainer.new()
	top_bar.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	top_bar.position = Vector2(8, 8)
	top_bar.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	add_child(top_bar)

	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 4)
	h.alignment = BoxContainer.ALIGNMENT_BEGIN
	top_bar.add_child(h)

	var weather := _chip("", 30, Color(0.85, 0.64, 0.29), 26.0)
	weather_label = weather["label"]
	weather_label.visible = false
	weather_icon = TextureRect.new()
	weather_icon.custom_minimum_size = Vector2(22, 22)
	weather_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	weather_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	weather_icon.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	weather_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	weather_icon.visible = false
	(weather["panel"] as PanelContainer).add_child(weather_icon)
	weather_chip = weather["panel"]
	weather_chip.tooltip_text = "天气：晴 / 泥泞 / 封冻；点击查看影响"
	weather_chip.mouse_filter = Control.MOUSE_FILTER_STOP
	weather_chip.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	weather_chip.gui_input.connect(_on_weather_chip_input)
	weather_chip.mouse_entered.connect(_show_weather)
	weather_chip.mouse_exited.connect(_hide_weather)
	h.add_child(weather_chip)

	var turn := _chip("第 11 / 14 回合", 100, Color(0.93, 0.89, 0.82), 26.0)
	turn_label = turn["label"]
	h.add_child(turn["panel"])

	var vp := _chip("★ 0", 40, Color(0.85, 0.64, 0.29), 26.0)
	vp_label = vp["label"]
	var score_chip: Control = vp["panel"]
	score_chip.mouse_filter = Control.MOUSE_FILTER_STOP
	score_chip.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	score_chip.gui_input.connect(_track_input.bind("score", score_chip))
	var vp_style: StyleBoxFlat = vp["panel"].get_theme_stylebox("panel")
	vp_style.content_margin_left = 7
	vp_style.content_margin_right = 7
	h.add_child(vp["panel"])

	phase_chip = PanelContainer.new()
	phase_chip.custom_minimum_size = Vector2(118, 26)
	var ps := StyleBoxFlat.new()
	ps.bg_color = Color(0.486, 0.212, 0.137, 1.0)
	ps.border_width_left = 1
	ps.border_width_right = 1
	ps.border_width_top = 1
	ps.border_width_bottom = 1
	ps.border_color = Color(0.694, 0.329, 0.227, 1.0)
	ps.corner_radius_top_left = 7
	ps.corner_radius_top_right = 7
	ps.corner_radius_bottom_left = 7
	ps.corner_radius_bottom_right = 7
	ps.content_margin_left = 7
	ps.content_margin_right = 7
	phase_chip.add_theme_stylebox_override("panel", ps)
	h.add_child(phase_chip)
	phase_chip_label = _label("★ 移动阶段", 9, Color(0.96, 0.91, 0.82))
	phase_chip_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	phase_chip.add_child(phase_chip_label)

	var air := PanelContainer.new()
	air.custom_minimum_size = Vector2(26, 26)
	var asb := StyleBoxFlat.new()
	asb.bg_color = Color(0.141, 0.118, 0.090, 1.0)
	asb.border_width_left = 1
	asb.border_width_right = 1
	asb.border_width_top = 1
	asb.border_width_bottom = 1
	asb.border_color = Color(0.267, 0.212, 0.133, 1.0)
	asb.corner_radius_top_left = 7
	asb.corner_radius_top_right = 7
	asb.corner_radius_bottom_left = 7
	asb.corner_radius_bottom_right = 7
	asb.content_margin_left = 4
	asb.content_margin_right = 5
	air.add_theme_stylebox_override("panel", asb)
	air_chip = air
	air_chip.mouse_filter = Control.MOUSE_FILTER_STOP
	air_chip.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	air_chip.gui_input.connect(_on_air_chip_input)
	h.add_child(air_chip)
	var air_h := HBoxContainer.new()
	air_h.add_theme_constant_override("separation", 2)
	air_h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	air_chip.add_child(air_h)
	air_marks = air_h

	# 1.8b 弹药池：德军一个池、盟军三个空降师池（XXX Corps 无限）。
	# 罗斯托夫没有弹药池，初始为空，整枚芯片隐藏。
	var ammo := PanelContainer.new()
	ammo.custom_minimum_size = Vector2(8, 24)
	var msb := StyleBoxFlat.new()
	msb.bg_color = Color(0.141, 0.118, 0.090, 1.0)
	msb.border_width_left = 1
	msb.border_width_right = 1
	msb.border_width_top = 1
	msb.border_width_bottom = 1
	msb.border_color = Color(0.267, 0.212, 0.133, 1.0)
	msb.corner_radius_top_left = 7
	msb.corner_radius_top_right = 7
	msb.corner_radius_bottom_left = 7
	msb.corner_radius_bottom_right = 7
	msb.content_margin_left = 6
	msb.content_margin_right = 6
	ammo.add_theme_stylebox_override("panel", msb)
	ammo.visible = false
	ammo_chip = ammo
	h.add_child(ammo_chip)
	ammo_chip_row = HBoxContainer.new()
	ammo_chip_row.add_theme_constant_override("separation", 4)
	ammo_chip_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ammo_chip.add_child(ammo_chip_row)

	# PVE 只读状态：显示难度，不提供切换，避免盘面多一层入口。
	var ai_box := _chip("AI 老兵", 62, Color(0.82, 0.64, 0.35), 24.0)
	ai_chip = ai_box["panel"]
	ai_chip_label = ai_box["label"]
	ai_chip.name = "AiDifficultyChip"
	ai_chip.visible = false
	# tooltip（难度 + 上一行动）只在控件能接收鼠标时才弹；只读芯片用 PASS：可悬停，不吞点击。
	ai_chip.mouse_filter = Control.MOUSE_FILTER_PASS
	h.add_child(ai_chip)


func _build_track_links() -> void:
	var row := top_bar.get_child(0)
	var lift := _chip("", 65, Color("#b7d5ec"), 26.0)
	_lift_label = lift["label"]
	_lift_chip = lift["panel"]
	row.add_child(lift["panel"])
	board.track_info_clicked.connect(_show_track_info)
	for link in [[turn_label, "turn"], [_lift_label, "airlift"]]:
		var chip: Control = link[0].get_parent()
		chip.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		chip.gui_input.connect(_track_input.bind(link[1], chip))
	_track_hint = _label("", 10, Color("#ffe6b2"))
	var style := _top_style()
	style.bg_color.a = 0.90
	style.content_margin_top = 3
	style.content_margin_bottom = 3
	style.set_corner_radius_all(5)
	_track_hint.add_theme_stylebox_override("normal", style)
	_track_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_track_hint.z_index = 10
	add_child(_track_hint)
	_track_hint.hide()
	_track_timer = Timer.new()
	_track_timer.one_shot = true
	_track_timer.timeout.connect(_track_hint.hide)
	add_child(_track_timer)


func _track_input(event: InputEvent, group: String, chip: Control) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		if group == "score":
			_open_victory_detail()
			chip.accept_event()
			return
		var rect := chip.get_global_rect()
		var anchor := Vector2(rect.get_center().x, rect.end.y)
		_show_track_info(group, get_global_transform().affine_inverse() * anchor)
		chip.accept_event()


func _show_track_info(key: String, anchor: Vector2, turn: int = 0) -> void:
	if _track_hint.visible and key == _track_key and turn == _hint_turn and anchor.distance_to(_track_anchor) < 5:
		_track_hint.hide()
		return
	_track_key = key
	_track_anchor = anchor
	_hint_turn = turn
	_track_hint.show()
	_refresh_track_hint()
	_track_timer.start(3.5)


func _refresh_track_hint() -> void:
	if not _track_hint.visible:
		return
	var info: String = board.printed_tracks.captions.get(_track_key, _track_key)
	if _track_key == "turn":
		var turn: int = _hint_turn if _hint_turn > 0 else state.turn
		info = "第 %d 回合" % turn
		for card in board.turn_track.get("cards", []):
			if int(card["turn"]) == turn:
				info = card["name"]
				break
		if turn == state.turn:
			info += "  ·  " + state.side_name(state.active_side)
		var wave: Dictionary = board.track_reinf.get(turn, {})
		for side in state.profile.side_ids():
			var count: int = wave.get(side + "_units", []).size()
			if count > 0:
				info += "  ·  %s增援 %d" % [state.side_name(side), count]
	elif _track_key == "score":
		info += "  ·  " + vp_label.text
	_track_hint.text = info
	_track_hint.reset_size()
	var extent := _track_hint.size
	var pos := _track_anchor + Vector2(-extent.x * 0.5, 5)
	if toast.visible and toast.get_rect().intersects(Rect2(pos, extent)):
		pos.x = toast.position.x - extent.x - 4
		if pos.x < 4:
			pos = Vector2(_track_anchor.x - extent.x * 0.5, toast.get_rect().end.y + 4)
	if pos.y + extent.y > size.y - 4:
		pos.y = _track_anchor.y - extent.y - 5
	_track_hint.position = pos.clamp(Vector2(4, 4), size - extent - Vector2(4, 4))


func _top_style() -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = Color(0.090, 0.075, 0.059, 1.0)
	s.border_width_left = 1
	s.border_width_right = 1
	s.border_width_top = 1
	s.border_width_bottom = 1
	s.border_color = Color(0.267, 0.212, 0.133, 1.0)
	s.corner_radius_top_left = 8
	s.corner_radius_top_right = 8
	s.corner_radius_bottom_left = 8
	s.corner_radius_bottom_right = 8
	s.content_margin_left = 5
	s.content_margin_right = 5
	s.content_margin_top = 5
	s.content_margin_bottom = 5
	return s


func _build_menu_chip() -> void:
	menu_chip = PanelContainer.new()
	menu_chip.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	menu_chip.offset_left = -44
	menu_chip.offset_top = 8
	menu_chip.offset_right = -10
	menu_chip.offset_bottom = 42
	menu_chip.add_theme_stylebox_override("panel", _top_style())
	add_child(menu_chip)
	var b := Button.new()
	b.text = "≡"
	b.focus_mode = Control.FOCUS_NONE
	b.flat = true
	b.add_theme_font_size_override("font_size", 15)
	b.add_theme_color_override("font_color", Color(0.93, 0.89, 0.82))
	b.tooltip_text = "菜单：操作说明 / 设置 / 下载记录 / 存档 / 回主菜单"
	b.pressed.connect(_open_menu)
	menu_chip.add_child(b)

	# 右上角菜单：操作说明、局内设置、下载记录、回主菜单。
	# 表格已经搬到右下角按钮条（跟控制区/VP 并排），不再藏在这一层里。
	menu_popup = PopupMenu.new()
	menu_popup.name = "设置菜单"
	menu_popup.add_item("操作说明", 0)
	menu_popup.add_item("设置", 4)
	menu_popup.add_item("下载记录", 1)
	menu_popup.add_separator()
	menu_popup.add_item("回主菜单", 2)
	menu_popup.add_theme_font_size_override("font_size", 10)
	menu_popup.add_theme_color_override("font_color", Color(0.93, 0.89, 0.82))
	menu_popup.add_theme_color_override("font_hover_color", Color(1.0, 0.96, 0.88))
	menu_popup.add_theme_stylebox_override("panel", _top_style())
	menu_popup.id_pressed.connect(_on_menu_id)
	add_child(menu_popup)


func _open_menu() -> void:
	if menu_popup == null:
		return
	_rebuild_menu_items()
	menu_popup.min_size = Vector2i(136, 0)
	menu_popup.reset_size()
	var r := menu_chip.get_global_rect()
	var sz := menu_popup.size
	menu_popup.position = Vector2i(int(r.end.x - sz.x), int(r.end.y + 4))
	menu_popup.popup()


## 菜单按当前局面重建：只有本机对局且当前可安全存/读档时才出现「存档」「读档」，
## 不可用项直接不出现，不置灰。
func _rebuild_menu_items() -> void:
	menu_popup.clear()
	menu_popup.add_item("操作说明", 0)
	menu_popup.add_item("设置", 4)
	menu_popup.add_item("下载记录", 1)
	if not _is_net() and state != null and not state.game_over and (_is_solo() or _is_pve()):
		if archive.blocked(self) == "":
			menu_popup.add_item("存档", 5)
		if archive.exists(_archive_work(), _archive_scenario()):
			menu_popup.add_item("读档", 6)
	if _net_host_session() != null and state != null and not state.game_over:
		menu_popup.add_item("存档", 5)
	menu_popup.add_separator()
	menu_popup.add_item("回主菜单", 2)


func _archive_work() -> String:
	if state != null and state.profile != null:
		return str(state.profile.work_id)
	return work_id


func _archive_scenario() -> String:
	if state != null:
		return str(state.scenario.get("scenarioId", scenario_id))
	return scenario_id


func _on_menu_id(id: int) -> void:
	if id == 0:
		_open_operation_guide()
	elif id == 1:
		_open_log_download()
	elif id == 2:
		_show_exit_confirm()
	elif id == 4:
		_show_settings()
	elif id == 5:
		_save_game_menu()
	elif id == 6:
		_load_game_menu()


func _net_host_session():
	if net_host == null:
		return null
	return net_host.session


## 局内菜单存档/读档：与参谋室存档共用同一格式与校验，入口不再依赖参谋窗口是否打开。
## 联机仅房主可存，只写对局局面，不带旧玩家席位与 AI 归属，换玩家可读档续玩。
func _save_game_menu() -> void:
	if state == null:
		return
	var host_session = _net_host_session()
	if host_session != null:
		var net_err := net_archive.save_host(host_session)
		if net_err != "":
			_toast(net_err)
			return
		_toast("联机存档已保存，可在主菜单「读取存档」或直连页读取继续。")
		return
	if _is_net():
		return
	var err := archive.save(self)
	if err != "":
		_toast(err)
		return
	_toast("已存档，可在右上 ≡ 菜单「读档」或主菜单「读取存档」继续。")


func _load_game_menu() -> void:
	if _is_net() or state == null:
		return
	var saved := archive.load_game(_archive_work(), _archive_scenario())
	if saved.has("error"):
		_toast(str(saved.error))
		return
	resume_save_requested.emit(saved)


## 「表格」窗：只读各作自己的图表库（TEC / CRT / 炮击空袭），不参与任何规则判定；
## 炮击 / 空袭页的判定按该作 profile 的专规实现采样。
func _ensure_tables_window():
	if tables_window == null or not is_instance_valid(tables_window):
		tables_window = TablesWindowScript.new()
		add_child(tables_window)
	return tables_window


func _open_tables() -> void:
	if state == null or state.profile == null:
		return
	var w = _ensure_tables_window()
	var wd: Dictionary = state.profile.work_data
	var name_zh := str(wd.get("titleZh", wd.get("nameZh", wd.get("title", wd.get("name", "")))))
	w.open(str(state.profile.data_dir), name_zh, state.profile)


func _ensure_guide_window():
	if guide_window == null or not is_instance_valid(guide_window):
		guide_window = GuideWindowScript.new()
		add_child(guide_window)
	return guide_window


func _open_operation_guide() -> void:
	var w = _ensure_guide_window()
	var current := work_id
	if current == "" and state != null and state.profile != null:
		current = state.profile.work_id
	var fallback := ""
	if state != null and state.profile != null:
		fallback = state.profile.work_data.get("titleZh", state.profile.work_data.get("title", ""))
	w.open_work(current, true, fallback)


func _open_victory_detail() -> void:
	if state == null:
		return
	var w = _ensure_guide_window()
	var sid := scenario_id
	if sid == "":
		sid = str(state.scenario.get("id", ""))
	var last_turn := int(state.scenario.get("lastTurn", state.turn))
	var subtitle := "第 %d / %d 回合 · %s" % [int(state.turn), last_turn, state.side_name(state.active_side)]
	if sid != "":
		subtitle = "剧本 " + sid + " · " + subtitle
	var watch := _victory_watch()
	if watch.is_empty():
		w.open_sections("胜利条件", subtitle, VictoryDetailsScript.sections(state), "",
			state, _on_victory_link)
	else:
		var sections := VictoryWatch.sections(state, watch, _locate_victory,
			_viewer_side() == "allied" and not state.game_over and not state.setup_active)
		w.open_sections("胜利条件", subtitle, sections, "", state, _on_victory_link)
	if w.has_location_links():
		w.append_subtitle_hint("点击带下划线的格号或地名可定位")


func _may_ask_model() -> bool:
	return not _is_net() and (_is_solo() or _is_pve()) and _can_consult_staff()


## 参谋上下文按同一局（作品、剧本、当前席位、模式与随机种子）隔离。
func _staff_context() -> Dictionary:
	if state == null or state.profile == null:
		return {}
	var wid := str(state.profile.work_id)
	var sid := str(state.scenario.get("scenarioId", scenario_id))
	var side := str(_viewer_side())
	var key := "%s|%s|%s|%s|%s|%d" % [wid, sid, side, game_mode, str(player_side), state.seed_value]
	return {"key": key, "work": wid, "scenario": sid, "side": side}


func _sync_staff_context() -> void:
	if _staff_client != null:
		_staff_client.set_context(_staff_context())


func _open_consultation() -> void:
	if not _may_ask_model():
		return
	_sync_staff_context()
	var events := Staff.consultation(state, _victory_watch(), selected_unit)
	var checkpoint := _staff_checkpoint()
	var w = _ensure_guide_window()
	var ui := StaffConsult.new()
	ui.setup(_staff_client, events, func(): return _may_ask_model() and checkpoint == _staff_checkpoint(),
		func(uid, h):
			w.close()
			_locate_victory(uid, h),
		func(event):
			w.close()
			staff_dock.recommend_for(event),
		state)
	w.open_sections("参谋室", "DeepSeek Flash  ·  盟军  ·  命令由您下达", [{"content": ui}])




## 参谋只在玩家有操作的阶段出现；补给、DG 清理、清理都是进入即自动结算的阶段。
func _staff_phase_available(phase: int) -> bool:
	return phase not in [GameState.Phase.SUPPLY, GameState.Phase.DG_REMOVAL, GameState.Phase.CLEANUP]


func _staff_dock_available() -> bool:
	if state == null or _is_net() or not (_is_solo() or _is_pve()) or state.game_over:
		return false
	if _staff_auto_running:
		if state.active_side != _staff_auto_side and not _staff_waiting_enemy:
			return false
		for w in [guide_window, dialog, track_window, menu_popup]:
			if is_instance_valid(w) and w.visible:
				return false
		return true
	if _ai_running or state.active_side != _viewer_side() or _marching or _air_mode or _eng_mode or _panel_blocked() \
			or not _staff_phase_available(state.phase):
		return false
	# 不因增援/空降/炮兵等阶段侧窗让位：它们是玩家行动阶段的操作面，参谋需要全程在场。
	for w in [guide_window, dialog, track_window, menu_popup]:
		if is_instance_valid(w) and w.visible:
			return false
	return true


func _can_draft_march() -> bool:
	return _staff_dock_available() and StaffOrders.can_march(state) and mode in ["normal", "move"] \
		and not _selected_move_unfinished() and not entry_pick_open


func _execute_staff_orders(plan: Dictionary, first_only: bool) -> void:
	if not _can_draft_march():
		_toast("局面已经变化，请重新下令")
		return
	var result := StaffOrders.execute(state, plan, first_only)
	if result.done > 0:
		if plan.has("mission") and result.reason == "" and result.done == plan.moves.size():
			staff_dock.accept_mission(plan.mission)
		_clear_victory_focus()
		_select_hex("", false)
		board.focus_hex(result.focus)
	var msg := "已执行 %d 道行军命令" % result.done
	if result.reason != "":
		msg += "，" + result.reason
	_toast(msg)


## 参谋代管当前行动方的本阶段或本回合。与 PVE 对手同一套本地决策核，
## 只调用 GameState 公开入口；不触网、不发送 DeepSeek 军情。
func _can_start_staff_auto() -> bool:
	return state != null and not _staff_auto_running and not _ai_running \
		and not state.setup_active and not state.game_over and _staff_dock_available()


func _can_start_staff_goal() -> bool:
	return _can_start_staff_auto() and not _selected_move_unfinished() and not entry_pick_open \
		and not staff_dock.missions.has(state.active_side) and not (state.active_side=="allied" and campaign.has_commands())


func _start_staff_auto(kind: String, plan := {}, restored: StaffGoal = null) -> bool:
	if staff_dock!=null and not staff_dock.permits(2):
		return false
	if kind not in ["phase", "turn", "goal"] or not _can_start_staff_auto():
		return false
	if kind=="goal":
		if not _can_start_staff_goal():
			return false
		if restored!=null:
			if restored.side!=state.active_side or restored._turn!=state.turn or (restored.until_phase and restored.started_phase!=state.phase_key()):
				return false
			_staff_goal=restored
			state.log_event("参谋续行　"+restored.title)
		else:
			var objective := StaffGoal.new()
			if not objective.start(state,plan):
				return false
			_staff_goal = objective
	_staff_auto_token += 1
	var token := _staff_auto_token
	_staff_auto_running = true
	_staff_auto_mode = kind
	_staff_auto_origin = [state.turn,state.phase,state.active_side]
	_staff_auto_side = str(state.active_side)
	_staff_auto_brain = AiCommanderScript.new()
	_staff_auto_brain.setup(state, _staff_auto_side, AiDifficultyScript.VETERAN)
	_staff_auto_brain.defer_moves = false
	_staff_auto_brain.begin_half_turn()
	_ai_running = true
	state.set_undo_enabled(false)
	_end_mode()
	_clear_victory_focus()
	_select_hex("", false)
	board.clear_selection()
	_refresh()
	call_deferred("_staff_auto_loop", token)
	return true


## 玩家中途收回指挥：已经完成的动作保留，下一步不再执行。
func _stop_staff_auto(notify := true) -> void:
	if not _staff_auto_running:
		return
	_staff_auto_running = false
	_staff_auto_token += 1
	_staff_auto_mode = ""
	if _staff_auto_brain != null:
		_staff_auto_brain.defer_moves = false
		_staff_auto_brain = null
	if _staff_goal!=null:
		state.log_event("参谋交还指挥　中止"+_staff_goal.title)
		_staff_goal = null
	if _staff_waiting_enemy:
		_staff_waiting_enemy = false
		_toast("已收回指挥，敌方行动结束后由您接手")
		return
	_ai_running = false
	if state != null:
		state.set_undo_enabled(true)
		_refresh()
	if notify:
		_toast("已结束托管，指挥权交还给您")


func _staff_auto_pause(token: int) -> bool:
	if staff_auto_delay > 0.0:
		await get_tree().create_timer(staff_auto_delay).timeout
	else:
		await get_tree().process_frame
	return token != _staff_auto_token or not _staff_auto_running


func _staff_auto_air_pending() -> Dictionary:
	var planner = _planned_air_controller()
	if planner == null:
		return {}
	var info: Dictionary = planner.controls()
	var pending = info.get("pending", {})
	return pending if pending is Dictionary else {}


## 托管时替进攻/防守方回答防空、散落、地形损失等带窗口的待选。
func _staff_auto_answer_air(_side: String) -> bool:
	var planner = _planned_air_controller()
	if planner == null:
		return false
	var pending: Dictionary = _staff_auto_air_pending()
	if pending.is_empty():
		return false
	var kind := str(pending.get("type", ""))
	if kind == "aaGuns":
		if planner.has_method("commit_aa_guns"):
			var r: Dictionary = planner.commit_aa_guns(str(pending.get("hex", "")),
				(pending.get("options", []) as Array).duplicate())
			if bool(r.get("ok", false)):
				return true
		if planner.has_method("confirm_choice"):
			var skip: Dictionary = planner.confirm_choice("")
			return bool(skip.get("ok", false))
		return false
	var pick := ""
	match kind:
		"aa":
			var best := -1
			var points: Dictionary = pending.get("points", {})
			for hx in pending.get("options", []):
				var p := int(points.get(hx, 0))
				if p > best:
					best = p
					pick = str(hx)
		"scatter":
			var opts: Array = pending.get("options", [])
			if not opts.is_empty():
				pick = str(opts[0])
		"terrainLoss":
			var units: Array = pending.get("units", [])
			if not units.is_empty():
				pick = str(units[0])
	if pick == "":
		var opts2: Array = pending.get("options", [])
		if not opts2.is_empty():
			pick = str(opts2[0])
	var res: Dictionary = planner.confirm_choice(pick)
	if not bool(res.get("ok", false)) and pick != "":
		res = planner.confirm_choice("")
	return bool(res.get("ok", false))


## 增援阶段的非地面收尾：空袭拆分默认不拆（合法选择），补充兵交给
## AFB 作品层既有的自动落地路径。完成/受阻都用字典返回，避免空转。
func _staff_auto_settle_reinforcement(side: String) -> Dictionary:
	if state == null or state.phase != GameState.Phase.REINFORCEMENT:
		return {"acted": false, "blocked": ""}
	var acted := false
	var split_side := _air_split_pending_side()
	if split_side != "":
		if split_side != side:
			return {"acted": false, "blocked": "等待对方决定空袭拆分"}
		var r: Dictionary = state.declare_air_split(side, 0)
		if not bool(r.get("ok", false)):
			return {"acted": false, "blocked": str(r.get("reason", "空袭拆分失败"))}
		_air_split_closed["%d/%s" % [int(state.turn), side]] = true
		acted = true
	if state.profile != null and state.profile.has_method("replacement_need_choice") \
			and bool(state.profile.replacement_need_choice(state, side)):
		if not state.profile.has_method("apply_replacements"):
			return {"acted": acted, "blocked": "还有补充兵没有使用（1.11）"}
		state.profile.apply_replacements(state, side)
		acted = true
		if bool(state.profile.replacement_need_choice(state, side)):
			return {"acted": acted, "blocked": "补充兵仍有待放置算子或无合法落点（1.11）"}
	return {"acted": acted, "blocked": ""}


func _staff_auto_clear_overstack(side: String) -> bool:
	if state == null or not state.has_overstack_pending(side):
		return false
	return _clear_overstack_for(side)


func _staff_auto_loop(token: int) -> void:
	if state == null:
		return
	var brain = _staff_auto_brain
	var side := _staff_auto_side
	var kind := _staff_auto_mode
	var start_phase := int(state.phase)
	var start_turn := int(state.turn)
	var guard := 0
	var stop_reason := ""
	var outcome := ""
	var goal := _staff_goal
	var split_order: bool = goal!=null and goal.job.get("verb")=="分进"
	while _staff_auto_running and token == _staff_auto_token and state != null \
			and not state.game_over and str(state.active_side) == side and guard < 600:
		guard += 1
		if split_order and state.has_overstack_pending(side):
			stop_reason = "有部队超过堆叠上限，请接手处理。"
			break
		if _staff_auto_clear_overstack(side):
			_refresh()
			if await _staff_auto_pause(token):
				return
			continue
		if goal!=null:
			if not state.bridge_pending().is_empty():
				stop_reason = "桥梁待判，请处理后重新下令"
				break
			outcome = goal.check(state)
			if outcome!="":
				break
			if _staff_phase_available(state.phase) and not goal.poll(state).is_empty():
				break
		elif state.active_side=="allied" and campaign.has_commands() and _staff_phase_available(state.phase) \
				and not StaffGoal.Decisions.campaign(state,campaign).is_empty():
			stop_reason="受令编制有待决事项，请复核。"
			break
		if staff_dock != null and staff_dock.can_continue() and staff_dock.continue_mission():
			_refresh()
			if await _staff_auto_pause(token):
				return
			continue
		_staff_priorities(brain.brain)
		if goal!=null:
			var core: TacticalAI = brain.brain
			core.staff_mission = goal.mission
			if goal.mission!=null:
				if goal.mission.spec.has("axes"):
					core.set_unit_scope(goal.job.ids)
				core.staff_reserved = goal.mission.guards.duplicate()
				core.line_screen.prefer_infantry = goal.mission.has("line")
			if goal.job.is_empty():
				core.staff_campaign = goal.orders
			elif goal.job.verb!="分进" and core.planner.staff_points!=goal.remaining:
				core.planner.staff_points = goal.remaining.duplicate()
				core.planner.invalidate()
				core.evaluator.invalidate()
		var r: Dictionary = brain.step() if brain != null else {"acted": false}
		var acted := bool(r.get("acted", false))
		if not acted and not _staff_auto_air_pending().is_empty():
			acted = _staff_auto_answer_air(side)
			if not acted:
				stop_reason = "防空/空降待选无法自动处理"
				break
		if not acted:
			var settle: Dictionary = _staff_auto_settle_reinforcement(side)
			var blocked := str(settle.get("blocked", ""))
			if blocked != "":
				stop_reason = blocked
				break
			if bool(settle.get("acted", false)):
				_refresh()
				if await _staff_auto_pause(token):
					return
				continue
			# 分进令只授权部分部队。结算前保留玩家处置未受令部队的机会。
			if split_order:
				var crowded: Array = state.overstack_owner_picks(side)
				if not crowded.is_empty():
					stop_reason = "%s 超过堆叠上限，请先分散部队。"%Staff.display_coord(crowded[0].hex)
					break
			if goal!=null and state.phase==GameState.Phase.MOVEMENT:
				goal.question=StaffGoal.Decisions.assess(state,goal,true)
				if not goal.question.is_empty():
					break
			var before := [int(state.state_revision), int(state.phase), int(state.turn),
				str(state.active_side), state.overstack_pending.size(), state.reinforcement_hold_pending]
			state.notice = ""
			state.end_phase()
			var after := [int(state.state_revision), int(state.phase), int(state.turn),
				str(state.active_side), state.overstack_pending.size(), state.reinforcement_hold_pending]
			if before == after:
				if not _staff_auto_air_pending().is_empty() and _staff_auto_answer_air(side):
					_refresh()
					if await _staff_auto_pause(token):
						return
					continue
				stop_reason = state.notice if state.notice != "" else "当前阶段还有待处理事项"
				state.notice = ""
				break
		_refresh()
		if state.game_over:
			break
		if kind == "phase":
			if int(state.phase) != start_phase or int(state.turn) != start_turn \
					or str(state.active_side) != side:
				break
		elif str(state.active_side) != side:
			if goal==null:
				break
			outcome = goal.handover()
			if outcome!="":
				break
			if not _is_pve() or state.active_side!=ai_side or ai==null:
				outcome = "已换方，目标尚未达成。"
				break
			# 对方仍由独立的 PVE 指挥器执行。等待期间撤令只取消己方续行。
			_staff_waiting_enemy = true
			_ai_running = false
			var previous := state
			await _ai_turn()
			if token!=_staff_auto_token or not _staff_auto_running:
				return
			_staff_waiting_enemy = false
			if state!=previous or state.game_over or state.active_side!=side or state.setup_active or state.dz_active:
				stop_reason = "局面需要您接手"
				break
			_ai_running = true
			state.set_undo_enabled(false)
			brain.begin_half_turn()
			guard = 0
		if await _staff_auto_pause(token):
			return
	if stop_reason == "" and guard >= 600 and state != null and not state.game_over \
			and str(state.active_side) == side and (kind in ["turn","goal"] \
			or (int(state.phase) == start_phase and int(state.turn) == start_turn)):
		stop_reason = "托管步数达到上限"
	if token != _staff_auto_token or not _staff_auto_running:
		return
	var rep := str(brain.report()) if brain != null else ""
	var asking: bool = goal!=null and not goal.question.is_empty() and state!=null and not state.game_over \
		and state.active_side==side and _staff_phase_available(state.phase) and state.bridge_pending().is_empty()
	if goal!=null:
		_staff_goal = null
		if asking:
			state.log_event("参谋请示　"+goal.question.text)
		elif state!=null and not state.game_over:
			if outcome=="":
				outcome = stop_reason if stop_reason!="" else "请复核当前部署。"
			staff_dock._receipts[side] = "司令，"+outcome
			state.log_event("参谋交还指挥　"+goal.title+"　"+outcome)
	_staff_auto_running = false
	_staff_auto_token += 1
	_staff_auto_mode = ""
	if _staff_auto_brain != null:
		_staff_auto_brain.defer_moves = false
	_staff_auto_brain = null
	_ai_running = false
	if state != null:
		state.set_undo_enabled(true)
		_refresh()
	if asking:
		staff_dock.ask(goal,goal.question)
		return
	if state != null and state.game_over:
		_show_game_over()
	else:
		if goal!=null:
			_toast("参谋交还指挥　"+outcome)
		elif stop_reason != "":
			_toast("参谋无法继续托管：%s" % stop_reason)
		else:
			var done := "本阶段" if kind == "phase" else "本回合"
			_toast("参谋已代管%s%s" % [done, ("：" + rep) if rep != "" else ""])
	if _is_pve() and state != null and not state.game_over and str(state.active_side) == ai_side and not (goal!=null and stop_reason!=""):
		_ai_turn()


# ---------------------------------------------------------------- 编制级 AI 指挥
## 当前行动方可供指派的大编制列表（作品层决定分组口径）。
func _formation_list_for_active_side() -> Array:
	if state == null or state.profile == null:
		return []
	if not state.profile.has_method("ai_formations"):
		return []
	var raw = state.profile.ai_formations(state, str(state.active_side))
	return raw if raw is Array else []


func _formation_ai_available() -> bool:
	return state != null and not state.game_over and not state.setup_active \
		and not _is_net() and (_is_solo() or _is_pve()) \
		and str(state.active_side) == _viewer_side()


func _formation_ai_assigned(side: String, fid: String) -> bool:
	if not _formation_ai.has(side):
		return false
	return (_formation_ai[side] as Dictionary).has(fid)


func _formation_ai_names(side: String) -> Array:
	var out: Array = []
	if not _formation_ai.has(side):
		return out
	for fid in _formation_ai[side]:
		var entry = _formation_ai[side][fid]
		if entry is Dictionary:
			out.append(str(entry.get("label", fid)))
	return out


## 指派/收回当前行动方某个大编制的 AI 指挥官。实际执行在参谋室收起后开始，
## 只动该编制单位；玩家仍可操作其余编制、结束阶段和撤回指派。
func _toggle_formation_ai(fid: String) -> bool:
	if staff_dock!=null and not staff_dock.permits(1) and not _formation_ai_assigned(state.active_side,fid):
		return false
	if not _formation_ai_available() or fid == "":
		return false
	var side := str(state.active_side)
	var bucket: Dictionary = _formation_ai.get(side, {})
	bucket = bucket.duplicate()
	if bucket.has(fid):
		if side == "allied" and _commanded.has(fid):
			campaign.remove(fid)
			_commanded.erase(fid)
		bucket.erase(fid)
		if bucket.is_empty():
			_formation_ai.erase(side)
		else:
			_formation_ai[side] = bucket
		_kick_formation_ai()
		return true
	return _assign_formation(side,fid)


func _assign_formation(side: String, fid: String) -> bool:
	if not state.profile.has_method("ai_formations") or _formation_ai_assigned(side,fid):
		return false
	var bucket: Dictionary = _formation_ai.get(side,{}).duplicate()
	var item: Dictionary = {}
	for raw in state.profile.ai_formations(state,side):
		if not (raw is Dictionary):
			continue
		if str(raw.get("id", "")) == fid:
			item = raw
			break
	if item.is_empty():
		return false
	var ids: Array = (item.get("unit_ids", []) as Array).duplicate()
	if ids.is_empty():
		return false
	var commander = AiCommanderScript.new()
	commander.setup(state, side, AiDifficultyScript.VETERAN)
	commander.defer_moves = false
	var core = commander.brain
	if core != null and core.has_method("set_unit_scope"):
		core.set_unit_scope(ids)
	commander.begin_half_turn()
	bucket[fid] = {
		"label": str(item.get("label", fid)),
		"unit_ids": ids,
		"commander": commander,
		"core": core,
		"sig": "",
		"rev": -1,
	}
	_formation_ai[side] = bucket
	_kick_formation_ai()
	return true


func _staff_priorities(core) -> void:
	if not (core is TacticalAI):
		return
	core.staff_campaign = campaign if state.active_side == "allied" and not campaign.orders.is_empty() else null
	core.staff_reserved = staff_dock.missions.get(state.active_side,{}).get("ids",[]) if staff_dock != null else []


func _sync_commands() -> void:
	if state == null or state.active_side != "allied" or state.active_side != _viewer_side() or _is_net() or state.setup_active:
		return
	campaign.refresh(state)
	var alert := campaign.take_alert()
	if alert != "":
		_toast(alert)
	for fid in _commanded.keys():
		if not campaign.orders.has(fid):
			_formation_ai.get("allied",{}).erase(fid)
			_commanded.erase(fid)
	for fid in campaign.orders:
		if not _formation_ai_assigned("allied",fid) and not campaign.groups.get(fid,[]).is_empty():
			_toggle_formation_ai(fid)
		if not _formation_ai_assigned("allied",fid):
			continue
		var entry: Dictionary = _formation_ai.allied[fid]
		var ids: Array = campaign.groups.get(fid,[])
		var command: Dictionary = campaign.orders[fid].back()
		if command.get("detached_only",false):
			ids = [command.post.uid]
		if not _commanded.has(fid) or entry.unit_ids != ids or _commanded[fid] != campaign.orders[fid].back():
			entry.unit_ids = ids.duplicate()
			entry.core.set_unit_scope(ids)
			entry.sig = ""
			_commanded[fid] = campaign.orders[fid].back()


func _formation_ai_can_act() -> bool:
	if state == null or state.game_over or state.setup_active:
		return false
	if _ai_running or _staff_auto_running:
		return false
	if not (_is_solo() or _is_pve()) or _is_net():
		return false
	var side := str(state.active_side)
	if staff_dock!=null and not staff_dock.permits(1):
		return false
	if _formation_ai.get(side,{}).is_empty() and (staff_dock == null or not staff_dock.can_continue()):
		return false
	if side != _viewer_side():
		return false
	if not _staff_phase_available(state.phase):
		return false
	if staff_dock == null or staff_dock.card.visible:
		return false
	if _marching or _air_mode or _eng_mode or mode != "normal" or entry_pick_open or _cstage != "":
		return false
	if _panel_blocked() or not state.bridge_pending().is_empty():
		return false
	if state.reinforcement_hold_pending or state.has_overstack_pending(side):
		return false
	if not state.retreat_path_pending.is_empty() or not state.retreat_loss_pending.is_empty() \
			or not state._retreat_resolution.is_empty():
		return false
	for w in [reinf_window, air_pick_window, air_window, air_aa_window, dz_window,
			bridge_window, repl_window, air_split_window, guide_window, dialog,
			track_window, menu_popup]:
		if is_instance_valid(w) and w.visible:
			return false
	return true


func _kick_formation_ai() -> void:
	if _formation_ai_ticking or not is_inside_tree():
		return
	if not _formation_ai_can_act():
		return
	_formation_ai_ticking = true
	call_deferred("_formation_ai_run")


## 推进一步被指派编制。返回 true 表示盘面有动作，由调用方刷新后可再来一步。
func _formation_ai_step(side: String, fid: String) -> bool:
	if not _formation_ai_can_act():
		return false
	if not _formation_ai.has(side):
		return false
	var bucket: Dictionary = _formation_ai[side]
	if not bucket.has(fid):
		return false
	if side=="allied" and campaign.orders.has(fid) and not StaffGoal.Decisions.campaign(state,campaign,fid).is_empty():
		return false
	var entry: Dictionary = bucket[fid]
	var commander = entry.get("commander")
	var core = entry.get("core")
	if commander == null or entry.unit_ids.is_empty():
		return false
	_staff_priorities(core)
	var sig := "%d/%d/%s" % [int(state.turn), int(state.phase), side]
	if str(entry.get("sig", "")) != sig:
		if core != null and core.has_method("begin_half_turn"):
			core.begin_half_turn()
		entry["sig"] = sig
		entry["rev"] = int(state.state_revision)
	elif int(entry.get("rev", -1)) != int(state.state_revision):
		if core != null and core.has_method("refresh_plan"):
			core.refresh_plan()
		entry["rev"] = int(state.state_revision)
	if selected_unit != "" and (entry.get("unit_ids", []) as Array).has(str(selected_unit)):
		_select_hex("", false)
		board.clear_selection()
	var undo0: bool = state.undo_enabled
	state.set_undo_enabled(false)
	var r: Dictionary = commander.step()
	state.set_undo_enabled(undo0)
	var acted := bool(r.get("acted", false))
	entry["rev"] = int(state.state_revision)
	if acted:
		# 同一方多支编制 AI 的连续动作视为内部推进；只有玩家/外部的改变才让别部重排。
		for raw in bucket.values():
			if raw is Dictionary:
				raw["rev"] = int(state.state_revision)
	return acted


func _formation_ai_run() -> void:
	while _formation_ai_can_act():
		if formation_ai_delay > 0.0:
			await get_tree().create_timer(formation_ai_delay).timeout
		else:
			await get_tree().process_frame
		if not _formation_ai_can_act():
			break
		var side := str(state.active_side)
		if staff_dock.can_continue() and staff_dock.continue_mission():
			_refresh()
			continue
		var bucket: Dictionary = _formation_ai.get(side, {})
		if bucket.is_empty():
			break
		var acted := false
		for fid in bucket.keys():
			if not _formation_ai_can_act():
				break
			if not bucket.has(fid):
				continue
			if _formation_ai_step(side, str(fid)):
				acted = true
				break
		if not acted:
			# 受阻编制已在单步检查处停下，等其他受令部队完成本段行动再请示。
			if side=="allied" and _formation_ai_can_act():
				staff_dock.ask_formation()
			break
		_refresh()
		if state == null or state.game_over:
			if state != null and state.game_over:
				_show_game_over()
			break
	_formation_ai_ticking = false


func _victory_watch() -> Dictionary:
	if board == null or board.victory_marks.is_empty() or not state.profile.has_method("victory_watch"):
		return {}
	return state.profile.victory_watch(state, board.victory_marks)


func _can_consult_staff() -> bool:
	return state != null and not state.game_over and not state.setup_active and _is_phased_move() \
		and state.active_side == "allied" and _viewer_side() == "allied" and not _ai_running \
		and not _marching and not _air_mode and mode in ["normal", "move"] and _net_interrupt.is_empty() \
		and _net_pending_barrage.is_empty() and _net_move_pending.is_empty() \
		and not board.victory_marks.is_empty() and state.scenario.get("scenarioId", "") == "5.12"


func _on_victory_link(token: String) -> void:
	var tag := str(token)
	if tag.begins_with("unit:"):
		_locate_victory(tag.trim_prefix("unit:"), "")
	else:
		_locate_victory("", tag)


func _clear_victory_focus() -> void:
	if board != null and board.victory_focus != "":
		board.victory_focus = ""
		board.victory_route = []
		board.queue_redraw()


func _locate_victory(uid: String, hx: String) -> void:
	if uid != "":
		if not state.is_on_map(uid):
			_toast("该部已离开地图")
			return
		hx = str(state.unit_state[uid].hex)
	if not state.hexes.has(hx):
		return
	_clear_victory_focus()
	if uid != "" and _can_consult_staff() and not _selected_move_unfinished() \
			and not _move_selection_blocked(uid) and state.bridge_pending().is_empty():
		_select_hex(hx, false, [uid])
		board.victory_route = Staff.direct_route(state, uid, _cached_walk_field(uid))
	board.victory_focus = hx
	board.focus_hex(hx)


func _staff_checkpoint() -> Array:
	return [state.state_revision, state.turn, state.phase, state.active_side, selected_hex, _selected_ids().duplicate()]


func _staff_confirm(checkpoint: Array, resume: Callable) -> void:
	if not _can_consult_staff() or checkpoint != _staff_checkpoint():
		_toast("局面已经变化，请重新下令")
		return
	resume.call()


func _staff_alert(events: Array, resume: Callable, is_move: bool) -> bool:
	if events.is_empty():
		return false
	var proceed := _staff_confirm.bind(_staff_checkpoint(), resume)
	var w = _ensure_guide_window()
	w.open_sections("行军确认" if is_move else "结束确认", "关闭后保留当前部署，等待您的命令",
		VictoryWatch.alert(events, _locate_victory, proceed, is_move), "", state,
		func(token):
			var tag := str(token)
			if tag.begins_with("unit:"):
				_locate_victory(tag.trim_prefix("unit:"), "")
			else:
				_locate_victory("", tag))
	return true


func _open_log_download() -> void:
	if state == null:
		_toast("还没有可导出的对局")
		return
	if OS.has_feature("web"):
		_web_download_log()
		return
	var dlg := _ensure_log_dialog()
	var downloads := OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS)
	if downloads != "":
		dlg.current_dir = downloads
	dlg.current_file = _log_filename()
	dlg.popup_centered_ratio(0.62)


## 网页版开不了本机文件保存框：用 Blob + <a download> 让浏览器直接下载到使用者本地。
func _web_download_log() -> void:
	var fname := _log_filename()
	# 文本前带 BOM，Windows 记事本打开中文日志不乱码。
	var text := "\ufeff" + _log_export_text()
	var js := """
(function () {
  try {
    var text = %s;
    var name = %s;
    var blob = new Blob([text], { type: 'text/plain;charset=utf-8' });
    var url = URL.createObjectURL(blob);
    var a = document.createElement('a');
    a.href = url;
    a.download = name;
    a.style.display = 'none';
    document.body.appendChild(a);
    a.click();
    setTimeout(function () {
      if (a.parentNode) a.parentNode.removeChild(a);
      URL.revokeObjectURL(url);
    }, 1500);
    return 'ok';
  } catch (e) {
    return 'err:' + (e && e.message ? e.message : String(e));
  }
})()
""" % [JSON.stringify(text), JSON.stringify(fname)]
	var res = JavaScriptBridge.eval(js, true)
	if res is String and str(res) == "ok":
		_toast("日志已开始下载：%s" % fname)
	else:
		_toast("日志下载失败")


func _ensure_log_dialog() -> FileDialog:
	if log_dialog != null:
		return log_dialog
	log_dialog = FileDialog.new()
	log_dialog.name = "日志下载"
	log_dialog.title = "下载记录"
	log_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	log_dialog.access = FileDialog.ACCESS_FILESYSTEM
	log_dialog.filters = PackedStringArray(["*.log", "*.txt"])
	log_dialog.file_selected.connect(_write_log_file)
	add_child(log_dialog)
	return log_dialog


func _log_filename() -> String:
	var stamp := Time.get_datetime_string_from_system(false, true)
	stamp = stamp.replace(":", "-").replace("T", "_")
	var clean_work := work_id.replace("/", "_").replace("\\", "_")
	if clean_work == "":
		clean_work = "scs"
	var turn_no := int(state.turn) if state != null else 0
	return "SCS_%s_T%d_%s.log" % [clean_work, turn_no, stamp]


func _log_export_text() -> String:
	if state == null:
		return "SCS 战报日志\n（还没有对局）"
	var title := str(state.scenario.get("nameZh", ""))
	if title == "":
		title = str(state.scenario.get("name", ""))
	var lines: Array[String] = [
		"SCS 战报日志",
		"作品：%s" % work_id,
		"剧本：%s" % title,
		"导出：第 %d 回合 · %s · %s" % [state.turn, state.side_name(state.active_side),
			state.phase_name()],
		"时间：%s" % Time.get_datetime_string_from_system(false, true),
		"",
	]
	if _is_pve() and ai != null:
		lines.insert(lines.size() - 1, "PVE 版本 %s · AI %s · 难度 %s · 种子 %s" % [
			ProjectSettings.get_setting("application/config/version", ""), ai_side, ai_difficulty,
			str(state.seed_value)])
	lines.append(state.log_text(true))
	if _is_pve() and ai != null and ai.has_method("decision_history"):
		var frames: Array = ai.decision_history()
		if not frames.is_empty():
			lines.append("\n===== AI 决策记录 v1 (JSONL) =====")
			for frame in frames:
				lines.append(JSON.stringify(frame))
	return "\n".join(lines)


func _write_log_file(path: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		_toast("日志保存失败：%s" % error_string(FileAccess.get_open_error()))
		return
	f.store_string(_log_export_text())
	f.close()
	_toast("日志已保存：%s" % path)


## Initial setup no longer owns a left-hand panel: the board itself is the
## picker. This top-right action only distributes the current side's remaining
## anchor stacks; manual per-counter adjustment stays on the map.
func _build_setup_auto() -> void:
	setup_auto_button = Button.new()
	setup_auto_button.name = "自动初设按钮"
	setup_auto_button.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	setup_auto_button.offset_left = -212
	setup_auto_button.offset_top = 8
	setup_auto_button.offset_right = -116
	setup_auto_button.offset_bottom = 42
	setup_auto_button.text = "自动初设"
	setup_auto_button.focus_mode = Control.FOCUS_NONE
	setup_auto_button.add_theme_font_size_override("font_size", 9)
	setup_auto_button.add_theme_color_override("font_color", Color(0.93, 0.89, 0.82))
	setup_auto_button.add_theme_color_override("font_disabled_color", Color(0.40, 0.36, 0.29))
	setup_auto_button.add_theme_stylebox_override("normal", _style(
		Color(0.141, 0.118, 0.090, 1.0), Color(0.267, 0.212, 0.133, 1.0), 7))
	setup_auto_button.add_theme_stylebox_override("hover", _style(
		Color(0.22, 0.17, 0.10, 1.0), Color(0.545, 0.416, 0.204, 1.0), 7))
	setup_auto_button.add_theme_stylebox_override("pressed", _style(
		Color(0.12, 0.10, 0.07, 1.0), Color(0.72, 0.55, 0.26, 1.0), 7))
	setup_auto_button.add_theme_stylebox_override("disabled", _style(
		Color(0.070, 0.059, 0.043, 1.0), Color(0.157, 0.129, 0.098, 1.0), 7))
	setup_auto_button.tooltip_text = "把本方仍在锚格的初设单位自动散开；之后仍可双击堆叠改放"
	setup_auto_button.visible = false
	setup_auto_button.pressed.connect(_auto_setup_side)
	add_child(setup_auto_button)

	setup_ferry_button = Button.new()
	setup_ferry_button.name = "初设指定渡口按钮"
	setup_ferry_button.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	setup_ferry_button.offset_left = -330
	setup_ferry_button.offset_top = 8
	setup_ferry_button.offset_right = -224
	setup_ferry_button.offset_bottom = 42
	setup_ferry_button.text = "指定渡口"
	setup_ferry_button.focus_mode = Control.FOCUS_NONE
	setup_ferry_button.add_theme_font_size_override("font_size", 9)
	setup_ferry_button.add_theme_color_override("font_color", Color(0.93, 0.89, 0.82))
	setup_ferry_button.add_theme_color_override("font_disabled_color", Color(0.40, 0.36, 0.29))
	setup_ferry_button.add_theme_stylebox_override("normal", _style(
		Color(0.18, 0.14, 0.09, 1.0), Color(0.545, 0.416, 0.204, 1.0), 7))
	setup_ferry_button.add_theme_stylebox_override("hover", _style(
		Color(0.24, 0.19, 0.12, 1.0), Color(0.72, 0.55, 0.26, 1.0), 7))
	setup_ferry_button.add_theme_stylebox_override("pressed", _style(
		Color(0.12, 0.10, 0.07, 1.0), Color(0.72, 0.55, 0.26, 1.0), 7))
	setup_ferry_button.add_theme_stylebox_override("disabled", _style(
		Color(0.070, 0.059, 0.043, 1.0), Color(0.157, 0.129, 0.098, 1.0), 7))
	setup_ferry_button.tooltip_text = "5.4/5.7：工兵初设在封锁格内，先指定一处渡口再确认初设"
	setup_ferry_button.visible = false
	setup_ferry_button.pressed.connect(_start_setup_ferry)
	add_child(setup_ferry_button)


func _build_dz_window() -> void:
	dz_window = PanelContainer.new()
	dz_window.position = Vector2(10, 52)
	dz_window.size = Vector2(258, 300)
	dz_window.add_theme_stylebox_override("panel", _style(
		Color(0.086, 0.078, 0.063, 0.97), Color(0.42, 0.34, 0.20, 1.0), 8))
	dz_window.visible = false
	add_child(dz_window)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 7)
	margin.add_theme_constant_override("margin_right", 7)
	margin.add_theme_constant_override("margin_top", 5)
	margin.add_theme_constant_override("margin_bottom", 5)
	dz_window.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	margin.add_child(box)
	var head := HBoxContainer.new()
	box.add_child(head)
	var title := Label.new()
	title.text = "DZ / LZ 放置"
	title.add_theme_font_size_override("font_size", 10)
	title.add_theme_color_override("font_color", Color(0.95, 0.84, 0.58))
	head.add_child(title)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(spacer)
	var close := Button.new()
	close.text = "×"
	close.flat = true
	close.focus_mode = Control.FOCUS_NONE
	close.add_theme_font_size_override("font_size", 10)
	close.pressed.connect(func(): dz_window.visible = false)
	head.add_child(close)
	dz_hint = Label.new()
	dz_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	dz_hint.custom_minimum_size = Vector2(196, 0)
	dz_hint.add_theme_font_size_override("font_size", 8)
	dz_hint.add_theme_color_override("font_color", Color(0.72, 0.68, 0.58))
	box.add_child(dz_hint)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	dz_list = VBoxContainer.new()
	dz_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dz_list.add_theme_constant_override("separation", 2)
	scroll.add_child(dz_list)
	var foot := HBoxContainer.new()
	foot.add_theme_constant_override("separation", 4)
	box.add_child(foot)
	var hist := Button.new()
	hist.text = "按历史格"
	hist.focus_mode = Control.FOCUS_NONE
	hist.add_theme_font_size_override("font_size", 8)
	hist.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hist.pressed.connect(_auto_dz_historical)
	foot.add_child(hist)
	dz_hist_button = hist
	dz_ok_button = Button.new()
	dz_ok_button.text = "确认放置"
	dz_ok_button.focus_mode = Control.FOCUS_NONE
	dz_ok_button.add_theme_font_size_override("font_size", 8)
	dz_ok_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dz_ok_button.pressed.connect(_confirm_dz)
	foot.add_child(dz_ok_button)


func _build_air_window() -> void:
	air_window = PanelContainer.new()
	air_window.position = Vector2(10, 52)
	air_window.size = Vector2(312, 362)
	air_window.add_theme_stylebox_override("panel", _style(
		Color(0.075, 0.070, 0.063, 0.97), Color(0.36, 0.31, 0.20, 1.0), 8))
	air_window.visible = false
	add_child(air_window)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 7)
	margin.add_theme_constant_override("margin_right", 7)
	margin.add_theme_constant_override("margin_top", 5)
	margin.add_theme_constant_override("margin_bottom", 5)
	air_window.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	margin.add_child(box)
	var head := HBoxContainer.new()
	box.add_child(head)
	air_title = Label.new()
	air_title.text = "可用空降"
	air_title.add_theme_font_size_override("font_size", 10)
	air_title.add_theme_color_override("font_color", Color(0.95, 0.84, 0.58))
	head.add_child(air_title)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(spacer)
	air_close_button = Button.new()
	air_close_button.text = "×"
	air_close_button.flat = true
	air_close_button.focus_mode = Control.FOCUS_NONE
	air_close_button.add_theme_font_size_override("font_size", 10)
	air_close_button.pressed.connect(func():
		air_window.visible = false
		_air_open = false
		_refresh())
	head.add_child(air_close_button)
	air_points_label = Label.new()
	# Give the wrapping label a real width before its first layout. Otherwise
	# one character per line can push the roster beyond the bottom of the app.
	air_points_label.custom_minimum_size.x = 145
	air_points_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	air_points_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	air_points_label.add_theme_font_size_override("font_size", 8)
	air_points_label.add_theme_color_override("font_color", Color(0.90, 0.80, 0.58))
	air_body_row = HBoxContainer.new()
	air_body_row.add_theme_constant_override("separation", 1)
	box.add_child(air_body_row)
	air_text_col = VBoxContainer.new()
	air_text_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	air_text_col.add_theme_constant_override("separation", 2)
	air_body_row.add_child(air_text_col)
	air_text_col.add_child(air_points_label)
	air_scatter_preview_frame = PanelContainer.new()
	air_scatter_preview_frame.custom_minimum_size = Vector2(78, 73)
	air_scatter_preview_frame.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	air_scatter_preview_frame.visible = false
	var preview_style := _style(Color(0.060, 0.052, 0.045, 0.95), Color(0.36, 0.31, 0.20), 4)
	preview_style.content_margin_left = 2
	preview_style.content_margin_right = 2
	preview_style.content_margin_top = 2
	preview_style.content_margin_bottom = 2
	air_scatter_preview_frame.add_theme_stylebox_override("panel", preview_style)
	air_scatter_preview = TextureRect.new()
	air_scatter_preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	air_scatter_preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	air_scatter_preview.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	air_scatter_preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
	air_scatter_preview_frame.add_child(air_scatter_preview)
	air_body_row.add_child(air_scatter_preview_frame)
	air_pending_label = Label.new()
	air_pending_label.custom_minimum_size.x = 145
	air_pending_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	air_pending_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	air_pending_label.add_theme_font_size_override("font_size", 9)
	air_pending_label.add_theme_color_override("font_color", Color(0.74, 0.70, 0.60))
	air_pending_label.visible = false
	air_text_col.add_child(air_pending_label)
	air_plan_mode = OptionButton.new()
	air_plan_mode.hide()
	box.add_child(air_plan_mode)
	air_plan_actions = HBoxContainer.new()
	air_plan_actions.hide()
	box.add_child(air_plan_actions)
	air_plan_resolve = Button.new()
	air_plan_resolve.text = "结算入场"
	air_plan_resolve.pressed.connect(func():
		if _net_fj():
			_net_submit("air_plan_resolve", {})
		else:
			_planned_air_controller().resolve_orders()
		_refresh())
	air_plan_actions.add_child(air_plan_resolve)
	air_plan_history = Button.new()
	air_plan_history.text = "历史落点"
	air_plan_history.pressed.connect(func():
		if _net_fj():
			_net_submit("air_plan_historical", {})
			return
		var count: int = _planned_air_controller().queue_historical()
		_toast("已安排 %d 枚算子" % count)
		_refresh())
	air_plan_actions.add_child(air_plan_history)
	air_plan_focus = Button.new()
	air_plan_focus.text = "定位落点"
	air_plan_focus.tooltip_text = "把视角对到候选落点的中央格"
	air_plan_focus.pressed.connect(func(): _focus_air_option(_air_scatter_focus))
	air_plan_focus.hide()
	air_plan_actions.add_child(air_plan_focus)
	air_plan_pass = Button.new()
	air_plan_pass.pressed.connect(func():
		if _net_fj():
			_net_submit("air_choice", {"choice": ""})
		else:
			_planned_air_controller().confirm_choice("")
		_refresh())
	air_plan_actions.add_child(air_plan_pass)
	air_plan_review = Button.new()
	air_plan_review.toggle_mode = true
	air_plan_review.pressed.connect(func():
		state.drop_selected = ""
		_refresh())
	air_plan_actions.add_child(air_plan_review)
	for button in [air_plan_history, air_plan_focus, air_plan_resolve, air_plan_pass, air_plan_review, air_plan_mode]:
		_choice_button(button, button == air_plan_resolve)
		button.add_theme_font_size_override("font_size", 11)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.custom_minimum_size.y = 24
	air_tabs = HBoxContainer.new()
	air_tabs.add_theme_constant_override("separation", 3)
	box.add_child(air_tabs)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	air_list = VBoxContainer.new()
	air_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	air_list.add_theme_constant_override("separation", 1)
	scroll.add_child(air_list)

	air_open_button = Button.new()
	air_open_button.text = "可用空降"
	# 收起后的入口固定在左侧：窗口本身也在左侧，避免按钮跳到右上角。
	air_open_button.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	air_open_button.offset_left = 10
	air_open_button.offset_top = 44
	air_open_button.offset_right = 104
	air_open_button.offset_bottom = 78
	air_open_button.focus_mode = Control.FOCUS_NONE
	# 撤离是选中单位的单步主操作，保留右上按钮，不塞进右键补充分菜单。
	evacuate_button = Button.new()
	evacuate_button.text = "撤离选中算子"
	evacuate_button.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	evacuate_button.offset_left = -164
	evacuate_button.offset_top = 44
	evacuate_button.offset_right = -52
	evacuate_button.offset_bottom = 78
	evacuate_button.focus_mode = Control.FOCUS_NONE
	evacuate_button.hide()
	evacuate_button.pressed.connect(func():
		if _is_net() and _net_fj():
			_net_submit("rule_action", {"uid": selected_unit, "op": "evacuate"})
			return
		if state.profile.evacuate(state, selected_unit):
			_stop_move())
	add_child(evacuate_button)
	# 作品专规动作只在盘面右键 / 长按出现。右上角不再放第二个常驻入口。
	rule_popup = PopupMenu.new()
	rule_popup.name = "专规动作"
	rule_popup.add_theme_font_size_override("font_size", 10)
	rule_popup.add_theme_color_override("font_color", Color(0.93, 0.89, 0.82))
	rule_popup.add_theme_color_override("font_hover_color", Color(1.0, 0.96, 0.88))
	rule_popup.add_theme_stylebox_override("panel", _top_style())
	rule_popup.id_pressed.connect(_on_rule_action)
	add_child(rule_popup)
	air_open_button.add_theme_font_size_override("font_size", 9)
	air_open_button.add_theme_color_override("font_color", Color(0.93, 0.89, 0.82))
	air_open_button.add_theme_stylebox_override("normal", _style(
		Color(0.141, 0.118, 0.090, 1.0), Color(0.267, 0.212, 0.133, 1.0), 7))
	air_open_button.add_theme_stylebox_override("hover", _style(
		Color(0.22, 0.17, 0.10, 1.0), Color(0.545, 0.416, 0.204, 1.0), 7))
	air_open_button.visible = false
	air_open_button.pressed.connect(func():
		_air_open = true
		_refresh())
	add_child(air_open_button)


## 防空是防守方的窗口，和进攻方的空袭窗口分开。这里不放空袭架次、名册或
## 结算按钮，避免两方的选择混在同一张面板上。
func _build_air_aa_window() -> void:
	air_aa_window = PanelContainer.new()
	air_aa_window.position = Vector2(10, 52)
	air_aa_window.size = Vector2(360, 260)
	air_aa_window.add_theme_stylebox_override("panel", _style(
		Color(0.085, 0.062, 0.056, 0.97), Color(0.56, 0.26, 0.20, 1.0), 8))
	air_aa_window.visible = false
	# 防空窗盖在左栏与堆叠面板之上；不抬高会留下同位置的“看得见、点不到”的
	# 透明兄弟控件（panel 在它前面建，AA 窗只在末尾显示）。
	air_aa_window.z_index = 30
	add_child(air_aa_window)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 7)
	margin.add_theme_constant_override("margin_right", 7)
	margin.add_theme_constant_override("margin_top", 5)
	margin.add_theme_constant_override("margin_bottom", 5)
	air_aa_window.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 5)
	margin.add_child(box)
	var head := HBoxContainer.new()
	box.add_child(head)
	air_aa_title = Label.new()
	air_aa_title.add_theme_font_size_override("font_size", 10)
	air_aa_title.add_theme_color_override("font_color", Color(1.0, 0.78, 0.66))
	head.add_child(air_aa_title)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(spacer)
	air_aa_text = Label.new()
	air_aa_text.custom_minimum_size.x = 0
	air_aa_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	air_aa_text.add_theme_font_size_override("font_size", 9)
	air_aa_text.add_theme_color_override("font_color", Color(1.0, 0.82, 0.72))
	box.add_child(air_aa_text)
	air_aa_guns = GridContainer.new()
	air_aa_guns.columns = 4
	air_aa_guns.add_theme_constant_override("h_separation", 3)
	air_aa_guns.add_theme_constant_override("v_separation", 3)
	air_aa_guns.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	air_aa_scroll = ScrollContainer.new()
	air_aa_scroll.mouse_filter = Control.MOUSE_FILTER_PASS
	air_aa_scroll.custom_minimum_size = Vector2(0, 78)
	air_aa_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	air_aa_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	air_aa_scroll.add_child(air_aa_guns)
	box.add_child(air_aa_scroll)
	air_aa_fire = Button.new()
	air_aa_fire.text = "开火（0/4）"
	air_aa_fire.visible = false
	air_aa_fire.custom_minimum_size.y = 24
	air_aa_fire.pressed.connect(func():
		var ctl = _planned_air_controller()
		if ctl == null:
			return
		var pend: Dictionary = ctl.controls().get("pending", {})
		if str(pend.get("type", "")) != "aaGuns":
			return
		if _aa_sel.is_empty():
			_toast("先选防空炮，或点放弃本格")
			return
		if _net_fj():
			_net_submit("air_choice", {"choice": "", "choices": _aa_sel.duplicate()})
			_refresh()
			return
		var res: Dictionary = ctl.commit_aa_guns(str(pend.get("hex", "")), _aa_sel)
		if not bool(res.get("ok", false)):
			_toast(str(res.get("reason", "不能这样开火")))
		_refresh())
	_choice_button(air_aa_fire, true)
	air_aa_fire.add_theme_font_size_override("font_size", 11)
	box.add_child(air_aa_fire)
	air_aa_pass = Button.new()
	air_aa_pass.text = "放弃防空"
	air_aa_pass.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	air_aa_pass.custom_minimum_size.y = 24
	air_aa_pass.pressed.connect(func():
		if _net_fj():
			_net_submit("air_choice", {"choice": ""})
		else:
			_planned_air_controller().confirm_choice("")
		_refresh())
	_choice_button(air_aa_pass, false)
	air_aa_pass.add_theme_font_size_override("font_size", 11)
	box.add_child(air_aa_pass)


## 1.9：一格可以挨任意多枚空袭，但每一枚都必须在第一枚结算前点名。点目标格先
## 开这个小窗选枚数；拆分子按 1.9b 单独盖章（只能一枚、单独打格、评值更低）。
func _build_air_pick() -> void:
	air_pick_window = PanelContainer.new()
	air_pick_window.position = Vector2(10, 52)
	air_pick_window.add_theme_stylebox_override("panel", _style(
		Color(0.10, 0.08, 0.14, 0.97), Color(0.52, 0.40, 0.78, 1.0), 7))
	air_pick_window.visible = false
	air_pick_window.z_index = 20
	add_child(air_pick_window)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 6)
	air_pick_window.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	margin.add_child(box)
	var head := HBoxContainer.new()
	box.add_child(head)
	air_pick_title = Label.new()
	air_pick_title.add_theme_font_size_override("font_size", 10)
	air_pick_title.add_theme_color_override("font_color", Color(0.88, 0.84, 0.98))
	head.add_child(air_pick_title)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(spacer)
	var close := Button.new()
	close.text = "×"
	close.flat = true
	close.focus_mode = Control.FOCUS_NONE
	close.add_theme_font_size_override("font_size", 10)
	close.pressed.connect(_on_air_pick_close)
	head.add_child(close)
	air_pick_hint = Label.new()
	air_pick_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	air_pick_hint.custom_minimum_size = Vector2(250, 0)
	air_pick_hint.add_theme_font_size_override("font_size", 8)
	air_pick_hint.add_theme_color_override("font_color", Color(0.74, 0.70, 0.60))
	box.add_child(air_pick_hint)
	# 复用炮击窗的“算子卡”排法：每枚可用空袭一张卡，按“未拆分 / 已拆”
	# 两排列出。拆分窗和点名窗用同一张窗，不再另开一个数量行小窗。
	air_pick_rows = VBoxContainer.new()
	air_pick_rows.add_theme_constant_override("separation", 3)
	box.add_child(air_pick_rows)
	air_pick_unsp_label = Label.new()
	air_pick_unsp_label.text = "未拆分"
	air_pick_unsp_label.add_theme_font_size_override("font_size", 8)
	air_pick_unsp_label.add_theme_color_override("font_color", Color(0.95, 0.82, 0.54))
	air_pick_rows.add_child(air_pick_unsp_label)
	air_pick_grid = GridContainer.new()
	air_pick_grid.columns = 7
	air_pick_grid.add_theme_constant_override("h_separation", 3)
	air_pick_grid.add_theme_constant_override("v_separation", 3)
	air_pick_rows.add_child(air_pick_grid)
	air_pick_bd_label = Label.new()
	air_pick_bd_label.text = "已拆"
	air_pick_bd_label.add_theme_font_size_override("font_size", 8)
	air_pick_bd_label.add_theme_color_override("font_color", Color(0.64, 0.82, 0.98))
	air_pick_rows.add_child(air_pick_bd_label)
	air_pick_bd_grid = GridContainer.new()
	air_pick_bd_grid.columns = 7
	air_pick_bd_grid.add_theme_constant_override("h_separation", 3)
	air_pick_bd_grid.add_theme_constant_override("v_separation", 3)
	air_pick_rows.add_child(air_pick_bd_grid)
	var foot := HBoxContainer.new()
	foot.add_theme_constant_override("separation", 4)
	box.add_child(foot)
	air_pick_zero = Button.new()
	air_pick_zero.text = "不拆分"
	air_pick_zero.custom_minimum_size = Vector2(62, 26)
	air_pick_zero.add_theme_font_size_override("font_size", 9)
	air_pick_zero.visible = false
	air_pick_zero.pressed.connect(func(): _declare_air_pick(0, false))
	foot.add_child(air_pick_zero)
	air_pick_fire = Button.new()
	air_pick_fire.custom_minimum_size = Vector2(0, 26)
	air_pick_fire.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	air_pick_fire.add_theme_font_size_override("font_size", 10)
	air_pick_fire.pressed.connect(func():
		# 1.9b：拆分子单枚投入，`_air_pick_sel` 此时为 0（正牌选择已清空）。
		_declare_air_pick(1 if _air_pick_bd else _air_pick_sel, _air_pick_bd))
	foot.add_child(air_pick_fire)
	# 兼容旧测试/外部引用：保留空 list 指针，不再参与布局。
	air_pick_list = VBoxContainer.new()
	air_pick_list.visible = false


## 1.9b：拆分与点名共用同一张“可用空军”窗，不再另建数量行小窗。
## 保留旧指针名只为兼容已有测试 / 外部引用。
func _build_air_split() -> void:
	air_split_window = air_pick_window
	air_split_title = air_pick_title
	air_split_list = VBoxContainer.new()
	air_split_list.visible = false


## 拆分决定仍由增援阶段和 air_split_set 收口；窗口本身不自动弹出，
## 只有顶栏空军按钮或点名流程会打开它。
func _refresh_air_split_window() -> void:
	if air_pick_window == null or state == null:
		return
	if _air_pick_split and air_pick_window.visible and _air_split_pending_side() == "":
		_close_air_pick()


func _pick_air_split(count: int) -> void:
	var side := str(state.active_side)
	if not _side_can_see(side):
		return
	if _is_net():
		# 拆分窗口留给裁判回包关闭：接受后 air_split_of>0 或 air_split_set=true。
		_net_submit("air_split", {"count": count})
		return
	var r: Dictionary = state.declare_air_split(side, count)
	if not bool(r.get("ok", false)):
		_note("空袭拆分", str(r.get("reason", "无法拆分")))
		return
	_air_split_closed["%d/%s" % [int(state.turn), side]] = true
	_air_split_user_open = false
	air_split_window.visible = false
	_refresh()
	if count <= 0:
		_toast("本回合不拆分空袭")
	else:
		_toast("已拆 %d 枚：未拆分剩 %d，已拆 %d" % [
			count, int(state.air_regular_left(side)), int(state.air_breakdown_left(side))])


func _close_air_pick() -> void:
	if air_pick_window != null:
		air_pick_window.visible = false
	_air_pick_hex = ""
	_air_pick_side = ""
	_air_pick_split = false
	_air_pick_await_target = false
	_air_pick_busy = false
	_air_pick_last_hex = ""
	_air_pick_sync_sig = ""
	_air_pick_sel = 0
	_air_pick_sels.clear()
	_air_pick_bd = false
	_air_pick_bd_index = -1
	_air_pick_split_cap = 0
	_air_pick_cards.clear()
	_air_pick_bd_cards.clear()
	_air_pick_bd_card = null


func _air_pick_stays_open() -> bool:
	return state != null and state.profile != null \
		and state.profile.has_method("air_pick_stays_open") \
		and bool(state.profile.air_pick_stays_open())


func _air_target_hexes(side: String) -> Array:
	if state == null or side == "":
		return []
	var targets: Array = state.air_targets(side)
	for thx in state.air_pending_hexes():
		if not targets.has(thx):
			targets.append(thx)
	return targets


func _air_target_highlights() -> Dictionary:
	var highlights := {}
	for thx in _air_targets:
		highlights[str(thx)] = Color(0.52, 0.40, 0.78, 0.42)
	return highlights


func _air_pick_await_hint(full: int, rating: int, bd_left: int, bd_rating: int) -> String:
	var done_txt := ("上一目标 %s 已结算" % _air_pick_last_hex) \
		if _air_pick_last_hex != "" else "空袭已结算"
	var next_txt := "点盘面敌方格继续空袭；点 × 结束" \
		if not _air_targets.is_empty() else "已没有其他可空袭目标；点 × 结束"
	if state != null:
		for raw_phx in state.air_pending_hexes():
			var phx := str(raw_phx)
			if int(state.air_committed_left(phx)) > 0:
				next_txt = "已点名的 %s 还有空袭待结算，点该格继续；点 × 结束" % phx
				break
	return "%s · 未拆分 %d 枚（%d 点）/ 已拆 %d 枚（%d 点）\n%s" \
		% [done_txt, full, rating, bd_left, bd_rating, next_txt]


func _on_air_pick_close() -> void:
	if _air_pick_busy:
		return
	if _air_mode and _air_pick_stays_open():
		_exit_air_mode()
		return
	_close_air_pick()


func _open_air_pick(side: String, hx: String, await_target: bool = false,
		last_hex: String = "") -> void:
	if air_pick_window == null or state == null:
		return
	if not _side_can_see(side):
		if air_pick_window.visible and _air_pick_side != "" \
				and not _side_can_see(_air_pick_side):
			_close_air_pick()
		return
	var split_mode := hx == "" and not await_target
	_air_pick_hex = "" if split_mode or await_target else hx
	_air_pick_side = side
	_air_pick_split = split_mode
	_air_pick_await_target = await_target and hx == ""
	_air_pick_busy = false
	_air_pick_last_hex = last_hex if await_target else hx
	_air_pick_sync_sig = ""
	_air_pick_sel = 0
	_air_pick_sels.clear()
	_air_pick_bd = false
	_air_pick_bd_index = -1
	_air_pick_cards.clear()
	_air_pick_bd_cards.clear()
	_air_pick_bd_card = null
	_air_pick_split_cap = int(state.air_split_max(side)) if split_mode else 0
	air_pick_title.text = "可用空军"
	for c in air_pick_grid.get_children():
		air_pick_grid.remove_child(c)
		c.queue_free()
	for c in air_pick_bd_grid.get_children():
		air_pick_bd_grid.remove_child(c)
		c.queue_free()
	var full := int(state.air_regular_left(side))
	var bd_rating := 0
	if state.profile != null and state.profile.has_method("air_strike_breakdown_rating"):
		bd_rating = int(state.profile.air_strike_breakdown_rating(side))
	var bd_left := int(state.air_breakdown_left(side)) if bd_rating > 0 else 0
	var rating := int(state.profile.air_strike_rating(side)) if state.profile != null else 0
	if split_mode:
		air_pick_hint.text = "第 %d 回合 · 未拆分 %d 枚（%d 点）/ 已拆 %d 枚（%d 点）\n选中未拆分算子后确认拆分；每拆 1 枚 = 2 枚已拆，原算子消失（1.9b）" \
			% [state.turn, full, rating, bd_left, bd_rating]
		air_pick_hint.text += "\n本回合最多拆 %d 枚" % _air_pick_split_cap if _air_pick_split_cap > 0 \
			else "\n本回合没有可拆额度"
	elif _air_pick_await_target:
		air_pick_hint.text = _air_pick_await_hint(full, rating, bd_left, bd_rating)
	else:
		air_pick_hint.text = "目标 %s · 未拆分 %d 枚（%d 点）/ 已拆 %d 枚（%d 点）\n先点名全部，再逐枚结算（1.9）；已拆只能单独打格" \
			% [hx, full, rating, bd_left, bd_rating]
	var side_name := str(state.side_name(side))
	var air_tex: Texture2D = air_markers.get(side, null)
	if air_tex == null:
		air_tex = _load_texture("res://assets/markers/afb/%s_AIR.png" \
			% ("GE" if side == "axis" else "SU"))
	var bd_tex: Texture2D = air_breakdown_markers.get(side, null)
	if bd_tex == null:
		bd_tex = _load_texture("res://assets/markers/afb/%s_AIRB.png" \
			% ("GE" if side == "axis" else "SU"))
	for i in range(full):
		var card := _air_pick_card(air_tex)
		card.tooltip_text = "%s 未拆分空袭 %d，评值 %d" % [side_name, i + 1, rating]
		card.pressed.connect(_air_pick_pick.bind(i))
		air_pick_grid.add_child(card)
		_air_pick_cards.append(card)
	for j in range(bd_left):
		var card := _air_pick_card(bd_tex)
		card.tooltip_text = "%s 已拆空袭 %d，评值 %d；只能单独打格" % [side_name, j + 1, bd_rating]
		card.pressed.connect(_air_pick_pick_bd.bind(j))
		air_pick_bd_grid.add_child(card)
		_air_pick_bd_cards.append(card)
	if not _air_pick_bd_cards.is_empty():
		_air_pick_bd_card = _air_pick_bd_cards[0]
	air_pick_unsp_label.visible = true
	air_pick_bd_label.visible = true
	air_pick_zero.visible = split_mode
	if full == 0 and bd_left == 0 and not _air_pick_await_target:
		_close_air_pick()
		_note("空袭", "本回合没有可投入的空袭")
		return
	_choice_button(air_pick_fire, true)
	_refresh_air_pick_state()
	var reg_rows := int(ceil(float(full) / 7.0))
	var bd_rows := int(ceil(float(bd_left) / 7.0))
	# 卡面只留算子图，单卡 38×38；常规空袭与拆分子各按 7 列排。
	# 空袭窗口不再撑到屏幕底部，确认键始终留在窗口内。
	var content_h := 132.0 + float(reg_rows + bd_rows) * 41.0
	if not split_mode:
		content_h += 8.0
	air_pick_window.position = Vector2(10, 52)
	air_pick_window.size = Vector2(294, clampf(content_h, 190.0, 340.0))
	# 增援阶段的左侧补充兵窗常驻；拆分窗放到它下面，避免两窗叠在一起。
	if split_mode and repl_window != null and repl_window.visible:
		air_pick_window.position.y = repl_window.position.y + repl_window.size.y + 4.0
	air_pick_window.visible = true
	air_pick_window.move_to_front()


## 联机同步刷新时按最新 state 刷新已打开的点名窗：目标格若已不可空袭就关闭；
## 卡面/提示随可用空军重建，本机已勾选且仍有效的枚数保留。
func _refresh_air_pick_for_sync() -> void:
	if air_pick_window == null or state == null or not air_pick_window.visible:
		return
	if _air_pick_split:
		return
	var side := _air_pick_side
	if side == "" or not _side_can_see(side):
		_close_air_pick()
		return
	# 联机提交后等待回包期间，普通界面刷新不清等待态，避免重复提交。
	if _air_pick_busy and not _net_view_dirty_refresh:
		return
	var was_busy := _air_pick_busy
	_air_pick_busy = false
	_air_targets = _air_target_hexes(side)
	if board != null:
		board.set_highlights(_air_target_highlights())
		board.queue_redraw()
	if _air_pick_await_target:
		if not _can_keep_air_pick(side):
			_close_air_pick()
			return
		var full0 := int(state.air_regular_left(side))
		var rating0 := int(state.profile.air_strike_rating(side)) \
			if state.profile != null else 0
		var bd_rating0 := 0
		if state.profile != null and state.profile.has_method("air_strike_breakdown_rating"):
			bd_rating0 = int(state.profile.air_strike_breakdown_rating(side))
		var bd_left0 := int(state.air_breakdown_left(side)) if bd_rating0 > 0 else 0
		if _air_pick_cards.size() != full0 or _air_pick_bd_cards.size() != bd_left0:
			_open_air_pick(side, "", true, _air_pick_last_hex)
		else:
			air_pick_hint.text = _air_pick_await_hint(full0, rating0, bd_left0, bd_rating0)
			_refresh_air_pick_state()
		return
	var hx := _air_pick_hex
	if hx == "":
		_close_air_pick()
		return
	if not _air_pick_stays_open() and not _air_targets.has(hx):
		_close_air_pick()
		return
	if _air_pick_stays_open():
		var pending_left := int(state.air_committed_left(hx))
		if (not _air_targets.has(hx) or pending_left > 0) and _can_keep_air_pick(side):
			_open_air_pick(side, "", true, hx)
			return
		if not _air_targets.has(hx):
			_close_air_pick()
			return
	var full := int(state.air_regular_left(side))
	var bd_rating := 0
	if state.profile != null and state.profile.has_method("air_strike_breakdown_rating"):
		bd_rating = int(state.profile.air_strike_breakdown_rating(side))
	var bd_left := int(state.air_breakdown_left(side)) if bd_rating > 0 else 0
	var sig := "%s|%s|%d|%d|%d" % [side, hx, int(state.turn), full, bd_left]
	if sig == _air_pick_sync_sig and _air_pick_cards.size() == full \
			and _air_pick_bd_cards.size() == bd_left:
		_refresh_air_pick_state()
		return
	var keep_sels := {} if was_busy else _air_pick_sels.duplicate()
	var keep_bd := false if was_busy else _air_pick_bd
	var keep_bd_index := -1 if was_busy else _air_pick_bd_index
	_open_air_pick(side, hx)
	if not air_pick_window.visible:
		return
	var sel := {}
	for raw_i in keep_sels.keys():
		var idx := int(raw_i)
		if idx >= 0 and idx < _air_pick_cards.size():
			sel[idx] = true
	if keep_bd and keep_bd_index >= 0 and keep_bd_index < _air_pick_bd_cards.size() \
			and sel.is_empty():
		_air_pick_bd = true
		_air_pick_bd_index = keep_bd_index
	else:
		_air_pick_bd = false
		_air_pick_bd_index = -1
	_air_pick_sels = sel
	_air_pick_sel = sel.size()
	_air_pick_sync_sig = sig
	_refresh_air_pick_state()


func _air_pick_card(tex: Texture2D) -> Button:
	var b := Button.new()
	b.custom_minimum_size = Vector2(38, 38)
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_stylebox_override("normal", _style(
		Color(0.11, 0.10, 0.08, 1.0), Color(0.30, 0.25, 0.15, 1.0), 3))
	b.add_theme_stylebox_override("hover", _style(
		Color(0.17, 0.14, 0.09, 1.0), Color(0.55, 0.44, 0.24, 1.0), 3))
	b.add_theme_stylebox_override("pressed", _style(
		Color(0.24, 0.19, 0.10, 1.0), Color(1.0, 0.78, 0.28, 1.0), 3))
	var pic := TextureRect.new()
	pic.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	pic.offset_left = 1
	pic.offset_right = -1
	pic.offset_top = 1
	pic.offset_bottom = -1
	pic.texture = tex
	pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(pic)
	return b


func _air_pick_style(b: Button, selected: bool) -> void:
	var line := Color(1.0, 0.78, 0.28, 1.0) if selected else Color(0.30, 0.25, 0.15, 1.0)
	var bg := Color(0.26, 0.20, 0.10, 1.0) if selected else Color(0.11, 0.10, 0.08, 1.0)
	var normal := _style(bg, line, 4)
	var hover := _style(
		Color(0.30, 0.23, 0.11, 1.0) if selected else Color(0.17, 0.14, 0.09, 1.0), line, 4)
	var pressed := _style(Color(0.35, 0.26, 0.10, 1.0), line, 4)
	if selected:
		for side in ["left", "right", "top", "bottom"]:
			normal.set("border_width_" + side, 3)
			hover.set("border_width_" + side, 3)
	b.add_theme_stylebox_override("normal", normal)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", pressed)


func _refresh_air_pick_state() -> void:
	for i in range(_air_pick_cards.size()):
		_air_pick_style(_air_pick_cards[i], _air_pick_sels.has(i))
	for i in range(_air_pick_bd_cards.size()):
		_air_pick_style(_air_pick_bd_cards[i], _air_pick_bd and i == _air_pick_bd_index)
	if air_pick_fire == null:
		return
	if _air_pick_busy:
		air_pick_fire.text = "等待结算…"
		air_pick_fire.disabled = true
		return
	if _air_pick_split:
		# 增援阶段：选中的未拆分算子全部拿去拆分。
		if _air_pick_sel > 0:
			air_pick_fire.text = "拆分为已拆 ×%d" % _air_pick_sel
			air_pick_fire.disabled = _air_pick_split_cap <= 0 \
				or _air_pick_sel > _air_pick_split_cap
		else:
			air_pick_fire.text = "选择未拆分算子"
			air_pick_fire.disabled = true
		return
	if _air_pick_await_target:
		air_pick_fire.text = "点选目标格"
		air_pick_fire.disabled = true
		return
	if _air_pick_bd:
		air_pick_fire.text = "投入拆分子 →"
		air_pick_fire.disabled = false
	elif _air_pick_sel > 0:
		air_pick_fire.text = "空袭 ×%d →" % _air_pick_sel
		air_pick_fire.disabled = false
	else:
		air_pick_fire.text = "选择空军算子"
		air_pick_fire.disabled = true


func _air_pick_pick(index: int) -> void:
	if _air_pick_busy:
		return
	if _air_pick_await_target:
		_toast("先点盘面敌方格")
		return
	# 已拆与未拆分不能混选；点未拆分时清掉已拆。
	_air_pick_bd = false
	_air_pick_bd_index = -1
	if _air_pick_sels.has(index):
		_air_pick_sels.erase(index)
	else:
		if _air_pick_split and _air_pick_split_cap > 0 \
				and _air_pick_sels.size() >= _air_pick_split_cap:
			_toast("本回合最多拆 %d 枚" % _air_pick_split_cap)
			return
		_air_pick_sels[index] = true
	_air_pick_sel = _air_pick_sels.size()
	_refresh_air_pick_state()


func _air_pick_pick_bd(index: int = 0) -> void:
	if _air_pick_busy:
		return
	if _air_pick_await_target:
		_toast("先点盘面敌方格")
		return
	if _air_pick_split:
		_toast("已拆算子不能再拆")
		return
	var same := _air_pick_bd and _air_pick_bd_index == index
	_air_pick_sels.clear()
	_air_pick_sel = 0
	_air_pick_bd = not same
	_air_pick_bd_index = index if _air_pick_bd else -1
	_refresh_air_pick_state()


func _declare_air_pick(count: int, as_breakdown: bool) -> void:
	if _air_pick_busy or _air_pick_await_target:
		return
	var hx := _air_pick_hex
	var side := _air_pick_side
	# 增援阶段拆分：同一张窗，没有目标格；确认后只落拆分决定。
	if _air_pick_split:
		if count <= 0:
			_pick_air_split(0)
			return
		if _air_pick_split_cap <= 0 or count > _air_pick_split_cap:
			_toast("本回合最多拆 %d 枚" % _air_pick_split_cap)
			return
		_pick_air_split(count)
		return
	if hx == "" or side == "":
		return
	if not _side_can_see(side):
		return
	var sticky := _air_pick_stays_open()
	if not sticky:
		_close_air_pick()
	if _is_net():
		# 联机时点名与首枚结算都由裁判落盘；本机不先改 barrage 状态。
		if sticky:
			_air_pick_busy = true
			_refresh_air_pick_state()
		if not _net_submit("air_strike", {"target": hx, "count": count,
				"breakdown": as_breakdown}):
			if sticky:
				_air_pick_busy = false
				_refresh_air_pick_state()
			return
		if not sticky:
			_exit_air_mode()
		elif _air_pick_busy:
			# 客机提交后视图异步回来；先保持等待态，避免重复提交。
			_refresh_air_pick_state()
		return
	if sticky:
		_air_pick_busy = true
		_refresh_air_pick_state()
	var r: Dictionary = state.declare_air_strike(side, hx, count, as_breakdown)
	if not bool(r.get("ok", false)):
		if sticky:
			_air_pick_busy = false
			_refresh_air_pick_state()
		_note("空袭", str(r.get("reason", "无法点名")))
		return
	# 一次点名多枚：确认即连续结算完这一批，不再让玩家逐枚回点目标格。
	_air_batch_after = {"hx": hx, "side": side, "left": count,
		"results": [], "resume": _air_resume.duplicate()}
	_air_resume = {}
	_resolve_air_batch_next()


func _resolve_air_batch_next() -> void:
	if _air_batch_after.is_empty():
		return
	var hx := str(_air_batch_after.get("hx", ""))
	var side := str(_air_batch_after.get("side", ""))
	while int(_air_batch_after.get("left", 0)) > 0:
		_air_batch_after["left"] = int(_air_batch_after["left"]) - 1
		var d: Dictionary = state.resolve_air_strike(side, hx)
		if not bool(d.get("ok", false)):
			_note("空袭失败", str(d.get("reason", "目标无效")))
			break
		var kill: Dictionary = d.get("kill", {}) if d.get("kill", {}) is Dictionary else {}
		var kill_choice: Dictionary = kill.get("choice", {}) if kill is Dictionary else {}
		var step_choice: Dictionary = d.get("step_choice", {}) if d.get("step_choice", {}) is Dictionary else {}
		if not kill_choice.is_empty() or not step_choice.is_empty():
			_br_choices = []
			if not kill_choice.is_empty():
				_br_choices.append({"slot": "kill", "pending": kill_choice, "holder": d, "target": hx})
			if not step_choice.is_empty():
				_br_choices.append({"slot": "step", "pending": step_choice, "holder": d, "target": hx})
			_air_step_after = {"hx": hx, "d": d, "side": side, "batch": true}
			_sl_then = "air"
			_open_step_loss_choice()
			return
		_air_batch_after["results"].append(d)
	_air_batch_finish()


func _air_batch_finish() -> void:
	var b := _air_batch_after
	_air_batch_after = {}
	if b.is_empty():
		return
	var hx := str(b.get("hx", ""))
	var results: Array = b.get("results", [])
	if results.size() == 1:
		_show_result("空袭", results[0], "barrage")
	elif results.size() > 1:
		_show_air_batch_card(hx, results)
	else:
		_note("空袭", "空袭没有结算")
	var resume: Dictionary = b.get("resume", {})
	_finish_air_strike_flow(str(b.get("side", "")), hx, resume)


## AFB 连续空袭：本侧还有余量、当前阶段仍允许且本机看得到，就继续留在空袭状态。
func _can_keep_air_pick(side: String) -> bool:
	return _air_pick_stays_open() and state != null and not state.game_over \
		and side != "" and _side_can_see(side) and _air_phase_allows(side) \
		and int(state.air_remaining(side)) > 0


## 结算后把点名窗切到“等下一个目标”状态：仍留在指定空袭态，盘面继续高亮可选敌格。
func _enter_air_pick_await(side: String, last_hex: String) -> void:
	if not _air_pick_stays_open():
		return
	_air_mode = true
	_air_for = side
	_air_resume = {}
	_air_batch_after = {}
	_air_step_after = {}
	_air_pick_busy = false
	_air_targets = _air_target_hexes(side)
	mode = "air"
	board.mode = "air"
	selected_hex = ""
	selected_units.clear()
	stack_all.clear()
	selected_unit = ""
	stack_expanded = false
	board.clear_selection()
	panel.visible = false
	_open_air_pick(side, "", true, last_hex)
	if air_pick_window == null or not air_pick_window.visible:
		_end_mode()
		_select_hex(last_hex, false)
		return
	_refresh()


func _finish_air_strike_flow(side: String, hx: String, resume: Dictionary) -> void:
	if not resume.is_empty():
		_end_mode()
		_air_resume = {}
		var back := str(resume.get("hex", ""))
		var keep: Array = resume.get("units", [])
		if back != "" and not keep.is_empty():
			_select_hex(back, bool(resume.get("expand", false)), keep)
			selected_unit = str(resume.get("unit", selected_unit))
			_refresh()
		return
	if _can_keep_air_pick(side):
		_enter_air_pick_await(side, hx)
		return
	_end_mode()
	_air_resume = {}
	_select_hex(hx, false)


## 每次刷新时同步 AFB 连续空袭态：余量用完/阶段已变就自动收起，否则刷新可选目标格。
func _sync_air_strike_mode() -> void:
	if not _air_mode or not _air_pick_stays_open() or state == null:
		return
	if not _air_batch_after.is_empty() or not _air_step_after.is_empty():
		return
	var side := _air_for if _air_for != "" else _air_side()
	var keep := side != "" and not state.game_over and _side_can_see(side) \
		and _air_phase_allows(side) and int(state.air_remaining(side)) > 0
	if not keep:
		_deactivate_air_mode_local()
		_close_air_pick()
		return
	_air_for = side
	_air_targets = _air_target_hexes(side)


func _deactivate_air_mode_local() -> void:
	_air_mode = false
	_air_targets.clear()
	_air_for = ""
	_air_resume = {}
	_air_batch_after = {}
	_air_step_after = {}
	mode = "normal"
	if board != null:
		board.mode = "normal"


## 一批多枚共用一张结果卡：每枚一行，骰条放各枚主骰与 Kill Roll。
func _show_air_batch_card(hx: String, results: Array) -> void:
	panel.visible = false
	var lines: Array = []
	var main_dice: Array = []
	var kill_dice: Array = []
	for i in results.size():
		var d: Dictionary = results[i]
		var rating := int(d.get("rating", 0))
		var mod := int(d.get("mod", 0))
		var outcome := "DG" if bool(d.get("dg", false)) else "无 DG"
		if bool(d.get("step", false)):
			outcome += " · 减损"
		var line := "第 %d 枚：射击 %d · 地形 %+d · %s" % [i + 1, rating, mod, outcome]
		var kill: Dictionary = d.get("kill", {}) if d.get("kill", {}) is Dictionary else {}
		if not kill.is_empty():
			if bool(kill.get("hit", false)):
				var killed := str(kill.get("unit", ""))
				line += " · Kill%s" % ((" " + state.unit_name(killed)) if killed != "" else "")
			else:
				line += " · Kill 无效果"
			kill_dice.append(int(kill.get("roll", 0)))
		lines.append(line)
		main_dice.append(int(d.get("roll", 0)))
	var dice := main_dice + kill_dice
	_show_result_card("空袭 %s ×%d" % [hx, results.size()], lines, dice)


func _window_row(text: String, selected: bool) -> Button:
	var b := Button.new()
	b.text = ("▶ " + text) if selected else text
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.clip_text = true
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 19)
	b.add_theme_font_size_override("font_size", 9)
	b.add_theme_color_override("font_color", Color(0.93, 0.90, 0.83))
	b.add_theme_color_override("font_hover_color", Color(1.0, 0.94, 0.80))
	b.add_theme_color_override("font_pressed_color", Color(1.0, 0.90, 0.62))
	b.add_theme_color_override("font_disabled_color", Color(0.52, 0.48, 0.40))
	b.add_theme_stylebox_override("normal", _style(
		Color(0.26, 0.20, 0.10, 1.0) if selected else Color(0.110, 0.098, 0.078, 1.0),
		Color(1.0, 0.78, 0.28, 1.0) if selected else Color(0.24, 0.20, 0.13, 1.0),
		4 if not selected else 5))
	b.add_theme_stylebox_override("hover", _style(
		Color(0.22, 0.17, 0.10, 1.0), Color(0.545, 0.416, 0.204, 1.0), 4))
	return b


func _refresh_dz_window() -> void:
	var on := state != null and state.dz_active
	# 私有放置窗只给本机可操作方；联机时对方 DZ 不在本机显示。
	if on and not _side_can_see(str(state.dz_side)):
		on = false
	dz_window.visible = on
	if not on:
		_dz_window_sig = ""
		return
	var sig := "%s|%s|%s|%s|%s|%s|%s" % [
		str(state.dz_side), str(state.dz_mode), str(state.dz_alt_marker),
		str(state.dz_alt_options), str(state.dz_selected),
		str(state.dz_markers), str(state.dz_ready())]
	if sig == _dz_window_sig:
		return
	_dz_window_sig = sig
	for c in dz_list.get_children():
		dz_list.remove_child(c)
		c.queue_free()
	# 5.2/5.3/5.9 历史 DZ 原文「A45.05 or A39.11」：不自动选主格，给玩家点高亮的两格。
	if str(state.dz_alt_marker) != "":
		dz_hint.text = "%s：原文可选 %s。点盘面高亮格，选完自动确认；初设结束前点已放标记可改选。" % [
			str(state.dz_marker(str(state.dz_alt_marker)).get("nameZh", "DZ")),
			" 或 ".join(state.dz_alt_options)]
		dz_hist_button.visible = false
		dz_ok_button.visible = false
		for hx in state.dz_alt_options:
			var choice_hex := str(hx)
			var row := _window_row("DZ → %s" % choice_hex, false)
			row.custom_minimum_size = Vector2(0, 26)
			row.pressed.connect(func():
				if _is_net():
					_net_submit("air_dz_place",
						{"marker": str(state.dz_alt_marker), "hex": choice_hex})
					return
				var res: Dictionary = state.dz_place(str(state.dz_alt_marker), choice_hex)
				if bool(res.get("ok", false)):
					_toast("历史 DZ → %s" % choice_hex)
				else:
					_toast(str(res.get("reason", "不能放在这里")))
				if state.setup_active:
					_setup_focus_current()
				_maybe_auto_setup_ai()
				_refresh())
			dz_list.add_child(row)
		_fit_dz_window()
		return
	# 5.9/5.10/5.11：盟军先二选一（自由初设 / 历史初设），选定后不能改。
	if state.dz_mode == "choice":
		dz_hint.text = "空降初设二选一，选定后不能换。历史方案：按历史格放 DZ、无空投点、按增援表抵达。"
		dz_hist_button.visible = false
		dz_ok_button.visible = false
		var a := _window_row("1) 自由初设（2.1b 放置 DZ/LZ）", false)
		a.custom_minimum_size = Vector2(0, 26)
		a.pressed.connect(func():
			if _is_net():
				_net_submit("air_dz_choose", {"choice": "free"})
				return
			state.dz_choose("free")
			_refresh())
		dz_list.add_child(a)
		var b2 := _window_row("2) 历史初设（按历史 DZ）", false)
		b2.custom_minimum_size = Vector2(0, 26)
		b2.pressed.connect(func():
			if _is_net():
				_net_submit("air_dz_choose", {"choice": "historical"})
				return
			state.dz_choose("historical")
			if state.setup_active:
				_setup_focus_current()
			_maybe_auto_setup_ai()
			_refresh()
			if not state.setup_active and _is_pve() and not state.game_over \
					and state.active_side == ai_side:
				_ai_turn())
		dz_list.add_child(b2)
		_fit_dz_window()
		return
	dz_hist_button.visible = true
	dz_ok_button.visible = true
	dz_hist_button.disabled = state.dz_placed_count() >= state.dz_markers.size()
	# 2.1a：DZ/LZ 按空降编成（师/旅）分行。一行就是一个编成，行内放该编成的各枚
	# 标记贴图；不再把 12 枚标记平铺成 12 条长文字，窗口高度也随之收紧。
	var groups: Dictionary = {}
	var first_order: Array = []
	for m in state.dz_markers:
		var div := str(m.get("division", ""))
		if not groups.has(div):
			groups[div] = []
			first_order.append(div)
		(groups[div] as Array).append(m)
	var ordered: Array = []
	var seen: Dictionary = {}
	if state.profile != null and state.profile.has_method("division_order"):
		for div in state.profile.division_order():
			var key := str(div)
			if groups.has(key) and not seen.has(key):
				ordered.append(key)
				seen[key] = true
	for div in first_order:
		var key2 := str(div)
		if groups.has(key2) and not seen.has(key2):
			ordered.append(key2)
			seen[key2] = true
	for div in ordered:
		dz_list.add_child(_dz_group_row(str(div), groups[str(div)]))
	var rewind_hint := "点已放标记可回手重放。" if str(state.dz_mode) == "planned" \
		else "历史固定格不可改；原文给多选的标记，初设结束前可点已放标记改选。"
	dz_hint.text = "已放置 %d/%d。点编成内的标记，再点地图格；%s同师 DZ 需在共同格 20 格内且互不相邻。" % [
		state.dz_placed_count(), state.dz_markers.size(), rewind_hint]
	dz_ok_button.disabled = not state.dz_ready()
	_fit_dz_window()


## 一个编成一行：左侧师/旅名，右侧按原贴图排列该编成的 DZ/LZ 标记。
func _dz_group_row(div: String, markers: Array) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 2)
	row.custom_minimum_size = Vector2(0, 30)
	var name_label := Label.new()
	name_label.text = _air_tab_label(div)
	name_label.tooltip_text = div
	name_label.custom_minimum_size = Vector2(56, 30)
	name_label.clip_text = true
	name_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	name_label.add_theme_font_size_override("font_size", 8)
	name_label.add_theme_color_override("font_color", Color(0.90, 0.84, 0.68))
	row.add_child(name_label)
	var chips := HBoxContainer.new()
	chips.add_theme_constant_override("separation", 2)
	chips.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(chips)
	for m in markers:
		chips.add_child(_dz_marker_chip(m))
	return row


## 单枚 DZ/LZ：原版贴图 + 悬停名字/落点。已放亮、未定暗；选中金边。
func _dz_marker_chip(m: Dictionary) -> Button:
	var b := Button.new()
	var mid := str(m.get("id", ""))
	var hx := str(m.get("hex", ""))
	var kind := str(m.get("kind", "DZ"))
	var zh := str(m.get("nameZh", m.get("name", mid)))
	var selected := mid == str(state.dz_selected)
	b.custom_minimum_size = Vector2(30, 30)
	b.focus_mode = Control.FOCUS_NONE
	b.clip_text = true
	b.tooltip_text = "%s · %s\n%s · %s" % [kind, zh, _air_tab_label(str(m.get("division", ""))),
		hx if hx != "" else "未定"]
	b.add_theme_font_size_override("font_size", 7)
	b.add_theme_color_override("font_color", Color(0.92, 0.88, 0.78))
	var tex := _load_texture(str(m.get("image", ""))) if str(m.get("image", "")) != "" else null
	if tex != null:
		b.icon = tex
		b.expand_icon = false
		b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.add_theme_constant_override("icon_max_width", 26)
	else:
		b.text = "直属" if kind == "LZ/DZ" else zh
	var bg := Color(0.110, 0.098, 0.078, 1.0)
	var border := Color(0.24, 0.20, 0.13, 1.0)
	if selected:
		bg = Color(0.26, 0.20, 0.10, 1.0)
		border = Color(1.0, 0.78, 0.28, 1.0)
	elif hx != "":
		border = Color(0.38, 0.32, 0.20, 1.0)
	var normal := _style(bg, border, 4)
	if selected:
		normal.border_width_left = 2
		normal.border_width_right = 2
		normal.border_width_top = 2
		normal.border_width_bottom = 2
	b.add_theme_stylebox_override("normal", normal)
	b.add_theme_stylebox_override("hover", _style(
		Color(0.22, 0.17, 0.10, 1.0), Color(0.545, 0.416, 0.204, 1.0), 4))
	b.add_theme_stylebox_override("pressed", _style(
		Color(0.16, 0.12, 0.08, 1.0), Color(1.0, 0.78, 0.28, 1.0), 4))
	b.modulate = Color(1, 1, 1, 1) if selected or hx != "" else Color(0.82, 0.82, 0.82, 0.92)
	b.pressed.connect(func():
		state.dz_select(mid)
		_refresh())
	return b


## DZ 窗高度随分行数收紧：地图是主体，不为一列长清单常驻 300px 空白。
func _fit_dz_window() -> void:
	var rows := dz_list.get_child_count()
	dz_window.size = Vector2(210, clampf(118.0 + float(rows) * 30.0, 178.0, 300.0))


func _air_tab_label(div: String) -> String:
	if state != null and state.profile != null:
		var lab := str(state.profile.division_label(div))
		if lab != "":
			return lab
	if div == "":
		return "其它"
	return div


## 这一行落点所属编成有没有弹药池（波兰旅没炮兵、没弹药标记，池为空）。
func _air_row_has_ammo_pool(row: Dictionary) -> bool:
	if state.profile == null or not state.profile.has_method("ammo_pool_for_division"):
		return true
	var div := str(row.get("div", ""))
	if div == "":
		div = _air_tab
	return str(state.profile.ammo_pool_for_division(div)) != ""


## 按空降师归并名册行（行的落点可能是规划 DZ，也可能是增援表指定的历史落点）。
func _air_groups() -> Array:
	var out: Array = []
	var index := {}
	for row in state.airdrop_rows():
		var div := str(row.get("div", ""))
		if index.has(div):
			(out[int(index[div])]["rows"] as Array).append(row)
			continue
		index[div] = out.size()
		out.append({"div": div, "label": _air_tab_label(div), "rows": [row]})
	var order := {}
	if state != null and state.profile != null:
		var seq: Array = state.profile.division_order()
		for i in range(seq.size()):
			order[str(seq[i])] = i
	out.sort_custom(func(a, b): return int(order.get(str(a.get("div", "")), 9)) \
		< int(order.get(str(b.get("div", "")), 9)))
	return out


func _counter_texture(uid: String) -> Texture2D:
	return panel._counter_texture(uid)


## 算子图面按钮：选中时加琥珀边，点数不够时压暗。
func _style_air_counter(cell: PanelContainer, selected: bool) -> void:
	var sb := _style(
		Color(0.26, 0.20, 0.10, 1.0) if selected else Color(0.11, 0.10, 0.08, 1.0),
		Color(1.0, 0.78, 0.28, 1.0) if selected else Color(0.30, 0.25, 0.15, 1.0),
		4)
	if selected:
		for side in ["left", "right", "top", "bottom"]:
			sb.set("border_width_" + side, 3)
	cell.add_theme_stylebox_override("panel", sb)


func _air_counter(uid: String, selected: bool, px := 46) -> Control:
	var planner = _planned_air_controller()
	var can: Dictionary = planner.airdrop_can_drop(uid) if planner != null else state.airdrop_can_drop(uid)
	var enabled := bool(can.get("ok", false))
	var cell := PanelContainer.new()
	cell.custom_minimum_size = Vector2(px, px)
	cell.mouse_filter = Control.MOUSE_FILTER_STOP
	_style_air_counter(cell, selected)
	if planner != null:
		_air_cells[uid] = cell
	var d: Dictionary = state.unit_defs.get(uid, {})
	var nm := str(d.get("nameZh", d.get("name", uid)))
	var head_info: Dictionary = planner.supply_head_info(uid) \
		if planner != null and planner.has_method("supply_head_info") else {}
	var tex := _counter_texture(uid)
	if tex == null and planner != null:
		var marker_path: String = planner.reserve_image(uid)
		if marker_path != "":
			tex = _load_texture(marker_path)
	if tex != null:
		var tr := TextureRect.new()
		tr.texture = tex
		# 图面填入固定尺寸的格，选中边框向内占位，避免整排被撑高。
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_SCALE
		tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cell.add_child(tr)
	else:
		var l := Label.new()
		l.text = uid
		l.add_theme_font_size_override("font_size", 7)
		cell.add_child(l)
	if not head_info.is_empty():
		nm = str(head_info["name"])
	cell.tooltip_text = "%s%s" % [nm, "" if enabled else "（%s）" % str(can.get("reason", ""))]
	if not head_info.is_empty():
		cell.tooltip_text = "%s → 只能落在 %s（%s）" % [nm, str(head_info["field"]), str(head_info["hex"])]
	if not enabled:
		cell.modulate.a = 0.38
	else:
		cell.gui_input.connect(func(ev: InputEvent):
			if ev is InputEventMouseButton and ev.pressed \
					and ev.button_index == MOUSE_BUTTON_LEFT:
				var picked := false
				if planner != null:
					picked = planner.airdrop_select(uid)
				else:
					picked = state.airdrop_select(uid)
				# 2.1a 注：这类算子可以落在任一盟军 DZ/LZ，提示改落区的操作方式。
				var mod_info = planner if planner != null else state.airdrop_mod
				var hi: Dictionary = mod_info.supply_head_info(uid) \
					if picked and mod_info != null and mod_info.has_method("supply_head_info") else {}
				if picked and not hi.is_empty():
					_toast("%s：点 %s（%s）放机场补给站" % [
						str(hi["name"]), str(hi["field"]), str(hi["hex"])])
				elif picked and state.airdrop_any_zone(uid):
					_toast("%s 可落在任一盟军 DZ/LZ：点另一枚标记的格即可改落区" % nm)
				_refresh())
	return cell


func _refresh_air_window() -> void:
	_air_aa_hold = false
	_air_aa_hold_side = ""
	if end_button != null:
		end_button.visible = true
	if undo_button != null:
		undo_button.visible = true
	if _lift_chip != null:
		_lift_chip.visible = true
	if state == null:
		air_aa_window.visible = false
		air_window.visible = false
		return
	evacuate_button.visible = state != null and state.profile != null \
		and state.profile.has_method("can_evacuate") and state.profile.can_evacuate(state, selected_unit)
	var planner = _planned_air_controller()
	var pending: Dictionary = planner.controls().get("pending", {}) if planner != null else {}
	# 防空作答期间窗口不能被每帧刷新先藏再显：按钮的按下状态会丢，
	# 表现就是“窗口在、炮卡也在，但怎么点都没反应”。
	var aa_now := str(pending.get("type", "")) in ["aa", "aaGuns"] \
		and (state.phase == GameState.Phase.PRE_BARRAGE or state.phase == GameState.Phase.AIR_DROP)
	if not aa_now:
		air_aa_window.visible = false
		_aa_sig = ""
	# 防空由防守方操作：只开防空窗口，进攻方的空袭窗口整张收起。
	if aa_now:
		air_window.visible = false
		air_open_button.visible = false
		air_close_button.visible = false
		# 不把进攻方的名册留在屏下：防空窗关闭后再刷新时重新建。
		for c in air_list.get_children():
			air_list.remove_child(c)
			c.queue_free()
		_air_cells.clear()
		_air_selected = ""
		_air_sig = ""
		# 上一步是进攻方安排；交到防守方时不要把这条消息留在屏幕上。
		if toast != null:
			toast.visible = false
			toast_timer.stop()
		_air_aa_hold = true
		_air_aa_hold_side = str(pending.get("side", ""))
		if _air_aa_hold_side == "":
			_air_aa_hold_side = state.unit_side(str(pending.get("uid", "")))
		# 两方交接：进攻方的撤回和结束阶段控件在防守方作答期间整个收起。
		if end_button != null:
			end_button.visible = false
		if undo_button != null:
			undo_button.visible = false
		if _lift_chip != null:
			_lift_chip.visible = false
		air_aa_window.visible = _side_can_see(_air_aa_hold_side)
		_refresh_air_aa_window(pending)
		# PVE 里防空若是 AI 自己的，玩家不给它点盘面；下一帧由 AI 作答，
		# 也不把 AI 的防空窗口闪给玩家。联机对手侧只隐藏，不代答。
		if _is_pve() and not _is_net() and not _side_can_see(_air_aa_hold_side) and not _ai_running:
			_queue_ai_aa_answer()
		return
	# AI/对手的空袭、空降名册是它的私有安排，不给本机看。
	if not _side_can_see(str(state.active_side)):
		air_window.visible = false
		air_open_button.visible = false
		air_close_button.visible = false
		return
	var on := state != null and state.phase == GameState.Phase.AIR_DROP \
		and not state.setup_active and not state.dz_active and state.airdrop_has_work()
	# 空中弹幕在本阶段常驻；FJ 的空降名册是逐枚安排的操作面，也常驻。
	var pinned := planner != null and state.phase == GameState.Phase.PRE_BARRAGE
	var pinned_drop := state.phase == GameState.Phase.AIR_DROP and state.profile != null \
		and state.profile.has_method("airdrop_window_pinned") \
		and bool(state.profile.airdrop_window_pinned())
	if pinned_drop:
		pinned = true
		on = state.airdrop_has_work() and not state.setup_active and not state.dz_active
	elif pinned:
		on = planner != null and planner.has_work() and not state.setup_active and not state.dz_active
	var must_answer := not pending.is_empty()
	air_close_button.visible = not pinned and not must_answer
	air_open_button.visible = on and not pinned and not _air_open and not must_answer
	air_window.visible = on and (pinned or _air_open or must_answer)
	if not air_window.visible:
		return
	if planner != null:
		_refresh_air_planning(planner)
		return
	air_plan_mode.hide()
	air_plan_actions.hide()
	air_pending_label.visible = false
	air_pending_label.text = ""
	air_tabs.show()
	air_title.text = "%s · 空降 · 第 %d 回合" % [state.side_name(state.active_side), state.turn]
	# 2.1c: 第 1 回合整批进场，名册最长；后续回合点数少，窗口收紧。
	if state.turn == 1:
		air_window.size = Vector2(312, 362)
	else:
		air_window.size = Vector2(312, 252)
	var pt := state.airdrop_points_text()
	air_points_label.text = ("%s　" % pt if pt != "" else "") + (
		"点 ＋弹药 → 掷落点" if state.airdrop_ammo_only_window()
		else ("点算子 → 点其落点" if not state.air_no_points else "点算子 → 点指定落点"))
	if state.profile != null:
		var warn_n := int(state.profile.road_march_enemy_distance())
		if warn_n > 0:
			air_points_label.text += "\n红晕 = 德军 %d 格警戒：落此本回合不能道路行军" % warn_n
	# 2.1h：Pilot 到场后由玩家自己放，允许格就是 1ABN 滑翔 DZ/LZ 的那几格。
	var pilot_wait_n := (state.airdrop_pilot_pending().get("uids", []) as Array).size()
	if pilot_wait_n > 0:
		air_points_label.text += "\nPilot 待放 %d 枚：点高亮格放到 1ABN 滑翔 DZ/LZ 或邻格" % pilot_wait_n
	var divs := _air_groups()
	if divs.is_empty():
		return
	if _air_tab == "" or not divs.any(func(x): return str(x.get("div", "")) == _air_tab):
		_air_tab = str(divs[0].get("div", ""))
	var sig := "%d|%s|%s|%s|%d|%s" % [state.turn, state.airdrop_points_text(),
		str(state.drop_selected), _air_tab, state.air_done.size(), str(state.dz_markers)]
	if sig == _air_sig:
		return
	_air_sig = sig
	_build_air_tabs(divs)

	for c in air_list.get_children():
		air_list.remove_child(c)
		c.queue_free()
	var active_rows: Array = []
	for d in divs:
		if str(d.get("div", "")) == _air_tab:
			active_rows = d.get("rows", [])
			break
	for row in active_rows:
		var hx := str(row.get("hex", ""))
		var ids: Array = row.get("units", [])
		var ammo_only := bool(row.get("ammoOnly", false))
		if hx == "" or (ids.is_empty() and not ammo_only):
			continue
		var row_head := HBoxContainer.new()
		row_head.add_theme_constant_override("separation", 4)
		air_list.add_child(row_head)
		var head := Label.new()
		head.text = "%s %s · %s" % [str(row.get("kind", "DZ")), hx,
			"仅弹药" if ammo_only else "%d 个" % ids.size()]
		if bool(row.get("anyZone", false)):
			var zone := str(row.get("zone", ""))
			head.text += " · %s（可换盟军 DZ/LZ）" % zone if zone != "" else " · 可换盟军 DZ/LZ"
		head.add_theme_font_size_override("font_size", 8)
		head.add_theme_color_override("font_color", Color(0.95, 0.80, 0.45))
		row_head.add_child(head)
		# 2.1g：滑翔 LZ/DZ 上可以把这枚滑翔点换成一点弹药，不再落一架滑翔机。
		# 剧本明写「不用弹药空投」时（5.5/5.6）不给这个口子；没有弹药池的编成
		# （波兰旅：没炮兵、没标记）也不给。5.9/5.10/5.11 历史方案在 T4+ 只留
		# 弹药窗口时，U 也用同一条按钮，不再要求名册里还有算子。
		var has_ammo_points := state.airdrop_available_points("airDrop") > 0 \
			or state.airdrop_available_points("glider") > 0
		if str(row.get("kind", "")) == "LZ/DZ" \
				and has_ammo_points \
				and _air_row_has_ammo_pool(row) \
				and (state.profile == null
					or not state.profile.has_method("airdrop_ammo_allowed")
					or state.profile.airdrop_ammo_allowed()):
			var ammo := Button.new()
			ammo.text = "＋弹药"
			ammo.focus_mode = Control.FOCUS_NONE
			ammo.custom_minimum_size = Vector2(44, 16)
			ammo.add_theme_font_size_override("font_size", 8)
			ammo.add_theme_color_override("font_color", Color(0.96, 0.88, 0.62))
			ammo.add_theme_stylebox_override("normal", _style(
				Color(0.22, 0.17, 0.09, 1.0), Color(0.55, 0.42, 0.20, 1.0), 4))
			ammo.add_theme_stylebox_override("hover", _style(
				Color(0.28, 0.22, 0.11, 1.0), Color(0.85, 0.66, 0.28, 1.0), 4))
			var mid := str(row.get("marker", ""))
			ammo.pressed.connect(func(): _drop_ammo_point(mid))
			row_head.add_child(ammo)
		if ids.is_empty():
			continue
		var hs := ScrollContainer.new()
		hs.custom_minimum_size = Vector2(0, 55)
		hs.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		hs.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
		air_list.add_child(hs)
		var hb := HBoxContainer.new()
		hb.add_theme_constant_override("separation", 3)
		hs.add_child(hb)
		for uid in ids:
			hb.add_child(_air_counter(str(uid), str(uid) == str(state.drop_selected)))


func _build_air_tabs(divs: Array) -> void:
	for c in air_tabs.get_children():
		air_tabs.remove_child(c)
		c.queue_free()
	for d in divs:
		var tb := Button.new()
		tb.text = str(d.get("label", ""))
		tb.focus_mode = Control.FOCUS_NONE
		tb.add_theme_font_size_override("font_size", 10 if d.has("units") else 8)
		tb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var active := str(d.get("div", "")) == _air_tab
		tb.add_theme_stylebox_override("normal", _style(
			Color(0.22, 0.17, 0.09, 1.0) if active else Color(0.11, 0.10, 0.08, 1.0),
			Color(0.85, 0.66, 0.28, 1.0) if active else Color(0.26, 0.22, 0.14, 1.0), 4))
		tb.add_theme_stylebox_override("hover", _style(
			Color(0.26, 0.20, 0.10, 1.0), Color(0.65, 0.50, 0.24, 1.0), 4))
		tb.add_theme_color_override("font_color",
			Color(1.0, 0.90, 0.62) if active else Color(0.80, 0.76, 0.66))
		var div_key := str(d.get("div", ""))
		tb.pressed.connect(func():
			if div_key != _air_tab and _planned_air_controller() != null:
				state.drop_selected = ""
			_air_tab = div_key
			_air_sig = ""
			_refresh())
		air_tabs.add_child(tb)


func _planned_air_controller():
	if state != null and state.profile != null and state.profile.has_method("air_planner"):
		return state.profile.air_planner(state)
	return null


func _refresh_work_rule_menu() -> void:
	var actions: Array = []
	if state == null or state.profile == null:
		_work_rule_actions = []
		if rule_popup != null and rule_popup.visible:
			rule_popup.hide()
		return
	if not state.game_over and not state.setup_active and not _ai_running \
			and selected_unit != "":
		actions = _rule_actions_for(selected_unit)
	if actions == _work_rule_actions:
		return
	_work_rule_actions = actions
	# 菜单只在右键/长按时现开；选中单位后动作变了就把旧菜单收起，避免点到过期项。
	if rule_popup != null and rule_popup.visible:
		rule_popup.hide()


func _rule_actions_for(uid: String) -> Array:
	var actions: Array = []
	if state == null or state.profile == null or uid == "":
		return actions
	# SCS 1.15 的工兵作业是通规动作，不再在操作面板放第二套按钮；
	# 盘面右键 / 长按菜单是它唯一的入口。
	if uid == selected_unit:
		actions = _core_rule_actions()
	if state.profile.has_method("unit_rule_actions"):
		actions.append_array(state.profile.unit_rule_actions(
			state, uid, barrage_target, barrage_picked))
	if state.profile.has_method("filter_rule_actions"):
		actions = state.profile.filter_rule_actions(state, uid, actions, selected_units)
	return actions


## 通规 1.15：造渡口、架桥、撤本方渡口。作品层有专属工兵动作时再追加。
func _core_rule_actions() -> Array:
	var out: Array = []
	if state == null or selected_unit == "" or state.phase != GameState.Phase.MOVEMENT:
		return out
	if state.unit_side(selected_unit) != state.active_side:
		return out
	if not _engineer_ready(selected_unit):
		return out
	if state.is_bridge_engineer(selected_unit) and not state.is_bridging_unit(selected_unit):
		out.append({"id": "engineerFerry", "engineerKind": "ferry",
			"label": "造渡口"})
	if state.is_bridging_unit(selected_unit):
		out.append({"id": "engineerBridge", "engineerKind": "bridge",
			"label": "架桥"})
	var here := str(state.unit_state.get(selected_unit, {}).get("hex", ""))
	if here != "" and state.is_bridge_engineer(selected_unit) and _own_ferry_at(here):
		out.append({"id": "engineerDown", "engineerKind": "ferry_down",
			"label": "撤本方渡口"})
	return out


## 1.15：作业前该单位本阶段还没动、不在 DG、没有已花 MP。
func _engineer_ready(uid: String) -> bool:
	var st: Dictionary = state.unit_state.get(uid, {})
	if st.is_empty() or bool(st.get("dg", false)) or bool(st.get("moved", false)):
		return false
	return float(st.get("mp_spent", 0.0)) <= 0.01


func _own_ferry_at(hx: String) -> bool:
	for w in state.engineer_works:
		if str(w.get("kind", "")) != "ferry" \
				or str(w.get("side", "")) != state.active_side:
			continue
		for sp in (w.get("spans", []) as Array):
			for x in (sp as Array):
				if str(x) == hx:
					return true
	return false


func _open_rule_popup(at: Vector2) -> void:
	if rule_popup == null or _work_rule_actions.is_empty():
		return
	rule_popup.clear()
	for index in _work_rule_actions.size():
		rule_popup.add_item(str(_work_rule_actions[index].get("label", "")), index)
	rule_popup.min_size = Vector2i(156, 0)
	rule_popup.reset_size()
	var sz := rule_popup.size
	var x := clampf(at.x, 8.0, maxf(8.0, size.x - float(sz.x) - 8.0))
	var y := clampf(at.y + 6.0, 8.0, maxf(8.0, size.y - float(sz.y) - 8.0))
	rule_popup.position = Vector2i(int(x), int(y))
	rule_popup.popup()


func _on_rule_action(id: int) -> void:
	if id < 0 or id >= _work_rule_actions.size():
		return
	var action: Dictionary = _work_rule_actions[id]
	if action.has("engineerKind"):
		_start_engineer(str(action["engineerKind"]), str(action.get("uid", "")))
		return
	if str(action.get("id", "")) == "redeployStanding":
		_standing_pick_uid = str(action.get("uid", ""))
		_standing_pick_hexes = state.profile.fire_support.redeploy_hexes(_standing_pick_uid)
		if _standing_pick_hexes.is_empty():
			_standing_pick_uid = ""
			_toast("该炮当前没有可放置的格")
		else:
			_toast("点盘面高亮格，把持续炮击标记放到该格")
		_refresh()
		return
	if _is_net():
		var payload := {"uid": str(action.get("uid", "")), "op": str(action.get("id", ""))}
		if action.has("item"):
			payload["item"] = str(action["item"])
		if action.has("upgrade"):
			payload["upgrade"] = str(action["upgrade"])
		if not _net_submit("rule_action", payload):
			return
		if action.get("focusCarrier", false):
			selected_unit = action["uid"]
			selected_units = _movement_bundle(selected_unit)
			selected_unit = _movement_lead(selected_unit)
			_update_action_context()
		_refresh()
		return
	if not state.profile.apply_rule_action(state, action):
		_toast("该专规行动当前不可用")
	elif action.get("focusCarrier", false):
		selected_unit = action["uid"]
		selected_units = _movement_bundle(selected_unit)
		selected_unit = _movement_lead(selected_unit)
		_update_action_context()
	_refresh()


## 右键 / 触摸长按只做“选中之后的补充动作”，不改移动、战斗、炮击的主流程。
## 点到别的堆叠时先按普通选堆处理；正在走的一堆未结束就拒绝换选（SCS 3.0）。
func _on_hex_long_pressed(hx: String, at: Vector2) -> void:
	if state == null or state.game_over or _ai_running:
		return
	if _marching or choice_card.visible or bridge_window.visible or _eng_mode or _air_mode \
			or state.setup_active or state.dz_active or _pending_choice != {}:
		return
	var own := _own_ids(state.hex_units(hx))
	if own.is_empty():
		return
	if hx != selected_hex or selected_unit == "" or not own.has(selected_unit):
		if _select_would_abandon_move(hx):
			_note("先结束当前移动", "SCS 3.0：在下一个单位或堆叠移动之前，必须完成当前单位或堆叠的移动。")
			return
		_select_hex(hx, true)
	if selected_unit == "":
		return
	# _select_hex 已经刷新过动作表；这里再取一次，防止同一次事件里状态还没刷新。
	_refresh_work_rule_menu()
	_open_rule_popup(at)



## PVE：防空由 AI 操作时，AI 按“把点数堆到已有防空最多的一格”作答。
func _queue_ai_aa_answer() -> void:
	if _ai_aa_queued:
		return
	_ai_aa_queued = true
	call_deferred("_answer_ai_aa")


func _answer_ai_aa() -> void:
	_ai_aa_queued = false
	# 联机 PVE 的 AI 方防空由裁判代答，本机不代打。
	if state == null or not _is_pve() or _is_net():
		return
	var planner = _planned_air_controller()
	if planner == null:
		return
	var pending: Dictionary = planner.controls().get("pending", {})
	if str(pending.get("type", "")) == "aaGuns":
		planner.commit_aa_guns(str(pending.get("hex", "")),
			pending.get("options", []).duplicate())
		_refresh()
		return
	if str(pending.get("type", "")) != "aa":
		return
	var side := str(pending.get("side", ""))
	if side != ai_side:
		return
	var options: Array = pending.get("options", [])
	var points: Dictionary = pending.get("points", {})
	var pick := ""
	var best := -1
	for hx in options:
		var p := int(points.get(hx, 0))
		if p > best:
			best = p
			pick = str(hx)
	var res: Dictionary = planner.confirm_choice(pick)
	if not bool(res.get("ok", false)) and pick != "":
		res = planner.confirm_choice("")
	_refresh()


func _aa_points_line(pending: Dictionary) -> String:
	if str(pending.get("type", "")) != "aa":
		return ""
	var points: Dictionary = pending.get("points", {})
	var rating := int(pending.get("rating", 0))
	var parts: Array = []
	for hx in pending.get("options", []):
		var current := int(points.get(hx, 0))
		if rating > 0:
			parts.append("%s 现有 %d/4，选炮最多再加 %d" % [hx, current, rating])
		else:
			parts.append("%s 现有 %d/4 点" % [hx, current])
	if parts.is_empty():
		return ""
	return "防空点数可相加，每格有效上限 4；超过 4 的部分无效。" + "；".join(parts)


## 防守方的独立窗口：先高亮可被防空的格，点格后再列出能打到该格的防空炮。
## 选炮用算子图面，选中一门就在盘面给该炮描圈；4 点以上只浪费点数，不禁止选。
func _refresh_air_aa_window(pending: Dictionary) -> void:
	# PVE 的 AI 等待循环会周期性刷新；同一份待选不能每帧重建炮卡，
	# 否则按下与抬起之间控件被换掉，玩家怎么点都不会触发 pressed。
	var sig := JSON.stringify(pending)
	if sig == _aa_sig and air_aa_window.visible:
		_aa_update_fire(pending)
		_sync_aa_highlight()
		return
	_aa_sig = sig
	if air_aa_window.visible:
		air_aa_window.move_to_front()
	var side := str(pending.get("side", ""))
	air_aa_title.text = "%s 防空 · 第 %d 回合" % [state.side_name(side), state.turn]
	for c in air_aa_guns.get_children():
		air_aa_guns.remove_child(c)
		c.queue_free()
	_aa_buttons.clear()
	_aa_sel.clear()
	_aa_sel_uid = ""
	_aa_sel_hex = ""
	var kind := str(pending.get("type", ""))
	air_aa_fire.visible = kind == "aaGuns"
	air_aa_pass.text = "放弃本格" if kind == "aaGuns" else "放弃防空"
	air_aa_scroll.visible = kind == "aaGuns"
	# 防空窗只留标题、算子卡和两个按钮；点数/格号说明不再写进窗口。
	air_aa_text.text = ""
	air_aa_text.visible = false
	if kind == "aa":
		air_aa_window.size = Vector2(280, 70)
	else:
		var hx := str(pending.get("hex", ""))
		_aa_sel_hex = hx
		for uid in pending.get("options", []):
			var info: Dictionary = pending.get("guns", {}).get(uid, {})
			var rating := int(info.get("rating", 0))
			var tile := _aa_gun_tile(str(uid), rating, _aa_sel.has(str(uid)))
			air_aa_guns.add_child(tile)
			_aa_buttons[str(uid)] = tile
		var rows := ceili(pending.get("options", []).size() / 4.0)
		air_aa_window.size = Vector2(300, minf(260.0, 176.0 + maxf(0.0, rows - 1.0) * 81.0))
	_aa_place_window(pending, kind)
	_aa_update_fire(pending)
	_sync_aa_highlight()


## 防空窗固定贴左上，不再随待选格在左右两角来回跳。
func _aa_place_window(_pending: Dictionary, _kind: String) -> void:
	air_aa_window.position = Vector2(10, 52)


## 防空炮卡：和炮兵窗口一样用算子图面，不用“2 点”文字按钮。
## 用真正的 Button 承载整张卡，避免 ScrollContainer 先把按下事件吃掉。
func _aa_gun_tile(uid: String, rating: int, selected: bool) -> Button:
	var card := Button.new()
	card.custom_minimum_size = Vector2(64, 78)
	card.tooltip_text = state.unit_name(uid) + "（%d 点）" % rating
	card.mouse_filter = Control.MOUSE_FILTER_STOP
	card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	card.focus_mode = Control.FOCUS_NONE
	card.clip_contents = true
	card.add_theme_stylebox_override("normal", _aa_tile_style(selected))
	card.add_theme_stylebox_override("hover", _aa_tile_style(selected, true))
	card.add_theme_stylebox_override("pressed", _aa_tile_style(selected))
	card.add_theme_stylebox_override("focus", _aa_tile_style(selected))
	card.pressed.connect(func(): _aa_toggle_gun(uid))
	var box := VBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	box.offset_left = 2
	box.offset_top = 2
	box.offset_right = -2
	box.offset_bottom = -2
	box.add_theme_constant_override("separation", 1)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(box)
	var pic := TextureRect.new()
	pic.custom_minimum_size = Vector2(0, 56)
	pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	pic.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var tex := _counter_texture(uid)
	if tex != null:
		pic.texture = tex
	box.add_child(pic)
	var pts := Label.new()
	pts.text = "%d 点" % rating
	pts.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	pts.add_theme_font_size_override("font_size", 8)
	pts.add_theme_color_override("font_color", Color(0.98, 0.82, 0.55))
	pts.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(pts)
	return card


func _aa_tile_style(selected: bool, hover := false) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = Color(0.20, 0.15, 0.10, 0.98) if selected else Color(0.055, 0.067, 0.078, 0.96)
	if hover and not selected:
		s.bg_color = Color(0.10, 0.11, 0.13, 0.98)
	var w := 2 if selected else 1
	s.border_width_left = w
	s.border_width_right = w
	s.border_width_top = w
	s.border_width_bottom = w
	s.border_color = Color(0.98, 0.76, 0.34) if selected else Color(0.24, 0.25, 0.24, 1.0)
	s.corner_radius_top_left = 4
	s.corner_radius_top_right = 4
	s.corner_radius_bottom_left = 4
	s.corner_radius_bottom_right = 4
	s.content_margin_left = 2
	s.content_margin_right = 2
	s.content_margin_top = 2
	s.content_margin_bottom = 2
	return s


func _aa_pending_controls() -> Dictionary:
	var ctl = _planned_air_controller()
	if ctl == null:
		return {}
	return ctl.controls().get("pending", {})


## 防空选炮时，点盘面上的炮所在格等同于点它的炮卡。
## 同格多门炮时先选第一门，其余仍在窗口里逐门点。
func _on_aa_gun_hex(hx: String) -> bool:
	if not _air_aa_hold or state == null:
		return false
	var pending: Dictionary = _aa_pending_controls()
	if str(pending.get("type", "")) != "aaGuns":
		return false
	var options: Array = pending.get("options", [])
	var hits: Array = state.hex_units(hx).filter(
		func(uid): return options.has(str(uid)))
	if hits.is_empty():
		return false
	if hits.size() == 1:
		_aa_toggle_gun(str(hits[0]))
		return true
	var chosen: Array = hits.filter(func(uid): return _aa_sel.has(str(uid)))
	if chosen.size() == 1:
		_aa_toggle_gun(str(chosen[0]))
		return true
	_aa_toggle_gun(str(hits[0]))
	if hits.size() > 1:
		_toast("同格还有 %d 门防空炮，可在窗口里逐门选择" % (hits.size() - 1))
	return true


## 炮卡在 ScrollContainer 里时，个别平台会把按下事件先交给窗口/滚动容器；
## 这里按事件坐标反查是哪张炮卡，保证“点图面就选中”，不依赖子控件先拿到事件。
func _aa_toggle_gun(uid: String) -> void:
	# 联机与本地一致：先在本席勾选多门炮并高亮盘面，点“开火”时整批交给裁判。
	if _aa_sel.has(uid):
		_aa_sel.erase(uid)
		if _aa_sel_uid == uid:
			_aa_sel_uid = str(_aa_sel[-1]) if not _aa_sel.is_empty() else ""
	else:
		_aa_sel.append(uid)
		_aa_sel_uid = uid
	for id in _aa_buttons:
		var card: Button = _aa_buttons[id]
		var on := _aa_sel.has(str(id))
		card.add_theme_stylebox_override("normal", _aa_tile_style(on))
		card.add_theme_stylebox_override("hover", _aa_tile_style(on, true))
		card.add_theme_stylebox_override("pressed", _aa_tile_style(on))
		card.add_theme_stylebox_override("focus", _aa_tile_style(on))
	_aa_update_fire(_aa_pending_controls())
	_sync_aa_highlight()


## 4 点上限不是“禁止选”：总点数超过 4 时只把有效值封在 4，确认键始终可点。
func _aa_update_fire(pending: Dictionary) -> void:
	var mandatory := int(pending.get("mandatory", 0))
	var base_value = pending.get("points", mandatory)
	var total := int(base_value) if typeof(base_value) == TYPE_INT or typeof(base_value) == TYPE_FLOAT else mandatory
	var guns: Dictionary = pending.get("guns", {})
	for uid in _aa_sel:
		total += int(guns.get(uid, {}).get("rating", 0))
	if air_aa_fire != null:
		air_aa_fire.disabled = false
		var effective := mini(4, total)
		air_aa_fire.text = "开火（有效 %d/4，已选 %d 点）" % [effective, total] \
			if total > 4 else "开火（%d/4）" % total


func _sync_aa_highlight() -> void:
	if board == null:
		return
	if not _air_aa_hold or _aa_sel.is_empty():
		board.selected_unit = ""
		board.selected_hex = ""
		board.selected_units = []
	else:
		board.selected_unit = _aa_sel_uid
		board.selected_hex = str(state.unit_state[_aa_sel_uid]["hex"])
		board.selected_units = _aa_sel.duplicate()
	board.queue_redraw()


func _refresh_air_planning(mod) -> void:
	var info: Dictionary = mod.controls()
	var pending: Dictionary = info["pending"]
	var scatter_pending: bool = pending.get("type", "") == "scatter"
	var planned: Dictionary = info["planned"]
	var selected: String = state.drop_selected
	var choices: Dictionary = mod.airdrop_choices(selected) if selected != "" else {}
	var current := _air_plan_choice() if selected == _air_selected else ""
	air_plan_mode.clear()
	for mode in choices:
		var index := air_plan_mode.item_count
		air_plan_mode.add_item(str(choices[mode]))
		air_plan_mode.set_item_metadata(index, mode)
		if str(mode) == current:
			air_plan_mode.select(index)
	if not choices.is_empty() and air_plan_mode.selected < 0:
		air_plan_mode.select(0)
	air_plan_mode.visible = choices.size() > 1 and not scatter_pending
	air_title.text = "%s %s · 第 %d 回合" % [
		state.side_name(state.active_side), str(info.get("title", "空中入场")), state.turn]
	var compact := state.phase == GameState.Phase.PRE_BARRAGE
	air_plan_actions.visible = info["planning"] or scatter_pending
	air_plan_resolve.visible = info["planning"] and not scatter_pending
	air_plan_resolve.text = str(info.get("resolveLabel", "结算入场"))
	air_plan_resolve.disabled = planned.is_empty()
	air_plan_history.visible = info["historical"] and not scatter_pending
	air_plan_review.visible = info["planning"] and not planned.is_empty() and not scatter_pending
	if not air_plan_review.visible:
		air_plan_review.button_pressed = false
	air_plan_review.text = "返回待命" if air_plan_review.button_pressed else "已安排 %d" % planned.size()
	# 防空走独立的防守方窗口；这里只剩散射/地形损失这类本方待选。
	air_plan_pass.visible = pending.get("type", "") == "scatter"
	var scatter_options: Array = pending.get("options", []) if pending.get("type", "") == "scatter" else []
	if pending.has("landing_options"):
		scatter_options = pending["landing_options"]
	var scatter_forced: bool = pending.get("type", "") == "scatter" and scatter_options.is_empty()
	air_plan_focus.visible = scatter_pending and not scatter_options.is_empty()
	_air_scatter_focus = _air_scatter_center_hex(scatter_options) if air_plan_focus.visible else ""
	air_plan_pass.text = "返航" if scatter_forced else "中止入场"
	var points: String = mod.airdrop_points_text()
	var message := str(pending.get("title", ""))
	if message == "":
		message = str(info.get("chooseLabel", "选择算子、入场方式和地图落点")) if info["planning"] else "结算完毕"
	var has_pending_choices := false
	if pending.get("type", "") == "scatter":
		has_pending_choices = not scatter_forced
	elif not pending.is_empty():
		has_pending_choices = not (pending.get("options", []) as Array).is_empty()
	if has_pending_choices:
		# 待选格已经在盘面上高亮；窗口只给“点盘面”，不再列格号按钮。
		message += "\n点盘面蓝色高亮格选择。"
		if pending.get("type", "") == "scatter":
			message += "\n可用“定位落点”查看候选区中央。"
	# 空袭窗口只写进攻方安排和本方待选；防空属于防守方，不在这里出现。
	var air_head := "空袭" if str(info.get("title", "")) == "空中弹幕" else "空降"
	var summary := "%s\n%s" % [air_head, points]
	if scatter_pending and points != "":
		# 紧凑窗：点数并到首行，正文与右侧算子图高度对齐。
		summary = "%s · %s" % [air_head, points]
	if pending.is_empty() and info["planning"]:
		var choose := str(info.get("chooseLabel", ""))
		if choose != "":
			summary += "\n" + choose
	air_points_label.text = summary
	air_points_label.add_theme_color_override("font_color", Color(0.90, 0.80, 0.58))
	var pending_text := ""
	if not pending.is_empty():
		var scatter_label := "散射"
		if state.profile != null and state.profile.has_method("scatter_label"):
			scatter_label = str(state.profile.scatter_label())
		var pending_head := scatter_label if pending.get("type") == "scatter" else (
			"地形损失" if pending.get("type") == "terrainLoss" else "待选")
		pending_text = ("%s\n%s" if scatter_pending else "\n%s\n%s") % [pending_head, message]
		if scatter_forced:
			pending_text += "\n无法降落，必须返航。"
	air_pending_label.text = pending_text
	air_pending_label.visible = pending_text != ""
	air_pending_label.add_theme_color_override("font_color",
		Color(0.98, 0.34, 0.30) if scatter_forced else Color(0.72, 0.82, 1.0))
	var preview_uid := str(pending.get("uid", "")) if scatter_pending else ""
	var preview_tex: Texture2D = _counter_texture(preview_uid) if preview_uid != "" else null
	air_scatter_preview_frame.visible = preview_tex != null
	air_scatter_preview.texture = preview_tex
	# 有算子图时文字列不再吃满整行，算子紧贴文字右侧；没有图时恢复整行。
	air_text_col.size_flags_horizontal = (
		Control.SIZE_SHRINK_BEGIN if preview_tex != null else Control.SIZE_EXPAND_FILL)
	_refresh_planned_air_list(mod, info, points, compact)
	# 高度以当前页计。散射和地形损失点盘面，不按地图上的备选格数留空。
	var scroll := air_list.get_parent() as ScrollContainer
	var limit := clampf(size.y - air_window.position.y - 32, 210, 376)
	var height := 0.0
	if pending.get("type") == "terrainLoss":
		height = 112.0 + 28.0 * pending["units"].size()
	elif pending.get("type") == "scatter":
		height = 136.0
	elif info["planning"] and not compact:
		if air_plan_review.button_pressed:
			height = 96.0 + 28.0 * planned.size()
		else:
			var rows := ceili(_air_cells.size() / 6.0)
			height = 120.0 + 49.0 * rows + (28.0 if air_plan_mode.visible else 0.0)
	# 8 列 × 2 行足以容纳 15 架飞机，其他控件按实际最小尺寸排布。
	if pending.get("type") == "scatter":
		scroll.custom_minimum_size.y = 0.0
	elif compact and info["planning"]:
		scroll.custom_minimum_size.y = 2 * 36 + 3
	else:
		scroll.custom_minimum_size.y = 0
	var win_w := 265.0 if pending.get("type") == "scatter" else 340.0
	air_window.size = Vector2(win_w, minf(height, limit))


func _focus_air_option(hx: String) -> void:
	if board == null or hx == "":
		return
	board.focus_hex(hx)
	board.queue_redraw()


## 飘散候选格的“中央落点”：按候选格的地图坐标取重心，再选离重心最近的格。
## 这样只留一个定位按钮时，视角落在候选区中间，而不是第一枚。
func _air_scatter_center_hex(opts: Array) -> String:
	if opts.is_empty() or state == null:
		return ""
	var sum := Vector2.ZERO
	var n := 0
	for raw in opts:
		var hx := str(raw)
		if not state.hexes.has(hx):
			continue
		var h: Dictionary = state.hexes[hx]
		sum += Vector2(float(h.get("cx", 0.0)), float(h.get("cy", 0.0)))
		n += 1
	if n == 0:
		return str(opts[opts.size() / 2])
	var center := sum / float(n)
	var best := ""
	var best_d := INF
	for raw in opts:
		var hx := str(raw)
		if not state.hexes.has(hx):
			continue
		var h: Dictionary = state.hexes[hx]
		var d := center.distance_squared_to(Vector2(float(h.get("cx", 0.0)), float(h.get("cy", 0.0))))
		if d < best_d:
			best_d = d
			best = hx
	return best if best != "" else str(opts[opts.size() / 2])


func _refresh_planned_air_list(mod, info: Dictionary, points: String, compact: bool) -> void:
	var selected: String = state.drop_selected
	var planned: Dictionary = info["planned"]
	var pending: Dictionary = info["pending"]
	var sig := str([state.turn, state.active_side, state.phase, info, points,
		state.air_done.size(), air_plan_review.button_pressed])
	if sig == _air_sig and (selected.is_empty() or _air_cells.has(selected)):
		if selected != _air_selected:
			if _air_cells.has(_air_selected):
				_style_air_counter(_air_cells[_air_selected], false)
			if _air_cells.has(selected):
				_style_air_counter(_air_cells[selected], true)
			_air_selected = selected
		return
	_air_sig = sig
	_air_cells.clear()
	_air_selected = selected
	var pages: Array = []
	var available: Array = []
	if info["planning"] and not air_plan_review.button_pressed:
		for row in mod.airdrop_rows():
			var units: Array = row["units"].filter(func(uid): return not planned.has(uid))
			if units.is_empty():
				continue
			if compact:
				available.append_array(units)
				continue
			var key := str(row["div"])
			pages.append({"div": key, "label": "%s · %d" % [row["label"], units.size()], "units": units})
			if selected in units:
				_air_tab = key
	if not pages.is_empty():
		if not pages.any(func(page): return page.div == _air_tab):
			_air_tab = pages[0].div
		for page in pages:
			if page.div == _air_tab:
				available = page.units
				break
	air_tabs.visible = not pages.is_empty() and pending.get("type", "") != "scatter"
	_build_air_tabs(pages)
	var list_page := str([state.turn, state.active_side, state.phase, pending.get("type", ""),
		air_plan_review.button_pressed, _air_tab])
	if list_page != _air_list_page:
		(air_list.get_parent() as ScrollContainer).scroll_vertical = 0
		_air_list_page = list_page
	for child in air_list.get_children():
		air_list.remove_child(child)
		child.queue_free()
	if pending.get("type") == "terrainLoss":
		for uid in pending["units"]:
			var loss := Button.new()
			_choice_button(loss, false)
			loss.custom_minimum_size.y = 24
			loss.add_theme_font_size_override("font_size", 11)
			loss.text = state.unit_name(uid)
			loss.pressed.connect(func():
				if _net_fj():
					_net_submit("air_choice", {"choice": uid})
				else:
					mod.confirm_choice(uid)
				_refresh())
			air_list.add_child(loss)
		return
	if pending.get("type") == "scatter":
		# 候选格只在盘面高亮；窗口只留一个“定位落点”按钮，见 air_plan_focus。
		return
	if not pending.is_empty():
		# 目标格/散射格只从盘面点；窗口不再生成带格号的按钮。
		return
	if not info["planning"]:
		return
	if air_plan_review.button_pressed:
		for uid in planned:
			var cancel := Button.new()
			_choice_button(cancel, false)
			cancel.custom_minimum_size.y = 24
			var marker: String = mod.reserve_image(uid)
			var label: String = state.unit_name(uid) if marker == "" else uid
			cancel.text = "撤销 %s" % label
			cancel.add_theme_font_size_override("font_size", 11)
			cancel.pressed.connect(func():
				if _net_fj():
					_net_submit("air_plan_cancel", {"uid": uid})
				else:
					mod.cancel_order(uid)
				_refresh())
			air_list.add_child(cancel)
		return
	if available.is_empty():
		return
	var grid := GridContainer.new()
	grid.columns = 8 if compact else 6
	grid.add_theme_constant_override("h_separation", 3)
	grid.add_theme_constant_override("v_separation", 3)
	air_list.add_child(grid)
	for uid in available:
		grid.add_child(_air_counter(uid, uid == selected, 36 if compact else 46))


func _air_plan_choice() -> String:
	var index := air_plan_mode.selected
	return str(air_plan_mode.get_item_metadata(index)) if index >= 0 else ""


## 3.3：德军增援分组决策窗。左侧一行一组：入场 / 顺一区 / 逆一区。
func _build_bridge_window() -> void:
	bridge_window = PanelContainer.new()
	bridge_window.position = Vector2(10, 52)
	bridge_window.size = Vector2(196, 156)
	bridge_window.add_theme_stylebox_override("panel", _style(
		Color(0.086, 0.070, 0.055, 0.97), Color(0.44, 0.28, 0.18, 1.0), 8))
	bridge_window.visible = false
	add_child(bridge_window)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 7)
	margin.add_theme_constant_override("margin_right", 7)
	margin.add_theme_constant_override("margin_top", 5)
	margin.add_theme_constant_override("margin_bottom", 5)
	bridge_window.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	margin.add_child(box)
	bridge_title = Label.new()
	bridge_title.text = "3.2 爆破判定"
	bridge_title.add_theme_font_size_override("font_size", 10)
	bridge_title.add_theme_color_override("font_color", Color(0.95, 0.84, 0.58))
	box.add_child(bridge_title)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	box.add_child(row)
	bridge_tex = TextureRect.new()
	bridge_tex.custom_minimum_size = Vector2(58, 58)
	bridge_tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bridge_tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	bridge_tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(bridge_tex)
	bridge_counter_label = Label.new()
	bridge_counter_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	bridge_counter_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bridge_counter_label.add_theme_font_size_override("font_size", 8)
	bridge_counter_label.add_theme_color_override("font_color", Color(0.88, 0.84, 0.74))
	row.add_child(bridge_counter_label)
	bridge_hint = Label.new()
	bridge_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	bridge_hint.add_theme_font_size_override("font_size", 8)
	bridge_hint.add_theme_color_override("font_color", Color(0.70, 0.66, 0.58))
	box.add_child(bridge_hint)
	var foot := HBoxContainer.new()
	foot.add_theme_constant_override("separation", 4)
	box.add_child(foot)
	bridge_blow_button = Button.new()
	bridge_blow_button.text = "爆破"
	bridge_blow_button.focus_mode = Control.FOCUS_NONE
	bridge_blow_button.add_theme_font_size_override("font_size", 9)
	bridge_blow_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bridge_blow_button.pressed.connect(func(): _on_bridge_decision(true))
	foot.add_child(bridge_blow_button)
	bridge_hold_button = Button.new()
	bridge_hold_button.text = "不爆破"
	bridge_hold_button.focus_mode = Control.FOCUS_NONE
	bridge_hold_button.add_theme_font_size_override("font_size", 9)
	bridge_hold_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bridge_hold_button.pressed.connect(func(): _on_bridge_decision(false))
	foot.add_child(bridge_hold_button)


## 一次爆桥决定：结算后队列里若还有别的桥，窗口自动切到下一座。
func _on_bridge_decision(blow: bool) -> void:
	if state == null:
		return
	if _is_net():
		if _net_decision_kind != "bridge" or not bool(_net_decision_data.get("mine", false)):
			return
		_net_answer({"blow": blow})
		return
	var b: Dictionary = state.bridge_pending()
	if b.is_empty():
		bridge_window.visible = false
		return
	var r: Dictionary = state.resolve_bridge_decision(str(b["id"]), blow)
	if not bool(r.get("ok", false)):
		_refresh()
		return
	var res: Dictionary = r.get("bridge", {})
	if bool(r.get("destroyed", false)):
		_toast("桥毁：%s" % str(res.get("name", "")))
	elif str(r.get("decision", "")) == "blow":
		_toast("掷 %d，桥存留：%s" % [int(r.get("roll", 0)), str(res.get("name", ""))])
	else:
		_toast("不爆破：%s" % str(res.get("name", "")))
	_refresh()


## PVE 里德军由 AI 指挥时，爆桥这种即时决断不该弹窗等人：AI 一律炸桥，
## 断掉盟军的路。玩家指挥德军（PVE 选德军或 P2P）时窗口留给玩家点。
func _maybe_ai_bridge() -> void:
	# 联机 PVE 的 AI 方爆桥由裁判代答（Flow.K_BRIDGE），本机不代打。
	if state == null or not _is_pve() or _is_net():
		return
	# 3.2：爆桥决定方由作品回答（INS 是德军）；玩家指挥该方时窗口留给他。
	var blast_side := str(state.profile.bridge_blast_side()) if state.profile != null else ""
	if blast_side == "" or _viewer_side() == blast_side:
		return
	while not state.bridge_queue.is_empty():
		var b: Dictionary = state.bridge_pending()
		if b.is_empty():
			break
		var r: Dictionary = state.resolve_bridge_decision(str(b["id"]), true)
		if not bool(r.get("ok", false)):
			break
		var nm := str((r.get("bridge", {}) as Dictionary).get("name", ""))
		if bool(r.get("destroyed", false)):
			_toast("德军炸桥：%s" % nm)
		else:
			_toast("德军爆破 %s，掷 %d，桥存留" % [nm, int(r.get("roll", 0))])


func _fill_bridge_window() -> void:
	if state == null:
		return
	var b: Dictionary = state.bridge_pending()
	if b.is_empty() and _net_decision_kind == "bridge" \
			and bool(_net_decision_data.get("mine", false)):
		var o: Dictionary = _net_decision_data.get("options", {})
		if not o.is_empty():
			b = {"id": str(o.get("id", "")), "name": str(o.get("name", "")),
				"hex": str(o.get("hex", "")), "roll": o.get("roll", [4, 6])}
	if b.is_empty():
		bridge_window.visible = false
		return
	bridge_window.visible = true
	var blast_side := str(state.profile.bridge_blast_side()) if state.profile != null \
		and state.profile.has_method("bridge_blast_side") else ""
	bridge_title.text = "3.2 爆破判定" if blast_side == "" \
		else "%s · 3.2 爆破判定" % state.side_name(blast_side)
	var img := str(b.get("image", ""))
	if img != "":
		bridge_tex.texture = _load_texture("res://assets/markers/ins/" + img)
	else:
		bridge_tex.texture = null
	var rng_arr: Array = b.get("roll", [4, 6])
	if rng_arr.is_empty():
		rng_arr = [4, 6]
	bridge_counter_label.text = "%s\n%s · 骰 %d-%d" % [
		str(b.get("name", "")), str(b.get("hex", "")), int(rng_arr[0]), int(rng_arr[-1])]
	var n := state.bridge_pending_count()
	if n <= 0:
		n = 1
	bridge_hint.text = "盟军进入桥端" if n <= 1 else "盟军进入桥端（还有 %d 处）" % n


func _build_reinf_window() -> void:
	reinf_window = PanelContainer.new()
	reinf_window.position = Vector2(10, 52)
	reinf_window.size = Vector2(272, 240)
	reinf_window.add_theme_stylebox_override("panel", _style(
		Color(0.078, 0.076, 0.070, 0.97), Color(0.34, 0.33, 0.30, 1.0), 8))
	reinf_window.visible = false
	add_child(reinf_window)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 7)
	margin.add_theme_constant_override("margin_right", 7)
	margin.add_theme_constant_override("margin_top", 5)
	margin.add_theme_constant_override("margin_bottom", 5)
	reinf_window.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	margin.add_child(box)
	var head := HBoxContainer.new()
	box.add_child(head)
	reinf_title = Label.new()
	reinf_title.text = "增援入场"
	reinf_title.add_theme_font_size_override("font_size", 10)
	reinf_title.add_theme_color_override("font_color", Color(0.86, 0.88, 0.92))
	head.add_child(reinf_title)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(spacer)
	var close := Button.new()
	close.text = "×"
	close.flat = true
	close.focus_mode = Control.FOCUS_NONE
	close.add_theme_font_size_override("font_size", 10)
	close.pressed.connect(func():
		_reinf_open = false
		_reinf_sig = ""
		_refresh())
	head.add_child(close)
	reinf_tabs = HBoxContainer.new()
	reinf_tabs.add_theme_constant_override("separation", 3)
	box.add_child(reinf_tabs)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	reinf_list = VBoxContainer.new()
	reinf_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	reinf_list.add_theme_constant_override("separation", 3)
	scroll.add_child(reinf_list)
	reinf_hint = Label.new()
	reinf_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	# 先给自动换行标签一个有效宽度：隐藏窗初次布局前宽度仍是 0，
	# 此时设长文案会被按逐字换行算出几百像素的最小高度，把增援窗撑大且不回落。
	reinf_hint.custom_minimum_size = Vector2(280, 0)
	reinf_hint.add_theme_font_size_override("font_size", 8)
	reinf_hint.add_theme_color_override("font_color", Color(0.74, 0.70, 0.60))
	box.add_child(reinf_hint)
	# 底部一行：左「自动入场」作用于当前入场区整页；右「确认」收尾。
	var foot := HBoxContainer.new()
	foot.add_theme_constant_override("separation", 4)
	box.add_child(foot)
	reinf_auto_button = _reinf_button("自动入场", Color(0.20, 0.36, 0.21))
	reinf_auto_button.tooltip_text = "把当前入场区的待入场编制一次铺开"
	reinf_auto_button.pressed.connect(_reinf_auto_enter)
	foot.add_child(reinf_auto_button)
	var confirm := Button.new()
	confirm.text = "确认"
	confirm.focus_mode = Control.FOCUS_NONE
	confirm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	confirm.add_theme_font_size_override("font_size", 9)
	confirm.add_theme_color_override("font_color", Color(0.94, 0.92, 0.86))
	confirm.add_theme_stylebox_override("normal", _style(
		Color(0.16, 0.30, 0.17, 1.0), Color(0.35, 0.60, 0.36, 1.0), 5))
	confirm.add_theme_stylebox_override("hover", _style(
		Color(0.20, 0.38, 0.21, 1.0), Color(0.45, 0.72, 0.45, 1.0), 5))
	confirm.pressed.connect(_reinf_confirm)
	foot.add_child(confirm)
	# 收起后的增援入口与「可用空降」同位：左侧顶栏下方，点一下把原窗放回来。
	reinf_open_button = Button.new()
	reinf_open_button.text = "增援单位"
	reinf_open_button.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	reinf_open_button.offset_left = 10
	reinf_open_button.offset_top = 44
	reinf_open_button.offset_right = 104
	reinf_open_button.offset_bottom = 78
	reinf_open_button.focus_mode = Control.FOCUS_NONE
	reinf_open_button.add_theme_font_size_override("font_size", 9)
	reinf_open_button.add_theme_color_override("font_color", Color(0.93, 0.89, 0.82))
	reinf_open_button.add_theme_stylebox_override("normal", _style(
		Color(0.141, 0.118, 0.090, 1.0), Color(0.267, 0.212, 0.133, 1.0), 7))
	reinf_open_button.add_theme_stylebox_override("hover", _style(
		Color(0.22, 0.17, 0.10, 1.0), Color(0.545, 0.416, 0.204, 1.0), 7))
	reinf_open_button.visible = false
	reinf_open_button.pressed.connect(func():
		_reinf_open = true
		_reinf_sig = ""
		_refresh())
	add_child(reinf_open_button)


## 1.11 补充兵：每枚 Repl 要么从死杯随机抽一枚返回（落点由玩家选），要么把场上
## 一枚减损单位翻回满编。窗口只列合法选项；抽死杯的落点在盘面点高亮格。
func _build_repl_window() -> void:
	repl_window = PanelContainer.new()
	repl_window.position = Vector2(10, 52)
	repl_window.size = Vector2(268, 0)
	repl_window.custom_minimum_size = Vector2(270, 0)
	repl_window.add_theme_stylebox_override("panel", _style(
		Color(0.070, 0.078, 0.086, 0.97), Color(0.30, 0.36, 0.42, 1.0), 8))
	repl_window.visible = false
	add_child(repl_window)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 6)
	repl_window.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	margin.add_child(box)
	var head := HBoxContainer.new()
	box.add_child(head)
	repl_title = Label.new()
	repl_title.add_theme_font_size_override("font_size", 10)
	repl_title.add_theme_color_override("font_color", Color(0.84, 0.90, 0.96))
	head.add_child(repl_title)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(spacer)
	var close := Button.new()
	close.text = "×"
	close.flat = true
	close.focus_mode = Control.FOCUS_NONE
	close.add_theme_font_size_override("font_size", 10)
	close.pressed.connect(func(): repl_window.visible = false)
	head.add_child(close)
	repl_points = Label.new()
	repl_points.add_theme_font_size_override("font_size", 10)
	repl_points.add_theme_color_override("font_color", Color(0.96, 0.90, 0.72))
	box.add_child(repl_points)
	repl_scroll = ScrollContainer.new()
	repl_scroll.custom_minimum_size = Vector2(252, 0)
	repl_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	repl_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(repl_scroll)
	repl_list = VBoxContainer.new()
	repl_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	repl_list.add_theme_constant_override("separation", 2)
	repl_scroll.add_child(repl_list)
	repl_hint = Label.new()
	repl_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	repl_hint.custom_minimum_size = Vector2(252, 0)
	repl_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	repl_hint.add_theme_font_size_override("font_size", 8)
	repl_hint.add_theme_color_override("font_color", Color(0.72, 0.76, 0.80))
	box.add_child(repl_hint)


## 只轮到人类这一方、且还有用得掉的补充兵才弹窗；AI 侧走 profile 的自动口径。
func _repl_active() -> bool:
	var p = state.profile if state != null else null
	return state != null and state.phase == GameState.Phase.REINFORCEMENT \
		and not state.setup_active and not state.dz_active \
		and p != null and p.has_method("replacement_left") \
		and _side_can_see(str(state.active_side))


func _repl_reset_ui() -> void:
	_repl_hexes = []
	_repl_undo.clear()
	_repl_drawn_sel.clear()


func _repl_clear_board_highlights() -> void:
	if board == null:
		_repl_board_hexes.clear()
		return
	for hx in _repl_board_hexes:
		board.highlights.erase(hx)
	_repl_board_hexes.clear()
	board.queue_redraw()


## 1.11：盘面高亮三类算子：本回合还能 flip 的减损单位、刚被点满还能再点撤销
## 的算子，以及刚从死杯放下、点一下还能回栏重放的算子。堆叠里只要有一枚在
## 表内，整堆就会带青柠外框。
func _repl_highlight() -> Dictionary:
	if not _repl_active():
		return {}
	var out: Dictionary = {}
	var p = state.profile
	var side := str(state.active_side)
	if p != null and p.has_method("replacement_choices"):
		var choices: Dictionary = p.replacement_choices(state, side)
		for rec in choices.get("reduced", []):
			var uid := str((rec as Dictionary).get("id", ""))
			if uid != "":
				out[uid] = true
		for rec in choices.get("placed", []):
			var uid2 := str((rec as Dictionary).get("id", ""))
			if uid2 != "" and state.is_alive(uid2):
				out[uid2] = true
	for uid in _repl_undo:
		if state.is_alive(str(uid)):
			out[str(uid)] = true
	if p != null and p.has_method("replacement_undoable"):
		for raw in p.replacement_undoable(state, side):
			if state.is_alive(str(raw)):
				out[str(raw)] = true
	return out


## 1.11 补充兵窗里的算子小图：阵亡行只展示，已抽出行可点选；选中用琥珀框，
## 不用勾选符号。
func _repl_counter_thumb(parent: Control, uid: String, selected: bool, clickable: bool) -> void:
	var frame := PanelContainer.new()
	frame.custom_minimum_size = Vector2(40, 40)
	frame.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var fs := _style(Color(0.070, 0.062, 0.055, 0.96),
		Color(1.0, 0.78, 0.28, 1.0) if selected else Color(0.30, 0.25, 0.18, 1.0), 4)
	fs.content_margin_left = 2
	fs.content_margin_right = 2
	fs.content_margin_top = 2
	fs.content_margin_bottom = 2
	frame.add_theme_stylebox_override("panel", fs)
	var tex := _counter_texture(uid)
	if tex == null:
		var label := Label.new()
		label.text = state.unit_name(uid).substr(0, 8)
		label.custom_minimum_size = Vector2(36, 36)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.add_theme_font_size_override("font_size", 8)
		label.add_theme_color_override("font_color", Color(0.96, 0.90, 0.78))
		frame.add_child(label)
	else:
		if clickable:
			var btn := TextureButton.new()
			btn.texture_normal = tex
			btn.ignore_texture_size = true
			btn.stretch_mode = TextureButton.STRETCH_KEEP_ASPECT_CENTERED
			btn.custom_minimum_size = Vector2(36, 36)
			btn.focus_mode = Control.FOCUS_NONE
			btn.tooltip_text = state.unit_name(uid)
			btn.pressed.connect(_repl_toggle_drawn.bind(uid))
			frame.add_child(btn)
		else:
			var pic := TextureRect.new()
			pic.texture = tex
			pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			pic.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
			pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
			frame.add_child(pic)
	parent.add_child(frame)


func _repl_counter_row(title: String, recs: Array, clickable: bool) -> void:
	var label := Label.new()
	label.text = title
	label.add_theme_font_size_override("font_size", 8)
	label.add_theme_color_override("font_color", Color(0.72, 0.76, 0.80))
	repl_list.add_child(label)
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", 2)
	flow.add_theme_constant_override("v_separation", 2)
	flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for rec in recs:
		var uid := str((rec as Dictionary).get("id", ""))
		if uid == "":
			continue
		var picked := clickable and _repl_drawn_sel.has(uid)
		_repl_counter_thumb(flow, uid, picked, clickable)
	repl_list.add_child(flow)


func _refresh_repl_window() -> void:
	var p = state.profile if state != null else null
	var phase_on := state != null and state.phase == GameState.Phase.REINFORCEMENT \
		and not state.setup_active and not state.dz_active \
		and p != null and p.has_method("replacement_left")
	var on := phase_on and _side_can_see(str(state.active_side))
	if phase_on and not on:
		# PVE 的 AI 自动补兵（联机 PVE 由裁判收尾，客机只做镜像）；联机对手侧只隐藏，不替对方结算。
		if _is_pve() and not _is_net() and bool(p.replacement_need_choice(state, str(state.active_side))):
			p.apply_replacements(state, str(state.active_side))
		on = false
	if not on:
		if _repl_ui_key != "":
			_repl_ui_key = ""
			_repl_reset_ui()
		_repl_clear_board_highlights()
		repl_window.visible = false
		return
	var side := str(state.active_side)
	var key := "%d|%s" % [int(state.turn), side]
	if _repl_ui_key != key:
		_repl_ui_key = key
		_repl_reset_ui()
	repl_window.visible = true
	repl_title.text = "%s 补充兵 · 第 %d 回合" % [state.side_name(side), state.turn]
	var left := int(p.replacement_left(state, side))
	var choices: Dictionary = p.replacement_choices(state, side)
	var carry := int(choices.get("carry", 0))
	var carry_txt := ("（含前回合留存 %d）" % carry) if carry > 0 else ""
	for c in repl_list.get_children():
		repl_list.remove_child(c)
		c.queue_free()

	# 1.11：窗口只承担“点数 / 抽死杯 / 待放算子”三件事，阶段结束只走右下角
	# 绿色按钮，不再在这里放结束键或二级确认。
	repl_points.text = "可用补员点 %d%s" % [left, carry_txt]

	var dead: Array = choices.get("dead", [])
	var reduced: Array = choices.get("reduced", [])
	var drawn: Array = choices.get("drawn", [])
	var pool: Array = choices.get("hexes", [])
	var draw_count := mini(left, dead.size())
	var can_draw := left > 0 and not dead.is_empty() and not pool.is_empty()
	if can_draw:
		var cup := _window_row("抽取单位（随机 %d 枚）" % draw_count, false)
		cup.custom_minimum_size = Vector2(0, 23)
		cup.pressed.connect(_repl_draw_all)
		repl_list.add_child(cup)

	# 1.11：上行为死杯里的阵亡算子，下行为本次已抽出的算子；抽取仍是随机，
	# 所以阵亡行只展示，已抽出行才可点选。
	var body_h := 23 if can_draw else 0
	if not dead.is_empty():
		_repl_counter_row("阵亡 · 死杯 %d 枚" % dead.size(), dead, false)
		body_h += 58
	if not drawn.is_empty():
		_repl_counter_row("已抽取 · 待放 %d 枚" % drawn.size(), drawn, true)
		body_h += 58

	repl_scroll.visible = body_h > 0
	repl_scroll.custom_minimum_size.y = mini(176, body_h) if body_h > 0 else 0
	if not drawn.is_empty():
		_repl_hexes = pool.duplicate()
		var sel_n := _repl_drawn_sel.size()
		repl_hint.text = "待放 %d 枚，已选 %d 枚；点下方已抽出的算子选中，再点盘面高亮格逐枚放置。点盘面刚放下的算子可回栏重放。" % [
			drawn.size(), sel_n]
	elif left > 0 and not reduced.is_empty():
		_repl_hexes = []
		repl_hint.text = "点盘面高亮受损单位补满，再点一次撤销（剩余 %d 点%s）。" % [left, carry_txt]
	elif left > 0 and can_draw:
		_repl_hexes = []
		repl_hint.text = "点“抽取单位”后，死杯算子随机抽出并进入下行，再点盘面高亮格放置。"
	elif left > 0:
		_repl_hexes = []
		repl_hint.text = "保留 %d 点补员%s（1.11：留到以后回合）。" % [left, carry_txt]
	else:
		_repl_hexes = []
		repl_hint.text = "本回合补充兵已用完。"
	if board != null:
		_repl_clear_board_highlights()
		for hx in _repl_hexes:
			board.highlights[hx] = Color(0.56, 0.80, 1.0, 0.28)
		_repl_board_hexes = _repl_hexes.duplicate()
		board.queue_redraw()
	repl_window.reset_size()


func _repl_draw_all() -> void:
	var p = state.profile if state != null else null
	if p == null or not p.has_method("replacement_draw_all"):
		return
	if _is_net():
		if not _net_submit("repl_draw", {}):
			return
		_repl_drawn_sel.clear()
		# 裁判回包后 choices 会刷新；同步主机此刻已是新状态，客机等下一次 poll。
		var net_choices: Dictionary = p.replacement_choices(state, str(state.active_side))
		for rec in net_choices.get("drawn", []):
			_repl_drawn_sel.append(str((rec as Dictionary).get("id", "")))
			break
		_refresh()
		return
	var r: Dictionary = p.replacement_draw_all(state, str(state.active_side))
	if not bool(r.get("ok", false)):
		_toast(str(r.get("reason", "不能抽取")))
		return
	_repl_drawn_sel.clear()
	var ids: Array = r.get("drawn", [])
	if not ids.is_empty():
		_repl_drawn_sel.append(str(ids[0]))
	_refresh()


func _repl_toggle_drawn(uid: String) -> void:
	if uid == "":
		return
	if _repl_drawn_sel.has(uid):
		_repl_drawn_sel.erase(uid)
	else:
		_repl_drawn_sel.append(uid)
	_refresh()


## 点盘面高亮格：选中栏里第一枚待放算子落格。多选时每点一格放一枚，
## 选中队列清空后自动接上下一枚，便于把一批补充兵分到不同格。
func _repl_place_selected(hx: String) -> bool:
	var p = state.profile if state != null else null
	if p == null or not p.has_method("replacement_place_drawn"):
		return false
	if _repl_drawn_sel.is_empty():
		var choices: Dictionary = p.replacement_choices(state, str(state.active_side))
		for rec in choices.get("drawn", []):
			_repl_drawn_sel.append(str((rec as Dictionary).get("id", "")))
			break
	if _repl_drawn_sel.is_empty():
		return false
	var uid := str(_repl_drawn_sel[0])
	if _is_net():
		var side := str(state.active_side)
		if not _net_submit("repl_place", {"uid": uid, "hex": hx}):
			return true
		_repl_drawn_sel.erase(uid)
		if _repl_drawn_sel.is_empty():
			var after: Dictionary = p.replacement_choices(state, side)
			for rec2 in after.get("drawn", []):
				var cand := str((rec2 as Dictionary).get("id", ""))
				if cand != uid and cand != "":
					_repl_drawn_sel.append(cand)
					break
		_refresh()
		return true
	var r: Dictionary = p.replacement_place_drawn(state, str(state.active_side), uid, hx)
	if not bool(r.get("ok", false)):
		_toast(str(r.get("reason", "不能放在这里")))
		return true
	_repl_drawn_sel.erase(uid)
	if _repl_drawn_sel.is_empty():
		var choices2: Dictionary = p.replacement_choices(state, str(state.active_side))
		for rec2 in choices2.get("drawn", []):
			_repl_drawn_sel.append(str((rec2 as Dictionary).get("id", "")))
			break
	_refresh()
	return true


func _repl_place(hx: String) -> void:
	_repl_place_selected(hx)


func _repl_flip(uid: String) -> void:
	var p = state.profile if state != null else null
	if p == null:
		return
	var side := str(state.active_side)
	if _is_net():
		if p.has_method("replacement_is_placed") \
				and bool(p.replacement_is_placed(state, side, uid)):
			_net_submit("repl_return", {"uid": uid})
			return
		var can_undo := false
		if p.has_method("replacement_undoable"):
			can_undo = (p.replacement_undoable(state, side) as Array).has(uid)
		if can_undo:
			_net_submit("repl_undo_flip", {"uid": uid})
		else:
			_net_submit("repl_flip", {"uid": uid})
		return
	if p.has_method("replacement_is_placed") \
			and bool(p.replacement_is_placed(state, side, uid)):
		var ret: Dictionary = p.replacement_return_drawn(state, side, uid)
		if not bool(ret.get("ok", false)):
			_toast(str(ret.get("reason", "不能回栏")))
			return
		_repl_undo.erase(uid)
		_refresh()
		return
	if _repl_undo.has(uid):
		var u: Dictionary = p.replacement_undo_flip(state, side, uid)
		if not bool(u.get("ok", false)):
			_toast(str(u.get("reason", "不能撤销补满")))
			return
		_repl_undo.erase(uid)
		_refresh()
		return
	var r: Dictionary = p.replacement_flip(state, side, uid)
	if not bool(r.get("ok", false)):
		_toast(str(r.get("reason", "不能补满")))
		return
	_repl_undo[uid] = true
	_refresh()


## 盘面上再点同一枚已补满的算子 = 撤销这次 1.11 补员；堆叠里只在堆叠栏
## 点受损那一行触发，点整堆仍先展开、选堆叠。刚放下的死杯算子也可回栏。
func _repl_unit_can_toggle(uid: String) -> bool:
	if not _repl_active() or uid == "":
		return false
	if _repl_undo.has(uid):
		return true
	var p = state.profile
	if p == null or not p.has_method("replacement_choices"):
		return false
	var side := str(state.active_side)
	if p.has_method("replacement_is_placed") \
			and bool(p.replacement_is_placed(state, side, uid)):
		return true
	if p.has_method("replacement_undoable") \
			and (p.replacement_undoable(state, side) as Array).has(uid):
		return true
	var choices: Dictionary = p.replacement_choices(state, side)
	for rec in choices.get("reduced", []):
		if str((rec as Dictionary).get("id", "")) == uid:
			return true
	return false


func _repl_has_placed_at(hx: String) -> bool:
	var p = state.profile if state != null else null
	if p == null or not p.has_method("replacement_choices"):
		return false
	var choices: Dictionary = p.replacement_choices(state, str(state.active_side))
	for rec in choices.get("placed", []):
		if str((rec as Dictionary).get("hex", "")) == hx:
			return true
	return false


func _on_repl_unit_hex(hx: String) -> bool:
	if not _repl_active() or state == null:
		return false
	var side := str(state.active_side)
	var ids: Array = []
	for uid in state.unit_state:
		if state.is_alive(str(uid)) and str(state.unit_state[uid].get("hex", "")) == hx \
				and state.unit_side(str(uid)) == side:
			ids.append(str(uid))
	# 堆叠只展开，补员在堆叠栏里点受损那一枚；单枚才允许盘面直接点。
	if ids.size() != 1 or not _repl_unit_can_toggle(str(ids[0])):
		return false
	_repl_flip(str(ids[0]))
	return true


func _on_repl_pick_hex(hx: String) -> bool:
	if repl_window == null or not repl_window.visible:
		return false
	if not _repl_hexes.has(hx):
		return false
	# 刚落下的算子所在格优先响应“回栏”，避免把新算子又叠进同一格。
	if _repl_has_placed_at(hx):
		return false
	_repl_place_selected(hx)
	return true


## 回合记录轨的展开窗：这一回合到场的算子按方分行摆图面，能看贴图就不写字。
func _build_track_window() -> void:
	track_window = PanelContainer.new()
	track_window.size = Vector2(430, 168)
	track_window.visible = false
	track_window.add_theme_stylebox_override("panel", _style(
		Color(0.085, 0.080, 0.066, 0.97), Color(0.52, 0.43, 0.24, 1.0), 6))
	add_child(track_window)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 8)
	track_window.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 5)
	margin.add_child(box)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 6)
	box.add_child(head)
	track_title = Label.new()
	track_title.add_theme_font_size_override("font_size", 10)
	track_title.add_theme_color_override("font_color", Color(0.90, 0.86, 0.72))
	track_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(track_title)
	var close := Button.new()
	close.text = "×"
	close.focus_mode = Control.FOCUS_NONE
	close.custom_minimum_size = Vector2(22, 20)
	close.add_theme_font_size_override("font_size", 11)
	close.add_theme_color_override("font_color", Color(0.85, 0.82, 0.74))
	close.add_theme_stylebox_override("normal", _style(
		Color(0.16, 0.15, 0.12, 1.0), Color(0.38, 0.33, 0.22), 4))
	close.add_theme_stylebox_override("hover", _style(
		Color(0.30, 0.24, 0.14, 1.0), Color(0.62, 0.50, 0.28), 4))
	close.pressed.connect(func(): track_window.visible = false)
	head.add_child(close)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	track_body = VBoxContainer.new()
	track_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	track_body.add_theme_constant_override("separation", 4)
	scroll.add_child(track_body)


func _open_track_window(turn_no: int, data: Dictionary) -> void:
	if data.is_empty():
		track_window.visible = false
		_toast("这一回合没有援军")
		return
	_track_turn = turn_no
	track_title.text = "第 %d 回合 · 援军" % turn_no
	for c in track_body.get_children():
		track_body.remove_child(c)
		c.queue_free()
	var rows := 0
	for side in _side_order():
		var ids: Array = data.get(str(side) + "_units", [])
		if ids.is_empty():
			continue
		var flow := HFlowContainer.new()
		# 9 枚一行（42 + 3 × 8 = 402），行数才和下面的高度估算对得上。
		flow.custom_minimum_size = Vector2(405, 0)
		flow.add_theme_constant_override("h_separation", 3)
		flow.add_theme_constant_override("v_separation", 3)
		track_body.add_child(flow)
		for uid in ids:
			flow.add_child(_track_counter(str(uid)))
		rows += int(ceil(float(ids.size()) / 9.0))
	track_window.size = Vector2(430, clampf(66.0 + float(rows) * 45.0, 120.0, 316.0))
	# 靠右上，避开左侧的指派 / 增援窗。
	track_window.position = Vector2(maxf(6.0, size.x - track_window.size.x - 10.0), 46.0)
	track_window.visible = true
	track_window.move_to_front()


func _track_counter(uid: String) -> Control:
	var cell := _counter_cell(uid, 42.0)
	cell.add_theme_stylebox_override("panel", _style(
		Color(0.11, 0.10, 0.08, 1.0), Color(0.30, 0.25, 0.15, 1.0), 4))
	return cell


## 3.3 决策窗：只在轮到人类、且确有可平移的组时出现。按入场区分页。
func _refresh_reinf_window() -> void:
	# 增援可以在独立阶段处理，也可以在移动阶段开头处理。
	var on := state != null and state.reinforcement_hold_pending \
		and not state.game_over and not state.setup_active and not state.dz_active
	if on and not _side_can_see(str(state.active_side)):
		on = false
	# 新一轮增援待选重新默认展开；同一轮里收起后保持收起，等玩家点「增援单位」再开。
	if on and not _reinf_was_on:
		_reinf_open = true
	_reinf_was_on = on
	if on and not _reinf_open:
		reinf_window.visible = false
		if reinf_open_button != null:
			reinf_open_button.visible = true
		return
	if reinf_open_button != null:
		reinf_open_button.visible = false
	reinf_window.visible = on
	if not on:
		return
	reinf_title.text = "%s 增援 · 第 %d 回合" % [state.side_name(state.active_side), state.turn]
	var pages := _reinf_pages()
	if pages.is_empty():
		# 这一回合的组都放完了，窗口只留「确认」。
		if reinf_tabs.get_child_count() > 0 or reinf_list.get_child_count() > 0:
			for c in reinf_tabs.get_children():
				reinf_tabs.remove_child(c)
				c.queue_free()
			for c in reinf_list.get_children():
				reinf_list.remove_child(c)
				c.queue_free()
		reinf_hint.text = ""
		reinf_auto_button.visible = false
		reinf_window.size = Vector2(306, 104)
		_reinf_sig = ""
		return
	if not pages.any(func(p): return p.id == _reinf_tab):
		_reinf_tab = pages[0].id
		(reinf_list.get_parent() as ScrollContainer).scroll_vertical = 0
	var sig := "%d|%s|%s" % [state.turn, _reinf_tab, str(_reinf_sel)]
	for p in pages:
		sig += "|%s#%d" % [str(p.get("key", "")), (p.get("items", []) as Array).size()]
		for c in p.get("items", []):
			var bi := int(c.get("index", -1))
			var spent := 0
			if bi >= 0 and bi < state.due_reinforcements.size():
				spent = (state.due_reinforcements[bi].get("placed_uids", []) as Array).size()
			sig += "*%s%s%s%d+%d" % [str(c.get("formation", "")), str(c.get("areas", [])),
				str(c.get("cw", [])) + str(c.get("ccw", [])), int(c.get("count", 0)), spent]
	if sig == _reinf_sig:
		return
	_reinf_sig = sig
	for c in reinf_tabs.get_children():
		reinf_tabs.remove_child(c)
		c.queue_free()
	for p in pages:
		var key := str(p.id)
		var tb := Button.new()
		tb.text = p.key
		tb.tooltip_text = "%s · %d 组 · 待入场 %d" % [p.key, p.items.size(), _reinf_page_total(p.items)]
		tb.focus_mode = Control.FOCUS_NONE
		tb.add_theme_font_size_override("font_size", 9)
		tb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var active := key == _reinf_tab
		tb.add_theme_stylebox_override("normal", _style(
			Color(0.22, 0.20, 0.14, 1.0) if active else Color(0.11, 0.10, 0.08, 1.0),
			Color(0.85, 0.70, 0.34, 1.0) if active else Color(0.26, 0.23, 0.16, 1.0), 4))
		tb.add_theme_stylebox_override("hover", _style(
			Color(0.26, 0.22, 0.13, 1.0), Color(0.65, 0.52, 0.26, 1.0), 4))
		tb.add_theme_color_override("font_color",
			Color(1.0, 0.90, 0.62) if active else Color(0.80, 0.77, 0.68))
		tb.pressed.connect(func():
			if _reinf_tab != key:
				_reinf_sel.clear()
				_reinf_sel_group = -1
				(reinf_list.get_parent() as ScrollContainer).scroll_vertical = 0
			_reinf_tab = key
			_reinf_sig = ""
			_refresh())
		reinf_tabs.add_child(tb)

	for c in reinf_list.get_children():
		reinf_list.remove_child(c)
		c.queue_free()
	var items: Array = []
	for p in pages:
		if p.id == _reinf_tab:
			items = p.get("items", [])
			break
	for c in items:
		var idx := int(c.get("index", 0))
		# 组头不写字：组与组之间只留一条空白分隔。
		if reinf_list.get_child_count() > 0:
			var gap := Control.new()
			gap.custom_minimum_size = Vector2(0, 3)
			gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
			reinf_list.add_child(gap)
		var grid := GridContainer.new()
		grid.columns = 6
		grid.add_theme_constant_override("h_separation", 3)
		grid.add_theme_constant_override("v_separation", 3)
		reinf_list.add_child(grid)
		var batch: Dictionary = state.due_reinforcements[idx] if idx < state.due_reinforcements.size() else {}
		for uid in (batch.get("placed_uids", []) as Array):
			grid.add_child(_reinf_counter(str(uid), idx, false, true))
		for u in batch.get("units", []):
			var uid := str(u.get("unitId", ""))
			grid.add_child(_reinf_counter(uid, idx, _reinf_sel_group == idx and _reinf_sel.has(uid)))
		if bool(c.get("optional", false)) and int(c.get("entered", 0)) == 0:
			# 可选增援是逐组规则决策：接受（带 VP 代价）或放弃；不叫自动入场。
			var optional_row := HBoxContainer.new()
			optional_row.add_theme_constant_override("separation", 3)
			reinf_list.add_child(optional_row)
			var enter_text := "入场"
			if state.profile != null and state.profile.has_method("optional_reinforcement_cost_label"):
				var cost_txt := str(state.profile.optional_reinforcement_cost_label(state, c))
				if cost_txt != "":
					# 由作品层给出方向：INS 当前方扣分，FJ 对手得分。
					enter_text += " · " + cost_txt
			var enter_optional := _reinf_button(enter_text, Color(0.20, 0.36, 0.21))
			enter_optional.pressed.connect(func(): _reinf_decide(idx, "enter"))
			optional_row.add_child(enter_optional)
			var decline := _reinf_button("放弃", Color(0.22, 0.22, 0.26))
			decline.pressed.connect(func(): _reinf_decide(idx, "decline"))
			optional_row.add_child(decline)
		elif bool(c.get("shiftable", false)) and int(c.get("count", 0)) > 0:
			# 带 3.3 移区规则的作品只给「顺/逆」方向；入场统一由窗口底部按钮处理。
			var row := HBoxContainer.new()
			row.add_theme_constant_override("separation", 3)
			reinf_list.add_child(row)
			var cw: Array = c.get("cw", [])
			var ccw: Array = c.get("ccw", [])
			var b1 := _reinf_button("顺 %s" % "/".join(cw) if not cw.is_empty() else "顺 —",
				Color(0.22, 0.22, 0.26))
			b1.disabled = cw.is_empty()
			if not cw.is_empty():
				b1.pressed.connect(func(): _reinf_decide(idx, "cw"))
			row.add_child(b1)
			var b2 := _reinf_button("逆 %s" % "/".join(ccw) if not ccw.is_empty() else "逆 —",
				Color(0.22, 0.22, 0.26))
			b2.disabled = ccw.is_empty()
			if not ccw.is_empty():
				b2.pressed.connect(func(): _reinf_decide(idx, "ccw"))
			row.add_child(b2)
	reinf_hint.text = "已选 %d / %d · 点高亮入场格放置" % [_reinf_sel.size(), _reinf_page_total(items)] \
		if not _reinf_sel.is_empty() else "多选算子后点高亮入场格；自动入场按当前区铺开"
	var auto_targets := _reinf_auto_targets(items)
	reinf_auto_button.visible = true
	reinf_auto_button.disabled = auto_targets.is_empty()
	# 窗口高度跟着这一页的组数走，不留大片空白。
	var need := 100.0
	for c in items:
		var rows := _reinf_rows(int(c.get("index", -1)), int(c.get("count", 0)))
		need += 6.0 + float(rows) * 45.0
		if (bool(c.get("optional", false)) and int(c.get("entered", 0)) == 0) \
				or (bool(c.get("shiftable", false)) and int(c.get("count", 0)) > 0):
			need += 27.0
	reinf_window.size = Vector2(306, clampf(need, 150.0, 340.0))


## 当前入场区里可以由「自动入场」一次铺开的组：未决定的可选增援不含在内。
func _reinf_auto_targets(items: Array) -> Array:
	var out: Array = []
	for c in items:
		if int(c.get("count", 0)) <= 0:
			continue
		if bool(c.get("optional", false)) and int(c.get("entered", 0)) == 0:
			continue
		out.append(int(c.get("index", -1)))
	return out


## 窗口唯一的「自动入场」：把当前入场区里的待入场编制一次铺开；可选增援仍逐组决策。
func _reinf_auto_enter() -> void:
	if state == null:
		return
	var items: Array = []
	for p in _reinf_pages():
		if str(p.id) == _reinf_tab:
			items = p.get("items", [])
			break
	var targets := _reinf_auto_targets(items)
	if targets.is_empty():
		return
	targets.sort()
	targets.reverse()
	_reinf_sel.clear()
	_reinf_sel_group = -1
	_reinf_hexes = []
	if _is_net():
		# 联机仍走一份 answer；房主按 indices 从后往前依次落位，结果与单机一致。
		_net_answer({"action": "enter", "index": targets[0], "indices": targets})
		return
	var rseq := state.reinforcement_seq
	for idx in targets:
		state.resolve_reinforcement(int(idx), "enter")
	state.reinforcement_choices = state.reinforcement_groups_for(state.active_side)
	if state.reinforcement_choices.is_empty():
		state.finish_reinforcement_decisions()
	if state.reinforcement_seq != rseq:
		_toast(_reinf_text())
	_reinf_sig = ""
	_refresh()
	if _is_pve() and not state.game_over and state.active_side == ai_side:
		_ai_turn()


## 这一组在窗口里占几行：剩下的算子加上已经落位灰着的那些。
func _reinf_rows(index: int, count: int) -> int:
	var n := count
	if index >= 0 and index < state.due_reinforcements.size():
		n += (state.due_reinforcements[index].get("placed_uids", []) as Array).size()
	return int(ceil(float(n) / 6.0))


func _reinf_page_total(items: Array) -> int:
	var n := 0
	for c in items:
		n += int(c.get("count", 0))
	return n


## 同一批可选进场格只占一页，各组仍单独放置、计费。能移区的组保留原区与方向。
func _reinf_pages() -> Array:
	var out: Array = []
	var index := {}
	for c in state.reinforcement_choices:
		var label := "/".join(c.get("areas", []))
		var id := label
		if not c.get("shiftable", false):
			var entries := state.reinforcement_entry_hexes(c["index"])
			if not entries.is_empty():
				entries.sort()
				id = str(entries)
				if label.is_empty() and entries.size() == 1:
					label = entries[0]
		if label.is_empty():
			label = str(c.get("formation", "指定格"))
		if id.is_empty():
			id = label
		if index.has(id):
			(out[int(index[id])]["items"] as Array).append(c)
			continue
		index[id] = out.size()
		out.append({"id": id, "key": label, "items": [c]})
	return out


## 算子缩略格：增援窗与轨道窗共用。dim = 已经落位的那一枚，贴图压暗。
func _counter_cell(uid: String, px: float, dim: bool = false) -> PanelContainer:
	var cell := PanelContainer.new()
	cell.custom_minimum_size = Vector2(px, px)
	cell.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var tex := _counter_texture(uid)
	if tex != null:
		var tr := TextureRect.new()
		tr.texture = tex
		tr.custom_minimum_size = Vector2(px - 4.0, px - 4.0)
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		if dim:
			tr.modulate = Color(0.42, 0.42, 0.40, 0.55)
		cell.add_child(tr)
	else:
		var l := Label.new()
		l.text = uid
		l.add_theme_font_size_override("font_size", 7)
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cell.add_child(l)
	return cell


## 页内算子图面：点一下选中/取消，选中后盘面高亮这一组的入场格。
## spent = 这一枚已经落在图上，贴图留着灰；点它就回手，能换格重放。
func _reinf_counter(uid: String, index: int, selected: bool, spent: bool = false) -> Control:
	var cell := _counter_cell(uid, 42.0, spent)
	cell.mouse_filter = Control.MOUSE_FILTER_STOP
	var sb := _style(
		Color(0.06, 0.06, 0.05, 1.0) if spent else (
			Color(0.26, 0.20, 0.10, 1.0) if selected else Color(0.11, 0.10, 0.08, 1.0)),
		Color(0.20, 0.19, 0.16, 1.0) if spent else (
			Color(1.0, 0.78, 0.28, 1.0) if selected else Color(0.30, 0.25, 0.15, 1.0)), 4)
	if selected:
		for side in ["left", "right", "top", "bottom"]:
			sb.set("border_width_" + side, 3)
	cell.add_theme_stylebox_override("panel", sb)
	var d: Dictionary = state.unit_defs.get(uid, {})
	cell.tooltip_text = str(d.get("nameZh", d.get("name", uid))) \
		+ ("（点一下回手）" if spent else "")
	if selected:
		# 边框之外再打一枚金勾，和堆叠窗/指派窗的选中记号保持一致。
		var tick := Label.new()
		tick.text = "✓"
		tick.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		tick.vertical_alignment = VERTICAL_ALIGNMENT_TOP
		tick.add_theme_font_size_override("font_size", 9)
		tick.add_theme_color_override("font_color", Color(1.0, 0.84, 0.35))
		tick.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cell.add_child(tick)
	cell.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
			if spent:
				_reinf_unplace(index, uid)
			else:
				_reinf_toggle_unit(index, uid))
	return cell


func _reinf_confirm() -> void:
	if state == null:
		return
	_reinf_sel.clear()
	_reinf_sel_group = -1
	_reinf_hexes = []
	_reinf_sig = ""
	if _is_net():
		_net_answer({"action": "confirm"})
		return
	var rseq := state.reinforcement_seq
	state.finish_reinforcement_decisions()
	if state.reinforcement_seq != rseq:
		_toast(_reinf_text())
	_refresh()
	if _is_pve() and not state.game_over and state.active_side == ai_side:
		_ai_turn()


## 灰贴图点一下：这一枚从图上收回，回到待放列表。
func _reinf_unplace(index: int, uid: String) -> void:
	if state == null:
		return
	if _is_net():
		_reinf_sel.clear()
		_reinf_sel_group = -1
		_reinf_hexes = []
		_reinf_sig = ""
		_net_answer({"index": index, "action": "unplace", "uid": uid})
		return
	var r: Dictionary = state.unplace_reinforcement_unit(index, uid)
	if not bool(r.get("ok", false)):
		_toast(str(r.get("reason", "收不回来")))
		return
	_reinf_sel.clear()
	_reinf_sel_group = -1
	_reinf_hexes = []
	state.reinforcement_choices = state.reinforcement_groups_for(state.active_side)
	_reinf_sig = ""
	_refresh()


## 选中的单位只属于一组：换组或换页就清空。
func _reinf_toggle_unit(index: int, uid: String) -> void:
	if _reinf_sel_group != index:
		_reinf_sel.clear()
		_reinf_sel_group = index
	if _reinf_sel.has(uid):
		_reinf_sel.erase(uid)
	else:
		_reinf_sel.append(uid)
	_reinf_hexes = state.reinforcement_place_hexes(index, _reinf_sel) if not _reinf_sel.is_empty() else []
	if not _reinf_sel.is_empty() and _reinf_hexes.is_empty():
		# 多选时取交集：地形不同就可能一个共同落格都没有，直接说清楚。
		_toast("这几枚没有共同的落格" if _reinf_sel.size() > 1 else "这一枚在入场区没有落格")
	_reinf_sig = ""
	_refresh()


## 盘面点击：选中单位后点高亮格就落子（同一组可以分放该区多格）。
## 落下的算子留在窗口里置灰；本回合的组都放完也只等「确认」，不自己收尾。
func _on_reinf_pick_hex(hx: String) -> bool:
	if not reinf_window.visible:
		return false
	# 没选算子时盘面照常可用（点开堆叠看编成），别把查看也吃掉。
	if _reinf_sel_group < 0 or _reinf_sel.is_empty():
		return false
	if not _reinf_hexes.has(hx):
		_toast("点高亮格放置")
		return true
	if _is_net():
		var index := _reinf_sel_group
		var uids: Array = _reinf_sel.duplicate()
		_reinf_sel.clear()
		_reinf_sel_group = -1
		_reinf_hexes = []
		_reinf_sig = ""
		_net_answer({"index": index, "action": "place", "hex": hx, "uids": uids})
		return true
	var r: Dictionary = state.place_reinforcement_units(_reinf_sel_group, hx, _reinf_sel.duplicate())
	if not bool(r.get("ok", false)):
		_toast(str(r.get("reason", "放不下")))
		return true
	_reinf_sel.clear()
	_reinf_sel_group = -1
	_reinf_hexes = []
	state.reinforcement_choices = state.reinforcement_groups_for(state.active_side)
	# 3.3 作品处理完一组就往下走；没有移区的作品停在窗口等「确认」。
	if state.reinforcement_choices.is_empty() and state.profile != null \
			and state.profile.reinforcement_shift_max() > 0:
		state.finish_reinforcement_decisions()
	_toast(_reinf_text())
	_reinf_sig = ""
	_refresh()
	if _is_pve() and not state.game_over and state.active_side == ai_side:
		_ai_turn()
	return true


func _reinf_button(text: String, bg: Color) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_theme_font_size_override("font_size", 8)
	b.add_theme_color_override("font_color", Color(0.94, 0.92, 0.86))
	b.add_theme_color_override("font_disabled_color", Color(0.48, 0.47, 0.44))
	b.add_theme_stylebox_override("normal", _style(bg, Color(0.42, 0.42, 0.38), 5))
	b.add_theme_stylebox_override("hover", _style(bg.lightened(0.12), Color(0.62, 0.60, 0.50), 5))
	return b


func _reinf_decide(index: int, action: String) -> void:
	if state == null:
		return
	if _is_net():
		_reinf_sel.clear()
		_reinf_sel_group = -1
		_reinf_hexes = []
		_reinf_sig = ""
		_net_answer({"index": index, "action": action})
		return
	var rseq := state.reinforcement_seq
	if not state.resolve_reinforcement(index, action):
		return
	_reinf_sel.clear()
	_reinf_sel_group = -1
	_reinf_hexes = []
	state.reinforcement_choices = state.reinforcement_groups_for(state.active_side)
	if state.reinforcement_choices.is_empty():
		state.finish_reinforcement_decisions()
	if state.reinforcement_seq != rseq:
		_toast(_reinf_text())
	_reinf_sig = ""
	_refresh()
	if _is_pve() and not state.game_over and state.active_side == ai_side:
		_ai_turn()


func _auto_dz_historical() -> void:
	if state == null or not state.dz_active:
		return
	if _is_net():
		_net_submit("air_dz_historical", {})
		return
	var n: int = state.dz_place_historical()
	_toast("按历史格放了 %d 个 DZ/LZ" % n)
	_refresh()


func _confirm_dz() -> void:
	if state == null or not state.dz_active:
		return
	if _is_net():
		_net_submit("air_dz_confirm", {})
		return
	if not state.dz_confirm():
		_toast("还有标记没有放置")
		return
	_toast("DZ/LZ 放置完成")
	if state.setup_active:
		_setup_focus_current()
	_maybe_auto_setup_ai()
	_refresh()
	if not state.setup_active and _is_pve() and not state.game_over \
			and state.active_side == ai_side:
		_ai_turn()


## 模式提示条（指定空袭 / 待结算炮击）统一贴左下角，四作同一口径。
func _mode_banner_pos() -> Vector2:
	return Vector2(10.0, maxf(52.0, get_viewport_rect().size.y - 46.0))


func _build_mode_banner() -> void:
	mode_banner = PanelContainer.new()
	mode_banner.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	mode_banner.position = Vector2(10, 300)
	mode_banner.size = Vector2(300, 26)
	var s := StyleBoxFlat.new()
	s.bg_color = Color(0.141, 0.106, 0.180, 1.0)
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
	mode_icon = TextureRect.new()
	mode_icon.custom_minimum_size = Vector2(16, 16)
	mode_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	mode_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	mode_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(mode_icon)
	mode_banner_label = _label("空袭 · 点击紫色目标", 9, Color(0.93, 0.89, 0.96))
	mode_banner_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(mode_banner_label)
	var close := Button.new()
	mode_close = close
	close.text = "×"
	close.focus_mode = Control.FOCUS_NONE
	close.flat = true
	close.custom_minimum_size = Vector2(18, 18)
	close.add_theme_font_size_override("font_size", 12)
	close.add_theme_color_override("font_color", Color(0.72, 0.65, 0.82))
	close.pressed.connect(_exit_air_mode)
	h.add_child(close)


## 换手/换阶段只给一条自动消失的文字提示。窗口不进鼠标事件，也不放按钮。
func _build_phase_banner() -> void:
	phase_banner = PanelContainer.new()
	phase_banner.visible = false
	phase_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var s := StyleBoxFlat.new()
	s.bg_color = Color(0.060, 0.052, 0.043, 0.96)
	s.border_width_left = 1
	s.border_width_right = 1
	s.border_width_top = 1
	s.border_width_bottom = 1
	s.border_color = Color(0.58, 0.48, 0.28, 0.90)
	s.corner_radius_top_left = 6
	s.corner_radius_top_right = 6
	s.corner_radius_bottom_left = 6
	s.corner_radius_bottom_right = 6
	s.content_margin_left = 10
	s.content_margin_right = 10
	s.content_margin_top = 3
	s.content_margin_bottom = 3
	phase_banner.add_theme_stylebox_override("panel", s)
	add_child(phase_banner)
	phase_banner_label = _label("", 10, Color(0.96, 0.88, 0.66))
	phase_banner_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	phase_banner_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	phase_banner.add_child(phase_banner_label)
	phase_banner_timer = Timer.new()
	phase_banner_timer.one_shot = true
	phase_banner_timer.wait_time = 2.6
	phase_banner_timer.timeout.connect(func(): phase_banner.visible = false)
	add_child(phase_banner_timer)


func _build_panel() -> void:
	panel = ActionPanel.new()
	panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	panel.position = Vector2(10, 52)
	panel.visible = false
	add_child(panel)


## The ☀ chip carries the weather: hovering it (desktop) or long pressing it
## (touch) opens a small card with the weather and the rules it switches on.
func _build_weather() -> void:
	weather_popup = PanelContainer.new()
	weather_popup.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	weather_popup.offset_left = 10
	weather_popup.offset_top = 40
	weather_popup.offset_right = 260
	weather_popup.offset_bottom = 40
	weather_popup.add_theme_stylebox_override("panel", _weather_style())
	weather_popup.mouse_filter = Control.MOUSE_FILTER_IGNORE
	weather_popup.visible = false
	add_child(weather_popup)

	weather_body = VBoxContainer.new()
	weather_body.add_theme_constant_override("separation", 3)
	weather_body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	weather_popup.add_child(weather_body)

	_weather_timer = Timer.new()
	_weather_timer.one_shot = true
	_weather_timer.wait_time = 6.0
	_weather_timer.timeout.connect(_hide_weather)
	add_child(_weather_timer)

	_weather_hold = Timer.new()
	_weather_hold.one_shot = true
	_weather_hold.wait_time = 0.45
	_weather_hold.timeout.connect(func():
		_weather_held = true
		_show_weather())
	add_child(_weather_hold)

	odds_pill = PanelContainer.new()
	odds_pill.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	odds_pill.offset_left = 10
	odds_pill.offset_top = -38
	odds_pill.offset_right = 470
	odds_pill.offset_bottom = -16
	var ops := _style(Color(0.063, 0.102, 0.141, 1.0), Color(0.28, 0.37, 0.46, 1.0), 5)
	ops.content_margin_left = 6
	ops.content_margin_right = 6
	ops.content_margin_top = 1
	ops.content_margin_bottom = 1
	odds_pill.add_theme_stylebox_override("panel", ops)
	odds_pill.visible = false
	add_child(odds_pill)
	odds_label = _label("", 8, Color(0.95, 0.78, 0.36))
	odds_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	odds_pill.add_child(odds_label)


func _weather_style() -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = Color(0.063, 0.102, 0.141, 0.97)
	s.border_width_left = 1
	s.border_width_right = 1
	s.border_width_top = 1
	s.border_width_bottom = 1
	s.border_color = Color(0.28, 0.37, 0.46, 1.0)
	s.corner_radius_top_left = 8
	s.corner_radius_top_right = 8
	s.corner_radius_bottom_left = 8
	s.corner_radius_bottom_right = 8
	s.content_margin_left = 8
	s.content_margin_right = 8
	s.content_margin_top = 5
	s.content_margin_bottom = 6
	return s


func _on_weather_chip_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		if st.pressed:
			_weather_held = false
			_weather_touch_was_open = weather_popup.visible
			_weather_hold.start()
		else:
			_weather_hold.stop()
			if not _weather_held:
				if _weather_touch_was_open:
					_hide_weather()
				else:
					_show_weather()
			_weather_held = false
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
			if weather_popup.visible:
				_hide_weather()
			else:
				_show_weather()


func _show_weather() -> void:
	if state == null:
		return
	_fill_weather()
	_place_weather_popup()
	weather_popup.visible = true
	_weather_timer.start()


## 天气说明贴天气芯片下方展开，左边缘对齐芯片。
func _place_weather_popup() -> void:
	if weather_chip == null or weather_popup == null:
		return
	var chip := weather_chip.get_global_rect()
	var origin := get_global_rect().position
	weather_popup.position = Vector2(
		chip.position.x - origin.x,
		chip.position.y + chip.size.y - origin.y + 4.0)


func _hide_weather() -> void:
	weather_popup.visible = false
	_weather_timer.stop()


func _fill_weather() -> void:
	for c in weather_body.get_children():
		c.queue_free()
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 8)
	if _is_weather_work():
		var icon := TextureRect.new()
		icon.texture = weather_textures.get(_weather_texture_key(), null)
		icon.custom_minimum_size = Vector2(56, 56)
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
		head.add_child(icon)
	var title := _label("第 %d 回合 · %s" % [state.turn, _time_label()], 9,
		Color(0.85, 0.64, 0.29))
	title.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(title)
	weather_body.add_child(head)
	for line in _time_lines():
		var l := _label(line, 8, Color(0.73, 0.68, 0.60))
		l.autowrap_mode = TextServer.AUTOWRAP_OFF
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		weather_body.add_child(l)


## 只有罗斯托夫 41 有会变的天气；其余三作天气恒为 Clear，顶栏改为作品时钟
## （AFB 6 日/回合、FJ 昼间/夜间、INS 上午/下午），不把“晴”当成有效信息。
func _is_weather_work() -> bool:
	return state != null and state.profile != null and state.profile.has_weather()


func _time_label() -> String:
	if state == null:
		return ""
	if _is_weather_work():
		return state.weather_name()
	if state.profile == null:
		return ""
	return str(state.profile.time_label(state))


func _time_lines() -> Array:
	if state == null or state.profile == null:
		return []
	if _is_weather_work():
		return _weather_lines()
	return state.profile.time_lines(state)


## What the current weather switches on in this work. Kept in one place so the
## card cannot drift away from the profile hooks that actually apply them.
func _weather_lines() -> Array:
	match state.weather:
		"freeze":
			return [
				"大河封冻 · 渡河 2 MP，可跨河攻击（×0.5）",
				"轴心装甲 / 侦察 攻防 ×0.5",
				"炮击上限掷骰 · 空袭不限",
			]
		"mud":
			return [
				"摩托化部队攻防 ×0.5 · 撤退只退 1 格",
				"无进击阶段 · 不得突袭",
				"小河流 +2 MP · 空袭每方 1 次 · 炮击上限掷骰",
			]
		_:
			return ["无天气修正 · 地形按 TEC 常规结算"]


func _weather_icon() -> String:
	match state.weather:
		"freeze":
			return "☃"
		"mud":
			return "☂"
		_:
			return "☀"


func _tool_style() -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = Color(0.090, 0.075, 0.059, 1.0)
	s.border_width_left = 1
	s.border_width_right = 1
	s.border_width_top = 1
	s.border_width_bottom = 1
	s.border_color = Color(0.267, 0.212, 0.133, 1.0)
	s.corner_radius_top_left = 7
	s.corner_radius_top_right = 7
	s.corner_radius_bottom_left = 7
	s.corner_radius_bottom_right = 7
	s.content_margin_left = 6
	s.content_margin_right = 6
	s.content_margin_top = 4
	s.content_margin_bottom = 4
	return s


func _build_tools() -> void:
	tool_bar = PanelContainer.new()
	tool_bar.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	tool_bar.offset_left = -362
	tool_bar.offset_top = -28
	tool_bar.offset_right = -8
	tool_bar.offset_bottom = 0
	tool_bar.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	add_child(tool_bar)

	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 3)
	h.alignment = BoxContainer.ALIGNMENT_END
	tool_bar.add_child(h)

	# 表格窗的常驻入口：和底栏其他按钮同一形制，排在「控制区」左边。
	tables_button = _tool_button("表格", 50)
	tables_button.tooltip_text = "印刷表格：地形效果 / 战斗表 / 炮击或空袭表"
	tables_button.add_theme_stylebox_override("normal", _tool_toggle_style(false))
	tables_button.add_theme_color_override("font_color", Color(0.72, 0.66, 0.55))
	tables_button.add_theme_color_override("font_hover_color", Color(0.85, 0.64, 0.29))
	tables_button.pressed.connect(_open_tables)
	h.add_child(tables_button)

	toggle_zone = _tool_button("控制区", 62)
	toggle_zone.pressed.connect(func(): _toggle_overlay("zoc"))
	h.add_child(toggle_zone)

	toggle_vp = _tool_button("VP", 40)
	toggle_vp.pressed.connect(func(): _toggle_overlay("vp"))
	h.add_child(toggle_vp)

	toggle_supply = _tool_button("补给范围", 74)
	toggle_supply.pressed.connect(func(): _toggle_overlay("supply"))
	h.add_child(toggle_supply)

	overlay_paint_button = _tool_button("画笔", 50)
	overlay_paint_button.pressed.connect(func(): _toggle_net_overlay_tool("paint"))
	overlay_paint_button.visible = false
	h.add_child(overlay_paint_button)
	overlay_mark_button = _tool_button("标记", 50)
	overlay_mark_button.pressed.connect(func(): _toggle_net_overlay_tool("mark"))
	overlay_mark_button.visible = false
	h.add_child(overlay_mark_button)
	overlay_erase_button = _tool_button("擦除", 50)
	overlay_erase_button.pressed.connect(func(): _toggle_net_overlay_tool("erase"))
	overlay_erase_button.visible = false
	h.add_child(overlay_erase_button)
	overlay_erase_size_button = _tool_button("大小", 64)
	overlay_erase_size_button.pressed.connect(_open_net_overlay_erase_palette)
	overlay_erase_size_button.visible = false
	h.add_child(overlay_erase_size_button)
	overlay_clear_button = _tool_button("全清", 50)
	overlay_clear_button.pressed.connect(_on_net_overlay_clear_all)
	overlay_clear_button.visible = false
	h.add_child(overlay_clear_button)
	overlay_color_button = _tool_button("●", 28)
	overlay_color_button.add_theme_font_size_override("font_size", 13)
	overlay_color_button.pressed.connect(_open_net_overlay_palette)
	overlay_color_button.visible = false
	h.add_child(overlay_color_button)

	# 撤回常驻右上角右二位置（菜单左侧），底栏只留阶段与图层开关。
	undo_button = _tool_button("撤回", 50)
	undo_button.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	undo_button.offset_left = -104
	undo_button.offset_top = 8
	undo_button.offset_right = -48
	undo_button.offset_bottom = 34
	undo_button.add_theme_stylebox_override("normal", _tool_toggle_style(false))
	undo_button.add_theme_stylebox_override("disabled", _style(
		Color(0.055, 0.047, 0.035, 1.0), Color(0.157, 0.129, 0.098, 1.0), 5))
	undo_button.add_theme_color_override("font_disabled_color", Color(0.33, 0.30, 0.25))
	undo_button.pressed.connect(_undo)
	add_child(undo_button)

	end_button = Button.new()
	end_button.text = "结束阶段  →"
	end_button.focus_mode = Control.FOCUS_NONE
	end_button.custom_minimum_size = Vector2(96, 24)
	end_button.add_theme_font_size_override("font_size", 9)
	end_button.add_theme_stylebox_override("normal", _style(
		Color(0.18, 0.42, 0.24), Color(0.275, 0.573, 0.353), 5))
	end_button.add_theme_stylebox_override("hover", _style(
		Color(0.22, 0.52, 0.29), Color(0.32, 0.64, 0.40), 5))
	end_button.add_theme_stylebox_override("pressed", _style(
		Color(0.14, 0.34, 0.19), Color(0.275, 0.573, 0.353), 5))
	end_button.add_theme_stylebox_override("disabled", _style(
		Color(0.055, 0.047, 0.035, 1.0), Color(0.157, 0.129, 0.098, 1.0), 5))
	end_button.add_theme_color_override("font_color", Color(0.92, 0.95, 0.89))
	end_button.add_theme_color_override("font_disabled_color", Color(0.33, 0.30, 0.25))
	end_button.pressed.connect(func(): _on_action("end"))
	h.add_child(end_button)
	# 底栏整体靠右：宽度按实际按钮量出来，别留固定空档把按钮挤到左边。
	# 界面缩放、换语言会改变按钮实测宽，跟着再对齐一次。
	tool_bar.offset_left = -8.0 - h.get_combined_minimum_size().x
	h.minimum_size_changed.connect(func():
		tool_bar.offset_left = -8.0 - h.get_combined_minimum_size().x)
	_refresh_toggles()


## A single line that shows up over the board and fades by itself: AI half-turn
## reports and short notices do not get a modal window.
func _build_toast() -> void:
	toast = PanelContainer.new()
	toast.visible = false
	toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var s := _style(Color(0.063, 0.102, 0.141, 0.97), Color(0.28, 0.37, 0.46, 1.0), 6)
	s.content_margin_left = 10
	s.content_margin_right = 10
	s.content_margin_top = 4
	s.content_margin_bottom = 4
	toast.add_theme_stylebox_override("panel", s)
	add_child(toast)
	toast_label = _label("", 9, Color(0.93, 0.89, 0.82))
	toast.add_child(toast_label)
	toast_timer = Timer.new()
	toast_timer.one_shot = true
	toast_timer.wait_time = 2.6
	toast_timer.timeout.connect(func(): toast.visible = false)
	add_child(toast_timer)


func _toast(text_value: String) -> void:
	if toast == null or text_value == "":
		return
	toast_label.text = text_value
	toast.visible = true
	toast.reset_size()
	# 落在浮动顶栏下面，别压住阶段芯片和天气卡。
	toast.position = Vector2((896.0 - toast.size.x) * 0.5, 42)
	if _track_hint != null and _track_hint.visible:
		_refresh_track_hint()
	toast_timer.start()


## 3.3 / 5.x：OOA 的地面增援在本方增援阶段自动进场，随手提示一下落哪。
func _reinf_text() -> String:
	var r: Dictionary = state.last_reinforcement
	if r.is_empty():
		return ""
	var who := state.side_name(str(r.get("side", "")))
	var areas: Array = r.get("areas", [])
	var text_value := "%s 增援到场 %d 个" % [who, int(r.get("count", 0))]
	if not areas.is_empty():
		text_value += " → %s 区" % "/".join(areas)
	else:
		var hexes: Array = r.get("hexes", [])
		if hexes.size() == 1:
			text_value += " → %s" % _hex_short(str(hexes[0]))
		elif hexes.size() > 1:
			text_value += " → %d 处入场" % hexes.size()
	return text_value


## `E_Bot.36.17` → `E36.17`，跟印表写法一致。
func _hex_short(hx: String) -> String:
	var s := hx.replace("_Top.", ".").replace("_Bot.", ".")
	var at := s.find(".")
	if at <= 0:
		return s
	var panel := s.substr(0, at)
	var rest := s.substr(at + 1)
	return "%s%s" % [panel, rest]


func _tool_button(text_value: String, width: float) -> Button:
	var b := Button.new()
	b.text = text_value
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(width, 26)
	b.add_theme_font_size_override("font_size", 9)
	b.add_theme_stylebox_override("hover", _tool_toggle_style(true))
	b.add_theme_stylebox_override("pressed", _tool_toggle_style(false))
	return b


func _tool_toggle_style(on: bool) -> StyleBoxFlat:
	return _style(Color(0.098, 0.082, 0.063, 1.0) if on else Color(0.070, 0.059, 0.043, 1.0),
		Color(0.545, 0.416, 0.204, 1.0) if on else Color(0.231, 0.180, 0.133, 1.0), 5)


func _paint_toggle(b: Button, on: bool) -> void:
	b.add_theme_stylebox_override("normal", _tool_toggle_style(on))
	b.add_theme_color_override("font_color",
		Color(0.85, 0.64, 0.29) if on else Color(0.60, 0.55, 0.46))


func _refresh_toggles() -> void:
	if toggle_zone != null:
		_paint_toggle(toggle_zone, show_zoc)
		_paint_toggle(toggle_vp, show_vp)
		_paint_toggle(toggle_supply, show_supply)
	if undo_button != null:
		undo_button.disabled = _undo_disabled()


func _toggle_overlay(kind: String) -> void:
	match kind:
		"zoc":
			show_zoc = not show_zoc
		"vp":
			show_vp = not show_vp
		"supply":
			_auto_supply = false
			show_supply = not show_supply
	_refresh_toggles()
	_refresh()


## 局内设置：窗口改显示、盘面改填色浓度，都即时生效并落盘（AppSettings），
## 不用退回主菜单；小窗贴中，盘面照旧在背后能看能点。
func _ensure_settings_window() -> PanelContainer:
	if settings_window == null or not is_instance_valid(settings_window):
		settings_window = PanelContainer.new()
		settings_window.name = "设置窗"
		settings_window.mouse_filter = Control.MOUSE_FILTER_STOP
		settings_window.visible = false
		var s := _style(Color(0.063, 0.102, 0.141, 0.99), Color(0.95, 0.72, 0.36, 1.0), 6)
		s.content_margin_left = 10
		s.content_margin_right = 10
		s.content_margin_top = 7
		s.content_margin_bottom = 8
		settings_window.add_theme_stylebox_override("panel", s)
		add_child(settings_window)
	_rebuild_settings_window()
	return settings_window


## 每次改动都重建一次内容：选中态、缩放刻度、全屏开关跟着新值走，不另存一份状态。
func _rebuild_settings_window() -> void:
	if settings_window == null or not is_instance_valid(settings_window):
		return
	for c in settings_window.get_children():
		settings_window.remove_child(c)
		c.queue_free()
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 5)
	settings_window.add_child(v)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	v.add_child(head)
	var title := _label("★ 设置", 11, Color(0.95, 0.95, 0.90))
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	var close_button := Button.new()
	close_button.text = "关闭"
	close_button.flat = true
	close_button.focus_mode = Control.FOCUS_NONE
	close_button.custom_minimum_size = Vector2(32, 16)
	close_button.add_theme_font_size_override("font_size", 7.5)
	close_button.add_theme_color_override("font_color", Color(0.88, 0.86, 0.80))
	close_button.pressed.connect(_hide_settings)
	head.add_child(close_button)

	# 盘面填色：可移动范围、可放增援格、撤离格、撤退/推进落点共用这一档。
	var fill_row := _settings_line(v, "盘面填色")
	for style_key in AppSettings.FILL_STYLES:
		var key := str(style_key)
		var on := key == AppSettings.fill_style
		var chip := _settings_chip(str(AppSettings.FILL_STYLE_LABELS.get(key, key)), on, func():
			AppSettings.set_fill_style(key)
			if board != null:
				board.queue_redraw()
			_rebuild_settings_window())
		chip.name = "FillStyle_" + key
		fill_row.add_child(chip)

	var scale_row := _settings_line(v, "界面缩放")
	for s_value in AppSettings.SCALES:
		var scale_value := float(s_value)
		var scale_on := absf(scale_value - AppSettings.ui_scale) < 0.01
		var scale_chip := _settings_chip("%d%%" % int(round(scale_value * 100.0)), scale_on, func():
			AppSettings.set_ui_scale(scale_value)
			AppSettings.apply(get_window())
			_rebuild_settings_window())
		scale_chip.name = "UIScale_%d" % int(round(scale_value * 100.0))
		scale_row.add_child(scale_chip)

	# 音乐音量：和主菜单设置页共用 AppSettings.bgm_volume，改了当场生效。
	var music_row := _settings_line(v, "音乐音量")
	var music_slider := HSlider.new()
	music_slider.name = "BgmVolumeSlider"
	music_slider.min_value = 0.0
	music_slider.max_value = 100.0
	music_slider.step = 5.0
	music_slider.value = float(AppSettings.bgm_volume)
	music_slider.focus_mode = Control.FOCUS_NONE
	music_slider.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	music_slider.custom_minimum_size = Vector2(86, 16)
	music_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	music_row.add_child(music_slider)
	var music_value := _label("%d%%" % int(AppSettings.bgm_volume), 8,
		Color(0.88, 0.86, 0.80))
	music_value.name = "BgmVolumeLabel"
	music_value.custom_minimum_size = Vector2(30, 0)
	music_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	music_value.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	music_row.add_child(music_value)
	music_slider.value_changed.connect(func(val: float) -> void:
		AppSettings.set_bgm_volume(val)
		music_value.text = "%d%%" % int(AppSettings.bgm_volume)
		BgmPlayerScript.volume_refresh())

	var screen_row := _settings_line(v, "窗口")
	var windowed := _settings_chip("窗口", not AppSettings.fullscreen, func():
		AppSettings.set_fullscreen(false)
		AppSettings.apply(get_window())
		_rebuild_settings_window())
	windowed.name = "Display_Windowed"
	screen_row.add_child(windowed)
	var full := _settings_chip("全屏", AppSettings.fullscreen, func():
		AppSettings.set_fullscreen(true)
		AppSettings.apply(get_window())
		_rebuild_settings_window())
	full.name = "Display_Fullscreen"
	screen_row.add_child(full)

	var tail := HBoxContainer.new()
	tail.add_theme_constant_override("separation", 6)
	tail.alignment = BoxContainer.ALIGNMENT_END
	v.add_child(tail)
	var reset := Button.new()
	reset.name = "SettingsReset"
	reset.text = "恢复默认"
	reset.focus_mode = Control.FOCUS_NONE
	reset.custom_minimum_size = Vector2(84, 22)
	reset.add_theme_font_size_override("font_size", 9)
	reset.add_theme_stylebox_override("normal", _tool_toggle_style(false))
	reset.add_theme_stylebox_override("hover", _tool_toggle_style(true))
	reset.add_theme_stylebox_override("pressed", _tool_toggle_style(true))
	reset.add_theme_color_override("font_color", Color(0.72, 0.66, 0.55))
	reset.add_theme_color_override("font_hover_color", Color(0.85, 0.64, 0.29))
	reset.pressed.connect(func():
		AppSettings.reset()
		AppSettings.apply(get_window())
		BgmPlayerScript.volume_refresh()
		if board != null:
			board.queue_redraw()
		_rebuild_settings_window())
	tail.add_child(reset)


func _settings_line(v: VBoxContainer, title: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	v.add_child(row)
	var caption := _label(title, 9, Color(0.88, 0.86, 0.80))
	caption.custom_minimum_size = Vector2(58, 0)
	caption.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(caption)
	return row


func _settings_chip(text_value: String, on: bool, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text_value
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(48, 22)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_theme_font_size_override("font_size", 9)
	var base := Color(0.20, 0.165, 0.115, 0.92) if on else Color(0.070, 0.059, 0.043, 1.0)
	var line := Color(0.95, 0.72, 0.36, 1.0) if on else Color(0.231, 0.180, 0.133, 1.0)
	b.add_theme_stylebox_override("normal", _style(base, line, 4))
	b.add_theme_stylebox_override("hover", _style(base.lightened(0.10), line.lightened(0.12), 4))
	b.add_theme_stylebox_override("pressed", _style(base.darkened(0.08), line, 4))
	b.add_theme_color_override("font_color",
		Color(0.95, 0.78, 0.42) if on else Color(0.60, 0.55, 0.46))
	b.add_theme_color_override("font_hover_color", Color(1.0, 0.96, 0.88))
	b.pressed.connect(cb)
	return b


func _show_settings() -> void:
	var win := _ensure_settings_window()
	win.reset_size()
	var sz := win.get_combined_minimum_size()
	win.size = sz
	var vp := get_viewport_rect().size
	win.position = ((vp - sz) * 0.5).round()
	win.move_to_front()
	win.visible = true


func _hide_settings() -> void:
	if settings_window != null and is_instance_valid(settings_window):
		settings_window.visible = false


func settings_window_open() -> bool:
	return settings_window != null and is_instance_valid(settings_window) and settings_window.visible


## 回主菜单的二次确认：菜单项与 Esc 都先过这一道，只有点「回主菜单」才真退；
## 打完的局没什么可丢的，直接退，不再拦。跟结算提示不是一只框，互不影响。
func _ensure_exit_confirm() -> PanelContainer:
	if exit_confirm != null and is_instance_valid(exit_confirm):
		return exit_confirm
	exit_confirm = PanelContainer.new()
	exit_confirm.name = "退出确认"
	var s := _style(Color(0.063, 0.102, 0.141, 0.99), Color(0.95, 0.72, 0.36, 1.0), 6)
	s.content_margin_left = 12
	s.content_margin_right = 12
	s.content_margin_top = 9
	s.content_margin_bottom = 9
	exit_confirm.add_theme_stylebox_override("panel", s)
	exit_confirm.mouse_filter = Control.MOUSE_FILTER_STOP
	exit_confirm.visible = false
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	exit_confirm.add_child(v)
	v.add_child(_label("★ 回主菜单？", 12, Color(0.95, 0.95, 0.90)))
	exit_confirm_body = _label("", 10, Color(0.88, 0.86, 0.80))
	exit_confirm_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	exit_confirm_body.custom_minimum_size = Vector2(320, 0)
	v.add_child(exit_confirm_body)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	row.alignment = BoxContainer.ALIGNMENT_END
	v.add_child(row)
	exit_confirm_cancel = Button.new()
	exit_confirm_cancel.name = "继续对局"
	exit_confirm_cancel.text = "继续对局"
	exit_confirm_cancel.custom_minimum_size = Vector2(96, 26)
	exit_confirm_cancel.add_theme_font_size_override("font_size", 10)
	_choice_button(exit_confirm_cancel, false)
	exit_confirm_cancel.pressed.connect(_hide_exit_confirm)
	row.add_child(exit_confirm_cancel)
	exit_confirm_go = Button.new()
	exit_confirm_go.name = "回主菜单"
	exit_confirm_go.text = "回主菜单"
	exit_confirm_go.custom_minimum_size = Vector2(96, 26)
	exit_confirm_go.add_theme_font_size_override("font_size", 10)
	_choice_button(exit_confirm_go, true)
	exit_confirm_go.pressed.connect(func():
		_hide_exit_confirm()
		exit_to_menu.emit())
	row.add_child(exit_confirm_go)
	add_child(exit_confirm)
	return exit_confirm


func _hide_exit_confirm() -> void:
	if exit_confirm != null and is_instance_valid(exit_confirm):
		exit_confirm.visible = false


func exit_confirm_open() -> bool:
	return exit_confirm != null and is_instance_valid(exit_confirm) and exit_confirm.visible


func _show_exit_confirm() -> void:
	if state != null and state.game_over:
		# 已经打完的局没什么可丢的，不必再拦一道。
		exit_to_menu.emit()
		return
	var win := _ensure_exit_confirm()
	var body := "这一局的进度不会保存，回主菜单就得重新开局。"
	if state != null:
		body += "\n第 %d 回合 · %s · %s" % [
			state.turn, state.side_name(state.active_side), state.phase_name()]
	if _is_net():
		body += "\n联机对局退回主菜单即退出房间。"
	exit_confirm_body.text = body
	win.reset_size()
	var sz := win.get_combined_minimum_size()
	win.size = sz
	var vp := get_viewport_rect().size
	win.position = ((vp - sz) * 0.5).round()
	win.move_to_front()
	win.visible = true


func _build_dialog() -> void:
	dialog = PanelContainer.new()
	dialog.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	dialog.offset_left = -224
	dialog.offset_right = 224
	dialog.offset_top = -132
	dialog.offset_bottom = 132
	dialog.visible = false
	var ds := _style(Color(0.063, 0.102, 0.141, 0.99), Color(0.28, 0.37, 0.46, 1.0), 8)
	ds.content_margin_left = 12
	ds.content_margin_right = 12
	ds.content_margin_top = 8
	ds.content_margin_bottom = 8
	dialog.add_theme_stylebox_override("panel", ds)
	add_child(dialog)

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 4)
	dialog.add_child(v)
	dialog_title = _label("", 12, Color(0.95, 0.95, 0.90))
	v.add_child(dialog_title)
	dialog_body = RichTextLabel.new()
	dialog_body.add_theme_font_size_override("normal_font_size", 10)
	dialog_body.fit_content = true
	dialog_body.custom_minimum_size = Vector2(0, 120)
	dialog_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(dialog_body)
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 4)
	v.add_child(actions)
	dialog_collapse = Button.new()
	dialog_collapse.text = "收起"
	dialog_collapse.tooltip_text = "收起结算窗，查看地图；顶部保留「战报」入口"
	dialog_collapse.custom_minimum_size = Vector2(70, 26)
	dialog_collapse.add_theme_font_size_override("font_size", 10)
	dialog_collapse.visible = false
	_choice_button(dialog_collapse, false)
	dialog_collapse.pressed.connect(func():
		dialog.visible = false
		dialog_restore.visible = true)
	actions.add_child(dialog_collapse)
	var ok := Button.new()
	ok.text = "确认"
	ok.custom_minimum_size = Vector2(0, 26)
	ok.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ok.add_theme_font_size_override("font_size", 10)
	ok.add_theme_stylebox_override("normal", _style(
		Color(0.09, 0.12, 0.16, 1.0), Color(0.95, 0.72, 0.36, 1.0), 5))
	ok.add_theme_stylebox_override("hover", _style(
		Color(0.13, 0.17, 0.22, 1.0), Color(0.95, 0.78, 0.42, 1.0), 5))
	ok.add_theme_color_override("font_color", Color(0.95, 0.78, 0.42))
	ok.pressed.connect(func():
		dialog.visible = false
		dialog_restore.visible = false
		if _dialog_exits:
			_dialog_exits = false
			exit_to_menu.emit())
	dialog_ok = ok
	actions.add_child(ok)

	dialog_restore = Button.new()
	dialog_restore.text = "战报"
	dialog_restore.tooltip_text = "重新打开游戏结束结算窗"
	dialog_restore.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	dialog_restore.offset_left = -64
	dialog_restore.offset_top = 48
	dialog_restore.offset_right = -10
	dialog_restore.offset_bottom = 74
	dialog_restore.add_theme_font_size_override("font_size", 10)
	_choice_button(dialog_restore, true)
	dialog_restore.visible = false
	dialog_restore.pressed.connect(func():
		dialog_restore.visible = false
		dialog.visible = true)
	add_child(dialog_restore)


## 玩家回合开始的天气/昼夜/时段变化信息框：盘面中部一张带确认按钮的小窗，
## 不挡盘面其他位置的点击；关闭后才消失，不会随刷新反复弹出。
func _build_turn_notice() -> void:
	turn_notice = PanelContainer.new()
	turn_notice.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	turn_notice.offset_left = 0
	turn_notice.offset_top = 0
	turn_notice.offset_right = TURN_NOTICE_W
	turn_notice.offset_bottom = TURN_NOTICE_H
	turn_notice.custom_minimum_size = Vector2(TURN_NOTICE_W, TURN_NOTICE_H)
	turn_notice.visible = false
	turn_notice.z_index = 45
	turn_notice.mouse_filter = Control.MOUSE_FILTER_STOP
	var ns := _style(Color(0.063, 0.102, 0.141, 0.99), Color(0.95, 0.72, 0.36, 1.0), 8)
	ns.content_margin_left = 14
	ns.content_margin_right = 14
	ns.content_margin_top = 10
	ns.content_margin_bottom = 10
	turn_notice.add_theme_stylebox_override("panel", ns)
	add_child(turn_notice)

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 5)
	turn_notice.add_child(v)
	turn_notice_title = _label("", 12, Color(0.95, 0.78, 0.42))
	v.add_child(turn_notice_title)
	turn_notice_change = _label("", 11, Color(0.96, 0.94, 0.88))
	turn_notice_change.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	turn_notice_change.custom_minimum_size = Vector2(TURN_NOTICE_W - 28.0, 0)
	v.add_child(turn_notice_change)
	turn_notice_body = RichTextLabel.new()
	turn_notice_body.add_theme_font_size_override("normal_font_size", 10)
	turn_notice_body.add_theme_color_override("default_color", Color(0.88, 0.87, 0.82))
	turn_notice_body.fit_content = false
	turn_notice_body.scroll_active = false
	turn_notice_body.custom_minimum_size = Vector2(TURN_NOTICE_W - 28.0, 88)
	turn_notice_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(turn_notice_body)
	turn_notice_ok = Button.new()
	turn_notice_ok.text = "知道了"
	turn_notice_ok.custom_minimum_size = Vector2(0, 26)
	turn_notice_ok.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	turn_notice_ok.add_theme_font_size_override("font_size", 10)
	_choice_button(turn_notice_ok, true)
	turn_notice_ok.pressed.connect(_hide_turn_notice)
	v.add_child(turn_notice_ok)


func _hide_turn_notice() -> void:
	if turn_notice != null:
		turn_notice.visible = false


func _show_turn_notice(notice: Dictionary) -> void:
	if turn_notice == null or state == null:
		return
	var title := str(notice.get("title", "状态变化"))
	var from_txt := str(notice.get("from", ""))
	var to_txt := str(notice.get("to", ""))
	turn_notice_title.text = "第 %d 回合 · %s" % [int(state.turn), title]
	var side_txt := state.side_name(str(state.active_side))
	if from_txt != "" and to_txt != "":
		turn_notice_change.text = "%s回合开始：%s → %s" % [side_txt, from_txt, to_txt]
	else:
		turn_notice_change.text = "%s回合开始" % side_txt
	var lines: Array = []
	var custom = notice.get("lines", [])
	if custom is Array and not (custom as Array).is_empty():
		lines = custom
	else:
		lines = _time_lines()
	var arr: PackedStringArray = PackedStringArray()
	for line in lines:
		arr.append(str(line))
	turn_notice_body.text = "\n".join(arr)
	turn_notice.visible = true
	_place_turn_notice()
	turn_notice.move_to_front()


## 默认居中；若上一回合敌方战斗/预判卡还挂在屏幕中上，则让到卡片下方，
## 避免 414 高视口里两张卡互相压住。卡片收起后自动回到居中。
func _place_turn_notice() -> void:
	if turn_notice == null or not turn_notice.visible:
		return
	turn_notice.size = Vector2(TURN_NOTICE_W, TURN_NOTICE_H)
	var x := maxf(8.0, (size.x - TURN_NOTICE_W) * 0.5)
	var y := maxf(8.0, (size.y - TURN_NOTICE_H) * 0.5)
	var top_bottom := -1.0
	for card in [result_card, preview_card]:
		if card != null and card.visible:
			top_bottom = maxf(top_bottom, card.position.y + card.size.y)
	if top_bottom >= 0.0:
		var max_y := maxf(8.0, size.y - TURN_NOTICE_H - 8.0)
		y = clampf(top_bottom + 6.0, 8.0, max_y)
	turn_notice.position = Vector2(x, y)


## 每个玩家席在自己的回合开始记录一次状态：与本人上一个玩家回合不同就弹信息框。
## PVP 中先手方在回合开始时看一次，后手方留在本方回合开始时看自己的那次，
## 不会因为天气是在回合开始统一掷的就让后手方漏掉。PVE 只看人类方，SOLO 双方都看。
func _sync_turn_notice() -> void:
	if turn_notice == null or state == null or state.profile == null:
		return
	if state.game_over or state.setup_active or not _phase_banner_visible():
		return
	var side := str(state.active_side)
	var key := str(state.profile.turn_start_status_key(state))
	if key == "":
		return
	var turn := int(state.turn)
	var rec: Dictionary = _turn_notice_seen.get(side, {})
	if rec.is_empty():
		_turn_notice_seen[side] = {"turn": turn, "key": key}
		return
	var last_turn := int(rec.get("turn", turn))
	var last_key := str(rec.get("key", key))
	if turn < last_turn:
		# 撤回跨过回合时只恢复基线，不把「退回上一回合」当成一次新变化来弹窗。
		_turn_notice_seen[side] = {"turn": turn, "key": key}
		return
	if turn == last_turn:
		if key != last_key:
			_turn_notice_seen[side] = {"turn": turn, "key": key}
		return
	var notice: Dictionary = state.profile.turn_start_notice(state, last_key)
	_turn_notice_seen[side] = {"turn": turn, "key": key}
	if not notice.is_empty():
		_show_turn_notice(notice)


## 结果卡：盘面上方的小卡。战斗走「三方格 + 骰条 + 两行 CRT」，其余提示仍用文本行。
func _build_result_card() -> void:
	var nodes := _make_combat_card(COMBAT_CARD_W, true, true)
	result_card = nodes["card"]
	result_title = nodes["title"]
	result_sub = nodes["sub"]
	result_combat = nodes["combat"]
	result_stats = nodes["stats"]
	result_atk = nodes["atk"]
	result_atk_cap = nodes["atk_cap"]
	result_odds = nodes["odds"]
	result_odds_cap = nodes["odds_cap"]
	result_def = nodes["def"]
	result_def_cap = nodes["def_cap"]
	result_dice = nodes["dice"]
	result_combat_dice = nodes["combat_dice"]
	result_dice_sum = nodes["dice_sum"]
	result_result = nodes["result"]
	result_result_hint = nodes["result_hint"]
	result_crt_head = nodes["crt_head"]
	result_crt_grid = nodes["crt_grid"]
	result_crt_note = nodes["crt_note"]
	result_body = nodes["body"]
	result_card.gui_input.connect(func(e: InputEvent) -> void:
		if e is InputEventMouseButton and (e as InputEventMouseButton).pressed:
			_hide_result_card()
			# 卡收掉后按当前选中恢复左栏，别让堆叠窗一直缺着。
			if not _panel_blocked():
				_refresh())
	add_child(result_card)

	result_timer = Timer.new()
	result_timer.one_shot = true
	result_timer.wait_time = 3.6
	result_timer.timeout.connect(_hide_result_card)
	add_child(result_timer)

	# 08 预判卡：选中目标时摆在屏幕中上，投骰结算后让位给 06 结果卡。
	var pv := _make_combat_card(COMBAT_CARD_W, false, false)
	preview_card = pv["card"]
	preview_title = pv["title"]
	preview_sub = pv["sub"]
	preview_combat = pv["combat"]
	preview_atk = pv["atk"]
	preview_atk_cap = pv["atk_cap"]
	preview_odds = pv["odds"]
	preview_odds_cap = pv["odds_cap"]
	preview_def = pv["def"]
	preview_def_cap = pv["def_cap"]
	preview_crt_grid = pv["crt_grid"]
	preview_crt_head = pv["crt_head"]
	preview_crt_note = pv["crt_note"]
	preview_body = pv["body"]
	add_child(preview_card)
	_build_choice_card()


## 一张战斗卡骨架：标题行 + 三方格（攻/战力比/守）+ 两行 CRT。
## with_dice 为 true 时多一条「2d6 → 结果」条，给 06 结算卡用。
func _make_combat_card(width: float, with_dice: bool, click_hide: bool) -> Dictionary:
	var card := PanelContainer.new()
	card.set_anchors_and_offsets_preset(Control.PRESET_TOP_LEFT)
	card.visible = false
	card.mouse_filter = Control.MOUSE_FILTER_STOP if click_hide else Control.MOUSE_FILTER_IGNORE
	var st := _style(Color(0.098, 0.086, 0.075, 0.98), Color(0.60, 0.46, 0.24, 1.0), 8)
	st.content_margin_left = 6
	st.content_margin_right = 6
	st.content_margin_top = 3
	st.content_margin_bottom = 3
	st.shadow_color = Color(0, 0, 0, 0.45)
	st.shadow_size = 12
	card.add_theme_stylebox_override("panel", st)

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 1)
	v.custom_minimum_size = Vector2(width - 12.0, 0)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(v)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 4)
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(head)
	var star := _label("★", 10, Color(0.95, 0.72, 0.36))
	star.custom_minimum_size = Vector2(13, 0)
	head.add_child(star)
	var titles := VBoxContainer.new()
	titles.add_theme_constant_override("separation", 0)
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	titles.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(titles)
	var title := _label("", 12, Color(0.96, 0.94, 0.89))
	titles.add_child(title)
	var sub := _label("", 6, Color(0.60, 0.56, 0.50))
	titles.add_child(sub)
	var dice := HBoxContainer.new()
	dice.add_theme_constant_override("separation", 3)
	dice.alignment = BoxContainer.ALIGNMENT_END
	dice.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(dice)
	var close_mark := _label("×", 8, Color(0.55, 0.52, 0.48))
	close_mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(close_mark)

	var combat := VBoxContainer.new()
	combat.add_theme_constant_override("separation", 1)
	combat.mouse_filter = Control.MOUSE_FILTER_IGNORE
	combat.visible = false
	v.add_child(combat)

	var stats := HBoxContainer.new()
	stats.add_theme_constant_override("separation", 4)
	stats.mouse_filter = Control.MOUSE_FILTER_IGNORE
	combat.add_child(stats)
	var atk_box := _stat_box(Color(0.93, 0.72, 0.36), false, 76.0)
	var odds_box := _stat_box(Color(0.95, 0.92, 0.86), true, 84.0)
	var def_box := _stat_box(Color(0.76, 0.82, 0.60), false, 76.0)
	for b in [atk_box, odds_box, def_box]:
		stats.add_child(b["node"])

	var combat_dice: HBoxContainer
	var dice_sum: Label
	var result: Label
	var result_hint: Label
	if with_dice:
		combat_dice = HBoxContainer.new()
		combat_dice.add_theme_constant_override("separation", 3)
		combat_dice.mouse_filter = Control.MOUSE_FILTER_IGNORE
		dice_sum = _label("", 8, Color(0.90, 0.86, 0.78))
		result = _label("", 12, Color(0.95, 0.72, 0.36))
		result_hint = _label("", 6, Color(0.60, 0.56, 0.50))
		var strip := PanelContainer.new()
		strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var ss := _style(Color(0.125, 0.114, 0.102, 1.0), Color(0.216, 0.192, 0.157, 1.0), 5)
		ss.content_margin_left = 5
		ss.content_margin_right = 5
		ss.content_margin_top = 2
		ss.content_margin_bottom = 2
		strip.add_theme_stylebox_override("panel", ss)
		combat.add_child(strip)
		# 骰子组压在骰条正中，结果贴右；两组都铺满整条，互不挤位。
		var layer := Control.new()
		layer.custom_minimum_size = Vector2(0, 18.0)
		layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		strip.add_child(layer)
		var mid := CenterContainer.new()
		mid.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		mid.mouse_filter = Control.MOUSE_FILTER_IGNORE
		layer.add_child(mid)
		var dice_row := HBoxContainer.new()
		dice_row.add_theme_constant_override("separation", 3)
		dice_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		mid.add_child(dice_row)
		dice_row.add_child(_label("2d6", 7, Color(0.60, 0.56, 0.50)))
		dice_row.add_child(combat_dice)
		dice_row.add_child(dice_sum)
		var right := HBoxContainer.new()
		right.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		right.alignment = BoxContainer.ALIGNMENT_END
		right.add_theme_constant_override("separation", 3)
		right.mouse_filter = Control.MOUSE_FILTER_IGNORE
		layer.add_child(right)
		right.add_child(_label("结果", 7, Color(0.60, 0.56, 0.50)))
		right.add_child(result)
		right.add_child(result_hint)

	var crt_head := _label("", 6, Color(0.58, 0.54, 0.48))
	combat.add_child(crt_head)
	var crt_grid := GridContainer.new()
	crt_grid.columns = 1
	crt_grid.add_theme_constant_override("h_separation", 1)
	crt_grid.add_theme_constant_override("v_separation", 1)
	crt_grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	combat.add_child(crt_grid)
	var crt_note := _label("", 6, Color(0.50, 0.47, 0.42))
	crt_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	crt_note.custom_minimum_size = Vector2(width - 12.0, 0)
	combat.add_child(crt_note)

	var body := RichTextLabel.new()
	body.bbcode_enabled = false
	body.fit_content = true
	body.scroll_active = false
	body.custom_minimum_size = Vector2(width - 12.0, 0)
	body.add_theme_font_size_override("normal_font_size", 9)
	body.add_theme_color_override("default_color", Color(0.90, 0.86, 0.78))
	body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(body)

	return {
		"card": card, "title": title, "sub": sub, "combat": combat, "stats": stats,
		"atk": atk_box["value"], "atk_cap": atk_box["cap"],
		"odds": odds_box["value"], "odds_cap": odds_box["cap"],
		"def": def_box["value"], "def_cap": def_box["cap"],
		"dice": dice, "combat_dice": combat_dice, "dice_sum": dice_sum,
		"result": result, "result_hint": result_hint,
		"crt_head": crt_head, "crt_grid": crt_grid, "crt_note": crt_note, "body": body,
	}


## 三方格里的一格：一行里并排小标（攻 德军）与大字（5.0），不占第二行。
func _stat_box(value_color: Color, centered: bool, min_w: float) -> Dictionary:
	var p := PanelContainer.new()
	p.custom_minimum_size = Vector2(min_w, 0)
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var s := _style(Color(0.153, 0.137, 0.122, 1.0), Color(0.235, 0.204, 0.165, 1.0), 5)
	s.content_margin_left = 4
	s.content_margin_right = 4
	s.content_margin_top = 1
	s.content_margin_bottom = 1
	p.add_theme_stylebox_override("panel", s)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 3)
	row.alignment = BoxContainer.ALIGNMENT_CENTER if centered else BoxContainer.ALIGNMENT_BEGIN
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(row)
	var cap := _label("", 6, Color(0.62, 0.58, 0.52))
	var value := _label("", 11, value_color)
	row.add_child(cap)
	row.add_child(value)
	return {"node": p, "cap": cap, "value": value}


## 两行 CRT：上行是 2d6 骰段，下行是该段对应结果；roll 落在哪段就高亮哪一列。
## 整列按印刷表出齐（2..12；FJ 表印到 14），reach 是这次 2d6+DRM 真能掷到的骰段，
## 段外格子淡化 —— 玩家既看得到整列，也看得出哪几段这仗摸不到。
## 格子只在列数变化时重建，平时只改文字与高亮样式，避免每次刷新都造节点。
func _fill_crt(grid: GridContainer, spans: Array, roll: int,
		reach: Vector2i = Vector2i(2, 12)) -> void:
	var n := maxi(spans.size(), 1)
	grid.columns = n
	if grid.get_child_count() != n * 2:
		for c in grid.get_children():
			grid.remove_child(c)
			c.queue_free()
		for i in n:
			grid.add_child(_crt_cell("", 6, 10.0))
		for i in n:
			grid.add_child(_crt_cell("", 9, 12.0))
	# INS 的结果串是 A1D1 / D1r2d1 这种 5-6 位，8 列排下来会溢出，按最长串降一号字。
	var longest := 0
	for span in spans:
		longest = maxi(longest, str((span as Dictionary)["result"]).length())
	var res_size := 8
	if longest >= 6:
		res_size = 6
	elif longest >= 5:
		res_size = 7
	for i in n:
		var span: Dictionary = spans[i]
		var from_roll := int(span["from"])
		var to_roll := int(span["to"])
		var hot := roll > 0 and roll >= from_roll and roll <= to_roll
		var beyond := to_roll < reach.x or from_roll > reach.y
		var text := ("%d" % from_roll) if from_roll == to_roll else ("%d-%d" % [from_roll, to_roll])
		_set_crt_cell(grid.get_child(i) as PanelContainer, text, Color(0.66, 0.62, 0.56), hot, 7, beyond)
	for i in n:
		var span: Dictionary = spans[i]
		var from_roll := int(span["from"])
		var to_roll := int(span["to"])
		var hot := roll > 0 and roll >= from_roll and roll <= to_roll
		var beyond := to_roll < reach.x or from_roll > reach.y
		var res := str(span["result"])
		var color := Color(0.95, 0.72, 0.36) if hot else Color(0.88, 0.84, 0.76)
		if res == "-":
			color = Color(0.70, 0.66, 0.60)
		_set_crt_cell(grid.get_child(n + i) as PanelContainer, res, color, hot, res_size, beyond)


func _crt_cell(text_value: String, size: int, height: float) -> PanelContainer:
	var p := PanelContainer.new()
	p.custom_minimum_size = Vector2(0, height)
	p.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.set_meta("hot", false)
	p.add_theme_stylebox_override("panel", _crt_style(false))
	var l := _label(text_value, size, Color(0.88, 0.84, 0.76))
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	p.add_child(l)
	return p


func _set_crt_cell(cell: PanelContainer, text_value: String, color: Color, hot: bool,
		font_size: int = 0, beyond: bool = false) -> void:
	if cell == null:
		return
	var l := cell.get_child(0) as Label
	if l != null:
		if l.text != text_value:
			l.text = text_value
		l.add_theme_color_override("font_color", color)
		# 这次 2d6+DRM 掷不到的骰段淡下去，列仍画齐，不是缺项。
		l.modulate.a = 0.34 if beyond else 1.0
		if font_size > 0 and l.get_theme_font_size("font_size") != font_size:
			l.add_theme_font_size_override("font_size", font_size)
	if bool(cell.get_meta("hot", false)) != hot:
		cell.set_meta("hot", hot)
		cell.add_theme_stylebox_override("panel", _crt_style(hot))


func _crt_style(hot: bool) -> StyleBoxFlat:
	var bg := Color(0.230, 0.184, 0.114, 1.0) if hot else Color(0.192, 0.173, 0.153, 1.0)
	var border := Color(0.85, 0.64, 0.29, 1.0) if hot else Color(0.255, 0.227, 0.192, 1.0)
	var s := _style(bg, border, 4)
	s.content_margin_left = 2
	s.content_margin_right = 2
	s.content_margin_top = 1
	s.content_margin_bottom = 1
	return s


## 地形左移/右移的短标签；负数是往左移（CRT 上更靠近 1:3，对攻方不利）。
func _shift_text(shift: int) -> String:
	if shift < 0:
		return " · 左移 %d" % absi(shift)
	if shift > 0:
		return " · 右移 %d" % shift
	return ""


## 结果串翻成人话：A1 → 攻方损 1；D1r2 → 守方损 1 · 退 2；
## INS 可用 A1D1（双方都翻）或 D1r2d1（城市替代结果），统一交给规则层解析。
func _result_hint(res: String, alternate: bool = false) -> String:
	if res == "" or res == "-":
		return "无损失"
	var p: Dictionary = state.parse_combat_result(res, alternate)
	var parts: Array = []
	var atk_loss := int(p.get("atk_loss", 0))
	var atk_retreat := int(p.get("atk_retreat", 0))
	var def_loss := int(p.get("def_loss", 0))
	var def_retreat := int(p.get("def_retreat", 0))
	if atk_loss > 0 or atk_retreat > 0:
		parts.append(_loss_phrase("攻方", atk_loss, atk_retreat))
	if def_loss > 0 or def_retreat > 0:
		parts.append(_loss_phrase("守方", def_loss, def_retreat))
	if parts.is_empty():
		return "无损失"
	var text := " · ".join(parts)
	if bool(p.get("alternate", false)):
		if def_loss == 0 and def_retreat == 0:
			text += "（替代结果 · 守方不吃）"
		else:
			text += "（替代结果）"
	return text


func _loss_phrase(side: String, loss: int, retreat: int) -> String:
	if loss > 0 and retreat > 0:
		return "%s损 %d · 退 %d" % [side, loss, retreat]
	if loss > 0:
		return "%s损 %d" % [side, loss]
	if retreat > 0:
		return "%s退 %d" % [side, retreat]
	return "%s无损失" % side


func _hide_result_card() -> void:
	if result_card == null:
		return
	result_timer.stop()
	result_card.visible = false
	_sync_result_card_mouse()
	_place_turn_notice()
	# 战果卡这一关才算“看完战果”，随后才进损失/撤退/推进。
	if not _pending_choice.is_empty():
		var d: Dictionary = _pending_choice
		_pending_choice = {}
		_start_choice(d)
	_sync_end_button_state()


func _place_result_card() -> void:
	result_card.reset_size()
	# 结算卡放屏幕中上：顶栏下面第一排，左右居中。
	var x := (size.x - result_card.size.x) * 0.5
	result_card.position = Vector2(maxf(10.0, x), COMBAT_CARD_Y)
	_sync_result_card_mouse()
	_place_turn_notice()


## 战果/撤退/推进窗贴左，中央留给参与战斗的堆叠；结算卡仍居中。
func _place_choice_card() -> void:
	if result_card.visible:
		_place_result_card()
	choice_card.reset_size()
	# 选择类窗口一律贴左侧，中央留给参与战斗的堆叠；结算卡仍居中。
	# 高窗（六处堆叠）向上收一点，保证底部确认键留在屏内。
	var fit_y := maxf(4.0, size.y - choice_card.size.y - 4.0)
	choice_card.position = Vector2(6.0, clampf(COMBAT_CARD_Y, 4.0, fit_y))


## 普通提示卡：标题 + 几行文本，仍然是原来的小卡，骰子列在标题右侧。
func _show_result_card(title: String, lines: Array, dice: Array, hold := 3.6) -> void:
	for c in result_dice.get_children():
		result_dice.remove_child(c)
		c.queue_free()
	result_dice.visible = true
	result_title.text = title
	result_sub.text = ""
	result_combat.visible = false
	result_stats.visible = false
	result_body.visible = true
	result_body.text = "\n".join(PackedStringArray(lines))
	result_card.visible = true
	_place_result_card()
	result_card.modulate.a = 0.0
	if result_card_tween != null and result_card_tween.is_valid():
		result_card_tween.kill()
	result_card_tween = create_tween()
	result_card_tween.tween_property(result_card, "modulate:a", 1.0, 0.10)
	result_body.modulate.a = 0.0
	var reveal := create_tween()
	reveal.tween_interval(0.28 + 0.06 * float(dice.size()))
	reveal.tween_property(result_body, "modulate:a", 1.0, 0.16)
	for i in dice.size():
		var die := DieFace.new(17.0)
		result_dice.add_child(die)
		die.roll(int(dice[i]), 0.40 + 0.05 * float(i), 0.04 * float(i))
	result_timer.wait_time = maxf(1.0, hold)
	result_timer.start()
	_place_result_card()


## 06 战斗结算卡：三方格 + 骰条 + 两行 CRT；投出的那一段高亮。
func _show_combat_card(title: String, d: Dictionary) -> void:
	var atk := float(d.get("attack", 0.0))
	var def := float(d.get("defense", 0.0))
	var atk_side := state.active_side
	var shift := int(d.get("shift", 0))
	var col := int(d.get("column", -1))
	var roll := int(d.get("roll", 0))
	var modifier := int(d.get("roll_modifier", 0))
	var res := str(d.get("result", ""))
	result_title.text = "突袭结算" if title == "突袭" else "战斗结算"
	# 回合在顶栏、目标格在左下胜算条，卡里不再重复，整行省掉。
	# 城市格替代结果：守方只取 d#，D#/r# 作废（攻方结果照常），不写出来
	# 玩家会看到 A1D1 只扣 A1 / D1r2d1 只减损，误以为漏结算。
	result_sub.text = ""
	result_sub.remove_theme_color_override("font_color")
	if bool(d.get("alternate", false)):
		result_sub.text = "城市替代结果：守方只吃 d#，D# / r# 作废（攻方照常）"
		result_sub.add_theme_color_override("font_color", Color(0.93, 0.74, 0.42))
	result_atk_cap.text = "攻 %s" % state.side_name(atk_side)
	result_atk.text = "%.1f" % atk
	result_odds_cap.text = "战力比" + _shift_text(shift)
	# 大字写左移之后实际查表用的那一列，和下面两行 CRT 保持一致。
	var col_name := state.column_name(col)
	result_odds.text = _odds_name_zh(col_name) if col_name != "" else _odds_name_zh(str(d.get("odds", "")))
	result_def_cap.text = "守 %s" % state.side_name(state.other_side(atk_side))
	result_def.text = "%.1f" % def
	result_crt_head.text = "CRT"
	# 整列按印刷表画齐；DRM 之后掷不到的骰段淡化，不把列截短。
	# DRM 已经在骰条上写成「2d6 +N = M」，卡里不再加行。
	var last_die := 12
	if not state.crt.is_empty():
		var rows_now: Array = state.crt.get("rows", [])
		if not rows_now.is_empty():
			last_die = int((rows_now[rows_now.size() - 1] as Dictionary).get("die", 12))
	var reach := Vector2i(clampi(2 + modifier, 2, last_die), clampi(12 + modifier, 2, last_die))
	result_crt_note.text = ""
	result_crt_note.visible = false
	# DRM 的来源写一行在表下（如 FJ 2.2 突击单位突袭 +2），数值本身已经在骰条上。
	if modifier != 0 and state.profile != null and state.profile.has_method("combat_roll_note"):
		var why := str(state.profile.combat_roll_note(state, d.get("attacker_ids", []),
			bool(d.get("overrun", false)))).strip_edges()
		if why != "":
			result_crt_note.text = "DRM %+d · %s" % [modifier, why]
			result_crt_note.visible = true
	# 战力比不足 1:3 时是自动结算，没有可查的表列，整块网格收起。
	if col < 0:
		result_crt_grid.visible = false
		result_crt_head.text = "自动结算"
	else:
		result_crt_grid.visible = true
		_fill_crt(result_crt_grid, state.combat_outcome_spans(col, modifier, true), roll + modifier, reach)
	# 只写着「CRT」的表头没有信息量，网格自己会说话；自动结算时才保留那句。
	result_crt_head.visible = result_crt_head.text != "CRT"
	for c in result_combat_dice.get_children():
		result_combat_dice.remove_child(c)
		c.queue_free()
	if roll > 0:
		var rolled := _split_2d6(roll)
		result_dice_sum.text = "= %d" % roll if modifier == 0 else "%+d = %d" % [modifier, roll + modifier]
		for i in rolled.size():
			var die := DieFace.new(16.0)
			result_combat_dice.add_child(die)
			die.roll(int(rolled[i]), 0.24 + 0.05 * float(i), 0.03 * float(i))
	else:
		result_dice_sum.text = "自动"
	result_result.text = res if res != "" else "—"
	result_result_hint.text = ""
	var printed := state.parse_combat_result(res, bool(d.get("alternate", false)))
	for side in ["atk_retreat", "def_retreat"]:
		if int(printed[side]) > 0 and int(d.get(side, printed[side])) == 0:
			result_result_hint.text = "免退却"

	result_dice.visible = false
	result_combat.visible = true
	result_stats.visible = true
	result_body.visible = false
	result_card.visible = true
	_place_result_card()
	result_card.modulate.a = 0.0
	if result_card_tween != null and result_card_tween.is_valid():
		result_card_tween.kill()
	result_card_tween = create_tween()
	result_card_tween.tween_property(result_card, "modulate:a", 1.0, 0.10)
	result_timer.wait_time = 3.6
	result_timer.start()
	_place_result_card()


## 08 预判卡：选目标阶段摆在中上，只列战力比与整列结果，没有骰点高亮。
## 多目标时跟随鼠标压住的格；触屏没有悬停就退回首目标。
## 指派阶段也出这张卡，但按战雾口径：只报自家战力、地形与守方顶层，不报战力比与结果列。
func _update_preview_card() -> void:
	if preview_card == null:
		return
	if _combat_previews.is_empty():
		if _cstage == "assign" and _assign_target != "" and state != null \
				and state.hexes.has(_assign_target):
			_show_assign_fog_card(_assign_target)
			return
		preview_card.visible = false
		_preview_hex = ""
		if preview_body != null:
			preview_body.visible = false
		return
	var hx := ""
	if _preview_hex != "" and _combat_previews.has(_preview_hex):
		hx = _preview_hex
	else:
		for k in _combat_previews.keys():
			hx = str(k)
			break
	var pv: Dictionary = _combat_previews[hx]
	var atk_side := state.active_side
	var shift := int(pv.get("shift", 0))
	var ids: Array = _assign_ids if hx == _assign_target else []
	preview_title.text = "战斗预判"
	preview_sub.text = "COMBAT PREVIEW · 第 %d 回合 · %s" % [state.turn, hx]
	preview_atk_cap.text = "攻 %s" % state.side_name(atk_side)
	preview_atk.text = "%.1f" % float(pv.get("attack", 0.0))
	preview_odds_cap.text = "战力比" + _shift_text(shift)
	# 预判返回的是未左移的基列，这里先叠上地形位移再看表。
	var base_col := int(pv.get("column", -1))
	var eff_col := _column_after_shift(base_col, shift)
	var eff_name := state.column_name(eff_col)
	var auto_col := base_col < 0 or eff_col < 0
	preview_odds.text = "自动 A1" if auto_col else _odds_name_zh(
		eff_name if eff_name != "" else str(pv.get("odds", "")))
	preview_def_cap.text = "守 %s" % state.side_name(state.other_side(atk_side))
	preview_def.text = "%.1f" % float(pv.get("defense", 0.0))
	preview_crt_head.text = "可能结果 · %s CRT" % str(state.work.get("nameZh", "本作"))
	var modifier := int(pv.get("roll_modifier", 0))
	preview_crt_note.text = "未投骰 · 2d6 · 按「掷骰」结算"
	if modifier != 0:
		preview_crt_note.text = "未投骰 · 2d6%+d 后查表 · 浅色骰段掷不出" % modifier
	if bool(pv.get("alternate", false)):
		preview_crt_note.text = "城市地形 · 守方带 d# 取替代结果"
	if auto_col:
		preview_crt_grid.visible = false
		preview_crt_head.text = "自动结算 · 战力比不足 1:3"
		preview_crt_note.text = "按规则直接结算：攻方 A1"
	else:
		preview_crt_grid.visible = true
		_fill_crt(preview_crt_grid, state.combat_outcome_spans(eff_col, modifier, true), 0,
			_roll_reach(modifier))
	# 修正清单：逐项写这一仗吃到的地形 / 格边 / DRM 与修正后战力，
	# 和随后弹出的结算卡同源（同一个 preview、同一套 profile 口径）。
	if preview_body != null:
		var lines := _combat_modifier_lines(hx, ids, pv, true)
		preview_body.text = "\n".join(PackedStringArray(lines))
		preview_body.visible = not lines.is_empty()
	preview_crt_note.visible = preview_crt_note.text != ""
	preview_combat.visible = true
	preview_card.visible = true
	preview_card.reset_size()
	_place_preview_card()
	_preview_hex = hx


## 指派阶段（已勾单位、还没开打）的预判卡：战雾。自家战力照报，守方只报顶层那个
## 单位（地图上本来就看得见的），战力比、结果列一律不报 —— 开打才知道。
func _show_assign_fog_card(hx: String) -> void:
	var ids: Array = _assign_ids
	var pv: Dictionary = _assign_probe if hx == _assign_probe_hx else {}
	if pv.is_empty() and not ids.is_empty():
		pv = state.preview_combat(hx, ids)
	var atk_side := state.active_side
	preview_title.text = "战斗预判 · 指派中"
	preview_sub.text = "COMBAT PREVIEW · 第 %d 回合 · %s" % [state.turn, hx]
	preview_atk_cap.text = "攻 %s" % state.side_name(atk_side)
	preview_atk.text = "—" if pv.is_empty() else "%.1f" % float(pv.get("attack", 0.0))
	preview_odds_cap.text = "战力比"
	preview_odds.text = "战雾"
	preview_def_cap.text = "守 %s · 顶层" % state.side_name(state.other_side(atk_side))
	preview_def.text = "—"
	preview_crt_head.text = "可能结果 · 开打后揭晓"
	preview_crt_grid.visible = false
	preview_crt_note.text = "战雾 · 只知守方顶层，开打后才出战力比"
	if ids.is_empty():
		preview_crt_note.text = "尚无关攻单位 · 勾选单位后逐项给出修正"
	preview_crt_note.visible = true
	if preview_body != null:
		var probe: Dictionary = pv
		if probe.is_empty():
			probe = {"shift": int(state.defender_shift(hx)), "column": -1}
		var lines := _combat_modifier_lines(hx, ids, probe, not ids.is_empty(), true)
		preview_body.text = "\n".join(PackedStringArray(lines))
		preview_body.visible = not lines.is_empty()
	preview_combat.visible = true
	preview_card.visible = true
	preview_card.reset_size()
	_place_preview_card()
	_preview_hex = hx


## 指派 / 预判 / 结算三张卡共用的修正清单（每项一行）。数值与判定全走 state / profile
## 现成口径：攻方战力取 preview 的最终值、印刷值取 printed_attack；位移拆成
## 「格内地形」（defender_shift，各作 TEC 口径）与「格边/构成」（combat_shift_for + 作品文案）。
## fog = 战雾（指派阶段）：只写自家战力与守方顶层单位，不写修正后列。
func _combat_modifier_lines(hx: String, ids: Array, pv: Dictionary, with_strength: bool,
		fog: bool = false) -> Array:
	var out: Array = []
	if state == null or hx == "" or pv.is_empty():
		return out
	if fog:
		out.append("守方顶层 · %s" % _defender_top_text(hx, ids))
	if with_strength:
		var printed := 0
		var zero_atk := 0
		for raw in ids:
			var uid := str(raw)
			if not state.unit_state.has(uid):
				continue
			var pa := state.printed_attack(uid)
			printed += pa
			if pa <= 0:
				zero_atk += 1
		var atk := float(pv.get("attack", 0.0))
		# 战雾也不藏自家的战力换算：印刷值 → 修正后（地形 / 格边 / 突袭倍率）是我方公开信息。
		if absf(float(printed) - atk) > 0.05:
			out.append("攻方战力 %d → 修正后 %.1f" % [printed, atk])
		elif fog:
			out.append("攻方战力 %.1f" % atk)
		else:
			out.append("攻方战力 %d（印刷值）" % printed)
		if zero_atk > 0:
			out.append("含 %d 枚 0 战力随攻（不加战力）" % zero_atk)
	var total := int(pv.get("shift", 0))
	var hex_shift := int(state.defender_shift(hx))
	var edge_shift := total - hex_shift
	if hex_shift != 0:
		out.append("格内地形 · %s%s" % [_terrain_zh(state.hex_worst_terrain(hx)),
			_shift_paren(hex_shift)])
	if edge_shift != 0:
		var note := ""
		var prof = state.profile
		if prof != null and prof.has_method("combat_shift_note"):
			note = str(prof.combat_shift_note(state, ids, hx)).strip_edges()
		out.append("格边 / 构成%s%s" % [(" · " + note) if note != "" else "",
			_shift_paren(edge_shift)])
	var modifier := int(pv.get("roll_modifier", 0))
	if modifier != 0:
		var why := ""
		if state.profile != null and state.profile.has_method("combat_roll_note"):
			# 普通战斗没有突袭的那笔 DRM；突袭在本作是当场结算，不进指派窗。
			why = str(state.profile.combat_roll_note(state, ids, false)).strip_edges()
		out.append("DRM %+d%s" % [modifier, (" · " + why) if why != "" else ""])
	if fog:
		# 战雾到此为止：上面全是地形与自家单位的公开信息。
		return out
	var base_col := int(pv.get("column", -1))
	if base_col < 0:
		return out
	var eff_col := _column_after_shift(base_col, total)
	if eff_col < 0:
		return out
	var base_name := _odds_name_zh(state.column_name(base_col))
	var eff_name := _odds_name_zh(state.column_name(eff_col))
	if eff_name != "" and base_name != "" and eff_name != base_name:
		out.append("修正后 %s → %s" % [base_name, eff_name])
	elif eff_name != "":
		out.append("修正后 %s" % eff_name)
	return out


## 战雾里能看见的那一个守方单位（堆顶）+ 还有几个不明单位。
func _defender_top_text(hx: String, ids: Array = []) -> String:
	if state == null or not state.hexes.has(hx):
		return "不明"
	var atk_side: String = state.active_side
	if not ids.is_empty():
		atk_side = str(state.unit_side(str(ids[0])))
	var def_ids: Array = []
	for raw in state.hex_units(hx):
		var u := str(raw)
		if str(state.unit_side(u)) != atk_side:
			def_ids.append(u)
	if def_ids.is_empty():
		return "无守军"
	var top := str(state.stack_top(def_ids))
	var name := str(state.unit_name(top)).strip_edges()
	if name == "":
		name = top
	if def_ids.size() <= 1:
		return name
	return "%s（另有 %d 个不明单位）" % [name, def_ids.size() - 1]


## 位移的中文括注：「左移 1」「右移 1」。
func _shift_paren(shift: int) -> String:
	if shift == 0:
		return ""
	return "（左移 %d）" % absi(shift) if shift < 0 else ("（右移 %d）" % shift)


## 地形中文名，与格号气泡、表格窗同一套折算。
func _terrain_zh(raw: String) -> String:
	return TerrainNames.zh(raw.strip_edges())


## 印面赔率名转中文（5:1+ → 5:1 及以上；4:1 or more → 4:1 及以上）。
func _odds_name_zh(name: String) -> String:
	var s := name.strip_edges()
	if s.ends_with(" or more"):
		return s.substr(0, s.length() - 8).strip_edges() + " 及以上"
	if s.ends_with(" or less"):
		return s.substr(0, s.length() - 7).strip_edges() + " 及以下"
	if s.ends_with("+"):
		return s.substr(0, s.length() - 1).strip_edges() + " 及以上"
	if s.find("(Shift Only)") >= 0:
		return s.replace("(Shift Only)", "（仅左移）").replace(" （", "（").strip_edges()
	return s


## 位移之后实际查表用的那一列（与 game_state.roll_combat 同一算法与上下限）。
func _column_after_shift(base_col: int, shift: int) -> int:
	if base_col < 0:
		return -1
	var max_idx := 6
	if state != null and not state.crt.is_empty():
		max_idx = maxi(0, (state.crt.get("columns", []) as Array).size() - 2)
	return clampi(base_col + shift, -1, max_idx)


## 2d6+DRM 真能掷到的骰段（印刷表上 2..12；FJ 表印到 14）。
func _roll_reach(modifier: int) -> Vector2i:
	var last_die := 12
	if state != null and not state.crt.is_empty():
		var rows: Array = state.crt.get("rows", [])
		if not rows.is_empty():
			last_die = int((rows[rows.size() - 1] as Dictionary).get("die", 12))
	return Vector2i(clampi(2 + modifier, 2, last_die), clampi(12 + modifier, 2, last_die))


## 预判卡默认居中；指派/预判阶段并排贴在左侧选择窗右边，两张卡不叠。
func _place_preview_card() -> void:
	if preview_card == null or not preview_card.visible:
		return
	if _cstage == "assign" or _cstage == "attack":
		preview_card.position = Vector2(
			6.0 + COMBAT_CARD_W + 8.0, COMBAT_CARD_Y)
	else:
		preview_card.position = Vector2(
			maxf(10.0, (size.x - preview_card.size.x) * 0.5), COMBAT_CARD_Y)
	_place_turn_notice()


## 鼠标换格：只有压在可打目标上才切预判卡，避免在地图上扫一圈时乱跳。
func _on_hex_hovered(hx: String) -> void:
	if _preview_hex == hx:
		return
	if not _combat_previews.has(hx):
		return
	_preview_hex = hx
	_update_preview_card()


func _hex_tip_anchor_for_hex(hx: String) -> Vector2:
	if board == null or state == null or not state.hexes.has(hx):
		return get_viewport().get_mouse_position()
	var cell: Dictionary = state.hexes[hx]
	var p := Vector2(float(cell.get("cx", 0.0)), float(cell.get("cy", 0.0)))
	return board.map_to_screen(p) + board.global_position


func _hex_tip_click_anchor(hx: String) -> Vector2:
	var mp := get_viewport().get_mouse_position()
	if board != null and board.get_global_rect().has_point(mp) \
			and board.pick_hex(mp - board.global_position) == hx:
		return mp
	return _hex_tip_anchor_for_hex(hx)


func _set_hex_tip_text(hx: String) -> void:
	if _hex_tip == null:
		return
	var place := ""
	var terrain := ""
	if state != null and state.hexes.has(hx):
		place = Staff.place_name(state, hx)
		# 只写地形名，不写修正值；没有任何负面地形时写“开阔地”。
		terrain = TerrainNames.zh(state.hex_worst_terrain(hx))
		if terrain == "":
			terrain = TerrainNames.NEUTRAL
	var coord := Staff.display_coord(hx)
	if place == coord:
		place = ""
	_hex_tip.set_content(coord, place, terrain)


func _hide_hex_tip() -> void:
	_hex_tip_until = 0
	if _hex_tip != null:
		_hex_tip.visible = false


func _on_hex_clicked_tip(hx: String) -> void:
	if _hex_tip == null or state == null or not state.hexes.has(hx):
		return
	_set_hex_tip_text(hx)
	_hex_tip.visible = true
	_hex_tip.place_near(_hex_tip_click_anchor(hx), size)
	_hex_tip_until = Time.get_ticks_msec() + 1800


func _update_hex_tip_timer() -> void:
	if _hex_tip == null or not _hex_tip.visible:
		return
	if _hex_tip_until > 0 and Time.get_ticks_msec() >= _hex_tip_until:
		_hide_hex_tip()


func _load_texture(path: String, max_dim: int = 0) -> Texture2D:
	var tex = load(path)
	if tex is Texture2D:
		if max_dim <= 0:
			return tex
		var longest := maxi(tex.get_width(), tex.get_height())
		if longest <= max_dim:
			return tex
		var cache_key := "%s|%d" % [path, max_dim]
		if _tex_resize_cache.has(cache_key):
			return _tex_resize_cache[cache_key]
		var src: Image = tex.get_image()
		if src == null:
			return tex
		var img: Image = src.duplicate()
		var ratio := float(max_dim) / float(longest)
		img.resize(maxi(1, int(img.get_width() * ratio)), maxi(1, int(img.get_height() * ratio)),
			Image.INTERPOLATE_LANCZOS)
		var resized := ImageTexture.create_from_image(img)
		_tex_resize_cache[cache_key] = resized
		return resized
	var abs_path := ProjectSettings.globalize_path(path)
	var img2 := Image.load_from_file(abs_path)
	if img2 != null:
		return ImageTexture.create_from_image(img2)
	push_error("Texture missing: " + path)
	return null


## 双方的飞机标记贴图：德军 GR_AIR、苏军 SU_AIR，放在 assets/markers。
func _load_air_markers() -> Dictionary:
	# 每部作品的空军标记都从自己的 data/works/<work>/markers.json 取；
	# 没有这张表（罗斯托夫等早期作品）才退回 assets/markers 里的旧图。
	var out := {}
	var cfg := {}
	if state != null and state.profile != null:
		var f := FileAccess.open(str(state.profile.data_dir) + "markers.json", FileAccess.READ)
		if f != null:
			var parsed = JSON.parse_string(f.get_as_text())
			if parsed is Dictionary:
				cfg = parsed
	var dir := str(cfg.get("airDir", ""))
	var air: Dictionary = cfg.get("air", {}) if cfg.get("air", {}) is Dictionary else {}
	var bd_air: Dictionary = cfg.get("airBreakdown", {}) if cfg.get("airBreakdown", {}) is Dictionary else {}
	var by_scen: Dictionary = cfg.get("airByScenario", {}) if cfg.get("airByScenario", {}) is Dictionary else {}
	var sid := str(state.scenario.get("scenarioId", "")) if state != null else ""
	var over: Dictionary = by_scen.get(sid, {}) if by_scen.get(sid, {}) is Dictionary else {}
	var ids: Array = state.profile.side_ids() if state != null and state.profile != null else []
	air_breakdown_markers.clear()
	for side in air:
		# 只认作品声明的侧别 id：表里残留的 axis/soviet 这类别名键直接忽略。
		if not ids.has(str(side)):
			continue
		var file := str(over.get(side, str(air.get(side, ""))))
		if file == "" or dir == "":
			continue
		var tex := _load_texture(dir + file)
		if tex != null:
			out[str(side)] = tex
	for side in bd_air:
		if not ids.has(str(side)):
			continue
		var bd_file := str(bd_air.get(side, ""))
		if bd_file == "" or dir == "":
			continue
		var bd_tex := _load_texture(dir + bd_file)
		if bd_tex != null:
			air_breakdown_markers[str(side)] = bd_tex
	if out.is_empty() and state != null and state.profile != null:
		# 老素材只有德军/苏军两张：按作品侧别顺序配（第一方红、第二方蓝）。
		var gr := _load_texture("res://assets/markers/GR_AIR.png")
		var su := _load_texture("res://assets/markers/SU_AIR.png")
		if gr != null and ids.size() > 0:
			out[str(ids[0])] = gr
		if su != null and ids.size() > 1:
			out[str(ids[1])] = su
	return out


## 换剧本 / 换作品后重挂空军与回合标记；`_ready()` 时 state 还没建，先跳过。
func _reload_work_markers() -> void:
	if state == null or state.profile == null:
		return
	air_markers = _load_air_markers()
	turn_markers = _load_turn_markers()
	var status_tex := _load_status_markers()
	if board != null:
		board.status_marker_textures = status_tex
	if panel != null:
		panel.status_marker_textures = status_tex



## 回合记录轨上的双方回合标记；换手时盘面按 active_side 换成另一面。
func _load_turn_markers() -> Dictionary:
	var out := {}
	var cfg := {}
	if state != null and state.profile != null:
		var f := FileAccess.open(str(state.profile.data_dir) + "markers.json", FileAccess.READ)
		if f != null:
			var parsed = JSON.parse_string(f.get_as_text())
			if parsed is Dictionary:
				cfg = parsed
	var dir := str(cfg.get("airDir", ""))
	var turn: Dictionary = cfg.get("turn", {}) if cfg.get("turn", {}) is Dictionary else {}
	var ids: Array = state.profile.side_ids() if state != null and state.profile != null else []
	for side in turn:
		if not ids.has(str(side)):
			continue
		var file := str(turn.get(side, ""))
		if file == "" or dir == "":
			continue
		var tex := _load_texture(dir + file)
		if tex != null:
			out[str(side)] = tex
	if not out.is_empty():
		return out
	if state == null or state.profile == null:
		return out
	var ge := _load_texture("res://assets/markers/GE_TURN.png")
	var su := _load_texture("res://assets/markers/SU_TURN.png")
	if ge != null and ids.size() > 0:
		out[str(ids[0])] = ge
	if su != null and ids.size() > 1:
		out[str(ids[1])] = su
	return out


func _load_status_markers() -> Dictionary:
	if state == null or state.profile == null:
		return {}
	var f := FileAccess.open(state.profile.data_dir + "markers.json", FileAccess.READ)
	if f == null:
		return {}
	var cfg = JSON.parse_string(f.get_as_text())
	var textures := {}
	if not cfg is Dictionary or not cfg.get("status", {}) is Dictionary:
		return textures
	var dir := str(cfg.get("airDir", ""))
	for side in cfg.get("status", {}):
		textures[side] = {}
		for tag in cfg["status"][side]:
			var texture := _load_texture(dir + str(cfg["status"][side][tag]))
			if texture != null:
				textures[side][tag] = texture
	return textures


## 天气 chip 的原版标记图：Rostov 素材里的 Clear / Freeze / Mud（75×75）。
## 原模块三张图同像素（状态字是文字层），这里保留云/闪电/浮雕底图，
## 只重写红条上的 Clear/Freeze/Mud，保证三种天气在界面上真正可分。
## 贴图优先，缺失时退回 `_weather_icon()` 的文本符号。
func _load_weather_textures() -> Dictionary:
	var out := {}
	var clear := _load_texture("res://assets/markers/Clear.png")
	var freeze := _load_texture("res://assets/markers/Freeze.png")
	var mud := _load_texture("res://assets/markers/Mud.png")
	if clear != null:
		out["clear"] = clear
	if freeze != null:
		out["freeze"] = freeze
	if mud != null:
		out["mud"] = mud
	return out


func _weather_texture_key() -> String:
	match state.weather:
		"freeze":
			return "freeze"
		"mud":
			return "mud"
		_:
			return "clear"


## 1.8b 顶栏弹药：作品给分段，顶栏只负责紧凑排布与颜色。
## 每次都从当前 state.ammo 读数重建，所以炮击、空投弹药后在 _refresh 里立即更新。
func _refresh_ammo_chip() -> void:
	if ammo_chip == null or ammo_chip_row == null:
		return
	if state == null:
		ammo_chip.visible = false
		return
	for child in ammo_chip_row.get_children():
		ammo_chip_row.remove_child(child)
		child.queue_free()
	var viewer := str(_viewer_side())
	var view: Dictionary = state.ammo_readout(viewer) if state.has_method("ammo_readout") else {}
	var entries: Array = view.get("entries", []) if view.get("entries", []) is Array else []
	var title := str(view.get("title", "弹"))
	var tooltip := str(view.get("tooltip", "炮兵弹药池（1.8b）：黄色炮兵每次炮击耗 1 点"))
	if entries.is_empty() and state.has_method("ammo_text"):
		var fallback := state.ammo_text(viewer)
		if fallback != "":
			entries = [{"text": fallback, "color": Color(0.78, 0.70, 0.52)}]
	if entries.is_empty():
		ammo_chip.visible = false
		return
	var title_label := _label(title, 9, Color(0.78, 0.70, 0.52))
	title_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	ammo_chip_row.add_child(title_label)
	for raw in entries:
		var entry: Dictionary = raw if raw is Dictionary else {}
		var text := str(entry.get("text", ""))
		if text == "":
			continue
		var color: Variant = entry.get("color", Color(0.78, 0.70, 0.52))
		var value_label := _label(text, 9, color if color is Color else Color(0.78, 0.70, 0.52))
		value_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		ammo_chip_row.add_child(value_label)
	if ammo_chip_row.get_child_count() <= 1:
		ammo_chip.visible = false
		return
	ammo_chip.visible = true
	ammo_chip.tooltip_text = tooltip


func _refresh_weather_icon() -> void:
	if state == null:
		if weather_icon != null:
			weather_icon.visible = false
		if weather_label != null:
			weather_label.visible = false
		return
	if not _is_weather_work():
		if weather_icon != null:
			weather_icon.visible = false
		if weather_label != null:
			weather_label.visible = true
			weather_label.text = _time_label()
		if weather_chip != null and state.profile != null:
			weather_chip.tooltip_text = str(state.profile.time_tooltip(state))
		return
	var key := _weather_texture_key()
	var tex: Texture2D = weather_textures.get(key, null)
	if weather_icon != null:
		weather_icon.texture = tex
		weather_icon.visible = tex != null
	if weather_label != null:
		weather_label.visible = tex == null
		weather_label.text = _weather_icon()
	if weather_chip != null:
		weather_chip.tooltip_text = "天气：晴 / 泥泞 / 封冻；点击查看影响"


func _load_counters() -> Dictionary:
	var out := {}
	if state == null:
		return out
	var need := {}
	var explicit := {}
	for uid in state.unit_defs:
		var def: Dictionary = state.unit_defs[uid]
		for key in ["image", "back_image"]:
			var raw = def.get(key, "")
			if raw == null:
				continue
			var source := str(raw)
			var f := source.get_file()
			if source.begins_with("res://"):
				explicit[f] = source
				continue
			if f != "":
				need[f] = true
	# 先用整包：一张 pack_<work>.res 顶上千次小文件读取（见 CounterPack 注释）。
	# 包里没有的（新加还没重烘的图）退回逐张扫目录，保证不会因为漏烘而缺图。
	var rest := need.duplicate()
	_load_counter_pack(rest, out)
	_scan_counters("res://assets/counters", rest, out)
	for f in explicit:
		var tex := _load_texture(explicit[f])
		if tex != null:
			out[f.get_basename()] = tex
	return out


func _load_counter_pack(rest: Dictionary, out: Dictionary) -> void:
	if state == null or state.profile == null:
		return
	var path := CounterPack.path_for(str(state.profile.work_id))
	if not ResourceLoader.exists(path):
		return
	var pack = load(path)
	if pack == null or not (pack is CounterPack):
		return
	var items: Dictionary = (pack as CounterPack).items
	var done: Array = []
	for raw in rest:
		# rest 的键是带扩展名的文件名（_scan_counters 按目录里的文件名比），
		# 包里的键是不带扩展名的名字（贴图字典也按这个名字取）。
		var name := str(raw).get_basename()
		if not items.has(name):
			continue
		var img := Image.new()
		if img.load_png_from_buffer(items[name]) != OK:
			continue
		out[name] = ImageTexture.create_from_image(img)
		done.append(raw)
	for raw in done:
		rest.erase(raw)


func _scan_counters(dir_path: String, need: Dictionary, out: Dictionary) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	for f in dir.get_files():
		if not f.ends_with(".png") or not need.has(f):
			continue
		var tex := _load_texture(dir_path + "/" + f)
		if tex != null:
			out[f.get_basename()] = tex
	for sub in dir.get_directories():
		_scan_counters(dir_path + "/" + sub, need, out)


func _enemy_at(hx: String) -> bool:
	return state != null and not state.enemy_units_at(hx, state.active_side).is_empty()


## SOLO is the one mode where a single person runs both sides, so the handover
## window and the other side's unit details are allowed. Every other mode keeps
## each half-turn to its own side's UI.
func _is_solo() -> bool:
	return str(game_mode).to_upper() == "SOLO"


func _is_net() -> bool:
	return net_host != null or net_guest != null


func _net_air_mode() -> String:
	if not _is_net() or state == null or state.profile == null:
		return ""
	return NetCaps.air_mode(str(state.profile.work_id))


## FJ 的规划命令走裁判：安排/取消/历史落点/结算/防空飘散待选都由房主结算。
func _net_fj() -> bool:
	return _is_net() and _net_air_mode() == NetCaps.AIR_FJ_PLANNING


## 联机 PVE：房里配了 AI 方（对手由裁判进程代打）。界面流程与单机 PVE 完全同口径，
## 只是人类方多了几个席位；本机不做任何本地代打，所有状态改动仍走裁判。
func _is_net_pve() -> bool:
	return _is_net() and not net_ai_sides.is_empty()


func _is_pve() -> bool:
	return str(game_mode).to_upper().contains("PVE") or _is_net_pve()


## 直连房主：裁判核就在本进程，AI 信息直接从 session 读，不经过视图。
func _net_host_ai_view() -> Dictionary:
	if net_host == null or net_host.session == null:
		return {}
	var hr = net_host.session.get("ai_report")
	var hq = net_host.session.get("ai_report_seq")
	return {"aiSides": net_host.session.get("ai_sides"),
		"aiReport": str(hr) if hr != null else "",
		"aiReportSeq": int(hq) if hq != null else -1}


## 把裁判下发的联机 PVE 信息同步到本机：AI 方/难度、上一行动报告。与单机 PVE 的
## ai_side / ai_difficulty / _ai_last_report 同口径，界面才能走同一套流程。
## notify=false 用于进盘/重连首帧：只恢复状态，不把旧报告再弹一次。
func _net_sync_ai_view(view: Dictionary, notify: bool = true) -> void:
	if not _is_net() or state == null:
		return
	if view.get("aiSides") is Dictionary:
		net_ai_sides = (view["aiSides"] as Dictionary).duplicate()
	if net_ai_sides.is_empty() and net_host != null and net_host.session != null:
		var host_ai = net_host.session.get("ai_sides")
		if host_ai is Dictionary:
			net_ai_sides = (host_ai as Dictionary).duplicate()
	if net_ai_sides.is_empty():
		return
	var opp := ""
	if state.profile != null and player_side != "":
		opp = str(state.profile.opponent(player_side))
	if opp == "" or not net_ai_sides.has(opp):
		opp = str(net_ai_sides.keys()[0])
	ai_side = opp
	ai_difficulty = AiDifficultyScript.normalize(str(net_ai_sides.get(opp, AiDifficultyScript.DEFAULT)))
	var rep := str(view.get("aiReport", ""))
	if rep == "":
		return
	_ai_last_report = rep
	var rseq := int(view.get("aiReportSeq", -1))
	if rseq == _net_ai_report_seq:
		return
	_net_ai_report_seq = rseq
	if not notify:
		return
	var who := state.side_name(ai_side) if ai_side != "" else "AI"
	_toast("%s · %s" % [who, rep])


## Whose eyes are looking at the board: PVE always the human; a networked
## seat stays fixed no matter which half-turn is active; SOLO/hot-seat follows
## the active side because the same person runs both.
func _viewer_side() -> String:
	if state == null:
		return ""
	if _is_pve():
		return player_side
	if local_side != "":
		return local_side
	return state.active_side


## 对局背景音乐按「作品 + 当前这一方」选歌单池。PVE 固定用玩家这一方；联机
## 固定本机席位；SOLO 同机对局两个人轮流坐同一台机器，跟着行动方换歌。
func _sync_bgm() -> void:
	if state == null or state.profile == null:
		return
	var side := ""
	if _is_pve():
		side = player_side
	elif local_side != "":
		side = local_side
	elif str(state.active_side) != "":
		side = str(state.active_side)
	if side == "" and player_side != "":
		side = player_side
	if side == "":
		var sides: Array = state.profile.side_ids()
		side = str(sides[0]) if not sides.is_empty() else ""
	var wid := work_id if work_id != "" else str(state.profile.work_id)
	BgmPlayerScript.context(wid, side)


## 私有窗口的归属门禁：只有本机可操作的侧别才看得见。没有显式座位的
## SOLO/同机 PVP 仍两边都可见；联机固定座位只开本机席位。
func _side_can_see(side: String) -> bool:
	if side == "":
		return false
	return _is_human_side(side)


## Phase UI isolation: only units of the viewing side get a detail card.
func _own_ids(ids: Array) -> Array:
	var out: Array = []
	var viewer := _viewer_side()
	for uid in ids:
		if state.unit_side(str(uid)) == viewer:
			out.append(uid)
	return out


func _is_barrage_phase() -> bool:
	return state != null and (state.phase == GameState.Phase.BARRAGE or state.phase == GameState.Phase.PRE_BARRAGE)


func _is_move_phase() -> bool:
	return state != null and (state.phase == GameState.Phase.MOVEMENT
		or state.phase == GameState.Phase.EXPLOITATION
		or state.phase == GameState.Phase.ROAD_MARCH)


# ---------------------------------------------------------------- initial setup
## 2.1b 自由放置阶段：点盘面上已放下的 DZ/LZ 标记，把它收回放置窗重新选格。
## 历史初设只有剧本原文给多选（historicalAlt）的标记才允许改，固定格不走这条。
func _on_dz_unplace_hex(hx: String) -> bool:
	if state == null:
		return false
	if not _side_can_see(str(state.dz_side)):
		# 标记双方可见，但改选/收回只归空降方本席。
		return false
	if not state.dz_active and not (state.dz_mode == "historical" and state.setup_active):
		return false
	var mid := ""
	for m in state.dz_markers:
		if str(m.get("hex", "")) == hx:
			mid = str(m.get("id", ""))
			break
	if mid == "":
		return false
	if not state.dz_rechoosable(mid):
		return false
	if _is_net():
		if _net_submit("air_dz_unplace", {"marker": mid}):
			_toast("已收回 DZ/LZ，等裁判更新")
		return true
	var res: Dictionary = state.dz_unplace(mid)
	if not bool(res.get("ok", false)):
		_toast(str(res.get("reason", "不能收回这个 DZ/LZ")))
		return true
	state.dz_select(mid)
	_toast("已收回 %s，重新点地图格" % str(state.dz_marker(mid).get("nameZh", mid)))
	_refresh()
	return true


func _on_dz_hex(hx: String) -> bool:
	if state == null or not state.dz_active:
		return false
	if not _side_can_see(str(state.dz_side)):
		# 敌方席没有放置窗，也不能被“先选一个 DZ/LZ”的提示挡住盘面。
		return false
	if str(state.dz_selected) == "":
		_toast("先在左侧选一个 DZ/LZ 标记")
		return true
	if _is_net():
		if _net_submit("air_dz_place", {"marker": str(state.dz_selected), "hex": hx}):
			_select_next_empty_dz()
			_refresh()
		return true
	var res: Dictionary = state.dz_place(str(state.dz_selected), hx)
	if bool(res.get("ok", false)):
		if bool(res.get("confirmed", false)):
			_toast("历史 DZ → %s，已确认" % hx)
			if state.setup_active:
				_setup_focus_current()
			_maybe_auto_setup_ai()
			_refresh()
			return true
		for m in state.dz_markers:
			if str(m.get("hex", "")) == "":
				state.dz_select(str(m.get("id", "")))
				break
		_toast("DZ 放置 → %s" % hx)
	else:
		_toast(str(res.get("reason", "不能放在这里")))
	_refresh()
	return true


func _select_next_empty_dz() -> void:
	if state == null or not state.dz_active:
		return
	if str(state.dz_alt_marker) != "":
		return
	for m in state.dz_markers:
		if str(m.get("hex", "")) == "":
			state.dz_select(str(m.get("id", "")))
			return
	state.dz_selected = ""


func _dir_cn(dir: String) -> String:
	match dir:
		"N": return "北"
		"NE": return "东北"
		"SE": return "东南"
		"S": return "南"
		"SW": return "西南"
		"NW": return "西北"
	return dir


## 空降名册当前行：只取与这枚算子同一 DZ / 同一入场方式的一排。
## 自动连放只在这一排内轮转，避免落完 A DZ 后把选择跳到 B DZ，玩家再点旧格。
func _airdrop_row_units(uid: String) -> Array:
	if state == null:
		return []
	var planner = _planned_air_controller()
	var rows: Array = planner.airdrop_rows() if planner != null else state.airdrop_rows()
	for row in rows:
		var units: Array = row.get("units", [])
		if units.has(uid):
			return units.duplicate()
	return []


## 落下一枚后自动选中同一排的下一枚；没有可投的就清空，让玩家自己换排。
func _advance_airdrop_selection(uid: String, row_units: Array) -> String:
	if state == null or state.profile == null or row_units.size() < 2:
		return ""
	if not state.profile.has_method("airdrop_auto_advance") \
			or not bool(state.profile.airdrop_auto_advance()):
		return ""
	var idx := row_units.find(uid)
	if idx < 0:
		return ""
	var planner = _planned_air_controller()
	for step in range(1, row_units.size()):
		var cand := str(row_units[(idx + step) % row_units.size()])
		if cand == uid:
			continue
		var can: Dictionary = planner.airdrop_can_drop(cand) if planner != null \
			else state.airdrop_can_drop(cand)
		if not bool(can.get("ok", false)):
			continue
		var picked: bool = planner.airdrop_select(cand) if planner != null \
			else state.airdrop_select(cand)
		if picked:
			return cand
	return ""


func _drop_next_note(nxt: String) -> String:
	return "；已选 %s，继续点落点" % state.unit_name(nxt) if nxt != "" else ""


## FJ 空降/空运先排单、最后统一结算；结算前点盘面上的占位单位，就是把它
## 从已安排名单里收回名册，重新选落点。结算开始后 planned_uid_at 返回空。
## 只有空降窗收起时才允许回手：窗口展开时点同一格应继续加投，不能抢点击。
func _on_withdraw_planned_hex(hx: String) -> bool:
	if state == null or state.phase != GameState.Phase.AIR_DROP:
		return false
	if _air_open or (air_window != null and air_window.visible):
		return false
	var planner = _planned_air_controller()
	if planner == null or not planner.has_method("planned_uid_at"):
		return false
	if not bool(planner.controls().get("planning", false)):
		return false
	var uid := str(planner.planned_uid_at(hx))
	if uid == "":
		return false
	if _net_fj():
		if not _net_submit("air_plan_cancel", {"uid": uid}):
			return true
		state.drop_selected = uid
	else:
		if not planner.cancel_order(uid):
			return false
		planner.airdrop_select(uid)
	# 回手后把名册重新展开，玩家直接在窗口里看到这枚并改落点。
	_air_open = true
	_toast("已收回 %s，可重新安排落点" % state.unit_name(uid))
	_refresh()
	return true


## 2.1d: 选中算子后点它所属的 DZ 格，系统掷方向/距离/损失三颗骰。
func _on_drop_hex(hx: String) -> bool:
	if state == null or str(state.drop_selected) == "":
		return false
	var uid := str(state.drop_selected)
	var next_pool := _airdrop_row_units(uid)
	if _is_net() and _net_air_mode() == NetCaps.AIR_FJ_PLANNING:
		_net_capture_air_pool(uid)
		_net_submit("air_plan", {"uid": uid, "hex": hx, "choice": _air_plan_choice()})
		return true
	var planner = _planned_air_controller()
	if planner != null:
		var planned: Dictionary = planner.queue_order(uid, hx, _air_plan_choice())
		if bool(planned.get("ok", false)):
			var nxt := _advance_airdrop_selection(uid, next_pool)
			_toast("已安排 %s → %s%s%s" % [state.unit_name(uid), hx,
				str(planned.get("note", "")), _drop_next_note(nxt)])
		else:
			_toast(str(planned["reason"]))
		_refresh()
		return true
	if state.phase != GameState.Phase.AIR_DROP:
		return false
	var dhx := state.airdrop_hex_for(uid)
	if dhx != hx:
		# 2.1a 注（波兰 AT 连）：可以落在任一盟军 DZ/LZ，点哪枚标记就换到哪枚。
		var zone: Dictionary = state.airdrop_marker_at(uid, hx)
		if zone.is_empty() or not state.airdrop_select_zone(uid, str(zone.get("id", ""))):
			_toast("只能投到该算子指定的落点（%s）" % dhx)
			return true
		dhx = hx
	if _net_air_mode() == NetCaps.AIR_INS_HISTORICAL:
		_net_capture_air_pool(uid)
		_net_submit("air_drop", {"uid": uid})
		return true
	var res: Dictionary = state.airdrop_drop(uid)
	if not bool(res.get("ok", false)):
		_toast(str(res.get("reason", "不能空降")))
		return true
	# 滑翔机先停在散落格等玩家决定要不要再挪一格。
	if bool(res.get("pending", false)):
		_toast("滑翔机可修正一格：点高亮格，点 %s 不动" % str(res.get("hex", "")))
		_refresh()
		return true
	_show_drop_result(uid, res)
	var nxt := _advance_airdrop_selection(uid, next_pool)
	if nxt != "":
		_toast("已选下一枚 %s，继续点落点" % state.unit_name(nxt))
	_refresh()
	return true


## 空军/空降待定：盘面点高亮格即提交；滑翔机修正落点也走这条。
func _on_glider_adjust_hex(hx: String) -> bool:
	var planner = _planned_air_controller()
	if planner != null and not planner.controls()["pending"].is_empty():
		if _net_fj():
			var now: Dictionary = planner.controls().get("pending", {})
			# 联机与本地同一条路：选炮阶段盘面上只认炮所在格，
			# 点普通格不能把格号当“炮”交给裁判。
			if str(now.get("type", "")) == "aaGuns":
				_toast("先在防空窗口里选炮或取消")
				return true
			_net_submit("air_choice", {"choice": hx})
			return true
		var pending: Dictionary = planner.controls().get("pending", {})
		if str(pending.get("type", "")) == "aaGuns":
			_toast("先在防空窗口里选炮或取消")
			return true
		var choice: Dictionary = planner.choose_aa_hex(hx) \
			if str(pending.get("type", "")) == "aa" and planner.has_method("choose_aa_hex") \
			else planner.confirm_choice(hx)
		if not choice["ok"]:
			_toast(str(choice["reason"]))
		_refresh()
		return true
	if state == null or state.phase != GameState.Phase.AIR_DROP:
		return false
	# 2.1h：1ABN 的 Pilot 到场后由玩家自己放（滑翔 DZ/LZ 或其邻格），一格一枚。
	var pilot_pend: Dictionary = state.airdrop_pilot_pending()
	if not pilot_pend.is_empty():
		var pres: Dictionary = state.airdrop_pilot_place(hx)
		if not bool(pres.get("ok", false)):
			_toast(str(pres.get("reason", "不能放这里")))
			return true
		var left := int(pres.get("left", 0))
		if left > 0:
			_toast("Pilot 就位 %s，还剩 %d 枚" % [hx, left])
		else:
			_toast("Pilot 全部就位")
		_refresh()
		return true
	var pend: Dictionary = state.airdrop_pending()
	if pend.is_empty():
		return false
	if not (pend.get("options", []) as Array).has(hx):
		_toast("只能落在高亮格")
		return true
	var uid := str(pend.get("uid", ""))
	if _net_air_mode() == NetCaps.AIR_INS_HISTORICAL:
		_net_capture_air_pool(uid)
		_net_submit("air_adjust", {"hex": hx})
		return true
	var next_pool := _airdrop_row_units(uid)
	var res: Dictionary = state.airdrop_confirm_adjust(hx)
	if not bool(res.get("ok", false)):
		_toast(str(res.get("reason", "不能落在这里")))
		return true
	_show_drop_result(uid, res)
	var nxt := _advance_airdrop_selection(uid, next_pool)
	if nxt != "":
		_toast("已选下一枚 %s，继续点落点" % state.unit_name(nxt))
	_refresh()
	return true


## 空降判定卡：方向/距离/落点/损失骰。
func _show_drop_result(uid: String, res: Dictionary) -> void:
	var lines: Array[String] = []
	lines.append(state.unit_name(uid))
	var dir := str(res.get("direction", ""))
	var landing := str(res.get("landing", ""))
	lines.append("方向 %d（%s）· 距离 %d → %d 格" % [
		int(res.get("dir_roll", 0)), _dir_cn(dir),
		int(res.get("dist_roll", 0)), int(res.get("steps", 0))])
	if bool(res.get("off_map", false)):
		lines.append("散落出图 → 消灭")
	elif bool(res.get("destroyed", false)):
		lines.append("落点不可空降 → 消灭")
	else:
		var lv := int(res.get("terrain_level", -1))
		lines.append("落点 %s%s · 地形空降等级 %d · 损失骰 %d" % [
			landing, "（修正一格）" if bool(res.get("adjusted", false)) else "",
			lv, int(res.get("loss_roll", 0))])
		var loss_txt := "损失 %d 步" % int(res.get("step_losses", 0))
		if int(res.get("step_losses", 0)) == 0:
			loss_txt = "无损失"
		if bool(res.get("in_ezoc", false)):
			loss_txt += "（含 EZOC +1）"
		lines.append(loss_txt)
	var pilots: Array = res.get("pilots", [])
	if not pilots.is_empty():
		lines.append("Pilot 到场 ×%d%s" % [pilots.size(),
			"：点高亮格自行放置" if bool(res.get("pilot_pending", false)) else ""])
	_show_result_card("空降判定", lines, [
		int(res.get("dir_roll", 0)), int(res.get("dist_roll", 0)),
		int(res.get("loss_roll", 0))], 3.0)


## 2.1g：花一枚滑翔点换一点弹药。方向与距离两颗骰定散落位置，落在最近友军
## 所属的弹药池里；敌方更近、等距输币或没有可归属的师就丢。
func _drop_ammo_point(marker_id: String) -> void:
	if state == null or marker_id == "":
		return
	# 2.1g：空投点或滑翔点都可换 1 点炮兵弹药；有滑翔点时沿用旧口径。
	var kind := "glider" if state.airdrop_available_points("glider") > 0 else "airDrop"
	var res: Dictionary = state.airdrop_ammo_point(kind, marker_id)
	if not bool(res.get("ok", false)):
		_toast(str(res.get("reason", "不能投弹药点")))
		return
	var dir := str(res.get("direction", ""))
	var lines: Array[String] = []
	lines.append("方向 %d（%s）· 距离 %d" % [int(res.get("dir_roll", 0)), _dir_cn(dir),
		int(res.get("dist_roll", 0))])
	lines.append("落点 %s" % str(res.get("landing", "")))
	if bool(res.get("lost", false)):
		lines.append("丢失：%s" % str(res.get("reason", "")))
	else:
		lines.append("%s +1 · 余 %d" % [str(res.get("pool", "")), int(res.get("total", 0))])
	var pilots: Array = res.get("pilots", [])
	if not pilots.is_empty():
		lines.append("Pilot 到场 ×%d" % pilots.size())
	_show_result_card("弹药点", lines,
		[int(res.get("dir_roll", 0)), int(res.get("dist_roll", 0))])
	_air_sig = ""
	_refresh()


func _on_setup_hex(hx: String) -> bool:
	if state == null or not state.setup_active:
		return false
	if _is_net():
		if state.setup_selected_unit_ids().is_empty():
			_toast("先双击地图上的初设堆叠，选择一个或多个要改放的单位")
			return true
		_net_submit("setup_place", {"hex": hx,
			"units": state.setup_selected_unit_ids().duplicate()})
		return true
	if state.setup_selected_unit_ids().is_empty():
		_toast("先双击地图上的初设堆叠，选择一个或多个要改放的单位")
		return true
	var result: Dictionary = state.setup_place_selected(hx)
	if bool(result.get("ok", false)):
		# The stack panel has served its purpose; keep the batch selected so
		# another lime hex can be clicked immediately for a free reposition.
		setup_stack_open = false
		var picked: Array = state.setup_selected_unit_ids()
		selected_hex = hx
		selected_units = picked.duplicate()
		selected_unit = str(state.setup_selected_unit)
		var count := int(result.get("count", picked.size()))
		if count > 1:
			_toast("初设调整：%d 个单位 → %s" % [count, hx])
		else:
			var group: Dictionary = state.setup_selected_group()
			_toast("初设调整：%s「%s」%s → %s" % [
				str(group.get("formation", "")), str(result.get("unit_name", "")),
				str(result.get("from", "")), hx])
		_setup_focus_current()
		_maybe_auto_setup_ai()
		_refresh()
	else:
		_toast(str(result.get("reason", "该格不可初设")))
	return true


## Double-click on a setup stack opens its counters in the floating stack panel.
## Only counters that belong to a `w/i N` setup group are listed; fixed-hex
## garrison units cannot be moved during setup.
func _open_setup_stack(hx: String) -> bool:
	if state == null or not state.setup_active:
		return false
	var ids: Array = []
	for uid in state.hex_units_side(hx, state.setup_side):
		var uid_s := str(uid)
		if state.setup_group_index_for_unit(uid_s) >= 0:
			ids.append(uid_s)
	if ids.is_empty():
		return false
	var group_index: int = state.setup_group_index_for_unit(str(ids[0]))
	if group_index < 0 or not state.setup_select(group_index):
		return false
	setup_stack_open = true
	selected_hex = hx
	selected_units = ids
	selected_unit = ""
	stack_expanded = true
	_refresh()
	return true


func _setup_focus_current() -> void:
	if state == null:
		return
	var focus := state.setup_selected_unit_hex()
	if focus == "":
		var group: Dictionary = state.setup_selected_group()
		if group.is_empty():
			return
		focus = str(group.get("anchor", ""))
	if focus != "":
		board.focus_hex(focus)


func _auto_setup_side() -> void:
	if state == null or not state.setup_active:
		return
	if _is_net():
		if str(state.setup_side) != local_side:
			return
		if _net_submit("setup_auto", {}):
			_toast("已自动初设本方单位")
		return
	setup_stack_open = false
	selected_hex = ""
	selected_units.clear()
	stack_all.clear()
	selected_unit = ""
	state.setup_clear_unit_selection()
	var side := str(state.setup_side)
	var n: int = state.setup_auto_side(side)
	if n == 0:
		_toast("本方已全部初设")
	else:
		_toast("已自动初设%s %d 个单位" % [state.side_name(side), n])
	_refresh()


func _start_setup_ferry() -> void:
	var spec := state.setup_engineer_ferry() if state != null else {}
	if spec.is_empty():
		return
	if not state.setup_active or str(state.setup_side) != str(spec.get("side", "")):
		return
	if state.setup_engineer_ferry_placed():
		_toast("这处初设渡口已经指定")
		return
	_start_engineer("setup_ferry", str(spec.get("uid", "")))


func _confirm_setup_side() -> void:
	if state == null or not state.setup_active:
		return
	if state.setup_remaining_groups(state.setup_side) > 0:
		_toast("还有 %d 组没有落位" % state.setup_remaining_groups(state.setup_side))
		return
	var ferry_spec := state.setup_engineer_ferry()
	if not ferry_spec.is_empty() \
			and str(ferry_spec.get("side", "")) == str(state.setup_side) \
			and not state.setup_engineer_ferry_placed():
		_toast("先点「指定渡口」给 %s 指定一处渡口" % state.unit_name(
			str(ferry_spec.get("uid", ""))))
		return
	if _is_net():
		_net_submit("setup_confirm", {})
		return
	setup_stack_open = false
	selected_hex = ""
	selected_units.clear()
	stack_all.clear()
	selected_unit = ""
	var side := str(state.setup_side)
	var rseq := state.reinforcement_seq
	state.setup_confirm_side()
	if state.reinforcement_seq != rseq:
		_toast(_reinf_text())
	elif not state.setup_active:
		_toast("初设完成，进入第 %d 回合" % state.turn)
	else:
		_toast("%s初设已确认，轮到%s" % [state.side_name(side), state.side_name(state.setup_side)])
	if not state.setup_active:
		# 初设结束后的第一个行动方也要有一次“第 N 回合 · 某方 · 某阶段”的提示。
		_sync_phase_banner(true)
	_setup_focus_current()
	_maybe_auto_setup_ai()
	if state.setup_active:
		_setup_focus_current()
	_refresh()
	if not state.setup_active and _is_pve() and not state.game_over \
			and state.active_side == ai_side:
		_ai_turn()


## PVE only: 盟军由 AI 代打时，先完成 2.1b 的 DZ/LZ 方案与落格；
## 否则 dz_active 会一直挂着，AI 后续直接进回合把初设和放置都跳过。
func _maybe_auto_dz_ai() -> void:
	if state == null or not state.dz_active or not _is_pve() or _is_net():
		return
	if ai == null or str(state.dz_side) != ai_side:
		return
	var guard := 0
	while state.dz_active and guard < 8:
		if not bool(ai.resolve_dz()):
			break
		guard += 1


## PVE only: the responder places its own `w/i N` groups and confirms, so the
## human is never asked to set up both sides. SOLO/hot-seat keeps both manual.
func _maybe_auto_setup_ai() -> void:
	_maybe_auto_dz_ai()
	# 联机 PVE 的 AI 初设走裁判 `_ai_setup_beat`，客机不本地铺算子。
	if state == null or not state.setup_active or not _is_pve() or _is_net():
		return
	var guard := 0
	while state.setup_active and state.setup_side == ai_side and guard < 8:
		state.setup_auto_side(ai_side)
		if state.setup_remaining_groups(ai_side) > 0:
			break
		state.setup_confirm_side()
		guard += 1


func _on_hex_clicked(hx: String) -> void:
	_on_hex_clicked_tip(hx)
	_clear_victory_focus()
	if state == null or state.game_over:
		return
	if _standing_pick_uid != "":
		_try_standing_pick(hx)
		return
	# 1.6b：德军插入空袭期间，苏军盘面点击先停手，别在锁定期继续选点/移动。
	if _net_interrupt_blocks():
		_toast("德军正在插入空袭（1.6b），等它结束")
		return
	# 1.6b 炮击反应窗：已宣布未结算时，苏军只能点“结算炮击”，德军只能点空军栏插入。
	if _is_net() and not _net_pending_barrage.is_empty() and not _air_mode:
		if _net_pending_barrage_mine():
			_toast("先结算已宣布的炮击")
			return
		if _net_interrupt.is_empty():
			_toast("对方已宣布炮击 %s，等待结算；可点空军栏插入空袭（1.6b）"
				% str(_net_pending_barrage.get("target", "")))
			return
	# AI 半回合里盘面只归它动；玩家能插手的只有 1.6b 的空袭（走 _air_mode）。
	if _ai_running and not _air_mode and not choice_card.visible \
			and _pending_choice.is_empty() and not air_aa_window.visible:
		return
	# 防空选炮期间，盘面点炮所在格也能加选/减选，和炮卡是同一套选择状态。
	if _on_aa_gun_hex(hx):
		return
	# 滑翔机待定落点期间，盘面只剩“点高亮格”这一种点击。
	if _on_glider_adjust_hex(hx):
		return
	# 3.3：窗口里选好单位后，点盘面高亮格就是放入场格。
	if _on_reinf_pick_hex(hx):
		return
	# 1.11：抽死杯后，点盘面高亮格就是返回单位的落点。
	if _on_repl_pick_hex(hx):
		return
	# 1.11：单枚受损单位在盘面直接点满 / 再点撤销；堆叠仍先展开。
	if _on_repl_unit_hex(hx):
		return
	# 3.2：爆破判定没点完之前，盘面不接受别的点击。
	if bridge_window != null and bridge_window.visible:
		return
	if _marching:
		# 行进途中再点一格：这一段走完落位后接着走过去。
		if hx != _march_dest and _reachable_all.has(hx):
			_pending_hex = hx
			_pending_stop = false
		return
	if _on_choice_hex(hx):
		return
	# 战果窗开着时，盘面只剩“看别的堆叠”这一种点击：只刷左侧堆叠窗，
	# 不改结算流程，也不打断当前这一侧的选点。
	if choice_card.visible:
		if _cstage == "assign" or _cstage == "attack":
			return
		if _cstage == "overrun_pick":
			_toast("先在左侧选择执行突袭的单位")
			return
		if _cstage == "advance":
			var adv_target := str(_cd.get("target", ""))
			if hx == adv_target:
				_toast("先勾选推进单位" if _cadv.is_empty() else "目标格固定为推进第一步")
				return
			if int(_cd.get("def_retreat", 0)) > 1:
				if _cadv.is_empty():
					_toast("先勾选推进单位")
					return
				_toggle_advance_path(hx)
				return
		_peek_stack(hx)
		return
	# 提示用的结算卡不该挡住盘面操作：点地图即视为收起它。
	if result_card != null and result_card.visible:
		_hide_result_card()
	if _on_dz_unplace_hex(hx):
		return
	if _on_dz_hex(hx):
		return
	if _on_withdraw_planned_hex(hx):
		return
	if _on_drop_hex(hx):
		return
	# 初设指定渡口也要接盘面点击：工兵态必须先于初设落位处理，
	# 否则点对岸会被初设改放逻辑吃掉。
	if _eng_mode:
		_engineer_click(hx)
		return
	if _on_setup_hex(hx):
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
	# 战斗阶段点自己的堆叠：加选 / 减选，多个堆叠一起打共同相邻的目标格。
	# 战斗阶段点己方堆叠默认累加：再点同一处才取消，不必按 Shift。
	if state.phase == GameState.Phase.COMBAT and not _enemy_at(hx) \
			and not _own_ids(state.hex_units(hx)).is_empty():
		_toggle_combat_stack(hx, true)
		return
	# 点相邻敌格但没进可选目标：给出可读原因，避免“点了没反应”。
	if state.phase == GameState.Phase.COMBAT and selected_unit != "" \
			and state.unit_side(selected_unit) == state.active_side \
			and _enemy_at(hx) and not _combat_targets.has(hx) \
			and HexGrid.distance(str(state.unit_state[selected_unit]["hex"]), hx) == 1:
		var block_reason := state.attack_block_reason(selected_unit, hx)
		if block_reason != "":
			_toast(block_reason)
			return
	if selected_unit != "" and state.unit_side(selected_unit) == state.active_side:
		if _is_move_phase() and hx == selected_hex and _has_moved_this_phase():
			# 走完一格后仍保持选中；再点这枚/这堆自己就是“到此为止”，
			# 把剩余 MP 记满并收队（SCS 3.0 当前单位/堆叠的移动必须完成）。
			_stop_move()
			return
		if _is_move_phase() and _select_would_abandon_move(hx):
			# SCS 3.0：在下一个单位或堆叠移动之前，必须完成当前单位或堆叠的移动。
			# 只拦“换选别的单位/堆叠”；继续点可达格仍由下面走当前这一枚。
			_note("先结束当前移动", "SCS 3.0：在下一个单位或堆叠移动之前，必须完成当前单位或堆叠的移动。")
			return
		if _is_move_phase() and _overrun_targets.has(hx):
			_resolve_overrun_target(hx)
			return
		if _is_move_phase() and _reachable_all.has(hx) and hx != selected_hex:
			# 点哪走哪：单击就落位并收队，中间仍逐格走过去。
			_walk_to(hx, true)
			return
		if state.phase == GameState.Phase.COMBAT and _combat_targets.has(hx):
			_resolve_combat_target(hx)
			return
	_select_hex(hx, false)


func _on_unit_air_dropped(_uid: String, hx: String) -> void:
	# 保留旧落盘记录以兼容既有回归测试；BattleFx 存在时盘面不再画旧的下落动画，
	# 真正的随机伞降/滑翔机/机降视觉由 fx_event("landing") 触发。
	if board != null:
		board.play_landing(hx)


func _on_fx_event(kind: String, payload: Dictionary) -> void:
	if board == null or board.battle_fx == null:
		return
	match kind:
		"landing":
			board.battle_fx.trigger_landing(str(payload.get("mode", "para")), str(payload.get("hex", "")), str(payload.get("uid", "")))
		"combat":
			board.battle_fx.trigger_combat(payload)
		"barrage":
			board.battle_fx.trigger_barrage(payload)
		"air_strike":
			board.battle_fx.trigger_air(payload)
		"air_fj_batch":
			board.battle_fx.trigger_air_batch_fj(payload)
		"aa":
			board.battle_fx.trigger_aa(payload)
		"eliminated":
			board.battle_fx.trigger_eliminated(payload)
		"advance":
			board.battle_fx.trigger_advance(payload)
		"move":
			var path = payload.get("path", [])
			if path is Array and (path as Array).size() >= 2:
				var group = payload.get("group", [])
				board.start_march(str(payload.get("uid", "")), path,
					float(payload.get("step", 0.05)),
					group if group is Array else [])


func _try_standing_pick(hx: String) -> void:
	var fire = state.profile.fire_support if state.profile != null else null
	if fire == null or not _standing_pick_hexes.has(hx):
		_standing_pick_uid = ""
		_standing_pick_hexes = []
		_refresh()
		_toast("该格不在当前炮的射程内，已取消选格")
		return
	var result: Dictionary = fire.place_standing(_standing_pick_uid, hx)
	if not result.get("ok", false):
		_toast(str(result.get("reason", "无法布设持续炮击")))
		return
	_toast("持续炮击标记已放到 " + hx)
	_standing_pick_uid = ""
	_standing_pick_hexes = []
	_refresh()


func _on_hex_double_clicked(hx: String) -> void:
	_clear_victory_focus()
	if state == null or state.game_over:
		return
	if _net_interrupt_blocks():
		_toast("德军正在插入空袭（1.6b），等它结束")
		return
	if _is_net() and not _net_pending_barrage.is_empty() and not _air_mode:
		if _net_pending_barrage_mine():
			_toast("先结算已宣布的炮击")
			return
		if _net_interrupt.is_empty():
			_toast("对方已宣布炮击 %s，等待结算；可点空军栏插入空袭（1.6b）"
				% str(_net_pending_barrage.get("target", "")))
			return
	if _ai_running and not _air_mode:
		return
	if state.dz_active or (state.phase == GameState.Phase.AIR_DROP \
			and str(state.drop_selected) != ""):
		return
	if _eng_mode:
		# 工兵态下双击不走路：格边选择只认单击。
		return
	if _marching:
		# The first click of a double-click already started the march. Mark the
		# matching destination so `_walk_to` stops after landing.
		if hx == _march_dest:
			_stop_after_march = true
		elif _reachable_all.has(hx):
			# 另一格：这一段走完落位后改去那一格，并按双击收队。
			_pending_hex = hx
			_pending_stop = true
		return
	if choice_card.visible and (_cstage == "assign" or _cstage == "attack"):
		return
	if state.setup_active:
		# Double-click opens the setup stack; a single click on a lime hex places
		# the selected counter. Empty candidate hexes still accept a double click.
		if _open_setup_stack(hx):
			return
		_on_setup_hex(hx)
		return
	if _on_setup_hex(hx):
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
	# 移动 / 进击阶段：双击可达格 → 逐格走过去并结束移动。
	if selected_unit != "" and state.unit_side(selected_unit) == state.active_side \
			and _is_move_phase():
		if hx != selected_hex and _reachable_all.has(hx):
			_march_to(hx)
			return
		# A desktop double-click emits a single click first. If that click already
		# moved the counter onto the target, the second click lands on the current
		# hex; treat it as "arrived, end movement" instead of re-selecting the
		# stack and leaving the move open.
		if hx == selected_hex and _has_moved_this_phase():
			_stop_move()
			return
		if _select_would_abandon_move(hx):
			_note("先结束当前移动", "SCS 3.0：在下一个单位或堆叠移动之前，必须完成当前单位或堆叠的移动。")
			return
	_select_hex(hx, true)


func _has_moved_this_phase() -> bool:
	for uid in _selected_ids():
		if float(state.unit_state.get(uid, {}).get("mp_spent", 0.0)) > 0.01:
			return true
	return false


## 当前选中的单位/堆叠已经开始走、但还有 MP 没花完，就是 SCS 3.0 里
## “当前单位或堆叠的移动还没完成”。此时不能再换选别的单位/堆叠。
func _selected_move_unfinished() -> bool:
	if state == null or not _is_move_phase():
		return false
	for uid in _selected_ids():
		var st: Dictionary = state.unit_state.get(str(uid), {})
		var spent := float(st.get("mp_spent", 0.0))
		if spent > 0.01 and spent < state.effective_ma(str(uid)) - 0.001:
			return true
	return false


func _select_would_abandon_move(hx: String) -> bool:
	if not _selected_move_unfinished():
		return false
	if hx == selected_hex:
		return false
	if _reachable_all.has(hx):
		return false
	if _overrun_targets.has(hx):
		return false
	return true


## 空袭次数用标记横排：本回合剩几次就摆几个，打一次少一个。
func _refresh_air_marks(count: int, side := "") -> void:
	if air_marks == null:
		return
	for c in air_marks.get_children():
		air_marks.remove_child(c)
		c.queue_free()
	var marker_side := side if side != "" else str(state.active_side)
	var marker: Texture2D = air_markers.get(marker_side, null)
	# 1.9b：顶栏不能只按“剩余枚数”重复画正牌。拆分后要把已拆分子
	# 用作品声明的 2 点/1 点子贴图排在正牌后面，玩家一眼能看出 4 点已变成两枚。
	var bd_count := 0
	if state != null and state.has_method("air_breakdown_left"):
		bd_count = clampi(int(state.air_breakdown_left(marker_side)), 0, count)
	var regular_count := maxi(0, count - bd_count)
	var bd_marker: Texture2D = air_breakdown_markers.get(marker_side, marker)
	for i in count:
		var tex: Texture2D = bd_marker if i >= regular_count else marker
		if tex != null:
			var t := TextureRect.new()
			t.texture = tex
			t.custom_minimum_size = Vector2(14, 14)
			t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			t.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			t.mouse_filter = Control.MOUSE_FILTER_IGNORE
			air_marks.add_child(t)
		else:
			var m := Label.new()
			m.text = "机"
			m.add_theme_font_size_override("font_size", 10)
			m.add_theme_color_override("font_color", Color(0.82, 0.76, 0.62))
			m.mouse_filter = Control.MOUSE_FILTER_IGNORE
			air_marks.add_child(m)
	if air_chip != null:
		air_chip.visible = count > 0
		air_chip.custom_minimum_size = Vector2(maxf(26.0, 8.0 + float(count) * 15.0), 26.0)


func _on_air_chip_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		if _air_mode:
			_exit_air_mode()
			return
		# AFB 1.9b：增援阶段没有目标可点，空军按钮直接开同一张“可用空军”窗拆分。
		if _air_split_pending_side() != "":
			_toggle_air_split_window()
			return
		# 顶栏仍可显示本回合还剩几枚，但只有当前阶段允许空袭时才点得开。
		if not _air_chip_clickable:
			return
		_start_air_mode()


## 1.6b：轮到谁，谁先花自己剩下的标记；若对方是德军且作品允许插入，就把德军
## 那几枚交给本地操作德军的人，点一下即可打断当前一方的阶段。
func _air_side() -> String:
	if state == null or state.game_over or state.profile == null:
		return ""
	# 1.6b 插入态由裁判锁定：只有插入方还能动手，原行动方的空军栏也收起。
	if _is_net() and not _net_interrupt.is_empty():
		var locked := str(_net_interrupt.get("side", ""))
		return locked if _is_human_side(locked) else ""
	var active := str(state.active_side)
	# 作品把行动方炮击阶段的空军并进炮击窗时（INS 1.11 / ROS 1.6e），
	# 顶栏留给德军这类插入方，不能因为行动方还有空袭余量就占掉插入入口。
	var active_merged := _air_goes_with_barrage(active)
	if not active_merged and _is_human_side(active) and state.air_remaining(active) > 0 \
			and _air_phase_allows(active):
		return active
	var other := str(state.other_side(active))
	var interrupt_side: String = str(state.profile.air_strike_interrupt_side())
	if interrupt_side == "" or other != interrupt_side:
		return ""
	if not _is_human_side(interrupt_side):
		return ""
	if state.air_remaining(interrupt_side) <= 0:
		return ""
	if not _air_phase_allows(interrupt_side):
		return ""
	return interrupt_side


func _air_phase_allows(side: String) -> bool:
	if state == null or state.profile == null:
		return false
	return state.profile.air_strike_phases(side).has(state.phase_key())


## 1.11：作品要求炮击先全点名再结算时，同一阶段的空军已经并进炮击窗
## （「可用炮兵\空军」）里一起点名，顶栏就不再另开一条独立空袭入口，免得同一格
## 出现“空袭先结算、火炮后补”的顺序问题。
func _air_goes_with_barrage(side: String) -> bool:
	if state == null or state.profile == null:
		return false
	if not state.profile.barrage_declaration_required():
		return false
	# 只有行动方自己的空袭会并进本阶段炮击窗；非行动方（德军 1.6b 插入）
	# 走顶栏空军栏，绝不能被当成“已并入炮击”而失去入口。
	if side != str(state.active_side):
		return false
	var key := state.phase_key()
	return state.profile.barrage_phases(side).has(key) \
		and state.profile.air_strike_phases(side).has(key)


func _air_phase_hint(side: String) -> String:
	if state == null or state.profile == null:
		return ""
	var names: Array = []
	for id in state.profile.air_strike_phases(side):
		names.append(state.profile.phase_label(str(id)))
	return "/".join(names)


## AFB 1.9b：增援阶段的空军入口不是“点目标格”，而是先点顶栏空军按钮，
## 打开拆分窗决定这一回合拆几枚正牌。返回还有拆分待决定的行动方，否则空串。
func _air_split_pending_side() -> String:
	if state == null or state.profile == null or state.phase_key() != "reinforcement" \
			or state.setup_active or state.dz_active:
		return ""
	if not state.profile.has_method("air_breakdown_limit") or state.barrage == null:
		return ""
	var side := str(state.active_side)
	if not _side_can_see(side) or int(state.air_remaining(side)) <= 0:
		return ""
	if bool(state.barrage.air_split_set.get(side, false)):
		return ""
	if _air_split_closed.has("%d/%s" % [int(state.turn), side]):
		return ""
	return side if int(state.air_split_max(side)) > 0 else ""


func _toggle_air_split_window() -> void:
	var side := _air_split_pending_side()
	if side == "" or air_pick_window == null:
		return
	# 同一张可用空军窗：再点一次顶栏就是收起，不再另开数量行小窗。
	if air_pick_window.visible and _air_pick_split:
		_close_air_pick()
		_refresh()
		return
	_open_air_pick(side, "")
	_air_split_user_open = true
	_refresh()


func _exit_air_mode() -> void:
	if not _air_mode:
		return
	var interrupted_side := _air_for
	var was_interrupt := _is_net() and interrupted_side != "" and state != null \
		and interrupted_side != str(state.active_side)
	_air_mode = false
	_air_targets.clear()
	_air_for = ""
	_air_resume = {}
	_air_batch_after = {}
	_air_step_after = {}
	_close_air_pick()
	mode = "normal"
	board.mode = "normal"
	board.clear_selection_highlights()
	board.queue_redraw()
	# 1.6b：退出空袭模式就把行动权还给苏军；空袭额度用完时裁判已自动放开。
	var still_open := not _net_interrupt.is_empty() \
		and str(_net_interrupt.get("side", "")) == interrupted_side
	if was_interrupt and (still_open or _net_interrupt_requested == interrupted_side):
		_net_submit("air_interrupt_end", {})
		_net_interrupt_requested = ""
	_refresh()


func _start_air_mode(for_side := "") -> void:
	if state == null or state.game_over:
		return
	var use_side := for_side if for_side != "" else _air_side()
	if use_side == "":
		_note("无空袭", "本回合没有可用的空袭标记")
		return
	var interrupting := use_side != str(state.active_side)
	# 1.6b：非行动方点空军栏先把裁判切到插入态，锁住原行动方，再进空袭选目标。
	if interrupting and _is_net():
		if not _net_submit("air_interrupt_begin", {}):
			return
		# 客机提交后裁判确认视图是异步回来的，不能立刻要求 _net_interrupt 已更新；
		# 先记住这笔插入请求，等本机空袭模式退出时补发/核对 air_interrupt_end。
		_net_interrupt_requested = use_side
	var targets: Array = state.air_targets(use_side)
	# 1.9: already-named strikes on a hex stay clickable until the batch runs out.
	for hx in state.air_pending_hexes():
		if not targets.has(hx):
			targets.append(hx)
	if targets.is_empty():
		if interrupting and _is_net() and not _net_interrupt.is_empty():
			_net_submit("air_interrupt_end", {})
		_note("无空袭", "没有可打击的目标")
		return
	_air_mode = true
	_air_for = use_side
	_air_batch_after = {}
	_air_step_after = {}
	_close_air_pick()
	_air_targets = targets
	mode = "air"
	_combat_previews.clear()
	# 插入式空袭（1.6b）：先记下被打断的那一方正选着什么，结算完原样还回去。
	_air_resume = {}
	if use_side != str(state.active_side):
		_air_resume = {
			"hex": selected_hex,
			"units": selected_units.duplicate(),
			"unit": selected_unit,
			"expand": stack_expanded,
		}
	barrage_target = ""
	barrage_candidates.clear()
	barrage_picked.clear()
	barrage_air_picks.clear()
	selected_hex = ""
	selected_units.clear()
	stack_all.clear()
	selected_unit = ""
	stack_expanded = false
	board.clear_selection()
	panel.visible = false
	var highlights := _air_target_highlights()
	board.set_highlights(highlights)
	board.mode = "air"
	board.queue_redraw()
	_refresh()


func _resolve_air_target(hx: String) -> void:
	var use_side := _air_for if _air_for != "" else str(state.active_side)
	# 1.9 点名：这一格还没定下要挨几枚，先问枚数再掷第一枚。
	if state.air_committed_left(hx) <= 0:
		_open_air_pick(use_side, hx)
		return
	if _is_net():
		# 已点名批次的后续枚数也交给裁判结算，避免本机空袭骰与裁判分叉。
		if _air_pick_stays_open():
			var panel_open := air_pick_window != null and air_pick_window.visible \
				and _air_pick_side == use_side and not _air_pick_split
			if panel_open:
				_air_pick_busy = true
				_refresh_air_pick_state()
			if not _net_submit("air_strike", {"target": hx}):
				if panel_open:
					_air_pick_busy = false
					_refresh_air_pick_state()
				return
			return
		_net_submit("air_strike", {"target": hx})
		_exit_air_mode()
		return
	var d: Dictionary = state.resolve_air_strike(use_side, hx)
	if not bool(d.get("ok", false)):
		_note("空袭失败", str(d.get("reason", "目标无效")))
		_exit_air_mode()
		return
	# 1.10a：多单位格先让玩家点选减损单位，点完再出结果卡。
	var kill: Dictionary = d.get("kill", {})
	var kill_choice: Dictionary = kill.get("choice", {}) if kill is Dictionary else {}
	var step_choice: Dictionary = d.get("step_choice", {}) if d.get("step_choice", {}) is Dictionary else {}
	if not kill_choice.is_empty() or not step_choice.is_empty():
		_br_choices = []
		if not kill_choice.is_empty():
			_br_choices.append({"slot": "kill", "pending": kill_choice, "holder": d, "target": hx})
		if not step_choice.is_empty():
			_br_choices.append({"slot": "step", "pending": step_choice, "holder": d, "target": hx})
		_air_step_after = {"hx": hx, "d": d, "use_side": use_side,
			"resume": _air_resume.duplicate()}
		_air_resume = {}
		_sl_then = "air"
		_open_step_loss_choice()
		return
	_show_result("空袭", d, "barrage")
	var resume := _air_resume.duplicate()
	_finish_air_strike_flow(use_side, hx, resume)


## 空袭的减损点选落定后，回到原来的出卡与空袭态恢复。
func _air_after_choice() -> void:
	var a := _air_step_after
	_air_step_after = {}
	_sl_then = "barrage"
	if a.is_empty():
		return
	var d: Dictionary = a["d"]
	if bool(a.get("batch", false)):
		# 多枚批次：这一枚的减损点选完成后，继续下一枚。
		if _air_batch_after.is_empty():
			return
		_air_batch_after["results"].append(d)
		_resolve_air_batch_next()
		return
	_show_result("空袭", d, "barrage")
	var resume: Dictionary = a.get("resume", {})
	_finish_air_strike_flow(str(a.get("use_side", "")), str(a.get("hx", "")), resume)


func _primary_unit(ids: Array, preferred: String = "") -> String:
	if ids.is_empty():
		return ""
	if preferred != "" and ids.has(preferred):
		return preferred
	var sorted := ids.duplicate()
	sorted.sort_custom(func(a, b): return state.printed_attack(a) > state.printed_attack(b))
	return str(sorted[0])


## 窗口仍列出整个堆叠。作品可让不同移动方式的单位分组选取。
func _movement_group(uid: String) -> String:
	if uid == "" or not _is_move_phase() or not state.profile.has_method("movement_group"):
		return ""
	return state.profile.movement_group(state, uid)


## 载具整组移动的领队（FJ：卡车；普通单位就是自己）。
func _movement_lead(uid: String) -> String:
	if uid == "" or not _is_move_phase() or state.profile == null \
			or not state.profile.has_method("movement_lead"):
		return uid
	return str(state.profile.movement_lead(state, uid))


## 点堆叠时是否跳过这枚：本阶段已动完/MP 用完，或被专规/渡口/Polder 等
## 规则明确禁止移动。载具与乘员是一枚棋子，按领队判断，避免把已动卡车
## 留下、只选中乘员。
func _move_selection_blocked(uid: String) -> bool:
	if state == null:
		return true
	var lead := _movement_lead(uid)
	if lead != uid:
		return state.movement_block_reason(lead) != ""
	return state.movement_block_reason(uid) != ""


## 移动/进击阶段普通点堆只自动选中还能动的单位；已动和不可动的仍在
## stack_all 里显示成灰行，玩家仍可手动点选查看。
func _is_phased_move() -> bool:
	return state != null and (state.phase == GameState.Phase.MOVEMENT \
		or state.phase == GameState.Phase.EXPLOITATION)


## 真正执行移动的算子：载具组只提交领队，乘员由 on_arrival 跟随。
func _selected_move_ids() -> Array:
	var ids := _selected_ids()
	if not _is_move_phase() or state.profile == null \
			or not state.profile.has_method("movement_leads"):
		return ids
	var leads: Array = state.profile.movement_leads(state, ids)
	return leads if not leads.is_empty() else ids


## 整组一起选/一起放：FJ 卡车与乘员。
func _movement_bundle(uid: String) -> Array:
	if uid == "" or not _is_move_phase() or state.profile == null \
			or not state.profile.has_method("movement_bundle"):
		return [uid]
	var bundle: Array = state.profile.movement_bundle(state, uid)
	return bundle if not bundle.is_empty() else [uid]


## 行军动画画哪一枚：卡车整组画乘员，卡车缩略仍贴在其移动力位置。
func _movement_display_uid(uid: String) -> String:
	if uid == "" or not _is_move_phase() or state.profile == null \
			or not state.profile.has_method("movement_display"):
		return uid
	var shown := str(state.profile.movement_display(state, uid))
	return shown if shown != "" else uid


## 盘面缩略：host uid -> [{uid, anchor}]。作品不定义时为空。
func _carried_badges() -> Dictionary:
	if state == null or state.profile == null or not state.profile.has_method("carried_badges"):
		return {}
	return state.profile.carried_badges(state)


## 字母入场区只在道路行军/移动阶段开“入场单位窗口”。
func _entry_window_phase() -> bool:
	return state != null and (state.phase == GameState.Phase.ROAD_MARCH \
		or state.phase == GameState.Phase.MOVEMENT)


## 会打开“入场单位窗口”（默认不选）的格：道路行军/移动阶段的字母入场区，
## 以及可移动阶段里本回合有增援到场、且到场单位还留在落点的增援堆叠。
func _is_entry_pick_hex(hx: String) -> bool:
	if state == null or hx == "":
		return false
	if _entry_window_phase() and state.is_entry_hex(hx):
		return true
	if not (_entry_window_phase() or _is_phased_move()):
		return false
	return state.has_reinforcement_arrival_at(hx, str(state.active_side))


## 道路行军阶段这一枚为什么不能动：给堆叠窗/入场窗置灰与悬浮提示用。
## 空字符串表示可动。movement_block_reason() 负责已道路行军、渡口、Polder
## 等通用禁动；road_march_blockers() 负责 1.12a 的道路/堆叠/DG/断补/距敌。
func _road_march_block_reason(uid: String) -> String:
	if state == null or state.phase != GameState.Phase.ROAD_MARCH:
		return ""
	var reasons: Array = state.road_march_blockers(uid).duplicate()
	var move_reason := str(state.movement_block_reason(uid))
	if move_reason != "" and not reasons.has(move_reason):
		reasons.append(move_reason)
	if reasons.is_empty():
		return ""
	var labels := {
		"road_marched": "本回合已道路行军",
		"no_road": "起点没有道路",
		"dg": "DG",
		"oos": "断补",
		"landed_no_move": "空降当回合不能动",
		"ma_na": "MA 为 Na",
		"stacked": "起点堆叠，且不是入场当回合",
		"too_close_to_enemy": "距敌 3 格内",
		"ferry": "正在维持渡口，不能离开",
		"polder": "Polder 当回合不能动",
		"no_unit": "没有单位",
	}
	var parts: Array = []
	for r in reasons:
		parts.append(str(labels.get(str(r), str(r))))
	return "不可道路行军：" + "、".join(parts)


func _select_hex(hx: String, expand: bool, only_ids: Array = []) -> void:
	_clear_victory_focus()
	if _air_mode:
		_close_air_pick()
	_air_mode = false
	_air_targets.clear()
	_combat_previews.clear()
	barrage_target = ""
	barrage_candidates.clear()
	barrage_picked.clear()
	barrage_air_picks.clear()
	mode = "normal"
	selected_stacks.clear()
	var ids: Array = state.hex_units(hx)
	var shown: Array = ids if _is_solo() else _own_ids(ids)
	# A moving counter keeps its own selection even when it stops on a friendly
	# stack. Expanding to the whole destination stack would hide its remaining MP
	# behind an immobile neighbour and end the move by accident.
	if not only_ids.is_empty():
		var keep := {}
		for uid in only_ids:
			keep[str(uid)] = true
		shown = shown.filter(func(uid): return keep.has(str(uid)))
	# 普通点堆（不是移动落点回选）只自动选中本阶段还能动的单位；
	# 已动完/MP 用完/规则禁动的仍在 stack_all 里显示，但不再自动带进选择。
	var selectable := shown
	if only_ids.is_empty() and _is_phased_move():
		selectable = shown.filter(func(uid): return not _move_selection_blocked(str(uid)))
	selected_hex = hx
	# 字母入场区（印图 A–L）在道路行军/移动阶段开“入场单位窗口”：列全堆、
	# 默认不选。本回合增援到场格（如 5.11 的 C31.09）在可移动阶段同样处理，
	# 让玩家自己挑要离开的单位，不必从全选状态逐个取消。
	entry_pick_open = _is_entry_pick_hex(hx) \
		and not shown.is_empty() and only_ids.is_empty()
	entry_single_pick = entry_pick_open and state.phase == GameState.Phase.ROAD_MARCH
	if entry_pick_open:
		# 入场区/增援堆叠不是普通堆叠：默认不选，由玩家逐枚点选；
		# 道路行军只挑一枚，移动阶段可多选后整批移动。
		selected_units = []
		selected_unit = ""
		stack_expanded = true
	else:
		selected_units = selectable.duplicate()
		var preferred := selected_unit if selectable.has(selected_unit) else ""
		if preferred == "" and not only_ids.is_empty() and selectable.has(str(only_ids[0])):
			preferred = str(only_ids[0])
		selected_unit = _primary_unit(selected_units, preferred)
		if only_ids.is_empty() and selectable.size() > 1 and _movement_group(selected_unit) != "":
			var own := selectable.filter(func(id): return state.unit_side(id) == state.active_side)
			if not own.is_empty():
				selected_unit = _primary_unit(own, preferred)
			var group := _movement_group(selected_unit)
			selected_units = selectable.filter(func(id): return _movement_group(id) == group)
			# 卡车与乘员整组选中后，范围/路径按卡车算；盘面主图仍是乘员。
			if not selected_units.is_empty():
				selected_unit = _movement_lead(selected_unit)
		stack_expanded = expand and shown.size() > 1
	stack_all = shown.duplicate()
	board.selected_hex = hx
	board.selected_hexes.clear()
	board.selected_units = selected_units.duplicate()
	board.selected_unit = selected_unit
	board.selection_color = Color(0.72, 0.40, 0.26) if shown.is_empty() and not ids.is_empty() \
		else Color(1.0, 0.82, 0.25)
	board.target_hex = ""
	board.clear_selection_highlights()
	board.queue_redraw()
	panel.visible = not stack_all.is_empty() and (_peek_hex != "" or not _panel_blocked())
	_update_action_context()
	# 1.15b：维持临时渡口的工兵不能自己走开，选中时把原因说清楚，
	# 免得玩家以为是点不动或者已经动过了。
	if selected_unit != "" and not state.ferry_owned_by(selected_unit).is_empty():
		state.notice = "工兵在维持临时渡口：先「撤本方渡口」才能移动"
	_refresh()


func _select_barrage_target(hx: String) -> void:
	if state == null:
		return
	# 1.6b：已宣布但尚未结算时，不能再改选别的目标格。
	if _is_net() and not _net_pending_barrage.is_empty():
		if _net_pending_barrage_mine():
			_toast("先结算已宣布的炮击")
		return
	# 非行动方点敌格不能开炮击面板：炮击候选属于 active_side，本机只显示
	# 自己可操作的那一侧；裁判也会拒绝，但界面不该先给出可点的假象。
	if not _side_can_see(str(state.active_side)):
		return
	# 1.6e：一格在本阶段结算过一次炮击后就不再接受新的炮击，避免反复点同一格。
	if state.profile != null and state.profile.barrage_declaration_required() \
			and state.barrage_hex_closed(hx):
		_note("该格本阶段已炮击", "%s 本轮的火力已经打过，换目标。" % hx)
		return
	barrage_target = hx
	barrage_candidates = state.barrage_units_for_target(hx, state.active_side)
	# 2.5：离图炮兵不在盘上，和盘上炮兵并进同一张候选列表，结算卡也共用。
	for uid in state.offmap_units_for_target(hx, state.active_side):
		if not barrage_candidates.has(uid):
			barrage_candidates.append(uid)
	barrage_picked.clear()
	barrage_air_picks = _barrage_air_options(hx)
	_combat_previews.clear()
	selected_hex = hx
	selected_units.clear()
	stack_all.clear()
	selected_unit = ""
	stack_expanded = false
	mode = "barrage_target"
	_movement_targets.clear()
	_combat_targets.clear()
	_overrun_targets.clear()
	_reachable_all.clear()
	_reach_field = {}
	_reach_sig = {}
	_reach_fields = {}
	board.range_hexes.clear()
	board.mode = "normal"
	board.selected_hex = ""
	board.selected_units.clear()
	board.selected_unit = ""
	board.target_hex = hx
	board.selection_color = Color(0.72, 0.26, 0.18)
	board.clear_selection_highlights()
	board.queue_redraw()
	panel.visible = true
	_refresh()


## 1.6d：一格每阶段最多 3 发炮击，所以一次最多勾 3 门（作品不限则按候选数）。
func _barrage_pick_cap() -> int:
	var cap := 3
	if state != null and state.profile != null:
		var own := int(state.profile.barrage_max_per_target())
		if own > 0:
			cap = own
	return maxi(1, mini(cap, maxi(1, barrage_candidates.size())))


## 这一格可以并进炮击窗的空军项：INS 1.11 的空袭就是黄圈炮击，和炮兵同一阶段、
## 同一结算顺序；一枚空袭标记算一项，所以这里按剩余枚数一项一项列出来。
func _barrage_air_options(hx: String) -> Array:
	var out: Array = []
	if state == null or state.profile == null or hx == "":
		return out
	if not state.profile.barrage_declaration_required():
		return out
	var side := str(state.active_side)
	if not state.air_can_name(side, hx):
		return out
	for i in state.air_regular_left(side):
		out.append("%s#r%d" % [BARRAGE_AIR, i + 1])
	for j in state.air_breakdown_left(side):
		out.append("%s#b%d" % [BARRAGE_AIR, j + 1])
	return out


## 炮击窗里的空军项：`air_strike` 本身与 `air_strike#…` 都算；`#b` 是拆分子。
func _is_air_pick(id: String) -> bool:
	return id == BARRAGE_AIR or id.begins_with(BARRAGE_AIR + "#")


func _air_pick_is_breakdown(id: String) -> bool:
	return id.begins_with(BARRAGE_AIR + "#b")


## 1.9b：拆分子不能和任何其他空袭打同一格，所以两类不能混选。
func _barrage_pick_conflict(id: String) -> bool:
	if not _is_air_pick(id):
		return false
	var want_breakdown := _air_pick_is_breakdown(id)
	for raw in barrage_picked:
		var other := str(raw)
		if not _is_air_pick(other):
			continue
		if _air_pick_is_breakdown(other) != want_breakdown:
			return true
	return false


func _on_panel_unit(uid: String) -> void:
	_clear_victory_focus()
	if state != null and state.setup_active:
		if not setup_stack_open:
			return
		if state.setup_toggle_unit(uid):
			selected_unit = str(state.setup_selected_unit)
			board.selected_units = state.setup_selected_units.duplicate()
			board.selected_unit = selected_unit
			board.queue_redraw()
			_refresh()
		return
	# 1.11：堆叠栏里点受损那一行 = 补满；刚补满的同一行再点 = 撤销。
	if _repl_unit_can_toggle(uid):
		_repl_flip(uid)
		return
	if barrage_target != "":
		# 已宣布未结算期间名单由裁判锁定，不能增减炮兵/空袭。
		if _is_net() and _net_pending_barrage_mine():
			_toast("炮击已宣布，等结算")
			return
		# 1.6e：炮兵可多选，点一下加进来、再点一下退出去；全部选好再按确认键
		# 一次性依次结算。1.11 的空袭也在这张列表里，一枚标记一项可多选。
		var is_air := _is_air_pick(uid)
		if is_air:
			if not barrage_air_picks.has(uid):
				return
			if not barrage_picked.has(uid) and _barrage_pick_conflict(uid):
				_note("空袭用法", "拆分子不能和其他空袭打同一格（1.9b）")
				return
		elif not barrage_candidates.has(uid):
			return
		if barrage_picked.has(uid):
			barrage_picked.erase(uid)
		else:
			barrage_picked.append(uid)
			# 每格炮击上限只数地上的炮：空袭标记按 1.11 单独算枚数。
			var guns := barrage_picked.filter(func(pick): return not _is_air_pick(str(pick)))
			if guns.size() > _barrage_pick_cap():
				barrage_picked.erase(guns[0])
		_refresh()
		if not is_air and barrage_picked.has(uid):
			_choice_focus(uid)
		else:
			var remain := barrage_picked.filter(func(pick): return not _is_air_pick(str(pick)))
			_choice_focus(str(remain[0]) if not remain.is_empty() else "")
		return
	# 入场区窗口：默认一个都不选；道路行军点一枚只留这一枚，
	# 移动阶段点一枚加一枚，再点同一枚收回，选好可整批移动。
	if entry_pick_open:
		if not stack_all.has(uid):
			return
		if selected_units.has(uid):
			selected_units.erase(uid)
		elif entry_single_pick:
			selected_units = [uid]
		else:
			selected_units.append(uid)
		selected_unit = "" if selected_units.is_empty() else (
			uid if selected_units.has(uid) else _primary_unit(selected_units))
		stack_expanded = true
		board.selected_units = selected_units.duplicate()
		board.selected_unit = selected_unit
		board.queue_redraw()
		_refresh()
		_update_action_context()
		return
	# 战斗阶段点面板只换“看哪一枚”：堆叠全员都参战，增减在指派窗里做。
	var all: Array = stack_all if not stack_all.is_empty() else selected_units.duplicate()
	if state != null and state.phase == GameState.Phase.COMBAT:
		if not all.has(uid):
			return
		selected_unit = uid
		board.selected_unit = uid
		board.queue_redraw()
		_refresh()
		return
	# 移动中（已经起步的堆叠）：点堆叠栏里的某枚就是把它“放下”，
	# 该枚停在当前格并结束移动，余下的继续走。未起步时仍保留原来的勾选增减。
	if state != null and _is_move_phase() \
			and _has_moved_this_phase() and selected_units.size() > 1 \
			and selected_units.has(uid):
		_drop_unit_from_stack(uid)
		return
	# 堆叠窗里点算子 = 从选中里拿掉，再点一次加回来。拿掉的单位在窗里贴图变灰，
	# 这一阶段也不再参与移动/突袭/战斗；最后一枚不让拿掉，否则这格没法操作。
	if not all.has(uid):
		return
	var bundle := _movement_bundle(uid)
	if _is_move_phase() and bundle.size() > 1:
		# 卡车与乘员是一枚移动单位：堆叠栏点哪一枚都整组增减。
		if selected_units.has(uid):
			if selected_units.size() <= bundle.size():
				_toast("至少留一枚")
				return
			for member in bundle:
				selected_units.erase(member)
		else:
			if _movement_group(uid) != _movement_group(selected_unit):
				if _selected_move_unfinished():
					_toast("请先结束当前移动")
					return
				selected_units.clear()
			for member in bundle:
				if all.has(member) and not selected_units.has(member):
					selected_units.append(member)
		selected_unit = _movement_lead(_primary_unit(selected_units, uid))
		stack_expanded = all.size() > 1
		board.selected_units = selected_units.duplicate()
		board.selected_unit = selected_unit
		board.queue_redraw()
		_refresh()
		_update_action_context()
		return
	if not selected_units.has(uid):
		if _movement_group(uid) != _movement_group(selected_unit):
			if _selected_move_unfinished():
				_toast("请先结束当前移动")
				return
			selected_units.clear()
		selected_units.append(uid)
		selected_unit = _primary_unit(selected_units, uid)
	elif selected_units.size() > 1:
		selected_units.erase(uid)
		selected_unit = _primary_unit(selected_units, "")
	else:
		_toast("至少留一枚")
		return
	stack_expanded = all.size() > 1
	board.selected_units = selected_units.duplicate()
	board.selected_unit = selected_unit
	board.queue_redraw()
	_refresh()
	_update_action_context()


func _on_panel_unit_context(uid: String, at: Vector2) -> void:
	# 堆叠窗右键和盘面右键同一套动作；右键主图乘员时也能拿到它所属卡车的下车项。
	if state == null:
		return
	var actions := _rule_actions_for(uid)
	if actions.is_empty():
		return
	_work_rule_actions = actions
	_open_rule_popup(at)


func _drop_unit_from_stack(uid: String) -> void:
	if state == null or uid == "":
		return
	var ids := _selected_ids()
	if not ids.has(uid):
		return
	var bundle := _movement_bundle(uid)
	if ids.size() <= bundle.size():
		_toast("至少留一枚")
		return
	# 放下的单位当场结束移动：MP 记满，之后不再随这堆走。
	# 卡车与乘员是一枚移动单位，放下就整组放下。
	if _is_net():
		if not _net_submit("finish_move", {"unitIds": bundle.duplicate()}):
			return
		for member in bundle:
			selected_units.erase(member)
		if bundle.has(selected_unit):
			selected_unit = _primary_unit(selected_units, "")
		_toast("已放下 %s，停止移动" % state.unit_name(bundle[0]))
		if selected_units.is_empty():
			_clear_move_selection()
			return
		_select_hex(selected_hex, false, selected_units.duplicate())
		return
	state.finish_move(bundle)
	for member in bundle:
		selected_units.erase(member)
	if bundle.has(selected_unit):
		selected_unit = _primary_unit(selected_units, "")
	_toast("已放下 %s，停止移动" % state.unit_name(bundle[0]))
	if selected_units.is_empty():
		_stop_move()
		return
	_select_hex(selected_hex, false, selected_units.duplicate())


func _selected_ids() -> Array:
	if not selected_units.is_empty():
		return selected_units.duplicate()
	if selected_unit != "":
		return [selected_unit]
	return []


func _on_action(action: String, staff_checked := false) -> void:
	if state == null:
		return
	if action == "end" and _resolution_pending():
		_toast("请先完成当前结算")
		return
	if action == "end" and not staff_checked and _can_consult_staff():
		var watch := _victory_watch()
		if not watch.is_empty() and watch.lost <= watch.limit \
				and _staff_alert(Staff.closing_events(state, watch), _on_action.bind("end", true), false):
			return
	if action in ["end", "cancel"]:
		_clear_victory_focus()
	if _is_net() and action == "end":
		if not _net_interrupt.is_empty():
			if str(_net_interrupt.get("side", "")) == local_side:
				# 插入方点“结束”就是放弃剩余空袭，把行动权还给原行动方。
				if _air_mode:
					_exit_air_mode()
				else:
					_net_submit("air_interrupt_end", {})
			else:
				_toast("德军正在插入空袭（1.6b），等它结束")
			return
		if _is_net() and not _net_pending_barrage.is_empty():
			if _net_pending_barrage_mine():
				_toast("先结算已宣布的炮击")
			else:
				_toast("对方已宣布炮击 %s，等待结算" % str(_net_pending_barrage.get("target", "")))
			return
		if state.setup_active:
			_confirm_setup_side()
		else:
			if state.phase == GameState.Phase.REINFORCEMENT:
				if _air_split_pending_side() != "":
					_toast("先用空军按钮决定空袭拆分（1.9b）")
					_refresh()
					return
				if state.profile != null \
						and state.profile.has_method("replacement_need_choice") \
						and bool(state.profile.replacement_need_choice(state, str(state.active_side))):
					_toast("本回合还有补充兵没有用（1.11）")
					_refresh()
					return
				if state.phase == GameState.Phase.REINFORCEMENT and _net_reinf_active() \
						and not _net_decision_data.is_empty() \
						and bool(_net_decision_data.get("mine", false)):
					# 和单人点结束一致：增援还压着就按「全部入场」收尾。
					_reinf_confirm()
					return
			_net_submit("end_phase", {})
		return
	if action == "end":
		if state.setup_active:
			_confirm_setup_side()
			return
		# 1.9b：拆分决定还没落，不能直接结束增援阶段；否则等于默认不拆。
		if state.phase == GameState.Phase.REINFORCEMENT and _air_split_pending_side() != "":
			_toast("先用空军按钮决定空袭拆分（1.9b）")
			_refresh()
			return
		# 1.11：只要还有能用的补充兵，就不能跳过增援阶段。
		if state.phase == GameState.Phase.REINFORCEMENT and not state.setup_active \
				and state.profile != null \
				and state.profile.has_method("replacement_need_choice") \
				and bool(state.profile.replacement_need_choice(state, str(state.active_side))):
			_toast("本回合还有补充兵没有用（1.11）")
			_refresh()
			return
		_end_mode()
		# SCS 4.0a：阶段结束要消灭哪几个超额单位由拥有者自己选，不能由程序挑。
		var pending := _pending_overstack()
		if not pending.is_empty():
			_oss_after = {"side": state.active_side, "turn": state.turn,
				"rseq": state.reinforcement_seq}
			_oss_queue = pending
			_open_overstack_next()
			return
		var rseq := state.reinforcement_seq
		state.end_phase()
		_sync_phase_banner(true)
		if state.reinforcement_seq != rseq:
			_toast(_reinf_text())
		if state.game_over:
			_show_game_over()
		_select_hex("", false)
		if _is_pve() and not state.game_over and state.active_side == ai_side:
			_ai_turn()
		return
	if action.begins_with("engineer_"):
		_start_engineer(action.substr("engineer_".length()))
		return
	if action == "cancel":
		_end_engineer_silent()
		_end_mode()
		setup_stack_open = false
		selected_hex = ""
		selected_units.clear()
		stack_all.clear()
		selected_unit = ""
		stack_expanded = false
		board.clear_selection()
		panel.visible = false
		_refresh()


## 撤回按钮禁用口径：单机看本地撤回栈；联机只看裁判下发的本席 undo 信息，
## 再叠加本机选择态（指派/攻击指派、FJ 防空交接）避免点下去被裁判拒绝。
func _undo_disabled() -> bool:
	if state == null or state.game_over:
		return true
	if _is_net():
		return not _net_undo_available()
	return not state.can_undo() or state.setup_active or _air_aa_hold \
		or _cstage == "assign" or _cstage == "attack"


func _net_undo_available() -> bool:
	if not _is_net() or state == null or state.game_over:
		return false
	if _net_undo_pending or _net_busy:
		return false
	if _cstage == "assign" or _cstage == "attack" or _air_aa_hold:
		return false
	if state.setup_active:
		return false
	return bool(_net_undo_info.get("available", false))


func _net_undo() -> void:
	if not _net_undo_available():
		return
	_net_undo_pending = true
	if not _net_submit("undo", {}):
		_net_undo_pending = false
		_refresh()
		return
	_apply_undo_ui_cleanup()
	_refresh()


## 撤回后的统一界面收尾：清掉待选/超堆叠/选择框/指派态，避免对着已退回
## 的局面继续点不存在的待选（单机与联机共用同一套清理口径）。
func _apply_undo_ui_cleanup() -> void:
	_hide_turn_notice()
	_end_mode()
	# 4.0a 的超堆叠待选只在「结束阶段」这个动作里有意义：撤回已经把状态退回
	# 结算之前，窗口和队列要一起收掉，否则玩家会对着一个不存在的待选继续点。
	_oss_queue.clear()
	_oss_after.clear()
	_oss_pick.clear()
	if _is_net():
		_net_close_choice_card()
		_net_clear_decision_ui()
	else:
		_close_choice()
	_set_cstage("")
	setup_stack_open = false
	selected_hex = ""
	selected_units.clear()
	stack_all.clear()
	selected_unit = ""
	stack_expanded = false
	selected_stacks.clear()
	board.clear_selection()
	panel.visible = false


## 撤回一步：只要这一步没掷过骰子。掷骰会把 GameState 的撤回栈清空，所以这里
## 只需要看栈空不空。联机走裁判命令，由裁判退回权威局面并下发各席视图。
func _undo() -> void:
	_clear_victory_focus()
	if state == null or state.game_over:
		return
	if _is_net():
		_net_undo()
		return
	if _ai_running:
		return
	# 指派阶段可取消；确认指派后攻击已锁定，撤回整阶段也会等价于撤单。
	if _cstage == "assign" or _cstage == "attack":
		return
	if not state.undo():
		return
	_apply_undo_ui_cleanup()
	_refresh()
	_toast("已撤回一步")


## 以棋局、阵营、日期为单位限一次。回复只属于发出请求时的棋盘。
func _opponent_due() -> bool:
	return model_opponent and game_mode=="PVE" and not _is_net() and ai!=null and ai.state==state \
		and state!=null and ai.side==ai_side and ai_side!=player_side \
		and _opponent_checked!=[state.get_instance_id(),state.turn,ai_side] and Opponent.eligible(ai)


func _opponent_decide() -> void:
	if not _opponent_due():
		return
	var commander=ai
	_opponent_checked=[state.get_instance_id(),state.turn,ai_side]
	if not _staff_client.site_managed() and not _staff_client.has_key():
		_opponent_status="未配置模型，本地指挥"
		return
	var frame:=Opponent.new().prepare(commander)
	if frame.is_empty():
		_opponent_status="没有可比较的方案，本地指挥"
		return
	var http:=HTTPRequest.new()
	http.timeout=Opponent.TIMEOUT
	http.max_redirects=0
	http.body_size_limit=65536
	add_child(http)
	_opponent_status="模型选案中"
	_refresh_ai_chip()
	var reply:={}
	if _staff_client.send_opponent(http,frame.facts)==OK:
		var response: Array=await http.request_completed
		if response[0]==HTTPRequest.RESULT_SUCCESS and response[1]==200:
			reply=_staff_client.receive_opponent(response[3])
	http.queue_free()
	if not is_inside_tree() or ai!=commander or state!=commander.state or not _ai_running:
		return
	var ok:=model_opponent and not _is_net() and game_mode=="PVE" and Opponent.apply(commander,frame,reply)
	_opponent_status="模型已选案" if ok else "选案不可用，本地指挥"
	_refresh_ai_chip()


## PVE: play the responder's whole half-turn. It makes one decision per beat,
## ends each phase when it runs out of things to do, and hands the board back
## with a one-line report. The player's own UI stays untouched meanwhile.
func _ai_turn() -> void:
	if _ai_running or ai == null or state == null or state.game_over:
		return
	if state.dz_active:
		_maybe_auto_dz_ai()
		if state.dz_active or state.setup_active:
			if state.setup_active:
				_setup_focus_current()
			_refresh()
			return
	_ai_running = true
	state.set_undo_enabled(false)
	_ai_last_report = ""
	if _opponent_checked!=[state.get_instance_id(),state.turn,ai_side]:
		_opponent_status=""
	ai.begin_half_turn()
	# 算子逐格走过去，而不是一步跳过去：玩家能看清德军这一手在动什么。
	ai.defer_moves = true
	_end_mode()
	_select_hex("", false)
	_refresh()
	var guard := 0
	var wait_key := ""
	var wait_refreshed := false
	while not state.game_over and state.active_side == ai_side and guard < 600:
		if not state.bridge_pending().is_empty():
			await get_tree().process_frame
			continue
		_ai_clear_overstack()
		if _opponent_due():
			await _opponent_decide()
			if not is_inside_tree() or not _ai_running or ai==null or state==null:
				return
			continue
		var r: Dictionary = ai.step()
		# 防空待玩家作答时 AI 停在这一步等，不结束阶段也不重复结算。
		# 这里不能每帧 _refresh：防空窗会被反复重建，玩家按下的炮卡在抬起前
		# 就被换掉，PVE 防守方看起来就是“窗口在、但怎么点都没反应”。
		if bool(r.get("waiting", false)):
			var wp = _planned_air_controller()
			var wk := JSON.stringify(wp.controls().get("pending", {})) if wp != null else ""
			if not wait_refreshed or wk != wait_key:
				wait_key = wk
				wait_refreshed = true
				_refresh()
			await get_tree().process_frame
			continue
		wait_key = ""
		wait_refreshed = false
		guard += 1
		if not ai.pending_combat.is_empty():
			var combat: Dictionary = ai.pending_combat
			ai.pending_combat = {}
			_present_combat_choice("突袭" if bool(combat.get("overrun", false)) else "战斗", combat)
			while not _pending_choice.is_empty() or choice_card.visible:
				await get_tree().process_frame
		var pm: Dictionary = ai.pending_move.duplicate()
		ai.pending_move = {}
		if not pm.is_empty():
			await _ai_walk(str(pm.get("uid", "")), str(pm.get("to", "")))
		if not bool(r.get("acted", false)):
			var rseq := state.reinforcement_seq
			state.end_phase()
			if state.reinforcement_seq != rseq:
				_toast(_reinf_text())
		_refresh()
		if ai_delay > 0.0:
			await get_tree().create_timer(ai_delay).timeout
		else:
			await get_tree().process_frame
	ai.defer_moves = false
	_ai_running = false
	state.set_undo_enabled(true)
	_refresh()
	if state.game_over:
		_show_game_over()
		return
	var rep: String = ai.report()
	_ai_last_report = rep
	_refresh_ai_chip()
	if rep != "":
		_toast("%s · %s" % [state.side_name(ai_side), rep])


## SCS 4.0a：超堆叠要消灭谁由拥有者自己挑（托管/对手代打时取最弱的一批），
## 不能留给 core 按堆叠顺序替它决定。
func _clear_overstack_for(side: String) -> bool:
	var entries: Array = state.overstack_entries(side)
	if entries.is_empty():
		return false
	var acted := false
	for e in entries:
		var ids: Array = (e.get("ids", []) as Array).duplicate()
		ids.sort_custom(func(a, b):
			return state.printed_attack(str(a)) < state.printed_attack(str(b)))
		var picks: Array = []
		for i in int(e.get("excess", 0)):
			if i >= ids.size():
				break
			picks.append(str(ids[i]))
		var r: Dictionary = state.resolve_overstack_choice(str(e.get("hex", "")), side, picks)
		if bool(r.get("ok", false)):
			acted = true
	return acted


func _ai_clear_overstack() -> void:
	_clear_overstack_for(ai_side)



func _ai_walk(uid: String, to_hx: String) -> void:
	if state == null or state.game_over or uid == "" or to_hx == "":
		return
	if not state.unit_state.has(uid) or not state.is_alive(uid):
		return
	var field: Dictionary = state.walk_field(uid)
	var path: Array = state.path_from(field, to_hx) if not field.is_empty() else []
	if path.size() < 2:
		state.move_unit(uid, to_hx)
		return
	board.start_march(uid, path, ai_march_step)
	await board.march_finished
	if state != null and not state.game_over and state.unit_state.has(uid) \
			and state.is_alive(uid):
		state.move_unit(uid, to_hx, field.get("dist", {}))
	board.queue_redraw()


## 走法场的有效期：单位、起点、已花 MP、阶段、回合、行动方任一变化就作废。
func _field_sig(uid: String, origin: String) -> Dictionary:
	var st: Dictionary = state.unit_state.get(uid, {})
	return {
		"uid": uid, "hex": origin,
		"mp": float(st.get("mp_spent", 0.0)),
		"phase": int(state.phase), "turn": int(state.turn),
		"side": str(state.active_side),
	}


func _cached_walk_field(uid: String) -> Dictionary:
	if _reach_field.is_empty() or _reach_sig.is_empty() or state == null:
		return {}
	var st: Dictionary = state.unit_state.get(uid, {})
	if str(_reach_sig.get("uid", "")) != uid:
		return {}
	if str(_reach_sig.get("hex", "")) != str(st.get("hex", "")):
		return {}
	if absf(float(_reach_sig.get("mp", 0.0)) - float(st.get("mp_spent", 0.0))) > 0.001:
		return {}
	if int(_reach_sig.get("phase", -1)) != int(state.phase) \
			or int(_reach_sig.get("turn", 0)) != int(state.turn):
		return {}
	if str(_reach_sig.get("side", "")) != str(state.active_side):
		return {}
	if str(_reach_field.get("start", "")) != str(st.get("hex", "")):
		return {}
	return _reach_field


## 单枚/整堆走法场的短缓存：同一堆叠被反复选中、重绘时不再重跑 Dijkstra。
## 状态版本、阶段、回合、行动方、起点、已花 MP、整堆枚数任一变化就作废。
func _walk_field_cached(uid: String, count: int) -> Dictionary:
	if state == null:
		return {}
	var st: Dictionary = state.unit_state.get(uid, {})
	var sig := _field_sig(uid, str(st.get("hex", "")))
	sig["rev"] = int(state.state_revision)
	sig["count"] = count
	sig["dg"] = bool(st.get("dg", false))
	sig["oos"] = bool(st.get("oos", false))
	var entry: Dictionary = _walk_field_cache.get(uid, {})
	if not entry.is_empty() and (entry.get("sig", {}) as Dictionary) == sig:
		var cached: Dictionary = entry.get("field", {})
		return cached
	var field: Dictionary = state.walk_field(uid, count)
	_walk_field_cache[uid] = {"sig": sig, "field": field}
	return field


func _update_action_context() -> void:
	# 工兵态是独立的一层：选中单位和阶段没变就一直保持，变了就悄悄退掉。
	if _eng_mode:
		if state != null and selected_unit == _eng_uid \
				and state.phase == GameState.Phase.MOVEMENT:
			_paint_engineer()
			return
		_end_engineer_silent()
	_movement_targets.clear()
	_combat_targets.clear()
	_overrun_targets.clear()
	_combat_previews.clear()
	_reachable_all.clear()
	_reach_field = {}
	_reach_sig = {}
	_reach_fields = {}
	board.range_hexes.clear()
	mode = "normal"
	board.mode = "normal"
	if state == null or selected_unit == "" \
			or state.unit_side(selected_unit) != state.active_side:
		board.set_highlights({})
		board.combat_hexes = []
		board.overrun_hexes = []
		return
	var highlights := {}
	if state.phase == GameState.Phase.MOVEMENT or state.phase == GameState.Phase.EXPLOITATION \
			or state.phase == GameState.Phase.ROAD_MARCH:
		var origin := str(state.unit_state.get(selected_unit, {}).get("hex", ""))
		# 整堆按共同可达格铺范围。只按领头算子铺会出现“绿格点下去没反应”：
		# 堆里 MA 小的那一枚到不了，move_stack 的整堆校验就会拒绝。
		# 单枚时这就是它自己的完整范围，不受影响。
		var ids := _selected_move_ids()
		# 1.12a：道路行军只能一枚一枚走。多选时既不铺道路行军范围，也不执行；
		# 玩家要动哪一枚，就在堆叠栏里只留那一枚（入场窗本身一次只选一枚）。
		if state.phase == GameState.Phase.ROAD_MARCH and ids.size() > 1:
			board.set_highlights(highlights)
			board.combat_hexes = []
			board.overrun_hexes = []
			return
		var fields := {}
		var reach := {}
		var first := true
		for uid in ids:
			var uf: Dictionary = _walk_field_cached(str(uid), ids.size())
			fields[str(uid)] = uf
			var d: Dictionary = uf.get("dist", {}) as Dictionary
			if d.is_empty():
				reach = {}
				break
			if first:
				reach = d.duplicate()
				first = false
			else:
				for h in reach.keys():
					if not d.has(h):
						reach.erase(h)
		# 堆里只要有一枚这阶段动不了，就整堆不铺范围；玩家可在堆叠栏放下它再走。
		if reach.is_empty():
			board.set_highlights(highlights)
			board.combat_hexes = []
			board.overrun_hexes = []
			return
		# 1.12a：道路行军不能以堆叠结束。终点已有友军的格不再铺进绿色范围，
		# 免得玩家点上去才收到“不能叠堆”的提示；经过这些格去更远点仍然可以。
		if state.phase == GameState.Phase.ROAD_MARCH:
			for hx in reach.keys():
				if str(hx) != origin and state.stack_count(str(hx), state.active_side) > 0:
					reach.erase(hx)
		_reach_field = fields.get(selected_unit, {})
		_reach_fields = fields
		_reach_sig = _field_sig(selected_unit, origin)
		_reachable_all = reach.duplicate()
		board.range_hexes = reach.duplicate()
		# 整片可达范围只铺淡绿，不再给相邻格叠色或画黄色外框；选中环也转绿，
		# 免得移动状态下还留着黄色框。
		board.selection_color = BoardView.MOVE_SELECT_COLOR
		for nb in HexGrid.neighbors(origin):
			if reach.has(nb):
				_movement_targets.append(nb)
		# 道路行军不触发 overrun：1.12b 只沿道路走，冲突另算。
		if state.phase != GameState.Phase.ROAD_MARCH:
			for hx in state.overrun_targets_for(selected_unit):
				if not _overrun_targets.has(hx):
					_overrun_targets.append(hx)
					highlights[hx] = Color(0.80, 0.24, 0.14, 0.22)
		mode = "move"
	elif state.phase == GameState.Phase.COMBAT:
		# 选堆叠阶段只亮“能打哪些格”，不预判战果：战力比与战果列只在点开
		# 指派进攻单位窗后才出现，和参战名单一起看。
		if selected_stacks.size() > 1:
			for hx in _combat_targets_for_stacks():
				var atk := _attackers_from_stacks(hx)
				if atk.is_empty():
					continue
				_combat_targets.append(hx)
				highlights[hx] = Color(0.96, 0.40, 0.18, 0.45)
		else:
			for uid in _selected_ids():
				for hx in state.combat_targets_for(uid):
					if _combat_targets.has(hx):
						continue
					# 预判只算当前选中堆叠的参战单位，战力比要与实际结算一致。
					var atk_single := _combat_attackers(hx)
					if atk_single.is_empty():
						continue
					if state.forecast_combat(hx, atk_single).is_empty():
						continue
					_combat_targets.append(hx)
					highlights[hx] = Color(0.96, 0.40, 0.18, 0.45)
		mode = "combat"
	board.combat_hexes = _combat_targets.duplicate() if mode == "combat" else []
	board.set_highlights(highlights)
	board.mode = mode
	board.overrun_hexes = _overrun_targets.duplicate()


## 当前剧本的援军按回合汇总：轨道格摆算子图面，点格看该回合全部算子。
func _track_reinf() -> Dictionary:
	var out := {}
	if state == null:
		return out
	var batches = state.scenario.get("reinforcements", [])
	if not batches is Array:
		return out
	var sides: Array = state.profile.side_ids() if state.profile != null else []
	for r in batches:
		if not r is Dictionary:
			continue
		var t := int(r.get("turn", 0))
		var side := str(r.get("side", ""))
		if not sides.has(side) or t <= 0:
			continue
		var units: Array = r.get("units", [])
		if units.is_empty():
			continue
		var d: Dictionary = out.get(t, {})
		var key_u := side + "_units"
		var arr: Array = d.get(key_u, [])
		for u in units:
			if not u is Dictionary:
				continue
			var uid := str(u.get("unitId", ""))
			if uid != "" and not arr.has(uid):
				arr.append(uid)
		d[key_u] = arr
		out[t] = d
	# 1.7 重建回场的单位按它回来的回合挂到轨道上，和援军一起看。
	if state.profile != null:
		var recs = state.profile.get("reconstructions")
		if recs is Array:
			for r in recs:
				if not r is Dictionary:
					continue
				var t := int(r.get("turn", 0))
				var side := str(r.get("side", ""))
				var uid := str(r.get("id", ""))
				if t <= 0 or uid == "" or not sides.has(side):
					continue
				var d: Dictionary = out.get(t, {})
				var key_u := side + "_units"
				var arr: Array = d.get(key_u, [])
				if not arr.has(uid):
					arr.append(uid)
				d[key_u] = arr
				out[t] = d
	return out


## 点回合记录轨的格子：这张卡按方摆该回合的算子图面。
func _on_turn_cell_clicked(turn: int) -> void:
	if state == null:
		return
	_open_track_window(turn, _track_reinf().get(turn, {}))


## 进击阶段：带黄色 Exploit 条、不在起始 EZOC、也还有 MP 的本方单位才亮小点。
func _exploit_ready_hexes() -> Array:
	var out: Array = []
	if state == null or state.phase != GameState.Phase.EXPLOITATION:
		return out
	# ROS 1.8 / 通规：天气禁止进击时，整阶段没有绿范围，也不该亮黄点。
	if state.profile != null and not state.profile.exploitation_allowed(state.weather):
		return out
	for uid in state.unit_state:
		if not state.is_alive(uid) or state.unit_side(uid) != state.active_side:
			continue
		if not bool(state.unit_def(uid).get("exploit", false)):
			continue
		if state.cannot_exploit(uid):
			continue
		if bool(state.unit_state[uid].get("start_in_ezoc", false)):
			continue
		if int(state.unit_state[uid].get("no_move_turn", -1)) == state.turn:
			continue
		if state.effective_ma(uid) - float(state.unit_state[uid].get("mp_spent", 0.0)) <= 0.0:
			continue
		var hx := str(state.unit_state[uid].get("hex", ""))
		if hx != "" and not out.has(hx):
			out.append(hx)
	return out


## 战斗阶段的多堆叠选择：点第二处己方堆叠默认加选，再点同一处才取消，
## 选中的每处都会在盘上圈出来；共同相邻的目标格才亮红。
func _toggle_combat_stack(hx: String, additive := true) -> void:
	if selected_stacks.has(hx):
		selected_stacks.erase(hx)
	elif additive:
		selected_stacks.append(hx)
	else:
		selected_stacks = [hx]
	if selected_stacks.is_empty():
		selected_hex = ""
		selected_units.clear()
		stack_all.clear()
		selected_unit = ""
		stack_expanded = false
		board.clear_selection()
		panel.visible = false
		_update_action_context()
		_refresh()
		return
	selected_hex = str(selected_stacks[selected_stacks.size() - 1])
	var union: Array = []
	for stack in selected_stacks:
		for uid in _own_ids(state.hex_units(str(stack))):
			union.append(uid)
	selected_units = union
	stack_all = union.duplicate()
	selected_unit = _primary_unit(union, selected_unit)
	stack_expanded = selected_stacks.size() == 1
	board.selected_hex = selected_hex
	board.selected_hexes = selected_stacks.duplicate()
	board.selected_units = union.duplicate()
	board.selected_unit = selected_unit
	board.target_hex = ""
	panel.visible = true
	_update_action_context()
	if selected_stacks.size() > 1 and _combat_targets.is_empty():
		_toast("这几处堆叠旁边没有能打的敌格")
	_refresh()


## 所有选中堆叠都能进攻的敌格（交集）。点一处堆叠先亮它能打的敌格；再点第二处，
## 只留两处都能打的那些——共同进攻不了就一个都不亮，玩家一眼能看出这两堆配不上。
## 参战名单仍只取真正相邻、能打的那几枚。
func _combat_targets_for_stacks() -> Array:
	var out: Array = []
	if selected_stacks.is_empty():
		return out
	for nb in HexGrid.neighbors(str(selected_stacks[0])):
		if state.enemy_units_at(nb, state.active_side).is_empty():
			continue
		var shared := true
		for stack in selected_stacks:
			if _stack_attackers(str(stack), nb).is_empty():
				shared = false
				break
		if shared:
			out.append(nb)
	return out


## 参战单位只从选中的堆叠里出，别的友军不会自动加入。
func _attackers_from_stacks(hx: String) -> Array:
	var out: Array = []
	for stack in selected_stacks:
		for uid in _stack_attackers(str(stack), hx):
			out.append(uid)
	return out


## 一格里能打 hx 的单位：炮兵与已攻击过的不算。
## 7.2e：印刷攻击力 0 的单位可以跟着同格的非 0 单位一起进攻，只分摊损失、
## 不提供攻击力；整堆都没有非 0 单位时不能进攻。
func _stack_attackers(stack: String, hx: String) -> Array:
	var out: Array = []
	if not state.hexes.has(stack):
		return out
	var has_printed := false
	for uid in _own_ids(state.hex_units(stack)):
		if state.is_artillery(uid):
			continue
		if bool(state.unit_state[uid].get("attacked", false)):
			continue
		if not state.can_attack_from(uid, hx):
			continue
		if state.printed_attack(uid) > 0:
			has_printed = true
		out.append(uid)
	if not has_printed:
		return []
	return out


## 结算/预判都用这一份参战名单：多堆叠用选中的格，单堆叠用当前选中单位所在格。
## 不再把邻格友军一起算进去，保证预判的战力比就是实际结算的那一份。
func _combat_attackers(hx: String) -> Array:
	if not selected_stacks.is_empty():
		return _attackers_from_stacks(hx)
	if selected_unit == "":
		return []
	var origin := str(state.unit_state.get(selected_unit, {}).get("hex", ""))
	if origin == "":
		return []
	return _stack_attackers(origin, hx)


## 双击：沿路径逐格走到落点就停（不再要求停下来继续选着）。
func _march_to(hx: String) -> void:
	await _walk_to(hx, true, false)


## 目的地跑到屏幕外时把视野带过去，否则人只看到"点了没反应"（单位在屏外走）。
## 落在安全区内就不动，免得每点一格整张图都跳一下。
func _ensure_visible(hx: String) -> void:
	if board == null or state == null or not state.hexes.has(hx):
		return
	var h = state.hexes[hx]
	var p: Vector2 = board.map_to_screen(Vector2(float(h["cx"]), float(h["cy"])))
	var safe: Rect2 = Rect2(Vector2.ZERO, board.size).grow(-56.0)
	if not safe.has_point(p):
		board.focus_hex(hx)


## 逐格行进到 hx。stop_after=false 时走完仍保持选中，MP 没花完可以接着点。
func _walk_to(hx: String, stop_after: bool, keep_selected := true, staff_checked := false) -> void:
	if state == null or state.game_over or _marching:
		return
	var ids := _selected_move_ids()
	if ids.is_empty():
		return
	var visual_ids := _selected_ids()
	# 1.12a：道路行军不能整堆执行。入场窗一次只选一枚；地图堆叠也必须
	# 先在堆叠栏留下要动的那一枚，否则不铺/不执行道路行军。
	var lead := selected_unit if ids.has(selected_unit) else str(ids[0])
	if state.phase == GameState.Phase.ROAD_MARCH and ids.size() > 1:
		_note("道路行军逐枚", "道路行军只能一枚一枚走：在堆叠栏只留要动的那一枚。")
		return
	# 范围是按 selected_unit 铺的，行进也以它为准；堆叠里别的算子 MA 不同，
	# 拿别人的场判可达会假失败（点了没反应）。卡车组只拿卡车的场。
	var field := _cached_walk_field(lead)
	if field.is_empty():
		field = state.walk_field(lead, ids.size())
	var path: Array = state.path_from(field, hx)
	if path.size() < 2:
		_note("无法移动", "该格不在当前可达范围；移动范围已按整堆共同可达格重铺。")
		return
	var lead_dist: Dictionary = field.get("dist", {})
	var dists := {}
	if ids.size() > 1:
		# 整堆必须一起进：先确认每枚都走得到。容量不在这里预判——满堆叠格可以停，
		# 进入后的超堆叠由移动/进击阶段末结算。
		for uid in ids:
			var uid_s := str(uid)
			var f: Dictionary = _reach_fields.get(uid_s, {})
			if f.is_empty():
				f = state.walk_field(uid_s, ids.size())
			var d: Dictionary = f.get("dist", {})
			if not d.has(hx):
				_pending_hex = ""
				_pending_stop = false
				_note("无法整堆进入", "%s 走不到 %s；先在堆叠栏放下它，或换目标。"
					% [state.unit_name(uid_s), hx])
				return
			# 缓存的可达表可能铺在炸桥/架桥之前：每枚成员都要按当前规则
			# 重验自己的路径，不能只验领队（如 DUKW 能过而普通单位不能）。
			var upath: Array = state.path_from(f, hx)
			if upath.size() < 2 or not state.path_steps_passable(uid_s, upath):
				_pending_hex = ""
				_pending_stop = false
				_note("路线不可通行", "%s 到 %s 的路线上的桥、渡口或地形当前不能通过。"
					% [state.unit_name(uid_s), hx])
				return
			dists[uid_s] = d
	if not staff_checked and _can_consult_staff():
		var alert := Staff.diversion(state, ids, hx, board.victory_marks, _reach_fields, not keep_selected)
		if not alert.is_empty() and _staff_alert([alert], _walk_to.bind(hx, stop_after, keep_selected, true), true):
			return
	_clear_victory_focus()
	if _is_net():
		_net_walk_to(hx, keep_selected, ids, visual_ids, lead)
		return
	# 范围可能是炸桥前铺的；按当前规则逐步重验，别让算子先演到对岸再弹回来。
	# 不能只看 bridge_blocks_move：炸桥格边上若已架起工兵桥/渡口，核心是放行的。
	if not state.path_steps_passable(lead, path):
		_pending_hex = ""
		_pending_stop = false
		_note("路线不可通行", "这条路线上的桥、渡口或地形当前不能通过。")
		return
	_marching = true
	_march_dest = hx
	_stop_after_march = stop_after
	# 逐格行进保留；单击落位这一段走 0.08s/格，长路也不至于让人以为没反应。
	_ensure_visible(hx)
	# 触发器和乘员一起从原格消失，动画只画乘员，卡车缩略贴在其移动力位置。
	board.start_march(_movement_display_uid(lead), path, 0.08 if stop_after else 0.05, visual_ids)
	await board.march_finished
	var end_after := stop_after or _stop_after_march
	_marching = false
	_march_dest = ""
	_stop_after_march = false
	if state == null or state.game_over:
		return
	var ok := false
	if ids.size() > 1:
		ok = state.move_stack(ids, hx, dists)
	elif ids.size() == 1:
		ok = state.move_unit(lead, hx, lead_dist, field)
	if not ok:
		_pending_hex = ""
		_pending_stop = false
		_note("无法移动", "整堆进不去；确认堆里每一枚都走得到目标，或先在堆叠栏放下走不到的那一枚。")
		return
	if end_after:
		# 单击落位：走到这一格就停，不再等第二下。
		# 落位后仍把这枚贴在该格上重铺范围：还有 MA 就接着点下一格，
		# MA 花完就只剩 overrun 目标亮着，都不必再点一次自己。
		_pending_hex = ""
		_pending_stop = false
		selected_hex = hx
		selected_units = visual_ids.duplicate()
		selected_unit = lead
		stack_expanded = false
		if not keep_selected:
			# 双击：走完就收队（旧语义，保留给习惯双击的玩家）。
			_stop_move()
			return
		_select_hex(hx, false, visual_ids)
		return
	# Keep only the counters that actually moved. If they entered a friendly
	# stack, selecting that whole stack would make the next step depend on the
	# immobile neighbours and stop the move prematurely.
	_select_hex(hx, false, visual_ids)
	# MP 已经花完：停下来。
	if _reachable_all.size() <= 1:
		_pending_hex = ""
		_pending_stop = false
		_stop_move()
		return
	# 行进途中点过别的格：落位后接着走，语义跟那一下点击一致。
	if _pending_hex != "" and _pending_hex != hx:
		var next := _pending_hex
		var next_stop := _pending_stop
		_pending_hex = ""
		_pending_stop = false
		if _reachable_all.has(next):
			_walk_to(next, next_stop)
		return
	_pending_hex = ""
	_pending_stop = false


## 联机点格移动：move 必须交给裁判，不能直接改客机镜像或房主裁判状态。
## 客机要等本席视图确认单位已到格，再按单机同样的规则回选落点。
func _net_walk_to(hx: String, keep_selected: bool, ids: Array,
		visual_ids: Array, lead: String) -> void:
	if not _net_move_pending.is_empty():
		return
	if not _net_submit("move", {"target": hx, "unitIds": ids.duplicate()}):
		return
	_net_move_pending = {
		"hex": hx,
		"ids": ids.duplicate(),
		"visual": visual_ids.duplicate(),
		"lead": lead,
		"keep": keep_selected,
	}
	_net_resolve_pending_move()


func _net_resolve_pending_move() -> void:
	if not _is_net() or _net_move_pending.is_empty() or state == null:
		return
	var p: Dictionary = _net_move_pending
	var lead := str(p.get("lead", ""))
	var hx := str(p.get("hex", ""))
	var st: Dictionary = state.unit_state.get(lead, {})
	if str(st.get("hex", "")) != hx:
		return
	_net_move_pending = {}
	if not bool(p.get("keep", true)):
		_net_pending_finish_ids = (p.get("ids", []) as Array).duplicate()
		call_deferred("_net_flush_pending_finish")
		return
	var visual: Array = (p.get("visual", []) as Array).duplicate()
	selected_hex = hx
	selected_units = visual.duplicate()
	selected_unit = lead
	stack_expanded = false
	_select_hex(hx, false, visual.duplicate())


func _net_flush_pending_finish() -> void:
	if not _is_net() or _net_pending_finish_ids.is_empty():
		return
	var ids: Array = _net_pending_finish_ids.duplicate()
	_net_pending_finish_ids = []
	if not _net_submit("finish_move", {"unitIds": ids}):
		return
	_clear_move_selection()


func _clear_move_selection() -> void:
	selected_hex = ""
	selected_units.clear()
	stack_all.clear()
	selected_unit = ""
	stack_expanded = false
	selected_stacks.clear()
	_movement_targets.clear()
	_reachable_all.clear()
	_overrun_targets.clear()
	_combat_targets.clear()
	board.selected_hexes.clear()
	board.clear_selection()
	panel.visible = false
	_refresh()


## 结束这支部队的移动：收起面板与范围，盘面回到只看不动的状态。
func _stop_move() -> void:
	var ids := _selected_ids()
	var move_phase: bool = state != null and (state.phase == GameState.Phase.MOVEMENT \
		or state.phase == GameState.Phase.EXPLOITATION)
	if _is_net():
		if move_phase and not ids.is_empty():
			_net_submit("finish_move", {"unitIds": ids.duplicate()})
		_clear_move_selection()
		return
	if move_phase and not ids.is_empty():
		state.finish_move(ids)
	_clear_move_selection()


## 兼容旧探针/脚本：不开动画，直接落子。
func _move_selected_step(hx: String) -> void:
	var ids := _selected_ids()
	if ids.is_empty():
		return
	if _is_net():
		_net_submit("move", {"target": hx, "unitIds": ids.duplicate()})
		return
	var ok := false
	if ids.size() > 1:
		ok = state.move_stack(ids, hx)
	else:
		ok = state.move_unit(str(ids[0]), hx)
	if not ok:
		_note("无法移动", "该格进不去")
		return
	_select_hex(hx, false, ids)
	if _reachable_all.size() <= 1:
		_stop_move()


func _resolve_combat_target(hx: String) -> void:
	var attackers: Array = _combat_attackers(hx)
	if attackers.is_empty():
		_note("无法攻击", "该格没有可参战部队")
		return
	# 先开指派窗：选参战单位时可以取消；确认指派后才显示预判并进入掷骰。
	_open_assign(hx, attackers)


## 指派阶段只选参加攻击的算子；确认指派前不显示战力比/预判，也允许取消。
func _open_assign(hx: String, attackers: Array) -> void:
	_assign_target = hx
	_assign_all = _combat_assign_candidates(hx, attackers)
	_assign_ids = []
	for uid in attackers:
		var u := str(uid)
		if _assign_all.has(u) and not _assign_ids.has(u):
			_assign_ids.append(u)
	_choice_focus("")
	_set_cstage("assign")
	_peek_hex = ""
	panel.visible = false
	_frame_choice_target(hx)
	board.choice_hexes = [hx]
	board.queue_redraw()
	choice_card.visible = true
	choice_title.text = "%s · 指派进攻单位" % state.side_name(state.active_side)
	choice_sub.visible = false
	choice_note.visible = false
	choice_alt.visible = true
	choice_alt.text = "取消"
	choice_alt.disabled = false
	choice_ok.text = "确认指派"
	choice_ok.disabled = _assign_ids.is_empty()
	_refresh_assign()


## 指派窗列出本次能打到目标的全部己方堆叠：当前选中的堆叠默认参战，
## 周围相邻的堆叠也列出来，由玩家勾选单个算子或点整堆组标决定是否加入。
func _combat_assign_candidates(hx: String, initial: Array) -> Array:
	var stacks: Array = []
	for stack in selected_stacks:
		var s := str(stack)
		if not stacks.has(s) and not _stack_attackers(s, hx).is_empty():
			stacks.append(s)
	if stacks.is_empty() and selected_unit != "":
		var origin := str(state.unit_state.get(selected_unit, {}).get("hex", ""))
		if origin != "" and not _stack_attackers(origin, hx).is_empty() and not stacks.has(origin):
			stacks.append(origin)
	var around: Array = []
	for nb in HexGrid.neighbors(hx):
		var s := str(nb)
		if stacks.has(s) or around.has(s) or not state.hexes.has(s):
			continue
		if _stack_attackers(s, hx).is_empty():
			continue
		around.append(s)
	around.sort()
	stacks.append_array(around)
	var out: Array = []
	for stack in stacks:
		for uid in _stack_attackers(str(stack), hx):
			if not out.has(uid):
				out.append(uid)
	for uid in initial:
		var u := str(uid)
		if not out.has(u) and state.unit_state.has(u) and state.is_alive(u) \
				and not state.is_artillery(u) \
				and not bool(state.unit_state[u].get("attacked", false)) \
				and state.can_attack_from(u, hx):
			out.append(u)
	return out


func _assign_toggle(uid: String) -> void:
	if _cstage != "assign":
		return
	if _assign_ids.has(uid):
		_assign_ids.erase(uid)
	else:
		_assign_ids.append(uid)
	_refresh_assign()
	if choice_card.visible:
		_choice_focus(uid)


## 点组标一次把整堆加入或移出进攻；具体算子仍可单独点选微调。
func _assign_toggle_stack(uid: String) -> void:
	if _cstage != "assign" or uid == "" or not state.unit_state.has(uid):
		return
	var hx := str(state.unit_state[uid]["hex"])
	var group: Array = []
	for x in _assign_all:
		var u := str(x)
		if str(state.unit_state.get(u, {}).get("hex", "")) == hx:
			group.append(u)
	if group.is_empty():
		return
	var all_on := true
	for u in group:
		if not _assign_ids.has(u):
			all_on = false
			break
	if all_on:
		for u in group:
			_assign_ids.erase(u)
	else:
		for u in group:
			if not _assign_ids.has(u):
				_assign_ids.append(u)
	_refresh_assign()
	if choice_card.visible:
		_choice_focus(uid)


## 战后选择窗：把当前点到的单位所在堆叠圈出来；空 uid 或单位不在图上就清掉。
func _choice_focus(uid: String) -> void:
	if board == null:
		return
	var hx := ""
	if state != null and uid != "":
		hx = _choice_unit_hex(uid)
	board.choice_focus_hex = hx
	board.queue_redraw()


func _refresh_assign() -> void:
	_clear_list()
	var order: Array = []
	var by_hex := {}
	for uid in _assign_all:
		var hx := str(state.unit_state[str(uid)]["hex"])
		if not by_hex.has(hx):
			by_hex[hx] = []
			order.append(hx)
		by_hex[hx].append(str(uid))
	var letters := "ABCDEFGH"
	for i in order.size():
		var label := str(letters[i]) if i < letters.length() else str(i + 1)
		_assign_group_row(label, by_hex[order[i]])
	choice_count.text = "%d/%d" % [_assign_ids.size(), _assign_all.size()]
	_combat_previews = {}
	if _cstage == "attack":
		# 已确认指派：显示战力比与预判卡，移除取消入口，等待掷骰。
		var pv: Dictionary = state.preview_combat(_assign_target, _assign_ids)
		if not pv.is_empty():
			_combat_previews[_assign_target] = pv
			odds_label.text = "目标胜算  %s %s" % [_assign_target, _odds_text(pv)]
			odds_pill.visible = true
		else:
			odds_label.text = ""
			odds_pill.visible = false
		_preview_hex = _assign_target
		choice_alt.visible = false
		choice_note.visible = true
		choice_note.text = "已确认指派 · 不可取消"
		choice_ok.text = "掷骰"
		choice_ok.disabled = pv.is_empty()
		_update_preview_card()
	else:
		# 指派阶段：左下胜算条不占位（战力比要开打才算数），改由预判卡逐项写
		# 地形 / 格边 / DRM 与修正后的攻方战力，勾一次单位就重算一次。
		odds_label.text = ""
		odds_pill.visible = false
		_assign_probe = {}
		_assign_probe_hx = ""
		_preview_hex = ""
		choice_alt.visible = true
		choice_alt.text = "取消"
		choice_alt.disabled = false
		choice_note.visible = false
		choice_ok.text = "确认指派"
		var probe: Dictionary = state.preview_combat(_assign_target, _assign_ids)
		choice_ok.disabled = _assign_ids.is_empty() or probe.is_empty()
		_assign_probe = probe
		_assign_probe_hx = _assign_target
		_update_preview_card()
	_place_choice_card()


func _assign_group_row(letter: String, uids: Array) -> void:
	var row_box := PanelContainer.new()
	var rs := _style(Color(0.09, 0.11, 0.14, 0.95), Color(0.20, 0.26, 0.33, 1.0), 4)
	rs.content_margin_left = 3
	rs.content_margin_right = 3
	rs.content_margin_top = 1
	rs.content_margin_bottom = 1
	row_box.add_theme_stylebox_override("panel", rs)
	choice_list.add_child(row_box)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 3)
	row_box.add_child(row)
	var bar := ColorRect.new()
	bar.color = Color(0.878, 0.698, 0.353)
	bar.custom_minimum_size = Vector2(2, 0)
	row.add_child(bar)
	var picked := 0
	for uid in uids:
		if _assign_ids.has(str(uid)):
			picked += 1
	# 组标可点：整堆一起加入/移出进攻；单个算子仍由右侧算子格切换。
	var tag := PanelContainer.new()
	tag.custom_minimum_size = Vector2(22, 0)
	var ts := _style(Color(0.10, 0.12, 0.16, 0.95),
		Color(0.95, 0.72, 0.36) if picked > 0 else Color(0.20, 0.26, 0.33), 3)
	ts.content_margin_left = 1
	ts.content_margin_right = 1
	ts.content_margin_top = 1
	ts.content_margin_bottom = 1
	tag.add_theme_stylebox_override("panel", ts)
	tag.mouse_filter = Control.MOUSE_FILTER_STOP if _cstage == "assign" \
		else Control.MOUSE_FILTER_IGNORE
	if _cstage == "assign":
		tag.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		tag.tooltip_text = "点击整堆加入/移出进攻"
		tag.gui_input.connect(func(e):
			if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT and e.pressed:
				_assign_toggle_stack(str(uids[0])))
	row.add_child(tag)
	var tag_col := VBoxContainer.new()
	tag_col.add_theme_constant_override("separation", 0)
	tag_col.alignment = BoxContainer.ALIGNMENT_CENTER
	tag_col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tag.add_child(tag_col)
	var letter_label := _label(letter, 9, Color(0.62, 0.66, 0.72))
	letter_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	letter_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tag_col.add_child(letter_label)
	var count_label := _label("%d/%d" % [picked, uids.size()], 8, Color(0.95, 0.78, 0.40))
	count_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	count_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tag_col.add_child(count_label)
	var cells := HBoxContainer.new()
	cells.add_theme_constant_override("separation", 2)
	cells.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(cells)
	for uid in uids:
		cells.add_child(_assign_cell(str(uid)))


## 指派格里勾上的单位是亮的，取消的压暗；指派阶段点一下切换，确认后只读。
func _assign_cell(uid: String) -> Control:
	var on := _assign_ids.has(uid)
	var interactive := _cstage == "assign"
	var b := PanelContainer.new()
	b.custom_minimum_size = CHOICE_CELL
	var bs := _style(Color(0.04, 0.06, 0.08, 0.98),
		Color(0.95, 0.72, 0.36) if on else Color(0.145, 0.20, 0.26), 3)
	bs.content_margin_left = 1
	bs.content_margin_right = 1
	bs.content_margin_top = 1
	bs.content_margin_bottom = 1
	b.add_theme_stylebox_override("panel", bs)
	b.mouse_filter = Control.MOUSE_FILTER_STOP if interactive else Control.MOUSE_FILTER_IGNORE
	if interactive:
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.tooltip_text = state.unit_name(uid)
		b.gui_input.connect(func(e):
			if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT and e.pressed:
				_assign_toggle(uid))
	b.modulate = Color(1, 1, 1, 1) if on else Color(0.56, 0.58, 0.63, 0.9)
	var tex: Texture2D = panel._counter_texture(uid) if panel != null else null
	if tex != null:
		var pic := TextureRect.new()
		pic.texture = tex
		pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(pic)
	else:
		var badge := Label.new()
		badge.text = "%d-%d" % [state.printed_attack(uid), state.printed_defense(uid)]
		badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		badge.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		badge.add_theme_font_size_override("font_size", 8)
		badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(badge)
	return b


## 确认参战名单 = 宣布攻击：此后才显示战斗预判的战力比，且不能再取消。
func _confirm_assign() -> void:
	if _cstage != "assign" or _assign_target == "" or _assign_ids.is_empty():
		return
	if state.preview_combat(_assign_target, _assign_ids).is_empty():
		_toast("至少需要 1 个能提供攻击力的参战单位")
		return
	choice_title.text = "%s · 战斗预判" % state.side_name(state.active_side)
	choice_sub.visible = false
	_set_cstage("attack")
	_refresh_assign()


func _commit_assign() -> void:
	if _cstage != "attack":
		return
	var target := _assign_target
	var ids := _assign_ids.duplicate()
	if target == "" or ids.is_empty():
		return
	if _is_net():
		_clear_assign_fields()
		_close_choice()
		_net_submit("combat", {"target": target, "attackers": ids})
		return
	var d: Dictionary = state.roll_combat(target, ids)
	if not bool(d.get("ok", false)):
		var reason := str(d.get("reason", ""))
		_cancel_assign()
		_note("无法攻击", reason)
		return
	_clear_assign_fields()
	choice_card.visible = false
	_choice_focus("")
	# 掷骰即出结果：战果卡先单独摆出来，玩家点它（或点盘面）才进损失/撤退/推进。
	_end_mode()
	_select_hex(target, false)
	_present_combat_choice("战斗", d)


func _present_combat_choice(title: String, d: Dictionary) -> void:
	_pending_choice = d
	_set_cstage("")
	_show_result(title, d, "combat")
	if result_timer != null:
		result_timer.stop()
	result_crt_note.text = "点击卡片继续 → " + _choice_first_step(d)
	result_crt_note.visible = true
	_sync_end_button_state()


## 战果卡底部那句：下一步先由哪一方承受什么。
func _choice_first_step(d: Dictionary) -> String:
	var def_side := state.side_name(state.other_side(state.active_side))
	var atk_side := state.side_name(state.active_side)
	var dl := int(d.get("def_loss", 0))
	var dr := int(d.get("def_retreat", 0))
	var al := int(d.get("atk_loss", 0))
	var ar := int(d.get("atk_retreat", 0))
	if dl > 0 or dr > 0:
		return def_side + "承受战果"
	if al > 0 or ar > 0:
		return atk_side + "承受战果"
	return "战后推进"


func _clear_assign_fields() -> void:
	_assign_target = ""
	_assign_all = []
	_assign_ids = []
	_combat_previews = {}
	_preview_hex = ""
	if preview_card != null:
		preview_card.visible = false
	_place_turn_notice()
	if odds_label != null:
		odds_label.text = ""
	if odds_pill != null:
		odds_pill.visible = false
	if board != null:
		board.choice_hexes.clear()
		board.queue_redraw()


## 指派阶段的取消（按钮 / Esc / 内部复位）：关闭指派窗并保留原来的堆叠选择，
## 不掷骰、不标 attacked/defended。确认指派后进入 attack 阶段，UI 不再提供此入口。
func _cancel_assign() -> void:
	_clear_assign_fields()
	choice_card.visible = false
	choice_note.visible = false
	choice_alt.visible = false
	_set_cstage("")
	_choice_focus("")
	_refresh()


# --------------------------------------------------------- 1.15 工兵
## 工兵作业的壳：进工兵态后盘面只剩「点高亮的格边」，掷骰与成败都出卡片。
func _start_engineer(kind: String, uid := "") -> void:
	if state == null or state.game_over:
		return
	var work_uid := uid if uid != "" else selected_unit
	if work_uid == "":
		return
	if kind == "setup_ferry":
		if not state.setup_active:
			_toast("初设已经结束")
			return
	elif state.phase != GameState.Phase.MOVEMENT:
		_toast("工兵作业只在移动阶段")
		return
	var cands := _engineer_candidates(work_uid, kind)
	if cands.is_empty():
		_toast("这里没有可以作业的格边")
		return
	if work_uid != selected_unit:
		selected_unit = work_uid
		board.selected_unit = work_uid
		board.selected_hex = str(state.unit_state[work_uid]["hex"])
	_eng_mode = true
	_eng_uid = work_uid
	_eng_kind = kind
	_eng_cands = cands
	mode = "engineer"
	board.mode = "engineer"
	_paint_engineer()


## 工兵自己就站在格内时，1.15b 的跨整格渡口要选「一对相对海线」。
## 例：5.4 的 C/307 在 A22.01（五条海线、北边是岸），实体上可以就地摆渡，
## 旧逻辑只在「相邻格是全水格」时给跨整格候选，所以这里补上自身作锚的一支。
func _engineer_self_full_pairs(hx: String) -> Array:
	return state.engineer_self_full_pairs(hx)


## 可选作业边：渡口/桥都要求贴着的这条边是海线且还没有作业。被海线整格围住的
## 水面（Enclosed）架桥时按 1.15c 走「一对相对海线」，等于把整格接成 Full Hex Bridge。
func _engineer_candidates(uid: String, kind: String) -> Array:
	# 作品层可以先给候选格边（FJ 2.9 运河桥）；没有就退回 SCS 1.15 海线桥/渡口。
	if state.profile != null and state.profile.has_method("engineer_candidates"):
		var work_cands: Array = state.profile.engineer_candidates(state, uid, kind)
		if not work_cands.is_empty():
			return work_cands
	return state.engineer_candidates(uid, kind)

func _paint_engineer() -> void:
	var kind := _eng_kind
	# 候选格边的配色要避开印刷海线（浅蓝）与军分界（亮红）：渡口走紫、桥走暖金、
	# 撤渡走砖红，三者互不混淆。
	var fill := Color(0.72, 0.36, 0.92, 0.26)
	var line := Color(0.86, 0.42, 0.96, 0.95)
	if kind == "bridge" or kind == "canal_bridge":
		fill = Color(0.98, 0.86, 0.42, 0.26)
		line = Color(0.99, 0.88, 0.36, 0.96)
	elif kind == "ferry_down":
		fill = Color(0.96, 0.42, 0.34, 0.24)
		line = Color(0.99, 0.46, 0.36, 0.95)
	var highlights := {}
	var marks: Array = []
	for c in _eng_cands:
		highlights[str(c.get("hex", ""))] = fill
		# 跨整格渡口把工兵要下水的那一格也浅浅标出来；它不是点击目标，
		# 点击目标仍然是候选里的对岸格。
		var middle := str(c.get("middle", ""))
		if middle != "" and middle != str(c.get("hex", "")):
			highlights[middle] = Color(fill.r, fill.g, fill.b, 0.14)
		for sp in c.get("spans", []):
			if sp is Array and sp.size() >= 2:
				marks.append({"a": str(sp[0]), "b": str(sp[1]), "col": line})
		# 跨整格渡口再补一条两岸直连的线：玩家看到的是「这岸 → 对岸」，
		# 而不是两条各贴一边的格边。
		if bool(c.get("full_hex", false)):
			var banks: Array = c.get("banks", [])
			if banks.size() == 2:
				marks.append({"a": str(banks[0]), "b": str(banks[1]), "col": line})
	board.range_hexes = {}
	board.set_highlights(highlights)
	board.set_edge_marks(marks)
	board.queue_redraw()


## 退工兵态只清自己的东西，不动别的模式；随后照常重算一次普通动作上下文。
func _end_engineer_silent() -> void:
	_eng_mode = false
	_eng_uid = ""
	_eng_kind = ""
	_eng_cands = []
	mode = "normal"
	board.mode = "normal"
	board.set_edge_marks([])


func _exit_engineer() -> void:
	_end_engineer_silent()
	_update_action_context()


## 工兵态下的盘面点击：点候选格边就作业；撤渡口时自己的落岸也算候选，
## 只有没有可点候选时才点自己所在格退出。
func _engineer_click(hx: String) -> void:
	var here := str(state.unit_state.get(_eng_uid, {}).get("hex", ""))
	var cand: Dictionary = {}
	for c in _eng_cands:
		if str(c.get("hex", "")) == hx:
			cand = c
			break
	if cand.is_empty():
		if hx == here:
			# 造渡口是新式「工兵格 + 目标格」两击：点工兵所在格只是确认起点，
			# 不退出工兵态；真正落子要点高亮目标格。
			if _eng_kind == "ferry" or _eng_kind == "setup_ferry":
				_toast("已选工兵所在格，再点高亮目标格")
				return
			_exit_engineer()
			_refresh()
			return
		_toast("点高亮的格作业")
		return
	var uid := _eng_uid
	var kind := _eng_kind
	if _is_net():
		if not _net_submit("engineer", {"uid": uid, "kind": kind, "hex": hx}):
			return
		_exit_engineer()
		_refresh()
		return
	if kind == "ferry_down":
		if state.take_down_ferry(int(cand.get("index", -1)), hx, uid):
			_toast("渡口已撤，%s 落岸" % hx)
		else:
			_toast("撤不了这处渡口")
		_exit_engineer()
		_refresh()
		return
	var spans: Array = cand.get("spans", [])
	# 作品层自己的工兵作业（FJ 2.9 运河桥）先执行；通规 1.15 的渡口/架桥
	# 仍走下面的核心分支，保留单机的掷骰结算卡和提示。
	if state.profile != null and state.profile.has_method("engineer_apply") \
			and kind not in ["ferry", "setup_ferry", "ferry_down", "bridge"]:
		var work_result: Dictionary = state.profile.engineer_apply(state, uid, spans, kind)
		if bool(work_result.get("handled", false)):
			if bool(work_result.get("ok", false)):
				_toast("已开始架桥 → %s" % hx)
			else:
				_toast(str(work_result.get("reason", "不能在这里作业")))
			_exit_engineer()
			_refresh()
			return
	if kind == "ferry" or kind == "setup_ferry":
		var rf: Dictionary = state.create_ferry(uid, spans, kind == "setup_ferry")
		if bool(rf.get("ok", false)):
			if bool(cand.get("full_hex", false)):
				var banks: Array = cand.get("banks", [])
				var bank_a := str(banks[0]) if banks.size() > 0 else hx
				var bank_b := str(banks[1]) if banks.size() > 1 else hx
				if kind == "setup_ferry":
					_toast("初设指定渡口 → %s ↔ %s（%s）" % [
						bank_a, bank_b, state.unit_name(uid)])
				else:
					_toast("跨整格渡口已建 → %s ↔ %s（%s 下水摆渡）" % [
						bank_a, bank_b, state.unit_name(uid)])
			else:
				_toast("渡口已建 → %s" % hx)
		else:
			_toast(_eng_reason(str(rf.get("reason", ""))))
		_exit_engineer()
		_refresh()
		return
	# 1.15c：架桥掷一颗骰；成功则单位寄存成桥标，算子从盘面撤下。
	var rb: Dictionary = state.build_bridge(uid, spans)
	if not bool(rb.get("ok", false)):
		_toast(_eng_reason(str(rb.get("reason", ""))))
		_exit_engineer()
		_refresh()
		return
	var built := bool(rb.get("built", false))
	var lines: Array[String] = []
	lines.append(state.unit_name(uid))
	lines.append("架桥掷骰 %d → %s" % [int(rb.get("roll", 0)), "成功" if built else "失败"])
	if built:
		lines.append("桥已建成 → %s" % hx)
	else:
		lines.append("下个移动阶段可再试一次")
	_show_result_card("架桥", lines, [int(rb.get("roll", 0))])
	_exit_engineer()
	_refresh()


func _eng_reason(code: String) -> String:
	match code:
		"not_emplaced":
			return "工兵要贴在这条边上，且本阶段还没动"
		"not_sea_line":
			return "这条边不是海线"
		"work_exists":
			return "这条边上已经有渡口或桥"
		"bridge_hex":
			return "桥格已经是跨水通道，不能再架渡口"
		"not_full_hex":
			return "跨整格渡口要选一对正对的格边"
		"not_engineer":
			return "这枚算子不是造渡口的工兵"
		"not_bridging_unit":
			return "这枚算子不是桥接单位"
		"no_ferry_rule", "no_bridge_rule":
			return "本作没有这项工兵规则"
		"already_tried":
			return "这个移动阶段已经试过架桥"
	return "不能在这里作业"


func _resolve_overrun_target(hx: String) -> void:
	# 6.0b：目标格只有单个守军时，只能由发起格中的一枚单位突袭；多枚
	# 可突袭时让玩家指定，不能按“主单位/最强”自动代选。
	if state.hex_units(hx).size() == 1:
		var cands: Array = state.overrun_single_candidates(selected_hex, hx)
		if cands.is_empty():
			_toast("发起格里没有能突袭该目标的单位")
			return
		if cands.size() > 1:
			_open_overrun_pick(hx, cands)
			return
		_run_overrun(str(cands[0]), hx)
		return
	_run_overrun(selected_unit, hx)


func _open_overrun_pick(hx: String, cands: Array) -> void:
	_orp_target = hx
	_orp_ids = cands.duplicate()
	_orp_pick = ""
	_hide_result_card()
	_peek_hex = ""
	panel.visible = false
	_choice_focus("")
	_set_cstage("overrun_pick")
	_frame_choice_target(hx)
	board.choice_hexes = [hx]
	board.queue_redraw()
	choice_card.visible = true
	choice_title.text = "%s · 选择突袭单位" % state.side_name(state.active_side)
	choice_sub.visible = true
	choice_sub.text = "6.0b：目标只有单个守军，只能出一枚"
	choice_note.visible = true
	choice_note.text = "点一枚算子，再由它执行这次突袭"
	choice_alt.visible = false
	choice_ok.text = "突袭"
	_refresh_overrun_pick()


func _refresh_overrun_pick() -> void:
	_clear_list()
	if choice_count != null:
		choice_count.text = "1/1" if _orp_pick != "" else "0/1"
	var cells := HBoxContainer.new()
	cells.add_theme_constant_override("separation", 3)
	choice_list.add_child(cells)
	for uid in _orp_ids:
		cells.add_child(_orp_cell(str(uid)))
	if choice_ok != null:
		choice_ok.disabled = _orp_pick == ""
	_place_choice_card()


func _orp_cell(uid: String) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 1)
	var on := _orp_pick == uid
	var b := PanelContainer.new()
	b.custom_minimum_size = CHOICE_CELL
	var bs := _style(Color(0.04, 0.06, 0.08, 0.98),
		Color(0.95, 0.72, 0.36) if on else Color(0.145, 0.20, 0.26), 3)
	bs.content_margin_left = 1
	bs.content_margin_right = 1
	bs.content_margin_top = 1
	bs.content_margin_bottom = 1
	b.add_theme_stylebox_override("panel", bs)
	b.mouse_filter = Control.MOUSE_FILTER_STOP
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.tooltip_text = state.unit_name(uid)
	b.gui_input.connect(func(e):
		if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT and e.pressed:
			_orp_pick = uid
			_refresh_overrun_pick()
			_choice_focus(uid))
	v.add_child(b)
	var tex: Texture2D = panel._counter_texture(uid) if panel != null else null
	if tex != null:
		var pic := TextureRect.new()
		pic.texture = tex
		pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(pic)
	var name_lbl := Label.new()
	name_lbl.text = state.unit_name(uid)
	name_lbl.add_theme_font_size_override("font_size", 7)
	name_lbl.add_theme_color_override("font_color",
		Color(0.95, 0.82, 0.58) if on else Color(0.66, 0.70, 0.76))
	name_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(name_lbl)
	return v


func _commit_overrun_pick() -> void:
	if _orp_pick == "":
		return
	var uid := _orp_pick
	var hx := _orp_target
	_orp_target = ""
	_orp_ids = []
	_orp_pick = ""
	_close_choice()
	_set_cstage("")
	_run_overrun(uid, hx)


func _run_overrun(uid: String, hx: String) -> void:
	if _is_net():
		# 联机突袭必须交给裁判掷骰并进入战果待选，不能在本机直接结算。
		_close_choice()
		_end_mode()
		_net_submit("overrun", {"uid": uid, "target": hx})
		return
	var d: Dictionary = state.resolve_overrun(uid, hx, true)
	if not bool(d.get("ok", false)):
		_note("无法突袭", str(d.get("reason", "")))
		return
	_end_mode()
	_select_hex(hx, false)
	_present_combat_choice("突袭", d)


## 1.7b：选中的炮兵里，当前目标按规则可以布设持续炮击（预设炮火）的名单。
func _standing_guns_picked() -> Array:
	var out: Array = []
	if state == null or state.profile == null or barrage_target == "":
		return out
	var fire = state.profile.get("fire_support")
	if fire == null or not fire.has_method("can_place_standing"):
		return out
	for raw in barrage_picked:
		var uid := str(raw)
		if _is_air_pick(uid):
			continue
		if fire.can_place_standing(uid, barrage_target):
			out.append(uid)
	return out


## 1.7b：先按普通炮击结算，再把发射炮的持续炮击标记放进目标格。
func _resolve_standing_barrage() -> void:
	if state == null or barrage_target == "":
		return
	if _is_net() and _net_pending_barrage_mine():
		return
	var target := barrage_target
	var guns := _standing_guns_picked()
	if guns.is_empty():
		_toast("所选炮兵当前不能布设持续炮击")
		return
	if _is_net():
		for uid in guns:
			if not _net_submit("rule_action", {"uid": uid, "op": "placeStanding", "item": target}):
				break
		_end_mode()
		_refresh()
		return
	var fire = state.profile.get("fire_support")
	var results: Array = []
	var reason := ""
	var last_gun := ""
	for uid in guns:
		var res: Dictionary = fire.place_standing(uid, target)
		if bool(res.get("ok", false)):
			results.append(res)
			last_gun = uid
		else:
			reason = str(res.get("reason", ""))
	if results.is_empty():
		_toast(reason if reason != "" else "无法布设持续炮击")
		_refresh()
		return
	_br_target = target
	_br_left = []
	_br_results = results
	_br_last = last_gun
	_br_choices = []
	_barrage_finish()
	_toast("已布设持续炮击标记：%s ×%d" % [target, results.size()])


## 1.6e：这一格的所有炮击先一次性交齐，再按选中顺序依次结算；这一格本阶段
## 到此为止，不再留着一门一门补射的口子。1.11 的空袭是黄圈炮击，同样在这一批
## 里先点名、再和炮兵一起按选中顺序结算。
func _resolve_barrage() -> void:
	if _is_net() and _net_pending_barrage_mine():
		_net_submit("barrage_resolve", {})
		return
	if barrage_target == "":
		return
	if barrage_picked.is_empty():
		_note("未选炮兵", "先在左侧列表选炮或空袭，可多选")
		return
	var target := barrage_target
	var picks := barrage_picked.duplicate()
	if _is_net():
		if _net_barrage_window():
			_net_submit("barrage_begin", {"target": target, "units": picks})
		else:
			_net_submit("barrage", {"target": target, "units": picks})
		return
	var air_picks: Array = []
	var guns: Array = []
	for raw in picks:
		if _is_air_pick(str(raw)):
			air_picks.append(str(raw))
		else:
			guns.append(str(raw))
	var air_regular := 0
	for pick in air_picks:
		if not _air_pick_is_breakdown(str(pick)):
			air_regular += 1
	var air_breakdown := air_picks.size() - air_regular
	# 2.5 的离图炮不走盘上炮兵那一套：不占“已在盘上”的宣布/次数，直接照 2.5 结算。
	var onmap: Array = []
	for g in guns:
		if state.offmap == null or state.offmap.find(g).is_empty():
			onmap.append(g)
	var air_side := str(state.active_side) if not air_picks.is_empty() else ""
	if (not onmap.is_empty() or air_side != "") and state.profile != null \
			and state.profile.barrage_declaration_required():
		var decl: Dictionary = state.declare_barrage(target, onmap, air_side)
		if not bool(decl.get("ok", false)):
			_note("无法炮击", str(decl.get("reason", "目标无效")))
			return
	if not air_picks.is_empty():
		# 1.10/1.11：同一格的所有火力都要在结算第一发之前点名，所以这里先按枚数
		# 一次性登记空袭；之后逐枚 resolve，计数由系统自己递减。
		var air_decl: Dictionary = state.declare_air_strike(str(state.active_side),
			target, air_picks.size(), air_breakdown > 0)
		if not bool(air_decl.get("ok", false)):
			_note("空袭无法加入", str(air_decl.get("reason", "目标无效")))
			return
	_br_target = target
	_br_left = picks.duplicate()
	_br_results = []
	_br_last = ""
	_br_choices = []
	_barrage_pump()


## 1.10a：一发一发地结算；某格有 2 枚以上可减损单位时先停住，等玩家点选再续算。
## 已点名的空袭即使把目标格清空也要按规则结算完（标记已经交出去了），
## 只跳过那些打不到空地的地面炮兵。
func _barrage_pump() -> void:
	while not _br_left.is_empty():
		var gun := str(_br_left.pop_front())
		var is_air := _is_air_pick(gun)
		if not is_air and not _enemy_at(_br_target):
			continue
		var d: Dictionary
		if is_air:
			d = state.resolve_air_strike(state.active_side, _br_target)
			d["air"] = true
		elif state.offmap != null and not state.offmap.find(gun).is_empty():
			d = state.offmap_fire(gun, _br_target)
		else:
			if not state.is_alive(gun) or not state.barrage_targets(gun).has(_br_target):
				continue
			d = state.resolve_barrage(gun, _br_target)
		if bool(d.get("ok", false)):
			_br_results.append(d)
			_br_last = gun
			# 1.8b：多门炮连射时，顶栏弹药按每一发实时递减，不等整张结果卡。
			_refresh_ammo_chip()
		if _collect_step_loss_choices(d):
			_sl_then = "barrage"
			_open_step_loss_choice()
			return
	_barrage_finish()


func _collect_step_loss_choices(d: Dictionary) -> bool:
	var kill: Dictionary = d.get("kill", {})
	if kill is Dictionary and kill.get("choice", {}) is Dictionary \
			and not (kill.get("choice", {}) as Dictionary).is_empty():
		_br_choices.append({"slot": "kill", "pending": kill["choice"],
			"holder": d, "target": _br_target})
	var step_choice: Variant = d.get("step_choice", null)
	if step_choice is Dictionary and not (step_choice as Dictionary).is_empty():
		_br_choices.append({"slot": "step", "pending": step_choice,
			"holder": d, "target": _br_target})
	return not _br_choices.is_empty()


func _barrage_finish() -> void:
	var target := _br_target
	var last_gun := _br_last
	var results := _br_results
	_br_target = ""
	_br_left = []
	_br_results = []
	_br_last = ""
	_br_choices = []
	_sl_pick = ""
	_sl_choice = {}
	_end_mode()
	if results.is_empty():
		_note("无法炮击", "所选炮兵都无法打到该格")
	else:
		_show_barrage_card(target, results)
	_select_hex(str(state.unit_state.get(last_gun, {}).get("hex", target)), false)
	_refresh()


## 多门炮共用一张卡：一门一行，骰条只放主骰（每格每阶段最多 3 发）。
func _show_barrage_card(target: String, results: Array) -> void:
	panel.visible = false
	var lines: Array = []
	var dice: Array = []
	for d in results:
		var rating := int(d.get("rating", 0))
		var mod := int(d.get("mod", 0))
		var roll := int(d.get("roll", 0))
		var outcome := "DG" if bool(d.get("dg", false)) else "—"
		if bool(d.get("step", false)):
			outcome += " · 减损"
		var kill: Dictionary = d.get("kill", {})
		if not kill.is_empty():
			outcome += (" · Kill " + (str(kill.get("unit", "")) if bool(kill.get("hit", false)) else "无"))
		lines.append("%s %d 骰 %d%+d=%d · %s" % [
			"空袭" if bool(d.get("air", false)) else "射击", rating, roll, mod,
			int(d.get("modified", roll + mod)), outcome])
		dice.append(roll)
	var title := "炮击 %s" % target if results.size() == 1 else "炮击 %s ×%d" % [target, results.size()]
	# 1.11：空袭是黄圈炮击，但玩家要能一眼看出这张卡里有没有飞机出力。
	var air_hits := 0
	for d in results:
		if bool(d.get("air", false)):
			air_hits += 1
	if air_hits > 0:
		if air_hits == results.size():
			title = "空袭 %s" % target if results.size() == 1 else "空袭 %s ×%d" % [target, results.size()]
		else:
			title = "炮击/空袭 %s ×%d" % [target, results.size()]
	_show_result_card(title, lines, dice, 2.4 + 0.5 * float(results.size()))


func _end_mode() -> void:
	if _eng_mode:
		_end_engineer_silent()
	var interrupted_side := _air_for
	var was_interrupt := _is_net() and _air_mode and interrupted_side != "" and state != null \
		and interrupted_side != str(state.active_side)
	mode = "normal"
	_air_mode = false
	_air_targets.clear()
	_air_for = ""
	_air_resume = {}
	_air_batch_after = {}
	_air_step_after = {}
	_close_air_pick()
	if was_interrupt:
		if (not _net_interrupt.is_empty() \
				and str(_net_interrupt.get("side", "")) == interrupted_side) \
				or _net_interrupt_requested == interrupted_side:
			_net_submit("air_interrupt_end", {})
			_net_interrupt_requested = ""
	_movement_targets.clear()
	_reachable_all.clear()
	_combat_targets.clear()
	_overrun_targets.clear()
	_combat_previews.clear()
	selected_stacks.clear()
	barrage_target = ""
	barrage_candidates.clear()
	barrage_picked.clear()
	barrage_air_picks.clear()
	if panel != null:
		panel.standing_ready.clear()
	board.mode = "normal"
	board.target_hex = ""
	board.selected_hexes.clear()
	board.clear_selection_highlights()
	board.selected_units = selected_units.duplicate()
	board.selected_unit = selected_unit
	board.queue_redraw()
	panel.refresh()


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


## "苏军 · 补给", but "德军炮击" already names its side, so do not repeat it.
func _phase_chip_text() -> String:
	if state.dz_active:
		if str(state.dz_alt_marker) != "":
			return "历史 DZ · %s 待选 %s" % [
				str(state.dz_marker(str(state.dz_alt_marker)).get("nameZh", "波兰旅")),
				" / ".join(state.dz_alt_options)]
		if state.dz_mode == "choice":
			return "空降初设 · %s 待选方案" % state.side_name(state.dz_side)
		return "DZ 放置 · %s 已放置 %d/%d" % [state.side_name(state.dz_side),
			state.dz_placed_count(), state.dz_markers.size()]
	if state.setup_active:
		var side := state.side_name(state.setup_side)
		var total := state.setup_unit_count(state.setup_side)
		var moved := state.setup_moved_units(state.setup_side)
		return "初设 · %s 已调 %d/%d 单位" % [side, moved, total]
	# 防空是防守方的作答窗口；顶栏也交给防守方，不把“德军 · 空中弹幕”留给荷军玩家。
	if _air_aa_hold:
		return "%s · 防空" % state.side_name(_air_aa_hold_side)
	var side := state.side_name(state.active_side)
	var phase := state.phase_name()
	if state.phase == GameState.Phase.AIR_DROP and state.airdrop_has_work():
		if _air_open and _planned_air_controller() != null:
			return "%s · 空中入场" % side
		var pt := state.airdrop_points_text()
		return ("%s · %s" % [side, pt]) if pt != "" else "%s · 空降" % side
	if state.phase == GameState.Phase.AIR_DROP and state.airdrop_enabled():
		return "%s · 空降（本回合无批次）" % side
	if phase.begins_with(side):
		return phase
	return "%s · %s" % [side, phase]


## PVE 顶栏的只读状态。难度只能从开局前的菜单选择；盘面不提供切换入口，
## 以免战斗中途改变对手档位。tooltip 只给状态，不承担规则查询。
func _refresh_ai_chip() -> void:
	if ai_chip == null:
		return
	var visible_now := _is_pve() and state != null
	ai_chip.visible = visible_now
	if not visible_now:
		return
	ai_chip_label.text = "AI %s" % AiDifficultyScript.label(ai_difficulty)
	var opp := state.side_name(ai_side) if ai_side != "" else "对手"
	var hint := "AI 对手：%s · 难度：%s" % [opp, AiDifficultyScript.label(ai_difficulty)]
	if model_opponent and not _is_net():
		ai_chip_label.text="AI "+("选案中" if _opponent_status=="模型选案中" else ("模型" if _opponent_status=="模型已选案" else "本地"))
		hint+="\n"+(_opponent_status if _opponent_status!="" else "模型指挥已启用")
	if _ai_last_report != "":
		hint += "\n上一行动：%s" % _ai_last_report
	ai_chip.tooltip_text = hint


## Phase entry side effects that do not come from a click: the supply phase is
## the only one where the player just reads the trace, so show it for them.
func _ensure_phase_view() -> void:
	if state == null:
		return
	# 一换阶段就把上一条移动范围作废：范围只属于能走的阶段。
	if state.phase != _last_ctx_phase:
		_last_ctx_phase = state.phase
		_update_action_context()
	if state.phase == _last_phase:
		return
	_last_phase = state.phase
	if state.phase == GameState.Phase.SUPPLY and not show_supply:
		_auto_supply = true
		show_supply = true
		_refresh_toggles()
	elif _auto_supply and state.phase != GameState.Phase.SUPPLY:
		_auto_supply = false
		show_supply = false
		_refresh_toggles()


## 结算/选择流程还压着时，结束阶段按钮必须置灰且不能推进阶段；
## 否则阶段被提前推进，旧结算随后在下一阶段（甚至对方回合）继续执行，导致卡死。
func _resolution_pending() -> bool:
	if not _pending_choice.is_empty() or _cstage != "":
		return true
	if choice_card != null and choice_card.visible:
		return true
	if not _oss_queue.is_empty() or not _oss_after.is_empty():
		return true
	if not _br_choices.is_empty() or not _sl_choice.is_empty():
		return true
	if _air_aa_hold:
		return true
	if _is_net() and not _net_decision_data.is_empty():
		# 增援待选仍按“点结束＝全部入场”由 _reinf_confirm 收尾。
		if str(_net_decision_data.get("kind", "")) != "reinforcement":
			return true
	if state != null:
		if not state.retreat_path_pending.is_empty() \
				or not state.retreat_loss_pending.is_empty() \
				or not state._retreat_resolution.is_empty() \
				or not state.bridge_pending().is_empty():
			return true
	return false


func _sync_end_button_state() -> void:
	if end_button == null or state == null:
		return
	if state.setup_active:
		var left := state.setup_remaining_groups(state.setup_side)
		var setup_text := "确认%s初设  →" % state.side_name(state.setup_side) if left == 0 \
			else "还剩 %d 组未落位" % left
		var setup_tip := ""
		var setup_pending := false
		if left == 0 and _net_multi_phase_lock_active():
			var need_s := int(_net_phase_locks.get("need", 0))
			var locked_s := (_net_phase_locks.get("seats", []) as Array).size()
			setup_pending = net_guest != null and _net_end_pending_seq >= 0
			if setup_pending:
				setup_text = "确认中…"
				setup_tip = "等待裁判确认本席锁定"
			elif _net_my_phase_locked:
				setup_text = "已锁定 %d/%d · 再点取消" % [locked_s, need_s]
				setup_tip = "已锁定本阶段：再点一次取消；本方 %d 人全部锁定后确认初设" % need_s
			else:
				setup_tip = "本方 %d 人全部锁定后确认初设（已锁定 %d/%d）" % [need_s, locked_s, need_s]
		end_button.text = setup_text
		end_button.disabled = left > 0 or _ai_running or setup_pending
		end_button.tooltip_text = setup_tip
	else:
		var resolving := _resolution_pending()
		# 联机 PVE：AI 半回合里行动权不在本席，文案与单机 _ai_running 同口径写「AI 行动中」。
		# 本席正插入 1.6b 空袭时结束按钮用来放弃剩余空袭，仍保留原阶段文案。
		var net_ai_turn := _is_net() and _is_pve() and ai_side != "" \
			and str(state.active_side) == ai_side \
			and (_net_interrupt.is_empty() or str(_net_interrupt.get("side", "")) != local_side)
		var ai_acting := _ai_running or net_ai_turn
		var end_text := "结束%s  →" % state.phase_name()
		var end_tip := ""
		var end_pending := false
		if state.game_over:
			end_text = "游戏结束"
		elif _staff_auto_running:
			end_text = "参谋托管中"
		elif ai_acting:
			end_text = "AI 行动中"
		elif _net_multi_phase_lock_active():
			var need_n := int(_net_phase_locks.get("need", 0))
			var locked_n := (_net_phase_locks.get("seats", []) as Array).size()
			end_pending = net_guest != null and _net_end_pending_seq >= 0
			if end_pending:
				end_text = "确认中…"
				end_tip = "等待裁判确认本席锁定"
			elif _net_my_phase_locked:
				end_text = "已锁定 %d/%d · 再点取消" % [locked_n, need_n]
				end_tip = "已锁定本阶段：再点一次取消；本方 %d 人全部锁定后进入下一阶段" % need_n
			else:
				end_tip = "本方 %d 人全部锁定后进入下一阶段（已锁定 %d/%d）" % [need_n, locked_n, need_n]
		end_button.text = end_text
		end_button.disabled = state.game_over or ai_acting or resolving or end_pending
		if undo_button != null:
			undo_button.disabled = _undo_disabled()
		# 防空是防守方的选择；这段空档里进攻方既不能撤回，也不能提前结束阶段。
		if _air_aa_hold:
			end_button.text = "等待%s防空" % state.side_name(_air_aa_hold_side)
			end_button.disabled = true
			end_tip = ""
		end_button.tooltip_text = "请先完成当前结算" if resolving else end_tip


func _refresh() -> void:
	if state == null:
		return
	# SOLO 同机对局是两个人轮流坐同一台机器，换边就换歌；池没变时这里什么都不做。
	_sync_bgm()
	# 入场窗口只属于可移动阶段；阶段一结束或选中的不再是入场区/增援堆叠就收掉，
	# 避免下一阶段还挂着“入场单位”。
	if not _is_entry_pick_hex(selected_hex):
		entry_pick_open = false
		entry_single_pick = false
	# 只有影响 ZOC 的单位位置/掉步/DG/OOS 真的变了才清缓存；状态没变时
	# 保留 ZOC/补给缓存，避免每次点击都重算 INS 全图。
	state.sync_zoc_cache_for_repaint()
	_sync_air_strike_mode()
	# 1.6b/1.6e：已宣布未结算的炮击由裁判锁定名单。行动方席位把面板同步成
	# 待结算状态；对手席位不显示炮击面板，只看待结算横幅与空军栏入口。
	if _is_net() and not _net_pending_barrage.is_empty() and _net_pending_barrage_mine():
		var pb_target := str(_net_pending_barrage.get("target", ""))
		if pb_target != "":
			barrage_target = pb_target
			barrage_candidates = _pending_barrage_units()
			barrage_picked = barrage_candidates.duplicate()
			barrage_air_picks.clear()
			selected_hex = pb_target
			selected_units.clear()
			stack_all.clear()
			selected_unit = ""
			stack_expanded = false
			mode = "barrage_target"
	# 联机原子炮击（不走 1.6b 两段窗）裁判落账后这一格本阶段已交过火：
	# 炮击窗跟着收起，别让面板还挂着，再点一次只会被裁判拒。
	if _is_net() and not _air_mode and mode == "barrage_target" \
			and barrage_target != "" and _net_pending_barrage.is_empty() \
			and state.profile != null and state.profile.barrage_declaration_required() \
			and state.barrage_hex_closed(barrage_target):
		_end_mode()
	if state.setup_active:
		# Set Up Notes: the board is a placement surface. Keep the setup stack
		# selection (`selected_hex` / `selected_units`) intact; the setup handlers
		# clear it when another stack is opened or the side changes.
		selected_stacks.clear()
		barrage_target = ""
		board.clear_selection()
	if undo_button != null:
		undo_button.disabled = _undo_disabled()
	if setup_auto_button != null:
		setup_auto_button.visible = state.setup_active
		setup_auto_button.disabled = state.setup_active \
			and state.setup_unit_count(str(state.setup_side)) == 0
	if setup_ferry_button != null:
		var ferry_spec := state.setup_engineer_ferry()
		setup_ferry_button.visible = state.setup_active and not ferry_spec.is_empty() \
			and str(ferry_spec.get("side", "")) == str(state.setup_side) \
			and not state.setup_engineer_ferry_placed()
		setup_ferry_button.disabled = not setup_ferry_button.visible
	_ensure_phase_view()
	_sync_phase_banner()
	_sync_turn_notice()
	_place_turn_notice()
	turn_label.text = "第 %d / %d 回合" % [state.turn, int(state.scenario.get("lastTurn", 14))]
	var vp_result: Dictionary = state.compute_vp()
	var vp_max := int(vp_result.get("max", 0))
	var vp_hint := str(vp_result.get("hint", "")).strip_edges()
	vp_label.get_parent().tooltip_text = "胜利条件：点击查看详细条件" \
		+ ("\n" + vp_hint if vp_hint != "" else "")
	if board.printed_tracks != null:
		var tracks = board.printed_tracks
		tracks.sync(state.profile.printed_track_values(state, vp_result))
		_lift_label.text = "%s %d" % [tracks.air_title, tracks.values["remaining"]]
		vp_label.get_parent().tooltip_text = "胜利条件：点击查看详细条件" \
			+ ("\n" + vp_hint if vp_hint != "" else "")
	if board.ammo_track_view != null:
		board.ammo_track_view.sync(state.profile.ammo_track_values(state))
	toggle_vp.text = "目标" if vp_result.has("objective") or vp_result.has("bridgeGoal") else "VP"
	var watch := _victory_watch()
	if not watch.is_empty():
		toggle_vp.text = "目标"
		toggle_vp.tooltip_text = "显示或隐藏地图上的胜利地点和撤离星标"
		vp_label.text = VictoryWatch.chip(watch)
		vp_label.get_parent().tooltip_text = VictoryWatch.hint(watch)
		var urgent: bool = watch.lost > watch.limit or (state.turn >= int(state.scenario.lastTurn) \
			and (watch.core_done < watch.core or not watch.missing.is_empty()))
		vp_label.add_theme_color_override("font_color", VictoryWatch.WARN if urgent else VictoryWatch.GOLD)
	elif vp_result.has("objective"):
		vp_label.text = str(vp_result["objective"])
	elif vp_result.has("bridgeGoal"):
		vp_label.text = "德控桥 %d/%d" % [vp_result["bridges"], vp_result["bridgeGoal"]]
	else:
		vp_label.text = ("★ %d/%d" % [int(vp_result.get("vp", 0)), vp_max]) if vp_max > 0 \
			else "★ %d" % int(vp_result.get("vp", 0))
	phase_chip_label.text = _phase_chip_text()
	_refresh_ai_chip()
	# 1.6b 插入式空袭：轮到苏军时若德军还有标记，顶栏换成德军的标记与飞机。
	var split_side := _air_split_pending_side()
	var air_holder := split_side if split_side != "" else _air_side()
	var air_clickable := split_side != "" or (air_holder != "" and not _air_goes_with_barrage(air_holder))
	var air_left := 0
	if split_side != "":
		air_left = state.air_remaining(split_side)
	elif air_clickable:
		air_left = state.air_remaining(air_holder)
	else:
		# 不可点时顶栏只报观察方自己的余量，不把 AI 当前行动方的空袭搬给玩家看。
		air_holder = str(_viewer_side())
		air_left = state.air_remaining(air_holder)
	_air_chip_clickable = air_clickable
	_refresh_air_marks(air_left, air_holder)
	if mode_icon != null:
		mode_icon.texture = air_markers.get(air_holder, null)
		mode_icon.visible = not _air_mode
	if air_chip != null:
		var split_open := split_side != "" and air_pick_window != null \
			and air_pick_window.visible and _air_pick_split
		air_chip.add_theme_stylebox_override("panel", _chip_style(
			Color(0.141, 0.106, 0.180, 1.0) if _air_mode or split_open \
				else Color(0.141, 0.118, 0.090, 1.0),
			Color(0.478, 0.353, 0.659, 1.0) if _air_mode or split_open \
				else Color(0.267, 0.212, 0.133, 1.0)))
		air_chip.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND \
			if _air_mode or air_clickable else Control.CURSOR_ARROW
		if split_side != "":
			air_chip.tooltip_text = ("本回合可用空袭 %d 次 · 点击收起空袭拆分（1.9b）" % air_left) \
				if split_open else ("本回合可用空袭 %d 次 · 点击打开空袭拆分（1.9b）" % air_left)
		elif air_clickable:
			if _is_net() and not _net_pending_barrage.is_empty() \
					and not _net_pending_barrage_mine():
				air_chip.tooltip_text = "%s 可插入空袭 %d 次（对方已宣布炮击 %s，尚未结算）" % [
					state.side_name(air_holder), air_left,
					str(_net_pending_barrage.get("target", ""))]
			else:
				air_chip.tooltip_text = ("%s 可插入空袭 %d 次" % [state.side_name(air_holder), air_left]) \
					if air_holder != str(state.active_side) else ("本回合可用空袭 %d 次" % air_left)
		else:
			var hint := _air_phase_hint(air_holder)
			air_chip.tooltip_text = ("空袭只能在%s阶段使用" % hint) if hint != "" \
				else "本回合空袭已用完"
	if ammo_chip != null:
		_refresh_ammo_chip()
	_refresh_weather_icon()
	if weather_popup.visible:
		_fill_weather()
	if mode_banner != null:
		var pending_banner := _is_net() and not _net_pending_barrage.is_empty() \
			and _net_interrupt.is_empty() and not _net_pending_barrage_mine()
		mode_banner.visible = _air_mode or pending_banner
		if _air_mode:
			# 四作统一口径：模式提示条贴屏幕左下角，不压地图中部。
			mode_banner.position = _mode_banner_pos()
			mode_banner.size = Vector2(88, 26)
			mode_banner_label.text = "指定空袭"
			mode_banner_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			if mode_close != null:
				mode_close.visible = false
			# 空袭要点盘面目标格：提示条不吃鼠标，只当标签，左下落格仍可点。
			mode_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
		elif pending_banner:
			mode_banner.position = _mode_banner_pos()
			mode_banner.size = Vector2(300, 26)
			mode_banner_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			if mode_close != null:
				mode_close.visible = true
			mode_banner.mouse_filter = Control.MOUSE_FILTER_STOP
			mode_banner_label.text = "%s 已宣布炮击 %s · %s" % [
				state.side_name(str(_net_pending_barrage.get("side", ""))),
				str(_net_pending_barrage.get("target", "")),
				"点空军栏可插入空袭（1.6b）" if _air_chip_clickable else "等待结算"]
	board.show_vp = show_vp
	board.viewer_side = local_side
	board.objective_sides = vp_result.get("objectiveSides", {})
	var layers := {"a": {}, "b": {}} if state.setup_active else _zoc_layers()
	board.overlay_zoc = layers["a"]
	board.overlay_zoc_alt = layers["b"]
	board.overlay_supply = {} if state.setup_active else _supply_overlay()
	board.airdrop_warn = _airdrop_warn_overlay()
	board.setup_hexes = _setup_candidate_overlay() if state.setup_active else {}
	board.setup_units = _setup_unit_highlight() if state.setup_active else _repl_highlight()
	# DZ/LZ 标记是双方可见的盘面信息（INS 2.1）；只有放置/改选窗口和
	# 选中态按席位过滤。联机房主坐德军席时也要看到盟军已落下的标记。
	var dz_own := str(state.dz_side) != "" and _side_can_see(str(state.dz_side))
	var marks := {}
	for m in state.dz_markers:
		var mhx := str(m.get("hex", ""))
		if mhx != "":
			marks[mhx] = {"kind": str(m.get("kind", "DZ")),
				"image": str(m.get("image", "")),
				"sel": dz_own and str(m.get("id", "")) == str(state.dz_selected)}
	board.dz_marks = marks
	board.dz_ghost = ""
	board.dz_choices = []
	if dz_own and str(state.dz_alt_marker) != "":
		board.dz_choices = (state.dz_alt_options as Array).duplicate()
	# 2.1h：Pilot 待放时把允许格一并点亮，点格即落一枚。
	var pilot_wait: Dictionary = state.airdrop_pilot_pending()
	if not pilot_wait.is_empty():
		for phx in pilot_wait.get("options", []):
			if not (board.dz_choices as Array).has(str(phx)):
				board.dz_choices.append(str(phx))
	# 3.2 爆破判定：德军（或 PVE 里的德军 AI）在盟军进入桥端时决定。
	_maybe_ai_bridge()
	_fill_bridge_window()
	if dz_own and state.dz_active and str(state.dz_selected) != "" \
			and str(state.dz_alt_marker) == "":
		var sm: Dictionary = state.dz_marker(str(state.dz_selected))
		if str(sm.get("hex", "")) == "":
			board.dz_ghost = str(sm.get("historicalHex", ""))
	board.highlights = {}
	board.reinf_hexes = []
	if _air_mode:
		for ahx in _air_targets:
			board.highlights[str(ahx)] = Color(0.52, 0.40, 0.78, 0.42)
	if _standing_pick_uid != "" and state.phase not in [GameState.Phase.MOVEMENT, GameState.Phase.EXPLOITATION]:
		_standing_pick_uid = ""
		_standing_pick_hexes = []
	if _standing_pick_uid != "":
		for hx in _standing_pick_hexes:
			board.highlights[hx] = Color(0.72, 0.50, 1.0, 0.34)
	# 2.5 离图炮兵：炮台不在盘上，所以炮击阶段直接把“打得到的敌格”压一层薄琥珀，
	# 点格就把能打的离图炮并进候选列表；不进炮击阶段就不画。
	board.offmap_hexes = state.offmap_coverage(state.active_side) \
		if (_is_barrage_phase() and not state.setup_active and state.offmap != null) else []
	if state.phase == GameState.Phase.AIR_DROP and str(state.drop_selected) != "":
		var dhx := state.airdrop_hex_for(str(state.drop_selected))
		if dhx != "":
			board.highlights[dhx] = Color(1.0, 0.70, 0.24, 0.38)
	var air_planner = _planned_air_controller()
	board.air_orders = []
	if air_planner != null:
		var air: Dictionary = air_planner.controls()
		for order in air["planned"].values():
			board.highlights[order["hex"]] = Color(1.0, 0.70, 0.24, 0.30)
			# 空袭安排好后把机种贴图压进目标格，玩家不必只凭琥珀框推断是哪架飞机。
			if state.phase == GameState.Phase.PRE_BARRAGE:
				var order_tex := _load_texture(air_planner.reserve_image(str(order.get("uid", ""))))
				if order_tex != null:
					board.air_orders.append({"hex": str(order["hex"]), "texture": order_tex})
		# 防空选格用醒目的红底红环；散射仍用冷蓝。空袭/散射目标不应和防空共用颜色。
		var ptype := str(air["pending"].get("type", ""))
		if ptype == "aa":
			for hx in air["pending"].get("options", []):
				board.highlights[hx] = Color(0.94, 0.16, 0.13, 0.55)
		elif ptype == "aaGuns":
			var ahx := str(air["pending"].get("hex", ""))
			if ahx != "":
				board.highlights[ahx] = Color(0.94, 0.16, 0.13, 0.55)
			# 可选炮所在格压一层薄琥珀，让玩家知道盘面上点哪门炮。
			for uid in air["pending"].get("options", []):
				if not state.unit_state.has(str(uid)):
					continue
				var gun_hex := str(state.unit_state[str(uid)]["hex"])
				if not board.highlights.has(gun_hex):
					board.highlights[gun_hex] = Color(1.0, 0.82, 0.32, 0.18)
		else:
			for hx in air["pending"].get("options", []):
				board.highlights[hx] = Color(0.56, 0.80, 1.0, 0.32)
	board.work_markers = []
	board.para_markers = []
	board.aa_markers = []
	board.edge_image_markers = []
	if state.airdrop_mod != null and state.airdrop_mod.has_method("map_markers"):
		for marker in state.airdrop_mod.map_markers():
			var texture := _load_texture(str(marker["image"]))
			if texture == null:
				continue
			# 工兵桥标已带共享边 a–b：直接压到格边，并按 a→b 旋转箭头。
			if marker.has("a") and marker.has("b"):
				board.edge_image_markers.append({"a": str(marker["a"]),
					"b": str(marker["b"]), "texture": texture})
				continue
			# 伞降/机降占位标记单独一层：几个算子就摆几个贴图，落地时自动消失。
			# 机降用真实算子图面，收起空降窗后点它即可回手。
			var kind := str(marker.get("kind", ""))
			if kind in ["para", "airland"]:
				board.para_markers.append({"hex": marker["hex"], "texture": texture})
			elif kind == "aa":
				board.aa_markers.append({"hex": marker["hex"], "texture": texture})
			else:
				board.work_markers.append({"hex": marker["hex"], "texture": texture})
	# 已完工的桥也走同一层格边图：作品层给了 marker 才画，没给的仍用线+菱形。
	for work in state.engineer_works:
		var bridge_img := str(work.get("marker", ""))
		if bridge_img == "":
			continue
		var bridge_tex := _load_texture(bridge_img)
		if bridge_tex == null:
			continue
		for sp in work.get("spans", []):
			if sp is Array and sp.size() >= 2:
				board.edge_image_markers.append({"a": str(sp[0]), "b": str(sp[1]),
					"texture": bridge_tex})
	# 增援窗：选中算子才铺它自己的可放格（地形不通、有敌军的格不亮）。
	if _reinf_sel_group >= 0 and not _reinf_sel.is_empty():
		_reinf_hexes = state.reinforcement_place_hexes(_reinf_sel_group, _reinf_sel)
	else:
		_reinf_hexes = []
	for hx in _reinf_hexes:
		board.reinf_hexes.append(hx)	# 2.1d 滑翔机修正：散落格 + 六邻格描圈，点哪落哪。
	var pend: Dictionary = state.airdrop_pending()
	if not pend.is_empty():
		board.dz_adjust_hexes = (pend.get("options", []) as Array).duplicate()
		board.dz_adjust_from = str(pend.get("hex", ""))
	else:
		board.dz_adjust_hexes = []
		board.dz_adjust_from = ""
	_refresh_dz_window()
	_refresh_air_split_window()
	_refresh_air_window()
	# 防空 pending 会挂起进攻方的撤回键，并把顶栏交给防守方；放在空气窗之后统一刷新。
	_refresh_toggles()
	if phase_chip_label != null:
		phase_chip_label.text = _phase_chip_text()
	_refresh_work_rule_menu()
	_refresh_reinf_window()
	_refresh_repl_window()
	board.held_reinf = state.held_reinforcement_marks() if state.has_method(
		"held_reinforcement_marks") else []
	board.done_units = _phase_done_units()
	board.carried_badges = _carried_badges()
	if panel != null:
		panel.carried_badges = board.carried_badges
	if state.setup_active:
		var setup_picked: Array = state.setup_selected_units.duplicate()
		if setup_stack_open:
			board.selected_hex = selected_hex
			board.selected_units = setup_picked
			board.selected_unit = str(state.setup_selected_unit)
		else:
			var setup_uid := str(state.setup_selected_unit)
			board.selected_hex = state.setup_selected_unit_hex() if setup_uid != "" else ""
			board.selected_units = setup_picked
			board.selected_unit = setup_uid
	else:
		board.selected_hex = "" if barrage_target != "" else selected_hex
		board.selected_units = selected_units.duplicate()
		board.selected_unit = selected_unit
	board.selected_hexes = selected_stacks.duplicate()
	# 防空选炮后，盘面用琥珀选择环/格环标出每一门已选炮；目标格红底仍保留。
	if _air_aa_hold and not _aa_sel.is_empty():
		var gun_hex := str(state.unit_state[_aa_sel_uid]["hex"])
		board.selected_hex = gun_hex
		board.selected_unit = _aa_sel_uid
		board.selected_units = _aa_sel.duplicate()
	board.target_hex = barrage_target
	board.overrun_hexes = _overrun_targets.duplicate()
	board.exploit_hexes = _exploit_ready_hexes()
	board.track_reinf = _track_reinf()
	if board.printed_tracks != null:
		_refresh_track_hint()
	board.queue_redraw()
	if state.setup_active:
		if setup_stack_open and selected_hex != "" and not selected_units.is_empty():
			panel.position = Vector2(10, 52)
			panel.visible = true
			panel.set_context(selected_hex, selected_units, selected_unit, true, 1,
				state.setup_selected_units.duplicate())
		else:
			panel.visible = false
			panel.position = Vector2(10, 52)
	elif barrage_target != "":
		panel.visible = true
		panel.position = Vector2(10, 52)
		# 1.11：空袭跟着炮兵进同一张“可用炮兵\空军”列表；这一格能不能动空军
		# 由 _barrage_air_options 按阶段与目标格判过，这里只把标记和炮击值交出去。
		var pending_mine := _is_net() and _net_pending_barrage_mine()
		var pending_locked := pending_mine and not _net_interrupt.is_empty()
		var standing: Array = [] if pending_mine else _standing_guns_picked()
		panel.set_barrage_target(barrage_target, barrage_candidates, barrage_picked,
			barrage_air_picks, air_markers.get(str(state.active_side), null),
			int(state.profile.air_strike_rating(str(state.active_side))),
			pending_mine, pending_locked,
			_net_pending_barrage if pending_mine else {}, standing)
	elif selected_hex != "" and not stack_all.is_empty() \
			and (_peek_hex != "" or not _panel_blocked()):
		panel.visible = true
		panel.position = _stack_panel_position()
		# FJ：卡车/乘客/黄金并进一个移动组，堆叠窗只留主图这一行；
		# stack_all / selected_units 仍是全组，盘面高亮和移动不能少人。
		var shown_rows: Array = []
		if selected_stacks.size() <= 1 and state.profile != null \
				and state.profile.has_method("stack_display_units"):
			shown_rows = state.profile.stack_display_units(state, stack_all)
		var blocked_rows := {}
		if state.phase == GameState.Phase.ROAD_MARCH:
			for uid in stack_all:
				var blocked_reason := _road_march_block_reason(str(uid))
				if blocked_reason != "":
					blocked_rows[str(uid)] = blocked_reason
		panel.set_context(selected_hex, stack_all, selected_unit, stack_expanded,
			selected_stacks.size() if selected_stacks.size() > 1 else 1, selected_units,
			entry_pick_open, shown_rows, blocked_rows)
	else:
		panel.visible = false
		panel.position = Vector2(10, 52)
	# 增援决策窗占左侧同一块画面，开窗时让堆叠面板让位。
	if reinf_window != null and reinf_window.visible:
		panel.visible = false
	if _cstage == "attack" and _assign_target != "":
		_combat_previews = {}
		var apv: Dictionary = state.preview_combat(_assign_target, _assign_ids)
		if not apv.is_empty():
			_combat_previews[_assign_target] = apv
		_preview_hex = _assign_target
	if _combat_previews.is_empty():
		odds_label.text = ""
		odds_pill.visible = false
	else:
		var parts: Array[String] = []
		for hx in _combat_previews:
			parts.append("%s %s" % [str(hx), _odds_text(_combat_previews[hx])])
		odds_label.text = "目标胜算  " + "  ·  ".join(parts)
		odds_pill.visible = true
	_update_preview_card()
	_sync_end_button_state()
	if state.notice != "":
		_toast(state.notice)
		state.notice = ""
	if _is_net():
		_net_after_refresh()
	if staff_dock != null:
		staff_dock.update_mission()
		_sync_commands()
	_kick_formation_ai()


## Counters that finished their current-phase action. The board dims the whole
## stack only when every counter in it is done; fixed/other-side counters never
## enter this set.
func _phase_done_units() -> Dictionary:
	var out := {}
	if state == null or state.setup_active:
		return out
	for uid in state.unit_state:
		if not state.is_alive(uid) or state.unit_side(uid) != state.active_side:
			continue
		if state.unit_phase_done(uid):
			out[str(uid)] = true
	return out


## All counters that may be moved during setup. The board draws a lime halo and
## outline around these stacks; fixed-hex garrisons stay untouched.
func _setup_unit_highlight() -> Dictionary:
	var out := {}
	if state == null or not state.setup_active:
		return out
	for uid in state.setup_unit_ids(str(state.setup_side)):
		out[str(uid)] = true
	return out


## The selected counter's legal hexes as a lime wash. `GameState` owns the
## actual candidate test; this only gives the board a render dictionary.
func _setup_candidate_overlay() -> Dictionary:
	var out := {}
	if state == null or not state.setup_active:
		return out
	var ids: Array = state.setup_selected_unit_ids()
	if ids.is_empty():
		return out
	for hx in state.setup_selected_candidates():
		out[str(hx)] = Color(0.58, 0.90, 0.32, 0.20)
	return out


## Both control areas at once: each side's ZOC gets its own wash so you can see
## where they meet. A DG / OOS / step-loss drops a unit out of `zoc_hexes()`, so
## the same view shows the hole it leaves.
## One wash per side, coloured by who owns the hex. Axis/German keep the warm
## red, Soviet/Allied the blue; anything else falls back to first/second side.
func _zoc_layers() -> Dictionary:
	var none := {"a": {}, "b": {}}
	if not show_zoc or state == null:
		return none
	var sides: Array = state.profile.side_ids() if state.profile != null else []
	if sides.size() < 2:
		return none
	var a := {}
	for hx in state.zoc_hexes(str(sides[0])):
		a[str(hx)] = _zoc_color(str(sides[0]))
	var b := {}
	for hx in state.zoc_hexes(str(sides[1])):
		b[str(hx)] = _zoc_color(str(sides[1]))
	return {"a": a, "b": b}


## 当前作品的侧别顺序（第一方 / 第二方）；外壳不再自带默认侧别名。
func _side_order() -> Array:
	if state != null and state.profile != null:
		return state.profile.side_ids()
	return []


## ZOC 叠层用作品侧别色提亮一档再压到低透明度：既区分两侧，又不盖住地形。
func _zoc_color(side: String) -> Color:
	var c := Color(0.55, 0.55, 0.55)
	if state != null and state.profile != null:
		c = state.profile.side_color(side)
	c = c.lightened(0.28)
	return Color(c.r, c.g, c.b, 0.11)


## 空降阶段给德军 1.12a(d) 的 3 格警戒圈压一层暗红：落在这里的单位当回合
## 仍能落地，但后续道路行军会被起点距敌限制拦下。只做提示，不改落点判定。
func _airdrop_warn_overlay() -> Dictionary:
	if state == null or state.phase != GameState.Phase.AIR_DROP or state.profile == null:
		_airdrop_warn_key = ""
		_airdrop_warn_cache = {}
		return {}
	if not _is_human_side(str(state.active_side)):
		_airdrop_warn_key = ""
		_airdrop_warn_cache = {}
		return {}
	var radius := int(state.profile.road_march_enemy_distance())
	if radius <= 0:
		_airdrop_warn_key = ""
		_airdrop_warn_cache = {}
		return {}
	var key := "%s|%d|%s|%d|%d" % [
		str(state.scenario.get("scenarioId", "")), int(state.state_revision),
		str(state.active_side), int(state.turn), radius]
	if key == _airdrop_warn_key:
		return _airdrop_warn_cache
	var out := {}
	for hx in state.enemy_road_march_warning_hexes(state.active_side, radius):
		out[str(hx)] = Color(0.86, 0.24, 0.14, 0.12)
	_airdrop_warn_key = key
	_airdrop_warn_cache = out
	return out


## Supply view: a light green wash over the traced supply net, green for the
## sources, amber for hexes holding units flagged out of supply.
func _supply_overlay() -> Dictionary:
	var out := {}
	if not show_supply or state == null:
		return out
	var traced := state.supply_map(state.active_side)
	for hx in traced:
		out[str(hx)] = Color(0.30, 0.62, 0.34, 0.15)
	for hx in state.supply_sources(state.active_side):
		if state.hexes.has(str(hx)):
			out[str(hx)] = Color(0.26, 0.70, 0.34, 0.42)
	for uid in state.unit_state:
		if state.unit_side(str(uid)) != state.active_side or not state.is_alive(str(uid)):
			continue
		if not state.is_oos(str(uid)):
			continue
		var hx2 := str(state.unit_state[uid].get("hex", ""))
		if hx2 != "":
			out[hx2] = Color(0.85, 0.58, 0.16, 0.32)
	return out


func _show_result(title: String, d: Dictionary, kind: String) -> void:
	if not bool(d.get("ok", false)):
		_note(title + "失败", str(d.get("reason", "目标无效")))
		return
	if kind == "combat":
		# 战斗走 06 结算卡：三方格 + 骰条 + 两行 CRT。堆叠窗此时重复，收起。
		preview_card.visible = false
		panel.visible = false
		_show_combat_card(title, d)
		return
	var lines: Array = []
	var dice: Array = []
	var rating := int(d.get("rating", 0))
	var mod := int(d.get("mod", 0))
	lines.append("射击 %d · 地形 %+d" % [rating, mod])
	var outcome := "目标 DG" if bool(d.get("dg", false)) else "无 DG"
	if bool(d.get("step", false)):
		outcome += " · 减损"
	lines.append(outcome)
	dice.append(int(d.get("roll", 0)))
	var kill: Dictionary = d.get("kill", {})
	if not kill.is_empty():
		dice.append(int(kill.get("roll", 0)))
		if bool(kill.get("hit", false)):
			var killed := str(kill.get("unit", ""))
			lines.append("Kill Roll 命中%s" % ((" · " + state.unit_name(killed)) if killed != "" else ""))
		else:
			lines.append("Kill Roll 无效果")
	_show_result_card(title, lines, dice)


## 短提示也走同一块小卡，不再弹整屏窗口。
func _note(title: String, body: String) -> void:
	_show_result_card(title, body.split("\n"), [])


## 2d6 的和还原成两颗骰子，返回的点数仍等于战报里的总和。
func _split_2d6(total: int) -> Array:
	var a := clampi(total - 6, 1, 6)
	var b := total - a
	if b < 1:
		a = maxi(1, total - 1)
		b = total - a
	return [a, clampi(b, 1, 6)]


func _show_message(title: String, body: String) -> void:
	_hide_turn_notice()
	dialog_title.text = "★ %s" % title
	dialog_body.text = body
	_dialog_exits = false
	if dialog_ok != null:
		dialog_ok.text = "确定"
	if dialog_collapse != null:
		dialog_collapse.visible = false
	if dialog_restore != null:
		dialog_restore.visible = false
	dialog.visible = true
	dialog.move_to_front()


## 当前回合/行动方/阶段变了就重挂一次轻提示。没有变化时只比较签名，不重画。
func _phase_banner_sig_now() -> String:
	if state == null:
		return ""
	return "%d|%s|%d" % [state.turn, state.active_side, int(state.phase)]


## PVE 只提示人类方；联机只提示本席；SOLO/同机双方都提示。
func _phase_banner_visible() -> bool:
	if state == null:
		return false
	if _is_pve():
		return str(state.active_side) == str(player_side)
	if _is_net():
		return local_side == "" or str(state.active_side) == local_side
	return true


func _sync_phase_banner(force: bool = false) -> void:
	if phase_banner == null or state == null or state.game_over:
		return
	var sig := _phase_banner_sig_now()
	if _phase_banner_sig == "":
		_phase_banner_sig = sig
		if not force:
			return
	if sig == _phase_banner_sig and not force:
		return
	_phase_banner_sig = sig
	if not _phase_banner_visible():
		return
	_show_phase_banner(true)


## 一行文字，2.6 秒后自己收掉；不用按钮，也不吃盘面点击。
func _show_phase_banner(force: bool = false) -> void:
	if phase_banner == null or state == null or state.setup_active or state.game_over:
		return
	if not force and not _phase_banner_visible():
		return
	var phase_text := state.phase_name()
	if not phase_text.ends_with("阶段"):
		phase_text += "阶段"
	phase_banner_label.text = "第 %d 回合 · %s · %s" % [
		state.turn, state.side_name(state.active_side), phase_text]
	phase_banner.visible = true
	phase_banner.size = phase_banner.get_combined_minimum_size()
	var vw := get_viewport_rect().size.x
	phase_banner.position = Vector2(round((vw - phase_banner.size.x) * 0.5), 48.0)
	phase_banner_timer.start()
	_phase_banner_sig = _phase_banner_sig_now()


## End of scenario: the verdict, and the only button leads back to the menu.
func _show_game_over() -> void:
	_show_message("游戏结束", state.vp_summary())
	_dialog_exits = true
	dialog_ok.text = "回主菜单"
	dialog_collapse.visible = true


# ============================================================ 战后玩家选择
## 7.1 守方先、攻方后。每侧依次：承受战果（损失分配 + 9.2 改判）→ 撤退落点；
## 攻方全部落定后才轮到推进（10.0，攻方退格则不能推进）。
func _build_choice_card() -> void:
	choice_card = PanelContainer.new()
	choice_card.custom_minimum_size = Vector2(COMBAT_CARD_W, 0)
	var cs := _style(Color(0.07, 0.08, 0.10, 0.97), Color(1.0, 0.82, 0.25, 0.55), 10)
	cs.content_margin_left = 7
	cs.content_margin_right = 7
	cs.content_margin_top = 4
	cs.content_margin_bottom = 5
	choice_card.add_theme_stylebox_override("panel", cs)
	choice_card.mouse_filter = Control.MOUSE_FILTER_STOP
	choice_card.visible = false
	add_child(choice_card)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 1)
	choice_card.add_child(box)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 5)
	box.add_child(head)
	head.add_child(_label("★", 11, Color(0.95, 0.72, 0.36)))
	choice_title = _label("", 13, Color(0.98, 0.95, 0.88))
	head.add_child(choice_title)
	var head_gap := Control.new()
	head_gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head_gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(head_gap)
	choice_count = _label("", 10, Color(0.95, 0.78, 0.40))
	choice_count.custom_minimum_size = Vector2(28, 0)
	choice_count.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	head.add_child(choice_count)
	choice_sub = _label("", 8, Color(0.70, 0.74, 0.80))
	box.add_child(choice_sub)
	choice_list = VBoxContainer.new()
	choice_list.add_theme_constant_override("separation", 1)
	box.add_child(choice_list)
	choice_note = _label("", 8, Color(0.74, 0.68, 0.52))
	choice_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	choice_note.custom_minimum_size = Vector2(COMBAT_CARD_W - 20.0, 0)
	box.add_child(choice_note)
	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 3)
	box.add_child(footer)
	choice_undo = Button.new()
	choice_undo.text = "撤回"
	choice_undo.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	choice_undo.custom_minimum_size = Vector2(0, 21)
	choice_undo.add_theme_font_size_override("font_size", 10)
	choice_undo.visible = false
	choice_undo.pressed.connect(_choice_undo_last)
	footer.add_child(choice_undo)
	choice_alt = Button.new()
	choice_alt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	choice_alt.custom_minimum_size = Vector2(0, 21)
	choice_alt.add_theme_font_size_override("font_size", 10)
	choice_alt.pressed.connect(_choice_secondary)
	footer.add_child(choice_alt)
	choice_ok = Button.new()
	choice_ok.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	choice_ok.custom_minimum_size = Vector2(0, 21)
	choice_ok.add_theme_font_size_override("font_size", 10)
	choice_ok.pressed.connect(_choice_primary)
	footer.add_child(choice_ok)
	_choice_button(choice_undo, false)
	_choice_button(choice_alt, false)
	_choice_button(choice_ok, true)


## 战果窗的两个按钮：左侧次级描边、右侧主确认金色。
func _choice_button(b: Button, primary: bool) -> void:
	var line := Color(0.95, 0.72, 0.36) if primary else Color(0.28, 0.37, 0.46)
	var bg := Color(0.11, 0.09, 0.06) if primary else Color(0.09, 0.12, 0.16)
	b.add_theme_stylebox_override("normal", _style(bg, line, 5))
	b.add_theme_stylebox_override("hover", _style(
		Color(0.16, 0.13, 0.08) if primary else Color(0.13, 0.17, 0.22), line, 5))
	b.add_theme_stylebox_override("pressed", _style(
		Color(0.08, 0.07, 0.05) if primary else Color(0.07, 0.09, 0.12), line, 5))
	b.add_theme_stylebox_override("disabled", _style(
		Color(0.07, 0.08, 0.10), Color(0.18, 0.22, 0.27), 5))
	b.add_theme_color_override("font_color",
		Color(0.96, 0.80, 0.46) if primary else Color(0.78, 0.82, 0.88))
	b.add_theme_color_override("font_disabled_color", Color(0.40, 0.42, 0.46))


# ------------------------------------------------------------ 联机待选：复用单人 UI
## 联机只把裁判下发的 decision 当作数据源，并把提交出口转成 _net_answer；
## 窗口、分组、算子格、盘面高亮全部走单人同一套函数。
func _net_choice_active() -> bool:
	if not _is_net() or _net_decision_data.is_empty():
		return false
	if not bool(_net_decision_data.get("mine", false)):
		return false
	return _net_decision_kind in ["combat_loss", "retreat_loss", "retreat_hop",
		"advance", "overstack", "step_loss"]


func _net_choice_options() -> Dictionary:
	if not _is_net() or _net_decision_data.is_empty():
		return {}
	var raw = _net_decision_data.get("options", {})
	return raw if raw is Dictionary else {}


func _choice_net_unit_records() -> Array:
	var out: Array = []
	if not _is_net():
		return out
	for raw in _net_choice_options().get("units", []):
		if raw is Dictionary:
			out.append(raw)
	return out


func _choice_net_unit_ids() -> Array:
	var out: Array = []
	for raw in _choice_net_unit_records():
		var uid := str((raw as Dictionary).get("uid", ""))
		if uid != "":
			out.append(uid)
	return out


func _choice_unit_info(uid: String) -> Dictionary:
	if uid == "":
		return {}
	for raw in _choice_net_unit_records():
		if str((raw as Dictionary).get("uid", "")) == uid:
			return raw as Dictionary
	return {}


func _choice_unit_hex(uid: String) -> String:
	var info := _choice_unit_info(uid)
	if info.has("hex"):
		return str(info.get("hex", ""))
	if info.has("from"):
		return str(info.get("from", ""))
	if state != null and state.unit_state.has(uid):
		return str((state.unit_state[uid] as Dictionary).get("hex", ""))
	return ""


func _choice_unit_name(uid: String) -> String:
	var info := _choice_unit_info(uid)
	if info.has("name") and str(info.get("name", "")) != "":
		return str(info.get("name", ""))
	return state.unit_name(uid) if state != null else uid


func _choice_unit_alive(uid: String) -> bool:
	if _is_net() and not _choice_unit_info(uid).is_empty():
		return true
	return state != null and state.is_alive(uid)


func _choice_alive_ids(ids: Array) -> Array:
	if _is_net() and _net_choice_active():
		return ids.duplicate()
	return _alive_ids(ids)


func _choice_retreat_loss_entry() -> Dictionary:
	if _is_net() and _net_decision_kind == "retreat_loss" and _net_choice_active():
		var o := _net_choice_options()
		return {"ids": _choice_net_unit_ids(), "count": int(o.get("count", 0)),
			"side": str(_net_decision_data.get("owner", _cside))}
	if state != null and not state.retreat_loss_pending.is_empty():
		return state.retreat_loss_pending[0]
	return {}


## 清空上一场选择留下的局部状态；只动 app 本地变量，不触碰 state。
func _reset_choice_context() -> void:
	_set_cstage("")
	_cd = {}
	_cplan = {}
	_closs = {"def": {}, "atk": {}}
	_closs_log = {"def": [], "atk": []}
	_retloss_pick = {}
	_retloss_log = []
	_cconv = {"def": 0, "atk": 0}
	_cretreat_paths = {"def": {}, "atk": {}}
	_cside = ""
	_cprefix = ""
	_csides = []
	_csidx = 0
	_csteps = 0
	_cactive = ""
	_csel = []
	_cadv = []
	_cadv_focus = ""
	_cpaths = {}
	_oss_queue = []
	_oss_pick = []
	_oss_after = {}
	_sl_choice = {}
	_sl_pick = ""
	_br_choices = []


## 把联机裁判的 decision 整理成单人选择流程熟悉的 _cd / _oss_queue / _sl_choice。
func _prepare_net_choice(d: Dictionary) -> void:
	var kind := str(d.get("kind", ""))
	var raw_o = d.get("options", {})
	var o: Dictionary = raw_o if raw_o is Dictionary else {}
	var owner := str(d.get("owner", local_side))
	if owner == "":
		owner = local_side
	if owner == "" and state != null:
		owner = str(state.active_side)
	_reset_choice_context()
	_csides = [owner]
	_csidx = 0
	_cside = owner
	match kind:
		"combat_loss":
			var stage := str(d.get("stage", "def"))
			_cprefix = stage
			var ids: Array = []
			for raw in o.get("units", []):
				var uid := str((raw as Dictionary).get("uid", ""))
				if uid != "":
					ids.append(uid)
			_cd = {"target": str(o.get("target", "")),
				"defender_ids": ids if stage == "def" else [],
				"attacker_ids": ids if stage == "atk" else []}
			_cd["%s_loss" % stage] = int(o.get("loss", 0))
			_cd["%s_retreat" % stage] = int(o.get("retreat", 0))
		"retreat_loss":
			_cprefix = "def"
		"retreat_hop":
			_cprefix = "def"
			_cd = {"target": str(o.get("origin", ""))}
		"advance":
			_cprefix = "atk"
			_cd = {"target": str(o.get("target", "")),
				"def_retreat": maxi(1, int(o.get("steps", 1))),
				"overrun": bool(o.get("overrun", false)),
				"attacker_ids": _choice_net_unit_ids()}
		"overstack":
			_oss_queue = [{
				"hex": str(o.get("hex", "")),
				"ids": _choice_net_unit_ids(),
				"excess": int(o.get("excess", 0)),
				"side": str(o.get("side", owner)),
				"context": str(o.get("context", "phase")),
			}]
		"step_loss":
			var pending := {
				"hx": str(o.get("hex", "")),
				"label": str(o.get("label", "炮击")),
				"chooser": str(o.get("chooser", "target")),
				"candidates": _choice_net_unit_ids(),
				"side": owner,
			}
			_sl_choice = pending
			_br_choices = [{"slot": "step", "pending": pending}]


func _start_choice(d: Dictionary) -> void:
	# 战果窗期间中间的 06 结算卡继续显示战果，只把重复的堆叠窗收起来。
	_pending_choice = {}
	_peek_hex = ""
	panel.visible = false
	_choice_focus("")
	board.choice_hexes.clear()
	board.advance_hexes.clear()
	_cd = d
	_cplan = {}
	_closs = {"def": {}, "atk": {}}
	_closs_log = {"def": [], "atk": []}
	_retloss_log = []
	_cconv = {"def": 0, "atk": 0}
	_cretreat_paths = {"def": {}, "atk": {}}
	_csel = []
	_cadv = []
	_cadv_focus = ""
	_cpaths = {}
	_csides = [state.other_side(state.active_side), state.active_side]
	_csidx = 0
	_place_choice_card()
	_begin_choice_side()


func _begin_choice_side() -> void:
	if _csidx >= _csides.size():
		_commit_choice()
		return
	_cside = str(_csides[_csidx])
	_cprefix = "def" if _csidx == 0 else "atk"
	board.clear_selection_highlights()
	if not _is_human_side(_cside):
		_next_after_side()
		return
	_set_cstage("loss")
	_open_loss()


func _side_ids() -> Array:
	var key := "defender_ids" if _cprefix == "def" else "attacker_ids"
	return (_cd.get(key, []) as Array).duplicate()


func _open_loss() -> void:
	var ids := _side_ids()
	var base := int(_cd.get("%s_loss" % _cprefix, 0))
	var conv := int(_cconv.get(_cprefix, 0))
	var retreat := int(_cd.get("%s_retreat" % _cprefix, 0))
	if base == 0 and conv == 0:
		if _is_net():
			if retreat <= 0:
				_net_close_choice_card()
				return
			# 联机也保留损失窗：直接确认=按原格数撤退；“不撤退”=按 9.2 改判成损失。
			# 联机撤退逐格由裁判另发 retreat_hop，不能在这里直接跳单人撤退窗。
		else:
			# 这一侧没被打出战损，就不开承受窗；要撤退直接进战果结算。
			if retreat > 0:
				_open_retreat(retreat)
			else:
				_next_after_side()
			return
	var need := base + conv
	_set_cstage("loss")
	_choice_focus("")
	choice_card.visible = true
	_place_choice_card()
	choice_title.text = "%s · 指派%s损失" % [
		state.side_name(_cside), "守方" if _cprefix == "def" else "攻方"]
	choice_sub.visible = false
	choice_note.visible = false
	choice_note.text = ""
	_clear_list()
	_fill_loss_groups()
	choice_alt.visible = true
	choice_alt.visible = retreat - conv > 0
	choice_alt.text = "不撤退"
	choice_alt.disabled = false
	_show_choice_undo(not (_closs_log.get(_cprefix, []) as Array).is_empty())
	choice_ok.text = "确认"
	choice_ok.disabled = false
	_update_loss_count(need)


## 指派损失按堆叠分组：同格的单位归一组（A/B/C…），组头写组内已承担的点数。
func _fill_loss_groups() -> void:
	var alive := _choice_alive_ids(_side_ids())
	var order: Array = []
	var by_hex := {}
	for uid in alive:
		var hx := _choice_unit_hex(str(uid))
		if not by_hex.has(hx):
			by_hex[hx] = []
			order.append(hx)
		by_hex[hx].append(str(uid))
	var letters := "ABCDEFGH"
	for i in order.size():
		var label := str(letters[i]) if i < letters.length() else str(i + 1)
		_loss_group_row(label, by_hex[order[i]])
	if order.is_empty():
		var hint := _label("本单位没有可承担损失的算子。", 9, Color(0.62, 0.65, 0.70))
		choice_list.add_child(hint)
	_place_choice_card()


func _loss_group_row(letter: String, uids: Array) -> void:
	var row_box := PanelContainer.new()
	var rs := _style(Color(0.09, 0.11, 0.14, 0.95), Color(0.20, 0.26, 0.33, 1.0), 4)
	rs.content_margin_left = 3
	rs.content_margin_right = 3
	rs.content_margin_top = 1
	rs.content_margin_bottom = 1
	row_box.add_theme_stylebox_override("panel", rs)
	choice_list.add_child(row_box)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 3)
	row_box.add_child(row)
	var bar := ColorRect.new()
	bar.color = Color(0.878, 0.698, 0.353)
	bar.custom_minimum_size = Vector2(2, 0)
	row.add_child(bar)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 1)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(col)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 4)
	col.add_child(head)
	head.add_child(_label(letter, 9, Color(0.62, 0.66, 0.72)))
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(gap)
	var taken := 0
	var cap := 0
	for uid in uids:
		taken += int(_closs[_cprefix].get(uid, 0))
		cap += maxi(1, _unit_hp(str(uid)))
	head.add_child(_label("%d/%d" % [taken, cap], 8, Color(0.95, 0.78, 0.40)))
	var cells := HBoxContainer.new()
	cells.add_theme_constant_override("separation", 2)
	col.add_child(cells)
	for uid in uids:
		cells.add_child(_loss_cell(str(uid)))


## 一格算子：点一下让这个单位多吃一点（8.0a/b 的顺序限制在 _assign_loss 里）。
## 算子底下的小方片只画该单位“当前还剩”的步数，已经损掉的一步不再画。
func _loss_cell(uid: String) -> VBoxContainer:
	var taken := int(_closs[_cprefix].get(uid, 0))
	return _loss_cell_node(uid, taken, _unit_hp(uid), func(): _assign_loss(uid))


## 单人指派损失与联机指派损失共用同一格算子外观；回调由调用方决定。
func _loss_cell_node(uid: String, taken: int, capacity: int,
		on_click: Callable, display_name := "") -> VBoxContainer:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 0)
	var b := PanelContainer.new()
	b.name = "loss_cell_" + uid
	b.custom_minimum_size = CHOICE_CELL
	var bs := _style(Color(0.04, 0.06, 0.08, 0.98),
		Color(0.95, 0.72, 0.36) if taken > 0 else Color(0.145, 0.20, 0.26), 3)
	bs.content_margin_left = 1
	bs.content_margin_right = 1
	bs.content_margin_top = 1
	bs.content_margin_bottom = 1
	b.add_theme_stylebox_override("panel", bs)
	b.mouse_filter = Control.MOUSE_FILTER_STOP
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.tooltip_text = display_name if display_name != "" else _choice_unit_name(uid)
	b.gui_input.connect(func(e):
		if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT and e.pressed:
			on_click.call())
	v.add_child(b)
	var tex: Texture2D = panel._counter_texture(uid) if panel != null else null
	if tex != null:
		var pic := TextureRect.new()
		pic.texture = tex
		pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(pic)
	else:
		var badge := Label.new()
		badge.text = "%d-%d" % [state.printed_attack(uid), state.printed_defense(uid)]
		badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		badge.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		badge.add_theme_font_size_override("font_size", 8)
		badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(badge)
	var pips := HBoxContainer.new()
	pips.name = "step_pips_" + uid
	pips.add_theme_constant_override("separation", 1)
	for k in maxi(1, capacity):
		var pip := ColorRect.new()
		pip.name = "step_pip"
		pip.custom_minimum_size = Vector2(4, 3)
		pip.color = Color(0.78, 0.26, 0.18) if k < taken else Color(0.22, 0.27, 0.33)
		pips.add_child(pip)
	v.add_child(pips)
	return v


func _update_loss_count(need: int) -> void:
	var taken := 0
	for v in _closs[_cprefix].values():
		taken += int(v)
	if choice_count != null:
		choice_count.text = "%d/%d" % [taken, need]
	if choice_note != null:
		choice_note.text = ""
	# 8.0c：除 8.0a 的首点、8.0b 的轮次限制外，剩余损失由拥有者自己派；
	# 没派满不许确认，绝不能在 apply 时按强度顺序补派（8.0c 的“超出承受
	# 能力的损失忽略”仍允许：要求数按全方实际可承受的总步数封顶）。
	var required := mini(need, _loss_capacity())
	if choice_ok != null:
		choice_ok.disabled = taken < required


## 战损/撤退折损/炮击减损共用：只撤回最近一次点选，不撤销已经结算的战果。
func _choice_undo_last() -> void:
	if _cstage == "loss":
		_undo_loss_point()
		return
	if _cstage == "retloss":
		_undo_retloss_point()
		return
	if _cstage == "steploss":
		if _sl_pick != "":
			_sl_pick = ""
			_refresh_steploss()
			_choice_focus("")
			_toast("已撤回刚才的指派")
		return


func _show_choice_undo(on: bool) -> void:
	if choice_undo == null:
		return
	choice_undo.visible = on
	choice_undo.disabled = not on


func _undo_loss_point() -> void:
	var log: Array = _closs_log.get(_cprefix, [])
	if log.is_empty():
		return
	var uid := str(log.pop_back())
	var taken: Dictionary = _closs[_cprefix]
	var left := int(taken.get(uid, 0)) - 1
	if left <= 0:
		taken.erase(uid)
	else:
		taken[uid] = left
	_open_loss()
	if choice_card.visible and uid != "":
		_choice_focus(uid)
	_toast("已撤回刚才的指派，可重新选")


func _undo_retloss_point() -> void:
	if _retloss_log.is_empty():
		return
	var uid := str(_retloss_log.pop_back())
	var left := int(_retloss_pick.get(uid, 0)) - 1
	if left <= 0:
		_retloss_pick.erase(uid)
	else:
		_retloss_pick[uid] = left
	_open_retreat_loss()
	if choice_card.visible and uid != "":
		_choice_focus(uid)
	_toast("已撤回刚才的指派，可重新选")


## 该侧还能承受的损失总点数（用于 8.0c 超出承受能力忽略）。
func _loss_capacity() -> int:
	var cap := 0
	for uid in _choice_alive_ids(_side_ids()):
		cap += maxi(0, _unit_hp(str(uid)))
	return cap


func _unit_hp(uid: String) -> int:
	if _is_net():
		var info := _choice_unit_info(uid)
		if info.has("capacity"):
			return maxi(1, int(info.get("capacity", 1)))
	if state == null:
		return 1
	return state.loss_capacity(uid)


## 9.0b/9.0d：由拥有者指派撤退折损。
func _open_retreat_loss() -> void:
	var e: Dictionary = _choice_retreat_loss_entry()
	if e.is_empty():
		_finish_retreat_loss()
		return
	var entering := _cstage != "retloss"
	if entering:
		_retloss_pick = {}
		_retloss_log = []
	var ids: Array = _choice_alive_ids(e.get("ids", []))
	var need := mini(int(e.get("count", 0)), _retloss_capacity(ids))
	_set_cstage("retloss")
	_choice_focus("")
	choice_card.visible = true
	_place_choice_card()
	var ret_side := str(e.get("side", _cside))
	choice_title.text = "%s · 指派撤退折损" % state.side_name(ret_side)
	choice_sub.visible = true
	choice_sub.text = "9.0b/9.0d：退不动或进入 EZOC 的每一格由拥有者指定承担单位"
	choice_note.visible = true
	choice_note.text = "%s · 每格 1 点" % state.side_name(ret_side)
	_clear_list()
	_retloss_fill_groups(ids)
	choice_alt.visible = false
	_show_choice_undo(not _retloss_log.is_empty())
	choice_ok.text = "确认"
	choice_ok.disabled = false
	_update_retloss_count(need)


func _retloss_fill_groups(ids: Array) -> void:
	var order: Array = []
	var by_hex := {}
	for uid in ids:
		var hx := _choice_unit_hex(str(uid))
		if not by_hex.has(hx):
			by_hex[hx] = []
			order.append(hx)
		by_hex[hx].append(str(uid))
	var letters := "ABCDEFGH"
	for i in order.size():
		var label := str(letters[i]) if i < letters.length() else str(i + 1)
		_retloss_group_row(label, by_hex[order[i]])
	_place_choice_card()


func _retloss_group_row(letter: String, uids: Array) -> void:
	var row_box := PanelContainer.new()
	var rs := _style(Color(0.09, 0.11, 0.14, 0.95), Color(0.20, 0.26, 0.33, 1.0), 4)
	rs.content_margin_left = 3
	rs.content_margin_right = 3
	rs.content_margin_top = 1
	rs.content_margin_bottom = 1
	row_box.add_theme_stylebox_override("panel", rs)
	choice_list.add_child(row_box)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 3)
	row_box.add_child(row)
	var bar := ColorRect.new()
	bar.color = Color(0.878, 0.698, 0.353)
	bar.custom_minimum_size = Vector2(2, 0)
	row.add_child(bar)
	# 与指派窗一致：字母和计数竖排在左侧，不再为每组多占一行。
	var tag := VBoxContainer.new()
	tag.add_theme_constant_override("separation", 0)
	tag.custom_minimum_size = Vector2(18, 0)
	row.add_child(tag)
	tag.add_child(_label(letter, 9, Color(0.62, 0.66, 0.72)))
	var taken := 0
	var cap := 0
	for uid in uids:
		taken += int(_retloss_pick.get(uid, 0))
		cap += maxi(1, _unit_hp(str(uid)))
	tag.add_child(_label("%d/%d" % [taken, cap], 8, Color(0.95, 0.78, 0.40)))
	var cells := HBoxContainer.new()
	cells.add_theme_constant_override("separation", 2)
	cells.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(cells)
	for uid in uids:
		cells.add_child(_retloss_cell(str(uid)))


func _retloss_cell(uid: String) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 0)
	var b := PanelContainer.new()
	b.custom_minimum_size = CHOICE_CELL
	var taken := int(_retloss_pick.get(uid, 0))
	var bs := _style(Color(0.04, 0.06, 0.08, 0.98),
		Color(0.95, 0.72, 0.36) if taken > 0 else Color(0.145, 0.20, 0.26), 3)
	bs.content_margin_left = 1
	bs.content_margin_right = 1
	bs.content_margin_top = 1
	bs.content_margin_bottom = 1
	b.add_theme_stylebox_override("panel", bs)
	b.mouse_filter = Control.MOUSE_FILTER_STOP
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.tooltip_text = _choice_unit_name(uid)
	b.gui_input.connect(func(e):
		if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT and e.pressed:
			_retloss_add(uid))
	v.add_child(b)
	var tex: Texture2D = panel._counter_texture(uid) if panel != null else null
	if tex != null:
		var pic := TextureRect.new()
		pic.texture = tex
		pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(pic)
	else:
		var badge := Label.new()
		badge.text = "%d-%d" % [state.printed_attack(uid), state.printed_defense(uid)]
		badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		badge.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		badge.add_theme_font_size_override("font_size", 8)
		badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(badge)
	var pips := HBoxContainer.new()
	pips.add_theme_constant_override("separation", 1)
	for k in maxi(1, _unit_hp(uid)):
		var pip := ColorRect.new()
		pip.custom_minimum_size = Vector2(4, 3)
		pip.color = Color(0.78, 0.26, 0.18) if k < taken else Color(0.22, 0.27, 0.33)
		pips.add_child(pip)
	v.add_child(pips)
	return v


func _retloss_capacity(ids: Array) -> int:
	var cap := 0
	for uid in ids:
		cap += maxi(0, _unit_hp(str(uid)))
	return cap


func _retloss_add(uid: String) -> void:
	var e: Dictionary = _choice_retreat_loss_entry()
	if e.is_empty():
		return
	var ids: Array = _choice_alive_ids(e.get("ids", []))
	var need := mini(int(e.get("count", 0)), _retloss_capacity(ids))
	var total := 0
	for v in _retloss_pick.values():
		total += int(v)
	if total >= need or not ids.has(uid) or int(_retloss_pick.get(uid, 0)) >= _unit_hp(uid):
		return
	_retloss_pick[uid] = int(_retloss_pick.get(uid, 0)) + 1
	_retloss_log.append(uid)
	_open_retreat_loss()
	if choice_card.visible:
		_choice_focus(uid)


func _update_retloss_count(need: int) -> void:
	var total := 0
	for v in _retloss_pick.values():
		total += int(v)
	if choice_count != null:
		choice_count.text = "%d/%d" % [total, need]
	if choice_ok != null:
		choice_ok.disabled = total < need


func _commit_retloss() -> void:
	var e: Dictionary = _choice_retreat_loss_entry()
	if e.is_empty():
		_finish_retreat_loss()
		return
	var ids: Array = _choice_alive_ids(e.get("ids", []))
	var need := mini(int(e.get("count", 0)), _retloss_capacity(ids))
	var total := 0
	for v in _retloss_pick.values():
		total += int(v)
	if total < need:
		_toast("还有 %d 点撤退折损未指派" % (need - total))
		return
	var order: Array = []
	if _retloss_log.size() == total:
		order = _retloss_log.duplicate()
	else:
		for uid in _retloss_pick:
			for i in int(_retloss_pick[uid]):
				order.append(uid)
	if _is_net():
		_net_answer({"order": order})
		return
	if not state.apply_retreat_loss(order):
		return
	_retloss_pick = {}
	_retloss_log = []
	if state.retreat_loss_pending.is_empty():
		_finish_retreat_loss()
	else:
		_open_retreat_loss()


func _finish_retreat_loss() -> void:
	if _is_net():
		_net_close_choice_card()
		return
	_retloss_pick = {}
	_retloss_log = []
	if not state.retreat_path_pending.is_empty():
		_cretreat_paths[_cprefix] = {}
		_open_retreat(state.retreat_remaining_steps())
		return
	_set_cstage("")
	_begin_choice_side()


## 损失派完还活着的单位：全灭就没得撤，直接结束这一侧。
func _survivors_after_loss() -> bool:
	var taken: Dictionary = _closs[_cprefix]
	for uid in _alive_ids(_side_ids()):
		if int(taken.get(str(uid), 0)) < _unit_hp(str(uid)):
			return true
	return false


func _assign_loss(uid: String) -> void:
	var base := int(_cd.get("%s_loss" % _cprefix, 0)) + int(_cconv.get(_cprefix, 0))
	var taken: Dictionary = _closs[_cprefix]
	var total := 0
	for v in taken.values():
		total += int(v)
	if total >= base:
		return
	var kind := "attack" if _cprefix == "atk" else "defense"
	if not state.loss_candidates(_side_ids(), kind, taken).has(uid):
		if _unit_hp(uid) <= int(taken.get(uid, 0)):
			return
		if taken.is_empty():
			_note("按 8.0a", "第一点须由%s承担" % _loss_cap_text(_cprefix))
		else:
			_note("按 8.0b", "先让每个单位各吃一点")
		return
	taken[uid] = int(taken.get(uid, 0)) + 1
	(_closs_log[_cprefix] as Array).append(uid)
	_open_loss()
	if choice_card.visible:
		_choice_focus(uid)


func _choice_secondary() -> void:
	if _cstage == "overrun_pick":
		return
	if _cstage == "retloss":
		return
	if _cstage == "steploss":
		return
	if _cstage == "overstack":
		# 不点也行：按 4.0c 的堆叠顺序（最上面攻击力最高的留到最后）。
		_oss_pick = []
		_commit_overstack()
		return
	if _cstage == "assign":
		_cancel_assign()
		return
	if _cstage == "attack":
		# 指派已确认，攻击不可取消。
		return
	if _cstage == "loss":
		var retreat := int(_cd.get("%s_retreat" % _cprefix, 0))
		if int(_cconv.get(_cprefix, 0)) < retreat:
			_cconv[_cprefix] = int(_cconv.get(_cprefix, 0)) + 1
			_open_loss()
		else:
			_closs[_cprefix] = {}
			_closs_log[_cprefix] = []
			_open_loss()
	elif _cstage == "retreat":
		if _is_net() or not state.retreat_path_pending.is_empty():
			return
		# 9.2：少退一格，先由拥有者指派新增的损失。
		_cconv[_cprefix] = int(_cconv.get(_cprefix, 0)) + 1
		_cretreat_paths[_cprefix] = {}
		_open_loss()
	elif _cstage == "advance":
		# 10.0：推进单位也必须由玩家自己逐个勾选，不提供“自动全选”。
		return


func _choice_primary() -> void:
	if _cstage == "overrun_pick":
		_commit_overrun_pick()
		return
	if _cstage == "retloss":
		_commit_retloss()
		return
	if _cstage == "steploss":
		if _sl_pick != "":
			_commit_steploss(_sl_pick)
		return
	if _cstage == "overstack":
		_commit_overstack()
		return
	if _cstage == "assign":
		_confirm_assign()
		return
	if _cstage == "attack":
		_commit_assign()
		return
	if _cstage == "loss":
		var need_loss := mini(int(_cd.get("%s_loss" % _cprefix, 0))
			+ int(_cconv.get(_cprefix, 0)), _loss_capacity())
		var taken_loss := 0
		for v in _closs[_cprefix].values():
			taken_loss += int(v)
		if taken_loss < need_loss:
			_toast("还有 %d 点损失未指派" % (need_loss - taken_loss))
			return
		var units: Array = []
		var log_units: Array = _closs_log.get(_cprefix, [])
		if log_units.size() == taken_loss:
			units = log_units.duplicate()
		else:
			for uid in _closs[_cprefix]:
				for i in int(_closs[_cprefix][uid]):
					units.append(uid)
		var steps := int(_cd.get("%s_retreat" % _cprefix, 0)) - int(_cconv.get(_cprefix, 0))
		if _is_net():
			_net_answer({"units": units, "steps": steps})
			return
		_cplan["%s_loss_units" % _cprefix] = units
		_cplan["%s_steps" % _cprefix] = steps
		state.apply_combat_losses(_cd, _cprefix, _cplan)
		# 损失先落定：这一步把该侧打光，就没有撤退可选，直接轮下一侧或推进。
		if steps > 0 and not _alive_ids(_side_ids()).is_empty():
			_open_retreat(steps)
		else:
			if steps > 0:
				_cplan["%s_steps" % _cprefix] = 0
			_next_after_side()
	elif _cstage == "retreat":
		var missing := _retreat_missing()
		if not missing.is_empty():
			_csel = [str(missing[0])]
			_refresh_retreat()
			_toast("还有 %d 个单位未走完撤退路径" % missing.size())
			return
		_confirm_retreat_paths()
	elif _cstage == "advance":
		var adv_units := _cadv.duplicate()
		var paths := {}
		for uid in adv_units:
			# 显式给每个单位一条路径；空数组表示只进目标格，不再向后推进。
			paths[str(uid)] = _advance_path_for(str(uid))
		if _is_net():
			_net_answer({"units": adv_units, "paths": paths})
			return
		_cplan["advance_units"] = adv_units.duplicate()
		_close_choice()
		if not adv_units.is_empty():
			state.advance_after_combat(str(_cd["target"]), adv_units,
				int(_cd.get("def_retreat", 0)), false, paths)
		_after_choice()


func _next_after_side() -> void:
	board.choice_hexes.clear()
	board.advance_hexes.clear()
	board.queue_redraw()
	_cplan["%s_retreat_choice" % _cprefix] = _is_human_side(_cside)
	if _is_pve() and not _is_net() and not _is_human_side(_cside) and SimpleAI.Frontage.enabled(state):
		SimpleAI.Frontage.resolve_side(state,_cd,_cprefix,_cplan)
	else:
		state.apply_combat_side(_cd, _cprefix, _cplan)
	_csidx += 1
	if not state.retreat_loss_pending.is_empty():
		_retloss_pick = {}
		_open_retreat_loss()
		return
	_finish_retreat_loss()


## 4.0a：本阶段结束会消灭超额单位时，把要消灭哪几个交给拥有者点选。
## 查不查这一阶段、效果是不是 destroy，都由 core 按作品声明回答（见
## `GameState.overstack_owner_picks`），外壳不再自己扫堆叠。
func _pending_overstack() -> Array:
	if state == null:
		return []
	return state.overstack_owner_picks(state.active_side)


func _open_overstack_next() -> void:
	if _oss_queue.is_empty():
		_finish_overstack_end()
		return
	var e: Dictionary = _oss_queue[0]
	_oss_pick = []
	_hide_result_card()
	_peek_hex = ""
	panel.visible = false
	_choice_focus("")
	_set_cstage("overstack")
	_frame_choice_target(str(e["hex"]))
	board.choice_hexes = [str(e["hex"])]
	board.queue_redraw()
	choice_card.visible = true
	_place_choice_card()
	var oss_side := str(_oss_after.get("side", e.get("side", state.active_side)))
	choice_title.text = "%s · 超堆叠 · %s" % [state.side_name(oss_side), str(e["hex"])]
	choice_sub.visible = true
	choice_sub.text = "消灭 %d 个超额单位" % int(e["excess"])
	choice_note.visible = false
	choice_note.text = ""
	choice_alt.visible = false
	choice_alt.text = "按堆叠顺序"
	choice_alt.disabled = false
	choice_ok.text = "消灭"
	_refresh_overstack()


func _refresh_overstack() -> void:
	if _oss_queue.is_empty():
		return
	_clear_list()
	var e: Dictionary = _oss_queue[0]
	var cells := HBoxContainer.new()
	cells.add_theme_constant_override("separation", 3)
	choice_list.add_child(cells)
	for uid in e["ids"]:
		cells.add_child(_oss_cell(str(uid)))
	if choice_count != null:
		choice_count.text = "%d/%d" % [_oss_pick.size(), int(e["excess"])]
	choice_ok.disabled = _oss_pick.size() != int(e["excess"])
	_place_choice_card()


func _oss_cell(uid: String) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 1)
	var on := _oss_pick.has(uid)
	var b := PanelContainer.new()
	b.custom_minimum_size = CHOICE_CELL
	var bs := _style(Color(0.04, 0.06, 0.08, 0.98),
		Color(0.82, 0.36, 0.30) if on else Color(0.145, 0.20, 0.26), 3)
	bs.content_margin_left = 1
	bs.content_margin_right = 1
	bs.content_margin_top = 1
	bs.content_margin_bottom = 1
	b.add_theme_stylebox_override("panel", bs)
	b.mouse_filter = Control.MOUSE_FILTER_STOP
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.tooltip_text = _choice_unit_name(uid)
	b.gui_input.connect(func(e):
		if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT and e.pressed:
			_pick_overstack(uid))
	v.add_child(b)
	var tex: Texture2D = panel._counter_texture(uid) if panel != null else null
	if tex != null:
		var pic := TextureRect.new()
		pic.texture = tex
		pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(pic)
	var tag := Label.new()
	tag.text = "×" if on else ""
	tag.add_theme_font_size_override("font_size", 8)
	tag.add_theme_color_override("font_color", Color(0.95, 0.62, 0.52))
	tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(tag)
	return v


func _pick_overstack(uid: String) -> void:
	if _oss_queue.is_empty():
		return
	var excess := int(_oss_queue[0]["excess"])
	if _oss_pick.has(uid):
		_oss_pick.erase(uid)
	elif _oss_pick.size() < excess:
		_oss_pick.append(uid)
	_refresh_overstack()
	_choice_focus(uid)


func _commit_overstack() -> void:
	if _oss_queue.is_empty():
		return
	var excess := int(_oss_queue[0]["excess"])
	if _oss_pick.size() != excess:
		_toast("还需选择 %d 个超额单位" % maxi(0, excess - _oss_pick.size()))
		return
	if _is_net():
		_net_answer({"units": _oss_pick.duplicate()})
		return
	var e: Dictionary = _oss_queue.pop_front()
	state._apply_overstack_ids(str(e.get("side", state.active_side)), e["ids"],
		str(e.get("context", "phase")), _oss_pick, false, str(e.get("hex", "")))
	_oss_pick = []
	board.choice_hexes.clear()
	board.queue_redraw()
	_open_overstack_next()


func _finish_overstack_end() -> void:
	var rseq = _oss_after.get("rseq")
	_oss_after = {}
	_close_choice()
	_set_cstage("")
	state.end_phase()
	# core 在“拥有者没给选择”时只登记待选、不推进阶段：这里接回同一张选择窗。
	var pend: Array = state.overstack_entries(state.active_side)
	if not pend.is_empty():
		_oss_after = {"side": state.active_side, "turn": state.turn,
			"rseq": state.reinforcement_seq}
		_oss_queue = pend
		_open_overstack_next()
		return
	_sync_phase_banner(true)
	if state.reinforcement_seq != rseq:
		_toast(_reinf_text())
	if state.game_over:
		_show_game_over()
	_select_hex("", false)
	_refresh()
	if _is_pve() and not state.game_over and state.active_side == ai_side:
		_ai_turn()


## 1.10a：炮击/空袭 Kill Roll 落在多单位格，玩家点谁吃这一步。
## 目标是敌方单位，所以由「目标方玩家」选；3.1 的 75/88 炮由射击方选。
func _open_step_loss_choice() -> void:
	if _br_choices.is_empty():
		return
	var e: Dictionary = _br_choices[0]
	var pending: Dictionary = e["pending"]
	var sl_side := _step_loss_side(pending)
	# 这一侧不归本机操作：PVE 交给 AI 按无界面路径选；联机对手侧只隐藏，
	# 不把选择权交给本机，也不替对方代选。
	if not _side_can_see(sl_side):
		# 联机 PVE 的 AI 方减损由裁判代答（Flow.K_STEP_LOSS），本机不代选。
		if not _is_pve() or _is_net():
			return
		var ai_cands: Array = pending.get("candidates", [])
		if ai_cands.is_empty():
			return
		_sl_choice = pending
		_sl_pick = ""
		_commit_steploss(_ai_step_loss_pick(ai_cands))
		return
	_sl_choice = pending
	_sl_pick = ""
	_hide_result_card()
	_peek_hex = ""
	panel.visible = false
	_choice_focus("")
	_set_cstage("steploss")
	var hx := str(pending.get("hx", ""))
	_frame_choice_target(hx)
	board.choice_hexes = [hx]
	board.queue_redraw()
	choice_card.visible = true
	_place_choice_card()
	var label := str(pending.get("label", "炮击"))
	var firing := str(pending.get("chooser", "target")) == "firing"
	choice_title.text = "%s · %s · %s" % [
		state.side_name(sl_side), label, "射击方选" if firing else "目标方选"]
	choice_sub.visible = true
	choice_sub.text = "同格多单位，点一枚吃这一步"
	choice_note.visible = false
	choice_note.text = ""
	choice_alt.visible = false
	choice_ok.text = "减损"
	_refresh_steploss()


## 这次减损该由哪一侧选：firing = 开火方；否则取候选单位的拥有方。
func _step_loss_side(pending: Dictionary) -> String:
	if str(pending.get("chooser", "target")) == "firing":
		var recorded := str(pending.get("side", ""))
		return recorded if recorded != "" else str(state.active_side)
	var cands: Array = pending.get("candidates", [])
	if not cands.is_empty() and state != null and state.unit_state.has(str(cands[0])):
		return str(state.unit_side(str(cands[0])))
	var recorded := str(pending.get("side", ""))
	if recorded != "":
		return recorded
	return str(state.active_side) if state != null else ""


## AI 选损口径放在 AI 层；这里只做一次空值兜底，避免无 ai 的测试拿不到候选。
func _ai_step_loss_pick(cands: Array) -> String:
	if ai != null and ai.has_method("choose_step_loss"):
		var picked := str(ai.choose_step_loss(cands))
		if picked != "":
			return picked
	return str(cands[0]) if not cands.is_empty() else ""


func _refresh_steploss() -> void:
	_clear_list()
	var cells := HBoxContainer.new()
	cells.add_theme_constant_override("separation", 3)
	choice_list.add_child(cells)
	for uid in _sl_choice.get("candidates", []):
		cells.add_child(_sl_cell(str(uid)))
	choice_count.text = ""
	_show_choice_undo(_sl_pick != "")
	choice_ok.disabled = _sl_pick == ""
	_place_choice_card()


func _sl_cell(uid: String) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 1)
	var on := _sl_pick == uid
	var b := PanelContainer.new()
	b.custom_minimum_size = CHOICE_CELL
	var bs := _style(Color(0.04, 0.06, 0.08, 0.98),
		Color(0.82, 0.36, 0.30) if on else Color(0.145, 0.20, 0.26), 3)
	bs.content_margin_left = 1
	bs.content_margin_right = 1
	bs.content_margin_top = 1
	bs.content_margin_bottom = 1
	b.add_theme_stylebox_override("panel", bs)
	b.mouse_filter = Control.MOUSE_FILTER_STOP
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.tooltip_text = _choice_unit_name(uid)
	b.gui_input.connect(func(e):
		if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT and e.pressed:
			_pick_steploss(uid))
	v.add_child(b)
	var tex: Texture2D = panel._counter_texture(uid) if panel != null else null
	if tex != null:
		var pic := TextureRect.new()
		pic.texture = tex
		pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(pic)
	var tag := Label.new()
	tag.text = "▼" if on else ""
	tag.add_theme_font_size_override("font_size", 8)
	tag.add_theme_color_override("font_color", Color(0.95, 0.62, 0.52))
	tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(tag)
	return v


func _pick_steploss(uid: String) -> void:
	_sl_pick = uid
	_refresh_steploss()
	_choice_focus(uid)


func _commit_steploss(uid: String) -> void:
	if _sl_choice.is_empty() or uid == "":
		return
	if _is_net():
		_net_answer({"unit": uid})
		return
	var e: Dictionary = _br_choices[0] if not _br_choices.is_empty() else {}
	if e.is_empty():
		return
	var applied := state.finish_step_loss(_sl_choice, uid)
	if applied == "":
		return
	if str(e.get("slot", "")) == "kill":
		var holder: Dictionary = e["holder"]
		var kill: Dictionary = holder.get("kill", {})
		kill["unit"] = applied
		holder["kill"] = kill
	else:
		(e["holder"] as Dictionary)["step_unit"] = applied
		(e["holder"] as Dictionary).erase("step_choice")
	_br_choices.pop_front()
	_sl_choice = {}
	_sl_pick = ""
	_close_choice()
	_set_cstage("")
	board.choice_hexes.clear()
	board.queue_redraw()
	if not _br_choices.is_empty():
		_sl_then = "barrage"
		_open_step_loss_choice()
		return
	if _sl_then == "air":
		_air_after_choice()
		return
	_barrage_pump()


func _open_retreat(steps: int) -> void:
	_hide_result_card()
	_peek_hex = ""
	panel.visible = false
	_frame_choice_target(str(_cd.get("target", "")))
	_set_cstage("retreat")
	# 撤退阶段只画青环；不要留下上一场战斗的推进蓝圈。
	board.advance_hexes.clear()
	_choice_focus("")
	board.queue_redraw()
	_csteps = steps
	_csel = []
	if _retreat_missing().is_empty():
		_confirm_retreat_paths()
		return
	choice_card.visible = true
	_place_choice_card()
	var revising := not _is_net() and not state.retreat_path_pending.is_empty()
	choice_title.text = "%s · %s" % ["重新选择撤退" if revising else "选择撤退", _side_label()]
	choice_sub.visible = true
	choice_sub.text = "撤退 %d 格" % steps
	choice_alt.visible = not _is_net() and not revising \
		and not bool(_cd.get("%s_losses_applied" % _cprefix, false))
	choice_alt.text = "少退一格"
	choice_alt.disabled = false
	choice_ok.text = "确认撤退"
	_refresh_retreat()


func _retreat_ids() -> Array:
	if _is_net() and _net_decision_kind == "retreat_hop" and _net_choice_active():
		return _choice_net_unit_ids()
	if not state.retreat_path_pending.is_empty():
		return _alive_ids(state.retreat_path_pending)
	return state.combat_retreat_units(_alive_ids(_side_ids()))


func _retreat_path(uid: String) -> Array:
	return _cretreat_paths[_cprefix].get(uid, [])


func _retreat_options(uid: String) -> Array:
	var path := _retreat_path(uid)
	if path.size() >= _csteps:
		return []
	var at := "" if path.is_empty() else str(path.back())
	if _is_net() and _net_decision_kind == "retreat_hop" and _net_choice_active():
		var info := _choice_unit_info(uid)
		var origin := str(info.get("origin", ""))
		if origin == "":
			origin = str(_net_choice_options().get("origin", ""))
		if path.is_empty():
			var first = info.get("hexes", [])
			if first is Array and not (first as Array).is_empty():
				return (first as Array).duplicate()
		if state != null and state.is_alive(uid):
			return state.retreat_next_hexes(uid, origin, at)
		return []
	var origin: String = state.retreat_origin(uid)
	if origin == "":
		origin = str(_cd.get("target", ""))
	return state.retreat_next_hexes(uid, origin, at)


func _confirm_retreat_paths() -> void:
	var paths := {}
	for uid in _retreat_ids():
		paths[uid] = _retreat_path(uid).duplicate()
	if _is_net():
		_net_answer({"paths": paths})
		return
	if not state.retreat_path_pending.is_empty():
		state.resume_retreat(paths)
		if state.retreat_loss_pending.is_empty():
			_finish_retreat_loss()
		else:
			_open_retreat_loss()
		return
	_cplan["%s_paths" % _cprefix] = paths
	_next_after_side()


func _refresh_retreat() -> void:
	var alive := _retreat_ids()
	var missing := _retreat_missing()
	if _csel.is_empty() and not missing.is_empty():
		_csel = [missing[0]]
	var focus := str(_csel[0]) if not _csel.is_empty() else ""
	var path := _retreat_path(focus)
	board.choice_hexes = _retreat_options(focus) if focus != "" else []
	if not path.is_empty():
		board.choice_hexes.append(path.back())
	_choice_focus(focus)
	board.queue_redraw()
	_clear_list()
	var order: Array = []
	var by_hex := {}
	for uid in alive:
		var hx := _choice_unit_hex(str(uid))
		if not by_hex.has(hx):
			by_hex[hx] = []
			order.append(hx)
		by_hex[hx].append(uid)
	var letters := "ABCDEFGH"
	for i in order.size():
		var letter := str(letters[i]) if i < letters.length() else str(i + 1)
		_retreat_group_row(letter, by_hex[order[i]])
	if choice_count != null:
		choice_count.text = "%d/%d" % [alive.size() - missing.size(), alive.size()]
	choice_note.visible = true
	if missing.is_empty():
		choice_note.text = "路径已选，可确认。无法继续的格数按 9.0b 结算。"
	else:
		choice_note.text = "点青环选择下一格；再点路径末格撤销。还需完成 %d 枚。" % missing.size()
	choice_ok.disabled = not missing.is_empty()
	_place_choice_card()


func _retreat_missing() -> Array:
	return _retreat_ids().filter(func(uid): return not _retreat_options(uid).is_empty())


func _retreat_group_row(letter: String, uids: Array) -> void:
	var row_box := PanelContainer.new()
	var rs := _style(Color(0.09, 0.11, 0.14, 0.95), Color(0.20, 0.26, 0.33, 1.0), 4)
	rs.content_margin_left = 3
	rs.content_margin_right = 3
	rs.content_margin_top = 1
	rs.content_margin_bottom = 1
	row_box.add_theme_stylebox_override("panel", rs)
	choice_list.add_child(row_box)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 3)
	row_box.add_child(row)
	var bar := ColorRect.new()
	bar.color = Color(0.35, 0.72, 0.80)
	bar.custom_minimum_size = Vector2(2, 0)
	row.add_child(bar)
	# 字母与完成数并进左侧窄列，不再为每组单占一行，六处堆叠才不顶出屏底。
	var tag := VBoxContainer.new()
	tag.add_theme_constant_override("separation", 0)
	tag.custom_minimum_size = Vector2(18, 0)
	row.add_child(tag)
	tag.add_child(_label(letter, 9, Color(0.62, 0.66, 0.72)))
	var picked := 0
	for uid in uids:
		if _retreat_options(str(uid)).is_empty():
			picked += 1
	tag.add_child(_label("%d/%d" % [picked, uids.size()], 8, Color(0.55, 0.82, 0.88)))
	var cells := HBoxContainer.new()
	cells.add_theme_constant_override("separation", 2)
	cells.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(cells)
	for uid in uids:
		cells.add_child(_retreat_cell(str(uid)))


func _retreat_cell(uid: String) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 0)
	var on := _csel.has(uid)
	var path := _retreat_path(uid)
	var dest := "" if path.is_empty() else str(path.back())
	var b := PanelContainer.new()
	b.custom_minimum_size = RETREAT_CELL
	var line := Color(0.55, 0.82, 0.88) if on \
		else (Color(0.42, 0.72, 0.52) if dest != "" else Color(0.145, 0.20, 0.26))
	var bs := _style(Color(0.04, 0.06, 0.08, 0.98), line, 3)
	bs.content_margin_left = 1
	bs.content_margin_right = 1
	bs.content_margin_top = 1
	bs.content_margin_bottom = 1
	b.add_theme_stylebox_override("panel", bs)
	b.mouse_filter = Control.MOUSE_FILTER_STOP
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.tooltip_text = _choice_unit_name(uid)
	b.gui_input.connect(func(e):
		if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT and e.pressed:
			_pick_retreat(uid))
	v.add_child(b)
	var tex: Texture2D = panel._counter_texture(uid) if panel != null else null
	if tex != null:
		var pic := TextureRect.new()
		pic.texture = tex
		pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(pic)
	var tag := Label.new()
	tag.text = "→" + dest if dest != "" else ("选" if on else "")
	tag.add_theme_font_size_override("font_size", 7)
	tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(tag)
	return v


func _pick_retreat(uid: String) -> void:
	if not _retreat_ids().has(uid):
		return
	_csel = [uid]
	_refresh_retreat()


func _on_choice_hex(hx: String) -> bool:
	if not choice_card.visible:
		return false
	if _cstage != "retreat":
		return false
	if not board.choice_hexes.has(hx):
		return false
	if _csel.is_empty() or not _choice_unit_alive(str(_csel[0])):
		return false
	var uid := str(_csel[0])
	var path := _retreat_path(uid)
	if not path.is_empty() and path.back() == hx:
		path.pop_back()
	else:
		path.append(hx)
	_cretreat_paths[_cprefix][uid] = path
	if _retreat_options(uid).is_empty():
		_csel.clear()
	_refresh_retreat()
	return true


func _open_advance() -> void:
	_hide_result_card()
	_peek_hex = ""
	panel.visible = false
	_frame_choice_target(str(_cd.get("target", "")))
	_set_cstage("advance")
	var target := str(_cd["target"])
	board.advance_hexes = []
	_choice_focus("")
	choice_card.visible = true
	_place_choice_card()
	choice_title.text = "战后推进 · %s" % state.side_name(_cside if _is_net() else state.active_side)
	choice_sub.visible = false
	_cadv = []
	_cpaths = {}
	_cadv_focus = ""
	board.choice_hexes.clear()
	_fill_advance()


## 推进窗共用的目标格/可用步数：联机与单人同一套查看与计数。
func _choice_advance_target() -> String:
	return str(_cd.get("target", ""))


func _choice_advance_steps() -> int:
	return int(_cd.get("def_retreat", 0))


## 推进名单可勾选，所以单选/取消后只重画名单，不重置选择。
func _fill_advance() -> void:
	_clear_list()
	var near: Array = []
	if _is_net():
		near = _choice_net_unit_ids()
	else:
		var attackers := _alive_ids(_cd.get("attacker_ids", []))
		for uid in attackers:
			if state.regular_combat_unit(uid) and state._advance_ok(uid,
					str(state.unit_state[uid]["hex"]), str(_cd["target"])):
				near.append(uid)
	var order: Array = []
	var by_hex := {}
	for uid in near:
		var hx := _choice_unit_hex(str(uid))
		if not by_hex.has(hx):
			by_hex[hx] = []
			order.append(hx)
		by_hex[hx].append(str(uid))
	var letters := "ABCDEFGH"
	for i in order.size():
		var letter := str(letters[i]) if i < letters.length() else str(i + 1)
		_advance_group_row(letter, by_hex[order[i]])
	if _cadv.is_empty() and near.is_empty():
		var hint := _label("没有单位能进目标格。", 9, Color(0.62, 0.65, 0.70))
		choice_list.add_child(hint)
	if choice_count != null:
		choice_count.text = "%d/%d" % [_cadv.size(), near.size()]
	# 推进只留一个确认键：勾了谁就谁进，一个都不勾直接确认就是不推进。
	choice_note.visible = true
	_fill_advance_note()
	choice_alt.visible = false
	choice_ok.text = "确认推进"
	choice_ok.disabled = false
	_place_choice_card()
	_refresh_advance_range()


func _advance_pick_focus() -> String:
	for uid in _cadv:
		if state.is_alive(str(uid)) and bool(state.unit_def(str(uid)).get("exploit", false)):
			return str(uid)
	for uid in _cadv:
		if state.is_alive(str(uid)):
			return str(uid)
	return ""


func _advance_path_for(uid: String) -> Array:
	return (_cpaths.get(uid, []) as Array).duplicate()


func _advance_anchor() -> String:
	if _cadv_focus != "" and _cadv.has(_cadv_focus) and state.is_alive(_cadv_focus):
		return _cadv_focus
	return _advance_pick_focus()


func _advance_can_multi() -> bool:
	var uid := _advance_anchor()
	return uid != "" and state.can_advance_multiple(uid)


## 蓝圈是“当前聚焦单位还能推进到的格”：目标格固定为第一步，之后只给它自己的路径继续点。
## 没有勾选单位时只亮目标格，提示先选单位；不代表点目标格就能自动推进。
func _refresh_advance_range() -> void:
	var out: Array = []
	var target := _choice_advance_target()
	if target != "" and state != null and state.hex_units(target).is_empty():
		out.append(target)
	var steps := _choice_advance_steps()
	var anchor := _advance_anchor()
	var path := _advance_path_for(anchor) if anchor != "" else []
	# 10.0：只有带进击能力的单位能推进超过一格；路径按当前单位单独维护。
	if anchor != "" and steps > 1 and _advance_can_multi() \
			and path.size() < steps - 1:
		var start := target if path.is_empty() else str(path.back())
		for nb in HexGrid.neighbors(start):
			var nh := str(nb)
			if out.has(nh) or path.has(nh):
				continue
			if state._advance_ok(anchor, start, nh):
				out.append(nh)
	board.advance_hexes = out
	board.choice_hexes = path.duplicate()
	_choice_focus(anchor)
	board.queue_redraw()


func _advance_group_row(letter: String, uids: Array) -> void:
	var row_box := PanelContainer.new()
	var rs := _style(Color(0.09, 0.11, 0.14, 0.95), Color(0.20, 0.26, 0.33, 1.0), 4)
	rs.content_margin_left = 3
	rs.content_margin_right = 3
	rs.content_margin_top = 1
	rs.content_margin_bottom = 1
	row_box.add_theme_stylebox_override("panel", rs)
	choice_list.add_child(row_box)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 3)
	row_box.add_child(row)
	var bar := ColorRect.new()
	bar.color = Color(0.42, 0.62, 0.92)
	bar.custom_minimum_size = Vector2(2, 0)
	row.add_child(bar)
	# 字母与已选数并进左侧窄列，不再为每组单占一行，六处堆叠才不顶出屏底。
	var tag := VBoxContainer.new()
	tag.add_theme_constant_override("separation", 0)
	tag.custom_minimum_size = Vector2(18, 0)
	row.add_child(tag)
	tag.add_child(_label(letter, 9, Color(0.62, 0.66, 0.72)))
	var picked := 0
	for uid in uids:
		if _cadv.has(str(uid)):
			picked += 1
	tag.add_child(_label("%d/%d" % [picked, uids.size()], 8, Color(0.60, 0.76, 0.96)))
	var cells := HBoxContainer.new()
	cells.add_theme_constant_override("separation", 2)
	cells.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(cells)
	for uid in uids:
		cells.add_child(_advance_cell(str(uid)))


func _advance_cell(uid: String) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 0)
	var on := _cadv.has(uid)
	var b := PanelContainer.new()
	b.custom_minimum_size = ADVANCE_CELL
	var bs := _style(Color(0.04, 0.06, 0.08, 0.98),
		Color(0.42, 0.62, 0.92) if on else Color(0.145, 0.20, 0.26), 3)
	bs.content_margin_left = 1
	bs.content_margin_right = 1
	bs.content_margin_top = 1
	bs.content_margin_bottom = 1
	b.add_theme_stylebox_override("panel", bs)
	b.mouse_filter = Control.MOUSE_FILTER_STOP
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.tooltip_text = _choice_unit_name(uid)
	b.gui_input.connect(func(e):
		if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT and e.pressed:
			_toggle_advance(uid))
	v.add_child(b)
	var tex: Texture2D = panel._counter_texture(uid) if panel != null else null
	if tex != null:
		var pic := TextureRect.new()
		pic.texture = tex
		pic.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		pic.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
		if not on:
			# 通用：没被选中的单位贴图压暗，选中才亮起来。
			pic.modulate = Color(0.36, 0.36, 0.36, 0.80)
		b.add_child(pic)
	if on:
		var mark := Label.new()
		mark.text = "✓"
		mark.add_theme_font_size_override("font_size", 10)
		mark.add_theme_color_override("font_color", Color(0.98, 0.84, 0.48))
		mark.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		mark.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
		mark.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(mark)
	# 去向标签固定占位，勾选前后行高不跳，六处堆叠总高可预期。
	var tag := Label.new()
	tag.text = ""
	if on:
		var path := _advance_path_for(uid)
		tag.text = "目标格" if path.is_empty() else "→" + str(path.back())
		tag.add_theme_color_override("font_color", Color(0.62, 0.82, 0.98))
	tag.add_theme_font_size_override("font_size", 7)
	tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(tag)
	return v


func _toggle_advance(uid: String) -> void:
	# 10.0：参战单位都能进；每个单位各自保留一条推进路径。
	if _cadv.has(uid):
		if _cadv_focus == uid:
			_cadv.erase(uid)
			_cpaths.erase(uid)
			_cadv_focus = _advance_pick_focus()
		else:
			# 已勾选但不是当前聚焦：点它切到它的路径，不取消勾选。
			_cadv_focus = uid
	else:
		_cadv.append(uid)
		if not _cpaths.has(uid):
			_cpaths[uid] = []
		_cadv_focus = uid
	_fill_advance()


## 10.0：多格推进的落点由玩家点盘面决定。再点一次最后一步就是退回上一步。
func _toggle_advance_path(hx: String) -> void:
	var steps := _choice_advance_steps()
	var target := _choice_advance_target()
	var anchor := _advance_anchor()
	if anchor == "":
		_toast("先勾选推进单位")
		return
	var path := _advance_path_for(anchor)
	if hx == target and path.is_empty():
		_toast("目标格固定为推进第一步")
		return
	if not path.is_empty() and path.back() == hx:
		path.pop_back()
	else:
		if not state.can_advance_multiple(anchor) or path.size() >= steps - 1:
			_toast("不能再推进")
			return
		var from := target if path.is_empty() else str(path.back())
		if not state._advance_ok(anchor, from, hx):
			_toast("该格不能继续推进")
			return
		path.append(hx)
	_cpaths[anchor] = path
	board.choice_hexes = path.duplicate()
	_fill_advance()


func _fill_advance_note() -> void:
	choice_note.visible = true
	if _choice_advance_steps() > 1:
		var focus := _advance_anchor()
		var path := _advance_path_for(focus) if focus != "" else []
		if _cadv.is_empty():
			choice_note.text = "先勾选推进单位；目标格固定为第一步"
		elif focus == "":
			choice_note.text = "先勾选推进单位；目标格固定为第一步"
		elif not _advance_can_multi():
			choice_note.text = "当前单位无进击能力：只能推进到目标格"
		else:
			choice_note.text = "点蓝圈选下一格（%d/%d），点末格退回；换算子各自设路径" % [
				path.size(), _choice_advance_steps() - 1]
	else:
		choice_note.text = "勾选单位；不勾直接确认＝不推进"


func _commit_choice() -> void:
	var target := str(_cd["target"])
	var overrun := bool(_cd.get("overrun", false))
	if not overrun and _is_human_side(state.active_side) \
			and int(_cd.get("atk_steps_used", 0)) == 0 \
			and state.combat_allows_advance(target, _cd.get("attacker_ids", [])):
		_open_advance()
		return
	var adv_units: Array = _cd.get("attacker_ids", []).duplicate()
	if not overrun and ai != null and not _is_human_side(state.active_side) \
			and ai.has_method("choose_advance_units"):
		adv_units = ai.choose_advance_units(target, _cd.get("attacker_ids", []))
	state.finish_combat_advance(_cd, adv_units)
	_close_choice()
	_after_choice()


func _after_choice() -> void:
	_peek_hex = ""
	_refresh()
	# 战果已经由 `_commit_assign` 的结算卡展示并进入损失/撤退/推进流程；
	# 这里再贴一次同一张战斗卡就是重复显示。应用战果后只刷新盘面，不再弹回结算卡。
	if result_card != null:
		result_card.visible = false
	if result_timer != null:
		result_timer.stop()


func _close_choice() -> void:
	choice_card.visible = false
	if choice_undo != null:
		choice_undo.visible = false
	_peek_hex = ""
	panel.visible = false
	_csel = []
	_cadv = []
	_cadv_focus = ""
	_cpaths = {}
	_orp_target = ""
	_orp_ids = []
	_orp_pick = ""
	_choice_focus("")
	board.choice_hexes.clear()
	board.advance_hexes.clear()
	board.queue_redraw()
	# 选择窗关闭即退出结算阶段，避免上一步的 _cstage 残留挡住后续操作。
	_set_cstage("")


## 增援阶段左侧可能同时展开补充兵窗和拆分子窗；堆叠栏放到它们下方，
## 下方放不下时挪到左侧窗口右边，保证点开堆叠后算子行始终可点。
func _stack_panel_position() -> Vector2:
	var bottom := 52.0
	var right := 10.0
	if repl_window != null and repl_window.visible:
		bottom = maxf(bottom, repl_window.position.y + repl_window.size.y + 4.0)
		right = maxf(right, repl_window.position.x + repl_window.size.x + 6.0)
	if air_pick_window != null and air_pick_window.visible:
		bottom = maxf(bottom, air_pick_window.position.y + air_pick_window.size.y + 4.0)
		right = maxf(right, air_pick_window.position.x + air_pick_window.size.x + 6.0)
	# 按堆叠上限预留高度；贴底仍放不下就放到左侧窗口右边。
	if right > 10.0 and bottom + 170.0 > size.y - 8.0:
		return Vector2(right, 52)
	return Vector2(10, bottom)


## 结算卡 / 预判卡 / 战果窗已经把这些数字写在卡上，左侧堆叠窗再出现就是重复。
## 只有玩家主动点别的堆叠（_peek_hex）时才允许它露出来。
func _panel_blocked() -> bool:
	if choice_card != null and choice_card.visible:
		return true
	if result_card != null and result_card.visible:
		return true
	return false


## 战果窗开着时点别的堆叠：只把左侧窗切成那一摞的内容，不改结算状态，
## 也不打断当前这一侧的选点（撤退环 / 推进勾选都保留）。
func _peek_stack(hx: String) -> void:
	if state == null:
		return
	var ids: Array = state.hex_units(hx)
	var shown: Array = ids if _is_solo() else _own_ids(ids)
	if shown.is_empty():
		_peek_hex = ""
		panel.visible = false
		return
	_peek_hex = hx
	selected_hex = hx
	selected_units = shown.duplicate()
	stack_all = shown.duplicate()
	selected_unit = _primary_unit(selected_units, "")
	stack_expanded = selected_units.size() > 1
	selected_stacks.clear()
	# 看别的堆叠只是看：不带着上一条移动范围过来。
	_reachable_all.clear()
	_reach_field = {}
	_reach_sig = {}
	_reach_fields = {}
	_movement_targets.clear()
	board.range_hexes.clear()
	board.mode = "normal"
	board.selected_hex = hx
	board.selected_units = selected_units.duplicate()
	board.selected_unit = selected_unit
	board.queue_redraw()
	panel.visible = true
	panel.position = _stack_panel_position()
	panel.set_context(hx, stack_all, selected_unit, stack_expanded, 1, selected_units)


func _clear_list() -> void:
	for n in choice_list.get_children():
		choice_list.remove_child(n)
		n.queue_free()


func _alive_ids(ids: Array) -> Array:
	var out: Array = []
	for uid in ids:
		if state.is_alive(uid):
			out.append(uid)
	return out


func _strongest(ids: Array, prefix: String) -> String:
	var best := ""
	var best_v := -1.0
	for uid in ids:
		var v := state.printed_attack(uid) if prefix == "atk" else state.printed_defense(uid)
		if v > best_v:
			best_v = v
			best = uid
	return best


## 8.0a 比较的是印刷攻/防。并列最高时不替玩家选：每支并列最强的单位都可点。
func _loss_value(uid: String, prefix: String) -> float:
	if prefix == "atk":
		return float(state.printed_attack(uid))
	return float(state.printed_defense(uid))


func _best_loss_value(ids: Array, prefix: String) -> float:
	var best := -1.0
	for uid in ids:
		best = maxf(best, _loss_value(str(uid), prefix))
	return best


func _loss_cap_text(prefix: String) -> String:
	return "攻击力最高的单位" if prefix == "atk" else "防御力最高的单位"


func _side_label() -> String:
	return state.side_name(_cside)


func _num_text(v: float) -> String:
	return str(int(v)) if absf(v - roundf(v)) < 0.05 else "%.1f" % v


## 本机可操作方：PVE 只玩家侧；联机只本机固定席位；SOLO/同机 PVP 两边都算。
func _is_human_side(side: String) -> bool:
	if _is_pve():
		return side == player_side
	if local_side != "":
		return side == local_side
	return true


## 1.6b：裁判把行动权临时交给插入方；本机不是插入方时，盘面与结束阶段都先停手。
func _net_interrupt_blocks() -> bool:
	if not _is_net() or _net_interrupt.is_empty():
		return false
	var me := local_side
	if me == "":
		me = str(_viewer_side())
	return me != "" and str(_net_interrupt.get("side", "")) != me


## 1.6b：只有“需要先宣布再结算”且有插入方的作品（罗斯托夫）才走两段炮击；
## 其他作品保持原来的原子 barrage 命令，不额外添一步确认。
func _net_barrage_window() -> bool:
	if not _is_net() or state == null or state.profile == null:
		return false
	if not state.profile.has_method("barrage_declaration_required") \
			or not state.profile.has_method("air_strike_interrupt_side"):
		return false
	return bool(state.profile.barrage_declaration_required()) \
		and str(state.profile.air_strike_interrupt_side()) != ""


func _net_pending_barrage_mine() -> bool:
	if not _is_net() or _net_pending_barrage.is_empty():
		return false
	var me := local_side
	if me == "":
		me = str(_viewer_side())
	return me != "" and str(_net_pending_barrage.get("side", "")) == me


func _pending_barrage_units() -> Array:
	var raw = _net_pending_barrage.get("units", [])
	return (raw as Array).duplicate() if raw is Array else []


func _clear_barrage_panel_state() -> void:
	barrage_target = ""
	barrage_candidates.clear()
	barrage_picked.clear()
	barrage_air_picks.clear()


## 结算卡里那句“怎么算”：损失按 8.0a/b 先均摊再由玩家分配，
## 撤退按 9.1a 由拥有者选落点（9.2 可改判损失）。
## 先后顺序由窗口的实际交互体现，底注不再另写字。
func _settle_hint(d: Dictionary) -> String:
	var dl := int(d.get("def_loss", 0))
	var dr := int(d.get("def_retreat", 0))
	var al := int(d.get("atk_loss", 0))
	var ar := int(d.get("atk_retreat", 0))
	if dl == 0 and dr == 0 and al == 0 and ar == 0:
		return ""
	var dp := "损 %d · 退 %d" % [dl, dr] if dl > 0 or dr > 0 else ""
	var ap := "损 %d · 退 %d" % [al, ar] if al > 0 or ar > 0 else ""
	if dp != "" and ap != "":
		return "守方%s · 攻方%s" % [dp, ap]
	if dp != "":
		return "守方%s" % dp
	return "攻方%s" % ap


## 撤退/推进要在地图上点格，把目标格从右侧面板底下挪到画面中间偏左。
func _frame_choice_target(hx: String) -> void:
	if hx == "":
		return
	# 窗口分居左右两侧，目标格就留在画面正中。
	board.focus_hex(hx)
	board._clamp_view()
	board.queue_redraw()


# ---------------------------------------------------------------- 联机盘面
func _process(_delta: float) -> void:
	_update_hex_tip_timer()
	if _is_net():
		_net_in_process = true
		_net_poll()
		_net_in_process = false


func _net_client():
	if net_host != null:
		return net_host.client
	if net_guest != null:
		return net_guest.client
	return null


func _net_build_overlay() -> void:
	_net_status_last = ""
	_net_status_label = _label("联机盘面", 10, Color(0.94, 0.78, 0.42))
	_net_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_net_status_label.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	_net_status_label.offset_left = -560
	_net_status_label.offset_top = 8
	_net_status_label.offset_right = -14
	_net_status_label.offset_bottom = 30
	_net_status_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_net_status_label)

	_net_decision_panel = PanelContainer.new()
	var ps := _style(Color(0.055, 0.046, 0.034, 0.98), Color(0.80, 0.58, 0.24, 1.0), 6)
	ps.content_margin_left = 10
	ps.content_margin_right = 10
	ps.content_margin_top = 8
	ps.content_margin_bottom = 8
	_net_decision_panel.add_theme_stylebox_override("panel", ps)
	_net_decision_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_RIGHT)
	_net_decision_panel.offset_left = -438
	_net_decision_panel.offset_right = -14
	_net_decision_panel.offset_top = -190
	_net_decision_panel.offset_bottom = 190
	_net_decision_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_net_decision_panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	_net_decision_panel.add_child(box)
	_net_decision_title = _label("等待选择", 12, Color(0.96, 0.84, 0.56))
	_net_decision_title.custom_minimum_size = Vector2(0, 24)
	box.add_child(_net_decision_title)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	_net_decision_body = VBoxContainer.new()
	_net_decision_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_net_decision_body.add_theme_constant_override("separation", 4)
	scroll.add_child(_net_decision_body)
	_net_decision_panel.visible = false
	_ensure_overlay_palette()
	_ensure_overlay_erase_palette()
	_sync_net_overlay_tools_ui()
	_net_sync_board_overlay()


## 联机协作覆盖层只负责转发与显示，不碰命令、序号、存档或规则。
func _sync_net_overlay_tools_ui() -> void:
	var on := _is_net() and board != null
	if overlay_paint_button != null:
		overlay_paint_button.visible = on
	if overlay_mark_button != null:
		overlay_mark_button.visible = on
	if overlay_erase_button != null:
		overlay_erase_button.visible = on
	if overlay_clear_button != null:
		overlay_clear_button.visible = on
	if overlay_erase_size_button != null:
		overlay_erase_size_button.visible = false
	if overlay_color_button != null:
		overlay_color_button.visible = false
	if on:
		_refresh_net_overlay_tool_buttons()
	if tool_bar != null and tool_bar.get_child_count() > 0:
		var box := tool_bar.get_child(0) as HBoxContainer
		if box != null:
			tool_bar.offset_left = -8.0 - box.get_combined_minimum_size().x


func _refresh_net_overlay_tool_buttons() -> void:
	var cur := str(board.overlay_tool) if board != null else ""
	if overlay_paint_button != null:
		_paint_toggle(overlay_paint_button, cur == "paint")
	if overlay_mark_button != null:
		_paint_toggle(overlay_mark_button, cur == "mark")
	if overlay_erase_button != null:
		_paint_toggle(overlay_erase_button, cur == "erase")
	if overlay_erase_size_button != null:
		overlay_erase_size_button.visible = _is_net() and cur == "erase"
		overlay_erase_size_button.text = "大小 %d" % int(board.overlay_erase_radius) if board != null else "大小"
	if overlay_color_button != null:
		overlay_color_button.visible = _is_net() and cur == "paint"
		overlay_color_button.add_theme_color_override("font_color",
			board.overlay_paint_color_value() if board != null else Color(0.85, 0.64, 0.29))


func _ensure_overlay_erase_palette() -> void:
	if overlay_erase_palette != null or board == null:
		return
	overlay_erase_palette = PopupPanel.new()
	add_child(overlay_erase_palette)
	var box := HBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	overlay_erase_palette.add_child(box)
	var rng: Vector2 = board.overlay_erase_radius_range()
	overlay_erase_size_slider = HSlider.new()
	overlay_erase_size_slider.min_value = rng.x
	overlay_erase_size_slider.max_value = rng.y
	overlay_erase_size_slider.step = 2.0
	overlay_erase_size_slider.value = float(board.overlay_erase_radius)
	overlay_erase_size_slider.custom_minimum_size = Vector2(160, 24)
	overlay_erase_size_slider.value_changed.connect(_on_net_erase_size_changed)
	box.add_child(overlay_erase_size_slider)
	overlay_erase_size_label = _label(str(int(board.overlay_erase_radius)), 10, Color(0.85, 0.64, 0.29))
	overlay_erase_size_label.custom_minimum_size = Vector2(26, 0)
	box.add_child(overlay_erase_size_label)


func _open_net_overlay_erase_palette() -> void:
	if board == null:
		return
	_ensure_overlay_erase_palette()
	if overlay_erase_palette == null or overlay_erase_size_button == null:
		return
	if overlay_erase_size_slider != null:
		overlay_erase_size_slider.set_value_no_signal(float(board.overlay_erase_radius))
	var r := overlay_erase_size_button.get_global_rect()
	overlay_erase_palette.popup(Rect2i(Vector2i(int(r.position.x), int(r.position.y - 46)), Vector2i(8, 8)))


func _on_net_erase_size_changed(v: float) -> void:
	if board == null:
		return
	board.set_overlay_erase_radius(v)
	if overlay_erase_size_label != null:
		overlay_erase_size_label.text = str(int(v))
	if overlay_erase_size_button != null:
		overlay_erase_size_button.text = "大小 %d" % int(v)


func _ensure_overlay_palette() -> void:
	if overlay_palette != null or board == null:
		return
	overlay_palette = PopupPanel.new()
	add_child(overlay_palette)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	overlay_palette.add_child(row)
	var palette: Array = board.overlay_paint_palette()
	for i in palette.size():
		var col: Color = palette[i]
		var b := Button.new()
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = Vector2(26, 26)
		b.add_theme_stylebox_override("normal", _style(col, Color(0.05, 0.04, 0.03, 0.9), 4))
		b.add_theme_stylebox_override("hover", _style(col.lightened(0.2), Color(1, 1, 1, 0.95), 4))
		b.add_theme_stylebox_override("pressed", _style(col.darkened(0.15), Color(1, 1, 1, 0.95), 4))
		b.pressed.connect(func(): _pick_net_paint_color(i))
		row.add_child(b)


func _open_net_overlay_palette() -> void:
	if board == null:
		return
	_ensure_overlay_palette()
	if overlay_palette == null or overlay_color_button == null:
		return
	var r := overlay_color_button.get_global_rect()
	overlay_palette.popup(Rect2i(Vector2i(int(r.position.x), int(r.position.y - 46)), Vector2i(8, 8)))


func _pick_net_paint_color(idx: int) -> void:
	if board == null:
		return
	board.set_overlay_paint_color(idx)
	if overlay_palette != null:
		overlay_palette.hide()
	_refresh_net_overlay_tool_buttons()


func _toggle_net_overlay_tool(tool: String) -> void:
	if board == null or not _is_net():
		return
	var cur := str(board.overlay_tool)
	board.set_overlay_tool("" if cur == tool else tool)
	_refresh_net_overlay_tool_buttons()


func _on_net_overlay_clear_all() -> void:
	if board == null or not _is_net():
		return
	board.overlay_clear_all()


func _on_board_overlay_action(op: String, payload: Dictionary) -> void:
	if not _is_net() or board == null:
		return
	var c = _net_client()
	if c == null or not c.has_method("overlay"):
		return
	c.overlay(op, payload)


func _net_sync_board_overlay() -> void:
	if board != null:
		board.set_overlay_context(_is_net(), _net_my_suit, net_seat)


func _net_apply_overlay_updates(c) -> void:
	if board == null or c == null:
		return
	var snap_pending = c.get("overlay_snapshot_pending")
	if snap_pending != null and bool(snap_pending):
		c["overlay_snapshot_pending"] = false
		var snap = c.get("overlay_snapshot")
		board.apply_overlay_snapshot(snap if snap is Dictionary else {})
	var raw_ops = c.get("overlay_ops")
	if raw_ops is Array and not (raw_ops as Array).is_empty():
		var ops: Array = (raw_ops as Array).duplicate()
		c["overlay_ops"] = []
		for raw in ops:
			if raw is Dictionary:
				board.apply_overlay_op(str((raw as Dictionary).get("op", "")), raw)


func _net_reset_view_cache() -> void:
	_net_refresh_due = false
	_net_refresh_force = false
	_net_local_op_pending = false
	_net_meta_seq = -2
	_net_meta_welcome = -2
	_net_host_ai_sig = -2
	_net_host_ai_sides_n = -1
	_net_last_seq = -1
	_net_game_over_shown = false
	_net_last_decision_id = ""
	_net_decision_dirty = false
	_net_last_welcome = -1
	_net_last_combat_sig = ""
	_net_last_air_sig = ""
	_net_last_engineer_sig = ""
	_net_move_pending = {}
	_net_pending_finish_ids = []
	_net_undo_info = {}
	_net_undo_pending = false
	_net_phase_locks = {}
	_net_my_phase_locked = false
	_net_team_size = 1
	_net_my_suit = -1
	_net_end_pending_seq = -1
	_net_host_ai_error = ""
	_net_interrupt = {}
	_net_interrupt_requested = ""
	_net_pending_barrage = {}
	_air_pick_busy = false
	_net_view_dirty_refresh = false
	_clear_barrage_panel_state()
	if is_instance_valid(_net_decision_panel):
		_net_decision_panel.visible = false
	_net_close_choice_card()
	_net_decision_data = {}
	_net_decision_id = ""
	_net_decision_kind = ""
	if reinf_window != null:
		reinf_window.visible = false
	if reinf_open_button != null:
		reinf_open_button.visible = false
	if bridge_window != null:
		bridge_window.visible = false
	_reinf_sig = ""


func _net_request_refresh(force: bool = false) -> void:
	_net_refresh_due = true
	if force:
		_net_refresh_force = true


func _net_flush_refresh_now() -> void:
	_net_refresh_due = false
	_net_refresh_force = false
	_net_refresh_last_ms = Time.get_ticks_msec()
	_net_refresh_count += 1
	_net_view_dirty_refresh = true
	_refresh()
	_net_view_dirty_refresh = false


func _net_maybe_flush_refresh() -> void:
	if not _net_refresh_due:
		return
	var now := Time.get_ticks_msec()
	if _net_refresh_force or not _net_in_process \
			or now - _net_refresh_last_ms >= NET_UI_REFRESH_MS:
		_net_flush_refresh_now()


func _net_poll() -> void:
	var refresh_force := false
	if net_host != null:
		net_host.poll()
		var host_sess = net_host.session
		if host_sess != null:
			var raw_ai_sig = host_sess.get("ai_report_seq")
			var ai_sig := int(raw_ai_sig) if raw_ai_sig != null else -1
			var raw_ai_sides = host_sess.get("ai_sides")
			var ai_sides_n := (raw_ai_sides as Dictionary).size() if raw_ai_sides is Dictionary else 0
			if ai_sig != _net_host_ai_sig or ai_sides_n != _net_host_ai_sides_n:
				_net_host_ai_sig = ai_sig
				_net_host_ai_sides_n = ai_sides_n
				_net_sync_ai_view(_net_host_ai_view())
		if net_host.host != null:
			# AI 停表以前只写进 DirectHost.last_error，房主界面看不到会像无限等待。
			var raw_ai_err = net_host.host.get("last_error")
			var host_ai_err := str(raw_ai_err) if raw_ai_err != null else ""
			if host_ai_err != _net_host_ai_error:
				_net_host_ai_error = host_ai_err
				if host_ai_err.begins_with("AI 停表"):
					_toast("联机：" + host_ai_err)
	elif net_guest != null:
		net_guest.poll()
	var c = _net_client()
	if c == null:
		return
	var raw_view = c.get("view")
	var meta_seq := int(c.seq)
	var meta_wcount := int(c.get("welcome_count")) if c.get("welcome_count") != null else 0
	if raw_view is Dictionary and not (raw_view as Dictionary).is_empty():
		if meta_seq != _net_meta_seq or meta_wcount != _net_meta_welcome:
			_net_meta_seq = meta_seq
			_net_meta_welcome = meta_wcount
			_net_read_view_meta(raw_view)
	else:
		_net_meta_seq = -2
		_net_meta_welcome = -2
		_net_undo_info = {}
		_net_phase_locks = {}
		_net_my_phase_locked = false
		_net_team_size = 1
	_net_sync_board_overlay()
	_net_apply_overlay_updates(c)
	if net_guest != null:
		_net_apply_log_updates(c)
	# 丢包/切后台后序号可能停在上一手：让会话自己探一次全量局面。
	if c.has_method("watchdog"):
		c.watchdog(Time.get_ticks_msec())
	if is_instance_valid(_net_status_label):
		_net_refresh_status()
	var err_serial := int(c.get("error_seq")) if c.get("error_seq") != null else 0
	var new_reject: bool = c.last_error != "" and (
		c.last_error != _net_last_error
		or (err_serial > 0 and err_serial != _net_last_error_seq))
	if new_reject:
		_net_last_error = c.last_error
		_net_local_op_pending = false
		_net_request_refresh(true)
		if err_serial > 0:
			_net_last_error_seq = err_serial
		_net_move_pending = {}
		_net_pending_finish_ids = []
		_net_undo_pending = false
		_net_end_pending_seq = -1
		# 被拒后允许当前待选重新弹出：玩家能改选或重试，而不是窗已关死。
		_net_decision_dirty = true
		# 空袭等回包期间收到拒绝：恢复点名窗可操作，别让“等待结算…”卡死。
		if _air_pick_busy:
			_air_pick_busy = false
			if air_pick_window != null and air_pick_window.visible:
				_refresh_air_pick_state()
		# 客机的拒绝是异步回包，_net_submit() 返回时还没到；必须在这里转成
		# 可见提示，否则服务端拒绝后界面表现为“点了没反应”。
		if net_guest != null:
			var reject_code := str((c.get("last_result") as Dictionary).get("code", "")) \
				if c.get("last_result") is Dictionary else ""
			_toast(_net_reject_toast(reject_code, c.last_error))
	elif c.last_error == "" and _net_last_error != "":
		_net_last_error = ""
		_net_last_error_seq = 0
	if net_guest != null and net_guest.status == "error":
		# 终态错误（房主关闭房间/席位失效等）：弹一次提示，确认后回主菜单；
		# 不能只把状态栏改掉让玩家留在冻住的盘面上。
		if not _net_disconnect_shown:
			_net_disconnect_shown = true
			_show_message("联机已断开", str(net_guest.error))
			_dialog_exits = true
			if dialog_ok != null:
				dialog_ok.text = "回主菜单"
		_net_reset_view_cache()
		return
	if net_host != null and net_host.host != null and net_host.host.relay_dead():
		if not _net_disconnect_shown:
			_net_disconnect_shown = true
			_show_message("联机已断开", str(net_host.host.last_error))
			_dialog_exits = true
			if dialog_ok != null:
				dialog_ok.text = "回主菜单"
		_net_reset_view_cache()
		return
	if net_guest != null and net_guest.status == "reconnecting":
		# 断线重连期间不要拿旧序号继续套局面；等新 welcome 到达后强制重放一次，
		# 这样裁判重启后序号恰好没变也能恢复本席待选窗。
		_net_reset_view_cache()
		return
	if net_guest != null and net_guest.status == "ready":
		_net_disconnect_shown = false
	if int(c.seq) < 0:
		# 客机热重连时 ClientSession 会清空旧序号；等新的 welcome 到达后，
		# 即使服务端序号恰好与断线前相同，也必须重新应用本席局面与待选。
		_net_reset_view_cache()
		return
	# resync welcome 不改 seq：靠 welcome 计数变化强制重新评估当前待选，
	# 否则补同步回来后同一 id 的待选窗不会再弹（玩家点过确认但命令丢了）。
	var wcount := int(c.get("welcome_count")) if c.get("welcome_count") != null else 0
	if wcount != _net_last_welcome:
		_net_last_welcome = wcount
		refresh_force = true
		_net_decision_dirty = true
		_net_undo_pending = false
		_net_end_pending_seq = -1
		# 补同步/重连拿到的是全量局面：上次挂起的移动命令已不再可信，
		# 不清掉会让后续“点落点”在 _net_walk_to 里被静默吞掉。
		_net_move_pending = {}
		_net_pending_finish_ids = []
		if _air_pick_busy:
			_air_pick_busy = false
			if air_pick_window != null and air_pick_window.visible:
				_refresh_air_pick_state()
	if int(c.seq) != _net_last_seq:
		var undo_acked := _net_undo_pending
		_net_last_seq = int(c.seq)
		_net_undo_pending = false
		_net_end_pending_seq = -1
		# 收到新回执：即使待选 id 没变（同一项还要继续作答），也要重开窗。
		_net_decision_dirty = true
		if net_guest != null:
			var change := {}
			if c.has_method("consume_view_change"):
				change = c.consume_view_change()
			if change is Dictionary and not bool(change.get("full", true)):
				ViewMirror.apply_delta(state, c.view, change)
			else:
				ViewMirror.apply(state, c.view)
			_net_sync_ai_view(c.view)
		var old_interrupt := _net_interrupt.duplicate(true)
		_net_interrupt = (c.view.get("interrupt", {}) as Dictionary).duplicate(true)
		if _net_interrupt_requested != "" and not _net_interrupt.is_empty() \
				and str(_net_interrupt.get("side", "")) == _net_interrupt_requested:
			_net_interrupt_requested = ""
		elif _net_interrupt_requested != "" and _net_interrupt.is_empty():
			# 插入命令被裁判拒绝或已结束：不要留着一笔发不出去的插入请求。
			_net_interrupt_requested = ""
		var old_pending := _net_pending_barrage.duplicate(true)
		var raw_pending = c.view.get("pendingBarrage", {})
		_net_pending_barrage = (raw_pending as Dictionary).duplicate(true) \
			if raw_pending is Dictionary else {}
		if not old_pending.is_empty() and _net_pending_barrage.is_empty():
			_clear_barrage_panel_state()
		_net_consume_air(c.view)
		_net_consume_engineer(c.view)
		var seq_force := refresh_force or _net_local_op_pending
		_net_local_op_pending = false
		if not _net_interrupt.is_empty() != not old_interrupt.is_empty() \
				or str(_net_interrupt.get("side", "")) != str(old_interrupt.get("side", "")) \
				or _net_pending_barrage != old_pending:
			seq_force = true
		_net_request_refresh(seq_force)
		_net_refresh_status()
		if undo_acked:
			_toast("已撤回一步")
		if net_guest != null:
			var guest_fx = c.get("fx")
			if guest_fx is Array:
				_net_replay_fx(guest_fx)
		_net_show_combat(c.view)
		_net_resolve_pending_move()
	var d: Dictionary = c.decision
	var did := str(d.get("id", ""))
	var dirty := _net_decision_dirty
	_net_decision_dirty = false
	if did != _net_last_decision_id or (dirty and did != ""):
		_net_last_decision_id = did
		_net_request_refresh(true)
		_net_show_decision(d)
	# 联机走 _net_submit，没有本地 _on_action("end") 的收尾分支；裁判把
	# gameOver 下发到本席视图后，两端都要在这里自动弹出同一张结算窗。
	# 重连/重放会先清缓存，因此断线进终局也能补弹一次。
	if bool(state.game_over) and not _net_game_over_shown:
		_net_game_over_shown = true
		_net_request_refresh(true)
		if _net_decision_panel != null:
			_net_decision_panel.visible = false
		_show_game_over()
	_net_maybe_flush_refresh()


## 客机公共战报同步：welcome 给全量，committed 给新增行，补齐后导出的战报与主机一致。
func _net_apply_log_updates(c) -> void:
	if state == null or c == null:
		return
	var reset_logs = c.get("logs_reset") if c.get("logs_reset_pending") == true else null
	if c.get("logs_reset_pending") == true:
		c["logs_reset_pending"] = false
		if reset_logs is Array:
			state.apply_log_updates(reset_logs, true)
		c["logs_reset"] = []
	var delta = c.get("logs_delta")
	if delta is Array and not (delta as Array).is_empty():
		state.apply_log_updates(delta, false)
		c["logs_delta"] = []


func _net_read_view_meta(view) -> void:
	if not (view is Dictionary) or (view as Dictionary).is_empty():
		return
	var v: Dictionary = view
	var raw_undo = v.get("undo", {})
	_net_undo_info = (raw_undo as Dictionary).duplicate() if raw_undo is Dictionary else {}
	var raw_locks = v.get("phaseLocks", {})
	_net_phase_locks = (raw_locks as Dictionary).duplicate(true) if raw_locks is Dictionary else {}
	_net_my_phase_locked = bool(v.get("phaseLocked", false))
	_net_team_size = maxi(1, int(v.get("teamSize", 1)))
	_net_my_suit = int(v.get("seatSuit", -1))


func _net_multi_phase_lock_active() -> bool:
	if not _is_net() or state == null or state.game_over:
		return false
	var lock_side := str(state.setup_side) if bool(state.setup_active) else str(state.active_side)
	return lock_side == local_side and int(_net_phase_locks.get("need", 1)) > 1


func _net_reject_toast(code: String, fallback: String) -> String:
	# 多人同方同时操作很常见：队友先一步提交导致序号过期，不是故障，
	# 自动补同步后直接说明“队友已先一步操作”，不要丢一串底层序号错误。
	if code == "STALE_SEQ" and _net_team_size > 1 and state != null \
			and str(state.active_side) == local_side:
		return "联机：队友已先一步操作，已同步局面"
	return "联机：" + fallback


func _net_apply_view(view: Dictionary) -> void:
	if view.is_empty():
		return
	_net_read_view_meta(view)
	ViewMirror.apply(state, view)
	_net_sync_ai_view(view, false)
	_net_consume_engineer(view)
	_net_interrupt = (view.get("interrupt", {}) as Dictionary).duplicate(true)
	if _net_interrupt_requested != "" and not _net_interrupt.is_empty() \
			and str(_net_interrupt.get("side", "")) == _net_interrupt_requested:
		_net_interrupt_requested = ""
	elif _net_interrupt_requested != "" and _net_interrupt.is_empty():
		_net_interrupt_requested = ""
	var raw_pending = view.get("pendingBarrage", {})
	_net_pending_barrage = (raw_pending as Dictionary).duplicate(true) \
		if raw_pending is Dictionary else {}


## 提交联机空投/调整前，把该算子所在的一排提前存下来，供回执后的自动续选使用。
func _net_capture_air_pool(uid: String) -> void:
	_net_air_pool_uid = uid
	_net_air_pool = _airdrop_row_units(uid)


func _net_air_row_for(uid: String) -> Array:
	if uid != "" and uid == _net_air_pool_uid and not _net_air_pool.is_empty():
		return _net_air_pool
	return _airdrop_row_units(uid)


## 裁判返回的空降结果只在下发到本席时提示一次；同一 seq 的后续刷新不重复弹卡。
func _net_consume_air(view: Dictionary) -> void:
	var air: Dictionary = view.get("air", {})
	var last: Dictionary = air.get("last", {})
	if last.is_empty():
		return
	var sig := "%d|%s|%s" % [int(last.get("seq", -1)), str(last.get("kind", "")),
		str(last.get("uid", ""))]
	if sig == _net_last_air_sig:
		return
	_net_last_air_sig = sig
	var kind := str(last.get("kind", ""))
	if kind == "air_plan":
		# 联机轴心每安排一单，裁判会把 dropSelected 清空；在本地把同一排的
		# 下一枚选中，否则 24/36/72 点的整波要反复回名册点算子。
		var plan_uid := str(last.get("uid", ""))
		if plan_uid == "":
			return
		var plan_row: Array = _net_air_row_for(plan_uid)
		var plan_next := _advance_airdrop_selection(plan_uid, plan_row)
		if plan_next != "":
			_toast("已选下一枚 %s，继续点落点" % state.unit_name(plan_next))
		return
	if kind != "air_drop" and kind != "air_adjust":
		return
	var uid := str(last.get("uid", ""))
	var res: Dictionary = last.get("result", {})
	if uid == "" or res.is_empty():
		return
	var row_units: Array = _net_air_row_for(uid)
	_show_drop_result(uid, res)
	if not bool(res.get("pending", false)):
		var nxt := _advance_airdrop_selection(uid, row_units)
		if nxt != "":
			_toast("已选下一枚 %s，继续点落点" % state.unit_name(nxt))


## 裁判返回的工兵作业结果只提示一次；架桥仍和单机一样弹掷骰结算卡。
func _net_consume_engineer(view: Dictionary) -> void:
	var last: Dictionary = view.get("lastEngineer", {})
	if last.is_empty():
		return
	var sig := "%d|%s|%s|%s|%s" % [int(last.get("seq", -1)),
		str(last.get("side", "")), str(last.get("kind", "")),
		str(last.get("uid", "")), str(last.get("hex", ""))]
	if sig == _net_last_engineer_sig:
		return
	_net_last_engineer_sig = sig
	if str(last.get("side", "")) != local_side:
		return
	var kind := str(last.get("kind", ""))
	var uid := str(last.get("uid", ""))
	var hx := str(last.get("hex", ""))
	var uname := str(last.get("unitName", uid))
	if kind == "bridge":
		var built := bool(last.get("built", false))
		var roll := int(last.get("roll", 0))
		var lines: Array[String] = []
		lines.append(uname)
		lines.append("架桥掷骰 %d → %s" % [roll, "成功" if built else "失败"])
		if built:
			lines.append("桥已建成 → %s" % hx)
		else:
			lines.append("下个移动阶段可再试一次")
		_show_result_card("架桥", lines, [roll])
	elif kind == "ferry_down":
		_toast("渡口已撤，%s 落岸" % hx)
	elif kind == "setup_ferry":
		var banks: Array = last.get("banks", [])
		if banks.size() >= 2:
			_toast("初设指定渡口 → %s ↔ %s（%s）" % [
				str(banks[0]), str(banks[1]), uname])
		else:
			_toast("初设指定渡口 → %s（%s）" % [hx, uname])
	elif kind == "ferry":
		if bool(last.get("fullHex", false)):
			var banks: Array = last.get("banks", [])
			var ba := str(banks[0]) if banks.size() > 0 else hx
			var bb := str(banks[1]) if banks.size() > 1 else hx
			_toast("跨整格渡口已建 → %s ↔ %s（%s 下水摆渡）" % [ba, bb, uname])
		else:
			_toast("渡口已建 → %s" % hx)
	elif kind == "canal_bridge":
		_toast("已开始架桥 → %s" % hx)


func _net_submit(kind: String, payload: Dictionary) -> bool:
	if _net_busy:
		return false
	if kind in ["end_phase", "setup_confirm"] and net_guest != null and _net_end_pending_seq >= 0:
		return false
	if kind not in ["end_phase", "setup_confirm"] and _net_my_phase_locked:
		_toast("你已锁定本阶段；再点一次「结束阶段」或「确认初设」可取消锁定")
		return false
	var c = _net_client()
	if c == null:
		_toast("联机尚未入席")
		return false
	_net_busy = true
	_net_local_op_pending = true
	var r: Dictionary
	if net_host != null:
		r = net_host.submit(kind, payload)
	else:
		r = net_guest.submit(kind, payload)
	_net_busy = false
	if not bool(r.get("ok", false)):
		_net_local_op_pending = false
		var msg := str(r.get("detail", r.get("error", "裁判拒绝")))
		_toast(_net_reject_toast(str(r.get("code", "")), msg))
		return false
	if kind in ["end_phase", "setup_confirm"] and net_guest != null \
			and _net_multi_phase_lock_active():
		_net_end_pending_seq = int(c.seq)
	_net_poll()
	if kind in ["end_phase", "setup_confirm"]:
		_sync_end_button_state()
	return true


func _net_answer(choice: Dictionary) -> void:
	if _net_busy or _net_decision_data.is_empty():
		return
	var c = _net_client()
	if c == null:
		return
	_net_busy = true
	_net_local_op_pending = true
	var r: Dictionary
	if net_host != null:
		r = net_host.answer(_net_decision_kind, choice)
	else:
		r = net_guest.answer(_net_decision_kind, choice)
	_net_busy = false
	if not bool(r.get("ok", false)):
		_net_local_op_pending = false
		var msg := str(r.get("detail", r.get("error", "裁判拒绝")))
		_toast("联机待选：" + msg)
		return
	if _net_decision_kind == "reinforcement":
		if reinf_window != null:
			reinf_window.visible = false
		if reinf_open_button != null:
			reinf_open_button.visible = false
		_reinf_sig = ""
	if _net_decision_kind == "bridge" and bridge_window != null:
		bridge_window.visible = false
	_net_decision_data = {}
	_net_decision_id = ""
	_net_decision_kind = ""
	# 不清 _net_last_decision_id：客机提交只是入中继队列，回执还没到，
	# 此刻 poll 拿到的仍是旧待选；清掉标记会让旧窗立刻重开，玩家再点一次
	# 就带着旧 seq 提交，被裁判判“序号已过期”。等新回执（seq 变化）、
	# resync welcome 或拒绝到达时由 _net_decision_dirty 触发重评。
	if _net_decision_panel != null:
		_net_decision_panel.visible = false
	_net_close_choice_card()
	_net_poll()


func _net_refresh_status() -> void:
	if _net_status_label == null or state == null:
		return
	var c = _net_client()
	var seat := net_seat
	var side := local_side
	var seq := int(c.seq) if c != null else -1
	var txt := "联机 · 席位 %s / %s · 序号 %d · 第 %d 回合 · %s · %s" % [
		seat, state.side_name(side), seq, state.turn, state.side_name(str(state.active_side)),
		state.phase_name()]
	if state.game_over:
		txt = "对局结束 · " + txt
	elif not _net_interrupt.is_empty():
		txt += " · %s 插入空袭（1.6b）" % state.side_name(str(_net_interrupt.get("side", "")))
	elif not _net_pending_barrage.is_empty():
		txt += " · %s 已宣布炮击 %s（待结算）" % [
			state.side_name(str(_net_pending_barrage.get("side", ""))),
			str(_net_pending_barrage.get("target", ""))]
	elif c != null and not (c.decision as Dictionary).is_empty():
		# 待选归属直接写进状态栏：守方一眼能确认自己是否收到了战斗交互，
		# 不用去猜是“没收到”还是“收到了但窗被挡住了”。
		var dd: Dictionary = c.decision
		var dtitle := ViewMirror.decision_title(dd)
		if bool(dd.get("mine", false)):
			txt += " · 待你选择：" + dtitle
		elif _is_pve() and str(dd.get("owner", "")) == ai_side:
			txt += " · AI 思考中：" + dtitle
		else:
			txt += " · 等待对手：" + dtitle
	elif state.active_side != side:
		# 与单机 PVE 同口径：AI 回合显示“AI 行动中”，而不是“等待对手”。
		if _is_pve() and str(state.active_side) == ai_side:
			txt += " · AI 行动中（%s）" % state.side_name(ai_side)
		else:
			txt += " · 等待对手"
	if _is_net() and state != null and not state.game_over:
		var lock_side_now := str(state.setup_side) if bool(state.setup_active) \
			else str(state.active_side)
		var offline_n := int(_net_phase_locks.get("offline", 0))
		if lock_side_now == local_side and offline_n > 0:
			txt += " · 队友掉线 %d 人（本阶段按在线席位）" % offline_n
	if _net_multi_phase_lock_active():
		var lock_need := int(_net_phase_locks.get("need", 0))
		var lock_n := (_net_phase_locks.get("seats", []) as Array).size()
		if lock_n > 0 or _net_my_phase_locked:
			txt += " · %s已锁定 %d/%d" % ["本席" if _net_my_phase_locked else "队友", lock_n, lock_need]
	if net_guest != null and net_guest.status != "ready":
		var st := str(net_guest.status)
		var st_text := st
		match st:
			"connecting": st_text = "连接中"
			"joining": st_text = "正在入席"
			"reconnecting": st_text = "断线重连中"
			"error": st_text = "连接失败"
		var err_text := str(net_guest.error)
		txt = "联机连接：" + st_text + (" · " + err_text if err_text != "" else "")
	elif net_host != null and net_host.host != null and _net_host_opponent_offline():
		txt += " · 对手暂时离线" if net_host.host.relay_mode else " · 对手未连接"
	# _net_poll 每帧调用：文本没变就不重复赋值，避免每帧触发 Label 重排/重绘。
	if txt != _net_status_last:
		_net_status_last = txt
		_net_status_label.text = txt


## 直连房主：对手方有真人席位却全都不在线才提示；对手是 AI（联机 PVE）或对手方
## 根本没有人类席位（座位表里只有本方的真人席位）时不算掉线。
func _net_host_opponent_offline() -> bool:
	if net_host == null or net_host.host == null or net_host.session == null:
		return false
	var seats = net_host.session.seats
	if not (seats is Dictionary):
		return false
	var me := local_side if local_side != "" else player_side
	var opp_seats := 0
	for raw in seats.keys():
		var s := str(raw)
		if str(seats[raw]) == me:
			continue
		opp_seats += 1
		if net_host.host.is_peer_online(s):
			return false
	return opp_seats > 0


func _net_reinf_active() -> bool:
	if not _is_net() or state == null:
		return false
	if _net_decision_kind != "reinforcement" or _net_decision_data.is_empty() \
			or not bool(_net_decision_data.get("mine", false)):
		return false
	return state.reinforcement_hold_pending \
		and not state.game_over and not state.setup_active and not state.dz_active \
		and _side_can_see(str(state.active_side))


func _net_after_refresh() -> void:
	if _net_decision_panel == null:
		return
	if choice_card != null and not _net_choice_active() and choice_card.visible:
		_net_close_choice_card()
	# FJ 的规划窗、INS 的历史空投窗与盟军 DZ/LZ 放置窗都是联机操作面，
	# 不能被联机待选收尾一刀切隐藏；先跳过，最后按当前席位和状态重新开合。
	var keep_air := _net_fj() or _net_air_mode() == NetCaps.AIR_INS_HISTORICAL
	var keep_dz := state != null and state.dz_active and _side_can_see(str(state.dz_side))
	var keep_repl := repl_window != null and repl_window.visible and _repl_active()
	var keep_reinf := _net_reinf_active()
	var keep_bridge := _net_decision_kind == "bridge" \
		and bool(_net_decision_data.get("mine", false))
	var keep_split := air_pick_window != null and air_pick_window.visible \
		and _air_pick_split and _air_split_pending_side() != ""
	# 点名窗（已锁定目标格/连续空袭等待下一目标）是纯本机 UI：和 PVE 一样，
	# 视图刷新不该把它关掉，否则对手的一次同步就会让本方选好的空袭枚数丢失。
	var keep_pick := _air_mode and air_pick_window != null and air_pick_window.visible \
		and not _air_pick_split and (_air_pick_hex != "" or _air_pick_await_target) \
		and _side_can_see(_air_pick_side) and not _net_interrupt_blocks()
	for w in [bridge_window, reinf_window, dz_window, air_window, air_aa_window,
			air_pick_window, air_split_window, repl_window]:
		if keep_dz and w == dz_window:
			continue
		if keep_air and (w == air_window or w == air_aa_window):
			continue
		if keep_repl and w == repl_window:
			continue
		if keep_reinf and w == reinf_window:
			continue
		if keep_bridge and w == bridge_window:
			continue
		if keep_split and (w == air_pick_window or w == air_split_window):
			continue
		if keep_pick and w == air_pick_window:
			continue
		if w != null and is_instance_valid(w):
			w.visible = false
	if not keep_reinf and reinf_open_button != null:
		reinf_open_button.visible = false
	if keep_dz:
		_refresh_dz_window()
	if keep_air:
		_refresh_air_window()
	if keep_repl:
		_refresh_repl_window()
	if keep_reinf:
		_refresh_reinf_window()
		if reinf_window != null and reinf_window.visible:
			reinf_window.move_to_front()
		elif reinf_open_button != null and reinf_open_button.visible:
			reinf_open_button.move_to_front()
	if keep_bridge:
		_fill_bridge_window()
	if keep_split:
		_refresh_air_split_window()
	if keep_pick:
		_refresh_air_pick_for_sync()
	if setup_auto_button != null:
		var my_setup := state != null and state.setup_active \
			and str(state.setup_side) == local_side
		setup_auto_button.visible = my_setup
		setup_auto_button.disabled = not my_setup \
			or state.setup_unit_count(str(state.setup_side)) == 0
	if setup_ferry_button != null:
		# 联机初设也要让本方点「指定渡口」，否则 5.4/5.7 的盟军无法确认初设。
		var fs: Dictionary = state.setup_engineer_ferry() \
			if state != null and state.setup_active else {}
		var keep_setup_ferry := state != null and state.setup_active \
			and str(state.setup_side) == local_side and not fs.is_empty() \
			and str(fs.get("side", "")) == str(state.setup_side) \
			and not state.setup_engineer_ferry_placed()
		setup_ferry_button.visible = keep_setup_ferry
		setup_ferry_button.disabled = not keep_setup_ferry
	if undo_button != null:
		undo_button.disabled = _undo_disabled()
	if end_button != null:
		if _net_interrupt_blocks():
			end_button.disabled = true
		elif not _net_interrupt.is_empty() \
				and str(_net_interrupt.get("side", "")) == local_side:
			# 1.6b：插入方虽然不是 active_side，仍要能点“结束”放弃剩余空袭。
			end_button.disabled = false
		elif _net_pending_barrage_mine():
			# 1.6b/1.6e：已宣布炮击未结算前不能结束阶段。
			end_button.disabled = true
		elif not state.setup_active and state.active_side != local_side:
			end_button.disabled = true
		elif state.setup_active and state.setup_side != local_side:
			end_button.disabled = true
	if _net_choice_active() and choice_card != null and choice_card.visible:
		choice_card.move_to_front()
	else:
		_net_decision_panel.move_to_front()
	if keep_bridge and bridge_window != null and bridge_window.visible:
		bridge_window.move_to_front()
	_net_refresh_status()


## 客机回放本笔 committed 携带的权威特效事件；主机已在本机 state.fx_event 当场播过。
func _net_replay_fx(events: Array) -> void:
	for raw in events:
		if not raw is Dictionary:
			continue
		var kind := str((raw as Dictionary).get("kind", ""))
		var payload = (raw as Dictionary).get("payload", {})
		if kind != "" and payload is Dictionary:
			_on_fx_event(kind, payload)


func _net_show_combat(view: Dictionary) -> void:
	var combat: Dictionary = view.get("combat", {})
	if combat.is_empty():
		_net_last_combat_sig = ""
		return
	var d: Dictionary = combat.get("d", {})
	if d.is_empty():
		return
	# 只按骰点/战果/目标判重；combat.stage 会随守方/攻方答复变化，不能拿整块
	# combat JSON 当签名，否则战斗每个子阶段都会把结算卡和骰子重播一遍。
	var sig := "%s|%s|%s|%s|%s|%s|%s|%s|%s|%s" % [
		str(combat.get("target", "")), 1 if bool(combat.get("overrun", false)) else 0,
		str(d.get("attack", "")), str(d.get("defense", "")), str(d.get("odds", "")),
		str(d.get("shift", "")), str(d.get("column", "")), str(d.get("roll", "")),
		str(d.get("roll_modifier", "")), str(d.get("result", ""))]
	if sig == _net_last_combat_sig:
		return
	_net_last_combat_sig = sig
	_show_combat_card("突袭" if bool(combat.get("overrun", false)) else "战斗", d)


# ---------------------------------------------------------------- 联机待选
func _net_show_decision(d: Dictionary) -> void:
	if _net_decision_panel == null:
		return
	_net_decision_data = d.duplicate(true)
	if d.is_empty():
		_net_decision_panel.visible = false
		_net_decision_id = ""
		_net_decision_kind = ""
		_net_close_choice_card()
		if reinf_window != null:
			reinf_window.visible = false
		if reinf_open_button != null:
			reinf_open_button.visible = false
		if bridge_window != null:
			bridge_window.visible = false
		_reinf_sig = ""
		return
	_net_decision_id = str(d.get("id", ""))
	_net_decision_kind = str(d.get("kind", ""))
	_net_decision_title.text = ViewMirror.decision_title(d)
	for child in _net_decision_body.get_children():
		child.queue_free()
	if not bool(d.get("mine", false)):
		# 等对手作答时不占半屏：收成屏幕中上方一条小信息。
		if reinf_window != null:
			reinf_window.visible = false
		if reinf_open_button != null:
			reinf_open_button.visible = false
		if bridge_window != null:
			bridge_window.visible = false
		_reinf_sig = ""
		_net_close_choice_card()
		_net_layout_decision_panel(true)
		if _is_pve() and str(d.get("owner", "")) == ai_side:
			# 联机 PVE 的 AI 待选与状态栏「AI 思考中：…」同口径，不再借用 PVP 的「对手」措辞。
			_net_decision_title.text = "AI 思考中"
			_net_add_note("AI 正在选择：%s" % ViewMirror.decision_title(d))
		else:
			_net_decision_title.text = "等待对手"
			_net_add_note("对手正在选择：%s" % ViewMirror.decision_title(d))
		_net_decision_panel.visible = true
		return
	_net_decision_panel.visible = false
	_net_close_choice_card()
	if _net_decision_kind == "reinforcement":
		# 增援入场直接复用单人增援窗：同一张窗、同一套分页/算子格/自动入场。
		if bridge_window != null:
			bridge_window.visible = false
		_refresh_reinf_window()
		if reinf_window.visible:
			reinf_window.move_to_front()
		elif reinf_open_button != null and reinf_open_button.visible:
			reinf_open_button.move_to_front()
		return
	if reinf_window != null:
		reinf_window.visible = false
	if reinf_open_button != null:
		reinf_open_button.visible = false
	_reinf_sig = ""
	if _net_decision_kind == "bridge":
		# 3.2 爆破判定复用单人 bridge_window：同一张窗、同两枚按钮。
		_fill_bridge_window()
		if bridge_window.visible:
			bridge_window.move_to_front()
		return
	if bridge_window != null:
		bridge_window.visible = false
	# 其余待选直接触发单人同一套选择流程：只先填入裁判 decision 的数据，
	# 之后打开的仍是 _open_loss / _open_retreat_loss / _open_retreat / _open_advance /
	# _open_overstack_next / _open_step_loss_choice，点击也仍走单人同一批函数，
	# 只在提交出口转成 _net_answer。
	_prepare_net_choice(d)
	match _net_decision_kind:
		"combat_loss":
			_open_loss()
		"retreat_loss":
			_open_retreat_loss()
		"retreat_hop":
			var o := _net_choice_options()
			_open_retreat(maxi(1, int(o.get("steps", 1)) - int(o.get("step", 0))))
		"advance":
			_open_advance()
		"overstack":
			_open_overstack_next()
		"step_loss":
			_open_step_loss_choice()
		_:
			_net_layout_decision_panel(false)
			_net_decision_panel.visible = true
			_net_add_note("未知待选：%s" % _net_decision_kind)


## 联机待选窗的大窗 / 小条两种版式。小条固定屏幕中上方，只报“等谁做什么”。
func _net_layout_decision_panel(compact: bool) -> void:
	if _net_decision_panel == null:
		return
	if compact:
		_net_decision_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
		_net_decision_panel.offset_left = -170
		_net_decision_panel.offset_right = 170
		_net_decision_panel.offset_top = 54
		_net_decision_panel.offset_bottom = 120
		_net_decision_title.add_theme_font_size_override("font_size", 11)
	else:
		_net_decision_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_RIGHT)
		_net_decision_panel.offset_left = -438
		_net_decision_panel.offset_right = -14
		_net_decision_panel.offset_top = -190
		_net_decision_panel.offset_bottom = 190
		_net_decision_title.add_theme_font_size_override("font_size", 12)


## 联机指派损失直接复用单人战果窗：同一张 choice_card、同一套算子格。
## 联机待选结束（本席已作答 / 断线 / 视图重置）：只收单人选择窗与本地选择状态。
func _net_close_choice_card() -> void:
	if choice_card != null:
		_close_choice()
	_reset_choice_context()


## 撤回提交后先收起待选窗/增援窗/爆桥窗；回执到达前若被拒，poll 会按
## _net_decision_dirty 重新弹出同一项待选。不清 _net_last_decision_id，
## 避免提交后旧待选立刻重开。
func _net_clear_decision_ui() -> void:
	_net_decision_data = {}
	_net_decision_id = ""
	_net_decision_kind = ""
	if is_instance_valid(_net_decision_panel):
		_net_decision_panel.visible = false
	if reinf_window != null:
		reinf_window.visible = false
	if reinf_open_button != null:
		reinf_open_button.visible = false
	if bridge_window != null:
		bridge_window.visible = false
	_reinf_sig = ""


func _net_add_note(text_value: String) -> void:
	_net_decision_body.add_child(_label(text_value, 9, Color(0.72, 0.68, 0.58)))
