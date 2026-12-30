class_name InsProfile
extends WorkProfile

## It Never Snows v1.1 profile (SCS 1.8).
##
## Scope: special rules plus the imported units/scenarios/TEC/CRT data layer.
## The terrain database and 4096-wide stitched map are connected; scenario
## setup can start, while entry areas/DZ and reinforcement batches remain partial.

const WORK_ID := "it-never-snows"
const RULES_SCRIPT = preload("res://scripts/works/ins/rules.gd")
const AIRDROP_SCRIPT = preload("res://scripts/works/ins/airdrop.gd")
const BRIDGE_SCRIPT = preload("res://scripts/works/ins/bridge.gd")
const OFFMAP_SCRIPT = preload("res://scripts/works/ins/offmap_artillery.gd")
const HexGridScript = preload("res://scripts/core/hexgrid.gd")
## 河道分岸数据：只存两河「北岸」的格 id，其余格（含水面）算南岸。
const RIVER_REGIONS_FILE := "river_regions.json"
## 2.2 军分界（格级）：map.json 的 border=="military" 格 → 两线之间走廊。
const BOUNDARY_FILE := "boundary_inside.json"
## 1.8b 顶栏弹药编号用编成算子底色：1 空降红、82 空降浅绿、101 空降深绿。
const AMMO_COLOR_1ABN := Color(0.88, 0.34, 0.30)
const AMMO_COLOR_82 := Color(0.62, 0.83, 0.50)
const AMMO_COLOR_101 := Color(0.34, 0.62, 0.36)
const AMMO_COLOR_NORMAL := Color(0.78, 0.70, 0.52)

var rules: InsRules
var _vp_key := ""
var _vp_cache: Dictionary = {}
## XXX 补给/路网用的静态格边缓存：只随桥/工兵作业变化，不随单位移动失效。
var _edge_cache_sig := -1
var _xxx_edge_blocked_cache: Dictionary = {}
var _road_nb_cache: Dictionary = {}
## 补给 BFS 的格边通行缓存：按阵营/天气/桥状态分键，单位移动不清空。
var _supply_edge_caches: Dictionary = {}
## 无工兵作业时，格边基础通行与阵营无关，两个阵营共用一份。
var _supply_base_caches: Dictionary = {}
var _ferry_adj: Dictionary = {}
var _river_loaded := false
var _river_north: Dictionary = {}
var _bnd_loaded := false
var _bnd_corridor: Dictionary = {}
var _bnd_lines: Dictionary = {}
## 1.14 渡口：新地图库把渡口存成“两格中心连线”，不再写格边 ferry。
var _ferry_records: Array = []
var _ferries: Dictionary = {}
var _ferry_ids: Dictionary = {}
var _ferries_bound := false
## 1.16 装甲椭圆：源库 units.json 不带这个印面特征，单独放 unit_traits.json。
var _armor_oval_ids: Dictionary = {}
## 剧本编制里的装甲连（CW Arm Co）；5.10 的装甲出图步数按这个认。
var _armored_company_ids: Dictionary = {}


func _init() -> void:
	work_id = WORK_ID
	data_dir = "res://data/works/ins/"
	map_image = "res://assets/map/ins.png"
	rules = RULES_SCRIPT.new()
	rules.load_all()
	load_work(data_dir)
	# 默认可开局剧本由 work.json 的 defaultScenario 给出：L2 不留剧本号。
	# 地图没接进来时保持空，外壳据此拒绝开局。
	default_scenario_id = str(work_data.get("defaultScenario", "")) \
			if FileAccess.file_exists(data_dir + "map.json") else ""


func load_work(dir: String) -> bool:
	var ok: bool = super.load_work(dir)
	if ok:
		_load_ferry_records()
		_load_unit_traits()
	else:
		_ferry_records.clear()
		_ferries.clear()
		_ferry_ids.clear()
		_ferries_bound = false
		_armor_oval_ids.clear()
		_armored_company_ids.clear()
	return ok


## 读取作品数据包里的 13 条渡口连线；地图库改动后只需替换这个文件。
func _load_ferry_records() -> void:
	_ferry_records.clear()
	_ferries.clear()
	_ferry_ids.clear()
	_ferries_bound = false
	var path := data_dir + "map_ferries.json"
	if not FileAccess.file_exists(path):
		return
	var raw = JSON.parse_string(FileAccess.get_file_as_string(path))
	if raw is Dictionary:
		for rec in (raw.get("items", []) as Array):
			if rec is Dictionary and str(rec.get("kind", "ferry")) == "ferry":
				_ferry_records.append(rec)


## 1.16 只看“符号内有装甲椭圆”的侦察单位；普通装甲仍按 class/armor 判。
func _load_unit_traits() -> void:
	_armor_oval_ids.clear()
	_armored_company_ids.clear()
	var path := data_dir + "unit_traits.json"
	if not FileAccess.file_exists(path):
		return
	var raw = JSON.parse_string(FileAccess.get_file_as_string(path))
	if raw is Dictionary:
		for uid in (raw.get("armor_oval", []) as Array):
			_armor_oval_ids[str(uid)] = true
		for uid in (raw.get("armored_company", []) as Array):
			_armored_company_ids[str(uid)] = true


## 端点 id 用地图的实际 hex 键归一化（剧本里的 A47.14 与库里的 A.47.14 是同一格）。
func _bind_ferries(state) -> void:
	if _ferries_bound or state == null:
		return
	_ferries_bound = true
	_ferries.clear()
	_ferry_ids.clear()
	for rec in _ferry_records:
		var a := normalize_hex(str(rec.get("hex_a", "")), state.hexes)
		var b := normalize_hex(str(rec.get("hex_b", "")), state.hexes)
		if a == "" or b == "" or a == b:
			continue
		if not state.hexes.has(a) or not state.hexes.has(b):
			continue
		if not _ferries.has(a):
			_ferries[a] = {}
		if not _ferries.has(b):
			_ferries[b] = {}
		if not _ferry_ids.has(a):
			_ferry_ids[a] = {}
		if not _ferry_ids.has(b):
			_ferry_ids[b] = {}
		_ferries[a][b] = true
		_ferries[b][a] = true
		var fid := str(rec.get("ferry_id", ""))
		_ferry_ids[a][b] = fid
		_ferry_ids[b][a] = fid
	_ferry_adj.clear()
	for k in _ferries:
		_ferry_adj[k] = (_ferries[k] as Dictionary).keys()


## 是否是作品层标注的渡口连线（可跨 1–2 格，不要求端点相邻）。
func is_ferry_crossing(state, a: String, b: String) -> bool:
	if a == b:
		return false
	_bind_ferries(state)
	return _ferries.has(a) and bool((_ferries[a] as Dictionary).has(b))


## 1.14：每条印刷渡口独立计额度，用地图库的 ferry_id 作稳定键。
func ferry_route_id(a: String, b: String) -> String:
	return str((_ferry_ids.get(a, {}) as Dictionary).get(b, ""))


## 1.14：渡口只在常规移动阶段可用，每次过河不花 MP；由内核按路径结算额度。
func extra_movement_links(state, uid: String, from_hx: String) -> Array:
	if state.phase != GameState.Phase.MOVEMENT:
		return []
	_bind_ferries(state)
	if not _ferries.has(from_hx):
		return []
	return (_ferries[from_hx] as Dictionary).keys()


## 1.14：印刷渡口没有 XXX 补助给限制，德军/空降师补给迹线可以过河；
## 只给 BFS 用，不限制移动阶段，也不占每方每回合 4 个移动额度。
func supply_links(state, from_hx: String) -> Array:
	_bind_ferries(state)
	return _ferry_adj.get(from_hx, [])


## 2.0b：ZOC 的“相邻且常规移动可进入”对印刷渡口成立。相邻渡口的
## 格边 token 是 sea_line，内核单看 token 会判 false；这里按作品渡口表先放行。
func connection_override(state, _uid: String, from_hx: String, to_hx: String) -> Variant:
	if is_ferry_crossing(state, from_hx, to_hx):
		return true
	return null


## INS 1.14: a ferry may not be used to execute a Combat Table retreat result.
func ferry_retreat_allowed() -> bool:
	return false


func movement_step_cost(state, uid: String, from_hx: String, to_hx: String) -> Variant:
	# 1.15b：工兵渡口只给本方用。这一步必须先于 is_ferry_crossing，
	# 否则任何一方都会把工兵渡口当成印刷渡口而免费过河。
	var ew: Dictionary = state.engineer_crossing_work(from_hx, to_hx)
	if not ew.is_empty() and str(ew.get("kind", "")) == "ferry" \
			and state.unit_side(uid) != str(ew.get("side", "")):
		return GameState.INF
	if not is_ferry_crossing(state, from_hx, to_hx):
		return null
	if state.phase != GameState.Phase.MOVEMENT:
		return GameState.INF
	if state.ferry_used(state.unit_side(uid), from_hx, to_hx) >= state._ferry_capacity():
		return GameState.INF
	return 0.0


## INS scenario files print hexes as `A47.14` / `E20.17`, while the terrain DB
## keys every hex as `panel.col.row` and splits E at the stitch seam. Normalise
## before the core places a unit; unknown ids stay unchanged and are skipped.
func normalize_hex(raw: String, hexes: Dictionary) -> String:
	var s := raw.strip_edges()
	if s == "" or s == "null" or s == "<null>":
		return ""
	if hexes.has(s):
		return s
	var parts := s.split(".")
	if parts.size() != 2:
		return s
	var head := parts[0]
	var row := parts[1]
	if row.is_valid_int():
		row = str(int(row))
	if head.length() < 2:
		return s
	var panel := head.substr(0, 1)
	var col := head.substr(1)
	if not col.is_valid_int():
		return s
	col = str(int(col))
	if panel == "E":
		for p in ["E_Top", "E_Bot"]:
			var cand := "%s.%s.%s" % [p, col, row]
			if hexes.has(cand):
				return cand
		var e_panel := "E_Bot" if int(row) <= 16 else "E_Top"
		var e_near := _nearest_panel_hex(e_panel, int(col), int(row), hexes)
		return e_near if e_near != "" else s
	var cand2 := "%s.%s.%s" % [panel, col, row]
	if hexes.has(cand2):
		return cand2
	# A printed edge hex may fall just outside the scanned sheet (B16.35 is one
	# such case); use the nearest in-sheet hex instead of dropping the unit.
	return _nearest_panel_hex(panel, int(col), int(row), hexes)


## Search outward one ring at a time inside the same panel.
func _nearest_panel_hex(panel: String, col: int, row: int, hexes: Dictionary) -> String:
	for radius in range(1, 4):
		for dc in range(-radius, radius + 1):
			for dr in range(-radius, radius + 1):
				if abs(dc) + abs(dr) != radius:
					continue
				var cand := "%s.%d.%d" % [panel, col + dc, row + dr]
				if hexes.has(cand):
					return cand
	return ""


func rules_ready() -> bool:
	return rules != null and rules.clause_count() > 0


func side_ids() -> Array:
	return ["allied", "german"]


func side_name(side: String) -> String:
	if side == "allied":
		return "盟军"
	if side == "german":
		return "德军"
	return side


func side_color(side: String) -> Color:
	if side == "allied":
		return Color(0.30, 0.45, 0.62)
	if side == "german":
		return Color(0.42, 0.44, 0.35)
	return super.side_color(side)


## 目标格盘面标记：德控红、盟军控蓝（VP 圆点与格边控制环同一套色）。
func vp_color(side: String) -> Color:
	if side == "german":
		return Color(0.78, 0.16, 0.16)
	if side == "allied":
		return Color(0.12, 0.36, 0.78)
	return super.vp_color(side)


## INS Set Up Notes: German units set up first, then the Allied player places
## the airborne/ground units in their printed `w/i N` areas.
func setup_side_order() -> Array:
	return ["german", "allied"]


func objective_side() -> String:
	return "allied"


func default_weather() -> String:
	return "clear"


## INS 1.2：一回合半天。5.3/5.4/5.8 的日期反推把偶数回合定为上午，
## 奇数回合为下午；第 1 回合是首轮空降回合，单独标“首日”，不混进上午/下午。
func time_label(state) -> String:
	if state == null:
		return ""
	if state.turn == 1:
		return "首日"
	return "上午" if rules.is_am_turn(state.turn) else "下午"


func time_tooltip(_state) -> String:
	return "每回合半天 · 空投只在第 1 回合和上午回合 · 点击查看"


func time_lines(state) -> Array:
	if state == null:
		return [
			"每回合半天：偶数回合上午 · 奇数回合下午",
			"第 1 回合为首轮空降，单独标“首日”",
			"空投只在第 1 回合和上午回合进行",
		]
	if int(state.turn) == 1:
		return [
			"首日：首轮空降，空投可用",
			"每回合半天：偶数回合上午 · 奇数回合下午",
			"空投只在第 1 回合和上午回合进行",
		]
	if rules.is_am_turn(int(state.turn)):
		return [
			"上午回合：空投可用",
			"每回合半天：偶数回合上午 · 奇数回合下午",
			"空投只在第 1 回合和上午回合进行",
		]
	return [
		"下午回合：无空投",
		"每回合半天：偶数回合上午 · 奇数回合下午",
		"空投只在第 1 回合和上午回合进行",
	]


func phase_label(id: String) -> String:
	match id:
		"airDrop": return "空降"
		"roadMarch": return "道路行军"
		"barrage": return "炮击"
		"dgRemoval": return "DG 清理"
	return super.phase_label(id)


func barrage_phases(_side: String) -> Array:
	return ["barrage"]


func air_strike_phases(_side: String) -> Array:
	return ["barrage"]


func phase_order(side: String) -> Array:
	var order := rules.phase_order(side) if rules != null else []
	return order if not order.is_empty() else super.phase_order(side)


func stacking_limit() -> int:
	return rules.stacking_limit() if rules != null else 4


func stacking_limit_for(hex_features: Dictionary, side: String) -> int:
	return rules.stacking_limit_for(hex_features, side) if rules != null else stacking_limit()


func movement_stack_limit(state, hx: String) -> int:
	return 1 if state.is_full_hex_bridge(hx) else -1


## INS 1.12a(d)：起点距任一敌军 3 格以内（含 3 格）不能道路行军。
func road_march_enemy_distance() -> int:
	return 3


## INS 1.12b(d)：本回合空投的单位道路行军最多 12 格。
func road_march_air_dropped_max_hexes() -> int:
	return 12


## INS 3.2：爆桥的即时决定由德军做，盟军玩家在 PVE 里由 AI 代打。
func bridge_blast_side() -> String:
	return "german"


## INS 3.2：盟军跨 Prepared 桥端必须先停，等德军决定爆不爆。
func prepared_span_stop_side() -> String:
	return "allied"


## INS 1.13：印在图上的“Full Hex Bridge”地形格（Arnhem 浮桥建成前不算，
## 见 is_full_hex_bridge 的浮桥分支）。内核不认这个地形名。
func is_full_hex_bridge_hex(_hx: String, hex_data: Dictionary) -> bool:
	return (hex_data.get("terrains", []) as Array).has("Full Hex Bridge")


## INS 1.13：格边必须全部是 sea_line；五条海线 + 一条普通陆地边不是 Enclosed。
## 地图外缘没有邻格的那条边，按封锁边处理（不上陆），不因缺 hexsides 键漏判。
func is_full_hex_water_hex(_hx: String, hex_data: Dictionary) -> bool:
	var sides: Dictionary = hex_data.get("hexsides", {})
	if sides.size() < 5:
		return false
	var dirs := ["N", "NE", "SE", "S", "SW", "NW"]
	var nb: Array = hex_data.get("nb", [])
	for i in dirs.size():
		var d: String = dirs[i]
		if sides.has(d):
			continue
		if i < nb.size() and str(nb[i]) != "":
			return false
	for kind in sides.values():
		if not str(kind).to_lower().contains("sea_line"):
			return false
	return true


func exploitation_allowed(_weather_name: String) -> bool:
	return true


# 3.3 Reinforcement Entry：德军可以把一组增援的入场区按字母最多平移三区，
# 每延迟一回合移一区，但不能移进 A 区。
func reinforcement_shift_max() -> int:
	return rules.reinforcement_shift_limit() if rules != null else 0


func reinforcement_shift_side() -> String:
	return "german"


## 印表的顶层键是 "allies"/"germans"，剧本里是 "allied"/"german"。
func reinforcement_table_sides() -> Dictionary:
	return {"allies": "allied", "germans": "german"}


func reinforcement_shift_blocked() -> Array:
	return rules.reinforcement_shift_blocked() if rules != null else []


# APP9 / APP8. The imported TEC keeps the printed text and parsed values.
func terrain_mp(tec: Dictionary, terrain: String, weather_name: String, motorized: bool = false,
		unit_def: Dictionary = {}) -> float:
	return InsTables.terrain_mp(tec, terrain, weather_name, motorized, unit_def)


func road_mp(tec: Dictionary, kind: String, weather_name: String, motorized: bool = false) -> float:
	return InsTables.road_mp(tec, kind, weather_name, motorized)


func combat_shift(terrain: String, tec: Dictionary) -> int:
	return InsTables.combat_shift(terrain, tec)


func barrage_mod(terrain: String, tec: Dictionary) -> int:
	return InsTables.barrage_mod(terrain, tec)


## INS APP9 uses "ot" for overlay terrain. Until the map supplies exact
## multi-terrain hexes, keep the same best-defense aggregation the v0 core used;
## this is an INS choice, not a series default.
func hex_combat_shift(terrain_names: Array, tec: Dictionary) -> int:
	var best := 0
	var found := false
	for name in terrain_names:
		var shift := combat_shift(str(name), tec)
		if not found:
			best = shift
			found = true
		else:
			best = mini(best, shift)
	return best


## APP9 note (c)：全格桥的战斗位移只在这里补，地形表那行是 "(c)"（无固定值）。
##  - 攻方全在全格桥格里打出去：Left 2；
##  - 与守方同侧（陆邻）的部队合击：Left 1；
##  - 守方在全格桥格里、攻方都不在桥格且沿路打进去：Right 1。
func combat_shift_for(state, attacker_ids: Array, defender_hx: String) -> int:
	var atk_hexes := {}
	for uid in attacker_ids:
		atk_hexes[str(state.unit_state[uid].get("hex", ""))] = true
	if state.is_full_hex_bridge(defender_hx):
		var all_road := true
		for hx in atk_hexes:
			if not _road_between(state, str(hx), defender_hx):
				all_road = false
				break
		return 1 if all_road else 0
	var from_bridge := 0
	var from_land := 0
	for hx in atk_hexes:
		if state.is_full_hex_bridge(str(hx)):
			from_bridge += 1
		elif _land_adjacent(state, str(hx), defender_hx):
			from_land += 1
	if from_bridge == 0:
		return 0
	if from_land > 0:
		return -1
	return -2 if from_bridge == atk_hexes.size() else 0


func _road_between(state, a: String, b: String) -> bool:
	return (state.hexes.get(a, {}).get("road_nb", []) as Array).has(b) \
			or (state.hexes.get(b, {}).get("road_nb", []) as Array).has(a)


## 展示用：上面那笔位移的中文来源，只写理由，数值由卡上加括注。
func combat_shift_note(state, attacker_ids: Array, defender_hx: String) -> String:
	if attacker_ids.is_empty():
		return ""
	if combat_shift_for(state, attacker_ids, defender_hx) == 0:
		return ""
	var atk_hexes := {}
	for uid in attacker_ids:
		atk_hexes[str(state.unit_state[uid].get("hex", ""))] = true
	if state.is_full_hex_bridge(defender_hx):
		return "守方在全格桥格 · 攻方沿路打进"
	var from_bridge := 0
	var from_land := 0
	for hx in atk_hexes:
		if state.is_full_hex_bridge(str(hx)):
			from_bridge += 1
		elif _land_adjacent(state, str(hx), defender_hx):
			from_land += 1
	if from_land > 0:
		return "桥格与岸上部队合击"
	return "自全格桥格进攻"


## 陆邻 = 相邻且格边不是水线/河/渡口（桥也算跨水），即“守方这一岸”。
func _land_adjacent(state, a: String, b: String) -> bool:
	if HexGridScript.distance(a, b) != 1:
		return false
	var k: String = str(state.edge_kind(a, b)).to_lower()
	return not k.contains("sea") and not k.contains("river") \
			and not k.contains("ferry")


func hex_barrage_mod(terrain_names: Array, tec: Dictionary) -> int:
	var best := 0
	for name in terrain_names:
		var mod := barrage_mod(str(name), tec)
		# 1.3a：无修正的地形不能抵消 Woods 的负修正。
		if mod != 0 and (best == 0 or mod > best):
			best = mod
	return best


## INS APP8：地形的 Combat 栏写着 “Alternate Result” 时（城市），守方只取结果串里的 d#，
## 忽略 D# 与 r#；攻方结果照常。多地形按“有一处要求替代结果就启用”。
func alternate_result_applies(terrain_names: Array, tec: Dictionary) -> bool:
	for name in terrain_names:
		var rec: Dictionary = InsTables.record(tec, str(name))
		var combat: Dictionary = rec.get("combat", {})
		if bool(combat.get("alternate", false)):
			return true
	return false


func overrun_state(terrain: String, tec: Dictionary) -> int:
	return InsTables.overrun_state(terrain, tec)


## INS APP9 note f: Polder is overrun-capable but the attacker is halved.
## 目标格任一张地形表标了 attacker_half，这一掷的攻方战力就乘 0.5；
## 位移仍由 TEC 的 shift（Left 1）走 defender_shift，两者叠加。
func overrun_attack_multiplier(terrain_names: Array, tec: Dictionary) -> float:
	for t in terrain_names:
		if InsTables.attacker_half(str(t), tec):
			return 0.5
	return 1.0


## INS TEC: River +2 MP (+1 with DUKW); Sea Line is prohibited without a
## road/rail, passable along one, or +3 for a DUKW-equipped unit; any bridge is
## free. A Ferry costs no MP but ends movement (handled by GameState), and a
## Light Bridge cannot carry armor.
func edge_cost(kind: String, _weather_name: String, unit_def: Dictionary = {}) -> float:
	var k := kind.to_lower()
	if k == "":
		return 0.0
	if k.contains("ferry"):
		return 0.0
	# 补给/ZOC 等无单位调用（unit_def 为空）没有 DUKW/装甲：跳过两条能力查询，
	# 这条路径在 5.4 全图逐边判定里会被调用数万次。
	var has_unit := not unit_def.is_empty()
	if k.contains("bridge"):
		if k.contains("light_bridge") and has_unit and _is_armor(unit_def):
			return IMPASSABLE
		return 0.0
	var dukw := has_unit and _has_dukw(unit_def)
	var has_road := k.contains("road") or k.contains("railroad")
	if k.contains("sea_line") or k.contains("sea"):
		if has_road:
			return 0.0
		return 3.0 if dukw else IMPASSABLE
	if k.contains("river"):
		return 1.0 if dukw else 2.0
	return 0.0


