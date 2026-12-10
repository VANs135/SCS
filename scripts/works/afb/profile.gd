class_name AfbProfile
extends WorkProfile

## Autumn for Barbarossa (SCS 1.8) — special-rule profile and data service.
##
## Turn order: German Reinforcement / Movement / Combat / Exploitation / Supply;
## Soviet Reinforcement / Movement / Combat / Exploitation / Supply.  There is no
## separate barrage, cleanup or road-march phase.  DG is removed at the end of
## each player's turn, matching the printed German/Soviet DG Removal boxes.

const WORK_ID := "autumn-for-barbarossa"
const RULES_SCRIPT = preload("res://scripts/works/afb/rules.gd")
const TABLES_SCRIPT = preload("res://scripts/works/afb/tables.gd")

var rules: AfbRules
var tables: AfbTables
var _state = null
var _turn := 1
var _dead_supply: Dictionary = {}
var _initialized := false


func _init() -> void:
	work_id = WORK_ID
	data_dir = "res://data/works/afb/"
	map_image = "res://assets/map/afb.png"
	rules = RULES_SCRIPT.new()
	rules.load_all()
	tables = TABLES_SCRIPT.new()
	tables.load_all()
	load_work(data_dir)
	default_scenario_id = str(work_data.get("defaultScenario", ""))


func rules_ready() -> bool:
	return rules != null and rules.clause_count() > 0


func side_ids() -> Array:
	return ["axis", "soviet"]


func side_name(side: String) -> String:
	if side == "axis":
		return "德军"
	if side == "soviet":
		return "苏军"
	return side


func side_color(side: String) -> Color:
	if side == "axis":
		return Color(0.40, 0.42, 0.38)
	if side == "soviet":
		return Color(0.62, 0.20, 0.18)
	return super.side_color(side)


func objective_side() -> String:
	return "soviet"


func default_weather() -> String:
	return "clear"


func setup_side_order() -> Array:
	# The German flexible `w/i` groups are the first thing the setup tool shows;
	# Soviet fixed counters are already placed from scenario.units.
	return ["axis", "soviet"]


func phase_order(side: String) -> Array:
	if side == "axis" or side == "soviet":
		return ["reinforcement", "movement", "combat", "exploitation", "supply"]
	return []


func phase_label(id: String) -> String:
	match id:
		"reinforcement": return "增援 / 空袭"
		"supply": return "补给"
	return super.phase_label(id)


func stacking_limit() -> int:
	return 3


func overstack_check_phases(_side: String = "") -> Array:
	# AFB 1.5: check only at the end of Movement and Exploitation.
	return ["movement", "exploitation"]


# ---------------------------------------------------------------- hex naming
func normalize_hex(raw: String, hexes: Dictionary) -> String:
	var s := raw.strip_edges().rstrip(":").strip_edges()
	if s == "" or s.to_lower() in ["null", "none", "<null>"]:
		return ""
	if hexes.has(s):
		return s
	var parts := s.split(".")
	if parts.size() == 3 and parts[1].is_valid_int() and parts[2].is_valid_int():
		var c3 := "A.%d.%d" % [int(parts[1]), int(parts[2])]
		if hexes.has(c3):
			return c3
		var c3p := "A.%d.%02d" % [int(parts[1]), int(parts[2])]
		if hexes.has(c3p):
			return c3p
	if parts.size() == 2 and parts[0].is_valid_int() and parts[1].is_valid_int():
		var c2 := "A.%d.%d" % [int(parts[0]), int(parts[1])]
		if hexes.has(c2):
			return c2
		var c2p := "A.%d.%02d" % [int(parts[0]), int(parts[1])]
		if hexes.has(c2p):
			return c2p
	return s


# ---------------------------------------------------------------- movement / TEC
func terrain_mp(_tec: Dictionary, terrain: String, _weather: String, _motorized: bool = false,
		unit_def: Dictionary = {}) -> float:
	var side := str(unit_def.get("side", "axis"))
	return tables.terrain_mp(terrain, side)


