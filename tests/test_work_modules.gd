extends SceneTree

## 三层收口第 3 步：装配声明 + 母版纪律的数据面。
##  - work.json 必须声明 modules（profile 必填），WorkRegistry 只按声明装配，不写死作品 id；
##  - 默认剧本由 work.json 的 defaultScenario 给出（L2 不留剧本号）；
##  - 外壳默认作品由 work.json 的 default 标记给出。
## 运行：godot --headless --path . --script tests/test_work_modules.gd

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _read_json(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var parsed = JSON.parse_string(f.get_as_text())
	return parsed if parsed is Dictionary else {}


func _run() -> void:
	var dirs := []
	var d := DirAccess.open("res://data/works/")
	check("data/works opens", d != null, true)
	if d != null:
		dirs = d.get_directories()

	var ids := WorkRegistry.ids()
	check("registry ids count", ids.size(), dirs.size())
	check("registry default is rostov", WorkRegistry.default_id(), "rostov-41")
	check("registry rejects unknown work", WorkRegistry.create("nope"), null)

	for dir in dirs:
		var work_json := "res://data/works/%s/work.json" % dir
		var wd := _read_json(work_json)
		var wid := str(wd.get("workId", ""))
		check("%s workId non-empty" % dir, wid != "", true)

		# 装配声明：profile 必填，且指向本目录下真实存在的脚本
		var mods: Dictionary = wd.get("modules", {}) if wd.get("modules", {}) is Dictionary else {}
		check("%s declares modules.profile" % dir, mods.has("profile"), true)
		var path := str(mods.get("profile", ""))
		check("%s profile script exists" % dir, FileAccess.file_exists(path), true)
		check("%s profile lives under scripts/works/%s" % [dir, dir],
				path.begins_with("res://scripts/works/%s/" % dir), true)

		# 装配真的走声明：registry 造出来的 profile 就是声明的那个类
		var p = WorkRegistry.create(wid)
		check("%s registry builds a profile" % dir, p != null, true)
		if p != null:
			var script: Script = load(path)
			check("%s profile class matches declaration" % dir, p.get_script() == script, true)

			# 默认剧本来自数据，且剧本数据在盘上
			var dsid := str(wd.get("defaultScenario", ""))
			check("%s default_scenario_id comes from data" % dir, p.default_scenario_id, dsid)
			if dsid != "":
				var scen := "res://data/works/%s/%s" % [dir, p.scenario_path(dsid)]
				check("%s default scenario file exists" % dir, FileAccess.file_exists(scen), true)

		# 每个剧本都只是数据：不要求 L2 为某本剧本多出文件
		var scenarios: Array = wd.get("scenarios", []) if wd.get("scenarios", []) is Array else []
		var missing := 0
		for sid in scenarios:
			var scen2 := "res://data/works/%s/scenario_%s.json" % [dir, str(sid).replace(".", "_")]
			if not FileAccess.file_exists(scen2):
				missing += 1
		check("%s every scenario has data" % dir, missing, 0)

	print("WORK MODULES  PASS  fails=", fails)
	quit(1 if fails > 0 else 0)
