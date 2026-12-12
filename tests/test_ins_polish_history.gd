extends SceneTree

## 5.2 历史空投表的波兰旅批次：第 4 回合仅 AT 连到 A49.18，
## 第 8 回合主力 10 个连到 A45.05；第 1 回合名册不得出现波兰旅。
## 5.1 原文是自由标定，第 1 回合可投波兰旅（不受 5.2 的历史表约束）。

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
	gs.load_work("it-never-snows", sid, 0)
	gs.turn = turn
	return gs


func polish_rows(gs, only_turn := 0) -> Array:
	var out: Array = []
	for row in gs.airdrop_roster():
		var d: Dictionary = gs.unit_defs.get(str(row.get("uid", "")), {})
		if str(d.get("division", "")) != "1st Polish Airborne Brigade":
			continue
		if only_turn > 0 and int(row.get("turn", 0)) != only_turn:
			continue
		out.append(row)
	return out


func _run() -> void:
	# 5.2 第 1 回合：历史表里波兰旅的批次在 T4/T8，首回合名册不能有波兰旅。
	var gs = load_scenario("5.2", 1)
	check("5.2 T1 波兰旅 0", polish_rows(gs).size(), 0)

	# 5.2 第 4 回合：仅 AT Pol AT Co（INS-0670）到历史格 A49.18。
	gs = load_scenario("5.2", 4)
	var t4 := polish_rows(gs)
	check("5.2 T4 波兰旅 1", t4.size(), 1)
	if t4.size() == 1:
		check("5.2 T4 单位", str(t4[0].get("uid", "")), "INS-0670")
		check("5.2 T4 落点", str(t4[0].get("hex", "")),
			gs.profile.normalize_hex("A49.18", gs.hexes))

	# 5.2 第 8 回合：波兰旅主力 10 个连（INS-0671–INS-0680）到 A45.05。
	gs = load_scenario("5.2", 8)
	var t8 := polish_rows(gs, 8)
	check("5.2 T8 波兰旅 10", t8.size(), 10)
	var refs: Array = []
	var hexes := {}
	for row in t8:
		refs.append(str(row.get("uid", "")))
		hexes[str(row.get("hex", ""))] = true
	refs.sort()
	check("5.2 T8 单位齐全", refs, [
		"INS-0671", "INS-0672", "INS-0673", "INS-0674", "INS-0675",
		"INS-0676", "INS-0677", "INS-0678", "INS-0679", "INS-0680",
	])
	check("5.2 T8 落点 A45.05", hexes.keys(),
		[gs.profile.normalize_hex("A45.05", gs.hexes)])

	# 5.2 波兰旅 DZ 原文「A45.05 or A39.11」：开局待选，选 A39.11 后 T8 主力改落 A39.11。
	gs = load_scenario("5.2", 1)
	check("5.2 波兰旅 DZ 待选", gs.dz_alt_marker, "POL")
	check("5.2 两个可选格", gs.dz_alt_options,
		[gs.profile.normalize_hex("A45.05", gs.hexes),
		 gs.profile.normalize_hex("A39.11", gs.hexes)])
	var alt_res: Dictionary = gs.dz_place("POL", "A39.11")
	check("5.2 选 A39.11", bool(alt_res.get("ok", false)), true)
	check("5.2 选后自动确认", bool(alt_res.get("confirmed", false)), true)
	check("5.2 选后关门", gs.dz_active, false)
	gs.turn = 8
	var t8_alt := polish_rows(gs, 8)
	check("5.2 选 A39.11 后 T8 10", t8_alt.size(), 10)
	var alt_hexes := {}
	for row in t8_alt:
		alt_hexes[str(row.get("hex", ""))] = true
	check("5.2 选 A39.11 后 T8 落点", alt_hexes.keys(),
		[gs.profile.normalize_hex("A39.11", gs.hexes)])

	# 5.1 原文是自由标定：第 1 回合可投波兰旅，不被 5.2 历史表牵制。
	gs = load_scenario("5.1", 1)
	gs.dz_place_historical()
	check("5.1 自由方案 T1 波兰旅 11", polish_rows(gs).size(), 11)

	print("RESULT fails=", fails)
	quit()
