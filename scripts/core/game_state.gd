class_name GameState
extends RefCounted

## Emitted after a paratrooper/glider actually lands on the map. The shell uses
## it to play the drop-and-settle animation; rules and headless tests can ignore it.
signal unit_air_dropped(uid: String, hex: String)
## 纯表现层事件：战斗/炮击/空袭/防空/空降等结算完成后发出，UI 可据此播放特效与音效；
## 无监听者（headless 测试/AI/模拟）时不产生任何副作用，也不参与规则计算。
signal fx_event(kind: String, payload: Dictionary)

## 结算进行中时标记来源，供表现层把「单位破裂」对齐到对应弹着点。
var _fx_elim_cause := ""

## SCS 1.8 core state.
## The core owns the SCS 1.8 common flow: turn/phase, ZOC, movement, stacking,
## combat, retreat, advance, exploitation, supply and control.
##
## Barrage and air strikes are work special rules, not SCS 1.8. Their execution
## lives in WorkBarrageSystem; GameState only delegates and provides generic
## unit/hex helpers. Weather, DG, reconstruction and VP remain profile hooks.

const HexGridScript = preload("res://scripts/core/hexgrid.gd")
const WorkRegistryScript = preload("res://scripts/core/work_registry.gd")
const SeriesRulesScript = preload("res://scripts/core/series_rules.gd")
const BarrageSystemScript = preload("res://scripts/works/barrage_system.gd")
const INF := 1.0e9
const DEFAULT_STACK_LIMIT := 0

enum Phase { REINFORCEMENT, PRE_BARRAGE, ROAD_MARCH, AIR_DROP, MOVEMENT,
	BARRAGE, COMBAT, EXPLOITATION, SUPPLY, DG_REMOVAL, CLEANUP, REORGANIZATION }

const PHASE_BY_ID := {
	"reinforcement": Phase.REINFORCEMENT,
	"preBarrage": Phase.PRE_BARRAGE,
	"germanBarrage": Phase.PRE_BARRAGE,
	"roadMarch": Phase.ROAD_MARCH,
	"airDrop": Phase.AIR_DROP,
	"movement": Phase.MOVEMENT,
	"barrage": Phase.BARRAGE,
	"combat": Phase.COMBAT,
	"exploitation": Phase.EXPLOITATION,
	"supply": Phase.SUPPLY,
	"dgRemoval": Phase.DG_REMOVAL,
	"cleanup": Phase.CLEANUP,
	"reorganization": Phase.REORGANIZATION,
}
const PHASE_TO_ID := {
	Phase.REINFORCEMENT: "reinforcement",
	Phase.PRE_BARRAGE: "preBarrage",
	Phase.ROAD_MARCH: "roadMarch",
	Phase.AIR_DROP: "airDrop",
	Phase.MOVEMENT: "movement",
	Phase.BARRAGE: "barrage",
	Phase.COMBAT: "combat",
	Phase.EXPLOITATION: "exploitation",
	Phase.SUPPLY: "supply",
	Phase.DG_REMOVAL: "dgRemoval",
	Phase.CLEANUP: "cleanup",
	Phase.REORGANIZATION: "reorganization",
}

var profile: WorkProfile
var series: SeriesRules

var hexes: Dictionary = {}
var map: Dictionary = {}
var unit_defs: Dictionary = {}
var unit_state: Dictionary = {}
var scenario: Dictionary = {}
var tec: Dictionary = {}
var crt: Dictionary = {}
var work: Dictionary = {}

var turn: int = 1
var phase: int = Phase.REINFORCEMENT
var active_side: String = ""
var first_side: String = ""
var weather: String = ""
var game_over: bool = false

var control: Dictionary = {}          # hex -> side
var entered: Dictionary = {}          # side -> {hex: true}
var eliminated: Array = []            # {side, id, name, class, steps, artillery, recon}
const LOG_LINES_MAX := 200
var log_lines: Array[String] = []
## 完整日志：界面只保留最近 200 行，下载记录时要拿到整局全过程。
var all_log_lines: Array[String] = []
## 本局累计产生过的战报条数（单调递增，不受 log_lines 窗口裁剪影响）。
## 联机增量同步用它做游标；回滚/读档随快照一并恢复，避免把回滚掉的战报发给客机。
var log_total: int = 0
var notice: String = ""              # one-shot UI note (cleared after the app shows it)
var _nb_list: Dictionary = {}        # hex -> [6 neighbours] (built once per map)
var _dir_of: Dictionary = {}          # hex -> {neighbour: direction}

var barrage = null                  # WorkBarrageSystem; work special rules
var offmap = null                   # InsOffMapArtillery; 2.5 的离图炮兵池（可为空）
var airdrop_mod = null              # 2.1-2.4 空降流程；作品层给，core 只做代理
var bridges_mod = null              # 1.15 / 3.2 桥标记与架桥；作品层给
var overrun_targets: Dictionary = {}  # hex -> true this phase
var overrun_stacks: Dictionary = {}   # stack key -> true this phase（旧档兼容）
var overrun_units: Dictionary = {}    # uid -> true this phase（6.1b：参战单位本阶段只能突袭一次）
## SCS 7.2d：每方战斗阶段每格只被攻击一次。记在格上而不是守军身上 ——
## 守军撤退或被消灭后，后续撤进该格的单位不替它防守，但这一格本身仍然算打过了。
var defended_hexes: Dictionary = {}   # hex -> true this combat phase
## INS 1.14: 每条渡口每回合最多 4 个单位过河（双向合计）；
## 键为 "side|ferry_key"，地图渡口与各工兵渡口分别计数。
var ferry_crossings: Dictionary = {}
## SCS 4.0a：超堆叠要消灭哪几个由拥有者自选。没有拿到选择时只登记待选，
## 不按堆叠顺序替玩家消灭；阶段推进也停在这里，等拥有者决定。
var overstack_pending: Array = []    # {side, hex, ids, excess, context}
## 4.0a：撤退造成的超堆叠不立即结算，延到下一个友军移动阶段末。
## side -> {uid: until_turn}。按单位记录，避免同格换人/拆分后误延后别的堆。
var overstack_deferred: Dictionary = {}
## 9.0b/9.0d：界面还没指定承担单位的撤退折损 {ids, count, kind, side}。
var retreat_loss_pending: Array = []
var _retreat_resolution: Dictionary = {}
var retreat_path_pending: Array = []
var _advance_resolution: Array = []
## 出图格：剧本用 `exit.hexes`（地图既有格，进入即出图）或 `exit.northEdge`
## （在北缘外沿补一排虚拟格）声明。进入这些格不落子，直接把单位记进出图账。
var exit_hexes: Dictionary = {}      # hex id -> true
var exit_rule: Dictionary = {}       # 剧本 exit 配置原文
var exit_log: Array = []             # {uid, name, side, division, steps, turn, hex}
var exit_steps: Dictionary = {}      # side -> 已出图步数
## 作品层动态胜利记账：key -> VP，随存档保存（5.11 的逐回合补给 VP 等）。
var vp_ledger: Dictionary = {}
## 增援入场日志：{side, turn, count, groups}，给「第 N 回合起按组 forfeit」这类胜利条件用。
var reinforcement_log: Array = []


func _ferry_capacity() -> int:
	return profile.ferry_capacity_per_turn() if profile != null else 0


## 1.14 / 1.15b：渡口唯一键。工兵渡口按工兵 uid，地图印刷渡口按 map_ferries 的
## ferry_id；旧格边 ferry token 退回无序端点对。非渡口返回 ""。
func ferry_key(a: String, b: String) -> String:
	var w := engineer_crossing_work(a, b)
	if str(w.get("kind", "")) == "ferry" and ferry_owner_present(w):
		var uid := str(w.get("uid", ""))
		if uid != "":
			return "eng:" + uid
	if profile != null and profile.has_method("is_ferry_crossing") \
			and profile.is_ferry_crossing(self, a, b):
		if profile.has_method("ferry_route_id"):
			var fid := str(profile.ferry_route_id(a, b))
			if fid != "":
				return "map:" + fid
		return "pair:" + _ferry_pair_key(a, b)
	if edge_kind(a, b).to_lower().contains("ferry"):
		return "pair:" + _ferry_pair_key(a, b)
	return ""


func _ferry_pair_key(a: String, b: String) -> String:
	if a < b:
		return a + "|" + b
	return b + "|" + a


func ferry_use_key(side: String, a: String, b: String) -> String:
	var fk := ferry_key(a, b)
	if fk == "":
		return ""
	return side + "|" + fk


## 1.14：该方在这条渡口本回合已经用掉的单位数。
func ferry_used(side: String, a: String, b: String) -> int:
	var key := ferry_use_key(side, a, b)
	if key == "":
		return 0
	return int(ferry_crossings.get(key, 0))


func _record_ferry_use(side: String, a: String, b: String, count: int = 1) -> void:
	var key := ferry_use_key(side, a, b)
	if key == "":
		return
	ferry_crossings[key] = int(ferry_crossings.get(key, 0)) + count


var rng := RandomNumberGenerator.new()
## 1.11 的空袭额度骰：单独一条骰流，免得在增援阶段掷骰把移动/炮击的
## 既有骰序整体推后（重放与测试都按主骰流对齐）。
var air_rng := RandomNumberGenerator.new()
## 1.1 先手骰与 1.8 天气骰也各走独立骰流：每回合开局的这两掷不能把移动、
## 炮击的主骰序整体推后，否则既有重放与测试都会错位。
var initiative_rng := RandomNumberGenerator.new()
var weather_rng := RandomNumberGenerator.new()
## 1.1 德军炮兵弹药骰（APP3）也单列一条骰流：每回合开局这一掷不能把移动/
## 炮击的主骰序推后。
var ammo_rng := RandomNumberGenerator.new()
## 上一次按剧本给弹药补点是在第几回合（旧档兼容；新逻辑按 ammo_replenish_by_side 记）。
var ammo_replenish_turn: int = 0
## 按方记录「本回合弹药已发过」：side -> turn。两侧可能同回合各自补点
## （INS 5.6 盟军 +1、德军 +2），单值记不住，故按方分开。
var ammo_replenish_by_side: Dictionary = {}
## 上一条命令：最后一次先手骰的点数（日志/测试用）。
var last_initiative: Dictionary = {}
var seed_value: int = 0             # the seed this game actually uses (0 before load)
var entry_areas: Dictionary = {}     # "A" -> {side, anchors, hexes}
## 入场区字母沿地图边缘的顺序（印图 A→L 顺时针），3.3 平移按它走。
var entry_area_order: Array = []
## 全部入场格的扁平集合（1.6：入场格免疫炮击/空袭）。
var entry_hex_set: Dictionary = {}
var pending_reinforcements: Array = []  # batches that could not enter yet
var due_reinforcements: Array = []      # scenario batches sorted by turn, index cursor
## 最近一次入场（给 UI 提示用）：{side, count, formation, areas, turn}。
var last_reinforcement: Dictionary = {}
var reinforcement_seq: int = 0          # 每次有单位进场 +1，UI 用它判断要不要提示

## Initial setup (SCS Set Up Notes). The printed `w/i N` groups are a player
## choice, not an auto-placement: every counter is picked by double-clicking its
## map stack and placed on one of the highlighted hexes inside the anchor radius.
var setup_active := false
var setup_side := ""
var setup_groups: Array = []
var setup_selected := -1
var setup_selected_unit := ""
## 初设堆叠窗里可以一次勾多枚，然后一起落到同一格。显示与落位仍以
## setup_selected_unit 为主单位，多选数组是这次要一起搬走的整批。
var setup_selected_units: Array = []
var setup_placed_units := 0
var setup_total_units := 0
var setup_side_confirmed: Dictionary = {}

## INS 2.1: DZ/LZ 放置在德军初设之前。`dz_active` 是独立于 setup 的前置步；
## setup 组先按印刷锚格落好，但要等 DZ 确认后才交给玩家调整。
var airdrop: Dictionary = {}
var dz_markers: Array = []
var dz_active := false
var dz_side := ""
var dz_mode := ""
var dz_selected := ""
var dz_setup_hold := false
## 历史 DZ 原文写「A45.05 or A39.11」的标记：开局不自动选主格，等玩家点高亮格。
var dz_alt_marker := ""
var dz_alt_options: Array = []
var air_points := {"airDrop": 0, "glider": 0}
var air_spent := {"airDrop": 0, "glider": 0}
var drop_selected := ""
## 当前选中算子要落的 DZ/LZ 标记（2.1a 注：波兰 AT 连可落任一盟军 DZ/LZ）。
var drop_marker := ""
## 2.1a 注点名的「不受本指挥部标记束缚、可落任一盟军 DZ/LZ」的算子，作品数据给。
var airdrop_any_zone_ids: Array = []
## 已投过（落图或消灭）的算子；避免从名册里重复出现。
var air_done: Dictionary = {}
## 2.3：已经解放的装甲营所属空降师（按 division 记，离图算子也算）。
var released_divisions: Dictionary = {}
## 2.1h：已经免费放过的 Pilot 批次（按空降师记，只给一次）。
var pilots_released: Dictionary = {}
## 2.2：被迫撤到 XXX Corps 边界之外的单位（uid → 当时的 turn），回到界内即销账。
var boundary_stranded: Dictionary = {}
## 5.9/5.10/5.11：free=自由初设，historical=历史初设；空串表示本剧本不需要选。
var dz_choice := ""
## points=false 的剧本（5.2/5.3/5.4/5.12）：没有空投点，空降单位按增援表
## 在指定格抵达后正常飘散。5.9/5.10/5.11 历史方案另有 T4+ 仅弹药窗口。
## air_schedule 由 scenario.reinforcementTable 生成：[{turn, hex, uid}]。
var air_no_points := false
var air_schedule: Array = []
var _air_phase_skip := false
## 2.1d 滑翔机「可以」从散落格再挪一格（if desired）：掷骰后先挂起，
## 等玩家点六邻格之一确认；点散落格本身表示不修正。空字典表示没有待定。
var air_glider_pending: Dictionary = {}
## 2.1h：1ABN 的 Pilot 到场后由玩家自己放到滑翔 DZ/LZ 或其邻格（不掷骰、不花点）。
## 待放清单与允许格挂在这里，放完即清空；阶段结束时由 airdrop_pilot_auto() 兜底。
var air_pilot_pending: Dictionary = {}

var _zoc_cache: Dictionary = {}
var _repaint_zoc_sig := ""
var _supply_cache: Dictionary = {}
## uid 为空时的地形消耗缓存（天气|格号 → MP），供补给/ZOC 逐边判定复用。
var _terrain_mp_cache: Dictionary = {}
## 单调递增的状态版本；作品层用它缓存只读派生结果（如 VP 路径）。
var state_revision: int = 0
## 炮兵弹药池：pool key -> 点数；-1 = 无限。作品层在 initial_ammo() 里给池。
var ammo: Dictionary = {}

# ---------------------------------------------------------------- 3.2 桥梁
## 本局在场的桥标记：{id, name, hex, roll, image, fullHex, spans, status}。
## status：prepared（Prepared 面朝上，尚未爆）/ blown（Bridge Blown 面朝上）/ gone（标记已移除）。
var bridges: Array = []
## 待德军决定的桥 id 队列（3.2）。非空 = 决策窗要开着。
var bridge_queue: Array = []
var bridge_data: Dictionary = {}          # bridges.json 只读缓存
var bridge_catalog: Dictionary = {}       # id -> 目录条目
## 1.15d Arnhem 浮桥：工兵在本方移动阶段开局就位后铺成，此后当 Full Hex Bridge 用。
var pontoon_ready := false
var pontoon_hex := ""
## 浮桥两端岸格（1.15d「the road hexes entering and adjacent」）；铺成后
## 这两格与浮桥格之间按桥通行，而不是按海线判死。
var pontoon_banks: Array = []
## 1.15 工兵作业：临时渡口与桥接单位架起的桥。
## 条目：{kind:"ferry"/"bridge", side, hex, spans:[[a,b],...], turn, unit}
## `unit` 为桥侧翻面后寄存的单位状态（此时它不算单位、不占堆叠）。
var engineer_works: Array = []


func _init() -> void:
	series = SeriesRulesScript.new()
	series.load_all()


func load_all() -> bool:
	return load_work(WorkRegistryScript.default_id())


## `game_seed` 0 = roll a fresh seed for this game (the normal case).
## Any other value replays that exact dice sequence (tests, replays, training).
func load_work(work_id: String, scenario_id: String = "", game_seed: int = 0) -> bool:
	# 通规值编译即冻结；换本/换局一律重建规则集，不复用上一局的生效值。
	series = SeriesRulesScript.new()
	series.load_all()
	profile = WorkRegistryScript.create(work_id)
	if profile == null:
		push_error("Unknown work: " + work_id)
		return false
	if not profile.load_work(profile.data_dir):
		push_error("Work manifest failed to load: " + work_id)
		return false
	# SCS 4.0 的堆叠上限是作品印值；0 是基类哨兵，不是可玩值。
	if profile.stacking_limit() <= 0:
		push_error("Work declares no stacking limit: " + work_id)
		return false
	# 通规值一次编译就冻结：作品只能改登记过且允许 work 层覆盖的键。
	var overlays: Array = []
	var work_overlay: Dictionary = profile.rules_overlay()
	if not work_overlay.is_empty():
		overlays.append(work_overlay)
	if not series.compile(overlays):
		for e in series.errors:
			push_error("Ruleset overlay rejected: %s %s %s"
				% [e.get("code", ""), e.get("key", ""), e.get("message", "")])
		return false
	var base := profile.data_dir
	var sid := scenario_id if scenario_id != "" else profile.default_scenario_id
	var scenario_file := profile.scenario_path(sid)
	if scenario_file == "":
		push_error("Work has no scenario selected: " + work_id)
		return false
	var map_data = _read_json(base + "map.json")
	var units_data = _read_json(base + "units.json")
	var scen_data = _read_json(base + scenario_file)
	var tec_data = _read_json(base + "tec.json")
	var crt_data = _read_json(base + "crt.json")
	var work_data = _read_json(base + "work.json")
	var areas_data = _read_json(base + "entry_areas.json")
	if map_data == null or units_data == null or scen_data == null or tec_data == null or crt_data == null:
		push_error("%s data failed to load" % work_id)
		return false
	hexes = map_data["hexes"]
	map = map_data
	HexGridScript.configure(map_data)
	_build_grid_cache()
	_terrain_mp_cache.clear()
	tec = tec_data
	crt = crt_data
	work = work_data
	scenario = scen_data
	entry_areas = areas_data.get("areas", {}) if areas_data is Dictionary else {}
	entry_area_order = areas_data.get("order", []) if areas_data is Dictionary else []
	if profile != null:
		# 出图判定要问 profile.in_play_area()，先把剧本塞进去再建出图格。
		profile.scenario = scenario
	_build_exit_hexes()
	entry_hex_set.clear()
	for letter in entry_areas:
		for hx in entry_area_hexes(str(letter)):
			entry_hex_set[str(hx)] = true
	if profile != null:
		profile.entry_areas = entry_areas
	unit_defs.clear()
	for u in units_data["units"]:
		unit_defs[u["id"]] = u
	set_seed(game_seed)
	_reset_to_scenario()
	return true


## Hex geometry is fixed for a map, so resolve every neighbour and hexside
## direction once instead of rebuilding strings inside the Dijkstra loop.
func _build_grid_cache() -> void:
	_nb_list.clear()
	_dir_of.clear()
	var dirs: Array = HexGridScript.DIRECTIONS
	for hx in hexes:
		var k := str(hx)
		var nbs: Array = []
		var dmap := {}
		# 地图自带邻接表（INS 11006 格）时直接按方向下标读取，省掉 6 次坐标解析/字符串拼接。
		var raw: Array = HexGridScript.raw_neighbors(k)
		if not raw.is_empty():
			for i in 6:
				var nk := str(raw[i])
				nbs.append(nk)
				if nk != "":
					dmap[nk] = str(dirs[i])
		else:
			for d in dirs:
				var nk2 := HexGridScript.neighbor_key(k, str(d))
				nbs.append(nk2)
				if nk2 != "":
					dmap[nk2] = str(d)
		_nb_list[k] = nbs
		_dir_of[k] = dmap


## 出图机制只挂在剧本层：规则书没有 exit 条款，只有 5.10/5.11/5.12 的胜利
## 文本提到 "exit … at A42.07" / "exit off the north edge"。所以这里读剧本
## 的 `exit` 配置，不往通规里塞开关。
## - `hexes`: 地图上本来就有的格（5.10 的 A.42.7）；进入即出图。
## - `northEdge`: 图幅北缘。默认按战场范围自动找各幅最北一列；
##   也可用 `northEdge.edgeHexes` 显式列出可撤出的北缘边格（5.12 用，
##   只允许 XXX Corps 边界内、且排除边界线所在格 E_Bot.62.16）。
##
## INS 印面的坐标约定是「北 = col 增大」，不是图像的向上：
## 印面行号沿 stitched 图幅的列方向排（col 1 在南、col 62 在北），
## 证据是 5.10/5.11 的 playingArea 原文（"south of 42.xx" 指 col ≤ 42）
## 与入场区 A（盟军南缘）落在 E_Bot.1.13（col 1）。所以北邻是 nb 的
## NE/SE 两槽，虚拟格补在格的东侧（cx + dx，cy ∓ dy/2）。
## 北缘的判定按战场范围：范围内、北邻落在范围外的格才算图边；
## 再用 profile.exit_edge_allowed(hx) 过滤（INS 5.11/5.12 按 2.2 限 XXX Corps 边界内）：
## 边格自身与虚拟格所在槽位对应的真实北邻都要在界内，边界线端格只保留界内一侧。
## （5.11 的北界在 C/D 的 col 31 那条内部线上，5.12 显式列出 E 幅 col 62 的 17 格）。
func _build_exit_hexes() -> void:
	exit_hexes.clear()
	exit_rule = {}
	exit_log.clear()
	exit_steps.clear()
	if scenario == null:
		return
	var cfg = scenario.get("exit", {})
	if not (cfg is Dictionary) or cfg.is_empty():
		return
	exit_rule = cfg
	for hx in cfg.get("hexes", []):
		var k := str(hx)
		if hexes.has(k):
			exit_hexes[k] = true
	var edge = cfg.get("northEdge", {})
	if not (edge is Dictionary) or edge.is_empty():
		return
	var meta: Dictionary = map.get("meta", {}) as Dictionary
	var dx := float(meta.get("dx", 89.58))
	var dy := float(meta.get("dy", 103.44))
	var panels: Array = edge.get("panels", [])
	# 每项：方位名、自身槽位、对向槽位、纵向偏移
	var north_dirs := [["NE", 1, 4, -1.0], ["SE", 2, 5, 1.0]]
	# 各图幅战场范围内的最大列 = 该幅的北界列。印面在行方向也到期，
	# 那里缺的北邻是图幅的东/西边而不是北边，不能算北缘出图。
	var max_col := {}
	for k in hexes.keys():
		var rc = hexes[k]
		if not (rc is Dictionary):
			continue
		if profile != null and not profile.in_play_area(str(k)):
			continue
		var pn := str(rc.get("panel", ""))
		max_col[pn] = maxi(int(max_col.get(pn, 0)), int(rc.get("col", 0)))
	var edge_hexes: Array = []
	var explicit_edges = edge.get("edgeHexes", [])
	if explicit_edges is Array and not explicit_edges.is_empty():
		edge_hexes = explicit_edges
	else:
		for k in hexes.keys():
			var rec0 = hexes[k]
			if not (rec0 is Dictionary):
				continue
			if not panels.is_empty() and not panels.has(str(rec0.get("panel", ""))):
				continue
			if profile != null and not profile.in_play_area(str(k)):
				continue
			if int(rec0.get("col", 0)) != int(max_col.get(str(rec0.get("panel", "")), 0)):
				continue  # 只有该幅战场范围内的最北一列才是北缘
			edge_hexes.append(k)
	var added := 0
	for hx in edge_hexes:
		var k := str(hx)
		if not hexes.has(k):
			continue
		var rec = hexes[k]
		if not (rec is Dictionary):
			continue
		if profile != null and not profile.in_play_area(k):
			continue
		if profile != null and profile.has_method("exit_edge_allowed") \
				and not profile.exit_edge_allowed(k):
			continue
		var nbs = rec.get("nb")
		if not (nbs is Array and nbs.size() == 6):
			continue
		for nd in north_dirs:
			var slot := int(nd[1])
			var back := int(nd[2])
			var nk := str(nbs[slot])
			if nk != "" and hexes.has(nk):
				if profile == null or profile.in_play_area(nk):
					continue  # 北边还是战场内的真格（如 5.11 的 E 幅接 C 幅），不是北缘
				# 5.11 的 E_Bot.62.0 北邻 D.1.17 只是被 playArea 的 row 下限切掉，
				# 属于南侧斜切边而不是北缘；否则会在地图夹角多出一个假出口。
				if _outside_play_area_by_row_only(nk):
					continue
				# 虚拟格占的是这个北邻槽位；北邻本身在三十军边界外时，
				# 该虚拟格也在界外（如 C.31.14 的 C.32.14 侧、D.31.28 的 D.32.28 侧）。
				if profile != null and profile.has_method("exit_edge_allowed") \
						and not profile.exit_edge_allowed(nk):
					continue
			var vid := "EXIT.%s.%s" % [k, str(nd[0])]
			if hexes.has(vid):
				continue
			var vnb := ["", "", "", "", "", ""]
			vnb[back] = k
			hexes[vid] = {
				"panel": "EXIT",
				"col": int(rec.get("col", 0)),
				"row": int(rec.get("row", 0)),
				"cx": float(rec.get("cx", 0.0)) + dx,
				"cy": float(rec.get("cy", 0.0)) + float(nd[3]) * dy * 0.5,
				"terrain": "Clear",
				"terrains": ["Clear"],
				"hexsides": {},
				"exit": true,
				"nb": vnb,
			}
			nbs[slot] = vid
			exit_hexes[vid] = true
			added += 1
	if added > 0:
		# nb 表改了，HexGrid 的静态缓存和逐格方位表都要重建。
		HexGridScript.configure(map)
		_build_grid_cache()


func _outside_play_area_by_row_only(hx: String) -> bool:
	if scenario == null:
		return false
	var sheets = scenario.get("playAreaSheets", null)
	if not (sheets is Dictionary) or sheets.is_empty():
		return false
	var parts := hx.split(".")
	if parts.size() < 3:
		return false
	var box = sheets.get(str(parts[0]), null)
	if not (box is Dictionary):
		return false
	var hrr = box.get("hexrow", [0, 99])
	var rr = box.get("row", [0, 99])
	if not (hrr is Array) or hrr.size() < 2 or not (rr is Array) or rr.size() < 2:
		return false
	var col := int(parts[1])
	var row := int(parts[2])
	var col_ok := col >= int(hrr[0]) and col <= int(hrr[1])
	var row_ok := row >= int(rr[0]) and row <= int(rr[1])
	return col_ok and not row_ok


func is_exit_hex(hx: String) -> bool:
	return exit_hexes.has(hx)


## 进入出图格不落子：单位记进出图账，格上不留算子，也不改控制权
## （虚拟格不属于地图）。5.10 的"10 步装甲"、5.11 的"第 5 回合前撤出"
## 都靠 exit_log 里的回合/兵种/师别回算。
func _exit_unit(uid: String, hx: String, cost: float) -> bool:
	var st = unit_state.get(uid, {})
	if st.is_empty():
		return false
	var d := unit_def(uid)
	var side := unit_side(uid)
	# 出图按“当前步数”记账：减损的单位只剩一步，不能拿印面总步数去凑
	# 5.10 的 10 步装甲目标。
	var steps := maxi(1, unit_steps(uid) - (1 if is_step_lost(uid) else 0))
	exit_log.append({
		"uid": uid,
		"name": unit_name(uid),
		"side": side,
		"division": str(d.get("division", "")),
		"steps": steps,
		"turn": turn,
		"hex": hx,
	})
	exit_steps[side] = int(exit_steps.get(side, 0)) + steps
	st["hex"] = ""
	st["exited"] = true
	st["moved"] = true
	st["mp_spent"] = float(st.get("mp_spent", 0.0)) + cost
	_log("%s 出图（%s，%d 步）" % [unit_name(uid), hx, steps])
	invalidate_zoc()  # 出图改变了在场单位，VP/控制缓存要重算
	_sync_engineer_ferries()
	return true


## 0 means "new random seed"; every game then rolls its own dice instead of
## replaying one fixed sequence. The used seed is kept in `seed_value`.
func set_seed(game_seed: int = 0) -> void:
	if game_seed == 0:
		rng.randomize()
		seed_value = int(rng.seed)
		air_rng.randomize()
		initiative_rng.randomize()
		weather_rng.randomize()
		ammo_rng.randomize()
	else:
		rng.seed = game_seed
		seed_value = game_seed
		air_rng.seed = game_seed + 4409
		initiative_rng.seed = game_seed + 4411
		weather_rng.seed = game_seed + 4413
		ammo_rng.seed = game_seed + 4415


func roll_d6() -> int:
	# 骰子一落地就不能再撤回：任何一次掷骰都把撤回栈封死。
	undo_stack.clear()
	return rng.randi_range(1, 6)


func roll_2d6() -> int:
	return roll_d6() + roll_d6()


## 1.1 的德军弹药骰走独立流，不封撤回栈、也不推后主骰序。
func roll_ammo_2d6() -> int:
	return ammo_rng.randi_range(1, 6) + ammo_rng.randi_range(1, 6)


# ---------------------------------------------------------------- undo
## 撤回：只要还没掷过骰子，就能一步步退回去，换手之后也还能退回上一阶段。
## 任何一次 d6 都会清空撤回栈（`roll_d6()` 里做），所以「骰子落地 = 封盘」。
## 栈里存的是可变状态的深拷贝，不碰 hexes / 单位定义这些只读数据。
const UNDO_LIMIT := 24
var undo_stack: Array = []
var undo_enabled := true


func set_undo_enabled(on: bool) -> void:
	# 只是关掉记录（AI 行动时），不销毁已有的撤回点：AI 半回合没掷骰之前，
	# 玩家仍然可以把交出去的那一步收回来。
	undo_enabled = on


func push_undo(label: String, owner: String = "") -> void:
	if not undo_enabled:
		return
	# 联机裁判按条目归属校验：只有行动方本人能撤回自己最近的一步。
	var actor := owner if owner != "" else str(active_side)
	undo_stack.append({"label": label, "owner": actor, "snap": _capture_state()})
	while undo_stack.size() > UNDO_LIMIT:
		undo_stack.pop_front()


func can_undo() -> bool:
	return undo_enabled and not undo_stack.is_empty()


func undo_label() -> String:
	if undo_stack.is_empty():
		return ""
	return str(undo_stack[undo_stack.size() - 1].get("label", ""))


func undo_owner() -> String:
	if undo_stack.is_empty():
		return ""
	return str(undo_stack[undo_stack.size() - 1].get("owner", ""))


## 退回上一步。掷骰会把栈清空，所以这里永远退不回任何一次已掷骰的结算。
func undo() -> bool:
	if undo_stack.is_empty():
		return false
	var entry: Dictionary = undo_stack.pop_back()
	_restore_state(entry.get("snap", {}))
	return true


func lock_undo() -> void:
	undo_stack.clear()


func _capture_state() -> Dictionary:
	return {
		"turn": turn,
		"phase": phase,
		"active_side": active_side,
		"weather": weather,
		"first_side": first_side,
		"last_initiative": last_initiative.duplicate(),
		"game_over": game_over,
		"unit_state": unit_state.duplicate(true),
		"control": control.duplicate(),
		"entered": entered.duplicate(true),
		"eliminated": eliminated.duplicate(true),
		"log": log_lines.duplicate(),
		"log_total": log_total,
		"barrage": barrage.snapshot() if barrage != null else {},
		"offmap": offmap.snapshot() if offmap != null else {},
		"ammo": ammo.duplicate(),
		"ammo_replenish_turn": ammo_replenish_turn,
		"ammo_replenish_by_side": ammo_replenish_by_side.duplicate(),
		"overrun_targets": overrun_targets.duplicate(),
		"overrun_stacks": overrun_stacks.duplicate(),
		"overrun_units": overrun_units.duplicate(),
		"defended_hexes": defended_hexes.duplicate(),
		"pending": pending_reinforcements.duplicate(true),
		"due": due_reinforcements.duplicate(true),
		"air_points": air_points.duplicate(),
		"air_spent": air_spent.duplicate(),
		"air_done": air_done.duplicate(),
		"released_divisions": released_divisions.duplicate(),
		"pilots_released": pilots_released.duplicate(),
		"drop_selected": drop_selected,
		"air_glider_pending": air_glider_pending.duplicate(true),
		"air_pilot_pending": air_pilot_pending.duplicate(true),
		"bridges": bridges.duplicate(true),
		"bridge_queue": bridge_queue.duplicate(),
		"pontoon_ready": pontoon_ready,
		"engineer_works": engineer_works.duplicate(true),
		"ferry_crossings": ferry_crossings.duplicate(),
		"overstack_pending": overstack_pending.duplicate(true),
		"overstack_deferred": overstack_deferred.duplicate(true),
		"retreat_loss_pending": retreat_loss_pending.duplicate(true),
		"retreat_resolution": _retreat_resolution.duplicate(true),
		"retreat_path_pending": retreat_path_pending.duplicate(),
		"advance_resolution": _advance_resolution.duplicate(true),
		"exit_log": exit_log.duplicate(true),
		"exit_steps": exit_steps.duplicate(),
		"vp_ledger": vp_ledger.duplicate(true),
		"reinforcement_log": reinforcement_log.duplicate(true),
		"work_state": profile.capture_work_state() \
			if profile != null and profile.has_method("capture_work_state") else {},
	}


func _restore_state(snap: Dictionary) -> void:
	if snap.is_empty():
		return
	turn = int(snap.get("turn", turn))
	phase = int(snap.get("phase", phase))
	active_side = str(snap.get("active_side", active_side))
	weather = str(snap.get("weather", weather))
	first_side = str(snap.get("first_side", first_side))
	last_initiative = (snap.get("last_initiative", last_initiative) as Dictionary).duplicate()
	game_over = bool(snap.get("game_over", false))
	unit_state = (snap.get("unit_state", {}) as Dictionary).duplicate(true)
	control = (snap.get("control", {}) as Dictionary).duplicate()
	entered = (snap.get("entered", {}) as Dictionary).duplicate(true)
	eliminated = (snap.get("eliminated", []) as Array).duplicate(true)
	log_lines.clear()
	for line in snap.get("log", []):
		log_lines.append(str(line))
	log_total = maxi(log_lines.size(), int(snap.get("log_total", log_lines.size())))
	overrun_targets = (snap.get("overrun_targets", {}) as Dictionary).duplicate()
	overrun_stacks = (snap.get("overrun_stacks", {}) as Dictionary).duplicate()
	# 旧档只有组合键；还原成逐枚单位锁，避免读档后同一堆叠拆开再突袭。
	overrun_units = (snap.get("overrun_units", {}) as Dictionary).duplicate()
	if not snap.has("overrun_units"):
		for key in overrun_stacks:
			for uid in str(key).split("|"):
				if uid != "":
					overrun_units[uid] = true
	defended_hexes = (snap.get("defended_hexes", {}) as Dictionary).duplicate()
	ammo = (snap.get("ammo", {}) as Dictionary).duplicate()
	ammo_replenish_turn = int(snap.get("ammo_replenish_turn", ammo_replenish_turn))
	# 旧存档只有单一 ammo_replenish_turn：两侧都按它填，保持「本回合不补」的旧行为。
	# 新存档一定带这个键（开局可能是空字典，表示这一回合还没发），不能拿空字典当旧档。
	if snap.has("ammo_replenish_by_side"):
		ammo_replenish_by_side = (snap["ammo_replenish_by_side"] as Dictionary).duplicate()
	elif ammo_replenish_turn > 0 and profile != null:
		ammo_replenish_by_side.clear()
		for sid in profile.side_ids():
			ammo_replenish_by_side[str(sid)] = ammo_replenish_turn
	else:
		ammo_replenish_by_side.clear()
	pending_reinforcements = (snap.get("pending", []) as Array).duplicate(true)
	due_reinforcements = (snap.get("due", []) as Array).duplicate(true)
	air_points = (snap.get("air_points", air_points) as Dictionary).duplicate()
	air_spent = (snap.get("air_spent", air_spent) as Dictionary).duplicate()
	air_done = (snap.get("air_done", air_done) as Dictionary).duplicate()
	released_divisions = (snap.get("released_divisions", released_divisions) as Dictionary).duplicate()
	pilots_released = (snap.get("pilots_released", pilots_released) as Dictionary).duplicate()
	drop_selected = str(snap.get("drop_selected", drop_selected))
	air_glider_pending = (snap.get("air_glider_pending", {}) as Dictionary).duplicate(true)
	air_pilot_pending = (snap.get("air_pilot_pending", {}) as Dictionary).duplicate(true)
	bridges = (snap.get("bridges", bridges) as Array).duplicate(true)
	invalidate_bridge_index()
	bridge_queue = (snap.get("bridge_queue", bridge_queue) as Array).duplicate()
	pontoon_ready = bool(snap.get("pontoon_ready", pontoon_ready))
	engineer_works = (snap.get("engineer_works", engineer_works) as Array).duplicate(true)
	ferry_crossings = (snap.get("ferry_crossings", ferry_crossings) as Dictionary).duplicate()
	overstack_pending = (snap.get("overstack_pending", overstack_pending) as Array).duplicate(true)
	overstack_deferred = (snap.get("overstack_deferred", {}) as Dictionary).duplicate(true)
	_normalize_overstack_deferred()
	retreat_loss_pending = (snap.get("retreat_loss_pending", []) as Array).duplicate(true)
	_retreat_resolution = (snap.get("retreat_resolution", {}) as Dictionary).duplicate(true)
	retreat_path_pending = (snap.get("retreat_path_pending", []) as Array).duplicate()
	_advance_resolution = (snap.get("advance_resolution", []) as Array).duplicate(true)
	exit_log = (snap.get("exit_log", exit_log) as Array).duplicate(true)
	exit_steps = (snap.get("exit_steps", exit_steps) as Dictionary).duplicate()
	vp_ledger = (snap.get("vp_ledger", vp_ledger) as Dictionary).duplicate(true)
	reinforcement_log = (snap.get("reinforcement_log", reinforcement_log) as Array).duplicate(true)
	if snap.has("work_state") and profile != null and profile.has_method("restore_work_state"):
		profile.restore_work_state(snap.get("work_state", {}) as Dictionary)
	if barrage != null:
		barrage.restore(snap.get("barrage", {}))
	if offmap != null:
		offmap.restore(snap.get("offmap", {}))
	_zoc_cache.clear()
	_supply_cache.clear()
	# 撤回后重开增援阶段：决策重新问一遍，不留上一轮的选择窗。
	reinforcement_choices.clear()
	reinforcement_hold_pending = false
	_migrate_overstack_state()
	state_revision += 1


