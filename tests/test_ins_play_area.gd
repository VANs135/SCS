extends SceneTree

## 剧本战场范围（Playing Area，INS 5.9/5.10/5.11/5.12）：
##  - 数据在 scenario_*.json 的 playAreaSheets（hexrow / row 区间，按图幅）；
##  - hex id 第一段是 hexrow（向北增），第二段是 row（向东增）；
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
