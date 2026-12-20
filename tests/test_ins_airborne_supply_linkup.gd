extends SceneTree

## INS 1.8a / 2.2 / 2.3 回归：
##  - 82/101 空降师只认自己的 Glider & Div Troops LZ/DZ（不读团级 DZ）；
##  - 1 空降师静态名单精确匹配 "1 Abn Div"，不被 "101 Abn Div" 串台；
##  - 波兰旅回退只读各师 LZ/DZ（及自己的旅 DZ），不读团级 DZ；
##  - 1.8a 会师：未解放配属装甲仍属 XXX 军可触发；解放后不触发。
## 运行：godot --headless --path . --script tests/test_ins_airborne_supply_linkup.gd

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _def(s, uid: String) -> Dictionary:
	return s.unit_def(uid)


func _unit_with_cap(s, cap: String, prefix_uid := "") -> String:
	for uid in s.unit_defs:
		var d: Dictionary = s.unit_def(str(uid))
		if not (d.get("capabilities", []) as Array).has(cap):
			continue
		if prefix_uid != "" and not str(uid).begins_with(prefix_uid):
			continue
		return str(uid)
	return ""


func _run() -> void:
	# 1) 5.12：101 师唯一补给源是 101-DIV LZ/DZ，被德军控制即断补。
	var s12 := GameState.new()
	check("5.12 loads", s12.load_work("it-never-snows", "5.12"), true)
	var a12 := "INS-0448"
	check("5.12 anchor unit exists", s12.unit_defs.has(a12), true)
	var dzs12: Array = s12.profile._airborne_dzs_for(_def(s12, a12), s12)
	check("5.12 101st has only its division LZ/DZ", dzs12, ["E_Top.59.30"])
	s12._place_unit(a12, "E_Top.41.20", false)
	s12.invalidate_zoc()
	check("5.12 101st supplied before LZ/DZ capture",
		s12.profile.unit_in_supply(s12, a12), true)
	s12.set_control("E_Top.59.30", "german")
	s12.invalidate_zoc()
	check("5.12 101st OOS after its LZ/DZ is German-held",
		s12.profile.unit_in_supply(s12, a12), false)

	# 2) 5.4：1ABN 静态名单只含自己的 A.48.22，不串到 101 师 E_Top.59.30。
	var s4 := GameState.new()
	check("5.4 loads", s4.load_work("it-never-snows", "5.4"), true)
	var a4 := ""
	for uid in s4.unit_defs:
		var d4: Dictionary = s4.unit_def(str(uid))
		if str(d4.get("division", "")) == "1st British Airborne Division":
			a4 = str(uid)
			break
	check("5.4 1ABN unit exists", a4 != "", true)
	check("5.4 1ABN DZ list only its own LZ/DZ",
		s4.profile._airborne_dzs_for(_def(s4, a4), s4), ["A.48.22"])

	# 3) 5.2：动态摆放的 82/101/波兰旅回退名单不读团级 DZ。
	var s2 := GameState.new()
	check("5.2 loads", s2.load_work("it-never-snows", "5.2"), true)
	s2.dz_place_historical()
	s2.dz_place("POL", "A45.05")
	var u82 := ""
	var u101 := ""
	var upol := ""
	for uid in s2.unit_defs:
		var d2: Dictionary = s2.unit_def(str(uid))
		var div := str(d2.get("division", ""))
		if div == "82nd US Airborne Division" and u82 == "":
			u82 = str(uid)
		elif div == "101st US Airborne Division" and u101 == "":
			u101 = str(uid)
		elif div == "1st Polish Airborne Brigade" and upol == "":
			upol = str(uid)
	check("5.2 has 82/101/Polish units", u82 != "" and u101 != "" and upol != "", true)
	check("5.2 82nd fallback only LZ/DZ",
		s2.profile._airborne_dzs_for(_def(s2, u82), s2), ["B.2.32"])
	check("5.2 101st fallback only LZ/DZ",
		s2.profile._airborne_dzs_for(_def(s2, u101), s2), ["E_Top.59.30"])
	var pol_dzs: Array = s2.profile._airborne_dzs_for(_def(s2, upol), s2)
	check("5.2 Polish gets division LZ/DZs + own DZ",
		pol_dzs.has("A.48.22") and pol_dzs.has("B.2.32")
		and pol_dzs.has("E_Top.59.30") and pol_dzs.has("A.45.5"), true)
	check("5.2 Polish fallback excludes regimental DZs",
		pol_dzs.has("A.44.22") or pol_dzs.has("B.11.17")
		or pol_dzs.has("E_Top.60.31") or pol_dzs.has("E_Top.58.31"), false)

	# 4) 1.8a：未解放配属装甲可触发会师；解放后不再算 XXX 军触发。
	var s := GameState.new()
	check("5.12 loads for link-up check", s.load_work("it-never-snows", "5.12"), true)
	var armor := "INS-0660"
	var air := "INS-0448"
	var a_div := str(s.unit_def(armor).get("division", ""))
	check("armor is 101st assigned", a_div.contains("101st"), true)
	var xxx0: Dictionary = s.profile._xxx_corps_map(s)
	var void_hx := ""
	for hx in s.hexes:
		if not xxx0.has(str(hx)) and not s.is_enclosed_hex(str(hx)):
			void_hx = str(hx)
			break
	check("found a hex outside XXX supply", void_hx != "", true)
	for uid in s.unit_state:
		if not s.is_alive(uid) or s.unit_side(uid) != "allied":
			continue
		if str(uid) == armor or str(uid) == air:
			continue
		# 把其他盟军挪出 XXX 补给范围，隔离出「只有配属装甲」的 1.8a 场景。
		s.unit_state[uid]["hex"] = void_hx
	s.invalidate_zoc()
	var xxx1: Dictionary = s.profile._xxx_corps_map(s)
	var meet_hx := ""
	for hx in xxx1:
		if s.hexes.has(str(hx)) and str(hx) != void_hx:
			meet_hx = str(hx)
			break
	check("found a XXX-supplied hex for link-up test", meet_hx != "", true)
	s._place_unit(armor, meet_hx, false)
	s._place_unit(air, meet_hx, false)
	s.invalidate_zoc()
	s.released_divisions.erase(a_div)
	s.profile._linked_divisions.clear()
	s.profile.on_phase_begin(s, "allied", "movement")
	check("unreleased assigned armor can trigger 1.8a link-up",
		s.profile._linked_divisions.has("101st US Airborne Division"), true)
	s.released_divisions[a_div] = true
	s.profile._linked_divisions.clear()
	s.profile.on_phase_begin(s, "allied", "movement")
	check("released assigned armor no longer triggers 1.8a link-up",
		s.profile._linked_divisions.has("101st US Airborne Division"), false)

	print("TOTAL FAIL=", fails)
	quit(1 if fails > 0 else 0)