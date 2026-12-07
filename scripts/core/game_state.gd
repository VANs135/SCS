class_name GameState
extends RefCounted

## Emitted after a paratrooper/glider actually lands on the map. The shell uses
## it to play the drop-and-settle animation; rules and headless tests can ignore it.
signal unit_air_dropped(uid: String, hex: String)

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
## INS-2.5 离图炮兵；只有声明了 off_map_artillery 的作品才会被装载。
const OffMapArtilleryScript = preload("res://scripts/works/ins/offmap_artillery.gd")
const INF := 1.0e9
const DEFAULT_STACK_LIMIT := 0

enum Phase { REINFORCEMENT, PRE_BARRAGE, ROAD_MARCH, AIR_DROP, MOVEMENT,
	BARRAGE, COMBAT, EXPLOITATION, SUPPLY, DG_REMOVAL, CLEANUP }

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
var log_lines: Array[String] = []
var notice: String = ""              # one-shot UI note (cleared after the app shows it)
var _nb_list: Dictionary = {}        # hex -> [6 neighbours] (built once per map)
var _dir_of: Dictionary = {}          # hex -> {neighbour: direction}

var barrage = null                  # WorkBarrageSystem; work special rules
var offmap = null                   # InsOffMapArtillery; 2.5 的离图炮兵池（可为空）
var overrun_targets: Dictionary = {}  # hex -> true this phase
var overrun_stacks: Dictionary = {}   # stack key -> true this phase
## SCS 7.2d：每方战斗阶段每格只被攻击一次。记在格上而不是守军身上 ——
## 守军撤退或被消灭后，后续撤进该格的单位不替它防守，但这一格本身仍然算打过了。
var defended_hexes: Dictionary = {}   # hex -> true this combat phase
## INS 1.14: 每方每回合最多 4 个单位用渡口过河（双方方向合计）。
var ferry_crossings: Dictionary = {}  # side -> count this turn


func _ferry_capacity() -> int:
	return profile.ferry_capacity_per_turn() if profile != null else 0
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
## 上一次按剧本给弹药补点是在第几回合（避免读档/重入时重复补）。
var ammo_replenish_turn: int = 0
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
var setup_placed_units := 0
var setup_total_units := 0
var setup_side_confirmed: Dictionary = {}

## INS 2.1: DZ/LZ 标定在德军初设之前。`dz_active` 是独立于 setup 的前置步；
## setup 组先按印刷锚格落好，但要等 DZ 确认后才交给玩家调整。
var airdrop: Dictionary = {}
var dz_markers: Array = []
var dz_active := false
var dz_side := ""
var dz_mode := ""
var dz_selected := ""
var dz_setup_hold := false
var air_points := {"airDrop": 0, "glider": 0}
var air_spent := {"airDrop": 0, "glider": 0}
var drop_selected := ""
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
## 在指定格抵达后正常飘散。air_schedule 由 scenario.reinforcementTable 生成：
## [{turn, hex, uid}]。
var air_no_points := false
var air_schedule: Array = []
var _air_phase_skip := false
## 2.1d 滑翔机「可以」从散落格再挪一格（if desired）：掷骰后先挂起，
## 等玩家点六邻格之一确认；点散落格本身表示不修正。空字典表示没有待定。
var air_glider_pending: Dictionary = {}

var _zoc_cache: Dictionary = {}
var _supply_cache: Dictionary = {}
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
## 1.15d Arnhem 浮桥：盟军工兵到位后铺成，此后当 Full Hex Bridge 用。
var pontoon_ready := false
var pontoon_hex := ""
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
	profile = WorkRegistryScript.create(work_id)
	if profile == null:
		push_error("Unknown work: " + work_id)
		return false
	if not profile.load_work(profile.data_dir):
		push_error("Work manifest failed to load: " + work_id)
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
	tec = tec_data
	crt = crt_data
	work = work_data
	scenario = scen_data
	entry_areas = areas_data.get("areas", {}) if areas_data is Dictionary else {}
	entry_area_order = areas_data.get("order", []) if areas_data is Dictionary else []
	entry_hex_set.clear()
	for letter in entry_areas:
		for hx in (entry_areas[letter] as Dictionary).get("hexes", []):
			entry_hex_set[str(hx)] = true
	if profile != null:
		profile.entry_areas = entry_areas
		profile.scenario = scenario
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
		for d in dirs:
			var nk := HexGridScript.neighbor_key(k, str(d))
			nbs.append(nk)
			if nk != "":
				dmap[nk] = str(d)
		_nb_list[k] = nbs
		_dir_of[k] = dmap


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


func push_undo(label: String) -> void:
	if not undo_enabled:
		return
	undo_stack.append({"label": label, "snap": _capture_state()})
	while undo_stack.size() > UNDO_LIMIT:
		undo_stack.pop_front()


func can_undo() -> bool:
	return undo_enabled and not undo_stack.is_empty()


func undo_label() -> String:
	if undo_stack.is_empty():
		return ""
	return str(undo_stack[undo_stack.size() - 1].get("label", ""))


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
		"barrage": barrage.snapshot() if barrage != null else {},
		"offmap": offmap.snapshot() if offmap != null else {},
		"ammo": ammo.duplicate(),
		"ammo_replenish_turn": ammo_replenish_turn,
		"overrun_targets": overrun_targets.duplicate(),
		"overrun_stacks": overrun_stacks.duplicate(),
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
		"bridges": bridges.duplicate(true),
		"bridge_queue": bridge_queue.duplicate(),
		"pontoon_ready": pontoon_ready,
		"engineer_works": engineer_works.duplicate(true),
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
	overrun_targets = (snap.get("overrun_targets", {}) as Dictionary).duplicate()
	overrun_stacks = (snap.get("overrun_stacks", {}) as Dictionary).duplicate()
	defended_hexes = (snap.get("defended_hexes", {}) as Dictionary).duplicate()
	ammo = (snap.get("ammo", {}) as Dictionary).duplicate()
	ammo_replenish_turn = int(snap.get("ammo_replenish_turn", ammo_replenish_turn))
	pending_reinforcements = (snap.get("pending", []) as Array).duplicate(true)
	due_reinforcements = (snap.get("due", []) as Array).duplicate(true)
	air_points = (snap.get("air_points", air_points) as Dictionary).duplicate()
	air_spent = (snap.get("air_spent", air_spent) as Dictionary).duplicate()
	air_done = (snap.get("air_done", air_done) as Dictionary).duplicate()
	released_divisions = (snap.get("released_divisions", released_divisions) as Dictionary).duplicate()
	pilots_released = (snap.get("pilots_released", pilots_released) as Dictionary).duplicate()
	drop_selected = str(snap.get("drop_selected", drop_selected))
	air_glider_pending = (snap.get("air_glider_pending", {}) as Dictionary).duplicate(true)
	bridges = (snap.get("bridges", bridges) as Array).duplicate(true)
	bridge_queue = (snap.get("bridge_queue", bridge_queue) as Array).duplicate()
	pontoon_ready = bool(snap.get("pontoon_ready", pontoon_ready))
	engineer_works = (snap.get("engineer_works", engineer_works) as Array).duplicate(true)
	if barrage != null:
		barrage.restore(snap.get("barrage", {}))
	if offmap != null:
		offmap.restore(snap.get("offmap", {}))
	_zoc_cache.clear()
	_supply_cache.clear()
	# 撤回后重开增援阶段：决策重新问一遍，不留上一轮的选择窗。
	reinforcement_choices.clear()
	reinforcement_hold_pending = false
	state_revision += 1


func _stack_limit() -> int:
	return profile.stacking_limit() if profile != null else DEFAULT_STACK_LIMIT


## Per-hex stacking: INS limits a Full Hex Bridge to one unit and exempts
## Allied units in Entry Area A; Rostov has neither and falls back to its
## printed limit. The core must ask the work, not hardcode 4/3.
## 这一格还能再进几枚同阵营算子（`ids` 自己不算占位）。无上限返回 99。
## 移动范围亮灯与"点哪走哪"都靠它：格子亮着却进不去，玩家只会觉得点了没反应。
func stack_room_at(hx: String, side: String, ids: Array = []) -> int:
	var limit := _stack_limit_at(hx, side)
	if limit <= 0:
		return 99
	var existing := 0
	for uid in hex_units_side(hx, side):
		if not ids.has(uid):
			existing += 1
	return maxi(0, limit - existing)


## 1.13：整格被海线围住（六边全 sea_line）。
func is_full_hex_water(hx: String) -> bool:
	var sides: Dictionary = hexes.get(hx, {}).get("hexsides", {})
	if sides.size() < 5:
		return false
	for kind in sides.values():
		if not str(kind).to_lower().contains("sea_line"):
			return false
	return true


## 1.13：Full Hex Bridge 格（地形库标 Full Hex Bridge）；Arnhem 浮桥未建成前不算。
## 1.15c：桥接单位跨一对相对海线架成的桥，把 Enclosed 格变成 Full Hex Bridge。
func is_full_hex_bridge(hx: String) -> bool:
	if pontoon_hex != "" and hx == pontoon_hex and not pontoon_ready:
		return false
	for w in engineer_works:
		if str(w.get("kind", "")) != "bridge":
			continue
		var spans: Array = w.get("spans", [])
		if spans.size() == 2 and str(spans[0][0]) == hx and str(spans[1][0]) == hx:
			return true
	return (hexes.get(hx, {}).get("terrains", []) as Array).has("Full Hex Bridge")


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
	# 1.5/1.13：Full Hex Bridge 格堆叠上限 1（移动途中也查）。
	if is_full_hex_bridge(hx):
		return 1
	var h: Dictionary = hexes.get(hx, {})
	var terrains: Array = h.get("terrains", [])
	var features := {
		"full_hex_bridge": bool(h.get("full_hex_bridge", false)) or terrains.has("Full Hex Bridge"),
	}
	if side == "allied":
		var area: Dictionary = entry_areas.get("A", {})
		var ah: Array = area.get("hexes", [])
		features["entry_area_a"] = ah.has(hx)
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
	active_side = first_side
	weather = str(scenario.get("weather", profile.default_weather()))
	game_over = false
	ammo = profile.initial_ammo(scenario) if profile != null else {}
	# 剧本给的就是开局那一回合的库存，所以第一回合不再掷 APP3 补点。
	ammo_replenish_turn = turn
	control.clear()
	entered.clear()
	for side in sides:
		entered[side] = {}
	eliminated.clear()
	log_lines.clear()
	undo_stack.clear()
	unit_state.clear()
	if barrage == null:
		barrage = BarrageSystemScript.new()
	barrage.reset_scenario(self)
	# 2.5 的炮台池跟剧本走：没有池的作品 offmap 保持 null，调用点一律先判空。
	offmap = null
	if profile != null and profile.has_method("off_map_artillery") \
			and not (profile.off_map_artillery() as Array).is_empty():
		offmap = OffMapArtilleryScript.new()
		offmap.setup(self)
	overrun_targets.clear()
	overrun_stacks.clear()
	defended_hexes.clear()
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
	setup_placed_units = 0
	setup_total_units = 0
	setup_side_confirmed.clear()
	setup_active = false
	setup_side = ""
	if scenario == null:
		return
	var order := _setup_side_order()
	for entry in scenario.get("pendingSetup", []):
		if not entry is Dictionary:
			continue
		if str(entry.get("reason", "")) != "within_radius":
			continue
		var side := str(entry.get("side", profile.default_side() if profile != null else ""))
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
		var anchor := str(anchors[0])
		var radius := maxi(0, int(entry.get("within", 0)))
		var entry_index := setup_groups.size()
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
				continue
			setup_groups.append({
				"index": setup_groups.size(),
				"side": side,
				"formation": label,
				"anchor": anchor,
				"anchors": anchors,
				"anchor_raw": anchor_raw,
				"anchor_label": " / ".join(anchor_labels),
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
			})
			setup_total_units += ids.size()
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


## Lay every group on its first printed anchor. This is the Smolensk
## `fixedTolerant` / † behaviour: the printed hex is the starting stack even if
## it overstacks, while the radius overlay below remains the legal relocation
## set. A group whose anchor is not itself in that overlay can still be moved
## out, but cannot be moved back; that is the printed setup's own restriction
## (Full Hex Bridge, `on road`, etc.).
func _setup_place_anchor_groups() -> void:
	for group in setup_groups:
		if bool(group.get("placed", false)):
			continue
		var anchor := str(group.get("anchor", ""))
		if not setup_candidates(int(group.get("index", -1))).has(anchor):
			_log("初设：%s「%s」按印刷锚格 %s 起堆；改放仍按桥/沿路过滤。" % [
				side_name(str(group.get("side", ""))), str(group.get("formation", "")), anchor])
		_setup_place_group_at_anchor(group)


func _setup_place_group_at_anchor(group: Dictionary) -> void:
	var side := str(group.get("side", ""))
	var hx := str(group.get("anchor", ""))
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
	group["at_anchor"] = true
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
	if order.is_empty():
		order = ["german", "allied"]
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
	var anchor := str(group.get("anchor", ""))
	var n := 0
	for uid in group.get("unit_ids", []):
		var uid_s := str(uid)
		if unit_state.has(uid_s) and str(unit_state[uid_s].get("hex", "")) != anchor:
			n += 1
	return n


func _setup_select_next() -> void:
	setup_selected = -1
	setup_selected_unit = ""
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
		return true
	return false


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
func setup_candidates(index: int = -1, unit_id: String = "") -> Array:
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
	for a in anchors:
		for r in range(0, radius + 1):
			var ring: Array = [str(a)] if r == 0 else HexGrid.ring(str(a), r)
			for raw_hx in ring:
				var hx := str(raw_hx)
				if out.has(hx) or not hexes.has(hx):
					continue
				var h: Dictionary = hexes[hx]
				if not bool(h.get("on_map", true)):
					continue
				if not enemy_units_at(hx, side).is_empty():
					continue
				if _is_full_hex_bridge(hx) and ids.size() > 1:
					continue
				if bool(group.get("on_road", false)) and not _hex_has_road(hx):
					continue
				var enterable := true
				for uid in ids:
					if terrain_mp_for(str(uid), hx) >= INF:
						enterable = false
						break
				if enterable:
					out.append(hx)
	return out


func _is_full_hex_bridge(hx: String) -> bool:
	var h: Dictionary = hexes.get(hx, {})
	var terrains: Array = h.get("terrains", [])
	return bool(h.get("full_hex_bridge", false)) or terrains.has("Full Hex Bridge")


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


## Whether this counter has finished its action in the current phase. Movement
## and exploitation end when the unit has no MP left. Merely having moved one hex
## is not "done": the player can keep walking while MP remains. Combat uses
## `attacked`, barrage uses the per-turn shot record; every other phase reports
## nothing.
func unit_phase_done(uid: String) -> bool:
	if not unit_state.has(uid):
		return false
	var st: Dictionary = unit_state[uid]
	match phase:
		Phase.MOVEMENT, Phase.EXPLOITATION:
			var ma := effective_ma(uid)
			if ma <= 0.0:
				return true
			return float(st.get("mp_spent", 0.0)) >= ma - 0.001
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


## Move the selected counter to `hx`. A setup group never moves as a block:
## every counter has its own hex inside the printed `w/i N` radius.
func setup_place_selected(hx: String) -> Dictionary:
	if not setup_active:
		return {"ok": false, "reason": "初设已结束"}
	if setup_selected_unit == "":
		return {"ok": false, "reason": "请先双击地图上的初设堆叠，选择要改放的单位"}
	if setup_selected_group().is_empty():
		return {"ok": false, "reason": "该单位不在当前初设组"}
	return setup_place_unit(setup_selected_unit, hx)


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
	_log("初设调整：%s「%s」%s：%s → %s。" % [
		side_name(side), str(group.get("formation", "")), unit_name(uid), from, hx])
	return {
		"ok": true, "hex": hx, "unit": uid, "unit_name": unit_name(uid),
		"from": from, "placed": 1, "moved": true, "group": group,
	}


