extends WorkProfile
## Fallschirmjäger (SCS 1.8, Fortress Holland) — work-layer profile.
## Work differences only; the series engine stays untouched.

var tables: RefCounted
var rules: RefCounted
var fire_support: RefCounted
var air_support: RefCounted
var special_units: RefCounted
var engineers: RefCounted
var air_data: Dictionary = {}
var _tec: Dictionary = {}
var _crt: Dictionary = {}
var _scenario: Dictionary = {}
var _turn_track: Dictionary = {}
var _panel_data: Dictionary = {}
var _marker_paths: Dictionary = {}
## 站立弹幕标记：算子 id → 标记 id（源库 FJ_Markers.json 的 barrage 条目都带 for_counter）。
var _barrage_markers: Dictionary = {}
var _track_bindings: Array = []
var _victory_rules: Dictionary = {}
var _map_features: Dictionary = {}
var _places: Dictionary = {}
var _ferry_records: Array = []
var _ferries: Dictionary = {}
var _sea_links: Dictionary = {}


func _init() -> void:
	data_dir = "res://data/works/fj/"
	var wd := _read_json(data_dir + "work.json")
	default_scenario_id = str(wd.get("defaultScenario", ""))


func load_work(dir: String) -> bool:
	if not super.load_work(dir):
		return false
	map_image = "res://assets/map/fj.png"
	default_scenario_id = str(work_data.get("defaultScenario", ""))
	_tec = _read_json(data_dir + "tec.json")
	_crt = _read_json(data_dir + "crt.json")
	air_data = _read_json(data_dir + "airdrop.json")
	_victory_rules = _read_json(data_dir + "victory.json")
	if not _victory_rules.has_all(["locations", "captures", "losses", "refineryVP", "communications", "reinforcements", "evacuation"]):
		push_error("FJ §4.0 胜利条件数据不完整")
		return false
	_map_features = _read_json(data_dir + "map_features.json")
	_places = _map_features.get("places", {})
	var crossings := _read_json(data_dir + "map_ferries.json")
	_ferry_records = crossings.get("items", [])
	if _places.is_empty() or not _map_features.has("northSea") \
			or int(crossings.get("count", -1)) != _ferry_records.size():
		push_error("FJ 地图要素或渡口数据不完整")
		return false
	tables = load("res://scripts/works/fj/tables.gd").new()
	tables.configure(_tec, _crt)
	rules = load("res://scripts/works/fj/rules.gd").new()
	return true


func side_ids() -> Array:
	return ["axis", "allied"]


## 2.3–2.7：空降/空运是把名册逐枚安排到落点，默认展开；但允许和 INS 一样收起，
## 收起后由左侧「可用空降」按钮重新打开。
func airdrop_window_pinned() -> bool:
	return false


## 落完一枚后自动选中同一入场方式的下一枚，玩家可以直接接着点图。
func airdrop_auto_advance() -> bool:
	return true


## FJ 规则原文用「飘散」指伞兵/空投落点的散落，不写成「散射」。
func scatter_label() -> String:
	return "飘散"


func side_name(side: String) -> String:
	if side == "axis":
		return "德军"
	if side == "allied":
		return "荷兰与盟军"
	return side


func side_color(side: String) -> Color:
	return Color("#6b7f5a") if side == "axis" else Color("#d08a2e")


## 4.0 的 VP 目标（桥/机场）：德控红、荷军（盟军）控蓝。
func vp_color(side: String) -> Color:
	if side == "axis":
		return Color(0.78, 0.16, 0.16)
	if side == "allied":
		return Color(0.12, 0.36, 0.78)
	return super.vp_color(side)


## 目标桥/机场开局由荷军据守，初设没设 control 的格按盟军兜底（不存在中立格）。
func default_control(_state, _hx: String) -> String:
	return "allied"


## 4.0 的炼油厂（36.28/37.28）也是胜利条件格：德军控住且未被摧毁时值
## `refineryVP`，判据同 compute_vp 的 in_play_area，只在战场内的剧本才标。
func vp_extra_hexes(_state) -> Array:
	var out: Array = []
	for hx in _places.get("refinery", []):
		var key := str(hx)
		if in_play_area(key):
			out.append(key)
	return out


## FJ 4.0a–f 的计分项清单：剧本页与局内胜利条件窗共用这一份中文文本，
## 条目按本剧本实际的桥/机场、俘虏、增援、交通线、损失、撤离拼出来，不留空话。
func victory_score_lines(victory: Dictionary) -> Array:
	var out: Array = []
	if str(victory.get("mode", "")) != "points":
		# 5.1 只判「四桥全控」、5.2 只判机场/首脑，胜负不看 VP 差值，不铺计分表。
		return out
	var sites: Array = []
	var total := 0
	for loc in victory.get("locations", []):
		if not loc is Dictionary:
			continue
		var loc_vp := int(loc.get("vp", 0))
		total += loc_vp
		sites.append("%s %s +%d" % [str(loc.get("name", "")), _score_hexes(loc), loc_vp])
	var refinery: Array = []
	for hx in _places.get("refinery", []):
		if in_play_area(str(hx)):
			refinery.append(str(hx))
	if not refinery.is_empty():
		var refinery_vp := int(_victory_rules.get("refineryVP", 0))
		total += refinery_vp
		sites.append("BPM 炼油厂 %s +%d" % ["/".join(PackedStringArray(refinery)), refinery_vp])
	if not sites.is_empty():
		out.append("目标格（德控即得分，合计 %d）：%s" % [total, "、".join(PackedStringArray(sites))])
	var axis_caps: Array = []
	var allied_caps: Array = []
	var timing_items := 0
	for uid in victory.get("captures", {}):
		var item: Dictionary = victory["captures"][uid]
		var cap_vp := int(item.get("vp", 0))
		# victory.json 每个俘虏条目自带 loyal：荷方人物/黄金被德军俘获得德军分，
		# 德军将领被荷军俘获得荷军分。作品层读数据，不推断。
		if bool(item.get("timing", false)):
			timing_items += 1
		var text := "%s +%d" % [str(item.get("name", uid)), cap_vp]
		if str(item.get("loyal", "allied")) == "axis":
			allied_caps.append(text)
		else:
			axis_caps.append(text)
	var capture_text := ""
	if not axis_caps.is_empty():
		capture_text = "德军俘获 %s" % "、".join(PackedStringArray(axis_caps))
	if not allied_caps.is_empty():
		capture_text += ("" if capture_text == "" else "；") \
			+ "荷军俘获德军将领 %s" % "、".join(PackedStringArray(allied_caps))
	if capture_text != "":
		out.append("俘获得分：" + capture_text)

	var evacuations: Array = _victory_rules.get("evacuation", [])
	if not evacuations.is_empty() and timing_items > 0:
		var pieces: Array = []
		for award in evacuations:
			pieces.append("第 %d 回合前 +%d" % [int(award.get("throughTurn", 0)), int(award.get("vp", 0))])
		out.append("女王／政府撤离（4.0f，德军得分）：%s" % "、".join(PackedStringArray(pieces)))

	var communications: Array = victory.get("communications", [])
	if not communications.is_empty():
		var line: Dictionary = _victory_rules.get("communications", {})
		out.append("交通线（最多 +%d）：从 %s 沿指定路线数到首个被荷军占据或相邻的阻断格（含该格），格数 ÷%d 四舍五入" % [
			int(line.get("max", 0)), str(communications[0]), int(line.get("hexesPerPoint", 1))])

	var costs: Array = victory.get("reinforcementCosts", [])
	if not costs.is_empty():
		var pieces: Array = []
		for cost in costs:
			pieces.append("%s +%d" % [str(cost.get("name", "")), int(cost.get("vp", 0))])
		out.append("荷军增援入场（4.0e(3)）：%s" % "、".join(PackedStringArray(pieces)))

	var losses: Dictionary = _victory_rules.get("losses", {})
	if not losses.is_empty():
		out.append("德军损失（记荷军分）：每 %d 个被消灭伞兵排 +1、每 %d 架 Ju-52 +1，终局四舍五入" % [
			int(losses.get("paratroopersPerPoint", 0)), int(losses.get("ju52PerPoint", 0))])
	return out


## 剧本页右栏的小框只放「一项一句话」的紧凑版：格号清单、算式细节留给局内胜利条件窗。
## 与 victory_score_lines 读同一份剧本数据，不另立口径。
func victory_score_preview(victory: Dictionary) -> Array:
	var out: Array = []
	if str(victory.get("mode", "")) != "points":
		return out
	var sites := 0
	var total := 0
	for loc in victory.get("locations", []):
		if not loc is Dictionary:
			continue
		sites += 1
		total += int(loc.get("vp", 0))
	var refinery_vp := 0
	for hx in _places.get("refinery", []):
		if in_play_area(str(hx)):
			refinery_vp = int(_victory_rules.get("refineryVP", 0))
			break
	total += refinery_vp
	if sites > 0:
		out.append("目标格（德控即得分）：桥/机场 %d 处 + 炼油厂，合计 %d 分" % [sites, total])
	var axis_caps: Array = []
	var allied_caps: Array = []
	for uid in victory.get("captures", {}):
		var item: Dictionary = victory["captures"][uid]
		var text := "%s +%d" % [str(item.get("name", uid)), int(item.get("vp", 0))]
		if str(item.get("loyal", "allied")) == "axis":
			allied_caps.append(text)
		else:
			axis_caps.append(text)
	if not axis_caps.is_empty():
		out.append("俘获得分：%s" % "、".join(PackedStringArray(axis_caps)))
	if not allied_caps.is_empty():
		out.append("德军将领被俘：%s（记荷军分）" % "、".join(PackedStringArray(allied_caps)))
	var evacuations: Array = _victory_rules.get("evacuation", [])
	if not evacuations.is_empty():
		var pieces: Array = []
		for award in evacuations:
			pieces.append("第 %d 回合前 +%d" % [int(award.get("throughTurn", 0)), int(award.get("vp", 0))])
		out.append("女王／政府撤离：%s" % "、".join(PackedStringArray(pieces)))
	var communications: Array = victory.get("communications", [])
	if not communications.is_empty():
		var line: Dictionary = _victory_rules.get("communications", {})
		out.append("交通线：最多 +%d（每 %d 格 1 分）" % [
			int(line.get("max", 0)), int(line.get("hexesPerPoint", 1))])
	var costs: Array = victory.get("reinforcementCosts", [])
	if not costs.is_empty():
		out.append("荷军增援入场：4.0e(3)，%d 项按表计分" % costs.size())
	var losses: Dictionary = _victory_rules.get("losses", {})
	if not losses.is_empty():
		out.append("德军损失：每 %d 个伞兵排 +1、每 %d 架 Ju-52 +1（记荷军分）" % [
			int(losses.get("paratroopersPerPoint", 0)), int(losses.get("ju52PerPoint", 0))])
	return out


## 计分文本里的格号：多格地点用「/」串起来，单格地点直接用格号。
func _score_hexes(loc: Dictionary) -> String:
	var single := str(loc.get("hex", ""))
	if single != "":
		return single
	var hexes = loc.get("hexes", [])
	if not hexes is Array:
		return ""
	return "/".join(PackedStringArray(hexes))


func objective_side() -> String:
	return "axis"


