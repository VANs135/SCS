extends SceneTree

## INS 2.5 离图炮兵：
##  - 炮台在 Map E 的 “0” 行（不在盘上），射程 = 目标 hexrow ≤ 炮台 range；
##  - 第 1–2 回合免观察员，第 3 回合起要相邻友军观察；
##  - 作品可改口径：5.5/5.6/5.7 全图可打但一开始就要观察员，5.9 只打 A51.xx 以南；
##  - 每枚炮台每回合只打一发，弹药照常扣。
## 运行：godot --headless --path . --script tests/test_ins_offmap_artillery.gd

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


func _barrage_phase(s) -> void:
	s.phase = int(s.PHASE_BY_ID.get("barrage", -1))


## 空降兵第 3 回合才落地，测试里直接摆一枚本方地面单位到目标邻格，验证“要有观察员”。
func _plant_spotter(s, side: String, target: String) -> String:
	var spotter := ""
	for uid in s.unit_defs:
		if str(s.unit_side(uid)) != side or s.is_artillery(uid):
			continue
		if int(s.unit_def(uid).get("steps", 0)) <= 0:
			continue
		spotter = str(uid)
		break
	if spotter == "":
		return ""
	var n := HexGridScript.neighbors(target)
	for hx in n:
		if s.hexes.has(str(hx)):
			s.unit_state[spotter] = {"hex": str(hx), "mp_spent": 0.0, "moved": false,
				"attacked": false, "dg": false, "barraged_turn": -1, "steps_lost": 0}
			return spotter
	return ""


