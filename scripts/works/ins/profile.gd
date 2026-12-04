class_name InsProfile
extends WorkProfile

## It Never Snows v1.1 profile (SCS 1.8).
##
## Scope: special rules plus the imported units/scenarios/TEC/CRT data layer.
## The map is still missing, so the work remains data-only and cannot start a
## scenario; table lookups are real but there is no hex grid to apply them to.

const WORK_ID := "it-never-snows"
const RULES_SCRIPT = preload("res://scripts/works/ins/rules.gd")

var rules: InsRules


func _init() -> void:
	work_id = WORK_ID
	data_dir = "res://data/works/ins/"
	default_scenario_id = "5.1" if FileAccess.file_exists(data_dir + "map.json") else ""
	rules = RULES_SCRIPT.new()
	rules.load_all()
	load_work(data_dir)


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


## INS TEC: River +2 MP (not a major/minor split); Sea Line prohibited unless
## along a road/rail; full-hex bridge and ordinary bridge are free.
func edge_cost(kind: String, _weather_name: String) -> float:
	var k := kind.to_lower()
	if k == "" or k.contains("bridge"):
		return 0.0
	if k.contains("sea"):
		return IMPASSABLE
	if k.contains("river"):
		return 2.0
	return 0.0


## INS APP9: attacking across a River hexside halves the attacker; Sea Line is
## prohibited except via a bridge/road crossing (road handling still map-pending).
func can_attack_across_edge(kind: String, _weather_name: String) -> bool:
	var k := kind.to_lower()
	if k.contains("sea") and not k.contains("bridge"):
		return false
	return true


func attack_across_edge_multiplier(kind: String, _weather_name: String) -> float:
	var k := kind.to_lower()
	if k.contains("sea") and not k.contains("bridge"):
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


func supply_sources(_hexes: Dictionary, _side: String) -> Array:
	# Entry Areas A-L and DZ/LZ locations are map data; not connected yet.
	return []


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


## INS-1.7: the DG Removal phase removes DG; cleanup also clears as a fallback.
func on_cleanup(state, side: String) -> void:
	state.clear_dg(side)
