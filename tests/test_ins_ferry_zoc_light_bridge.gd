extends SceneTree

## INS 1.16 / 1.14 / 2.0b 回归：
##  - 轻桥只挡符号内有装甲椭圆的侦察单位，不按 class=recon 一刀切；
##  - 印刷渡口可进德军/空降师补给迹线（XXX 线仍不能）；
##  - 相邻印刷渡口的两岸互相投 ZOC。

var fails := 0
const HexGridScript = preload("res://scripts/core/hexgrid.gd")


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
	check("ins state loads", s.load_work("it-never-snows", "5.4"), true)
	if s.profile == null:
		print("INS FERRY/ZOC/LIGHT BRIDGE  FAIL  no profile")
		quit(1)
		return

	# 1.16：有椭圆 / 无椭圆的侦察单位
	check("recon with armor oval is armor", s.profile._is_armor(s.unit_def("INS-0141")), true)
	check("recon without armor oval is not armor", s.profile._is_armor(s.unit_def("INS-0133")), false)
	var light_armor := s.profile.edge_cost("light_bridge", "", s.unit_def("INS-0141"))
	var light_plain := s.profile.edge_cost("light_bridge", "", s.unit_def("INS-0133"))
	check("light bridge blocks armor-oval recon", light_armor >= 100000.0, true)
	check("light bridge passes plain recon", light_plain, 0.0)

	# 1.16 字段口径：源库 2026-12-14 已逐枚标好（79 枚 true），运行时直接用旗标。
	# class=armor 不再一刀切：107 Pz Bgd / Pz Crew 是方框；半履带营画了椭圆。
	var flagged: Array = []
	for uid in s.unit_defs:
		if bool(s.unit_def(str(uid)).get("armor_oval", false)):
			flagged.append(str(uid))
	flagged.sort()
	var listed: Array = s.profile._armor_oval_ids.keys()
	listed.sort()
	check("armor_oval flags imported for the whole dataset", flagged.size(), 79)
	var subset := true
	for uid in listed:
		if not flagged.has(uid):
			subset = false
	check("旧 14 枚名单是 79 枚旗标的子集", subset, true)
	check("armor oval fallback list keeps 14", listed.size(), 14)
	check("oval armored infantry counts as armor",
		s.profile._is_armor(s.unit_def("INS-0490")), true)
	check("class=armor without oval passes light bridge",
		s.profile._is_armor(s.unit_def("INS-0204")), false)
	check("light bridge passes non-oval armor-class crew",
		s.profile.edge_cost("light_bridge", "", s.unit_def("INS-0204")), 0.0)

	# 渡口表：相邻对用来测 ZOC，两格中心对用来测 BFS 补给。
	var adj: Array = []
	var far: Array = []
	for rec in s.profile._ferry_records:
		var a := s.profile.normalize_hex(str(rec.get("hex_a", "")), s.hexes)
		var b := s.profile.normalize_hex(str(rec.get("hex_b", "")), s.hexes)
		if a == "" or b == "":
			continue
		if HexGridScript.distance(a, b) == 1:
			if adj.is_empty():
				adj = [a, b]
		elif far.is_empty():
			far = [a, b]
	check("map has an adjacent ferry pair", adj.size(), 2)
	check("map has a two-hex ferry pair", far.size(), 2)

	if adj.size() == 2:
		check("adjacent ferry is enterable for ZOC", s.can_enter_for_zoc("", adj[0], adj[1]), true)
		check("XXX trace still refuses adjacent ferry",
			s.profile._xxx_supply_edge_blocked(s, adj[0], adj[1]), true)
	var walker := ""
	for uid in s.unit_state:
		if s.is_alive(uid) and float(s.printed_movement(uid)) > 0.0:
			walker = str(uid)
			break
	if adj.size() == 2 and walker != "":
		s.unit_state[walker]["hex"] = adj[0]
		check("advance cannot cross a ferry", s._advance_ok(walker, adj[0], adj[1]), false)
		var retreats: Array = s.retreat_next_hexes(walker, adj[0])
		check("retreat cannot cross a ferry", retreats.has(adj[1]), false)
	if far.size() == 2:
		check("two-hex ferry has a supply link",
			(s.profile.supply_links(s, far[0]) as Array).has(far[1]), true)
		# 清掉两端陆路邻接，只留渡口，确认 BFS 真的走了这条虚拟边。
		var saved: Dictionary = s._nb_list.duplicate(true)
		s._nb_list[far[0]] = []
		s._nb_list[far[1]] = []
		var saved_units: Dictionary = s.unit_state.duplicate(true)
		s.unit_state.clear()
		var reach: Dictionary = s.profile._bfs_supply(s, "german", [far[0]])
		check("supply BFS crosses two-hex ferry", reach.has(far[1]), true)
		s.unit_state = saved_units
		s._nb_list = saved

	print("INS FERRY/ZOC/LIGHT BRIDGE  ", "PASS" if fails == 0 else "FAIL", "  fails=", fails)
	quit(0 if fails == 0 else 1)
