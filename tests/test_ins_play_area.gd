extends SceneTree

## 剧本战场范围（Playing Area，INS 5.5–5.12）：
##  - 数据在 scenario_*.json 的 playAreaSheets（hexrow / row 区间，按图幅）；
##  - hex id 第一段是 hexrow（向北增），第二段是 row（向西增，row 0 靠东）；
##  - 范围外的格 step_cost 返回 INF，move_block_reason 给玩家一句原因；
##  - 没写 playAreaSheets 的剧本不设限。
## 运行：godot --headless --path . --script tests/test_ins_play_area.gd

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
	# 5.5：A42.xx, A51.xx, Axx.08, Axx.18
	var s5 = _load("5.5")
	check("5.5 A.42.8 在内（角点）", s5.profile.in_play_area("A.42.8"), true)
	check("5.5 A.51.18 在内（角点）", s5.profile.in_play_area("A.51.18"), true)
	check("5.5 A.41.10 在外（42 以南）", s5.profile.in_play_area("A.41.10"), false)
	check("5.5 A.52.10 在外（51 以北）", s5.profile.in_play_area("A.52.10"), false)
	check("5.5 A.45.7 在外（08 以东）", s5.profile.in_play_area("A.45.7"), false)
	check("5.5 A.45.19 在外（18 以西）", s5.profile.in_play_area("A.45.19"), false)
	check("5.5 B 图不在战场", s5.profile.in_play_area("B.45.10"), false)

	# 5.6：Axx.15, Axx.03, A46.xx, A54.xx
	var s6 = _load("5.6")
	check("5.6 A.46.3 在内（角点）", s6.profile.in_play_area("A.46.3"), true)
	check("5.6 A.54.15 在内（角点）", s6.profile.in_play_area("A.54.15"), true)
	check("5.6 A.45.10 在外", s6.profile.in_play_area("A.45.10"), false)
	check("5.6 A.55.10 在外", s6.profile.in_play_area("A.55.10"), false)
	check("5.6 A.50.2 在外（03 以东）", s6.profile.in_play_area("A.50.2"), false)
	check("5.6 A.50.16 在外（15 以西）", s6.profile.in_play_area("A.50.16"), false)

	# 5.7：A & B 17.xx..36.xx；A 图 row 1..10，B 图 row 30..35（Bxx.30 是靠
	# A 的那条边，A.30.1 的邻格是 B.31.35，所以 B 的接缝侧是 row 35）
	var s7 = _load("5.7")
	check("5.7 A.17.1 在内（角点）", s7.profile.in_play_area("A.17.1"), true)
	check("5.7 A.36.10 在内（角点）", s7.profile.in_play_area("A.36.10"), true)
	check("5.7 A.16.5 在外（17 以南）", s7.profile.in_play_area("A.16.5"), false)
	check("5.7 A.37.5 在外（36 以北）", s7.profile.in_play_area("A.37.5"), false)
	check("5.7 A.30.11 在外（10 以西）", s7.profile.in_play_area("A.30.11"), false)
	check("5.7 B.17.30 在内", s7.profile.in_play_area("B.17.30"), true)
	check("5.7 B.36.35 在内", s7.profile.in_play_area("B.36.35"), true)
	check("5.7 B.17.29 在外（30 以东）", s7.profile.in_play_area("B.17.29"), false)
	check("5.7 B.17.0 在外（远端）", s7.profile.in_play_area("B.17.0"), false)
	check("5.7 C 图不在战场", s7.profile.in_play_area("C.30.5"), false)

	# 5.8：C1.xx, C40.xx, Cxx.01, Cxx.35
	var s8 = _load("5.8")
	check("5.8 C.1.1 在内（角点）", s8.profile.in_play_area("C.1.1"), true)
	check("5.8 C.40.35 在内（角点）", s8.profile.in_play_area("C.40.35"), true)
	check("5.8 C.41.10 在外", s8.profile.in_play_area("C.41.10"), false)
	check("5.8 C.20.36 在外（35 以西）", s8.profile.in_play_area("C.20.36"), false)
	check("5.8 A 图不在战场", s8.profile.in_play_area("A.20.10"), false)

	# 5.9：Map A north of 34.xx inclusive
	var s9 = _load("5.9")
	check("5.9 A.34 在内（边界含）", s9.profile.in_play_area("A.34.10"), true)
	check("5.9 A.33 在外", s9.profile.in_play_area("A.33.10"), false)
	check("5.9 A.62 在内", s9.profile.in_play_area("A.62.10"), true)
	check("5.9 B 图不在战场", s9.profile.in_play_area("B.34.10"), false)

	# 5.10：A/B 图 hexrow ≤ 42，C/D 图 hexrow ≥ 48；A、C 图 row ≤ 17（东半，
	# 贴图里北朝右，row 增大朝西）
	var s10 = _load("5.10")
	check("5.10 A.42.17 在内（角点）", s10.profile.in_play_area("A.42.17"), true)
	check("5.10 A.42.16 在内（东侧）", s10.profile.in_play_area("A.42.16"), true)
	check("5.10 A.42.18 在外（17 以西）", s10.profile.in_play_area("A.42.18"), false)
	check("5.10 A.43.17 在外（42 以北）", s10.profile.in_play_area("A.43.17"), false)
	check("5.10 B.42.0 在内（角点）", s10.profile.in_play_area("B.42.0"), true)
	check("5.10 B.42.30 在内（B 图全幅）", s10.profile.in_play_area("B.42.30"), true)
	check("5.10 B.43.0 在外", s10.profile.in_play_area("B.43.0"), false)
	check("5.10 C.48.17 在内（角点）", s10.profile.in_play_area("C.48.17"), true)
	check("5.10 C.47.17 在外", s10.profile.in_play_area("C.47.17"), false)
	check("5.10 C.48.18 在外（17 以西）", s10.profile.in_play_area("C.48.18"), false)
	check("5.10 D.48.30 在内", s10.profile.in_play_area("D.48.30"), true)

	# 5.10 的官方初设 B43.33 Huissen Flak 落在范围外一格。原文就是这么写的，
	# 该单位 movement=0（Na）、no_move_no_zoc，摆着不动也走不动，所以按原文保留：
	# 能正常摆盘、能被打，只是自己出不了这格（目标格在界内时判定照常放行）。
	check("5.10 B43.33 在范围外（原文如此）", s10.profile.in_play_area("B.43.33"), false)
	check("5.10 INS-0010 摆盘", str(s10.unit_state.get("INS-0010", {}).get("hex", "")), "B.43.33")
	check("5.10 INS-0010 存活", s10.is_alive("INS-0010"), true)
	check("5.10 INS-0010 无移动力", int(s10.unit_def("INS-0010").get("movement", -1)), 0)
	check("5.10 从 B43.33 进界内不被范围拦",
		s10.profile.move_block_reason(s10, "INS-0010", "B.42.33"), "")

	# 5.11：Map E hexrow ≥ 36，C/D 图 hexrow ≤ 31，D 图 west of 18 = row ≥ 18
	var s11 = _load("5.11")
	check("5.11 E_Top.36 在内（边界含）", s11.profile.in_play_area("E_Top.36.20"), true)
	check("5.11 E_Top.35 在外", s11.profile.in_play_area("E_Top.35.20"), false)
	check("5.11 E_Bot.36 在内", s11.profile.in_play_area("E_Bot.36.5"), true)
	check("5.11 E_Bot.35 在外", s11.profile.in_play_area("E_Bot.35.5"), false)
	check("5.11 C.31.35 在内（角点）", s11.profile.in_play_area("C.31.35"), true)
	check("5.11 C.32 在外", s11.profile.in_play_area("C.32.10"), false)
	check("5.11 D.31.18 在内（角点）", s11.profile.in_play_area("D.31.18"), true)
	check("5.11 D.31.20 在内（18 以西）", s11.profile.in_play_area("D.31.20"), true)
	check("5.11 D.31.17 在外（18 以东）", s11.profile.in_play_area("D.31.17"), false)
	check("5.11 C.31.36 在外（四角只到 35）", s11.profile.in_play_area("C.31.36"), false)
	check("5.11 E_Top.62.36 在外（四角只到 E36.35）", s11.profile.in_play_area("E_Top.62.36"), false)
	check("5.11 E_Top.62.35 在内（北界角点）", s11.profile.in_play_area("E_Top.62.35"), true)
	check("5.11 D.31.35 在内（北界角点）", s11.profile.in_play_area("D.31.35"), true)
	check("5.11 A 图不在战场", s11.profile.in_play_area("A.40.10"), false)

	# 5.12：整张 Map E
	var s12 = _load("5.12")
	check("5.12 E 图内", s12.profile.in_play_area("E_Bot.30.5"), true)
	check("5.12 A 图不在战场", s12.profile.in_play_area("A.40.10"), false)

	# 没写范围的剧本不设限
	var s1 = _load("5.1")
	check("5.1 无范围限制(A)", s1.profile.in_play_area("A.10.10"), true)
	check("5.1 无范围限制(E)", s1.profile.in_play_area("E_Bot.5.5"), true)

	# 内核：范围外进不去（step_cost = INF），范围内照常
	var uid := ""
	for u in s9.unit_defs:
		if str(s9.unit_side(u)) == "german":
			uid = u
			break
	if uid == "":
		check("5.9 找到德军单位", false, true)
	else:
		var in_cost: float = s9.step_cost(uid, "A.34.10", "A.34.11")
		var out_cost: float = s9.step_cost(uid, "A.34.10", "A.33.10")
		check("5.9 范围内可进入", in_cost < 100.0, true)
		check("5.9 范围外 INF", out_cost >= 100.0, true)
		check("5.9 拦截原因", s9.profile.move_block_reason(s9, uid, "A.33.10"), "超出本剧本战场范围")
		check("5.9 范围内无该原因", s9.profile.move_block_reason(s9, uid, "A.34.11") != "超出本剧本战场范围", true)

	print("")
	if fails == 0:
		print("TOTAL PASS (play area)")
	else:
		print("TOTAL FAILS = ", fails)
	quit()
