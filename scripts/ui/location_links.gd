extends RefCounted

## 把参谋/AI 文本里的格号、地图地名和单位番号变成可点击链接。
## 只识别当前对局里真实存在且不歧义的格、地名与在场单位；别名词表复用 Objective.ALIASES。
const Objective = preload("res://scripts/ai/staff_objective.gd")
const Campaign = preload("res://scripts/ai/staff_campaign.gd")
const MIN_UNIT_NAME := 3

const EXTRA_ALIASES := {
	"多德雷赫特": "Dordrecht", "穆尔代克": "Moerdijk", "穆尔代伊克": "Moerdijk", "海牙": "Den Haag"
}
const INS_BRIDGE_ALIASES := {
	"安恒公路桥": "arnhem", "安恒桥": "arnhem", "阿纳姆桥": "arnhem", "阿纳姆公路桥": "arnhem",
	"奈梅亨公路桥": "nijmegen", "奈梅亨大桥": "nijmegen", "奈梅亨桥": "nijmegen",
	"马斯河格拉夫桥": "grave", "格拉夫桥": "grave", "格拉沃桥": "grave", "马斯河桥": "grave",
	"松镇桥": "son", "松桥": "son", "Son桥": "son",
	"费赫尔桥": "veghel", "韦赫尔桥": "veghel", "Veghel桥": "veghel"
}

var _state: GameState
var _sig := ""
var _coord_to_hex: Dictionary = {}
var _place_hex: Dictionary = {}
var _candidates: Array = []
var _unit_candidates: Array = []
var _coord_re: RegEx
var _value_before: RegEx
var _value_after: RegEx


func _init() -> void:
	_coord_re = RegEx.new()
	# 带面板前缀的格号（A.1.2 / A1.2 / E42.21）或地图规范纯数字格号（行号两位，如 9.15、36.02）。
	# 不把 3.5 这类一位小数的战力/防御数值当作格号。
	_coord_re.compile("(?i)(?<![A-Za-z0-9])(?:[A-E](?:_(?:Top|Bot))?\\.?\\d{1,2}\\.\\d{1,2}|\\d{1,2}\\.\\d{2})(?![A-Za-z0-9])")
	_value_before = RegEx.new()
	_value_before.compile("(?:约|大约|大概|估计|守备|防御|防卫|防御力|守备值|战力|兵力|攻防|攻击力|攻击|移动力|射程|距离|比例|比值|比|系数|修正|消耗|花费|剩余|得分|点数|数值|强度|[+×*/=≈~～])\\s*$")
	_value_after = RegEx.new()
	_value_after.compile("^\\s*(?:%|％|倍|公里|千米|米|英里|海里|人|辆|门|架|个|点|分)")


func sync(s: GameState) -> void:
	if s == null:
		_state = null
		_sig = ""
		_coord_to_hex.clear()
		_place_hex.clear()
		_candidates.clear()
		_unit_candidates.clear()
		return
	var roster := 0
	for raw_uid in s.unit_state:
		var uid := str(raw_uid)
		if s.is_on_map(uid):
			roster = hash([roster, uid])
	var sig := "%s|%s|%d|%d|%d" % [str(s.profile.work_id), str(s.scenario.get("scenarioId", "")),
		s.hexes.size(), s.bridges.size(), roster]
	if s == _state and sig == _sig:
		return
	_state = s
	_sig = sig
	_build(s)


func resolve(token: String) -> String:
	var h := _resolve_coord(token)
	if h != "":
		return h
	return str(_place_hex.get(_norm(token), ""))


