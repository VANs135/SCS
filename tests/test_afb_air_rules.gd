extends SceneTree

## AFB 1.9/1.9a：空袭骰数上限、地形修正、DG 判定与逐单位 Kill Roll 的
## 规则口径。这里只查作品层，不重复 UI 用例。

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
	var s = GameState.new()
	s.load_work("autumn-for-barbarossa", "5.0", 2024)
	var p = s.profile
	check("德军 2d6 上限 12", int(p.air_strike_max("axis")), 12)
	check("苏军 1d6 上限 6", int(p.air_strike_max("soviet")), 6)
	check("德军空袭评值 4", int(p.air_strike_rating("axis")), 4)
	check("苏军空袭评值 3", int(p.air_strike_rating("soviet")), 3)
	check("德军拆分子 2", int(p.air_strike_breakdown_rating("axis")), 2)
	check("苏军拆分子 1", int(p.air_strike_breakdown_rating("soviet")), 1)
	check("德军每回合最多 6 枚拆分子", int(p.air_breakdown_limit("axis")), 6)
	check("苏军每回合最多 4 枚拆分子", int(p.air_breakdown_limit("soviet")), 4)

	# 1.9a：1d6 + 地形修正（City / Heavy Woods +1），≤ 评值才 DG。
	var clean: Dictionary = p.air_strike_result("axis", 4, 4, 0)
	check("裸骰 4 对评值 4 成功", clean.get("dg", false), true)
	var city: Dictionary = p.air_strike_result("axis", 4, 4, 1)
	check("城市 +1 后 5 对评值 4 失败", city.get("dg", false), false)
	check("城市修正后的点数 5", int(city.get("modified", 0)), 5)
	var low: Dictionary = p.air_strike_result("axis", 4, 3, 1)
	check("城市 +1 后 4 对评值 4 仍成功", low.get("dg", false), true)

	# 1.9a：每枚单位各自掷一次，5–6 掉一步；没有“选谁吃损”的问题。
	var kill: Dictionary = p.air_strike_kill_rule("axis")
	check("Kill Roll 5–6", kill.get("success", []), [5, 6])
	check("Kill Roll 逐单位", bool(kill.get("per_unit", false)), true)
	check("空袭不额外产生 step 结果", p.air_strike_result("axis", 4, 1, 0).get("step", true), false)

	print("AFB air rules FAILS=", fails)
	quit(1 if fails > 0 else 0)