func _stack_limit() -> int:
	return profile.stacking_limit() if profile != null else DEFAULT_STACK_LIMIT


## 面板标题用：本作品声明的普通堆叠上限。
func stacking_limit() -> int:
	return _stack_limit()


## Per-hex stacking: INS limits a Full Hex Bridge to one unit and exempts
## Allied units in Entry Area A; Rostov has neither and falls back to its
## printed limit. The core must ask the work, not hardcode 4/3.
## 这一格还能再进几枚同阵营算子（`ids` 自己不算占位）。无上限返回 99。
## 移动范围亮灯与"点哪走哪"都靠它：格子亮着却进不去，玩家只会觉得点了没反应。
func stack_room_at(hx: String, side: String, ids: Array = []) -> int:
	var limit := _stack_limit_at(hx, side)
	if limit <= 0:
		return 99
	# 容量只按占堆叠的单位算：FJ 1.3 的卡车/将领/金库/桥/空军/海军（含 2.8 装甲
	# 列车）不占堆叠，`stack_count()` 已经按作品口径剔除，这里跟它同口径，
	# 否则 AI 会把“3 个地面单位 + 1 辆卡车”的格当成满格，白放过合法落点。
	var existing := 0
	for uid in _stacking_units(hex_units_side(hx, side)):
		if not ids.has(uid):
			existing += 1
	return maxi(0, limit - existing)


## 1.13：整格被海线围住（六边全 sea_line）；这是 INS 专规，由作品回答。
func is_full_hex_water(hx: String) -> bool:
	if profile != null:
		return profile.is_full_hex_water_hex(hx, hexes.get(hx, {}))
	return false


## 1.13：全格桥被炸毁后“桥已不存在”，该格退回 Enclosed（可摆渡，不可停）。
func bridge_hex_blown(hx: String) -> bool:
	if bridges_mod != null and bridges_mod.has_method("bridge_at_hex"):
		var b: Dictionary = bridges_mod.bridge_at_hex(hx)
		if not b.is_empty() and bool(b.get("fullHex", false)) \
				and str(b.get("status", "")) == "blown":
			return true
	return false


## 1.13：Full Hex Bridge 格（地形库标 Full Hex Bridge）；Arnhem 浮桥未建成前不算。
## 1.15c：桥接单位跨一对相对海线架成的桥，把 Enclosed 格变成 Full Hex Bridge。
func is_full_hex_bridge(hx: String) -> bool:
	if pontoon_hex != "" and hx == pontoon_hex and not pontoon_ready:
		return false
	# 2.5 桥被炸毁后桥已不存在，这一格不再算 Full Hex Bridge，按 Enclosed 处理。
	if bridge_hex_blown(hx):
		return false
	for w in engineer_works:
		if str(w.get("kind", "")) != "bridge":
			continue
		var spans: Array = w.get("spans", [])
		if spans.size() == 2 and str(spans[0][0]) == hx and str(spans[1][0]) == hx:
			return true
	# INS 1.13 这类“印在图上的全格桥”是作品地形名；内核只认工兵架成的桥，
	# 地形名由作品通过 is_full_hex_bridge_hex(hx, 格数据) 回答。
	if profile != null:
		return profile.is_full_hex_bridge_hex(hx, hexes.get(hx, {}))
	return false


## 1.13：Enclosed＝被海线全围且格内没有（已建成的）桥。
func is_enclosed_hex(hx: String) -> bool:
	return is_full_hex_water(hx) and not is_full_hex_bridge(hx)


## INS 2.4 + G2 勘误：黄鸭是逐面印的，引擎按当前朝上那一面读 `dukw_front/back`。
## 数据没给逐面值时，回落到整单位级的 `dukw_capable`。
func is_dukw(uid: String) -> bool:
	var d := unit_def(uid)
	var key := "dukw_back" if is_step_lost(uid) else "dukw_front"
	if d.has(key):
		return bool(d[key])
	if bool(d.get("dukw_capable", false)):
		return true
	var caps = d.get("capabilities", [])
	return caps is Array and caps.has("dukw_capable")


func _stack_limit_at(hx: String, side: String = "") -> int:
	if profile == null:
		return DEFAULT_STACK_LIMIT
	# 特征照实报给作品层，上限多少由 profile 回答（INS 1.5/1.13 的桥格 1 与 A 区
	# 豁免都在作品侧，内核不再按侧别 id 特判）。
	# 印制的全格桥格（含尚未建成的 Arnhem 浮桥，见 test_ins_map）与工兵架成的桥
	# 都算桥格；上限多少仍由作品回答。
	# 堆叠看的是“印面/已建成”的桥格本身，不受 Arnhem 浮桥未建成的影响，
	# 所以这里直接问作品的印制桥；is_full_hex_bridge() 另含浮桥时点。
	var printed_bridge := profile.is_full_hex_bridge_hex(hx, hexes.get(hx, {}))
	var features := {
		"full_hex_bridge": is_full_hex_bridge(hx) or printed_bridge,
	}
	if not entry_areas.is_empty():
		# 入场区是地图级数据，字母本身没有规则含义：内核照实报“这格在哪些区里”，
		# 哪个字母豁免堆叠由作品回答（INS 1.5 的 A 区）。
		var areas: Array = []
		for letter in entry_areas:
			if entry_area_hexes(str(letter)).has(hx):
				areas.append(str(letter))
		features["entry_areas"] = areas
	return profile.stacking_limit_for(features, side)


func _read_json(path: String):
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("Missing data file: " + path)
		return null
	var txt := f.get_as_text()
	var parsed = JSON.parse_string(txt)
	if parsed == null:
		push_error("Bad JSON: " + path)
	return parsed


func _reset_to_scenario() -> void:
	turn = int(scenario.get("firstTurn", 1))
	var sides := profile.side_ids()
	first_side = str(scenario.get("initiative", profile.default_side()))
	if not sides.has(first_side):
		first_side = profile.default_side()
	active_side = str(scenario.get("initialActiveSide", first_side))
	if not sides.has(active_side):
		active_side = first_side
	weather = str(scenario.get("weather", profile.default_weather()))
	game_over = false
	ammo = profile.initial_ammo(scenario) if profile != null else {}
	# 剧本给的起始点数是开局库存，不替代第 1 回合补给阶段那一次掷（1.1/1.8b）。
	ammo_replenish_turn = turn
	ammo_replenish_by_side.clear()
	control.clear()
	entered.clear()
	for side in sides:
		entered[side] = {}
	eliminated.clear()
	log_lines.clear()
	all_log_lines.clear()
	log_total = 0
	undo_stack.clear()
	unit_state.clear()
	if barrage == null:
		barrage = BarrageSystemScript.new()
	barrage.reset_scenario(self)
	# 2.5 的炮台池跟剧本走：由作品层给对象；没有池的作品返回 null，调用点一律先判空。
	offmap = profile.make_offmap(self) if profile != null else null
	overrun_targets.clear()
	overrun_stacks.clear()
	overrun_units.clear()
	defended_hexes.clear()
	# 4.0a 的待选属于上一本剧本的运行态：不跟着新剧本走，否则 end_phase 会被旧待选闸住。
	overstack_pending.clear()
	overstack_deferred.clear()
	retreat_loss_pending.clear()
	_retreat_resolution.clear()
	retreat_path_pending.clear()
	_advance_resolution.clear()
	# 动态胜利记账和增援日志跟剧本走，不能跨剧本残留。
	vp_ledger.clear()
	reinforcement_log.clear()
	_prepare_reinforcements()
	if profile != null:
		profile.on_scenario_start(self)

	var missing_hex := 0
	for entry in scenario.get("units", []):
		var uid := str(entry.get("unitId", ""))
		if not unit_defs.has(uid):
			continue
		var hx_raw = entry.get("hex", "")
		var hx := "" if hx_raw == null else str(hx_raw)
		if profile != null and hx != "":
			hx = profile.normalize_hex(hx, hexes)
		if hx == "" or hx == "<null>" or hx == "null":
			# Some works list off-map losses in the setup for VP purposes.
			var off_side := str(entry.get("side", ""))
			if profile.count_offmap_as_loss(off_side, entry):
				eliminated.append({
					"side": off_side, "id": uid, "name": unit_name(uid),
					"class": unit_class(uid), "steps": unit_steps(uid),
					"artillery": is_artillery(uid), "recon": is_recon(uid),
				})
			continue
		if not hexes.has(hx):
			missing_hex += 1
			continue
		var side := str(entry.get("side", profile.default_side()))
		unit_state[uid] = {
			"hex": hx,
			"step_loss": bool(entry.get("stepLoss", false)),
			"dg": bool(entry.get("dg", false)),
			"oos": false,
			"mp_spent": 0.0,
			"moved": false,
			"attacked": false,
			"defended": false,
			"defend_exempt": false,
			"air_dropped_turn": -1,
			"no_move_turn": -1,
			"barraged_turn": -1,
			"start_in_ezoc": false,
			"eliminated": false,
		}
		control[hx] = side
		_entered_for(side)[hx] = true

	# 剧本可以给地点级开局归属：多格胜利点必须整组同属一方，不能只靠
	# 初设单位占住的个别格，否则盘面会出现半红半蓝的中立点。
	# 直接列出胜利条件的数组没有地点表，继续按初设单位定归属。
	var victory = scenario.get("victory", {})
	var locations: Array = victory.get("locations", []) if victory is Dictionary else []
	for loc in locations:
		if not loc is Dictionary:
			continue
		var owner := str(loc.get("initialOwner", ""))
		if owner == "" or not sides.has(owner):
			continue
		for hx_raw in loc.get("hexes", []):
			var hx := str(hx_raw)
			if hexes.has(hx):
				control[hx] = owner

	if missing_hex > 0:
		_log("初设 %d 个单位的格号不在图内，未摆放。" % missing_hex)
	_prepare_setup()
	_prepare_airdrop()
	_prepare_bridges()
	if dz_active:
		# 2.1b: 盟军先把 DZ 记录完，德军才能初设。先把 setup 按住，DZ 确认后恢复。
		dz_setup_hold = setup_active
		setup_active = false
	if not dz_active and not setup_active:
		_begin_turn()
	var title := str(scenario.get("nameZh", ""))
	if title == "":
		title = str(scenario.get("name", ""))
	_log("剧本 %s《%s》开始：第 %d 回合，天气 %s。" % [
		str(scenario.get("scenarioId", "")),
		title,
		turn, weather_name()])
	var air_bits: Array[String] = []
	var air_sides := sides.duplicate()
	air_sides.erase(first_side)
	air_sides.push_front(first_side)
	for side in air_sides:
		air_bits.append("%s空袭 %d" % [side_name(str(side)), int(barrage.air_available.get(str(side), 0))])
	_log("先手：%s；%s。" % [side_name(first_side), "，".join(air_bits)])
	if not dz_active:
		_auto_skip_reinforcement()


## SCS Set Up Notes: the printed `w/i N` entries start on their printed anchor
## hex, then each unit may be clicked and moved anywhere inside the radius.
##
## This mirrors Smolensk's `fixedTolerant` / † handling: every counter in the
## group is laid on the listed hex first (initial overstacking is allowed), and
## the setup stage is an optional per-counter redistribution tool rather than an
## empty-board placement tool. Fixed-hex units are already on the map from
## `scenario.units`; this builds the `w/i N` groups and starts every group on its
## first printed anchor.
func _prepare_setup() -> void:
	setup_groups.clear()
	setup_selected = -1
	setup_selected_unit = ""
	setup_selected_units.clear()
	setup_placed_units = 0
	setup_total_units = 0
	setup_side_confirmed.clear()
	setup_active = false
	setup_side = ""
	if scenario == null:
		return
	var order := _setup_side_order()
	# 印刷固定格的编成先登记：后面「随某编成摆放」的候选格就取这些格。
	var formation_hexes := {}
	var seen_formations := {}
	for raw_fixed in scenario.get("units", []):
		if raw_fixed is Dictionary:
			_setup_note_formation(formation_hexes, seen_formations,
				str(raw_fixed.get("side", "")), str(raw_fixed.get("formation", "")),
				str(raw_fixed.get("hex", "")))
	var entries: Array = scenario.get("pendingSetup", [])
	for entry_index in entries.size():
		var entry = entries[entry_index]
		if not entry is Dictionary:
			continue
		var reason := str(entry.get("reason", ""))
		var side := str(entry.get("side", profile.default_side() if profile != null else ""))
		if reason == "ambiguous_hexes":
			# 原文「Setup with 1 CW Abn Div except A49.06」/「Setup with any of
			# the above」：这几枚不印格号，而是摆在该编成已有的格上，玩家自选。
			var spec := _setup_with_spec(entry, side, seen_formations)
			if spec.is_empty():
				continue
			var exclude: Array = spec.get("exclude", [])
			var cands: Array = []
			for f in spec.get("formations", []):
				for raw_hx in formation_hexes.get(str(f), []):
					var cand := str(raw_hx)
					if cand == "" or cands.has(cand) or exclude.has(cand) or not hexes.has(cand):
						continue
					cands.append(cand)
			if cands.is_empty():
				_log("初设：「%s」在本方同编成格里找不到落点，跳过。" % str(entry.get("raw", "")))
				continue
			for group in _setup_add_entry_groups(entry, side, cands, 0, entry_index,
					str(spec.get("label", "")), str(entry.get("raw", "")), true):
				_setup_note_formation(formation_hexes, seen_formations, side,
					str(group.get("formation", "")), str(group.get("hex", "")))
			continue
		if reason != "within_radius":
			continue
		var anchor_raw := str(entry.get("anchorHex", ""))
		if anchor_raw == "":
			continue
		var anchor_labels := _setup_anchor_labels(entry)
		var anchors: Array = []
		for label in anchor_labels:
			var normalized := str(label)
			if profile != null:
				normalized = profile.normalize_hex(str(label), hexes)
			if hexes.has(normalized) and not anchors.has(normalized):
				anchors.append(normalized)
		if anchors.is_empty():
			_log("初设：锚格 %s 不在图内，%s 的该条未生成可放置组。" % [anchor_raw, side])
			continue
		var radius := maxi(0, int(entry.get("within", 0)))
		for group in _setup_add_entry_groups(entry, side, anchors, radius, entry_index,
				" / ".join(anchor_labels), anchor_raw, false):
			# 这一组会落在印刷锚格上，先把「编成→格」记下来，后面的
			#「Setup with any of the above」才有格可用。
			_setup_note_formation(formation_hexes, seen_formations, side,
				str(group.get("formation", "")), str(anchors[0]))
	if setup_groups.is_empty():
		return
	setup_active = true
	for s in order:
		if not _setup_groups_for_side(str(s)).is_empty():
			setup_side = str(s)
			break
	if setup_side == "":
		setup_side = str(setup_groups[0].get("side", ""))
	_setup_place_anchor_groups()
	_setup_select_next()
	_log("初设：%d 组、%d 个单位已落印刷锚格，%s 先布设；双击堆叠选单位后可在半径内改放。" % [
		setup_groups.size(), setup_placed_units, side_name(setup_side)])


## 把一条初设记录里的 groups 变成游戏里的初设组。`anchors` 就是可改放格：
## `w/i N` 传印刷锚格 + 半径，`with formation` 传同编成格的候选集 + 半径 0。
## 返回本条新建或并入的组，调用方据此登记编成→格，供后面的「随上列编成」用。
func _setup_add_entry_groups(entry: Dictionary, side: String, anchors: Array,
		radius: int, entry_index: int, anchor_label: String, anchor_raw: String,
		with_formation: bool) -> Array:
	var touched: Array = []
	if anchors.is_empty():
		return touched
	var anchor := str(anchors[0])
	for group in entry.get("groups", []):
		if not group is Dictionary:
			continue
		var ids: Array = []
		var step_ids := {}
		for ref in group.get("unit_refs", []):
			if not ref is Dictionary:
				continue
			var status := str(ref.get("status", "ok"))
			if status != "" and status != "ok":
				continue
			var uid := str(ref.get("ref", ""))
			if uid == "" or not unit_defs.has(uid) or unit_state.has(uid):
				continue
			if ids.has(uid):
				continue
			ids.append(uid)
			if bool(ref.get("step_minus_1", false)):
				step_ids[uid] = true
		if ids.is_empty():
			continue
		var label := str(group.get("formation", ""))
		if label == "":
			label = str(entry.get("raw", "")).split(":")[0]
		# The printed source can split one formation across two group rows on
		# the same anchor (e.g. the Gds Arm Div duplicate in 5.4). Merge them
		# into one card instead of showing two cards that fight over one unit.
		var existing: Dictionary = {}
		for old in setup_groups:
			if str(old.get("side", "")) == side \
					and str(old.get("anchor", "")) == anchor \
					and str(old.get("formation", "")) == label:
				existing = old
				break
		if not existing.is_empty():
			var old_ids: Array = existing.get("unit_ids", [])
			var added := 0
			for uid in ids:
				if not old_ids.has(str(uid)):
					old_ids.append(str(uid))
					added += 1
				if bool(step_ids.get(str(uid), false)):
					existing["step_ids"][str(uid)] = true
			existing["unit_ids"] = old_ids
			setup_total_units += added
			touched.append(existing)
			continue
		var made := {
			"index": setup_groups.size(),
			"side": side,
			"formation": label,
			"anchor": anchor,
			"anchors": anchors,
			"anchor_raw": anchor_raw,
			"anchor_label": anchor_label,
			"radius": radius,
			"on_road": str(entry.get("raw", "")).to_lower().contains("on road"),
			"unit_ids": ids,
			"step_ids": step_ids,
			"placed": false,
			"hex": "",
			"at_anchor": false,
			"moved": false,
			"entry_index": entry_index,
			"raw": str(entry.get("raw", "")),
			"with_formation": with_formation,
		}
		setup_groups.append(made)
		setup_total_units += ids.size()
		touched.append(made)
	return touched


## 记下某编成已经落在哪些格。固定格与已生成的初设组都要记，
## 「Setup with 1 CW Abn Div」这类条目才有格可取。
func _setup_note_formation(formation_hexes: Dictionary, seen: Dictionary,
		side: String, formation: String, hx: String) -> void:
	if formation == "":
		return
	var list: Array = seen.get(side, [])
	if not list.has(formation):
		list.append(formation)
	seen[side] = list
	if hx == "":
		return
	if profile != null:
		hx = profile.normalize_hex(hx, hexes)
	var hex_list: Array = formation_hexes.get(formation, [])
	if not hex_list.has(hx):
		hex_list.append(hx)
	formation_hexes[formation] = hex_list


## 解析「Setup with <编成> except <格>」与「Setup with any of the above」。
## 只认原文这两种写法，解析不出来就返回空，交给日志，不猜格号。
func _setup_with_spec(entry: Dictionary, side: String, seen_formations: Dictionary) -> Dictionary:
	var head := str(entry.get("raw", "")).split(":")[0].strip_edges()
	var lower := head.to_lower()
	if not lower.begins_with("setup with "):
		return {}
	var tail := head.substr(11).strip_edges()
	var exclude: Array = []
	var formations: Array = []
	if tail.to_lower().begins_with("any of the above"):
		formations = (seen_formations.get(side, []) as Array).duplicate()
		if formations.is_empty():
			return {}
		return {"formations": formations, "exclude": exclude, "label": "随上列编成"}
	var cut := tail.to_lower().find(" except ")
	if cut >= 0:
		formations.append(tail.substr(0, cut).strip_edges())
		for piece in tail.substr(cut + 8).split(","):
			var raw_hx := str(piece).strip_edges()
			if raw_hx == "":
				continue
			var hx := raw_hx
			if profile != null:
				hx = profile.normalize_hex(raw_hx, hexes)
			if hexes.has(hx):
				exclude.append(hx)
	else:
		formations.append(tail)
	formations = formations.filter(func(f): return str(f) != "")
	if formations.is_empty():
		return {}
	return {
		"formations": formations,
		"exclude": exclude,
		"label": "随 %s" % str(formations[0]),
	}


## Lay every group on its first printed anchor. This is the Smolensk
## `fixedTolerant` / † behaviour: the printed hex is the starting stack even if
## it overstacks, while the radius overlay below remains the legal relocation
## set. A group whose anchor is not itself in that overlay can still be moved
## out, but cannot be moved back; that is the printed setup's own restriction
## (Full Hex Bridge, `on road`, etc.).
func _setup_place_anchor_groups() -> void:
	var enemy_cache := {}
	for group in setup_groups:
		if bool(group.get("placed", false)):
			continue
		var anchor := str(group.get("anchor", ""))
		var side := str(group.get("side", ""))
		var enemy_hexes: Dictionary = enemy_cache.get(side, {})
		if not enemy_cache.has(side):
			enemy_hexes = enemy_hex_set(side)
			enemy_cache[side] = enemy_hexes
		var enclosed := is_enclosed_hex(anchor)
		# 普通组只需要判锚格本身；随编成/Enclosed 组才需要整张候选表。
		var cands: Array = []
		if bool(group.get("with_formation", false)) or enclosed:
			cands = setup_candidates(int(group.get("index", -1)), "", enemy_hexes)
		if bool(group.get("with_formation", false)):
			# 候选格里挑当前堆得最松的一格起堆，免得 4 个排全压在同一格上。
			var best := _setup_least_crowded_candidate(group, cands)
			if best != "":
				anchor = best
				group["anchor"] = best
			_log("初设：%s「%s」随编成起堆在 %s；可在同编成格之间改放（%d 格）。" % [
				side_name(str(group.get("side", ""))), str(group.get("formation", "")),
				anchor, (group.get("anchors", []) as Array).size()])
			_setup_place_group_at_anchor(group)
			_setup_note_placed_group(enemy_cache, side, group)
			continue
		if not enclosed:
			if not _setup_hex_candidate_ok(group, anchor, enemy_hexes):
				_log("初设：%s「%s」按印刷锚格 %s 起堆；改放仍按桥/沿路过滤。" % [
					side_name(str(group.get("side", ""))), str(group.get("formation", "")), anchor])
			_setup_place_group_at_anchor(group)
			_setup_note_placed_group(enemy_cache, side, group)
			continue
		# 1.13：Enclosed 格（海线全围且无桥）只有 DUKW 能进且不得停在里面。印刷
		# 「w/i N B22.33」这类条目把它当半径圆心用，落上去既是非法占位，又会因
		# 六边全海线永远断补、也走不出来。改在半径内最近的合法格起堆，改放范围
		# 仍是原来的半径。其余锚格（含满格桥、沿路参照格）保持 fixedTolerant。
		var legal := _setup_least_crowded_candidate(group, cands)
		if legal == "":
			_log("初设：%s「%s」锚格 %s 是 Enclosed 格且半径内没有可落脚格，仍按锚格起堆；请人工核图。" % [
				side_name(str(group.get("side", ""))), str(group.get("formation", "")), anchor])
			_setup_place_group_at_anchor(group)
			_setup_note_placed_group(enemy_cache, side, group)
			continue
		_log("初设：%s「%s」锚格 %s 是 Enclosed 格，改起堆在半径内最近的 %s；改放范围不变。" % [
			side_name(str(group.get("side", ""))), str(group.get("formation", "")), anchor, legal])
		_setup_place_group_at_anchor(group, legal)
		_setup_note_placed_group(enemy_cache, side, group)


## 初设过程中摆了某方一组后，把落点记进其它阵营的“敌方占格”缓存，
## 保证与逐组重算 enemy_hex_set() 的口径一致。
func _setup_note_placed_group(enemy_cache: Dictionary, side: String, group: Dictionary) -> void:
	var hx := str(group.get("hex", ""))
	if hx == "":
		return
	for k in enemy_cache:
		if str(k) != side:
			(enemy_cache[k] as Dictionary)[hx] = true


## 盘面上某编成（同一方）已摆到的格。初设「随某编成摆放」用它算候选，
## 测试也用它翻格，不写死格号。
func hexes_with_formation(formation: String, side: String = "") -> Array:
	var out: Array = []
	if formation == "":
		return out
	if scenario != null:
		for raw in scenario.get("units", []):
			if not raw is Dictionary:
				continue
			if str(raw.get("formation", "")) != formation:
				continue
			if side != "" and str(raw.get("side", "")) != side:
				continue
			var raw_hx := str(raw.get("hex", ""))
			var hx := raw_hx
			if profile != null:
				hx = profile.normalize_hex(raw_hx, hexes)
			if hexes.has(hx) and not out.has(hx):
				out.append(hx)
	for group in setup_groups:
		if str(group.get("formation", "")) != formation:
			continue
		if side != "" and str(group.get("side", "")) != side:
			continue
		var g_hx := str(group.get("hex", ""))
		if g_hx != "" and not out.has(g_hx):
			out.append(g_hx)
	return out


func _setup_least_crowded_candidate(group: Dictionary, candidates: Array = []) -> String:
	var side := str(group.get("side", ""))
	var best := ""
	var best_load := -1
	# 一次遍历统计本方各格堆叠数：stack_count() 每次都会扫全部单位，
	# 5.4 初设 79 组 × 半径候选格会把 388 枚算子反复扫上百遍。
	var counts := {}
	var count_stacking: bool = profile != null and profile.has_method("counts_for_stacking")
	for uid in unit_state:
		if not is_alive(uid) or unit_side(uid) != side:
			continue
		var uhx := str(unit_state[uid].get("hex", ""))
		if uhx == "":
			continue
		if count_stacking and not bool(profile.counts_for_stacking(unit_def(uid))):
			continue
		counts[uhx] = int(counts.get(uhx, 0)) + 1
	var cands: Array = candidates if not candidates.is_empty() \
		else setup_candidates(int(group.get("index", -1)))
	for raw_hx in cands:
		var hx := str(raw_hx)
		# 1.13：Enclosed 格（海线全围且无桥）不得停单位，不能拿来起堆。
		if is_enclosed_hex(hx):
			continue
		var load := int(counts.get(hx, 0))
		if best_load < 0 or load < best_load:
			best = hx
			best_load = load
	return best


func _setup_place_group_at_anchor(group: Dictionary, seed_hex: String = "") -> void:
	var side := str(group.get("side", ""))
	var anchor := str(group.get("anchor", ""))
	var hx := anchor if seed_hex == "" else seed_hex
	var ids: Array = group.get("unit_ids", [])
	var steps: Dictionary = group.get("step_ids", {})
	var placed := 0
	for uid in ids:
		if unit_state.has(str(uid)):
			continue
		_place_unit(str(uid), hx, bool(steps.get(str(uid), false)))
		_entered_for(side)[hx] = true
		placed += 1
	setup_placed_units += placed
	group["placed"] = true
	group["hex"] = hx
	# 「改放」的参照点是引擎给的起堆格，不是印刷锚格：锚格落在 Enclosed 水格时
	# 引擎会先按规则挪到半径内合法格，这不算玩家改放。
	group["seed_hex"] = hx
	group["at_anchor"] = (seed_hex == "" or seed_hex == anchor)
	group["moved"] = false


func _setup_anchor_labels(entry: Dictionary) -> Array:
	# A few printed entries give alternatives: `w/i 1 B19.33, B20.31, or
	# B22.30`. Keep every anchor so the highlight is the union of their radii,
	# not just the first one captured in `anchorHex`.
	var labels: Array = []
	var head := str(entry.get("raw", "")).split(":")[0]
	var re := RegEx.new()
	if re.compile("([A-E](?:_Top|_Bot)?\\.?\\d+\\.\\d+)") == OK:
		for m in re.search_all(head):
			var label := m.get_string(1)
			if not labels.has(label):
				labels.append(label)
	var primary := str(entry.get("anchorHex", ""))
	if primary != "" and not labels.has(primary):
		labels.push_front(primary)
	return labels


func _setup_side_order() -> Array:
	var order: Array = profile.setup_side_order() if profile != null else []
	if order.is_empty() and profile != null:
		order = profile.side_ids()
	return order


func _setup_groups_for_side(side: String) -> Array:
	var out: Array = []
	for group in setup_groups:
		if str(group.get("side", "")) == side:
			out.append(group)
	return out


func setup_remaining_groups(side: String = "") -> int:
	var n := 0
	for group in setup_groups:
		if side != "" and str(group.get("side", "")) != side:
			continue
		if not bool(group.get("placed", false)):
			n += 1
	return n


func setup_remaining_units(side: String = "") -> int:
	var n := 0
	for group in setup_groups:
		if side != "" and str(group.get("side", "")) != side:
			continue
		if not bool(group.get("placed", false)):
			n += int((group.get("unit_ids", []) as Array).size())
	return n


func setup_group_count(side: String = "") -> int:
	if side == "":
		return setup_groups.size()
	return _setup_groups_for_side(side).size()


func setup_unit_count(side: String = "") -> int:
	var n := 0
	for group in setup_groups:
		if side != "" and str(group.get("side", "")) != side:
			continue
		n += (group.get("unit_ids", []) as Array).size()
	return n


## Every counter that belongs to a `w/i N` setup group on this side. The board
## outlines all of them while setup is active so the player can see what is
## still movable without opening a list first.
func setup_unit_ids(side: String = "") -> Array:
	var out: Array = []
	for group in setup_groups:
		if side != "" and str(group.get("side", "")) != side:
			continue
		out.append_array(group.get("unit_ids", []))
	return out


## How many individual units have been moved off their printed anchor. The
## phase chip uses this as the progress readout; leaving a unit at its anchor is
## a complete, legal setup.
func setup_moved_units(side: String = "") -> int:
	var n := 0
	for group in setup_groups:
		if side != "" and str(group.get("side", "")) != side:
			continue
		n += setup_group_moved_units(group)
	return n


func setup_group_moved_units(group: Dictionary) -> int:
	# 参照点优先取引擎起堆格（`seed_hex`）：锚格是 Enclosed 水格时引擎会先按 1.13
	# 挪到半径内合法格，那是规则纠正，不是玩家改放。没有 seed 的旧组仍看印刷锚格。
	var ref := str(group.get("seed_hex", ""))
	if ref == "":
		ref = str(group.get("anchor", ""))
	var n := 0
	for uid in group.get("unit_ids", []):
		var uid_s := str(uid)
		if unit_state.has(uid_s) and str(unit_state[uid_s].get("hex", "")) != ref:
			n += 1
	return n


func _setup_select_next() -> void:
	setup_selected = -1
	setup_selected_unit = ""
	setup_selected_units.clear()
	for group in setup_groups:
		if str(group.get("side", "")) == setup_side:
			setup_selected = int(group.get("index", -1))
			return


## Select a setup group by its unit/stack. A counter is not chosen
## automatically: the player opens the stack on the map and picks one there.
func setup_select(index: int) -> bool:
	if not setup_active or index < 0 or index >= setup_groups.size():
		return false
	var group: Dictionary = setup_groups[index]
	if str(group.get("side", "")) != setup_side:
		return false
	setup_selected = index
	setup_selected_unit = ""
	setup_selected_units.clear()
	return true


## Index of the current side's setup group containing `uid`, or -1.
func setup_group_index_for_unit(uid: String) -> int:
	if uid == "":
		return -1
	for group in setup_groups:
		if str(group.get("side", "")) != setup_side:
			continue
		if (group.get("unit_ids", []) as Array).has(uid):
			return int(group.get("index", -1))
	return -1


## Clear the counter choice without changing the current setup group. The map
## keeps all eligible counters outlined; only the lime radius goes away.
func setup_clear_unit_selection() -> void:
	setup_selected_unit = ""
	setup_selected_units.clear()


## Select one counter inside the current side's setup group. This is the unit
## that the next lime-hex click moves; the group itself never moves as a block.
func setup_select_unit(uid: String) -> bool:
	if not setup_active or uid == "":
		return false
	for group in setup_groups:
		if str(group.get("side", "")) != setup_side:
			continue
		if not (group.get("unit_ids", []) as Array).has(uid):
			continue
		setup_selected = int(group.get("index", -1))
		setup_selected_unit = uid
		setup_selected_units = [uid]
		return true
	return false


## 初设堆叠窗的多选：同一枚再点一次取消，其他枚继续累加。整批共用
## setup_selected_units，点一个绿格就把这些枚一起搬过去。
func setup_toggle_unit(uid: String) -> bool:
	if not setup_active or uid == "":
		return false
	var group_index := setup_group_index_for_unit(uid)
	if group_index < 0:
		return false
	setup_selected = group_index
	if setup_selected_units.has(uid):
		setup_selected_units.erase(uid)
	else:
		setup_selected_units.append(uid)
	setup_selected_unit = str(setup_selected_units.back()) if not setup_selected_units.is_empty() else ""
	return true


func setup_selected_unit_ids() -> Array:
	if not setup_selected_units.is_empty():
		return setup_selected_units.duplicate()
	if setup_selected_unit != "":
		return [setup_selected_unit]
	return []


func setup_selected_group() -> Dictionary:
	if setup_selected < 0 or setup_selected >= setup_groups.size():
		return {}
	return setup_groups[setup_selected]


func setup_selected_unit_hex() -> String:
	if setup_selected_unit != "" and unit_state.has(setup_selected_unit):
		return str(unit_state[setup_selected_unit].get("hex", ""))
	var group := setup_selected_group()
	if not group.is_empty():
		return str(group.get("hex", group.get("anchor", "")))
	return ""


## Legal setup hexes for one counter, or for the whole group when `unit_id` is
## omitted. Anchor + rings, on-map, no enemy, and enterable by the selected
## unit(s). Initial overstacking is allowed by the scenario, so own units do not
## remove a candidate. A Full Hex Bridge cap only applies to a group preview;
## one counter may always use it.
func setup_candidates(index: int = -1, unit_id: String = "", enemy_hexes: Dictionary = {}) -> Array:
	var idx := setup_selected if index < 0 else index
	if idx < 0 or idx >= setup_groups.size():
		return []
	var group: Dictionary = setup_groups[idx]
	var anchor := str(group.get("anchor", ""))
	var anchors: Array = group.get("anchors", [anchor])
	var radius := int(group.get("radius", 0))
	var side := str(group.get("side", ""))
	var ids: Array = group.get("unit_ids", [])
	if unit_id != "":
		if not ids.has(unit_id):
			return []
		ids = [unit_id]
	var out: Array = []
	# 敌方占格一次算清：逐格 enemy_units_at() 每次都会扫全部单位，
	# 5.4 初设 79 组 × 半径候选格会把 388 枚算子反复扫上百遍。
	if enemy_hexes.is_empty():
		enemy_hexes = enemy_hex_set(side)
	# A unit starts on its printed anchor even when that hex is outside the
	# stricter relocation set (Full Hex Bridge stack, `on road` reference hex).
	# Keep its current hex visible in the lime overlay.
	var current := ""
	if unit_id != "" and unit_state.has(unit_id):
		current = str(unit_state[unit_id].get("hex", ""))
	elif bool(group.get("placed", false)):
		current = str(group.get("hex", ""))
	if current != "" and hexes.has(current):
		out.append(current)
	var check_group := group
	if unit_id != "":
		check_group = group.duplicate()
		check_group["unit_ids"] = ids
	for a in anchors:
		for r in range(0, radius + 1):
			var ring: Array = [str(a)] if r == 0 else HexGrid.ring(str(a), r)
			for raw_hx in ring:
				var hx := str(raw_hx)
				if out.has(hx) or not hexes.has(hx):
					continue
				if _setup_hex_candidate_ok(check_group, hx, enemy_hexes):
					out.append(hx)
	return out


## 单格是否满足初设候选条件（给 setup_candidates 与锚格检查共用）。
func _setup_hex_candidate_ok(group: Dictionary, hx: String, enemy_hexes: Dictionary) -> bool:
	if not hexes.has(hx):
		return false
	var h: Dictionary = hexes[hx]
	if not bool(h.get("on_map", true)):
		return false
	if enemy_hexes.has(hx):
		return false
	var ids: Array = group.get("unit_ids", [])
	if _is_full_hex_bridge(hx) and ids.size() > 1:
		return false
	if not _setup_hex_matches_print(group, hx):
		return false
	if bool(group.get("on_road", false)) and not _hex_has_road(hx):
		return false
	for uid in ids:
		if terrain_mp_for(str(uid), hx) >= INF:
			return false
	return true


## 多选时盘面只亮整批共同能落的绿格；有一个单位进不去，这一格就不亮。
func setup_selected_candidates() -> Array:
	var ids := setup_selected_unit_ids()
	if ids.is_empty():
		return []
	var common: Array = []
	var first := true
	for uid in ids:
		var idx := setup_group_index_for_unit(str(uid))
		if idx < 0:
			return []
		var one := setup_candidates(idx, str(uid))
		if first:
			common = one
			first = false
		else:
			common = common.filter(func(hx): return one.has(hx))
	return common


func _is_full_hex_bridge(hx: String) -> bool:
	var h: Dictionary = hexes.get(hx, {})
	return bool(h.get("full_hex_bridge", false)) \
		or (profile != null and profile.is_full_hex_bridge_hex(hx, h))


## 印刷条目除了半径还常带方向限定（如 "w/i 1 B22.33 south of the Waal River"）：
## 半径内的格还必须满足那条限定，否则改放会摆到河的另一岸。限定词只认原文写法，
## 由作品层解析（没有该钩子的作品视为无限制）。
func _setup_hex_matches_print(group: Dictionary, hx: String) -> bool:
	if profile == null or not profile.has_method("hex_matches_setup_qualifier"):
		return true
	var head := str(group.get("raw", "")).split(":")[0].to_lower()
	return bool(profile.hex_matches_setup_qualifier(head, hx))


## Printed `on road` setup entries must stay on a hex the road actually enters.
## The map stores road ends / road neighbours / road+bridge hexsides; any of
## those counts as "on road".
func _hex_has_road(hx: String) -> bool:
	var h: Dictionary = hexes.get(hx, {})
	if int(h.get("road_end", 0)) > 0:
		return true
	if not (h.get("road_nb", []) as Array).is_empty():
		return true
	for side in (h.get("hexsides", {}) as Dictionary).values():
		if str(side).contains("road"):
			return true
	return false


## Why this counter cannot spend movement points in the current phase.
## Empty string means it may still move; it does not mean every path is legal.
## This is the same early gate `_walk_field` applies before pathfinding, so the
## board's dim state and the movement range cannot drift apart.
func movement_block_reason(uid: String) -> String:
	var st: Dictionary = unit_state.get(uid, {})
	if st.is_empty() or not is_alive(uid):
		return "no_unit"
	if int(st.get("no_move_turn", -1)) == turn:
		return "polder"  # 2.1e：落进 Polder 的单位当回合不能动
	if not ferry_owned_by(uid).is_empty():
		return "ferry"  # 1.15b：渡口靠工兵就位维持，不能自己走开
	if phase == Phase.EXPLOITATION:
		if not bool(unit_def(uid).get("exploit", false)):
			return "no_exploit"
		if bool(st.get("start_in_ezoc", false)):
			return "ezoc_start"
		if not profile.exploitation_allowed(weather):
			return "weather"
		if cannot_exploit(uid):
			return "cannot_exploit"  # DG/OOS may lose exploitation by work rule
	if phase == Phase.ROAD_MARCH:
		if bool(st.get("road_marched", false)):
			return "road_marched"
		# A road march does not spend MA; keep the old allowance behavior.
		return ""
	var ma := effective_ma(uid)
	if ma <= 0.0:
		return "no_ma"
	if float(st.get("mp_spent", 0.0)) >= ma - 0.001:
		return "mp_spent"
	return ""