## Deterministic redistribution for an AI side (or the auto button). Every
## individual counter still sitting on its printed anchor is moved to the
## emptiest legal candidate; counters already moved are left alone. Never
## invents a hex outside the highlighted set.
func setup_auto_side(side: String) -> int:
	if not setup_active:
		return 0
	var affected := 0
	for group in _setup_groups_for_side(side):
		var anchor := str(group.get("anchor", ""))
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
## 读 `airdrop.json`。只有声明了 mode 的剧本才有 DZ/空降阶段；其余本保持原样。
func _prepare_airdrop() -> void:
	airdrop = {}
	dz_markers.clear()
	dz_active = false
	dz_side = ""
	dz_mode = ""
	dz_selected = ""
	drop_selected = ""
	air_done = {}
	released_divisions.clear()
	pilots_released.clear()
	dz_setup_hold = false
	dz_choice = ""
	air_no_points = false
	air_schedule.clear()
	air_points = {"airDrop": 0, "glider": 0}
	air_spent = {"airDrop": 0, "glider": 0}
	air_glider_pending = {}
	if profile == null:
		return
	var path := str(profile.data_dir) + "airdrop.json"
	if not FileAccess.file_exists(path):
		return
	var data = _read_json(path)
	if not data is Dictionary:
		return
	var sid := str(scenario.get("scenarioId", ""))
	var entry = (data.get("scenarios", {}) as Dictionary).get(sid, null)
	if not entry is Dictionary:
		return
	airdrop = entry
	var catalog: Dictionary = data.get("markers", {})
	var mdir := str(data.get("markerDir", "res://assets/markers/ins/"))
	for mid in entry.get("markers", []):
		var src = catalog.get(str(mid), null)
		if not src is Dictionary:
			continue
		var hist := str(src.get("historicalHex", ""))
		if hist != "":
			hist = profile.normalize_hex(hist, hexes)
		var alts: Array = []
		for alt in src.get("historicalAlt", []):
			var a := profile.normalize_hex(str(alt), hexes)
			if a != "" and hexes.has(a):
				alts.append(a)
		var img := str(src.get("image", ""))
		dz_markers.append({
			"id": str(mid),
			"name": str(src.get("name", "")),
			"nameZh": str(src.get("nameZh", "")),
			"kind": str(src.get("kind", "DZ")),
			"division": str(src.get("division", "")),
			"match": (src.get("match", []) as Array).duplicate(),
			"historicalHex": hist if hexes.has(hist) else "",
			"historicalAlt": alts,
			"image": mdir + img if img != "" else "",
			"hex": "",
		})
	air_no_points = not bool(entry.get("points", true))
	var mode := str(entry.get("mode", "none"))
	if mode == "historical":
		dz_mode = "historical"
		dz_place_historical()
		_build_air_schedule()
		_log("DZ/LZ：本剧本不做 2.1b 标定，按历史格放 %d 个标记；无空投点，空降按增援表抵达。"
			% dz_placed_count())
	elif mode == "choice":
		dz_mode = "choice"
		dz_choice = ""
		dz_active = true
		dz_side = "allied" if profile.side_ids().has("allied") else str(profile.default_side())
		_log("空降：%s 需选择 1) 自由初设或 2) 历史初设。" % side_name(dz_side))
	elif mode == "planned":
		dz_mode = "planned"
		dz_active = true
		dz_side = "allied" if profile.side_ids().has("allied") else str(profile.default_side())
		_log("初设：2.1b 先由%s标定 DZ/LZ 标记，%d 个标记待定。" % [
			side_name(dz_side), dz_markers.size()])


## 5.9/5.10/5.11 二选一。free = 2.1b 自由标定；historical = 按历史格 + 免点数。
func dz_choose(kind: String) -> bool:
	if dz_mode != "choice" or dz_choice != "":
		return false
	if kind != "free" and kind != "historical":
		return false
	dz_choice = kind
	if kind == "historical":
		dz_place_historical()
		_build_air_schedule()
		air_no_points = true
		_log("空降初设：选历史方案，按历史格放 %d 个标记，无空投点。" % dz_placed_count())
		dz_active = false
		dz_selected = ""
		_resume_after_dz()
	else:
		dz_mode = "planned"
		_log("空降初设：选自由方案，先标定 %d 个 DZ/LZ。" % dz_markers.size())
	return true


## points=false 的剧本：从增援表取「回合 + 抵达格 + 单位」。
## 表中出现的历史落点（如 5.2 的 C58.05 / C20.25）也是空投点，照原样使用。
func _build_air_schedule() -> void:
	air_schedule.clear()
	var first_turn := int(scenario.get("firstTurn", 1))
	var table = (scenario.get("reinforcementTable", {}) as Dictionary).get("allies", [])
	# 5.3/5.4/5.12 规则原文写「空降单位用 5.2 的」，本剧本的增援表里没有空降批次，
	# 于是从 airdrop.json 的 scheduleFrom 指定的兄弟剧本借表。
	if (table as Array).is_empty():
		var from := str(airdrop.get("scheduleFrom", ""))
		if from != "" and profile != null:
			var sib_path := str(profile.data_dir) + "scenario_" + from.replace(".", "_") + ".json"
			if FileAccess.file_exists(sib_path):
				var sib = _read_json(sib_path)
				if sib is Dictionary:
					table = (sib.get("reinforcementTable", {}) as Dictionary).get("allies", [])
	var covered := {}
	# 落点格 -> 印表里最早提到它的回合：表里点名的组解析不出来时，用它决定补投回合，
	# 免得把本该后几回合才到的算子一股脑堆到剧本首回合。
	var marker_first_turn := {}
	for row in table:
		if not row is Dictionary:
			continue
		var hx := _schedule_hex(str(row.get("entry_area", "")))
		if hx == "":
			continue
		var t := int(row.get("turn", 1))
		if not marker_first_turn.has(hx) or t < int(marker_first_turn[hx]):
			marker_first_turn[hx] = t
		for group in row.get("groups", []):
			if not group is Dictionary:
				continue
			var got := 0
			for ref in group.get("unit_refs", []):
				if not ref is Dictionary:
					continue
				if str(ref.get("status", "ok")) != "ok":
					continue
				var uid := str(ref.get("ref", ""))
				if uid == "" or not unit_defs.has(uid) or covered.has(uid):
					continue
				covered[uid] = true
				got += 1
				# 开局之前的那一批已经落地（其单位要么在图上、要么没赶上），不再补投。
				if t < first_turn:
					continue
				air_schedule.append({"turn": t, "hex": hx, "uid": uid})
			# 像「4 CW Para Bde (all)」这种组，解析不出具体算子：按这一批的落点所属
			# DZ 把还没排上的算子补进来，保证每个算子只出现一次，落点/回合仍跟印表走。
			# 只对印着 (all) 的组这么做；印了具体小队名的组解析失败时不猜，留给下面的兜底。
			var is_all := (group.get("units", []) as Array).has("all") \
				or str(group.get("units_raw", "")).contains("(all)")
			if got == 0 and is_all:
				for uid2 in _airborne_at_marker(hx, covered):
					covered[uid2] = true
					if t < first_turn:
						continue
					air_schedule.append({"turn": t, "hex": hx, "uid": uid2})
	# 增援表没列到的空降算子（表里点名到组、但解析不出算子）：按印表里该 DZ 落点
	# 最早出现的回合抵达；表里根本没提这个落点时，才退回剧本首回合。
	for uid in unit_defs:
		if covered.has(uid):
			continue
		var am := str(unit_defs[uid].get("airborne_mode", ""))
		if am != "parachute" and am != "airlanding":
			continue
		var m := airdrop_marker_for(str(uid))
		if m.is_empty():
			continue
		var hx2 := str(m.get("hex", ""))
		if hx2 == "":
			hx2 = str(m.get("historicalHex", ""))
		if hx2 == "":
			continue
		var t2 := int(marker_first_turn.get(hx2, first_turn))
		air_schedule.append({"turn": t2, "hex": hx2, "uid": str(uid)})
	air_schedule.sort_custom(func(a, b):
		if int(a.get("turn", 1)) != int(b.get("turn", 1)):
			return int(a.get("turn", 1)) < int(b.get("turn", 1))
		return str(a.get("hex", "")) < str(b.get("hex", "")))


## 「（all）」批次展开：落到哪一格，就把该格 DZ 标记名下、还没排上的空降算子都算进去。
## 印表用的是「4 CW Para Bde (all)」这种写法，而 units.json 只到师一级编成，
## 靠 DZ 归属比靠编成名更靠得住。
func _airborne_at_marker(hx: String, covered: Dictionary) -> Array:
	var out: Array = []
	var ids: Array = []
	for m in dz_markers:
		var mhx := str(m.get("hex", ""))
		if mhx == "":
			mhx = str(m.get("historicalHex", ""))
		if mhx == hx:
			ids.append(str(m.get("id", "")))
	if ids.is_empty():
		return out
	for uid in unit_defs:
		if covered.has(uid):
			continue
		var am := str(unit_defs[uid].get("airborne_mode", ""))
		if am != "parachute" and am != "airlanding":
			continue
		var m := airdrop_marker_for(str(uid))
		if m.is_empty():
			continue
		if ids.has(str(m.get("id", ""))):
			out.append(str(uid))
	return out


func _schedule_hex(raw: String) -> String:
	if raw == "" or raw == "Off-Map" or raw == "Withdraw":
		return ""
	if profile == null:
		return ""
	var hx := profile.normalize_hex(raw, hexes)
	if hx != "" and hexes.has(hx):
		return hx
	var first := raw.split(" or ")[0].strip_edges()
	hx = profile.normalize_hex(first, hexes)
	if hx != "" and hexes.has(hx):
		return hx
	return ""


func dz_marker(id: String) -> Dictionary:
	for m in dz_markers:
		if str(m.get("id", "")) == id:
			return m
	return {}


func dz_placed_count() -> int:
	var n := 0
	for m in dz_markers:
		if str(m.get("hex", "")) != "":
			n += 1
	return n


func dz_ready() -> bool:
	if dz_markers.is_empty():
		return false
	for m in dz_markers:
		if str(m.get("hex", "")) == "":
			return false
	return true


func dz_select(id: String) -> bool:
	if not dz_active:
		return false
	if dz_marker(id).is_empty():
		return false
	dz_selected = id
	return true


## 2.1b 两条约束：同师标记都在任一共同格 20 格内；任意两个标记不同格、不相邻。
func dz_place(id: String, hx: String) -> Dictionary:
	if not dz_active:
		return {"ok": false, "reason": "当前不是 DZ 标定阶段"}
	var marker := dz_marker(id)
	if marker.is_empty():
		return {"ok": false, "reason": "未知标记"}
	if str(marker.get("hex", "")) != "":
		return {"ok": false, "reason": "该标记已标定"}
	if profile != null:
		hx = profile.normalize_hex(hx, hexes)
	if not hexes.has(hx):
		return {"ok": false, "reason": "格号不在图内"}
	var same_div: Array = [hx]
	for m in dz_markers:
		if str(m.get("id", "")) == id:
			continue
		var mhx := str(m.get("hex", ""))
		if mhx == "":
			continue
		if mhx == hx:
			return {"ok": false, "reason": "该格已有其它 DZ 标记"}
		if HexGridScript.neighbors(mhx).has(hx):
			return {"ok": false, "reason": "DZ 标记不能相邻"}
		if str(m.get("division", "")) == str(marker.get("division", "")):
			same_div.append(mhx)
	if same_div.size() > 1:
		var fits := false
		for center in same_div:
			var all_in := true
			for other in same_div:
				if HexGridScript.distance(str(center), str(other)) > 20:
					all_in = false
					break
			if all_in:
				fits = true
				break
		if not fits:
			return {"ok": false, "reason": "同师 DZ 必须都在任一共同格 20 格内"}
	marker["hex"] = hx
	_log("DZ 标定：%s（%s）→ %s。" % [str(marker.get("nameZh", marker.get("name", ""))),
		str(marker.get("kind", "DZ")), hx])
	return {"ok": true, "hex": hx}


func dz_place_historical() -> int:
	var n := 0
	for m in dz_markers:
		var hx := str(m.get("historicalHex", ""))
		if hx == "" and not (m.get("historicalAlt", []) as Array).is_empty():
			hx = str((m.get("historicalAlt", []) as Array)[0])
		if hx == "" or not hexes.has(hx):
			continue
		m["hex"] = hx
		n += 1
	if n > 0:
		_log("DZ 标定：按历史格放置 %d 个标记。" % n)
	return n


func dz_confirm() -> bool:
	if not dz_active:
		return false
	if dz_mode == "choice":
		return false
	if not dz_ready():
		return false
	dz_active = false
	dz_selected = ""
	_resume_after_dz()
	return true


## DZ 阶段收尾：先回到被挂起的初设，再开局或跳到下一个阶段。
func _resume_after_dz() -> void:
	if dz_setup_hold:
		setup_active = true
		for s in _setup_side_order():
			if not _setup_groups_for_side(str(s)).is_empty():
				setup_side = str(s)
				break
		_setup_select_next()
		_log("DZ/LZ 标定完成，进入%s初设。" % side_name(setup_side))
	else:
		_begin_turn()
		_auto_skip_reinforcement()


func airdrop_enabled() -> bool:
	return not dz_markers.is_empty()


## 本回合是否真的有算子要投（免点数剧本在增援表没列到的回合就没活干）。
func airdrop_has_work() -> bool:
	return airdrop_enabled() and not airdrop_roster().is_empty()


## 2.1a: 每个团/旅一个 DZ，师滑翔/直属一个 LZ/DZ。按单位名后缀归到标记。
func airdrop_marker_for(uid: String) -> Dictionary:
	if not unit_defs.has(uid):
		return {}
	var d: Dictionary = unit_defs[uid]
	var div := str(d.get("division", ""))
	var name := str(d.get("name", ""))
	for m in dz_markers:
		if str(m.get("division", "")) != div:
			continue
		var hits: Array = m.get("match", [])
		if hits.is_empty():
			continue
		for tok in hits:
			if name.contains(str(tok)):
				return m
	for m in dz_markers:
		if str(m.get("division", "")) == div \
				and (m.get("match", []) as Array).is_empty():
			return m
	return {}


func airdrop_roster() -> Array:
	var out: Array = []
	if not airdrop_enabled():
		return out
	if air_no_points:
		for row in air_schedule:
			var uid := str(row.get("uid", ""))
			if int(row.get("turn", 1)) > turn:
				continue
			if uid == "" or unit_state.has(uid) or air_done.has(uid):
				continue
			var hx := str(row.get("hex", ""))
			if hx == "" or not hexes.has(hx):
				continue
			var m2 := airdrop_marker_for(uid)
			out.append({"uid": uid, "marker": str(m2.get("id", "")),
				"hex": hx, "turn": int(row.get("turn", 1))})
		return out
	for uid in unit_defs:
		var d: Dictionary = unit_defs[uid]
		var mode := str(d.get("airborne_mode", ""))
		if mode != "parachute" and mode != "airlanding":
			continue
		# 2.1h：Pilot 不花点数，随滑翔点自动到场，不进点名册。
		if (d.get("capabilities", []) as Array).has("pilot_free_arrival"):
			continue
		if unit_state.has(uid) or air_done.has(uid):
			continue
		var m := airdrop_marker_for(str(uid))
		if m.is_empty():
			continue
		out.append({"uid": str(uid), "marker": str(m.get("id", "")),
			"hex": str(m.get("hex", ""))})
	return out


## 名册按「抵达格」分行，同一格一排算子；UI 再按师分选项卡。
func airdrop_rows() -> Array:
	var rows: Array = []
	var index := {}
	for row in airdrop_roster():
		var hx := str(row.get("hex", ""))
		if not index.has(hx):
			var uid := str(row.get("uid", ""))
			var m := airdrop_marker_for(uid)
			index[hx] = rows.size()
			rows.append({
				"hex": hx,
				"div": str(unit_defs.get(uid, {}).get("division", "")),
				"marker": str(row.get("marker", "")),
				"kind": str(m.get("kind", "DZ")) if str(m.get("hex", "")) == hx else "DZ",
				"units": [],
			})
		(rows[int(index[hx])]["units"] as Array).append(str(row.get("uid", "")))
	return rows


func airdrop_units(marker_id: String) -> Array:
	var out: Array = []
	for row in airdrop_roster():
		if str(row.get("marker", "")) == marker_id:
			out.append(str(row.get("uid", "")))
	return out