func _has_dukw(unit_def: Dictionary) -> bool:
	# 2.4 + G2：routine callers pass the face-resolved flag; bare unit defs fall
	# back to the whole-unit capability (front face).
	if unit_def.has("_dukw_face"):
		return bool(unit_def["_dukw_face"])
	if bool(unit_def.get("dukw_capable", false)):
		return true
	var caps = unit_def.get("capabilities", [])
	return caps is Array and caps.has("dukw_capable")


func _is_armor(unit_def: Dictionary) -> bool:
	# 1.16 以印面符号为准：源库 2026-12-14 逐枚标好 armor_oval（79 枚），
	# 缺省 = 没有椭圆。不能按 class=armor 一刀切——107 Pz Bgd、Pz Crew 这类
	# 是方框符号；反过来 Welsh / Grenadier / Coldstream 等半履带营画了椭圆。
	if unit_def.has("armor_oval"):
		return bool(unit_def.get("armor_oval"))
	# 旧存档/旧数据包没带旗标时，用目检的 14 枚侦察名单兜底（全部含在上面 79 枚内）。
	return _armor_oval_ids.has(str(unit_def.get("id", "")))


## 5.10 的“10 steps of armor”按编制认装甲：type/class=armor 的坦克连，
## 再加上剧本编制里明确标为 CW Arm Co 的连（Guards 的坦克连在源库里记为步兵类）。
## 不用装甲椭圆：半履带机步、装甲炮兵和装甲车也带椭圆，会混进装甲步数。
func _is_armored_step_unit(unit_def: Dictionary, uid: String) -> bool:
	if str(unit_def.get("type", "")) == "armor":
		return true
	if str(unit_def.get("class", "")) == "armor":
		return true
	return _armored_company_ids.has(uid)


## INS APP9: attacking across a River hexside halves the attacker; Sea Line is
## prohibited except via a bridge/road crossing. A Ferry cannot support combat.
func can_attack_across_edge(kind: String, _weather_name: String) -> bool:
	var k := kind.to_lower()
	if k.contains("ferry"):
		return false
	if (k.contains("sea_line") or k.contains("sea")) and not k.contains("bridge") \
			and not k.contains("road") and not k.contains("railroad"):
		return false
	return true


## 1.16：装甲可以利用轻桥跨海线攻击，但仍不能沿桥移动或推进。
func attack_entry_allowed(state, uid: String, from_hx: String, target_hx: String) -> bool:
	var kind: String = state.edge_kind(from_hx, target_hx).to_lower()
	if kind.contains("light_bridge") and _is_armor(state.unit_def(uid)):
		return in_play_area(target_hx) and not state.bridge_blocks_move(from_hx, target_hx) \
			and not state.is_enclosed_hex(target_hx)
	return super.attack_entry_allowed(state, uid, from_hx, target_hx)


func attack_across_edge_multiplier(kind: String, _weather_name: String) -> float:
	var k := kind.to_lower()
	if k.contains("ferry"):
		return 0.0
	if (k.contains("sea_line") or k.contains("sea")) and not k.contains("bridge") \
			and not k.contains("road") and not k.contains("railroad"):
		return 0.0
	if k.contains("bridge"):
		return 0.5
	if k.contains("river"):
		return 0.5
	if (k.contains("sea_line") or k.contains("sea")) and (k.contains("road") or k.contains("railroad")):
		return 0.5
	return 1.0


func air_strike_rating(side: String) -> int:
	return rules.air_strike_rating(side) if rules != null else 0


## APP9 注 (b)：Woods 的 -1「Do not apply to Air Strikes, only Artillery
## Barrages」；村/城的 +1/+2 仍然照用，所以只把负修正压回 0。
func air_strike_barrage_mod(_target_hx: String, mod: int) -> int:
	return max(mod, 0)


## INS-1.11: air strike allowance is rolled each Reinforcement Phase.
func air_strike_rolls_per_turn() -> bool:
	return rules.air_strike_rolls_per_turn() if rules != null else false


func air_strike_dice(side: String) -> int:
	var scenario_dice := int(_scenario_air_strike_rule().get("dice", 0))
	if scenario_dice > 0:
		return scenario_dice
	return rules.air_strike_dice(side) if rules != null else 0


## 5.5–5.12 的 air_strike 原文单独写在剧本里；这里只解析已经被原文明确的
## 骰数、除数和单方限制，不在 L2 复制剧本号。
func _scenario_air_strike_rule() -> Dictionary:
	var text := str(scenario.get("airStrikeRule", "")).strip_edges()
	if text == "":
		return {}
	var low := text.to_lower()
	var dice := 0
	if low.contains("roll one die") or low.contains("roll 1 die"):
		dice = 1
	elif low.contains("roll two dice") or low.contains("roll 2 dice"):
		dice = 2
	var divisor := 1
	for n in [2, 3, 4]:
		if low.contains("divide by %d" % n):
			divisor = n
			break
	var sides: Array = []
	if low.contains("only the german player"):
		sides = ["german"]
	elif low.contains("only the allied player"):
		sides = ["allied"]
	return {"dice": dice, "divisor": divisor, "sides": sides}


func air_strike_divisor(_side: String) -> int:
	return int(_scenario_air_strike_rule().get("divisor", 1))


func air_strike_side_allowed(side: String) -> bool:
	var sides: Array = _scenario_air_strike_rule().get("sides", [])
	return sides.is_empty() or sides.has(side)


func air_strike_max(side: String) -> int:
	return rules.air_strike_max(side) if rules != null else 0


## INS-1.10a: modified roll <= barrage rating, or a raw 1, gives DG.
func barrage_result(_unit_def: Dictionary, rating: int, roll: int, mod: int) -> Dictionary:
	var modified := roll + mod
	var dg := modified <= rating
	if roll == 1 and (rules == null or rules.barrage_raw_one_always_dg()):
		dg = true
	return {"modified": modified, "dg": dg, "step": false}


## INS-1.10a：黄炮兵 / 空中弹幕 / 其他炮的击杀骰不在一张表上，但 DG 判定同表。
func barrage_table_kind() -> String:
	return "barrage"


func barrage_table_notes() -> Array:
	return [
		"每次炮击 / 空袭掷 1 次 1d6 + 地形弹幕修正 ≤ 炮击值，或裸 1 → 整格 DG（1.10a）。",
		"每个 DG 结果对整堆掷 1 次击杀骰：黄炮兵 / 空中弹幕 4–6（目标方选单位）、75 / 88 炮 5–6（射击方选）、其他炮 6（1.10a、3.1）。",
		"击杀可以消灭单位最后一步，无豁免（1.10a）。",
		"空袭按黄炮兵弹幕结算，评值 4（盟）/ 2（德）（1.11）。",
		"地形「对弹幕」列的 −1 只吃炮兵弹幕，空中弹幕不吃（TEC 注 b）。",
	]


## INS-1.11: air strikes are yellow-coded barrages and resolve like one.
func air_strike_result(_side: String, rating: int, roll: int, mod: int) -> Dictionary:
	return barrage_result({}, rating, roll, mod)


## INS-1.10a: yellow 4-6, 75/88 5-6 (firing player chooses), other 6.
func barrage_kill_rule(unit_def: Dictionary) -> Dictionary:
	if rules == null:
		return {}
	return rules.barrage_kill_rule(str(unit_def.get("art_class", "other")))


func air_strike_kill_rule(_side: String) -> Dictionary:
	if rules == null:
		return {}
	return rules.barrage_kill_rule("air")


## INS-1.10a "kill one step" has no last-step exception.
func barrage_can_eliminate_last_step() -> bool:
	return true


func air_strike_requires_spotter(_side: String) -> bool:
	return false


func air_strike_limit(side: String, _weather_name: String) -> int:
	return rules.air_strike_max(side) if rules != null else 0


## INS-1.11 / INS-2.2: which bank of the Maas and the Waal a hex sits on.
## `river_regions.json` only lists the hexes on the north bank of each river, so
## every other hex (water included) reads as the south bank. Printed full-hex
## bridges are listed as north of both rivers (owner ruling), since they sit in
## the water band and would otherwise belong to neither bank.
func _ensure_river_regions() -> void:
	if _river_loaded:
		return
	_river_loaded = true
	var data := _read_json(data_dir + RIVER_REGIONS_FILE)
	_river_north = {
		"maas": _hex_set(data.get("north_of_maas", [])),
		"waal": _hex_set(data.get("north_of_waal", [])),
		"rhine": _hex_set(data.get("north_of_rhine", [])),
	}


func _hex_set(ids: Array) -> Dictionary:
	var out := {}
	for hx in ids:
		out[str(hx)] = true
	return out


## INS-2.2: "All hexes north of the Maas are 'within' the XXX Corps Boundary."
func hex_north_of_maas(hx: String) -> bool:
	_ensure_river_regions()
	return (_river_north.get("maas", {}) as Dictionary).has(hx)


## INS-1.11: the Waal is the line the two air forces may not cross.
func hex_north_of_waal(hx: String) -> bool:
	_ensure_river_regions()
	return (_river_north.get("waal", {}) as Dictionary).has(hx)


## INS-5.5 / INS-5.9: "north of the Rhine" = Lower Rhine north bank.
## The Lower Rhine cuts a single land region, so the bank set is flooded from
## the north-bank anchor over actual shoreline edges (see river_regions.json).
## South-bank hexes such as A.43.13 (Driel side) are not in this set.
func hex_north_of_rhine(hx: String) -> bool:
	_ensure_river_regions()
	return (_river_north.get("rhine", {}) as Dictionary).has(hx)


## 初设条目的方向限定：「w/i 1 B22.33 south of the Waal River」这一类印刷原文里的
## 岸籍要求，半径内的格也必须满足。`head` 是条目正文（冒号前的部分，已小写）。
## 只在原文出现马斯河/瓦尔河的南北字样时生效，其余（如运河）不猜。
func hex_matches_setup_qualifier(head: String, hx: String) -> bool:
	var south_waal := head.contains("south of the waal")
	var north_waal := head.contains("north of the waal")
	var south_maas := head.contains("south of the maas")
	var north_maas := head.contains("north of the maas")
	if south_waal and hex_north_of_waal(hx):
		return false
	if north_waal and not hex_north_of_waal(hx):
		return false
	if south_maas and hex_north_of_maas(hx):
		return false
	if north_maas and not hex_north_of_maas(hx):
		return false
	return true


## INS-2.2：界内 = 两条 marked line 之间（含线格）+ 马斯河以北全部。
func _ensure_xxx_boundary() -> void:
	if _bnd_loaded:
		return
	_bnd_loaded = true
	var data := _read_json(data_dir + BOUNDARY_FILE)
	_bnd_corridor = _hex_set(data.get("corridor", []))
	_bnd_lines = _hex_set(data.get("lines", []))


func hex_within_xxx_boundary(hx: String) -> bool:
	_ensure_xxx_boundary()
	if _bnd_corridor.has(hx):
		return true
	return hex_north_of_maas(hx)


## 北缘撤出格也受 2.2 约束：只允许 XXX Corps 边界内（含线格）的边格。
func exit_edge_allowed(hx: String) -> bool:
	return hex_within_xxx_boundary(hx)


## 2.2 默认口径（规则未另作说明）：空降师/旅的 DZ/LZ 即使落在 XXX Corps
## 边界外，也算第 30 军可进入、可攻击的格（配属装甲要过 DZ 才能解放）。
func xxx_corps_hex_allowed(state, hx: String) -> bool:
	if hex_within_xxx_boundary(hx):
		return true
	for m in state.dz_markers:
		if str(m.get("hex", "")) != hx:
			continue
		var div := str(m.get("division", ""))
		if AIRBORNE_DIVISIONS.has(div) or div == POLISH_AIRBORNE_DIVISION:
			return true
	var supply = scenario.get("supply", {})
	if supply is Dictionary:
		for item in supply.get("airborne_dz", []):
			if item is Dictionary and str(item.get("hex", "")) == hx:
				return true
	return false


func is_xxx_boundary_line(hx: String) -> bool:
	_ensure_xxx_boundary()
	return _bnd_lines.has(hx)


## 2.2 约束对象：从 Entry Area A 进场、带 xxx_corps_boundary 能力的单位。
## 三类不受约束：三个空降师的单位（含 2.3 会师后配属的装甲营）、XXX Corps 补给线
## （走 _xxx_trace_to，不经这里）、一切炮击（炮兵不参战，见 is_artillery）。
func unit_bound_by_xxx_boundary(state, uid: String) -> bool:
	var d: Dictionary = state.unit_def(uid)
	if not (d.get("capabilities", []) as Array).has("xxx_corps_boundary"):
		return false
	if _is_airborne(d):
		return false
	if (d.get("capabilities", []) as Array).has("assigned_to_us_airborne"):
		# 2.2 的重帽（含 2.3 配属装甲）只在 "after link up" 豁免，未解放仍算第 30 军。
		return not state.released_divisions.has(str(d.get("division", "")))
	return true


## 2.2：攻击/突袭的目标格同样须在界内。
func attack_block_reason(state, uid: String, hx: String) -> String:
	if not unit_bound_by_xxx_boundary(state, uid):
		return ""
	if xxx_corps_hex_allowed(state, hx):
		return ""
	return "第 30 军不得攻击 XXX Corps 边界之外"


## 2.2：被迫撤退到界外不受罚，但须在下一个己方移动阶段回到界内。
## 规则没写「不回」的后果，按玩家口径**不判罚**（这是既定口径，不是漏实现）：
## 只把 uid→turn 记进 state.boundary_stranded 供界面/日志核对，靠玩家自觉。
func retreat_eliminates_unit(state, uid: String, hx: String, outward: Array) -> bool:
	var unit: Dictionary = state.unit_def(uid)
	if bool(unit.get("movement_na", false)) or str(unit.get("movement", "")).to_lower() == "na":
		return true  # 1.6b
	# APP9 的 P 图例：被迫走入无道路的禁入地形。
	for nb in outward:
		# 1.14 的渡口只是禁止用来执行撤退，不是 P 地形；退不过去按 9.0b 折损，
		# 不应被下面的海线判定误判为“被迫穿越禁入格边而消灭”。
		if is_ferry_crossing(state, hx, str(nb)):
			continue
		if state.road_kind(hx, nb) != "" or not in_play_area(nb):
			continue
		var edge: String = state.edge_kind(hx, nb).to_lower()
		if state.terrain_mp_for(uid, nb) >= IMPASSABLE \
				or (edge.contains("sea") and state.edge_cost(hx, nb, unit, uid) >= IMPASSABLE):
			return true
	return false


func overrun_approach_allowed(state, from_hx: String, target_hx: String) -> bool:
	if state.is_full_hex_bridge(target_hx) and overrun_state("Full Hex Bridge", state.tec) == 0:
		return false
	var kind: String = state.edge_kind(from_hx, target_hx)
	if kind.contains("sea"):
		return overrun_state("Sea Line", state.tec) != 0
	if kind.contains("river"):
		return overrun_state("River", state.tec) != 0
	return true


func on_unit_retreated(state, uid: String) -> void:
	if not is_inside_live_unit(state, uid):
		return
	if hex_within_xxx_boundary(str(state.unit_state[uid]["hex"])):
		state.boundary_stranded.erase(uid)
		return
	if not unit_bound_by_xxx_boundary(state, uid):
		return
	state.boundary_stranded[uid] = int(state.turn)


## 已站在界外、按 2.2 须回界内的单位（只读，供 UI/日志核对）。
func boundary_stranded_units(state) -> Array:
	var out: Array = []
	for uid in state.boundary_stranded.keys():
		if not is_inside_live_unit(state, uid):
			continue
		if hex_within_xxx_boundary(str(state.unit_state[uid]["hex"])):
			continue
		out.append(uid)
	return out


func is_inside_live_unit(state, uid: String) -> bool:
	var st: Dictionary = state.unit_state.get(uid, {})
	return not st.is_empty() and not bool(st.get("eliminated", false)) and str(st.get("hex", "")) != ""


## 剧本限定的战场范围（Playing Area）。数据来自 scenario 的 `playAreaSheets`：
## `{"A": {"hexrow": [lo, hi], "row": [lo, hi]}, ...}`。
## hex id 第一段是 hexrow（印刷编号前两位，向北递增），第二段是 row（向**西**递增，
## row 0 靠东一侧；见 5.10 四角 A42.17/B42.00 与 A.30.1 的邻格 B.31.35）。
## 没写这个字段的剧本整张图都算在范围内。
func in_play_area(hx: String) -> bool:
	if not (scenario is Dictionary):
		return true
	var sheets = scenario.get("playAreaSheets", null)
	if not (sheets is Dictionary) or sheets.is_empty():
		return true
	var parts := hx.split(".")
	if parts.size() < 3:
		return true
	var box = sheets.get(str(parts[0]), null)
	if not (box is Dictionary):
		return false  # 有范围限定时，未列出的图幅不属于战场
	var hr := int(parts[1])
	var r := int(parts[2])
	var hrr = box.get("hexrow", [0, 99])
	var rr = box.get("row", [0, 99])
	if not (hrr is Array) or hrr.size() < 2 or not (rr is Array) or rr.size() < 2:
		return true
	return hr >= int(hrr[0]) and hr <= int(hrr[1]) and r >= int(rr[0]) and r <= int(rr[1])


## INS-1.11: Allied air strikes only south of the Waal, German ones only north.
## The side of the river comes from `river_regions.json` (see `hex_north_of_waal`).
func air_strike_allowed(side: String, hx: String) -> bool:
	var region := ""
	if rules != null:
		region = str(rules.air_strike_profile(side).get("region", ""))
	match region:
		"south_of_waal":
			return not hex_north_of_waal(hx)
		"north_of_waal":
			return hex_north_of_waal(hx)
	return true


func barrage_max_per_target() -> int:
	return rules.barrage_max_per_target() if rules != null else 0


## INS-1.9/1.10: no LOS, but a friendly unit must be adjacent to the target;
## artillery can self-spot an adjacent target.
func barrage_requires_spotter(_side: String) -> bool:
	return true


func barrage_declaration_required() -> bool:
	return true


## INS-2.5 离图炮兵：剧本文件里带了炮台池（offMapArtilleryPool），这里把口径解析出来。
##
## 默认口径就是规则原文：炮台在 Map E 的 “0” 行，能打 Map E 上 hexrow ≤ range 的格子，
## 第 1–2 回合免观察员、第 3 回合起要观察员。
## 剧本说明可以改这两条：5.5/5.6/5.7 写「can fire anywhere in the play area」，
## 5.9 写「any hex south of A51.XX inclusive」，两者都附了「needs normal spotting」
## （即从第 1 回合起就要观察员）。
func off_map_artillery() -> Array:
	if not (scenario is Dictionary):
		return []
	var pool = scenario.get("offMapArtilleryPool", {})
	if not (pool is Dictionary):
		return []
	var notes := ""
	var raw_notes = scenario.get("offMapArtillery", [])
	if raw_notes is Array:
		for raw in raw_notes:
			notes += " " + str(raw)
	notes = notes.to_lower()
	var region := "map_e_row"
	if notes.contains("anywhere in the play area"):
		region = "any"
	elif notes.contains("south of a51"):
		region = "a_south_51"
	var always_spotter := notes.contains("normal spotting")
	var out: Array = []
	var counters = pool.get("counters", [])
	if not (counters is Array):
		return []
	for raw in counters:
		if not (raw is Dictionary):
			continue
		var uid := str(raw.get("id", ""))
		if uid == "":
			continue
		var arrive = raw.get("turn", 0)
		out.append({
			"id": uid,
			"name": str(raw.get("name", "")),
			"side": str(raw.get("side", "")),
			"turn": int(arrive) if arrive != null else 0,
			"group": str(raw.get("group", "")),
			"region": region,
			"always_spotter": always_spotter,
		})
	return out


## INS-1.7: DG halves attack, defense, movement and barrage; no ZOC/exploit.
func dg_attack_multiplier() -> float:
	return float(rules.dg_effect("attack")) if rules != null else 0.5


func dg_defense_multiplier() -> float:
	return float(rules.dg_effect("defense")) if rules != null else 0.5


func dg_movement_multiplier() -> float:
	return float(rules.dg_effect("movement")) if rules != null else 0.5


func dg_barrage_multiplier() -> float:
	return float(rules.dg_effect("barrage")) if rules != null else 0.5


func dg_has_zoc() -> bool:
	return bool(rules.dg_effect("zoc")) if rules != null else false


func dg_can_exploit() -> bool:
	return bool(rules.dg_effect("exploit")) if rules != null else false


const AIRBORNE_DIVISIONS := [
	"1st British Airborne Division", "82nd US Airborne Division",
	"101st US Airborne Division",
]
const POLISH_AIRBORNE_DIVISION := "1st Polish Airborne Brigade"
const AB_DIV := "1st British Airborne Division"


func _is_airborne(def: Dictionary) -> bool:
	var division := str(def.get("division", ""))
	if AIRBORNE_DIVISIONS.has(division) or division == POLISH_AIRBORNE_DIVISION:
		return true
	# Ground units attached to an airborne division are not airborne: they
	# draw XXX Corps supply, not the division's DZ/LZ.
	if division.begins_with("attached to"):
		return false
	var formation := str(def.get("formation", ""))
	for token in ["Abn", "Para", "Glider", "Pilot", "Airborne", "Airlanding"]:
		if formation.contains(token):
			return true
	return false