## Whether this counter has finished its action in the current phase. Movement
## and exploitation end when the unit has no MP left or is barred from moving by
## the work rules. Merely having moved one hex is not "done": the player can keep
## walking while MP remains. Combat uses `attacked`, barrage uses the per-turn
## shot record; every other phase reports nothing.
func unit_phase_done(uid: String) -> bool:
	if not unit_state.has(uid):
		return false
	var st: Dictionary = unit_state[uid]
	match phase:
		Phase.MOVEMENT, Phase.EXPLOITATION:
			return movement_block_reason(uid) != ""
		Phase.COMBAT:
			return bool(st.get("attacked", false))
		Phase.BARRAGE, Phase.PRE_BARRAGE:
			return int(st.get("barraged_turn", -1)) == turn
	return false


## End a movement early even if MP remains. Spending the remaining MP is the
## single source of truth: `reachable()` returns empty and the counter dims,
## without introducing a second "done" flag next to `moved`.
func finish_move(ids: Array) -> void:
	for uid in ids:
		if not unit_state.has(uid):
			continue
		unit_state[uid]["moved"] = true
		unit_state[uid]["mp_spent"] = effective_ma(uid)
	state_revision += 1


## Move the selected counter(s) to `hx`. A setup group never moves as a block:
## every counter has its own hex inside the printed `w/i N` radius. The setup
## stack window may hand over several counters at once; they only move when the
## whole batch shares `hx` as a legal candidate.
func setup_place_selected(hx: String) -> Dictionary:
	if not setup_active:
		return {"ok": false, "reason": "初设已结束"}
	var ids := setup_selected_unit_ids()
	if ids.is_empty():
		return {"ok": false, "reason": "请先双击地图上的初设堆叠，选择要改放的单位"}
	var common := setup_selected_candidates()
	if not common.has(hx):
		return {"ok": false, "reason": "该格不在所选单位的共同初设范围或不可放置"}
	var moved: Array = []
	var from_hexes: Dictionary = {}
	var groups: Array = []
	var group_indices: Array = []
	for raw_uid in ids:
		var uid := str(raw_uid)
		var idx := setup_group_index_for_unit(uid)
		if idx < 0:
			return {"ok": false, "reason": "该单位不属于当前初设方"}
		var from := str(unit_state.get(uid, {}).get("hex", ""))
		if from == hx:
			continue
		moved.append(uid)
		from_hexes[uid] = from
		if not group_indices.has(idx):
			group_indices.append(idx)
			groups.append(setup_groups[idx])
	if moved.is_empty():
		return {"ok": false, "reason": "所选单位已在此格"}
	for uid in moved:
		unit_state[uid]["hex"] = hx
	var side := str(setup_side)
	_entered_for(side)[hx] = true
	for group in groups:
		group["moved"] = setup_group_moved_units(group) > 0
		group["at_anchor"] = not bool(group["moved"])
	invalidate_zoc()
	var first := str(moved[0])
	if moved.size() == 1:
		_log("初设调整：%s「%s」%s：%s → %s。" % [
			side_name(side), str(groups[0].get("formation", "")), unit_name(first),
			str(from_hexes.get(first, "")), hx])
	else:
		_log("初设调整：%s 一次改放 %d 个单位 → %s。" % [
			side_name(side), moved.size(), hx])
	return {
		"ok": true, "hex": hx, "unit": first, "unit_name": unit_name(first),
		"from": str(from_hexes.get(first, "")), "placed": moved.size(),
		"count": moved.size(), "units": moved.duplicate(),
		"moved": true, "group": groups[0] if not groups.is_empty() else {},
	}


func setup_place_unit(uid: String, hx: String) -> Dictionary:
	if not setup_active:
		return {"ok": false, "reason": "初设已结束"}
	var group: Dictionary = {}
	var group_index := -1
	for candidate in setup_groups:
		if str(candidate.get("side", "")) == setup_side \
				and (candidate.get("unit_ids", []) as Array).has(uid):
			group = candidate
			group_index = int(candidate.get("index", -1))
			break
	if group.is_empty() or group_index < 0:
		return {"ok": false, "reason": "该单位不属于当前初设方"}
	var candidates := setup_candidates(group_index, uid)
	if not candidates.has(hx):
		return {"ok": false, "reason": "该格不在该单位的初设半径或不可放置"}
	var from := str(unit_state.get(uid, {}).get("hex", ""))
	if from == hx:
		return {"ok": false, "reason": "该单位已在此格"}
	unit_state[uid]["hex"] = hx
	var side := str(group.get("side", ""))
	_entered_for(side)[hx] = true
	group["moved"] = setup_group_moved_units(group) > 0
	group["at_anchor"] = not bool(group["moved"])
	invalidate_zoc()
	_log("初设调整：%s「%s」%s：%s → %s。" % [
		side_name(side), str(group.get("formation", "")), unit_name(uid), from, hx])
	return {
		"ok": true, "hex": hx, "unit": uid, "unit_name": unit_name(uid),
		"from": from, "placed": 1, "moved": true, "group": group,
	}


## 5.4/5.7：C/307 初设就落在被海线围住的 A22.01，必须先指定一处渡口，
## 否则这个工兵既走不出去、也没有可撤的渡口。剧本只记单位 id，锚格取单位的实际初设格。
func setup_engineer_ferry() -> Dictionary:
	var spec = scenario.get("setupEngineerFerry", {})
	if not (spec is Dictionary) or spec.is_empty():
		return {}
	var uid := str(spec.get("uid", ""))
	if uid == "" or not unit_state.has(uid):
		return {}
	var st: Dictionary = unit_state.get(uid, {})
	return {
		"uid": uid,
		"hex": str(st.get("hex", "")),
		"side": unit_side(uid),
	}


func setup_engineer_ferry_placed() -> bool:
	var spec := setup_engineer_ferry()
	if spec.is_empty():
		return true
	for w in engineer_works:
		if str(w.get("kind", "")) == "ferry" and str(w.get("uid", "")) == str(spec.get("uid", "")):
			return true
	return false


## Deterministic redistribution for an AI side (or the auto button). Every
## individual counter still sitting on its printed anchor is moved to the
## emptiest legal candidate; counters already moved are left alone. Never
## invents a hex outside the highlighted set.
func setup_auto_side(side: String) -> int:
	if not setup_active:
		return 0
	var affected := 0
	for group in _setup_groups_for_side(side):
		# 起点取引擎起堆格：锚格是 Enclosed 水格时引擎先按 1.13 挪过，那不算玩家改放，
		# 自动铺开仍要把这些算子摊出去。
		var anchor := str(group.get("seed_hex", ""))
		if anchor == "":
			anchor = str(group.get("anchor", ""))
		for uid in group.get("unit_ids", []):
			var uid_s := str(uid)
			if not unit_state.has(uid_s):
				continue
			if str(unit_state[uid_s].get("hex", "")) != anchor:
				continue
			var candidates := setup_candidates(int(group.get("index", -1)), uid_s)
			if candidates.is_empty():
				_log("初设：%s「%s」的 %s 没有合法落点，留在锚格。" % [
					side_name(side), str(group.get("formation", "")), unit_name(uid_s)])
				continue
			# Prefer the emptiest candidate, never the anchor it already sits on.
			var target := ""
			var best := 1 << 30
			for hx in candidates:
				if str(hx) == anchor:
					continue
				# 自动铺开也不能把算子摊进 Enclosed（六边全海线、无全格桥）水格：
				# 这些格只有 DUKW 能进，普通单位既断补也走不出。印刷的 w/i 圆心
				# 可以落在这种格上，但实际落点必须换到半径内的合法格。
				if is_enclosed_hex(str(hx)):
					continue
				var count := stack_count(str(hx), side)
				if target == "" or count < best:
					best = count
					target = str(hx)
			if target == "":
				continue
			var result := setup_place_unit(uid_s, target)
			if bool(result.get("ok", false)):
				affected += 1
	return affected


## Confirm the current side. Every group must be placed first; the next side
## with pending groups becomes active. The last confirmation starts turn 1.
func setup_confirm_side() -> bool:
	if not setup_active:
		return false
	if setup_remaining_groups(setup_side) > 0:
		return false
	setup_side_confirmed[setup_side] = true
	var order := _setup_side_order()
	var next := ""
	var start := order.find(setup_side)
	for i in range(start + 1, order.size()):
		var candidate := str(order[i])
		if setup_side_confirmed.get(candidate, false):
			continue
		if not _setup_groups_for_side(candidate).is_empty():
			next = candidate
			break
	if next == "":
		for group in setup_groups:
			var s := str(group.get("side", ""))
			if not setup_side_confirmed.get(s, false):
				next = s
				break
	if next == "":
		_finish_setup()
		return true
	setup_side = next
	_setup_select_next()
	return true


func _finish_setup() -> void:
	setup_active = false
	setup_selected = -1
	setup_selected_unit = ""
	setup_selected_units.clear()
	setup_side = ""
	_begin_turn()
	_log("初设完成：%d 个单位落图，开始第 %d 回合。" % [unit_state.size(), turn])


## Test/quick-start helper: scatter both sides' anchored groups and start the
## first turn.
func setup_auto_all() -> int:
	if not setup_active:
		return 0
	var placed := 0
	for side in _setup_side_order():
		if _setup_groups_for_side(str(side)).is_empty():
			continue
		placed += setup_auto_side(str(side))
		if setup_active and setup_side == str(side):
			setup_confirm_side()
	if setup_active:
		# A side missing from the profile order still has all counters anchored;
		# there is nothing left to invent, so close the stage.
		_finish_setup()
	return placed


func _entered_for(side: String) -> Dictionary:
	if not entered.has(side):
		entered[side] = {}
	return entered[side]


# ---------------------------------------------------------------- 2.1 air drop
func _prepare_airdrop() -> void:
	airdrop_mod = profile.make_airdrop(self) if profile != null else null
	if airdrop_mod != null:
		airdrop_mod._prepare_airdrop()
	if profile != null and profile.has_method("seed_initial_released_divisions"):
		profile.seed_initial_released_divisions(self)


func dz_choose(kind: String) -> bool:
	if airdrop_mod == null:
		return false
	return airdrop_mod.dz_choose(kind)


func _build_air_schedule() -> void:
	if airdrop_mod != null:
		airdrop_mod._build_air_schedule()


func _airborne_at_marker(hx: String, covered: Dictionary) -> Array:
	if airdrop_mod == null:
		return []
	return airdrop_mod._airborne_at_marker(hx, covered)


func _schedule_hex(raw: String) -> String:
	if airdrop_mod == null:
		return ""
	return airdrop_mod._schedule_hex(raw)


func dz_marker(id: String) -> Dictionary:
	if airdrop_mod == null:
		return {}
	return airdrop_mod.dz_marker(id)


func dz_placed_count() -> int:
	if airdrop_mod == null:
		return 0
	return airdrop_mod.dz_placed_count()


func dz_ready() -> bool:
	if airdrop_mod == null:
		return false
	return airdrop_mod.dz_ready()


func dz_select(id: String) -> bool:
	if airdrop_mod == null:
		return false
	return airdrop_mod.dz_select(id)


func dz_place(id: String, hx: String) -> Dictionary:
	if airdrop_mod == null:
		return {}
	return airdrop_mod.dz_place(id, hx)


## 2.1b 自由放置：已放下的 DZ/LZ 收回，等玩家重新选格。
func dz_unplace(id: String) -> Dictionary:
	if airdrop_mod == null:
		return {}
	if not airdrop_mod.has_method("dz_unplace"):
		return {"ok": false, "reason": "该作品不支持 DZ 回手"}
	return airdrop_mod.dz_unplace(id)


## 历史初设：只有原文给多选（historicalAlt）的标记才允许改选，固定格不开放。
func dz_rechoosable(id: String) -> bool:
	if airdrop_mod == null or not airdrop_mod.has_method("dz_rechoosable"):
		return false
	return bool(airdrop_mod.dz_rechoosable(id))


func dz_place_historical() -> int:
	if airdrop_mod == null:
		return 0
	return airdrop_mod.dz_place_historical()


func dz_confirm() -> bool:
	if airdrop_mod == null:
		return false
	return airdrop_mod.dz_confirm()


func _resume_after_dz() -> void:
	if airdrop_mod != null:
		airdrop_mod._resume_after_dz()


func airdrop_enabled() -> bool:
	if airdrop_mod == null:
		return false
	return airdrop_mod.airdrop_enabled()


func airdrop_ammo_only_window() -> bool:
	if airdrop_mod == null or not airdrop_mod.has_method("airdrop_ammo_only_window"):
		return false
	return airdrop_mod.airdrop_ammo_only_window()


func airdrop_has_work() -> bool:
	if airdrop_mod == null:
		return false
	return airdrop_mod.airdrop_has_work()


func airdrop_marker_for(uid: String) -> Dictionary:
	if airdrop_mod == null:
		return {}
	return airdrop_mod.airdrop_marker_for(uid)


## 2.1a 注：可落任一盟军 DZ/LZ 的算子（作品数据点名，没有这项的作品一律 false）。
func airdrop_any_zone(uid: String) -> bool:
	if airdrop_mod == null or not airdrop_mod.has_method("airdrop_any_zone"):
		return false
	return airdrop_mod.airdrop_any_zone(uid)


## 该算子可用的落区标记；普通算子只有本指挥部那一枚。
func airdrop_zone_options(uid: String) -> Array:
	if airdrop_mod == null or not airdrop_mod.has_method("airdrop_zone_options"):
		return []
	return airdrop_mod.airdrop_zone_options(uid)


## 这个格上有没有该算子能用的落区标记（盘面点格换落区用）。
func airdrop_marker_at(uid: String, hx: String) -> Dictionary:
	if airdrop_mod == null or not airdrop_mod.has_method("airdrop_marker_at"):
		return {}
	return airdrop_mod.airdrop_marker_at(uid, hx)


## 把某枚算子选定在某个落区标记上（多落区算子换区用）。
func airdrop_select_zone(uid: String, marker_id: String) -> bool:
	if airdrop_mod == null or not airdrop_mod.has_method("airdrop_select_zone"):
		return airdrop_mod.airdrop_select(uid) if airdrop_mod != null else false
	return airdrop_mod.airdrop_select_zone(uid, marker_id)


func airdrop_roster() -> Array:
	if airdrop_mod == null:
		return []
	return airdrop_mod.airdrop_roster()


func airdrop_rows() -> Array:
	if airdrop_mod == null:
		return []
	return airdrop_mod.airdrop_rows()


func airdrop_units(marker_id: String) -> Array:
	if airdrop_mod == null:
		return []
	return airdrop_mod.airdrop_units(marker_id)


func airdrop_hex_for(uid: String) -> String:
	if airdrop_mod == null:
		return ""
	return airdrop_mod.airdrop_hex_for(uid)


func airdrop_is_glider(uid: String) -> bool:
	if airdrop_mod == null:
		return false
	return airdrop_mod.airdrop_is_glider(uid)


func airdrop_available_points(kind: String) -> int:
	if airdrop_mod == null:
		return 0
	return airdrop_mod.airdrop_available_points(kind)


func airdrop_can_drop(uid: String) -> Dictionary:
	if airdrop_mod == null:
		return {}
	return airdrop_mod.airdrop_can_drop(uid)


func airdrop_select(uid: String) -> bool:
	if airdrop_mod == null:
		return false
	return airdrop_mod.airdrop_select(uid)


func airdrop_drop(uid: String, dir_roll: int = 0, dist_roll: int = 0,
		loss_roll: int = 0, adjust_hex: String = "") -> Dictionary:
	if airdrop_mod == null:
		return {}
	return airdrop_mod.airdrop_drop(uid, dir_roll, dist_roll, loss_roll, adjust_hex)


func _air_hold_glider(uid: String, dz_hex: String, dir: int, dist: int,
		loss: int, marker: String) -> Dictionary:
	if airdrop_mod == null:
		return {}
	return airdrop_mod._air_hold_glider(uid, dz_hex, dir, dist, loss, marker)


func airdrop_confirm_adjust(hx: String) -> Dictionary:
	if airdrop_mod == null:
		return {}
	return airdrop_mod.airdrop_confirm_adjust(hx)


func _air_drop_finish(uid: String, dz_hex: String, dir: int, dist: int, loss: int,
		glider: bool, adjust_hex: String, marker: String) -> Dictionary:
	if airdrop_mod == null:
		return {}
	return airdrop_mod._air_drop_finish(uid, dz_hex, dir, dist, loss, glider, adjust_hex, marker)


func airdrop_scatter_hex(dz_hex: String, dir_roll: int, dist_roll: int) -> Dictionary:
	if airdrop_mod == null:
		return {}
	return airdrop_mod.airdrop_scatter_hex(dz_hex, dir_roll, dist_roll)


func airdrop_pending() -> Dictionary:
	if airdrop_mod == null:
		return {}
	return airdrop_mod.airdrop_pending()


## 2.1h：Pilot 到场后由玩家自己放，见 airdrop.gd 的同名函数。
## 只有 INS 的 airdrop 模块有这套函数，别的作品（FJ/ROS/AFB）一律当没有待放。
func airdrop_pilot_pending() -> Dictionary:
	if airdrop_mod == null or not airdrop_mod.has_method("airdrop_pilot_pending"):
		return {}
	return airdrop_mod.airdrop_pilot_pending()


func airdrop_pilot_place(hx: String) -> Dictionary:
	if airdrop_mod == null or not airdrop_mod.has_method("airdrop_pilot_place"):
		return {"ok": false, "reason": "该剧本没有空降"}
	return airdrop_mod.airdrop_pilot_place(hx)


func airdrop_ammo_point(kind: String, marker_id: String, dir_roll: int = 0,
		dist_a: int = 0, dist_b: int = 0) -> Dictionary:
	if airdrop_mod == null:
		return {}
	return airdrop_mod.airdrop_ammo_point(kind, marker_id, dir_roll, dist_a, dist_b)


func _nearest_side_distance(hx: String, side: String) -> Dictionary:
	if airdrop_mod == null:
		return {}
	return airdrop_mod._nearest_side_distance(hx, side)


func _unit_hex_distance(uid: String, target_hx: String, cutoff: int) -> int:
	if airdrop_mod == null:
		return 0
	return airdrop_mod._unit_hex_distance(uid, target_hx, cutoff)


func airdrop_points_text() -> String:
	if airdrop_mod == null:
		return ""
	return airdrop_mod.airdrop_points_text()


func _begin_air_drop() -> void:
	if airdrop_mod != null:
		airdrop_mod._begin_air_drop()


## Reinforcements are placed by the engine when the phase opens, so the phase
## itself has nothing left for the player to do; skip straight to movement.
## 3.3：德军这一侧还在等「入场 / 延迟一区」的决定时不能跳过。
func _auto_skip_reinforcement() -> void:
	if phase != Phase.REINFORCEMENT:
		return
	if reinforcement_hold_pending:
		return
	# AFB 这类“增援阶段只有空袭骰 / 补充兵、没有地面入场组”的作品，不能因为
	# 没有 due_reinforcements 就直接跳进移动阶段；先让作品层说明这一阶段是否
	# 还有玩家要做的决定（1.9b 空袭拆分、1.11 补充兵）。
	if profile != null and profile.has_method("reinforcement_hold_required") \
			and bool(profile.reinforcement_hold_required(self, active_side)):
		return
	var seq := phase_sequence(active_side)
	if seq.size() > 1:
		phase = seq[1]
		begin_phase()


# ---------------------------------------------------------------- reinforcements
var _ooa_cache: Array = []
var _ooa_cache_base := ""
var _ooa_usage: Dictionary = {}
var _ooa_loaded := false


## 本剧本这一方从第几回合起走 OOA（印表口径，见 ooa.json 的 usage）；
## 0 = 这个剧本不用 OOA（例如 5.9–5.12 是剧本自带增援表）。
func ooa_turn_from(side: String) -> int:
	if profile == null:
		return 0
	if not _ooa_loaded or _ooa_cache_base != profile.data_dir:
		ooa_reinforcement_batches()
	var u: Dictionary = _ooa_usage.get(str(scenario.get("scenarioId", "")), {})
	if not u.has(side):
		return 0
	return int(u.get(side, 0))


## INS 这类作品把地面增援写在 OOA 表（`data/works/<work>/ooa.json`）里，
## 剧本顶层 `reinforcements` 只是一段文字。按印表转成批次。
func ooa_reinforcement_batches() -> Array:
	if profile == null:
		return []
	if _ooa_loaded and _ooa_cache_base == profile.data_dir:
		return _ooa_cache.duplicate(true)
	_ooa_loaded = true
	_ooa_cache_base = profile.data_dir
	_ooa_cache = []
	_ooa_usage = {}
	var path: String = profile.data_dir + "ooa.json"
	if not FileAccess.file_exists(path):
		return []
	var data = _read_json(path)
	if not (data is Dictionary):
		return []
	_ooa_usage = data.get("usage", {})
	# OOA 按剧本写的是作品自己的侧别 id，遍历 profile 声明的侧别，不认死两个名字。
	for side in (profile.side_ids() if profile != null else []):
		for row in data.get(side, []):
			if not (row is Dictionary):
				continue
			var batch := {
				"turn": int(row.get("turn", 1)),
				"side": side,
				"formation": "",
				"source": "ooa",
				"units": [],
				"areas": [],
				"hexes": [],
			}
			var labels: Array = []
			for f in row.get("formations", []):
				if not (f is Dictionary):
					continue
				if str(f.get("formation", "")) != "":
					labels.append(str(f.get("formation", "")))
				for r in f.get("unit_refs", []):
					if not (r is Dictionary) or str(r.get("status", "")) != "ok":
						continue
					var ref := str(r.get("ref", ""))
					if ref == "" or not unit_defs.has(ref):
						continue
					batch["units"].append({"unitId": ref, "stepLoss": false})
			batch["formation"] = "、".join(labels)
			# 入场区印值可能是 "C or D"，也可能是 "w/i 2 A34.07"。
			var entry := str(row.get("entry_area", "")).strip_edges()
			if entry.begins_with("w/i"):
				var parts := entry.split(" ", false)
				var radius := 2
				if parts.size() >= 3 and str(parts[1]).is_valid_int():
					radius = int(parts[1])
				var anchor := str(parts[parts.size() - 1])
				if profile != null:
					anchor = profile.normalize_hex(anchor, hexes)
				for hx in hexes:
					if HexGridScript.distance(hx, anchor) <= radius:
						batch["hexes"].append(hx)
				batch["hexes"].sort()
			elif entry != "":
				for letter in entry.split(" or ", false):
					batch["areas"].append(str(letter).strip_edges())
			if (batch["units"] as Array).is_empty():
				continue
			_ooa_cache.append(batch)
	return _ooa_cache.duplicate(true)


func _prepare_reinforcements() -> void:
	due_reinforcements.clear()
	pending_reinforcements.clear()
	var first := int(scenario.get("firstTurn", 1))
	for batch in scenario.get("reinforcements", []):
		if not batch is Dictionary:
			continue
		if int(batch.get("turn", 1)) < first:
			continue
		# 顶层 `reinforcements` 有时只是印表说明段（标题、图例），没有算子也没有入场格：
		# 这种批次进了队列就是增援窗口里的一行空行，直接丢掉。
		if (batch.get("units", []) as Array).is_empty() \
				and (batch.get("hexes", []) as Array).is_empty() \
				and (batch.get("areas", []) as Array).is_empty():
			continue
		due_reinforcements.append(batch)
	var has_own := due_reinforcements.any(
		func(b): return not (b.get("units", []) as Array).is_empty())
	if not has_own:
		# 5.1–5.4：剧本顶层只有一句 "Use the Order of Arrival"，地面增援在 OOA。
		var used_ooa := false
		for batch in ooa_reinforcement_batches():
			var from := ooa_turn_from(str(batch.get("side", "")))
			if from <= 0 or int(batch.get("turn", 1)) < maxi(first, from):
				continue
			due_reinforcements.append(batch)
			used_ooa = true
		if not used_ooa:
			# 5.5–5.12：剧本自带增援表（reinforcementTable）逐回合到场。
			for batch in table_reinforcement_batches():
				if int(batch.get("turn", 1)) < first:
					continue
				due_reinforcements.append(batch)
	due_reinforcements.sort_custom(func(a, b): return int(a.get("turn", 1)) < int(b.get("turn", 1)))


# ---------------------------------------------------------------- scenario tables
var _table_cache: Array = []
var _table_cache_base := ""
var _table_cache_sid := ""
var _table_loaded := false


## 5.5–5.12 的增援写在剧本自己的 `reinforcementTable`（含 `unit_refs`）。
## 这批表是印刷表格的抽取结果，混着三种不该进地面增援的行：
## 空降到达行（落点是 DZ 格）、Off-map 行、Withdraw 行；这里按行/按算子滤掉。
func table_reinforcement_batches() -> Array:
	if profile == null:
		return []
	var sid := str(scenario.get("scenarioId", ""))
	if _table_loaded and _table_cache_base == profile.data_dir and _table_cache_sid == sid:
		return _table_cache.duplicate(true)
	_table_loaded = true
	_table_cache_base = profile.data_dir
	_table_cache_sid = sid
	_table_cache = []
	var rt = scenario.get("reinforcementTable", {})
	if not (rt is Dictionary) or not bool(rt.get("has_table", false)):
		return []
	# 有 DZ 空降的剧本，伞兵/机降算子走空降排程，不能又在增援阶段落到格心。
	# 按 airdrop.json 判断而不是看运行态：初设前 `_prepare_airdrop()` 还没跑，
	# 这里缓存下来会漏掉过滤。
	var air_active := _scenario_has_airdrop()
	# 印表顶层键名（allies/germans…）属于作品的数据形状：由 profile 给出映射，
	# 内核不再写死。没声明的作品就是“没有印表增援”。
	var table_sides: Dictionary = profile.reinforcement_table_sides()
	for key in table_sides:
		var side := str(table_sides[key])
		for row in rt.get(str(key), []):
			if not (row is Dictionary):
				continue
			var entry := str(row.get("entry_area", "")).strip_edges()
			if entry.to_lower().contains("off-map") or entry.to_lower().contains("off map"):
				continue
			if entry.to_lower().contains("withdraw"):
				continue
			var parsed := _reinforcement_entry(entry)
			for group in row.get("groups", []):
				if not (group is Dictionary):
					continue
				var label := str(group.get("formation", ""))
				var split := _split_entry_prefix(label)
				var group_entry := str(split.get("entry", ""))
				var units: Array = []
				for r in group.get("unit_refs", []):
					if not (r is Dictionary) or str(r.get("status", "")) != "ok":
						continue
					var ref := str(r.get("ref", ""))
					if ref == "" or not unit_defs.has(ref):
						continue
					# 抽取时按数字猜出来的映射（basis=numeric-expand）经常指到别的单位，
					# 只要阵营对不上就直接丢，宁可少一个也不要放错边。
					if str(unit_defs[ref].get("side", "")) != side:
						continue
					var mode := str(unit_defs[ref].get("airborne_mode", ""))
					if air_active and (mode == "parachute" or mode == "airlanding"):
						continue
					units.append({"unitId": ref, "stepLoss": false})
				if units.is_empty():
					continue
				var batch := {
					"turn": int(row.get("turn", 1)),
					"side": side,
					"formation": str(split.get("name", label)),
					"source": "table",
					"units": units,
					"areas": [],
					"hexes": [],
				}
				# 5.11 第 13 回合两个近卫旅是可选增援：印表行级 optional / vp_cost
				# 必须随每个拆分后的组批次下传，消费方统一读 optional / vpCost。
				if bool(row.get("optional", false)):
					batch["optional"] = true
				var vp_cost := int(row.get("vp_cost", row.get("vpCost", 0)))
				if vp_cost > 0:
					batch["vpCost"] = vp_cost
				var use: Dictionary = _reinforcement_entry(group_entry) if group_entry != "" else parsed
				batch["areas"] = (use.get("areas", []) as Array).duplicate()
				batch["hexes"] = (use.get("hexes", []) as Array).duplicate()
				_table_cache.append(batch)
	return _table_cache.duplicate(true)


## 本剧本在 airdrop.json 里有没有空降条目（planned/historical/choice 都算）。
func _scenario_has_airdrop() -> bool:
	if not airdrop.is_empty():
		return true
	if profile == null:
		return false
	var path := str(profile.data_dir) + "airdrop.json"
	if not FileAccess.file_exists(path):
		return false
	var data = _read_json(path)
	if not (data is Dictionary):
		return false
	var entry = (data.get("scenarios", {}) as Dictionary).get(str(scenario.get("scenarioId", "")), null)
	if not (entry is Dictionary):
		return false
	var mode := str(entry.get("mode", "none"))
	return mode == "planned" or mode == "historical" or mode == "choice"


## 印表入场写法：单字母入场区（"C or D"）；具体格（"A42.11" / "L, D10.18, or D7.18"）；
## 半径（"w/i 2 A34.07"）。解析不出来的一律留空，放置时退回按边找格。
func _reinforcement_entry(text: String) -> Dictionary:
	var out := {"areas": [], "hexes": []}
	var t := text.strip_edges()
	if t == "":
		return out
	if t.begins_with("w/i"):
		var parts := t.split(" ", false)
		var radius := 2
		if parts.size() >= 3 and str(parts[1]).is_valid_int():
			radius = int(parts[1])
		var anchor := str(parts[parts.size() - 1])
		anchor = profile.normalize_hex(anchor, hexes)
		for hx in hexes:
			if HexGridScript.distance(hx, anchor) <= radius:
				out["hexes"].append(hx)
		out["hexes"].sort()
		return out
	for raw in t.replace(" or ", ",").replace(" OR ", ",").split(",", false):
		var tok := str(raw).strip_edges().trim_suffix(".").strip_edges()
		if tok.length() == 1 and "ABCDEFGHIJKL".contains(tok):
			out["areas"].append(tok)
		elif tok.length() >= 4 and tok.contains("."):
			var hx := profile.normalize_hex(tok, hexes)
			if hx != "" and hexes.has(hx) and not (out["hexes"] as Array).has(hx):
				out["hexes"].append(hx)
	return out


## 印刷表换行时把入场区并进了编成名（"L, D10.18, or D7.18 107 Pz Bde"）。
## 拆出前面的入场串，剩下的才是编成名。
func _split_entry_prefix(label: String) -> Dictionary:
	var words := label.split(" ", false)
	var prefix: Array = []
	var consumed := 0
	for w in words:
		var tok := str(w).strip_edges().trim_suffix(",").trim_suffix(".").strip_edges()
		var is_area := tok.length() == 1 and "ABCDEFGHIJKL".contains(tok)
		var is_hex := tok.length() >= 4 and tok.contains(".") and not tok.contains("_")
		if tok != "or" and not is_area and not is_hex:
			break
		if tok != "or":
			prefix.append(tok)
		consumed += 1
	if prefix.size() < 2 or prefix.size() >= words.size():
		return {"entry": "", "name": label}
	var rest := ""
	var pos := 0
	for i in range(consumed):
		var at := label.find(str(words[i]), pos)
		if at < 0:
			return {"entry": "", "name": label}
		pos = at + str(words[i]).length()
	rest = label.substr(pos).strip_edges()
	if rest == "":
		return {"entry": "", "name": label}
	return {"entry": ",".join(prefix), "name": rest}


## Place every batch due this turn for `side`. Batches that do not fit stay in
## `pending_reinforcements` and are retried next turn.
func place_due_reinforcements(side: String) -> int:
	var placed := 0
	var new_groups := 0
	var still_due: Array = []
	var labels: Array = []
	var area_labels: Array = []
	var hex_labels: Array = []
	for batch in due_reinforcements:
		if str(batch.get("side", "")) != side or int(batch.get("turn", 1)) > turn:
			still_due.append(batch)
			continue
		if bool(batch.get("optional", false)) and int(batch.get("entered", 0)) == 0:
			_log("%s 放弃增援 %s" % [side_name(side), str(batch.get("formation", ""))])
			continue
		var first_arrival := int(batch.get("entered", 0)) == 0 \
			and not bool(batch.get("vp_counted", false))
		var r := _place_batch(batch, side)
		var placed_here := int(r.get("placed", 0))
		placed += placed_here
		if first_arrival and placed_here > 0 and not (r.get("labels", []) as Array).is_empty():
			new_groups += 1
		for f in r.get("labels", []):
			if not labels.has(str(f)):
				labels.append(str(f))
		for a in r.get("areas", []):
			if not area_labels.has(str(a)):
				area_labels.append(str(a))
		for h in r.get("hexes", []):
			if not hex_labels.has(str(h)):
				hex_labels.append(str(h))
		if not (r.get("left", []) as Array).is_empty():
			var rest: Dictionary = batch.duplicate(true)
			rest["units"] = r["left"]
			rest["entered"] = int(batch.get("entered", 0)) + placed_here
			if first_arrival and placed_here > 0:
				rest["vp_counted"] = true
			still_due.append(rest)
	due_reinforcements = still_due
	pending_reinforcements = still_due.filter(
		func(b): return str(b.get("side", "")) == side and int(b.get("turn", 1)) <= turn)
	if placed > 0:
		invalidate_zoc()
		_record_placed(side, placed, labels, area_labels, hex_labels, new_groups)
	if not pending_reinforcements.is_empty():
		_log("%s 有 %d 批增援未能入场（入场区满或不通）" % [side_name(side), pending_reinforcements.size()])
	return placed


func _record_placed(side: String, placed: int, labels: Array, areas: Array, hexes: Array,
		groups: int = -1) -> void:
	reinforcement_seq += 1
	last_reinforcement = {
		"side": side, "count": placed, "turn": turn,
		"formations": labels, "areas": areas, "hexes": hexes,
	}
	# 5.11 的「第 13 回合起每带来一组增援 forfeit 2VP」需要逐次留账，
	# last_reinforcement 只记最近一次，不能用于累计。groups 由调用方逐组判定：
	# 同一组部分落位后余部后续回合到场，不再重复计组。
	var group_count := groups if groups >= 0 else (maxi(1, labels.size()) if placed > 0 else 0)
	reinforcement_log.append({
		"side": side, "turn": turn, "count": placed,
		"groups": group_count if placed > 0 else 0,
	})


## 一批增援的放置。3.3 里「现在就入场」逐组决定也要走这里，所以单独拆出来。
func _place_batch(batch: Dictionary, side: String) -> Dictionary:
	var placed := 0
	var left: Array = []
	var landed: Array = []
	var first_hex := ""
	var area_ids: Array = batch.get("areas", []).duplicate()
	if area_ids.is_empty() and str(batch.get("entry_area", "")) != "":
		area_ids = [str(batch.get("entry_area", ""))]
	var extra_hexes: Array = batch.get("hexes", []).duplicate()
	# Occupancy changes only by our own placements during this batch. Keep the
	# snapshot local so undo, movement and subsequent batches see fresh stacks.
	var pool := _entry_pool(area_ids, extra_hexes)
	var counts := {}
	var blocked := {}
	for hx in pool:
		counts[hx] = 0
	for other in unit_state:
		var pos: String = unit_state[other]["hex"]
		if not counts.has(pos) or not is_alive(other):
			continue
		if unit_side(other) != side:
			blocked[pos] = true
		else:
			counts[pos] += _stacking_units([other]).size()
	for u in batch.get("units", []):
		var uid := str(u.get("unitId", ""))
		if uid == "" or not unit_defs.has(uid) or unit_state.has(uid):
			continue
		var hx := _entry_hex(side, uid, pool, counts, blocked)
		if hx == "":
			left.append(u)
			continue
		_place_unit(uid, hx, bool(u.get("stepLoss", false)))
		_mark_reinforcement_arrival(uid, hx)
		if counts.has(hx):
			counts[hx] += _stacking_units([uid]).size()
		landed.append(uid)
		if first_hex == "":
			first_hex = hx
		placed += 1
	var labels: Array = []
	if not landed.is_empty():
		_log("%s 增援到场：%s（%d 个单位）" % [
			side_name(side), str(batch.get("formation", "")), landed.size()])
		if str(batch.get("formation", "")) != "":
			labels.append(str(batch.get("formation", "")))
	return {
		"placed": placed, "left": left, "landed": landed, "labels": labels,
		"areas": area_ids, "hexes": [first_hex] if first_hex != "" else [],
	}


# ---------------------------------------------------------------- 3.3 entry shift
## 德军可以把一组增援的入场区按字母平移（每延迟一回合移一区，最多三区，
## 不能移进 A 区）。决策前该组不落地：玩家选「入场」或「延迟一区」。
var reinforcement_choices: Array = []
var reinforcement_hold_pending := false


## 入场区沿地图边缘排成一圈：印图 A→L 顺时针（entry_areas.json 的 order）。
func entry_area_ring() -> Array:
	if not entry_area_order.is_empty():
		return entry_area_order.duplicate()
	var keys: Array = entry_areas.keys()
	keys.sort()
	return keys


## dir = 1 顺时针、-1 逆时针；移不了（越过禁入区）返回空串。
func shift_area(area: String, dir: int) -> String:
	var ring := entry_area_ring()
	var i := ring.find(area)
	if i < 0 or ring.size() < 2:
		return ""
	var next := str(ring[(i + dir + ring.size()) % ring.size()])
	if profile != null and (profile.reinforcement_shift_blocked() as Array).has(next):
		return ""
	var side := str((entry_areas.get(next, {}) as Dictionary).get("side", ""))
	# 3.3 只允许某一方的入场区平移，是哪一方由作品声明（INS=德军）。
	var shift_side := profile.reinforcement_shift_side() if profile != null else ""
	if side != "" and (shift_side == "" or side != shift_side):
		return ""
	# 部分地图剧本（5.12 只打 Map E）不能把增援平移到图外入场区；目标区
	# 必须在当前战场里至少有一格可入场，否则整组会永远进不了场。
	if not _area_has_playable_entry(next, side):
		return ""
	return next


## 入场区在当前剧本战场里是否还有可入场格。入口格先按剧本覆盖解析，
## 再按作品 `in_play_area` 过滤；图外图幅上的区（5.12 的 C–K）会返回 false。
func _area_has_playable_entry(letter: String, side: String) -> bool:
	var area: Dictionary = entry_areas.get(letter, {})
	if str(area.get("side", "")) != side:
		return false
	for hx in entry_area_hexes(letter):
		if not hexes.has(hx):
			continue
		if profile != null and not profile.in_play_area(hx):
			continue
		return true
	return false