## 空投放点：有点数的剧本用标定/规划的 DZ；免点数的剧本用增援表指定的格。
func airdrop_hex_for(uid: String) -> String:
	if air_no_points:
		for row in air_schedule:
			if str(row.get("uid", "")) == uid:
				return str(row.get("hex", ""))
		return ""
	return str(airdrop_marker_for(uid).get("hex", ""))


func airdrop_is_glider(uid: String) -> bool:
	return str(unit_defs.get(uid, {}).get("airborne_mode", "")) == "airlanding"


func airdrop_available_points(kind: String) -> int:
	return maxi(0, int(air_points.get(kind, 0)) - int(air_spent.get(kind, 0)))


## 2.1c: 一个点落一个算子；滑翔机算子只能花滑翔点。
## 免点数剧本（5.2/5.3/5.4/5.12）：单位按增援表抵达，不花点。
func airdrop_can_drop(uid: String) -> Dictionary:
	if not airdrop_enabled():
		return {"ok": false, "reason": "该剧本没有空降规则"}
	if not air_glider_pending.is_empty():
		return {"ok": false, "reason": "先给滑翔机选定落点"}
	if not unit_defs.has(uid):
		return {"ok": false, "reason": "未知单位"}
	if unit_state.has(uid):
		return {"ok": false, "reason": "该单位已在图上"}
	var m := airdrop_marker_for(uid)
	if m.is_empty() and not air_no_points:
		return {"ok": false, "reason": "该单位没有对应 DZ"}
	var hx := airdrop_hex_for(uid)
	if hx == "":
		return {"ok": false, "reason": "所属 DZ 尚未标定" if not air_no_points else "本回合该单位还不该到场"}
	var glider := airdrop_is_glider(uid)
	if air_no_points:
		return {"ok": true, "glider": glider, "marker": str(m.get("id", "")), "hex": hx}
	var kind := "glider" if glider else "airDrop"
	if airdrop_available_points(kind) <= 0:
		return {"ok": false, "reason": "本回合%s点已用完" % ("滑翔" if glider else "空投")}
	return {"ok": true, "glider": glider, "marker": str(m.get("id", "")), "hex": hx}


func airdrop_select(uid: String) -> bool:
	var can := airdrop_can_drop(uid)
	if not bool(can.get("ok", false)):
		return false
	drop_selected = uid
	return true


## 2.1d: 先放到 DZ，再掷方向/距离/损失。返回骰点与落点，UI 负责动画。
## 滑翔机可以（不是必须）从散落格再挪一格：不给 adjust_hex 时先挂起，等玩家点格；
## 给了 adjust_hex 就一次落完（点散落格本身 = 不修正）。
func airdrop_drop(uid: String, dir_roll: int = 0, dist_roll: int = 0,
		loss_roll: int = 0, adjust_hex: String = "") -> Dictionary:
	var can := airdrop_can_drop(uid)
	if not bool(can.get("ok", false)):
		return {"ok": false, "reason": str(can.get("reason", "不能空降"))}
	var m := airdrop_marker_for(uid)
	var dir := dir_roll if dir_roll > 0 else rng.randi_range(1, 6)
	var dist := dist_roll if dist_roll > 0 else rng.randi_range(1, 6)
	var loss := loss_roll if loss_roll > 0 else rng.randi_range(1, 6)
	var glider := bool(can.get("glider", false))
	var dz_hex := str(can.get("hex", ""))
	if glider and adjust_hex == "":
		var hold := _air_hold_glider(uid, dz_hex, dir, dist, loss, str(m.get("id", "")))
		if not hold.is_empty():
			return hold
	return _air_drop_finish(uid, dz_hex, dir, dist, loss, glider,
		adjust_hex, str(m.get("id", "")))


## 掷骰后先不落子：把散落格与「散落格 + 六邻格」交给 UI 高亮，等玩家选。
## 出图的散落没有修正余地（规则：散出地图边即消灭），此时照旧直接结算。
func _air_hold_glider(uid: String, dz_hex: String, dir: int, dist: int,
		loss: int, marker: String) -> Dictionary:
	var sc := airdrop_scatter_hex(dz_hex, dir, dist)
	if not bool(sc.get("ok", false)):
		return {}
	if bool(sc.get("off_map", false)):
		return {}
	var hx := str(sc.get("landing", ""))
	if hx == "":
		return {}
	var opts: Array = [hx]
	for nb in HexGridScript.neighbors(hx):
		if hexes.has(nb):
			opts.append(nb)
	air_glider_pending = {
		"uid": uid, "dir": dir, "dist": dist, "loss": loss,
		"dz": dz_hex, "hex": hx, "options": opts, "marker": marker,
	}
	drop_selected = ""
	_log("空降 %s：%s %d 格落到 %s，滑翔机可修正一格。" % [
		unit_name(uid), str(sc.get("direction", "")), int(sc.get("steps", 0)), hx])
	return {
		"ok": true, "pending": true, "glider": true, "marker": marker,
		"hex": hx, "options": opts, "dir_roll": dir, "dist_roll": dist,
		"loss_roll": loss, "steps": int(sc.get("steps", 0)),
		"direction": str(sc.get("direction", "")),
	}


## 滑翔机定落点：hx 必须是散落格或它的相邻格；点散落格表示不修正。
func airdrop_confirm_adjust(hx: String) -> Dictionary:
	if air_glider_pending.is_empty():
		return {"ok": false, "reason": "没有待定的滑翔机落点"}
	var opts: Array = air_glider_pending.get("options", [])
	if not opts.has(hx):
		return {"ok": false, "reason": "只能落在散落格或其相邻格"}
	var p := air_glider_pending
	air_glider_pending = {}
	return _air_drop_finish(str(p.get("uid", "")), str(p.get("dz", "")),
		int(p.get("dir", 1)), int(p.get("dist", 1)), int(p.get("loss", 1)),
		true, hx, str(p.get("marker", "")))


## 落子 + 扣点 + 记名册，一次落完的公共尾巴。
func _air_drop_finish(uid: String, dz_hex: String, dir: int, dist: int, loss: int,
		glider: bool, adjust_hex: String, marker: String) -> Dictionary:
	var res := resolve_air_drop(uid, dz_hex, dir, dist, loss, glider, "", adjust_hex)
	if not bool(res.get("ok", false)):
		return res
	if not air_no_points:
		var kind := "glider" if glider else "airDrop"
		air_spent[kind] = int(air_spent.get(kind, 0)) + 1
	air_done[uid] = true
	drop_selected = ""
	res["dir_roll"] = dir
	res["dist_roll"] = dist
	res["loss_roll"] = loss
	res["glider"] = glider
	res["marker"] = marker
	if adjust_hex != "":
		res["chosen"] = adjust_hex
	# 2.1h：1ABN 第一次动用滑翔点时，Pilot 免费到场（作品层决定，未实现的国家无副作用）。
	if glider and profile != null:
		var extra := profile.on_glider_landed(self, marker)
		if not extra.is_empty():
			res["pilots"] = extra.get("pilots", [])
			res["pilot_hex"] = extra.get("hex", "")
	return res


## 散落格预览（UI 用）：只算落点，不落子。
func airdrop_scatter_hex(dz_hex: String, dir_roll: int, dist_roll: int) -> Dictionary:
	if profile == null or not profile.has_method("air_drop_scatter_hex"):
		return {"ok": false}
	return profile.air_drop_scatter_hex(self, dz_hex, dir_roll, dist_roll)


func airdrop_pending() -> Dictionary:
	return air_glider_pending


## 2.1g：拿 1 个空投/滑翔点换 1 点炮兵弹药。距离掷 2d6 求和当格数（不是单位散落的
## 「距离骰/2」），也不掷空投损失骰。落点按「正常移动能不能走到」比远近：
## 友军更近 → 归该师的弹药池；敌军更近 → 丢；等距掷币。点数不论成败都扣。
func airdrop_ammo_point(kind: String, marker_id: String, dir_roll: int = 0,
		dist_a: int = 0, dist_b: int = 0) -> Dictionary:
	if not airdrop_enabled():
		return {"ok": false, "reason": "该剧本没有空降"}
	if air_no_points:
		return {"ok": false, "reason": "该剧本用固定空投表，没有点数"}
	if kind != "airDrop" and kind != "glider":
		return {"ok": false, "reason": "点数类型无效"}
	if profile == null or not profile.has_method("air_drop_ammo_scatter"):
		return {"ok": false, "reason": "该作不支持弹药点"}
	if profile.has_method("airdrop_ammo_allowed") and not bool(profile.airdrop_ammo_allowed()):
		return {"ok": false, "reason": "本剧本不用弹药空投"}
	var dz_hex := ""
	var dz_div := ""
	var dz_kind := ""
	for m in dz_markers:
		if str(m.get("id", "")) == marker_id:
			dz_hex = str(m.get("hex", ""))
			dz_div = str(m.get("division", ""))
			dz_kind = str(m.get("kind", ""))
			break
	if dz_hex == "" or not hexes.has(dz_hex):
		return {"ok": false, "reason": "该 DZ/LZ 还没标定"}
	# 1.8b：弹药点只补给有空投炮兵的三个空降师。波兰旅没有炮兵、没有弹药标记，
	# 它的 DZ 上不给投弹药（投出去也没有池子收）。
	if profile.ammo_pool_for_division(dz_div) == "":
		return {"ok": false, "reason": "%s没有炮兵，不能在这里空投弹药" % _side_division_label(dz_div)}
	# 2.1f：弹药点只能投在本师那个滑翔 DZ/LZ 上（师直属单位用的那一个）。
	if dz_kind != "LZ/DZ":
		return {"ok": false, "reason": "弹药点只能投在本师的滑翔 DZ/LZ"}
	if airdrop_available_points(kind) <= 0:
		return {"ok": false, "reason": "本回合点数已用完"}
	var dir := dir_roll if dir_roll > 0 else rng.randi_range(1, 6)
	var da := dist_a if dist_a > 0 else rng.randi_range(1, 6)
	var db := dist_b if dist_b > 0 else rng.randi_range(1, 6)
	var distance := da + db
	var sc := profile.air_drop_ammo_scatter(self, dz_hex, dir, distance)
	if not bool(sc.get("ok", false)):
		return {"ok": false, "reason": str(sc.get("reason", "散落无效"))}
	var landing := str(sc.get("landing", dz_hex))
	var res := {
		"ok": true, "landing": landing, "direction": str(sc.get("direction", "")),
		"dir_roll": dir, "dist_roll": distance, "marker": marker_id,
		"lost": false, "pool": "", "reason": "", "total": 0,
	}
	var near_div := ""
	if bool(sc.get("off_map", false)):
		res["lost"] = true
		res["reason"] = "散落出图"
	else:
		var mine := _nearest_side_distance(landing, "allied")
		var foe := _nearest_side_distance(landing, "german")
		near_div = str(mine.get("division", ""))
		var to_friend := int(mine.get("dist", 999999))
		var to_enemy := int(foe.get("dist", 999999))
		if to_friend >= 999999 and to_enemy >= 999999:
			res["lost"] = true
			res["reason"] = "附近没有能走到该格的单位"
		elif to_enemy < to_friend:
			res["lost"] = true
			res["reason"] = "敌方更近"
		elif to_friend == to_enemy:
			# 规则：等距掷币决定归属。
			if rng.randi_range(1, 2) == 2:
				res["lost"] = true
				res["reason"] = "等距掷币判给敌方"
			else:
				res["pool"] = profile.ammo_pool_for_division(near_div)
		else:
			res["pool"] = profile.ammo_pool_for_division(near_div)
	if not bool(res["lost"]) and str(res["pool"]) == "":
		res["lost"] = true
		if near_div != "":
			res["reason"] = "最近的友军是%s，没有炮兵，弹药点作废" % _side_division_label(near_div)
		else:
			res["reason"] = "最近友军不属任何有空投补给的师"
	if not air_no_points:
		air_spent[kind] = int(air_spent.get(kind, 0)) + 1
	if not bool(res["lost"]):
		var pool := str(res["pool"])
		var cur := int(ammo.get(pool, 0))
		if ammo.has(pool) and cur < 0:
			pass  # 无限池不加数
		else:
			ammo[pool] = cur + 1
		res["total"] = ammo_points(pool)
	# 2.1h：1ABN 的滑翔点用在弹药点上，同样算「动用滑翔点」，Pilot 跟着到场。
	if kind == "glider" and profile != null:
		var extra := profile.on_glider_landed(self, marker_id)
		if not extra.is_empty():
			res["pilots"] = extra.get("pilots", [])
	return res


## 2.1g 用：按「正常移动能不能走到」算到某方最近单位的格数。
## 逐个候选单位跑一次逐格 BFS（用该单位自己的 step_cost），因此受该单位的地形
## 禁入、Enclosed、单位类别限制；敌占格绕开。只算格数，不算 MP 消耗。
## 返回 {dist, uid, division}；走不到给 999999。
func _nearest_side_distance(hx: String, side: String) -> Dictionary:
	var best := {"dist": 999999, "uid": "", "division": ""}
	if not hexes.has(hx):
		return best
	var cands: Array = []
	for uid in unit_state:
		if not is_alive(uid) or unit_side(uid) != side:
			continue
		var uh := str(unit_state[uid].get("hex", ""))
		if uh == "" or not hexes.has(uh):
			continue
		var d0 := int(HexGridScript.distance(uh, hx))
		# 40 格是够用的上界（INS 图 62×36）：更远的单位不会影响「谁更近」，
		# 逐单位 BFS 也不至于跑满全场。
		if d0 < 40:
			cands.append([d0, str(uid)])
	cands.sort()
	for pair in cands:
		if int(pair[0]) >= int(best["dist"]):
			break
		var uid := str(pair[1])
		var dd := _unit_hex_distance(uid, hx, int(best["dist"]))
		if dd < int(best["dist"]):
			best = {"dist": dd, "uid": uid,
				"division": str(unit_def(uid).get("division", ""))}
	return best


## 单枚单位到目标格的格数（BFS，按该单位可走的格边）；走不到给 999999。
## cutoff 只用来剪枝：比它远的距离没人关心。
func _unit_hex_distance(uid: String, target_hx: String, cutoff: int) -> int:
	var src := str(unit_state.get(uid, {}).get("hex", ""))
	if src == "" or not hexes.has(src) or not hexes.has(target_hx):
		return 999999
	if src == target_hx:
		return 0
	var side := unit_side(uid)
	var blocked := {}
	for other in unit_state:
		if not is_alive(other) or unit_side(other) == side:
			continue
		var oh := str(unit_state[other].get("hex", ""))
		if oh != "":
			blocked[oh] = true
	var seen := {src: 0}
	var queue: Array = [src]
	while not queue.is_empty():
		var cur := str(queue.pop_front())
		var d := int(seen[cur])
		if d + 1 >= cutoff:
			continue
		for nb in _nb_list.get(cur, []):
			if seen.has(nb) or not hexes.has(nb):
				continue
			if not bool(hexes[nb].get("on_map", true)):
				continue
			if blocked.has(nb):
				continue
			if is_enclosed_hex(nb) and not is_dukw(uid):
				continue
			if step_cost(uid, cur, nb) >= INF:
				continue
			seen[nb] = d + 1
			if nb == target_hx:
				return d + 1
			queue.append(nb)
	return 999999


func airdrop_points_text() -> String:
	if not airdrop_enabled():
		return ""
	if air_no_points:
		return ""
	return "空投 %d/%d · 滑翔 %d/%d" % [
		airdrop_available_points("airDrop"), int(air_points.get("airDrop", 0)),
		airdrop_available_points("glider"), int(air_points.get("glider", 0))]


