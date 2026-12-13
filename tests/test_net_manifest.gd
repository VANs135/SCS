extends SceneTree

## M2/M3 内容清单：同一份作品包得到同一摘要；缺文件、改文件、改剧本都能报出来。

const Manifest = preload("res://scripts/net/content_manifest.gd")

var pass_n := 0
var fail_n := 0


func _init() -> void:
	var a: Dictionary = Manifest.build("rostov-41", "2.2")
	var b: Dictionary = Manifest.build("rostov-41", "2.2")
	check("清单有摘要", str(a.get("digest", "")).length(), 64)
	check("清单含剧本", a.get("files", {}).has("res://data/works/rostov/scenario_2_2.json"), true)
	check("清单含单位", a.get("files", {}).has("res://data/works/rostov/units.json"), true)
	check("清单含规则脚本", a.get("files", {}).has("res://scripts/works/rostov/profile.gd"), true)
	check("两次构建同版", Manifest.diff(a, b), [])
	check("同版摘要相等", str(a.get("digest", "")), str(b.get("digest", "")))

	var changed := a.duplicate(true)
	changed["files"]["res://data/works/rostov/units.json"] = "deadbeef"
	changed["digest"] = "changed"
	check("改单位能查出", Manifest.diff(a, changed).size() > 0, true)

	var missing := a.duplicate(true)
	(missing["files"] as Dictionary).erase("res://data/works/rostov/map.json")
	missing["digest"] = "changed"
	check("缺地图能查出", Manifest.diff(a, missing).size() > 0, true)

	var other_scenario: Dictionary = Manifest.build("rostov-41", "2.3")
	check("换剧本不同版", Manifest.diff(a, other_scenario).size() > 0, true)

	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)


func check(label: String, got, want) -> void:
	if got == want:
		pass_n += 1
		print("PASS  ", label)
	else:
		fail_n += 1
		print("FAIL  ", label, "  got=", got, " want=", want)