func road_mp(_tec: Dictionary, kind: String, _weather: String, _motorized: bool = false) -> float:
	# The core hands us the road kind capitalized ("Road"/"Track"/"Railroad")
	# from road_kind(); the printed TEC names are the same words, lowercased.
	var k := kind.to_lower()
	if k == "":
		return 1.0e9
	# 1.3b: a railroad is not a road, but a hexside printed "road+railroad"
	# still offers the cheaper road rate (the core already collapses it to Road).
	if k == "road" or k.contains("road+"):
		return 0.25
	if k == "track" or k == "railroad":
		return 0.5
	return 1.0e9


func edge_cost(kind: String, _weather: String, _unit_def: Dictionary = {}) -> float:
	if kind == "":
		return 0.0
	if kind.contains("lake"):
		return IMPASSABLE
	if kind.contains("bridge"):
		return 0.0
	if kind.contains("major_river"):
		return 2.0
	if kind.contains("minor_river"):
		return 1.0
	return 0.0


func can_attack_across_edge(kind: String, _weather: String) -> bool:
	return not kind.contains("lake")


func attack_across_edge_multiplier(kind: String, _weather: String) -> float:
	if kind.contains("bridge"):
		return 1.0
	if kind.contains("major_river") or kind.contains("minor_river"):
		return 0.5
	return 1.0


func combat_shift(terrain: String, _tec: Dictionary) -> int:
	return tables.combat_shift(terrain)


func barrage_mod(terrain: String, _tec: Dictionary) -> int:
	return tables.barrage_mod(terrain)


func hex_combat_shift(terrain_names: Array, tec: Dictionary) -> int:
	var shift := 0
	var any := false
	for name in terrain_names:
		var v := combat_shift(str(name), tec)
		if v < shift or not any:
			shift = v
		any = true
	return shift


func hex_barrage_mod(terrain_names: Array, tec: Dictionary) -> int:
	var mod := 0
	for name in terrain_names:
		mod = maxi(mod, barrage_mod(str(name), tec))
	return mod


func overrun_state(terrain: String, _tec: Dictionary) -> int:
	var value: int = tables.overrun_state(terrain)
	return 1 if value < 0 else value


func overrun_requires_exploit() -> bool:
	return true


func overrun_from_overstack_allowed() -> bool:
	return false


func overrun_max_target_terrain_mp() -> float:
	# AFB errata 5-20/1: the TEC Overrun column replaces the base 2 MP test.
	# Do not use the base 2 MP cap; still pay terrain + 2 MP.
	return 99.0


func overrun_ignores_target_terrain_cost() -> bool:
	return false


# ---------------------------------------------------------------- DG / OOS
func dg_attack_multiplier() -> float:
	return 0.5


func dg_defense_multiplier() -> float:
	return 0.5


func dg_movement_multiplier() -> float:
	return 0.5


func dg_has_zoc() -> bool:
	return false


func dg_can_exploit() -> bool:
	return false


func rules_overlay() -> Dictionary:
	return {
		"layer": "work",
		"id": "afb",
		"rulePrefix": "AFB",
		"constants": {
			"effects.oos.attack": {"value": 0.0, "rule": "AFB 1.8 Out of Supply: may not attack"},
			"effects.oos.defense": {"value": 0.5, "rule": "AFB 1.8 defend at half strength"},
			"effects.oos.movement": {"value": 0.5, "rule": "AFB 1.8 move at half MA"},
			"effects.oos.zoc": {"value": false, "rule": "AFB 1.8 no ZOC"},
			"effects.oos.exploit": {"value": false, "rule": "AFB 1.8 no Exploitation"},
		},
	}


# ---------------------------------------------------------------- supply
func supply_rules_ready(_side: String = "") -> bool:
	return true


func supply_sources(hexes: Dictionary, side: String) -> Array:
	var out: Array = []
	for hx in hexes:
		var rec: Dictionary = hexes.get(hx, {})
		if str(rec.get("supply", "")) != side:
			continue
		if side == "soviet" and _dead_supply.has(str(hx)):
			continue
		out.append(str(hx))
	return out


func on_scenario_start(state) -> void:
	_state = state
	_turn = int(state.turn)
	_initialized = true
	_dead_supply.clear()


