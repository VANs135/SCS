class_name RostovProfile
extends WorkProfile

## Rostov '41 work profile (SCS 1.8).
## Only values and hooks that really differ by work live here.

const WORK_ID := "rostov-41"
const STACK_LIMIT := 3
const AIR_STRIKE_RATING := 4
const HexGridScript = preload("res://scripts/core/hexgrid.gd")


func _init() -> void:
	work_id = WORK_ID
	data_dir = "res://data/works/rostov/"
	default_scenario_id = "2.4"


func stacking_limit() -> int:
	return STACK_LIMIT


func exploitation_allowed(weather_name: String) -> bool:
	# ROS 1.8: no exploitation in Mud.
	return weather_name != "mud"


func terrain_mp(tec: Dictionary, terrain: String, weather_name: String, motorized: bool = false) -> float:
	return RostovTables.terrain_mp(tec, terrain, weather_name, motorized)


func road_mp(tec: Dictionary, kind: String, weather_name: String, motorized: bool = false) -> float:
	return RostovTables.road_mp(tec, kind, weather_name, motorized)


func combat_shift(terrain: String, tec: Dictionary) -> int:
	return RostovTables.combat_shift(terrain, tec)


func barrage_mod(terrain: String, tec: Dictionary) -> int:
	return RostovTables.barrage_mod(terrain, tec)


func overrun_state(terrain: String, tec: Dictionary) -> int:
	return RostovTables.overrun_state(terrain, tec)


func air_strike_rating(_side: String) -> int:
	return AIR_STRIKE_RATING


func barrage_max_per_target() -> int:
	return 3


func oos_attack_multiplier() -> float:
	return 0.5


func artillery_cap(side: String, weather_name: String, roll: int) -> int:
	if weather_name == "freeze" and side == "axis":
		return int(ceil(roll / 2.0))
	if weather_name == "mud":
		return int(ceil(roll / 2.0))
	return 999


func supply_sources(hexes: Dictionary, side: String) -> Array:
	var out: Array = []
	# v0 approximation of printed Entry Areas A-C (west/northwest) and D-H
	# (east/south). Replace when the map database carries exact entry areas.
	for hx in hexes:
		var p := HexGridScript.parse_key(hx)
		if side == "axis" and is_axis_supply_edge(p.x, p.y):
			out.append(hx)
		elif side == "soviet" and is_soviet_supply_edge(p.x, p.y):
			out.append(hx)
	return out


func is_axis_supply_edge(col: int, row: int) -> bool:
	return (col <= 2 and row >= 20) or (row >= 34 and col <= 8)


func is_soviet_supply_edge(col: int, row: int) -> bool:
	return (col >= 61 and row <= 20) or (row <= 2 and col >= 40)


func overrun_max_target_terrain_mp() -> float:
	return 2.0


func overrun_allowed_in_weather(weather_name: String) -> bool:
	return weather_name != "mud"  # ROS 1.8: no overrun in Mud


func is_reconstructable(unit_def: Dictionary) -> bool:
	# ROS-1.7: non-motorized Infantry with an infantry cross and MA <= 5.
	return str(unit_def.get("class", "")) == "infantry" \
		and not bool(unit_def.get("motorized", false)) \
		and int(unit_def.get("movement", 0)) <= 5 \
		and not bool(unit_def.get("artillery", false)) \
		and str(unit_def.get("class", "")) != "artillery"