## FJ 可选增援由盟军带回地图、德军得分：按钮沿用「德军 +N VP」正向口径。
func optional_reinforcement_cost_label(state, group: Dictionary) -> String:
	var cost := int(group.get("vpCost", 0))
	if cost <= 0:
		return ""
	return "%s +%d VP" % [state.side_name("axis"), cost]


func default_side() -> String:
	return "axis"


func default_player_side() -> String:
	return "axis"


func default_weather() -> String:
	return "clear"


## FJ 没有天气，但有昼夜回合（5/8/11/14 夜间停飞）。顶栏显示昼夜而不是“晴”。
func time_label(state) -> String:
	if state != null and state.airdrop_mod != null and state.airdrop_mod.is_night(state.turn):
		return "夜间"
	return "昼间"


func time_tooltip(_state) -> String:
	return "昼夜：昼间 / 夜间 · 夜间停飞 · 点击查看"


func time_lines(state) -> Array:
	if state != null and state.airdrop_mod != null and state.airdrop_mod.is_night(state.turn):
		return [
			"夜间停飞：空投、空运、空袭不可用",
			"地面移动、战斗、炮击照常",
			"夜间回合：第 5、8、11、14 回合",
		]
	return [
		"昼间：空中活动按正常规则执行",
		"夜间停飞（第 5、8、11、14 回合）结束",
		"地面移动、战斗、炮击照常",
	]


## 玩家回合开始的昼夜切换提醒（PVP 双方各自的回合开始各看一次）。
func turn_start_notice(state, prev_key: String) -> Dictionary:
	var d := super.turn_start_notice(state, prev_key)
	if not d.is_empty():
		d["title"] = "昼夜变化"
	return d


func setup_side_order() -> Array:
	return ["allied", "axis"]


func phase_order(side: String) -> Array:
	var phases := ["reorganization", "preBarrage"]
	if side == "axis":
		phases.append("airDrop")
	phases.append_array(["movement", "barrage", "combat", "exploitation", "supply", "dgRemoval"])
	return phases


func phase_enabled(state, _side: String, id: String) -> bool:
	if id == "supply":
		# 2.1a 德军、3.1b 荷兰军：前两回合都没有补给阶段。
		return not rules.no_supply_phase(state.turn)
	return true


func barrage_phases(_side: String) -> Array:
	return ["barrage"]


func artillery_cap(_side: String, _weather: String, _roll: int) -> int:
	return int(work_data["unitCount"])


func barrage_max_per_target() -> int:
	return int(work_data["unitCount"])


func barrage_unit_allowed(state, uid: String) -> bool:
	return not fire_support.busy(uid) \
		and not state.is_enemy_zoc(str(state.unit_state[uid]["hex"]), state.unit_side(uid))


func resolve_individual_barrage(state, uid: String, hx: String, rating: int) -> Dictionary:
	return fire_support.barrage_hex(state.unit_side(uid), rating, hx)


func reinforcement_window() -> bool:
	return true


func phase_label(id: String) -> String:
	match id:
		"reorganization": return "重整部队"
		"airDrop": return "空降 / 空运"
		"preBarrage": return "空中弹幕"
		"barrage": return "地面炮击"
		"dgRemoval": return "解除 DG"
	return super.phase_label(id)


func stacking_limit() -> int:
	return 4


func stacking_limit_for(_hex_features: Dictionary, _side: String) -> int:
	return 4


func overstack_check_phases(_side: String = "") -> Array:
	# SCS 4.0a：每个阶段结束时都查堆叠；FJ 1.3 只改上限与豁免类别，
	# 2.5a/2.6a 的落场步数/机场容量不是地面堆叠豁免，空降阶段末同样要查。
	return ["reinforcement", "preBarrage", "airDrop", "roadMarch", "movement",
		"barrage", "combat", "exploitation", "supply", "dgRemoval", "cleanup",
		"reorganization"]


func overstack_effect(context: String) -> String:
	if context == "retreat":
		return "defer"   # SCS 4.0a: defer to the next friendly Movement end
	if context == "end":
		return "none"    # FJ has no turn-end overstack check
	return "destroy"


func counts_for_stacking(unit: Dictionary) -> bool:
	return str(unit.get("class", "")) not in ["transport", "leader", "marker", "ship", "train"]


func terrain_mp(_tec: Dictionary, terrain: String, _weather: String, motorized: bool = false,
		unit: Dictionary = {}) -> float:
	if terrain == "Water" and unit.get("class") == "ship":
		return 1.0
	return tables.terrain_mp(terrain, unit.get("class") == "armor" if not unit.is_empty() else motorized)


func road_mp(_tec: Dictionary, kind: String, _weather: String, _motorized: bool = false) -> float:
	return tables.road_mp(kind)


func edge_cost(kind: String, _weather: String, unit_def: Dictionary = {}) -> float:
	var terrain: String = tables.edge_terrain(kind)
	return 0.0 if terrain == "" else tables.terrain_mp(terrain, unit_def.get("class") == "armor")


func attack_entry_allowed(state, _uid: String, _from: String, hx: String) -> bool:
	if not in_play_area(hx) or not state.hexes.has(hx):
		return false
	var terrain: Dictionary = state.hexes[hx]
	return not terrain.get("water", false) or terrain.get("full_hex_bridge", false)


## §1.1i. A prohibited crossing still permits regular combat and ZOC.
## The destination must pass attack_entry_allowed. Movement and advance
## retain their separate edge cost check.
func can_attack_across_edge(_kind: String, _weather: String) -> bool:
	return true


func overrun_approach_allowed(state, from: String, to: String) -> bool:
	var kind: String = state.edge_kind(from, to)
	return tables.overrun_state(tables.edge_terrain(kind)) != 0


func attack_across_edge_multiplier(kind: String, _weather: String) -> float:
	return tables.attack_multiplier(tables.edge_terrain(kind))


func overrun_edge_multiplier(kind: String) -> float:
	return tables.attack_multiplier(tables.edge_terrain(kind), true)


func attack_from_multiplier(state, uid: String) -> float:
	var names: Array = state.terrain_names(state.unit_state[uid]["hex"])
	# FJ 1.1f: 31.19 同时是 City 与 Full-Hex Bridge，两者修正相互抵消，
	# 从该格向外攻击只按 x1（另外两座桥才是 x1/4）。
	if "Full-Hex Bridge" in names and "City" not in names:
		return tables.attack_multiplier("Full-Hex Bridge")
	return 1.0


func defense_in_multiplier(state, hx: String) -> float:
	var names: Array = state.terrain_names(hx)
	if "Full-Hex Bridge" in names:
		return 1.0 if "City" in names else tables.defense_multiplier("Full-Hex Bridge")
	var multiplier: float = tables.defense_multiplier("Fort") if state.hexes[hx].get("fort", false) else 1.0
	for terrain in names:
		multiplier = maxf(multiplier, tables.defense_multiplier(str(terrain)))
	return multiplier


func defense_across_edge_multiplier(kind: String) -> float:
	return tables.defense_multiplier("Field Works") if "field_works" in kind else 1.0


func combat_roll_modifier(state, ids: Array, overrun: bool) -> int:
	return 2 if overrun and not ids.is_empty() and ids.all(func(uid):
		return state.unit_side(uid) == "axis" and state.unit_def(uid).get("assault", false)) else 0


## 展示用：2.2「突击单位突袭 ×2，全体突击再 +2」的后半句。
func combat_roll_note(_state, _ids: Array, overrun: bool) -> String:
	return "全体突击单位突袭（2.2）" if overrun else ""


func overrun_unit_multiplier(unit: Dictionary) -> float:
	return 2.0 if unit.get("assault", false) else 1.0


func projects_zoc_into(state, uid: String, from: String, to: String) -> bool:
	return state.unit_class(uid) != "ship" and attack_entry_allowed(state, uid, from, to)


func attack_block_reason(state, uid: String, hx: String) -> String:
	var defending: Array = state.enemy_units_at(hx, state.unit_side(uid))
	var fighting := defending.filter(func(other): return unit_defends(state, other))
	if not defending.is_empty() and fighting.is_empty():
		if defending.any(func(other): return state.unit_class(other) == "ship"):
			return "舰船只能被空中弹幕攻击"
		if defending.any(func(other): return state.unit_class(other) == "transport"):
			return "卡车不进行常规防御：德军在移动阶段进入该格即自动消灭（3.5c）"
		if defending.all(func(other): return other == "fj-gold" or state.unit_class(other) == "marker"):
			return "黄金储备不进行防御：移动进入该格即可缴获（3.6）"
	return ""


func hex_barrage_mod(terrain_names: Array, tec: Dictionary) -> int:
	if "Full-Hex Bridge" in terrain_names:
		# FJ 1.1f: City 与整格桥在 31.19 叠加时，-2 与 +2 抵消为 0。
		return 0 if "City" in terrain_names else tables.barrage_mod("Full-Hex Bridge")
	return tables.hex_barrage_mod(terrain_names, tec)


func barrage_mod(terrain: String, _tec: Dictionary) -> int:
	return tables.barrage_mod(terrain)


## FJ 1.7a / 1.9b：每个射击单位对目标格内每枚算子分别掷骰判 DG，DG 后再由该算子自己掷损失。
func barrage_table_kind() -> String:
	return "barrage"


func barrage_table_notes() -> Array:
	return [
		"每个射击单位对目标格内每一枚算子各掷 1 次 1d6 + 地形修正 ≤ 炮击值 → 该算子 DG；各射击单位的评值不相加（1.7a）。",
		"DG 之后再为该算子掷 1 次 1d6：5–6 掉一步、1–4 无效果；这一掷不加任何修正，玩家不选单位（1.7a）。",
		"Ju-87b 的空中弹幕对目标格按 4 评值结算，对相邻格按 2 评值只判 DG、不掷损失骰（1.9b）。",
		"炮击值取炮兵印值；地形修正取地形效果表「炮击」列。",
	]


## FJ 的 DG 判定住在 rules.barrage_hits（每枚算子逐次掷），不走 barrage_result。
func barrage_table_cell(_kind: String, rating: int, roll: int, mod: int = 0) -> Dictionary:
	if rules == null:
		rules = load("res://scripts/works/fj/rules.gd").new()
	return {"dg": bool(rules.barrage_hits(rating, roll, mod)), "step": false}


## 展示用：FJ 的 Combat 栏是守方倍率（Dx2/Dx4），不是位移；
## 用同一张表的 defense_multiplier 折算不利度，保持和实际战斗加成一致。
func terrain_attack_penalty(terrain: String, _tec: Dictionary) -> float:
	return tables.defense_multiplier(terrain) - 1.0


func overrun_state(terrain: String, tec: Dictionary) -> int:
	return tables.overrun_state(terrain)


func dg_attack_multiplier() -> float:
	return 0.0


func dg_defense_multiplier() -> float:
	return 0.5


func dg_movement_multiplier() -> float:
	return 0.0


func dg_barrage_multiplier() -> float:
	return 0.0


func dg_has_zoc() -> bool:
	return false


func dg_can_exploit() -> bool:
	return false


func supply_rules_ready(side: String = "") -> bool:
	return side == "" or side == "axis" or side == "allied"


## An empty German trace is conclusive. Never substitute the series edge sources.
func has_unit_supply_override() -> bool:
	return true