## 一组增援的所有字母一起移（3.3 no cherry picking）；有一个移不了就整组不动。
func shift_areas(areas: Array, dir: int) -> Array:
	var out: Array = []
	for a in areas:
		var nx := shift_area(str(a), dir)
		if nx == "":
			return []
		if not out.has(nx):
			out.append(nx)
	return out


func _batch_shiftable(batch: Dictionary) -> bool:
	if profile == null or profile.reinforcement_shift_max() <= 0:
		return false
	if str(batch.get("side", "")) != profile.reinforcement_shift_side():
		return false
	if (batch.get("units", []) as Array).is_empty():
		return false
	if int(batch.get("turn", 1)) > turn:
		return false
	# 已经有一部分进了场，这一组就只能整组进场（3.3 no cherry picking）。
	if int(batch.get("entered", 0)) > 0:
		return false
	# 印表直接点到具体格的组没有「区」可移。
	if not (batch.get("hexes", []) as Array).is_empty():
		return false
	if (batch.get("areas", []) as Array).is_empty():
		return false
	return int(batch.get("shift", 0)) < profile.reinforcement_shift_max()


func _batch_at(index: int) -> Dictionary:
	if index < 0 or index >= due_reinforcements.size():
		return {}
	return due_reinforcements[index]


## 本组可入场的格：入场区的全部格（一区多格时都算），加印表点名格。
func reinforcement_entry_hexes(index: int) -> Array:
	var b := _batch_at(index)
	var out: Array = []
	if b.is_empty():
		return out
	for letter in b.get("areas", []):
		for hx in entry_area_hexes(str(letter)):
			if hexes.has(hx) and not out.has(hx):
				out.append(hx)
	for hx in b.get("hexes", []):
		if hexes.has(hx) and not out.has(hx):
			out.append(hx)
	return out


func can_place_reinforcement(index: int, hx: String, uid: String) -> Dictionary:
	var b := _batch_at(index)
	if b.is_empty():
		return {"ok": false, "reason": "没有待入场的组"}
	var in_group := false
	for u in b.get("units", []):
		if str(u.get("unitId", "")) == uid:
			in_group = true
			break
	if not in_group:
		return {"ok": false, "reason": "该单位不在这组"}
	if not reinforcement_entry_hexes(index).has(hx):
		return {"ok": false, "reason": "不在本组入场格"}
	if not hexes.has(hx):
		return {"ok": false, "reason": "格不在图上"}
	if not enemy_units_at(hx, str(b.get("side", ""))).is_empty():
		return {"ok": false, "reason": "格内有敌军"}
	if terrain_mp_for(uid, hx) >= INF:
		return {"ok": false, "reason": "地形不可通行"}
	return {"ok": true, "reason": ""}


## 玩家在窗口里选中单位、点地图格，就地放这几个（同一组可以分放该区多格）。
func place_reinforcement_units(index: int, hx: String, uids: Array) -> Dictionary:
	if uids.is_empty():
		return {"ok": false, "reason": "先选单位", "placed": 0}
	var b := _batch_at(index)
	if b.is_empty():
		return {"ok": false, "reason": "没有待入场的组", "placed": 0}
	for uid in uids:
		var chk := can_place_reinforcement(index, hx, str(uid))
		if not bool(chk.get("ok", false)):
			return {"ok": false, "reason": str(chk.get("reason", "")), "placed": 0}
	var side := str(b.get("side", ""))
	var first_arrival := int(b.get("entered", 0)) == 0 and not bool(b.get("vp_counted", false))
	for uid in uids:
		var step := false
		for u in b.get("units", []):
			if str(u.get("unitId", "")) == str(uid):
				step = bool(u.get("stepLoss", false))
				break
		_place_unit(str(uid), hx, step)
		_mark_reinforcement_arrival(str(uid), hx)
	var keep: Array = []
	var gone: Array = b.get("placed_defs", [])
	for u in b.get("units", []):
		if uids.has(str(u.get("unitId", ""))):
			# 留着原始条目，玩家点灰贴图回手时按原样放回待放入场表。
			gone.append(u)
			continue
		keep.append(u)
	b["units"] = keep
	b["placed_defs"] = gone
	# 窗口里已落子的算子留着置灰，玩家能看出这一组还剩谁。
	var spent: Array = b.get("placed_uids", [])
	for uid in uids:
		if not spent.has(str(uid)):
			spent.append(str(uid))
	b["placed_uids"] = spent
	b["entered"] = int(b.get("entered", 0)) + uids.size()
	if first_arrival:
		b["vp_counted"] = true
	due_reinforcements[index] = b
	invalidate_zoc()
	# 手工逐枚/多枚摆放同一组也只记一次 forfeit 组数。
	_record_placed(side, uids.size(), [str(b.get("formation", ""))],
		b.get("areas", []), [hx], 1 if first_arrival else 0)
	if keep.is_empty():
		if profile != null and profile.reinforcement_shift_max() > 0:
			# 3.3 按组决策，一组摆完就出队。
			due_reinforcements.remove_at(index)
		else:
			# 没有移区的作品逐枚摆：空组留在窗口里，算子灰着，等玩家按「确认」。
			b["done"] = true
			due_reinforcements[index] = b
		_log("%s 增援到位：%s（%d 个单位全部入场）" % [
			side_name(side), str(b.get("formation", "")), uids.size()])
	return {"ok": true, "reason": "", "placed": uids.size()}


## 点窗口里的灰贴图回手：这一枚从图上撤下来，回到待放列表，
## 还能换个格子重放。整组本来 done 的，重新变成未完成。
func unplace_reinforcement_unit(index: int, uid: String) -> Dictionary:
	if index < 0 or index >= due_reinforcements.size():
		return {"ok": false, "reason": "没有这一组"}
	var b: Dictionary = due_reinforcements[index]
	if not (b.get("placed_uids", []) as Array).has(uid):
		return {"ok": false, "reason": "这一枚还没放"}
	if not unit_state.has(uid):
		return {"ok": false, "reason": "这一枚不在图上"}
	unit_state.erase(uid)
	var spent: Array = []
	for u in b.get("placed_uids", []):
		if str(u) != uid:
			spent.append(str(u))
	b["placed_uids"] = spent
	b["entered"] = maxi(int(b.get("entered", 0)) - 1, 0)
	var defs: Array = []
	var back: Dictionary = {}
	for u in b.get("placed_defs", []):
		if back.is_empty() and str(u.get("unitId", "")) == uid:
			back = u
			continue
		defs.append(u)
	b["placed_defs"] = defs
	if not back.is_empty():
		var units: Array = b.get("units", [])
		units.append(back)
		b["units"] = units
	b["done"] = false
	due_reinforcements[index] = b
	invalidate_zoc()
	_log("%s 增援回手：%s" % [side_name(str(b.get("side", ""))), uid])
	return {"ok": true, "reason": ""}


## 选中这几枚算子后能落的格：本组入场格里，每一枚都放得下的那些
## （地形可通行、格内无敌军）。多选就是取交集，点一下整批落下。
func reinforcement_place_hexes(index: int, uids: Array) -> Array:
	var out: Array = []
	if uids.is_empty():
		return out
	for hx in reinforcement_entry_hexes(index):
		var ok := true
		for uid in uids:
			if not bool(can_place_reinforcement(index, hx, str(uid)).get("ok", false)):
				ok = false
				break
		if ok:
			out.append(hx)
	return out


## 本回合的增援要不要停下来让玩家处理：3.3 的移区，或作品要求的增援窗。
func reinforcement_needs_window() -> bool:
	if profile == null:
		return false
	return profile.reinforcement_shift_max() > 0 or profile.reinforcement_window()


## 本回合要玩家处理的增援组（含只进场了一部分的那些）。
func reinforcement_groups_for(side: String) -> Array:
	var out: Array = []
	if not reinforcement_needs_window():
		return out
	for i in range(due_reinforcements.size()):
		var b: Dictionary = due_reinforcements[i]
		if str(b.get("side", "")) != side or int(b.get("turn", 1)) > turn:
			continue
		if (b.get("units", []) as Array).is_empty() and not bool(b.get("done", false)):
			continue
		var shiftable := _batch_shiftable(b)
		var areas: Array = b.get("areas", [])
		var dir := str(b.get("dir", ""))
		var cw: Array = []
		var ccw: Array = []
		if shiftable:
			cw = shift_areas(areas, 1) if dir == "" or dir == "cw" else []
			ccw = shift_areas(areas, -1) if dir == "" or dir == "ccw" else []
		out.append({
			"index": i,
			"formation": str(b.get("formation", "")),
			"count": (b.get("units", []) as Array).size(),
			"areas": areas.duplicate(),
			"shift": int(b.get("shift", 0)),
			"entered": int(b.get("entered", 0)),
			"optional": bool(b.get("optional", false)),
			"vpCost": int(b.get("vpCost", 0)),
			"shiftable": shiftable,
			"cw": cw, "ccw": ccw,
		})
	return out


## 本回合需要玩家决定的组（只列至少一个方向移得动的）。
func reinforcement_choices_for(side: String) -> Array:
	var out: Array = []
	for g in reinforcement_groups_for(side):
		if not bool(g.get("shiftable", false)):
			continue
		if (g.get("cw", []) as Array).is_empty() and (g.get("ccw", []) as Array).is_empty():
			continue
		out.append(g)
	return out


## "enter" 现在进场；"cw"/"ccw" 延迟一回合、平移一区。
func resolve_reinforcement(index: int, action: String) -> bool:
	if index < 0 or index >= due_reinforcements.size():
		return false
	var b: Dictionary = due_reinforcements[index]
	if action == "decline":
		if not bool(b.get("optional", false)) or int(b.get("entered", 0)) != 0 \
				or int(b.get("turn", 1)) != turn or str(b.get("side", "")) != active_side:
			return false
		push_undo("放弃增援")
		due_reinforcements.remove_at(index)
		_log("%s 放弃增援 %s" % [side_name(active_side), str(b.get("formation", ""))])
		return true
	if action != "enter" and not _batch_shiftable(b):
		return false
	if action == "cw" or action == "ccw":
		# 移过之后只能沿同方向再移，禁止回头。
		var prev := str(b.get("dir", ""))
		if prev != "" and prev != action:
			return false
		var shifted := shift_areas(b.get("areas", []), 1 if action == "cw" else -1)
		if shifted.is_empty():
			return false
		b["areas"] = shifted
		b["hexes"] = []
		b["shift"] = int(b.get("shift", 0)) + 1
		b["dir"] = action
		b["turn"] = turn + 1
		b["held"] = true
		due_reinforcements[index] = b
		_log("%s 增援 %s 延迟一区 → %s 区，第 %d 回合入场" % [
			side_name(str(b.get("side", ""))), str(b.get("formation", "")),
			"/".join(shifted), turn + 1])
		return true
	var first_arrival := int(b.get("entered", 0)) == 0 and not bool(b.get("vp_counted", false))
	if bool(b.get("optional", false)):
		if int(b.get("turn", 1)) != turn or str(b.get("side", "")) != active_side:
			return false
		push_undo("接受增援")
	var r := _place_batch(b, str(b.get("side", "")))
	var left: Array = r.get("left", [])
	var placed_here := int(r.get("placed", 0))
	if left.is_empty():
		due_reinforcements.remove_at(index)
	else:
		b["units"] = left
		b["entered"] = int(b.get("entered", 0)) + placed_here
		if first_arrival and placed_here > 0:
			b["vp_counted"] = true
		due_reinforcements[index] = b
	if placed_here > 0:
		invalidate_zoc()
		# 一组只计一次 forfeit：部分落位后余部后续回合到场，不再重复记组。
		var new_groups := 1 if first_arrival and not (r.get("labels", []) as Array).is_empty() else 0
		_record_placed(str(b.get("side", "")), placed_here,
			r.get("labels", []), r.get("areas", []), r.get("hexes", []), new_groups)
	return true


## 决策收尾（没决定的当场入场），再照常跳到下一阶段。
func finish_reinforcement_decisions() -> int:
	reinforcement_hold_pending = false
	reinforcement_choices.clear()
	var n := place_due_reinforcements(active_side)
	_auto_skip_reinforcement()
	return n


## 地图外待入的组：3.3 要求沿外边摆出来，让对面看到潜在入场点。
func held_reinforcement_marks() -> Array:
	var out: Array = []
	for b in due_reinforcements:
		if not bool(b.get("held", false)):
			continue
		var areas: Array = b.get("areas", [])
		var area_id := str(areas[0]) if not areas.is_empty() else ""
		var ah: Array = entry_area_hexes(area_id)
		out.append({
			"hex": str(ah[0]) if not ah.is_empty() else "",
			"area": "/".join(areas),
			"label": str(b.get("formation", "")),
			"count": (b.get("units", []) as Array).size(),
			"shift": int(b.get("shift", 0)),
		})
	return out


func _open_reinforcement() -> void:
	reinforcement_choices.clear()
	reinforcement_hold_pending = false
	if reinforcement_needs_window():
		# 3.3 只停「还有可移区的组」；没有移区规则的作品，只要本回合有批次就停。
		var stop := false
		if profile.reinforcement_shift_max() > 0:
			# 3.3 的窗口不只服务移区：没有可移方向时（5.12 邻区都在图外）
			# 仍要让玩家逐个选格入场，不能直接按印刷顺序塞进第一格。
			# 另一方照旧自动入场，但带未决定可选增援的回合（5.11 盟军第 13 回合）
			# 必须停下询问，否则会被 place_due_reinforcements 当作放弃跳过。
			stop = active_side == profile.reinforcement_shift_side() \
				and not reinforcement_groups_for(active_side).is_empty()
			if not stop and _has_optional_reinforcement(active_side):
				stop = true
		else:
			stop = not reinforcement_groups_for(active_side).is_empty()
		if stop:
			reinforcement_choices = reinforcement_groups_for(active_side)
			reinforcement_hold_pending = true
			_log("%s 增援 %d 组待入场" % [
				side_name(active_side), reinforcement_choices.size()])
			return
	place_due_reinforcements(active_side)


func _has_optional_reinforcement(side: String) -> bool:
	for b in due_reinforcements:
		if not (b is Dictionary):
			continue
		if str(b.get("side", "")) == side and int(b.get("turn", 1)) <= turn \
				and bool(b.get("optional", false)) and int(b.get("entered", 0)) == 0 \
				and not (b.get("units", []) as Array).is_empty():
			return true
	return false


func _entry_pool(areas: Array, extra_hexes: Array) -> Array:
	var pool: Array = []
	for letter in areas:
		for hx in entry_area_hexes(str(letter)):
			if hexes.has(hx) and not pool.has(hx):
				pool.append(hx)
	for hx in extra_hexes:
		if hexes.has(hx) and not pool.has(hx):
			pool.append(hx)
	return pool


func _entry_hex(side: String, uid: String, candidates: Array, counts: Dictionary, blocked: Dictionary) -> String:
	# Always start from printed order so ties resolve as before.
	var pool := candidates.duplicate()
	pool.sort_custom(func(a, b): return counts[a] < counts[b])
	for hx in pool:
		if blocked.has(hx):
			continue
		if counts[hx] >= _stack_limit_at(hx, side):
			continue
		if terrain_mp_for(uid, hx) >= INF:
			continue
		return hx
	# 5.0a 增援放置时可以超堆叠（该阶段内必须拆开）：入场区满了也照样进。
	for hx in pool:
		if blocked.has(hx):
			continue
		if terrain_mp_for(uid, hx) >= INF:
			continue
		return hx
	# The printed area is blocked; spill to the nearest hex of the same map edge.
	# Pass the original entry hexes so 5.0c measures from the printed entry area,
	# not from some other entry area of the same side.
	return _find_entry_hex(side, uid, [], pool)


func _place_unit(uid: String, hx: String, step_loss: bool) -> void:
	unit_state[uid] = {
		"hex": hx, "step_loss": step_loss, "dg": false, "oos": false,
		"mp_spent": 0.0, "moved": false, "attacked": false,
		"defended": false, "defend_exempt": false, "air_dropped_turn": -1,
		"entry_turn": -1, "reinf_turn": -1, "reinf_hex": "",
		"no_move_turn": -1,
		"barraged_turn": -1, "start_in_ezoc": false, "eliminated": false,
	}
	set_control(hx, unit_side(uid))
	for i in range(eliminated.size() - 1, -1, -1):
		if str(eliminated[i].get("id", "")) == uid:
			eliminated.remove_at(i)


func _begin_turn() -> void:
	_log("========== 第 %d 回合开始 · %s先手 · 天气 %s ==========" % [
		turn, side_name(active_side), weather_name()])
	phase = first_phase(active_side)
	if barrage == null:
		barrage = BarrageSystemScript.new()
		barrage.reset_scenario(self)
	barrage.begin_turn(self)
	overrun_targets.clear()
	overrun_stacks.clear()
	overrun_units.clear()
	defended_hexes.clear()
	ferry_crossings.clear()  # 1.14: 渡口每回合重新计 4 个
	_zoc_cache.clear()
	_supply_cache.clear()
	for uid in unit_state:
		if is_exited(uid):
			continue  # 出图状态冻结：移动记录与 DG 不再随回合清
		unit_state[uid]["barraged_turn"] = -1
		unit_state[uid]["mp_spent"] = 0.0
		unit_state[uid]["moved"] = false
		unit_state[uid]["attacked"] = false
	if profile != null:
		profile.on_turn_begin(self)
	if offmap != null:
		offmap.begin_turn(self)
	begin_phase()
	_auto_skip_reinforcement()


func begin_phase() -> void:
	_zoc_cache.clear()
	_supply_cache.clear()
	_prune_deferred_overstack()
	state_revision += 1
	if phase == Phase.REINFORCEMENT:
		_roll_air_strikes(active_side)
		_open_reinforcement()
	elif phase == Phase.ROAD_MARCH:
		# 1.12: one road march per unit this phase; the normal move still follows.
		for uid in unit_state:
			if unit_def(uid)["side"] == active_side and not is_exited(uid):
				unit_state[uid]["road_marched"] = false
	elif phase == Phase.MOVEMENT or phase == Phase.EXPLOITATION:
		overrun_targets.clear()
		overrun_stacks.clear()
		overrun_units.clear()
		# 7.2d 的“本阶段已被攻击/已防御”只在战斗阶段内有效；进入移动或
		# 进击阶段后，新的突袭不能沿用上一阶段留下的 defended 标记。
		defended_hexes.clear()
		for uid in unit_state:
			if is_exited(uid):
				continue
			unit_state[uid]["defended"] = false
			unit_state[uid]["defend_exempt"] = false
		for uid in unit_state:
			if unit_def(uid)["side"] != active_side or is_exited(uid):
				continue
			var st = unit_state[uid]
			st["mp_spent"] = 0.0
			st["moved"] = false
			st["attacked"] = false
			st["start_in_ezoc"] = is_enemy_zoc(st["hex"], active_side)
		if phase == Phase.MOVEMENT:
			# 1.0：没有独立增援阶段的作品，增援在移动阶段开头放到入场区。
			if not phase_sequence(active_side).has(Phase.REINFORCEMENT):
				_roll_air_strikes(active_side)
				_open_reinforcement()
			_bridge_scan_movement_start()
	elif phase == Phase.COMBAT:
		# Overruns earlier in the turn do not use up a unit's Combat Phase attack.
		# SCS 7.2d: one attack per unit and one defence per hex per combat phase.
		for uid in unit_state:
			if is_exited(uid):
				continue
			unit_state[uid]["attacked"] = false
			unit_state[uid]["defended"] = false
			unit_state[uid]["defend_exempt"] = false
		defended_hexes.clear()
	elif phase == Phase.BARRAGE or phase == Phase.PRE_BARRAGE:
		if barrage != null:
			barrage.begin_phase(self)
	elif phase == Phase.AIR_DROP:
		_begin_air_drop()
	elif phase == Phase.SUPPLY:
		compute_supply(active_side)
	elif phase == Phase.DG_REMOVAL or phase == Phase.CLEANUP:
		cleanup(active_side)
	# 作品层的「阶段开始」钩子：INS 1.8 的 XXX 军会师判定要在移动到开始那一刻取快照。
	if profile != null and profile.has_method("on_phase_begin"):
		profile.on_phase_begin(self, active_side, phase_key())
	_log("— %s：%s 阶段" % [side_name(active_side), phase_name()])
	# 空投阶段没活干就跳过：没有空降规则的剧本（5.5–5.8），以及免点数剧本里
	# 本回合没有批次到场的情况，不逼玩家为一个空阶段点结束。
	if phase == Phase.AIR_DROP and not airdrop_has_work() and not _air_phase_skip:
		_air_phase_skip = true
		var seq := phase_sequence(active_side)
		var idx := seq.find(phase)
		if idx >= 0 and idx < seq.size() - 1:
			phase = seq[idx + 1]
			begin_phase()
		_air_phase_skip = false


func end_phase() -> void:
	if game_over or not _retreat_resolution.is_empty() or not bridge_pending().is_empty():
		return
	if profile != null and profile.has_method("phase_end_block"):
		notice = profile.phase_end_block(self)
		if notice != "":
			return
	if phase == Phase.AIR_DROP and airdrop_mod != null and airdrop_mod.has_method("end_phase_block"):
		notice = airdrop_mod.end_phase_block()
		if notice != "":
			return
	# 滑翔机修正本就是「if desired」：还想不通就直接按散落格落，别卡住阶段。
	# 先记撤回点再结算，撤回能退回「待选落点」这一步。
	push_undo("结束阶段")
	if reinforcement_hold_pending:
		# 玩家直接点结束：按「全部入场」收尾。增援阶段会自己跳走；
		# 若 1.0 把增援放在移动阶段开头，收完就继续走正常结束流程。
		finish_reinforcement_decisions()
		if phase == Phase.REINFORCEMENT:
			return
	if not air_glider_pending.is_empty():
		airdrop_confirm_adjust(str(air_glider_pending.get("hex", "")))
	# 2.1h 的 Pilot 放够就停，没放完的按同一口径自动就位（放不下的算消灭），不卡阶段。
	if not air_pilot_pending.is_empty() and airdrop_mod != null \
			and airdrop_mod.has_method("airdrop_pilot_auto"):
		airdrop_mod.airdrop_pilot_auto()
	# SCS 4.0a: stacking is checked at phase end, not only at cleanup/turn end.
	var check_phases: Array = profile.overstack_check_phases(active_side) if profile != null else []
	if check_phases.is_empty() or check_phases.has(phase_key()):
		apply_overstack(active_side, "phase")
	# SCS 4.0a：消灭哪些单位由拥有者选。待选未清就停在这一阶段，不替玩家决定。
	if has_overstack_pending(active_side):
		_log("超堆叠待拥有者选择，阶段暂停")
		return
	_expire_air_if_closed()
	var seq := phase_sequence(active_side)
	var idx := seq.find(phase)
	if idx < 0 or idx >= seq.size() - 1:
		_end_player_turn()
	else:
		phase = seq[idx + 1]
		begin_phase()


func _expire_air_if_closed() -> void:
	if profile == null or barrage == null:
		return
	var side := str(active_side)
	var phase_id := phase_key()
	var seq := phase_sequence(side)
	var interrupt := str(profile.air_strike_interrupt_side())
	# 本方的空袭：在自己的最后一个可空袭阶段结束时作废。若本方能插入
	# 对手回合（ROS 1.6b 德军），则保留到对手那一段打完再作废。
	if profile.air_strike_phases(side).has(phase_id) and _air_phase_closes(side, seq):
		if interrupt == "" or interrupt != side:
			barrage.expire_air(self, side)
	# 插入方（德军）的空袭窗口跨到对手回合：只在该对手阶段序列里再没有
	# 德军可空袭的阶段时作废。
	if interrupt != "" and interrupt != side \
			and profile.air_strike_phases(interrupt).has(phase_id) \
			and _air_phase_closes(interrupt, seq):
		barrage.expire_air(self, interrupt)


## 当前阶段之后，该方在本阶段序列里还有没有可空袭阶段。
func _air_phase_closes(air_side: String, seq: Array) -> bool:
	var idx := seq.find(phase)
	if idx < 0:
		return false
	for i in range(idx + 1, seq.size()):
		var later_id := str(PHASE_TO_ID.get(int(seq[i]), ""))
		if profile.air_strike_phases(air_side).has(later_id):
			return false
	return true


func _end_player_turn() -> void:
	# 换手不封存：对面还没掷骰之前，上一阶段仍然可以收回来（见 _undo()）。
	# 4.0a 只在阶段末查堆叠；只有作品专规明确要求回合末检查时才在这里补一次
	# （ROS 1.2a）。FJ/AFB/INS 若在这里也查，会把刚按撤退规则 DG、还没等到
	# 下一个移动阶段拆分的堆直接消灭或重复 DG。
	if profile != null and profile.overstack_check_turn_end():
		# ROS 1.2a 是“玩家回合结束时”检查全图超堆叠，包含对方退进本方的堆。
		for sid in profile.side_ids():
			apply_overstack(str(sid), "end")
	if has_overstack_pending(active_side):
		_log("超堆叠待拥有者选择，玩家回合不结束")
		return
	if profile != null:
		profile.on_player_turn_end(self, active_side)
		if game_over:
			_log("游戏结束。%s" % vp_summary())
			return
	if active_side == first_side:
		active_side = other_side(active_side)
		phase = first_phase(active_side)
		begin_phase()
		_auto_skip_reinforcement()
	else:
		turn += 1
		if turn > int(scenario.get("lastTurn", 14)):
			game_over = true
			_log("游戏结束。%s" % vp_summary())
			return
		# 换回合：先掷天气与先手（1.8 / 1.1），先手结果决定谁先动。
		_roll_weather()
		_roll_initiative()
		active_side = first_side
		_begin_turn()


func phase_sequence(side: String) -> Array:
	var seq: Array = []
	var order: Array = profile.phase_order(side) if profile != null else []
	for id in order:
		if profile.has_method("phase_enabled") and not profile.phase_enabled(self, side, str(id)):
			continue
		var p: int = int(PHASE_BY_ID.get(str(id), -1))
		if p >= 0:
			seq.append(p)
	if seq.is_empty() and series != null:
		for id in series.standard_phases():
			var p: int = int(PHASE_BY_ID.get(str(id), -1))
			if p >= 0:
				seq.append(p)
	if seq.is_empty():
		# Last-resort SCS 1.0 baseline: 原文只有 移动/战斗/进击/补给 四段。
		seq = [Phase.MOVEMENT, Phase.COMBAT, Phase.EXPLOITATION, Phase.SUPPLY]
	if profile != null and not profile.exploitation_allowed(weather):
		seq.erase(Phase.EXPLOITATION)
	return seq


## 1.0：每方玩家回合从它自己流程的第一段开始。有增援阶段的作品从增援起，
## 只有通规四段的作品从移动起——这里不写死 REINFORCEMENT。
func first_phase(side: String) -> int:
	var seq := phase_sequence(side)
	return int(seq[0]) if not seq.is_empty() else Phase.REINFORCEMENT


func phase_key() -> String:
	return str(PHASE_TO_ID.get(phase, ""))


func phase_name() -> String:
	var id := phase_key()
	return profile.phase_label(id) if profile != null else id


func side_name(side: String) -> String:
	return profile.side_name(side) if profile != null else side


func other_side(side: String) -> String:
	return profile.opponent(side) if profile != null else ""


func weather_name() -> String:
	match weather:
		"clear": return "晴"
		"mud": return "泥泞"
		"freeze": return "严寒"
		_: return weather


func unit_def(uid: String) -> Dictionary:
	return unit_defs.get(uid, {})


func unit_name(uid: String) -> String:
	var d := unit_def(uid)
	return str(d.get("name", uid))


func unit_side(uid: String) -> String:
	return str(unit_state.get(uid, {}).get("controller", unit_def(uid).get("side", "")))


func unit_class(uid: String) -> String:
	return str(unit_def(uid).get("class", ""))


func is_artillery(uid: String) -> bool:
	return bool(unit_def(uid).get("artillery", false)) or unit_class(uid) == "artillery"


## 能否作为炮兵单位执行弹幕：除了正规炮兵，还包括印有弹幕值且标记
## abilities.barrage 的支援火器（例如 FJ 的机降/伞降重武器、迫击炮）。
## 这些单位不算 is_artillery，不能套用“炮兵不能突袭/不能普通战斗”的限制。
func can_barrage(uid: String) -> bool:
	if is_artillery(uid):
		return true
	var d := unit_def(uid)
	return bool(d.get("abilities", {}).get("barrage", false)) and effective_barrage(uid) > 0


func is_armor(uid: String) -> bool:
	return unit_class(uid) in ["armor", "recon"]


func is_motorized(uid: String) -> bool:
	return bool(unit_def(uid).get("motorized", false))


func is_recon(uid: String) -> bool:
	return bool(unit_def(uid).get("recon", false))


## 减损后的印值：算子背面就是这一步之后的那一面，攻/防/炮击/射程/移动都看背面
## （不是只换贴图）。没掉步、或该单位没有真背面（一血单位）时用正面。
func is_step_lost(uid: String) -> bool:
	return bool(unit_state.get(uid, {}).get("step_loss", false))


func printed_attack(uid: String) -> int:
	var d := unit_def(uid)
	var back = d.get("back_attack", null)
	if is_step_lost(uid) and back != null:
		return int(back)
	return int(d.get("attack", 0))


func printed_defense(uid: String) -> int:
	var d := unit_def(uid)
	var back = d.get("back_defense", null)
	if is_step_lost(uid) and back != null:
		return int(back)
	return int(d.get("defense", 0))


func printed_movement(uid: String) -> int:
	var d := unit_def(uid)
	var back = d.get("back_movement", null)
	if is_step_lost(uid) and back != null:
		return int(back)
	return int(d.get("movement", 0))


func printed_range(uid: String) -> int:
	var d := unit_def(uid)
	var back = d.get("back_range", null)
	if is_step_lost(uid) and back != null:
		return int(back)
	return int(d.get("range", 0))


func base_barrage(uid: String) -> int:
	var d := unit_def(uid)
	var back = d.get("back_barrage", null)
	if is_step_lost(uid) and back != null:
		return int(back)
	var b = d.get("barrage", 0)
	return int(b) if b != null else 0


func unit_steps(uid: String) -> int:
	var d := unit_def(uid)
	if d.is_empty():
		return 1
	# The source database is authoritative: a printed back means two steps.
	# Fall back to the actual back image if a derived file omitted the field.
	var declared := int(d.get("steps", 0))
	if declared >= 1:
		return clampi(declared, 1, 2)
	var back := str(d.get("back_image", ""))
	if back != "" and FileAccess.file_exists("res://assets/counters/" + back):
		return 2
	return 1


func has_back_image(uid: String) -> bool:
	var back := str(unit_def(uid).get("back_image", ""))
	return back != "" and FileAccess.file_exists("res://assets/counters/" + back)


func is_alive(uid: String) -> bool:
	return unit_state.has(uid) and not bool(unit_state[uid].get("eliminated", false))


## 已出图（5.10–5.12）：算子离场，但不算被消灭。出图记录只用于判胜，
## 状态在出图那一刻冻结——不再补给检查、不再清 DG、不再重置移动记录。
func is_exited(uid: String) -> bool:
	return unit_state.has(uid) and bool(unit_state[uid].get("exited", false))


## 仍在图上、可供本轮规则处理；未入场的增援和已出图单位都不算。
func is_on_map(uid: String) -> bool:
	return is_alive(uid) and not is_exited(uid) \
		and str(unit_state[uid].get("hex", "")) != ""


func hex_units(hx: String) -> Array:
	var out: Array = []
	if hx == "":
		return out
	for uid in unit_state:
		if is_alive(uid) and str(unit_state[uid]["hex"]) == hx:
			out.append(uid)
	return out


func hex_units_side(hx: String, side: String) -> Array:
	var out: Array = []
	for uid in hex_units(hx):
		if unit_side(uid) == side:
			out.append(uid)
	return out


func enemy_units_at(hx: String, side: String) -> Array:
	var out: Array = []
	for uid in hex_units(hx):
		if unit_side(uid) != side:
			out.append(uid)
	return out


## 敌军所在格集合（hx -> true），口径同 `enemy_units_at()`：
## 任意非本方存活单位的格，只收图上的格。炮击/空袭候选用它先收敛，
## 免得对 1 万多格逐格重扫全部单位（INS 全图 11006 格时约 1.1 s/次）。
func enemy_hex_set(side: String) -> Dictionary:
	var out := {}
	for uid in unit_state:
		if bool(unit_state[uid].get("eliminated", false)):
			continue
		if unit_side(str(uid)) == side:
			continue
		var hx := str(unit_state[uid].get("hex", ""))
		if hx == "" or not hexes.has(hx):
			continue
		out[hx] = true
	return out


## 通规第 2 页、4.0c。与地图共用堆顶次序。隐藏单位不进入战前估算。
func stack_top(ids: Array, badges = null) -> String:
	if ids.is_empty():
		return ""
	if ids.size() == 1:
		return str(ids[0])
	if badges == null:
		badges = profile.carried_badges(self) if profile != null and profile.has_method("carried_badges") else {}
	var ordered := ids.duplicate()
	ordered.sort_custom(func(a,b):
		var ha: bool = badges.has(a)
		var hb: bool = badges.has(b)
		return ha if ha != hb else printed_attack(a) > printed_attack(b))
	return str(ordered[0])


## 每格仅提供一枚可辨认的敌军。枚数与地图角标口径一致。
func observed_enemies(side: String) -> Dictionary:
	var groups := {}
	for u in unit_state:
		if is_on_map(u) and unit_side(u) != side:
			var h: String = unit_state[u].hex
			if not groups.has(h):
				groups[h] = []
			groups[h].append(u)
	var result := {}
	var badges: Dictionary = profile.carried_badges(self) if profile != null and profile.has_method("carried_badges") else {}
	for ids in groups.values():
		result[stack_top(ids,badges)] = maxi(1,_stacking_units(ids).size())
	return result


func visible_defenders(h: String, side: String) -> Array:
	var top := stack_top(enemy_units_at(h,side))
	return [] if top == "" else [top]


## 用可见单位估计其余每枚的印刷防御，按堆顶可见标记折算。
## 这只是事前判断，不向结算写入估计值，也不试掷骰子。
func estimated_defense(h: String) -> float:
	var ids := hex_units(h)
	if ids.size() <= 1:
		return defense_strength(h)
	var top := stack_top(ids)
	var hidden := maxi(0,_stacking_units(ids).size()-1)
	var base := float(printed_defense(top))
	var known := effective_defense(top)
	var assumed := clampf(base * 0.75, 1.0, 3.0)
	var ratio := known / base if base > 0.0 else 1.0
	var total := known + hidden * ratio * assumed
	if profile != null and profile.has_method("defense_in_multiplier"):
		total *= profile.defense_in_multiplier(self,h)
	return total


func stack_count(hx: String, side: String) -> int:
	return _stacking_units(hex_units_side(hx, side)).size()


func _stacking_units(ids: Array) -> Array:
	if profile == null or not profile.has_method("counts_for_stacking"):
		return ids
	return ids.filter(func(uid): return profile.counts_for_stacking(unit_def(str(uid))))


func set_control(hx: String, side: String) -> void:
	if not hexes.has(hx):
		return
	control[hx] = side
	_entered_for(side)[hx] = true
	_supply_cache.clear()
	if profile != null and profile.has_method("on_control_changed"):
		profile.on_control_changed(self, hx, side)


func control_of(hx: String) -> String:
	return str(control.get(hx, ""))


# ---------------------------------------------------------------- effects
func is_dg(uid: String) -> bool:
	return bool(unit_state.get(uid, {}).get("dg", false))


func is_oos(uid: String) -> bool:
	return bool(unit_state.get(uid, {}).get("oos", false))


func cannot_exploit(uid: String) -> bool:
	if profile != null and profile.has_method("unit_exploitation_allowed") \
			and not profile.unit_exploitation_allowed(self, uid):
		return true
	if is_dg(uid) and not profile.dg_can_exploit():
		return true
	if is_oos(uid) and not series.oos_can_exploit():
		return true
	return false


func effective_attack(uid: String) -> float:
	var v := float(printed_attack(uid))
	if v <= 0.0:
		return 0.0
	if is_dg(uid):
		v *= profile.dg_attack_multiplier()
	if is_oos(uid):
		# 1.8 §12.2：断补效果由作品规定，值只有一份——编译后的规则集（作品层覆盖）。
		v *= series.oos_attack_multiplier()
	v *= profile.attack_multiplier(unit_def(uid), unit_side(uid), weather)
	return v


func effective_defense(uid: String) -> float:
	if profile != null and profile.has_method("unit_defends") and not profile.unit_defends(self, uid):
		return 0.0
	var v := float(printed_defense(uid))
	if is_dg(uid):
		v *= profile.dg_defense_multiplier()
	if is_oos(uid):
		v *= series.oos_defense_multiplier()
	v *= profile.defense_multiplier(unit_def(uid), unit_side(uid), weather)
	return v


func effective_ma(uid: String) -> float:
	var v := float(printed_movement(uid))
	if is_dg(uid):
		v *= profile.dg_movement_multiplier()
	if is_oos(uid):
		v *= series.oos_movement_multiplier()
		# INS 1.8a: OOS movement is half MA, rounded normally. Do this once
		# after DG/OOS multipliers so a 5-MA unit gets 3, not 2.5.
		v = roundf(v)
	if profile != null and profile.has_method("movement_allowance"):
		return profile.movement_allowance(self, uid, v)
	return v


func effective_barrage(uid: String) -> int:
	var v := base_barrage(uid)
	if v <= 0:
		return 0
	if is_dg(uid):
		# 1.4 的 ×1/2 按通规 7.4 的 half-up（3 级炮 → 2，不落到 1）。
		v = int(series.round_ratio(float(v) * profile.dg_barrage_multiplier()))
	if is_oos(uid) and not series.oos_barrage_allowed():
		return 0
	return v


## ZOC is derived from live units: lose a step below the printed-attack floor,
## take a DG/OOS marker, or leave the map and the hexes stop being controlled.
## Anything that touches a unit's hex, steps, DG or OOS must drop the cache.
func invalidate_zoc() -> void:
	_zoc_cache.clear()
	_supply_cache.clear()
	state_revision += 1


## 只用于重画：控制区可能变了，但游戏状态没变，别把依赖 revision 的缓存
## （胜利点、AI 评估）一起作废，否则每次点击都重算一遍全图。
func drop_zoc_cache() -> void:
	_zoc_cache.clear()


