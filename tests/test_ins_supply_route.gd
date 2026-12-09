extends SceneTree

## INS 1.8a / 1.12c / 1.14 / 1.16：
##  - XXX Corps 指定补给路线不能过 Prepared Bridge、不能走轻桥、不能借渡口；
##  - 道路行军不得跨 Prepared Bridge（常规移动可以）。
## 运行：godot --headless --path . --script tests/test_ins_supply_route.gd

var fails := 0


func check(label: String, got, want) -> void:
	if str(got) == str(want):
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var s := GameState.new()
	check("ins state loads", s.load_work("it-never-snows", "5.4"), true)
	s.phase = GameState.Phase.ROAD_MARCH
	s.active_side = "allied"
	s.begin_phase()

	# ---- prepared bridge 的格边标记 --------------------------------------
	var spans: Array = []
	for b in s.bridges:
		if str(b.get("status", "")) != "prepared":
			continue
		for pair in b.get("spans", []):
			spans.append([str(pair[0]), str(pair[1]), str(b.get("id", ""))])
	check("5.4 has prepared bridges", spans.size(), 12)
	var flag_ok := true
	for sp in spans:
		if not s.prepared_bridge_at_edge(sp[0], sp[1]):
			flag_ok = false
		if not s.prepared_bridge_at_edge(sp[1], sp[0]):
			flag_ok = false
	check("prepared spans are flagged on both ends", flag_ok, true)

	# ---- 补给路线排除 prepared / 轻桥 / 渡口 ------------------------------
	check("supply trace refuses a prepared bridge",
		s.profile._xxx_supply_edge_blocked(s, spans[0][0], spans[0][1]), true)
	var light_edge := []
	var ferry_edge := []
	for hx in s.hexes:
		for nb in s._nb_list.get(hx, []):
			var k := s.edge_kind(str(hx), str(nb)).to_lower()
			if k.contains("light_bridge") and light_edge.is_empty():
				light_edge = [str(hx), str(nb)]
			if k.contains("ferry") and ferry_edge.is_empty():
				ferry_edge = [str(hx), str(nb)]
	check("map has a light bridge", light_edge.size(), 2)
	check("map has a ferry", ferry_edge.size(), 2)
	if light_edge.size() == 2:
		check("supply trace refuses a light bridge",
			s.profile._xxx_supply_edge_blocked(s, light_edge[0], light_edge[1]), true)
	if ferry_edge.size() == 2:
		check("supply trace refuses a ferry",
			s.profile._xxx_supply_edge_blocked(s, ferry_edge[0], ferry_edge[1]), true)

	# ---- 补给 BFS 真的用上了这条排除 -------------------------------------
	var before: Dictionary = s.profile._xxx_corps_map(s).duplicate()
	var saved: Array = []
	for b in s.bridges:
		if str(b.get("status", "")) == "prepared" and str(b.get("id", "")) == str(spans[0][2]):
			saved.append(b)
			s.bridges.erase(b)
			break
	if s.get("_supply_cache") is Dictionary:
		(s.get("_supply_cache") as Dictionary).clear()
	var after: Dictionary = s.profile._xxx_corps_map(s).duplicate()
	for b in saved:
		s.bridges.append(b)
	if s.get("_supply_cache") is Dictionary:
		(s.get("_supply_cache") as Dictionary).clear()
	var gained := 0
	for hx in after:
		if not before.has(hx):
			gained += 1
	check("prepared bridge actually narrows the XXX supply map", gained > 0, true)

	# ---- 1.8a：空降师 DZ/LZ 迹线同样不能跨 Prepared Bridge ----------------
	var pb_a := str(spans[0][0])
	var pb_c := str(spans[0][1])
	var air_blocked: Dictionary = s.profile._bfs_supply(s, "allied", [pb_a])
	check("airborne supply BFS refuses a prepared bridge", air_blocked.has(pb_c), false)
	var saved2: Array = []
	for b in s.bridges:
		if str(b.get("status", "")) == "prepared" and str(b.get("id", "")) == str(spans[0][2]):
			saved2.append(b)
			s.bridges.erase(b)
			break
	var air_open: Dictionary = s.profile._bfs_supply(s, "allied", [pb_a])
	check("without the prepared marker the airborne trace crosses", air_open.has(pb_c), true)
	for b in saved2:
		s.bridges.append(b)

	# ---- 1.15c：工兵桥「connect the roads on both banks」，也 qualify XXX 追溯
	var rb_a := ""
	var rb_b := ""
	for hx in s.hexes:
		for nb in s._nb_list.get(str(hx), []):
			var ek := s.edge_kind(str(hx), str(nb)).to_lower()
			if not ek.contains("sea_line") or ek.contains("bridge"):
				continue
			if not s._hex_has_road(str(hx)) or not s._hex_has_road(str(nb)):
				continue
			rb_a = str(hx)
			rb_b = str(nb)
			break
		if rb_a != "":
			break
	check("map has a road-to-road sea line edge without a bridge",
		rb_a != "" and rb_b != "", true)
	if rb_a != "":
		check("that edge is not a road yet", s.road_kind(rb_a, rb_b), "")
		s.engineer_works.append({"kind": "bridge", "spans": [[rb_a, rb_b]],
			"uid": "TEST-BRIDGE", "turn": 1})
		check("engineer bridge edge counts as a road", s.road_kind(rb_a, rb_b), "Road")
		check("engineer bridge joins the far bank to the road net",
			s.profile._road_nbs(s, rb_a).has(rb_b), true)
		s.engineer_works.pop_back()
		check("without the bridge the edge is no road", s.road_kind(rb_a, rb_b), "")

	# ---- 1.12c：道路行军不得跨 prepared bridge ---------------------------
	# Lieshout D.1.32→D.2.33：近岸连着一大片路网，远岸只能过桥。
	var a := "D.1.32"
	var c := "D.2.33"
	var bridge_id := "D1.32"
	var found := false
	for sp in spans:
		if sp[0] == a and sp[1] == c:
			bridge_id = str(sp[2])
			found = true
	check("Lieshout prepared span exists", found, true)
	check("chosen span is on a road", s.road_kind(a, c), "Road")
	var mover := "INS-0622"
	check("test mover exists", s.unit_defs.has(mover), true)
	s.unit_state[mover]["hex"] = a
	s.unit_state[mover]["mp_spent"] = 0.0
	s.unit_state[mover]["road_marched"] = false
	check("start hex is road-march legal", s.road_march_blockers(mover).size(), 0)
	var dist: Dictionary = s.walk_field(mover).get("dist", {})
	check("road march reaches the near bank network", dist.size() > 10, true)
	check("road march cannot cross the prepared bridge", dist.has(c), false)

	# 拿掉桥标记（同一格边仍然标 bridge）后远岸应可达：证明卡住它的是 prepared 状态
	var keep: Array = []
	for b in s.bridges:
		if str(b.get("id", "")) == bridge_id:
			keep.append(b)
			s.bridges.erase(b)
			break
	s.unit_state[mover]["hex"] = a
	var dist2: Dictionary = s.walk_field(mover).get("dist", {})
	for b in keep:
		s.bridges.append(b)
	check("without the prepared marker the far bank is reachable", dist2.has(c), true)

	# ---- 1.8：XXX 军突破前，空降师只能吃自家 DZ/LZ ---------------------
	var air_uid := ""
	for uid in s.unit_state:
		if s.is_alive(uid) and s.unit_side(uid) == "allied" \
				and s.profile._is_airborne(s.unit_def(uid)) \
				and str(s.unit_def(uid).get("division", "")) != "":
			air_uid = str(uid)
			break
	check("map has an airborne unit", air_uid != "", true)
	if air_uid != "":
		var adiv := str(s.unit_def(air_uid).get("division", ""))
		var dz_map: Dictionary = s.profile._airborne_map_for(
			s, s.profile._airborne_dzs_for(s.unit_def(air_uid)))
		var xxx_map: Dictionary = s.profile._xxx_corps_map(s)
		var off_dz := ""
		for hx in xxx_map:
			if not dz_map.has(str(hx)):
				off_dz = str(hx)
				break
		check("XXX line reaches a hex outside the division's DZ trace", off_dz != "", true)
		if off_dz != "":
			var home := str(s.unit_state[air_uid]["hex"])
			s.unit_state[air_uid]["hex"] = off_dz
			check("before link-up an airborne unit traces only to DZ/LZ",
				s.profile.unit_in_supply(s, air_uid), false)
			var xxx_uid := ""
			for uid in s.unit_state:
				if s.is_alive(uid) and s.unit_side(uid) == "allied" \
						and (s.unit_def(uid).get("capabilities", []) as Array).has("xxx_corps_boundary"):
					xxx_uid = str(uid)
					break
			if xxx_uid != "":
				var xxx_home := str(s.unit_state[xxx_uid]["hex"])
				s.unit_state[xxx_uid]["hex"] = off_dz
				s.profile.on_phase_begin(s, "allied", "movement")
				check("link-up recorded at movement phase start",
					s.profile._linked_divisions.has(adiv), true)
				check("after link-up the division traces along the XXX line",
					s.profile.unit_in_supply(s, air_uid), true)
				s.unit_state[xxx_uid]["hex"] = xxx_home
			s.unit_state[air_uid]["hex"] = home

	# ---- 1.8a：被德军控制的 1ABN LZ/DZ 不能当补给源，夺回后恢复 ----------
	var ab_uid := ""
	for uid in s.unit_state:
		if s.is_alive(uid) and s.unit_side(uid) == "allied" \
				and str(s.unit_def(uid).get("division", "")) == "1st British Airborne Division":
			ab_uid = str(uid)
			break
	check("5.4 has a 1ABN unit", ab_uid != "", true)
	check("1ABN LZ/DZ starts German-held", s.control_of("A.48.22"), "german")
	if ab_uid != "":
		var dzs: Array = s.profile._airborne_dzs_for(s.unit_def(ab_uid))
		check("1ABN traces to its own LZ/DZ", dzs.has("A.48.22"), true)
		check("captured DZ is not a supply source",
			s.profile._airborne_map_for(s, dzs).has("A.48.22"), false)
		s.set_control("A.48.22", "allied")
		check("retaken DZ comes back online",
			s.profile._airborne_map_for(s, dzs).has("A.48.22"), true)
		s.set_control("A.48.22", "german")

	# ---- 2.3：整堆移动（move_stack）也要触发「经过 DZ 解放装甲营」 ---------
	# 旧实现只在单算子 move_unit 里调 on_unit_path_entered，整堆走完全漏掉。
	var pair: Array = []
	var pair_div := ""
	var pair_dz: Array = []
	for uid in s.unit_state:
		if not s.is_alive(uid) or s.unit_side(uid) != "allied":
			continue
		var d: Dictionary = s.unit_def(uid)
		if not (d.get("capabilities", []) as Array).has("assigned_to_us_airborne"):
			continue
		var div := str(d.get("division", ""))
		var dz: Array = s.profile._division_dz_hexes(s, div).keys()
		if dz.is_empty():
			continue
		if pair.is_empty():
			pair = [str(uid)]
			pair_div = div
			pair_dz = dz
		elif div == pair_div:
			pair.append(str(uid))
			break
	if pair.size() == 2:
		var dz_hex := str(pair_dz[0])
		var dz_nb := ""
		for nb in s._nb_list.get(dz_hex, []):
			if s.hexes.has(nb) and not s.is_enclosed_hex(nb):
				dz_nb = str(nb)
				break
		check("the DZ has an enterable neighbour", dz_nb != "", true)
		if dz_nb != "":
			s.phase = GameState.Phase.MOVEMENT
			s.released_divisions.erase(pair_div)
			for uid in pair:
				s.unit_state[uid]["hex"] = dz_nb
				s.unit_state[uid]["mp_spent"] = 0.0
				s.unit_state[uid]["moved"] = false
			var moved := s.move_stack(pair, dz_hex)
			check("stack move onto the DZ resolves", moved, true)
			check("stack move fires the 2.3 release hook",
				s.released_divisions.has(pair_div), true)

	print("FAILS=", fails)
	quit(1 if fails > 0 else 0)