## 2.1a/3.1b: turns 1–2 have no supply phase; that is “not judged”, not “out of supply”.
func unit_in_supply(state, uid: String) -> bool:
	if state == null:
		return true
	if int(state.turn) <= 2:
		return true
	if unit_supply_exempt(state, uid):
		return true
	var group: String = "uk" if state.unit_def(uid).get("nation") == "uk" else state.unit_side(uid)
	return supply_map_for(state, group).has(str(state.unit_state.get(uid, {}).get("hex", "")))


func unit_supply_exempt(state, uid: String) -> bool:
	return state.unit_class(uid) in ["leader", "ship"]


func supply_map_for(state, side: String) -> Dictionary:
	if int(state.turn) <= 2:
		return {}
	var key := "fj:%s:%d" % [side, state.turn]
	if state._supply_cache.has(key):
		return state._supply_cache[key]
	var sources: Array = []
	var owner := side
	var supply_hex: String = _places["germanSupply"]
	if side == "uk":
		# 3.2b: British forces trace only to Hoek van Holland.
		owner = "allied"
		if _source_available(state, _places["britishBase"], owner):
			sources = [_places["britishBase"]]
	elif side == "allied":
		sources = state.map["meta"]["supplySources"]["allied"].filter(
			func(hx): return in_play_area(hx) and _source_available(state, hx, side))
	elif int(state.turn) >= 10 and in_play_area(supply_hex) and state.control_of(supply_hex) == side:
		sources = [supply_hex]
	var reachable := _supply_trace(state, owner, sources)
	if side == "axis" and state.airdrop_mod != null:
		var heads: Dictionary = state.airdrop_mod.active_heads()
		for uid in heads:
			var head: Dictionary = heads[uid]
			var limit: int = state.airdrop_mod.head_range(uid, bool(head["reduced"]))
			reachable.merge(_supply_trace(state, side, [head["hex"]], limit))
	state._supply_cache[key] = reachable
	return reachable


## 3.2a: a source serves the Allies unless an enemy unit was the last to occupy
## or pass through it. An untouched source therefore keeps its initial owner.
func _source_available(state, hx: String, side: String) -> bool:
	return state.control_of(hx) != state.other_side(side)


func _supply_trace(state, side: String, sources: Array, limit := -1) -> Dictionary:
	if sources.is_empty():
		return {}
	var costs := {}
	var queue: Array = []
	var enemy_zoc: Dictionary = state.zoc_hexes(state.other_side(side))
	var friendly := {}
	var enemy := {}
	for uid in state.unit_state:
		if state.is_alive(uid):
			var occupied: String = state.unit_state[uid]["hex"]
			var units := friendly if state.unit_side(uid) == side else enemy
			units[occupied] = true
	for hx in sources:
		if in_play_area(hx) and not enemy.has(hx) \
				and (limit >= 0 or not enemy_zoc.has(hx) or friendly.has(hx)):
			queue.append(hx)
			costs[hx] = 0.0
	var i := 0
	while i < queue.size():
		var from: String = queue[i]
		i += 1
		var neighbors: Array = state._nb_list.get(from, [])
		if _ferries.has(from):
			neighbors = neighbors.duplicate()
			for to in _ferries[from]:
				if not neighbors.has(to):
					neighbors.append(to)
		for to in neighbors:
			if limit < 0 and costs.has(to):
				continue
			# 补给迹线不受剧本战场范围限制（范围只限定单位能到哪），界外渡口仍可接上。
			if enemy.has(to) or not state.can_enter_for_zoc("", from, to, side, false):
				continue
			var zoc := enemy_zoc.has(to) and not friendly.has(to)
			if limit < 0:
				if not zoc:
					costs[to] = 0.0
					queue.append(to)
				continue
			var cost := float(costs[from])
			var edge: String = state.edge_kind(from, to)
			var road: String = state.road_kind(from, to)
			var ferry := _printed_ferry(from, to)
			# A printed bridge also carries supply without the optional ferry surcharge.
			if not ferry.is_empty() and "bridge" not in edge:
				cost += _ferry_mp(state, "", to, ferry)
			else:
				var crossing := edge_cost(edge, "")
				# 2.9a: an emplaced engineer bridge acts as any printed bridge over a Canal.
				if str(state.engineer_work_for(from, to).get("kind", "")) == "bridge":
					crossing = 0.0
				cost += minf(state.terrain_mp(to), tables.road_mp(road)) + crossing
			if zoc:
				cost += state.series.zoc_mp_cost()
			if cost <= limit and cost < float(costs.get(to, INF)):
				costs[to] = cost
				queue.append(to)
	return costs


func in_play_area(hx: String) -> bool:
	var a: Dictionary = _scenario.get("playingArea", {})
	if a.is_empty():
		return true
	var c := int(str(hx).split(".")[0])
	return c >= int(a.get("col_min", c)) and c <= int(a.get("col_max", c))


func _editor_hex(raw: String) -> String:
	# The editor stores unpadded rows. Grid keys use two digits.
	var parts := raw.split(".")
	return "%d.%02d" % [int(parts[0]), int(parts[1])]


## Resolve the same §4.0 schedule for the front menu and the game.
func scenario_victory(spec: Dictionary) -> Dictionary:
	var victory := spec.duplicate()
	var locations := []
	var bridges := []
	var airfields := []
	for id in spec["locationIds"]:
		var site: Dictionary = _victory_rules["locations"][id].duplicate(true)
		locations.append(site)
		if site["kind"] == "bridge":
			site["path"] = site.get("path", site["hexes"])
			bridges.append(site)
		else:
			airfields.append(site)
	victory["locations"] = locations
	victory["bridges"] = bridges
	victory["airfields"] = airfields
	victory["captures"] = {}
	for uid in spec.get("captureIds", []):
		victory["captures"][uid] = _victory_rules["captures"][uid].duplicate()
	victory["reinforcementCosts"] = []
	for id in spec["reinforcementIds"]:
		victory["reinforcementCosts"].append(_victory_rules["reinforcements"][id].duplicate(true))
	if spec.get("scoreCommunications", false):
		victory["communications"] = _victory_rules["communications"]["route"].duplicate()
	victory["rulesText"] = [
		"战俘看押（1.10g–h）：战俘必须始终由看押方的地面单位看押，卡车与舰船不能当护卫；一名护卫可看押多名战俘，战俘随护卫移动。看押方玩家回合结束时，同一格没有护卫的战俘立即逃脱并回归原控制方。",
		"战俘离图（1.10k）：战俘不能处决或随意移出地图。只有被德军俘获的威廉明娜女王（C029）与荷兰政府（C023）被押到德军占领的机场时，才立即送往德国并移出游戏；温克尔曼将军（C024）等其他战俘不能由机场运走，终局按被俘计分。荷军俘获的德军将领押到 Hoek van Holland（56.32）或 Fishing Harbor（59.17）时自动撤往英国，终局不再按战俘给荷军计分。",
		"运输卡车（3.5c）：卡车不参加常规防御；德军地面单位在移动阶段进入卡车所在格即自动消灭该卡车（无需突袭，也不另收突袭费用）。卡车若与其他盟军单位同格，不能替堆叠承受步损，也不能随堆叠撤退；卡车单独留在敌方 ZOC 内同样自动消灭。",
	]
	return victory


func _bind_map_features(state) -> void:
	var victory: Dictionary = _scenario["victory"]
	if victory.has("evacuationPortGroup"):
		victory["evacuationPorts"] = _places[victory["evacuationPortGroup"]]
	if _scenario.has("resupplyShip"):
		var ship: Dictionary = _scenario["resupplyShip"]
		ship["ports"] = _places[ship["portGroup"]]
	# These are entry options, never overrides of terrain or edge data.
	for batch in _scenario.get("reinforcements", []):
		if batch.has("railEntryArea"):
			var area: Dictionary = state.entry_areas[batch["railEntryArea"]]
			batch["hexes"] = area["hexes"].filter(func(hx):
				for nb in state._nb_list.get(hx, []):
					if in_play_area(nb) and _has_rail(state, hx, nb):
						return true
				return false)
		elif batch.has("entryZone"):
			batch["hexes"] = _map_features[batch["entryZone"]].filter(func(hx):
				return state.hexes.has(hx) and in_play_area(hx) and _ship_water(state, hx))


func _ship_water(state, hx: String) -> bool:
	var record: Dictionary = state.hexes.get(hx, {})
	# §3.3a 原文：Ships ignore terrain, but can only move into all or partial Sea or
	# Major River hexes. They cannot follow regular rivers (or canals!).
	# §1.1b：红色（封锁）格边之所以存在，是因为那一边有大江或海，所以红边在数据层
	# 一律带上海/大江属性。真实裁判能看出「这条边下面是水」，程序看不出，只能靠
	# 这个标志把红边算进水网（用户 2026-12-16 口径）。
	# 桥不封水：格边桥、全格桥只加 bridge 标志，不会摘掉海/大江标志，所以舰艇照常
	# 从桥下过；规则没有规定桥梁阻断船只航道。
	if record.get("water", false):
		return true
	for side in (record.get("hexsides", {}) as Dictionary).values():
		for token in str(side).split("+"):
			if token in ["major_river", "sea"]:
				return true
	return false


func _ship_side(state, hx: String, side: String) -> bool:
	var sides: Dictionary = state.hexes.get(hx, {}).get("hexsides", {})
	for token in str(sides.get(side, "")).split("+"):
		if token in ["major_river", "sea"]:
			return true
	return false


func on_scenario_start(state) -> void:
	_scenario = state.scenario
	_scenario["victory"] = scenario_victory(_scenario["victory"])
	_panel_data = _read_json(data_dir + "map_panels.json")
	_turn_track = state.map["meta"].get("turnTrack", {}).duplicate()
	_turn_track["cards"] = _panel_data["cards"]
	var markers := _read_json(data_dir + "markers.json")
	_track_bindings = markers["mapTracks"]
	_marker_paths.clear()
	_barrage_markers.clear()
	for item in markers["markers"]:
		if item.get("image"):
			_marker_paths[item["id"]] = markers["airDir"] + item["image"]
		if str(item.get("kind", "")) == "barrage" and str(item.get("forCounter", "")) != "" \
				and item.get("image"):
			_barrage_markers[str(item["forCounter"])] = str(item["id"])
	# Printed entry zones can extend past a scenario boundary.
	for area in state.entry_areas.values():
		area["hexes"] = area["hexes"].filter(in_play_area)
	for hx in state.entry_hex_set.keys():
		if not in_play_area(hx):
			state.entry_hex_set.erase(hx)
	_bind_map_features(state)
	_seed_initial_control(state)
	# 3.3b: river mouths along the upper edge connect via the North Sea.
	_sea_links.clear()
	var exits: Array = state.map["meta"].get("shipEdgeLinks", []).filter(in_play_area)
	for hx in exits:
		_sea_links[hx] = exits.filter(func(other): return other != hx)
	_bind_ferries(state, _ferry_records)
	fire_support = preload("res://scripts/works/fj/fire_support.gd").new(state)
	air_support = preload("res://scripts/works/fj/air_support.gd").new(state, fire_support, air_data)
	special_units = preload("res://scripts/works/fj/special_units.gd").new(state)
	engineers = preload("res://scripts/works/fj/engineers.gd").new(state)


