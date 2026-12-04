class_name WorkProfile
extends RefCounted

## Base contract for a work (game) profile.
##
## The core owns SCS 1.8 judgements. A profile only answers questions whose
## answer really differs by work: stacking, table lookups, air strike values,
## supply sources, OOS attack, overrun cost and reconstruction.
##
## Profiles must not contain scenario ids, setup data or victory thresholds.

var work_id := ""
var name := ""
var data_dir := ""
var default_scenario_id := ""
var work_data: Dictionary = {}


func load_work(dir: String) -> bool:
	data_dir = dir
	work_data = _read_json(dir + "work.json")
	if work_data.is_empty():
		return false
	work_id = str(work_data.get("workId", work_id))
	name = str(work_data.get("name", name))
	return true


func scenario_path(scenario_id: String) -> String:
	if scenario_id == "":
		return ""
	if scenario_id.ends_with(".json"):
		return scenario_id
	return "scenario_%s.json" % scenario_id.replace(".", "_")


func _read_json(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var parsed = JSON.parse_string(f.get_as_text())
	return parsed if parsed is Dictionary else {}


# ---------------------------------------------------------------- base SCS 1.8
func stacking_limit() -> int:
	return 3


func stacking_limit_for(_hex_features: Dictionary, _side: String) -> int:
	return stacking_limit()


func exploitation_allowed(_weather: String) -> bool:
	return true


func terrain_mp(_tec: Dictionary, _terrain: String, _weather: String, _motorized: bool = false) -> float:
	return 1.0


func road_mp(_tec: Dictionary, _kind: String, _weather: String, _motorized: bool = false) -> float:
	return 1.0


func combat_shift(_terrain: String, _tec: Dictionary) -> int:
	return 0


func barrage_mod(_terrain: String, _tec: Dictionary) -> int:
	return 0


func overrun_state(_terrain: String, _tec: Dictionary) -> int:
	return 1


func air_strike_rating(_side: String) -> int:
	return 4


func air_strike_requires_spotter(_side: String) -> bool:
	return true


func air_strike_spotter_radius(_side: String) -> int:
	return 3


func air_strike_allowed(_side: String, _hx: String) -> bool:
	return true


func barrage_max_per_target() -> int:
	return 3


func barrage_declaration_required() -> bool:
	return false


func oos_attack_multiplier() -> float:
	return 0.5


func supply_sources(_hexes: Dictionary, _side: String) -> Array:
	return []


func is_reconstructable(_unit_def: Dictionary) -> bool:
	return false


func artillery_cap(_side: String, _weather: String, _roll: int) -> int:
	return 999


func overrun_requires_exploit() -> bool:
	return false


func overrun_ignores_target_terrain_cost() -> bool:
	return false


func overrun_cost_mp() -> float:
	return 2.0


func overrun_max_target_terrain_mp() -> float:
	return 2.0


func overrun_allowed_in_weather(_weather_name: String) -> bool:
	return true


func overrun_from_overstack_allowed() -> bool:
	return false