func _begin_air_drop() -> void:
	if not airdrop_enabled():
		return
	drop_selected = ""
	air_glider_pending = {}
	if air_no_points:
		air_points = {"airDrop": 0, "glider": 0}
		air_spent = {"airDrop": 0, "glider": 0}
		_log("空降：第 %d 回合按增援表抵达 %d 个单位（无空投点）。" % [
			turn, airdrop_roster().size()])
		return
	var die := 0
	if turn >= 4:
		die = rng.randi_range(1, 6)
	var rules = profile.get("rules") if profile != null else null
	if rules == null:
		return
	var p: Dictionary = rules.air_drop_points(turn, turn % 2 == 1, die)
	air_points = {"airDrop": int(p.get("airDrop", 0)), "glider": int(p.get("glider", 0))}
	air_spent = {"airDrop": 0, "glider": 0}
	_log("空投点：第 %d 回合 空投 %d / 滑翔 %d%s。" % [
		turn, int(air_points["airDrop"]), int(air_points["glider"]),
		"" if die == 0 else "（掷 %d）" % die])


## Reinforcements are placed by the engine when the phase opens, so the phase
## itself has nothing left for the player to do; skip straight to movement.
## 3.3：德军这一侧还在等「入场 / 延迟一区」的决定时不能跳过。
func _auto_skip_reinforcement() -> void:
	if phase != Phase.REINFORCEMENT:
		return
	if reinforcement_hold_pending:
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
	for side in ["allied", "german"]:
		for row in data.get(side, []):
			if not (row is Dictionary):
				continue
			var batch := {
				"turn": int(row.get("turn", 1)),
				"side": side,
				"formation": "",
				"axis": "ooa",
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
	for pair in [["allies", "allied"], ["germans", "german"]]:
		var key := str(pair[0])
		var side := str(pair[1])
		for row in rt.get(key, []):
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
					"axis": "table",
					"units": units,
					"areas": [],
					"hexes": [],
				}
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
	var still_due: Array = []
	var labels: Array = []
	var area_labels: Array = []
	var hex_labels: Array = []
	for batch in due_reinforcements:
		if str(batch.get("side", "")) != side or int(batch.get("turn", 1)) > turn:
			still_due.append(batch)
			continue
		var r := _place_batch(batch, side)
		placed += int(r.get("placed", 0))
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
			still_due.append(rest)
	due_reinforcements = still_due
	pending_reinforcements = still_due.filter(
		func(b): return str(b.get("side", "")) == side and int(b.get("turn", 1)) <= turn)
	if placed > 0:
		invalidate_zoc()
		_record_placed(side, placed, labels, area_labels, hex_labels)
	if not pending_reinforcements.is_empty():
		_log("%s 有 %d 批增援未能入场（入场区满或不通）" % [side_name(side), pending_reinforcements.size()])
	return placed


func _record_placed(side: String, placed: int, labels: Array, areas: Array, hexes: Array) -> void:
	reinforcement_seq += 1
	last_reinforcement = {
		"side": side, "count": placed, "turn": turn,
		"formations": labels, "areas": areas, "hexes": hexes,
	}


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
	for u in batch.get("units", []):
		var uid := str(u.get("unitId", ""))
		if uid == "" or not unit_defs.has(uid) or unit_state.has(uid):
			continue
		var hx := _entry_hex(str(batch.get("formation", "")), side, uid, area_ids, extra_hexes)
		if hx == "":
			left.append(u)
			continue
		_place_unit(uid, hx, bool(u.get("stepLoss", false)))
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
	if side != "" and side != "german":
		return ""
	return next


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
	if str(batch.get("side", "")) != "german":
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
		for hx in (entry_areas.get(str(letter), {}) as Dictionary).get("hexes", []):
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
	for uid in uids:
		var step := false
		for u in b.get("units", []):
			if str(u.get("unitId", "")) == str(uid):
				step = bool(u.get("stepLoss", false))
				break
		_place_unit(str(uid), hx, step)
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
	due_reinforcements[index] = b
	invalidate_zoc()
	_record_placed(side, uids.size(), [str(b.get("formation", ""))],
		b.get("areas", []), [hx])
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
	var r := _place_batch(b, str(b.get("side", "")))
	var left: Array = r.get("left", [])
	if left.is_empty():
		due_reinforcements.remove_at(index)
	else:
		b["units"] = left
		due_reinforcements[index] = b
	if int(r.get("placed", 0)) > 0:
		invalidate_zoc()
		_record_placed(str(b.get("side", "")), int(r.get("placed", 0)),
			r.get("labels", []), r.get("areas", []), r.get("hexes", []))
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
		var area: Dictionary = entry_areas.get(str(areas[0]) if not areas.is_empty() else "", {})
		var ah: Array = area.get("hexes", [])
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
			stop = not reinforcement_choices_for(active_side).is_empty()
		else:
			stop = not reinforcement_groups_for(active_side).is_empty()
		if stop:
			reinforcement_choices = reinforcement_groups_for(active_side)
			reinforcement_hold_pending = true
			_log("%s 增援 %d 组待入场" % [
				side_name(active_side), reinforcement_choices.size()])
			return
	place_due_reinforcements(active_side)


func _entry_hex(formation: String, side: String, uid: String, areas: Array, extra_hexes: Array = []) -> String:
	var pool: Array = []
	for letter in areas:
		var area: Dictionary = entry_areas.get(str(letter), {})
		for hx in area.get("hexes", []):
			if hexes.has(hx) and not pool.has(hx):
				pool.append(hx)
	for hx in extra_hexes:
		if hexes.has(hx) and not pool.has(hx):
			pool.append(hx)
	if pool.is_empty():
		return _find_entry_hex(side, uid)
	pool.sort_custom(func(a, b): return stack_count(a, side) < stack_count(b, side))
	for hx in pool:
		if not enemy_units_at(hx, side).is_empty():
			continue
		if stack_count(hx, side) >= _stack_limit_at(hx, side):
			continue
		if terrain_mp_for(uid, hx) >= INF:
			continue
		return hx
	# 5.0a 增援放置时可以超堆叠（该阶段内必须拆开）：入场区满了也照样进。
	for hx in pool:
		if not enemy_units_at(hx, side).is_empty():
			continue
		if terrain_mp_for(uid, hx) >= INF:
			continue
		return hx
	# The printed area is blocked; spill to the nearest hex of the same map edge.
	return _find_entry_hex(side, uid)


func _place_unit(uid: String, hx: String, step_loss: bool) -> void:
	unit_state[uid] = {
		"hex": hx, "step_loss": step_loss, "dg": false, "oos": false,
		"mp_spent": 0.0, "moved": false, "attacked": false,
		"defended": false, "defend_exempt": false, "air_dropped_turn": -1,
		"no_move_turn": -1,
		"barraged_turn": -1, "start_in_ezoc": false, "eliminated": false,
	}
	set_control(hx, unit_side(uid))
	for i in range(eliminated.size() - 1, -1, -1):
		if str(eliminated[i].get("id", "")) == uid:
			eliminated.remove_at(i)


func _begin_turn() -> void:
	phase = Phase.REINFORCEMENT
	if barrage == null:
		barrage = BarrageSystemScript.new()
		barrage.reset_scenario(self)
	barrage.begin_turn(self)
	overrun_targets.clear()
	overrun_stacks.clear()
	defended_hexes.clear()
	ferry_crossings.clear()  # 1.14: 渡口每回合重新计 4 个
	_zoc_cache.clear()
	_supply_cache.clear()
	for uid in unit_state:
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
	state_revision += 1
	if phase == Phase.REINFORCEMENT:
		_roll_air_strikes(active_side)
		_open_reinforcement()
	elif phase == Phase.ROAD_MARCH:
		# 1.12: one road march per unit this phase; the normal move still follows.
		for uid in unit_state:
			if unit_def(uid)["side"] == active_side:
				unit_state[uid]["road_marched"] = false
	elif phase == Phase.MOVEMENT or phase == Phase.EXPLOITATION:
		overrun_targets.clear()
		overrun_stacks.clear()
		for uid in unit_state:
			if unit_def(uid)["side"] != active_side:
				continue
			var st = unit_state[uid]
			st["mp_spent"] = 0.0
			st["moved"] = false
			st["attacked"] = false
			st["start_in_ezoc"] = is_enemy_zoc(st["hex"], active_side)
		if phase == Phase.MOVEMENT:
			_bridge_scan_movement_start()
	elif phase == Phase.COMBAT:
		# Overruns earlier in the turn do not use up a unit's Combat Phase attack.
		# SCS 7.2d: one attack per unit and one defence per hex per combat phase.
		for uid in unit_state:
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
	if game_over:
		return
	# 滑翔机修正本就是「if desired」：还想不通就直接按散落格落，别卡住阶段。
	# 先记撤回点再结算，撤回能退回「待选落点」这一步。
	push_undo("结束阶段")
	if phase == Phase.REINFORCEMENT and reinforcement_hold_pending:
		# 玩家直接点结束：按「全部入场」收尾，阶段会自己跳走。
		finish_reinforcement_decisions()
		return
	if not air_glider_pending.is_empty():
		airdrop_confirm_adjust(str(air_glider_pending.get("hex", "")))
	# SCS 4.0a: stacking is checked at phase end, not only at cleanup/turn end.
	var check_phases: Array = profile.overstack_check_phases(active_side) if profile != null else []
	if check_phases.is_empty() or check_phases.has(phase_key()):
		apply_overstack(active_side, "phase")
	var seq := phase_sequence(active_side)
	var idx := seq.find(phase)
	if idx < 0 or idx >= seq.size() - 1:
		_end_player_turn()
	else:
		phase = seq[idx + 1]
		begin_phase()


func _end_player_turn() -> void:
	# 换手不封存：对面还没掷骰之前，上一阶段仍然可以收回来（见 _undo()）。
	apply_overstack(active_side, "end")
	if active_side == first_side:
		active_side = other_side(active_side)
		phase = Phase.REINFORCEMENT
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
		var p: int = int(PHASE_BY_ID.get(str(id), -1))
		if p >= 0:
			seq.append(p)
	if seq.is_empty() and series != null:
		for id in series.standard_phases():
			var p: int = int(PHASE_BY_ID.get(str(id), -1))
			if p >= 0:
				seq.append(p)
	if seq.is_empty():
		# Last-resort SCS 1.0 baseline if the series file is missing.
		seq = [Phase.REINFORCEMENT, Phase.MOVEMENT, Phase.COMBAT,
			Phase.EXPLOITATION, Phase.SUPPLY, Phase.CLEANUP]
	if profile != null and not profile.exploitation_allowed(weather):
		seq.erase(Phase.EXPLOITATION)
	return seq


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
	return str(unit_def(uid).get("side", ""))


func unit_class(uid: String) -> String:
	return str(unit_def(uid).get("class", ""))


func is_artillery(uid: String) -> bool:
	return bool(unit_def(uid).get("artillery", false)) or unit_class(uid) == "artillery"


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


func hex_units(hx: String) -> Array:
	var out: Array = []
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


func stack_count(hx: String, side: String) -> int:
	return hex_units_side(hx, side).size()


func set_control(hx: String, side: String) -> void:
	if not hexes.has(hx):
		return
	control[hx] = side
	_entered_for(side)[hx] = true


func control_of(hx: String) -> String:
	return str(control.get(hx, ""))


# ---------------------------------------------------------------- effects
func is_dg(uid: String) -> bool:
	return bool(unit_state.get(uid, {}).get("dg", false))


func is_oos(uid: String) -> bool:
	return bool(unit_state.get(uid, {}).get("oos", false))


func cannot_exploit(uid: String) -> bool:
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
		v *= profile.oos_attack_multiplier()
	v *= profile.attack_multiplier(unit_def(uid), unit_side(uid), weather)
	return v


func effective_defense(uid: String) -> float:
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
	return v


func effective_barrage(uid: String) -> int:
	var v := base_barrage(uid)
	if v <= 0:
		return 0
	if is_dg(uid):
		v = int(floor(v * profile.dg_barrage_multiplier()))
	if is_oos(uid) and not series.oos_barrage_allowed():
		return 0
	return v


## ZOC is derived from live units: lose a step below the printed-attack floor,
## take a DG/OOS marker, or leave the map and the hexes stop being controlled.
## Anything that touches a unit's hex, steps, DG or OOS must drop the cache.
func invalidate_zoc() -> void:
	_zoc_cache.clear()
	state_revision += 1


## 只用于重画：控制区可能变了，但游戏状态没变，别把依赖 revision 的缓存
## （胜利点、AI 评估）一起作废，否则每次点击都重算一遍全图。
func drop_zoc_cache() -> void:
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
	var out := {}
	for uid in unit_state:
		if not is_alive(uid) or unit_side(uid) != side or not has_zoc(uid):
			continue
		var from := str(unit_state[uid]["hex"])
		# SCS 2.0b: the ZOC is only the hexes this unit could enter with regular
		# movement, so prohibited terrain and impassable hexsides do not project.
		for nb in HexGridScript.neighbors(from):
			if not hexes.has(nb):
				continue
			if terrain_mp_for(uid, nb) >= INF:
				continue
			if edge_cost(from, nb, unit_def(uid), uid) >= INF:
				continue
			out[nb] = true
	_zoc_cache[side] = out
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
	var names := terrain_names(hx)
	if names.is_empty():
		return INF
	var worst := 0.0
	var power := is_motorized(uid) if uid != "" else false
	var udef := unit_def(uid) if uid != "" else {}
	for name in names:
		worst = maxf(worst, profile.terrain_mp(tec, str(name), weather, power, udef))
	return worst


func edge_kind(from_hx: String, to_hx: String) -> String:
	var dir := str((_dir_of.get(from_hx, {}) as Dictionary).get(to_hx, ""))
	if dir == "":
		return ""
	var sides: Dictionary = hexes.get(from_hx, {}).get("hexsides", {})
	return str(sides.get(dir, ""))


func edge_cost(from_hx: String, to_hx: String, udef: Dictionary = {}, uid: String = "") -> float:
	var kind := edge_kind(from_hx, to_hx)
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
	var a_road := a == "road" or a.contains("road_")
	var b_road := b == "road" or b.contains("road_")
	if a_road and b_road:
		return "Road"
	if a.contains("track") and b.contains("track"):
		return "Track"
	if a.contains("railroad") and b.contains("railroad"):
		return "Railroad"
	return ""


func step_cost(uid: String, from_hx: String, to_hx: String) -> float:
	var udef := unit_def(uid)
	# 剧本 Playing Area：范围外不能进入（5.9/5.10/5.11）。
	if profile != null and profile.has_method("in_play_area") and not profile.in_play_area(to_hx):
		return INF
	# A Ferry crossing costs no MP and ends movement; do not charge the far
	# bank's terrain or an EZOC on top of it. `_walk_field` stops expansion and
	# `move_unit()` spends the remaining MA.
	if edge_kind(from_hx, to_hx).to_lower().contains("ferry"):
		# 1.14：渡口只在常规移动阶段可用，进击不能渡；每方每回合共 4 个单位。
		if phase == Phase.EXPLOITATION:
			return INF
		if int(ferry_crossings.get(unit_side(uid), 0)) >= _ferry_capacity():
			return INF
		return 0.0
	# 1.15b/c：工兵渡口（只有本方能用）与桥接单位架成的桥（双方都能走）。
	var ew := engineer_work_for(from_hx, to_hx)
	if not ew.is_empty():
		if str(ew.get("kind", "")) == "ferry":
			if unit_side(uid) != str(ew.get("side", "")):
				return INF
			if phase == Phase.EXPLOITATION:
				return INF
			if int(ferry_crossings.get(unit_side(uid), 0)) >= _ferry_capacity():
				return INF
		return 0.0
	if bridge_blocks_move(from_hx, to_hx):
		return INF
	var terrain_cost := terrain_mp_for(uid, to_hx)
	var edge := edge_cost(from_hx, to_hx, udef, uid)
	# 3.2c: a hexside the road cannot offset still costs extra / stays impassable.
	if edge >= INF:
		return INF
	var best := INF
	if terrain_cost < INF:
		best = terrain_cost + edge
	var rk := road_kind(from_hx, to_hx)
	if rk != "":
		var road := profile.road_mp(tec, rk, weather, is_motorized(uid))
		# 3.2b/3.2d: a road cancels the hex terrain cost (even terrain that is
		# otherwise impassable), but not an uncancelled river hexside.
		best = minf(best, road + edge)
	if best >= INF:
		return INF
	var cost := maxf(best, 0.0)
	if is_enemy_zoc(to_hx, unit_side(uid)):
		cost += series.zoc_mp_cost()
	# Do not floor every hex at 1 MP: a primary/secondary road costs 1/2 MP,
	# so two road hexes can be entered with one MP. SCS 3.1e's "always one hex"
	# is handled by the first-step clamp in `_walk_field`, not by this floor.
	return cost


