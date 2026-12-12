class_name AfbTables
extends RefCounted

## Table lookups for Autumn for Barbarossa: TEC, CRT, Victory, Air.
## This is a read-only data layer; the special-rule decisions live in profile.gd.

const TEC_PATH := "res://data/works/afb/tec.json"
const CRT_PATH := "res://data/works/afb/crt.json"
const AIR_PATH := "res://data/works/afb/air.json"
const VICTORY_PATH := "res://data/works/afb/victory.json"
## TEC 的 "All" 是“进入后剩余 MA 归零”，不是 "P" 的禁入。内核只吃数值，
## 这里给一个小于禁入哨兵的相对值；真正的“用尽当前剩余 MA”由 AFB profile
## 的 movement_step_cost 按 1.3a/TEC 原文折算。
const ALL_MP := 999.0
const PROHIBITED_MP := 1.0e9

var tec: Dictionary = {}
var crt: Dictionary = {}
var air: Dictionary = {}
var victory: Dictionary = {}
var _tec_rows: Dictionary = {}


func load_all() -> bool:
	tec = _read_json(TEC_PATH)
	crt = _read_json(CRT_PATH)
	air = _read_json(AIR_PATH)
	victory = _read_json(VICTORY_PATH)
	_tec_rows.clear()
	for row in tec.get("rows", []):
		if row is Dictionary and str(row.get("terrain", "")) != "":
			_tec_rows[str(row["terrain"])] = row
	return not _tec_rows.is_empty() and not crt.is_empty()


func _read_json(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var parsed = JSON.parse_string(f.get_as_text())
	return parsed if parsed is Dictionary else {}


func tec_row(terrain: String) -> Dictionary:
	return _tec_rows.get(terrain, {})


## TEC movement values are fractions/words printed per side column.
## "ot" means "use the other terrain in the hex"; every AFB "ot" row sits on
## open ground, so it resolves to the Open column for that side.
func raw_mp(terrain: String, side: String) -> String:
	var row := tec_row(terrain)
	if row.is_empty():
		return "ot"
	return str(row.get("mp_soviet" if side == "soviet" else "mp_german", "ot")).strip_edges()


func is_all_mp(terrain: String, side: String) -> bool:
	return raw_mp(terrain, side).to_lower() == "all"


func terrain_mp(terrain: String, side: String) -> float:
	var raw := raw_mp(terrain, side)
	match raw.to_lower():
		"", "ot":
			return terrain_mp("Open", side) if terrain != "Open" else 1.0
		"all":
			return ALL_MP
		"p":
			return PROHIBITED_MP
		"¼", "1/4":
			return 0.25
		"½", "1/2":
			return 0.5
		"¾", "3/4":
			return 0.75
	var n := raw.replace("+", "").to_float()
	return n


## Combat shift: "Left 1" means one column left (attacker disadvantage).
func combat_shift(terrain: String) -> int:
	var raw := str(tec_row(terrain).get("combat", "ot")).to_lower()
	if raw.find("left") >= 0:
		var m := raw.rfind("left")
		var tail := raw.substr(m + 4).strip_edges()
		if tail.is_valid_int():
			return -int(tail)
		return -1
	if raw.find("right") >= 0:
		var m := raw.rfind("right")
		var tail := raw.substr(m + 5).strip_edges()
		if tail.is_valid_int():
			return int(tail)
		return 1
	return 0


func barrage_mod(terrain: String) -> int:
	var raw := str(tec_row(terrain).get("barrage", "")).strip_edges()
	if raw.begins_with("+"):
		return int(raw.substr(1))
	if raw.begins_with("-"):
		return int(raw)
	return 0


## -1 = "ot" (consult the other terrain); 0 = No; 1 = Yes.
func overrun_state(terrain: String) -> int:
	var raw := str(tec_row(terrain).get("overrun", "ot")).strip_edges().to_lower()
	if raw == "no":
		return 0
	if raw == "yes":
		return 1
	return -1


func air_value(side: String, key: String, fallback: int = 0) -> int:
	var group: Dictionary = air.get(side, {}) if air is Dictionary else {}
	if group is Dictionary and group.has(key):
		return int(group[key])
	return fallback


func victory_locations() -> Array:
	var value = victory.get("locations", [])
	return value if value is Array else []


func victory_levels() -> Array:
	var value = victory.get("levels", [])
	return value if value is Array else []
