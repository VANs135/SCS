class_name WorkCatalog
extends RefCounted

## Read-only view of installed works and their release status for the front menu.

static func entries() -> Array:
	var out: Array = []
	for id in WorkRegistry.ids():
		var e := entry(str(id))
		if not e.is_empty():
			out.append(e)
	return out


static func entry(work_id: String) -> Dictionary:
	var profile := WorkRegistry.create(work_id)
	if profile == null:
		return {}
	if not profile.load_work(profile.data_dir):
		return {}
	var wd: Dictionary = profile.work_data
	var dir := profile.data_dir
	var has_map := FileAccess.file_exists(dir + "map.json")
	var scenarios: Array = []
	for sid in wd.get("scenarios", []):
		var s := scenario(profile, str(sid))
		if not s.is_empty():
			scenarios.append(s)
	var names: Array = []
	for s in scenarios:
		names.append(str(s["id"]))
	var sides := profile.side_ids()
	var side_names := {}
	for side in sides:
		side_names[side] = profile.side_name(side)
	return {
		"id": work_id,
		"dir": dir,
		"name": str(wd.get("name", wd.get("title", work_id))),
		"nameZh": str(wd.get("nameZh", wd.get("titleZh", ""))),
		"series": str(wd.get("series", "")),
		"seriesVersion": str(wd.get("seriesVersion", "")),
		"hexCount": _hex_count(wd, dir) if has_map else 0,
		"has_map": has_map,
		"playable": has_map and scenarios.any(func(s): return s["playable"]),
		"preview": has_map and scenarios.any(func(s): return s["preview"]),
		"map_image": profile.map_image,
		"defaultScenario": profile.default_scenario_id,
		"sides": sides,
		"sideNames": side_names,
		"scenario_ids": names,
		"scenarios": scenarios,
	}


## work.json 的 mapHexCount 不是每部作品都写；缺了就回读 map.json 的 meta.hex_count。
static func _hex_count(wd: Dictionary, dir: String) -> int:
	if wd.has("mapHexCount"):
		return int(wd.get("mapHexCount", 0))
	var f := FileAccess.open(dir + "map.json", FileAccess.READ)
	if f == null:
		return 0
	var parsed = JSON.parse_string(f.get_as_text())
	if not parsed is Dictionary:
		return 0
	var meta: Dictionary = (parsed as Dictionary).get("meta", {})
	return int(meta.get("hex_count", 0)) if meta.get("hex_count", 0) != null else 0


static func scenario(profile: WorkProfile, sid: String) -> Dictionary:
	var path := profile.data_dir + profile.scenario_path(sid)
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var parsed = JSON.parse_string(f.get_as_text())
	if not parsed is Dictionary:
		return {}
	var d: Dictionary = parsed
	var units: Array = d.get("units", []) if d.get("units", []) is Array else []
	var per_side := {}
	var seen_units := {}
	for u in units:
		if not u is Dictionary:
			continue
		var sd := str(u.get("side", ""))
		var uid := str(u.get("unitId", ""))
		if uid != "":
			seen_units[uid] = true
		per_side[sd] = int(per_side.get(sd, 0)) + 1
	# `w/i N` setup is placed by GameState; the briefing must count the same
	# concrete refs, once, or the picker would advertise 65 instead of 383.
	for entry in d.get("pendingSetup", []):
		if not entry is Dictionary or str(entry.get("reason", "")) != "within_radius":
			continue
		var psd := str(entry.get("side", ""))
		for group in entry.get("groups", []):
			if not group is Dictionary:
				continue
			for ref in group.get("unit_refs", []):
				if not ref is Dictionary:
					continue
				var status := str(ref.get("status", "ok"))
				if status != "" and status != "ok":
					continue
				var rid := str(ref.get("ref", ""))
				if rid == "" or seen_units.has(rid):
					continue
				seen_units[rid] = true
				per_side[psd] = int(per_side.get(psd, 0)) + 1
	var victory: Dictionary = d.get("victory", {}) if d.get("victory", {}) is Dictionary else {}
	if profile.has_method("scenario_victory"):
		victory = profile.scenario_victory(victory)
	var targets: Array = []
	var vp_total := 0
	for loc in victory.get("locations", []):
		if not loc is Dictionary:
			continue
		var loc_hexes: Array = []
		if loc.get("hexes", []) is Array:
			loc_hexes = (loc.get("hexes", []) as Array).duplicate()
		if loc_hexes.is_empty() and str(loc.get("hex", "")) != "":
			loc_hexes.append(str(loc.get("hex", "")))
		targets.append({
			"name": str(loc.get("name", "")),
			"hexes": loc_hexes,
			"vp": int(loc.get("vp", 0)),
			"enterVp": int(loc.get("enterVp", 0)),
		})
		vp_total += int(loc.get("vp", 0))
	var raw_thresholds = victory.get("thresholds", [])
	var bands: Array = threshold_bands(raw_thresholds if raw_thresholds is Array else [])
	# 没有 VP 地点表的剧本，用 objectives 的中文标签说明胜负条件（INS 5.5–5.12）。
	var victory_objectives: Array = []
	for ob in victory.get("objectives", []):
		if ob is Dictionary and str(ob.get("label", "")) != "":
			victory_objectives.append({
				"side": str(ob.get("side", "")),
				"label": str(ob.get("label", "")),
			})
	var air: Dictionary = d.get("airStrikes", {}) if d.get("airStrikes", {}) is Dictionary else {}
	var reinf_batches := 0
	for b in d.get("reinforcements", []):
		if b is Dictionary and b.has("turn"):
			reinf_batches += 1
	var playable := bool(d.get("playable", profile.work_data.get("playable", true)))
	var preview := not playable and bool(d.get("preview", profile.work_data.get("preview", false)))
	return {
		"id": str(d.get("scenarioId", sid)),
		"name": str(d.get("name", "")),
		"nameZh": str(d.get("nameZh", "")),
		"background": str(d.get("backgroundZh", d.get("background", ""))),
		"firstTurn": int(d.get("firstTurn", 1)),
		"lastTurn": int(d.get("lastTurn", 1)),
		"playable": playable,
		"preview": preview,
		"localOnly": bool(d.get("localOnly", false)),
		"weather": str(d.get("weather", "")),
		"initiative": str(d.get("initiative", "")),
		# Briefing: what the picker shows before you start.
		"unitsBySide": per_side,
		"unitTotal": seen_units.size(),
		"reinforcements": reinf_batches,
		"targets": targets,
		"vpTotal": vp_total,
		"bands": bands,
		# 5.1–5.4 只写「Use main Victory Conditions, 4.0.」；剧本页要看得到
		# 4.0 的实际胜负条件，所以数据层用 victoryBriefing 落中文摘要。
		"victorySummary": str(victory.get("briefing", d.get("victoryBriefing", ""))),
		# 有的作品把胜利条件写成原文：INS 5.1–5.4 是字符串数组
		# （Use main Victory Conditions, 4.0.），5.5–5.12 是 victory.text。
		# 没有 targets 时，剧本页用这段填右侧，不留空表。
		"victoryText": _victory_text(d.get("victory")),
		"victoryObjectives": victory_objectives,
		# 按 VP 差值判胜的剧本（FJ 5.3）把全部计分项写成中文，剧本页右栏、
		# 局内胜利条件窗共用这一份，不靠「合计 N VP」概括。
		"victoryScoreLines": profile.victory_score_lines(victory),
		"victoryScorePreview": profile.victory_score_preview(victory),
		"airSummary": str(d.get("airSupport", {}).get("briefing", "")),
		"air": air,
	}


