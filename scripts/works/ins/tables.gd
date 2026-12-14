class_name InsTables
extends RefCounted

## It Never Snows TEC reader.
##
## The imported tec.json keeps both the printed text and the parsed values so
## every answer can be traced back to APP9. This class only reads; it never
## invents a value for a terrain the work has not printed.

const IMPASSABLE := 1.0e9

const ALIASES := {
	"village": "Village or Fort",
	"fort": "Village or Fort",
	"primary road": "Primary or Secondary Road",
	"secondary road": "Primary or Secondary Road",
	"road": "Primary or Secondary Road",
	"sea hexside": "Sea Line",
	"sea_line": "Sea Line",
	"full hex bridge": "Full Hex Bridge",
	"bridge": "Full Hex Bridge",
}


static func record(tec: Dictionary, terrain: String) -> Dictionary:
	var terrains: Dictionary = tec.get("terrains", {})
	if terrains.has(terrain):
		return terrains[terrain]
	var key := terrain.strip_edges().to_lower()
	for name in terrains:
		if str(name).strip_edges().to_lower() == key:
			return terrains[name]
	var alias := str(ALIASES.get(key, ""))
	if alias != "" and terrains.has(alias):
		return terrains[alias]
	return {}


static func _number(value, fallback: float) -> float:
	if typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT:
		return float(value)
	return fallback


## Cost to enter the terrain. "ot" has no standalone cost and returns 0 so the
## caller can use the other terrain in the hex. Polder and River/Sea Line need
## the moving unit's printed MA and DUKW capability (APP9 notes d/e).
static func terrain_mp(tec: Dictionary, terrain: String, _weather: String = "",
		_motorized: bool = false, unit_def: Dictionary = {}) -> float:
	var rec := record(tec, terrain)
	if rec.is_empty():
		return 1.0
	var mp: Dictionary = rec.get("mp", {})
	var kind := str(mp.get("kind", "flat"))
	var dukw := _has_dukw(unit_def)
	if kind == "prohibited":
		if dukw and mp.has("dukw_value"):
			return _number(mp.get("dukw_value"), IMPASSABLE)
		return IMPASSABLE
	if kind == "other_terrain":
		# "ot" means use the other terrain in the hex; 1.0 is the neutral
		# fallback so a village-only data row cannot become free movement.
		return 1.0
	if kind == "add":
		# A hexside river is added by edge_cost; a printed "+2" terrain row
		# keeps 2 here so a direct terrain lookup still has a usable number.
		if dukw and mp.has("dukw_value"):
			return _number(mp.get("dukw_value"), _number(mp.get("value"), 0.0))
		return _number(mp.get("value"), 0.0)
	if kind == "special":
		# APP9 note d: Polder costs low-MA units 2 MP; printed MA 8+ pays 5 MP
		# unless the unit has DUKW capability. 减损翻面后按背面印值算。
		var ma := int(unit_def.get("_movement_face", unit_def.get("movement", 0)))
		if dukw or ma < 8:
			return _number(mp.get("value"), 2.0)
		return _number(mp.get("high_ma_value"), 5.0)
	return _number(mp.get("value"), 1.0)


static func _has_dukw(unit_def: Dictionary) -> bool:
	if unit_def.has("_dukw_face"):
		return bool(unit_def["_dukw_face"])
	if bool(unit_def.get("dukw_capable", false)):
		return true
	var caps = unit_def.get("capabilities", [])
	return caps is Array and caps.has("dukw_capable")


static func road_mp(tec: Dictionary, kind: String, weather: String = "",
		motorized: bool = false) -> float:
	var key := kind.strip_edges()
	if key == "":
		return terrain_mp(tec, "Clear", weather, motorized)
	if key.to_lower() == "railroad":
		return 1.0
	var rec := record(tec, key)
	if rec.is_empty():
		rec = record(tec, "Primary or Secondary Road")
	return terrain_mp(tec, str(rec.get("terrain", "Primary or Secondary Road")), weather, motorized)


static func combat_shift(terrain: String, tec: Dictionary) -> int:
	var rec := record(tec, terrain)
	if rec.is_empty():
		return 0
	return int(rec.get("combat", {}).get("shift", 0))


## INS APP9 note f: Polder allows overrun but the attacker is halved.
static func attacker_half(terrain: String, tec: Dictionary) -> bool:
	var rec := record(tec, terrain)
	if rec.is_empty():
		return false
	return bool(rec.get("combat", {}).get("attacker_half", false))


static func barrage_mod(terrain: String, tec: Dictionary) -> int:
	var rec := record(tec, terrain)
	if rec.is_empty():
		return 0
	return int(rec.get("barrage", {}).get("mod", 0))


## 1 = allowed, 0 = prohibited, -1 = "ot" (use the underlying terrain).
static func overrun_state(terrain: String, tec: Dictionary) -> int:
	var rec := record(tec, terrain)
	if rec.is_empty():
		return 1
	return int(rec.get("overrun", {}).get("state", 1))


static func air_drop_level(terrain: String, tec: Dictionary) -> int:
	var rec := record(tec, terrain)
	if rec.is_empty():
		return 0
	return int(rec.get("air_drop", {}).get("level", 0))
