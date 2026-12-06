class_name InsRules
extends RefCounted

## It Never Snows v1.1 special-rules service.
##
## This is a data/query layer, not a second game engine. It answers the
## questions that differ from base SCS 1.8 and keeps the clause text so every
## answer can be traced back to INS-1.x, INS-2.x, INS-3.x, INS-4.0 or an
## appendix.
##
## Not in scope: units, map, setup, scenarios 5.x.

const RULES_PATH := "res://data/works/ins/rules.json"
const PROFILE_PATH := "res://data/works/ins/profile.json"

var clauses: Dictionary = {}       # id -> clause
var errata: Array = []
var profile_data: Dictionary = {}

var _errata_by_clause: Dictionary = {}


func load_all() -> bool:
	var rules := _read_json(RULES_PATH)
	var prof := _read_json(PROFILE_PATH)
	if rules.is_empty() or prof.is_empty():
		push_error("INS rules data missing: " + RULES_PATH + " / " + PROFILE_PATH)
		return false
	profile_data = prof
	clauses.clear()
	for raw in rules.get("clauses", []):
		if raw is Dictionary:
			clauses[str(raw.get("id", ""))] = raw
	errata = rules.get("errata", [])
	_errata_by_clause.clear()
	for item in errata:
		if not item is Dictionary:
			continue
		for cid in item.get("affected_clause_ids", []):
			var key := str(cid)
			if not _errata_by_clause.has(key):
				_errata_by_clause[key] = []
			_errata_by_clause[key].append(item)
	return not clauses.is_empty()


