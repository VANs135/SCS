extends SceneTree

## INS 1.6c / 1.15a/b / 2.1e：空降工兵与德军 Pioneer 造渡口回归。
##  - 101 空降师 A/B/C 326 Eng Co 必须按工兵处理（能造渡口、参加 Arnhem 浮桥）；
##  - 空降落地当回合进入常规移动阶段、满足 Emplaced 条件即可造渡口；
##  - 德军 18 个工兵/Pioneer 单位均可造渡口（含装甲型 Pio 107 PzBgd）。
## 运行：godot --headless --path . --script tests/test_ins_airborne_engineer_ferry.gd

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
	var s := GameState.new()
	check("ins state loads", s.load_work("it-never-snows", "5.12"), true)
	s.active_side = "allied"
	s.phase = GameState.Phase.MOVEMENT
	s.begin_phase()

	var sea_a := ""
	var sea_b := ""
	for hx in s.hexes:
		var hxs := str(hx)
		for to in (s._dir_of.get(hxs, {}) as Dictionary).keys():
			var kind := str(s.edge_kind(hxs, str(to))).to_lower()
			if not kind.contains("sea_line") or kind.contains("ferry") or kind.contains("bridge"):
				continue
			if not bool(s.hexes.get(str(to), {}).get("on_map", true)):
				continue
			sea_a = hxs
			sea_b = str(to)
			break
		if sea_a != "":
			break
	check("map has a plain sea-line hexside", sea_a != "" and sea_b != "", true)
	if sea_a == "":
		print("FAILS=", fails)
		quit(1)
		return

	# 101 Abn：A/B/C 326 Eng Co（5.12 第一回合空投 C，第二回合 A/B）
	for uid in ["INS-0413", "INS-0414", "INS-0415"]:
		var def: Dictionary = s.unit_def(uid)
		check(uid + " is engineer", str(def.get("type", "")), "engineer")
		check(uid + " has engineer capabilities",
			def.get("capabilities", []).has("engineer_emplace") \
			and def.get("capabilities", []).has("ferry_creation"), true)
		s._place_unit(uid, sea_a, false)
		s.unit_state[uid]["air_dropped_turn"] = 1
		check(uid + " can create ferry after landing",
			s.is_bridge_engineer(uid) and bool(s.create_ferry(uid, [[sea_a, sea_b]]).get("ok", false)), true)
		s.engineer_works.clear()

	# 德军：全部工兵 + Pio 107 PzBgd 均按 1.6c 处理
	s.active_side = "german"
	s.phase = GameState.Phase.MOVEMENT
	s.begin_phase()
	var german_engineers := 0
	for uid in s.unit_defs:
		if str(s.unit_def(uid).get("side", "")) != "german":
			continue
		if not s.is_bridge_engineer(uid):
			continue
		german_engineers += 1
		s._place_unit(uid, sea_a, false)
		var rf: Dictionary = s.create_ferry(uid, [[sea_a, sea_b]])
		check(uid + " creates ferry", rf.get("ok", false), true)
		if bool(rf.get("ok", false)):
			s.engineer_works.clear()
	check("18 German engineer/pioneer units can build ferries", german_engineers, 18)

	print("FAILS=", fails)
	quit(1 if fails > 0 else 0)