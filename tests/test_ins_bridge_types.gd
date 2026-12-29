extends SceneTree

## INS 桥型数据补全验收：198 条实桥 / 16 条轻桥 / 7 个整格桥（含 A.49.7 浮桥）。
## 桥只有“存在 / 不存在”两种状态；不设候选桥层，工兵架桥另算。

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _bridge_rec(gs, hx: String, to: String) -> Dictionary:
	for b in (gs.hexes.get(hx, {}).get("bridges", []) as Array):
		if str(b.get("to", "")) == to:
			return b
	return {}


func _run() -> void:
	var gs = load("res://scripts/core/game_state.gd").new()
	check("INS 地图载入", gs.load_work("it-never-snows", "5.1", 11), true)

	var bdb: Dictionary = gs.map.get("meta", {}).get("bridge_db", {})
	# ---- AC-1 / AC-2：汇总口径
	check("AC-1 实桥无向边 198", int(bdb.get("bridge_edges", 0)), 198)
	check("AC-2 normal 182", int(bdb.get("normal", 0)), 182)
	check("AC-2 light 16", int(bdb.get("light", 0)), 16)
	var by_route: Dictionary = bdb.get("by_route", {})
	check("AC-2 按 route primary 39", int(by_route.get("primary", 0)), 39)
	check("AC-2 按 route secondary 129", int(by_route.get("secondary", 0)), 129)
	check("AC-2 按 route rail 30", int(by_route.get("rail", 0)), 30)
	var by_type: Dictionary = bdb.get("by_type", {})
	check("AC-2 road_primary 39", int(by_type.get("road_primary", 0)), 39)
	check("AC-2 road_secondary 113", int(by_type.get("road_secondary", 0)), 113)
	check("AC-2 rail 30", int(by_type.get("rail", 0)), 30)
	check("AC-2 light_road_primary 0", int(by_type.get("light_road_primary", 0)), 0)
	check("AC-2 light_road_secondary 16", int(by_type.get("light_road_secondary", 0)), 16)
	check("AC-2 light_rail 0", int(by_type.get("light_rail", 0)), 0)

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
	var armor := ""
	var armor_plain := ""
	for uid in gs.unit_state:
		if gs.is_alive(uid) and str(gs.unit_def(uid).get("class", "")) == "armor" \
				and gs.unit_side(uid) == "german":
			if bool(gs.unit_def(uid).get("armor_oval", false)):
				if armor == "":
					armor = str(uid)
			elif armor_plain == "":
				armor_plain = str(uid)
	check("1.16 测试装甲在场", armor != "", true)
	if armor != "":
		gs.unit_state[armor]["hex"] = "E_Top.37.25"
		gs.unit_state[armor]["oos"] = false
		check("1.16 装甲可以沿轻桥攻击", gs.can_attack_from(armor, "E_Top.38.25"), true)
		check("1.16 装甲不能沿轻桥移动", gs.can_enter_for_zoc(armor, "E_Top.37.25", "E_Top.38.25"), false)
	# 印面方框的 class=armor（107 Pz Bgd、Pz Crew）按符号放行轻桥。
	if armor_plain != "":
		gs.unit_state[armor_plain]["hex"] = "E_Top.37.25"
		gs.unit_state[armor_plain]["oos"] = false
		check("1.16 方框装甲可沿轻桥移动",
			gs.can_enter_for_zoc(armor_plain, "E_Top.37.25", "E_Top.38.25"), true)

	# ---- AC-5：E_Top.47.32 的 NE 边（2026-12-30 地图库把这条铁路桥改回普通桥）
	var ac5 := _bridge_rec(gs, "E_Top.47.32", "E_Top.48.33")
	check("AC-5 E_Top.47.32-NE 是普通铁路桥", str(ac5.get("bridge_type", "")), "rail")
	check("AC-5 route=rail", str(ac5.get("route", "")), "rail")
	check("AC-5 rail_bridge=true", bool(ac5.get("rail_bridge", false)), true)
	check("AC-5 notank=false", bool(ac5.get("notank", true)), false)
	check("AC-5 bridge_kind=normal", str(ac5.get("bridge_kind", "")), "normal")
	check("AC-5 hexsides 含 railroad",
		str((gs.hexes["E_Top.47.32"].get("hexsides", {}) as Dictionary).get("NE", "")).contains("railroad"), true)

	# ---- AC-5b：D.1.32 Lieshout 改回普通桥（桥名册 bridges.json 同步）
	var ac5b := _bridge_rec(gs, "D.1.32", "D.2.33")
	check("AC-5b D.1.32-NE 是普通公路桥", str(ac5b.get("bridge_type", "")), "road_primary")
	check("AC-5b notank=false", bool(ac5b.get("notank", true)), false)

	# ---- AC-5c：E_Top.46.33 的 NE 边是新标的限重桥
	var ac5c := _bridge_rec(gs, "E_Top.46.33", "E_Top.47.33")
	check("AC-5c E_Top.46.33-NE 是限重公路桥", str(ac5c.get("bridge_type", "")), "light_road_secondary")
	check("AC-5c notank=true", bool(ac5c.get("notank", false)), true)
	check("AC-5c hexsides 含 light_bridge",
		str((gs.hexes["E_Top.46.33"].get("hexsides", {}) as Dictionary).get("NE", "")).contains("light_bridge"), true)

	# ---- AC-6：A.48.5 整格桥
	var ac6: Dictionary = gs.hexes["A.48.5"].get("bridge_hex", {})
	check("AC-6 A.48.5 是整格桥", str(ac6.get("bridge_type", "")), "full_hex")
	check("AC-6 A.48.5 full_hex=true", bool(ac6.get("full_hex", false)), true)
	check("AC-6 A.48.5 pontoon=false", bool(ac6.get("pontoon", true)), false)
	if armor != "":
		gs.active_side = "german"
		gs.phase = GameState.Phase.MOVEMENT
		var start := ""
		for nb in HexGrid.neighbors("A.48.5"):
			if gs.hex_units(nb).is_empty() and gs.can_enter_for_zoc(armor, nb, "A.48.5"):
				start = nb
				break
		var follower := ""
		for uid in gs.unit_state:
			if uid != armor and gs.is_alive(uid) and gs.unit_side(uid) == "german" \
					and gs.effective_ma(uid) > 0.0:
				follower = uid
				break
		check("1.13 找到全格桥入口及两枚测试单位", start != "" and follower != "", true)
		if start != "" and follower != "":
			gs._place_unit(armor, start, false)
			gs._place_unit(follower, start, false)
			for uid in gs.hex_units("A.48.5"):
				gs.unit_state[uid]["hex"] = ""
			gs.invalidate_zoc()
			check("1.13 两枚不能整堆上全格桥",
				gs.move_stack([armor, follower], "A.48.5"), false)
			check("1.13 单枚可以上空桥", gs.move_unit(armor, "A.48.5"), true)
			check("1.13 已占桥格不允许第二枚进入",
				gs.reachable(follower).has("A.48.5"), false)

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

	# ---- AC-9：B.23.33 ↔ B.23.34 是实桥；不存在候选桥层
	check("AC-9 B.23.33 实桥在", _bridge_rec(gs, "B.23.33", "B.23.34").is_empty(), false)
	check("AC-9 B.23.34 实桥在", _bridge_rec(gs, "B.23.34", "B.23.33").is_empty(), false)
	var candidate_hexes := 0
	for hx in gs.hexes:
		if not (gs.hexes[hx].get("bridge_candidates", []) as Array).is_empty():
			candidate_hexes += 1
	check("AC-9 地图不存在 bridge_candidates", candidate_hexes, 0)
	check("AC-9 bridge_db 无候选计数", bdb.has("candidates"), false)
	check("AC-9 bridge_db 无候选走线计数", bdb.has("candidate_by_route"), false)

	# ---- AC-10：无候选后，压 Sea Line 的格边仍不可通行
	var sea_kind: String = str(gs.edge_kind("D.10.33", "D.11.32"))
	check("AC-10 D.10.33-D.11.32 仍是 sea_line", sea_kind, "sea_line")
	check("AC-10 海线不返回可通行",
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

	# ---- AC-14：桥层只有实桥，没有候选桥查看看层
	check("AC-14 INS 没有候选桥能力", gs.profile.has_method("has_bridge_candidate_layer"), false)
	check("AC-14 地图无 bridge_candidates 字段", candidate_hexes, 0)

	print("INS BRIDGE TYPES ", "ALL PASS" if fails == 0 else "%d FAIL" % fails)
	quit()
