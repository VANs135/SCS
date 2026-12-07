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

	print("FAILS=", fails)
	quit(1 if fails > 0 else 0)