## A division may only trace to its own Glider & Div Troops DZ/LZ; the Polish
## brigade may use any division's DZ/LZ (1.8a). 1st Airborne's LZ/DZ is
## German-held at the start of 5.4 (data marks it `captured`); 1.8a's wording is
## "currently occupied", so it comes back online if the Allies take the hex.
func _airborne_dzs_for(def: Dictionary, state = null) -> Array:
	var division := str(def.get("division", ""))
	if division == "82nd US Airborne Division" or division == "101st US Airborne Division":
		var formation_name := "82 Abn Div" if division.begins_with("82") else "101 Abn Div"
		var out: Array = []
		var supply = scenario.get("supply", {})
		if supply is Dictionary:
			for item in supply.get("airborne_dz", []):
				if item is Dictionary \
						and str(item.get("formation", "")) == formation_name \
						and str(item.get("kind", "")) == "LZ/DZ":
					var hx := str(item.get("hex", ""))
					if hx != "":
						out.append(hx)
		if out.is_empty() and state != null:
			# 5.1/5.9/5.10/5.11 的 DZ 是玩家在盘上摆的，剧本数据里没有静态清单。
			# 1.8a 只认师属 Glider & Divisional Troops DZ/LZ，团级 DZ 不是补给源。
			for m in state.dz_markers:
				if str(m.get("division", "")) == division \
						and str(m.get("kind", "")) == "LZ/DZ":
					var mhx := str(m.get("hex", ""))
					if mhx != "":
						out.append(mhx)
		return out
	if division == AB_DIV:
		# 1 空降师只认自己的 Glider & Div Troops LZ/DZ（1.8a）。5.4 这个点在开局
		# 被德军控制，见 on_scenario_start；夺回后按同一份数据自动恢复。
		var out: Array = []
		var supply = scenario.get("supply", {})
		if supply is Dictionary:
			for item in supply.get("airborne_dz", []):
				if not (item is Dictionary):
					continue
				# 精确匹配 "1 Abn Div"；裸 contains("1 Abn") 会误中 "101 Abn Div"。
				if str(item.get("formation", "")) == "1 Abn Div" \
						and str(item.get("kind", "")) == "LZ/DZ":
					var hx := str(item.get("hex", ""))
					if hx != "":
						out.append(hx)
		if out.is_empty() and state != null:
			for m in state.dz_markers:
				if str(m.get("division", "")) == division \
						and str(m.get("kind", "")) == "LZ/DZ":
					var mhx := str(m.get("hex", ""))
					if mhx != "":
						out.append(mhx)
		return out
	if division == POLISH_AIRBORNE_DIVISION:
		return _airborne_dzs(state)
	return []


## 5.4 的固定 DZ/LZ。空降师补给只认自己的 Glider & Div Troops DZ/LZ；
## 波兰旅可认任意师属 DZ/LZ（1.8a）。5.1/5.9/5.10/5.11 的 DZ 由玩家在盘上摆，
## 剧本数据里没有静态清单，改读 `state.dz_markers`。
func _airborne_dzs(state = null) -> Array:
	var out: Array = []
	var supply = scenario.get("supply", {})
	if supply is Dictionary:
		for item in supply.get("airborne_dz", []):
			if item is Dictionary:
				var hx := str(item.get("hex", ""))
				if hx != "" and not out.has(hx):
					out.append(hx)
	if out.is_empty() and state != null:
		for m in state.dz_markers:
			var mhx := str(m.get("hex", ""))
			if mhx == "":
				continue
			# 1.8a：波兰旅可向任一师的 Glider & Div Troops DZ/LZ 追溯；
			# 自己的旅 DZ 与 5.4 静态名单同口径保留。团级 DZ 不算。
			var mkind := str(m.get("kind", ""))
			var mdiv := str(m.get("division", ""))
			if mkind != "LZ/DZ" and mdiv != POLISH_AIRBORNE_DIVISION:
				continue
			if not out.has(mhx):
				out.append(mhx)
	return out


## 1.8b：德军一整池；盟军每个空降师各一池（1 空降师、82 空降师、101 空降师），
## 互不共用；XXX 军补给线内无限。
## 波兰伞兵旅在本作编成里没有任何炮兵（13 个算子全是步兵/反坦克/工兵），
## 计数表里也没有波兰弹药标记，所以不建波兰池——有炮才有池。
## 起始库存与每回合补点按剧本 5.x 原文（scenario json 的 `ammo` 字段，由
## tools/build_ins_ammo.py 从源库 units_ammo.json 的 scenario_stocks 生成）。
func initial_ammo(scenario_data: Dictionary) -> Dictionary:
	var out := {}
	var a = scenario_data.get("ammo", {})
	if not (a is Dictionary) or a.is_empty():
		# 老数据没有 ammo 字段时退回 1.8b 的通用口径（本作 5.x 均已带该字段）。
		return {
			"AMMO-GER": 30,
			"AMMO-1ABN": 8, "AMMO-82": 8, "AMMO-101": 8,
			"AMMO-XXX-UNLIM": -1,
		}
	var gs = a.get("germanStart", 0)
	out["AMMO-GER"] = -1 if gs == null else int(gs)
	if str(a.get("alliedModel", "")) == "single_allied_pool":
		# 5.6：盟军（含场上的伞兵）共用一个池，按回合加点。
		var st = a.get("alliedStart", 0)
		out["AMMO-ALLIED"] = 0 if st == null else int(st)
		return out
	if bool(a.get("xxxUnlimited", true)):
		out["AMMO-XXX-UNLIM"] = -1
	var airborne := ["AMMO-1ABN", "AMMO-82", "AMMO-101"]
	if bool(a.get("airborneUnlimited", false)):
		for pool in airborne:
			out[pool] = -1
		return out
	var total = a.get("airborneStartTotal", null)
	if total != null:
		var tpool := str(a.get("airborneStartTotalPool", ""))
		for pool in airborne:
			out[pool] = 0
		if tpool != "":
			out[tpool] = int(total)
		return out
	var per = int(a.get("airborneStartPerDivision", 0) if a.get("airborneStartPerDivision") != null else 0)
	for pool in airborne:
		out[pool] = per
	return out


## 1.8a：DZ/LZ「被德军占领时不能当补给源」是动态条件，不是剧本里删掉就完事。
## 5.4 的 1 Abn Glider & Div Troops LZ/DZ 开局就被德军占领，这里把它记成
## 德军控制；盟军夺回后 1.8a 的条件不再成立，补给自动恢复。
func on_scenario_start(state) -> void:
	# 剧本声明的开局控制权（如 5.6 阿纳姆路桥北侧桥头 A.49.6 开局盟军控制）。
	# 这里在单位初设之前落控制；若随后有单位初设在同一格，单位侧别会按常规覆盖。
	for item in scenario.get("initialControl", []):
		if not (item is Dictionary):
			continue
		var ihx := str(item.get("hex", ""))
		var iside := str(item.get("side", ""))
		if ihx == "" or iside == "" or not state.hexes.has(ihx):
			continue
		if state.control_of(ihx) == "":
			state.set_control(ihx, iside)
	# 其他胜利点也不能留中立：control_hexes / control_ring 开局统一落到德军，
	# 之后由盘面单位/夺取改写。
	_seed_victory_control(state)
	var supply = scenario.get("supply", {})
	if not (supply is Dictionary):
		return
	for item in supply.get("airborne_dz", []):
		if not (item is Dictionary) or not bool(item.get("captured", false)):
			continue
		var hx := str(item.get("hex", ""))
		if hx != "" and state.hexes.has(hx) and state.control_of(hx) == "":
			state.set_control(hx, "german")


## 1.1/1.8b：每回合开局按剧本给弹药补点（德军掷 APP3、5.6 的盟军固定 +1）。
## `ammo_replenish_turn` 记在 state 上，读档/重入不会重复给。
## 控制权/部队损失都会改变胜利条件判定，缓存必须当场作废
## （回合/阶段号不一定变，不能只靠 compute_vp 的 key）。
func on_control_changed(_state, _hx: String, _side: String) -> void:
	_vp_cache.clear()
	_vp_key = ""


func on_unit_eliminated(_state, _uid: String) -> void:
	_vp_cache.clear()
	_vp_key = ""


## 1.8b：回合补点在该方增援阶段入账。剧本给的 25/30/2… 是开局库存，
## 不替代第 1 回合这一次掷——1.1 的德军回合序列与 1.8b 都没有「从第 2 回合起」，
## 5.9–5.12 还明写「X at start. Roll two dice as per 1.8b」。
func _grant_turn_ammo(state, side: String) -> void:
	var a = scenario.get("ammo", {}) if scenario is Dictionary else {}
	if not (a is Dictionary) or a.is_empty():
		return
	var t := int(state.turn)
	var done: Dictionary = state.ammo_replenish_by_side
	if int(done.get(side, -1)) >= t:
		return
	if side == "german":
		var gp = a.get("germanPerTurn", null)
		if gp is Dictionary and t >= int(gp.get("fromTurn", 1)):
			var gpts := _turn_points(state, gp)
			var label := "APP3" if str(gp.get("table", "")) == "APP3" else "剧本加点"
			if gpts > 0 and int(state.add_ammo("AMMO-GER", gpts)) > 0:
				state.log_event("德军弹药 +%d（%s，第 %d 回合）" % [gpts, label, t])
			done[side] = t
			state.ammo_replenish_by_side = done
			state.ammo_replenish_turn = t
	elif side == "allied":
		var ap = a.get("alliedPerTurn", null)
		if ap is Dictionary and t >= int(ap.get("fromTurn", 1)):
			var apts := _turn_points(state, ap)
			var apool := "AMMO-ALLIED" if str(a.get("alliedModel", "")) == "single_allied_pool" \
				else "AMMO-1ABN"
			if apts > 0 and int(state.add_ammo(apool, apts)) > 0:
				state.log_event("盟军弹药 +%d（%s）" % [apts, apool])
			done[side] = t
			state.ammo_replenish_by_side = done
			state.ammo_replenish_turn = t


func _turn_points(state, spec: Dictionary) -> int:
	if str(spec.get("table", "")) == "APP3":
		var pts := app3_points(int(state.roll_ammo_2d6()))
		var div := int(spec.get("divisor", 1))
		if div > 1:
			pts = int(floor(float(pts) / float(div)))
		return pts
	return int(spec.get("fixed", 0))


## APP3 German Artillery Ammunition Table（2d6）：4 以下 3、5–6 4、7–8 5、
## 9–10 6、11 7、12 8。
func app3_points(total: int) -> int:
	if total <= 4:
		return 3
	if total <= 6:
		return 4
	if total <= 8:
		return 5
	if total <= 10:
		return 6
	if total == 11:
		return 7
	return 8


## 剧本明写「不用弹药空投」时，空投名册不再给「＋弹药」（5.5/5.6）。
func airdrop_ammo_allowed() -> bool:
	var a = scenario.get("ammo", {}) if scenario is Dictionary else {}
	if not (a is Dictionary) or a.is_empty():
		return true
	return bool(a.get("airdropAmmoAllowed", true))


## 2.1 名册逐枚落 DZ；落完一枚自动选中同一 DZ 排的下一枚，便于连续点图。
func airdrop_auto_advance() -> bool:
	return true


## INS 规则原文用「散落」指伞兵/空投落点的散落，不写成「散射」。
func scatter_label() -> String:
	return "散落"


func _supply_config() -> Dictionary:
	var config = scenario.get("supply", {})
	return config if config is Dictionary else {}


## 剧本点名的「不算断补」单位。5.10 的 B43.33 Huissen LW Flak Bty 是德军
## 场外固定炮，不按图内补给迹线判：它不在战场范围内，但仍必须有补给。
func _german_always_supplied_units() -> Array:
	var out: Array = []
	for uid in _supply_config().get("german_always_supplied_units", []):
		out.append(str(uid))
	return out


## INS-1.8a: Germans trace to any Entry Area hex on the west, north or east
## map edge; A is the Allied south edge. Allied airborne trace to DZ/LZ and
## XXX Corps uses Entry Area A plus the 5-hex road trace.
func supply_sources(hexes: Dictionary, side: String, state = null) -> Array:
	var supply := _supply_config()
	if side == "german":
		var out: Array = []
		var named_areas: Array = supply.get("german_entry_areas", [])
		for hx in supply.get("german_sources", []):
			if hexes.has(hx):
				out.append(hx)
		if supply.has("german_sources") and named_areas.is_empty():
			return out
		for letter in entry_areas:
			if not named_areas.is_empty() and not named_areas.has(letter):
				continue
			var area: Dictionary = entry_areas[letter]
			if str(area.get("side", "")) != "german":
				continue
			# 剧本把图外入场区改指到本战场时（5.12 的 L），补给源也跟着走。
			var hs: Array = state.entry_area_hexes(str(letter)) \
					if state != null and state.has_method("entry_area_hexes") \
					else (area.get("hexes", []) as Array)
			for hx in hs:
				if hexes.has(hx) and not out.has(hx):
					out.append(hx)
		return out
	if side != "allied":
		return []
	if supply.has("allied_sources"):
		return supply["allied_sources"].duplicate()
	var out := _xxx_seed_hexes(hexes)
	if not bool(supply.get("allied_uses_xxx_trace", false)) \
			and not bool(supply.get("airborne_out_of_supply", false)) \
			and not bool(supply.get("airborne_uses_xxx_sources", false)):
		for hx in _airborne_dzs():
			if hexes.has(hx) and not out.has(hx):
				out.append(hx)
	return out


func supply_rules_ready(side: String = "") -> bool:
	var supply := _supply_config()
	if side == "german":
		return supply.has("german_sources") or not entry_areas.is_empty()
	if side == "allied":
		if supply.has("allied_sources") or supply.has("xxx_corps_sources"):
			return true
		# 5.12 这类剧本只给 `xxx_corps_entry`，补给源由入场区展开；不能只看
		# 静态 `airdrop` 的 DZ，否则整本剧本会被当成“尚未放置”而全员有补给。
		if entry_areas.has("A") \
				and not (entry_areas["A"].get("hexes", []) as Array).is_empty():
			return true
		return not _airborne_dzs().is_empty() and entry_areas.has("A")
	return false


func has_unit_supply_override() -> bool:
	return true


func supply_map_for(state, side: String) -> Dictionary:
	if side == "german":
		var always := _german_always_supplied_units()
		var map := _german_map(state)
		if always.is_empty():
			return map
		map = map.duplicate()
		for uid in always:
			if state.unit_state.has(uid) and state.is_alive(uid):
				map[str(state.unit_state[uid].get("hex", ""))] = true
		return map
	if side != "allied":
		return {}
	var supply := _supply_config()
	if supply.has("allied_sources"):
		return _allied_trace_map(state, supply["allied_sources"], false)
	var out := _xxx_corps_map(state).duplicate()
	if bool(supply.get("allied_uses_xxx_trace", false)) \
			or bool(supply.get("airborne_out_of_supply", false)):
		return out
	var airborne_map := _airborne_map(state)
	if bool(supply.get("airborne_uses_xxx_sources", false)):
		airborne_map = _allied_trace_map(state, _xxx_seed_hexes(state.hexes), false)
	out.merge(airborne_map)
	return out


func supply_sources_with_state(hexes: Dictionary, side: String, state) -> Array:
	return supply_sources(hexes, side, state)


func _german_map(state) -> Dictionary:
	var cache = state.get("_supply_cache")
	var key := "ins_ger:%d" % _bridge_state_sig(state)
	if cache is Dictionary and cache.has(key):
		return cache[key]
	var map := _bfs_supply(state, "german", supply_sources(state.hexes, "german", state))
	if cache is Dictionary:
		cache[key] = map
	return map


## Core calls this per unit when a work distinguishes airborne DZ trace from
## the XXX Corps road trace. A supplied XXX unit within 3 hexes of an airborne
## unit opens the XXX trace to that division (1.8a link-up).
var _linked_divisions: Dictionary = {}


## 会师会改变全师此后的补给源和炮兵弹药，无法从当前单位间距推断。
func capture_work_state() -> Dictionary:
	return {"linked_divisions": _linked_divisions.duplicate()}


func restore_work_state(snap: Dictionary) -> void:
	_linked_divisions = (snap.get("linked_divisions", {}) as Dictionary).duplicate()


## 1.8：XXX 军突破到某空降师后，该师「as well」改按 XXX 线追溯补给。判定
## 时点是「任一有补给的 XXX 军单位开始移动阶段时，与该师任一单位相距 ≤3 格」，
## 成立一次即长期有效（原文 Once … must then begin to follow）。
func on_phase_begin(state, side: String, phase_id: String) -> void:
	if phase_id == "reinforcement":
		_grant_turn_ammo(state, side)
	# 4.0：此时内核已完成补给检查。将两项事实一起记账，撤回也随局面还原。
	if phase_id == "supply" and side == "allied" and state.turn == int(scenario["lastTurn"]) \
			and _scenario_objectives().is_empty() and not state.vp_ledger.has(CAMPAIGN_SUPPLY):
		state.vp_ledger[CAMPAIGN_SUPPLY] = _arnhem_supply(state)
		_vp_key = ""
	if side != "allied" or phase_id != "movement":
		return
	var xxx := _xxx_corps_map(state)
	var xxx_hexes: Array = []
	var airborne: Array = []
	for uid in state.unit_state:
		if not state.is_alive(uid) or state.unit_side(uid) != "allied":
			continue
		var d: Dictionary = state.unit_def(uid)
		var hx := str(state.unit_state[uid].get("hex", ""))
		var caps: Array = d.get("capabilities", [])
		if not caps.has("xxx_corps_boundary"):
			if _is_airborne(d):
				airborne.append([str(d.get("division", "")), hx])
			continue
		# 2.2：配属装甲只在解放前属于 XXX 军；解放后已归空降师，
		# 不再作为 1.8a「supplied XXX Corps unit」触发会师。
		if caps.has("assigned_to_us_airborne") \
				and state.released_divisions.has(str(d.get("division", ""))):
			continue
		if xxx.has(hx):
			xxx_hexes.append(hx)
	for xhx in xxx_hexes:
		for pair in airborne:
			var div := str(pair[0])
			if div == "" or _linked_divisions.has(div):
				continue
			if HexGridScript.distance(str(xhx), str(pair[1])) <= 3:
				_linked_divisions[div] = true


func unit_in_supply(state, uid: String) -> bool:
	if not state.unit_state.has(uid) or not state.unit_defs.has(uid):
		return false
	var hx := str(state.unit_state[uid].get("hex", ""))
	var side := str(state.unit_side(uid))
	if side != "allied":
		if _german_always_supplied_units().has(uid):
			return true
		return _german_map(state).has(hx)
	return _allied_unit_supply_map(state, uid).has(hx)


## 共用规则追溯图，避免 AI 把另一编制的 DZ 当成本单位的补给源。
## 无 uid 时供 AI 评估 XXX 军走廊。返回缓存的只读引用。
func ai_supply_map(state, side: String, uid := "") -> Dictionary:
	if side != "allied":
		return state.supply_map(side)
	if uid == "" and str(scenario.get("scenarioId", "")) != "5.12":
		return state.supply_map(side)
	return _allied_unit_supply_map(state, uid)


func _allied_unit_supply_map(state, uid: String) -> Dictionary:
	var supply := _supply_config()
	if supply.has("allied_sources"):
		return _allied_trace_map(state, supply["allied_sources"], false)
	if uid == "" or bool(supply.get("allied_uses_xxx_trace", false)):
		return _xxx_corps_map(state)
	var airborne := _is_airborne(state.unit_def(uid))
	if airborne:
		if bool(supply.get("airborne_out_of_supply", false)):
			return {}
		if bool(supply.get("airborne_uses_xxx_sources", false)):
			return _allied_trace_map(state, _xxx_seed_hexes(state.hexes), false)
		var div := str(state.unit_def(uid).get("division", ""))
		# 口径（2026-12-09）：会师那一刻起这个师就「不再接 DZ 补给」。
		# 之后哪怕 XXX 线断了，也不能回头吃 DZ/LZ —— 只能按 XXX 线判，
		# 断了就是 OOS。
		if _linked_divisions.has(div):
			return _xxx_corps_map(state)
		var own_dzs := _airborne_dzs_for(state.unit_def(uid), state)
		if not own_dzs.is_empty():
			return _airborne_map_for(state, own_dzs)
		# 1.8：只有 XXX 军真的突破到该师（见 on_phase_begin 的快照），
		# 这个师才「as well」改按 XXX 线追溯；突破之前只能吃自家 DZ/LZ。
		return {}
	return _xxx_corps_map(state)


func _supply_base_cache(state) -> Dictionary:
	var key := "%s:%d" % [str(state.weather), _bridge_state_sig(state)]
	var cached = _supply_base_caches.get(key)
	if cached != null:
		return cached
	if _supply_base_caches.size() >= 6:
		_supply_base_caches.clear()
	var fresh := {}
	_supply_base_caches[key] = fresh
	return fresh


func _supply_edge_passable(state, side: String, a: String, b: String, base_ok: Dictionary) -> bool:
	# 1.8a（Allied Airborne / XXX Corps 两段均写 cannot）+ 勘误 15：
	# “Allied supply cannot be traced across a wired bridge that has not been
	# ‘checked’ yet.” 盟军任何补给迹线都不能跨 Prepared 桥；德军不受此限。
	if side == "allied" and state.prepared_bridge_at_edge(a, b):
		return false
	# 无工兵作业时，can_enter_for_zoc 的格边判定与阵营无关：基础通行结果
	# 按格边缓存一次，两个阵营共用。
	if state.engineer_works.is_empty():
		var brow = base_ok.get(a)
		if brow != null and brow.has(b):
			return bool(brow[b])
		var base_passable: bool = state.can_enter_for_zoc("", a, b, "allied", false)
		if brow == null:
			brow = {}
			base_ok[a] = brow
		brow[b] = base_passable
		return base_passable
	return state.can_enter_for_zoc("", a, b, side, false)


## 补给格边通行缓存：原来存在 state._supply_cache，每次移动 invalidate_zoc
## 清空后都要对全图重算 can_enter_for_zoc（5.4 一次 300ms+）。这里按
## 阵营/天气/桥状态缓存，单位移动不会让它失效；只在实际 BFS 走到该格边时才计算。
func _supply_edge_cache(state, side: String) -> Dictionary:
	var key := "%s:%s:%d" % [side, str(state.weather), _bridge_state_sig(state)]
	var cached = _supply_edge_caches.get(key)
	if cached != null:
		return cached
	if _supply_edge_caches.size() >= 6:
		_supply_edge_caches.clear()
	var fresh := {}
	_supply_edge_caches[key] = fresh
	return fresh


func _supply_edge_cached(state, side: String, a: String, b: String, edge_ok: Dictionary, base_ok: Dictionary) -> bool:
	var row = edge_ok.get(a)
	if row != null and row.has(b):
		return bool(row[b])
	var passable := _supply_edge_passable(state, side, a, b, base_ok)
	if row == null:
		row = {}
		edge_ok[a] = row
	row[b] = passable
	return passable


