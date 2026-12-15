extends SceneTree

## SCS 12.1 / INS 1.8a：补给迹线只需要一条通到补给源的通路，剧本的战场范围
## 限制的是「单位能到哪、能在哪开局」，不是「补给能走多远」。所以 5.6 南岸
## 那三枚德军（1/Aufk Grabner、3/Aufk Grabner、4/216 75mm）虽然出不了
## A46.xx–A54.xx，但可以沿地图绕到西侧的莱茵河渡口（Driel/Heveadorp）接上
## 北岸的德军补给网；5.10 越出 south of 42.xx 的 Huissen Flak 同理。
## 运行：godot --headless --path . --script tests/test_ins_supply_outside_area.gd

const GameStateScript = preload("res://scripts/core/game_state.gd")

var fails := 0


func check(name: String, got, want) -> void:
	if got == want:
		print("PASS  ", name)
	else:
		fails += 1
		print("FAIL  ", name, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	# 1) 5.6：南岸三枚有补；单位本身仍被范围拦住。
	var s = GameStateScript.new()
	check("5.6 能载入", s.load_work("it-never-snows", "5.6"), true)
	var p = s.profile
	var gmap: Dictionary = p.supply_map_for(s, "german")
	var grabner: Array = []
	for uid in s.unit_state:
		if not s.is_alive(uid) or s.unit_side(uid) != "german":
			continue
		var hx := str(s.unit_state[uid].get("hex", ""))
		if hx == "A.47.5" or hx == "A.47.8":
			grabner.append(uid)
	check("5.6 南岸三枚在场", grabner.size(), 3)
	var oos: Array = []
	for uid in grabner:
		if not gmap.has(str(s.unit_state[uid].get("hex", ""))):
			oos.append(str(s.unit_state[uid].get("hex", "")))
	check("5.6 南岸三枚有补", oos, [])
	# 渡口两岸要真的进了补给网（说明走的是西侧渡口方向）
	check("5.6 补给网含西岸 A.44.14", gmap.has("A.44.14"), true)
	check("5.6 补给网含北岸 A.43.15", gmap.has("A.43.15"), true)
	# 但单位仍不能到范围外：A.45.5（hexrow 45 < 46）不算常规可进入
	var probe_uid := str(grabner[0])
	check("5.6 单位不能进界外 A.45.5", s.can_enter_for_zoc(probe_uid, "A.47.5", "A.45.5"), false)
	check("5.6 单位仍能正常走出 A.47.6", s.can_enter_for_zoc(probe_uid, "A.47.5", "A.47.6"), true)

	# 2) 5.10：越界的 Huissen Flak 有补（它不是被敌人切断，是被范围切在外面）
	var s2 = GameStateScript.new()
	check("5.10 能载入", s2.load_work("it-never-snows", "5.10"), true)
	var g2: Dictionary = s2.profile.supply_map_for(s2, "german")
	check("5.10 Huissen Flak B.43.33 有补", g2.has("B.43.33"), true)

	# 3) 反例：被敌占格/敌 ZOC 切断仍然断补，范围放开不等于无敌补给
	var s3 = GameStateScript.new()
	check("5.6 反例能载入", s3.load_work("it-never-snows", "5.6"), true)
	var ally_hx := ""
	for uid in s3.unit_state:
		if s3.is_alive(uid) and s3.unit_side(uid) == "allied":
			ally_hx = str(s3.unit_state[uid].get("hex", ""))
			break
	if ally_hx != "":
		check("5.6 盟军占格不进德军补给网", s3.profile.supply_map_for(s3, "german").has(ally_hx), false)

	print("SUPPLY-OUTSIDE-AREA fails=", fails)
	quit()
