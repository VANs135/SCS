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

## 条款原文只留在 data/works/ins/rules.json；这里只拿它核对“规则数据加载完整”，
## 不再提供 clause/rule_text/errata 查询入口（规则看文档，程序内不查询）。
var clauses: Dictionary = {}
var profile_data: Dictionary = {}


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
	var order = profile_data.get("phaseOrder", {}).get(side, [])
	return order.duplicate() if order is Array else []


# ---------------------------------------------------------------- 1.5 stacking
func stacking_limit() -> int:
	return int(profile_data.get("stacking", {}).get("default", 4))


func stacking_limit_for(hex_features: Dictionary = {}, side: String = "") -> int:
	if bool(hex_features.get("full_hex_bridge", false)):
		return int(profile_data.get("stacking", {}).get("fullHexBridge", 1))
	if side == "allied" and (hex_features.get("entry_areas", []) as Array).has("A"):
		if bool(profile_data.get("stacking", {}).get("entryAreaAExempt", true)):
			return 999
	return stacking_limit()


func overstack_at_end_of_phase() -> String:
	return str(profile_data.get("stacking", {}).get("overstackAtEndOfMovement", "destroy"))


func overstack_after_retreat() -> String:
	return str(profile_data.get("stacking", {}).get("overstackAfterRetreat", "dg"))


# ---------------------------------------------------------------- 1.6 / 1.17 overrun
func overrun_requires_exploit() -> bool:
	return bool(profile_data.get("overrun", {}).get("requiresExploitCapable", true))


func overrun_ignores_target_terrain_cost() -> bool:
	return bool(profile_data.get("overrun", {}).get("ignoreTargetTerrainCost", true))


func overrun_from_overstack_allowed() -> bool:
	return bool(profile_data.get("stacking", {}).get("overrunFromOverstack", false))


# ---------------------------------------------------------------- 1.7 DG
func dg_effect(key: String):
	return profile_data.get("dg", {}).get(key, null)


# 1.8a 的断补口径只住在 InsProfile.rules_overlay() 的 effects.oos.*，
# 不再从 profile.json 另抄一份。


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
## INS-1.2：一回合半天。剧本起算与日期反推（5.3「Sept 18」= 第 2 回合、5.4
## 「Sept 20」= 第 6、5.8「22 September」= 第 10）都是**偶数回合为上午**；
## APP5 的 "AM Turns 4 and later" 也正好落在 4/6/8…，所以奇数回合是下午。
func is_am_turn(turn: int) -> bool:
	return turn % 2 == 0


## INS-1.1：空降阶段只出现在「第 1 回合与 AM 回合」。
func air_drop_phase_allowed(turn: int) -> bool:
	return turn == 1 or is_am_turn(turn)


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


# ---------------------------------------------------------------- 1.13-1.16 engineers
func ferry_capacity_per_turn() -> int:
	return int(profile_data.get("engineers", {}).get("ferryCapacityPerTurn", 4))


## 1.15c：桥接单位成桥的点数区间（bridge.gd 只按首尾判区间）。
func bridge_build_rolls() -> Array:
	var rolls = profile_data.get("engineers", {}).get("bridgeSuccessRolls", [])
	return rolls.duplicate() if rolls is Array else []


# ---------------------------------------------------------------- 1.8 supply / 4.0 victory
func xxx_corps_max_hexes_to_road() -> int:
	return int(profile_data.get("supply", {}).get("xxxCorpsMaxHexesToRoad", 5))


func reinforcement_shift_limit() -> int:
	return int(profile_data.get("reinforcement", {}).get("germanEntryShiftMaxAreas", 3))


## 3.3 "but not to Entry Area A, ever"：A 区永远不参与平移。
func reinforcement_shift_blocked() -> Array:
	if not bool(profile_data.get("reinforcement", {}).get("germanCannotShiftToAreaA", true)):
		return []
	return ["A"]