func _bfs_supply(state, side: String, sources: Array, dz_sources: bool = false) -> Dictionary:
	var reachable := {}
	var queue: Array = []
	var enemy: String = state.other_side(side)
	var ezoc: Dictionary = state.zoc_hexes(enemy)
	var zoc_blocks: bool = state.series == null or state.series.zoc_blocks_supply()
	var edge_ok := _supply_edge_cache(state, side)
	var base_ok := _supply_base_cache(state)
	var has_engineer_ferries: bool = not state.engineer_works.is_empty()
	var nb_list = state._nb_list
	var hexes: Dictionary = state.hexes
	var blocked := {}
	var friendly := {}
	for uid in state.unit_state:
		if not state.is_alive(uid):
			continue
		var uhx := str(state.unit_state[uid].get("hex", ""))
		if state.unit_side(uid) == side:
			friendly[uhx] = true
		else:
			blocked[uhx] = true
	for s in sources:
		if not hexes.has(s) or blocked.has(s):
			continue
		if not in_play_area(s) or (zoc_blocks and ezoc.has(s) and not friendly.has(s)):
			continue
		# 1.8a：DZ/LZ 被德军占领时不能作补给源。「占领」用控制权表示（有德军
		# 单位时上面已按 blocked 拦掉），盟军夺回后这一格会自动恢复。
		var ctl := str(state.control.get(s, ""))
		if dz_sources and ctl != "" and ctl != side:
			continue
		reachable[s] = true
		queue.append(s)
	var head := 0
	while head < queue.size():
		var cur: String = queue[head]
		head += 1
		var nbs: Array = nb_list.get(cur, [])
		for nb in nbs:
			var nk := str(nb)
			if reachable.has(nk) or not hexes.has(nk):
				continue
			if blocked.has(nk):
				continue
			if zoc_blocks and ezoc.has(nk) and not friendly.has(nk):
				continue
			if not _supply_edge_cached(state, side, cur, nk, edge_ok, base_ok):
				continue
			reachable[nk] = true
			queue.append(nk)
		# 9 条印刷渡口是“两格中心连线”，不在 _nb_list 里；4 条相邻渡口虽在
		# 邻接表里，但格边 token 是 sea_line。两条路径都要显式加入，否则德军/
		# 空降师的补给迹线会看着河岸过不去。
		for ferry_to in supply_links(state, cur):
			var fk := str(ferry_to)
			if fk == "" or reachable.has(fk) or not hexes.has(fk) or nbs.has(fk):
				continue
			if blocked.has(fk):
				continue
			if zoc_blocks and ezoc.has(fk) and not friendly.has(fk):
				continue
			if not _supply_edge_cached(state, side, cur, fk, edge_ok, base_ok):
				continue
			reachable[fk] = true
			queue.append(fk)
		if has_engineer_ferries:
			# 1.15b：工兵跨整格渡口也计入补给迹线，但只给渡口所属一方用，且
			# 要求工兵仍在渡口格（动态条件，不进上面的静态缓存）。
			for ferry_to in state.engineer_ferry_links(cur, side):
				var ef := str(ferry_to)
				if ef == "" or reachable.has(ef) or not hexes.has(ef) or nbs.has(ef):
					continue
				if blocked.has(ef):
					continue
				if zoc_blocks and ezoc.has(ef) and not friendly.has(ef):
					continue
				if not _supply_edge_cached(state, side, cur, ef, edge_ok, base_ok):
					continue
				reachable[ef] = true
				queue.append(ef)
	return reachable


func _airborne_map(state) -> Dictionary:
	var cache = state.get("_supply_cache")
	var key := "ins_air:%d" % _bridge_state_sig(state)
	if cache is Dictionary and cache.has(key):
		return cache[key]
	var map := _bfs_supply(state, "allied", _airborne_dzs(state), true)
	if cache is Dictionary:
		cache[key] = map
	return map


## Per-division DZ map: 82/101 may not use each other's landing zones, and
## 1st Airborne has none in 5.4 (its LZ/DZ is German-held).
func _airborne_map_for(state, dzs: Array) -> Dictionary:
	return _allied_trace_map(state, dzs, true)


func _allied_trace_map(state, sources: Array, dz_sources: bool) -> Dictionary:
	var key := "ins_allied_%s_%s:%d" % [str(dz_sources), "_".join(sources), _bridge_state_sig(state)]
	var cache = state.get("_supply_cache")
	if cache is Dictionary and cache.has(key):
		return cache[key]
	var map := _bfs_supply(state, "allied", sources, dz_sources)
	if cache is Dictionary:
		cache[key] = map
	return map


## 桥、工兵桥会直接改格边通行与 railhead 路网；测试和热重载也可能直接改
## `bridges` / `engineer_works`。补给图缓存键统一带这份签名，标记变化即重算。
func _bridge_state_sig(state) -> int:
	return hash(state.bridges) * 31 + hash(state.engineer_works)


## 1.8a / 1.14 / 1.16：XXX Corps 指定补给路线不能跨 Prepared Bridge，不能走
## 轻桥（light bridge），也不能用渡口（ferry）。普通格边上的桥梁标记不算。
func _xxx_supply_edge_blocked(state, a: String, b: String) -> bool:
	_ensure_edge_caches(state)
	return _xxx_edge_blocked_cached(state, a, b)


## 调用方已确保 `_ensure_edge_caches` 时用这个，省掉每条格边一次桥签名哈希。
func _xxx_edge_blocked_cached(state, a: String, b: String) -> bool:
	var row = _xxx_edge_blocked_cache.get(a)
	if row != null and row.has(b):
		return bool(row[b])
	var blocked := _xxx_supply_edge_blocked_uncached(state, a, b)
	if row == null:
		row = {}
		_xxx_edge_blocked_cache[a] = row
	row[b] = blocked
	return blocked


func _xxx_supply_edge_blocked_uncached(state, a: String, b: String) -> bool:
	if is_ferry_crossing(state, a, b):
		return true
	var work: Dictionary = state.engineer_work_for(a, b)
	if not work.is_empty():
		return str(work.get("kind", "")) != "bridge"
	var edge: String = state.edge_kind(a, b).to_lower()
	if edge.contains("ferry") or edge.contains("light_bridge"):
		return true
	if state.prepared_bridge_at_edge(a, b) or state.bridge_blocks_move(a, b):
		return true
	# 12.1a：无桥河流格边不可作为连续补给路径；有桥的 river_bridge 仍可通行。
	if edge.contains("river") and not edge.contains("bridge"):
		return true
	return edge.contains("sea") and not edge.contains("bridge") \
		and state.road_kind(a, b) not in ["Road", "Track"]


## 1.8a XXX Corps: from Entry Area A, a path of <=5 hexes (any terrain,
## including prohibited) to a road that follows road hexes back to A. No light
## bridges or ferries; Prepared Bridges are excluded too (see
## `_xxx_supply_edge_blocked`, which reads the live bridge marker state).
## 1.15c：工兵桥「Such a bridge is assumed to connect the roads on both banks」，
## 并且「qualify for XXX Corps Supply Trace purposes」。地图数据里的 road_nb 是死的，
## 所以把建成的工兵桥（engineer_works 里的 bridge）当一条额外的路，接两端的路网。
func _ensure_edge_caches(state) -> void:
	var sig := _bridge_state_sig(state)
	if sig == _edge_cache_sig:
		return
	_edge_cache_sig = sig
	_xxx_edge_blocked_cache.clear()
	_road_nb_cache.clear()


func _road_nbs(state, hx: String) -> Array:
	_ensure_edge_caches(state)
	return _road_nbs_cached(state, hx)


## 调用方已确保 `_ensure_edge_caches` 时用这个，省掉每个格一次桥签名哈希。
func _road_nbs_cached(state, hx: String) -> Array:
	if _road_nb_cache.has(hx):
		return _road_nb_cache[hx]
	var out: Array = []
	var base: Array = (state.hexes.get(hx, {}) as Dictionary).get("road_nb", [])
	for nb in base:
		out.append(str(nb))
	if not state.engineer_works.is_empty():
		for w in state.engineer_works:
			if str(w.get("kind", "")) != "bridge":
				continue
			for sp in (w.get("spans", []) as Array):
				var a := str(sp[0])
				var b := str(sp[1])
				if a == hx and not out.has(b):
					out.append(b)
				elif b == hx and not out.has(a):
					out.append(a)
	_road_nb_cache[hx] = out
	return out


## 剧本自带的 XXX 补给起点：5.5–5.11 给的是具体格（A42.14 / C48.07 / E36.17 /
## 5.9 的 34.xx 沿路格），不是入场区 A。数据里写成 `supply.xxx_corps_sources`；
## 没有时退回入场区 A（5.4 口径）。
func _xxx_seed_hexes(hexes: Dictionary) -> Array:
	var supply := _supply_config()
	if supply.has("xxx_corps_sources"):
		return (supply["xxx_corps_sources"] as Array).filter(func(hx): return hexes.has(hx))
	var entry := str(supply.get("xxx_corps_entry", "A"))
	var area: Dictionary = entry_areas.get(entry, {})
	return (area.get("hexes", []) as Array).filter(func(hx): return hexes.has(hx))


## 1.8a XXX Corps 的动态口径：谁挡路、谁在敌 ZOC 里能通、战场范围、
## 离路最多几格。road map 与 full map 都从这一份取，避免重复扫 383 个算子。
func _xxx_context(state) -> Dictionary:
	var max_offroad := int(scenario.get("supply", {}).get(
		"xxx_corps_max_hexes_to_road", rules.xxx_corps_max_hexes_to_road())) \
		if scenario.get("supply", {}) is Dictionary else rules.xxx_corps_max_hexes_to_road()
	var within_play_area := scenario.get("playAreaSheets", {}) is Dictionary
	var blocked := {}
	var friendly := {}
	for uid in state.unit_state:
		if not state.is_alive(uid):
			continue
		var uhx := str(state.unit_state[uid].get("hex", ""))
		if state.unit_side(uid) == "allied":
			friendly[uhx] = true
		else:
			blocked[uhx] = true
	return {
		"blocked": blocked, "friendly": friendly, "ezoc": state.zoc_hexes("german"),
		"within": within_play_area, "max_offroad": max_offroad,
	}


func _xxx_starts_key(starts: Array) -> String:
	var parts: Array = []
	for hx in starts:
		parts.append(str(hx))
	parts.sort()
	return "|".join(parts)


## A 入口（或剧本给的 XXX 起点）沿道路连成的 railhead 网；不含离路 5 格的
## 外圈。补给图层仍要全图，但「某格通不通」只需这张路网加目标附近 5 格。
func _xxx_road_map(state, starts_override = null, ctx: Dictionary = {}) -> Dictionary:
	var cache = state.get("_supply_cache")
	var starts: Array = _xxx_seed_hexes(state.hexes) if starts_override == null else starts_override
	var key := "ins_xxx_road:%d" % _bridge_state_sig(state) if starts_override == null \
		else "ins_xxx_road:%d:%s" % [_bridge_state_sig(state), _xxx_starts_key(starts)]
	if cache is Dictionary and cache.has(key):
		var cached: Dictionary = cache[key]
		return cached
	if ctx.is_empty():
		ctx = _xxx_context(state)
	var blocked: Dictionary = ctx["blocked"]
	var friendly: Dictionary = ctx["friendly"]
	var ezoc: Dictionary = ctx["ezoc"]
	var within_play_area: bool = bool(ctx["within"])
	_ensure_edge_caches(state)
	var road_component := {}
	var sources := {}
	var queue: Array = []
	for hx in starts:
		if not state.hexes.has(hx) or (within_play_area and not in_play_area(hx)) or blocked.has(hx) \
				or (ezoc.has(hx) and not friendly.has(hx)):
			continue
		sources[hx] = true
		# Seed the road network from A and from roads immediately adjacent to A.
		if not _road_nbs_cached(state, str(hx)).is_empty():
			road_component[hx] = true
			queue.append(hx)
		else:
			for nb in state._nb_list.get(str(hx), []):
				if state.hexes.has(nb) and (not within_play_area or in_play_area(nb)) and not blocked.has(nb) \
						and (not ezoc.has(nb) or friendly.has(nb)) \
						and not _xxx_edge_blocked_cached(state, hx, nb) \
						and not _road_nbs_cached(state, str(nb)).is_empty():
					road_component[nb] = true
					queue.append(nb)
	var qhead := 0
	while qhead < queue.size():
		var cur: String = queue[qhead]
		qhead += 1
		for nb in _road_nbs_cached(state, cur):
			if road_component.has(nb) or not state.hexes.has(nb) or (within_play_area and not in_play_area(nb)):
				continue
			if blocked.has(nb):
				continue
			if ezoc.has(nb) and not friendly.has(nb):
				continue
			if _xxx_edge_blocked_cached(state, cur, nb):
				continue
			road_component[nb] = true
			queue.append(nb)
	var out := road_component.duplicate()
	out.merge(sources)
	if cache is Dictionary:
		cache[key] = out
	return out


## 在允许追溯的道路图上找一条恢复 XXX 补给的候选线。整条线一起看，
## 即使同时存在两个路障，也不会因单独消灭任一单位都不能通补而放弃。
func ai_corridor_cuts(state: GameState, objectives: Array, press := false) -> Dictionary:
	var trace := _xxx_corps_map(state)
	var ctx := _xxx_context(state)
	var road := _xxx_road_map(state, null, ctx)
	var connected := objectives.any(func(h): return trace.has(h))
	var watching := road.keys().any(func(h): return ctx.friendly.has(h) and ctx.ezoc.has(h))
	# 先头可能已离开公路。只将规则允许步行追溯到的路段列为候选终点。
	var ends := {}
	for h in objectives:
		ends[h] = true
	if objectives.size()==1 and (not connected or watching):
		var frontier := objectives.duplicate()
		var seen := ends.duplicate()
		_ensure_edge_caches(state)
		for depth in int(ctx.max_offroad):
			var following := []
			for pos in frontier:
				for nb in state._nb_list.get(pos,[]):
					if seen.has(nb) or not in_play_area(nb) or ctx.blocked.has(nb):
						continue
					if (ctx.ezoc.has(nb) and not ctx.friendly.has(nb)) or _xxx_edge_blocked_cached(state,pos,nb):
						continue
					seen[nb] = true
					following.append(nb)
					if not _road_nbs_cached(state,nb).is_empty():
						ends[nb] = true
			frontier = following
	if connected and not watching:
		return {}
	_ensure_edge_caches(state)
	var open: Array = []
	var cost := {}
	var prev := {}
	# 从已通的道路网出发。若入场口也被卡住，从补给源本身开始。
	for h in _xxx_seed_hexes(state.hexes):
		if not state.hexes.has(h) or not in_play_area(h):
			continue
		var penalty := _ai_road_penalty(ctx, h, state, press)
		cost[h] = penalty
		state._heap_push(open, [penalty, h])
	if not watching:
		for h in road:
			if not cost.has(h):
				cost[h] = 0
				state._heap_push(open, [0, h])
	while not open.is_empty():
		var node := state._heap_pop(open)
		var hx := str(node[1])
		if node[0] != cost[hx]:
			continue
		if ends.has(hx):
			var cuts := {}
			while hx != "":
				if ctx.blocked.has(hx):
					cuts[hx] = "clear"
				elif ctx.ezoc.has(hx):
					cuts[hx] = "cover" if ctx.friendly.has(hx) else "screen"
				hx = str(prev.get(hx, ""))
			return cuts
		for nb in _road_nbs_cached(state, hx):
			if not in_play_area(nb) or _xxx_edge_blocked_cached(state, hx, nb):
				continue
			if connected and not road.has(nb):
				continue
			var d := int(node[0]) + 1 + _ai_road_penalty(ctx, nb, state, press)
			if d < int(cost.get(nb, 999999)):
				cost[nb] = d
				prev[nb] = hx
				state._heap_push(open, [d, nb])
	return {}


func _ai_road_penalty(ctx: Dictionary, hx: String, state: GameState, press: bool) -> int:
	# 以额外道路格数衡量分兵代价。急进时优先用小部队监视，避免卷入强攻。
	if ctx.blocked.has(hx):
		var effort := ceili(state.estimated_defense(hx) * clampf(4.0-state.defender_shift(hx),1.0,5.0))
		return (16 if press else 8) + mini(24,effort)
	if ctx.ezoc.has(hx) and not ctx.friendly.has(hx):
		return 3 if press else 5
	return 0


## 目标不在路网上时，从目标往外走最多 max_offroad 格，看能否碰到任一
## railhead。与「从整张路网往外铺 5 格」等价，但只搜目标周围一小片。
func _xxx_target_reaches_road(state, target: String, road: Dictionary, ctx: Dictionary) -> bool:
	if not state.hexes.has(target):
		return false
	var blocked: Dictionary = ctx["blocked"]
	var friendly: Dictionary = ctx["friendly"]
	var ezoc: Dictionary = ctx["ezoc"]
	var within_play_area: bool = bool(ctx["within"])
	var seen := {target: true}
	var frontier: Array = [target]
	_ensure_edge_caches(state)
	for _depth in int(ctx["max_offroad"]):
		var nxt: Array = []
		for cur in frontier:
			for nb in state._nb_list.get(str(cur), []):
				if seen.has(nb) or not state.hexes.has(nb) or (within_play_area and not in_play_area(nb)):
					continue
				if blocked.has(nb):
					continue
				if ezoc.has(nb) and not friendly.has(nb):
					continue
				if _xxx_edge_blocked_cached(state, str(cur), nb):
					continue
				if road.has(nb):
					return true
				seen[nb] = true
				nxt.append(nb)
		frontier = nxt
	return false


func _xxx_corps_map(state, starts_override = null, target: String = "") -> Dictionary:
	var cache = state.get("_supply_cache")
	var ctx := _xxx_context(state)
	var road := _xxx_road_map(state, starts_override, ctx)
	# 只要判一格通不通（胜利条件/逐回合记账）时，别铺整张 5 格外圈。
	if target != "":
		var hit := road.duplicate()
		if hit.has(target):
			return hit
		if _xxx_target_reaches_road(state, target, road, ctx):
			hit[target] = true
		return hit
	var key := "ins_xxx:%d" % _bridge_state_sig(state) if starts_override == null \
		else "ins_xxx:%d:%s" % [_bridge_state_sig(state), _xxx_starts_key(starts_override)]
	if cache is Dictionary and cache.has(key):
		var cached: Dictionary = cache[key]
		return cached
	var blocked: Dictionary = ctx["blocked"]
	var friendly: Dictionary = ctx["friendly"]
	var ezoc: Dictionary = ctx["ezoc"]
	var within_play_area: bool = bool(ctx["within"])
	var out := road.duplicate()
	# Every road hex in the A-connected component is a legal railhead; a unit
	# may trace up to five hexes through any terrain to one of them.
	var frontier: Array = []
	for hx in road:
		var h: Dictionary = state.hexes.get(hx, {})
		if (h.get("road_nb", []) as Array).size() > 0:
			frontier.append(hx)
	var seen := road.duplicate()
	_ensure_edge_caches(state)
	for _depth in int(ctx["max_offroad"]):
		var nxt: Array = []
		for cur in frontier:
			for nb in state._nb_list.get(str(cur), []):
				if seen.has(nb) or not state.hexes.has(nb) or (within_play_area and not in_play_area(nb)):
					continue
				if blocked.has(nb):
					continue
				if ezoc.has(nb) and not friendly.has(nb):
					continue
				if _xxx_edge_blocked_cached(state, str(cur), nb):
					continue
				seen[nb] = true
				out[nb] = true
				nxt.append(nb)
		frontier = nxt
	if cache is Dictionary:
		cache[key] = out
	return out


## 2.1d 散落落点：方向骰取 Scatter Diagram 方位，距离骰 /2 取整。
## 只算落点，不动棋子；滑翔机修正和损失判定由调用方接着做。
func air_drop_scatter_hex(state, dz_hex: String, dir_roll: int, dist_roll: int) -> Dictionary:
	if not state.hexes.has(dz_hex):
		return {"ok": false, "reason": "DZ 无效"}
	var direction: String = rules.air_drop_direction(dir_roll)
	var steps: int = int(rules.air_drop_scatter(true, dist_roll))
	var landing := dz_hex
	var off_map := false
	for _i in steps:
		var nxt := HexGridScript.neighbor_key(landing, direction)
		if nxt == "" or not state.hexes.has(nxt) or _is_off_map_hex(state, nxt):
			off_map = true
			break
		landing = nxt
	return {"ok": true, "landing": landing, "off_map": off_map,
		"direction": direction, "steps": steps}


## 出图格（剧本离图用的虚拟格）不在盘面地图上：散落走进去算「出图」，
## 落点保留在最后一个真图格（也就是出图一侧的地图边缘格）。
func _is_off_map_hex(state, hx: String) -> bool:
	return state.has_method("is_exit_hex") and bool(state.is_exit_hex(hx))


## 2.1g：弹药点散落。距离是 2d6 求和，直接当格数（不是单位散落的距离骰 /2）。
func air_drop_ammo_scatter(state, dz_hex: String, dir_roll: int, distance: int) -> Dictionary:
	if not state.hexes.has(dz_hex):
		return {"ok": false, "reason": "DZ 无效"}
	var direction: String = rules.air_drop_direction(dir_roll)
	var landing := dz_hex
	var off_map := false
	for _i in max(distance, 0):
		var nxt := HexGridScript.neighbor_key(landing, direction)
		if nxt == "" or not state.hexes.has(nxt) or _is_off_map_hex(state, nxt):
			off_map = true
			break
		landing = nxt
	return {"ok": true, "landing": landing, "off_map": off_map,
		"direction": direction, "steps": distance}


## 2.1g：弹药点归哪个池子（按落点最近友军所属部队）。
## 一个空降师一池（1 空降师 / 82 / 101），互不共用；5.6 这类剧本把盟军收成一个池。
## 波兰旅没有炮兵也没有弹药标记，所以不给池（空投到它头上的弹药点没有去处）。
func ammo_pool_for_division(division: String) -> String:
	# 波兰旅没炮兵也没弹药标记，任何剧本口径下都不归池（5.6 合并盟军池也不收）。
	if division.contains("Polish"):
		return ""
	var a = scenario.get("ammo", {}) if scenario is Dictionary else {}
	if a is Dictionary and str(a.get("alliedModel", "")) == "single_allied_pool":
		if not division.contains("XXX"):
			return "AMMO-ALLIED"
	if division.contains("1st British Airborne"):
		return "AMMO-1ABN"
	if division.contains("82nd US Airborne"):
		return "AMMO-82"
	if division.contains("101st US Airborne"):
		return "AMMO-101"
	if division.contains("XXX"):
		return "AMMO-XXX-UNLIM"
	return ""


