extends RefCounted

## 地名取自当前作品地图、剧本桥梁与机场表。中文别名只参与检索，不指定坐标。
const ALIASES := {
	"贝斯特":"Best",
	"埃因霍温":"Eindhoven", "艾恩德霍芬":"Eindhoven", "恩荷芬":"Eindhoven", "埃因霍芬":"Eindhoven",
	"阿纳姆":"Arnhem", "安恒":"Arnhem", "阿纳姆市":"Arnhem", "阿纳姆城":"Arnhem",
	"奈梅亨":"Nijmegen", "尼梅根":"Nijmegen", "奈梅根":"Nijmegen", "奥斯特贝克":"Oosterbeek",
	"费赫尔":"Veghel", "韦赫尔":"Veghel", "于登":"Uden", "乌登":"Uden", "松镇":"Son",
	"赫尔蒙德":"Helmond", "格拉沃":"Grave", "瓦尔肯斯瓦德":"Valkenswaard",
	"罗斯托夫":"Rostov", "塔甘罗格":"Taganrog", "斯大林诺":"Stalino", "马里乌波尔":"Mariupol",
	"亚速":"Azov", "巴泰斯克":"Bataysk", "克雷姆":"Krym", "沙赫特":"Shakhty",
	"斯摩棱斯克":"Smolensk", "斯摩伦斯克":"Smolensk", "维捷布斯克":"Vitebsk", "勒热夫":"Rzhev",
	"维亚济马":"Vyazma", "奥尔沙":"Orsha", "莫吉廖夫":"Mogilev", "博布鲁伊斯克":"Bobruysk",
	"基洛夫":"Kirov", "罗斯拉夫尔":"Roslavl", "叶利尼亚":"Yeln'ya",
	"鹿特丹桥":"鹿特丹桥梁", "鹿特丹":"鹿特丹桥梁", "多德雷赫特桥":"多德雷赫特公路／铁路桥",
	"穆尔代克铁路大桥":"穆尔代克铁路桥", "穆尔代克公路大桥":"穆尔代克公路桥",
	"瓦尔港":"Waalhaven", "伊彭堡":"Ypenburg", "法尔肯堡":"Valkenburg", "奥肯堡":"Ockenburg"
}
var _state: GameState
var _places := {}


func _index(s: GameState) -> void:
	if _state == s:
		return
	_state = s
	_places.clear()
	for h in s.hexes:
		var cell: Dictionary = s.hexes[h]
		var raw = cell.get("city_name", cell.get("name", ""))
		if not raw is String or raw.strip_edges() == "" or not cell.get("on_map",true) or not cell.get("playable",true) or s.is_exit_hex(h):
			continue
		var key: String = raw.strip_edges().to_lower()
		if not _places.has(key):
			_places[key] = {"name":raw.strip_edges(), "hexes":[], "site":{}}
		_places[key].hexes.append(h)
	if s.profile.work_id == "fallschirmjaeger":
		for site in s.scenario.get("victory", {}).get("locations", []):
			_places[site.name.to_lower()] = {"name":site.name, "hexes":site.get("path", site.hexes), "site":site}


static func _inside(s: GameState, h: String) -> bool:
	return s.hexes.has(h) and (not s.profile.has_method("in_play_area") or s.profile.in_play_area(h))


static func _multiple_areas(points: Array) -> bool:
	if points.size() < 2:
		return false
	var seen := [points[0]]
	var i := 0
	while i < seen.size():
		for h in points:
			if not seen.has(h) and HexGrid.distance(seen[i],h) <= 2:
				seen.append(h)
		i += 1
	return seen.size() != points.size()