func _read_json(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var parsed = JSON.parse_string(f.get_as_text())
	return parsed if parsed is Dictionary else {}


func clause(id: String) -> Dictionary:
	return clauses.get(id, {})


func rule_text(id: String) -> String:
	return str(clause(id).get("text", ""))


func clause_count() -> int:
	return clauses.size()


func errata_for(id: String) -> Array:
	return _errata_by_clause.get(id, [])


func phase_order(side: String) -> Array:
	var order = profile_data.get("phaseOrder", {}).get(side, [])
	return order.duplicate() if order is Array else []


# ---------------------------------------------------------------- 1.5 stacking
func stacking_limit() -> int:
	return int(profile_data.get("stacking", {}).get("default", 4))


func stacking_limit_for(hex_features: Dictionary = {}, side: String = "") -> int:
	if bool(hex_features.get("full_hex_bridge", false)):
		return int(profile_data.get("stacking", {}).get("fullHexBridge", 1))
	if side == "allied" and bool(hex_features.get("entry_area_a", false)):
		if bool(profile_data.get("stacking", {}).get("entryAreaAExempt", true)):
			return 999
	return stacking_limit()


func counts_for_stacking(unit: Dictionary, emplaced: bool = false) -> bool:
	if emplaced and bool(unit.get("bridging", false)):
		return not bool(profile_data.get("stacking", {}).get("emplacedBridgingExempt", true))
	return true


func overstack_at_end_of_phase() -> String:
	return str(profile_data.get("stacking", {}).get("overstackAtEndOfMovement", "destroy"))


func overstack_after_retreat() -> String:
	return str(profile_data.get("stacking", {}).get("overstackAfterRetreat", "dg"))


# ---------------------------------------------------------------- 1.6 / 1.17 overrun
func overrun_requires_exploit() -> bool:
	return bool(profile_data.get("overrun", {}).get("requiresExploitCapable", true))


func overrun_cost_mp() -> float:
	return float(profile_data.get("overrun", {}).get("costMp", 2))


func overrun_ignores_target_terrain_cost() -> bool:
	return bool(profile_data.get("overrun", {}).get("ignoreTargetTerrainCost", true))


func overrun_from_overstack_allowed() -> bool:
	return bool(profile_data.get("stacking", {}).get("overrunFromOverstack", false))


func overrun_max_per_stack_per_phase() -> int:
	return int(profile_data.get("overrun", {}).get("maxPerStackPerPhase", 1))


func overrun_max_per_target_per_phase() -> int:
	return int(profile_data.get("overrun", {}).get("maxPerTargetPerPhase", 1))


# ---------------------------------------------------------------- 1.7 DG / 1.8 OOS
func dg_effect(key: String):
	return profile_data.get("dg", {}).get(key, null)


func oos_effect(key: String):
	return profile_data.get("oos", {}).get(key, null)


func oos_attack_multiplier() -> float:
	return float(profile_data.get("oos", {}).get("attack", 0.0))


func oos_defense_multiplier() -> float:
	return float(profile_data.get("oos", {}).get("defense", 0.5))


# ---------------------------------------------------------------- 1.10 barrage
func barrage_declaration_required() -> bool:
	return bool(profile_data.get("barrage", {}).get("declareAllTargetsBeforeResolve", true))


func barrage_max_per_target() -> int:
	var value = profile_data.get("barrage", {}).get("maxPerTarget", null)
	return 999 if value == null else int(value)


func barrage_raw_one_always_dg() -> bool:
	return bool(profile_data.get("barrage", {}).get("rawOneAlwaysDg", true))


func barrage_kill_rule(kind: String) -> Dictionary:
	var key := "other"
	var k := kind.strip_edges().to_lower()
	if k in ["yellow", "yellow_artillery", "yellow_coded", "air", "air_strike", "yelloworair"]:
		key = "yellowOrAir"
	elif k in ["gun", "75", "88", "75mm", "88mm", "gun75or88", "gun_75_88", "gun75", "gun88"]:
		key = "gun75or88"
	var rule = profile_data.get("barrage", {}).get("kill", {}).get(key, {})
	var success: Array = []
	for value in rule.get("success", [6]):
		success.append(int(value))
	return {
		"success": success,
		"chooser": str(rule.get("chooser", "target")),
	}


# ---------------------------------------------------------------- 1.11 air strike
func air_strike_profile(side: String) -> Dictionary:
	var base: Dictionary = profile_data.get("airStrike", {})
	var side_data = base.get(side, {})
	var out: Dictionary = side_data.duplicate() if side_data is Dictionary else {}
	out["requiresSpotter"] = bool(base.get("requiresSpotter", false))
	out["usesAmmo"] = bool(base.get("usesAmmo", false))
	return out


func air_strike_rating(side: String) -> int:
	return int(air_strike_profile(side).get("rating", 4))


func air_strike_dice(side: String) -> int:
	return int(air_strike_profile(side).get("dice", 1))


func air_strike_max(side: String) -> int:
	return int(air_strike_profile(side).get("max", 10))


## 1.11: the number of air strikes is rolled in each player's Reinforcement
## Phase (2 dice Allied, 1 die German, capped at the counter limit), not read
## from the scenario file.
func air_strike_rolls_per_turn() -> bool:
	return bool(profile_data.get("airStrike", {}).get("rollPerTurn", false))


func air_strike_requires_spotter(_side: String = "") -> bool:
	return bool(profile_data.get("airStrike", {}).get("requiresSpotter", false))


# ---------------------------------------------------------------- 2.1 air drop
func air_drop_points(turn: int, is_am: bool, die: int) -> Dictionary:
	if turn == 1:
		return {"airDrop": 70, "glider": 18}
	if turn == 2:
		return {"airDrop": 12, "glider": 20}
	if is_am and turn >= 4:
		match die:
			1, 2, 3:
				return {"airDrop": 2, "glider": 0}
			4:
				return {"airDrop": 3, "glider": 3}
			5:
				return {"airDrop": 7, "glider": 10}
			6:
				return {"airDrop": 10, "glider": 18}
	return {"airDrop": 0, "glider": 0}


func air_drop_scatter(is_unit: bool, die1: int, die2: int = 0) -> int:
	if is_unit:
		return int(floor(die1 / 2.0))
	return die1 + die2


## Scatter Diagram, six compass points numbered clockwise from north.
func air_drop_direction(die: int) -> String:
	match die:
		1: return "N"
		2: return "NE"
		3: return "SE"
		4: return "S"
		5: return "SW"
		6: return "NW"
	return ""


func air_drop_loss(terrain_level: int, roll: int, in_ezoc: bool = false,
		prohibited: bool = false, atop_enemy: bool = false) -> Dictionary:
	if atop_enemy or prohibited:
		return {"destroyed": true, "step_losses": 99, "reason": "enemy_or_prohibited"}
	var losses := 0
	if terrain_level > 0 and roll <= terrain_level:
		losses += 1
	if in_ezoc:
		losses += 1
	return {"destroyed": false, "step_losses": losses, "reason": ""}


func road_march_max_hexes(air_dropped: bool) -> int:
	if air_dropped:
		return int(profile_data.get("airDrop", {}).get("roadMarchMaxHexes", 12))
	return 999


# ---------------------------------------------------------------- 1.12 road march
func road_march_qualifies(unit: Dictionary, hex_has_road: bool, distance_to_enemy: int,
		stacked: bool, in_entry_area: bool = false) -> Dictionary:
	var reasons: Array = []
	if not hex_has_road:
		reasons.append("no_road")
	if bool(unit.get("dg", false)):
		reasons.append("dg")
	if bool(unit.get("oos", false)):
		reasons.append("oos")
	var ma = unit.get("movement", 0)
	if bool(unit.get("movement_na", false)) \
			or (typeof(ma) == TYPE_STRING and str(ma).to_lower() == "na"):
		reasons.append("ma_na")
	if stacked and not in_entry_area:
		reasons.append("stacked")
	if distance_to_enemy <= int(profile_data.get("roadMarch", {}).get("minEnemyDistanceHexes", 3)):
		reasons.append("too_close_to_enemy")
	return {"ok": reasons.is_empty(), "reasons": reasons}


# ---------------------------------------------------------------- 1.13-1.16 engineers
func ferry_capacity_per_turn() -> int:
	return int(profile_data.get("engineers", {}).get("ferryCapacityPerTurn", 4))


func engineer_bridge_success(roll: int) -> bool:
	var success = profile_data.get("engineers", {}).get("bridgeSuccessRolls", [4, 5, 6])
	if not success is Array:
		return false
	for value in success:
		if int(value) == roll:
			return true
	return false


func engineer_must_be_emplaced() -> bool:
	return bool(profile_data.get("engineers", {}).get("mustBeginMovementPhaseAdjacent", true))


# ---------------------------------------------------------------- 1.8 supply / 4.0 victory
func supply_source_areas(side: String) -> Array:
	if side == "axis" or side == "german":
		var areas = profile_data.get("supply", {}).get("germanAreas", [])
		return areas.duplicate() if areas is Array else []
	return []


func xxx_corps_max_hexes_to_road() -> int:
	return int(profile_data.get("supply", {}).get("xxxCorpsMaxHexesToRoad", 5))


func airborne_can_use_ferry() -> bool:
	return bool(profile_data.get("supply", {}).get("airborneCanUseFerry", true))


func victory_condition() -> Dictionary:
	return profile_data.get("victory", {}).duplicate()


func reinforcement_shift_limit() -> int:
	return int(profile_data.get("reinforcement", {}).get("germanEntryShiftMaxAreas", 3))


## 3.3 "but not to Entry Area A, ever"：A 区永远不参与平移。
func reinforcement_shift_blocked() -> Array:
	if not bool(profile_data.get("reinforcement", {}).get("germanCannotShiftToAreaA", true)):
		return []
	return ["A"]