## 口径（2026-12-09）：空降兵会师后不再接 DZ 补给——补给断了也不能用 DZ
## 的弹药。会师后的空降炮兵只有一条合法弹药来源：自己沿 XXX 线追溯（那时
## `ammo_unlimited_for` 为真、不扣点）；追溯不到就禁止开火，DZ 池不再兜底。
func ammo_forbidden_for(state, uid: String) -> bool:
	if not state.unit_state.has(uid) or not state.unit_defs.has(uid):
		return false
	if str(state.unit_side(uid)) != "allied":
		return false
	var d: Dictionary = state.unit_def(uid)
	if d.get("ammo_required", false) != true:
		return false
	if not _is_airborne(d):
		return false
	if not _linked_divisions.has(str(d.get("division", ""))):
		return false
	var hx := str(state.unit_state[uid].get("hex", ""))
	return hx == "" or not _xxx_corps_map(state).has(hx)


## 1.8b：「Artillery that can trace using the XXX Corps Supply Trace have an
## unlimited amount of ammo and do not need to expend Ammo Points」——会师后
## 空降师的炮接上 XXX 线就等于接进了那个无限池：只要这一格真的能沿 XXX 线
## 追溯，就不扣点；没接上（或断补）才回落到库存弹。
func ammo_unlimited_for(state, uid: String) -> bool:
	# 离图炮兵/未上场的单位可能不在 unit_state 里，一律按池子算。
	if not state.unit_state.has(uid) or not state.unit_defs.has(uid):
		return false
	if str(state.unit_side(uid)) != "allied":
		return false
	var d: Dictionary = state.unit_def(uid)
	if d.get("ammo_required", false) != true:
		return false
	# 1.8a：断补标记还在时，不耗弹药的炮兵不能开火。
	if bool(state.unit_state[uid].get("oos", false)):
		return false
	var hx := str(state.unit_state[uid].get("hex", ""))
	if _is_airborne(d):
		# 会师之前只能吃自家 DZ/LZ，仍按师属池子；会师（1.8）之后这一门炮
		# 必须自己能沿 XXX 线追溯，才算连上无限池。
		if not _linked_divisions.has(str(d.get("division", ""))):
			return false
	return hx != "" and _xxx_corps_map(state).has(hx)


## 2.1h：1ABN 的滑翔点第一次动用时（单位落地或投弹药点都算），全师 Pilot 免费到场
## （只给一次）。落在 1ABN 的滑翔 DZ/LZ 或其邻格，按堆叠上限贪心放。
func on_glider_landed(state, marker_id: String) -> Dictionary:
	var mark := {}
	for m in state.dz_markers:
		if str(m.get("id", "")) == marker_id:
			mark = m
			break
	if mark.is_empty():
		return {}
	var div := str(mark.get("division", ""))
	if div != AB_DIV:
		return {}
	if state.pilots_released.has(div):
		return {}
	var pilots: Array = []
	for x in state.unit_defs:
		var d: Dictionary = state.unit_defs[x]
		if not (d.get("capabilities", []) as Array).has("pilot_free_arrival"):
			continue
		if str(d.get("division", "")) != AB_DIV:
			continue
		if state.is_alive(x) or state.air_done.has(x):
			continue
		pilots.append(x)
	if pilots.is_empty():
		return {}
	var dz := _ab_dz_hex(state)
	if dz == "":
		return {}
	state.pilots_released[div] = true
	var spots: Array = [dz]
	for nb in HexGridScript.neighbors(dz):
		if state.hexes.has(nb):
			spots.append(nb)
	# 2.1h 原文是「simply place them」：到场后的落点由玩家自己选，
	# 这里只登记待放清单（1ABN 滑翔 DZ/LZ 或其邻格），不替玩家摆。
	state.air_pilot_pending = {
		"marker": marker_id,
		"hex": dz,
		"options": spots,
		"uids": pilots,
		"placed": [],
	}
	return {"pending": true, "pilots": pilots, "options": spots, "hex": dz}


## 1.8a + 2.3：断补单位不能发起攻击（原文是禁止，不是攻击力减半，靠
## 攻击力 0 落到「低于最左列」会变成攻击方白丢一步）；配属美空降师的
## 3 个装甲营，解放前不能攻击/突袭，解放后须在本师空降单位 10 格内才可攻击。
func unit_may_attack(state, uid: String) -> bool:
	if state.is_oos(uid):
		return false
	var d: Dictionary = state.unit_def(uid)
	if not (d.get("capabilities", []) as Array).has("assigned_to_us_airborne"):
		return true
	var div := str(d.get("division", ""))
	if not state.released_divisions.has(div):
		return false
	var hx := str(state.unit_state.get(uid, {}).get("hex", ""))
	if hx == "":
		return false
	var nearest := _nearest_airborne_dist(state, div, hx)
	# 9999 = 本师已无空降单位可作锚点，规则没有可移动目标，不拦截。
	return nearest <= 10 or nearest >= 9999


## 2.2：第 30 军单位（含未解放的配属装甲）不得移动出界；线格与马斯河以北合法。
## 2.3：解放后的装甲营须在自家空降师 10 格内，否则只能朝最近的本师空降单位移动。
func move_block_reason(state, uid: String, hx: String) -> String:
	if not in_play_area(hx):
		return "超出本剧本战场范围"
	if unit_bound_by_xxx_boundary(state, uid) and not xxx_corps_hex_allowed(state, hx):
		return "第 30 军不得越出 XXX Corps 边界"
	var origin := str(state.unit_state.get(uid, {}).get("hex", ""))
	if not move_step_allowed(state, uid, origin, hx):
		return "配属装甲营须在本师空降单位 10 格内"
	return ""


func move_step_allowed(state, uid: String, from_hx: String, to_hx: String) -> bool:
	# 2.2：第 30 军单位不得从界内踏出边界，路径的中间格/路过格也受约束；
# 空降师/旅 DZ/LZ 例外（见 xxx_corps_hex_allowed）；出图虚拟格不在界内，但撤出必须允许；
	# 被迫退到界外的单位允许走回界内。
	if unit_bound_by_xxx_boundary(state, uid) and not state.is_exit_hex(to_hx) \
			and hex_within_xxx_boundary(from_hx) and not xxx_corps_hex_allowed(state, to_hx):
		return false
	var d: Dictionary = state.unit_def(uid)
	if not (d.get("capabilities", []) as Array).has("assigned_to_us_airborne"):
		return true
	var div := str(d.get("division", ""))
	if not state.released_divisions.has(div):
		return true
	var nxt := _nearest_airborne_dist(state, div, to_hx)
	return nxt <= 10 or nxt >= 9999 or nxt < _nearest_airborne_dist(state, div, from_hx)


## 2.3：装甲营任一单位移动经过本师任一 DZ/LZ 格，即解放该营（全营 3 枚都解放）。
func on_unit_path_entered(state, uid: String, path: Array) -> void:
	# 2.2：回到界内即销账。
	if state.boundary_stranded.has(uid):
		var landed := ""
		if not path.is_empty():
			landed = str(path[path.size() - 1])
		elif state.unit_state.has(uid):
			landed = str(state.unit_state[uid].get("hex", ""))
		if hex_within_xxx_boundary(landed):
			state.boundary_stranded.erase(uid)
	var d: Dictionary = state.unit_def(uid)
	if not (d.get("capabilities", []) as Array).has("assigned_to_us_airborne"):
		return
	var div := str(d.get("division", ""))
	if state.released_divisions.has(div):
		return
	var dz := _division_dz_hexes(state, div)
	if dz.is_empty():
		return
	for hx in path:
		if dz.has(str(hx)):
			state.released_divisions[div] = true
			return


## 该装甲营所属空降师的 DZ/LZ 格集（装甲营 division 是「attached to ...」写法）。
func _division_dz_hexes(state, division: String) -> Dictionary:
	var out := {}
	for m in state.dz_markers:
		var md := str(m.get("division", ""))
		var hx := str(m.get("hex", ""))
		if md == "" or hx == "" or not division.contains(md):
			continue
		out[hx] = true
	return out


## 2.3 开局初态：
## - 剧本 `initialReleasedDivisions`：初设位置/历史口径已与本师会师（如 5.4 的 101 师装甲）；
## - 剧本完全没有空降点（无任何 DZ/LZ 标记，也没有静态 `supply.airborne_dz`，如 5.8）时，
##   在场的配属装甲师按口径视为开局已会师。剧本里仍有空降点、只是该师 LZ/DZ 在地图外
##   （如 5.12 的 82 师 B2.32 在 Map E 之外）不算「没有该师 LZ/DZ」，不得自动释放。
func seed_initial_released_divisions(state) -> void:
	if not (state.unit_defs is Dictionary):
		return
	var explicit_raw = scenario.get("initialReleasedDivisions", [])
	var explicit: Array = explicit_raw if explicit_raw is Array else []
	for div_raw in explicit:
		var div0 := str(div_raw)
		if div0 != "":
			state.released_divisions[div0] = true
	if _scenario_has_any_airborne_dz(state):
		return
	var scen_text := JSON.stringify(scenario)
	var divisions := {}
	for uid in state.unit_defs:
		var d: Dictionary = state.unit_defs[uid]
		if not (d is Dictionary):
			continue
		if not (d.get("capabilities", []) as Array).has("assigned_to_us_airborne"):
			continue
		if not scen_text.contains(str(uid)):
			continue
		var div := str(d.get("division", ""))
		if div != "":
			divisions[div] = true
	for div in divisions:
		if explicit.has(div):
			continue
		state.released_divisions[str(div)] = true


## 剧本里是否存在任何空降落区（场景标记或静态历史清单）。
func _scenario_has_any_airborne_dz(state) -> bool:
	if not state.dz_markers.is_empty():
		return true
	var supply = scenario.get("supply", {})
	if supply is Dictionary:
		for item in supply.get("airborne_dz", []):
			if not (item is Dictionary):
				continue
			var kind := str(item.get("kind", ""))
			if kind == "DZ" or kind == "LZ/DZ":
				return true
	return false


## 1ABN 的滑翔 DZ/LZ 格（kind = LZ/DZ 那一个，不是伞兵 DZ）。
func _ab_dz_hex(state) -> String:
	for m in state.dz_markers:
		if str(m.get("division", "")) != AB_DIV:
			continue
		if str(m.get("kind", "")) != "LZ/DZ":
			continue
		var hx := str(m.get("hex", ""))
		if hx != "" and state.hexes.has(hx):
			return hx
	return ""


## 到本师最近空降单位的格数；没有就给 9999。
## 「本师空降单位」用本作自己的 _is_airborne 口径：师属地面配属（炮兵/工兵）
## 与 2.3 的配属装甲营都不算锚点。
func _nearest_airborne_dist(state, division: String, hx: String) -> int:
	if not state.hexes.has(hx):
		return 9999
	var air_div := division.replace("attached to ", "")
	var best := 9999
	for x in state.unit_state:
		if not state.is_alive(x):
			continue
		var ud: Dictionary = state.unit_def(x)
		if not _is_airborne(ud):
			continue
		if str(ud.get("division", "")) != air_div:
			continue
		var dd := int(HexGridScript.distance(hx, str(state.unit_state[x].get("hex", ""))))
		if dd < best:
			best = dd
	return best


## 1.3a「for Air Drop：Use the terrain in the hex with the worst Terrain Level」。
## TEC 里 `ot`（路/河/海线/边界/入场区/渡口）记成 -1，表示「看格里其他地形」，
## 所以只在有定义（≥0）的地形里取最大值；一层定义都没有（纯海线等）＝不许空降。
func _air_drop_levels(state, hx: String) -> Dictionary:
	var level := -1
	var defined := false
	for t in state.terrain_names(hx):
		var tec: Dictionary = InsTables.record(state.tec, str(t))
		var ad = tec.get("air_drop", {})
		if not (ad is Dictionary):
			continue
		var lv := int(ad.get("level", -1))
		if lv < 0:
			continue
		defined = true
		level = max(level, lv)
	if not defined:
		return {"level": -1, "prohibited": true}
	return {"level": level, "prohibited": false}


## 2.1d: direction die -> Scatter Diagram compass point, distance die / 2.
## Off-map, enemy-occupied or prohibited terrain destroys the landing unit.
## 滑翔机「可以」从散落格再走一格（if desired）：adjust_dir 走方位，adjust_hex 走具体格；
## 两者都空表示不修正，照散落格落。
func resolve_air_drop(state, uid: String, dz_hex: String, dir_roll: int,
		dist_roll: int, loss_roll: int, is_glider: bool = false,
		adjust_dir: String = "", adjust_hex: String = "") -> Dictionary:
	if not state.unit_defs.has(uid) or not state.hexes.has(dz_hex):
		return {"ok": false, "reason": "单位或 DZ 无效"}
	var side := str(state.unit_side(uid))
	var sc: Dictionary = air_drop_scatter_hex(state, dz_hex, dir_roll, dist_roll)
	var direction := str(sc.get("direction", ""))
	var steps := int(sc.get("steps", 0))
	var landing := str(sc.get("landing", dz_hex))
	var off_map := bool(sc.get("off_map", false))
	var edge_recovered := false
	var adjusted := false
	if is_glider:
		if adjust_hex != "":
			if adjust_hex == landing:
				adjusted = false
			elif HexGridScript.neighbors(landing).has(adjust_hex) and state.hexes.has(adjust_hex) \
				and not _is_off_map_hex(state, adjust_hex):
				landing = adjust_hex
				adjusted = true
		elif adjust_dir != "":
			var adj: String = HexGridScript.neighbor_key(landing, adjust_dir)
			if adj != "" and state.hexes.has(adj) and not _is_off_map_hex(state, adj):
				landing = adj
				adjusted = true
	if off_map:
		var recover: bool = scenario is Dictionary \
			and bool(scenario.get("airDropEdgeRecovery", false)) and state.hexes.has(landing)
		if recover:
			# 5.12 例外：散落出图的单位不放逐，放到出图一侧的地图边缘格
			# （`landing` 已是最后一个图内格，即 “where they fell off” 那侧）。
			edge_recovered = true
			state.log_event("空降 %s：散落出图，放回边缘格 %s" % [
				state.unit_name(uid), landing])
		else:
			# 5.1/5.2/5.3：「The ammo arrives safely, even if the artillery unit
			# itself is destroyed on landing」——散落出图也算落地，弹药照给。
			_ammo_with_landed_unit(state, uid)
			if state.unit_state.has(uid):
				state.eliminate_unit(uid)
			state.log_event("空降 %s：散落出图，损失" % state.unit_name(uid))
			return {"ok": true, "landing": "", "off_map": true, "destroyed": true,
				"direction": direction, "steps": steps}
	# 1.13：Enclosed 格（海线全围且没有桥）里的空投单位一律消灭。
	if state.has_method("is_enclosed_hex") and state.is_enclosed_hex(landing):
		# 同 5.1「ammo arrives safely」：落点消灭不影响随炮那份弹药。
		_ammo_with_landed_unit(state, uid)
		if state.unit_state.has(uid):
			state.unit_state[uid]["hex"] = landing
		else:
			state._place_unit(uid, landing, false)
		state.eliminate_unit(uid)
		state.log_event("空降 %s：落在 Enclosed 格 %s，消灭" % [state.unit_name(uid), landing])
		return {"ok": true, "landing": landing, "destroyed": true, "direction": direction,
			"steps": steps, "reason": "落在 Enclosed 格，单位消灭"}
	# 1.3a：多地形格按「空降等级最差」的那一层算（村/城/全格桥都是 2）。
	var levels := _air_drop_levels(state, landing)
	var level := int(levels.get("level", -1))
	var prohibited := bool(levels.get("prohibited", false))
	var atop_enemy: bool = not state.enemy_units_at(landing, side).is_empty()
	var in_ezoc: bool = state.is_enemy_zoc(landing, side)
	var loss: Dictionary = rules.air_drop_loss(level, loss_roll, in_ezoc, prohibited, atop_enemy)
	if state.unit_state.has(uid):
		state.unit_state[uid]["hex"] = landing
	else:
		state._place_unit(uid, landing, false)
	state.set_control(landing, side)
	# 剧本口径：弹药随黄色炮兵一起落地（不需要额外空投点），
	# 且「the ammo arrives safely」——炮兵本子摔毁也照给，所以放在损失结算之前。
	_ammo_with_landed_unit(state, uid)
	state.invalidate_zoc()
	var losses := int(loss.get("step_losses", 0))
	if losses > 0:
		state.apply_loss([uid], losses, "airdrop")
	state.log_event("空降 %s：%s %d 格落到 %s%s，损失骰 %d → %s" % [
		state.unit_name(uid), direction, steps, landing,
		"（滑翔机修正）" if adjusted else "", loss_roll,
		("毁" if bool(loss.get("destroyed", false)) else "%d 步" % losses)])
	return {"ok": true, "landing": landing, "direction": direction, "steps": steps,
		"terrain_level": level, "destroyed": bool(loss.get("destroyed", false)),
		"step_losses": losses, "in_ezoc": in_ezoc, "atop_enemy": atop_enemy,
		"adjusted": adjusted, "edge_recovered": edge_recovered}


## 剧本「4 Artillery Ammo Points arrive with each yellow coded artillery unit landed」：
## 黄色（要弹药）炮兵空降落地就把它所属编成的那份弹药加进对应池，不额外耗空投点。
func _ammo_with_landed_unit(state, uid: String) -> void:
	var a = scenario.get("ammo", {}) if scenario is Dictionary else {}
	if not (a is Dictionary):
		return
	var per = a.get("perYellowUnitLanded", null)
	if per == null or int(per) <= 0:
		return
	var def: Dictionary = state.unit_def(uid)
	if def.get("ammo_required", false) != true:
		return
	var pool := str(def.get("ammo_pool", ""))
	if pool == "":
		pool = ammo_pool_for_division(str(def.get("division", "")))
	if pool == "":
		return
	var got := int(state.add_ammo(pool, int(per)))
	if got > 0:
		state.log_event("%s 落地：弹药 +%d（%s）" % [
			state.unit_name(uid), got, pool])


## 4.0: the live XXX Corps trace starts at Entry Area A and must reach
## Arnhem. Unlike `_xxx_corps_map` (a static road-reach map used for unit
## supply), this BFS respects the units currently blocking the route and only
## lets a river be crossed at a bridge. It therefore starts false and can only
## turn true after the bridgehead is actually opened.
func _xxx_trace_to(state, target: String, starts_override = null) -> bool:
	var starts: Array = _xxx_seed_hexes(state.hexes) if starts_override == null else starts_override
	var road := _xxx_road_map(state, starts)
	if road.has(target):
		return true
	# 原路径会 road.duplicate() 整张 2000+ 格路网再查目标，这里直接判可达。
	return _xxx_target_reaches_road(state, target, road, _xxx_context(state))


## Main 4.0 victory: Allies win only if the XXX Corps supply trace reaches
## Arnhem and an airborne unit in the city can use it in the last Supply Phase.
## During play this is a 0/1 objective, not an invented score.
## 4.0「city of Arnhem」：从印刷的阿纳姆格 A.49.6 出发，沿 city_hex 邻接
## 取整个城区连通块（浮桥格 A.49.7 也算城里）。
const ARNHEM_CITY_HEX := "A.49.6"
const CAMPAIGN_SUPPLY := "ins_campaign_supply"
const CAMPAIGN_TIMING := "最后一个盟军补给阶段记录阿纳姆的补给情况。双方完成最后一回合后按这份记录判胜。"


func _arnhem_city_hexes(state) -> Array:
	var out: Array = []
	if not state.hexes.has(ARNHEM_CITY_HEX):
		return out
	var seen := {ARNHEM_CITY_HEX: true}
	var queue: Array = [ARNHEM_CITY_HEX]
	while not queue.is_empty():
		var hx: String = queue.pop_front()
		out.append(hx)
		for nb in HexGridScript.neighbors(hx):
			if seen.has(nb) or not state.hexes.has(nb):
				continue
			if not bool((state.hexes[nb] as Dictionary).get("city_hex", false)):
				continue
			seen[nb] = true
			queue.append(nb)
	return out


