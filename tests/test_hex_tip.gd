extends SceneTree

## 盘面格号小窗：格号 + 地名 / 最不利地形名 两行，中文地形名表，以及四作的取数口径。

const HexTip = preload("res://scripts/ui/hex_tip.gd")
const TerrainNames = preload("res://scripts/core/terrain_names.gd")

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


func _json(path: String):
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	return JSON.parse_string(f.get_as_text())


func _run() -> void:
	# ---------------------------------------------------------------- 中文地形名
	var works := ["afb", "fj", "ins", "rostov"]
	var missing: Array = []
	var seen := {}
	for work in works:
		var map = _json("res://data/works/%s/map.json" % work)
		var hexes: Dictionary = map.get("hexes", {})
		for key in hexes.keys():
			var cell: Dictionary = hexes.get(key, {})
			for t in cell.get("terrains", []):
				var name := str(t)
				if seen.has(name):
					continue
				seen[name] = true
				if TerrainNames.zh(name) == name:
					missing.append(name)
	check("四作地图地形名都有中文（漏 %s）" % ",".join(missing), missing.is_empty())
	check("开阔地统一叫法", TerrainNames.zh("Clear") == "开阔地" and TerrainNames.zh("Open") == "开阔地")
	check("未收录地形名原样返回", TerrainNames.zh("Bogus") == "Bogus")

	# ---------------------------------------------------------------- 取最不利地形
	var ins_tec: Dictionary = _json("res://data/works/ins/tec.json")
	var ins := InsProfile.new()
	check("INS profile 载入", ins.load_work("res://data/works/ins/"))
	check("INS Clear+City 取城市", ins.worst_terrain_name(["Clear", "City"], ins_tec) == "City")
	check("INS Clear 取开阔地", ins.worst_terrain_name(["Clear"], ins_tec) == "Clear")
	check("INS Clear+Polder 取圩田", ins.worst_terrain_name(["Clear", "Polder"], ins_tec) == "Polder")
	check("INS Clear+Woods 取树林", ins.worst_terrain_name(["Clear", "Woods"], ins_tec) == "Woods")
	check("INS 全格桥不被 Clear 盖掉",
		ins.worst_terrain_name(["Clear", "Full Hex Bridge"], ins_tec) == "Full Hex Bridge")

	var fj_tec: Dictionary = _json("res://data/works/fj/tec.json")
	var fj = load("res://scripts/works/fj/profile.gd").new()
	check("FJ profile 载入", fj.load_work("res://data/works/fj/"))
	check("FJ Open+City 取城市（Dx4 口径）", fj.worst_terrain_name(["Open", "City"], fj_tec) == "City")
	check("FJ Open+Woods 取树林（Dx2 口径）", fj.worst_terrain_name(["Open", "Woods"], fj_tec) == "Woods")
	check("FJ 纯开阔地取 Open", fj.worst_terrain_name(["Open"], fj_tec) == "Open")

	var afb_tec: Dictionary = _json("res://data/works/afb/tec.json")
	var afb := AfbProfile.new()
	check("AFB profile 载入", afb.load_work("res://data/works/afb/"))
	check("AFB Open+City 取城市（Left 2）", afb.worst_terrain_name(["Open", "City"], afb_tec) == "City")
	check("AFB Open+Village 取村庄", afb.worst_terrain_name(["Open", "Village"], afb_tec) == "Village")

	var ros_tec: Dictionary = _json("res://data/works/rostov/tec.json")
	var ros := RostovProfile.new()
	check("ROS profile 载入", ros.load_work("res://data/works/rostov/"))
	check("ROS Open+Hills 取丘陵", ros.worst_terrain_name(["Open", "Hills"], ros_tec) == "Hills")

	# ---------------------------------------------------------------- 小窗布局
	var tip = HexTip.new()
	root.add_child(tip)
	await _settle(2)
	tip.set_content("E42.21", "阿纳姆", "城市")
	await _settle(2)
	check("格号在前", tip._coord_label.text == "E42.21" and tip._row.get_child(0) == tip._coord_label)
	check("地名在后", tip._name_label.text == "阿纳姆" and tip._row.get_child(1) == tip._name_label)
	check("地形行在第二行", tip._terrain_label.text == "城市" and tip._box.get_child(1) == tip._terrain_label)
	var two_line_h: float = tip.size.y
	check("两行比一行高", two_line_h > 0.0)

	tip.set_content("E42.21", "阿纳姆", "")
	await _settle(2)
	check("无地形时收起地形行", not tip._terrain_label.visible)
	check("无地形时小窗变矮", tip.size.y < two_line_h)

	tip.set_content("E42.21", "", "开阔地")
	await _settle(2)
	check("没有地名时只留格号与地形", not tip._name_label.visible and tip._terrain_label.visible)
	check("紧凑：单行内容不留大边距", tip.size.x <= 120.0 and tip.size.y <= 40.0)
	tip.queue_free()
	await _settle(2)

	# ---------------------------------------------------------------- 接到真实盘面
	var a = load("res://main.tscn").instantiate()
	a.work_id = "it-never-snows"
	a.scenario_id = "5.1"
	a.game_mode = "SOLO"
	a.player_side = "allied"
	a.game_seed = 1944
	root.add_child(a)
	await _settle(8)
	var city_hex := ""
	var clear_hex := ""
	for hx in a.state.hexes:
		var names: Array = a.state.terrain_names(hx)
		if city_hex == "" and names.has("City"):
			city_hex = str(hx)
		if clear_hex == "" and names.size() == 1 and names[0] == "Clear" and a.state.hexes[hx].get("playable", false):
			clear_hex = str(hx)
		if city_hex != "" and clear_hex != "":
			break
	if city_hex != "":
		a._set_hex_tip_text(city_hex)
		await _settle(1)
		check("盘面城市格小窗写「城市」", a._hex_tip._terrain_label.text == "城市")
		check("盘面城市格第一行是格号",
			a._hex_tip._coord_label.text == a._hex_tip._coord_label.text.strip_edges() \
			and a._hex_tip._coord_label.text != "")
		a._hide_hex_tip()
		a._on_hex_hovered(city_hex)
		await _settle(1)
		check("悬停不弹小窗（仍然只在点击时弹）", not a._hex_tip.visible)
		a._on_hex_clicked_tip(city_hex)
		await _settle(1)
		check("点击后弹出小窗", a._hex_tip.visible)
		check("点击小窗写地形名", a._hex_tip._terrain_label.text == "城市")
		a._hide_hex_tip()
		await _settle(1)
		check("收起后小窗不可见", not a._hex_tip.visible)
	else:
		check("找到城市格用于端到端断言", false)
	if clear_hex != "":
		a._set_hex_tip_text(clear_hex)
		await _settle(1)
		check("盘面开阔地小窗写「开阔地」", a._hex_tip._terrain_label.text == "开阔地")
	a.queue_free()
	await _settle(2)

	if fails == 0:
		print("ALL PASS")
	else:
		print("FAILS ", fails)
	quit(1 if fails > 0 else 0)