## 重画前复核会影响 ZOC 投射的单位状态（位置 / 掉步 / DG / OOS）。
## 正常规则路径会走 invalidate_zoc，但界面或测试也可能直接改 unit_state；
## 每次重画都无条件清空会让 INS 上万格地图点一下重建全图 ZOC，改为指纹兜底。
func sync_zoc_cache_for_repaint() -> void:
	var parts := PackedStringArray()
	for uid in unit_state:
		var st: Dictionary = unit_state[uid]
		if bool(st.get("eliminated", false)):
			continue
		parts.append("%s|%s|%d%d%d" % [str(uid), str(st.get("hex", "")),
			int(bool(st.get("step_loss", false))), int(bool(st.get("dg", false))),
			int(bool(st.get("oos", false)))])
	var sig := "|".join(parts)
	if sig != _repaint_zoc_sig:
		_repaint_zoc_sig = sig
		_zoc_cache.clear()


func has_zoc(uid: String) -> bool:
	var need := series.zoc_requires_printed_attack() if series != null else 1
	var dg_ok: bool = not is_dg(uid) or profile.dg_has_zoc()
	var oos_ok: bool = not is_oos(uid) or series.oos_has_zoc()
	# A unit with MA 0/"Na" cannot project a ZOC even if it has an attack rating.
	if bool(unit_def(uid).get("movement_na", false)):
		return false
	return printed_movement(uid) > 0 and printed_attack(uid) >= need and dg_ok and oos_ok


func zoc_hexes(side: String) -> Dictionary:
	if _zoc_cache.has(side):
		return _zoc_cache[side]
	var out := _project_zoc(side, {})
	_zoc_cache[side] = out
	return out


## 战后推进预判使用独立的占位和控制区，不移动真实单位或改写控制区缓存。
func retreat_projection(side: String, positions: Dictionary) -> Dictionary:
	var occupied := {}
	for uid in unit_state:
		if is_on_map(uid) and unit_side(uid) == side:
			occupied[positions.get(uid, unit_state[uid].hex)] = true
	return {"occupied": occupied, "zoc": _project_zoc(side, positions) if not positions.is_empty() else zoc_hexes(side)}


func _project_zoc(side: String, positions: Dictionary) -> Dictionary:
	var out := {}
	var custom_projection := profile.has_method("projects_zoc_into")
	for uid in unit_state:
		if not is_alive(uid) or unit_side(uid) != side or not has_zoc(uid):
			continue
		var from := str(positions.get(uid, unit_state[uid]["hex"]))
		# SCS 2.0b: the ZOC is only the hexes this unit could enter with regular
		# movement, so prohibited terrain and impassable hexsides do not project.
		var neighbors: Array = _nb_list[from] if _nb_list.has(from) else HexGridScript.neighbors(from)
		for nb in neighbors:
			if out.has(nb) or not hexes.has(nb):
				continue
			# 2.0b：ZOC 只看“常规移动可进入”，不能只看格内地形原值；
			# 3.2b 的道路会抵消格内地形（包括沼泽），3.2d 是唯一例外。
			if custom_projection:
				if profile.projects_zoc_into(self, uid, from, nb):
					out[nb] = true
			elif can_enter_for_zoc(uid, from, nb):
				out[nb] = true
	return out


func is_enemy_zoc(hx: String, side: String) -> bool:
	return zoc_hexes(other_side(side)).has(hx)


# ---------------------------------------------------------------- terrain / movement
func terrain_names(hx: String) -> Array:
	var h: Dictionary = hexes.get(hx, {})
	if h.is_empty():
		return []
	if h.has("terrains") and h["terrains"] is Array and not h["terrains"].is_empty():
		return h["terrains"]
	return [str(h.get("terrain", "Open"))]


func terrain_mp(hx: String) -> float:
	return terrain_mp_for("", hx)


func terrain_mp_for(uid: String, hx: String) -> float:
	if not hexes.has(hx):
		return INF
	# uid 为空（补给/ZOC 逐边判定）时只与格子和天气有关，按格缓存。
	var cache_key := ""
	if uid == "":
		cache_key = weather + "|" + hx
		if _terrain_mp_cache.has(cache_key):
			return float(_terrain_mp_cache[cache_key])
	var names := terrain_names(hx)
	if names.is_empty():
		return INF
	var worst := 0.0
	var power := is_motorized(uid) if uid != "" else false
	var udef := unit_def(uid) if uid != "" else {}
	if uid != "":
		# 2.4/G2：地形消耗也要按当前朝上那一面算——Polder 看当前面 MA，
		# 黄鸭看当前面还能不能涉水。只加运行时键，不动 `movement` 原值，
		# 免得把别作的静态读法一起改了。
		udef = udef.duplicate()
		udef["_movement_face"] = printed_movement(uid)
		udef["_dukw_face"] = is_dukw(uid)
	for name in names:
		worst = maxf(worst, profile.terrain_mp(tec, str(name), weather, power, udef))
	if cache_key != "":
		_terrain_mp_cache[cache_key] = worst
	return worst


func edge_kind(from_hx: String, to_hx: String) -> String:
	var dir := str((_dir_of.get(from_hx, {}) as Dictionary).get(to_hx, ""))
	if dir == "":
		return ""
	var sides: Dictionary = hexes.get(from_hx, {}).get("hexsides", {})
	var kind := str(sides.get(dir, ""))
	# 1.15d：浮桥铺成后按 Full Hex Bridge 用。地图只在北岸画了桥/路边，
	# 南岸那条海线没有 bridge token；这里把两端岸格与浮桥格之间的边补成桥，
	# 否则浮桥铺成了也只能从北岸进、南岸永远看着是海线。
	if pontoon_ready and pontoon_hex != "" and pontoon_banks.size() == 2:
		var is_bank_edge := (from_hx == pontoon_hex and pontoon_banks.has(to_hx)) \
			or (to_hx == pontoon_hex and pontoon_banks.has(from_hx))
		if is_bank_edge and not kind.to_lower().contains("bridge"):
			kind = "bridge" if kind == "" else kind + "+bridge"
	return kind


func edge_cost(from_hx: String, to_hx: String, udef: Dictionary = {}, uid: String = "") -> float:
	var kind := edge_kind(from_hx, to_hx)
	if not kind.to_lower().contains("bridge") \
			and str(engineer_work_for(from_hx, to_hx).get("kind", "")) == "bridge":
		kind = "bridge" if kind == "" else kind + "+bridge"
	if profile != null:
		if uid != "":
			# 2.4/G2：黄鸭按当前面生效，把面状态带给作品层，避免用整单位近似。
			var eff := udef.duplicate()
			eff["_dukw_face"] = is_dukw(uid)
			return profile.edge_cost(kind, weather, eff)
		return profile.edge_cost(kind, weather, udef)
	if kind == "":
		return 0.0
	if kind.contains("sea"):
		return INF
	if kind.contains("bridge"):
		return 0.0
	if kind.contains("major_river"):
		return INF
	if kind.contains("minor_river"):
		return 1.0
	return 0.0


## Road/track/rail movement (SCS 3.2b). The map database may add road tags on
## hexsides; until then this returns "" and movement falls back to terrain.
## A hexside carrying both a road and a railroad is still a road for movement:
## 1.3b says railroads are not roads, so the cheaper road rate must be offered.
func road_kind(from_hx: String, to_hx: String) -> String:
	var dir := str((_dir_of.get(from_hx, {}) as Dictionary).get(to_hx, ""))
	if dir == "":
		return ""
	var opp := str(HexGridScript.OPPOSITE.get(dir, ""))
	var a := str(hexes.get(from_hx, {}).get("hexsides", {}).get(dir, "")).to_lower()
	var b := str(hexes.get(to_hx, {}).get("hexsides", {}).get(opp, "")).to_lower()
	# 一格边可同时带多种线（如 "road+railroad"），按 + 拆开逐项判：只要有一项是
	# 公路就按公路价（3.2b；铁路本身不是公路，但不是"没有公路"）。
	var a_road := _has_road_token(a)
	var b_road := _has_road_token(b)
	if a_road and b_road:
		if "road_highway" in a.split("+") and "road_highway" in b.split("+"):
			return "Highway"
		return "Road"
	if a.contains("track") and b.contains("track"):
		return "Track"
	if a.contains("railroad") and b.contains("railroad"):
		return "Railroad"
	# 1.15c：工兵桥「connect the roads on both banks」，两端的路因此算连成一条路。
	var w := engineer_work_for(from_hx, to_hx)
	if not w.is_empty() and str(w.get("kind", "")) == "bridge" \
			and _hex_has_road(from_hx) and _hex_has_road(to_hx):
		return "Road"
	return ""


func _has_road_token(kind: String) -> bool:
	for token in kind.split("+"):
		var t := str(token).strip_edges()
		if t == "road" or t.begins_with("road_"):
			return true
	return false


func step_cost(uid: String, from_hx: String, to_hx: String) -> float:
	var udef := unit_def(uid)
	# 剧本 Playing Area：范围外不能进入（5.9/5.10/5.11）。出图格是例外：
	# 它按剧本声明的出图位置故意落在战场范围外。
	if profile != null and profile.has_method("in_play_area") \
			and not profile.in_play_area(to_hx) and not is_exit_hex(to_hx):
		return INF
	if profile != null and profile.has_method("movement_step_cost"):
		var custom: Variant = profile.movement_step_cost(self, uid, from_hx, to_hx)
		if custom != null:
			return float(custom)
	# A Ferry crossing costs no MP and ends movement; do not charge the far
	# bank's terrain or an EZOC on top of it. `_walk_field` stops expansion and
	# `move_unit()` spends the remaining MA.
	if edge_kind(from_hx, to_hx).to_lower().contains("ferry"):
		# 1.14：渡口只在常规移动阶段可用，进击不能渡；每条渡口每回合 4 个单位。
		if phase != Phase.MOVEMENT:
			return INF
		if ferry_used(unit_side(uid), from_hx, to_hx) >= _ferry_capacity():
			return INF
		return 0.0
	# 1.15b/c：工兵渡口（只有本方能用）与桥接单位架成的桥（双方都能走）。
	var ew := engineer_crossing_work(from_hx, to_hx)
	if not ew.is_empty():
		if str(ew.get("kind", "")) == "ferry":
			if unit_side(uid) != str(ew.get("side", "")):
				return INF
			if phase != Phase.MOVEMENT:
				return INF
			if ferry_used(unit_side(uid), from_hx, to_hx) >= _ferry_capacity():
				return INF
		return 0.0
	# 1.13：全格桥炸毁后该格退回 Enclosed；只有 DUKW 能穿（不能停，落点由
	# `_walk_field` 抹掉）。普通格边桥炸毁仍是海线，DUKW 也不能凭此通过。
	var duck_swim := false
	if bridge_blocks_move(from_hx, to_hx):
		if not (is_dukw(uid) and bridges_mod != null \
				and bridges_mod.has_method("blown_full_hex_at_edge") \
				and bridges_mod.blown_full_hex_at_edge(from_hx, to_hx)):
			return INF
		# 桥已不存在：地图边上的 bridge/road 标记不能再当桥面用，按 DUKW 渡海线计价。
		duck_swim = true
	var terrain_cost := terrain_mp_for(uid, to_hx)
	var edge := 0.0
	if duck_swim:
		if profile != null:
			var swim_def := udef.duplicate()
			swim_def["_dukw_face"] = true
			edge = profile.edge_cost("sea_line", weather, swim_def)
		else:
			edge = 3.0
	else:
		edge = edge_cost(from_hx, to_hx, udef, uid)
	# 3.2c: a hexside the road cannot offset still costs extra / stays impassable.
	if edge >= INF:
		return INF
	var best := INF
	if terrain_cost < INF:
		best = terrain_cost + edge
	var rk := "" if duck_swim else road_kind(from_hx, to_hx)
	if rk != "":
		var road := profile.road_mp(tec, rk, weather, is_motorized(uid))
		# 3.2b/3.2d: a road cancels the hex terrain cost (even terrain that is
		# otherwise impassable), but not an uncancelled river hexside.
		best = minf(best, road + edge)
	if best >= INF:
		return INF
	var cost := maxf(best, 0.0)
	if is_enemy_zoc(to_hx, unit_side(uid)) and (not profile.has_method("ignore_movement_zoc") \
			or not profile.ignore_movement_zoc(self, uid)):
		cost += series.zoc_mp_cost()
	# Do not floor every hex at 1 MP: a primary/secondary road costs 1/2 MP,
	# so two road hexes can be entered with one MP. SCS 3.1e's "always one hex"
	# is handled by the first-step clamp in `_walk_field`, not by this floor.
	return cost


## 2.0b 的“常规移动可进入”判定，不带 MP 预算、EZOC 加价或渡口配额。
## 攻击和 ZOC 只关心“能不能进”，所以不能直接拿 terrain_mp_for() 判死：
## 3.2b 的道路可以抵消格内地形（包括沼泽），3.2d 是不能被抵消的例外。
## respect_play_area=false 只给补给迹线用：剧本范围限定的是“单位能到哪”，
## 补给可以借范围外的地图（并场渡口在界外时仍能接上），见 1.8a/12.1。
func can_enter_for_zoc(uid: String, from_hx: String, to_hx: String, side_override: String = "", respect_play_area: bool = true) -> bool:
	if not hexes.has(to_hx):
		return false
	if respect_play_area and profile != null and profile.has_method("in_play_area") \
			and not profile.in_play_area(to_hx) and not is_exit_hex(to_hx):
		return false
	var ew := engineer_crossing_work(from_hx, to_hx)
	var use_side := side_override
	if use_side == "" and not ew.is_empty():
		use_side = unit_side(uid)
	# 1.15b：工兵渡口只给本方用。必须先于 connection_override 判，
	# 否则作品层会把任何一方的补给迹线都放过渡口。
	if not ew.is_empty() and str(ew.get("kind", "")) == "ferry" \
			and use_side != str(ew.get("side", "")):
		return false
	if profile != null and profile.has_method("connection_override"):
		var custom: Variant = profile.connection_override(self, uid, from_hx, to_hx)
		if custom != null:
			return bool(custom)
	var kind := edge_kind(from_hx, to_hx).to_lower()
	if kind.contains("ferry"):
		return true
	if not ew.is_empty():
		return true
	if bridge_blocks_move(from_hx, to_hx):
		return false
	var edge := edge_cost(from_hx, to_hx, unit_def(uid), uid)
	if edge >= INF:
		return false
	if terrain_mp_for(uid, to_hx) < INF:
		return true
	var rk := road_kind(from_hx, to_hx)
	if rk != "":
		var road := 0.25
		if profile != null:
			road = profile.road_mp(tec, rk, weather, is_motorized(uid))
		return road < INF
	return false


func reachable(uid: String) -> Dictionary:
	var field := _walk_field(uid)
	return field.get("dist", {})


## 逐格行进用：从单位当前位置到 to_hx 的最省路径（含起点）；走不到返回空。
## field 可以传上一帧算好的 `walk_field()`，省掉重复的 Dijkstra。
func move_path(uid: String, to_hx: String, field: Dictionary = {}) -> Array:
	var f: Dictionary = field if not field.is_empty() else _walk_field(uid)
	return path_from(f, to_hx)


## 公开的走法场：一次 Dijkstra 同时给出 dist 与 prev，移动范围和动画路径共用。
func walk_field(uid: String, moving_count: int = 1) -> Dictionary:
	return _walk_field(uid, moving_count)


## 从已算好的场里回溯出到 to_hx 的路径（含起点）；走不到返回空。
func path_from(field: Dictionary, to_hx: String) -> Array:
	var dist: Dictionary = field.get("dist", {})
	var prev: Dictionary = field.get("prev", {})
	if dist.is_empty():
		return []
	if not dist.has(to_hx):
		return []
	var start := str(field.get("start", ""))
	if start == "" or start == to_hx:
		return []
	var path: Array = [to_hx]
	var cur := to_hx
	var guard := 0
	while cur != start and guard < 600:
		guard += 1
		cur = str(prev.get(cur, ""))
		if cur == "":
			return []
		path.push_front(cur)
	return path


## Dijkstra over the walkable hexes, shared by `reachable()` and `move_path()` so
## the animation path is always the same route the move itself is allowed to take.
func _walk_field(uid: String, moving_count: int = 1) -> Dictionary:
	var st = unit_state.get(uid, {})
	if movement_block_reason(uid) != "":
		return {}
	var ma := effective_ma(uid)
	# INS 1.12b: a road march has no range limit, but each unit may do it once
	# per phase and it does not spend MA (the normal move still comes later).
	var road_march := phase == Phase.ROAD_MARCH
	var remaining := INF if road_march else ma - float(st.get("mp_spent", 0.0))
	if remaining <= 0.0:
		return {}
	var start := str(st["hex"])
	var side := unit_side(uid)
	var bridge_stops := _bridge_stops_for(side)
	var friendly_count := {}
	var enemy_here := {}
	for other in unit_state:
		if not is_alive(other):
			continue
		var oh := str(unit_state[other].get("hex", ""))
		if oh == "":
			continue
		if unit_side(other) == side:
			friendly_count[oh] = int(friendly_count.get(oh, 0)) + 1
		elif unit_blocks_movement(other) and (not profile.has_method("movement_ignores_enemy") \
				or not profile.movement_ignores_enemy(self, uid, other)):
			enemy_here[oh] = true
	if road_march:
		# 1.12a: 起点有路、非 DG/断补、MA 不是 Na、不叠堆（入场区首回合例外）、
		# 距敌 4 格以上（3 格内含 3 格都不行）。
		if not _hex_has_road(start):
			return {}
		if not road_march_blockers(uid).is_empty():
			return {}
		if int(friendly_count.get(start, 0)) > 1 \
				and not _entry_area_road_march_exception(side, start, st):
			return {}
	# 1.12b(d) 的“空投当回合最多走几格”是作品值；999 = 本作不限。
	var rm_max := 999
	if road_march and int(st.get("air_dropped_turn", -1)) == turn and profile != null:
		var rm_cap := profile.road_march_air_dropped_max_hexes()
		if rm_cap > 0:
			rm_max = rm_cap
	var move_max := -1
	if profile != null and profile.has_method("movement_hex_limit"):
		move_max = int(profile.movement_hex_limit(self, uid))
	var dist := {start: 0.0}
	var hops := {start: 0}
	var prev := {}
	# 堆叠移动时每个邻格都要问一次作品的 movement_stack_limit；同一格在一次
	# Dijkstra 里答案不会变，缓存下来，避免整堆选格时逐边重算作品规则。
	var movement_limits := {}
	var open: Array = [[0.0, start]]
	while not open.is_empty():
		var cur := _heap_pop(open)
		var cur_cost: float = cur[0]
		var cur_hex: String = cur[1]
		if cur_cost > dist.get(cur_hex, INF):
			continue
		if move_max >= 0 and int(hops.get(cur_hex, 0)) >= move_max:
			continue
		var neighbors: Array = _nb_list.get(cur_hex, [])
		if profile != null and profile.has_method("extra_movement_links"):
			var links: Array = profile.extra_movement_links(self, uid, cur_hex)
			if not links.is_empty():
				neighbors = neighbors.duplicate()
				for destination in links:
					if not neighbors.has(destination):
						neighbors.append(destination)
		# 1.15b：跨整格的工兵渡口，两岸直连（不经过中间水格）。
		var ferry_links := engineer_ferry_links(cur_hex)
		if not ferry_links.is_empty():
			neighbors = neighbors.duplicate()
			for destination in ferry_links:
				if not neighbors.has(destination):
					neighbors.append(destination)
		for nb in neighbors:
			if not hexes.has(nb):
				continue
			if not bool(hexes[nb].get("on_map", true)):
				continue
			if enemy_here.has(nb):
				continue
			# All step costs are non-negative, even free crossings. A route
			# that already costs this much cannot improve the recorded path.
			if float(dist.get(nb, INF)) <= cur_cost:
				continue
			var resulting_stack := int(friendly_count.get(nb, 0)) + moving_count
			if resulting_stack > 1:
				var limit: int
				if movement_limits.has(nb):
					limit = int(movement_limits[nb])
				else:
					limit = profile.movement_stack_limit(self, nb) if profile != null else -1
					movement_limits[nb] = limit
				if limit >= 0 and resulting_stack > limit:
					continue
			# 1.13：Enclosed 格只有 DUKW 能进水，且不得停在里面（下面把终点抹掉）。
			if is_enclosed_hex(nb) and not is_dukw(uid):
				continue
			if road_march:
				# 1.12b: only along a continuous road or track (railroad is not),
				# 1.12c: never into a hex adjacent to the enemy (ZOC or not), and
				# never across a Prepared Bridge.
				var rk_rm := road_kind(cur_hex, nb)
				if rk_rm != "Road" and rk_rm != "Track":
					continue
				if prepared_bridge_at_edge(cur_hex, nb):
					continue
				# 1.12b(b)：走进桥头格、而路要在这里跨过海线时必须停，不能同阶段直接过桥。
				# 从桥头格出发则允许上桥；跨到对岸桥头格后再停（见下面的压栈条件）。
				# 只是邻接一条桥边、但沿另一条不跨海线的路继续走的岔口（如 E_Top.37.25 的
				# 西南—东北沿河路）不受影响。
				if cur_hex != start and _road_sea_bridge_edge(cur_hex, nb):
					continue
				if _enemy_adjacent(nb, side):
					continue
				# 1.12b(c)：路上被友军占着就走不过去，只能在它前面停。
				if int(friendly_count.get(nb, 0)) > 0:
					continue
				if int(hops.get(cur_hex, 0)) + 1 > rm_max:
					continue
			# 普通移动：满堆叠友军格既可路过也可停下，停在格内由阶段末超堆叠
			# 结算处理。道路行军仍按上面的 1.12b(c) 友军占格检查挡掉。
			var c := step_cost(uid, cur_hex, nb)
			if c >= INF:
				continue
			if profile != null and not profile.move_step_allowed(self, uid, cur_hex, nb):
				continue
			var ends_here := ferry_key(cur_hex, nb) != ""
			if ends_here and (resulting_stack > _stack_limit_at(nb, side)
					or ferry_used(side, cur_hex, nb) + moving_count > _ferry_capacity()):
				continue
			var nc := cur_cost + c
			var first_step := cur_hex == start and float(st.get("mp_spent", 0.0)) <= 0.01
			if nc > remaining:
				var full_cost: bool = profile != null and profile.has_method("step_requires_full_cost") \
					and profile.step_requires_full_cost(self, uid, cur_hex, nb)
				if first_step and remaining > 0.0 and not full_cost:
					nc = remaining  # SCS 3.1e: always one hex if MA > 0
				else:
					continue
			if nc < float(dist.get(nb, INF)):
				dist[nb] = nc
				hops[nb] = int(hops.get(cur_hex, 0)) + 1
				prev[nb] = cur_hex
				var stop_for_work: bool = profile != null and profile.has_method("movement_stops_at") \
					and profile.movement_stops_at(self, uid, nb)
				# A Ferry crossing ends movement: the far bank is reachable,
				# but no hex beyond it may be added to this range.
				if not ends_here and not stop_for_work and not bridge_stops.has(nb) \
						and not (road_march and _road_sea_bridge_edge(cur_hex, nb)):
					_heap_push(open, [nc, nb])
	# 1.13：Enclosed 格只能当过路格，不能作为落点（抹掉终点，路径本身仍可穿过）。
	# 满堆叠友军格不再从落点里抹掉：可以路过，也可以停下，超堆叠由
	# 移动/进击阶段结束时的超堆叠结算处理。
	for hx in dist.keys():
		if str(hx) == start:
			continue
		if is_enclosed_hex(str(hx)):
			dist.erase(hx)
	# 作品层落点限制（INS 2.3：解放后的装甲营须留在空降师 10 格内）。
	if profile != null:
		for hx in dist.keys():
			if str(hx) == start or is_exit_hex(str(hx)):
				continue
			if profile.move_block_reason(self, uid, str(hx)) != "":
				dist.erase(hx)
	return {"dist": dist, "prev": prev, "start": start, "hops": hops}


func _may_move_now(uid: String) -> bool:
	if not is_alive(uid) or unit_side(uid) != active_side or not bridge_pending().is_empty():
		return false
	if phase == Phase.ROAD_MARCH:
		return not bool(unit_state[uid].get("road_marched", false))
	return phase in [Phase.MOVEMENT, Phase.EXPLOITATION] and not unit_phase_done(uid)


func unit_blocks_movement(uid: String) -> bool:
	return profile == null or not profile.has_method("unit_blocks_movement") \
		or profile.unit_blocks_movement(self, uid)


func _movement_stack_fits(hx: String, resulting_stack: int) -> bool:
	var limit := profile.movement_stack_limit(self, hx) if profile != null else -1
	return limit < 0 or resulting_stack <= limit


## Binary min-heap helpers for Dijkstra. The old frontier sort was ~60 ms per
## click on the 2044-hex Rostov map; this keeps selection inside a frame budget.
## 1.12b(b)：cur→nb 这条格边本身就是「道路跨过海线」的桥。道路行军从桥头格上桥、
## 抵达对岸桥头格后必须停；只是格内另有桥边、走的却不是那条路时不算。
func _road_sea_bridge_edge(cur_hx: String, nb_hx: String) -> bool:
	var k := edge_kind(cur_hx, nb_hx).to_lower()
	if not (k.contains("sea_line") and k.contains("bridge")):
		return false
	var rk := road_kind(cur_hx, nb_hx)
	return rk == "Road" or rk == "Track"


## 1.12a(d)：起点距任一敌军 N 格以内（含 N 格）都不合格；N 由作品回答。
func road_march_blockers(uid: String) -> Array:
	var out: Array = []
	var st = unit_state.get(uid, {})
	if st.is_empty():
		return ["no_unit"]
	var hx := str(st.get("hex", ""))
	var d := unit_def(uid)
	var side := str(d.get("side", ""))
	if not _hex_has_road(hx):
		out.append("no_road")
	if bool(st.get("dg", false)):
		out.append("dg")
	if bool(st.get("oos", false)):
		out.append("oos")
	if int(st.get("no_move_turn", -1)) == turn:
		out.append("landed_no_move")
	if bool(d.get("movement_na", false)) or str(d.get("movement", "")).to_lower() == "na":
		out.append("ma_na")
	if stack_count(hx, side) > 1 \
			and not _entry_area_road_march_exception(side, hx, st):
		out.append("stacked")
	var too_close := profile.road_march_enemy_distance() if profile != null else -1
	if too_close > 0:
		for other in unit_state:
			if other == uid or not is_alive(other) or unit_side(other) == side:
				continue
			if HexGridScript.distance(hx, str(unit_state[other]["hex"])) <= too_close:
				out.append("too_close_to_enemy")
				break
	return out


## 1.12a(d): hexes from which this side's unit would start too close to an
## enemy to road march. Used by the air-drop overlay so a landed unit's later
## road-march restriction is visible before it is placed. Terrain is ignored.
func enemy_road_march_warning_hexes(side: String, radius: int) -> Dictionary:
	var out: Dictionary = {}
	if radius <= 0:
		return out
	# Multi-source BFS：所有敌军同时入队，逐层向外扩 radius 格。
	# 与“每个敌军各跑一次 BFS 再取并集”结果完全一致，但同一格只访问一次，
	# INS 5.4 这种几百个单位、上万格的图不再为了叠加提示反复分配 frontier。
	var frontier: Array = []
	for other in unit_state:
		if not is_alive(other) or unit_side(other) == side:
			continue
		var origin := str(unit_state[other].get("hex", ""))
		if origin == "" or not hexes.has(origin) or out.has(origin):
			continue
		out[origin] = true
		frontier.append(origin)
	for _depth in radius:
		if frontier.is_empty():
			break
		var nxt: Array = []
		for cur in frontier:
			for nb in _nb_list.get(str(cur), []):
				if out.has(nb) or not hexes.has(nb):
					continue
				if not bool(hexes[nb].get("on_map", true)):
					continue
				out[nb] = true
				nxt.append(str(nb))
		frontier = nxt
	return out


## 剧本可以把印在图外图幅上的入场区改指到本剧本战场的接入格；没有覆盖时，
## 从 entry_areas.json 取并剔除本剧本战场之外的格（5.12 只打地图 E，L 的 D.4.1 不算）。
func entry_area_hexes(area_id: String) -> Array:
	if scenario is Dictionary:
		var ov = scenario.get("entryAreaHexes", {})
		if ov is Dictionary and ov.has(area_id):
			var arr: Array = []
			for hx in (ov[area_id] as Array):
				var hs := str(hx)
				if not hexes.has(hs) or arr.has(hs):
					continue
				if profile != null and not profile.in_play_area(hs):
					continue
				arr.append(hs)
			if not arr.is_empty():
				return arr
			push_warning("entryAreaHexes[%s] 没有落在战场内的格，退回 entry_areas.json" % area_id)
	var area: Dictionary = entry_areas.get(area_id, {})
	var fallback: Array = []
	for hx in (area.get("hexes", []) as Array):
		var hs := str(hx)
		if not hexes.has(hs):
			continue
		# 全幅入场区是跨图幅的：5.12 只打 E 幅时，L 的 D.4.1 不能算进场格。
		if profile != null and not profile.in_play_area(hs):
			continue
		if not fallback.has(hs):
			fallback.append(hs)
	return fallback


func _in_entry_area(side: String, hx: String) -> bool:
	for letter in entry_areas:
		var area: Dictionary = entry_areas.get(letter, {})
		if str(area.get("side", "")) != side:
			continue
		if entry_area_hexes(str(letter)).has(hx):
			return true
	return false


## 增援到场标记：记录到达回合和落格（当回合该格的增援堆叠默认不选单位）。
## 1.12a Exception：剧本增援表指定的固定格与字母入场区一样，都是该批部队当回合
## 的入场格，堆叠中可逐枚道路行军；空降不走此路径，仍按 (not air drop hex) 排除。
func _mark_reinforcement_arrival(uid: String, hx: String) -> void:
	if not unit_state.has(uid):
		return
	var st: Dictionary = unit_state[uid]
	st["reinf_turn"] = turn
	st["reinf_hex"] = hx
	st["entry_turn"] = turn


func _entry_area_road_march_exception(_side: String, hx: String, st: Dictionary) -> bool:
	return int(st.get("entry_turn", -1)) == turn and str(st.get("hex", "")) == hx


## 1.12c：任何敌邻格都不能进（不看出没出 ZOC）。
func _enemy_adjacent(hx: String, side: String) -> bool:
	for other in unit_state:
		if not is_alive(other) or unit_side(other) == side:
			continue
		if HexGridScript.distance(hx, str(unit_state[other]["hex"])) == 1:
			return true
	return false


func _heap_push(heap: Array, item: Array) -> void:
	heap.append(item)
	var i := heap.size() - 1
	while i > 0:
		var parent := (i - 1) / 2
		if float(heap[parent][0]) <= float(heap[i][0]):
			break
		var tmp = heap[parent]
		heap[parent] = heap[i]
		heap[i] = tmp
		i = parent


func _heap_pop(heap: Array) -> Array:
	var root: Array = heap[0]
	var last: Array = heap.pop_back()
	if not heap.is_empty():
		heap[0] = last
		var i := 0
		while true:
			var left := i * 2 + 1
			var right := left + 1
			var smallest := i
			if left < heap.size() and float(heap[left][0]) < float(heap[smallest][0]):
				smallest = left
			if right < heap.size() and float(heap[right][0]) < float(heap[smallest][0]):
				smallest = right
			if smallest == i:
				break
			var tmp = heap[smallest]
			heap[smallest] = heap[i]
			heap[i] = tmp
			i = smallest
	return root


## 1.14：一次移动只要途中过了一次渡口就算「本回合用掉该渡口的一个额度」，
## 且过完不能再走（不论渡口是地图印的、还是工兵造的）。
func _path_ferry_key(path: Array) -> String:
	for i in range(0, path.size() - 1):
		var fk := ferry_key(str(path[i]), str(path[i + 1]))
		if fk != "":
			return fk
	return ""


func _path_crosses_ferry(path: Array) -> bool:
	return _path_ferry_key(path) != ""


func _edge_is_ferry(a: String, b: String) -> bool:
	if edge_kind(a, b).to_lower().contains("ferry"):
		return true
	# 作品层渡口连线（INS 1.14）：端点可以不相邻，不能靠格边 token 识别。
	if profile != null and profile.has_method("is_ferry_crossing") \
			and profile.is_ferry_crossing(self, a, b):
		return true
	var w := engineer_crossing_work(a, b)
	return str(w.get("kind", "")) == "ferry" and ferry_owner_present(w)


## 3.2：路径里是否一步跨过普通格边桥的 Prepared 桥跨。
func _path_crosses_prepared_span(path: Array) -> bool:
	for i in range(0, path.size() - 1):
		if prepared_span_at_edge(str(path[i]), str(path[i + 1])):
			return true
	return false


## 3.2：这一方跨 Prepared 桥端是否必须先停。侧别 id 由作品回答。
func _stops_at_prepared_span(side: String) -> bool:
	return profile != null and side != "" and profile.prepared_span_stop_side() == side


## 按当前地形/桥/渡口重验一条已算好的路径（不计剩余 MP 与堆叠）。
## UI 预检和 move_unit 落子前共用，避免缓存范围在炸桥、架桥后失效。
func path_steps_passable(uid: String, path: Array) -> bool:
	for i in range(1, path.size()):
		var to_hx := str(path[i])
		if is_exit_hex(to_hx):
			continue
		if step_cost(uid, str(path[i - 1]), to_hx) >= INF:
			return false
	return true


func move_unit(uid: String, to_hx: String, dist: Dictionary = {}, field: Dictionary = {}) -> bool:
	if not _may_move_now(uid):
		return false
	var src: Dictionary = field if not field.is_empty() else _walk_field(uid)
	var reach: Dictionary = dist if not dist.is_empty() else (src.get("dist", {}) as Dictionary)
	if not reach.has(to_hx):
		return false
	if is_enclosed_hex(to_hx):
		return false  # 1.13：Enclosed 格不能停
	var path := path_from(src, to_hx)
	if path.is_empty() or path.front() != unit_state[uid]["hex"]:
		return false
	# field/dist 可能是炸桥、架桥、DG 之前算好的；按当前状态重验每一步，
	# 否则刚炸掉的桥仍会沿缓存路径放行。
	if not path_steps_passable(uid, path):
		notice = "移动路线已失效"
		return false
	var side := unit_side(uid)
	if _stops_at_prepared_span(side) and phase in [Phase.MOVEMENT, Phase.EXPLOITATION,
			Phase.ROAD_MARCH, Phase.COMBAT] and _path_crosses_prepared_span(path):
		# 3.2：走到桥端就该停，先让德军决定爆不爆；不能带着单位过河再问。
		if phase == Phase.ROAD_MARCH:
			notice = "1.12c：道路行军不能跨 Prepared 桥"
		else:
			_bridge_note_enter(uid, str(path[path.size() - 2]))
			notice = "3.2：先处理桥端爆桥判定，再决定是否过桥"
		return false
	var bridge_stops := _bridge_stops_for(side)
	for hx in path.slice(1, -1):
		if bridge_stops.has(hx):
			return false
	# 出图格在剧本战场范围外（5.10/5.11/5.12），先于战场范围判定放行。
	# 只有剧本指定的一方出图；另一方若走到虚拟格，照常按战场范围拦下。
	if is_exit_hex(to_hx):
		var exit_side := str(exit_rule.get("side", ""))
		if exit_side == "" or unit_side(uid) == exit_side:
			push_undo("出图 %s" % unit_name(uid))
			return _exit_unit(uid, to_hx, float(reach[to_hx]))
	# 满堆叠格可以停下：进入后造成的超堆叠由移动/进击阶段末的拥有者选择结算，
	# 不在移动入口提前拦截。但道路行军 1.12a 明确不能以堆叠结束，终点已有友军
	# 就不能再进，否则连续逐枚走同一格仍会叠成堆。
	if phase == Phase.ROAD_MARCH and stack_count(to_hx, side) > 0:
		notice = "道路行军不能以堆叠结束"
		return false
	if profile != null:
		var blocked_reason := profile.move_block_reason(self, uid, to_hx)
		if blocked_reason != "":
			notice = blocked_reason
			return false
	# 1.3c: a side also controls every hex it moved through, not only the stop.
	for hx in path.slice(1):
		if not _movement_stack_fits(hx, stack_count(hx, side) + 1):
			return false
	var crossed_ferry := _path_crosses_ferry(path)
	if crossed_ferry and stack_count(to_hx, side) >= _stack_limit_at(to_hx, side):
		return false
	push_undo("移动 %s" % unit_name(uid))
	var st = unit_state[uid]
	var cost: float = reach[to_hx]
	if crossed_ferry:
		var fk := _path_ferry_key(path)
		var uk := side + "|" + fk
		ferry_crossings[uk] = int(ferry_crossings.get(uk, 0)) + 1
	for i in range(1, path.size() - 1):
		set_control(str(path[i]), unit_side(uid))
	# 2.3：经过本师任一 DZ/LZ 即解放该师的装甲营。
	if profile != null:
		profile.on_unit_path_entered(self, uid, path)
	st["hex"] = to_hx
	if phase == Phase.ROAD_MARCH:
		# 1.12b: a road march costs no MA and does not use up the normal move
		# that follows in the movement phase; it only flags the unit for this phase.
		st["road_marched"] = true
		_log("%s 道路行军到 %s" % [unit_name(uid), to_hx])
		set_control(to_hx, unit_side(uid))
		invalidate_zoc()
		return true
	if crossed_ferry:
		st["mp_spent"] = effective_ma(uid)  # INS 1.14: no move after a Ferry
	else:
		st["mp_spent"] = float(st.get("mp_spent", 0.0)) + cost
	st["moved"] = true
	set_control(to_hx, unit_side(uid))
	invalidate_zoc()
	_log("%s 移动到 %s（花费 %.1f MP）" % [unit_name(uid), to_hx, cost])
	_bridge_note_enter(uid, to_hx)
	if profile != null and profile.has_method("on_unit_arrived"):
		profile.on_unit_arrived(self, uid, to_hx)
	return true


## Intersection of the individual movement ranges of a selected stack.
## The UI uses this so every selected unit can actually enter the target hex.
func reachable_stack(ids: Array) -> Dictionary:
	if ids.is_empty():
		return {}
	var first := str(ids[0])
	var origin := str(unit_state.get(first, {}).get("hex", ""))
	if origin == "":
		return {}
	for uid in ids:
		if str(unit_state.get(uid, {}).get("hex", "")) != origin:
			return {}
	var out: Dictionary = _walk_field(first, ids.size()).get("dist", {})
	if out.is_empty():
		return {}
	for i in range(1, ids.size()):
		var r: Dictionary = _walk_field(str(ids[i]), ids.size()).get("dist", {})
		for hx in out.keys():
			if not r.has(hx):
				out.erase(hx)
	return out