## 初始归属：剧本没有另行说明的补给源、机场、桥梁等要点一律属于防守方（荷兰/盟军），
## 不存在中立格；只有被敌方最后占据或经过时才易手（3.2、2.7a）。
func _seed_initial_control(state) -> void:
	var owned: Array = []
	owned.append_array(state.map["meta"]["supplySources"]["allied"])
	owned.append(_places["germanSupply"])
	for field in _scenario["victory"].get("airfields", []):
		owned.append_array(field["hexes"])
	for bridge in _scenario["victory"].get("bridges", []):
		owned.append_array(bridge["path"])
	for raw in owned:
		var hx := str(raw)
		if not state.hexes.has(hx) or not in_play_area(hx):
			continue
		if state.control_of(hx) == "":
			state.set_control(hx, "allied")


# §1.1h. Rebuild both directions from the current export, including an empty one.
func _bind_ferries(state, records: Array) -> void:
	_ferries.clear()
	for ferry in records:
		var from := _editor_hex(ferry["hex_a"])
		var to := _editor_hex(ferry["hex_b"])
		if state.hexes.has(from) and state.hexes.has(to) and in_play_area(from) and in_play_area(to):
			(_ferries.get_or_add(from, {}) as Dictionary)[to] = ferry
			(_ferries.get_or_add(to, {}) as Dictionary)[from] = ferry


func turn_track() -> Dictionary:
	return _turn_track


func marker_path(id: String) -> String:
	return _marker_paths.get(id, "")


## 该炮兵的站立弹幕标记图（源库印面图名，'-' '_' 与算子图名不必一致）。
func barrage_marker_path(unit_id: String) -> String:
	var id := str(_barrage_markers.get(unit_id, ""))
	if id == "":
		return ""
	return _marker_paths.get(id, "")


func printed_tracks(state) -> Dictionary:
	return {"tracks": _panel_data["tracks"], "boxes": _panel_data["boxes"], "cards": _panel_data["cards"],
		"startBox": state.airdrop_mod.scenario["startBox"], "bindings": _track_bindings,
		"markers": _marker_paths, "caption": "Ju-52"}


func printed_track_values(state, score: Dictionary) -> Dictionary:
	var values: Dictionary = state.airdrop_mod.track_totals()
	values["allied"] = int(score["allied"])
	values["axis"] = int(score["axis"])
	values["night"] = state.airdrop_mod.is_night(state.turn)
	return values


func make_airdrop(state):
	var path := str(work_data.get("modules", {}).get("airdrop", ""))
	return load(path).new(state, air_data, rules)


func on_phase_begin(state, side: String, id: String) -> void:
	if side == "allied" and id in ["movement", "exploitation"]:
		special_units.begin_truck_phase()
		special_units.destroy_exposed_trucks()
	if id == "reorganization" and side == "allied":
		special_units.ship_withdrawals()
		special_units.unload_resupply_ship()
	if id == "preBarrage":
		air_support.begin(side, _scenario.get("airSupport", {}),
			state.airdrop_mod.is_night(state.turn))
	if id == "movement" and side == "axis":
		engineers.begin_movement()
	if id == "supply" and side == "allied":
		_finish_resupply(state)
	if side == "allied" and id == "reorganization" and state.turn == 5:
		var destroyed: Array = []
		for hx in _places["refinery"]:
			if in_play_area(hx) and state.hex_units_side(hx, "axis").is_empty():
				destroyed.append(hx)
		state.vp_ledger["destroyedRefinery"] = destroyed


func air_planner(state):
	match state.phase:
		state.Phase.PRE_BARRAGE: return air_support
		state.Phase.AIR_DROP: return state.airdrop_mod
	return null


func phase_end_block(state) -> String:
	return air_support.end_phase_block() if state.phase == state.Phase.PRE_BARRAGE else ""


func on_cleanup(state, side: String) -> void:
	fire_support.prune()
	state.clear_dg(side)
	# The printed sequence puts night removal after German DG removal.
	if side == "axis" and state.airdrop_mod.is_night(state.turn):
		state.airdrop_mod.remove_heads()


func on_player_turn_end(state, side: String) -> void:
	special_units.end_player_turn(side)
	if side == "allied":
		special_units.remove_resupply_ship()
	if side == "axis" and state.turn == 15:
		state.game_over = true
	elif side == "allied" and state.turn >= int(_scenario.get("lastTurn", 0)):
		state.game_over = true


func on_control_changed(state, hx: String, side: String) -> void:
	if side == "allied" and state.airdrop_mod != null:
		state.airdrop_mod.remove_heads(hx)


## §1.10、§3.3、§3.5、§3.6：卡车与被载乘员算同一移动单位，选一枚即整组选中。
## 战俘、黄金不占堆叠，仍可单独点选以查看背面或办理撤离，随行由护卫/承运者带过去。
func movement_group(state, uid: String) -> String:
	var carrier: String = special_units.carrier_of(uid)
	if carrier != "":
		return state.unit_side(uid) + "/truck/" + carrier
	if not special_units.truck_load(uid).is_empty():
		return state.unit_side(uid) + "/truck/" + uid
	if special_units.cargo_move_blocked(uid) or uid == special_units.GOLD or special_units.is_pow(uid):
		return uid
	return state.unit_side(uid) + ("/ship" if state.unit_class(uid) == "ship" else "/land")


## 被载乘员不自己走：整组的移动力、范围和路径都按卡车算。
func movement_lead(state, uid: String) -> String:
	var carrier: String = special_units.carrier_of(uid)
	return carrier if carrier != "" else uid


func movement_leads(state, ids: Array) -> Array:
	var out: Array = []
	for uid in ids:
		var lead := movement_lead(state, str(uid))
		if lead != "" and not out.has(lead):
			out.append(lead)
	return out


## 堆叠栏点一枚时整组增减：卡车加全部乘员。
func movement_bundle(state, uid: String) -> Array:
	var lead := movement_lead(state, uid)
	var out: Array = [lead]
	for passenger in special_units.truck_load(lead):
		if passenger != lead and not out.has(passenger) \
				and str(state.unit_state.get(str(passenger), {}).get("hex", "")) \
					== str(state.unit_state.get(lead, {}).get("hex", "")):
			out.append(passenger)
	return out


## 盘面主算子仍是乘员（印面战力高），但移动按卡车。卡车缩到乘员的移动力位置。
func movement_display(state, uid: String) -> String:
	var lead := movement_lead(state, uid)
	var load: Array = special_units.truck_load(lead)
	if load.is_empty():
		return lead
	var best := ""
	for passenger in load:
		if not state.is_alive(passenger):
			continue
		if str(state.unit_state.get(str(passenger), {}).get("hex", "")) \
				!= str(state.unit_state.get(lead, {}).get("hex", "")):
			continue
		if best == "" or state.printed_attack(passenger) > state.printed_attack(best):
			best = str(passenger)
	return best if best != "" else lead


## 角标要贴在整组唯一露在外面的主图上；承运者本身被卡车载走时要跟到乘员图。
func _badge_host(state, uid: String) -> String:
	var carrier: String = special_units.carrier_of(uid)
	if carrier != "":
		return movement_display(state, carrier)
	return uid


## 被携带者缩略贴图：卡车贴到乘员算子，黄金/战俘贴到承运者/护卫算子。
func carried_badges(state) -> Dictionary:
	var out: Dictionary = {}
	for truck in state.vp_ledger.get("truckLoads", {}):
		if special_units.truck_load(str(truck)).is_empty() or not state.is_alive(str(truck)):
			continue
		var host := movement_display(state, str(truck))
		if host == "":
			continue
		out.get_or_add(host, []).append({"uid": str(truck), "anchor": "ma"})
	var carrier: String = special_units.gold_carrier()
	if carrier != "":
		var gold_host := _badge_host(state, carrier)
		if gold_host != "":
			out.get_or_add(gold_host, []).append({"uid": special_units.GOLD, "anchor": "ma"})
	for prisoner in state.vp_ledger.get("pow", {}):
		var guard: String = special_units.guard_of(str(prisoner))
		if guard == "" or not state.is_alive(guard):
			continue
		if str(state.unit_state.get(guard, {}).get("hex", "")) \
				!= str(state.unit_state.get(str(prisoner), {}).get("hex", "")):
			continue
		var guard_host := _badge_host(state, guard)
		if guard_host != "":
			out.get_or_add(guard_host, []).append({"uid": str(prisoner), "anchor": "ma"})
	return out


func movement_allowance(state, uid: String, allowance: float) -> float:
	if state.unit_class(uid) == "train":
		return 0.0 if state.is_dg(uid) else float(state.hexes.size())
	if state.unit_class(uid) == "ship":
		if uid == _scenario.get("resupplyShip", {}).get("uid", "") and state.vp_ledger.has("unloadedMunitions"):
			return 0.0
		return float(state.hexes.size()) if state.phase == state.Phase.MOVEMENT else 0.0
	if state.turn <= 2 and state.unit_side(uid) == "allied" and state.unit_class(uid) != "ship" \
			and allowance >= 2.0:
		return allowance / 2.0
	return allowance


func unit_exploitation_allowed(state, uid: String) -> bool:
	return not _dropped_this_turn(state, uid)


func movement_hex_limit(state, uid: String) -> int:
	if not _dropped_this_turn(state, uid) or state.phase != state.Phase.MOVEMENT:
		return -1
	var st: Dictionary = state.unit_state[uid]
	return maxi(0, (3 if bool(st.get("stadium_jumper", false)) else 1) - int(st.get("air_moves", 0)))


func _dropped_this_turn(state, uid: String) -> bool:
	return int(state.unit_state.get(uid, {}).get("air_dropped_turn", -1)) == state.turn


func ignore_movement_zoc(state, uid: String) -> bool:
	return _dropped_this_turn(state, uid) and bool(state.unit_state[uid].get("stadium_jumper", false))


func move_step_allowed(state, uid: String, from_hx: String, to: String) -> bool:
	if state.unit_def(uid).get("nation") == "uk" and HexGrid.distance(_places["britishBase"], to) > 3:
		return false
	if state.unit_class(uid) == "ship":
		# §3.3a：舰艇沿水格边航行，不能跨过两格之间的陆边。
		if not _ship_water(state, to):
			return false
		# 33.22 这类印刷停泊格本身没有水边，允许离港驶向相邻水域，但不能反向驶入。
		if not _ship_water(state, from_hx):
			return true
		var direction := HexGrid.direction_between(from_hx, to)
		if direction == "":
			return true  # §3.3b 地图上缘大河口的跨图海路
		if _ship_side(state, from_hx, direction) \
				or _ship_side(state, to, str(HexGrid.OPPOSITE.get(direction, ""))):
			return true
		# 两格都是整水时，开阔水面的格边不标河名，仍可通行。
		return bool(state.hexes.get(from_hx, {}).get("water", false)) \
			and bool(state.hexes.get(to, {}).get("water", false))
	if state.unit_class(uid) == "transport" and (special_units.moves_gold(uid) \
			or not special_units.truck_load(uid).is_empty()):
		for neighbor in HexGrid.neighbors(to):
			if not state.enemy_units_at(neighbor, state.unit_side(uid)).is_empty():
				return false
	if state.phase == state.Phase.MOVEMENT and ignore_movement_zoc(state, uid):
		var names: Array = state.terrain_names(to)
		return "City" in names or "Village" in names
	return true