## 5.5–5.12 的胜利条件不再是「一段没人读的文本」：每条拆成 objective，
## 能自动判的（控制格 / 控制环 / XXX 补给线）由这里判，判不了的明确写
## `type:"manual"` 与原因，绝不静默当成已满足。
## 判胜对照（新 AI 方案）：VP（盟军方向）与各 objective 的达成情况交给 AI。
## score 对 side 而言越大越好；有 winAtVp/levels 的剧本折成可比较的档位。
func ai_victory(state, side: String) -> Dictionary:
	if state == null:
		return {}
	var vp_out: Dictionary = compute_vp(state)
	var vp := int(vp_out.get("vp", 0))
	var score := vp if side == "allied" else -vp
	var vic = state.scenario.get("victory", {})
	var bands: Array = []
	var objs: Array = _scenario_objectives()
	var campaign := objs.is_empty()
	var paths: Array = []
	var win_plans: Array = []
	var last_turn: int = int(state.scenario.get("lastTurn", state.turn)) if state.scenario is Dictionary else int(state.turn)
	if campaign:
		paths = _campaign_paths(state)
		var campaign_status: Dictionary = _arnhem_supply(state)
		var camp_win := bool(campaign_status.get("supplied", false))
		if side == "allied":
			score = 1 if camp_win else 0
			bands = [{"min": -999, "max": 0, "text": "德军胜"},
				{"min": 1, "max": 999, "text": "盟军胜"}]
		else:
			score = 0 if camp_win else 1
			bands = [{"min": -999, "max": 0, "text": "盟军胜"},
				{"min": 1, "max": 999, "text": "德军胜"}]
		win_plans = [
			{"id": "campaign_allied", "owner": "allied", "side": "allied",
				"label": "4.0：终局阿纳姆城区内保有盟军空降单位，且 XXX 补给线经 A 入场区通到该格",
				"mode": "all", "requires": ["arnhem_airborne", "arnhem_supply"],
				"tier": 2, "latest_turn": last_turn},
			{"id": "campaign_german", "owner": "german", "side": "german",
				"label": "4.0：破坏城区空降单位存在或切断 XXX 补给线",
				"negate": true, "mode": "all",
				"requires": ["arnhem_airborne", "arnhem_supply"],
				"tier": 2, "latest_turn": last_turn},
		]
	else:
		if vic is Dictionary:
			var raw: Array = vic.get("thresholds", [])
			if raw.is_empty() and vic.get("levels", []) is Array:
				raw = vic.get("levels", [])
			var prev := -999
			for t in raw:
				if not (t is Dictionary):
					continue
				var hi := int(t.get("max", 999))
				var text := str(t.get("text", ""))
				if side == "allied":
					bands.append({"min": prev, "max": hi, "text": text})
				else:
					bands.append({"min": -hi, "max": -prev, "text": text})
				prev = hi + 1
			if side != "allied":
				bands.sort_custom(func(a, b): return int(a["min"]) < int(b["min"]))
			var win_at := int(vic.get("winAtVp", 0))
			if bands.is_empty() and win_at > 0:
				if side == "allied":
					bands = [{"min": -999, "max": win_at - 1, "text": "德军胜"},
						{"min": win_at, "max": 999, "text": "盟军胜"}]
				else:
					bands = [{"min": -999, "max": -win_at, "text": "盟军胜"},
						{"min": -win_at + 1, "max": 999, "text": "德军胜"}]
		var by_id := {}
		for oo in objs:
			if oo is Dictionary:
				by_id[str(oo.get("id", ""))] = oo
		# 没有数值阈值表（5.5–5.10、5.12 等按目标条件判胜）时，把 win 目标折算成
		# 对 side 越大越好的档位：己方达成得正级，对方达成得负级。
		if bands.is_empty():
			var own_wins: Array = []
			var opp_wins: Array = []
			for o in objs:
				if not (o is Dictionary) or not bool(o.get("win", false)):
					continue
				if str(o.get("side", "allied")) == side:
					own_wins.append(o)
				else:
					opp_wins.append(o)
			var own_tier := _win_best_tier(state, own_wins, by_id)
			var opp_tier := _win_best_tier(state, opp_wins, by_id)
			var own_tiers := _win_tier_map(own_wins)
			var opp_tiers := _win_tier_map(opp_wins)
			if not own_wins.is_empty() and opp_wins.is_empty():
				score = own_tier
				bands.append({"min": -999, "max": 0, "text": _default_win_text(vic, side)})
				bands.append_array(_win_bands(own_tiers, 999))
			elif own_wins.is_empty() and not opp_wins.is_empty():
				score = -opp_tier
				var opp_label := _side_zh(str(opp_wins[0].get("side", "")))
				var keys: Array = opp_tiers.keys()
				keys.sort()
				for i in range(keys.size() - 1, -1, -1):
					var tk := int(keys[i])
					bands.append({"min": -tk, "max": -tk,
						"text": opp_label + str(opp_tiers[tk])})
				bands.append({"min": 0, "max": 999, "text": _side_zh(side) + "胜"})
			elif not own_wins.is_empty() and not opp_wins.is_empty():
				score = own_tier * 10 - opp_tier * 10
				bands = [{"min": -999, "max": -10, "text": _side_zh(str(opp_wins[0].get("side", ""))) + "胜"},
					{"min": 0, "max": 0, "text": "未决"},
					{"min": 10, "max": 999, "text": _side_zh(side) + "胜"}]
		var win_ids := {}
		var req_ids := {}
		for o in objs:
			if not (o is Dictionary):
				continue
			if bool(o.get("win", false)):
				win_ids[str(o.get("id", ""))] = true
			for rid in o.get("requires", []):
				req_ids[str(rid)] = true
		for o in objs:
			if not (o is Dictionary):
				continue
			var kind := str(o.get("type", ""))
			var oid := str(o.get("id", ""))
			var os := str(o.get("side", "allied"))
			var hexes: Array = []
			if kind == "control_hexes":
				for hx in o.get("hexes", []):
					if state.hexes.has(str(hx)):
						hexes.append(str(hx))
			elif kind == "control_ring":
				hexes = _ring_of(state, str(o.get("hex", "")), int(o.get("radius", 1)))
			elif kind == "adjacent_occupied":
				hexes = _adjacent_anchor_hexes(state, os)
			elif kind == "exit_units" or kind == "exit_steps":
				var exit_side := str(state.exit_rule.get("side", ""))
				if exit_side in ["", os]:
					var ekeys: Array = state.exit_hexes.keys()
					ekeys.sort()
					for eh in ekeys:
						hexes.append(str(eh))
			elif kind == "supply_trace" or kind == "supply_trace_per_turn" or kind == "blocked_supply":
				for hk in ["to", "from"]:
					var hx0 := normalize_hex(str(o.get(hk, "")), state.hexes)
					if hx0 != "" and state.hexes.has(hx0) and not hexes.has(hx0):
						hexes.append(hx0)
				for extra in o.get("also", []):
					var hx1 := normalize_hex(str(extra), state.hexes)
					if hx1 != "" and state.hexes.has(hx1) and not hexes.has(hx1):
						hexes.append(hx1)
			elif kind == "blocked_supply_streak":
				var hx2 := normalize_hex(str(o.get("to", "")), state.hexes)
				if hx2 != "" and state.hexes.has(hx2):
					hexes.append(hx2)
			elif o.has("hex") and state.hexes.has(str(o.get("hex", ""))):
				hexes = [str(o.get("hex", ""))]
			elif o.has("hexes") and o.get("hexes") is Array:
				for hx3 in o.get("hexes", []):
					if state.hexes.has(str(hx3)):
						hexes.append(str(hx3))
			var weight := maxf(1.0, float(o.get("vps", 1.0)))
			if kind == "supply_trace_per_turn":
				weight = maxf(1.5, float(o.get("vpsPerTurn", 1)))
			if kind == "reinforcement_forfeit":
				weight = 0.0
			elif win_ids.has(oid):
				weight = maxf(3.0, weight)
			elif req_ids.has(oid):
				weight = maxf(1.8, weight)
			var res := _eval_objective(state, o)
			var met := bool(res.get("met", false))
			if o.has("requires") or kind == "exit_units":
				met = _objective_effective_met(state, o, by_id, 0)
			if kind == "supply_trace_per_turn":
				# 逐回合目标不是一次性：met 表示“本回合当前通”，规划层还会看
				# ongoing 标志继续守线；历史累计分在 progress.awarded。
				met = bool(res.get("current_ok", false))
			var path := {"id": oid, "label": str(o.get("label", oid)),
				"side": os, "hexes": hexes, "weight": weight, "met": met,
				"win": bool(o.get("win", false)), "requires": (o.get("requires", []) as Array).duplicate(),
				"kind": kind, "deadline_turn": _objective_deadline(o),
				"vp": int(o.get("vps",0)),
				"progress": _objective_progress(state, o, res)}
			if kind == "supply_trace_per_turn":
				path["ongoing"] = true
				path["fromTurn"] = int(o.get("fromTurn", 1))
			if kind == "exit_units" or kind == "exit_steps":
				path["exit_path"] = true
			if kind == "loss_cap":
				path["loss_cap"] = true
			if kind == "reinforcement_forfeit":
				path["penalty"] = true
			paths.append(path)
		win_plans = _ai_win_plans(vic, last_turn)
	var remaining := maxi(0, last_turn - int(state.turn) + 1)
	return {"source": "ins", "side": side, "score": score, "vp": vp,
		"max": int(vp_out.get("max", 0)), "bands": bands, "paths": paths,
		"win_plans": win_plans, "campaign": campaign,
		"remaining_turns": remaining, "last_turn": last_turn,
		"notes": ["有代价增援按扣分后的档位判断是否值得"]}


func _campaign_paths(state) -> Array:
	var city := _arnhem_city_hexes(state)
	var supply_hexes: Array = []
	for hx in _xxx_seed_hexes(state.hexes):
		if not supply_hexes.has(str(hx)):
			supply_hexes.append(str(hx))
	for hx in city:
		if not supply_hexes.has(str(hx)):
			supply_hexes.append(str(hx))
	var status: Dictionary = _arnhem_supply(state)
	var last_turn := int(state.scenario.get("lastTurn", state.turn)) if state.scenario is Dictionary else int(state.turn)
	return [
		{"id": "arnhem_airborne", "label": "阿纳姆城区内保有盟军空降单位",
			"side": "allied", "hexes": city, "weight": 3.0,
			"met": bool(status.get("occupied", false)), "kind": "campaign_occupied",
			"deadline_turn": last_turn,
			"progress": {"occupied": bool(status.get("occupied", false)), "city_hexes": city.size()}},
		{"id": "arnhem_supply", "label": "XXX 补给线从入场区通到阿纳姆城区空降单位",
			"side": "allied", "hexes": supply_hexes, "weight": 3.0,
			"met": bool(status.get("supplied", false)), "kind": "campaign_supply",
			"deadline_turn": last_turn,
			"progress": {"supplied": bool(status.get("supplied", false)),
				"sources": _xxx_seed_hexes(state.hexes).size()}},
	]


func _ai_win_plans(vic, last_turn: int) -> Array:
	var sid := str(scenario.get("scenarioId", "")) if scenario is Dictionary else ""
	match sid:
		"5.8":
			return [
				{"id": "minor_streak", "owner": "german", "side": "german",
					"label": "小胜：连续 4 回合阻断 Uden 补给", "mode": "all",
					"requires": ["minor"], "tier": 1, "latest_turn": last_turn,
					"progress_path": "minor"},
				{"id": "marginal_supply", "owner": "german", "side": "german",
					"label": "险胜：剧本结束时仍阻断 Uden 补给", "mode": "all",
					"requires": ["marginal"], "tier": 2, "latest_turn": last_turn},
				{"id": "decisive_hexes", "owner": "german", "side": "german",
					"label": "决定性胜利：终局控制铁路桥、公路桥、Uden、Schijndel",
					"mode": "all", "requires": ["decisive"], "tier": 3, "latest_turn": last_turn},
			]
		"5.9":
			return [
				{"id": "bridge_north", "owner": "allied", "side": "allied",
					"label": "决定性胜利：控制安恒路桥北侧桥头 A.49.6",
					"mode": "all", "requires": ["decisive_bridge"], "tier": 2, "latest_turn": last_turn},
				{"id": "rhine_pair", "owner": "allied", "side": "allied",
					"label": "小胜：下莱茵河以北至少两个相邻格有我方单位",
					"mode": "all", "requires": ["minor_rhine"], "tier": 1, "latest_turn": last_turn},
			]
		"5.10":
			return [
				{"id": "exit_armor_trace", "owner": "allied", "side": "allied",
					"label": "从 A.42.7 撤出 10 步装甲并保持 E.1.14→A.42.7 / C.48.7 补给线",
					"mode": "all", "requires": ["exit_armor", "trace"], "tier": 2,
					"latest_turn": last_turn, "stop_extra_exit": true},
			]
		"5.12":
			return [
				{"id": "major_guards_all", "owner": "allied", "side": "allied",
					"label": "大胜：控制 E.41.20 周边 1 格并从北缘撤出全部幸存近卫（近卫被消灭不超过 3 支）",
					"mode": "all",
					"requires": ["exit_guards_major", "ring_e41_20", "loss_cap"],
					"tier": 2, "latest_turn": last_turn, "progress_path": "exit_guards_major"},
				{"id": "minor_guards_core", "owner": "allied", "side": "allied",
					"label": "小胜：控制 E.41.20 周边 1 格并北缘撤出 Irish + Grenadier Guards（损失≤3）",
					"mode": "all",
					"requires": ["exit_guards_minor", "ring_e41_20", "loss_cap"],
					"tier": 1, "latest_turn": last_turn, "progress_path": "exit_guards_minor"},
			]
	return []


func _adjacent_anchor_hexes(state, side: String) -> Array:
	# 5.9 只需一对北岸相邻驻军。已有一对就守住这两格，其他单位继续争桥。
	var held := {}
	for uid in state.unit_state:
		if not state.is_on_map(uid) or state.unit_side(uid)!=side:
			continue
		var hx: String = state.unit_state[uid].hex
		if in_play_area(hx) and hex_north_of_rhine(hx):
			held[hx]=true
	for h in held:
		for n in state.hexes[h].get("nb",[]):
			if held.has(n):
				return [h,n]
	# 无相邻驻军时，优先在最靠近北桥头的现有支点旁补一枚。
	var center := "A.49.6"
	var nearest := 9999
	for h in held:
		var distance := HexGridScript.distance(h,"A.49.6")
		if distance<nearest:
			nearest=distance
			center=h
	var out := [center]
	for n in state.hexes.get(center,{}).get("nb",[]):
		if state.hexes.has(n) and in_play_area(n) and hex_north_of_rhine(n):
			out.append(n)
	return out


func _objective_progress(state, o: Dictionary, res: Dictionary) -> Dictionary:
	var kind := str(o.get("type", "manual"))
	var side := str(o.get("side", "allied"))
	var out := {}
	match kind:
		"control_hexes":
			var total := 0
			var held := 0
			for hx in o.get("hexes", []):
				var h := str(hx)
				if not state.hexes.has(h):
					continue
				total += 1
				if _controlled_by(state, h, side):
					held += 1
			out = {"held": held, "total": total}
		"control_ring":
			var ring := _ring_of(state, str(o.get("hex", "")), int(o.get("radius", 1)))
			var held2 := 0
			for hx in ring:
				if _controlled_by(state, str(hx), side):
					held2 += 1
			out = {"held": held2, "total": ring.size()}
		"supply_trace":
			out = {"supplied": bool(res.get("met", false))}
		"supply_trace_per_turn":
			var awarded := 0
			for k in state.vp_ledger:
				if str(k).begins_with("ins_supply:%s:" % str(o.get("id", ""))):
					awarded += int(state.vp_ledger[k])
			out = {"current_ok": bool(res.get("current_ok", false)), "awarded": awarded,
				"max": int(o.get("maxVps", 0)), "fromTurn": int(o.get("fromTurn", 1))}
		"blocked_supply":
			out = {"blocked": bool(res.get("met", false))}
		"blocked_supply_streak":
			out = {"streak": int(res.get("streak", 0)), "best": int(res.get("best", 0)),
				"need": int(res.get("need", o.get("turns", 4)))}
		"clear_play_area":
			var enemies := 0
			for uid in state.unit_state:
				if state.is_alive(uid) and state.unit_side(uid) != side:
					var uh := str(state.unit_state[uid].get("hex", ""))
					if uh != "" and in_play_area(uh) and hex_north_of_rhine(uh):
						enemies += 1
			out = {"enemies": enemies}
		"adjacent_occupied":
			var need := int(o.get("count", 2))
			var held3 := {}
			for uid in state.unit_state:
				if state.is_alive(uid) and state.unit_side(uid) == side:
					var uh2 := str(state.unit_state[uid].get("hex", ""))
					if uh2 != "" and in_play_area(uh2) and hex_north_of_rhine(uh2):
						held3[uh2] = true
			var best_adj := 0
			for hx in held3:
				var adj := 0
				for nb in (state.hexes[hx].get("nb", []) as Array):
					if held3.has(str(nb)):
						adj += 1
				best_adj = maxi(best_adj, adj + 1)
			out = {"best": best_adj, "need": need, "units": held3.size()}
		"exit_steps":
			var got := 0
			for e in state.exit_log:
				if not (e is Dictionary) or str(e.get("side", "")) != side:
					continue
				var ediv := str(e.get("division", ""))
				var divs: Array = o.get("divisions", [])
				if not divs.is_empty() and not divs.has(ediv):
					continue
				if bool(o.get("armor_only", false)) and not _is_armored_step_unit(
						state.unit_def(str(e.get("uid", ""))), str(e.get("uid", ""))):
					continue
				got += int(e.get("steps", 0))
			out = {"got": got, "need": int(o.get("min", 1))}
		"exit_units":
			var divs2: Array = o.get("divisions", [])
			var names: Array = o.get("name_match", [])
			var pool := _exit_unit_pool(state, side, divs2, names)
			var done := 0
			var latest_turn := 0
			for uid in pool:
				var st: Dictionary = state.unit_state.get(str(uid), {})
				if st.is_empty() or not bool(st.get("exited", false)):
					continue
				done += 1
				for e2 in state.exit_log:
					if str(e2.get("uid", "")) == str(uid):
						latest_turn = maxi(latest_turn, int(e2.get("turn", 0)))
			var lost := _exit_group_losses(state, divs2, names)
			var cap := int(o.get("max_losses", 0))
			var grade := 0
			var grades = o.get("grade_by_turn", {})
			if grades is Dictionary and not grades.is_empty():
				for k in grades:
					if latest_turn > 0 and latest_turn <= int(k):
						grade = maxi(grade, int(grades[k]))
			out = {"done": done, "total": pool.size(), "latest_turn": latest_turn,
				"lost": lost, "cap": cap, "grade": grade}
			# 同一份判胜名单。待入场仍须撤出，已撤出与已消灭都不再接任务。
			if str(scenario.get("scenarioId", "")) == "5.12":
				out["required_ids"] = pool.keys().filter(func(u): return not state.is_exited(u))
		"loss_cap":
			var divs3: Array = o.get("divisions", [])
			var names3: Array = o.get("name_match", [])
			out = {"lost": _exit_group_losses(state, divs3, names3),
				"cap": int(o.get("max", 3))}
		"reinforcement_forfeit":
			var groups := 0
			for e in state.reinforcement_log:
				if e is Dictionary and str(e.get("side", "")) == side \
						and int(e.get("turn", 0)) >= int(o.get("fromTurn", 13)):
					groups += int(e.get("groups", 0))
			out = {"groups": groups, "points": -groups * int(o.get("pointsPerGroup", 2))}
		"manual":
			out = {"manual": true}
	return out


func _objective_effective_met(state, o: Dictionary, by_id: Dictionary, depth: int) -> bool:
	if depth > 8:
		return false
	var res: Dictionary = _eval_objective(state, o)
	if bool(res.get("manual", false)) or not bool(res.get("met", false)):
		return false
	for rid in o.get("requires", []):
		var rq = by_id.get(str(rid), {})
		if not (rq is Dictionary) or (rq as Dictionary).is_empty():
			continue
		if not _objective_effective_met(state, rq, by_id, depth + 1):
			return false
	return true


func _win_tier(o: Dictionary) -> int:
	var txt := str(o.get("id", "")) + " " + str(o.get("label", ""))
	if txt.find("大胜") >= 0 or txt.find("major") >= 0 \
			or txt.find("decisive") >= 0 or txt.find("决定") >= 0:
		return 2
	return 1


func _win_tier_text(o: Dictionary) -> String:
	var label := str(o.get("label", ""))
	var idx := label.find("：")
	if idx < 0:
		idx = label.find(":")
	if idx > 0:
		return label.substr(0, idx)
	if label != "":
		return label
	return "达成胜利条件"


func _win_best_tier(state, wins: Array, by_id: Dictionary) -> int:
	var best := 0
	for o in wins:
		if not (o is Dictionary):
			continue
		if _objective_effective_met(state, o, by_id, 0):
			best = maxi(best, _win_tier(o))
	return best


func _win_tier_map(wins: Array) -> Dictionary:
	var out := {}
	for o in wins:
		if not (o is Dictionary):
			continue
		var t := _win_tier(o)
		if not out.has(t):
			out[t] = _win_tier_text(o)
	return out


func _win_bands(tiers: Dictionary, top_max: int) -> Array:
	var out: Array = []
	var keys: Array = tiers.keys()
	keys.sort()
	for i in range(keys.size()):
		var tk := int(keys[i])
		var hi := (int(keys[i + 1]) - 1) if i + 1 < keys.size() else top_max
		out.append({"min": tk, "max": hi, "text": str(tiers[tk])})
	return out


func _side_zh(side: String) -> String:
	match side:
		"allied": return "盟军"
		"german": return "德军"
	return side


func _default_win_text(vic, side: String) -> String:
	if vic is Dictionary:
		var dw := str(vic.get("defaultWinner", ""))
		if dw != "" and dw != side:
			return _side_zh(dw) + "胜"
	return "未达胜利条件"


func _objective_deadline(o: Dictionary) -> int:
	var g = o.get("grade_by_turn", {})
	if g is Dictionary and not g.is_empty():
		var last := 0
		for k in g:
			last = maxi(last, int(k))
		return last
	return int(o.get("deadlineTurn", 0))


