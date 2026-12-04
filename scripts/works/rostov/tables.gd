class_name RostovTables
extends RefCounted

## Work-owned tables for Rostov '41.
## The SCS 1.8 core knows only this interface. Terrain names, MP values,
## combat shifts and barrage modifiers live in data/works/rostov/tec.json.
##
## TEC footnotes implemented here:
##   (a) motorized units may enter only during Deep Freeze
##   (b) major-river bridge: attack x1/2 instead of prohibited
##   (c) double MP cost for motorized units (Mud column)
##   [x] value in brackets applies during Deep Freeze
##   ot  use the other terrain in the hex


static func terrain_mp(tec: Dictionary, terrain: String, weather: String, motorized: bool = false) -> float:
	var rec: Dictionary = tec.get("terrains", {}).get(terrain, {})
	if rec.is_empty():
		return 1.0
	var entry: Dictionary = rec.get("mp_mud" if weather == "mud" else "mp", {})
	if entry.is_empty():
		entry = rec.get("mp", {})
	return _entry_mp(entry, weather, motorized)


static func combat_shift(terrain: String, tec: Dictionary) -> int:
	var rec: Dictionary = tec.get("terrains", {}).get(terrain, {})
	var text := str(rec.get("combat", "")).to_lower()
	if text == "" or text == "-" or text == "ot":
		return 0
	var amount := _first_int(text)
	if text.contains("left"):
		return -amount
	if text.contains("right"):
		return amount
	return 0


static func barrage_mod(terrain: String, tec: Dictionary) -> int:
	var rec: Dictionary = tec.get("terrains", {}).get(terrain, {})
	var text := str(rec.get("barrage", "")).strip_edges()
	if text == "" or text == "-" or text == "ot":
		return 0
	if text.begins_with("+"):
		return _first_int(text)
	if text.begins_with("-"):
		return -_first_int(text)
	return _first_int(text)


## 1 = overrun allowed, 0 = prohibited, -1 = "ot" (use the underlying terrain).
static func overrun_state(terrain: String, tec: Dictionary) -> int:
	var rec: Dictionary = tec.get("terrains", {}).get(terrain, {})
	var v = rec.get("overrun", false)
	if v is bool:
		return 1 if v else 0
	var text := str(v).to_lower()
	if text == "ot":
		return -1
	return 1 if text == "true" or text == "yes" else 0


static func is_other_terrain(terrain: String, tec: Dictionary) -> bool:
	var rec: Dictionary = tec.get("terrains", {}).get(terrain, {})
	return str(rec.get("mp", {}).get("kind", "")) == "other_terrain"


static func road_mp(tec: Dictionary, kind: String, weather: String, motorized: bool = false) -> float:
	return terrain_mp(tec, kind, weather, motorized)


static func _entry_mp(entry: Dictionary, weather: String, motorized: bool) -> float:
	var raw := str(entry.get("raw", "")).strip_edges()
	var kind := str(entry.get("kind", ""))
	if raw == "ot" or kind == "other_terrain":
		return 1.0
	var bracketed := _bracket_value(raw)
	var prohibited := kind == "prohibited" or raw.begins_with("P")
	if prohibited:
		if weather == "freeze" and bracketed >= 0.0:
			return bracketed
		return 1.0e9
	if weather == "freeze" and bracketed >= 0.0:
		return bracketed
	if kind == "add":
		return float(entry.get("value", _raw_number(raw)))
	# (a) Motorized units can enter Swamp only during Deep Freeze.
	if _has_note(raw, "a") and motorized and weather != "freeze":
		return 1.0e9
	var value := float(entry.get("value", 0.0))
	if value <= 0.0:
		value = _raw_number(raw)
	# (c) Double cost for motorized units. This footnote is printed on the Mud column.
	if _has_note(raw, "c") and motorized and weather == "mud":
		value *= 2.0
	return maxf(value, 0.0)


static func _bracket_value(raw: String) -> float:
	var a := raw.find("[")
	var b := raw.find("]")
	if a < 0 or b <= a:
		return -1.0
	return _raw_number(raw.substr(a + 1, b - a - 1))


static func _has_note(raw: String, note: String) -> bool:
	return raw.contains("(" + note + ")") or raw.contains(note + ")")


static func _raw_number(raw: String) -> float:
	var s := raw.strip_edges()
	var i := 0
	while i < s.length():
		var c := s[i]
		if (c >= "0" and c <= "9") or c == "." or c == "-" or c == "+":
			i += 1
		else:
			break
	var head := s.substr(0, i)
	if head == "":
		# A few footnoted values are written as "2c)" with no separator.
		for j in s.length():
			var ch := s[j]
			if ch >= "0" and ch <= "9":
				head = ch
				i = j + 1
				while i < s.length() and (s[i] >= "0" and s[i] <= "9" or s[i] == "."):
					head += s[i]
					i += 1
				break
	if head == "":
		return 0.0
	if i < s.length() and s[i] == "/":
		var j2 := i + 1
		var den := ""
		while j2 < s.length() and (s[j2] >= "0" and s[j2] <= "9" or s[j2] == "."):
			den += s[j2]
			j2 += 1
		if den != "" and float(den) != 0.0:
			return float(head) / float(den)
	return head.to_float()


static func _first_int(text: String) -> int:
	var s := text.strip_edges()
	for i in s.length():
		if s[i] >= "0" and s[i] <= "9":
			var out := ""
			var j := i
			while j < s.length() and s[j] >= "0" and s[j] <= "9":
				out += s[j]
				j += 1
			return int(out)
	return 0