func movement_step_cost(state, uid: String, from: String, to: String) -> Variant:
	if state.unit_class(uid) == "train":
		return 1.0 if _has_rail(state, from, to) else IMPASSABLE
	if state.unit_class(uid) == "ship":
		return 1.0 if move_step_allowed(state, uid, from, to) else IMPASSABLE
	var ferry := _printed_ferry(from, to)
	if not ferry.is_empty() and not str(state.edge_kind(from, to)).contains("bridge"):
		if state.is_armor(uid) or not state.enemy_units_at(to, state.unit_side(uid)).is_empty():
			return IMPASSABLE
		var zoc: float = state.series.zoc_mp_cost() if state.is_enemy_zoc(to, state.unit_side(uid)) else 0.0
		return _ferry_mp(state, uid, to, ferry) + zoc
	if state.engineer_work_for(from, to).get("kind") == "bridge":
		var terrain: float = state.terrain_mp_for(uid, to)
		var road := road_mp(state.tec, state.road_kind(from, to), state.weather)
		var extra: float = state.series.zoc_mp_cost() if state.is_enemy_zoc(to, state.unit_side(uid)) else 0.0
		return minf(terrain, road) + extra
	return null


func connection_override(state, uid: String, from: String, to: String) -> Variant:
	if state.unit_class(uid) == "train":
		return _has_rail(state, from, to)
	if not _printed_ferry(from, to).is_empty() and not str(state.edge_kind(from, to)).contains("bridge"):
		return not state.is_armor(uid) and state.unit_class(uid) != "ship"
	return null


func extra_movement_links(state, uid: String, from: String) -> Array:
	if state.unit_class(uid) == "ship":
		return _sea_links.get(from, [])
	return _ferries.get(from, {}).keys()


func step_requires_full_cost(state, _uid: String, from: String, to: String) -> bool:
	var ferry := _printed_ferry(from, to)
	return ferry.get("kind") == "river" and int(ferry.get("mp", 0)) > 1 \
		and not str(state.edge_kind(from, to)).contains("bridge")


func _printed_ferry(from: String, to: String) -> Dictionary:
	return _ferries.get(from, {}).get(to, {})


func _ferry_mp(state, uid: String, to: String, ferry: Dictionary) -> float:
	# TEC ** adds even a printed River Ferry cost to the destination MP.
	return float(state.terrain_mp_for(uid, to)) + float(ferry["mp"])


func _has_rail(state, from: String, to: String) -> bool:
	return "railroad" in str(state.edge_kind(from, to)).split("+")


func overrun_special_entry(state, uid: String, hx: String) -> Variant:
	var from: String = state.unit_state[uid]["hex"]
	if state.unit_class(uid) != "train":
		if not _printed_ferry(from, hx).is_empty() and not str(state.edge_kind(from, hx)).contains("bridge"):
			return IMPASSABLE
		return null
	return 1.0 if _has_rail(state, from, hx) else IMPASSABLE


func repeat_overrun_unit(state, uid: String) -> bool:
	return state.unit_class(uid) == "train"


func record_repeated_overrun(state, uid: String) -> void:
	var st: Dictionary = state.unit_state[uid]
	st["trainOverrunCount"] = _train_overruns(state, uid) + 1
	st["trainOverrunTurn"] = state.turn


func _train_overruns(state, uid: String) -> int:
	var st: Dictionary = state.unit_state[uid]
	return int(st.get("trainOverrunCount", 0)) if st.get("trainOverrunTurn") == state.turn else 0


func can_retreat_unit(state, uid: String) -> bool:
	# FJ 1.10a: a leader has no move of its own, but may retreat together with
	# the units it defends with; `retreating_units` already drops a lone leader.
	if state.unit_class(uid) == "leader":
		return true
	return super.can_retreat_unit(state, uid)


func retreat_eliminates_unit(state, uid: String, _hx: String, _outward: Array) -> bool:
	return state.unit_class(uid) == "train"


func movement_ignores_enemy(state, uid: String, other: String) -> bool:
	return state.unit_class(uid) == "ship" or state.unit_class(other) == "ship"


func unit_may_attack(state, uid: String) -> bool:
	var definition: Dictionary = state.unit_def(uid)
	return not state.is_dg(uid) and (bool(definition.get("abilities", {}).get("ground_combat", true)) \
		or artillery_is_combat_unit(state, uid))


func artillery_is_combat_unit(state, uid: String) -> bool:
	return state.is_artillery(uid) and state.printed_attack(uid) > 0 \
		and state.unit_class(uid) != "ship" \
		and int(state.unit_state.get(uid, {}).get("barraged_turn", -1)) != state.turn


func unit_overrun_allowed(state, uid: String) -> bool:
	if state.unit_class(uid) == "train":
		return unit_may_attack(state, uid) and _train_overruns(state, uid) < 4
	if state.unit_class(uid) == "transport" and (special_units.moves_gold(uid) \
			or not special_units.truck_load(uid).is_empty()):
		return false
	if not unit_may_attack(state, uid) or not bool(state.unit_def(uid).get("abilities", {}).get("overrun", false)):
		return false
	if _dropped_this_turn(state, uid):
		return movement_hex_limit(state, uid) > 0 and not ignore_movement_zoc(state, uid)
	return true


func overrun_from_zoc_allowed(state, uid: String) -> bool:
	return _dropped_this_turn(state, uid) and unit_overrun_allowed(state, uid)


func on_unit_path_entered(state, uid: String, path: Array) -> void:
	if not path.is_empty():
		engineers.moving(uid, path.back())
	fire_support.path_entered(uid, path)
	special_units.transport_prisoners(uid, path)
	if state.phase == state.Phase.MOVEMENT and _dropped_this_turn(state, uid):
		var st: Dictionary = state.unit_state[uid]
		st["air_moves"] = int(st.get("air_moves", 0)) + maxi(0, path.size() - 1)
	_record_bridge_crossings(state, uid, path)


func on_retreat_hop(state, uid: String, from: String, to: String) -> void:
	_record_bridge_crossings(state, uid, [from, to])


## FJ 4.0a: a full-hex bridge changes hands only after one unit crosses both spans.
func _record_bridge_crossings(state, uid: String, path: Array) -> void:
	if state.unit_class(uid) in ["ship", "leader", "marker"] or path.size() < 2:
		return
	var bridges: Array = _scenario.get("victory", {}).get("bridges", [])
	if bridges.is_empty():
		return
	var control: Dictionary = state.vp_ledger.get_or_add("bridgeControl", {})
	var approaches: Dictionary = state.vp_ledger.get_or_add("bridgeApproaches", {})
	var unit_approaches: Dictionary = approaches.get_or_add(uid, {})
	for bridge in bridges:
		var route: Array = bridge["path"]
		var key := "|".join(route)
		var end := route.size() - 1
		for i in range(1, path.size()):
			var a: int = route.find(path[i - 1])
			var b: int = route.find(path[i])
			if a < 0 or b < 0 or absi(a - b) != 1:
				unit_approaches.erase(key)
				continue
			if end == 1:
				control[key] = state.unit_side(uid)
			elif a == 0 or a == end:
				unit_approaches[key] = a
			elif b == 0 or b == end:
				if unit_approaches.has(key) and int(unit_approaches[key]) != b:
					control[key] = state.unit_side(uid)
				unit_approaches.erase(key)
	if unit_approaches.is_empty():
		approaches.erase(uid)


func on_unit_advanced(state, uid: String, from: String, to: String) -> void:
	special_units.capture_in_advance(uid, to)
	on_unit_path_entered(state, uid, [from, to])
	on_unit_arrived(state, uid, to)


func on_unit_arrived(_state, uid: String, hx: String) -> void:
	fire_support.enter_standing(uid, hx)
	special_units.on_arrival(uid, hx)


func on_unit_retreated(state, uid: String) -> void:
	var hx: String = state.unit_state[uid]["hex"]
	engineers.moving(uid, hx)
	if state.unit_def(uid).get("nation") == "uk" and HexGrid.distance(_places["britishBase"], hx) > 3:
		state.eliminate_unit(uid)
	else:
		on_unit_arrived(state, uid, hx)
	special_units.destroy_exposed_trucks()


func on_unit_eliminated(state, uid: String) -> void:
	engineers.moving(uid, "")
	(state.vp_ledger.get("bridgeApproaches", {}) as Dictionary).erase(uid)
	if state.unit_class(uid) != "transport":
		special_units.destroy_exposed_trucks()


func has_standing_barrage(hx: String) -> bool:
	return fire_support.has_standing(hx)


func movement_stops_at(state, uid: String, hx: String) -> bool:
	if state.unit_class(uid) == "ship":
		return false
	return state.unit_side(uid) == "axis" and has_standing_barrage(hx)


func move_block_reason(state, uid: String, _hx: String) -> String:
	if special_units.is_pow(uid) or uid == "fj-gold":
		return "该算子只能由护卫或运输单位随行"
	if state.phase in [state.Phase.MOVEMENT, state.Phase.EXPLOITATION] and special_units.cargo_move_blocked(uid):
		return "卡车乘员在本阶段不能自行移动"
	return "DG 单位不能移动或推进" if state.is_dg(uid) and state.unit_class(uid) != "ship" else ""


func unit_blocks_movement(state, uid: String) -> bool:
	return uid != "fj-gold" and state.unit_class(uid) not in ["transport", "ship"]


func unit_defends(state, uid: String) -> bool:
	return state.unit_class(uid) not in ["ship", "transport", "marker"] and not special_units.is_pow(uid)


func protected_from_combat_loss(state, uid: String) -> bool:
	return state.unit_class(uid) in ["leader", "transport", "marker", "ship"]


func may_advance_onto_defender(_state, uid: String, hx: String) -> bool:
	return special_units.can_take_leaders(uid, hx)


func retreating_units(state, ids: Array) -> Array:
	# CRT note applies to both sides, separately for each attacking origin.
	var eligible := ids.filter(func(uid): return state.is_alive(uid) \
		and "City" not in state.terrain_names(state.unit_state[uid]["hex"]) \
		and not special_units.is_pow(uid) and state.unit_class(uid) not in ["transport", "marker", "ship"])
	if not eligible.any(func(uid): return not protected_from_combat_loss(state, uid)):
		return []
	return eligible


func can_evacuate(state, uid: String) -> bool:
	var victory: Dictionary = _scenario.get("victory", {})
	var item: Dictionary = victory.get("captures", {}).get(uid, {})
	var st: Dictionary = state.unit_state.get(uid, {})
	return state.phase == state.Phase.MOVEMENT and state.active_side == "allied" \
		and state.is_alive(uid) and state.unit_side(uid) == "allied" and bool(item.get("evacuation", false)) \
		and victory.get("evacuationPorts", []).has(st.get("hex", ""))


func evacuate(state, uid: String) -> bool:
	if not can_evacuate(state, uid):
		return false
	state.push_undo("撤离")
	if uid == special_units.GOLD:
		state.vp_ledger.erase(special_units.GOLD_LEDGER)
	return state._exit_unit(uid, state.unit_state[uid]["hex"], 0.0)


