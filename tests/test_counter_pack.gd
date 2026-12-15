extends SceneTree

## 算子图整包（CounterPack）：每个作品 units.json 里点到的图名都要能从 pack_<workId>.res
## 里取到。新加单位图却忘了重烘整包时，这条会红——否则开局会静默退回逐张扫目录（慢十几倍）。

var fails := 0


func check(name: String, got, want) -> void:
	if got == want:
		print("PASS  ", name)
	else:
		fails += 1
		print("FAIL  ", name, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _units_image_names(dir_name: String) -> Dictionary:
	var out := {}
	var raw := FileAccess.get_file_as_string("res://data/works/%s/units.json" % dir_name)
	var data = JSON.parse_string(raw)
	if not (data is Dictionary):
		return out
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
	return out


func _run() -> void:
	var root := DirAccess.open("res://data/works")
	for dir_name in root.get_directories():
		var base := "res://data/works/" + str(dir_name)
		if not FileAccess.file_exists(base + "/units.json"):
			continue
		var wj = JSON.parse_string(FileAccess.get_file_as_string(base + "/work.json"))
		var wid := str(wj.get("workId", dir_name)) if wj is Dictionary else str(dir_name)
		var path := CounterPack.path_for(wid)
		check("%s 有整包 %s" % [wid, path.get_file()], ResourceLoader.exists(path), true)
		var pack = load(path)
		check("%s 整包是可读的 CounterPack" % wid, pack is CounterPack, true)
		if not (pack is CounterPack):
			continue
		var items: Dictionary = (pack as CounterPack).items
		var need := _units_image_names(str(dir_name))
		var missing: Array = []
		for name in need:
			if not items.has(name):
				missing.append(str(name))
		check("%s 整包覆盖 %d 张算子图" % [wid, need.size()], missing.size(), 0)
		if not missing.is_empty():
			print("      缺: ", ", ".join(missing.slice(0, 12)))
		# 抽样解码：整包里的字节必须还是能解开的 PNG，尺寸非零。
		var sample: Array = items.keys().slice(0, 3)
		var ok := true
		var size := Vector2i.ZERO
		for name in sample:
			var img := Image.new()
			if img.load_png_from_buffer(items[name]) != OK or img.get_size().x <= 0:
				ok = false
				continue
			size = img.get_size()
		check("%s 整包抽样解码 %d 张" % [wid, sample.size()], ok, true)
		if sample.size() > 0:
			check("%s 抽样尺寸非零" % wid, size.x > 0, true)

	print("COUNTER PACK fails=%d" % fails)
	quit(1 if fails > 0 else 0)