func reachable(uid: String) -> Dictionary:
	var field := _walk_field(uid)
	return field.get("dist", {})


## 逐格行进用：从单位当前位置到 to_hx 的最省路径（含起点）；走不到返回空。
## field 可以传上一帧算好的 `walk_field()`，省掉重复的 Dijkstra。
func move_path(uid: String, to_hx: String, field: Dictionary = {}) -> Array:
	var f: Dictionary = field if not field.is_empty() else _walk_field(uid)
	return path_from(f, to_hx)


## 公开的走法场：一次 Dijkstra 同时给出 dist 与 prev，移动范围和动画路径共用。
func walk_field(uid: String) -> Dictionary:
	return _walk_field(uid)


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
func _walk_field(uid: String) -> Dictionary:
	var st = unit_state.get(uid, {})
	if st.is_empty() or not is_alive(uid):
		return {}
	if int(st.get("no_move_turn", -1)) == turn:
		return {}  # 2.1e：落进 Polder 的单位当回合不能动
	if phase == Phase.EXPLOITATION:
		if not bool(unit_def(uid).get("exploit", false)):
			return {}
		if bool(st.get("start_in_ezoc", false)):
			return {}
		if not profile.exploitation_allowed(weather):
			return {}  # This work does not allow exploitation in this weather.
		if cannot_exploit(uid):
			return {}  # DG/OOS may lose exploitation by work rule
	var ma := effective_ma(uid)
	# INS 1.12b: a road march has no range limit, but each unit may do it once
	# per phase and it does not spend MA (the normal move still comes later).
	var road_march := phase == Phase.ROAD_MARCH
	if road_march and bool(st.get("road_marched", false)):
		return {}
	var remaining := INF if road_march else ma - float(st.get("mp_spent", 0.0))
	if remaining <= 0.0:
		return {}
	var start := str(st["hex"])
	var side := unit_side(uid)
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
		else:
			enemy_here[oh] = true
	if road_march:
		# 1.12a: 起点有路、非 DG/断补、MA 不是 Na、不叠堆（入场区首回合例外）、
		# 距敌 4 格以上（3 格内含 3 格都不行）。
		if not _hex_has_road(start):
			return {}
		if not road_march_blockers(uid).is_empty():
			return {}
		if int(friendly_count.get(start, 0)) > 1 and not _in_entry_area(side, start):
			return {}
	var rm_max := 999
	if road_march and int(st.get("air_dropped_turn", -1)) == turn:
		rm_max = 12  # 1.12b(d)：本回合空投的单位最多走 12 格
	var dist := {start: 0.0}
	var hops := {start: 0}
	var prev := {}
	var open: Array = [[0.0, start]]
	while not open.is_empty():
		var cur := _heap_pop(open)
		var cur_cost: float = cur[0]
		var cur_hex: String = cur[1]
		if cur_cost > dist.get(cur_hex, INF):
			continue
		for nb in _nb_list.get(cur_hex, []):
			if not hexes.has(nb):
				continue
			if not bool(hexes[nb].get("on_map", true)):
				continue
			if enemy_here.has(nb):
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
				if _enemy_adjacent(nb, side):
					continue
				# 1.12b(c)：路上被友军占着就走不过去，只能在它前面停。
				if int(friendly_count.get(nb, 0)) > 0:
					continue
				if int(hops.get(cur_hex, 0)) + 1 > rm_max:
					continue
			if nb != start and int(friendly_count.get(nb, 0)) >= _stack_limit_at(nb, side):
				continue
			var c := step_cost(uid, cur_hex, nb)
			if c >= INF:
				continue
			var nc := cur_cost + c
			var first_step := cur_hex == start and float(st.get("mp_spent", 0.0)) <= 0.01
			if nc > remaining:
				if first_step and remaining > 0.0:
					nc = remaining  # SCS 3.1e: always one hex if MA > 0
				else:
					continue
			if nc < float(dist.get(nb, INF)):
				dist[nb] = nc
				hops[nb] = int(hops.get(cur_hex, 0)) + 1
				prev[nb] = cur_hex
				# A Ferry crossing ends movement: the far bank is reachable,
				# but no hex beyond it may be added to this range.
				var ends_here := edge_kind(cur_hex, nb).to_lower().contains("ferry")
				var ew_edge := engineer_work_for(cur_hex, nb)
				if not ew_edge.is_empty() and str(ew_edge.get("kind", "")) == "ferry":
					ends_here = true
				if not ends_here \
						and not (road_march and _hex_next_to_sea_bridge(nb)):
					_heap_push(open, [nc, nb])
	# 1.13：Enclosed 格只能当过路格，不能作为落点（抹掉终点，路径本身仍可穿过）。
	for hx in dist.keys():
		if str(hx) != start and is_enclosed_hex(str(hx)):
			dist.erase(hx)
	# 作品层落点限制（INS 2.3：解放后的装甲营须留在空降师 10 格内）。
	if profile != null:
		for hx in dist.keys():
			if str(hx) != start and profile.move_block_reason(self, uid, str(hx)) != "":
				dist.erase(hx)
	return {"dist": dist, "prev": prev, "start": start, "hops": hops}


## Binary min-heap helpers for Dijkstra. The old frontier sort was ~60 ms per
## click on the 2044-hex Rostov map; this keeps selection inside a frame budget.
## 1.12b(b)：这格紧挨着一条「道路跨过」的海线，道路行军到这里必须停。
func _hex_next_to_sea_bridge(hx: String) -> bool:
	for kind in (hexes.get(hx, {}).get("hexsides", {}) as Dictionary).values():
		var k := str(kind).to_lower()
		if k.contains("sea_line") and k.contains("bridge") and k.contains("road"):
			return true
	return false


## 1.12a(d)：起点距任一敌军 3 格以内（含 3 格）都不合格。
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
		out.append("landed_polder")
	if bool(d.get("movement_na", false)) or str(d.get("movement", "")).to_lower() == "na":
		out.append("ma_na")
	if stack_count(hx, side) > 1 and not _in_entry_area(side, hx):
		out.append("stacked")
	for other in unit_state:
		if other == uid or not is_alive(other) or unit_side(other) == side:
			continue
		if HexGridScript.distance(hx, str(unit_state[other]["hex"])) <= 3:
			out.append("too_close_to_enemy")
			break
	return out


func _in_entry_area(side: String, hx: String) -> bool:
	for letter in entry_areas:
		var area: Dictionary = entry_areas.get(letter, {})
		if str(area.get("side", "")) != side:
			continue
		if (area.get("hexes", []) as Array).has(hx):
			return true
	return false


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


func move_unit(uid: String, to_hx: String, dist: Dictionary = {}, field: Dictionary = {}) -> bool:
	var src: Dictionary = field if not field.is_empty() else _walk_field(uid)
	var reach: Dictionary = dist if not dist.is_empty() else (src.get("dist", {}) as Dictionary)
	if not reach.has(to_hx):
		return false
	if is_enclosed_hex(to_hx):
		return false  # 1.13：Enclosed 格不能停
	if profile != null:
		var blocked_reason := profile.move_block_reason(self, uid, to_hx)
		if blocked_reason != "":
			notice = blocked_reason
			return false
	if str(unit_state.get(uid, {}).get("hex", "")) == to_hx:
		return false
	push_undo("移动 %s" % unit_name(uid))
	var st = unit_state[uid]
	var cost: float = reach[to_hx]
	var crossed_ferry := edge_kind(str(st["hex"]), to_hx).to_lower().contains("ferry")
	var ew_move := engineer_work_for(str(st["hex"]), to_hx)
	if not ew_move.is_empty() and str(ew_move.get("kind", "")) == "ferry":
		crossed_ferry = true
	if crossed_ferry:
		var fs := unit_side(uid)
		ferry_crossings[fs] = int(ferry_crossings.get(fs, 0)) + 1
	# 1.3c: a side also controls every hex it moved through, not only the stop.
	var path: Array = path_from(src, to_hx)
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
	_bridge_check_pontoon(uid, to_hx)
	_bridge_note_enter(uid, to_hx)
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
	var out := reachable(first)
	if out.is_empty():
		return {}
	for i in range(1, ids.size()):
		var r := reachable(str(ids[i]))
		for hx in out.keys():
			if not r.has(hx):
				out.erase(hx)
	var side := unit_side(first)
	for hx in out.keys():
		var limit := _stack_limit_at(hx, side)
		if limit <= 0:
			continue
		var existing := 0
		for uid in hex_units_side(hx, side):
			if not ids.has(uid):
				existing += 1
		if existing + ids.size() > limit:
			out.erase(hx)
	return out


## Move a selected stack together. All units must be able to reach the target
## before any state is changed; this avoids partial stack moves.
func move_stack(ids: Array, to_hx: String, dists: Dictionary = {}) -> bool:
	if ids.is_empty():
		return false
	var origin := str(unit_state.get(str(ids[0]), {}).get("hex", ""))
	if origin == "":
		return false
	var side := unit_side(str(ids[0]))
	# 每个单位只跑一次 Dijkstra：校验与计费共用同一份 dist。
	var by_unit := {}
	for uid in ids:
		if not is_alive(uid) or unit_side(uid) != side:
			return false
		if str(unit_state[uid].get("hex", "")) != origin:
			return false
		var d: Dictionary = dists.get(str(uid), {})
		if d.is_empty():
			d = reachable(str(uid))
		by_unit[str(uid)] = d
		if not d.has(to_hx):
			return false
	var limit := _stack_limit_at(to_hx, side)
	var existing := 0
	for uid in hex_units_side(to_hx, side):
		if not ids.has(uid):
			existing += 1
	if limit > 0 and existing + ids.size() > limit:
		return false
	push_undo("移动 %s 等 %d 个单位" % [unit_name(str(ids[0])), ids.size()])
	var costs := {}
	for uid in ids:
		costs[uid] = float((by_unit[str(uid)] as Dictionary)[to_hx])
	var crossed_ferry := edge_kind(origin, to_hx).to_lower().contains("ferry")
	for uid in ids:
		var st = unit_state[uid]
		st["hex"] = to_hx
		if crossed_ferry:
			st["mp_spent"] = effective_ma(uid)  # INS 1.14: no move after a Ferry
		else:
			st["mp_spent"] = float(st.get("mp_spent", 0.0)) + float(costs[uid])
		st["moved"] = true
	set_control(to_hx, side)
	invalidate_zoc()
	_log("%s 等 %d 个单位移动到 %s" % [unit_name(str(ids[0])), ids.size(), to_hx])
	_bridge_check_pontoon(str(ids[0]), to_hx)
	_bridge_note_enter(str(ids[0]), to_hx)
	return true


# ---------------------------------------------------------------- combat
func defender_shift(hx: String) -> int:
	if profile == null:
		return 0
	return profile.hex_combat_shift(terrain_names(hx), tec)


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
func combat_outcome_spans(index: int) -> Array:
	var cname := column_name(index)
	var rows: Array = crt.get("rows", [])
	if cname == "" or rows.is_empty():
		return [{"from": 2, "to": 12, "result": "A1"}]
	var parts: Array = []
	var run_start := 2
	var prev := str((rows[0] as Dictionary).get(cname, "-"))
	for i in range(1, rows.size()):
		var roll := i + 2
		var res := str((rows[i] as Dictionary).get(cname, "-"))
		if res != prev:
			parts.append({"from": run_start, "to": roll - 1, "result": prev})
			run_start = roll
			prev = res
	parts.append({"from": run_start, "to": rows.size() + 1, "result": prev})
	return parts


func combat_outcomes(index: int) -> String:
	return " · ".join(combat_outcome_runs(index))


func _result_span(from_roll: int, to_roll: int, res: String) -> String:
	if from_roll == to_roll:
		return "%d %s" % [from_roll, res]
	return "%d-%d %s" % [from_roll, to_roll, res]


func attack_column(attack: float, defense: float) -> Dictionary:
	# Returns index 0..6 for 1:3,1:2,1:1,2:1,3:1,4:1,5:1+.
	if attack <= 0.0:
		return {"index": -1, "auto": true, "odds": "自动 A1"}
	if defense <= 0.0:
		return {"index": 6, "auto": false, "odds": "5:1+"}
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
		elif n >= 5: idx = 6
		return {"index": idx, "auto": false, "odds": ("%d:1" % n if n <= 4 else "5:1+")}
	else:
		var idx2 := 2
		if n == 2: idx2 = 1
		elif n >= 3: idx2 = 0
		return {"index": idx2, "auto": false, "odds": ("1:%d" % n if n <= 3 else "1:3")}


## SCS 7.2d: a hex defends once per combat phase; units that retreated into a
## hex after the phase began do not defend in a later combat against it.
func hex_defended(hx: String) -> bool:
	if defended_hexes.has(hx):
		return true
	for uid in hex_units(hx):
		if bool(unit_state[uid].get("defended", false)):
			return true
	return false


func attackers_for(hx: String, side: String) -> Array:
	var out: Array = []
	var has_printed := false
	if hex_defended(hx):
		return out
	for nb in HexGridScript.neighbors(hx):
		for uid in hex_units_side(nb, side):
			if bool(unit_state[uid].get("attacked", false)):
				continue
			if is_artillery(uid):
				continue
			# 2.3：装甲营解放前不能参战。
			if profile != null and not profile.unit_may_attack(self, uid):
				continue
			var pa := printed_attack(uid)
			if pa > 0:
				has_printed = true
			out.append(uid)
	if not has_printed:
		return []
	return out


func can_attack_from(uid: String, target_hx: String) -> bool:
	if is_artillery(uid):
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
	if terrain_mp_for(uid, target_hx) >= INF:
		return false
	var kind := edge_kind(from, target_hx)
	if profile != null:
		return profile.can_attack_across_edge(kind, weather)
	return true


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


func overrun_stack_key(uid: String) -> String:
	var ids: Array = []
	for x in hex_units_side(str(unit_state[uid]["hex"]), unit_side(uid)):
		ids.append(x)
	ids.sort()
	return "|".join(ids)


func overrun_allowed_hx(hx: String) -> bool:
	for name in terrain_names(hx):
		if profile.overrun_state(str(name), tec) == 0:
			return false
	# "ot" means consult the other terrain; when the map database only carries the
	# road/track label, the underlying terrain is Open by default.
	return true


func overrun_entry_cost(uid: String, target_hx: String) -> float:
	if profile.overrun_ignores_target_terrain_cost():
		return profile.overrun_cost_mp()
	var from := str(unit_state[uid]["hex"])
	var terrain_cost := terrain_mp_for(uid, target_hx)
	if terrain_cost >= INF:
		return INF
	var edge := edge_cost(from, target_hx, unit_def(uid), uid)
	if edge >= INF:
		return INF
	return terrain_cost + edge


func overrun_total_cost(uid: String, target_hx: String) -> float:
	if profile.overrun_ignores_target_terrain_cost():
		return profile.overrun_cost_mp()
	return overrun_entry_cost(uid, target_hx) + profile.overrun_cost_mp()


func overrun_targets_for(uid: String) -> Array:
	var out: Array = []
	if not is_alive(uid) or unit_side(uid) != active_side:
		return out
	# 2.3：装甲营解放前不能突袭。
	if profile != null and not profile.unit_may_attack(self, uid):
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
	if bool(st.get("start_in_ezoc", false)) and (series == null or series.overrun_prohibited_from_zoc()):
		return out
	if overrun_stacks.has(overrun_stack_key(uid)):
		return out
	if stack_count(str(st["hex"]), unit_side(uid)) > _stack_limit_at(str(st["hex"]), unit_side(uid)):
		return out
	for x in hex_units_side(str(st["hex"]), unit_side(uid)):
		if effective_ma(x) - float(unit_state[x].get("mp_spent", 0.0)) < profile.overrun_cost_mp():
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
		if not profile.overrun_ignores_target_terrain_cost() \
				and terrain_mp_for(uid, nb) > profile.overrun_max_target_terrain_mp():
			continue  # SCS 6.0c: only the target-hex terrain cost counts, not EZOC/roads
		var total := overrun_total_cost(uid, nb)
		var stack_ok := true
		for x in hex_units_side(str(st["hex"]), unit_side(uid)):
			if effective_ma(x) - float(unit_state[x].get("mp_spent", 0.0)) < total:
				stack_ok = false
				break
		if not stack_ok:
			continue
		if overrun_targets.has(nb):
			continue
		out.append(nb)
	return out