func _run() -> void:
	var s := GameState.new()
	check("5.1 loads", s.load_work("it-never-snows", "5.1"), true)
	check("5.1 有离图炮池", s.offmap != null, true)
	check("5.1 池 5 枚", s.offmap_units("allied").size(), 5)
	check("5.1 无德军离图炮", s.offmap_units("german").size(), 0)

	var u20 = s.offmap.find("INS-0463")   # range 20
	var u16 = s.offmap.find("INS-0465")   # range 16
	check("INS-0463 range", int(u20.get("range", 0)), 20)
	check("默认口径 Map E 行号", str(u20.get("region", "")), "map_e_row")
	check("默认第 1 回合免观察员", bool(u20.get("always_spotter", true)), false)

	# 射程：hexrow ≤ range，且只在 Map E
	check("E_Top.20.20 在射程", s.offmap.in_range(s, u20, "E_Top.20.20"), true)
	check("E_Top.21.20 超程", s.offmap.in_range(s, u20, "E_Top.21.20"), false)
	check("E_Bot.16.10 在射程", s.offmap.in_range(s, u16, "E_Bot.16.10"), true)
	check("E_Top.17.20 超程(16)", s.offmap.in_range(s, u16, "E_Top.17.20"), false)
	check("A.5.10 不在 Map E", s.offmap.in_range(s, u20, "A.5.10"), false)
	check("B.5.10 不在 Map E", s.offmap.in_range(s, u20, "B.5.10"), false)

	# 第 1–2 回合免观察员：没有相邻友军也能开火
	_barrage_phase(s)
	var t1: Array = s.offmap.targets(s, "INS-0463")
	check("第 1 回合有目标", t1.size() > 0, true)
	for hx in t1:
		check("目标都在 Map E 且 ≤20 行 " + str(hx),
			(str(hx).begins_with("E_Top.") or str(hx).begins_with("E_Bot."))
			and s.offmap.hexrow_of(str(hx)) <= 20, true)

	# 第 3 回合起：无观察员打不了，有观察员才能打
	s.turn = 3
	check("第 3 回合无观察员=0 目标", s.offmap.targets(s, "INS-0463").size(), 0)
	var sp := _plant_spotter(s, "allied", str(t1[0]))
	check("找到友军做观察员", sp != "", true)
	check("第 3 回合有观察员可打", s.offmap.targets(s, "INS-0463").has(str(t1[0])), true)
	s.unit_state.erase(sp)
	s.turn = 1

	# 开火：结算、标记已射、弹药扣除、同回合不能再打
	var target := str(t1[0])
	var enemy_before := s.enemy_units_at(target, "allied").size()
	var r: Dictionary = s.offmap_fire("INS-0463", target)
	check("开火成功", bool(r.get("ok", false)), true)
	check("开火带 offmap 标记", bool(r.get("offmap", false)), true)
	check("结果有骰点", r.has("roll") and r.has("modified"), true)
	check("结果带 DG 判定", r.has("dg"), true)
	check("开火后本回合不可再打", s.offmap.targets(s, "INS-0463").size(), 0)
	check("记下已射回合", int(s.offmap.fired.get("INS-0463", 0)), 1)
	check("该格计入炮击次数", int(s.barrage.counts.get(target, 0)) >= 1, true)
	if bool(r.get("dg", false)):
		check("DG 后目标仍有兵或已被消灭", s.enemy_units_at(target, "allied").size() <= enemy_before, true)

	# 回合开始清空已射标记（下一回合同一门炮还能打）
	s.offmap.begin_turn(s)
	check("新回合清空已射", s.offmap.fired.is_empty(), true)

	# 存档/读档保留已射标记
	s.turn = 1
	s.offmap.fired["INS-0463"] = 1
	var snap: Dictionary = s._capture_state()
	s.offmap.fired.clear()
	s._restore_state(snap)
	check("读档恢复已射", int(s.offmap.fired.get("INS-0463", 0)), 1)

	# 5.5：战场范围内可打（原文 "anywhere in the play area"）、但一直要观察员；
	# 德军炮台第 9 回合才到
	var s5 := GameState.new()
	check("5.5 loads", s5.load_work("it-never-snows", "5.5"), true)
	var a5 = s5.offmap.find("INS-0464")
	check("5.5 口径=战场范围内", str(a5.get("region", "")), "any")
	check("5.5 一直要观察员", bool(a5.get("always_spotter", false)), true)
	check("5.5 范围内 A.45.10", s5.offmap.in_range(s5, a5, "A.45.10"), true)
	check("5.5 范围外 A.20.10", s5.offmap.in_range(s5, a5, "A.20.10"), false)
	check("5.5 范围外(北) A.52.10", s5.offmap.in_range(s5, a5, "A.52.10"), false)
	check("5.5 范围外(西) A.45.19", s5.offmap.in_range(s5, a5, "A.45.19"), false)
	var g5 = s5.offmap.find("INS-0044")
	check("5.5 德军炮台第 9 回合到", s5.offmap.available_turn(g5), 9)
	check("5.5 第 1 回合未到场未可用", s5.offmap.is_available(s5, g5), false)
	s5.turn = 9
	# 5.5 德军弹药 0 起，第 9 回合起每回合 +2（剧本原文）；补上这 2 点才打得响。
	s5.add_ammo("AMMO-GER", 2)
	_barrage_phase(s5)
	check("5.5 第 9 回合可用", s5.offmap.is_available(s5, g5), true)

	# 5.9：只打 A51.xx 以南（hexrow ≤ 51，A 图 col 1..62）
	var s9 := GameState.new()
	check("5.9 loads", s9.load_work("it-never-snows", "5.9"), true)
	var u9 = s9.offmap.find("INS-0464")
	check("5.9 口径=A51 以南", str(u9.get("region", "")), "a_south_51")
	check("5.9 A.51.10 可打（含边界）", s9.offmap.in_range(s9, u9, "A.51.10"), true)
	check("5.9 A.50.10 可打（南侧）", s9.offmap.in_range(s9, u9, "A.50.10"), true)
	check("5.9 A.1.10 可打（南缘）", s9.offmap.in_range(s9, u9, "A.1.10"), true)
	check("5.9 A.52.10 不可打（北侧）", s9.offmap.in_range(s9, u9, "A.52.10"), false)
	check("5.9 A.59.10 不可打", s9.offmap.in_range(s9, u9, "A.59.10"), false)
	check("5.9 B.51.10 不可打（非 A 图）", s9.offmap.in_range(s9, u9, "B.51.10"), false)

	# 没有池的作品不装模块，UI 也就不出入口
	var s3 := GameState.new()
	check("5.3 loads", s3.load_work("it-never-snows", "5.3"), true)
	check("5.3 无离图炮", s3.offmap == null, true)
	check("5.3 目标接口返回空", s3.offmap_targets("INS-0463").size(), 0)

	print("")
	if fails == 0:
		print("TOTAL PASS (offmap artillery)")
	else:
		print("TOTAL FAILS = ", fails)
	quit()
