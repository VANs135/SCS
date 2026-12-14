extends SceneTree

## INS B6：原文里不印格号的初设条目也要上图。
##  - 5.4「Setup with 1 CW Abn Div except A49.06」→ 4 个 AT 排随 1 CW Abn Div 摆放，
##    候选格只取该编成已落的格，且排除 A49.06；玩家逐枚选格。
##  - 5.5「Setup with any of the above」→ 同上，候选取该条之前列出的编成。
##  - `A47.14 ... 1 CW Abn Div (1 CW Rec Co (-1 step)` 书里少一个右括号，
##    INS-0605 按原文补回并带一步损失；固定格的 "(-1 step)" 也要落。
## 运行：godot --headless --path . --script tests/test_ins_setup_with_formation.gd

const PLATOONS = ["INS-0617", "INS-0629", "INS-0630", "INS-0670"]

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _groups_with_formation(s) -> Array:
	var out: Array = []
	for g in s.setup_groups:
		if bool(g.get("with_formation", false)):
			out.append(g)
	return out


func _run() -> void:
	var s := GameState.new()
	check("INS 5.4 loads", s.load_work("it-never-snows", "5.4"), true)

	var groups := _groups_with_formation(s)
	check("5.4 生成随编成摆放的组", groups.size(), 3)
	var all_ids: Array = []
	for g in groups:
		all_ids.append_array(g.get("unit_ids", []))
		check("「%s」候选不含 A.49.6" % str(g.get("formation", "")),
			(g.get("anchors", []) as Array).has("A.49.6"), false)
		check("「%s」候选都是 1 CW Abn Div 的格" % str(g.get("formation", "")),
			_candidates_are_division_hexes(s, g), true)
	check("4 个 AT 排都进了初设组", all_ids.size(), 4)
	for uid in PLATOONS:
		check("%s 有初设组" % uid, all_ids.has(uid), true)
		check("%s 已在图上" % uid, s.unit_state.has(uid), true)

	# 候选格 = 该编成已落单位的格；翻格子而不是硬编码格号。
	check("5.4 的 1 CW Abn Div 在盘上有 4 格",
		s.hexes_with_formation("1 CW Abn Div", "allied").size(), 4)

	# 书里少右括号的那一枚：按原文补回、带一步损失。
	check("INS-0605 回到 A.47.14",
		str(s.unit_state.get("INS-0605", {}).get("hex", "")), "A.47.14")
	check("INS-0605 开局带一步损失", s.is_step_lost("INS-0605"), true)
	check("INS-0605 的编制", str(s.unit_def("INS-0605").get("name", "")), "1 Recon 1Abn")

	# 固定格的 "(-1 step)" 也要落（A47.21 的 B/10）。
	check("INS-0632 在 A.47.21", str(s.unit_state.get("INS-0632", {}).get("hex", "")), "A.47.21")
	check("INS-0632 开局带一步损失", s.is_step_lost("INS-0632"), true)

	# 5.5 的「any of the above」同样要上图。
	var s5 := GameState.new()
	check("INS 5.5 loads", s5.load_work("it-never-snows", "5.5"), true)
	var g5 := _groups_with_formation(s5)
	check("5.5 生成随编成摆放的组", g5.size(), 3)
	var ids5: Array = []
	for g in g5:
		ids5.append_array(g.get("unit_ids", []))
	for uid in PLATOONS:
		check("5.5 %s 已在图上" % uid, s5.unit_state.has(uid), true)
	check("5.5 的 AT 排都在组里", ids5.size(), 4)
	check("5.5 INS-0605 也在图上", s5.unit_state.has("INS-0605"), true)

	print("FAILS=", fails)
	quit(1 if fails > 0 else 0)


func _candidates_are_division_hexes(s, group: Dictionary) -> bool:
	var ok := true
	var hexes_with: Array = s.hexes_with_formation("1 CW Abn Div", "allied")
	for raw_hx in group.get("anchors", []):
		if not hexes_with.has(str(raw_hx)):
			ok = false
	return ok