## PVE AI 简报（见 docs/PVE-AI-方案-2026-12-15.md 第四、六节）：目标格来自
## 剧本 victory 的桥梁 path 与 airfields[0]；德军守桥/夺机场，荷军反之。
func ai_brief(state, side: String) -> Dictionary:
	if state == null:
		return {}
	var sc = state.scenario if state.scenario is Dictionary and not state.scenario.is_empty() else _scenario
	var victory = sc.get("victory", {}) if sc is Dictionary else {}
	if not (victory is Dictionary):
		return {}
	var targets: Array = []
	var seen := {}
	for bridge in victory.get("bridges", []):
		if not (bridge is Dictionary):
			continue
		var w := maxf(1.0, float(bridge.get("vp", 1)))
		var label := str(bridge.get("name", ""))
		for hx in bridge.get("path", []):
			var h := str(hx)
			if h == "" or seen.has(h) or not state.hexes.has(h):
				continue
			seen[h] = true
			targets.append({"hex": h, "weight": w, "label": label})
	for field in victory.get("airfields", []):
		if not (field is Dictionary):
			continue
		var fhs: Array = field.get("hexes", [])
		var fh := str(fhs[0]) if not fhs.is_empty() else ""
		if fh == "" or seen.has(fh) or not state.hexes.has(fh):
			continue
		seen[fh] = true
		targets.append({"hex": fh, "weight": maxf(1.0, float(field.get("vp", 1))),
			"label": str(field.get("name", ""))})
	for uid in victory.get("captures", {}):
		var st: Dictionary = state.unit_state.get(str(uid), {})
		var uh := str(st.get("hex", ""))
		if uh != "" and state.hexes.has(uh) and not seen.has(uh):
			seen[uh] = true
			targets.append({"hex": uh, "weight": 2.0,
				"label": str(victory["captures"][uid].get("name", str(uid)))})
	var notes: Array = []
	var mode := str(victory.get("mode", "points"))
	if mode == "bridges":
		notes.append("终局控制全部四座计分桥（多德雷赫特计 2 分 + 穆尔代伊克铁/公路桥各 1 分）；只占一侧桥头/桥面可能未易手")
	elif mode == "den_haag":
		notes.append("德军需终局控制三机场中至少两个（防空射程内的机场不算控制），或俘获女王+政府；荷军反制")
		notes.append("历史计划：夺机场是进城手段；若两机场能守住且满足防空限制，抽兵进城必须证明增胜算；否则可解除防空、争第三机场或转政治目标")
	elif mode == "points":
		notes.append("净分档：6–9 平 / 10–24 德军小胜 / 25+ 德军大胜；付费增援整组扣分，投入前先看是否跨档")
	if side == "axis":
		notes.append("守桥、控制机场；保住伞兵排与 Ju-52 以免损失分")
	else:
		notes.append("夺桥与机场；伞兵和 Ju-52 损失会送德军 VP")
	return {"source": "fj", "targets": targets, "notes": notes,
		"plans": _ai_brief_plans(sc, victory, side)}


func _ai_brief_plans(sc: Dictionary, victory: Dictionary, side: String) -> Array:
	var mode := str(victory.get("mode", "points"))
	var out: Array = []
	if mode == "bridges":
		out = [
			{"id": "all_bridges", "side": "axis", "historical": true,
				"label": "空降突击后终局控制全部 4 座计分桥"},
			{"id": "deny_bridges", "side": "allied", "label": "守住任一处桥梁使德军不能全控"},
		]
	elif mode == "den_haag":
		out = [
			{"id": "two_airfields", "side": "axis", "historical": true,
				"label": "终局控制 Ypenburg/Valkenburg/Ockenburg 中至少两个且不在荷军 AA 射程内"},
			{"id": "capture_leaders", "side": "axis",
				"label": "同时俘获威廉明娜女王与荷兰政府"},
			{"id": "deny_axis", "side": "allied",
				"label": "阻止德军控制两个有效机场并保住女王与政府（政治目标安全撤离转阻第二机场，可用防空覆盖避免直接争夺）"},
		]
	elif mode == "points":
		out = [
			{"id": "score_band", "side": "axis",
				"label": "交通线、机场、桥、特殊目标与损失净分跨档；付费增援前检查跨档、同组已扣分不因全灭退回"},
			{"id": "score_band", "side": "allied",
				"label": "压低德军净分（守桥/机场/交通线、减少伞兵与 Ju-52 损失）"},
		]
	return out


## 5.2/5.3 AI 判胜读数：compute_vp 在非终局把俘虏、交通线、损失四舍五入都留到
## 终局才结算，AI 不能拿半截分做计划。这里给“现分 + 已落实的终局分”投影。
func _ai_live_captures(state, victory: Dictionary) -> int:
	var caps: Dictionary = victory.get("captures", {})
	var out := 0
	for uid in ["C029", "C023"]:
		if not caps.has(uid):
			continue
		var st: Dictionary = state.unit_state.get(str(uid), {})
		var pow_has := bool(state.vp_ledger.get("pow", {}).has(uid))
		var enemy_held: bool = (not st.is_empty()) and str(st.get("hex", "")) != "" \
			and state.unit_side(str(uid)) != special_units.loyal_side(str(uid))
		if pow_has or enemy_held:
			out += 1
	return out


func _ai_leader_evacuated(state, uid: String) -> bool:
	for departure in state.exit_log:
		if str(departure.get("uid", "")) == uid \
				and str(departure.get("side", "")) == special_units.loyal_side(uid):
			return true
	return false


func _ai_project_final(state, victory: Dictionary, base: Dictionary) -> Dictionary:
	var axis := int(base.get("axis", 0))
	var allied := int(base.get("allied", 0))
	var extra_details: Array = []
	if state.game_over:
		return {"axis": axis, "allied": allied, "vp": axis - allied, "extra": extra_details}
	var departed := {}
	var para_losses := 0
	for loss in state.eliminated:
		var uid := str(loss["id"])
		departed[uid] = true
		var unit: Dictionary = state.unit_def(uid)
		if unit.get("type") == "fj" and str(unit.get("formation", "")) in ["1FJR", "2FJR"]:
			para_losses += 1
	var evacuations := {}
	for departure in state.exit_log:
		departed[departure["uid"]] = true
		if departure["side"] == special_units.loyal_side(departure["uid"]):
			evacuations[departure["uid"]] = int(departure["turn"])
	# 已俘获（不在撤离名单且已在 POW/敌方手中）的领袖：现分计 0，投影补上。
	var captures: Dictionary = victory.get("captures", {})
	for uid in captures:
		var item: Dictionary = captures[uid]
		if evacuations.has(uid):
			continue
		var captured: bool = bool(state.vp_ledger.get("pow", {}).has(uid)) \
			or (state.unit_state.has(uid) and str(state.unit_state[uid].get("hex", "")) != "" \
				and state.unit_side(uid) != special_units.loyal_side(uid))
		if not captured:
			continue
		if special_units.loyal_side(uid) == "allied":
			axis += int(item["vp"])
		else:
			allied += int(item["vp"])
		extra_details.append("%s已俘" % item["name"])
	var communications: Array = victory.get("communications", [])
	if not communications.is_empty():
		var length := _cleared_communications(state, communications)
		var line: Dictionary = _victory_rules["communications"]
		var pts := mini(int(line["max"]), roundi(length / float(line["hexesPerPoint"])))
		axis += pts
		if pts > 0:
			extra_details.append("交通线投影 +%d" % pts)
	var air_losses := int(state.vp_ledger.get("airlift", {}).get("lost", 0))
	var losses: Dictionary = _victory_rules["losses"]
	var proj_loss := floori(para_losses / float(losses["paratroopersPerPoint"]) + 0.5) \
		+ floori(air_losses / float(losses["ju52PerPoint"]) + 0.5)
	var cur_loss := floori(para_losses / float(losses["paratroopersPerPoint"])) \
		+ floori(air_losses / float(losses["ju52PerPoint"]))
	if proj_loss > cur_loss:
		allied += proj_loss - cur_loss
		extra_details.append("损失投影 +%d" % (proj_loss - cur_loss))
	return {"axis": axis, "allied": allied, "vp": axis - allied, "extra": extra_details}


func _fj_aa_blockers(state, fh: String) -> Array:
	var blockers: Array = []
	if fh != "" and state != null and state.profile != null:
		for auid in state.profile.fire_support.aa_units("allied"):
			if state.profile.fire_support.aa_reaches(str(auid), fh):
				blockers.append(str(auid))
	return blockers


func _fj_field_info(state, field: Dictionary) -> Dictionary:
	var fhs: Array = field.get("hexes", [])
	var fh := str(fhs[0]) if not fhs.is_empty() else ""
	var controlled := false
	if fh != "" and state.airdrop_mod != null:
		controlled = bool(state.airdrop_mod.field_controlled(fh))
	var blockers: Array = _fj_aa_blockers(state, fh)
	# FJ 4.0a：机场内有敌方 AA 射程覆盖时不算控制（控制归属与 VP 都不给）。
	return {"id": str(field.get("name", fh)), "hex": fh, "controlled": controlled,
		"aa_blockers": blockers, "effective": controlled and blockers.is_empty()}


