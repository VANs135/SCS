extends RefCounted
## TEC / CRT lookups for Fallschirmjäger. Data comes from the work package.

const IMPASSABLE := WorkProfile.IMPASSABLE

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


func terrain_mp(terrain: String, armor: bool) -> float:
	if terrain == "Water":
		return IMPASSABLE
	var r := row(terrain)
	var mp := str(r.get("mp", "1")).strip_edges().to_lower()
	if mp == "p" or (armor and str(r.get("mp_note", "")).to_lower().contains("p for armor")):
		return IMPASSABLE
	if mp.contains("/"):
		var parts := mp.split("/")
		return float(parts[0]) / float(parts[1])
	if mp.begins_with("+"):
		# Additional edge MP, separate from the destination hex.
		return float(mp.substr(1))
	return float(mp) if mp.is_valid_float() else 1.0


func road_mp(kind: String) -> float:
	match kind.to_lower():
		"highway", "road_highway":
			return terrain_mp("Highway", false)
		"road":
			return terrain_mp("Road", false)
		"railroad", "rail":
			return terrain_mp("Railroad", false)
	return IMPASSABLE


func edge_terrain(kind: String) -> String:
	if "prohibited" in kind:
		return "Prohib. Hexside"
	if "bridge" in kind:
		return ""
	if "major_river" in kind or "sea" in kind:
		return "Major River/Sea"
	if "river" in kind:
		return "River"
	if "canal" in kind:
		return "Canal"
	return ""


func attack_multiplier(terrain: String, overrun_only := false) -> float:
	var r := row(terrain)
	var raw := str(r.get("combat", "")).to_lower()
	var restricted := "in overrun" in str(r.get("combat_note", "")).to_lower()
	if restricted != overrun_only:
		return 1.0
	if "x1/4" in raw:
		return 0.25
	if "ax1/2" in raw:
		return 0.5
	return 1.0


func defense_multiplier(terrain: String) -> float:
	var raw := str(row(terrain).get("combat", "ne")).to_lower()
	if raw == "x1/4":
		return 0.25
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


## The three prohibited edges carry No Overruns in the TEC.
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
