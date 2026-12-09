extends SceneTree

## INS 桥型数据补全（docs/INS-桥型数据补全需求.md）验收：
## 198 条实桥 / 17 条轻桥 / 30 条未决候选 / 7 个整格桥（含 A.49.7 浮桥）。
## 数据源：res://data/works/ins/map.json 与 bridges.json。

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _pair_key(a: String, b: String) -> String:
	return a + "|" + b if a < b else b + "|" + a


func _bridge_rec(gs, hx: String, to: String) -> Dictionary:
	for b in (gs.hexes.get(hx, {}).get("bridges", []) as Array):
		if str(b.get("to", "")) == to:
			return b
	return {}


func _cand_rec(gs, hx: String, to: String) -> Dictionary:
	for c in (gs.hexes.get(hx, {}).get("bridge_candidates", []) as Array):
		if str(c.get("to", "")) == to:
			return c
	return {}


func _run() -> void:
	var gs = load("res://scripts/core/game_state.gd").new()
	check("INS 地图载入", gs.load_work("it-never-snows", "5.1", 11), true)

	var bdb: Dictionary = gs.map.get("meta", {}).get("bridge_db", {})
	# ---- AC-1 / AC-2：汇总口径
	check("AC-1 实桥无向边 198", int(bdb.get("bridge_edges", 0)), 198)
	check("AC-2 normal 181", int(bdb.get("normal", 0)), 181)
	check("AC-2 light 17", int(bdb.get("light", 0)), 17)
	var by_route: Dictionary = bdb.get("by_route", {})
	check("AC-2 按 route primary 39", int(by_route.get("primary", 0)), 39)
	check("AC-2 按 route secondary 129", int(by_route.get("secondary", 0)), 129)
	check("AC-2 按 route rail 30", int(by_route.get("rail", 0)), 30)
	var by_type: Dictionary = bdb.get("by_type", {})
	check("AC-2 road_primary 38", int(by_type.get("road_primary", 0)), 38)
	check("AC-2 road_secondary 114", int(by_type.get("road_secondary", 0)), 114)
	check("AC-2 rail 29", int(by_type.get("rail", 0)), 29)
	check("AC-2 light_road_primary 1", int(by_type.get("light_road_primary", 0)), 1)
	check("AC-2 light_road_secondary 15", int(by_type.get("light_road_secondary", 0)), 15)
	check("AC-2 light_rail 1", int(by_type.get("light_rail", 0)), 1)

	# ---- AC-3：实桥明细全部有 route，且无 none
	var records := 0
	var bad_route := 0
	var bad_type := 0
	var ids := {}
	for hx in gs.hexes:
		for b in (gs.hexes[hx].get("bridges", []) as Array):
			records += 1
			var r := str(b.get("route", ""))
			if r != "primary" and r != "secondary" and r != "rail":
				bad_route += 1
			var bt := str(b.get("bridge_type", ""))
			if bt == "" or bt.begins_with("candidate_") \
					or bt == "full_hex" or bt == "full_hex_pontoon":
				bad_type += 1
			var bid := str(b.get("bridge_id", ""))
			if bid == "":
				bad_type += 1
			else:
				ids[bid] = true
	check("AC-3 实桥明细 396 条", records, 396)
	check("AC-3 route 无 none/非法", bad_route, 0)
	check("AC-3 bridge_type 均为格边桥型", bad_type, 0)
	check("AC-3 bridge_id 198 个唯一", ids.size(), 198)
	check("AC-2 桥型合计与 198 一致",
		int(by_type.get("road_primary", 0)) + int(by_type.get("road_secondary", 0)) \
		+ int(by_type.get("rail", 0)) + int(by_type.get("light_road_primary", 0)) \
		+ int(by_type.get("light_road_secondary", 0)) + int(by_type.get("light_rail", 0)), 198)

	# ---- AC-4：E_Top.37.25 的 SE 边
	var ac4 := _bridge_rec(gs, "E_Top.37.25", "E_Top.38.25")
	check("AC-4 E_Top.37.25-SE 是轻桥", str(ac4.get("bridge_type", "")), "light_road_secondary")
	check("AC-4 notank=true", bool(ac4.get("notank", false)), true)
	check("AC-4 bridge_kind=light", str(ac4.get("bridge_kind", "")), "light")
	check("AC-4 hexsides 含 light_bridge",
		str((gs.hexes["E_Top.37.25"].get("hexsides", {}) as Dictionary).get("SE", "")).contains("light_bridge"), true)

	# ---- AC-5：E_Top.47.32 的 NE 边
	var ac5 := _bridge_rec(gs, "E_Top.47.32", "E_Top.48.33")
	check("AC-5 E_Top.47.32-NE 是铁路轻桥", str(ac5.get("bridge_type", "")), "light_rail")
	check("AC-5 route=rail", str(ac5.get("route", "")), "rail")
	check("AC-5 rail_bridge=true", bool(ac5.get("rail_bridge", false)), true)
	check("AC-5 hexsides 含 railroad",
		str((gs.hexes["E_Top.47.32"].get("hexsides", {}) as Dictionary).get("NE", "")).contains("railroad"), true)

	# ---- AC-6：A.48.5 整格桥
	var ac6: Dictionary = gs.hexes["A.48.5"].get("bridge_hex", {})
	check("AC-6 A.48.5 是整格桥", str(ac6.get("bridge_type", "")), "full_hex")
	check("AC-6 A.48.5 full_hex=true", bool(ac6.get("full_hex", false)), true)
	check("AC-6 A.48.5 pontoon=false", bool(ac6.get("pontoon", true)), false)

	# ---- AC-7：A.49.7 浮桥
	var ac7: Dictionary = gs.hexes["A.49.7"].get("bridge_hex", {})
	check("AC-7 A.49.7 是浮桥", str(ac7.get("bridge_type", "")), "full_hex_pontoon")
	check("AC-7 pontoon=true", bool(ac7.get("pontoon", false)), true)
	check("AC-7 地形含 Full Hex Bridge",
		(gs.hexes["A.49.7"].get("terrains", []) as Array).has("Full Hex Bridge"), true)
	check("AC-7 features 含 full_hex_bridge",
		(gs.hexes["A.49.7"].get("features", []) as Array).has("full_hex_bridge"), true)
	var pon: Dictionary = gs.bridge_data.get("pontoon", {})
	check("AC-7 浮桥 id=A49.07", str(pon.get("id", "")), "A49.07")
	check("AC-7 浮桥 hex=A.49.7", str(pon.get("hex", "")), "A.49.7")
	check("AC-7 浮桥 bridge_type", str(pon.get("bridge_type", "")), "full_hex_pontoon")
	check("AC-7 浮桥 map_bridge_id", str(pon.get("map_bridge_id", "")), "H:A.49.7")

	# ---- AC-8：C.41.35 ↔ C.42.35 的 road=primary 例外
	var ac8a := _bridge_rec(gs, "C.41.35", "C.42.35")
	var ac8b := _bridge_rec(gs, "C.42.35", "C.41.35")
	check("AC-8 C.41.35 侧 route=primary", str(ac8a.get("route", "")), "primary")
	check("AC-8 C.42.35 侧 route=primary", str(ac8b.get("route", "")), "primary")
	check("AC-8 route 来自 road 字段", str(ac8a.get("route_source", "")), "road")
	check("AC-8 C.41.35 hexsides 含 road_primary",
		str((gs.hexes["C.41.35"].get("hexsides", {}) as Dictionary).get("NE", "")).contains("road_primary"), true)
	check("AC-8 C.42.35 hexsides 含 road_primary",
		str((gs.hexes["C.42.35"].get("hexsides", {}) as Dictionary).get("SW", "")).contains("road_primary"), true)

	# ---- AC-9：B.23.33 ↔ B.23.34 候选剔除、实桥保留
	check("AC-9 B.23.33 无该候选", _cand_rec(gs, "B.23.33", "B.23.34").is_empty(), true)
	check("AC-9 B.23.34 无该候选", _cand_rec(gs, "B.23.34", "B.23.33").is_empty(), true)
	check("AC-9 B.23.33 实桥在", _bridge_rec(gs, "B.23.33", "B.23.34").is_empty(), false)
	check("AC-9 B.23.34 实桥在", _bridge_rec(gs, "B.23.34", "B.23.33").is_empty(), false)

	# ---- AC-10：未决候选 30 条，按走线 9 / 18 / 3
	var cand_records := 0
	var cand_pairs := {}
	var cand_routes := {}
	for hx in gs.hexes:
		for c in (gs.hexes[hx].get("bridge_candidates", []) as Array):
			cand_records += 1
			var key := _pair_key(str(hx), str(c.get("to", "")))
			cand_pairs[key] = true
			var r := str(c.get("route", ""))
			cand_routes[r] = int(cand_routes.get(r, 0)) + 1
	check("AC-10 候选数组记录 60 条", cand_records, 60)
	check("AC-10 未决候选 30 条", cand_pairs.size(), 30)
	check("AC-10 候选 primary 18 定向", int(cand_routes.get("primary", 0)), 18)
	check("AC-10 候选 secondary 36 定向", int(cand_routes.get("secondary", 0)), 36)
	check("AC-10 候选 rail 6 定向", int(cand_routes.get("rail", 0)), 6)
	check("AC-10 bridge_db 候选数 30", int(bdb.get("candidates", 0)), 30)
	var cbr: Dictionary = bdb.get("candidate_by_route", {})
	check("AC-10 bridge_db 候选 primary 9", int(cbr.get("primary", 0)), 9)
	check("AC-10 bridge_db 候选 secondary 18", int(cbr.get("secondary", 0)), 18)
	check("AC-10 bridge_db 候选 rail 3", int(cbr.get("rail", 0)), 3)

	# ---- AC-11：候选不通行、不进 bridge_nb、不写 bridge token
	var cand_bad_nb := 0
	var cand_bad_token := 0
	var cand_bad_type := 0
	for hx in gs.hexes:
		for c in (gs.hexes[hx].get("bridge_candidates", []) as Array):
			var to := str(c.get("to", ""))
			if (gs.hexes[hx].get("bridge_nb", []) as Array).has(to):
				cand_bad_nb += 1
			if (gs.hexes.get(to, {}).get("bridge_nb", []) as Array).has(hx):
				cand_bad_nb += 1
			var side := str(c.get("side", ""))
			var k := str((gs.hexes[hx].get("hexsides", {}) as Dictionary).get(side, ""))
			if k.contains("bridge"):
				cand_bad_token += 1
			if not str(c.get("bridge_type", "")).begins_with("candidate_"):
				cand_bad_type += 1
	check("AC-11 候选不进 bridge_nb", cand_bad_nb, 0)
	check("AC-11 候选不写 bridge token", cand_bad_token, 0)
	check("AC-11 候选 bridge_type 只落 candidate_*", cand_bad_type, 0)
	# 一条明确压 Sea Line 的候选：不得变成 0 MP 可通行
	var sea_kind: String = str(gs.edge_kind("D.10.33", "D.11.32"))
	check("AC-11 D.10.33-D.11.32 仍是 sea_line", sea_kind, "sea_line")
	check("AC-11 候选海线不返回可通行",
		gs.profile.edge_cost(sea_kind, "clear") > 1000.0, true)

	# ---- AC-12：bridges.json 16 catalog + 1 pontoon 全部有桥型与绑定
	var catalog: Array = gs.bridge_data.get("catalog", [])
	check("AC-12 catalog 16 座", catalog.size(), 16)
	var missing_type := 0
	var missing_id := 0
	var missing_catalog_id := 0
	for c in catalog:
		if str(c.get("bridge_type", "")) == "":
			missing_type += 1
		if str(c.get("map_bridge_id", "")) == "":
			missing_id += 1
		if str(c.get("catalog_id", "")) != str(c.get("id", "")):
			missing_catalog_id += 1
	check("AC-12 catalog 全部有 bridge_type", missing_type, 0)
	check("AC-12 catalog 全部有 map_bridge_id", missing_id, 0)
	check("AC-12 catalog_id 保留原 id", missing_catalog_id, 0)
	check("AC-12 pontoon 有 bridge_type", str(pon.get("bridge_type", "")) != "", true)
	check("AC-12 pontoon 有 map_bridge_id", str(pon.get("map_bridge_id", "")) != "", true)

	# ---- AC-13：21 条 spans 全部对得上地图实桥边
	var spans := 0
	var matched := 0
	for c in catalog:
		for sp in (c.get("spans", []) as Array):
			spans += 1
			var a := str((sp as Array)[0])
			var b := str((sp as Array)[1])
			if not _bridge_rec(gs, a, b).is_empty() or not _bridge_rec(gs, b, a).is_empty():
				matched += 1
	check("AC-13 场景桥 spans 21 条", spans, 21)
	check("AC-13 spans 全部匹配", matched, 21)

	# ---- AC-14：盘面候选桥查看看层按无向 pair 去重，数量/走线与数据层一致
	check("AC-14 INS 才有候选桥图层", gs.profile.has_bridge_candidate_layer(), true)
	var board = load("res://scripts/ui/board.gd").new()
	board.state = gs
	board.rebuild_bridge_candidates()
	check("AC-14 盘面候选边 26 条（剔除 4 条 Enclosed 边）", board.bridge_candidate_edges.size(), 26)
	var board_routes := {"primary": 0, "secondary": 0, "rail": 0}
	for e in board.bridge_candidate_edges:
		var r := str(e.get("route", ""))
		if board_routes.has(r):
			board_routes[r] += 1
	check("AC-14 盘面候选 primary 7", int(board_routes.get("primary", 0)), 7)
	check("AC-14 盘面候选 secondary 16", int(board_routes.get("secondary", 0)), 16)
	check("AC-14 盘面候选 rail 3", int(board_routes.get("rail", 0)), 3)
	board.free()

	print("INS BRIDGE TYPES ", "ALL PASS" if fails == 0 else "%d FAIL" % fails)
	quit()