func bbcode(text: String) -> String:
	if text == "":
		return ""
	if _state == null:
		return _escape(text)
	var spans := []
	for m in _coord_re.search_all(text):
		var token := m.get_string()
		if token.length() > 0 and token.unicode_at(0) >= 48 and token.unicode_at(0) <= 57 \
				and _value_context(text, m.get_start(), m.get_end()):
			continue
		var h := _resolve_coord(token)
		if h != "":
			spans.append({"start": m.get_start(), "end": m.get_end(), "href": "hex:" + h})
	var lower := _norm_text(text)
	if not _candidates.is_empty():
		for cand in _candidates:
			var key: String = cand.key
			var from := 0
			var first_ascii := _is_letter_char(key, 0)
			var last_ascii := _is_letter_char(key, key.length() - 1)
			while from < lower.length():
				var pos := lower.find(key, from)
				if pos < 0:
					break
				var end := pos + key.length()
				if not (first_ascii and _is_letter_at(lower, pos - 1)) \
						and not (last_ascii and _is_letter_at(lower, end)):
					spans.append({"start": pos, "end": end, "href": "hex:" + str(cand.hex)})
				from = pos + 1
	if not _unit_candidates.is_empty():
		for cand in _unit_candidates:
			var key: String = cand.key
			var from := 0
			while from < lower.length():
				var pos := lower.find(key, from)
				if pos < 0:
					break
				var end := pos + key.length()
				if _unit_boundary_ok(lower, pos, end, key):
					spans.append({"start": pos, "end": end, "href": "unit:" + str(cand.uid)})
				from = pos + 1
	if spans.is_empty():
		return _escape(text)
	spans.sort_custom(func(a, b):
		if a.start != b.start:
			return a.start < b.start
		var alen: int = a.end - a.start
		var blen: int = b.end - b.start
		if alen != blen:
			return alen > blen
		return str(a.href) < str(b.href))
	var out := ""
	var cursor := 0
	for sp in spans:
		if sp.start < cursor:
			continue
		out += _escape(text.substr(cursor, sp.start - cursor))
		var shown := text.substr(sp.start, sp.end - sp.start)
		out += "[url=%s]%s[/url]" % [str(sp.href), _escape(shown)]
		cursor = sp.end
	out += _escape(text.substr(cursor))
	return out


func _value_context(text: String, start: int, end: int) -> bool:
	var before := text.substr(0, start).rstrip(" \t\r\n　，,。；;、：:（）()【】[]")
	if _value_before.search(before) != null:
		return true
	return _value_after.search(text.substr(end)) != null


func _build(s: GameState) -> void:
	_coord_to_hex.clear()
	_place_hex.clear()
	_candidates.clear()
	_unit_candidates.clear()
	var places: Dictionary = {}
	for h in s.hexes:
		var cell: Dictionary = s.hexes[h]
		if cell.get("on_map", true) and not s.is_exit_hex(h):
			var ck := coord_key(h)
			if ck != "" and not _coord_to_hex.has(ck):
				_coord_to_hex[ck] = h
		if not cell.get("on_map", true) or not cell.get("playable", true) or s.is_exit_hex(h):
			continue
		var raw = cell.get("city_name", cell.get("name", ""))
		if raw is String and raw.strip_edges() != "":
			_collect(places, str(raw), [h])
	var victory = s.scenario.get("victory", {})
	if victory is Dictionary:
		_sites(places, s, victory.get("locations", []))
	for b in s.bridges:
		if not b is Dictionary:
			continue
		var name := str(b.get("name", "")).strip_edges()
		if name == "" or places.has(_norm(name)):
			continue
		var pts := []
		for span in b.get("spans", []):
			_span_hexes(span, pts)
		if pts.is_empty() and b.has("hex"):
			pts.append(str(b["hex"]))
		_collect(places, name, _valid_hexes(s, pts))
	if s.profile.work_id == "it-never-snows":
		_ins_bridges(places, s)
	for alias in Objective.ALIASES:
		var target := _norm(str(Objective.ALIASES[alias]))
		if places.has(target):
			_collect(places, alias, places[target].hexes)
	for alias in EXTRA_ALIASES:
		var target := _norm(str(EXTRA_ALIASES[alias]))
		if places.has(target):
			_collect(places, alias, places[target].hexes)
	for key in places:
		var row: Dictionary = places[key]
		var hx := _focus_hex(s, row.hexes)
		if hx == "":
			continue
		_place_hex[key] = hx
		_candidates.append({"key": key, "hex": hx})
	_candidates.sort_custom(func(a, b): return a.key.length() > b.key.length())
	_build_units(s)