## 判胜对照（新 AI 方案）：净分（德军−荷军）查档，桥/机场/领袖作为主动路径，
## 并给出显式胜法（5.1 全桥、5.2 两机场 OR 俘女王+政府、5.3 跨档）。
func ai_victory(state, side: String) -> Dictionary:
	if state == null:
		return {}
	var vp_out: Dictionary = compute_vp(state)
	var margin := int(vp_out.get("vp", 0))
	var sc = state.scenario if state.scenario is Dictionary and not state.scenario.is_empty() else _scenario
	var victory = sc.get("victory", {}) if sc is Dictionary else {}
	var mode := str(victory.get("mode", "points")) if victory is Dictionary else "points"
	var projected := _ai_project_final(state, victory, vp_out) if victory is Dictionary else {"vp": margin, "extra": []}
	var proj_margin := int(projected.get("vp", margin))
	var live_caps := _ai_live_captures(state, victory) if victory is Dictionary else 0
	var score := margin if side == "axis" else -margin
	var raw: Array = victory.get("thresholds", []) if victory is Dictionary else []
	var bands: Array = []
	for t in raw:
		if not (t is Dictionary):
			continue
		var lo := int(t.get("min", -999))
		var hi := int(t.get("max", 999))
		if side == "axis":
			bands.append({"min": lo, "max": hi, "text": str(t.get("text", ""))})
		else:
			bands.append({"min": -hi, "max": -lo, "text": str(t.get("text", ""))})
	bands.sort_custom(func(a, b): return int(a["min"]) < int(b["min"]))
	if bands.is_empty() and victory is Dictionary:
		match mode:
			"bridges":
				score = int(vp_out.get("bridgeGoal", 0))
				var bg := int(vp_out.get("bridgeGoal", 0))
				var got := int(vp_out.get("bridges", 0))
				if bg > 0:
					if side == "axis":
						score = got
						bands = [{"min": -999, "max": bg - 1, "text": "荷军胜利"},
							{"min": bg, "max": 999, "text": "德军胜利"}]
					else:
						score = bg - got
						bands = [{"min": -999, "max": 0, "text": "德军胜利"},
							{"min": 1, "max": 999, "text": "荷军胜利"}]
			"den_haag":
				var fields := int(vp_out.get("airfields", 0))
				var cap_win := live_caps >= 2
				if side == "axis":
					score = fields + (10 if cap_win else 0)
					bands = [{"min": -999, "max": 1, "text": "荷军胜利"},
						{"min": 2, "max": 999, "text": "德军胜利"}]
				else:
					score = 2 - mini(2, fields) - (10 if cap_win else 0)
					bands = [{"min": -999, "max": 0, "text": "德军胜利"},
						{"min": 1, "max": 999, "text": "荷军胜利"}]
			"points":
				# 5.3 用终局投影分判断档位/付费增援；现分另存 current_vp。
				score = proj_margin if side == "axis" else -proj_margin
	var paths: Array = []
	var field_infos: Array = []
	var win_plans: Array = []
	if victory is Dictionary:
		var bridge_ids: Array = []
		for bridge in victory.get("bridges", []):
			if not (bridge is Dictionary):
				continue
			var hexes: Array = []
			for hx in bridge.get("path", []):
				if state.hexes.has(str(hx)):
					hexes.append(str(hx))
			if hexes.is_empty():
				continue
			var own: bool = _bridge_owner(state, bridge["path"]) == "axis"
			var bid := "bridge:" + str(bridge.get("name", ""))
			bridge_ids.append(bid)
			paths.append({"id": bid,
				"label": str(bridge.get("name", "")), "side": side,
				"hexes": hexes, "route": (bridge.get("path", []) as Array).duplicate(),
				"kind": "bridge", "count": int(bridge.get("count", 1)),
				"swing": int(bridge.get("vp",0)) if mode=="points" else int(bridge.get("count",1)),
				"weight": maxf(1.0, float(bridge.get("vp", 1))) * maxi(1, int(bridge.get("count", 1))),
				"met": own if side == "axis" else not own})
		var field_ids: Array = []
		for field in victory.get("airfields", []):
			if not (field is Dictionary):
				continue
			var fhs: Array = field.get("hexes", [])
			if fhs.is_empty() or not state.hexes.has(str(fhs[0])):
				continue
			var fh := str(fhs[0])
			var finfo := _fj_field_info(state, field)
			field_infos.append(finfo)
			var eff := bool(finfo.get("effective", false))
			var fid := "airfield:" + str(field.get("name", fh))
			field_ids.append(fid)
			paths.append({"id": fid,
				"label": str(field.get("name", fh)), "side": side,
				"hexes": [fh], "weight": maxf(1.0, float(field.get("vp", 1))),
				"kind": "airfield", "aa_blockers": finfo.get("aa_blockers", []),
				"swing": int(field.get("vp",0)) if mode=="points" else 1,
				"effective": eff,
				"met": eff if side == "axis" else not eff})
		# 5.2 政治领袖：俘获（德军）/撤离（荷军）两条独立路径。
		var caps: Dictionary = victory.get("captures", {})
		var political_ids: Array = ["C029", "C023"]
		var cap_ids: Array = []
		var evac_ids: Array = []
		for uid in political_ids:
			if not caps.has(uid):
				continue
			var item: Dictionary = caps[uid]
			var st: Dictionary = state.unit_state.get(str(uid), {})
			var uh := str(st.get("hex", ""))
			var captured := _ai_live_captures(state, {"captures": {uid: item}}) > 0
			var evacuated := _ai_leader_evacuated(state, uid)
			var cpath: String = "capture:" + str(uid)
			var epath: String = "evac:" + str(uid)
			cap_ids.append(cpath)
			evac_ids.append(epath)
			paths.append({"id": cpath, "label": "俘获" + str(item.get("name", uid)),
				"side": "axis", "hexes": [uh] if uh != "" and state.hexes.has(uh) else [],
				"weight": 2.0, "kind": "capture", "met": captured})
			var ehex: Array = []
			if uid in ["C029", "C023"]:
				var ekeys: Array = state.exit_hexes.keys()
				ekeys.sort()
				for eh in ekeys:
					ehex.append(str(eh))
			paths.append({"id": epath, "label": "撤离" + str(item.get("name", uid)),
				"side": "allied", "hexes": ehex, "weight": 2.0,
				"kind": "evac", "met": evacuated})
		if mode == "bridges":
			var all_bid := "all_bridges"
			paths.append({"id": all_bid, "label": "控制全部计分桥", "side": "axis",
				"hexes": [], "weight": 4.0, "kind": "win_all", "win": true,
				"requires": bridge_ids,
				"met": bridge_ids.all(func(id): return _path_met(paths, str(id), "axis"))})
			win_plans = [
				{"id": "all_bridges", "owner": "axis", "side": "axis",
					"label": "终局控制全部 4 座计分桥", "mode": "all",
					"requires": bridge_ids, "tier": 2, "latest_turn": int(sc.get("lastTurn", state.turn))},
				{"id": "deny_bridges", "owner": "allied", "side": "allied",
					"label": "守住任一处桥梁", "mode": "all", "negate": true,
					"requires": bridge_ids, "tier": 2, "latest_turn": int(sc.get("lastTurn", state.turn))},
			]
		elif mode == "den_haag":
			var last_turn := int(sc.get("lastTurn", state.turn))
			var two_id := "two_airfields"
			var polit_id := "capture_leaders"
			var two_met := 0
			for fi in field_infos:
				if bool(fi.get("effective", false)):
					two_met += 1
			var cap_met := cap_ids.all(func(id): return _path_met(paths, str(id), "axis"))
			paths.append({"id": two_id, "label": "控制至少两个有效机场", "side": "axis",
				"hexes": [], "weight": 4.0, "kind": "win_count", "win": true,
				"requires": field_ids, "count": 2, "met": two_met >= 2})
			paths.append({"id": polit_id, "label": "俘获女王与政府", "side": "axis",
				"hexes": [], "weight": 4.0, "kind": "win_all", "win": true,
				"requires": cap_ids, "met": cap_met})
			win_plans = [
				{"id": "two_airfields", "owner": "axis", "side": "axis",
					"label": "终局控制三机场中至少两个（受荷军 AA 覆盖的机场不算有效控制）",
					"mode": "count", "count": 2, "requires": field_ids,
					"tier": 2, "latest_turn": last_turn},
				{"id": "capture_leaders", "owner": "axis", "side": "axis",
					"label": "同时俘获威廉明娜女王与荷兰政府",
					"mode": "all", "requires": cap_ids, "tier": 2, "latest_turn": last_turn},
				{"id": "deny_axis", "owner": "allied", "side": "allied",
					"label": "阻止德军两机场或女王+政府任一胜法",
					"mode": "all", "negate_plans": ["two_airfields", "capture_leaders"],
					"tier": 2, "latest_turn": last_turn},
			]
		elif mode == "points":
			win_plans = [
				{"id": "score_band", "owner": side, "side": side,
					"label": "净分查档，交通线/损失按终局投影", "mode": "score",
					"tier": 2, "latest_turn": int(sc.get("lastTurn", state.turn))},
			]
	var last_turn: int = int(sc.get("lastTurn", state.turn)) if sc is Dictionary else int(state.turn)
	return {"source": "fj", "side": side, "score": score, "vp": margin,
		"projected_vp": proj_margin, "projected": projected,
		"live_captures": live_caps, "airfield_info": field_infos,
		"bands": bands, "paths": paths, "win_plans": win_plans,
		"remaining_turns": maxi(0, last_turn - int(state.turn) + 1),
		"last_turn": last_turn,
		"notes": ["有代价增援整组收费：只有跨档/守档需要时才投入；同组入场后全灭/撤出已扣分保留"]}


func _path_met(paths: Array, pid: String, side: String) -> bool:
	for p in paths:
		if p is Dictionary and str(p.get("id", "")) == pid:
			return bool(p.get("met", false)) if str(p.get("side", "")) == side else not bool(p.get("met", false))
	return false


func compute_vp(state) -> Dictionary:
	var victory: Dictionary = _scenario.get("victory", {})
	var details: Array[String] = []
	var bridges := 0
	var bridge_goal := 0
	var axis := 0
	var allied := 0
	var owners := {}
	for bridge in victory.get("bridges", []):
		bridge_goal += int(bridge["count"])
		var path: Array = bridge["path"]
		var owner := _bridge_owner(state, path)
		for hx in path:
			owners[hx] = owner
		if owner == "axis":
			bridges += int(bridge["count"])
			axis += int(bridge["vp"])
			details.append("%s +%d" % [bridge["name"], bridge["vp"]])
	var controlled_fields := 0
	for field in victory["airfields"]:
		var hx: String = field["hexes"][0]
		if not in_play_area(hx):
			continue
		owners[hx] = "allied" if state.control_of(hx) == "allied" else ""
		# 4.0a：机场内有敌方（荷军）AA 射程覆盖时不算控制，不计德军机场 VP。
		var field_ok: bool = state.airdrop_mod.field_controlled(hx) and _fj_aa_blockers(state, hx).is_empty()
		if field_ok:
			owners[hx] = "axis"
			controlled_fields += 1
			axis += int(field["vp"])
			details.append("%s +%d" % [field["name"], field["vp"]])
	if _places["refinery"].any(in_play_area) and state.vp_ledger.get("destroyedRefinery", []).is_empty():
		axis += int(_victory_rules["refineryVP"])
		details.append("炼油厂 +%d" % _victory_rules["refineryVP"])
	var communications: Array = victory.get("communications", [])
	if state.game_over and not communications.is_empty():
		var length := _cleared_communications(state, communications)
		var line: Dictionary = _victory_rules["communications"]
		var points := mini(int(line["max"]), roundi(length / float(line["hexesPerPoint"])))
		axis += points
		details.append("交通线 %d 格 +%d" % [length, points])
	# 4.0e(3) 和勘误 19 按是否曾入场收费。重连时客机只收到存活单位和公开日志。
	var departed := {}
	var para_losses := 0
	for loss in state.eliminated:
		var uid := str(loss["id"])
		departed[uid] = true
		var unit: Dictionary = state.unit_def(uid)
		if unit.get("type") == "fj" and str(unit.get("formation", "")) in ["1FJR", "2FJR"]:
			para_losses += 1
	var evacuations := {}
	for departure in state.exit_log:
		departed[departure["uid"]] = true
		if departure["side"] == special_units.loyal_side(departure["uid"]):
			evacuations[departure["uid"]] = int(departure["turn"])
	for cost in victory.get("reinforcementCosts", []):
		if cost["units"].any(func(uid): return state.is_alive(uid) or departed.has(uid)):
			axis += int(cost["vp"])
			details.append("%s +%d" % [cost["name"], cost["vp"]])
	var captures: Dictionary = victory.get("captures", {})
	var leaders_captured := 0
	for uid in captures:
		var item: Dictionary = captures[uid]
		if evacuations.has(uid) and bool(item.get("timing", false)):
			var exit_turn: int = evacuations[uid]
			var points := 0
			for award in _victory_rules["evacuation"]:
				if exit_turn <= int(award["throughTurn"]):
					points = int(award["vp"])
					break
			axis += points
			details.append("%s撤离 +%d" % [item["name"], points])
		elif state.game_over and not evacuations.has(uid) and (bool(item.get("evacuation", false)) \
				or state.vp_ledger.get("pow", {}).has(uid) \
				or (state.unit_state.has(uid) and state.unit_side(uid) != special_units.loyal_side(uid))):
			var points := int(item["vp"])
			if special_units.loyal_side(uid) == "allied":
				axis += points
				leaders_captured += int(bool(item.get("evacuation", false)))
			else:
				allied += points
			details.append("%s +%d" % [item["name"], points])
	var air_losses := int(state.vp_ledger.get("airlift", {}).get("lost", 0))
	var fraction := 0.5 if state.game_over else 0.0
	var losses: Dictionary = _victory_rules["losses"]
	var loss_points := floori(para_losses / float(losses["paratroopersPerPoint"]) + fraction) \
		+ floori(air_losses / float(losses["ju52PerPoint"]) + fraction)
	allied += loss_points
	if loss_points > 0:
		details.append("荷军损失分 %d（伞兵排 %d、Ju-52 %d）" % [loss_points, para_losses, air_losses])
	var result := {"vp": axis - allied, "axis": axis, "allied": allied, "details": details,
		"objectiveSides": owners}
	match str(victory.get("mode", "")):
		"points":
			result["objective"] = "净分 %+d" % (axis - allied)
			var lines: Array[String] = ["德军 %d VP  −  荷军 %d VP" % [axis, allied]]
			lines.append_array(details)
			if not state.game_over:
				lines.append("终局结算俘虏、未撤离目标和交通线，损失分届时四舍五入。")
			result["hint"] = "\n".join(lines)
		"bridges":
			if state.game_over:
				result["result"] = "德军胜利" if bridges == bridge_goal else "荷军胜利"
			result["bridges"] = bridges
			result["bridgeGoal"] = bridge_goal
		"den_haag":
			if state.game_over:
				result["result"] = "德军胜利" if controlled_fields >= 2 or leaders_captured >= 2 else "荷军胜利"
			result["airfields"] = controlled_fields
			result["captured"] = leaders_captured
			result["objective"] = "德控机场 %d/3" % controlled_fields
			var status: Array[String] = []
			for uid in captures:
				if not captures[uid].get("evacuation", false):
					continue
				var captured: bool = state.game_over or state.vp_ledger.get("pow", {}).has(uid)
				var label := "已撤离" if evacuations.has(uid) else ("被俘" if captured else "未撤离")
				status.append(str(captures[uid]["name"]) + label)
			result["summary"] = "%s，%s" % [result["objective"], "，".join(status)]
			result["hint"] = result["summary"] + "\n" + str(victory.get("briefing", ""))
	return result


