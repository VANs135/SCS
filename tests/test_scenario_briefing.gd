extends SceneTree

var fails := 0


func check(label: String, ok: bool) -> void:
	print("PASS  " if ok else "FAIL  ", label)
	if not ok:
		fails += 1


func _init() -> void:
	call_deferred("_run")


func _settle(n := 6) -> void:
	for i in n:
		await process_frame


func _texts(node: Node) -> String:
	var out := ""
	for l in node.find_children("*", "Label", true, false):
		out += l.text + "\n"
	return out


func _run() -> void:
	var entries: Array = WorkCatalog.entries()
	var scenario_count := 0
	var missing_title: Array = []
	var missing_bg: Array = []
	var afb: Dictionary = {}
	for e in entries:
		var ed: Dictionary = e
		if str(ed.get("id", "")) == "autumn-for-barbarossa":
			afb = ed
		for raw in ed.get("scenarios", []):
			var s: Dictionary = raw
			scenario_count += 1
			var tag := "%s %s" % [str(ed.get("id", "")), str(s.get("id", ""))]
			if str(s.get("nameZh", "")).strip_edges() == "":
				missing_title.append(tag)
			if str(s.get("background", "")).strip_edges() == "":
				missing_bg.append(tag)
	check("四作共 20 个正式剧本", scenario_count == 20)
	if missing_title.is_empty():
		check("20 个剧本都有中文标题", true)
	else:
		check("20 个剧本都有中文标题 (缺 %s)" % ",".join(missing_title), false)
	if missing_bg.is_empty():
		check("20 个剧本都有战场背景", true)
	else:
		check("20 个剧本都有战场背景 (缺 %s)" % ",".join(missing_bg), false)
	var afb_scen: Array = afb.get("scenarios", [])
	var afb_50: Dictionary = afb_scen[0] if not afb_scen.is_empty() else {}
	var afb_targets: Array = afb_50.get("targets", [])
	check("AFB 5.0 单格 VP 目标补齐格号", afb_targets.size() == 30 \
		and afb_targets.all(func(t): return (t["hexes"] as Array).size() == 1))

	var home = load("res://home.tscn").instantiate()
	root.add_child(home)
	await _settle()
	home.work_id = "it-never-snows"
	home.selected_scenario = "5.11"
	home.page = "scenarios"
	home._render()
	await _settle()
	var ins_txt := _texts(home)
	check("INS 5.11 剧本页显示中文标题", ins_txt.contains("呼啸之鹰"))
	check("INS 5.11 剧本页显示战场背景", ins_txt.contains("战场背景") and ins_txt.contains("第101空降师"))

	home.work_id = "fallschirmjaeger"
	home.selected_scenario = "5.1"
	home.page = "scenarios"
	home._render()
	await _settle()
	var fj_txt := _texts(home)
	check("FJ 5.1 剧本页显示中文标题", fj_txt.contains("穆尔代克与多德雷赫特桥梁"))
	check("FJ 5.1 方案简报与桥梁下仍显示战场背景",
		fj_txt.contains("战场背景") and fj_txt.contains("1940年5月10日"))
	home.queue_free()
	await process_frame
	print("SCENARIO BRIEFING FAILS=%d" % fails)
	quit(1 if fails > 0 else 0)