func parse(s: GameState, line: String, coordinate: String) -> Dictionary:
	_index(s)
	var text := line.to_lower().replace("’","'")
	for alias in ALIASES:
		text = text.replace(alias, str(ALIASES[alias]).to_lower())
	var matches := []
	for key in _places:
		if not key in text:
			continue
		# Son、Ede 等短名不能命中其他英文地名的一部分。
		var pos := text.find(key)
		var end := pos + str(key).length()
		if (pos > 0 and text[pos-1] >= "a" and text[pos-1] <= "z") or (end < text.length() and text[end] >= "a" and text[end] <= "z"):
			continue
		matches.append(key)
	var names := matches.filter(func(k): return not matches.any(func(other):return other != k and k in other))
	if names.size() > 1:
		return {"error":"请指定一个主目标，我将据此安排行军。"}
	var capture := _any(line, ["夺取","拿下","控制","占领","攻占","夺回","收复","夺下","攻取","夺占","抢占","进占"]) and not "控制区" in line
	var defend := _any(line, ["接防","守住","守备","防守","固守","驻守"])
	var verb := "夺取" if capture else ("驻守" if defend else "抵达")
	var points := []
	var site := {}
	var name := ""
	if not names.is_empty():
		var row: Dictionary = _places[names[0]]
		points = row.hexes.filter(func(h):return _inside(s, h))
		if points.is_empty():
			return {"error":"%s 不在当前作战范围内，请另指目标。" % row.name}
		name = row.name
		site = row.site
		if coordinate != "" and coordinate not in points:
			return {"error":"地名与坐标不符，请核对目的地。"}
		if "桥" in line and site.is_empty():
			return {"error":"请指定桥头坐标，以免把整座城当作桥梁目标。"}
	if coordinate != "":
		points = [coordinate]
		name = coordinate.replace("_Top.","").replace("_Bot.","")
		site = {}
	elif points.is_empty():
		if capture or _any(line, ["前往","抵达","赶往","开往","进驻","到达","开进","进占","向着","去往","攻向","赶到"]) \
				or ("向" in line and "推进" in line and not "向前推进" in line) \
				or (defend and line not in ["接防","守住","守备","防守","固守","驻守","接防要地","兼顾北撤与接防"] and not "北撤" in line):
			return {"error":"我没能确认这个地点。请用地图原名或指定一处坐标。"}
		return {}
	elif name == "Eindhoven" and capture and s.profile.work_id == "it-never-snows" and s.scenario.get("scenarioId") == "5.12":
		points = s.profile.vp_map_hexes(s)
	elif _multiple_areas(points) and site.is_empty():
		return {"error":"地图上有多处 %s，请用坐标指明其中一处。" % name}
	elif capture and site.is_empty() and s.profile.has_method("vp_map_hexes"):
		var vp: Array = s.profile.vp_map_hexes(s)
		var important := points.filter(func(h):return h in vp)
		if not important.is_empty():
			points = important
	return {"name": name, "verb":verb, "points":points, "site":site, "side":s.active_side, "ids":[], "cautious":false}


static func _any(line: String, words: Array) -> bool:
	return words.any(func(w):return w in line)


static func title(m: Dictionary) -> String:
	return m.verb + " " + m.name


static func pending(s: GameState, m: Dictionary) -> Array:
	var points: Array = m.points
	if m.verb != "夺取":
		for uid in m.ids:
			if s.is_on_map(uid) and s.unit_side(uid) == m.side and s.unit_state[uid].hex in points:
				return []
		return points
	var kind: String = m.site.get("kind","")
	if kind == "bridge":
		if s.profile._bridge_owner(s, m.site.path) == m.side:
			return []
	elif kind == "airfield" and m.side == "axis":
		return [] if s.profile._fj_field_info(s,m.site).effective else points
	var missing := points.filter(func(h):return s.control_of(h) != m.side or not s.enemy_units_at(h,m.side).is_empty())
	return points if kind == "bridge" and missing.is_empty() else missing


static func report(s: GameState, m: Dictionary) -> String:
	var todo := pending(s,m)
	var heading := title(m)
	if todo.is_empty():
		return "司令，%s 的任务已完成。" % heading
	if not m.ids.any(func(u):return s.is_on_map(u)):
		return "司令，%s 的部队已不在战区，需要重新指定兵力。" % heading
	if m.site.get("kind") == "airfield" and m.side == "axis" and s.profile._fj_field_info(s,m.site).controlled:
		return "司令，%s 仍受敌军防空火力威胁，尚未有效控制。" % m.name
	for h in todo:
		if not s.enemy_units_at(h,m.side).is_empty() and m.ids.any(func(u):return s.is_on_map(u) and HexGrid.distance(s.unit_state[u].hex,h)<=1):
			return "司令，部队已在 %s 接敌，尚未完成任务，请指示是否交战。" % m.name
	if m.verb == "夺取":
		return "司令，正执行%s的命令，尚有 %d 处要点未控制。" % [heading,todo.size()]
	return "司令，部队正奉命前往 %s。抵达后向您报告。" % m.name