## Move a selected stack together. All units must be able to reach the target
## before any state is changed; this avoids partial stack moves.
func move_stack(ids: Array, to_hx: String, dists: Dictionary = {}) -> bool:
	if ids.is_empty():
		return false
	# INS 1.12a：道路行军“不能以堆叠执行，也不能以堆叠结束”，入场区豁免只允许
	# 逐枚离开。整堆走只能走普通移动，不能借道路行军实现。
	if phase == Phase.ROAD_MARCH:
		notice = "道路行军必须逐枚离开，不能整堆移动"
		return false
	var origin := str(unit_state.get(str(ids[0]), {}).get("hex", ""))
	if origin == "" or origin == to_hx:
		return false
	var side := unit_side(str(ids[0]))
	# 每个单位只跑一次 Dijkstra：校验与计费共用同一份 dist。
	var by_unit := {}
	var paths := {}
	for uid in ids:
		if not _may_move_now(uid) or unit_side(uid) != side:
			return false
		if str(unit_state[uid].get("hex", "")) != origin:
			return false
		var field := _walk_field(str(uid), ids.size())
		var d: Dictionary = field.get("dist", {})
		var displayed: Dictionary = dists.get(str(uid), {})
		if not displayed.is_empty() and not displayed.has(to_hx):
			return false
		by_unit[str(uid)] = d
		if not d.has(to_hx):
			return false
		paths[str(uid)] = path_from(field, to_hx)
	# 出图格不在图上，没有堆叠与渡口额度：整堆逐个记进出图账。
	if is_exit_hex(to_hx) and str(exit_rule.get("side", "")) in ["", side]:
		push_undo("出图 %s 等 %d 个单位" % [unit_name(str(ids[0])), ids.size()])
		var all_ok := true
		for uid in ids:
			if not _exit_unit(str(uid), to_hx, float((by_unit[str(uid)] as Dictionary)[to_hx])):
				all_ok = false
		return all_ok
	# 满堆叠格可以整堆停下；进入后的超堆叠由阶段末结算，不在移动入口拦。
	# 1.14：整堆里每个单位各占所用渡口的一个额度；该渡口额度不够就整堆不动（不做半堆）。
	# 渡口可能落在路径中间，所以按每个单位自己的路径判，而不是只看起止格边。
	var ferry_use := {}
	for uid in ids:
		var p: Array = paths[str(uid)]
		var fk := _path_ferry_key(p)
		if fk != "":
			var uk := side + "|" + fk
			ferry_use[uk] = int(ferry_use.get(uk, 0)) + 1
	if not ferry_use.is_empty():
		var cap := _ferry_capacity()
		for uk in ferry_use:
			if int(ferry_crossings.get(uk, 0)) + int(ferry_use[uk]) > cap:
				notice = "该渡口本回合额度已满（每回合 %d 个）" % cap
				return false
	if _stops_at_prepared_span(side) and phase in [Phase.MOVEMENT, Phase.EXPLOITATION,
			Phase.ROAD_MARCH, Phase.COMBAT]:
		for uid in ids:
			var p: Array = paths.get(str(uid), [])
			if p.size() >= 2 and _path_crosses_prepared_span(p):
				_bridge_note_enter(str(uid), str(p[p.size() - 2]))
				notice = "3.2：先处理桥端爆桥判定，再决定是否过桥"
				return false
	push_undo("移动 %s 等 %d 个单位" % [unit_name(str(ids[0])), ids.size()])
	var costs := {}
	for uid in ids:
		costs[uid] = float((by_unit[str(uid)] as Dictionary)[to_hx])
	for uid in ids:
		var st = unit_state[uid]
		var path: Array = paths.get(str(uid), [])
		# 1.3c：走过的每一格都归本方控制。
		for i in range(1, path.size() - 1):
			set_control(str(path[i]), side)
		# 2.3：经过本师任一 DZ/LZ 即解放该师的装甲营。
		if profile != null:
			profile.on_unit_path_entered(self, str(uid), path)
		st["hex"] = to_hx
		if _path_crosses_ferry(path):
			st["mp_spent"] = effective_ma(uid)  # INS 1.14: no move after a Ferry
		else:
			st["mp_spent"] = float(st.get("mp_spent", 0.0)) + float(costs[uid])
		st["moved"] = true
	if not ferry_use.is_empty():
		for uk in ferry_use:
			ferry_crossings[uk] = int(ferry_crossings.get(uk, 0)) + int(ferry_use[uk])
	set_control(to_hx, side)
	invalidate_zoc()
	_log("%s 等 %d 个单位移动到 %s" % [unit_name(str(ids[0])), ids.size(), to_hx])
	_bridge_note_enter(str(ids[0]), to_hx)
	if profile != null and profile.has_method("on_unit_arrived"):
		for uid in ids:
			profile.on_unit_arrived(self, str(uid), to_hx)
	return true


# ---------------------------------------------------------------- combat
func defender_shift(hx: String) -> int:
	if profile == null:
		return 0
	return profile.hex_combat_shift(terrain_names(hx), tec)


## 展示用：该格对攻方最不利的地形名（英文原文，中文由界面层转）。
## 取值完全走作品自己的 TEC 口径，不另算一套。
func hex_worst_terrain(hx: String) -> String:
	if profile == null:
		return ""
	return profile.worst_terrain_name(terrain_names(hx), tec)


func terrain_barrage_mod(hx: String) -> int:
	if profile == null:
		return 0
	return profile.hex_barrage_mod(terrain_names(hx), tec)


## 目标格是否要求用“替代结果”（INS 城市）；作品不定义时一律 false。
func alternate_result(hx: String) -> bool:
	if profile == null:
		return false
	return profile.alternate_result_applies(terrain_names(hx), tec)


func column_name(index: int) -> String:
	if crt.is_empty():
		return ""
	var cols: Array = crt.get("columns", [])
	if index < 0 or index + 1 >= cols.size():
		return ""
	return str(cols[index + 1])


## 这个战力比（列）在 2d6 上可能掷出的全部结果，连续相同的合并成「2-4 A1」。
func combat_outcome_runs(index: int) -> Array:
	var parts: Array = []
	for span in combat_outcome_spans(index):
		parts.append(_result_span(int(span["from"]), int(span["to"]), str(span["result"])))
	return parts


## 同 combat_outcome_runs，但保留骰段起止，UI 的「上行骰点 / 下行结果」两行表要用。
## full_column = true 时按印刷表整列出齐（规则路径不吃这个参数，仍只出本次能掷到的骰段）。
func combat_outcome_spans(index: int, modifier: int = 0, full_column: bool = false) -> Array:
	var cname := column_name(index)
	var rows: Array = crt.get("rows", [])
	if cname == "" or rows.is_empty():
		return [{"from": 2, "to": 12, "result": "A1"}]
	var parts: Array = []
	# Only the rows reachable by this attack's modified 2d6 belong on its card.
	var first := 0 if full_column else clampi(modifier, 0, rows.size() - 1)
	var last := rows.size() - 1 if full_column else clampi(10 + modifier, first, rows.size() - 1)
	var run_start := first + 2
	var prev := str((rows[first] as Dictionary).get(cname, "-"))
	for i in range(first + 1, last + 1):
		var roll := i + 2
		var res := str((rows[i] as Dictionary).get(cname, "-"))
		if res != prev:
			parts.append({"from": run_start, "to": roll - 1, "result": prev})
			run_start = roll
			prev = res
	parts.append({"from": run_start, "to": last + 2, "result": prev})
	return parts


func combat_outcomes(index: int) -> String:
	return " · ".join(combat_outcome_runs(index))


func _result_span(from_roll: int, to_roll: int, res: String) -> String:
	if from_roll == to_roll:
		return "%d %s" % [from_roll, res]
	return "%d-%d %s" % [from_roll, to_roll, res]


func attack_column(attack: float, defense: float) -> Dictionary:
	# Returns 0..N-1 for the table columns after "die". Base SCS has 1:3..5:1+;
	# AFB prints an extra 6:1+ column, so the last column is read from the data.
	var max_idx: int = 6
	if not crt.is_empty():
		max_idx = maxi(0, (crt.get("columns", []) as Array).size() - 2)
	if attack <= 0.0:
		return {"index": -1, "auto": true, "odds": "自动 A1"}
	if defense <= 0.0:
		return {"index": max_idx, "auto": false, "odds": column_name(max_idx)}
	var ratio := attack / defense
	if ratio < 1.0 / 3.0:
		return {"index": -1, "auto": true, "odds": "小于 1:3"}
	# SCS 7.4 uses standard rounding (3:4 -> 1:1, 5:2 -> 3:1, 9:6 -> 2:1),
	# not the wargame convention of always rounding in the defender's favour.
	var high: float = maxf(attack, defense)
	var low: float = minf(attack, defense)
	var n: int = series.round_ratio(high / low) if series != null else int(floor(high / low + 0.5))
	n = maxi(n, 1)
	if attack >= defense:
		var idx := 2
		if n == 2: idx = 3
		elif n == 3: idx = 4
		elif n == 4: idx = 5
		elif n >= 7: idx = max_idx
		elif n >= 5:
			# 5:1 is its own column when the table prints one; 6:1+ is the cap.
			idx = 6
			if n >= 6 and max_idx >= 7:
				idx = 7
			elif n >= 6:
				idx = max_idx
		return {"index": idx, "auto": false, "odds": column_name(idx)}
	else:
		var idx2 := 2
		if n == 2: idx2 = 1
		elif n >= 3: idx2 = 0
		return {"index": idx2, "auto": false, "odds": ("1:%d" % n if n <= 3 else "1:3")}


## SCS 7.2d: a unit can be attacked only once per Combat Phase. A hex is
## therefore still attackable if it contains at least one unit that has not
## defended yet; units that retreated into the hex are excluded from the
## defense strength (see `defend_exempt` in defense_strength()).
## An empty hex keeps the old "already attacked" lock so a later retreat into
## it cannot be attacked again this phase.
func hex_defended(hx: String) -> bool:
	var ids := hex_units(hx)
	if ids.is_empty():
		return defended_hexes.has(hx)
	for uid in ids:
		if not bool(unit_state[uid].get("defended", false)):
			return false
	return true


func attackers_for(hx: String, side: String) -> Array:
	var out: Array = []
	var has_printed := false
	if hex_defended(hx):
		return out
	for nb in HexGridScript.neighbors(hx):
		for uid in hex_units_side(nb, side):
			if bool(unit_state[uid].get("attacked", false)):
				continue
			if not can_attack_from(uid, hx):
				continue
			var pa := printed_attack(uid)
			if pa > 0:
				has_printed = true
			out.append(uid)
	if not has_printed:
		return []
	return out


func regular_combat_unit(uid: String) -> bool:
	return not is_artillery(uid) or (profile != null and profile.has_method("artillery_is_combat_unit") \
		and profile.artillery_is_combat_unit(self, uid))


func can_attack_from(uid: String, target_hx: String) -> bool:
	if not regular_combat_unit(uid):
		return false
	# 2.3：装甲营解放前不能攻击。
	if profile != null and not profile.unit_may_attack(self, uid):
		return false
	# 2.2：第 30 军不得打界外目标格。
	if profile != null and profile.attack_block_reason(self, uid, target_hx) != "":
		return false
	var from := str(unit_state[uid]["hex"])
	if HexGridScript.distance(from, target_hx) != 1:
		return false
	# 2.1c / 2.0b：目标必须在攻击者的 ZOC 内，也就是常规移动能进入。
	# 不能拿 terrain_mp_for() 单独判死：有道路的沼泽/禁入格可被道路抵消。
	if not profile.attack_entry_allowed(self, uid, from, target_hx):
		return false
	var kind := edge_kind(from, target_hx)
	if profile != null:
		return profile.can_attack_across_edge(kind, weather)
	return true


## UI 点敌格时的可读拦截原因；空字符串表示 can_attack_from() 允许。
## 7.2d 的“目标格/单位本阶段已攻击”不在 can_attack_from() 里，
## 这里一并给出，避免玩家只看到“点了没反应”。
func attack_block_reason(uid: String, target_hx: String) -> String:
	if not regular_combat_unit(uid):
		return "炮兵不能参加地面战斗"
	if profile != null and not profile.unit_may_attack(self, uid):
		return "该单位当前不能攻击"
	if profile != null:
		var scenario_reason := profile.attack_block_reason(self, uid, target_hx)
		if scenario_reason != "":
			return scenario_reason
	var from := str(unit_state[uid]["hex"])
	if HexGridScript.distance(from, target_hx) != 1:
		return "目标不相邻"
	if hex_defended(target_hx):
		return "该目标格本阶段已被攻击过（7.2d）"
	if bool(unit_state[uid].get("attacked", false)):
		return "该单位本阶段已攻击过（7.2d）"
	if not profile.attack_entry_allowed(self, uid, from, target_hx):
		if terrain_mp_for(uid, target_hx) >= INF:
			if is_motorized(uid) and weather != "freeze":
				return "目标格是摩托化单位在非深冻天气不能进入的沼泽/地形，不在该单位 ZOC 内（2.1c）"
			return "目标格地形不可进入，不在该单位 ZOC 内（2.1c）"
		return "目标格边不可通过，无法攻击"
	var kind := edge_kind(from, target_hx)
	if profile != null and not profile.can_attack_across_edge(kind, weather):
		return "该格边禁止攻击（大河/海）"
	return ""


func combat_targets_for(uid: String) -> Array:
	var out: Array = []
	if not is_alive(uid) or unit_side(uid) != active_side:
		return out
	for nb in HexGridScript.neighbors(str(unit_state[uid]["hex"])):
		if enemy_units_at(nb, active_side).is_empty():
			continue
		if hex_defended(nb):
			continue
		if not can_attack_from(uid, nb):
			continue
		if attackers_for(nb, active_side).has(uid):
			out.append(nb)
	return out


func overrun_stack_key(uid: String, ids: Array = []) -> String:
	var use: Array = ids.duplicate() if not ids.is_empty() else hex_units_side(
		str(unit_state[uid]["hex"]), unit_side(uid))
	use.sort()
	return "|".join(use)


func overrun_allowed_hx(hx: String) -> bool:
	for name in terrain_names(hx):
		if profile.overrun_state(str(name), tec) == 0:
			return false
	# "ot" means consult the other terrain; when the map database only carries the
	# road/track label, the underlying terrain is Open by default.
	return true


## 6.0 的固定 2MP 由通规集供数；作品覆写（如 INS 6.0a）才改口径，
## 基类返回 -1 表示「没有专规差异」。
func overrun_cost() -> float:
	var declared := profile.overrun_cost_mp() if profile != null else -1.0
	if declared < 0.0 and series != null:
		return series.overrun_mp_cost()
	return declared


## 6.0c 的目标格地形花费上限，取数口径同上。
func overrun_max_target_terrain() -> float:
	var declared := profile.overrun_max_target_terrain_mp() if profile != null else -1.0
	if declared < 0.0 and series != null:
		return series.overrun_max_target_terrain_mp()
	return declared


func overrun_entry_cost(uid: String, target_hx: String) -> float:
	if profile.overrun_ignores_target_terrain_cost():
		return overrun_cost()
	if profile.has_method("overrun_special_entry"):
		var custom: Variant = profile.overrun_special_entry(self, uid, target_hx)
		if custom != null:
			return float(custom)
	var from := str(unit_state[uid]["hex"])
	var terrain_cost := terrain_mp_for(uid, target_hx)
	if terrain_cost >= INF:
		return INF
	var edge := edge_cost(from, target_hx, unit_def(uid), uid)
	if edge >= INF:
		return INF
	# SCS 6.0：“付出进入该格的地形花费和进入EZOC 的花费，然后再花 2MP”。
	# 6.0c 只限制“目标格地形花费”，不豁免这道 ZOC 花费。
	var zoc := 0.0
	if series != null and is_enemy_zoc(target_hx, unit_side(uid)):
		zoc = series.zoc_mp_cost()
	return terrain_cost + edge + zoc


func overrun_total_cost(uid: String, target_hx: String) -> float:
	if profile.overrun_ignores_target_terrain_cost():
		return overrun_cost()
	return overrun_entry_cost(uid, target_hx) + overrun_cost()


## SCS 6.0b：突袭的目标格只有单独一个单位时，突袭只能由发起格中的一个单位执行。
## 目标格本身是堆叠时，才允许发起格的整叠一起突袭（6.0：多个单位必须在开始时
## 就已堆叠）。无法参加突袭的单位（炮兵、当前不能攻击、进击阶段无进击资格、
## 付不起这次突袭花费）留在发起格，不跟着进去，也不能让整次突袭失败。
func overrun_attackers(uid: String, target_hx: String) -> Array:
	if not _may_join_overrun(uid, target_hx):
		return []
	if hex_units(target_hx).size() <= 1:
		return [uid]
	var out: Array = []
	for x in hex_units_side(str(unit_state[uid]["hex"]), unit_side(uid)):
		if _may_join_overrun(str(x), target_hx):
			out.append(str(x))
	return out


## 找目标、编组、预览和直接掷骰必须采用同一份作品资格限制。
func _unit_overrun_allowed(uid: String) -> bool:
	return profile == null or not profile.has_method("unit_overrun_allowed") \
		or profile.unit_overrun_allowed(self, uid)


## 5.4 / FJ 等作品允许特定单位（如火车）一阶段多次突袭；其余单位一律逐枚锁定。
func _overrun_unit_can_repeat(uid: String) -> bool:
	return profile != null and profile.has_method("repeat_overrun_unit") \
		and profile.repeat_overrun_unit(self, uid)


func _may_join_overrun(uid: String, target_hx: String) -> bool:
	if not is_alive(uid) or is_artillery(uid):
		return false
	if not _unit_overrun_allowed(uid):
		return false
	var origin := str(unit_state[uid]["hex"])
	if not can_attack_from(uid, target_hx) or not can_enter_for_zoc(uid, origin, target_hx) \
			or not profile.overrun_approach_allowed(self, origin, target_hx):
		return false
	if phase == Phase.EXPLOITATION or profile.overrun_requires_exploit():
		if not bool(unit_def(uid).get("exploit", false)) or cannot_exploit(uid):
			return false
	if not _overrun_terrain_permits(uid, target_hx):
		return false
	if effective_ma(uid) - float(unit_state[uid].get("mp_spent", 0.0)) < overrun_total_cost(uid, target_hx):
		return false
	return true


## 6.0b：目标格只有单个单位时，发起格里的每一枚可突袭单位都是候选，
## 由玩家指定其中一枚；不能由程序按“最强/第一枚”代选。
func overrun_single_candidates(origin_hx: String, target_hx: String) -> Array:
	var out: Array = []
	if hex_units(target_hx).size() != 1:
		return out
	for uid in hex_units_side(origin_hx, active_side):
		if overrun_targets_for(str(uid)).has(target_hx):
			out.append(str(uid))
	return out


func overrun_targets_for(uid: String) -> Array:
	var out: Array = []
	if not is_alive(uid) or unit_side(uid) != active_side or is_artillery(uid):
		return out
	# 2.3：装甲营解放前不能突袭。
	if profile != null and not profile.unit_may_attack(self, uid):
		return out
	if not _unit_overrun_allowed(uid):
		return out
	if phase != Phase.MOVEMENT and phase != Phase.EXPLOITATION:
		return out
	if profile.overrun_requires_exploit():
		if not bool(unit_def(uid).get("exploit", false)) or cannot_exploit(uid):
			return out
	if phase == Phase.EXPLOITATION:
		# SCS 6.1a/11.0: only units allowed to move in Exploitation may overrun there.
		if not bool(unit_def(uid).get("exploit", false)) or cannot_exploit(uid):
			return out
	if not profile.overrun_allowed_in_weather(weather):
		return out
	var st = unit_state[uid]
	var zoc_exception: bool = profile.has_method("overrun_from_zoc_allowed") \
		and profile.overrun_from_zoc_allowed(self, uid)
	if bool(st.get("start_in_ezoc", false)) and not zoc_exception \
			and (series == null or series.overrun_prohibited_from_zoc()):
		return out
	if stack_count(str(st["hex"]), unit_side(uid)) > _stack_limit_at(str(st["hex"]), unit_side(uid)):
		return out
	# 6.0：发起突袭的单位自己要付得起 2MP；同格的其他单位只有真的参战
	# （目标格是堆叠、见 6.0b）才要求，所以逐个目标再判。
	if effective_ma(uid) - float(st.get("mp_spent", 0.0)) < overrun_cost():
		return out
	for nb in HexGridScript.neighbors(str(st["hex"])):
		if enemy_units_at(nb, active_side).is_empty():
			continue
		# 2.2：第 30 军不得突袭界外格。
		if profile != null and profile.attack_block_reason(self, uid, nb) != "":
			continue
		if not overrun_allowed_hx(nb):
			continue
		var entry := overrun_entry_cost(uid, nb)
		if entry >= INF:
			continue
		if not _overrun_terrain_permits(uid, nb):
			continue  # SCS 6.0c: only the target-hex terrain cost counts, not EZOC/roads
		var attackers := overrun_attackers(uid, nb)
		if attackers.is_empty():
			continue
		# 6.1b：一个实际参战的堆叠在一个阶段中最多突袭一次；留在发起格的
		# 单位没有参战，不能被这次突袭一并锁死。按参战单位逐枚锁定，
		# 不能只锁组合键——否则 A+B 突袭后 A 单独再突袭会绕过限制。
		var can_repeat: bool = profile.has_method("repeat_overrun_unit") and profile.repeat_overrun_unit(self, uid)
		var spent := false
		for x in attackers:
			if _overrun_unit_can_repeat(str(x)):
				continue
			if overrun_units.has(str(x)):
				spent = true
				break
		if spent:
			continue
		if overrun_stacks.has(overrun_stack_key(uid, attackers)) and not can_repeat:
			continue
		if overrun_targets.has(nb):
			continue
		out.append(nb)
	return out


func _overrun_terrain_permits(uid: String, target_hx: String) -> bool:
	if profile.overrun_ignores_target_terrain_cost():
		return true
	if profile.has_method("overrun_special_entry"):
		var custom: Variant = profile.overrun_special_entry(self, uid, target_hx)
		if custom != null:
			return float(custom) < INF
	return terrain_mp_for(uid, target_hx) <= overrun_max_target_terrain()


func attack_strength(uid: String, target_hx: String, overrun: bool = false) -> float:
	var v := effective_attack(uid)
	if v <= 0.0:
		return 0.0
	var from_hx := str(unit_state[uid]["hex"])
	var kind := edge_kind(from_hx, target_hx)
	if not kind.to_lower().contains("bridge") \
			and str(engineer_work_for(from_hx, target_hx).get("kind", "")) == "bridge":
		kind = "bridge" if kind == "" else kind + "+bridge"
	if profile != null:
		v *= profile.attack_across_edge_multiplier(kind, weather)
		if profile.has_method("attack_from_multiplier"):
			v *= profile.attack_from_multiplier(self, uid)
		if overrun and profile.has_method("overrun_unit_multiplier"):
			v *= profile.overrun_unit_multiplier(unit_def(uid))
		if overrun and profile.has_method("overrun_edge_multiplier"):
			v *= profile.overrun_edge_multiplier(kind)
	elif kind.contains("major_river") and not kind.contains("bridge"):
		return 0.0
	return maxf(v, 0.0)


func defense_strength(hx: String) -> float:
	var v := 0.0
	var has_original := false
	for uid in hex_units(hx):
		if not bool(unit_state[uid].get("defend_exempt", false)):
			has_original = true
			break
	for uid in hex_units(hx):
		# 7.2d: units that retreated into this hex do not defend it, but they still
		# count if they are the only ones left (nothing else to defend with).
		if has_original and bool(unit_state[uid].get("defend_exempt", false)):
			continue
		v += effective_defense(uid)
	if profile != null and profile.has_method("defense_in_multiplier"):
		v *= profile.defense_in_multiplier(self, hx)
	return v


## 7.2e：印刷攻击力为 0 的单位只能参与其他非 0 单位的攻击；没有印刷攻击力
## （炮兵、纯防御/补给单位）不能参与。返回 true 表示名单里至少有一个非 0。
func _has_printed_attacker(ids: Array) -> bool:
	for uid in ids:
		if printed_attack(str(uid)) > 0:
			return true
	return false


## SCS 7.3. A hexside can modify only the forces fighting across that edge.
## Show the common defense factor on D. For mixed approaches, normalize
## only the affected attackers against that common defense.
func _combat_strengths(target: String, ids: Array, overrun: bool, estimate := false) -> Dictionary:
	var by_edge := profile != null and profile.has_method("defense_across_edge_multiplier")
	var common := INF
	var attack := 0.0
	for uid in ids:
		if not unit_state.has(uid):
			continue
		var factor := 1.0
		if by_edge:
			var edge := edge_kind(unit_state[uid]["hex"], target)
			factor = profile.defense_across_edge_multiplier(edge)
		common = minf(common, factor)
		attack += attack_strength(uid, target, overrun) / factor
	if common == INF:
		common = 1.0
	attack *= common
	if overrun and profile != null:
		attack *= profile.overrun_attack_multiplier(terrain_names(target), tec)
	var modifier := 0
	if profile != null and profile.has_method("combat_roll_modifier"):
		modifier = int(profile.combat_roll_modifier(self, ids, overrun))
	var defense := estimated_defense(target) if estimate else defense_strength(target)
	return {"attack": attack, "defense": defense * common, "modifier": modifier}


## 选敌或提建议时只能走这一入口。宣布攻击后才能按真实防御指派单位。
func forecast_combat(target_hx: String, attacker_ids: Array, is_overrun := false) -> Dictionary:
	return _combat_preview(target_hx, attacker_ids, is_overrun, true)


func preview_combat(target_hx: String, attacker_ids: Array, is_overrun: bool = false) -> Dictionary:
	return _combat_preview(target_hx, attacker_ids, is_overrun, false)


func _combat_preview(target_hx: String, attacker_ids: Array, is_overrun: bool, estimate: bool) -> Dictionary:
	## Non-mutating preflight for UI: same attack/defense/odds inputs as
	## resolve_combat, without consuming attacks or rolling dice.
	if attacker_ids.is_empty() or not hexes.has(target_hx):
		return {}
	# 7.2e：印刷攻击力 0 的单位只能跟着非 0 单位参战，不能单独构成攻击。
	if not _has_printed_attacker(attacker_ids):
		return {}
	if is_overrun:
		for uid in attacker_ids:
			if not _unit_overrun_allowed(uid):
				return {}
	var strengths := _combat_strengths(target_hx, attacker_ids, is_overrun, estimate)
	var atk := float(strengths.attack)
	var def := float(strengths.defense)
	var col := attack_column(atk, def)
	var preview_shift := defender_shift(target_hx)
	if profile != null and profile.has_method("combat_shift_for"):
		preview_shift += int(profile.combat_shift_for(self, attacker_ids, target_hx))
	return {
		"attack": atk,
		"defense": def,
		"odds": str(col["odds"]),
		"column": int(col["index"]),
		"shift": preview_shift,
		"roll_modifier": strengths.modifier,
		"auto": bool(col["auto"]),
		"alternate": alternate_result(target_hx),
	}


func resolve_combat(target_hx: String, attacker_ids: Array, is_overrun: bool = false) -> Dictionary:
	var d := roll_combat(target_hx, attacker_ids, is_overrun)
	if bool(d.get("ok", false)):
		apply_combat(d, {})
	return d


## 掷骰并给出战果，但不执行。UI 按 7.1 让守方先、攻方后决定损失与撤退，再交给
## apply_combat()；AI 和测试仍可直接调 resolve_combat() 走自动分配。
func roll_combat(target_hx: String, attacker_ids: Array, is_overrun: bool = false) -> Dictionary:
	if not _retreat_resolution.is_empty() or not bridge_pending().is_empty():
		return {"ok": false, "reason": "须先完成待决的撤退或爆桥"}
	# SCS 7.2d 只限制“战斗阶段”。突袭发生在移动/进击阶段，6.1b 允许同一单位
	# 一回合在移动突袭、战斗攻击、进击突袭中最多攻击三次，不能沿用战斗阶段的
	# defended 标记把进击突袭锁死。
	if not is_overrun and hex_defended(target_hx):
		return {"ok": false, "reason": "该格本阶段已被攻击过"}
	if attacker_ids.is_empty():
		return {"ok": false, "reason": "没有攻击单位"}
	# 7.2e：0 印刷攻击力单位可以随攻，但整份名单至少要有 1 个非 0 单位。
	if not _has_printed_attacker(attacker_ids):
		return {"ok": false, "reason": "7.2e：0 攻击力单位不能单独进攻"}
	# 2.1c / 7.2a：只能打自己 ZOC 内（常规移动可进入）的格，跨禁入格边不能参战。
	for uid in attacker_ids:
		if not can_attack_from(str(uid), target_hx):
			return {"ok": false, "reason": "该单位不能攻击此格"}
		if is_overrun and is_artillery(str(uid)):
			return {"ok": false, "reason": "炮兵不能参加突袭"}
		if is_overrun and not _unit_overrun_allowed(uid):
			return {"ok": false, "reason": "%s 不能参加突袭" % unit_name(uid)}
		if is_overrun and not profile.overrun_approach_allowed(self, unit_state[uid]["hex"], target_hx):
			return {"ok": false, "reason": "不能从这一格边突袭"}
	# SCS 4.0a：堆叠只在阶段结束、突袭瞬间和战后推进结束时查，普通战斗瞬间不查。
	# ROS 1.2a 把“任何战斗或突袭瞬间”都算进来（整堆 DG）；INS 1.5 只在移动/进击
	# 结束查。突袭的发起格是否超堆叠已在 6.1e / overrun_targets_for 里拦掉，
	# 守方在移动阶段不可能是超堆叠状态，所以这里不再额外查目标格。
	if profile != null and profile.checks_overstack_at_combat():
		apply_overstack_at(target_hx)
		var atk_hexes := {}
		for uid in attacker_ids:
			atk_hexes[str(unit_state[uid]["hex"])] = true
		for hx in atk_hexes:
			apply_overstack_at(hx)
	var strengths := _combat_strengths(target_hx, attacker_ids, is_overrun)
	var atk := float(strengths.attack)
	var def := float(strengths.defense)
	var col := attack_column(atk, def)
	var shift := defender_shift(target_hx)
	# APP9 note (c) 这类“看攻击方构成”的位移由作品补；作品不管时返回 0。
	if profile != null and profile.has_method("combat_shift_for"):
		shift += int(profile.combat_shift_for(self, attacker_ids, target_hx))
	var index := int(col["index"])
	var auto := bool(col["auto"])
	if not auto:
		index = clampi(index + shift, -1, maxi(0, (crt.get("columns", []) as Array).size() - 2))
		if index < 0:
			auto = true
	var result := "A1"
	var roll := 0
	var alternate := alternate_result(target_hx)
	if auto:
		result = "A1"
	else:
		roll = roll_2d6()
		var row_index := roll - 2 + int(strengths.modifier)
		var row = crt["rows"][clampi(row_index, 0, crt["rows"].size() - 1)]
		result = str(row[crt["columns"][index + 1]])
	for uid in attacker_ids:
		unit_state[uid]["attacked"] = true
	# 7.2d: the target hex is now "attacked" for this combat phase.
	defended_hexes[target_hx] = true
	for uid in hex_units(target_hx):
		unit_state[uid]["defended"] = true
	var p := parse_combat_result(result, alternate)
	var def_loss := int(p["def_loss"])
	var def_retreat := int(p["def_retreat"])
	var atk_loss := int(p["atk_loss"])
	var atk_retreat := int(p["atk_retreat"])
	if def_retreat > 0 and combat_retreat_units(hex_units(target_hx)).is_empty():
		def_retreat = 0
	if atk_retreat > 0 and combat_retreat_units(attacker_ids).is_empty():
		atk_retreat = 0
	def_retreat = profile.retreat_steps(weather, def_retreat) if def_retreat > 0 else 0
	atk_retreat = profile.retreat_steps(weather, atk_retreat) if atk_retreat > 0 else 0
	var detail := {
		"ok": true,
		"attack": atk,
		"defense": def,
		"odds": str(col["odds"]),
		"column": index,
		"shift": shift,
		"roll": roll,
		"roll_modifier": 0 if auto else strengths.modifier,
		"result": result,
		"target": target_hx,
		"overrun": is_overrun,
		"alternate": alternate,
		"attacker_ids": attacker_ids.duplicate(),
		"defender_ids": hex_units(target_hx),
		"atk_loss": atk_loss,
		"atk_retreat": atk_retreat,
		"def_loss": def_loss,
		"def_retreat": def_retreat,
	}
	_log("战斗 %s：攻 %.1f vs 防 %.1f，%s%s，骰 %s → %s" % [
		target_hx, atk, def, str(col["odds"]),
		("（地形左移%d）" % shift if shift != 0 else ""),
		("自动" if auto else (str(roll) if strengths.modifier == 0 else "%d%+d" % [roll, strengths.modifier])), result])
	fx_event.emit("combat", detail)
	return detail


## 按玩家决定执行战果。plan 可含：
##   def_/atk_loss_units：承担每一步损失的己方单位（缺省按 8.0a/b 自动挑）
##   def_/atk_steps：实际撤退格数（玩家可用 9.2 把部分格改判成损失）
##   def_/atk_paths：{uid: 逐格路径}（AI/模拟入口可省略）
##   advance_units：进入守方空出格的部队
func apply_combat(d: Dictionary, plan: Dictionary = {}) -> void:
	if not bool(d.get("ok", false)):
		return
	# 7.1：永远由防御方先结算其战果，攻方后结算。
	apply_combat_side(d, "def", plan)
	if not _retreat_resolution.is_empty():
		return
	apply_combat_side(d, "atk", plan)
	if bool(plan.get("skip_advance", false)):
		return
	if not retreat_loss_pending.is_empty():
		# 9.0b/9.0d：折损还没由拥有者派完，推进必须等折损落账后再做。
		return
	finish_combat_advance(d, plan.get("advance_units", d["attacker_ids"]))


func apply_combat_side(d: Dictionary, prefix: String, plan: Dictionary) -> void:
	if d.has("%s_steps_used" % prefix) or not _retreat_resolution.is_empty():
		return
	var ids: Array = d.get("defender_ids" if prefix == "def" else "attacker_ids", [])
	apply_combat_losses(d, prefix, plan)
	var retreat := int(d.get("%s_retreat" % prefix, 0))
	var steps := clampi(int(plan.get("%s_steps" % prefix, retreat)), 0, retreat)
	if steps > 0:
		var paths: Dictionary = plan.get("%s_paths" % prefix, {})
		var retreat_choice := bool(plan.get("%s_retreat_choice" % prefix,
			plan.get("retreat_loss_choice", false)))
		_retreat_group_to(ids, str(d.get("target", "")), steps, paths, [], retreat_choice)
	d["%s_steps_used" % prefix] = steps


func apply_combat_losses(d: Dictionary, prefix: String, plan: Dictionary) -> void:
	var marker := "%s_losses_applied" % prefix
	if bool(d.get(marker, false)):
		return
	var loss := int(d.get("%s_loss" % prefix, 0))
	var retreat := int(d.get("%s_retreat" % prefix, 0))
	var steps := clampi(int(plan.get("%s_steps" % prefix, retreat)), 0, retreat)
	var ids: Array = d.get("defender_ids" if prefix == "def" else "attacker_ids", [])
	_loss_on(ids, loss + retreat - steps, "defense" if prefix == "def" else "attack",
		plan.get("%s_loss_units" % prefix, []))
	d[marker] = true


func finish_combat_advance(d: Dictionary, ids: Array, advance_paths: Dictionary = {}) -> void:
	var target := str(d.get("target", ""))
	if not combat_allows_advance(target, d["attacker_ids"]) or not _retreat_resolution.is_empty():
		return
	if bool(d.get("overrun", false)):
		advance_after_combat(target, d["attacker_ids"], 1, true)
	elif int(d.get("atk_steps_used", 0)) == 0:
		advance_after_combat(target, ids, int(d.get("def_retreat", 0)), false, advance_paths)


## 结果串解析：A#/D# 丢步、r# 退格、d# 替代结果（INS 城市）。同一串可带攻守两段，
## 如 A1D1；替代结果启用时守方只取 d#，D# 与 r# 作废。
func parse_combat_result(result: String, alternate: bool = false) -> Dictionary:
	var out := {"atk_loss": 0, "atk_retreat": 0, "def_loss": 0, "def_retreat": 0,
		"alternate": false}
	if result == "" or result == "-":
		return out
	var re := RegEx.new()
	# # 步损可为 0 并被省略（罗斯托夫 CRT 印 Ar1 / Dr1：只退一格、不吃步损）。
	re.compile("([AD])(\\d*)(?:r(\\d+))?(?:d(\\d+))?")
	for m in re.search_all(result):
		var who := m.get_string(1)
		var loss_s := m.get_string(2)
		var loss := int(loss_s) if loss_s != "" else 0
		var retreat := int(m.get_string(3)) if m.get_string(3) != "" else 0
		var alt_step := m.get_string(4)
		if who == "A":
			out["atk_loss"] = int(out["atk_loss"]) + loss
			out["atk_retreat"] = maxi(int(out["atk_retreat"]), retreat)
		elif alternate:
			# APP8：替代口径下守方只吃 d#；本格若没印 d#，D# 与 r# 都不生效。
			out["alternate"] = true
			if alt_step != "":
				out["def_loss"] = int(out["def_loss"]) + int(alt_step)
		else:
			out["def_loss"] = int(out["def_loss"]) + loss
			out["def_retreat"] = maxi(int(out["def_retreat"]), retreat)
	return out


func apply_loss(ids: Array, count: int, kind: String) -> void:
	_loss_on(ids, count, kind, [])


func loss_capacity(uid: String) -> int:
	if not is_alive(uid):
		return 0
	if profile != null and profile.has_method("protected_from_combat_loss") \
			and profile.protected_from_combat_loss(self, uid):
		return 0
	return maxi(0, unit_steps(uid) - int(bool(unit_state[uid].get("step_loss", false))))


## 8.0a/b/c：首点选印刷战力最高者；已经在本场损过的单位等其余单位各损一点。
func loss_candidates(ids: Array, kind: String, assigned: Dictionary) -> Array:
	var available: Array = []
	var first_pass: Array = []
	for uid in ids:
		var taken := int(assigned.get(uid, 0))
		if taken >= loss_capacity(uid):
			continue
		available.append(uid)
		if taken == 0:
			first_pass.append(uid)
	if assigned.is_empty() and not available.is_empty():
		var strongest := -1
		for uid in available:
			strongest = maxi(strongest, _loss_rank(uid, kind))
		return available.filter(func(uid): return _loss_rank(uid, kind) == strongest)
	return first_pass if not first_pass.is_empty() else available


func _loss_on(ids: Array, count: int, kind: String, chosen: Array) -> void:
	var assigned := {}
	var remaining := chosen.duplicate()
	var order: Array = []
	for i in count:
		var legal := loss_candidates(ids, kind, assigned)
		if legal.is_empty():
			break
		var uid = legal[0]
		var picked := remaining.find_custom(func(candidate): return legal.has(candidate))
		if picked >= 0:
			uid = remaining.pop_at(picked)
		else:
			for candidate in legal:
				if _loss_rank(candidate, kind) > _loss_rank(uid, kind):
					uid = candidate
		assigned[uid] = int(assigned.get(uid, 0)) + 1
		order.append(uid)
	for uid in order:
		_step_loss_unit(uid)