func attack_strength(uid: String, target_hx: String) -> float:
	var v := effective_attack(uid)
	if v <= 0.0:
		return 0.0
	var kind := edge_kind(str(unit_state[uid]["hex"]), target_hx)
	if profile != null:
		v *= profile.attack_across_edge_multiplier(kind, weather)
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
	return v


func preview_combat(target_hx: String, attacker_ids: Array) -> Dictionary:
	## Non-mutating preflight for UI: same attack/defense/odds inputs as
	## resolve_combat, without consuming attacks or rolling dice.
	if attacker_ids.is_empty() or not hexes.has(target_hx):
		return {}
	var atk := 0.0
	for uid in attacker_ids:
		if not unit_state.has(uid):
			continue
		atk += attack_strength(uid, target_hx)
	var def := defense_strength(target_hx)
	var col := attack_column(atk, def)
	return {
		"attack": atk,
		"defense": def,
		"odds": str(col["odds"]),
		"column": int(col["index"]),
		"shift": defender_shift(target_hx),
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
	# SCS 7.2d: one attack per hex per combat phase.
	if hex_defended(target_hx):
		return {"ok": false, "reason": "该格本阶段已被攻击过"}
	if attacker_ids.is_empty():
		return {"ok": false, "reason": "没有攻击单位"}
	# 2.1c / 7.2a：只能打自己 ZOC 内（常规移动可进入）的格，跨禁入格边不能参战。
	for uid in attacker_ids:
		if not can_attack_from(str(uid), target_hx):
			return {"ok": false, "reason": "该单位不能攻击此格"}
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
	var atk := 0.0
	for uid in attacker_ids:
		atk += attack_strength(uid, target_hx)
	var def := defense_strength(target_hx)
	var col := attack_column(atk, def)
	var shift := defender_shift(target_hx)
	var index := int(col["index"])
	var auto := bool(col["auto"])
	if not auto:
		index = clampi(index + shift, -1, 6)
		if index < 0:
			auto = true
	var result := "A1"
	var roll := 0
	var alternate := alternate_result(target_hx)
	if auto:
		result = "A1"
	else:
		roll = roll_2d6()
		var row = crt["rows"][roll - 2]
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
		("自动" if auto else str(roll)), result])
	return detail


## 按玩家决定执行战果。plan 可含：
##   def_/atk_loss_units：承担每一步损失的己方单位（缺省按 8.0a/b 自动挑）
##   def_/atk_steps：实际撤退格数（玩家可用 9.2 把部分格改判成损失）
##   def_/atk_dests：{uid: 落点}，缺省自动选点
##   advance_units：进入守方空出格的部队
func apply_combat(d: Dictionary, plan: Dictionary = {}) -> void:
	if not bool(d.get("ok", false)):
		return
	var target_hx := str(d.get("target", ""))
	var attacker_ids: Array = (d.get("attacker_ids", []) as Array).duplicate()
	var defenders: Array = (d.get("defender_ids", []) as Array).duplicate()
	# 7.1：永远由防御方先结算其战果，攻方后结算。
	_apply_side_result(d, defenders, "defense", "def", plan)
	_apply_side_result(d, attacker_ids, "attack", "atk", plan)
	if bool(plan.get("skip_advance", false)):
		return
	if not bool(d.get("overrun", false)) and int(d.get("atk_steps_used", 0)) == 0 \
			and hex_units(target_hx).is_empty():
		var adv: Array = plan.get("advance_units", attacker_ids)
		# 10.0：推进格数按原始撤退战果，改判损失不影响推进距离。
		advance_after_combat(target_hx, adv, int(d.get("def_retreat", 0)))


func _apply_side_result(d: Dictionary, ids: Array, kind: String, prefix: String,
		plan: Dictionary) -> void:
	var loss := int(d.get("%s_loss" % prefix, 0))
	var retreat := int(d.get("%s_retreat" % prefix, 0))
	var steps := int(plan.get("%s_steps" % prefix, retreat)) if plan.has("%s_steps" % prefix) else retreat
	steps = clampi(steps, 0, retreat)
	var extra := retreat - steps  # 9.2：少退一格改吃一点损失
	var chosen: Array = plan.get("%s_loss_units" % prefix, [])
	_loss_on(ids, loss + extra, kind, chosen)
	var dests: Dictionary = plan.get("%s_dests" % prefix, {})
	if steps > 0:
		# 8.0c：玩家在战果窗里指定的承担者同样优先承担撤退折损（退不动/进 EZOC）。
		var pref: Array = plan.get("%s_retreat_loss_units" % prefix, chosen)
		_retreat_group_to(ids, str(d.get("target", "")), steps, kind, dests, pref)
	d["%s_steps_used" % prefix] = steps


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


## 8.0a/b/c：第一点军力损失固定落在该方最强单位（攻击方看印刷攻击力、防守方看
## 印刷防御力）；其余按拥有者在战果窗里指定的顺序派，再按强度降序补齐。每一轮
## 每人各吃一点之后才轮到第二点（8.0b），已完成减损的单位排在最后一轮再动。
func _loss_on(ids: Array, count: int, kind: String, chosen: Array) -> void:
	if count <= 0:
		return
	var alive: Array = []
	for uid in ids:
		if is_alive(uid):
			alive.append(uid)
	if alive.is_empty():
		return
	var order: Array = []
	var strongest := ""
	for uid in alive:
		if strongest == "" or _loss_rank(uid, kind) > _loss_rank(strongest, kind):
			strongest = uid
	order.append(strongest)
	for uid in chosen:
		if alive.has(uid) and not order.has(uid):
			order.append(uid)
	var rest: Array = []
	for uid in alive:
		if not order.has(uid):
			rest.append(uid)
	rest.sort_custom(func(a, b): return _loss_rank(a, kind) > _loss_rank(b, kind))
	order.append_array(rest)
	var remaining := count
	var fresh: Array = []
	for uid in order:
		if is_alive(uid) and not bool(unit_state[uid].get("step_loss", false)):
			fresh.append(uid)
	var rounds := 0
	while remaining > 0 and rounds < 64:
		rounds += 1
		# 8.0b：本轮先给「还没掉过步」的单位各一点；都掉过了才轮到第二点。
		var list: Array = order if rounds > 1 or fresh.is_empty() else fresh
		var applied := false
		for uid in list:
			if remaining <= 0:
				break
			if not is_alive(uid):
				continue
			_step_loss_unit(uid)
			remaining -= 1
			applied = true
		if not applied:
			break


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
	unit_state[uid]["eliminated"] = true
	unit_state[uid]["hex"] = ""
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


func log_event(s: String) -> void:
	_log(s)


func is_entry_hex(hx: String) -> bool:
	return entry_hex_set.has(hx)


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


func _find_entry_hex(side: String, uid: String, areas: Array = []) -> String:
	var pool: Array = []
	for letter in entry_areas:
		if not areas.is_empty() and not areas.has(str(letter)):
			continue
		var area: Dictionary = entry_areas.get(letter, {})
		if str(area.get("side", "")) != side:
			continue
		for hx in area.get("hexes", []):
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


func retreat_group(ids: Array, from_hx: String, steps: int, kind: String = "defense",
		dests: Dictionary = {}, preferred_loss_units: Array = []) -> void:
	_retreat_group_to(ids, from_hx, steps, kind, dests, preferred_loss_units)


## 9.0e/9.1a：撤退路径由拥有者选；dests 是 {uid: 落点}，缺省自动选点。
## preferred_loss_units 是 8.0c 允许的「拥有者指定承担者」：先按这个顺序各吃一步，
## 不够再按 8.0a/8.0b 自动补（最强先损、全员各一步后才第二步）。
func _retreat_group_to(ids: Array, from_hx: String, steps: int, kind: String,
		dests: Dictionary, preferred_loss_units: Array = []) -> void:
	var hits := {"ezoc": {}, "blocked": {}, "blocked_at": {}}
	for uid in ids:
		if is_alive(uid):
			_retreat_one(uid, from_hx, steps, hits, str(dests.get(uid, "")))
	# SCS 9.0b/9.0d: one step per uncompleted retreat hex or EZOC hex for the
	# whole stack, not one step per unit per hex. SCS 8.0a: the first loss falls
	# on that side's strongest unit - printed attack for attackers, defense for
	# defenders - so the caller passes the side it is retreating.
	var per_zoc := series.retreat_loss_per_zoc_hex() if series != null else 1
	var blocked := 0
	for hx in hits.get("blocked_at", {}):
		blocked += int(hits["blocked_at"][hx])
	var losses := int(hits["ezoc"].size()) * per_zoc + blocked
	if losses > 0:
		if preferred_loss_units.is_empty():
			apply_loss(ids, losses, kind)
		else:
			_loss_on(ids, losses, kind, preferred_loss_units)
		_log("%s 撤退折损 %d 点（进 EZOC %d 格、退不动 %d 格）" % [
			side_name(unit_side(ids[0])), losses,
			int(hits["ezoc"].size()), blocked])
	# 4.0a: a hex that becomes overstacked by retreating units is not destroyed on
	# the spot - the work decides (Rostov DG now, INS 1.5 DG after retreat).
	var side := unit_side(ids[0]) if not ids.is_empty() else ""
	if side != "":
		apply_overstack(side, "retreat")


## 某单位下一步可撤入的格（9.0b：移动可进入；9.1b：离原始格更远）。
func retreat_next_hexes(uid: String, from_hx: String) -> Array:
	var out: Array = []
	if not is_alive(uid):
		return out
	var cur := str(unit_state[uid]["hex"])
	for nb in HexGridScript.neighbors(cur):
		if not hexes.has(nb):
			continue
		if not enemy_units_at(nb, unit_side(uid)).is_empty():
			continue
		if stack_count(nb, unit_side(uid)) >= _stack_limit_at(nb, unit_side(uid)):
			continue
		if terrain_mp_for(uid, nb) >= INF:
			continue
		if edge_cost(cur, nb) >= INF:
			continue
		# 1.14：渡口不能用来执行战果表上的撤退。
		if _is_ferry_crossing(cur, nb):
			continue
		if HexGridScript.distance(nb, from_hx) <= HexGridScript.distance(cur, from_hx):
			continue
		out.append(nb)
	return out


func retreat_unit(uid: String, from_hx: String, steps: int) -> void:
	_retreat_one(uid, from_hx, steps, null)


## 整叠走满 steps 格后的合法落点（9.1b 每步都必须离原始格更远）。
func retreat_destinations(ids: Array, from_hx: String, steps: int) -> Array:
	if ids.is_empty() or steps <= 0:
		return []
	var side := unit_side(ids[0])
	var frontier := {}
	for uid in ids:
		if is_alive(uid):
			frontier[str(unit_state[uid]["hex"])] = true
	for i in steps:
		var nxt := {}
		for hx in frontier:
			for nb in HexGridScript.neighbors(hx):
				if not hexes.has(nb):
					continue
				if not enemy_units_at(nb, side).is_empty():
					continue
				if stack_count(nb, side) >= _stack_limit_at(nb, side):
					continue
				if terrain_mp_for(ids[0], nb) >= INF:
					continue
				if edge_cost(hx, nb) >= INF:
					continue
				if HexGridScript.distance(nb, from_hx) <= HexGridScript.distance(hx, from_hx):
					continue
				nxt[nb] = true
		frontier = nxt
	var out: Array = frontier.keys()
	return out


## TEC "P = Prohibited": the only further-out neighbours are behind a hexside
## the unit may not cross, so the retreat is forced through it and the unit dies.
func _forced_through_prohibited(cur: String, origin: String, uid: String) -> bool:
	var base := HexGridScript.distance(cur, origin)
	for nb in HexGridScript.neighbors(cur):
		if not hexes.has(nb):
			continue
		if HexGridScript.distance(nb, origin) <= base:
			continue
		if not enemy_units_at(nb, unit_side(uid)).is_empty():
			continue
		if terrain_mp_for(uid, nb) >= INF:
			continue
		if edge_cost(cur, nb) >= INF:
			return true
	return false


## 9.1c：撤退时到最近补给源的距离（没有补给源时返回 0，不影响评分）。
func _supply_dist(side: String, hx: String) -> int:
	var best := 999
	for src in supply_sources(side):
		best = mini(best, HexGridScript.distance(str(src), hx))
	return 0 if best == 999 else best


func _retreat_one(uid: String, from_hx: String, steps: int, hits = null, dest: String = "") -> void:
	# 1.6b：MA 为 Na 的单位不能移动，被迫撤退时直接消灭。
	var d := unit_def(uid)
	if bool(d.get("movement_na", false)) or str(d.get("movement", "")).to_lower() == "na":
		eliminate_unit(uid)
		return
	var cur := str(unit_state[uid]["hex"])
	var combat_origin := from_hx
	for i in steps:
		var best := ""
		var best_score := -INF
		for nb in HexGridScript.neighbors(cur):
			if not hexes.has(nb):
				continue
			if not enemy_units_at(nb, unit_side(uid)).is_empty():
				continue
			if stack_count(nb, unit_side(uid)) >= _stack_limit_at(nb, unit_side(uid)):
				continue
			if terrain_mp_for(uid, nb) >= INF:
				continue
			if edge_cost(cur, nb) >= INF:
				continue
			# 1.13：Enclosed 格不能进（DUKW 也不能停），撤退绕开。
			if is_enclosed_hex(nb):
				continue
			# 1.14：撤退不能借渡口过河。
			if _is_ferry_crossing(cur, nb):
				continue
			if HexGridScript.distance(nb, combat_origin) <= HexGridScript.distance(cur, combat_origin):
				continue
			var score := float(HexGridScript.distance(nb, combat_origin)) * 10.0
			# 9.1c：如有可能必须靠近一个补给源；9.1d 允许为避 EZOC 违背它。
			var src_gain := _supply_dist(unit_side(uid), cur) - _supply_dist(unit_side(uid), nb)
			score += src_gain * 8.0
			if is_enemy_zoc(nb, unit_side(uid)):
				score -= 50.0
			if dest != "":
				# 玩家选了落点：每一步都朝落点靠，仍保持离原始格更远。
				score -= float(HexGridScript.distance(nb, dest)) * 20.0
			if score > best_score:
				best_score = score
				best = nb
		if best == "":
			# TEC "P": a unit forced to retreat through a prohibited hexside is
			# destroyed, not merely unable to retreat.
			if _forced_through_prohibited(cur, combat_origin, uid):
				eliminate_unit(uid)
				return
			if hits == null:
				# 9.0b: one step per uncompleted retreat hex, not one per stop.
				apply_loss([uid], steps - i, "defense")
				return
			# 9.0b: 一个堆叠每有一个不能完成的撤退格数只损 1 点。同一堆叠的
			# 单位会被挡在同一个格上，按「格 → 未完成格数」取最大值，不能逐单位相加。
			if not hits.has("blocked_at"):
				hits["blocked_at"] = {}
			var blocked_at: Dictionary = hits["blocked_at"]
			var lack := steps - i
			blocked_at[cur] = maxi(int(blocked_at.get(cur, 0)), lack)
			hits["blocked"][cur] = true
			return
		cur = best
		unit_state[uid]["hex"] = cur
		# 7.2d: a unit that retreats into a hex during the combat phase does not
		# defend in a later combat against that hex this phase.
		if phase == Phase.COMBAT:
			unit_state[uid]["defend_exempt"] = true
		set_control(cur, unit_side(uid))
		invalidate_zoc()
		if is_enemy_zoc(cur, unit_side(uid)):
			if hits == null:
				apply_loss([uid], 1, "defense")
				if not is_alive(uid):
					return
			else:
				hits["ezoc"][cur] = true
	_log("%s 撤退到 %s" % [unit_name(uid), cur])
	# 2.2：被迫退到 XXX Corps 边界之外不受罚，但要记下来（须下一移动阶段回界内）。
	if profile != null:
		profile.on_unit_retreated(self, uid)