## 3.5a/3.5b：卡车、被载乘员、黄金、战俘都并进同一移动组；
## 堆叠窗只留一枚“主操作单位”，附属物已经在盘面上缩成角标，不再占行。
func stack_display_units(state, ids: Array) -> Array:
	var out: Array = []
	for raw in ids:
		var uid := str(raw)
		if uid == special_units.GOLD or special_units.is_pow(uid):
			continue
		if special_units.carrier_of(uid) != "":
			continue
		if state.unit_class(uid) == "transport" and not special_units.truck_load(uid).is_empty():
			var host := movement_display(state, uid)
			if host != "" and not out.has(host):
				out.append(host)
			continue
		if not out.has(uid):
			out.append(uid)
	return out


## 装载动作按当前多选收窄：玩家在堆叠窗里圈了哪几枚，就只给那几枚上车。
func filter_rule_actions(_state, uid: String, actions: Array, selected: Array) -> Array:
	var ids := selected.map(func(v): return str(v))
	var out: Array = []
	for action in actions:
		if str(action.get("id", "")) == "truckIn" \
				and (not ids.has(str(action.get("uid", ""))) or not ids.has(str(action.get("item", "")))):
			continue
		out.append(action)
	return out


func unit_rule_actions(state, uid: String, target: String, guns: Array) -> Array:
	var out: Array = []
	out.append_array(special_units.reorganization_actions(uid))
	# 被载乘员是这一组的主图：右键它也要能下车，不能只认缩掉的卡车。
	var carrier: String = special_units.carrier_of(uid)
	if carrier != "":
		out.append_array(special_units.truck_unload_actions(uid))
	else:
		out.append_array(special_units.truck_actions(uid))
	if not engineers.canal_options(uid).is_empty():
		out.append({"id": "engineerCanal", "uid": uid, "label": "运河架桥",
			"engineerKind": "canal_bridge"})
	for prisoner in special_units.colocated_prisoners(uid):
		out.append({"id": "guard", "uid": uid, "item": prisoner,
			"label": "护送 " + state.unit_name(prisoner)})
	var gold_uid: String = carrier if carrier != "" else uid
	if special_units.can_handle_gold(gold_uid):
		out.append({"id": "gold", "uid": gold_uid, "focusCarrier": true,
			"label": "卸下黄金储备" if special_units.moves_gold(gold_uid) else "装载黄金储备"})
	if special_units.moves_gold(gold_uid) and can_evacuate(state, special_units.GOLD):
		out.append({"id": "evacuate", "uid": special_units.GOLD, "label": "撤离黄金储备"})
	if fire_support.can_remove_standing(uid):
		out.append({"id": "removeStanding", "uid": uid, "label": "撤掉持续炮击"})
	if not fire_support.redeploy_hexes(uid).is_empty():
		out.append({"id": "redeployStanding", "uid": uid, "label": "重新布设持续炮击"})
	if guns.size() > 0:
		for gun in guns:
			var gun_uid := str(gun)
			if fire_support.can_place_standing(gun_uid, target):
				out.append({"id": "placeStanding", "uid": gun_uid, "item": target,
					"label": "布设持续炮击 · " + state.unit_name(gun_uid)})
	return out


func apply_rule_action(state, action: Dictionary) -> bool:
	var uid := str(action["uid"])
	match str(action["id"]):
		"guard": return special_units.assign_guard(uid, action["item"])
		"gold": return special_units.toggle_gold_carrier(uid)
		"evacuate": return evacuate(state, uid)
		"removeStanding": return fire_support.remove_standing(uid)
		"placeStanding": return fire_support.place_standing(uid, action["item"])["ok"]
		"reorganize", "adHoc", "adHocSplit": return special_units.reorganize(action)
		"truckIn", "truckOut": return special_units.change_truck_load(action)
	return false


func _finish_resupply(state) -> void:
	var resupply: Dictionary = _scenario.get("resupplyShip", {})
	if resupply.is_empty() or state.turn != int(resupply["unloadTurn"]):
		return
	var port := str(state.vp_ledger.get("unloadedMunitions", ""))
	var linked := _supply_trace(state, "allied", [port]) if port != "" else {}
	for uid in state.unit_state:
		var definition: Dictionary = state.unit_def(uid)
		if state.is_alive(uid) and definition.get("nation") == "du" and definition.get("type") == "art":
			var hx: String = state.unit_state[uid]["hex"]
			if hx != "" and not linked.has(hx):
				state._exit_unit(uid, hx, 0.0)


func _cleared_communications(state, route: Array) -> int:
	var blocked := {}
	for uid in state.unit_state:
		if not state.is_alive(uid) or state.unit_side(uid) != "allied" or state.unit_def(uid).get("nation") != "du":
			continue
		var hx: String = state.unit_state[uid]["hex"]
		if not state.hexes.has(hx):
			continue
		blocked[hx] = true
		for nearby in HexGrid.neighbors(hx):
			blocked[nearby] = true
	for i in route.size():
		if blocked.has(route[i]):
			return i + 1
	return route.size()


## AI 过桥目标：已经踩在未控制的桥面上时，告诉 AI 该往哪一端穿过去。
## 中间格按已记录的来向继续走向对岸；没来向时先靠向 0 端，下一步即可记来向。
func ai_cross_goal(state, uid: String, route: Array) -> String:
	if route.size() < 2:
		return ""
	var st: Dictionary = state.unit_state.get(uid, {})
	var start := str(st.get("hex", ""))
	var idx := route.find(start)
	if idx < 0:
		return ""
	if idx == 0:
		return str(route[route.size() - 1])
	if idx == route.size() - 1:
		return str(route[0])
	var key := "|".join(route)
	var appr: Dictionary = state.vp_ledger.get("bridgeApproaches", {})
	var unit_appr: Dictionary = appr.get(uid, {}) if appr.get(uid, {}) is Dictionary else {}
	if unit_appr.has(key):
		var a := int(unit_appr[key])
		if a == 0:
			return str(route[route.size() - 1])
		if a == route.size() - 1:
			return str(route[0])
	return str(route[0])


func _bridge_owner(state, path: Array) -> String:
	var control: Dictionary = state.vp_ledger.get("bridgeControl", {})
	var owner := str(control.get("|".join(path), ""))
	if not path.all(func(hx): return in_play_area(hx)):
		return ""
	# 未记录的桥按初始归属属于防守方，不存在中立桥。
	if owner == "":
		owner = "allied"
	# 4.0a suspends a hexside bridge's VP only when opponents occupy opposite banks.
	if path.size() == 2:
		var a: String = path[0]
		var b: String = path[1]
		if not state.hex_units_side(a, "axis").is_empty() and not state.hex_units_side(b, "allied").is_empty():
			return ""
		if not state.hex_units_side(b, "axis").is_empty() and not state.hex_units_side(a, "allied").is_empty():
			return ""
	return owner


func make_bridges(_state):
	return null


## 2.9 运河架桥：动作从右键菜单进入工兵态，候选格边仍由盘面高亮后点选，
## 不在菜单里列格号。内核只负责“点边 → 让作品层执行”，规则仍留在这里。
func engineer_candidates(state, uid: String, kind: String) -> Array:
	if kind != "canal_bridge":
		return []
	var here := str(state.unit_state.get(uid, {}).get("hex", ""))
	var out: Array = []
	for to in engineers.canal_options(uid):
		out.append({"hex": str(to), "spans": [[here, str(to)]]})
	return out


func engineer_apply(state, uid: String, spans: Array, kind: String) -> Dictionary:
	if kind != "canal_bridge" or spans.is_empty():
		return {}
	var span: Array = spans[0]
	if span.size() < 2:
		return {"handled": true, "ok": false, "reason": "这里没有可以作业的运河格边"}
	var ok: bool = engineers.start(uid, str(span[1]))
	return {"handled": true, "ok": ok,
		"reason": "" if ok else "架桥队本阶段已经动过，或这条边不能架桥"}



func rules_overlay() -> Dictionary:
	return {
		"layer": "work",
		"work": "fallschirmjaeger",
		"phases": ["airDrop"],
		"stacking": 4,
		"rulePrefix": "FJ",
		"constants": {
			"effects.oos.attack": {"value": 0.5, "rule": "FJ 1.5"},
			"effects.oos.defense": {"value": 0.5, "rule": "FJ 1.5"},
			"effects.oos.barrage": {"value": false, "rule": "FJ 1.5"},
		},
		"notes": [
			"1.3 堆叠 4；卡车/领袖/金库/桥/空/海军不计。",
			"1.4 DG：不能移动/攻击/AA/弹幕，无 ZOC，防御 1/2。",
			"1.5 OOS：攻防 1/2，炮兵不能弹幕。",
			"1.7 弹幕：战斗力即弹幕值，每单位每回合 1 次，EZOC 内不能弹幕。",
			"1.8 AA：每格合计最多 4 点，每单位每回合 1 次。",
			"2.1 双方前两回合无补给阶段；第 2 回合仅用上一回合剩余 Ju-52 点。",
			"2.5a 空降只落 Open/Orchard/Dunes，单格 ≤4 步。",
			"2.6 空运只在昼间且机场无荷军时进行。",
		],
	}
