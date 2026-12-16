extends SceneTree

## 9.1b：攻方撤退的“初始格”是攻方自己的出发格，不是战斗目标格。
## 同时锁定 9.0b + 3.1e 的 MA>0 门槛，以及各作专规的例外：
## AFB 守备队可正常撤退；FJ 将官可随部队撤退；INS 渡口不能用于撤退。
## 运行：godot --headless --path . --script tests/test_retreat_legal_hexes.gd

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _base_state() -> GameState:
	var s := GameState.new()
	s.profile = WorkProfile.new()
	s.hexes = {}
	for c in range(7, 15):
		for r in range(15, 26):
			s.hexes["%d.%02d" % [c, r]] = {"terrain": "Open"}
	s.unit_defs = {"u": {"side": "axis", "class": "infantry", "movement": 4}}
	s.unit_state = {"u": {"hex": "10.21", "controller": "axis"}}
	s.exit_hexes = {}
	return s


func _run() -> void:
	# A=9.21（攻方原格），T=9.20（目标格），C=10.21（攻方撤退第一格）。
	# 以 T 为原点时，11.21 到 T 的距离是 2，不满足“比 C 到 T 的 2 更远”；
	# 但到 A 的距离是 2，比 C 到 A 的 1 更远，按 9.1b 是合法下一格。
	var s := _base_state()
	var by_target: Array = s.retreat_next_hexes("u", "9.20", "10.21")
	check("以目标格为原点会漏掉合法格 11.21", by_target.has("11.21"), false)
	var by_origin: Array = s.retreat_next_hexes("u", "9.21", "10.21")
	check("以攻方初始格为原点包含 11.21", by_origin.has("11.21"), true)
	check("攻方第二格合法集合完整", by_origin.size(), 3)
	check("撤退原点 API 回到单位当前格", s.retreat_origin("u"), "10.21")

	# AFB 守备队 MA 0，但 1.10 明确允许正常撤退。
	var afb := GameState.new()
	check("AFB 载入", afb.load_work("autumn-for-barbarossa", "5.0"), true)
	var garrison := ""
	for uid in afb.unit_defs:
		if afb.unit_class(uid) == "garrison":
			garrison = uid
			break
	check("找到 AFB 守备队", garrison != "", true)
	if garrison != "":
		check("AFB 守备队可撤退", afb.profile.can_retreat_unit(afb, garrison), true)

	# INS 0-MA 防空单位不能按 3.1e 走格；只有 Na 才是“被迫撤退即消灭”。
	var ins := GameState.new()
	check("INS 载入", ins.load_work("it-never-snows", "5.1"), true)
	var zero_aa := ""
	var na_unit := ""
	for uid in ins.unit_state:
		if not ins.is_alive(uid):
			continue
		if ins.unit_class(uid) == "aa" and zero_aa == "":
			var d: Dictionary = ins.unit_def(uid)
			if float(d.get("movement", -1)) == 0.0:
				zero_aa = uid
		var mv := str(ins.unit_def(uid).get("movement", "")).to_lower()
		if mv == "na" or bool(ins.unit_def(uid).get("movement_na", false)):
			na_unit = uid
	if zero_aa != "":
		check("INS MA 0 防空单位不能撤退", ins.profile.can_retreat_unit(ins, zero_aa), false)
	if na_unit != "":
		check("INS MA Na 不能撤退", ins.profile.can_retreat_unit(ins, na_unit), false)
	check("INS 渡口不能用于撤退", ins.profile.ferry_retreat_allowed(), false)

	# FJ 1.10a：将官自身 MA 0，但可随防守部队一起撤退。
	var fj := GameState.new()
	check("FJ 载入", fj.load_work("fallschirmjaeger", "5.3"), true)
	var leader := ""
	for uid in fj.unit_state:
		if fj.unit_class(uid) == "leader" and fj.is_alive(uid):
			leader = uid
			break
	if leader != "":
		check("FJ 将官可随部队撤退", fj.profile.can_retreat_unit(fj, leader), true)
	check("FJ 渡口可按 9.0b 使用", fj.profile.ferry_retreat_allowed(), true)

	# AFB TEC：湖格边 P，被迫穿越即消灭。用一对临时格边验证，不依赖某张
	# 剧本地图上是否恰好有湖。
	if garrison != "":
		afb.hexes["Z.01"] = {"terrain": "Open", "hexsides": {"N": "lake"}}
		afb.hexes["Z.02"] = {"terrain": "Open"}
		afb._dir_of["Z.01"] = {"Z.02": "N"}
		afb._dir_of["Z.02"] = {"Z.01": "S"}
		check("AFB 被迫穿越湖格边消灭",
			afb.profile.retreat_eliminates_unit(afb, garrison, "Z.01", ["Z.02"]), true)

	quit(1 if fails > 0 else 0)
