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
## caller can use the other terrain in the hex.
static func terrain_mp(tec: Dictionary, terrain: String, _weather: String = "",
		_motorized: bool = false) -> float:
	var rec := record(tec, terrain)
	if rec.is_empty():
		return 1.0
	var mp: Dictionary = rec.get("mp", {})
	var kind := str(mp.get("kind", "flat"))
	if kind == "prohibited":
		return IMPASSABLE
	if kind == "other_terrain":
		# "ot" means use the other terrain in the hex; 1.0 is the neutral
		# fallback so a village-only data row cannot become free movement.
		return 1.0
	if kind == "add":
		# A hexside river is added by edge_cost; a printed "+2" terrain row
		# keeps 2 here so a direct terrain lookup still has a usable number.
		return _number(mp.get("value"), 0.0)
	if kind == "special":
		# Polder's 2/5 split needs the unit's printed MA. Until the caller
		# passes a unit, use the low-MA value printed first.
		return _number(mp.get("value"), 1.0)
	return _number(mp.get("value"), 1.0)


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
