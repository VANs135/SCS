class_name HexGrid
extends RefCounted

## Flat-top, odd-q offset hex geometry for the Rostov map.
## Column numbers grow to the right, row numbers grow upward (row 35 is the top).
## Odd columns are shifted up by half a row relative to even columns.

const DIRECTIONS := ["N", "NE", "SE", "S", "SW", "NW"]
const OPPOSITE := {"N": "S", "S": "N", "NE": "SW", "SW": "NE", "NW": "SE", "SE": "NW"}

## A map database may key hexes by a sheet-qualified id (`A.47.14`,
## `E_Top.1.35`) and carry its own neighbour table. When `configure()` has
## loaded such a map, neighbour/direction answers come from that table instead
## of the single-sheet formula; Rostov keeps using the formula.
static var _map_hexes: Dictionary = {}
static var _map_nb: Dictionary = {}
static var _map_r := 59.7
static var _map_mode := false


static func configure(map_data: Dictionary) -> void:
	_map_hexes = map_data.get("hexes", {}) if map_data is Dictionary else {}
	_map_nb.clear()
	_map_mode = false
	if _map_hexes.is_empty():
		return
	var meta: Dictionary = map_data.get("meta", {})
	_map_r = float(meta.get("size_R", 59.7))
	for k in _map_hexes:
		var rec = _map_hexes[k]
		if rec is Dictionary and rec.get("nb") is Array and rec["nb"].size() == 6:
			_map_nb[str(k)] = rec["nb"]
	_map_mode = not _map_nb.is_empty()


static func key(col: int, row: int) -> String:
	return "%d.%02d" % [col, row]


static func parse_key(k: String) -> Vector2i:
	var parts := k.split(".")
	if parts.size() != 2:
		return Vector2i(-1, -1)
	return Vector2i(int(parts[0]), int(parts[1]))


## 地图自带邻接表时直接返回该格的 6 邻数组（不复制、不重新算坐标）。
static func raw_neighbors(k: String) -> Array:
	return _map_nb.get(k, [])


static func neighbor_key(k: String, direction: String) -> String:
	if _map_nb.has(k):
		var i := DIRECTIONS.find(direction)
		if i < 0:
			return ""
		return str(_map_nb[k][i])
	var p := parse_key(k)
	if p.x < 0:
		return ""
	var odd := p.x % 2 == 1
	var c := p.x
	var r := p.y
	match direction:
		"N":
			r += 1
		"S":
			r -= 1
		"NE":
			c += 1
			if not odd:
				r += 1
		"NW":
			c -= 1
			if not odd:
				r += 1
		"SE":
			c += 1
			if odd:
				r -= 1
		"SW":
			c -= 1
			if odd:
				r -= 1
		_:
			return ""
	return key(c, r)


static func neighbors(k: String) -> PackedStringArray:
	var out := PackedStringArray()
	if _map_nb.has(k):
		for n in _map_nb[k]:
			out.append(str(n))
		return out
	for d in DIRECTIONS:
		out.append(neighbor_key(k, d))
	return out


static func direction_between(from_key: String, to_key: String) -> String:
	if _map_nb.has(from_key):
		var row: Array = _map_nb[from_key]
		for i in 6:
			if str(row[i]) == to_key:
				return DIRECTIONS[i]
		return ""
	for d in DIRECTIONS:
		if neighbor_key(from_key, d) == to_key:
			return d
	return ""


static func distance(a: String, b: String) -> int:
	if _map_mode and _map_hexes.has(a) and _map_hexes.has(b):
		return _pixel_distance(a, b)
	var pa := parse_key(a)
	var pb := parse_key(b)
	if pa.x < 0 or pb.x < 0:
		return 9999
	# Flat-top odd-q, with printed rows increasing northward (row+1 = up).
	var aq := pa.x
	var ar := -pa.y - int(pa.x / 2)
	var bq := pb.x
	var br := -pb.y - int(pb.x / 2)
	var dq := aq - bq
	var dr := ar - br
	return int((abs(dq) + abs(dr) + abs(dq + dr)) / 2)


## Cube distance from the map's real pixel centres. The six sheets are
## stitched with a few pixels of scan drift, but every one of the 65k
## directed neighbour pairs rounds back to distance 1, so this works across
## sheet seams without deriving global columns.
static func _pixel_distance(a: String, b: String) -> int:
	var ca := _pixel_cube(a)
	var cb := _pixel_cube(b)
	var d := ca - cb
	var rq := roundf(d.x)
	var rr := roundf(d.y)
	var rs := roundf(d.z)
	var eq := absf(rq - d.x)
	var er := absf(rr - d.y)
	var es := absf(rs - d.z)
	if eq > er and eq > es:
		rq = -rr - rs
	elif er > es:
		rr = -rq - rs
	else:
		rs = -rq - rr
	return int(maxf(absf(rq), maxf(absf(rr), absf(rs))))


static func _pixel_cube(k: String) -> Vector3:
	var h: Dictionary = _map_hexes[k]
	var x := float(h.get("cx", 0.0))
	var y := float(h.get("cy", 0.0))
	var q := (2.0 / 3.0 * x) / _map_r
	var r := (-1.0 / 3.0 * x + sqrt(3.0) / 3.0 * y) / _map_r
	return Vector3(q, r, -q - r)


static func distance_vec(a: Vector2i, b: Vector2i) -> int:
	return distance(key(a.x, a.y), key(b.x, b.y))


static func hex_corners(center: Vector2, radius: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i in 6:
		var angle := deg_to_rad(60.0 * i)
		pts.append(center + Vector2(cos(angle), sin(angle)) * radius)
	return pts


static func hex_polyline(center: Vector2, radius: float) -> PackedVector2Array:
	var pts := hex_corners(center, radius)
	pts.append(pts[0])
	return pts


static func ring(k: String, radius: int) -> PackedStringArray:
	var out := PackedStringArray()
	if radius <= 0:
		return out
	# Panel ids are not `col.row`; expand through the map's own neighbour table
	# so a ring can cross the E_Top/E_Bot seam without inventing column numbers.
	if _map_mode and _map_hexes.has(k):
		var seen := {k: true}
		var frontier: Array[String] = [k]
		for _step in radius:
			var next: Array[String] = []
			for cur in frontier:
				for n in neighbors(cur):
					var nk := str(n)
					if nk == "" or seen.has(nk) or not _map_hexes.has(nk):
						continue
					seen[nk] = true
					next.append(nk)
			frontier = next
		for nk in frontier:
			out.append(nk)
		return out
	var start := parse_key(k)
	# This map's printed row is already axial r, so the cube conversion is direct.
	var q0 := start.x
	var r0 := -start.y - int(start.x / 2)
	var cube := Vector3i(q0, -q0 - r0, r0)
	var dirs: Array[Vector3i] = [Vector3i(1, -1, 0), Vector3i(1, 0, -1), Vector3i(0, 1, -1),
		Vector3i(-1, 1, 0), Vector3i(-1, 0, 1), Vector3i(0, -1, 1)]
	var cur: Vector3i = cube + dirs[4] * radius
	for i in 6:
		for j in radius:
			var col: int = cur.x
			var row: int = -cur.z - int(cur.x / 2)
			out.append(key(col, row))
			cur += dirs[i]
	return out