func _loss_rank(uid: String, kind: String) -> int:
	return printed_attack(uid) if kind == "attack" else printed_defense(uid)


func _step_loss_unit(uid: String) -> void:
	if not is_alive(uid):
		return
	if unit_steps(uid) <= 1 or bool(unit_state[uid].get("step_loss", false)):
		eliminate_unit(uid)
		return
	unit_state[uid]["step_loss"] = true
	invalidate_zoc()
	_log("%s 减损（剩 1 步）" % unit_name(uid))


func eliminate_unit(uid: String) -> void:
	if not is_alive(uid):
		return
	var dead_hex := str(unit_state[uid].get("hex", ""))
	unit_state[uid]["eliminated"] = true
	unit_state[uid]["hex"] = ""
	fx_event.emit("eliminated", {"uid": uid, "hex": dead_hex, "side": unit_side(uid),
		"cause": _fx_elim_cause})
	invalidate_zoc()
	eliminated.append({
		"side": unit_side(uid),
		"id": uid,
		"name": unit_name(uid),
		"class": unit_class(uid),
		"steps": unit_steps(uid),
		"artillery": is_artillery(uid),
		"recon": is_recon(uid),
	})
	_log("%s 被消灭" % unit_name(uid))
	if profile != null:
		profile.on_unit_eliminated(self, uid)
	_sync_engineer_ferries()


func log_event(s: String) -> void:
	_log(s)


func is_entry_hex(hx: String) -> bool:
	return entry_hex_set.has(hx)


## 该格是否已有本回合增援到场、且仍在增援落点的已方单位。移动阶段点这种
## 增援堆叠默认不选任何单位，由玩家自己挑要离开的算子。
func has_reinforcement_arrival_at(hx: String, side: String = "") -> bool:
	for raw in hex_units(hx):
		var uid := str(raw)
		if not is_alive(uid) or is_exited(uid):
			continue
		if side != "" and unit_side(uid) != side:
			continue
		var st: Dictionary = unit_state.get(uid, {})
		if int(st.get("reinf_turn", -1)) == turn and str(st.get("reinf_hex", "")) == hx:
			return true
	return false


## 指定字母入场区（INS 印图 A–L）是否包含该格。
func entry_area_has_hex(area_id: String, hx: String) -> bool:
	return entry_area_hexes(area_id).has(hx)


func place_returning_unit(uid: String, side: String, areas: Array = []) -> String:
	## Generic entry-area placement used by a work's reconstruction hook.
	if not unit_defs.has(uid):
		return ""
	var hx := _find_entry_hex(side, uid, areas)
	if hx == "":
		return ""
	_place_unit(uid, hx, false)
	_log("%s 在第 %d 回合回到 %s" % [unit_name(uid), turn, hx])
	return hx


func _find_entry_hex(side: String, uid: String, areas: Array = [], from_hexes: Array = []) -> String:
	var pool: Array = []
	if not from_hexes.is_empty():
		for hx in from_hexes:
			if hexes.has(hx) and not pool.has(hx):
				pool.append(hx)
	else:
		for letter in entry_areas:
			if not areas.is_empty() and not areas.has(str(letter)):
				continue
			var area: Dictionary = entry_areas.get(letter, {})
			if str(area.get("side", "")) != side:
				continue
			for hx in entry_area_hexes(str(letter)):
				if hexes.has(hx) and not pool.has(hx):
					pool.append(hx)
	# Older scenarios without entry-area sides still fall back to supply sources.
	if pool.is_empty():
		pool = supply_sources(side)
	for hx in pool:
		if not enemy_units_at(hx, side).is_empty():
			continue
		if stack_count(hx, side) >= _stack_limit_at(hx, side):
			continue
		if terrain_mp_for(uid, hx) >= INF:
			continue
		return hx
	# 5.0c：入场格被敌方封死时，沿地图边缘在 10 格内另找一格。
	for hx in pool:
		for cand in hexes:
			if _map_edge_hex(cand) and HexGridScript.distance(cand, hx) <= 10:
				if not enemy_units_at(cand, side).is_empty():
					continue
				if terrain_mp_for(uid, cand) >= INF:
					continue
				if stack_count(cand, side) >= _stack_limit_at(cand, side):
					continue
				return cand
	# 5.0c：内陆入场格被封时，从该指定格起 5 格内任意格入场。
	for hx in pool:
		if _map_edge_hex(hx):
			continue
		for cand in hexes:
			if HexGridScript.distance(cand, hx) <= 5:
				if not enemy_units_at(cand, side).is_empty():
					continue
				if terrain_mp_for(uid, cand) >= INF:
					continue
				if stack_count(cand, side) >= _stack_limit_at(cand, side):
					continue
				return cand
	return ""


func _map_edge_hex(hx: String) -> bool:
	if not hexes.has(hx):
		return false
	var h: Dictionary = hexes[hx]
	if not bool(h.get("on_map", true)):
		return false
	var count := 0
	for nb in HexGridScript.neighbors(hx):
		if hexes.has(nb):
			count += 1
	return count < 6


func retreat_group(ids: Array, from_hx: String, steps: int, _kind: String = "defense",
		paths: Dictionary = {}, preferred_loss_units: Array = []) -> void:
	_retreat_group_to(ids, from_hx, steps, paths, preferred_loss_units)


func combat_retreat_units(ids: Array) -> Array:
	if profile != null and profile.has_method("retreating_units"):
		return profile.retreating_units(self, ids)
	return ids


## 9.0b/d：同一步沿同一格边一起撤退的单位共担该步 EZOC 折损。
func _retreat_group_to(ids: Array, from_hx: String, steps: int,
		paths: Dictionary, preferred_loss_units: Array = [], defer_loss: bool = false) -> void:
	if ids.is_empty() or steps <= 0 or not _retreat_resolution.is_empty():
		return
	ids = combat_retreat_units(ids)
	if ids.is_empty():
		return
	# 9.1b 的“初始格”是每个单位自己的出发格：守方是战斗目标格，攻方是各自
	# 发起攻击前所在的格。不能把 `from_hx`（通常是目标格）套给整个攻方。
	var origins := {}
	for uid in ids:
		var st: Dictionary = unit_state.get(uid, {})
		origins[str(uid)] = str(st.get("hex", from_hx))
	_retreat_resolution = {
		"ids": ids.duplicate(), "paths": paths.duplicate(true),
		"origin": from_hx, "origins": origins,
		"steps": steps, "step": 0, "side": unit_side(ids[0]),
		"preferred": preferred_loss_units.duplicate(), "defer": defer_loss,
	}
	_continue_retreat()


func retreat_remaining_steps() -> int:
	return int(_retreat_resolution.get("steps", 0)) - int(_retreat_resolution.get("step", 0))


## 单位本次撤退的初始格。撤退窗在提交前也能用：此时还没有 resolution，
## 单位仍停在出发格上；恢复/暂停后则从 resolution 里取。
func retreat_origin(uid: String) -> String:
	if not _retreat_resolution.is_empty():
		var origins: Dictionary = _retreat_resolution.get("origins", {})
		if origins.has(uid):
			return str(origins[uid])
		if _retreat_resolution.has("origin"):
			return str(_retreat_resolution["origin"])
	var st: Dictionary = unit_state.get(uid, {})
	return str(st.get("hex", ""))


## 减损翻面可能让原路径失效。拥有者补选从当前位置开始的剩余路径。
func resume_retreat(paths: Dictionary) -> void:
	if retreat_path_pending.is_empty():
		return
	var step := int(_retreat_resolution["step"])
	for uid in retreat_path_pending:
		var original: Array = _retreat_resolution["paths"].get(uid, [])
		var replacement: Array = paths.get(uid, [])
		_retreat_resolution["paths"][uid] = original.slice(0, step) + replacement
	retreat_path_pending.clear()
	_continue_retreat()


func _continue_retreat() -> void:
	if _retreat_resolution.is_empty() or not retreat_loss_pending.is_empty():
		return
	var side := str(_retreat_resolution["side"])
	var ids: Array = _retreat_resolution["ids"]
	var paths: Dictionary = _retreat_resolution["paths"]
	var defer := bool(_retreat_resolution["defer"])
	while retreat_remaining_steps() > 0 and not ids.is_empty():
		var step := int(_retreat_resolution["step"])
		var hops := {}
		var blocked := {}
		for uid in ids:
			if not is_alive(uid):
				continue
			var cur := str(unit_state[uid]["hex"])
			var options := retreat_next_hexes(uid, retreat_origin(str(uid)), cur)
			if options.is_empty():
				if not blocked.has(cur):
					blocked[cur] = []
				blocked[cur].append(uid)
				continue
			var route: Array = paths.get(uid, [])
			if step < route.size() and options.has(route[step]):
				hops[uid] = route[step]
			elif defer:
				retreat_path_pending.append(uid)
			else:
				hops[uid] = options[0]
				for nb in options:
					if not is_enemy_zoc(nb, side):
						hops[uid] = nb
						break
		if not retreat_path_pending.is_empty():
			return
		var ezoc := {}
		for uid in hops:
			var hop := str(hops[uid])
			var from := str(unit_state[uid]["hex"])
			var crossing := "%s>%s" % [from, hop]
			unit_state[uid]["hex"] = hop
			if phase == Phase.COMBAT:
				unit_state[uid]["defend_exempt"] = true
			set_control(hop, side)
			invalidate_zoc()
			_log("%s 撤退到 %s" % [unit_name(uid), hop])
			if profile != null:
				if profile.has_method("on_retreat_hop"):
					profile.on_retreat_hop(self, uid, from, hop)
				profile.on_unit_retreated(self, uid)
			if is_enemy_zoc(hop, side):
				if not ezoc.has(crossing):
					ezoc[crossing] = []
				ezoc[crossing].append(uid)
		var per_zoc := series.retreat_loss_per_zoc_hex() if series != null else 1
		for group in ezoc.values():
			_queue_retreat_loss(group, per_zoc)
		var per_blocked := series.retreat_loss_per_unfinished_hex() if series != null else 1
		for cur in blocked:
			var group: Array = []
			for uid in blocked[cur]:
				ids.erase(uid)
				if profile != null and profile.retreat_eliminates_unit(self, uid, cur,
						_retreat_outward_hexes(uid, cur, retreat_origin(str(uid)))):
					eliminate_unit(uid)
				else:
					group.append(uid)
			_queue_retreat_loss(group, retreat_remaining_steps() * per_blocked)
		_retreat_resolution["step"] = step + 1
		if not retreat_loss_pending.is_empty():
			return
	var retreated_ids: Array = (_retreat_resolution.get("ids", []) as Array).duplicate()
	_retreat_resolution.clear()
	_sync_engineer_ferries()
	# 4.0a：只检查因本次撤退而落脚的格；别处已有的超堆叠格不受这次撤退影响。
	var retreated_hexes: Dictionary = {}
	for uid in retreated_ids:
		var suid := str(uid)
		if is_alive(suid) and is_on_map(suid):
			retreated_hexes[str(unit_state[suid]["hex"])] = true
	if not retreated_hexes.is_empty():
		apply_overstack(side, "retreat", [], retreated_hexes.keys())


func _queue_retreat_loss(ids: Array, count: int) -> void:
	if count <= 0 or ids.is_empty():
		return
	if bool(_retreat_resolution["defer"]):
		retreat_loss_pending.append({"ids": ids, "count": count, "side": _retreat_resolution["side"]})
		return
	var order: Array = []
	for uid in _retreat_resolution["preferred"]:
		if ids.has(uid):
			order.append(uid)
	for uid in ids:
		for i in loss_capacity(uid):
			order.append(uid)
	_apply_retreat_loss_points(ids, count, order)


func _apply_retreat_loss_points(ids: Array, count: int, order: Array) -> int:
	for uid in order:
		if count <= 0:
			break
		if ids.has(uid) and is_alive(uid):
			_step_loss_unit(uid)
			count -= 1
	return count


## 9.0b/d：撤退折损由拥有者自由指定承担单位。
func apply_retreat_loss(order: Array) -> bool:
	if retreat_loss_pending.is_empty():
		return false
	var e: Dictionary = retreat_loss_pending[0]
	var ids: Array = e["ids"]
	var available := {}
	var required := 0
	for uid in ids:
		available[uid] = loss_capacity(uid)
		required += int(available[uid])
	required = mini(required, int(e["count"]))
	if order.size() != required:
		return false
	for uid in order:
		if int(available.get(uid, 0)) <= 0:
			return false
		available[uid] -= 1
	_apply_retreat_loss_points(ids, required, order)
	retreat_loss_pending.remove_at(0)
	_continue_retreat()
	return true


func _retreat_outward_hexes(uid: String, cur: String, origin: String, projection := {}) -> Array:
	var out: Array = []
	var distance := HexGridScript.distance(cur, origin)
	for nb in HexGridScript.neighbors(cur):
		if not hexes.has(nb) or is_exit_hex(nb):
			continue
		if HexGridScript.distance(nb, origin) <= distance:
			continue
		var occupied: bool = projection.occupied.has(nb) if not projection.is_empty() \
			else not enemy_units_at(nb, unit_side(uid)).is_empty()
		if occupied:
			continue
		out.append(nb)
	return out


## 9.0b/9.1：下一格须按正常移动可进入，每步远离原格。可为避开 EZOC 放宽补给方向。
func retreat_next_hexes(uid: String, origin: String, at: String = "", projection := {}) -> Array:
	if not is_alive(uid) or not _retreat_mobile(uid):
		return []
	var cur := str(unit_state[uid]["hex"]) if at == "" else at
	var side := unit_side(uid)
	var ferry_blocked := profile != null and profile.has_method("ferry_retreat_allowed") \
		and not bool(profile.ferry_retreat_allowed())
	var legal: Array = []
	var closer: Array = []
	var safe_closer := false
	var original_distance := _supply_dist(side, cur)
	var hostile: Dictionary = projection.zoc if not projection.is_empty() else zoc_hexes(other_side(side))
	for nb in _retreat_outward_hexes(uid, cur, origin, projection):
		if is_enclosed_hex(nb) or (ferry_blocked and _is_ferry_crossing(cur, nb)) \
				or not can_enter_for_zoc(uid, cur, nb):
			continue
		legal.append(nb)
		if original_distance > 0 and _supply_dist(side, nb) < original_distance:
			closer.append(nb)
			safe_closer = safe_closer or not hostile.has(nb)
	if closer.is_empty():
		return legal
	if not safe_closer:
		for nb in legal:
			if not closer.has(nb) and not hostile.has(nb):
				closer.append(nb)
	return closer


## 3.1e：MA 大于 0 才能用“总能走一格”；9.0b 的“移动中可进入”据此判断。
## 作品层可覆盖：AFB 守备队虽 MA 0 但专规允许正常撤退，FJ 将官可随部队撤退。
func _retreat_mobile(uid: String) -> bool:
	if profile != null and profile.has_method("can_retreat_unit"):
		return bool(profile.can_retreat_unit(self, uid))
	var d := unit_def(uid)
	return not bool(d.get("movement_na", false)) and str(d.get("movement", "")).to_lower() != "na"


func retreat_unit(uid: String, from_hx: String, steps: int) -> void:
	retreat_group([uid], from_hx, steps)


func retreat_destinations(ids: Array, _from_hx: String, steps: int) -> Array:
	if steps <= 0:
		return []
	var out := {}
	for uid in ids:
		if not is_alive(uid):
			continue
		var origin := str(unit_state[uid]["hex"])
		var frontier := {origin: true}
		for i in steps:
			var next := {}
			for hx in frontier:
				for nb in retreat_next_hexes(uid, origin, hx):
					next[nb] = true
			frontier = next
		out.merge(frontier)
	return out.keys()


func _supply_dist(side: String, hx: String) -> int:
	var best := 999
	for src in supply_sources(side):
		best = mini(best, HexGridScript.distance(str(src), hx))
	return 0 if best == 999 else best


func advance_after_combat(target_hx: String, attacker_ids: Array, retreat_steps: int = 1, overrun: bool = false, advance_paths: Dictionary = {}) -> void:
	if not _advance_resolution.is_empty() or not combat_allows_advance(target_hx, attacker_ids):
		return
	var candidates: Array = []
	for uid in attacker_ids:
		if not is_alive(uid) or not regular_combat_unit(uid):
			continue
		if _advance_ok(uid, str(unit_state[uid]["hex"]), target_hx):
			candidates.append(uid)
	if overrun:
		candidates.sort_custom(func(a, b): return effective_attack(a) > effective_attack(b))
	for uid in candidates:
		var path: Array = [target_hx]
		if retreat_steps > 1 and can_advance_multiple(uid):
			var chosen: Array = advance_paths.get(uid, [])
			path.append_array(chosen.slice(0, retreat_steps - 1))
		_advance_resolution.append({"uid": uid, "path": path})
	_continue_combat_advance()


## INS 3.2：一进待炸桥的端格就停。爆破决断后再校验并继续剩余的已选步骤。
func _continue_combat_advance() -> void:
	while not _advance_resolution.is_empty() and bridge_pending().is_empty():
		var advance: Dictionary = _advance_resolution[0]
		var uid := str(advance["uid"])
		var path: Array = advance["path"]
		if not is_alive(uid) or path.is_empty():
			_advance_resolution.pop_front()
			continue
		var cur := str(unit_state[uid]["hex"])
		var hx := str(path.pop_front())
		if _stops_at_prepared_span(unit_side(uid)) and prepared_span_at_edge(cur, hx):
			# 3.2：战后推进也先停在桥端，等德军决定爆不爆。
			path.push_front(hx)
			_bridge_note_enter(uid, cur)
			break
		if not _advance_ok(uid, cur, hx):
			_advance_resolution.pop_front()
			continue
		unit_state[uid]["hex"] = hx
		if profile != null and profile.has_method("on_unit_advanced"):
			profile.on_unit_advanced(self, uid, cur, hx)
		fx_event.emit("advance", {"uid": uid, "from": cur, "to": hx})
		set_control(hx, unit_side(uid))
		invalidate_zoc()
		_log("%s 战后推进进入 %s" % [unit_name(uid), hx])
		_bridge_note_enter(uid, hx)


func can_advance_multiple(uid: String) -> bool:
	return is_alive(uid) and bool(unit_def(uid).get("exploit", false)) \
		and not cannot_exploit(uid) and (profile == null or profile.exploitation_allowed(weather))


func combat_allows_advance(hx: String, attackers: Array) -> bool:
	# FJ 3.3：Ships can only be attacked by Air Barrages。只乘舰船的格对地面
	# 战斗来说不是“有守军”，战后也不应拦住地面推进；其余不能防御的单位
	# （POW 等）同理。作品没声明 `unit_defends` 时按全员可防御处理。
	var defenders := hex_units(hx).filter(func(uid):
		return profile == null or not profile.has_method("unit_defends") \
			or profile.unit_defends(self, uid))
	if defenders.is_empty():
		return true
	return profile != null and profile.has_method("may_advance_onto_defender") \
		and attackers.any(func(uid): return profile.may_advance_onto_defender(self, uid, hx))


## 10.0：玩家指定的推进落点是否合法（相邻、可进、不超堆叠、无敌军）。
func _advance_ok(uid: String, cur: String, to_hx: String) -> bool:
	if not hexes.has(to_hx) or HexGridScript.distance(cur, to_hx) != 1:
		return false
	if enemy_units_at(to_hx, unit_side(uid)).any(unit_blocks_movement) \
			and (not profile.has_method("may_advance_onto_defender") \
				or not profile.may_advance_onto_defender(self, uid, to_hx)):
		return false
	return _advance_terrain_ok(uid, cur, to_hx)


func can_advance_if_clear(uid: String, cur: String, to_hx: String) -> bool:
	if not hexes.has(to_hx) or HexGridScript.distance(cur, to_hx) != 1:
		return false
	return _advance_terrain_ok(uid, cur, to_hx)


func _advance_terrain_ok(uid: String, cur: String, to_hx: String) -> bool:
	if stack_count(to_hx, unit_side(uid)) >= _stack_limit_at(to_hx, unit_side(uid)):
		return false
	if is_enclosed_hex(to_hx) or _is_ferry_crossing(cur, to_hx) \
			or not can_enter_for_zoc(uid, cur, to_hx):
		return false
	return profile == null or (profile.move_step_allowed(self, uid, cur, to_hx)
		and profile.move_block_reason(self, uid, to_hx) == "")


func resolve_overrun(uid: String, target_hx: String, defer_combat: bool = false) -> Dictionary:
	if profile != null and not profile.unit_may_attack(self, uid):
		return {"ok": false, "reason": "该单位不能发起攻击/突袭（未解放、断补或超出本师空降单位 10 格）"}
	var bnd := profile.attack_block_reason(self, uid, target_hx) if profile != null else ""
	if bnd != "":
		return {"ok": false, "reason": bnd}
	if not overrun_targets_for(uid).has(target_hx):
		return {"ok": false, "reason": "该目标不能突袭"}
	var stack_key := overrun_stack_key(uid)
	# SCS 6.0b：单目标只出一个单位；目标格是堆叠才整叠上。无法参战的单位
	# 留在发起格，不付突袭花费，也不随推进（6.1b 只锁真正参战的堆叠）。
	var attackers: Array = overrun_attackers(uid, target_hx)
	if attackers.is_empty():
		return {"ok": false, "reason": "没有能参加突袭的单位"}
	stack_key = overrun_stack_key(uid, attackers)
	var entry := overrun_entry_cost(uid, target_hx)
	if entry >= INF:
		return {"ok": false, "reason": "目标格禁入"}
	var detail := roll_combat(target_hx, attackers, true)
	if not bool(detail.get("ok", false)):
		return detail
	# SCS 6.0/6.2a: pay the target-hex terrain cost plus 2 MP; overrun ends the
	# attacking units' regular movement regardless of the result.
	for x in attackers:
		if profile.has_method("repeat_overrun_unit") and profile.repeat_overrun_unit(self, x):
			var st: Dictionary = unit_state[x]
			st["mp_spent"] = float(st["mp_spent"]) + overrun_total_cost(x, target_hx)
			st["moved"] = true
			profile.record_repeated_overrun(self, x)
			continue
		if is_alive(x):
			unit_state[x]["mp_spent"] = effective_ma(x)
			unit_state[x]["moved"] = true
	overrun_targets[target_hx] = true
	overrun_stacks[stack_key] = true
	for x in attackers:
		overrun_units[str(x)] = true
	if not defer_combat:
		apply_combat(detail)
	detail["entry_cost"] = entry
	return detail


# ---------------------------------------------------------------- barrage
# SCS 1.8 has no barrage or air-strike system. These are thin delegates; the
# work service owns validation, counters and execution order.
func barrage_targets(uid: String) -> Array:
	return barrage.barrage_targets(self, uid) if barrage != null else []


## Target-first barrage flow: list all friendly artillery that can legally fire
## at this enemy hex. The UI selects a target first, then one of these units.
func barrage_units_for_target(target_hx: String, side: String) -> Array:
	var out: Array = []
	for uid in unit_state:
		if not is_alive(uid) or unit_side(uid) != side or not can_barrage(uid):
			continue
		if effective_barrage(uid) <= 0:
			continue
		if barrage_targets(uid).has(target_hx):
			out.append(uid)
	out.sort_custom(func(a, b): return effective_barrage(a) > effective_barrage(b))
	return out


func declare_barrage(target_hx: String, uids: Array, air_side: String = "") -> Dictionary:
	if barrage == null:
		return {"ok": false, "reason": "无炮击系统"}
	return barrage.declare_barrage(self, target_hx, uids, air_side)


## 1.6e：这一格在本阶段已经结算过炮击，不再接受新的炮击流程。
func barrage_spent(target_hx: String) -> bool:
	return barrage != null and int(barrage.counts.get(target_hx, 0)) > 0


## 1.10：同一格的火力要在结算第一发之前全部点名。只打空袭的格不会留下炮击
## 计数，但这一格同样算结算过，不该再补炮；还有没打完的空袭批次时仍算开着。
func barrage_hex_closed(target_hx: String) -> bool:
	if barrage_spent(target_hx):
		return true
	if barrage == null:
		return false
	if barrage.air_committed.has(target_hx):
		return false
	return barrage.air_targets_used.has(target_hx)


## 1.6e：这一格在本阶段已经交齐、可以结算的炮兵名单。
func barrage_declared(target_hx: String) -> Array:
	if barrage == null:
		return []
	return (barrage.declarations.get(target_hx, []) as Array).duplicate()


func resolve_barrage(uid: String, target_hx: String) -> Dictionary:
	if barrage == null:
		return {"ok": false, "reason": "无炮击系统"}
	_fx_elim_cause = "barrage"
	var res: Dictionary = barrage.resolve_barrage(self, uid, target_hx)
	_fx_elim_cause = ""
	if bool(res.get("ok", false)):
		fx_event.emit("barrage", {"uid": uid, "target": target_hx, "rating": effective_barrage(uid)})
	return res


## 1.10a：多单位同格时减损单位由玩家点选；这一步把点选结果落成减损/消灭。
func finish_step_loss(pending: Dictionary, uid: String) -> String:
	if barrage == null:
		return ""
	return barrage.finish_step_loss(self, pending, uid)


func air_targets(side: String) -> Array:
	return barrage.air_targets(self, side) if barrage != null else []


## 单格查询：这一格现在还能不能再点名空袭（省掉重建整张目标表）。
func air_can_name(side: String, target_hx: String) -> bool:
	return barrage.air_can_name(self, side, target_hx) if barrage != null else false


func resolve_air_strike(side: String, target_hx: String) -> Dictionary:
	if barrage == null:
		return {"ok": false, "reason": "无空袭系统"}
	_fx_elim_cause = "air_strike"
	var res: Dictionary = barrage.resolve_air_strike(self, side, target_hx)
	_fx_elim_cause = ""
	if bool(res.get("ok", false)):
		fx_event.emit("air_strike", {"side": side, "target": target_hx, "result": res})
	return res


func air_remaining(side: String) -> int:
	return barrage.air_remaining(self, side) if barrage != null else 0


## 1.9: name every Air Strike that will hit this hex before resolving the first.
func declare_air_strike(side: String, target_hx: String, count: int,
		as_breakdown: bool = false) -> Dictionary:
	if barrage == null:
		return {"ok": false, "reason": "无空袭系统"}
	return barrage.declare_air_strike(self, side, target_hx, count, as_breakdown)


func air_committed_left(hx: String) -> int:
	return barrage.air_committed_left(hx) if barrage != null else 0


func air_committed_breakdown(hx: String) -> bool:
	return barrage.air_committed_breakdown(hx) if barrage != null else false


func air_pending_hexes() -> Array:
	return barrage.air_pending_hexes() if barrage != null else []


## 1.9b: at the air-strike roll the player names how many regular strikes become
## breakdown counters (each split strike yields two breakdowns).
func declare_air_split(side: String, count: int) -> Dictionary:
	if barrage == null:
		return {"ok": false, "reason": "无空袭系统"}
	return barrage.declare_air_split(self, side, count)


func air_split_max(side: String) -> int:
	return barrage.air_split_max(self, side) if barrage != null else 0


func air_split_of(side: String) -> int:
	return barrage.air_split_of(side) if barrage != null else 0


func air_regular_left(side: String) -> int:
	return barrage.air_regular_left(self, side) if barrage != null else 0


func air_breakdown_left(side: String) -> int:
	return barrage.air_breakdown_left(self, side) if barrage != null else 0


## 1.9b: breakdown counters still available this turn (0 when the work has none).
func air_breakdown_remaining(side: String) -> int:
	return barrage.air_breakdown_remaining(self, side) if barrage != null else 0


func artillery_cap_for(side: String) -> int:
	return barrage.artillery_cap_for(side) if barrage != null else 0


# ---------------------------------------------------------------- off-map artillery (INS-2.5)
## 没有离图炮兵池的作品一律返回空，UI 就自然不显示入口。
func offmap_units(side: String) -> Array:
	return offmap.list_for(self, side) if offmap != null else []


func offmap_targets(uid: String) -> Array:
	return offmap.targets(self, uid) if offmap != null else []


func offmap_fire(uid: String, target_hx: String) -> Dictionary:
	if offmap == null:
		return {"ok": false, "reason": "没有离图炮兵"}
	_fx_elim_cause = "barrage"
	var res: Dictionary = offmap.fire(self, uid, target_hx)
	_fx_elim_cause = ""
	if bool(res.get("ok", false)):
		var u: Dictionary = offmap.find(uid)
		fx_event.emit("barrage", {"uid": uid, "target": target_hx,
			"rating": int(res.get("rating", 0)), "offmap": true,
			"group": str(u.get("group", "")), "side": str(u.get("side", ""))})
	return res


func offmap_hexrow_of(hx: String) -> int:
	return offmap.hexrow_of(hx) if offmap != null else -1


## 旧名保留：返回值就是 hex id 第一段（规则书的 hexrow），不是第二段的 row。
func offmap_row_of(hx: String) -> int:
	return offmap_hexrow_of(hx)


func offmap_units_for_target(hx: String, side: String) -> Array:
	return offmap.guns_for(self, hx, side) if offmap != null else []


func offmap_coverage(side: String) -> Array:
	return offmap.coverage(self, side) if offmap != null else []


# ---------------------------------------------------------------- ammunition / air drop
## 1.8b 弹药池。没有池的作品返回 -1（不限），因此旧作品不需要改调用点。
func ammo_points(pool: String) -> int:
	if pool == "":
		return -1
	return int(ammo.get(pool, -1))


## 往池里加点（剧本补弹、黄色炮兵随落地到弹都用它）；无限池不加数，返回 0。
func add_ammo(pool: String, n: int) -> int:
	if pool == "" or n == 0:
		return 0
	var cur := int(ammo.get(pool, 0))
	if cur < 0:
		return 0
	ammo[pool] = cur + n
	return n


func ammo_is_unlimited(pool: String) -> bool:
	return ammo_points(pool) < 0


## 作品层可覆写「这一门炮当前不计弹药」（INS 1.8b：能用 XXX 军补给线追溯的
## 炮兵弹药无限，开火不扣点）。没有该钩子时照旧按池子算。
func ammo_is_free_for(uid: String) -> bool:
	if profile == null or not profile.has_method("ammo_unlimited_for"):
		return false
	return bool(profile.ammo_unlimited_for(self, uid))


## 作品层可覆写「这一门炮此刻禁止开火」（INS：会师后的空降炮兵一旦脱离 XXX
## 补给线，就不能再回头用 DZ 弹药池）。没有该钩子时一律不禁止。
func ammo_forbidden_for(uid: String) -> bool:
	if profile == null or not profile.has_method("ammo_forbidden_for"):
		return false
	return bool(profile.ammo_forbidden_for(self, uid))


func ammo_can_fire(uid: String) -> bool:
	if not unit_defs.has(uid):
		return false
	var d: Dictionary = unit_def(uid)
	if ammo_forbidden_for(uid):
		return false
	var pool := str(d.get("ammo_pool", ""))
	if is_oos(uid):
		return bool(d.get("ammo_required", false)) and not ammo_is_free_for(uid) \
			and pool != "" and ammo_points(pool) > 0
	if not bool(d.get("ammo_required", false)):
		return true
	if ammo_is_free_for(uid):
		return true
	return pool == "" or ammo_points(pool) != 0


func consume_ammo(uid: String) -> bool:
	if not ammo_can_fire(uid):
		return false
	if ammo_is_free_for(uid):
		return true
	var pool := str(unit_def(uid).get("ammo_pool", ""))
	if pool == "":
		return true
	var left := ammo_points(pool)
	if left < 0:
		return true
	if left <= 0:
		return false
	ammo[pool] = left - 1
	return true


## 师/旅名给提示语用（弹药点、空投提示）。
func _side_division_label(division: String) -> String:
	if profile != null:
		var lab := str(profile.division_label(division))
		if lab != "":
			return lab
	if division == "":
		return "该编成"
	return division


## Top-bar readout: 池名与顺序由作品给；core 只把点数读出来。
func ammo_text(side: String) -> String:
	if profile == null:
		return ""
	var pools: Array = profile.ammo_pools(side)
	if pools.is_empty():
		return ""
	var parts: Array = []
	for key in pools:
		var pool := str(key)
		if not ammo.has(pool):
			continue
		var n := ammo_points(pool)
		parts.append("∞" if n < 0 else str(n))
	return "/".join(parts) if not parts.is_empty() else "–"


## 顶栏弹药分段：作品层可给标题、分段颜色与提示；空字典回退到 ammo_text。
func ammo_readout(side: String) -> Dictionary:
	if profile == null or not profile.has_method("ammo_readout"):
		return {}
	var view = profile.ammo_readout(self, side)
	if view is Dictionary:
		return view
	return {}


func resolve_air_drop(uid: String, dz_hex: String, dir_roll: int, dist_roll: int,
		loss_roll: int, is_glider: bool = false, adjust_dir: String = "",
		adjust_hex: String = "") -> Dictionary:
	if airdrop_mod == null:
		return {"ok": false, "reason": "无空降规则"}
	return airdrop_mod.resolve_air_drop(uid, dz_hex, dir_roll, dist_roll,
		loss_roll, is_glider, adjust_dir, adjust_hex)


# ---------------------------------------------------------------- supply / cleanup
func supply_sources(side: String) -> Array:
	if profile == null:
		return []
	return profile.supply_sources_with_state(hexes, side, self)


## Hexes the side can trace supply to (sources included). Shared by the supply
## phase and the board's supply overlay, so both use one tracing rule.
func supply_map(side: String) -> Dictionary:
	if profile != null:
		var custom: Dictionary = profile.supply_map_for(self, side)
		if not custom.is_empty() or profile.has_unit_supply_override():
			return custom
	# 补给网一次 BFS 在 11k 格地图上要几百毫秒；同一个状态版本里补给阶段、
	# 补给图层和逐单位判定会反复问同一答案，缓存起来。版本号兜底，任何
	# 状态变化都不会拿到旧图。
	var cache_key := "core_supply:%s:%d" % [side, state_revision]
	if _supply_cache.has(cache_key):
		var cached: Dictionary = _supply_cache[cache_key]
		return cached
	var sources := supply_sources(side)
	var enemy := other_side(side)
	var ezoc := zoc_hexes(enemy)
	var zoc_blocks := series == null or series.zoc_blocks_supply()
	var reachable := {}
	var queue: Array = []
	for s in sources:
		if hexes.has(s) and enemy_units_at(s, side).is_empty() \
				and (not zoc_blocks or not ezoc.has(s) or not hex_units_side(s, side).is_empty()):
			reachable[s] = true
			queue.append(s)
	while not queue.is_empty():
		var cur: String = queue.pop_front()
		for nb in _nb_list.get(cur, []):
			if reachable.has(nb) or not hexes.has(nb):
				continue
			if not enemy_units_at(nb, side).is_empty():
				continue
			if zoc_blocks and ezoc.has(nb) and hex_units_side(nb, side).is_empty():
				continue
			if not can_enter_for_zoc("", cur, nb, side):
				continue
			reachable[nb] = true
			queue.append(nb)
	_supply_cache[cache_key] = reachable
	return reachable


func compute_supply(side: String) -> void:
	if profile != null and not profile.supply_rules_ready(side):
		for uid in unit_state:
			if is_alive(uid) and unit_side(uid) == side and not is_exited(uid):
				unit_state[uid]["oos"] = false
		invalidate_zoc()
		_log("%s 补给：入场区/DZ 尚未放置，跳过断补判定" % side_name(side))
		return
	var reachable := supply_map(side)
	var oos := 0
	for uid in unit_state:
		# 出图单位状态冻结，且不计入场上通补/断补统计。
		if not is_on_map(uid) or unit_side(uid) != side:
			continue
		var ok := reachable.has(str(unit_state[uid]["hex"]))
		if profile != null and profile.has_unit_supply_override():
			ok = profile.unit_in_supply(self, uid)
		if profile != null and profile.has_method("unit_supply_exempt") and profile.unit_supply_exempt(self, uid):
			ok = true
		unit_state[uid]["oos"] = not ok
		if not ok:
			oos += 1
	invalidate_zoc()
	_log("%s 补给检查：%d 个单位断补" % [side_name(side), oos])


func clear_dg(side: String) -> void:
	for uid in unit_state:
		if not is_on_map(uid) or unit_side(uid) != side:
			continue
		unit_state[uid]["dg"] = false
	invalidate_zoc()


func cleanup(side: String) -> void:
	var dg := 0
	for uid in unit_state:
		if is_on_map(uid) and unit_side(uid) == side and bool(unit_state[uid].get("dg", false)):
			dg += 1
	if profile != null:
		profile.on_cleanup(self, side)
	# Overstack is resolved at phase end (SCS 4.0a); cleanup only handles DG here.
	var dg_after := 0
	for uid in unit_state:
		if is_on_map(uid) and unit_side(uid) == side and bool(unit_state[uid].get("dg", false)):
			dg_after += 1
	var removed := dg - dg_after
	if removed > 0:
		notice = "%s 清理：解除 %d 枚 DG" % [side_name(side), removed]
	_log("%s 清理：DG 与超堆叠按本作规则处理" % side_name(side))


func apply_overstack_at(hx: String) -> void:
	for side in profile.side_ids():
		var ids := hex_units_side(hx, str(side))
		_apply_overstack_ids(str(side), ids, "combat")


## Evacuated and withdrawn counters retain their state for scoring. Their
## empty position is not a hex, including at the final stacking check.
func _occupied_stacks(side: String) -> Dictionary:
	var by_hex := {}
	for uid in unit_state:
		if not is_alive(uid) or unit_side(uid) != side:
			continue
		var hx := str(unit_state[uid]["hex"])
		if hx != "":
			by_hex.get_or_add(hx, []).append(uid)
	return by_hex


func apply_overstack(side: String, context: String, chosen: Array = [],
		only_hexes: Array = []) -> Dictionary:
	var by_hex := _occupied_stacks(side)
	var out := {"ok": true, "pending_hexes": []}
	for hx in by_hex:
		var shx := str(hx)
		if not only_hexes.is_empty() and not only_hexes.has(shx):
			continue
		if context != "retreat" and _is_overstack_deferred(side, shx, context):
			continue
		var r := _apply_overstack_ids(side, by_hex[hx], context, chosen, false, shx)
		if bool(r.get("pending", false)):
			out["ok"] = false
			(out["pending_hexes"] as Array).append(shx)
	return out


## 4.0a：延后只作用于撤退的单位，到“该方下一个移动阶段末”放行。
## 不能写死 turn+1：先手回合里后手撤退时，后手的移动阶段就在同一游戏回合。
func _next_friendly_movement_turn(side: String) -> int:
	if side == active_side:
		return turn + 1
	# 对手正在先手回合行动：后手尚未进行自己的回合，移动阶段还轮得到。
	if first_side != "" and active_side == first_side:
		return turn
	return turn + 1


