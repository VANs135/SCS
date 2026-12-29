extends SceneTree

## 联机战斗损失容量回归（8.0c）：
## D3r2 打 2 步守军时结果要 3 点损失 + 退 2 格；守方最多只能吃 2 点，
## 超出承受能力的 1 点按 8.0c 忽略。客机按容量点 2 下确认后，裁判必须接受，
## 不能因为 units.size()==2 != loss+retreat-steps==3 而拒绝，导致主机一直等答复。
##
## 运行：godot --headless --path . --script tests/test_net_combat_loss_cap.gd

const Flow = preload("res://scripts/core/decision_flow.gd")

var pass_n := 0
var fail_n := 0


func _init() -> void:
	call_deferred("_run")


func check(label: String, got, want) -> void:
	if got == want:
		pass_n += 1
		print("PASS  ", label)
	else:
		fail_n += 1
		print("FAIL  ", label, "  got=", str(got), " want=", str(want))


func _run() -> void:
	var st := GameState.new()
	check("AFB 5.0 载入", st.load_work("autumn-for-barbarossa", "5.0", 1944), true)
	check("C030 在图上且满编", st.is_alive("C030") and st.loss_capacity("C030") == 2, true)

	# D3r2：守方损 3 步 + 退 2 格；守军只有 2 步容量。
	var d := {
		"ok": true,
		"target": "A.10.7",
		"defender_ids": ["C030"],
		"attacker_ids": [],
		"def_loss": 3,
		"def_retreat": 2,
		"atk_loss": 0,
		"atk_retreat": 0,
		"overrun": false,
	}
	var combat := {"d": d, "stage": Flow.ST_DEF_LOSS, "plan": {}}
	var decision: Dictionary = Flow.combat_decision(st, combat)
	check("生成守方战损待选", str(decision.get("kind", "")), Flow.K_COMBAT_LOSS)
	check("待选容量为 2", int((decision.get("options", {}) as Dictionary).get("capacity", -1)), 2)

	# 客机只按可承受容量派 2 点（同一枚两步单位连吃两点），并选择撤退 2 格。
	var choice := {"units": ["C030", "C030"], "steps": 2}
	var r: Dictionary = Flow.apply_answer(st, combat, decision, choice)
	check("8.0c 超容损失被接受", bool(r.get("ok", false)), true)
	check("守军两步吃完后消灭", st.is_alive("C030"), false)
	check("战斗进入守方撤退/下一阶段", str(combat.get("stage", "")) != Flow.ST_DEF_LOSS, true)

	print("COMBAT LOSS CAP  PASS=%d  FAIL=%d" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
