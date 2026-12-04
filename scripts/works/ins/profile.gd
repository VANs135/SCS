class_name InsProfile
extends WorkProfile

## It Never Snows v1.1 profile (SCS 1.8).
##
## Scope: special rules only. Units, map, setup and scenarios are not in the
## project yet, so this profile deliberately does not pretend to be playable.
## Table lookups return neutral values until data/works/ins/tec.json and
## crt.json are added.

const WORK_ID := "it-never-snows"
const RULES_SCRIPT = preload("res://scripts/works/ins/rules.gd")

var rules: InsRules


func _init() -> void:
	work_id = WORK_ID
	data_dir = "res://data/works/ins/"
	default_scenario_id = ""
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


# Tables are intentionally pending until the INS map/TEC data is connected.
func terrain_mp(_tec: Dictionary, _terrain: String, _weather_name: String, _motorized: bool = false) -> float:
	return 1.0


func road_mp(_tec: Dictionary, _kind: String, _weather_name: String, _motorized: bool = false) -> float:
	return 1.0


func combat_shift(_terrain: String, _tec: Dictionary) -> int:
	return 0


func barrage_mod(_terrain: String, _tec: Dictionary) -> int:
	return 0


func overrun_state(_terrain: String, _tec: Dictionary) -> int:
	return 1


func air_strike_rating(side: String) -> int:
	return rules.air_strike_rating(side) if rules != null else 0


func air_strike_requires_spotter(_side: String) -> bool:
	return false


func air_strike_limit(side: String, _weather_name: String) -> int:
	return rules.air_strike_max(side) if rules != null else 0


func air_strike_allowed(_side: String, _hx: String) -> bool:
	return true


func barrage_max_per_target() -> int:
	return rules.barrage_max_per_target() if rules != null else 0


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
