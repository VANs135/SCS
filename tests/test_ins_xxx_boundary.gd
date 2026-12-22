extends SceneTree

## INS 2.2 The XXX Corps Boundary（格级要素）
##  - 数据：map.json 的 border=="military" 252 格 → 两条 marked line → 从
##    Entry Area A 穿过线格洪泛得走廊 boundary_inside.json（corridor 2042 / lines 252）。
##  - 界内 = 两线之间（含线格）+ 马斯河以北（river_regions.json 的 north_of_maas）；
##    马斯河南岸桥头格（Grave 桥 C.59.6 等）在走廊内，跨马斯河不被边界拦截。
##  - 第 30 军单位（含 2.3 未解放的配属装甲）不得移动/攻击/突袭出界；
##    空降师单位与解放后的配属装甲不受约束；被迫撤退出界只记账、不判罚。
##  - 默认口径：空降师/旅的 DZ/LZ 即使画在界外，第 30 军也可进入/攻击该格。
## 运行：godot --headless --path . --script tests/test_ins_xxx_boundary.gd

const HexGridScript = preload("res://scripts/core/hexgrid.gd")

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _unit_ids(pred: Callable) -> String:
	var f := FileAccess.open("res://data/works/ins/units.json", FileAccess.READ)
	var data = JSON.parse_string(f.get_as_text())
	var pool: Array = data["units"] if data is Dictionary and data.get("units") is Array else data
	for d in pool:
		if not d is Dictionary:
			continue
		if pred.call(d):
			return str(d.get("id", ""))
	return ""