func advance_after_combat(target_hx: String, attacker_ids: Array, retreat_steps: int = 1, overrun: bool = false, advance_paths: Dictionary = {}) -> void:
	if not hex_units(target_hx).is_empty():
		return
	var candidates: Array = []
	for uid in attacker_ids:
		if not is_alive(uid):
			continue
		# 炮兵攻击力为 0，不参与战斗，也不随推进（INS 专规：artillery cannot
		# tag along in attacks or advance after combat）。
		if is_artillery(uid):
			continue
		if HexGridScript.distance(str(unit_state[uid]["hex"]), target_hx) == 1:
			# 2.3：解放后的装甲营进击也不得离开本师空降单位 10 格。
			if profile != null and profile.move_block_reason(self, uid, target_hx) != "":
				continue
			candidates.append(uid)
	if candidates.is_empty():
		return
	if overrun:
		# 10.0d 突袭：全部进攻单位都要进，排序只为堆叠装不下时优先可进击者。
		candidates.sort_custom(func(a, b):
			if retreat_steps > 1:
				var ae := bool(unit_def(a).get("exploit", false))
				var be := bool(unit_def(b).get("exploit", false))
				if ae != be:
					return ae
			return effective_attack(a) > effective_attack(b))
	var moved: Array = []
	# 10.0：任何参战单位都可以进，能进几支由目标格的堆叠上限决定，
	# 不替玩家限制成一支。
	for uid in candidates:
		if stack_count(target_hx, unit_side(uid)) >= _stack_limit_at(target_hx, unit_side(uid)):
			break
		unit_state[uid]["hex"] = target_hx
		set_control(target_hx, unit_side(uid))
		moved.append(uid)
	if overrun:
		# SCS 10.0d: all overrunning units must enter an emptied target hex.
		for uid in candidates:
			if is_alive(uid) and str(unit_state[uid]["hex"]) != target_hx:
				if stack_count(target_hx, unit_side(uid)) < _stack_limit_at(target_hx, unit_side(uid)):
					unit_state[uid]["hex"] = target_hx
					set_control(target_hx, unit_side(uid))
	if moved.is_empty():
		return
	invalidate_zoc()
	_log("%s 战后推进进入 %s" % [unit_name(moved[0]), target_hx])
	_bridge_note_enter(str(moved[0]), target_hx)
	# SCS 10.0: only exploiting units may advance more than one hex, and only up
	# to the number of hexes in the defender's retreat result.
	if retreat_steps <= 1:
		return
	for uid in moved:
		if not is_alive(uid) or not bool(unit_def(uid).get("exploit", false)):
			continue
		var cur := target_hx
		var want: Array = advance_paths.get(uid, [])
		for i in range(1, retreat_steps):
			var nxt := ""
			var best := -INF
			# 10.0：多格推进由攻击方玩家决定落点，玩家点的那条路径合法就照走。
			if i - 1 < want.size():
				var pick := str(want[i - 1])
				if _advance_ok(uid, cur, pick):
					nxt = pick
			if nxt == "":
				for nb in HexGridScript.neighbors(cur):
					if not hexes.has(nb):
						continue
					if not enemy_units_at(nb, unit_side(uid)).is_empty():
						continue
					if stack_count(nb, unit_side(uid)) >= _stack_limit_at(nb, unit_side(uid)):
						continue
					if terrain_mp_for(uid, nb) >= INF or edge_cost(cur, nb) >= INF:
						continue
					var score := float(HexGridScript.distance(nb, target_hx))
					if score > best:
						best = score
						nxt = nb
			if nxt == "" or nxt == cur:
				break
			unit_state[uid]["hex"] = nxt
			set_control(nxt, unit_side(uid))
			invalidate_zoc()
			cur = nxt


## 10.0：玩家指定的推进落点是否合法（相邻、可进、不超堆叠、无敌军）。
func _advance_ok(uid: String, cur: String, to_hx: String) -> bool:
	if not hexes.has(to_hx):
		return false
	if HexGridScript.distance(cur, to_hx) != 1:
		return false
	if not enemy_units_at(to_hx, unit_side(uid)).is_empty():
		return false
	if stack_count(to_hx, unit_side(uid)) >= _stack_limit_at(to_hx, unit_side(uid)):
		return false
	if terrain_mp_for(uid, to_hx) >= INF or edge_cost(cur, to_hx) >= INF:
		return false
	return true


func resolve_overrun(uid: String, target_hx: String) -> Dictionary:
	if profile != null and not profile.unit_may_attack(self, uid):
		return {"ok": false, "reason": "该单位尚未解放，不能突袭"}
	var bnd := profile.attack_block_reason(self, uid, target_hx) if profile != null else ""
	if bnd != "":
		return {"ok": false, "reason": bnd}
	if not overrun_targets_for(uid).has(target_hx):
		return {"ok": false, "reason": "该目标不能突袭"}
	var st = unit_state[uid]
	var stack_key := overrun_stack_key(uid)
	var stack := hex_units(str(st["hex"]))
	var attackers: Array = []
	for x in stack:
		if unit_side(x) == unit_side(uid):
			attackers.append(x)
	var entry := overrun_entry_cost(uid, target_hx)
	if entry >= INF:
		return {"ok": false, "reason": "目标格禁入"}
	var detail := resolve_combat(target_hx, attackers, true)
	# SCS 6.0/6.2a: pay the target-hex terrain cost plus 2 MP; overrun ends the
	# stack's regular movement regardless of the result.
	for x in attackers:
		if is_alive(x):
			unit_state[x]["mp_spent"] = effective_ma(x)
			unit_state[x]["moved"] = true
	overrun_targets[target_hx] = true
	overrun_stacks[stack_key] = true
	if bool(detail.get("ok", false)) and hex_units(target_hx).is_empty():
		advance_after_combat(target_hx, attackers, 1, true)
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
		if not is_alive(uid) or unit_side(uid) != side or not is_artillery(uid):
			continue
		if effective_barrage(uid) <= 0:
			continue
		if barrage_targets(uid).has(target_hx):
			out.append(uid)
	out.sort_custom(func(a, b): return effective_barrage(a) > effective_barrage(b))
	return out


func declare_barrage(target_hx: String, uids: Array) -> Dictionary:
	if barrage == null:
		return {"ok": false, "reason": "无炮击系统"}
	return barrage.declare_barrage(self, target_hx, uids)


## 1.6e：这一格在本阶段已经结算过炮击，不再接受新的炮击流程。
func barrage_spent(target_hx: String) -> bool:
	return barrage != null and int(barrage.counts.get(target_hx, 0)) > 0


## 1.6e：这一格在本阶段已经交齐、可以结算的炮兵名单。
func barrage_declared(target_hx: String) -> Array:
	if barrage == null:
		return []
	return (barrage.declarations.get(target_hx, []) as Array).duplicate()


func resolve_barrage(uid: String, target_hx: String) -> Dictionary:
	if barrage == null:
		return {"ok": false, "reason": "无炮击系统"}
	return barrage.resolve_barrage(self, uid, target_hx)


## 1.10a：多单位同格时减损单位由玩家点选；这一步把点选结果落成减损/消灭。
func finish_step_loss(pending: Dictionary, uid: String) -> String:
	if barrage == null:
		return ""
	return barrage.finish_step_loss(self, pending, uid)


func air_targets(side: String) -> Array:
	return barrage.air_targets(self, side) if barrage != null else []


func resolve_air_strike(side: String, target_hx: String) -> Dictionary:
	if barrage == null:
		return {"ok": false, "reason": "无空袭系统"}
	return barrage.resolve_air_strike(self, side, target_hx)


func air_remaining(side: String) -> int:
	return barrage.air_remaining(self, side) if barrage != null else 0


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
	return offmap.fire(self, uid, target_hx)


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


func ammo_can_fire(uid: String) -> bool:
	if not unit_defs.has(uid):
		return false
	var d: Dictionary = unit_def(uid)
	if d.get("ammo_required", false) != true:
		return true
	var pool := str(d.get("ammo_pool", ""))
	return pool == "" or ammo_points(pool) != 0


func consume_ammo(uid: String) -> bool:
	if not ammo_can_fire(uid):
		return false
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
	match division:
		"1st British Airborne Division": return "1 空降师"
		"82nd US Airborne Division": return "82 空降师"
		"101st US Airborne Division": return "101 空降师"
		"1st Polish Airborne Brigade": return "波兰旅"
	if division == "":
		return "该编成"
	return division


## Top-bar readout: German one pool; Allied three division pools (XXX is ∞).
func ammo_text(side: String) -> String:
	if side == "german" and ammo.has("AMMO-GER"):
		var g := ammo_points("AMMO-GER")
		return "∞" if g < 0 else str(g)
	if side == "allied":
		var parts: Array = []
		for pool in ["AMMO-ALLIED", "AMMO-1ABN", "AMMO-82", "AMMO-101", "AMMO-XXX-UNLIM"]:
			if not ammo.has(pool):
				continue
			var n := ammo_points(pool)
			parts.append("∞" if n < 0 else str(n))
		return "/".join(parts) if not parts.is_empty() else "–"
	return ""


func resolve_air_drop(uid: String, dz_hex: String, dir_roll: int, dist_roll: int,
		loss_roll: int, is_glider: bool = false, adjust_dir: String = "",
		adjust_hex: String = "") -> Dictionary:
	if profile == null:
		return {"ok": false, "reason": "无空降规则"}
	var result: Dictionary = profile.resolve_air_drop(self, uid, dz_hex, dir_roll,
		dist_roll, loss_roll, is_glider, adjust_dir, adjust_hex)
	if bool(result.get("ok", false)):
		var landing := str(result.get("landing", ""))
		if landing != "" and not bool(result.get("destroyed", false)) and is_alive(uid):
			# 1.13：落进 Enclosed 格的空投单位一律消灭。
			if is_enclosed_hex(landing):
				eliminate_unit(uid)
				result["destroyed"] = true
				result["reason"] = "落在 Enclosed 格，单位消灭"
				return result
			# 1.12b(d)：本回合空投的单位道路行军最多 12 格。
			unit_state[uid]["air_dropped_turn"] = turn
			# 2.1e：落在 Polder 的单位当回合不能移动，也不能道路行军。
			if profile != null and profile.landing_no_move({"terrains": terrain_names(landing)}, turn):
				unit_state[uid]["no_move_turn"] = turn
				result["landed_no_move"] = true
			unit_air_dropped.emit(uid, landing)
	return result


# ---------------------------------------------------------------- supply / cleanup
func supply_sources(side: String) -> Array:
	return profile.supply_sources(hexes, side)


## Hexes the side can trace supply to (sources included). Shared by the supply
## phase and the board's supply overlay, so both use one tracing rule.
func supply_map(side: String) -> Dictionary:
	if profile != null:
		var custom: Dictionary = profile.supply_map_for(self, side)
		if not custom.is_empty():
			return custom
	var sources := supply_sources(side)
	var enemy := other_side(side)
	var ezoc := zoc_hexes(enemy)
	var zoc_blocks := series == null or series.zoc_blocks_supply()
	var reachable := {}
	var queue: Array = []
	for s in sources:
		if hexes.has(s) and enemy_units_at(s, side).is_empty():
			reachable[s] = true
			queue.append(s)
	while not queue.is_empty():
		var cur: String = queue.pop_front()
		for nb in HexGridScript.neighbors(cur):
			if reachable.has(nb) or not hexes.has(nb):
				continue
			if not enemy_units_at(nb, side).is_empty():
				continue
			if zoc_blocks and ezoc.has(nb) and hex_units_side(nb, side).is_empty():
				continue
			if terrain_mp(nb) >= INF:
				continue
			if edge_cost(cur, nb) >= INF:
				continue
			reachable[nb] = true
			queue.append(nb)
	return reachable


func compute_supply(side: String) -> void:
	if profile != null and not profile.supply_rules_ready(side):
		for uid in unit_state:
			if is_alive(uid) and unit_side(uid) == side:
				unit_state[uid]["oos"] = false
		invalidate_zoc()
		_log("%s 补给：入场区/DZ 尚未标定，跳过断补判定" % side_name(side))
		return
	var reachable := supply_map(side)
	var oos := 0
	for uid in unit_state:
		if not is_alive(uid) or unit_side(uid) != side:
			continue
		var ok := reachable.has(str(unit_state[uid]["hex"]))
		if profile != null and profile.has_unit_supply_override():
			ok = profile.unit_in_supply(self, uid)
		unit_state[uid]["oos"] = not ok
		if not ok:
			oos += 1
	invalidate_zoc()
	_log("%s 补给检查：%d 个单位断补" % [side_name(side), oos])


func clear_dg(side: String) -> void:
	for uid in unit_state:
		if not is_alive(uid) or unit_side(uid) != side:
			continue
		unit_state[uid]["dg"] = false
	invalidate_zoc()


func cleanup(side: String) -> void:
	var dg := 0
	for uid in unit_state:
		if is_alive(uid) and unit_side(uid) == side and bool(unit_state[uid].get("dg", false)):
			dg += 1
	if profile != null:
		profile.on_cleanup(self, side)
	# Overstack is resolved at phase end (SCS 4.0a); cleanup only handles DG here.
	if dg > 0:
		notice = "%s 清理：解除 %d 枚 DG" % [side_name(side), dg]
	_log("%s 清理：DG 与超堆叠按本作规则处理" % side_name(side))


func apply_overstack_at(hx: String) -> void:
	for side in profile.side_ids():
		var ids := hex_units_side(hx, str(side))
		_apply_overstack_ids(str(side), ids, "combat")


func apply_overstack(side: String, context: String, chosen: Array = []) -> void:
	# Only occupied hexes can overstack. Scanning all 11k INS hexes once per
	# side per phase made a full game take minutes instead of seconds.
	var by_hex := {}
	for uid in unit_state:
		if not is_alive(uid) or unit_side(uid) != side:
			continue
		var hx := str(unit_state[uid]["hex"])
		if not by_hex.has(hx):
			by_hex[hx] = []
		by_hex[hx].append(uid)
	for hx in by_hex:
		_apply_overstack_ids(side, by_hex[hx], context, chosen)


## 4.0a：超出堆叠上限要消灭哪几个由拥有者玩家自己选；chosen 是他点的单位，
## 不够再从堆叠底部补（按 4.0c 的堆叠顺序，最上面的攻击力最高、留到最后）。
func _apply_overstack_ids(side: String, ids: Array, context: String,
		chosen: Array = []) -> void:
	if ids.is_empty():
		return
	var hx := str(unit_state[ids[0]]["hex"])
	var limit := _stack_limit_at(hx, side)
	if ids.size() <= limit:
		return
	var effect := profile.overstack_effect(context)
	if effect == "dg":
		for uid in ids:
			unit_state[uid]["dg"] = true
		invalidate_zoc()
		_log("%s 在 %s 超堆叠（%d），整堆 DG" % [side_name(side), hx, ids.size()])
		return
	if effect == "destroy":
		var excess := ids.size() - limit
		var doomed: Array = []
		for uid in chosen:
			if doomed.size() >= excess:
				break
			if ids.has(str(uid)) and is_alive(str(uid)):
				doomed.append(str(uid))
		for uid in ids:
			if doomed.size() >= excess:
				break
			if not doomed.has(uid):
				doomed.append(uid)
		for uid in doomed:
			eliminate_unit(uid)
		_log("%s 在 %s 超堆叠（%d），消灭 %d 个超额单位" % [
			side_name(side), hx, ids.size(), excess])
		return
	push_error("Unknown overstack effect: " + effect)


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
	var level := ""
	var victory = scenario.get("victory", {})
	var thresholds: Array = victory.get("thresholds", []) if victory is Dictionary else []
	for t in thresholds:
		if not t is Dictionary:
			continue
		if int(r["vp"]) <= int(t.get("max", 999)):
			level = str(t.get("text", ""))
			break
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
			+ int(profile.initiative_german_bonus(weather))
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
## 上限取计数器上限（10 / 5）。走独立的骰流，不动主骰序。
func _roll_air_strikes(side: String) -> void:
	if profile == null or barrage == null:
		return
	if not profile.air_strike_rolls_per_turn():
		return
	var dice := int(profile.air_strike_dice(side))
	if dice <= 0:
		return
	var total := 0
	for i in dice:
		total += air_rng.randi_range(1, 6)
	var cap := int(profile.air_strike_max(side))
	if cap > 0:
		total = mini(total, cap)
	barrage.air_available[side] = total
	barrage.air_used[side] = 0
	_log("1.11：%s 本回合空袭 %d 次（%d 骰，上限 %d）。" % [side_name(side), total, dice, cap])
	state_revision += 1