const OPEN_LOW := -999
const OPEN_HIGH := 999


## 把剧本的阈值/档位整理成显示用区间：
## - 显式 min/max 保留真实边界，去掉 ±999 这类「无上限/无下限」占位；
## - 只有上限的累计表（如罗斯托夫、INS 5.11）按上一档 max+1 补出下限；
## - 结果里不再出现 999，UI 只画 ≤N / ≥N / a–b。
static func threshold_bands(raw: Array) -> Array:
	var dicts: Array = []
	var upper_only := not raw.is_empty()
	for item in raw:
		if not (item is Dictionary):
			continue
		dicts.append(item)
		if item.has("min"):
			upper_only = false
	if dicts.is_empty():
		return []
	var bands: Array = []
	if upper_only:
		dicts.sort_custom(func(a, b): return _threshold_max(a) < _threshold_max(b))
		var has_prev := false
		var prev := 0
		for item in dicts:
			var hi := _threshold_max(item)
			var band := {"text": str(item.get("text", ""))}
			if has_prev:
				band["min"] = prev + 1
			if hi < OPEN_HIGH:
				band["max"] = hi
			bands.append(band)
			if hi < OPEN_HIGH:
				prev = hi
				has_prev = true
		return bands
	for item in dicts:
		var band := {"text": str(item.get("text", ""))}
		var lo := int(item.get("min", OPEN_LOW))
		var hi := int(item.get("max", OPEN_HIGH))
		if item.has("min") and lo > OPEN_LOW:
			band["min"] = lo
		if item.has("max") and hi < OPEN_HIGH:
			band["max"] = hi
		bands.append(band)
	return bands


static func _threshold_max(item: Dictionary) -> int:
	return int(item.get("max", OPEN_HIGH))


static func _victory_text(raw) -> String:
	if raw is String:
		return str(raw)
	if raw is Array:
		var lines: Array[String] = []
		for line in raw:
			if str(line) != "":
				lines.append(str(line))
		return "\n".join(lines)
	if raw is Dictionary:
		var text = raw.get("text", "")
		if text is String:
			return str(text)
		if text is Array:
			var parts: Array[String] = []
			for line in text:
				if str(line) != "":
					parts.append(str(line))
			return "\n".join(parts)
	return ""


static func weather_name(weather: String) -> String:
	match weather:
		"freeze": return "严冬"
		"mud": return "泥泞"
		"clear": return "晴朗"
		"snow": return "降雪"
		"rain": return "降雨"
	return weather


static func side_name(work_id: String, side: String) -> String:
	if side == "":
		return ""
	var profile := WorkRegistry.create(work_id)
	if profile == null:
		return side
	var n := profile.side_name(side)
	return n if n != "" else side
