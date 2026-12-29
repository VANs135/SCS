extends SceneTree

## 联机 PVE 战损容量回归（8.0c）：
## 玩家进攻后苏联 AI 守方需要结算战损；当战果点数超过守军承受容量时，
## AI 必须与 Flow 裁判同口径按容量封顶，不能反复选不出合法单位而停表，
## 让主机一直卡在「AI 思考中」。
##
## 运行：godot --headless --path . --script tests/test_net_pve_combat_loss_cap.gd

const SessionScript = preload("res://scripts/net/match_session.gd")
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
	var game := GameState.new()
	check("罗斯托夫 2.2 载入", game.load_work("rostov-41", "2.2", 23), true)
	game.setup_active = false
	game.phase = GameState.Phase.COMBAT
	game.active_side = "axis"

	var def_uid := ""
	for raw_uid in game.unit_state:
		var uid := str(raw_uid)
		if not game.is_alive(uid) or game.unit_side(uid) != "soviet":
			continue
		if game.loss_capacity(uid) == 1:
			def_uid = uid
			break
	check("找到 1 步容量苏军守军", def_uid != "", true)
	if def_uid == "":
		_finish()
		return
	var def_hex := str(game.unit_state[def_uid].get("hex", ""))
	var session = SessionScript.new()
	var started: Dictionary = session.setup_new(game, {"a": "axis"}, null,
		"rostov-41", "2.2", {"soviet": "recruit"})
	check("联机 PVE 开局", bool(started.get("ok", false)), true)
	session.combat = {
		"d": {
			"ok": true, "target": def_hex, "attack_side": "axis",
			"defender_ids": [def_uid], "attacker_ids": [],
			"def_loss": 2, "def_retreat": 0, "atk_loss": 0, "atk_retreat": 0,
			"overrun": false,
		},
		"stage": Flow.ST_DEF_LOSS,
		"plan": {},
	}
	session._refresh_decision()
	check("AI 守方拿到战损待选", str(session.decision.get("kind", "")), Flow.K_COMBAT_LOSS)
	check("待选容量为 1", int((session.decision.get("options", {}) as Dictionary)
		.get("capacity", -1)), 1)

	# 直接检查 AI 选择：2 点要求对 1 点容量应只派 1 点。
	var picked: Dictionary = session._ai_combat_loss_choice(
		session.decision, session.decision.get("options", {}) as Dictionary)
	check("AI 战损选择不失败", bool(picked.get("_fail", false)), false)
	check("AI 按容量只吃 1 点", (picked.get("units", []) as Array).size(), 1)

	# 走真实 AI 拍子：必须在第一拍完成作答，不能停表。
	var beat: Dictionary = session.pump_ai_beat()
	check("AI 战损拍子成功", bool(beat.get("ok", false)), true)
	check("AI 战损拍子有动作", bool(beat.get("acted", false)), true)
	check("AI 未停表", session._ai_stalled, false)
	check("守军按容量减损/消灭", game.is_alive(def_uid), false)
	check("战斗待选收束", session.decision.is_empty(), true)
	_finish()


func _finish() -> void:
	print("PVE COMBAT LOSS CAP  PASS=%d  FAIL=%d" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
