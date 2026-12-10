class_name AfbRules
extends RefCounted

## Autumn for Barbarossa special-rules data service (SCS 1.8).
##
## Clause text stays in data/works/afb/rules.json. The program only checks that
## the data set loaded; rule lookup is deliberately not exposed in the game UI.

const RULES_PATH := "res://data/works/afb/rules.json"
const PROFILE_PATH := "res://data/works/afb/profile.json"

var clauses: Dictionary = {}
var profile_data: Dictionary = {}


func load_all() -> bool:
	var rules := _read_json(RULES_PATH)
	var prof := _read_json(PROFILE_PATH)
	if rules.is_empty() or prof.is_empty():
		push_error("AFB rules data missing: " + RULES_PATH + " / " + PROFILE_PATH)
		return false
	profile_data = prof
	clauses.clear()
	for raw in rules.get("clauses", []):
		if raw is Dictionary:
			clauses[str(raw.get("id", ""))] = raw
	return not clauses.is_empty()


func _read_json(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var parsed = JSON.parse_string(f.get_as_text())
	return parsed if parsed is Dictionary else {}


func clause_count() -> int:
	return clauses.size()


func phase_order(side: String) -> Array:
	var value = profile_data.get("phaseOrder", {}).get(side, [])
	return value.duplicate() if value is Array else []


func stacking_limit() -> int:
	return int(profile_data.get("stacking", 3))
