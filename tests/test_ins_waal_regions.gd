extends SceneTree

## INS-1.11 / INS-2.2 河道分岸：
##  - 用户的河线端点（马斯河 C.51.35–D.50.1，瓦尔河 A.12.35–B.39.0）落到
##    `data/works/ins/river_regions.json`：map.json 里 >=2 条 sea_line 边的格
##    算水面，其余分块成 8 片陆区，整区按端点连线归岸。
##  - 1.11：盟军空袭只能打瓦尔河以南，德军只能打以北。
##  - 2.2：马斯河以北全算 XXX Corps Boundary 界内（谓词备好，2.2 本体待边界线）。
## 运行：godot --headless --path . --script tests/test_ins_waal_regions.gd

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var s := GameState.new()
	check("ins 5.1 loads", s.load_work("it-never-snows", "5.1"), true)
	var p = s.profile

	# ---------------- 数据面：两片岸集 ----------------
	var f := FileAccess.open("res://data/works/ins/river_regions.json", FileAccess.READ)
	check("river_regions.json exists", f != null, true)
	if f == null:
		_finish()
		return
	var data = JSON.parse_string(f.get_as_text())
	check("river_regions parses", data is Dictionary, true)
	var north_maas: Array = data.get("north_of_maas", [])
	var north_waal: Array = data.get("north_of_waal", [])
	check("north of Maas hex count", north_maas.size(), 4558)
	check("north of Waal hex count", north_waal.size(), 2528)
	check("endpoints recorded", data.get("endpoints", {}).get("waal", []), ["A.12.35", "B.39.0"])
	check("rhine course recorded", data.get("rhine_course", []), ["A.24.35", "B.38.18"])

	# 瓦尔河以北是马斯河以北的子集（瓦尔河在马斯河更北）
	var maas_set := {}
	for hx in north_maas:
		maas_set[str(hx)] = true
	var subset := true
	for hx in north_waal:
		if not maas_set.has(str(hx)):
			subset = false
			break
	check("north of Waal is inside north of Maas", subset, true)

	# ---------------- 瓦尔河两岸 ----------------
	# 北岸(蓝/A.32.11 与 A.50.21、B.52.14)：Lent / Didam / Groesbeek 一侧
	check("A.50.21 north of Waal", p.hex_north_of_waal("A.50.21"), true)
	check("A.32.11 north of Waal", p.hex_north_of_waal("A.32.11"), true)
	check("B.52.14 north of Waal", p.hex_north_of_waal("B.52.14"), true)
	# 南岸(奈梅亨 / 德国 / 埃因霍温 / XXX Corps 出发区)
	check("A.8.16 (Nijmegen) south of Waal", p.hex_north_of_waal("A.8.16"), false)
	check("B.17.14 (Germany) south of Waal", p.hex_north_of_waal("B.17.14"), false)
	check("D.34.33 (XXX Corps) south of Waal", p.hex_north_of_waal("D.34.33"), false)
	check("C.5.17 south of Waal", p.hex_north_of_waal("C.5.17"), false)
	check("E_Bot.28.17 south of Waal", p.hex_north_of_waal("E_Bot.28.17"), false)

	# ---------------- 马斯河两岸 ----------------
	check("A.8.16 north of Maas", p.hex_north_of_maas("A.8.16"), true)
	check("B.17.14 north of Maas", p.hex_north_of_maas("B.17.14"), true)
	check("B.52.14 north of Maas", p.hex_north_of_maas("B.52.14"), true)
	check("D.34.33 south of Maas", p.hex_north_of_maas("D.34.33"), false)
	check("C.5.17 south of Maas", p.hex_north_of_maas("C.5.17"), false)
	check("E_Bot.28.17 south of Maas", p.hex_north_of_maas("E_Bot.28.17"), false)

	# 水面格不属于任何一岸
	check("D.50.1 is water (Maas mouth)", p.hex_north_of_maas("D.50.1"), false)
	check("A.13.35 is water (Waal mouth)", p.hex_north_of_waal("A.13.35"), false)
	check("river hex is not north of Waal", p.hex_north_of_waal("D.50.1"), false)

	# ---------------- 全格桥格：只算它所跨那条河的北岸（拥有者裁决） ----------------
	# 马斯河桥：以北马斯河、仍以瓦尔河以南
	for hx in ["C.60.5", "C.61.17"]:
		check("%s Maas bridge north of Maas" % hx, p.hex_north_of_maas(hx), true)
		check("%s Maas bridge south of Waal" % hx, p.hex_north_of_waal(hx), false)
	# 瓦尔河桥：瓦尔河以北
	for hx in ["B.22.34", "B.23.33"]:
		check("%s Waal bridge north of Waal" % hx, p.hex_north_of_waal(hx), true)
	# 莱茵河桥（Arnhem）：不跨前两条河，按位置判，两河以北
	for hx in ["A.44.11", "A.48.5", "A.49.7"]:
		check("%s Rhine bridge north of Maas" % hx, p.hex_north_of_maas(hx), true)
		check("%s Rhine bridge north of Waal" % hx, p.hex_north_of_waal(hx), true)
	check("bridge_rivers recorded", data.get("bridge_rivers", {}).get("C.60.5", ""), "maas")

	# ---------------- 下莱茵河（Nederrijn）北岸集：INS-5.5 / INS-5.9 ----------------
	var north_rhine: Array = data.get("north_of_rhine", [])
	check("north of Rhine hex count", north_rhine.size(), 916)
	check("A.45.14 (Oosterbeek) north of Rhine", p.hex_north_of_rhine("A.45.14"), true)
	check("A.43.13 (Driel side) south of Rhine", p.hex_north_of_rhine("A.43.13"), false)
	check("A.44.12 north-bank pocket included", p.hex_north_of_rhine("A.44.12"), true)
	check("A.44.13 river hex not north of Rhine", p.hex_north_of_rhine("A.44.13"), false)
	for hx in ["A.44.11", "A.48.5", "A.49.7"]:
		check("%s Rhine bridge north of Rhine" % hx, p.hex_north_of_rhine(hx), true)

	# ---------------- 1.11 空袭分岸 ----------------
	check("allied strike allowed south of Waal", p.air_strike_allowed("allied", "A.8.16"), true)
	check("allied strike refused north of Waal", p.air_strike_allowed("allied", "A.32.11"), false)
	check("german strike allowed north of Waal", p.air_strike_allowed("german", "A.32.11"), true)
	check("german strike refused south of Waal", p.air_strike_allowed("german", "A.8.16"), false)

	# 1.11 + 桥格裁决：马斯河桥在瓦尔河以南 → 盟军可炸、德军不可；奈梅亨桥在瓦尔河上算北岸 → 反之
	check("allied strike allowed on Grave bridge", p.air_strike_allowed("allied", "C.60.5"), true)
	check("german strike refused on Grave bridge", p.air_strike_allowed("german", "C.60.5"), false)
	check("allied strike allowed on Ravenstein bridge", p.air_strike_allowed("allied", "C.61.17"), true)
	check("german strike refused on Ravenstein bridge", p.air_strike_allowed("german", "C.61.17"), false)
	check("allied strike refused on Nijmegen bridge", p.air_strike_allowed("allied", "B.22.34"), false)
	check("german strike allowed on Nijmegen bridge", p.air_strike_allowed("german", "B.22.34"), true)

	# 水面格不算北岸：盟军按「南岸」放行、德军按「北岸」拒绝（水面本来也放不了算子）
	check("water hex reads as south bank for allied", p.air_strike_allowed("allied", "A.13.35"), true)
	check("water hex is not north of Waal for german", p.air_strike_allowed("german", "A.13.35"), false)

	# ---------------- 剧本内既有空袭目标都还合法 ----------------
	# 5.1 开局的德军单位都应落在南岸（盟军可炸），不能因为分岸整批失效
	var german_on_map := 0
	var german_south := 0
	for uid in s.unit_state:
		if not s.is_alive(uid) or s.unit_side(uid) != "german":
			continue
		var hx := str(s.unit_state[uid]["hex"])
		if hx == "" or not s.hexes.has(hx):
			continue
		german_on_map += 1
		if p.air_strike_allowed("allied", hx):
			german_south += 1
	check("5.1 has German units on map", german_on_map > 0, true)
	check("some German units are valid Allied air targets", german_south > 0, true)

	_finish()


func _finish() -> void:
	print("")
	if fails == 0:
		print("ALL PASS")
		quit(0)
	else:
		print("FAILURES: ", fails)
		quit(1)