func _run() -> void:
	var s := GameState.new()
	check("ins 5.1 loads", s.load_work("it-never-snows", "5.1"), true)
	s.active_side = "allied"
	s.phase = GameState.Phase.MOVEMENT

	# ---------------- 数据 ----------------
	var data = JSON.parse_string(FileAccess.open(
		"res://data/works/ins/boundary_inside.json", FileAccess.READ).get_as_text())
	check("boundary data loads", data is Dictionary, true)
	var corridor: Array = data.get("corridor", [])
	var lines: Array = data.get("lines", [])
	check("corridor 2042", corridor.size(), 2042)
	check("marks 252", lines.size(), 252)
	check("endpoints line A", str(data["endpoints"]["line_a"][0]), "E_Bot.1.16")
	check("endpoints line A east", str(data["endpoints"]["line_a"][1]), "C.60.15")
	check("endpoints line B", str(data["endpoints"]["line_b"][0]), "E_Bot.1.11")
	check("endpoints line B east", str(data["endpoints"]["line_b"][1]), "D.58.34")
	check("gap filled 2", (data.get("gap_filled", []) as Array).size(), 2)
	check("noise dropped 2", (data.get("dropped_noise", []) as Array).size(), 2)

	var line_set := {}
	for hx in lines:
		line_set[str(hx)] = true
	var not_in_corridor := 0
	for hx in line_set.keys():
		if not (corridor as Array).has(hx):
			not_in_corridor += 1
	check("every marked hex is inside the corridor", not_in_corridor, 0)

	# 走廊与马斯河北在马斯河线 A 端点 C.60.15 重叠 1 格；
	# 走廊 2042 + 马斯河北 4558 - 1 = 6599。
	# 2026-12-22 改从 Entry Area A 洪泛，补回被两线端点直连线切掉的马斯河南岸
	# 桥头格 C.59.6、C.59.7、C.60.10（Grave 桥 C.59.6 是 XXX 军跨马斯河必经）。
	var overlap := 0
	for hx in corridor:
		if s.profile.hex_north_of_maas(str(hx)):
			overlap += 1
	check("corridor and north of Maas overlap at line endpoint", overlap, 1)
	check("C.60.15 is the overlap line endpoint",
		s.profile.hex_north_of_maas("C.60.15") and line_set.has("C.60.15"), true)
	var inside_n := 0
	for hx in s.hexes.keys():
		if s.profile.hex_within_xxx_boundary(str(hx)):
			inside_n += 1
	check("inside total 6599", inside_n, 6599)
	for hx in ["C.59.6", "C.59.7", "C.60.10"]:
		check("%s Maas south-bank hex is inside" % hx,
			s.profile.hex_within_xxx_boundary(hx), true)
	check("C.59.6 is not a marked boundary line hex",
		s.profile.is_xxx_boundary_line("C.59.6"), false)

	check("Entry Area A is inside", s.profile.hex_within_xxx_boundary("E_Bot.1.13"), true)
	check("a marked hex is inside", s.profile.hex_within_xxx_boundary(str(lines[0])), true)
	check("marked hex reports as line", s.profile.is_xxx_boundary_line(str(lines[0])), true)
	check("Entry Area A is not a line hex", s.profile.is_xxx_boundary_line("E_Bot.1.13"), false)
	# 马斯河以北（Nijmegen 一侧）算界内，包括被河面判据误吞的陆地块：
	# A20.03 是瓦尔河南岸、马斯河北岸的陆块；A22.06 是三条海线仍属陆块的格；
	# A49.06 是莱茵河北岸的阿纳姆城区。A22.01 在 2026-12-17 源库更新后六边均为
	# sea_line，已按全水面处理，不再算北岸。
	check("A20.03 is north of Maas", s.profile.hex_north_of_maas("A.20.3"), true)
	check("A20.03 is inside", s.profile.hex_within_xxx_boundary("A.20.3"), true)
	check("A22.06 is north of Maas", s.profile.hex_north_of_maas("A.22.6"), true)
	check("A22.06 is inside", s.profile.hex_within_xxx_boundary("A.22.6"), true)
	check("A22.01 is full water after map DB update", s.profile.hex_north_of_maas("A.22.1"), false)
	check("A22.01 is outside after map DB update", s.profile.hex_within_xxx_boundary("A.22.1"), false)
	check("A49.06 is north of Maas", s.profile.hex_north_of_maas("A.49.6"), true)
	check("A49.06 is inside", s.profile.hex_within_xxx_boundary("A.49.6"), true)
	# 马斯河以北（Nijmegen 一侧）算界内
	var north_hx := ""
	for hx in s.hexes.keys():
		if s.profile.hex_north_of_maas(str(hx)) and s.hexes[hx].get("playable"):
			north_hx = str(hx)
			break
	check("north of Maas is inside", s.profile.hex_within_xxx_boundary(north_hx), true)

	# ---------------- 找一对「界内 ↔ 界外」相邻空格 ----------------
	var in_hex := ""
	var out_hex := ""
	for hx in corridor:
		var h := str(hx)
		if not s.hexes.has(h) or not s.hexes[h].get("playable"):
			continue
		if not s.hex_units(h).is_empty():
			continue
		for nb in s._nb_list.get(h, []):
			var n := str(nb)
			if not s.hexes.has(n) or not s.hexes[n].get("playable"):
				continue
			if s.profile.hex_within_xxx_boundary(n):
				continue
			if not s.hex_units(n).is_empty():
				continue
			in_hex = h
			out_hex = n
			break
		if in_hex != "":
			break
	check("found an inside/outside hex pair", in_hex != "" and out_hex != "", true)

	# ---------------- 2.2：移动门禁 ----------------
	var xxx_uid := _unit_ids(func(d): return (d.get("capabilities", []) as Array).has("xxx_corps_boundary") \
		and not str(d.get("division", "")).begins_with("attached to") \
		and not (d.get("capabilities", []) as Array).has("assigned_to_us_airborne") \
		and not str(d.get("formation", "")).contains("Abn"))
	check("a XXX Corps unit is available", xxx_uid != "", true)
	if xxx_uid != "" and in_hex != "":
		s._place_unit(xxx_uid, in_hex, false)
		s.unit_state[xxx_uid]["hex"] = in_hex
		s.unit_state[xxx_uid]["mp_spent"] = 0.0
		check("the placed unit is bound", s.profile.unit_bound_by_xxx_boundary(s, xxx_uid), true)
		var df: Dictionary = s.walk_field(xxx_uid).get("dist", {})
		check("XXX Corps reaches its own inside hex", df.has(in_hex), true)
		check("XXX Corps cannot step outside", df.has(out_hex), false)
		check("XXX Corps cannot step across boundary mid-path",
			s.profile.move_step_allowed(s, xxx_uid, in_hex, out_hex), false)
		check("XXX Corps may step from outside back inside",
			s.profile.move_step_allowed(s, xxx_uid, out_hex, in_hex), true)
		check("move reason names the boundary",
			s.profile.move_block_reason(s, xxx_uid, out_hex) != "", true)
		check("move inside is allowed",
			s.profile.move_block_reason(s, xxx_uid, in_hex), "")

	# 2.2：马斯河南岸边界只挡东西向越线，不挡向北经 Grave 桥跨马斯河。
	if xxx_uid != "":
		s._place_unit(xxx_uid, "C.58.5", false)
		s.unit_state[xxx_uid]["hex"] = "C.58.5"
		s.unit_state[xxx_uid]["mp_spent"] = 0.0
		check("XXX can step to Grave south approach C.59.6",
			s.profile.move_step_allowed(s, xxx_uid, "C.58.5", "C.59.6"), true)
		check("XXX can stop at Grave south approach C.59.6",
			s.profile.move_block_reason(s, xxx_uid, "C.59.6"), "")
		check("from C.59.5 XXX can step to C.59.6",
			s.profile.move_step_allowed(s, xxx_uid, "C.59.5", "C.59.6"), true)
		check("XXX can enter Grave bridge C.60.5",
			s.profile.move_step_allowed(s, xxx_uid, "C.59.6", "C.60.5"), true)
		check("XXX can cross Grave bridge to north bank C.61.5",
			s.profile.move_step_allowed(s, xxx_uid, "C.60.5", "C.61.5"), true)
		# 5.1 开局 Grave 桥是 prepared；德军已决定不炸后状态变 gone（入口挡停才放开）。
		for b in s.bridges:
			if str(b.get("id", "")) == "C60.05":
				b["status"] = "gone"
		var grave_dist: Dictionary = s.walk_field(xxx_uid).get("dist", {})
		check("Grave bridge north bank C.61.5 reachable from corridor",
			grave_dist.has("C.61.5"), true)
		check("Grave north-bank unit is not blocked by boundary",
			s.profile.move_block_reason(s, xxx_uid, "C.61.5"), "")

	# 马斯河以北的陆地块是界内：攻击/突袭门禁也不应拦。
	if xxx_uid != "":
		check("XXX may attack A20.03 north of Maas",
			s.profile.attack_block_reason(s, xxx_uid, "A.20.3"), "")
		check("XXX may attack A49.06 north of Maas",
			s.profile.attack_block_reason(s, xxx_uid, "A.49.6"), "")

	# ---------------- 2.2：空降师单位不受约束 ----------------
	var abn_uid := _unit_ids(func(d): return str(d.get("division", "")) == "82nd US Airborne Division")
	check("a US airborne unit is available", abn_uid != "", true)
	if abn_uid != "" and in_hex != "":
		s._place_unit(abn_uid, in_hex, false)
		s.unit_state[abn_uid]["hex"] = in_hex
		s.unit_state[abn_uid]["mp_spent"] = 0.0
		check("airborne is not bound", s.profile.unit_bound_by_xxx_boundary(s, abn_uid), false)
		check("airborne may cross the boundary",
			s.profile.move_block_reason(s, abn_uid, out_hex), "")

	# ---------------- 2.3 配属装甲：解放前受约束，解放后豁免 ----------------
	var armor_uid := _unit_ids(func(d):
		return (d.get("capabilities", []) as Array).has("assigned_to_us_airborne"))
	check("an assigned armour battalion is available", armor_uid != "", true)
	if armor_uid != "":
		s._place_unit(armor_uid, in_hex, false)
		var div := str(s.unit_def(armor_uid).get("division", ""))
		check("assigned armour is bound before release",
			s.profile.unit_bound_by_xxx_boundary(s, armor_uid), true)
		s.released_divisions[div] = true
		check("assigned armour is free after release",
			s.profile.unit_bound_by_xxx_boundary(s, armor_uid), false)
		s.released_divisions.erase(div)

	# ---------------- 2.2：攻击/突袭门禁 ----------------
	var ger_uid := _unit_ids(func(d): return str(d.get("side", "")) == "german")
	check("a German unit is available", ger_uid != "", true)
	if xxx_uid != "" and ger_uid != "" and out_hex != "":
		s._place_unit(ger_uid, out_hex, false)
		s.unit_state[ger_uid]["hex"] = out_hex
		s.phase = GameState.Phase.COMBAT
		s.unit_state[xxx_uid]["hex"] = in_hex
		s.unit_state[xxx_uid]["mp_spent"] = 0.0
		check("XXX Corps may not attack outside",
			s.can_attack_from(xxx_uid, out_hex), false)
		check("attack reason names the boundary",
			s.profile.attack_block_reason(s, xxx_uid, out_hex) != "", true)
		if abn_uid != "":
			s.unit_state[abn_uid]["hex"] = in_hex
			check("airborne may attack outside", s.can_attack_from(abn_uid, out_hex), true)
		check("overrun outside is rejected",
			str(s.resolve_overrun(xxx_uid, out_hex).get("reason", "")).contains("边界"), true)

	# ---------------- 2.2：撤退出界只记账 ----------------
		check("nothing stranded before the retreat",
			s.profile.boundary_stranded_units(s).size(), 0)
		s.unit_state[xxx_uid]["hex"] = out_hex
		s.profile.on_unit_retreated(s, xxx_uid)
		check("retreat outside is recorded", s.boundary_stranded.has(xxx_uid), true)
		check("stranded list has the unit", s.profile.boundary_stranded_units(s).size(), 1)
		check("retreat is not punished", s.is_alive(xxx_uid), true)
		s.unit_state[xxx_uid]["hex"] = in_hex
		s.profile.on_unit_path_entered(s, xxx_uid, [in_hex])
		check("moving back inside clears the record",
			s.boundary_stranded.has(xxx_uid), false)
		if abn_uid != "":
			s.unit_state[abn_uid]["hex"] = out_hex
			s.profile.on_unit_retreated(s, abn_uid)
			check("airborne retreat outside is not recorded",
				s.boundary_stranded.has(abn_uid), false)

	# ---------------- 2.2 默认口径：空降师 DZ/LZ 在界外的例外 ----------------
	var s12 := GameState.new()
	check("ins 5.12 loads for DZ boundary exception",
		s12.load_work("it-never-snows", "5.12"), true)
	var has59 := false
	var has60 := false
	var has58 := false
	for m in s12.dz_markers:
		if str(m.get("division", "")) != "101st US Airborne Division":
			continue
		var mhx := str(m.get("hex", ""))
		has59 = has59 or mhx == "E_Top.59.30"
		has60 = has60 or mhx == "E_Top.60.31"
		has58 = has58 or mhx == "E_Top.58.31"
	check("101st historical DZ/LZ hexes are present", [has59, has60, has58], [true, true, true])
	check("101st division LZ/DZ is outside the XXX boundary",
		s12.profile.hex_within_xxx_boundary("E_Top.59.30"), false)
	check("outside airborne LZ/DZ is allowed for XXX",
		s12.profile.xxx_corps_hex_allowed(s12, "E_Top.59.30"), true)
	check("outside airborne regimental DZs are allowed for XXX",
		[s12.profile.xxx_corps_hex_allowed(s12, "E_Top.60.31"),
		s12.profile.xxx_corps_hex_allowed(s12, "E_Top.58.31")], [true, true])
	check("outside non-DZ stays blocked",
		s12.profile.xxx_corps_hex_allowed(s12, "E_Top.59.31"), false)
	if xxx_uid != "" and s12.hexes.has("E_Top.60.30"):
		s12._place_unit(xxx_uid, "E_Top.60.30", false)
		s12.unit_state[xxx_uid]["hex"] = "E_Top.60.30"
		s12.unit_state[xxx_uid]["mp_spent"] = 0.0
		check("XXX may step into outside airborne LZ/DZ",
			s12.profile.move_step_allowed(s12, xxx_uid, "E_Top.60.30", "E_Top.59.30"), true)
		check("XXX may end move on outside airborne LZ/DZ",
			s12.profile.move_block_reason(s12, xxx_uid, "E_Top.59.30"), "")
		check("XXX still may not stop on outside non-DZ",
			s12.profile.move_block_reason(s12, xxx_uid, "E_Top.59.31") != "", true)
		check("XXX may attack into outside airborne LZ/DZ",
			s12.profile.attack_block_reason(s12, xxx_uid, "E_Top.59.30"), "")
		check("XXX still may not attack outside non-DZ",
			s12.profile.attack_block_reason(s12, xxx_uid, "E_Top.59.31") != "", true)
	var armor101 := _unit_ids(func(d):
		return (d.get("capabilities", []) as Array).has("assigned_to_us_airborne") \
			and str(d.get("division", "")).contains("101st"))
	check("101st assigned armour is available", armor101 != "", true)
	if armor101 != "" and s12.hexes.has("E_Top.60.30"):
		var a_div := str(s12.unit_def(armor101).get("division", ""))
		s12.released_divisions.erase(a_div)
		s12._place_unit(armor101, "E_Top.60.30", false)
		s12.unit_state[armor101]["hex"] = "E_Top.60.30"
		s12.unit_state[armor101]["mp_spent"] = 0.0
		check("assigned armour may step into outside LZ/DZ",
			s12.profile.move_step_allowed(s12, armor101, "E_Top.60.30", "E_Top.59.30"), true)
		s12.profile.on_unit_path_entered(s12, armor101,
			["E_Top.60.30", "E_Top.59.30"])
		check("assigned armour releases by passing outside LZ/DZ",
			s12.released_divisions.has(a_div), true)

	print("FAILS=", fails)
	quit(1 if fails > 0 else 0)
