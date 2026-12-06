extends SceneTree

## INS 2.1d：滑翔机散落后「可以」（不是必须）再挪一格；挪完才判损失。
## 方向 1 = 北、距离骰 6 → floor(6/2)=3 格；再修正一格。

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


func _open():
	var gs = load("res://scripts/core/game_state.gd").new()
	gs.load_work("it-never-snows", "5.1", 1)
	gs.dz_place_historical()
	gs.dz_confirm()
	gs.setup_active = false
	gs.phase = gs.Phase.AIR_DROP
	gs.begin_phase()
	return gs


func _first(gs, glider: bool) -> String:
	for row in gs.airdrop_roster():
		var uid := str(row.get("uid", ""))
		if gs.airdrop_is_glider(uid) == glider:
			return uid
	return ""


func _run() -> void:
	var gs = _open()
	var glider := _first(gs, true)
	check("5.1 有滑翔机算子", glider != "", true)

	# 掷骰后挂起：不落子、不扣点，给出散落格与六个方向的目标格。
	var hold: Dictionary = gs.airdrop_drop(glider, 1, 6, 3)
	check("滑翔机先挂起", bool(hold.get("pending", false)), true)
	check("挂起时不落子", gs.unit_state.has(glider), false)
	check("挂起时不扣滑翔点", int(gs.air_spent.get("glider", 0)), 0)
	check("散落 3 格", int(hold.get("steps", 0)), 3)
	var scat := str(hold.get("hex", ""))
	var opts: Array = hold.get("options", [])
	check("待选格 = 散落格 + 邻格", opts.size(), 7)
	check("散落格在选项里", opts.has(scat), true)
	check("待定状态已记录", gs.airdrop_pending().is_empty(), false)
	check("待定时不能投别的算子", bool(gs.airdrop_can_drop(_first(gs, false)).get("ok", true)), false)

	# 点散落格 = 不修正。
	var stay: Dictionary = gs.airdrop_confirm_adjust(scat)
	check("点散落格落人", bool(stay.get("ok", false)), true)
	check("落在散落格", str(stay.get("landing", "")), scat)
	check("未修正标记", bool(stay.get("adjusted", false)), false)
	check("落完清掉待定", gs.airdrop_pending().is_empty(), true)
	check("滑翔点扣 1", int(gs.air_spent.get("glider", 0)), 1)

	# 换一个滑翔机：修正到相邻格。
	gs = _open()
	gs.air_spent["glider"] = 0
	var g2 := _first(gs, true)
	var hold2: Dictionary = gs.airdrop_drop(g2, 1, 6, 3)
	var scat2 := str(hold2.get("hex", ""))
	var nb := ""
	for cand in HexGrid.neighbors(scat2):
		if gs.hexes.has(cand):
			nb = str(cand)
			break
	check("找到相邻格", nb != "", true)
	var moved: Dictionary = gs.airdrop_confirm_adjust(nb)
	check("修正落人", bool(moved.get("ok", false)), true)
	check("落在修正格", str(moved.get("landing", "")), nb)
	check("标记已修正", bool(moved.get("adjusted", false)), true)
	check("修正后落点变了", nb != scat2, true)

	# 不在选项里的格子拒绝。
	gs = _open()
	var g3 := _first(gs, true)
	var hold3: Dictionary = gs.airdrop_drop(g3, 1, 6, 3)
	var far := ""
	for cand in gs.hexes:
		if not (hold3.get("options", []) as Array).has(cand):
			far = cand
			break
	check("远处格拒绝", bool(gs.airdrop_confirm_adjust(far).get("ok", true)), false)
	check("拒绝后待定还在", gs.airdrop_pending().is_empty(), false)

	# 结束阶段时还挂着：按散落格自动落，不卡阶段。
	gs.end_phase()
	check("结束阶段自动结清", gs.airdrop_pending().is_empty(), true)
	check("自动结清已上图", gs.unit_state.has(g3), true)

	# 非滑翔机不受影响：一次落完。
	gs = _open()
	var para := _first(gs, false)
	var res: Dictionary = gs.airdrop_drop(para, 1, 6, 3)
	check("伞兵一次落完", bool(res.get("pending", false)), false)
	check("伞兵已上图", gs.unit_state.has(para), true)
	check("伞兵扣空投点", int(gs.air_spent.get("airDrop", 0)), 1)

	# 免点数剧本：滑翔机也一样走修正流程，但不扣点。
	gs = load("res://scripts/core/game_state.gd").new()
	gs.load_work("it-never-snows", "5.2", 1)
	gs.setup_active = false
	gs.phase = gs.Phase.AIR_DROP
	gs.begin_phase()
	var g4 := _first(gs, true)
	if g4 != "":
		var h4: Dictionary = gs.airdrop_drop(g4, 1, 4, 3)
		check("免点数滑翔机也挂起", bool(h4.get("pending", false)), true)
		var ok4: Dictionary = gs.airdrop_confirm_adjust(str(h4.get("hex", "")))
		check("免点数落人不扣点", int(gs.air_spent.get("glider", 0)), 0)
		check("免点数落人成功", bool(ok4.get("ok", false)), true)

	# 文案：免点数剧本不再写「无空投点 · 本回合到场 N 个」。
	check("免点数不显示点数文案", gs.airdrop_points_text(), "")

	print("RESULT fails=", fails)
	quit()
