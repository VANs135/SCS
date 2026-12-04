class_name RostovProfile
extends RefCounted

## Rostov '41 work profile (SCS 1.8).
## Put work-only rules here: weather script, stacking, air strike rating, supply edges.

const WORK_ID := "rostov-41"
const STACK_LIMIT := 3
const AIR_STRIKE_RATING := 4


static func stacking_limit() -> int:
	return STACK_LIMIT


static func weather_for_turn(_turn: int, scenario_weather: String) -> String:
	# Scenario 2.4 is "Automatically Freeze". Other scenarios can add their weather table here.
	return scenario_weather


static func air_strike_rating() -> int:
	return AIR_STRIKE_RATING


static func is_axis_supply_edge(col: int, row: int) -> bool:
	# v0 approximation of Entry Areas A-C: western and north-western map edge.
	return (col <= 2 and row >= 20) or (row >= 34 and col <= 8)


static func is_soviet_supply_edge(col: int, row: int) -> bool:
	# v0 approximation of Entry Areas D-H: eastern and southern map edge.
	return (col >= 61 and row <= 20) or (row <= 2 and col >= 40)
