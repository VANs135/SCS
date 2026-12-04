class_name HexGrid
extends RefCounted

## Flat-top, odd-q offset hex geometry for the Rostov map.
## Column numbers grow to the right, row numbers grow upward (row 35 is the top).
## Odd columns are shifted up by half a row relative to even columns.

const DIRECTIONS := ["N", "NE", "SE", "S", "SW", "NW"]
const OPPOSITE := {"N": "S", "S": "N", "NE": "SW", "SW": "NE", "NW": "SE", "SE": "NW"}


static func key(col: int, row: int) -> String:
	return "%d.%02d" % [col, row]


static func parse_key(k: String) -> Vector2i:
	var parts := k.split(".")
	if parts.size() != 2:
		return Vector2i(-1, -1)
	return Vector2i(int(parts[0]), int(parts[1]))


static func neighbor_key(k: String, direction: String) -> String:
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
	for d in DIRECTIONS:
		out.append(neighbor_key(k, d))
	return out


static func direction_between(from_key: String, to_key: String) -> String:
	for d in DIRECTIONS:
		if neighbor_key(from_key, d) == to_key:
			return d
	return ""


static func distance(a: String, b: String) -> int:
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
