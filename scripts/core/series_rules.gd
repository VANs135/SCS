class_name SeriesRules
extends RefCounted

## SCS 1.8 series constants (通规集).
##
## This object is data, not a work profile. It only answers questions that the
## printed SCS series rules answer for every work: ZOC cost, overrun cost,
## rounding, the standard phase skeleton and the series ZOC switches.
## Work-specific values (stacking, TEC, CRT, weather, barrage, air, DG, VP)
## stay in scripts/works/<work>.

const DEFAULT_PATH := "res://data/series/scs-1.8.json"

var data: Dictionary = {}
var loaded := false


func load_all(path: String = DEFAULT_PATH) -> bool:
	data = _read_json(path)
	loaded = not data.is_empty()
	if not loaded:
		push_error("SCS series data missing: " + path)
	return loaded


func _read_json(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var parsed = JSON.parse_string(f.get_as_text())
	return parsed if parsed is Dictionary else {}


func version() -> String:
	return str(data.get("version", ""))


func zoc_mp_cost() -> float:
	return float(data.get("zoc_mp_cost", 0))


func overrun_mp_cost() -> float:
	return float(data.get("overrun_mp_cost", 0))


func rounding() -> String:
	return str(data.get("rounding", "half_up"))


func standard_phases() -> Array:
	return data.get("phases", {}).get("standard", [])


func zoc_requires_printed_attack() -> int:
	return int(data.get("zoc", {}).get("requires_printed_attack_at_least", 1))


func zoc_blocks_supply() -> bool:
	return bool(data.get("zoc", {}).get("blocks_supply", true))


func retreat_loss_per_zoc_hex() -> int:
	return int(data.get("zoc", {}).get("retreat_loss_per_zoc_hex", 1))


func overrun_prohibited_from_zoc() -> bool:
	return bool(data.get("zoc", {}).get("overrun_prohibited_if_start_in_zoc", true))


func result_kinds() -> Array:
	return data.get("resultKinds", [])


func oos_effect(key: String, fallback = 0.5):
	return data.get("effects", {}).get("oos", {}).get(key, fallback)


func oos_attack_multiplier() -> float:
	return float(oos_effect("attack", 0.5))


func oos_defense_multiplier() -> float:
	return float(oos_effect("defense", 0.5))


func oos_movement_multiplier() -> float:
	return float(oos_effect("movement", 0.5))


func oos_barrage_allowed() -> bool:
	return bool(oos_effect("barrage", false))


func oos_has_zoc() -> bool:
	return bool(oos_effect("zoc", false))


func oos_can_exploit() -> bool:
	return bool(oos_effect("exploit", false))


## SCS 7.4 standard rounding. The series file names the mode; unknown modes
## fall back to half-up rather than silently changing a combat odds column.
func round_ratio(value: float) -> int:
	match rounding():
		"floor", "down":
			return int(floor(value))
		"ceil", "up":
			return int(ceil(value))
		_:
			return int(floor(value + 0.5))
