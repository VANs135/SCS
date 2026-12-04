class_name InsProfile
extends WorkProfile

## It Never Snows v1.1 profile (SCS 1.8).
##
## Scope: special rules plus the imported units/scenarios/TEC/CRT data layer.
## The terrain database and 4096-wide stitched map are connected; scenario
## setup can start, while entry areas/DZ and reinforcement batches remain partial.

const WORK_ID := "it-never-snows"
const RULES_SCRIPT = preload("res://scripts/works/ins/rules.gd")

var rules: InsRules


func _init() -> void:
	work_id = WORK_ID
	data_dir = "res://data/works/ins/"
	# 5.1 is the campaign opening but its airborne drop still lives in
	# pendingSetup; 5.4 is the first scenario with both sides placed on the map.
	default_scenario_id = "5.4" if FileAccess.file_exists(data_dir + "map.json") else ""
	map_image = "res://assets/map/ins.png"
	rules = RULES_SCRIPT.new()
	rules.load_all()
	load_work(data_dir)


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


func objective_side() -> String:
	return "allied"


func default_weather() -> String:
	return "clear"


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


func exploitation_allowed(_weather_name: String) -> bool:
	return true


# APP9 / APP8. The imported TEC keeps the printed text and parsed values.
func terrain_mp(tec: Dictionary, terrain: String, weather_name: String, motorized: bool = false) -> float:
	return InsTables.terrain_mp(tec, terrain, weather_name, motorized)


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


func hex_barrage_mod(terrain_names: Array, tec: Dictionary) -> int:
	var best := 0
	var found := false
	for name in terrain_names:
		var mod := barrage_mod(str(name), tec)
		if not found:
			best = mod
			found = true
		else:
			best = maxi(best, mod)
	return best


func overrun_state(terrain: String, tec: Dictionary) -> int:
	return InsTables.overrun_state(terrain, tec)


## INS APP9 note f: Polder is overrun-capable but the attacker is halved.
func overrun_attacker_half(terrain: String, tec: Dictionary) -> bool:
	return InsTables.attacker_half(terrain, tec)


## INS TEC: River +2 MP (not a major/minor split); Sea Line is prohibited
## without a road/rail, passable along one; any bridge is free.
func edge_cost(kind: String, _weather_name: String) -> float:
	var k := kind.to_lower()
	if k == "":
		return 0.0
	if k.contains("bridge"):
		return 0.0
	var has_road := k.contains("road") or k.contains("railroad")
	if k.contains("sea_line") or k.contains("sea"):
		return 0.0 if has_road else IMPASSABLE
	if k.contains("river"):
		return 2.0
	return 0.0


## INS APP9: attacking across a River hexside halves the attacker; Sea Line is
## prohibited except via a bridge/road crossing.
func can_attack_across_edge(kind: String, _weather_name: String) -> bool:
	var k := kind.to_lower()
	if (k.contains("sea_line") or k.contains("sea")) and not k.contains("bridge") \
			and not k.contains("road") and not k.contains("railroad"):
		return false
	return true


func attack_across_edge_multiplier(kind: String, _weather_name: String) -> float:
	var k := kind.to_lower()
	if (k.contains("sea_line") or k.contains("sea")) and not k.contains("bridge") \
			and not k.contains("road") and not k.contains("railroad"):
		return 0.0
	if k.contains("river") and not k.contains("bridge"):
		return 0.5
	return 1.0


func air_strike_rating(side: String) -> int:
	return rules.air_strike_rating(side) if rules != null else 0


## INS-1.10a: modified roll <= barrage rating, or a raw 1, gives DG.
func barrage_result(_unit_def: Dictionary, rating: int, roll: int, mod: int) -> Dictionary:
	var modified := roll + mod
	var dg := modified <= rating
	if roll == 1 and (rules == null or rules.barrage_raw_one_always_dg()):
		dg = true
	return {"modified": modified, "dg": dg, "step": false}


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


func air_strike_allowed(_side: String, _hx: String) -> bool:
	return true


func barrage_max_per_target() -> int:
	return rules.barrage_max_per_target() if rules != null else 0


## INS-1.9/1.10: no LOS, but a friendly unit must be adjacent to the target;
## artillery can self-spot an adjacent target.
func barrage_requires_spotter(_side: String) -> bool:
	return true


func barrage_declaration_required() -> bool:
	return true


func oos_attack_multiplier() -> float:
	return 0.0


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


## INS-1.8a: the Germans trace supply to any Entry Area hex on the west, north
## or east map edge. A (the Allied south edge) is not a German source.
## Allied airborne/XXX Corps sources need DZ/LZ and the 5-hex road trace, which
## are not calibrated yet; that side still takes the "skip" gate below.
func supply_sources(hexes: Dictionary, side: String) -> Array:
	var out: Array = []
	if side != "german":
		return out
	for letter in entry_areas:
		var area: Dictionary = entry_areas[letter]
		if str(area.get("side", "")) != "german":
			continue
		for hx in area.get("hexes", []):
			var key := str(hx)
			if hexes.has(key) and not out.has(key):
				out.append(key)
	return out


## German edge entry areas are calibrated (C–L; B still missing). Allied
## DZ/LZ and the XXX Corps trace are not, so only the German side is ready.
func supply_rules_ready(side: String = "") -> bool:
	return side == "german" and not entry_areas.is_empty()


func is_reconstructable(_unit_def: Dictionary) -> bool:
	return false


func artillery_cap(_side: String, _weather_name: String, _roll: int) -> int:
	# INS uses Artillery Ammunition pools, not a weather-driven barrage cap.
	return 999


func overrun_requires_exploit() -> bool:
	return rules.overrun_requires_exploit() if rules != null else true


func overrun_ignores_target_terrain_cost() -> bool:
	return rules.overrun_ignores_target_terrain_cost() if rules != null else true


func overrun_cost_mp() -> float:
	return rules.overrun_cost_mp() if rules != null else 2.0


func overrun_max_target_terrain_mp() -> float:
	return 999.0


func overrun_allowed_in_weather(_weather_name: String) -> bool:
	return true


func overrun_from_overstack_allowed() -> bool:
	return rules.overrun_from_overstack_allowed() if rules != null else false


## INS-1.5: overstack at end of movement is destroyed; after a retreat it is DG.
## These are work special rules, not SCS 1.8 defaults.
func overstack_effect(context: String) -> String:
	if rules == null:
		return "destroy"
	if context == "retreat":
		return rules.overstack_after_retreat()
	return rules.overstack_at_end_of_phase()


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


## INS-1.7: the DG Removal phase removes DG; cleanup also clears as a fallback.
func on_cleanup(state, side: String) -> void:
	state.clear_dg(side)
