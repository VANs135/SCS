class_name WorkCatalog
extends RefCounted

## Read-only view of the installed works for the front menu. It never decides
## whether a scenario can be played beyond "the work ships a map and a scenario
## the loader can reach" - GameState stays the authority on loading.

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
	return {
		"id": work_id,
		"dir": dir,
		"name": str(wd.get("name", work_id)),
		"nameZh": str(wd.get("nameZh", "")),
		"series": str(wd.get("series", "")),
		"seriesVersion": str(wd.get("seriesVersion", "")),
		"hexCount": int(wd.get("mapHexCount", 0)) if has_map else 0,
		"has_map": has_map,
		"playable": has_map and not scenarios.is_empty(),
		"map_image": profile.map_image,
		"scenario_ids": names,
		"scenarios": scenarios,
	}


static func scenario(profile: WorkProfile, sid: String) -> Dictionary:
	var path := profile.data_dir + profile.scenario_path(sid)
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var parsed = JSON.parse_string(f.get_as_text())
	if not parsed is Dictionary:
		return {}
	var d: Dictionary = parsed
	return {
		"id": str(d.get("scenarioId", sid)),
		"name": str(d.get("name", "")),
		"nameZh": str(d.get("nameZh", "")),
		"firstTurn": int(d.get("firstTurn", 1)),
		"lastTurn": int(d.get("lastTurn", 1)),
		"weather": str(d.get("weather", "")),
		"initiative": str(d.get("initiative", "")),
	}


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