extends SceneTree

## INS 2.1g / 2.1h / 2.3：
##  - 2.1g 弹药点：1 个空投/滑翔点换 1 点炮兵弹药；距离掷 2d6 求和（不除 2）、
##    不掷损失骰；落点按「正常移动能不能走到」比远近，友近进该师弹药池、
##    敌近丢弃、等距掷币；不论成败点数照扣。
##  - 2.1h Pilot：1ABN 第一次动用滑翔点时 7 枚 Pilot 免费到场（只给一次），
##    且不进点名册（不花点数）。
##  - 2.3 装甲营：配属美空降师的营解放前不能攻击/突袭；任一单位经过本师
##    DZ/LZ 即全营解放；解放后须留在本师空降单位 10 格内才可攻击，且不能
##    朝更远位置移动。
## 运行：godot --headless --path . --script tests/test_ins_ammo_pilot_armor.gd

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


func _find_def(cap: String) -> Dictionary:
	var f := FileAccess.open("res://data/works/ins/units.json", FileAccess.READ)
	var data = JSON.parse_string(f.get_as_text())
	var pool: Array = data["units"] if data is Dictionary and data.get("units") is Array else data
	for d in pool:
		if d is Dictionary and (d.get("capabilities", []) as Array).has(cap):
			return d
	return {}


func _marker(s, id: String) -> Dictionary:
	for m in s.dz_markers:
		if str(m.get("id", "")) == id:
			return m
	return {}


func _hex_at_distance(s, from_hx: String, want: int) -> String:
	for hx in s.hexes:
		var h := str(hx)
		if HexGridScript.distance(from_hx, h) == want:
			return h
	return ""


