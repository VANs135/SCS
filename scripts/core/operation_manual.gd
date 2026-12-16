class_name OperationManual
extends RefCounted

## Read-only access to the in-game operations guide. The JSON is shipped with
## the project so the front menu and the board shell read exactly the same text.

const PATH := "res://data/manual/operations.json"

static var _cache: Dictionary = {}


static func data() -> Dictionary:
	if not _cache.is_empty():
		return _cache
	var f := FileAccess.open(PATH, FileAccess.READ)
	if f == null:
		push_error("操作说明缺失：%s" % PATH)
		return {}
	var parsed = JSON.parse_string(f.get_as_text())
	if not parsed is Dictionary:
		push_error("操作说明格式错误：%s" % PATH)
		return {}
	_cache = parsed
	return _cache


static func general() -> Dictionary:
	var d := data()
	var g = d.get("general", {})
	return g if g is Dictionary else {}


static func work(work_id: String) -> Dictionary:
	var d := data()
	var works = d.get("works", {})
	if not works is Dictionary:
		return {}
	var w = works.get(work_id, {})
	return w if w is Dictionary else {}


## A work title is useful even when its guide section is missing: fall back to
## the catalog name so the window still says which work is open.
static func work_title(work_id: String, fallback: String = "") -> String:
	var w := work(work_id)
	var title := str(w.get("name", ""))
	if title != "":
		return title
	return fallback if fallback != "" else work_id
