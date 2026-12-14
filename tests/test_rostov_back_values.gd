extends SceneTree

## 罗斯托夫的两血单位在源库里只有 `step_stats`（"2-4-6"），没有拆成
## back_attack/back_defense/back_movement。载入后掉一步必须读背面，
## 不能继续按正面 3-5-6 结算。
## 运行：godot --headless --path . --script tests/test_rostov_back_values.gd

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
	check("罗斯托夫载入", s.load_work("rostov-41", "2.1"), true)
	var uid := "C003"
	check("C003 正面攻击 3", s.printed_attack(uid), 3)
	check("C003 正面防御 5", s.printed_defense(uid), 5)
	check("C003 正面移动 6", s.printed_movement(uid), 6)

	s.unit_state[uid] = {"step_loss": true}
	check("C003 减损后攻击 2", s.printed_attack(uid), 2)
	check("C003 减损后防御 4", s.printed_defense(uid), 4)
	check("C003 减损后移动 6", s.printed_movement(uid), 6)

	# 数据完整性：所有两血单位都带背面攻/防/移。
	var missing := 0
	for id in s.unit_defs.keys():
		var d: Dictionary = s.unit_def(id)
		if int(d.get("steps", 0)) < 2:
			continue
		for k in ["back_attack", "back_defense", "back_movement"]:
			if d.get(k, null) == null:
				missing += 1
				break
	check("两血单位都有背面数值", missing, 0)

	print("")
	print("ROSTOV BACK VALUES  ", "PASS" if fails == 0 else "FAIL", "  fails=", fails)
	quit(1 if fails > 0 else 0)
