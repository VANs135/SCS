extends RefCounted
## TEC / CRT lookups for Fallschirmjäger. Data comes from the work package.

const IMPASSABLE := INF

var _rows: Dictionary = {}
var _crt: Dictionary = {}
var _crt_rows: Array = []


func configure(tec: Dictionary, crt: Dictionary) -> void:
	_rows.clear()
	for r in tec.get("rows", []):
		if r is Dictionary:
			_rows[str(r.get("terrain", "")).to_lower()] = r
	_crt = crt
	_crt_rows = crt.get("rows", [])


func row(terrain: String) -> Dictionary:
	return _rows.get(terrain.to_lower(), {})


func terrain_mp(terrain: String, motorized: bool) -> float:
	if terrain == "Water":
		return IMPASSABLE
	var r := row(terrain)
	if r.is_empty():
		return 1.0
	var mp := str(r.get("mp", "1")).strip_edges().to_lower()
	if mp == "p":
		return IMPASSABLE
	if mp == "ot" or mp == "as printed":
		return 1.0
	if mp.begins_with("+"):
		return 1.0 + float(mp.substr(1))
	if mp.contains("/"):
		# "1/3" is the printed road/highway rate, handled by road_mp.
		return float(mp.split("/")[0])
	if motorized and str(r.get("mp_note", "")).to_lower().contains("p for armor"):
		return IMPASSABLE
	return float(mp) if mp.is_valid_float() else 1.0


func road_mp(kind: String) -> float:
	var k := kind.to_lower()
	if k.contains("highway"):
		return 1.0 / 3.0
	if k.contains("road"):
		return 0.5
	if k.contains("railroad") or k.contains("rail"):
		return 1.0
	return IMPASSABLE


func defense_multiplier(terrain: String) -> float:
	var raw := str(row(terrain).get("combat", "ne")).to_lower()
	if raw.contains("dx4"):
		return 4.0
	if raw.contains("dx3"):
		return 3.0
	if raw.contains("dx2"):
		return 2.0
	return 1.0


func barrage_mod(terrain: String) -> int:
	var raw := str(row(terrain).get("barrage", "")).strip_edges()
	if raw.begins_with("+"):
		return int(raw.substr(1))
	if raw.begins_with("-"):
		return -int(raw.substr(1))
	return 0


func hex_barrage_mod(names: Array, _tec: Dictionary) -> int:
	var best := 0
	for n in names:
		var v := barrage_mod(str(n))
		if v > best:
			best = v
	return best


## 0 = overrun prohibited; 1 = normal; 2 = bridge/ferry/road (use other terrain).
func overrun_state(terrain: String) -> int:
	var raw := str(row(terrain).get("combat_note", "")).to_lower()
	if raw.contains("no overrun"):
		return 0
	return 1


func crt_result(die: int, ratio_col: String) -> String:
	for r in _crt_rows:
		if int(r.get("die", -1)) == die:
			return str(r.get(ratio_col, ""))
	return ""
