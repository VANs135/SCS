class_name WorkProfile
extends RefCounted

## Base contract for a work (game) profile.
##
## The core owns SCS 1.8 judgements. A profile only answers questions whose
## answer really differs by work: side ids/names, phase order, stacking, table
## lookups, weather modifiers, barrage/air result models, supply sources, OOS
## attack, overrun cost, loss VP and reconstruction.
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


# ---------------------------------------------------------------- sides
## Side ids are data, not core assumptions. Rostov uses axis/soviet; INS uses
## german/allied. GameState only ever asks the profile.
func side_ids() -> Array:
	return ["axis", "soviet"]


func default_side() -> String:
	var ids := side_ids()
	return str(ids[0]) if not ids.is_empty() else ""


func opponent(side: String) -> String:
	for id in side_ids():
		if str(id) != side:
			return str(id)
	return ""


func side_name(side: String) -> String:
	return side


func objective_side() -> String:
	return "axis"


func default_weather() -> String:
	return "clear"


# ---------------------------------------------------------------- phase flow
## Phase ids are strings so a work can put its own order in data without the
## core owning a per-work enum. Unknown ids are ignored by GameState.
func phase_order(_side: String) -> Array:
	return ["reinforcement", "movement", "barrage", "combat",
		"exploitation", "supply", "cleanup"]


func phase_label(id: String) -> String:
	match id:
		"reinforcement": return "增援"
		"preBarrage": return "炮击准备"
		"roadMarch": return "道路行军"
		"airDrop": return "空降"
		"movement": return "移动"
		"barrage": return "炮击"
		"combat": return "战斗"
		"exploitation": return "进击"
		"supply": return "补给"
		"dgRemoval": return "DG 清理"
		"cleanup": return "清理"
	return "?"


## Which phases count as this side's barrage phase(s), by phase id.
func barrage_phases(_side: String) -> Array:
	return ["barrage"]


## Which phases may this side fly air strikes, by phase id.
func air_strike_phases(_side: String) -> Array:
	return ["barrage"]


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


func artillery_cap_roll_needed(_side: String, _weather: String) -> bool:
	return false


func attack_multiplier(_unit_def: Dictionary, _side: String, _weather: String) -> float:
	return 1.0


func defense_multiplier(_unit_def: Dictionary, _side: String, _weather: String) -> float:
	return 1.0


func retreat_steps(_weather: String, steps: int) -> int:
	return steps


func air_strike_limit(_side: String, _weather: String) -> int:
	return 999


## Barrage result model. The base is SCS 1.8's rating-2 step model. A work with
## a different Kill Roll table overrides this and still leaves target selection,
## DG/step application and logging in the core.
func barrage_result(_unit_def: Dictionary, rating: int, roll: int, mod: int) -> Dictionary:
	var modified := roll + mod
	return {
		"modified": modified,
		"dg": modified <= rating,
		"step": modified <= rating - 2,
	}


func air_strike_result(_side: String, rating: int, roll: int, mod: int) -> Dictionary:
	var modified := roll + mod
	return {
		"modified": modified,
		"dg": modified <= rating,
		"step": modified <= rating - 2,
	}


## VP adjustment for eliminated units. Work-specific because SCS works count
## different loss categories. Return {"vp": int, "detail": String}.
func vp_loss_adjustment(_eliminated: Array) -> Dictionary:
	return {"vp": 0, "detail": ""}


## Scenario entries with an empty hex: Rostov lists dead-pile armor for VP.
func count_offmap_as_loss(_side: String, _entry: Dictionary) -> bool:
	return false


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
