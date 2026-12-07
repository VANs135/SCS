extends SceneTree

## 算子背面 = 减损后的那一面（不只是换贴图）：
##  - 掉一步（step_loss）之后，攻/防/炮击/射程/移动都改读背面印值；
##  - 数据来源：data/works/ins/units.json 的 back_attack/back_defense/
##    back_barrage/back_range/back_movement（由 tools/import_ins_back_values.py
##    从源库 front/back 转存，正背同值的字段不写）；
##  - 一血单位没有真背面，任何情况下都读正面。
## 运行：godot --headless --path . --script tests/test_ins_back_values.gd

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
	s.load_work("it-never-snows", "5.1")

	# C/1/501（INS-0424）：正面 2-4-6，背面 1-3-6（勘误点名这一枚）
	var inf_uid := ""
	var art_uid := ""
	var one_step_uid := ""
	for uid in s.unit_defs.keys():
		var d: Dictionary = s.unit_def(uid)
		if str(d.get("name", "")).begins_with("C/1/501"):
			inf_uid = uid
		elif str(d.get("name", "")) == "319 FA 82Abn":
			art_uid = uid
		elif one_step_uid == "" and int(d.get("steps", 0)) == 1 and int(d.get("attack", 0)) > 0:
			one_step_uid = uid
	check("找到 C/1/501", inf_uid != "", true)
	check("找到 319 FA 82Abn", art_uid != "", true)
	check("找到一枚一血单位", one_step_uid != "", true)

	# 未减损：读正面
	check("C/1/501 正面攻击 2", s.printed_attack(inf_uid), 2)
	check("C/1/501 正面防御 4", s.printed_defense(inf_uid), 4)
	check("C/1/501 正面移动 6", s.printed_movement(inf_uid), 6)
	check("319 FA 正面炮击 4", s.base_barrage(art_uid), 4)
	check("319 FA 正面射程 12", s.printed_range(art_uid), 12)

	# 掉一步之后：读背面
	s.unit_state[inf_uid] = {"step_loss": true}
	check("减损后 C/1/501 攻击 1", s.printed_attack(inf_uid), 1)
	check("减损后 C/1/501 防御 3", s.printed_defense(inf_uid), 3)
	check("减损后 C/1/501 移动 6（背面同值）", s.printed_movement(inf_uid), 6)

	s.unit_state[art_uid] = {"step_loss": true}
	check("减损后 319 FA 炮击 2", s.base_barrage(art_uid), 2)
	check("减损后 319 FA 射程 12（背面同值）", s.printed_range(art_uid), 12)

	# 一血单位：掉步标记对它没意义，仍读正面
	var base_atk := s.printed_attack(one_step_uid)
	s.unit_state[one_step_uid] = {"step_loss": true}
	check("一血单位读正面", s.printed_attack(one_step_uid), base_atk)

	# 数据完整性：所有两血单位都带背面数值
	var missing := 0
	for uid in s.unit_defs.keys():
		var d2: Dictionary = s.unit_def(uid)
		if int(d2.get("steps", 0)) > 1:
			var has_back := false
			for k in ["back_attack", "back_defense", "back_barrage", "back_range", "back_movement"]:
				if d2.get(k, null) != null:
					has_back = true
			if not has_back:
				missing += 1
	check("两血单位都有背面数值", missing, 0)

	print("")
	print("BACK VALUES  ", "PASS" if fails == 0 else "FAIL", "  fails=", fails)
	quit(1 if fails > 0 else 0)