# ---------------------------------------------------------------- 3.2 桥梁
## 桥目录与每本剧本的在场清单都在 bridges.json 里；剧本只决定“哪几座在场、
## 哪几座已毁”，桥位与桥边一律以地图 hexsides 为准（路与水同边即桥）。
func _prepare_bridges() -> void:
	bridges.clear()
	bridge_queue.clear()
	bridge_catalog.clear()
	bridge_data = {}
	engineer_works.clear()
	pontoon_ready = false
	pontoon_hex = ""
	if profile == null:
		return
	var path := str(profile.data_dir) + "bridges.json"
	if not FileAccess.file_exists(path):
		return
	var bd = _read_json(path)
	if bd == null or not (bd is Dictionary):
		return
	bridge_data = bd
	for e in bd.get("catalog", []):
		if e is Dictionary:
			bridge_catalog[str(e.get("id", ""))] = e
	var pon: Dictionary = bd.get("pontoon", {}) if bd.get("pontoon", {}) is Dictionary else {}
	pontoon_hex = str(pon.get("hex", ""))
	var sc: Dictionary = bd.get("scenarios", {}) if bd.get("scenarios", {}) is Dictionary else {}
	var entry = sc.get(str(scenario.get("scenarioId", "")), {})
	if not (entry is Dictionary):
		entry = {}
	for id in entry.get("prepared", []):
		var b := _bridge_from_catalog(str(id), "prepared")
		if not b.is_empty():
			bridges.append(b)
	for id in entry.get("blown", []):
		var b := _bridge_from_catalog(str(id), "blown")
		if not b.is_empty():
			bridges.append(b)


func _bridge_from_catalog(id: String, status: String) -> Dictionary:
	var e: Dictionary = bridge_catalog.get(id, {})
	if e.is_empty():
		return {}
	var rng_arr: Array = e.get("roll", [4, 6])
	return {
		"id": id,
		"name": str(e.get("name", id)),
		"hex": str(e.get("hex", "")),
		"roll": [int(rng_arr[0]), int(rng_arr[-1])],
		"image": str(e.get("image", "")),
		"fullHex": bool(e.get("fullHex", false)),
		"spans": (e.get("spans", []) as Array).duplicate(true),
		"status": status,
	}


func bridge_by_id(id: String) -> Dictionary:
	for b in bridges:
		if str(b.get("id", "")) == id:
			return b
	return {}


## 印花格上的桥（一座格上只可能有一座）。
func bridge_at_hex(hx: String) -> Dictionary:
	for b in bridges:
		if str(b.get("hex", "")) == hx:
			return b
	return {}


## 桥的两端格：格边桥取每条 span 的两端，全格桥再加上桥格本身。
func bridge_ends(b: Dictionary) -> Array:
	var out: Array = []
	for pair in b.get("spans", []):
		for x in pair:
			if not out.has(str(x)):
				out.append(str(x))
	var hx := str(b.get("hex", ""))
	if hx != "" and not out.has(hx):
		out.append(hx)
	return out


func _bridge_span_matches(b: Dictionary, a: String, c: String) -> bool:
	for pair in b.get("spans", []):
		if (str(pair[0]) == a and str(pair[1]) == c) or (str(pair[0]) == c and str(pair[1]) == a):
			return true
	return false


## 桥毁之后既不能渡也不能穿越桥格；浮桥铺成后照常通行。
func bridge_blocks_move(a: String, c: String) -> bool:
	for b in bridges:
		if str(b.get("status", "")) != "blown":
			continue
		if _bridge_span_matches(b, a, c):
			return true
		if bool(b.get("fullHex", false)) and (str(b["hex"]) == a or str(b["hex"]) == c):
			return true
	return false


## 1.8a / 1.12c / 1.16：还在 Prepared 面（未爆、未成桥）的桥跨的格边。
## 补给的指定路线不能跨它，道路行军也不能穿它。
func prepared_bridge_at_edge(a: String, c: String) -> bool:
	for b in bridges:
		if str(b.get("status", "")) != "prepared":
			continue
		if _bridge_span_matches(b, a, c):
			return true
		if bool(b.get("fullHex", false)) and (str(b["hex"]) == a or str(b["hex"]) == c):
			return true
	return false


# ---------------------------------------------------------------- 1.15 工兵
func _caps_of(uid: String) -> Array:
	var c = unit_def(uid).get("capabilities", [])
	return c if c is Array else []


func is_bridge_engineer(uid: String) -> bool:
	var c := _caps_of(uid)
	return c.has("engineer_emplace") or c.has("pioneer_as_engineer")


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


## 1.15b：工兵造临时渡口；只有本方单位能用。
func create_ferry(uid: String, spans: Array) -> Dictionary:
	if not is_bridge_engineer(uid) or is_bridging_unit(uid):
		return {"ok": false, "reason": "not_engineer"}
	if profile == null or not profile.has_engineer_ferries():
		return {"ok": false, "reason": "no_ferry_rule"}
	if not emplace_ok(uid, spans):
		return {"ok": false, "reason": "not_emplaced"}
	if not _spans_are_sea_lines(spans):
		return {"ok": false, "reason": "not_sea_line"}
	for sp in spans:
		if not engineer_work_for(str(sp[0]), str(sp[1])).is_empty():
			return {"ok": false, "reason": "work_exists"}
	push_undo("工兵渡口")
	var anchor := str(spans[0][0])
	engineer_works.append({
		"kind": "ferry", "side": unit_side(uid), "hex": anchor,
		"spans": spans.duplicate(true), "turn": turn, "uid": uid, "unit": {},
	})
	_log("1.15b：%s 在 %s 造渡口。" % [unit_name(uid), anchor])
	state_revision += 1
	return {"ok": true, "work": engineer_works[-1]}


## 1.15b：撤渡口——工兵落回任一侧岸，本阶段不能再动。
func take_down_ferry(index: int, bank: String) -> bool:
	if index < 0 or index >= engineer_works.size():
		return false
	var w: Dictionary = engineer_works[index]
	if str(w.get("kind", "")) != "ferry":
		return false
	if phase != Phase.MOVEMENT or active_side != str(w.get("side", "")):
		return false
	var ends := _span_ends(w.get("spans", []))
	if not ends.has(bank):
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
	state_revision += 1
	return true


## 1.15c：桥接单位架桥。成功翻桥面，单位寄存为桥标（不占堆叠）。
func build_bridge(uid: String, spans: Array) -> Dictionary:
	if not is_bridging_unit(uid):
		return {"ok": false, "reason": "not_bridging_unit"}
	if profile == null or profile.bridge_build_rolls().is_empty():
		return {"ok": false, "reason": "no_bridge_rule"}
	if not emplace_ok(uid, spans):
		return {"ok": false, "reason": "not_emplaced"}
	if not _spans_are_sea_lines(spans):
		return {"ok": false, "reason": "not_sea_line"}
	for sp in spans:
		if not engineer_work_for(str(sp[0]), str(sp[1])).is_empty():
			return {"ok": false, "reason": "work_exists"}
	if int(unit_state[uid].get("bridge_try_turn", -1)) == turn:
		return {"ok": false, "reason": "already_tried"}
	push_undo("架桥 %s" % unit_name(uid))
	unit_state[uid]["bridge_try_turn"] = turn
	var roll := roll_d6()
	var rolls := profile.bridge_build_rolls()
	var ok := roll >= int(rolls[0]) and roll <= int(rolls[-1])
	if not ok:
		_log("1.15c：%s 架桥掷 %d，失败，下个移动阶段可再试。" % [unit_name(uid), roll])
		state_revision += 1
		return {"ok": true, "built": false, "roll": roll}
	var st: Dictionary = unit_state[uid].duplicate(true)
	unit_state.erase(uid)
	invalidate_zoc()
	engineer_works.append({
		"kind": "bridge", "side": "", "hex": str(spans[0][0]),
		"spans": spans.duplicate(true), "turn": turn, "uid": uid, "unit": st,
	})
	_log("1.15c：%s 架桥掷 %d，成功，桥已建成。" % [unit_name(uid), roll])
	state_revision += 1
	return {"ok": true, "built": true, "roll": roll}


## 1.15c：把桥翻回桥接单位，落在任一岸，之后可正常移动。
func flip_back_bridge(index: int, bank: String) -> bool:
	if index < 0 or index >= engineer_works.size():
		return false
	var w: Dictionary = engineer_works[index]
	if str(w.get("kind", "")) != "bridge":
		return false
	if phase != Phase.MOVEMENT or active_side != "allied":
		return false
	if int(w.get("turn", turn)) >= turn:
		return false
	if not _span_ends(w.get("spans", [])).has(bank):
		return false
	var st: Dictionary = (w.get("unit", {}) as Dictionary).duplicate(true)
	if st.is_empty():
		return false
	var uid := str(w.get("uid", ""))
	if uid == "":
		return false
	push_undo("翻回桥接单位")
	st["hex"] = bank
	st["mp_spent"] = 0.0
	st["moved"] = false
	unit_state[uid] = st
	engineer_works.remove_at(index)
	invalidate_zoc()
	state_revision += 1
	return true


## 该格边是否是渡口（含工兵造的临时渡口）。1.14：撤退不能借渡口过河。
func _is_ferry_crossing(a: String, b: String) -> bool:
	if edge_kind(a, b).to_lower().contains("ferry"):
		return true
	var w := engineer_work_for(a, b)
	return not w.is_empty() and str(w.get("kind", "")) == "ferry"


## 3.2 的触发：盟军以常规移动 / 扩张移动 / 战后推进进入桥端格的那一刻，
## 德军必须决定爆不爆。撤退与陆路行军不触发（本函数只被这三条路径调用）。
func _bridge_note_enter(uid: String, hx: String) -> void:
	if bridges.is_empty():
		return
	if unit_side(uid) != "allied":
		return
	if phase != Phase.MOVEMENT and phase != Phase.EXPLOITATION:
		return
	for b in bridges:
		if str(b.get("status", "")) != "prepared":
			continue
		if not bridge_ends(b).has(hx):
			continue
		var id := str(b["id"])
		if not bridge_queue.has(id):
			bridge_queue.append(id)
			_log("3.2：盟军进入 %s 端，%s（%s）需要德军决定是否爆破。" % [hx, b["name"], id])
		state_revision += 1


## 盟军移动阶段开始时，桥端已经有盟军，也要立刻问一次。
func _bridge_scan_movement_start() -> void:
	if active_side != "allied" or bridges.is_empty():
		return
	for b in bridges:
		if str(b.get("status", "")) != "prepared":
			continue
		var occupied := ""
		for end_hx in bridge_ends(b):
			if not hex_units_side(str(end_hx), "allied").is_empty():
				occupied = str(end_hx)
				break
		if occupied == "":
			continue
		var id := str(b["id"])
		if not bridge_queue.has(id):
			bridge_queue.append(id)
			_log("3.2：盟军移动阶段开始时 %s 端已有盟军，%s（%s）需要德军决定。" % [occupied, b["name"], id])
			state_revision += 1


## 当前要德军决断的那座桥；队列里已失效的（已爆/已移除）先剔掉。
func bridge_pending() -> Dictionary:
	while not bridge_queue.is_empty():
		var b := bridge_by_id(str(bridge_queue[0]))
		if b.is_empty() or str(b.get("status", "")) != "prepared":
			bridge_queue.pop_front()
			continue
		return b
	return {}


func bridge_pending_count() -> int:
	var n := 0
	for id in bridge_queue:
		var b := bridge_by_id(str(id))
		if not b.is_empty() and str(b.get("status", "")) == "prepared":
			n += 1
	return n


## 德军做决定：blow=true 掷 1 骰，落在计数器段内桥毁（翻 Blown 面），
## 否则桥存留、标记移除；blow=false 直接移除标记。两种结果此后再不能爆。
func resolve_bridge_decision(id: String, blow: bool) -> Dictionary:
	var b := bridge_by_id(id)
	if b.is_empty() or str(b.get("status", "")) != "prepared":
		return {"ok": false, "reason": "no_bridge"}
	bridge_queue.erase(id)
	push_undo("爆桥 %s" % str(b["name"]))
	if not blow:
		b["status"] = "gone"
		_log("3.2：德军不爆破 %s（%s），标记移除，此后再不能爆。" % [b["name"], b["hex"]])
		state_revision += 1
		return {"ok": true, "decision": "hold", "destroyed": false, "roll": 0, "bridge": b}
	var roll := roll_d6()
	var rng_arr: Array = b.get("roll", [4, 6])
	var lo := int(rng_arr[0])
	var hi := int(rng_arr[-1])
	var hit := roll >= lo and roll <= hi
	if not hit:
		b["status"] = "gone"
		_log("3.2：德军爆破 %s，掷 %d 不在 %d-%d 内，桥存留，标记移除。" % [b["name"], roll, lo, hi])
		state_revision += 1
		return {"ok": true, "decision": "blow", "destroyed": false, "roll": roll, "bridge": b}
	b["status"] = "blown"
	_log("3.2：德军爆破 %s，掷 %d 在 %d-%d 内，桥被炸毁。" % [b["name"], roll, lo, hi])
	_resolve_blown_bridge(b)
	state_revision += 1
	return {"ok": true, "decision": "blow", "destroyed": true, "roll": roll, "bridge": b}


## 桥毁当口：桥格上的盟军直接消灭，桥格上的德军退到桥的一端。
func _resolve_blown_bridge(b: Dictionary) -> void:
	var hx := str(b.get("hex", ""))
	if hx == "" or not bool(b.get("fullHex", false)):
		return
	for uid in hex_units_side(hx, "allied"):
		eliminate_unit(uid)
		_log("3.2：桥上盟军 %s 随桥炸毁被消灭。" % unit_name(uid))
	var ends := bridge_ends(b)
	for uid in hex_units_side(hx, "german"):
		var dest := ""
		for end in ends:
			if end == hx:
				continue
			if enemy_units_at(end, "german").is_empty() \
					and stack_count(end, "german") < _stack_limit_at(end, "german"):
				dest = str(end)
				break
		if dest == "":
			for end in ends:
				if end != hx:
					dest = str(end)
					break
		if dest != "":
			unit_state[uid]["hex"] = dest
			_log("3.2：桥上德军 %s 退到 %s。" % [unit_name(uid), dest])
	invalidate_zoc()


## 1.15d：盟军工兵进入与 Arnhem 浮桥格相邻的公路格，即可把浮桥铺成。
func _bridge_check_pontoon(uid: String, hx: String) -> void:
	if pontoon_ready or pontoon_hex == "" or not hexes.has(pontoon_hex):
		return
	if unit_side(uid) != "allied":
		return
	var caps: Array = unit_def(uid).get("capabilities", [])
	if not caps.has("pontoon_bridge_complete"):
		return
	if HexGridScript.distance(hx, pontoon_hex) != 1:
		return
	if not _bridge_end_has_road(hx):
		return
	pontoon_ready = true
	_log("1.15d：%s 进入 %s，Arnhem 浮桥铺成（Pontoon Completed），此后按全格桥使用。" % [
		unit_name(uid), hx])
	state_revision += 1


func _bridge_end_has_road(hx: String) -> bool:
	var h: Dictionary = hexes.get(hx, {})
	for tk in (h.get("hexsides", {}) as Dictionary).values():
		if str(tk).contains("road") or str(tk).contains("railroad"):
			return true
	return false


# ---------------------------------------------------------------- log
func _log(s: String) -> void:
	log_lines.append("T%d %s" % [turn, s])
	if log_lines.size() > 200:
		log_lines.pop_front()


func log_text() -> String:
	return "\n".join(log_lines)

