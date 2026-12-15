extends SceneTree

## 把各作品的算子图烘成整包 `assets/counters/pack_<work>.res`。
##
## 用法（仓库根目录）：
##   & <godot> --headless --path E:\Project_SCS\SCS --script res://tools/bake_counter_pack.gd
## 改过 assets/counters 里的图之后必须重跑一次。

const COUNTER_ROOT := "res://assets/counters"
const WORKS_ROOT := "res://data/works"


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var files := {}
	_scan(COUNTER_ROOT, files)
	print("BAKE 候选图 ", files.size())
	for pair in _works():
		_bake(str(pair[0]), str(pair[1]), files)
	quit(0)


## 返回 [workId, 数据目录名]：包名按 work.json 的 workId（= 运行时 profile.work_id），
## 单位表按目录名（两者不一定相同，例如 it-never-snows 在 ins/ 下）。
func _works() -> Array:
	var out: Array = []
	var dir := DirAccess.open(WORKS_ROOT)
	if dir == null:
		return out
	for d in dir.get_directories():
		if not FileAccess.file_exists(WORKS_ROOT + "/" + d + "/units.json"):
			continue
		var wd = JSON.parse_string(FileAccess.get_file_as_string(WORKS_ROOT + "/" + d + "/work.json"))
		var wid := str(wd.get("workId", d)) if wd is Dictionary else str(d)
		out.append([wid, str(d)])
	out.sort_custom(func(a, b): return str(a[0]) < str(b[0]))
	return out


func _scan(dir_path: String, out: Dictionary) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	for f in dir.get_files():
		if not f.ends_with(".png"):
			continue
		var key := f.get_basename()
		if not out.has(key):
			out[key] = dir_path + "/" + f
	for sub in dir.get_directories():
		_scan(dir_path + "/" + sub, out)


func _bake(wid: String, dir_name: String, files: Dictionary) -> void:
	var need := _names(dir_name)
	var t0 := Time.get_ticks_msec()
	var pack := CounterPack.new()
	var missing: Array = []
	for name in need:
		var path := str(files.get(name, ""))
		if path == "":
			missing.append(name)
			continue
		var bytes := FileAccess.get_file_as_bytes(path)
		if bytes.is_empty():
			missing.append(name)
			continue
		pack.items[name] = bytes
	var out := CounterPack.path_for(wid)
	var err := ResourceSaver.save(pack, out)
	print("BAKE ", wid, " 需 ", need.size(), " 有 ", pack.items.size(), " 缺 ", missing.size(),
		" ms=", Time.get_ticks_msec() - t0, " -> ", out, " err=", err)
	if not missing.is_empty():
		print("BAKE ", wid, " 缺图: ", ", ".join(missing.slice(0, 20)))


func _names(dir_name: String) -> Array:
	var out := {}
	var raw := FileAccess.get_file_as_string(WORKS_ROOT + "/" + dir_name + "/units.json")
	var data = JSON.parse_string(raw)
	if not (data is Dictionary):
		return out.keys()
	var units = data.get("units", {})
	var defs: Array = []
	if units is Array:
		defs = units
	elif units is Dictionary:
		defs = units.values()
	for def in defs:
		if not (def is Dictionary):
			continue
		for key in ["image", "back_image"]:
			var val = (def as Dictionary).get(key, "")
			if val == null:
				continue
			var source := str(val)
			if source == "" or source.begins_with("res://"):
				continue
			out[source.get_file().get_basename()] = true
	return out.keys()