func _run() -> void:
	var s := GameState.new()
	check("ins 5.1 loads", s.load_work("it-never-snows", "5.1"), true)
	s.dz_place_historical()
	check("markers placed historically", s.dz_placed_count() > 0, true)
	s.active_side = "allied"
	s.phase = GameState.Phase.AIR_DROP

	# ---------------- 2.1g：散落距离是 2d6 求和，不除 2 ----------------
	var m := _marker(s, "1ABN-DIV")
	var dz := str(m.get("hex", ""))
	check("1ABN-DIV has a hex", dz != "", true)
	var far := s.profile.air_drop_ammo_scatter(s, dz, 3, 7)
	check("ammo scatter ok", bool(far.get("ok", false)), true)
	var far_hx := str(far.get("landing", ""))
	check("ammo scatter 7 steps lands 7 hexes out",
		HexGridScript.distance(dz, far_hx), 7 if not bool(far.get("off_map", false)) else 0)

	# ---------------- 2.1g：友军更近 -> 进该师弹药池 ----------------
	s.air_points = {"airDrop": 4, "glider": 4}
	s.air_spent = {"airDrop": 0, "glider": 0}
	var before := int(s.ammo.get("AMMO-1ABN", 0))
	var landing := ""
	var dir := 1
	for d in range(1, 7):
		var sc := s.profile.air_drop_ammo_scatter(s, dz, d, 3)
		if not bool(sc.get("ok", false)) or bool(sc.get("off_map", false)):
			continue
		var hx := str(sc.get("landing", ""))
		if hx == "" or not s.hexes.has(hx):
			continue
		if not s.hex_units_side(hx, "german").is_empty():
			continue
		landing = hx
		dir = d
		break
	check("found a clean landing hex", landing != "", true)
	var friend := _find_def("")
	var ally := ""
	for uid in s.unit_defs:
		var ud: Dictionary = s.unit_def(uid)
		if str(ud.get("division", "")) == "1st British Airborne Division" \
				and not (ud.get("capabilities", []) as Array).has("pilot_free_arrival"):
			ally = str(uid)
			break
	check("found a 1ABN unit to place", ally != "", true)
	s._place_unit(ally, landing, false)
	var res := s.airdrop_ammo_point("airDrop", "1ABN-DIV", dir, 1, 2)
	check("ammo point dropped", bool(res.get("ok", false)), true)
	check("ammo point not lost", bool(res.get("lost", true)), false)
	check("ammo point pool is 1ABN", str(res.get("pool", "")), "AMMO-1ABN")
	check("ammo point adds 1 to pool", int(s.ammo.get("AMMO-1ABN", 0)), before + 1)
	check("ammo point spends one air drop point", int(s.air_spent.get("airDrop", 0)), 1)
	check("ammo point spent but glider untouched", int(s.air_spent.get("glider", 0)), 0)

	# ---------------- 2.1g：敌方更近 -> 丢弃，点数照扣 ----------------
	var german := ""
	for uid in s.unit_defs:
		if str(s.unit_def(uid).get("side", "")) == "german":
			german = str(uid)
			break
	check("found a german unit def", german != "", true)
	var next_sc := s.profile.air_drop_ammo_scatter(s, dz, 5, 12)
	var lost_hx := str(next_sc.get("landing", ""))
	var lost_res := {}
	if lost_hx != "" and s.hexes.has(lost_hx) and not bool(next_sc.get("off_map", false)):
		s._place_unit(german, lost_hx, false)
		var before2 := int(s.ammo.get("AMMO-1ABN", 0))
		lost_res = s.airdrop_ammo_point("airDrop", "1ABN-DIV", 5, 6, 6)
		check("enemy-near point is ok but lost", bool(lost_res.get("lost", false)), true)
		check("lost point gives no ammo", int(s.ammo.get("AMMO-1ABN", 0)), before2)
		check("lost point still spends a point", int(s.air_spent.get("airDrop", 0)), 2)
	else:
		print("SKIP  enemy-near case (scatter went off map)")

	# ---------------- 2.1f：弹药点只能投在本师滑翔 DZ/LZ ----------------
	var bad := s.airdrop_ammo_point("airDrop", "1ABN-1PARA", 1, 1, 1)
	check("ammo point rejected on a para DZ", bool(bad.get("ok", true)), false)

	# ---------------- 2.1h：Pilot 不进点名册 ----------------
	var roster := s.airdrop_roster()
	var pilots_in_roster := 0
	for row in roster:
		if str(s.unit_def(str(row.get("uid", ""))).get("capabilities", [])).contains("pilot_free_arrival"):
			pilots_in_roster += 1
	check("pilots are not in the drop roster", pilots_in_roster, 0)

	# ---------------- 2.1h：滑翔点用在弹药点上也算动用，Pilot 免费到场 ----------------
	var s2 := GameState.new()
	check("ins 5.1 loads (second state)", s2.load_work("it-never-snows", "5.1"), true)
	s2.dz_place_historical()
	s2.air_points = {"airDrop": 4, "glider": 4}
	s2.air_spent = {"airDrop": 0, "glider": 0}
	var ammo_res := s2.airdrop_ammo_point("glider", "1ABN-DIV", 1, 1, 1)
	check("glider ammo drop ok", bool(ammo_res.get("ok", false)), true)
	check("glider ammo drop brings the 7 pilots",
		(ammo_res.get("pilots", []) as Array).size(), 7)
	check("pilot freebie is once per scenario",
		(s2.profile.on_glider_landed(s2, "1ABN-DIV") as Dictionary).size(), 0)
	# 2.1h：到场后由玩家自己放（待放清单）；这里直接走兜底把 7 枚摆到 LZ 或邻格再核。
	check("pilot arrives as a pending pick", bool(ammo_res.get("pilot_pending", false)), true)
	check("7 pilots pending", (s2.airdrop_pilot_pending().get("uids", []) as Array).size(), 7)
	check("pilot pending auto-places 7", s2.airdrop_mod.airdrop_pilot_auto(), 7)
	check("pilot pending cleared", s2.airdrop_pilot_pending().is_empty(), true)
	var alive_pilots := 0
	var lz := ""
	for mk in s2.dz_markers:
		if str(mk.get("id", "")) == "1ABN-DIV":
			lz = str(mk.get("hex", ""))
	for uid in s2.unit_defs:
		if not (s2.unit_def(str(uid)).get("capabilities", []) as Array).has("pilot_free_arrival"):
			continue
		if not s2.is_alive(uid):
			continue
		alive_pilots += 1
		check("pilot %s lands on the LZ or beside it" % str(uid),
			HexGridScript.distance(lz, str(s2.unit_state[uid]["hex"])) <= 1, true)
	check("7 pilots on map", alive_pilots, 7)

	# ---------------- 2.3：装甲营解放前不能打 ----------------
	var armor := _find_def("assigned_to_us_airborne")
	var a_uid := str(armor.get("id", ""))
	check("found an assigned armor battalion", a_uid != "", true)
	var a_div := str(armor.get("division", ""))
	var some_hex := str(s.hexes.keys()[0])
	for hx in s.hexes:
		if not s.is_enclosed_hex(str(hx)) and s.stack_count(str(hx), "allied") == 0:
			some_hex = str(hx)
			break
	s._place_unit(a_uid, some_hex, false)
	check("armor cannot attack before release", s.profile.unit_may_attack(s, a_uid), false)
	var ov := s.resolve_overrun(a_uid, some_hex)
	check("armor cannot overrun before release", bool(ov.get("ok", true)), false)

	# ---------------- 2.3：经过本师 DZ 即解放 ----------------
	var own_dz := ""
	for mk in s.dz_markers:
		var md := str(mk.get("division", ""))
		var hx := str(mk.get("hex", ""))
		if md != "" and hx != "" and a_div.contains(md):
			own_dz = hx
			break
	check("armor division has a DZ", own_dz != "", true)
	s.profile.on_unit_path_entered(s, a_uid, [some_hex, own_dz])
	check("armor released after crossing its DZ", s.released_divisions.has(a_div), true)
	check("armor may attack after release", s.profile.unit_may_attack(s, a_uid), true)
	var siblings := 0
	for uid in s.unit_defs:
		var d: Dictionary = s.unit_def(uid)
		if not (d.get("capabilities", []) as Array).has("assigned_to_us_airborne"):
			continue
		if str(d.get("division", "")) != a_div:
			continue
		siblings += 1
		s._place_unit(str(uid), some_hex, false)
		if not s.profile.unit_may_attack(s, str(uid)):
			siblings = -100
	check("whole battalion released together", siblings >= 3, true)

	# ---------------- 2.3：10 格拴绳 ----------------
	var anchor := ""
	for uid in s.unit_defs:
		var d2: Dictionary = s.unit_def(uid)
		if str(d2.get("division", "")) == "82nd US Airborne Division" \
				and str(d2.get("airborne_mode", "")) == "parachute":
			anchor = _hex_at_distance(s, own_dz, 3)
			s._place_unit(str(uid), anchor, false)
			break
	check("found an airborne unit to anchor on", anchor != "", true)
	var far20 := _hex_at_distance(s, anchor, 20)
	var mid12 := _hex_at_distance(s, anchor, 12)
	var near8 := _hex_at_distance(s, anchor, 8)
	var away24 := _hex_at_distance(s, anchor, 24)
	check("map has hexes at 8/12/20", far20 != "" and mid12 != "" and near8 != "", true)
	check("armor division is the 82nd one", a_div.contains("82nd"), true)
	s._place_unit(a_uid, far20, false)
	check("released armor outside 10 hexes cannot attack",
		s.profile.unit_may_attack(s, a_uid), false)
	s._place_unit(a_uid, near8, false)
	check("released armor within 10 hexes may attack",
		s.profile.unit_may_attack(s, a_uid), true)
	s._place_unit(a_uid, far20, false)
	check("leash blocks moving away",
		s.profile.move_block_reason(s, a_uid, away24), "配属装甲营须在本师空降单位 10 格内")
	check("leash allows moving closer", s.profile.move_block_reason(s, a_uid, mid12), "")
	check("leash allows inside 10 hexes", s.profile.move_block_reason(s, a_uid, near8), "")

	# 2.3「their division's airborne units」：锚点按 _is_airborne 口径取，
	# 配属装甲营自己不算锚点（否则 10 格拴绳永远成立）。
	check("armor is not its own anchor", s.profile._is_airborne(armor), false)
	var para_uid := ""
	for uid in s.unit_defs:
		var d3: Dictionary = s.unit_def(uid)
		if str(d3.get("division", "")) == "82nd US Airborne Division":
			para_uid = str(uid)
			break
	check("found an 82nd unit", para_uid != "", true)
	check("division unit counts as an airborne anchor",
		s.profile._is_airborne(s.unit_def(para_uid)), true)

	# 波兰旅没有炮兵、也没有弹药标记，所以不给池，也不并进 1ABN。
	check("Polish has no ammo pool",
		s.profile.ammo_pool_for_division("1st Polish Airborne Brigade"), "")
	check("no Polish pool is created",
		s.profile.initial_ammo({}).has("AMMO-POL"), false)

	# ---------------- 2.3：进击也受 10 格拴绳 ----------------
	var tgt_far := ""
	for nb in HexGridScript.neighbors(far20):
		if s.hex_units(nb).is_empty() \
				and HexGridScript.distance(anchor, nb) > HexGridScript.distance(anchor, far20):
			tgt_far = nb
			break
	check("found an adjacent hex further from the anchor", tgt_far != "", true)
	var before_hex := str(s.unit_state[a_uid]["hex"])
	s.advance_after_combat(tgt_far, [a_uid], 1, false, {})
	check("advance blocked by the 10-hex leash", str(s.unit_state[a_uid]["hex"]), before_hex)
	s._place_unit(a_uid, mid12, false)
	var tgt_ok := ""
	for nb in HexGridScript.neighbors(mid12):
		if s.hex_units(nb).is_empty() and HexGridScript.distance(anchor, nb) < 12:
			tgt_ok = nb
			break
	check("found an adjacent hex closer to the anchor", tgt_ok != "", true)
	s.advance_after_combat(tgt_ok, [a_uid], 1, false, {})
	check("advance allowed when moving closer", str(s.unit_state[a_uid]["hex"]), tgt_ok)
	var route := []
	for target in s.hexes:
		if HexGridScript.distance(anchor, target) != 10 or not s.hex_units(target).is_empty():
			continue
		for last in HexGridScript.neighbors(target):
			if HexGridScript.distance(anchor, last) != 11 or not s.hex_units(last).is_empty():
				continue
			if not s.can_enter_for_zoc(a_uid, target, last):
				continue
			for origin in HexGridScript.neighbors(target):
				if HexGridScript.distance(anchor, origin) == 9 and s.hex_units(origin).is_empty() \
						and s.can_enter_for_zoc(a_uid, origin, target):
					route = [origin, target, last]
					break
			if not route.is_empty():
				break
		if not route.is_empty():
			break
	check("found a route across the 10-hex boundary", route.size(), 3)
	if route.size() == 3:
		s.unit_defs[a_uid]["exploit"] = true
		s._place_unit(a_uid, route[0], false)
		check("the armor can normally advance multiple hexes", s.can_advance_multiple(a_uid), true)
		s.advance_after_combat(route[1], [a_uid], 2, false, {a_uid: [route[2]]})
		check("the second advance step cannot leave the 10-hex boundary",
			str(s.unit_state[a_uid]["hex"]), route[1])

	print("TOTAL FAIL=", fails)
	quit(1 if fails > 0 else 0)