func on_turn_begin(state) -> void:
	_state = state
	_turn = int(state.turn)


func on_unit_path_entered(state, _uid: String, path: Array) -> void:
	if state == null:
		return
	var side: String = state.unit_side(_uid) if state.has_method("unit_side") else ""
	if side != "axis":
		return
	for hx in path:
		var rec: Dictionary = state.hexes.get(str(hx), {})
		if str(rec.get("supply", "")) == "soviet":
			_dead_supply[str(hx)] = true


func on_player_turn_end(state, side: String) -> void:
	# AFB has no cleanup phase; DG Removal is the last box of each player turn.
	state.clear_dg(side)


# ---------------------------------------------------------------- air strike
func air_strike_phases(side: String) -> Array:
	if side == "axis":
		return ["movement", "exploitation"]
	if side == "soviet":
		return ["movement"]
	return []


func air_strike_rating(side: String) -> int:
	var ratings: Dictionary = tables.air.get("ratings", {})
	var row: Dictionary = ratings.get(side, {})
	return int(row.get("air_strike", 0))


func air_strike_dice(side: String) -> int:
	var row := _turn_row(_turn)
	if not row.is_empty():
		var air := str((row.get("air", {}) as Dictionary).get(side, "None"))
		if air == "Two Dice":
			return 2
		if air == "One Die":
			return 1
		return 0
	# Data fallback for a scenario without a turn row.
	if side == "axis":
		return 2 if _turn <= 6 else 1
	return 0 if _turn <= 4 else 1


func _turn_row(turn_no: int) -> Dictionary:
	var rows = scenario.get("turns", [])
	if rows is Array:
		for row in rows:
			if row is Dictionary and int(row.get("turn", 0)) == turn_no:
				return row
	return {}


## AFB 1.11: one or more Replacements are printed on each turn's Orders of
## Arrival; they must be used that turn if any dead or Reduced unit can take one.
func replacements_for_turn(side: String) -> int:
	var row := _turn_row(_turn)
	if row.is_empty():
		return 0
	return int((row.get("replacements", {}) as Dictionary).get(side, 0))


## AFB 2.1 (errata 5-20/3): German Reinforcements from turn 6 roll 1d6, and on
## turn 8 it happens automatically.  Returns {} when there is nothing to roll.
func hitler_trigger(side: String) -> Dictionary:
	var row := _turn_row(_turn)
	if row.is_empty():
		return {}
	var detail = (row.get("hitler", {}) as Dictionary).get(side, {})
	return detail if detail is Dictionary else {}


func air_strike_max(_side: String) -> int:
	return 12


func air_strike_rolls_per_turn() -> bool:
	return true


func air_strike_result(_side: String, rating: int, roll: int, mod: int) -> Dictionary:
	var modified := roll + mod
	return {"modified": modified, "dg": modified <= rating, "step": false}


func air_strike_kill_rule(_side: String) -> Dictionary:
	# 1.9a: each unit in the hex rolls separately; 5-6 loses one step.
	return {"success": [5, 6], "chooser": "target", "per_unit": true}


func air_step_loss_chooser() -> String:
	return "target"


func air_strike_barrage_mod(_target_hx: String, mod: int) -> int:
	return mod


# ---------------------------------------------------------------- victory
func compute_vp(state) -> Dictionary:
	var locations: Array = []
	var vic = state.scenario.get("victory", {}) if state != null else {}
	if vic is Dictionary and vic.get("locations", []) is Array:
		locations = vic.get("locations", [])
	if locations.is_empty():
		locations = tables.victory_locations()
	var vp := 0
	var details: Array = []
	for loc in locations:
		if not loc is Dictionary:
			continue
		var hx := str(loc.get("hex", ""))
		if hx == "" or not state.hexes.has(hx):
			continue
		var owner := str(state.control.get(hx, "soviet"))
		if owner == "soviet":
			var points := int(loc.get("vp", 0))
			vp += points
			if points > 0:
				details.append("%s %d" % [str(loc.get("name", hx)), points])
	return {"vp": vp, "details": details}
