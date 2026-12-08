class_name WorkRegistry
extends RefCounted

## 装配点：作品 id → L2 profile。
##
## 这里不写死任何作品 id，也不 preload 任何作品脚本：目录由 `data/works/` 里的
## `work.json` 自报（`workId`/`default`），实现由 `work.json` 的 `modules.profile`
## 给出。新增一本作品 = 加一个数据目录 + 在 work.json 里声明模块，装配层 0 行改动。

const WORKS_DIR := "res://data/works/"


static func ids() -> Array:
	var out: Array = []
	var d := DirAccess.open(WORKS_DIR)
	if d == null:
		return out
	for dir in d.get_directories():
		var wd: Dictionary = _work_json(str(dir))
		if wd.is_empty():
			continue
		out.append(str(wd.get("workId", dir)))
	out.sort()
	return out


static func create(work_id: String) -> WorkProfile:
	var dir := dir_for(work_id)
	if dir == "":
		return null
	var wd: Dictionary = _work_json(dir)
	var mods: Dictionary = wd.get("modules", {}) if wd.get("modules", {}) is Dictionary else {}
	var path := str(mods.get("profile", ""))
	if path == "":
		return null
	var script: Script = load(path)
	if script == null:
		return null
	var inst = script.new()
	if inst is WorkProfile:
		return inst
	return null


static func dir_for(work_id: String) -> String:
	var d := DirAccess.open(WORKS_DIR)
	if d == null:
		return ""
	for dir in d.get_directories():
		var wd: Dictionary = _work_json(str(dir))
		if wd.is_empty():
			continue
		if str(wd.get("workId", dir)) == work_id:
			return WORKS_DIR + str(dir) + "/"
	return ""


## 外壳的默认作品：work.json 里 `"default": true` 的那本，否则按 id 排第一个。
static func default_id() -> String:
	var d := DirAccess.open(WORKS_DIR)
	if d == null:
		return ""
	var flagged := ""
	for dir in d.get_directories():
		var wd: Dictionary = _work_json(str(dir))
		if wd.is_empty():
			continue
		if bool(wd.get("default", false)):
			flagged = str(wd.get("workId", dir))
	var ids := ids()
	if flagged != "" and ids.has(flagged):
		return flagged
	return str(ids[0]) if not ids.is_empty() else ""


## `dir` 可以是 data/works 下的子目录名，也可以是 `dir_for()` 给的完整 res:// 路径。
static func _work_json(dir: String) -> Dictionary:
	var base := dir
	if base.begins_with(WORKS_DIR):
		base = base.trim_prefix(WORKS_DIR)
	base = base.trim_suffix("/")
	var f := FileAccess.open(WORKS_DIR + base + "/work.json", FileAccess.READ)
	if f == null:
		return {}
	var parsed = JSON.parse_string(f.get_as_text())
	return parsed if parsed is Dictionary else {}
