extends SceneTree

## INS APP9：聚落地形的战斗效果
##  - Village/Fort：守方 Left 1 Shift，弹幕 +1，禁止突袭；
##  - City：守方 Left 1 Shift 且使用 Alternate Result，弹幕 +2，禁止突袭；
##  - Woods：Left 1 Shift，弹幕 -1，禁止突袭；
##  - Clear：无修正，允许突袭。
## Alternate Result 下守方只取结果串里的 d#，忽略 D# 与 r#。

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, " got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var st := GameState.new()
	check("5.6 loads", st.load_work("it-never-snows", "5.6"), true)
	st.setup_active = false

	# A.49.6 是阿纳姆城区；A.47.5 是 Grabner 所在的村落。
	check("Arnhem A49.6 is City", st.terrain_names("A.49.6").has("City"), true)
	check("City left shift", st.defender_shift("A.49.6"), -1)
	check("City requests alternate result", st.alternate_result("A.49.6"), true)
	check("City barrage +2", st.terrain_barrage_mod("A.49.6"), 2)
	check("City blocks overrun", st.overrun_allowed_hx("A.49.6"), false)

	check("A47.5 is Village", st.terrain_names("A.47.5").has("Village"), true)
	check("Village left shift", st.defender_shift("A.47.5"), -1)
	check("Village does not request alternate", st.alternate_result("A.47.5"), false)
	check("Village barrage +1", st.terrain_barrage_mod("A.47.5"), 1)
	check("Village blocks overrun", st.overrun_allowed_hx("A.47.5"), false)

	check("Woods left shift", st.defender_shift("A.52.13"), -1)
	check("Woods barrage -1", st.terrain_barrage_mod("A.52.13"), -1)
	check("Woods blocks overrun", st.overrun_allowed_hx("A.52.13"), false)
	check("Clear has no shift", st.defender_shift("A.48.12"), 0)
	check("Clear allows overrun", st.overrun_allowed_hx("A.48.12"), true)

	# 战斗预览必须把 City 的 -1 与 alternate 同时带给玩家，不能只显示一半。
	var atk := ""
	for uid in st.unit_state:
		if st.unit_side(uid) == "german" and st.attack_strength(uid, "A.49.6", false) > 0:
			atk = str(uid)
			break
	check("a German attacker exists", atk != "", true)
	var preview := st.preview_combat("A.49.6", [atk]) if atk != "" else {}
	check("city preview shift", int(preview.get("shift", 0)), -1)
	check("city preview alternate", bool(preview.get("alternate", false)), true)

	var alt := st.parse_combat_result("A1D1r2d2", true)
	check("alternate uses d# step loss", int(alt["def_loss"]), 2)
	check("alternate ignores D# retreat", int(alt["def_retreat"]), 0)
	check("alternate keeps attacker result", int(alt["atk_loss"]), 1)
	var alt_none := st.parse_combat_result("A1D1r2", true)
	check("alternate without d# has no defender loss", int(alt_none["def_loss"]), 0)
	check("alternate without d# has no defender retreat", int(alt_none["def_retreat"]), 0)
	var normal := st.parse_combat_result("A1D1r2d2", false)
	check("normal result uses D# step loss", int(normal["def_loss"]), 1)
	check("normal result uses r# retreat", int(normal["def_retreat"]), 2)

	print("CITY-COMBAT FAILS=", fails)
	quit(1 if fails > 0 else 0)
