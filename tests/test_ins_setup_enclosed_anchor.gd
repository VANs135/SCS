extends SceneTree

## INS 1.13：Enclosed 格（海线全围且无桥）只有 DUKW 能进，不得停单位。印刷
## 「w/i N B22.33」把 B22.33 当半径圆心用，起堆不能直接压在它上面；否则那几
## 组德军既非法占位，又因六边全海线永远断补、也走不出格。起堆应落在半径内
## 最近的合法格，改放范围不变。
## 例外：5.4/5.7 的 C/307（INS-0361）按剧本初设就在被六条海线围住的 A.22.1，
## 由 setupEngineerFerry 指定渡口离开，不是普通起堆误压 Enclosed。
## 运行：godot --headless --path . --script tests/test_ins_setup_enclosed_anchor.gd

const GameStateScript = preload("res://scripts/core/game_state.gd")

const SCENARIOS := ["5.1", "5.2", "5.3", "5.4", "5.5", "5.6", "5.7", "5.8", "5.9", "5.10", "5.11", "5.12"]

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
	for sid in SCENARIOS:
		var s = GameStateScript.new()
		if not s.load_work("it-never-snows", str(sid)):
			check("%s 能载入" % str(sid), false, true)
			continue
		check("%s B.22.33 判为 Enclosed" % str(sid), s.is_enclosed_hex("B.22.33"), true)
		var on_enclosed: Array = []
		for g in s.setup_groups:
			var seed := str(g.get("hex", ""))
			if seed == "":
				continue
			if s.is_enclosed_hex(seed):
				on_enclosed.append("%s/%s" % [seed, str(g.get("formation", ""))])
		check("%s 初设无组压在 Enclosed 格" % str(sid), on_enclosed, [])
		var ferry_spec: Dictionary = s.setup_engineer_ferry()
		var ferry_uid := str(ferry_spec.get("uid", ""))
		var ferry_hex := str(ferry_spec.get("hex", ""))
		for uid in s.unit_state:
			var hx := str(s.unit_state[uid].get("hex", ""))
			if hx == "":
				continue
			if str(uid) == ferry_uid and hx == ferry_hex:
				# C/307 的剧本锚格 A.22.1 在 2026-12-17 地图库更新后六边海线齐全，
				# 属于规则允许的「指定渡口工兵驻 Enclosed 格」特例。
				check("%s 指定渡口工兵 %s 保持锚格 %s" % [str(sid), str(uid), ferry_hex], hx, ferry_hex)
				continue
			check("%s 单位 %s 不在 Enclosed 格(%s)" % [str(sid), str(uid), hx],
				s.is_enclosed_hex(hx), false)

	# 5.10：两组（2 + 4 单位）落在 B.22.33 半径 6 内、可进、堆叠不超过 4。
	var s2 = GameStateScript.new()
	if not s2.load_work("it-never-snows", "5.10"):
		check("5.10 能载入", false, true)
		print("FAILS=", fails)
		quit(1)
		return
	var sup: Dictionary = s2.profile.supply_map_for(s2, "german")
	var placed: Array = []
	for g in s2.setup_groups:
		var hx := str(g.get("hex", ""))
		if hx == "":
			continue
		placed.append([hx, (g.get("unit_ids", []) as Array).size(), int(g.get("radius", 0))])
		check("5.10「%s」起堆 %s 在半径 %s 内" % [str(g.get("formation", "")), hx, str(g.get("radius", 0))],
			HexGrid.distance(str(g.get("anchor", "")), hx) <= int(g.get("radius", 0)), true)
		check("5.10「%s」起堆 %s 有补给" % [str(g.get("formation", "")), hx], sup.has(hx), true)
		check("5.10「%s」起堆 %s 不压 B.22.33" % [str(g.get("formation", "")), hx], hx == "B.22.33", false)
	for row in placed:
		check("5.10 %s 德军堆叠≤4" % str(row[0]), s2.stack_count(str(row[0]), "german") <= 4, true)
	var n22 := s2.stack_count("B.22.33", "german")
	check("5.10 B.22.33 上无德军", n22, 0)

	# 自动铺开是另一条路径：`setup_auto_side` 也必须跳过 Enclosed 目标。
	# 5.4 的 B22.33 半径组原先会在自动铺开后把 1/Eul、4/Eul Wpn 留在全水格里。
	# 5.10 不是 pendingSetup 流程（setup_active=false），初始组另由上面的用例覆盖。
	var s3 = GameStateScript.new()
	if not s3.load_work("it-never-snows", "5.4"):
		check("5.4 自动铺开用例能载入", false, true)
	else:
		var moved: int = s3.setup_auto_side("german")
		check("5.4 自动铺开有落子", moved > 0, true)
		var bad: Array = []
		for uid in s3.unit_state:
			if str(s3.unit_side(str(uid))) != "german":
				continue
			var hx := str(s3.unit_state[uid].get("hex", ""))
			if hx != "" and s3.is_enclosed_hex(hx):
				bad.append("%s/%s" % [str(uid), hx])
		check("5.4 自动铺开后德军不在 Enclosed 格", bad, [])
		check("5.4 自动铺开后 B.22.33 无德军",
			s3.stack_count("B.22.33", "german"), 0)

	# 5.4/5.7：C/307 初设就在 A22.01，剧本必须给出「指定渡口」入口的标记；
	# 不把具体对岸写死，玩家在右上按钮里选。
	for sid in ["5.4", "5.7"]:
		var sf = GameStateScript.new()
		if not sf.load_work("it-never-snows", str(sid)):
			check("%s 初设渡口用例能载入" % str(sid), false, true)
			continue
		var spec: Dictionary = sf.setup_engineer_ferry()
		check("%s 有初设指定渡口" % str(sid), not spec.is_empty(), true)
		check("%s 指定渡口工兵是 INS-0361" % str(sid), str(spec.get("uid", "")), "INS-0361")
		check("%s 指定渡口锚格是 A.22.1" % str(sid), str(spec.get("hex", "")), "A.22.1")

	print("FAILS=", fails)
	quit(0 if fails == 0 else 1)