func _is_overstack_deferred(side: String, hx: String, context: String) -> bool:
	var by_uid: Dictionary = overstack_deferred.get(side, {})
	if by_uid.is_empty():
		return false
	var active := false
	var expire_at_movement := context == "phase" and phase_key() == "movement"
	for uid in hex_units_side(hx, side):
		var suid := str(uid)
		if not by_uid.has(suid):
			continue
		var until_turn := int(by_uid[suid])
		if turn > until_turn:
			by_uid.erase(suid)
		elif turn < until_turn:
			active = true
		elif expire_at_movement:
			by_uid.erase(suid)
		else:
			active = true
	if by_uid.is_empty():
		overstack_deferred.erase(side)
	return active


func _mark_overstack_deferred(side: String, hx: String, only_ids: Array = []) -> void:
	var by_uid: Dictionary = overstack_deferred.get_or_add(side, {})
	var until_turn := _next_friendly_movement_turn(side)
	var ids: Array = only_ids if not only_ids.is_empty() else hex_units_side(hx, side)
	for uid in ids:
		var suid := str(uid)
		if unit_state.has(suid) and is_alive(suid) and unit_side(suid) == side:
			by_uid[suid] = until_turn


func _clear_overstack_deferred(side: String, hx: String) -> void:
	var by_uid: Dictionary = overstack_deferred.get(side, {})
	if by_uid.is_empty():
		return
	for uid in hex_units_side(hx, side):
		by_uid.erase(str(uid))
	if by_uid.is_empty():
		overstack_deferred.erase(side)


func _prune_deferred_overstack() -> void:
	for side in overstack_deferred.keys():
		var sside := str(side)
		var by_uid: Dictionary = overstack_deferred[side]
		for uid in by_uid.keys():
			var suid := str(uid)
			if not unit_state.has(suid) or not is_alive(suid) or is_exited(suid) \
					or unit_side(suid) != sside \
					or str(unit_state[suid].get("hex", "")) == "" \
					or turn > int(by_uid[uid]):
				by_uid.erase(uid)
		if by_uid.is_empty():
			overstack_deferred.erase(side)


## 旧档是 {side: {hex: until_turn}}；读档时换成按当前该格单位记录。
func _normalize_overstack_deferred() -> void:
	for side in overstack_deferred.keys():
		var raw = overstack_deferred[side]
		if not (raw is Dictionary):
			overstack_deferred.erase(side)
			continue
		var conv: Dictionary = {}
		for key in (raw as Dictionary).keys():
			var skey := str(key)
			var until_turn := int(raw[key])
			if unit_state.has(skey):
				conv[skey] = until_turn
			else:
				for uid in hex_units_side(skey, str(side)):
					conv[str(uid)] = until_turn
		if conv.is_empty():
			overstack_deferred.erase(side)
		else:
			overstack_deferred[side] = conv


## 旧存档迁移：旧版会把撤退超堆叠当 destroy 排进 pending，或者把 FJ/AFB/INS
## 的回合末检查当成合法检查。这里按新契约把旧 pending 收口一次，避免读档后
## 卡在“窗口不弹、阶段也结束不了”的状态。
func _migrate_overstack_state() -> void:
	if profile == null or overstack_pending.is_empty():
		return
	var kept: Array = []
	for raw in overstack_pending:
		if not (raw is Dictionary):
			continue
		var e: Dictionary = raw
		var ctx := str(e.get("context", "phase"))
		var side := str(e.get("side", ""))
		var hx := str(e.get("hex", ""))
		var ids: Array = e.get("ids", [])
		if ctx == "end" and not profile.overstack_check_turn_end():
			continue
		if ctx == "phase":
			var phases: Array = profile.overstack_check_phases(side)
			if not phases.is_empty() and not phases.has(phase_key()):
				continue
		var effect := profile.overstack_effect(ctx)
		if effect == "none":
			continue
		if effect == "defer":
			_mark_overstack_deferred(side, hx)
			continue
		if effect == "dg" or effect == "dg_defer":
			for uid in ids:
				if is_alive(str(uid)):
					unit_state[str(uid)]["dg"] = true
			invalidate_zoc()
			if effect == "dg_defer":
				_mark_overstack_deferred(side, hx)
			continue
		kept.append(e)
	overstack_pending = kept


## 4.0a：外壳点“结束阶段”前用它决定要不要开选择窗。只读——不消灭、不登记。
## 查不查这一阶段、效果是不是 destroy，都由作品声明决定（`overstack_check_phases`
## 与 `overstack_effect`），外壳不再自己判。
func overstack_owner_picks(side: String, context: String = "phase") -> Array:
	var out: Array = []
	if profile == null:
		return out
	if context == "phase":
		var phases: Array = profile.overstack_check_phases(side)
		if not phases.is_empty() and not phases.has(phase_key()):
			return out
	if str(profile.overstack_effect(context)) != "destroy":
		return out
	var by_hex := _occupied_stacks(side)
	for hx in by_hex:
		if _is_overstack_deferred(side, str(hx), context):
			continue
		var ids := _stacking_units(by_hex[hx])
		var limit := _stack_limit_at(hx, side)
		if ids.size() > limit:
			out.append({"side": side, "hex": hx, "ids": ids,
				"excess": ids.size() - limit, "context": context})
	out.sort_custom(func(a, b): return str(a["hex"]) < str(b["hex"]))
	return out


## 4.0a：超出堆叠上限要消灭哪几个由拥有者玩家自己选。chosen 必须是拥有者
## 点的单位；没给够就只登记待选并停住阶段，不按堆叠顺序替玩家消灭。
func _apply_overstack_ids(side: String, ids: Array, context: String,
		chosen: Array = [], resolving: bool = false, hx_hint: String = "") -> Dictionary:
	if ids.is_empty():
		return {}
	# 锚格优先用调用方给的格（`apply_overstack` 逐格调、待选结算按清单登记的格），
	# 给不出时退回清单里第一个还有位置的单位；头一枚可能已经不在图上。
	var hx := hx_hint
	if hx == "":
		for uid in ids:
			var suid := str(uid)
			if unit_state.has(suid) and str(unit_state[suid].get("hex", "")) != "":
				hx = str(unit_state[suid]["hex"])
				break
	if hx == "":
		return {"ok": true}
	if context != "retreat" and _is_overstack_deferred(side, hx, context):
		return {"ok": true}
	# 待选清单里可能留着已经不在图上/已被消灭的 id（读档、联机镜像、窗口开着时
	# 别处结算）。先按“还在这一格且活着”收一遍，否则表里的死单位会把超额数撑大，
	# 拥有者（或 AI）怎么选都凑不够，阶段永远停住。
	var live: Array = []
	for uid in ids:
		var suid := str(uid)
		if not unit_state.has(suid) or not is_alive(suid):
			continue
		if str(unit_state[suid].get("hex", "")) != hx:
			continue
		live.append(suid)
	ids = live
	if ids.is_empty():
		_drop_overstack_pending(hx, side)
		return {"ok": true, "eliminated": []}
	ids = _stacking_units(ids)
	var limit := _stack_limit_at(hx, side)
	if ids.size() <= limit:
		_clear_overstack_deferred(side, hx)
		_drop_overstack_pending(hx, side)
		return {"ok": true, "eliminated": []}
	var effect := profile.overstack_effect(context)
	if effect == "none":
		_clear_overstack_deferred(side, hx)
		_drop_overstack_pending(hx, side)
		return {"ok": true, "eliminated": []}
	if effect == "defer":
		_mark_overstack_deferred(side, hx, ids)
		_drop_overstack_pending(hx, side)
		_log("%s 在 %s 超堆叠（%d），按 4.0a 延到下一个移动阶段末" % [
			side_name(side), hx, ids.size()])
		return {"ok": true, "deferred": true}
	if effect == "dg_defer":
		_clear_overstack_deferred(side, hx)
		for uid in ids:
			unit_state[uid]["dg"] = true
		invalidate_zoc()
		_mark_overstack_deferred(side, hx, ids)
		_drop_overstack_pending(hx, side)
		_log("%s 在 %s 超堆叠（%d），整堆 DG；按 4.0a 延到下一个移动阶段末" % [
			side_name(side), hx, ids.size()])
		return {"ok": true, "dg": true, "deferred": true}
	if effect == "dg":
		_clear_overstack_deferred(side, hx)
		for uid in ids:
			unit_state[uid]["dg"] = true
		invalidate_zoc()
		_drop_overstack_pending(hx, side)
		_log("%s 在 %s 超堆叠（%d），整堆 DG" % [side_name(side), hx, ids.size()])
		return {"ok": true, "dg": true}
	if effect == "destroy":
		_clear_overstack_deferred(side, hx)
		var excess := ids.size() - limit
		var doomed: Array = []
		for uid in chosen:
			if doomed.size() >= excess:
				break
			if ids.has(str(uid)) and is_alive(str(uid)):
				doomed.append(str(uid))
		if doomed.size() < excess:
			if resolving:
				return {"ok": false, "reason": "需要正好选出 %d 个超额单位" % excess}
			_queue_overstack_choice(side, hx, ids, excess, context)
			_log("%s 在 %s 超堆叠（%d），等拥有者选择消灭 %d 个" % [
				side_name(side), hx, ids.size(), excess])
			return {"ok": false, "pending": true, "hex": hx}
		for uid in doomed:
			eliminate_unit(uid)
		_drop_overstack_pending(hx, side)
		_log("%s 在 %s 超堆叠（%d），消灭 %d 个超额单位" % [
			side_name(side), hx, ids.size(), excess])
		return {"ok": true, "eliminated": doomed}
	push_error("Unknown overstack effect: " + effect)
	return {"ok": false, "reason": "未知超堆叠效果"}


## 把待选登记进队列；同一格重复检查只更新，不叠加。
func _queue_overstack_choice(side: String, hx: String, ids: Array,
		excess: int, context: String) -> void:
	for e in overstack_pending:
		if str(e.get("side", "")) == side and str(e.get("hex", "")) == hx:
			e["ids"] = ids.duplicate()
			e["excess"] = excess
			e["context"] = context
			return
	overstack_pending.append({"side": side, "hex": hx, "ids": ids.duplicate(),
		"excess": excess, "context": context})


func _drop_overstack_pending(hx: String, side: String) -> void:
	var keep: Array = []
	for e in overstack_pending:
		if str(e.get("side", "")) == side and str(e.get("hex", "")) == hx:
			continue
		keep.append(e)
	overstack_pending = keep


## 待选清单登记的格与超额数可能已经过期：窗口开着时别处结算掉了单位、读档、联机
## 镜像整格搬家。按当前盘面重算一次——已经合规的格从清单里撤掉，剩下的按“还活着
## 且确实占堆叠”的单位重算 ids 与 excess，免得拥有者（人类或 AI）被迫按过期数目
## 挑选，选多少都凑不够而永久停住阶段。
func _refresh_overstack_pending() -> void:
	if overstack_pending.is_empty():
		return
	var by_side := {}
	var kept: Array = []
	for raw in overstack_pending:
		if not (raw is Dictionary):
			continue
		var e: Dictionary = raw
		var side := str(e.get("side", ""))
		var hx := str(e.get("hex", ""))
		if side == "" or hx == "":
			continue
		if not by_side.has(side):
			by_side[side] = _occupied_stacks(side)
		var stacks: Dictionary = by_side[side]
		var ids := _stacking_units(stacks.get(hx, []))
		var limit := _stack_limit_at(hx, side)
		var excess := ids.size() - limit
		if excess <= 0:
			continue
		e["ids"] = ids
		e["excess"] = excess
		kept.append(e)
	overstack_pending = kept


## 拥有者选完之后调这里：只处理这一格的待选。
func resolve_overstack_choice(hx: String, side: String, chosen: Array) -> Dictionary:
	_refresh_overstack_pending()
	var entry: Dictionary = {}
	for e in overstack_pending:
		if str(e.get("side", "")) == side and str(e.get("hex", "")) == hx:
			entry = e
			break
	if entry.is_empty():
		return {"ok": false, "reason": "没有待选的超堆叠格"}
	var r := _apply_overstack_ids(side, entry.get("ids", []),
		str(entry.get("context", "phase")), chosen, true, hx)
	return r


func has_overstack_pending(side: String = "") -> bool:
	if overstack_pending.is_empty():
		return false
	_refresh_overstack_pending()
	if side == "":
		return not overstack_pending.is_empty()
	for e in overstack_pending:
		if str(e.get("side", "")) == side:
			return true
	return false


func overstack_entries(side: String) -> Array:
	_refresh_overstack_pending()
	var out: Array = []
	for e in overstack_pending:
		if str(e.get("side", "")) == side:
			out.append(e)
	return out


# ---------------------------------------------------------------- VP
func compute_vp() -> Dictionary:
	## VP is work victory rules, not SCS 1.8; the profile computes it.
	if profile == null:
		return {"vp": 0, "details": []}
	return profile.compute_vp(self)


func vp_summary() -> String:
	if not game_over:
		return "进行中"
	var r := compute_vp()
	var level := str(r.get("result", ""))
	if r.has("summary"):
		return str(r["summary"]) + (" → " + level if level != "" else "")
	var victory = scenario.get("victory", {})
	var thresholds: Array = victory.get("thresholds", []) if victory is Dictionary else []
	if thresholds.is_empty() and victory is Dictionary:
		thresholds = victory.get("levels", [])
	for t in thresholds:
		if not t is Dictionary:
			continue
		if t.has("min"):
			if int(r["vp"]) >= int(t.get("min", -999)) and int(r["vp"]) <= int(t.get("max", 999)):
				level = str(t.get("text", ""))
				break
		elif int(r["vp"]) <= int(t.get("max", 999)):
			level = str(t.get("text", ""))
			break
	if level == "" and profile != null:
		if bool(r.get("allied_win", false)):
			level = side_name(profile.objective_side()) + "胜利"
		elif bool(r.get("german_win", false)):
			level = side_name(other_side(profile.objective_side())) + "胜利"
	var text := "VP %d" % r["vp"]
	if not r["details"].is_empty():
		text += "（%s）" % "，".join(r["details"])
	if level != "":
		text += " → " + level
	return text


# ---------------------------------------------------------------- 1.1 / 1.8 rolls
## ROS 1.1：双方各掷 1 骰（晴天德军 +1），高者先动；差额就是先手方本回合的空袭
## 标记数（上限 3）；平手沿用上回合先手、双方都无空袭。
func _roll_initiative() -> void:
	if profile == null or not profile.rolls_initiative():
		return
	var sides: Array = profile.side_ids()
	if sides.size() < 2:
		return
	var rolls := {}
	for side in sides:
		rolls[str(side)] = initiative_rng.randi_range(1, 6) \
			+ int(profile.initiative_german_bonus(weather, str(side)))
	last_initiative = rolls
	var s1 := str(sides[0])
	var s2 := str(sides[1])
	var r1 := int(rolls[s1])
	var r2 := int(rolls[s2])
	if barrage != null:
		for side in sides:
			barrage.air_available[str(side)] = 0
	if r1 == r2:
		_log("先手：%s %d / %s %d 平手，%s 保持先手，双方均无空袭。" % [
			side_name(s1), r1, side_name(s2), r2, side_name(first_side)])
		return
	var winner := s1 if r1 > r2 else s2
	var diff := absi(r1 - r2)
	var cap := int(profile.initiative_air_max())
	if cap > 0:
		diff = mini(diff, cap)
	first_side = winner
	if barrage != null:
		barrage.air_available[winner] = diff
	_log("先手：%s %d / %s %d → %s 先动，空袭 %d。" % [
		side_name(s1), r1, side_name(s2), r2, side_name(winner), diff])


## ROS 1.8：只有图上带括号数字的回合要掷天气；落段内才切换，否则维持。
func _roll_weather() -> void:
	if profile == null or not profile.rolls_weather():
		return
	if bool(scenario.get("weatherAutomatic", false)):
		return
	var entry: Dictionary = profile.weather_roll_for(turn)
	if entry.is_empty():
		return
	var roll := weather_rng.randi_range(1, 6)
	var lo := int(entry.get("min", 1))
	var hi := int(entry.get("max", 6))
	if roll >= lo and roll <= hi:
		weather = str(entry.get("state", weather))
		_log("1.8 天气：第 %d 回合骰 %d（%d-%d）→ 转为%s" % [turn, roll, lo, hi, weather_name()])
	else:
		_log("1.8 天气：第 %d 回合骰 %d（需 %d-%d）→ 维持%s" % [turn, roll, lo, hi, weather_name()])


# ---------------------------------------------------------------- 1.11 air strikes
## 每方在自己的增援阶段掷骰定本回合空袭次数：盟军 2 骰、德军 1 骰，
## 上限取计数器上限（10 / 5）。剧本可改骰数或除以 2/3，也可只允许一方掷骰；
## 走独立的骰流，不动主骰序。
func _roll_air_strikes(side: String) -> void:
	if profile == null or barrage == null:
		return
	if not profile.air_strike_rolls_per_turn():
		return
	if not profile.air_strike_side_allowed(side):
		barrage.air_available[side] = 0
		barrage.air_used[side] = 0
		_log("1.11：%s 本剧本不允许掷空袭骰，本回合空袭 0 次。" % side_name(side))
		state_revision += 1
		return
	var dice := int(profile.air_strike_dice(side))
	if dice <= 0:
		return
	var raw_total := 0
	for i in dice:
		raw_total += air_rng.randi_range(1, 6)
	var divisor := maxi(1, int(profile.air_strike_divisor(side)))
	var total := int(floor(float(raw_total) / float(divisor)))
	var cap := int(profile.air_strike_max(side))
	if cap > 0:
		total = mini(total, cap)
	barrage.air_available[side] = total
	barrage.air_used[side] = 0
	_log("1.11：%s 本回合空袭 %d 次（%d 骰 = %d，除以 %d，上限 %d）。" % [
		side_name(side), total, dice, raw_total, divisor, cap])
	state_revision += 1


# ---------------------------------------------------------------- 3.2 桥梁
func _prepare_bridges() -> void:
	bridges_mod = profile.make_bridges(self) if profile != null else null
	if bridges_mod != null:
		bridges_mod._prepare_bridges()


func _bridge_from_catalog(id: String, status: String) -> Dictionary:
	if bridges_mod == null:
		return {}
	return bridges_mod._bridge_from_catalog(id, status)


func bridge_by_id(id: String) -> Dictionary:
	if bridges_mod == null:
		return {}
	return bridges_mod.bridge_by_id(id)


func bridge_at_hex(hx: String) -> Dictionary:
	if bridges_mod == null:
		return {}
	return bridges_mod.bridge_at_hex(hx)


func bridge_ends(b: Dictionary) -> Array:
	if bridges_mod == null:
		return []
	return bridges_mod.bridge_ends(b)


func _bridge_span_matches(b: Dictionary, a: String, c: String) -> bool:
	if bridges_mod == null:
		return false
	return bridges_mod._bridge_span_matches(b, a, c)


func bridge_blocks_move(a: String, c: String) -> bool:
	if bridges_mod == null:
		return false
	return bridges_mod.bridge_blocks_move(a, c)


## 桥数组被整组替换（读档/撤回/联机镜像）后，让作品层重建索引。
func invalidate_bridge_index() -> void:
	if bridges_mod != null and bridges_mod.has_method("invalidate_index"):
		bridges_mod.invalidate_index()


func prepared_bridge_at_edge(a: String, c: String) -> bool:
	if bridges_mod == null:
		return false
	return bridges_mod.prepared_bridge_at_edge(a, c)


## 3.2：普通格边桥的桥跨。盟军必须先处理桥端爆桥判定，不能一步跨过。
func prepared_span_at_edge(a: String, c: String) -> bool:
	if bridges_mod == null:
		return false
	return bridges_mod.prepared_span_at_edge(a, c)


# ---------------------------------------------------------------- 1.15 工兵
func _caps_of(uid: String) -> Array:
	var c = unit_def(uid).get("capabilities", [])
	return c if c is Array else []


func is_bridge_engineer(uid: String) -> bool:
	if bridges_mod == null:
		return false
	return bridges_mod.is_bridge_engineer(uid)


func is_bridging_unit(uid: String) -> bool:
	return _caps_of(uid).has("bridging_unit")


func _span_ends(spans: Array) -> Array:
	var out: Array = []
	for sp in spans:
		for x in sp:
			if not out.has(str(x)):
				out.append(str(x))
	return out


## 1.15a：工兵/桥接单位须在移动阶段、贴在该格边的一端、本阶段尚未移动且未 DG。
func emplace_ok(uid: String, spans: Array) -> bool:
	if phase != Phase.MOVEMENT or unit_side(uid) != active_side:
		return false
	if not is_alive(uid) or spans.is_empty():
		return false
	var st: Dictionary = unit_state.get(uid, {})
	if st.is_empty():
		return false
	if bool(st.get("dg", false)):
		return false  # 1.7：DG 不能执行工兵作业
	if bool(st.get("moved", false)) or float(st.get("mp_spent", 0.0)) > 0.01:
		return false
	return _span_ends(spans).has(str(st.get("hex", "")))


## 1.15b/c：单条海线格边，或穿过一个格的一对相对海线。
func _spans_are_sea_lines(spans: Array) -> bool:
	if spans.size() < 1 or spans.size() > 2:
		return false
	for sp in spans:
		if not str(edge_kind(str(sp[0]), str(sp[1]))).to_lower().contains("sea_line"):
			return false
	if spans.size() == 2:
		var h := str(spans[0][0])
		if str(spans[1][0]) != h:
			return false
		var d0 := str((_dir_of.get(h, {}) as Dictionary).get(str(spans[0][1]), ""))
		var d1 := str((_dir_of.get(h, {}) as Dictionary).get(str(spans[1][1]), ""))
		if d0 == "" or str(HexGridScript.OPPOSITE.get(d0, "")) != d1:
			return false
	return true


## 该格边上的工兵作业（渡口或桥）。
func engineer_work_for(a: String, b: String) -> Dictionary:
	for w in engineer_works:
		for sp in w.get("spans", []):
			if (str(sp[0]) == a and str(sp[1]) == b) or (str(sp[0]) == b and str(sp[1]) == a):
				return w
	return {}


func engineer_work_index(a: String, b: String) -> int:
	for i in engineer_works.size():
		var w: Dictionary = engineer_works[i]
		for sp in w.get("spans", []):
			if (str(sp[0]) == a and str(sp[1]) == b) or (str(sp[0]) == b and str(sp[1]) == a):
				return i
	return -1


## 1.15b：跨整格的渡口（两条相对海线）——工兵下水站在格里摆渡，
## 单位走的是「这岸 → 对岸」一跳，不经过水格本身。
func engineer_ferry_far_ends(w: Dictionary) -> Array:
	if str(w.get("kind", "")) != "ferry":
		return []
	var spans: Array = w.get("spans", [])
	if spans.size() != 2:
		return []
	var anchor := str(w.get("hex", ""))
	var ends: Array = []
	for sp in spans:
		if not (sp is Array) or sp.size() < 2:
			return []
		var x := str(sp[0])
		var y := str(sp[1])
		if x == anchor:
			ends.append(y)
		elif y == anchor:
			ends.append(x)
		else:
			return []
	if ends.size() != 2 or ends[0] == ends[1]:
		return []
	return ends


## 跨整格渡口给某岸的直连对岸；单边渡口、桥都不在这里。
## side 非空时只返回该方工兵架的渡口（1.15b：只有本方单位能用）。
func engineer_ferry_links(hx: String, side := "") -> Array:
	var out: Array = []
	for w in engineer_works:
		if not ferry_owner_present(w):
			continue
		if side != "" and str(w.get("side", "")) != side:
			continue
		var ends := engineer_ferry_far_ends(w)
		if ends.size() != 2:
			continue
		if ends[0] == hx:
			out.append(ends[1])
		elif ends[1] == hx:
			out.append(ends[0])
	return out


## 该连线上的工兵作业：单边渡口/桥按 spans 命中，跨整格渡口按两端岸命中。
func engineer_crossing_work(a: String, b: String) -> Dictionary:
	var w := engineer_work_for(a, b)
	if not w.is_empty():
		return w
	for cand in engineer_works:
		var ends := engineer_ferry_far_ends(cand)
		if ends.size() == 2 and ((ends[0] == a and ends[1] == b) or (ends[1] == a and ends[0] == b)):
			return cand
	return {}


## 该格自身两侧相对海线的岸对；跨整格渡口/架桥候选都用它。
func engineer_self_full_pairs(hx: String) -> Array:
	var out: Array = []
	var dirs: Dictionary = _dir_of.get(hx, {})
	if dirs.is_empty():
		return out
	for d in ["N", "NE", "SE"]:
		var opp := str(HexGridScript.OPPOSITE.get(str(d), ""))
		if opp == "":
			continue
		var a := ""
		var b := ""
		for nb in dirs.keys():
			var nd := str(dirs[nb])
			if nd == str(d):
				a = str(nb)
			elif nd == opp:
				b = str(nb)
		if a == "" or b == "":
			continue
		if not hexes.has(a) or not hexes.has(b):
			continue
		if not str(edge_kind(hx, a)).to_lower().contains("sea_line") \
				or not str(edge_kind(hx, b)).to_lower().contains("sea_line"):
			continue
		# 两岸必须是能站的岸，不能把对岸选到另一块全水格。
		if is_enclosed_hex(a) or is_enclosed_hex(b):
			continue
		if not engineer_work_for(hx, a).is_empty() \
				or not engineer_work_for(hx, b).is_empty():
			continue
		if not engineer_ferry_links(hx).is_empty():
			continue
		out.append([a, b])
	return out


## SCS 1.15 工兵作业候选：单边渡口/桥，或跨整格的一对相对海线。
## 单机 UI 与联机裁判共用同一份规则判定，避免两端口径漂移。
func engineer_candidates(uid: String, kind: String) -> Array:
	var out: Array = []
	var hx := str(unit_state.get(uid, {}).get("hex", ""))
	if hx == "":
		return out
	if kind == "ferry_down":
		for i in engineer_works.size():
			var w: Dictionary = engineer_works[i]
			# 渡口是这名工兵的作业，别人的渡口不能替他撤。
			if str(w.get("kind", "")) != "ferry" or str(w.get("side", "")) != active_side \
					or str(w.get("uid", "")) != uid:
				continue
			var spans: Array = w.get("spans", [])
			var ends: Array = []
			for sp in spans:
				for x in sp:
					if not ends.has(str(x)):
						ends.append(str(x))
			if ends.size() < 2:
				continue
			# 跨整格渡口的锚格是水面/封锁格，不能作为落岸；两岸都要给候选。
			# 单边渡口两岸都给候选，玩家可以留在本岸，也可以落到对岸。
			var anchor := str(w.get("hex", ""))
			var full := spans.size() == 2
			for bank in ends:
				if full and str(bank) == anchor:
					continue
				out.append({"hex": str(bank), "spans": spans.duplicate(true), "index": i})
		return out
	# 初设特例：工兵已经站在被海线围住的格内（5.4/5.7 的 C/307）。这时只能
	# 由玩家指定一对相对岸；点任一岸都按这一对相对海线摆渡，工兵留在锚格。
	if kind == "setup_ferry":
		for pair in engineer_self_full_pairs(hx):
			var a := str(pair[0])
			var b := str(pair[1])
			# 目标格必须是岸，不能点锚格本身；两岸分别作为一次目标候选。
			for bank in [a, b]:
				out.append({"hex": str(bank), "spans": [[hx, a], [hx, b]],
					"full_hex": true, "banks": [a, b], "middle": hx})
		return out
	# 工兵自己站在「有两组相对海线」的格内时，普通移动阶段也要能跨整格摆渡。
	var self_banks := {}
	if kind == "ferry":
		for pair in engineer_self_full_pairs(hx):
			var a := str(pair[0])
			var b := str(pair[1])
			for bank in [a, b]:
				out.append({"hex": str(bank), "spans": [[hx, a], [hx, b]],
					"full_hex": true, "banks": [a, b], "middle": hx})
			self_banks[a] = true
			self_banks[b] = true
	for nb in HexGridScript.neighbors(hx):
		var nk := str(nb)
		if nk == "" or not hexes.has(nk):
			continue
		if kind == "ferry" and self_banks.has(nk):
			continue
		var ek := str(edge_kind(hx, nk)).to_lower()
		if not ek.contains("sea_line"):
			continue
		if not engineer_work_for(hx, nk).is_empty():
			continue
		if kind == "ferry":
			# 1.15b：跨整格的渡口——工兵从这岸下水，站进中间格摆渡，
			# 两岸直连（跟印刷渡口一样，不经过中间格本身）。
			var full_done := false
			for pair in engineer_self_full_pairs(nk):
				if not pair.has(hx):
					continue
				var other := str(pair[1]) if str(pair[0]) == hx else str(pair[0])
				if other == "" or engineer_ferry_links(hx).size() > 0:
					continue
				out.append({"hex": other, "spans": [[nk, hx], [nk, other]],
					"full_hex": true, "banks": [hx, other], "middle": nk})
				full_done = true
			if full_done:
				continue
			# 中间格本身是被水围死/全格桥，不能作为单边渡口的落点。
			if is_enclosed_hex(nk) or is_full_hex_bridge(nk):
				continue
			out.append({"hex": nk, "spans": [[hx, nk]]})
			continue
		if is_enclosed_hex(nk):
			for pair in engineer_self_full_pairs(nk):
				if not pair.has(hx):
					continue
				out.append({"hex": nk, "spans": [[nk, str(pair[0])], [nk, str(pair[1])]]})
				break
			continue
		out.append({"hex": nk, "spans": [[hx, nk]]})
	return out


## 1.15b：工兵造临时渡口；只有本方单位能用。
func create_ferry(uid: String, spans: Array, setup_mode := false) -> Dictionary:
	if not is_bridge_engineer(uid) or is_bridging_unit(uid):
		return {"ok": false, "reason": "not_engineer"}
	if profile == null or not profile.has_engineer_ferries():
		return {"ok": false, "reason": "no_ferry_rule"}
	if setup_mode:
		# 初设指定渡口：只允许在本方初设阶段、工兵就在锚格时预置，
		# 不走移动阶段的 emplace_ok（否则初设永远造不出来）。
		if not setup_active or unit_side(uid) != str(setup_side):
			return {"ok": false, "reason": "not_setup"}
		if spans.is_empty() or not _span_ends(spans).has(
				str((unit_state.get(uid, {}) as Dictionary).get("hex", ""))):
			return {"ok": false, "reason": "not_emplaced"}
	else:
		if not emplace_ok(uid, spans):
			return {"ok": false, "reason": "not_emplaced"}
	if not _spans_are_sea_lines(spans):
		return {"ok": false, "reason": "not_sea_line"}
	for sp in spans:
		var existing := engineer_work_for(str(sp[0]), str(sp[1]))
		if not existing.is_empty() and str(existing.get("uid", "")) != uid:
			return {"ok": false, "reason": "work_exists"}
	# 1.15b：跨整格渡口要让工兵下水（「place the engineer in the hex itself」），
	# 两跳 spans 共用中间那个水格，落位后两岸直连。
	var anchor := str(spans[0][0])
	var far_ends := _span_ends(spans).filter(func(h): return str(h) != anchor)
	if spans.size() == 2:
		if far_ends.size() != 2:
			return {"ok": false, "reason": "not_full_hex"}
		for other in engineer_works:
			if str(other.get("uid", "")) == uid:
				continue
			var ends := engineer_ferry_far_ends(other)
			if ends.size() == 2 and (ends.has(far_ends[0]) or ends.has(far_ends[1])):
				return {"ok": false, "reason": "work_exists"}
	# 1.15b：一名工兵同一时间只能维持一处渡口。换地方造新渡口时，
	# 旧渡口先撤掉；不按撤渡口落岸（工兵已经在新锚点，且本阶段不再移动）。
	var old_ferry := -1
	for i in engineer_works.size():
		var w: Dictionary = engineer_works[i]
		if str(w.get("kind", "")) == "ferry" and str(w.get("uid", "")) == uid:
			old_ferry = i
			break
	if not setup_mode:
		push_undo("工兵渡口")
	if old_ferry >= 0:
		engineer_works.remove_at(old_ferry)
	engineer_works.append({
		"kind": "ferry", "side": unit_side(uid), "hex": anchor,
		"spans": spans.duplicate(true), "turn": turn, "uid": uid, "unit": {},
		"setup": setup_mode,
	})
	if spans.size() == 2:
		# 工兵下水摆渡：人就位在水格里，撤渡口时再落回任一侧岸。
		unit_state[uid]["hex"] = anchor
	_log("1.15b：%s 在 %s %s%s渡口。" % [unit_name(uid), anchor,
		"初设指定" if setup_mode else "造", "跨整格" if spans.size() == 2 else ""])
	invalidate_zoc()
	return {"ok": true, "work": engineer_works[-1]}


## 1.15b：撤渡口——工兵落回任一侧岸，本阶段不能再动。
## owner_uid 非空时只允许渡口的本方工兵自己撤（界面上一个工兵不能替另一个撤）。
func take_down_ferry(index: int, bank: String, owner_uid: String = "") -> bool:
	if index < 0 or index >= engineer_works.size():
		return false
	var w: Dictionary = engineer_works[index]
	if str(w.get("kind", "")) != "ferry":
		return false
	if owner_uid != "" and str(w.get("uid", "")) != owner_uid:
		return false
	if phase != Phase.MOVEMENT or active_side != str(w.get("side", "")):
		return false
	var ends := _span_ends(w.get("spans", []))
	if not ends.has(bank):
		return false
	# 跨整格渡口的落岸必须是岸，不能把自己留在水格里。
	if str(w.get("hex", "")) == bank and engineer_ferry_far_ends(w).size() == 2:
		return false
	var uid := str(w.get("uid", ""))
	if uid == "" or not unit_state.has(uid):
		return false
	push_undo("撤渡口")
	engineer_works.remove_at(index)
	var st: Dictionary = unit_state[uid]
	st["hex"] = bank
	st["mp_spent"] = effective_ma(uid)
	st["moved"] = true
	invalidate_zoc()
	return true


func build_bridge(uid: String, spans: Array) -> Dictionary:
	if bridges_mod == null:
		return {}
	return bridges_mod.build_bridge(uid, spans)


func flip_back_bridge(index: int, bank: String) -> bool:
	if bridges_mod == null:
		return false
	return bridges_mod.flip_back_bridge(index, bank)


## 该格边是否是渡口（含工兵造的临时渡口）。1.14：撤退不能借渡口过河。
func _is_ferry_crossing(a: String, b: String) -> bool:
	if edge_kind(a, b).to_lower().contains("ferry"):
		return true
	# 作品层渡口连线（INS 1.14）：端点可以不相邻。
	if profile != null and profile.has_method("is_ferry_crossing") \
			and profile.is_ferry_crossing(self, a, b):
		return true
	var w := engineer_crossing_work(a, b)
	return str(w.get("kind", "")) == "ferry" and ferry_owner_present(w)


## 1.15b：渡口是工兵「就位」的作业，不是摆在地上的设施——工兵不在锚点格
## （或被消灭）就没有渡口。桥接单位的桥是算子翻面，不适用这一条。
func ferry_owner_present(w: Dictionary) -> bool:
	if str(w.get("kind", "")) != "ferry":
		return true
	var uid := str(w.get("uid", ""))
	if uid == "" or not is_alive(uid):
		return false
	return str(unit_state.get(uid, {}).get("hex", "")) == str(w.get("hex", ""))


func ferry_owned_by(uid: String) -> Dictionary:
	for w in engineer_works:
		if str(w.get("kind", "")) == "ferry" and str(w.get("uid", "")) == uid:
			return w
	return {}


## 工兵出图、被消灭或被撤退离开锚点后，把它的渡口一起收掉，
## 免得盘面上留着已经没人维持的渡口。
func _sync_engineer_ferries() -> void:
	if engineer_works.is_empty():
		return
	var keep: Array = []
	var dropped: Array = []
	for w in engineer_works:
		if ferry_owner_present(w):
			keep.append(w)
		else:
			dropped.append(w)
	if dropped.is_empty():
		return
	engineer_works = keep
	for w in dropped:
		var uid := str(w.get("uid", ""))
		var who := unit_name(uid) if uid != "" and unit_state.has(uid) else "工兵"
		_log("1.15b：%s 不再就位于 %s，临时渡口随之失效。" % [who, str(w.get("hex", ""))])
	invalidate_zoc()


func _bridge_note_enter(uid: String, hx: String) -> void:
	if bridges_mod != null:
		bridges_mod._bridge_note_enter(uid, hx)


func _bridge_stops_for(side: String) -> Dictionary:
	return {} if bridges_mod == null else bridges_mod.prepared_ends_for(side)


func _bridge_scan_movement_start() -> void:
	if bridges_mod != null:
		bridges_mod._bridge_scan_movement_start()


func bridge_pending() -> Dictionary:
	if bridges_mod == null:
		return {}
	return bridges_mod.bridge_pending()


func bridge_pending_count() -> int:
	if bridges_mod == null:
		return 0
	return bridges_mod.bridge_pending_count()


func resolve_bridge_decision(id: String, blow: bool) -> Dictionary:
	if bridges_mod == null:
		return {}
	var result: Dictionary = bridges_mod.resolve_bridge_decision(id, blow)
	if bool(result.get("ok", false)):
		_continue_combat_advance()
	return result


func _resolve_blown_bridge(b: Dictionary) -> void:
	if bridges_mod != null:
		bridges_mod._resolve_blown_bridge(b)


func _bridge_check_pontoon(uid: String, hx: String) -> void:
	if bridges_mod != null:
		bridges_mod._bridge_check_pontoon(uid, hx)


func _bridge_end_has_road(hx: String) -> bool:
	if bridges_mod == null:
		return false
	return bridges_mod._bridge_end_has_road(hx)


# ---------------------------------------------------------------- log
func _log(s: String) -> void:
	var line := "T%d %s" % [turn, s]
	log_lines.append(line)
	all_log_lines.append(line)
	log_total += 1
	if log_lines.size() > LOG_LINES_MAX:
		log_lines.pop_front()


## 客机应用主机下发的公共战报（welcome 全量窗口 / committed 增量）。
## 窗口只保留最近 LOG_LINES_MAX 行，与主机 log_lines 一致；完整日志同步累积供导出。
func apply_log_updates(lines: Array, reset: bool = false) -> void:
	if reset:
		log_lines.clear()
		all_log_lines.clear()
	for raw_line in lines:
		var line := str(raw_line)
		log_lines.append(line)
		all_log_lines.append(line)
	while log_lines.size() > LOG_LINES_MAX:
		log_lines.pop_front()


func log_text(full: bool = false) -> String:
	return "\n".join(all_log_lines if full else log_lines)

