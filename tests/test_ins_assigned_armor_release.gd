extends SceneTree

## INS 2.3 配属装甲（assigned_to_us_airborne）开局初态：
##  - 5.4：101 师配属装甲按剧本初始状态已会师（已释放），82 师尚未；
##    盘面固定 DZ/LZ 标记 3 枚（Pol/82/101），1 Abn Div 那枚原文为德军占领（静态清单第 4 条）。
##  - 5.8：剧本没有任何 DZ/LZ，101 师配属装甲视为已会师。
##  - 5.12：剧本有 101 师 DZ/LZ；82 师 LZ/DZ 在 Map E 之外（B2.32），不能视为已会师。
##  - 5.3/5.10/5.11：在场师都有 LZ/DZ，开局不得自动释放。
## 运行：godot --headless --path . --script tests/test_ins_assigned_armor_release.gd

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var d101 := "attached to 101st US Airborne Division"
	var d82 := "attached to 82nd US Airborne Division"

	# ---------------- 5.4：101 师已会师，82 师尚未 ----------------
	var s4 := GameState.new()
	check("5.4 loads", s4.load_work("it-never-snows", "5.4"), true)
	check("5.4 101st armor starts released", s4.released_divisions.has(d101), true)
	check("5.4 82nd armor starts unreleased", s4.released_divisions.has(d82), false)
	check("5.4 released division count", s4.released_divisions.size(), 1)
	check("5.4 101st armor unit exists on map", s4.unit_state.has("INS-0660"), true)
	check("5.4 82nd armor unit exists on map", s4.unit_state.has("INS-0655"), true)
	check("5.4 101st armor is free of XXX boundary",
		s4.profile.unit_bound_by_xxx_boundary(s4, "INS-0660"), false)
	check("5.4 101st armor may attack", s4.profile.unit_may_attack(s4, "INS-0660"), true)
	check("5.4 101st second armor unit is also released",
		s4.profile.unit_bound_by_xxx_boundary(s4, "INS-0665"), false)
	check("5.4 82nd armor still bound by XXX boundary",
		s4.profile.unit_bound_by_xxx_boundary(s4, "INS-0655"), true)
	check("5.4 82nd armor cannot attack before release",
		s4.profile.unit_may_attack(s4, "INS-0655"), false)
	check("5.4 board has 3 fixed DZ/LZ markers", s4.dz_markers.size(), 3)
	check("5.4 static airborne DZ list has 4 entries (1 captured)",
		(s4.scenario.get("supply", {}) as Dictionary).get("airborne_dz", []).size(), 4)
	check("5.4 1 Abn Div captured LZ/DZ starts German-held", s4.control_of("A.48.22"), "german")

	# ---------------- 5.8：无 DZ/LZ -> 101 师视为已会师 ----------------
	var s8 := GameState.new()
	check("5.8 loads", s8.load_work("it-never-snows", "5.8"), true)
	check("5.8 has no DZ/LZ markers", s8.dz_markers.size(), 0)
	check("5.8 101st armor treated as released", s8.released_divisions.has(d101), true)
	check("5.8 82nd is not in scenario so not seeded", s8.released_divisions.has(d82), false)
	check("5.8 101st armor unit is on map", s8.unit_state.has("INS-0660"), true)
	check("5.8 101st armor is free of XXX boundary",
		s8.profile.unit_bound_by_xxx_boundary(s8, "INS-0660"), false)
	check("5.8 101st armor may attack", s8.profile.unit_may_attack(s8, "INS-0660"), true)

	# ---------------- 5.12：82 师 LZ/DZ 在地图外，不能视为已会师 ----------------
	var s12 := GameState.new()
	check("5.12 loads", s12.load_work("it-never-snows", "5.12"), true)
	check("5.12 82nd armor stays unreleased", s12.released_divisions.has(d82), false)
	check("5.12 101st armor stays unreleased", s12.released_divisions.has(d101), false)
	check("5.12 82nd armor bound by XXX boundary",
		s12.profile.unit_bound_by_xxx_boundary(s12, "INS-0655"), true)
	check("5.12 101st armor bound by XXX boundary",
		s12.profile.unit_bound_by_xxx_boundary(s12, "INS-0660"), true)
	check("5.12 82nd LZ/DZ hex exists on map but is off play area",
		s12.hexes.has("B.2.32") and not s12.profile.in_play_area("B.2.32"), true)

	# ---------------- 有 LZ/DZ 的剧本不自动释放 ----------------
	var s3 := GameState.new()
	check("5.3 loads", s3.load_work("it-never-snows", "5.3"), true)
	check("5.3 starts without released divisions", s3.released_divisions.is_empty(), true)
	check("5.3 82nd armor bound by XXX boundary",
		s3.profile.unit_bound_by_xxx_boundary(s3, "INS-0655"), true)
	var s10 := GameState.new()
	check("5.10 loads", s10.load_work("it-never-snows", "5.10"), true)
	check("5.10 starts without released divisions", s10.released_divisions.is_empty(), true)
	check("5.10 82nd armor bound by XXX boundary",
		s10.profile.unit_bound_by_xxx_boundary(s10, "INS-0655"), true)
	var s11 := GameState.new()
	check("5.11 loads", s11.load_work("it-never-snows", "5.11"), true)
	check("5.11 starts without released divisions", s11.released_divisions.is_empty(), true)
	check("5.11 101st armor bound by XXX boundary",
		s11.profile.unit_bound_by_xxx_boundary(s11, "INS-0660"), true)

	print("TOTAL FAIL=", fails)
	quit(1 if fails > 0 else 0)