## PVE AI 简报（见 docs/PVE-AI-方案-2026-12-15.md 第四、六节）：把 5.5–5.12
## 的 objectives 摊成加权目标格；己方要控的格权重 1.5，对方要控的格 1.0
## （仍是要点，须争夺或固守）。manual 条只记备注，不臆造坐标。
func ai_brief(state, side: String) -> Dictionary:
	if state == null:
		return {}
	var weights := {}
	var labels := {}
	var notes: Array = []
	var objs: Array = _scenario_objectives()
	if objs.is_empty():
		# 5.1–5.4：主战役 4.0 没有逐条 objectives，目标格取阿纳姆城区与
		# XXX 补给起点/通道；盟军守“城区空降单位 + 通补”，德军破其一即胜。
		for p in _campaign_paths(state):
			var pw := float(p.get("weight", 3.0))
			var plabel := str(p.get("label", ""))
			for hx in p.get("hexes", []):
				var h := str(hx)
				if h == "" or not state.hexes.has(h):
					continue
				if not weights.has(h) or float(weights[h]) < pw:
					weights[h] = pw
					labels[h] = plabel
		notes.append("4.0 主战役：终局须同时满足“阿纳姆城区内盟军空降单位”与“XXX 补给线经 A 入场区通到该格”")
		if side == "allied":
			notes.append("历史方案：市场花园行动——空降师抢占阿纳姆城区并固守，第30军沿公路北上接通补给")
		else:
			notes.append("历史方案：德军以装甲与炮兵封住通往阿纳姆的公路桥/渡口，并清剿城区空降兵")
	else:
		for o in objs:
			if not (o is Dictionary):
				continue
			var kind := str(o.get("type", ""))
			var oside := str(o.get("side", "allied"))
			var base_w := 1.5 if oside == side else 1.0
			if bool(o.get("win", false)):
				base_w += 0.5
			if kind == "supply_trace_per_turn":
				base_w = maxf(base_w, 2.0)
			var w := base_w
			var olabel := str(o.get("label", o.get("id", "")))
			var hexes: Array = []
			if kind == "control_hexes":
				hexes = (o.get("hexes", []) as Array).duplicate()
			elif kind == "control_ring":
				hexes = _ring_of(state, str(o.get("hex", "")), int(o.get("radius", 1)))
			elif kind == "adjacent_occupied":
				hexes = _adjacent_anchor_hexes(state, oside)
			elif kind == "supply_trace" or kind == "supply_trace_per_turn" or kind == "blocked_supply":
				for hk in ["to", "from"]:
					var hx0 := normalize_hex(str(o.get(hk, "")), state.hexes)
					if hx0 != "":
						hexes.append(hx0)
				for extra in o.get("also", []):
					var hx1 := normalize_hex(str(extra), state.hexes)
					if hx1 != "":
						hexes.append(hx1)
			elif kind == "blocked_supply_streak":
				var hx2 := normalize_hex(str(o.get("to", "")), state.hexes)
				if hx2 != "":
					hexes.append(hx2)
			for hx in hexes:
				var h2 := str(hx)
				if h2 == "" or not state.hexes.has(h2):
					continue
				if not weights.has(h2) or float(weights[h2]) < w:
					weights[h2] = w
					labels[h2] = olabel
			if kind == "manual":
				var why := str(o.get("reason", o.get("text", o.get("name", ""))))
				if why != "":
					notes.append(why)
		if weights.is_empty():
			for hx in vp_map_hexes(state):
				var h3 := str(hx)
				if state.hexes.has(h3):
					weights[h3] = maxf(1.0, float(weights.get(h3, 1.0)))
					labels[h3] = str(labels.get(h3, "胜利点"))
	var targets: Array = []
	for h in weights:
		targets.append({"hex": str(h), "weight": float(weights[h]),
			"label": str(labels.get(h, ""))})
	# 出图胜利（5.10/5.11/5.12）：只让目标写明的编成/兵种优先离图，
	# 其余部队仍守控制目标；没有出图目标的剧本不开启。
	var prefer_exit := false
	var exit_filters: Array = []
	for o in objs:
		if not (o is Dictionary) or str(o.get("side", "allied")) != side:
			continue
		var okind := str(o.get("type", ""))
		if okind != "exit_units" and okind != "exit_steps":
			continue
		prefer_exit = true
		var f := {}
		if o.get("divisions") is Array and not (o.get("divisions", []) as Array).is_empty():
			f["divisions"] = (o.get("divisions", []) as Array).duplicate()
		if o.get("name_match") is Array and not (o.get("name_match", []) as Array).is_empty():
			f["name_match"] = (o.get("name_match", []) as Array).duplicate()
		if bool(o.get("armor_only", false)):
			f["armor_only"] = true
		if not f.is_empty():
			exit_filters.append(f)
	return {"source": "ins", "targets": targets, "notes": notes,
		"plans": _ai_brief_plans(state, side),
		"prefer_exit": prefer_exit, "exit_filters": exit_filters}


func targets_need_vp_fallback(weights: Dictionary) -> bool:
	return weights.is_empty()


func _ai_brief_plans(state, side: String) -> Array:
	var sid := str(scenario.get("scenarioId", "")) if scenario is Dictionary else ""
	var plans: Array = []
	match sid:
		"5.1", "5.2", "5.3", "5.4":
			plans = [
				{"id": "campaign_allied", "side": "allied", "historical": true,
					"label": "空降夺取阿纳姆城区并固守，第30军沿公路北进接通 XXX 补给线"},
				{"id": "campaign_german", "side": "german", "historical": true,
					"label": "封堵公路推进并清剿城区空降兵，或切断其 XXX 补给线；破其一即胜"},
			]
		"5.5":
			plans = [
				{"id": "g_clear", "side": "german", "label": "终局前清空下莱茵河以北（本剧本战场）盟军"},
				{"id": "allied_hold", "side": "allied", "label": "保住至少一支在场部队到终局"},
			]
		"5.6":
			plans = [
				{"id": "bridge_north", "side": "allied", "label": "终局守住阿纳姆路桥北侧桥头 A.49.6"},
				{"id": "bridge_north_german", "side": "german", "label": "终局夺取 A.49.6 北侧桥头"},
			]
		"5.7":
			plans = [
				{"id": "five_places", "side": "allied", "label": "同时控制路桥、Lent、Oosterhout、Bemmel、Elst 五处"},
				{"id": "german_hold", "side": "german", "label": "终局前守住五处中至少一处"},
			]
		"5.8":
			plans = [
				{"id": "minor_streak", "side": "german", "label": "连续 4 回合阻断 Uden 补给（小胜）；曾连续 3 回合时优先保住本回合末仍断补"},
				{"id": "marginal_supply", "side": "german", "label": "终局仍阻断 Uden 补给（险胜）；连续路线来不及则转此线或夺控目标"},
				{"id": "decisive_hexes", "side": "german", "label": "终局控制两桥、Uden、Schijndel（决定性胜利）"},
				{"id": "allied_supply", "side": "allied", "label": "优先恢复 Uden 补给；第4次连续断补临近时本回合末必须打通"},
			]
		"5.9":
			plans = [
				{"id": "bridge_north", "side": "allied", "label": "终局控制 A.49.6 桥北端（决定性）"},
				{"id": "rhine_pair", "side": "allied", "label": "下莱茵河以北保持至少两个相邻格有我军（小胜备选）"},
				{"id": "german_hold", "side": "german", "label": "夺回 A.49.6 并阻止盟军在北岸形成相邻两格"},
			]
		"5.10":
			plans = [
				{"id": "exit_armor_trace", "side": "allied",
					"label": "从 A.42.7 撤出 10 步装甲并保持 E.1.14→A.42.7/C.48.7 补给线；第10步达标后停撤多余装甲，转保护补给线"},
				{"id": "german_block", "side": "german", "label": "切断 XXX 补给线或阻止 10 步装甲出图"},
			]
		"5.11":
			plans = [
				{"id": "vp_race", "side": "allied",
					"label": "累积 13+ VP：守 E.41.20 环（2分）、第5回合前撤 Irish+HHC（2分）、第3回合起每回合保 E.36.17→C.31.9 补给线（每回合1分）；第13回合起避免付费增援 -2分/组"},
				{"id": "german_deny", "side": "german", "label": "切断逐回合补给并抢 E.41.20 环、阻止 Irish/HHC 按时撤出以压低盟军 VP"},
			]
		"5.12":
			plans = [
				{"id": "major_guards_all", "side": "allied",
					"label": "控制 E.41.20 周边并从北缘撤出全部幸存近卫，近卫被消灭不超过 3 支"},
				{"id": "minor_guards_core", "side": "allied",
					"label": "小胜备选：控制 E.41.20 周边，保 Irish+Grenadier 出图（损失≤3）"},
				{"id": "german_deny", "side": "german", "label": "打击掉队近卫、卡北缘出图时限、抢 E.41.20 周边"},
			]
	return plans


func _scenario_objectives() -> Array:
	var victory = scenario.get("victory", {})
	if not (victory is Dictionary):
		return []
	var objectives = victory.get("objectives", [])
	return objectives if objectives is Array else []


## 地图上的胜利点：把 control_hexes / control_ring 的格子摊平成一张表，
## 供盘面 VP 图层按当前控制方上色。没有 locations 的 INS 剧本也能量出来。
func vp_map_hexes(state) -> Array:
	var out: Array = []
	var seen := {}
	for o in _scenario_objectives():
		if not (o is Dictionary):
			continue
		var kind := str(o.get("type", ""))
		var hexes: Array = []
		if kind == "control_hexes":
			hexes = (o.get("hexes", []) as Array).duplicate()
		elif kind == "control_ring":
			hexes = _ring_of(state, str(o.get("hex", "")), int(o.get("radius", 1)))
		else:
			continue
		for hx in hexes:
			var h := str(hx)
			if h == "" or seen.has(h) or not state.hexes.has(h):
				continue
			seen[h] = true
			out.append(h)
	return out


## 胜利点不允许“中立”：开局未写控制方的目标格先按剧本默认归德军
## （INS 各剧本开局目标均由德军据守；随后有盟军初设单位落格会覆盖）。
func _seed_victory_control(state) -> void:
	var owner := str(scenario.get("vpInitialOwner", "german"))
	for hx in vp_map_hexes(state):
		if state.control_of(hx) == "":
			state.set_control(hx, owner)


func _controlled_by(state, hx: String, side: String) -> bool:
	if not state.hexes.has(hx):
		return false
	if state.control_of(hx) != side:
		return false
	return state.enemy_units_at(hx, side).is_empty()


func _ring_of(state, center: String, radius: int) -> Array:
	var out: Array = []
	if not state.hexes.has(center):
		return out
	out.append(center)
	if radius <= 0:
		return out
	var frontier: Array = [center]
	var seen := {center: true}
	for _depth in radius:
		var nxt: Array = []
		for cur in frontier:
			for nb in HexGridScript.neighbors(str(cur)):
				if seen.has(nb) or not state.hexes.has(nb):
					continue
				seen[nb] = true
				out.append(nb)
				nxt.append(nb)
		frontier = nxt
	return out


func _eval_objective(state, o: Dictionary) -> Dictionary:
	var side := str(o.get("side", "allied"))
	match str(o.get("type", "manual")):
		"control_hexes":
			var hexes: Array = o.get("hexes", [])
			if hexes.is_empty():
				return {"manual": true, "reason": "objective 没写 hexes"}
			for hx in hexes:
				if not _controlled_by(state, str(hx), side):
					return {"met": false, "reason": "未控制 %s" % str(hx)}
			return {"met": true}
		"control_ring":
			var center := str(o.get("hex", ""))
			var ring: Array = _ring_of(state, center, int(o.get("radius", 1)))
			if ring.is_empty():
				return {"manual": true, "reason": "中心格 %s 不在图上" % center}
			for hx in ring:
				if not _controlled_by(state, str(hx), side):
					return {"met": false, "reason": "未控制 %s" % str(hx)}
			return {"met": true}
		"supply_trace":
			var from_hx := str(o.get("from", ""))
			var to_hx := str(o.get("to", ""))
			if from_hx == "" or to_hx == "":
				return {"manual": true, "reason": "objective 没写 from/to"}
			var ok: bool = _xxx_trace_to(state, to_hx, [from_hx])
			var pts: Array = o.get("also", [])
			var missing: Array = []
			for extra in pts:
				if not _xxx_trace_to(state, str(extra), [from_hx]):
					missing.append(str(extra))
			if not missing.is_empty():
				return {"met": false,
					"reason": "%s 起追溯到不了 %s" % [from_hx, ", ".join(missing)]}
			return {"met": ok, "reason": "" if ok else "%s 到 %s 无 XXX 补给线" % [from_hx, to_hx]}
		"supply_trace_per_turn":
			# 5.11：第 3 回合起每回合结束时若 E36.17→C31.09 有 XXX 补给线，
			# 记 1VP。逐回合的判定已经由 on_player_turn_end 写入 state.vp_ledger；
			# 这里汇总历史记账，另外给出“当前回合是否通”的进度读数供 AI 规划。
			var ledger_key := "ins_supply:%s:" % str(o.get("id", ""))
			var per_turn_vp := 0
			for k in state.vp_ledger:
				if str(k).begins_with(ledger_key):
					per_turn_vp += int(state.vp_ledger[k])
			var cur_from := normalize_hex(str(o.get("from", "")), state.hexes)
			var cur_to := normalize_hex(str(o.get("to", "")), state.hexes)
			var cur_ok := false
			if cur_from != "" and cur_to != "":
				cur_ok = _xxx_trace_to(state, cur_to, [cur_from])
			return {"met": per_turn_vp > 0, "vps": per_turn_vp, "current_ok": cur_ok,
				"reason": "已累计 %d VP，本回合补给%s" % [per_turn_vp, "通" if cur_ok else "断"]}
		"blocked_supply":
			var hx := normalize_hex(str(o.get("to", "")), state.hexes)
			var cut := not _xxx_corps_map(state).has(hx)
			var reason := ("%s 补给已被切断" % hx) if cut else ("%s 仍可追溯补给" % hx)
			return {"met": cut, "reason": reason}
		"blocked_supply_streak":
			var best := 0
			var streak := 0
			for turn_number in range(int(scenario.get("firstTurn", 1)), int(state.turn) + 1):
				var key := "ins_blocked_supply:%s:%d" % [str(o.get("id", "")), turn_number]
				streak = streak + 1 if bool(state.vp_ledger.get(key, false)) else 0
				best = maxi(best, streak)
			var need_streak := int(o.get("turns", 1))
			return {"met": best >= need_streak, "streak": streak, "best": best,
				"need": need_streak,
				"reason": "当前连续阻断 %d 回合（最长 %d/%d）" % [streak, best, need_streak]}
		"reinforcement_forfeit":
			# 5.11：第 13 回合起每带来一组增援 forfeit 2VP。增援日志由内核
			# 在 _record_placed 里累计，这里只按 side/turn 汇总。
			var from_turn := int(o.get("fromTurn", 13))
			var per_group := int(o.get("pointsPerGroup", 2))
			var groups := 0
			for e in state.reinforcement_log:
				if not (e is Dictionary):
					continue
				if str(e.get("side", "")) != side or int(e.get("turn", 0)) < from_turn:
					continue
				groups += int(e.get("groups", 0))
			return {"penalty": true, "vps": -per_group * groups,
				"reason": "第 %d 回合起带来 %d 组增援" % [from_turn, groups]}
		"clear_play_area":
			# 5.5「clear out north of Rhine」：只清点剧本战场内、下莱茵河北岸的敌方单位。
			# 战场矩形同时含莱茵河南岸（如 Driel 侧 A.43.13），不能把整个战场等同北岸。
			for uid in state.unit_state:
				if not state.is_alive(uid):
					continue
				if state.unit_side(uid) == side:
					continue
				var uhx := str(state.unit_state[uid].get("hex", ""))
				if uhx != "" and in_play_area(uhx) and hex_north_of_rhine(uhx):
					return {"met": false, "reason": "%s 仍有敌军 %s" % [uhx, state.unit_name(uid)]}
			return {"met": true}
		"adjacent_occupied":
			# 5.9 次要胜利：下莱茵河以北（本剧本战场内）至少两个相邻格有我军。
			var need := int(o.get("count", 2))
			var held := {}
			for uid in state.unit_state:
				if not state.is_alive(uid) or state.unit_side(uid) != side:
					continue
				var uhx2 := str(state.unit_state[uid].get("hex", ""))
				if uhx2 != "" and in_play_area(uhx2) and hex_north_of_rhine(uhx2):
					held[uhx2] = true
			for hx in held:
				var adj := 0
				for nb in (state.hexes[hx].get("nb") as Array):
					if held.has(str(nb)):
						adj += 1
				if adj >= need - 1:
					return {"met": true}
			return {"met": false, "reason": "下莱茵河以北没有相邻的 %d 个占领格" % need}
		"exit_steps":
			# 5.10：从 A42.07 出图的装甲步数（Guards Armoured / 43rd Inf）。
			# 只认 10 点里写明的两个师，且只数 type=armor 的算子。
			var need_steps := int(o.get("min", 1))
			var divs: Array = o.get("divisions", [])
			var armor_only := bool(o.get("armor_only", false))
			var got := 0
			for e in state.exit_log:
				if not (e is Dictionary):
					continue
				if str(e.get("side", "")) != side:
					continue
				var ediv := str(e.get("division", ""))
				if not divs.is_empty() and not divs.has(ediv):
					continue
				if armor_only:
					var ehx_uid := str(e.get("uid", ""))
					var ed: Dictionary = state.unit_def(ehx_uid)
					if not _is_armored_step_unit(ed, ehx_uid):
						continue
				got += int(e.get("steps", 0))
			return {"met": got >= need_steps,
				"reason": "已出图 %d/%d 步" % [got, need_steps]}
		"exit_units":
			# 5.11/5.12 的 Guards/Irish/HHC 是增援，开局不在 unit_state。只遍历
			# 在场单位会把“尚未到场”当成“已经撤出”，也会让先到的少量单位
			# 提前触发全撤。这里按作品单位定义取完整编成池，再从运行态排除
			# 已消灭单位（原文 excluding eliminated / minus destroyed）。
			var divs2: Array = o.get("divisions", [])
			var names: Array = o.get("name_match", [])
			var need_all := bool(o.get("require_all", true))
			var pool := _exit_unit_pool(state, side, divs2, names)
			var total := pool.size()
			var done := 0
			var latest_turn := 0
			var still_on := []
			for uid in pool:
				var st: Dictionary = state.unit_state.get(str(uid), {})
				if st.is_empty() or not bool(st.get("exited", false)):
					still_on.append(str(uid))
					continue
				done += 1
				var et := 0
				for e2 in state.exit_log:
					if str(e2.get("uid", "")) == str(uid):
						et = int(e2.get("turn", 0))
				if et > latest_turn:
					latest_turn = et
			if total == 0:
				return {"met": false,
					"reason": "编成池没有匹配单位（师别/名称条件为空或单位定义缺失）"}
			var cap := int(o.get("max_losses", 0))
			if cap > 0:
				# 5.11 的作废条件是「Irish Guards 与 HHC 各自」损失不超过 2，
				# 所以按每个名称关键词分别计数，而不是合在一起算。
				var per: Array = names if not names.is_empty() else [""]
				for n in per:
					var lost_n := _exit_group_losses(state, divs2, [] if str(n) == "" else [str(n)])
					if lost_n > cap:
						return {"met": false,
							"reason": "%s 损失 %d 个，超过上限 %d，胜利点作废" % [str(n), lost_n, cap]}
			if not need_all:
				return {"met": done >= int(o.get("min", 1)), "reason": "已撤出 %d" % done}
			if not still_on.is_empty():
				return {"met": false,
					"reason": "还有 %d 个单位未撤出（%s）" % [still_on.size(),
						", ".join(still_on.slice(0, 3))]}
			# grade_by_turn：按最晚一个单位的撤出回合给分（5.11 第 5 回合 2VP，
			# 第 6/7 回合 1VP）。
			var grades = o.get("grade_by_turn", {})
			if grades is Dictionary and not grades.is_empty():
				var best := 0
				for k in grades:
					if latest_turn <= int(k) and int(grades[k]) > best:
						best = int(grades[k])
				return {"met": best > 0, "vps": best,
					"reason": "最晚撤出回合 %d，得 %d VP" % [latest_turn, best]}
			return {"met": true, "reason": "全部撤出（最晚第 %d 回合）" % latest_turn}
		"loss_cap":
			# 5.12 前置条件：Guards 被消灭的算子不超过 3 个。
			var lost_cap := _exit_group_losses(state,
				o.get("divisions", []), o.get("name_match", []))
			var cap_l := int(o.get("max", 3))
			return {"met": lost_cap <= cap_l,
				"reason": "Guards 已损失 %d/%d" % [lost_cap, cap_l]}
		"manual":
			return {"manual": true, "reason": str(o.get("reason", "需人工判定"))}
	return {"manual": true, "reason": "未知 objective 类型 %s" % str(o.get("type", ""))}


## 只标剧本按编制点名的单位。等级 2 表示两套撤离条件都需要的核心部队。
func victory_counter_marks(state) -> Dictionary:
	var marks := {}
	for o in _scenario_objectives():
		if o.get("type", "") not in ["exit_units", "exit_steps"]:
			continue
		var rank := 2 if o.get("id", "") == "exit_guards_minor" else 1
		for uid in state.unit_defs:
			var ud: Dictionary = state.unit_def(uid)
			if ud.get("side", "") != o.get("side", "allied"):
				continue
			if not _exit_unit_matches(ud, o.get("divisions", []), o.get("name_match", [])):
				continue
			if o.get("armor_only", false) and not _is_armored_step_unit(ud, uid):
				continue
			marks[uid] = maxi(rank, int(marks.get(uid, 0)))
	return marks


## 和结算共用编成池与控制判定。空防和失控分开，未入场也不能算撤出。
func victory_watch(state, marks: Dictionary) -> Dictionary:
	if scenario.get("scenarioId", "") != "5.12":
		return {}
	var ring := vp_map_hexes(state)
	var summary := {"core": 0, "core_done": 0, "done": 0, "pending": [], "other": [],
		"waiting": 0, "core_waiting": 0, "lost": 0, "limit": 3,
		"total": 0, "ring": ring, "empty": [], "missing": []}
	for o in _scenario_objectives():
		if o.get("type", "") == "loss_cap":
			summary.limit = int(o.max)
			summary.lost = _exit_group_losses(state, o.get("divisions", []), o.get("name_match", []))
	for h in ring:
		if not _controlled_by(state, h, "allied"):
			summary.missing.append(h)
		elif state.hex_units(h).is_empty():
			summary.empty.append(h)
	var destroyed := _destroyed_ids(state)
	for uid in marks:
		var core: bool = marks[uid] == 2
		if _removed_from_pool(state, uid, destroyed):
			continue
		summary.total += 1
		if core:
			summary.core += 1
		if state.is_exited(uid):
			summary.done += 1
			if core:
				summary.core_done += 1
		elif state.is_on_map(uid):
			if core:
				summary.pending.append(uid)
			else:
				summary.other.append(uid)
		else:
			summary.waiting += 1
			if core:
				summary.core_waiting += 1
	summary.held = ring.size() - summary.missing.size()
	return summary


func _exit_unit_matches(ud: Dictionary, divisions: Array, names: Array) -> bool:
	if not divisions.is_empty() and not divisions.has(str(ud.get("division", ""))):
		return false
	if not names.is_empty():
		var nm := str(ud.get("name", ""))
		var hit := false
		for n in names:
			if nm.find(str(n)) >= 0:
				hit = true
				break
		if not hit:
			return false
	return true


func _destroyed_ids(state) -> Dictionary:
	var destroyed := {}
	for e in state.eliminated:
		if e is Dictionary:
			destroyed[str(e.get("id", ""))] = true
	return destroyed


func _removed_from_pool(state, uid: String, destroyed: Dictionary) -> bool:
	return destroyed.has(uid) or (state.unit_state.has(uid) and not state.is_alive(uid))


## 从完整编成排除已消灭单位，保留尚未入场的增援。
func _exit_unit_pool(state, side: String, divisions: Array, names: Array) -> Dictionary:
	var pool := {}
	var destroyed := _destroyed_ids(state)
	for uid in state.unit_defs:
		var ud: Dictionary = state.unit_def(str(uid))
		if str(ud.get("side", "")) != side:
			continue
		if not _exit_unit_matches(ud, divisions, names):
			continue
		if _removed_from_pool(state, str(uid), destroyed):
			continue
		pool[str(uid)] = true
	return pool


