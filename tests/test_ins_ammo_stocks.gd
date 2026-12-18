extends SceneTree

## 1.8b 炮兵弹药池的库存口径：
##  - 德军全军一池；盟军每个空降编成各一池（1 空降师 / 82 / 101 / 波兰旅）；
##    XXX 军补给线内无限；
##  - 起始库存按剧本 5.x 原文（scenario json 的 ammo 字段），不是常量；
##  - 每回合补点：德军在**自己的增援阶段**掷 APP3（第 1 回合就掷；5.9–5.12 再 ÷3
##    向下取整），5.5/5.6 是按回合数的固定加点；
##  - 「弹药随黄色炮兵落地」：空降落地就把它所属编成的那份加进池，摔毁也照给；
##  - 剧本明写「不用弹药空投」时（5.5/5.6）空投补给口子关掉。
## 运行：godot --headless --path . --script tests/test_ins_ammo_stocks.gd

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _load(sid: String):
	var s = GameState.new()
	s.load_work("it-never-snows", sid)
	return s


func _run() -> void:
	# ---- 5.1：空降 0 起、德军 25 起；每落地 1 个黄色炮兵 +4 ----
	var s1 = _load("5.1")
	check("5.1 德军 25", s1.ammo_points("AMMO-GER"), 25)
	check("5.1 1 空降师 0", s1.ammo_points("AMMO-1ABN"), 0)
	check("5.1 82 空降师 0", s1.ammo_points("AMMO-82"), 0)
	check("5.1 101 空降师 0", s1.ammo_points("AMMO-101"), 0)
	check("5.1 只有三个空降师池", s1.ammo.has("AMMO-POL"), false)
	check("5.1 XXX 军无限", s1.ammo_points("AMMO-XXX-UNLIM"), -1)
	check("5.1 允许弹药空投", s1.profile.airdrop_ammo_allowed(), true)

	# 波兰旅没炮兵：它的 DZ 上不能投弹药（1.8b 只补给有空投炮兵的三个空降师）。
	var pol_m: Dictionary = s1.dz_marker("POL")
	if not pol_m.is_empty() and str(pol_m.get("hex", "")) == "":
		pol_m["hex"] = str(pol_m.get("historicalHex", ""))
	var gl0: int = s1.airdrop_available_points("glider")
	var pol: Dictionary = s1.airdrop_ammo_point("glider", "POL")
	check("波兰 DZ 拒绝弹药点", bool(pol.get("ok", true)), false)
	check("拒绝理由点到波兰旅",
		str(pol.get("reason", "")).contains("波兰旅没有炮兵"), true)
	check("拒绝不扣滑翔点", s1.airdrop_available_points("glider"), gl0)

	# 弹药随黄色炮兵落地（INS-0608 = 1AL Arty 1Abn，走 1ABN 池）
	var art := "INS-0608"
	check("该单位是要弹药的黄色炮兵", bool(s1.unit_def(art).get("ammo_required", false)), true)
	check("落地前 1ABN 池 0", s1.ammo_points("AMMO-1ABN"), 0)
	s1.profile._ammo_with_landed_unit(s1, art)
	check("黄色炮兵落地 +4", s1.ammo_points("AMMO-1ABN"), 4)
	# 普通步兵落地不加
	var inf := "INS-0671"
	s1.profile._ammo_with_landed_unit(s1, inf)
	check("非黄色单位落地不加", s1.ammo_points("AMMO-1ABN"), 4)

	# ---- 1.8b：能沿 XXX 军补给线追溯的炮兵，弹药无限（池 0 也能打、不扣点） ----
	var s4 = _load("5.4")
	var art4 := "INS-0608"
	check("5.4 该炮走 1ABN 池", str(s4.unit_def(art4).get("ammo_pool", "")), "AMMO-1ABN")
	var xxx_map4: Dictionary = s4.profile._xxx_corps_map(s4)
	var on_line := ""
	for hx in xxx_map4:
		on_line = str(hx)
		break
	check("XXX line has reachable hexes", on_line != "", true)
	var art_home := str(s4.unit_state[art4]["hex"])
	if on_line != "":
		s4.unit_state[art4]["hex"] = on_line
		s4.ammo["AMMO-1ABN"] = 0
		s4.profile._linked_divisions["1st British Airborne Division"] = true
		check("沿 XXX 线：池 0 也能开火", s4.ammo_can_fire(art4), true)
		check("沿 XXX 线：开火不扣点", s4.consume_ammo(art4), true)
		check("沿 XXX 线：池子仍是 0", s4.ammo_points("AMMO-1ABN"), 0)
		# 会师后不再接 DZ 补给：同一格、同一池，先是补给点，会师后立刻断掉。
		s4.unit_state[art4]["hex"] = "A.48.22"
		s4.set_control("A.48.22", "allied")
		s4.profile._linked_divisions.erase("1st British Airborne Division")
		check("未会师：DZ 圈内有补给", s4.profile.unit_in_supply(s4, art4), true)
		s4.profile._linked_divisions["1st British Airborne Division"] = true
		check("会师后：DZ 圈内也不再算补给", s4.profile.unit_in_supply(s4, art4), false)
		# 会师后「无限」来自 XXX 的无限池，前提是这一门炮真能沿 XXX 线追溯；
		# 追溯不到时 DZ 弹药池不再兜底 —— 禁止开火，且不扣池。
		check("会师但没接上 XXX 线：DZ 圈内也禁止开火", s4.ammo_can_fire(art4), false)
		s4.ammo["AMMO-1ABN"] = 2
		check("会师但没接上 XXX 线：拒绝开火", s4.consume_ammo(art4), false)
		check("会师但没接上 XXX 线：师属池不动", s4.ammo_points("AMMO-1ABN"), 2)
		s4.ammo["AMMO-1ABN"] = 0
		s4.set_control("A.48.22", "german")
		# 会师标记撤销后，空降师炮兵的「无限」也随之失效
		s4.unit_state[art4]["hex"] = on_line
		s4.profile._linked_divisions.erase("1st British Airborne Division")
		s4.ammo["AMMO-1ABN"] = 0
		check("未会师：池 0 不能开火", s4.ammo_can_fire(art4), false)
		s4.ammo["AMMO-1ABN"] = 4
		s4.consume_ammo(art4)
		check("未会师：池 4 打一发剩 3", s4.ammo_points("AMMO-1ABN"), 3)
		s4.unit_state[art4]["hex"] = art_home

	# ---- 1.8a：断补时「不耗弹药的炮兵」不能开火 ----
	# 5.7 场上没有黄色炮兵，把一个在场单位按黄色炮参数跑核心判定。
	var s7 = _load("5.7")
	var art7 := "INS-0380"
	s7.unit_defs[art7]["ammo_required"] = true
	s7.unit_defs[art7]["ammo_pool"] = "AMMO-1ABN"
	check("5.7 该单位池子无限", s7.ammo_points("AMMO-1ABN"), -1)
	s7.unit_state[art7]["oos"] = true
	check("断补 + 无限弹药：不能开火", s7.ammo_can_fire(art7), false)
	s7.unit_state[art7]["oos"] = false
	check("有补给 + 无限弹药：能开火", s7.ammo_can_fire(art7), true)

	# ---- 5.3：8 per division ----
	var s3 = _load("5.3")
	check("5.3 1 空降师 8", s3.ammo_points("AMMO-1ABN"), 8)
	check("5.3 82 空降师 8", s3.ammo_points("AMMO-82"), 8)
	check("5.3 101 空降师 8", s3.ammo_points("AMMO-101"), 8)
	check("5.3 德军 25", s3.ammo_points("AMMO-GER"), 25)
	check("波兰旅没有弹药池",
		s3.profile.ammo_pool_for_division("1st Polish Airborne Brigade"), "")

	# ---- 5.5：只在场的 1 空降师拿 9；德军 0 起、第 9 回合起每回合 2；不用弹药空投 ----
	var s5 = _load("5.5")
	check("5.5 1 空降师 9", s5.ammo_points("AMMO-1ABN"), 9)
	check("5.5 82 空降师 0", s5.ammo_points("AMMO-82"), 0)
	check("5.5 德军 0", s5.ammo_points("AMMO-GER"), 0)
	check("5.5 不接受弹药空投", s5.profile.airdrop_ammo_allowed(), false)
	s5.turn = 8
	s5.profile.on_phase_begin(s5, "german", "reinforcement")
	check("5.5 第 8 回合不加", s5.ammo_points("AMMO-GER"), 0)
	s5.turn = 9
	s5.profile.on_phase_begin(s5, "german", "reinforcement")
	check("5.5 第 9 回合 +2", s5.ammo_points("AMMO-GER"), 2)

	# ---- 5.6：盟军一个池，1 起、每回合 +1 ----
	var s6 = _load("5.6")
	check("5.6 盟军单池 1", s6.ammo_points("AMMO-ALLIED"), 1)
	check("5.6 没有 XXX 军池", s6.ammo.has("AMMO-XXX-UNLIM"), false)
	check("5.6 空降师归到单池",
		s6.profile.ammo_pool_for_division("1st British Airborne Division"), "AMMO-ALLIED")
	check("5.6 波兰旅也不并进单池",
		s6.profile.ammo_pool_for_division("1st Polish Airborne Brigade"), "")
	s6.turn = 2
	s6.profile.on_phase_begin(s6, "allied", "reinforcement")
	check("5.6 第 2 回合 +1", s6.ammo_points("AMMO-ALLIED"), 2)

	# ---- 5.7/5.8：空降与德军都无限 ----
	var s7b = _load("5.7")
	check("5.7 1 空降师无限", s7b.ammo_points("AMMO-1ABN"), -1)
	check("5.7 德军无限", s7b.ammo_points("AMMO-GER"), -1)

	# ---- 5.9：德军 2 起，APP3 ÷3 向下取整 ----
	var s9 = _load("5.9")
	check("5.9 德军 2", s9.ammo_points("AMMO-GER"), 2)
	s9.turn = 2
	s9.profile.on_phase_begin(s9, "german", "reinforcement")
	var grew := s9.ammo_points("AMMO-GER") - 2
	check("5.9 APP3 三分之一下取整（1..2 点）", grew >= 1 and grew <= 2, true)

	# 幂等：同一回合再调一次不再加点
	var after := s9.ammo_points("AMMO-GER")
	s9.profile.on_phase_begin(s9, "german", "reinforcement")
	check("同一回合不重复加", s9.ammo_points("AMMO-GER"), after)

	# ---- APP3 表 ----
	var p = s1.profile
	check("APP3 2d6=2 → 3", p.app3_points(2), 3)
	check("APP3 2d6=4 → 3", p.app3_points(4), 3)
	check("APP3 2d6=5 → 4", p.app3_points(5), 4)
	check("APP3 2d6=7 → 5", p.app3_points(7), 5)
	check("APP3 2d6=9 → 6", p.app3_points(9), 6)
	check("APP3 2d6=11 → 7", p.app3_points(11), 7)
	check("APP3 2d6=12 → 8", p.app3_points(12), 8)

	# ---- 5.1 第 1 回合就掷 APP3（1.1 德军序列 + 1.8b，无「从第 2 回合起」） ----
	var s1t1 = _load("5.1")
	s1t1.turn = 1
	s1t1.profile.on_phase_begin(s1t1, "allied", "reinforcement")
	check("5.1 盟军增援阶段不掷德军弹药", s1t1.ammo_points("AMMO-GER"), 25)
	s1t1.profile.on_phase_begin(s1t1, "german", "supply")
	check("5.1 德军补给阶段不掷弹药", s1t1.ammo_points("AMMO-GER"), 25)
	s1t1.profile.on_phase_begin(s1t1, "german", "reinforcement")
	var t1_grew := s1t1.ammo_points("AMMO-GER") - 25
	check("5.1 第 1 回合德军 +3..8", t1_grew >= 3 and t1_grew <= 8, true)
	# 同一回合重进增援阶段不重复掷
	s1t1.profile.on_phase_begin(s1t1, "german", "reinforcement")
	check("5.1 第 1 回合不重复加", s1t1.ammo_points("AMMO-GER") - 25, t1_grew)

	# 新档快照一定带 ammo_replenish_by_side（开局可能是空字典），读回不能当成
	# 「本回合已经发过」，否则开局存档读回后第 1 回合会少掷一次。
	var s_rt = _load("5.1")
	var snap0: Dictionary = s_rt._capture_state()
	var s_rt2 = _load("5.1")
	s_rt2._restore_state(snap0)
	s_rt2.turn = 1
	s_rt2.profile.on_phase_begin(s_rt2, "german", "reinforcement")
	check("开局空档读回后第 1 回合仍掷", s_rt2.ammo_points("AMMO-GER") >= 28, true)

	# 旧档只有单一 ammo_replenish_turn：按旧值给两方兜底，本回合不再补。
	var s_old = _load("5.1")
	var snap_old: Dictionary = s_old._capture_state()
	snap_old.erase("ammo_replenish_by_side")
	snap_old["ammo_replenish_turn"] = 1
	s_old._restore_state(snap_old)
	s_old.turn = 1
	s_old.profile.on_phase_begin(s_old, "german", "reinforcement")
	check("旧档迁移本回合不补", s_old.ammo_points("AMMO-GER"), 25)

	# 真实入口：换到德军回合时 _begin_turn 就会进增援阶段结算。
	var s_flow = _load("5.1")
	s_flow.turn = 1
	s_flow.active_side = "german"
	s_flow._begin_turn()
	check("德军回合入口即掷 APP3", s_flow.ammo_points("AMMO-GER") >= 28, true)

	# ---- 5.1 每回合德军按 APP3 加点（3..8） ----
	s1.turn = 2
	s1.profile.on_phase_begin(s1, "german", "reinforcement")
	var g_grew := s1.ammo_points("AMMO-GER") - 25
	check("5.1 德军每回合 +3..8", g_grew >= 3 and g_grew <= 8, true)

	# ---- 5.1「The ammo arrives safely, even if the artillery unit itself is
	# destroyed on landing」：落点直接消灭（Enclosed / 散落出图）也照给 4 点 ----
	var enc := ""
	for hx in s1.hexes:
		if s1.is_enclosed_hex(str(hx)):
			enc = str(hx)
			break
	check("5.1 地图上存在 Enclosed 格", enc != "", true)
	if enc != "":
		var before: int = s1.ammo_points("AMMO-1ABN")
		var r: Dictionary = s1.profile.resolve_air_drop(s1, "INS-0608", enc, 1, 1, 1)
		check("落 Enclosed 格：单位消灭", bool(r.get("destroyed", false)), true)
		check("落 Enclosed 格：弹药照给 4", s1.ammo_points("AMMO-1ABN") - before, 4)

	# 散落出图（5.1 没有 edge recovery 例外）同样照给。
	var s1b = _load("5.1")
	var dir_rolls := {"N": 1, "NE": 2, "SE": 3, "S": 4, "SW": 5, "NW": 6}
	var edge := ""
	var edge_die := 0
	for hx in s1b.hexes:
		for d in dir_rolls:
			var nk := HexGrid.neighbor_key(str(hx), str(d))
			if nk == "" or not s1b.hexes.has(nk):
				edge = str(hx)
				edge_die = int(dir_rolls[d])
				break
		if edge != "":
			break
	check("5.1 地图上存在出图边格", edge != "", true)
	if edge != "":
		var before2: int = s1b.ammo_points("AMMO-82")
		var r2: Dictionary = s1b.profile.resolve_air_drop(s1b, "INS-0369", edge, edge_die, 2, 1)
		check("散落出图：判出图", bool(r2.get("off_map", false)), true)
		check("散落出图：单位消灭", bool(r2.get("destroyed", false)), true)
		check("散落出图：弹药照给 4", s1b.ammo_points("AMMO-82") - before2, 4)

	print("")
	print("AMMO STOCKS  ", "PASS" if fails == 0 else "FAIL", "  fails=", fails)
	quit(1 if fails > 0 else 0)
