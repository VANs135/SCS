extends SceneTree

## INS 空降数据接入：12 本剧本的 mode / 空投点 / 批次 / 名册口径。
## 5.1 planned、5.2/5.3/5.4/5.12 historical（免点数，按增援表逐回合到场）、
## 5.9/5.10/5.11 二选一（自由初设 或 历史 DZ）、5.5–5.8 无空降。

var fails := 0


func check(label: String, got, want) -> void:
	var ok: bool = got == want
	if ok:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func load_scenario(sid: String, turn := 1):
	var gs = load("res://scripts/core/game_state.gd").new()
	gs.load_work("it-never-snows", sid, turn)
	return gs


func _run() -> void:
	# 标记目录：12 个标记，贴图齐全且能读。
	var cfg: Dictionary = JSON.parse_string(
		FileAccess.get_file_as_string("res://data/works/ins/airdrop.json"))
	check("schemaVersion 2", int(cfg.get("schemaVersion", 0)), 2)
	var mark_dir := str(cfg.get("markerDir", ""))
	var cat: Dictionary = cfg["markers"]
	check("标记目录 12 个", cat.size(), 12)
	var missing := 0
	for id in cat:
		var f := str(cat[id].get("image", ""))
		var p := mark_dir + f
		var tex: Texture2D = null
		if ResourceLoader.exists(p):
			var res = load(p)
			if res is Texture2D:
				tex = res
		if tex == null:
			var img := Image.load_from_file(ProjectSettings.globalize_path(p))
			if img != null:
				tex = ImageTexture.create_from_image(img)
		if tex == null:
			missing += 1
			print("   缺图 ", id, " ", p)
	check("12 张贴图全部可读", missing, 0)
	check("5.1 计划模式", str(cfg["scenarios"]["5.1"].get("mode", "")), "planned")
	check("5.2 历史模式免点数",
		[str(cfg["scenarios"]["5.2"].get("mode", "")), bool(cfg["scenarios"]["5.2"].get("points", true))],
		["historical", false])
	check("5.5 无空降条目", cfg["scenarios"].has("5.5"), false)

	# 5.1：规划后 12 标记、可投、点数 70/18。
	var gs = load_scenario("5.1")
	check("5.1 dz_mode=planned", gs.dz_mode, "planned")
	check("5.1 dz_active", gs.dz_active, true)
	gs.dz_place_historical()
	check("5.1 放满 12", gs.dz_placed_count(), 12)
	gs.dz_confirm()
	# 2.1h：7 枚 Pilot 不进点名册（164 - 7 = 157）。
	check("5.1 名册 157", gs.airdrop_roster().size(), 157)
	check("5.1 没有免点数", gs.air_no_points, false)

	# 5.2：历史 DZ、免点数、按增援表排批次；波兰旅 DZ 原文「A45.05 or A39.11」待玩家选。
	gs = load_scenario("5.2")
	check("5.2 dz_mode=historical", gs.dz_mode, "historical")
	check("5.2 波兰旅 DZ 待选", gs.dz_alt_marker, "POL")
	check("5.2 两个可选格", gs.dz_alt_options.size(), 2)
	check("5.2 标定窗弹出", gs.dz_active, true)
	check("5.2 11 个已定 + 波兰旅待选", gs.dz_placed_count(), 11)
	var choose45: Dictionary = gs.dz_place("POL", "A45.05")
	check("5.2 选 A45.05", bool(choose45.get("ok", false)), true)
	check("5.2 选后自动确认", bool(choose45.get("confirmed", false)), true)
	check("5.2 12 个历史标记", gs.dz_placed_count(), 12)
	check("5.2 选后关门", gs.dz_active, false)
	# 原文多选格：初设结束前可点已放标记改选；固定历史格不走这条路。
	check("5.2 波兰旅 DZ 可改选", gs.dz_rechoosable("POL"), true)
	var pol_hx := str(gs.dz_marker("POL").get("hex", ""))
	var rechoose: Dictionary = gs.dz_unplace("POL")
	check("5.2 收回多选 DZ", bool(rechoose.get("ok", false)), true)
	check("5.2 收回后待选", gs.dz_alt_marker, "POL")
	check("5.2 收回后仍两格", gs.dz_alt_options.size(), 2)
	check("5.2 收回后标记空", str(gs.dz_marker("POL").get("hex", "")), "")
	check("5.2 重新放回 A45.05", bool(gs.dz_place("POL", pol_hx).get("ok", false)), true)
	check("5.2 放回后重新关门", gs.dz_active, false)
	check("5.2 免点数", gs.air_no_points, true)
	check("5.2 批次 164", gs.air_schedule.size(), 164)
	check("5.2 波兰旅落 A45.05", gs.airdrop_hex_for("INS-0671"),
		gs.profile.normalize_hex("A45.05", gs.hexes))
	check("5.2 第 1 回合有待投", gs.airdrop_has_work(), true)
	# 2.1h：Pilot 不进点名册，1ABN 第一次用滑翔点时免费落到滑翔 DZ/LZ 或邻格。
	var pilot_rows := 0
	for pr in gs.airdrop_roster():
		var pc: Array = gs.unit_defs[str(pr.get("uid", ""))].get("capabilities", [])
		if pc.has("pilot_free_arrival"):
			pilot_rows += 1
	check("5.2 名册不含 Pilot", pilot_rows, 0)
	var glider_uid := ""
	for gr in gs.airdrop_roster():
		if str(gr.get("marker", "")) == "1ABN-DIV" and bool(gs.airdrop_is_glider(str(gr.get("uid", "")))):
			glider_uid = str(gr.get("uid", ""))
			break
	check("5.2 有 1ABN 滑翔算子", glider_uid != "", true)
	var pres: Dictionary = gs.airdrop_drop(glider_uid, 0, 0, 0)
	if bool(pres.get("pending", false)):
		pres = gs.airdrop_confirm_adjust(str(pres.get("hex", "")))
	check("5.2 Pilot 免费到场 7 枚", (pres.get("pilots", []) as Array).size(), 7)
	check("5.2 Pilot 落在 1ABN 滑翔 LZ/DZ", str(pres.get("pilot_hex", "")),
		gs.profile.normalize_hex("A48.22", gs.hexes))
	# 2.1h：到场后不自动摆，挂成待放清单让玩家自己点格放。
	check("5.2 Pilot 待放（等玩家放）", bool(pres.get("pilot_pending", false)), true)
	var ppend: Dictionary = gs.airdrop_pilot_pending()
	check("5.2 Pilot 待放 7 枚", (ppend.get("uids", []) as Array).size(), 7)
	check("5.2 Pilot 允许 7 格（LZ/DZ + 六邻）",
		(ppend.get("options", []) as Array).size(), 7)
	var dz_hex := str(gs.profile.normalize_hex("A48.22", gs.hexes))
	var one: Dictionary = gs.airdrop_pilot_place(dz_hex)
	check("5.2 点 LZ/DZ 放 Pilot", bool(one.get("ok", false)), true)
	check("5.2 放一枚后剩 6", int(one.get("left", 0)), 6)
	var on_dz := 0
	for pu in gs.hex_units_side(dz_hex, "allied"):
		if ((gs.unit_defs.get(str(pu), {}) as Dictionary).get("capabilities", []) as Array) \
				.has("pilot_free_arrival"):
			on_dz += 1
	check("5.2 LZ/DZ 上 1 枚 Pilot", on_dz, 1)
	check("5.2 其余 6 枚兜底就位", gs.airdrop_mod.airdrop_pilot_auto(), 6)
	check("5.2 放完清空待放", gs.airdrop_pilot_pending().is_empty(), true)
	gs.airdrop_drop(gs.airdrop_roster()[0]["uid"], 0, 0, 0)
	check("5.2 免费投送不扣点", int(gs.air_spent.get("airDrop", 0)), 0)

	# 5.3 / 5.4：本作增援表为空，借 5.2 的批次表；同样免点数。
	gs = load_scenario("5.3", 2)
	check("5.3 借 5.2 批次表", gs.air_schedule.size() > 0, true)
	check("5.3 免点数", gs.air_no_points, true)
	check("5.3 6 个历史标记，波兰旅待选", gs.dz_placed_count(), 5)
	check("5.3 选波兰旅 A45.05", bool(gs.dz_place("POL", "A45.05").get("ok", false)), true)
	check("5.3 选后 6 个", gs.dz_placed_count(), 6)
	gs = load_scenario("5.4", 6)
	check("5.4 有批次", gs.air_schedule.size() > 0, true)
	check("5.4 3 个历史标记", gs.dz_placed_count(), 3)
	check("5.4 固定标记保留归属方", gs.dz_side, "allied")

	# 5.12：历史 DZ，只给 101 师 502/506（501 营北上）。
	gs = load_scenario("5.12")
	check("5.12 3 个标记", gs.dz_placed_count(), 3)
	check("5.12 免点数", gs.air_no_points, true)
	check("5.12 固定标记保留归属方", gs.dz_side, "allied")
	check("5.12 501 不在场", gs.dz_marker("101-501").is_empty(), true)
	# 印表（附属剧本 992–1025 行）：T1 502 团 6 枚 + 506 团全团 9 枚 + C/326 1 枚，
	# T2 101 师 A/B/326、377 炮 + 327 团 AT 与 E–H/2 + 401 团 A–D/1，
	# T4 101 师 A–C/81、321、907 + 327 团 A–D/1。501 团与 502 团 1 营（原文 Design Note：
	# 着陆后北上）不在本剧本，师属标记会兜底把它们带进来，靠 excludeUnits 挡掉。
	var by_turn := {}
	for row in gs.air_schedule:
		var t := int(row.get("turn", 1))
		by_turn[t] = int(by_turn.get(t, 0)) + 1
	check("5.12 排期 37 枚", gs.air_schedule.size(), 37)
	check("5.12 T1 16 枚", int(by_turn.get(1, 0)), 16)
	check("5.12 T2 12 枚", int(by_turn.get(2, 0)), 12)
	check("5.12 T4 9 枚", int(by_turn.get(4, 0)), 9)
	var strays := 0
	for row in gs.air_schedule:
		var nm := str(gs.unit_defs[str(row.get("uid", ""))].get("name", ""))
		if nm.contains("/501") \
				or (nm.contains("/502") and not nm.contains("/2/502") and not nm.contains("/3/502")):
			strays += 1
	check("5.12 不含 501 团与 502 团 1 营", strays, 0)
	check("5.12 502 团落 6 枚", gs.airdrop_units("101-502").size(), 6)
	check("5.12 506 团落 9 枚", gs.airdrop_units("101-506").size(), 9)
	var fixed_marker: Dictionary = gs.dz_markers[0]
	var fixed_id := str(fixed_marker.get("id", ""))
	var fixed_hex := str(fixed_marker.get("hex", ""))
	check("5.12 固定历史格不可改", gs.dz_rechoosable(fixed_id), false)
	check("5.12 收回固定格被拒", bool(gs.dz_unplace(fixed_id).get("ok", true)), false)
	check("5.12 固定格落点不变", str(gs.dz_marker(fixed_id).get("hex", "")), fixed_hex)

	# 5.9 / 5.10 / 5.11：先选方案，选历史 DZ 后免点数。
	for sid in ["5.9", "5.10", "5.11"]:
		gs = load_scenario(sid)
		check(sid + " dz_mode=choice", gs.dz_mode, "choice")
		check(sid + " 待选方案时 dz_active", gs.dz_active, true)
		check(sid + " 选前不标定", gs.dz_placed_count(), 0)
		gs.dz_choose("historical")
		if sid == "5.9":
			check(sid + " 选后 3 个已定 + 波兰旅待选", gs.dz_placed_count(), 3)
			check(sid + " 波兰旅 DZ 待选", gs.dz_alt_marker, "POL")
			check(sid + " 选波兰旅 A45.05", bool(gs.dz_place("POL", "A45.05").get("ok", false)), true)
			check(sid + " 选后落满 4 个", gs.dz_placed_count(), 4)
		else:
			check(sid + " 选后落满 4 个", gs.dz_placed_count(), 4)
		check(sid + " 选后免点数", gs.air_no_points, true)
		# 印表把 XXX Corps 的地面进场行（5.10 的 C48.07、5.11 的 E36.17/C31.09）
		# 和空降行印在同一张表：空投批次与名册只能收空降算子，地面部队走普通增援。
		var ground_strays := 0
		for row in gs.air_schedule:
			var gm := str(gs.unit_defs[str(row.get("uid", ""))].get("airborne_mode", ""))
			if gm != "parachute" and gm != "airlanding":
				ground_strays += 1
		check(sid + " 空投批次不含地面增援", ground_strays, 0)
		var roster_strays := 0
		for rr in gs.airdrop_roster():
			var rm := str(gs.unit_defs[str(rr.get("uid", ""))].get("airborne_mode", ""))
			if rm != "parachute" and rm != "airlanding":
				roster_strays += 1
		check(sid + " 空投名册不含地面增援", roster_strays, 0)

	# 原文「A45.05 or A39.11」的另一格：选 A39.11 时波兰旅批次跟着落 A39.11。
	gs = load_scenario("5.2")
	check("5.2 待选波兰旅 DZ", gs.dz_alt_marker, "POL")
	var alt_hx: String = gs.profile.normalize_hex("A39.11", gs.hexes)
	check("5.2 两格都图内", gs.dz_alt_options.has(alt_hx), true)
	check("5.2 选 A39.11", bool(gs.dz_place("POL", alt_hx).get("ok", false)), true)
	check("5.2 波兰旅落 A39.11", gs.airdrop_hex_for("INS-0671"), alt_hx)
	check("5.2 选后仍 12 个标记", gs.dz_placed_count(), 12)

	# 二选一的另一半：自由方案回到 2.1b 手动标定，照常算空投点。
	gs = load_scenario("5.9")
	check("5.9 选自由方案", gs.dz_choose("free"), true)
	check("5.9 自由方案回到 planned", gs.dz_mode, "planned")
	check("5.9 自由方案仍待标定", gs.dz_active, true)
	check("5.9 自由方案照常算点数", gs.air_no_points, false)

	# 5.5–5.8：无空降，开局直接跳过空降阶段。
	for sid in ["5.5", "5.6", "5.7", "5.8"]:
		gs = load_scenario(sid)
		check(sid + " 无空降数据", gs.dz_markers.size(), 0)
		check(sid + " 空降阶段无活可干", gs.airdrop_has_work(), false)
		if gs.active_side == "allied":
			gs.setup_active = false
			gs.phase = gs.Phase.AIR_DROP
			gs.begin_phase()
			check(sid + " 空降阶段自动跳过", gs.phase == gs.Phase.AIR_DROP, false)

	print("RESULT fails=", fails)
	quit()