func _exit_group_losses(state, divisions: Array, names: Array) -> int:
	var lost := 0
	for e in state.eliminated:
		if not (e is Dictionary):
			continue
		var ud: Dictionary = state.unit_def(str(e.get("id", "")))
		if _exit_unit_matches(ud, divisions, names):
			lost += 1
	return lost


func _scenario_victory_vp(state) -> Dictionary:
	var objectives := _scenario_objectives()
	var vp := 0
	var max := 0
	var details: Array = []
	var manual_count := 0
	var allied_win := false
	var german_win := false
	var level := ""
	var results := {}
	for o in objectives:
		if not (o is Dictionary):
			continue
		var oid := str(o.get("id", ""))
		var res := _eval_objective(state, o)
		results[oid] = res
		var label := str(o.get("label", o.get("id", "胜利条件")))
		var pts := int(o.get("vps", 0))
		max += int(o.get("maxVps", pts))
		if bool(res.get("manual", false)):
			manual_count += 1
			details.append("人工判定：%s（%s）" % [label, str(res.get("reason", ""))])
			continue
		if bool(res.get("penalty", false)):
			var pen := int(res.get("vps", 0))
			vp += pen
			details.append("扣分：%s（%+d）" % [label, pen])
			continue
		if bool(res.get("met", false)):
			var got := int(res.get("vps", pts))
			vp += got
			details.append("已达成：%s（%+d）" % [label, got])
		else:
			details.append("未达成：%s（%s）" % [label, str(res.get("reason", ""))])
	# `win:true` 不能逐条取或：5.10 的 exit 必须同时有 trace，5.12 的 exit
	# 必须同时控制 E41.20 周边并满足损失上限。requires 里的 objective 都达成
	# 才允许该条 win 生效。
	for o in objectives:
		if not (o is Dictionary) or not bool(o.get("win", false)):
			continue
		var own_res: Dictionary = results.get(str(o.get("id", "")), {})
		# 人工判定的 objective 不能自动置胜；它只计入 provisional，留给裁判/玩家。
		if bool(own_res.get("manual", false)):
			continue
		# win 条件自身也必须达成；requires 只是额外前置。
		if not bool(own_res.get("met", false)):
			continue
		var reqs: Array = o.get("requires", [])
		var ok_req := true
		for rid in reqs:
			var rr: Dictionary = results.get(str(rid), {})
			if bool(rr.get("manual", false)) or not bool(rr.get("met", false)):
				ok_req = false
				break
		if not ok_req:
			continue
		if str(o.get("side", "allied")) == "allied":
			allied_win = true
			if o.get("id") == "exit_guards_major":
				level = "major"
			elif o.get("id") == "exit_guards_minor" and level == "":
				level = "minor"
		else:
			german_win = true
	var win_at := int(scenario.get("victory", {}).get("winAtVp", 0)) \
		if scenario.get("victory", {}) is Dictionary else 0
	if win_at > 0:
		allied_win = vp >= win_at
		german_win = not allied_win
	else:
		if not allied_win and not german_win:
			var default_winner := str(scenario.get("victory", {}).get("defaultWinner", "")) \
				if scenario.get("victory", {}) is Dictionary else ""
			if default_winner == "allied":
				allied_win = true
				german_win = false
			elif default_winner == "german":
				german_win = true
				allied_win = false
	var result := {"vp": vp, "max": max, "details": details, "allied_win": allied_win,
		"german_win": german_win, "provisional": manual_count > 0,
		"manual": manual_count}
	if scenario.get("scenarioId") == "5.12":
		result["victory_level"] = level if state.game_over else ""
		if state.game_over and level != "":
			details.push_front("盟军大胜" if level == "major" else "盟军小胜")
	return result


## 胜利只在剧本结束时生效：进行中算 VP 与目标明细，但不把任何一方标成胜者。
## 结束以后（GameState._end_player_turn 置 game_over）才放行 allied_win/german_win。
func _gate_victory(state, out: Dictionary) -> void:
	out["final"] = bool(state.game_over)
	if not state.game_over:
		out["allied_win"] = false
		out["german_win"] = false


func compute_vp(state) -> Dictionary:
	var key := "%d/%d/%d/%d" % [int(state.turn), int(state.phase),
		int(state.state_revision), int(bool(state.game_over))]
	if key == _vp_key and not _vp_cache.is_empty():
		return _vp_cache
	var out := _campaign_vp(state) if _scenario_objectives().is_empty() else _scenario_victory_vp(state)
	_gate_victory(state, out)
	_vp_key = key
	_vp_cache = out
	return out


func _arnhem_supply(state) -> Dictionary:
	# 4.0 原文是「Airborne units in the city of Arnhem」——阿纳姆城区是连成一片的
	# 城格（A.49.4–A.49.10 一带，含 A.49.7 浮桥格），不是单格 A.49.6；
	# 也不能拿所有 city_hex 顶替（A 图上还有别的城镇）。所以从印刷的阿纳姆格
	# 出发，沿 city_hex 邻接取整个城区连通块。
	var city_hexes: Array = _arnhem_city_hexes(state)
	# 一次遍历算子统计城区里的盟军空降单位与敌军格：逐格调 hex_units_side/
	# enemy_units_at 每次都会扫全部单位（5.4 有 388+ 枚，26 个城格 = 50 次全表扫描）。
	var airborne_hexes := {}
	var enemy_hexes := {}
	for uid in state.unit_state:
		if not state.is_alive(uid):
			continue
		var uhx := str(state.unit_state[uid].get("hex", ""))
		if uhx == "":
			continue
		if state.unit_side(uid) == "allied":
			if _is_airborne(state.unit_def(uid)):
				airborne_hexes[uhx] = true
		else:
			enemy_hexes[uhx] = true
	var occupied := false
	for hx in city_hexes:
		var hx_s := str(hx)
		if not airborne_hexes.has(hx_s):
			continue
		occupied = true
		if not enemy_hexes.has(hx_s) and _xxx_trace_to(state, hx_s):
			return {"occupied": true, "supplied": true}
	return {"occupied": occupied, "supplied": false}


func _campaign_vp(state) -> Dictionary:
	var recorded: bool = state.vp_ledger.has(CAMPAIGN_SUPPLY)
	if not recorded and state.game_over:
		# 旧存档若已越过判定时点，当前盘面无法还原当时的补给线。
		var missing := "缺少最后一个盟军补给阶段的记录，无法自动判胜。"
		return {"vp": 0, "max": 1, "objective": "待核对", "details": [missing],
			"summary": missing, "provisional": true, "timing": CAMPAIGN_TIMING,
			"allied_win": false, "german_win": false}
	var status: Dictionary = state.vp_ledger[CAMPAIGN_SUPPLY] if recorded else _arnhem_supply(state)
	var win := bool(status["supplied"])
	var reason := "XXX 军补给线已接通阿纳姆城内的盟军空降单位"
	if not status["occupied"]:
		reason = "阿纳姆城内无盟军空降单位"
	elif not win:
		reason = "XXX 军补给线未接通阿纳姆城内的盟军空降单位"
	if recorded:
		reason = "最后一个盟军补给阶段，" + reason
	return {"vp": int(win), "max": 1, "details": [reason], "timing": CAMPAIGN_TIMING,
		"allied_win": win, "german_win": not win, "arnhem_supplied": win}


func is_reconstructable(_unit_def: Dictionary) -> bool:
	return false


func artillery_cap(_side: String, _weather_name: String, _roll: int) -> int:
	# INS uses Artillery Ammunition pools, not a weather-driven barrage cap.
	return 999


func overrun_requires_exploit() -> bool:
	return rules.overrun_requires_exploit() if rules != null else true


func overrun_ignores_target_terrain_cost() -> bool:
	return rules.overrun_ignores_target_terrain_cost() if rules != null else true


## INS 1.17 让突袭“2MP 全包、不看目标格地形”，所以本作关掉 6.0c 的 2MP 上限。
const OVERRUN_NO_TERRAIN_CAP := 999.0


func overrun_max_target_terrain_mp() -> float:
	return OVERRUN_NO_TERRAIN_CAP


func overrun_allowed_in_weather(_weather_name: String) -> bool:
	return true


func overrun_from_overstack_allowed() -> bool:
	return rules.overrun_from_overstack_allowed() if rules != null else false


## INS 1.5: stacking is only enforced at the end of Movement and Exploitation.
func overstack_check_phases(_side: String = "") -> Array:
	return ["movement", "exploitation"]


## INS 1.14: four units per turn may cross a ferry (both directions together).
func ferry_capacity_per_turn() -> int:
	return rules.ferry_capacity_per_turn() if rules != null else 0


## INS 2.1e: 落进 Polder 的单位当回合不能移动、也不能道路行军。
## 5.11/5.12 另有剧本例外：首回合落地的盟军空降兵可以无视这条，
## 之后各回合照常生效（数据里 `polderNoMoveFromTurn` = 从第几回合起限制）。
func landing_no_move(hex_features: Dictionary, turn_no: int = 0) -> bool:
	if rules == null or not bool(rules.profile_data.get("airDrop", {}).get("polderNoMoveOnLanding", false)):
		return false
	if turn_no > 0 and scenario is Dictionary and scenario.has("polderNoMoveFromTurn"):
		if turn_no < int(scenario.get("polderNoMoveFromTurn", 1)):
			return false
	return (hex_features.get("terrains", []) as Array).has("Polder")


## INS 1.15b：工兵可以在海线上造临时渡口（只有本方能用）。
func has_engineer_ferries() -> bool:
	return true


## INS 1.15c：桥接单位掷 4-6 成桥（1-3 下个移动阶段再试）。
func bridge_build_rolls() -> Array:
	return rules.bridge_build_rolls() if rules != null else []


## INS 1.15a/b/c：工兵作业的联机候选与执行统一走核心 GameState，
## 单机界面与裁判校验共用同一份判定。
func engineer_candidates(state, uid: String, kind: String) -> Array:
	if kind not in ["ferry", "setup_ferry", "ferry_down", "bridge"]:
		return []
	return state.engineer_candidates(uid, kind)


func engineer_apply(state, uid: String, spans: Array, kind: String) -> Dictionary:
	if kind == "ferry" or kind == "setup_ferry":
		var rf: Dictionary = state.create_ferry(uid, spans, kind == "setup_ferry")
		if bool(rf.get("ok", false)):
			return {"handled": true, "ok": true, "work": rf.get("work", {})}
		return {"handled": true, "ok": false,
			"reason": _engineer_reason_text(str(rf.get("reason", "")))}
	if kind == "bridge":
		var rb: Dictionary = state.build_bridge(uid, spans)
		if rb.is_empty():
			return {"handled": true, "ok": false, "reason": "本作没有架桥规则"}
		if not bool(rb.get("ok", false)):
			return {"handled": true, "ok": false,
				"reason": _engineer_reason_text(str(rb.get("reason", "")))}
		return {"handled": true, "ok": true,
			"built": bool(rb.get("built", false)), "roll": int(rb.get("roll", 0))}
	return {"handled": false}


func _engineer_reason_text(code: String) -> String:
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
		"not_setup":
			return "现在不是本方初设阶段"
	return "不能在这里作业"


## INS-1.5: overstack at end of movement is destroyed; after a retreat it is DG.
## These are work special rules, not SCS 1.8 defaults.
func overstack_effect(context: String) -> String:
	if context == "retreat":
		var after := rules.overstack_after_retreat() if rules != null else "dg"
		return "dg_defer" if after == "dg" else after
	if context == "end":
		return "none"    # INS 1.5 checks only Movement/Exploitation, not turn end
	if rules == null:
		return "destroy"
	return rules.overstack_at_end_of_phase()


## INS 1.5：超堆叠只在移动/进击阶段结束时处理，战斗前不做消灭检查。
func checks_overstack_at_combat() -> bool:
	return false


## INS 地图底部印刷的 Turn Record Track：17 回合排成两行，1–9 在上、10–17 在下。
## 上面另有一条 0–9 的 Artillery Ammunition Record Track；这里只取回合格。
## 格内是日期/天气，不能再盖援军条，所以 reinf_band=false。
func turn_track() -> Dictionary:
	return {
		"x": 6756.0, "y": 6809.0,
		"cell_w": 150.0, "cell_h": 110.0,
		"step_x": 166.5, "step_y": 130.0,
		"cols": 9, "rows": 2, "turns": 17,
		"marker_size": 30.0, "reinf_band": false,
	}


## INS 1.8b：D 幅左下角印刷的 Artillery Ammunition Record Track（0–9）。
## 四个池各有一对 x10 / x1 标记；x10 放十位、x1 放个位，和实体计数器一致。
## 轨道框几何按 ins.png 原始图坐标量取（16955×7394），不是格心坐标。
func ammo_track_layout(_state) -> Dictionary:
	var boxes := []
	var x0 := 6756.0
	var y0 := 6648.0
	var cw := 132.0
	var ch := 117.0
	var step := 153.5
	var vals := []
	for i in 10:
		var bx := x0 + step * float(i)
		vals.append(i)
		boxes.append([bx, y0, bx + cw, y0 + ch])
	var marker_root := "res://assets/markers/ins/"
	return {
		"caption": "炮兵弹药",
		"compactDigits": true,
		"markerMax": 48.0,
		"cards": [],
		"boxes": [],
		"startBox": "",
		"tracks": [{
			"id": "ammo",
			"orientation": "h",
			"values": vals,
			"boxes": boxes,
			"rect": [x0, y0, x0 + step * 9.0 + cw, y0 + ch],
		}],
		"markers": {
			"Axis1": marker_root + "Axis_Artyx1.png",
			"Axis10": marker_root + "Axis_Artyx10.png",
			"1AB1": marker_root + "1AB_ArtyAmmox1.png",
			"1AB10": marker_root + "1AB_ArtyAmmox10.png",
			"821": marker_root + "82ArtyAmmox1.png",
			"8210": marker_root + "82ArtyAmmox10.png",
			"1011": marker_root + "101ArtyAmmox1.png",
			"10110": marker_root + "101ArtyAmmox10.png",
		},
		"bindings": [
			{"group": "axis", "track": "ammo", "metric": "AMMO-GER",
				"ones": "Axis1", "tens": "Axis10", "label": "德军"},
			{"group": "1ab", "track": "ammo", "metric": "AMMO-1ABN",
				"ones": "1AB1", "tens": "1AB10", "label": "1 空降"},
			{"group": "82", "track": "ammo", "metric": "AMMO-82",
				"ones": "821", "tens": "8210", "label": "82 空降"},
			{"group": "101", "track": "ammo", "metric": "AMMO-101",
				"ones": "1011", "tens": "10110", "label": "101 空降"},
			{"group": "allied", "track": "ammo", "metric": "AMMO-ALLIED",
				"ones": "1AB1", "tens": "1AB10", "label": "盟军"},
		],
	}


## 轨道只读当前存量的池；无限池（AMMO-XXX-UNLIM）不进轨道。
func ammo_track_values(state) -> Dictionary:
	var out := {}
	for pool in ["AMMO-GER", "AMMO-ALLIED", "AMMO-1ABN", "AMMO-82", "AMMO-101"]:
		if state.ammo.has(pool):
			out[pool] = state.ammo_points(pool)
	return out


## INS 1.7：友军在 DG Removal 清除混乱。
func on_cleanup(state, side: String) -> void:
	state.clear_dg(side)


## 5.8、5.11 的补给目标均在双方完成各自的玩家回合后记账。
func on_player_turn_end(state, side: String) -> void:
	if side == state.first_side:
		return
	for o in _scenario_objectives():
		var target := normalize_hex(str(o.get("to", "")), state.hexes)
		var id := str(o.get("id", ""))
		match str(o.get("type", "")):
			"blocked_supply_streak":
				var key := "ins_blocked_supply:%s:%d" % [id, int(state.turn)]
				state.vp_ledger[key] = not _xxx_corps_map(state).has(target)
				_vp_key = ""
			"supply_trace_per_turn":
				if int(state.turn) < int(o.get("fromTurn", 1)):
					continue
				var source := normalize_hex(str(o.get("from", "")), state.hexes)
				var key := "ins_supply:%s:%d" % [id, int(state.turn)]
				var supplied := _xxx_trace_to(state, target, [source])
				state.vp_ledger[key] = int(o.get("vpsPerTurn", 1)) if supplied else 0
				_vp_key = ""


## INS 2.1-2.4：空降 / DZ-LZ / 投送点流程。
func make_airdrop(state):
	return AIRDROP_SCRIPT.new(state)


## INS 1.15 / 3.2：桥标记与架桥流程。
func make_bridges(state):
	return BRIDGE_SCRIPT.new(state)


## INS 2.5：离图炮兵池（没有声明 off_map_artillery 的剧本返回 null）。
func make_offmap(state):
	if off_map_artillery().is_empty():
		return null
	var m = OFFMAP_SCRIPT.new()
	m.setup(state)
	return m


## 空降编成显示名（2.1a 的四个师/旅）。
func division_label(division: String) -> String:
	match division:
		"1st British Airborne Division": return "1 空降师"
		"82nd US Airborne Division": return "82 空降师"
		"101st US Airborne Division": return "101 空降师"
		"1st Polish Airborne Brigade": return "波兰旅"
	return ""


## 空降名册顺序：1ABN → 82 → 101 → 波兰旅。
func division_order() -> Array:
	return [
		"1st British Airborne Division",
		"82nd US Airborne Division",
		"101st US Airborne Division",
		"1st Polish Airborne Brigade",
	]


## 编制级 AI 指挥：盟军按空降师/旅 + 三十军分组；配属给空降师的装甲归该师，
## 其余 43 师、近卫装甲师、三十军直属与荷兰旅合为「三十军」。德军沿用基类
## 按 formation 的 Kampfgruppe/师分组。
func ai_formations(state, side: String) -> Array:
	if state == null or state.unit_defs == null:
		return []
	if side != "allied":
		return super.ai_formations(state, side)
	var buckets := {
		"1abn": [], "82abn": [], "101abn": [], "polish": [], "xxx_corps": [],
	}
	for raw in _ai_present_unit_ids(state, side):
		var uid := str(raw)
		var d: Dictionary = state.unit_defs.get(uid, {})
		if d.is_empty():
			continue
		var dv = d.get("division", "")
		var div := str(dv) if dv != null else ""
		var key := "xxx_corps"
		match div:
			"1st British Airborne Division":
				key = "1abn"
			"82nd US Airborne Division", "attached to 82nd US Airborne Division":
				key = "82abn"
			"101st US Airborne Division", "attached to 101st US Airborne Division":
				key = "101abn"
			"1st Polish Airborne Brigade":
				key = "polish"
		(buckets[key] as Array).append(uid)
	var specs := [
		["1abn", "1 空降师"],
		["82abn", "82 空降师"],
		["101abn", "101 空降师"],
		["polish", "波兰旅"],
		["xxx_corps", "三十军"],
	]
	var out: Array = []
	for spec in specs:
		var ids: Array = buckets[spec[0]]
		if ids.is_empty():
			continue
		out.append({"id": spec[0], "label": spec[1], "unit_ids": ids})
	return out


## 1.8b/2.1g 弹药池：德军一池；盟军按剧本口径单池或空降师分池。
func ammo_pools(side: String) -> Array:
	if side == "german":
		return ["AMMO-GER"]
	if side == "allied":
		return ["AMMO-ALLIED", "AMMO-1ABN", "AMMO-82", "AMMO-101", "AMMO-XXX-UNLIM"]
	return []


## 1.8b 顶栏弹药：德军写「弹药 X」；盟军写「弹药 X Y Z」，按三师底色分色，
## XXX 军无限不占位。5.6 单盟军池只写一个数。数字直接读当前池，炮击/空投后刷新即变。
func ammo_readout(state, side: String) -> Dictionary:
	if state == null or not (state.ammo is Dictionary):
		return {}
	if side == "german":
		if not state.ammo.has("AMMO-GER"):
			return {}
		var n: int = int(state.ammo_points("AMMO-GER"))
		return {
			"title": "弹药",
			"entries": [{"text": "∞" if n < 0 else str(n), "color": AMMO_COLOR_NORMAL}],
			"tooltip": "德军全局弹药：黄色炮兵每次炮击耗 1 点（1.8b）。",
		}
	if side != "allied":
		return {}
	if state.ammo.has("AMMO-ALLIED"):
		var single: int = int(state.ammo_points("AMMO-ALLIED"))
		return {
			"title": "弹药",
			"entries": [{"text": "∞" if single < 0 else str(single), "color": AMMO_COLOR_NORMAL}],
			"tooltip": "盟军共用弹药池：黄色炮兵每次炮击耗 1 点（1.8b）。",
		}
	var entries: Array = []
	for item in [
		["AMMO-1ABN", AMMO_COLOR_1ABN],
		["AMMO-82", AMMO_COLOR_82],
		["AMMO-101", AMMO_COLOR_101],
	]:
		var pool := str(item[0])
		if not state.ammo.has(pool):
			continue
		var pts: int = int(state.ammo_points(pool))
		entries.append({"text": "∞" if pts < 0 else str(pts), "color": item[1]})
	if entries.is_empty():
		return {}
	return {
		"title": "弹药",
		"entries": entries,
		"tooltip": "1 空降（红）、82 空降（浅绿）、101 空降（深绿）；XXX 军弹药无限，不显示。黄色炮兵每次炮击耗 1 点（1.8b）。",
	}

## INS-1.8a 断补效果由作品规定（SCS 1.8 §12.2）：登记进编译后的规则集，
## 让「攻击 0 / 防守半 / 移动半 / 无 ZOC / 无 Exploit / 有弹药的炮兵照常射击」
## 带着条款出处；运行时从编译后的规则集读，值只有这一份。
func rules_overlay() -> Dictionary:
	return {
		"layer": "work",
		"id": "ins",
		"rulePrefix": "INS",
		"constants": {
			"effects.oos.attack": {"value": 0.0, "rule": "INS 1.8a Out of Supply Effects: cannot attack"},
			"effects.oos.defense": {"value": 0.5, "rule": "INS 1.8a defend at half strength"},
			"effects.oos.movement": {"value": 0.5, "rule": "INS 1.8a move at half MA"},
			"effects.oos.zoc": {"value": false, "rule": "INS 1.8a have no ZOC"},
			"effects.oos.exploit": {"value": false, "rule": "INS 1.8a lose Exploitation"},
			"effects.oos.barrage": {"value": true, "rule": "INS 1.8a OOS artillery with ammo fires normally"},
		},
	}