func _build_units(s: GameState) -> void:
	var groups := {}
	for raw_uid in s.unit_state:
		var uid := str(raw_uid)
		if not s.is_on_map(uid):
			continue
		var name := s.unit_name(uid).strip_edges()
		var key := _norm(name)
		if not _linkable_unit_name(key):
			continue
		if not groups.has(key):
			groups[key] = {"uids": [], "hexes": []}
		var row: Dictionary = groups[key]
		row.uids.append(uid)
		var hx := str(s.unit_state[uid].get("hex", ""))
		if hx != "" and not row.hexes.has(hx):
			row.hexes.append(hx)
	for key in groups:
		var row: Dictionary = groups[key]
		# 同名单位分处不同格时无法从纯文本判断指谁，宁可不链也不乱跳。
		if row.hexes.size() != 1:
			continue
		_unit_candidates.append({"key": key, "uid": str(row.uids[0])})
	_unit_candidates.sort_custom(func(a, b): return a.key.length() > b.key.length())


static func _linkable_unit_name(key: String) -> bool:
	if key.length() < MIN_UNIT_NAME:
		return false
	for i in key.length():
		var c := key.unicode_at(i)
		if (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or c >= 128:
			return true
	# FJ 等作品有 “2-3_39” 这类带下划线的纯数字番号：结构足够独特可安全链接，单个数字不链。
	return key.contains("_")


static func _unit_edge_word(s: String, idx: int) -> bool:
	if idx < 0 or idx >= s.length():
		return false
	var c := s.unicode_at(idx)
	return (c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or c == 95


static func _unit_neighbor(s: String, idx: int) -> bool:
	if idx < 0 or idx >= s.length():
		return false
	var c := s.unicode_at(idx)
	return (c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or c == 95 or c == 47


static func _unit_boundary_ok(s: String, start: int, end: int, key: String) -> bool:
	if _unit_edge_word(key, 0) and _unit_neighbor(s, start - 1):
		return false
	if _unit_edge_word(key, key.length() - 1) and _unit_neighbor(s, end):
		return false
	return true


func _sites(places: Dictionary, s: GameState, locs) -> void:
	if locs is Array:
		for site in locs:
			if site is Dictionary:
				_add_site(places, s, site)
	elif locs is Dictionary:
		for id in locs:
			if locs[id] is Dictionary:
				_add_site(places, s, locs[id])


func _add_site(places: Dictionary, s: GameState, site: Dictionary) -> void:
	var name := str(site.get("name", "")).strip_edges()
	if name == "":
		return
	var pts := []
	var raw = site.get("path", site.get("hexes", []))
	if raw is Array:
		for h in raw:
			pts.append(str(h))
	if pts.is_empty() and site.has("hex"):
		pts.append(str(site["hex"]))
	_collect(places, name, _valid_hexes(s, pts))


func _ins_bridges(places: Dictionary, s: GameState) -> void:
	for code in Campaign.BRIDGES:
		var spec: Array = Campaign.BRIDGES[code]
		var bid := str(spec[0])
		var label := str(spec[1])
		var b: Dictionary = s.bridge_by_id(bid) if s.has_method("bridge_by_id") else {}
		if b.is_empty() and s.bridge_catalog.has(bid):
			b = s.bridge_catalog[bid]
		var pts := []
		for span in b.get("spans", []):
			_span_hexes(span, pts)
		if pts.is_empty() and b.has("hex"):
			pts.append(str(b["hex"]))
		pts = _valid_hexes(s, pts)
		if pts.is_empty():
			continue
		_collect(places, label, pts)
		for alias in INS_BRIDGE_ALIASES:
			if INS_BRIDGE_ALIASES[alias] == code:
				_collect(places, alias, pts)


func _span_hexes(span, out: Array) -> void:
	if span is Array:
		for item in span:
			_span_hexes(item, out)
	elif span is String and str(span) != "" and not out.has(str(span)):
		out.append(str(span))


func _valid_hexes(s: GameState, hexes: Array) -> Array:
	var out := []
	for raw in hexes:
		var hx := _canonical_hex(s, str(raw))
		if hx != "" and not out.has(hx):
			out.append(hx)
	return out


func _canonical_hex(s: GameState, raw: String) -> String:
	if not raw.strip_edges().is_empty():
		if s.hexes.has(raw):
			var cell: Dictionary = s.hexes[raw]
			if cell.get("on_map", true) and not s.is_exit_hex(raw):
				return raw
		var ck := coord_key(raw)
		if ck != "" and _coord_to_hex.has(ck):
			return str(_coord_to_hex[ck])
	return ""


func _collect(places: Dictionary, name: String, hexes: Array) -> void:
	var key := _norm(name)
	if key == "" or hexes.is_empty():
		return
	if not places.has(key):
		places[key] = {"name": name.strip_edges(), "hexes": []}
	var row: Dictionary = places[key]
	for h in hexes:
		if not row.hexes.has(h):
			row.hexes.append(h)


func _focus_hex(s: GameState, hexes: Array) -> String:
	var valid := _valid_hexes(s, hexes)
	if valid.is_empty():
		return ""
	if valid.size() == 1:
		return str(valid[0])
	var mx := 0.0
	var my := 0.0
	var n := 0
	for h in valid:
		var cell: Dictionary = s.hexes[h]
		if cell.has("cx") and cell.has("cy"):
			mx += float(cell.cx)
			my += float(cell.cy)
			n += 1
	if n == 0:
		return str(valid[0])
	mx /= float(n)
	my /= float(n)
	var best := str(valid[0])
	var best_d := INF
	for h in valid:
		var cell: Dictionary = s.hexes[h]
		if not (cell.has("cx") and cell.has("cy")):
			continue
		var dx := float(cell.cx) - mx
		var dy := float(cell.cy) - my
		var d := dx * dx + dy * dy
		if d < best_d:
			best_d = d
			best = str(h)
	return best


func _resolve_coord(token: String) -> String:
	var key := coord_key(token)
	if key == "":
		return ""
	return str(_coord_to_hex.get(key, ""))


## 把不同写法归一到 面板:列:行（无面板时面板为空）：
## E_Top.42.21 / E42.21 / E.42.21 / A.48.5 / A48.5 / A48.05 / A.1.2 / A1.2 / 12.17 / 36.02。
static func coord_key(raw: String) -> String:
	var t := raw.strip_edges().to_upper().replace(" ", "")
	t = t.replace("_TOP.", ".").replace("_BOT.", ".")
	if t == "":
		return ""
	var panel := ""
	var rest := t
	var c0 := t.unicode_at(0)
	if c0 >= 65 and c0 <= 90:
		panel = t.substr(0, 1)
		rest = t.substr(1)
		if rest.begins_with("."):
			rest = rest.substr(1)
	var parts := rest.split(".")
	if parts.size() != 2 or not parts[0].is_valid_int() or not parts[1].is_valid_int():
		return ""
	return "%s:%d:%d" % [panel, int(parts[0]), int(parts[1])]


static func _norm(name: String) -> String:
	return name.strip_edges().to_lower().replace("’", "'")


static func _norm_text(text: String) -> String:
	return text.to_lower().replace("’", "'")


static func _is_letter_char(s: String, idx: int) -> bool:
	if idx < 0 or idx >= s.length():
		return false
	var c := s.unicode_at(idx)
	return (c >= 65 and c <= 90) or (c >= 97 and c <= 122)


static func _is_letter_at(s: String, idx: int) -> bool:
	return _is_letter_char(s, idx)


static func _escape(text: String) -> String:
	return text.replace("[", "[lb]")