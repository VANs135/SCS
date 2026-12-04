class_name RostovTables
extends RefCounted

## Work-owned tables for Rostov '41.
## SCS 1.8 core knows only the interface; the actual terrain names, MP values,
## combat shifts and barrage modifiers live here (and in data/works/rostov/tec.json).


static func terrain_mp(tec: Dictionary, terrain: String, weather: String) -> float:
	var rec: Dictionary = tec.get("terrains", {}).get(terrain, {})
	if rec.is_empty():
		return 1.0
	var mp: Dictionary = rec.get("mp", {})
	var kind := str(mp.get("kind", ""))
	if kind == "prohibited":
		return 1.0e9
	if kind == "other_terrain":
		return 1.0
	var value := float(mp.get("value", 1.0))
	if weather == "freeze" and terrain == "Swamp":
		return 2.0
	if weather == "mud" and rec.has("mp_mud"):
		var mm: Dictionary = rec["mp_mud"]
		var mk := str(mm.get("kind", ""))
		if mk != "prohibited" and mk != "other_terrain":
			value = float(mm.get("value", value))
	return maxf(value, 0.0)


static func combat_shift(terrain: String) -> int:
	return -1 if terrain in ["Hills", "City", "Swamp"] else 0


static func barrage_mod(terrain: String) -> int:
	return 1 if terrain == "City" else 0
