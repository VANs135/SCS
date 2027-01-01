extends SceneTree

## FJ 多人 PVE 两处缺陷回归：
## 1) 54.13 类孤身将官（FJ 1.10a 免疫战损、不撤退）被打出 D2 战果时，
##    Flow 不能把战斗卡死在 def_loss（既无减损待选也不推进）；
##    突袭/常规战斗结算推进后按 1.10a/1.10f 俘获将官。
## 2) AI 批处理 pump_ai_batch 必须把批内各拍 fx_event 合并下发给客机，
##    不能每拍清空 _fx_buf 只剩最后一拍。

const Flow = preload("res://scripts/core/decision_flow.gd")
const SessionScript = preload("res://scripts/net/match_session.gd")
const Proto = preload("res://scripts/net/protocol.gd")

var pass_n := 0
var fail_n := 0


class FakeAi:
	extends RefCounted
	var st: GameState = null
	var n := 0
	var pending_move: Dictionary = {}
	var pending_combat: Dictionary = {}

	func begin_half_turn() -> void:
		pass

	func step() -> Dictionary:
		n += 1
		if n <= 3:
			st.fx_event.emit("move", {"uid": "probe_%d" % n,
				"path": ["1.1", "1.2"], "group": ["probe_%d" % n], "step": 0.05})
			return {"acted": true}
		return {"waiting": true}


func _init() -> void:
	call_deferred("_run")


func check(label: String, got, want) -> void:
	if got == want:
		pass_n += 1
		print("PASS  ", label)
	else:
		fail_n += 1
		print("FAIL  ", label, "  got=", str(got), " want=", str(want))


func _isolated() -> GameState:
	var g := GameState.new()
	g.load_work("fallschirmjaeger", "5.3", 3189)
	g.unit_state.clear()
	g.control.clear()
	g.invalidate_zoc()
	return g


func _phase(g: GameState, phase: int, side: String, turn: int) -> void:
	g.active_side = side
	g.phase = phase as GameState.Phase
	g.turn = turn
	g.begin_phase()


func _test_lone_leader_flow() -> void:
	# 突袭孤身女王：D2 无守方容量、def_retreat=0，Flow 必须能走完并俘获。
	var g := _isolated()
	g._place_unit("C290", "9.20", false)
	g._place_unit("C029", "9.21", false)
	_phase(g, GameState.Phase.MOVEMENT, "axis", 4)
	# 模拟 roll_combat 已为守格打上 defended 标记（正常掷骰会写入）。
	g.defended_hexes["9.21"] = true
	g.unit_state["C029"]["defended"] = true
	check("将官无战损容量", g.loss_capacity("C029"), 0)
	var d_over := {"ok": true, "target": "9.21", "defender_ids": ["C029"],
		"attacker_ids": ["C290"], "def_loss": 2, "def_retreat": 0,
		"atk_loss": 0, "atk_retreat": 0, "overrun": true, "result": "D2"}
	var combat := {"d": d_over, "stage": Flow.ST_DEF_LOSS, "plan": {}}
	Flow.settle_combat(g, combat)
	check("孤立将官突袭不再卡在 def_loss",
		str(combat.get("stage", "")), Flow.ST_DONE)
	check("突袭推进俘获将官", g.profile.special_units.is_pow("C029"), true)
	check("被俘将官归攻方控制", g.unit_side("C029"), "axis")

	# 常规战斗孤身女王：D2 后仍应给攻方推进待选，推进即俘获。
	var g2 := _isolated()
	g2._place_unit("C290", "9.20", false)
	g2._place_unit("C029", "9.21", false)
	_phase(g2, GameState.Phase.COMBAT, "axis", 4)
	g2.defended_hexes["9.21"] = true
	g2.unit_state["C029"]["defended"] = true
	var d_norm := {"ok": true, "target": "9.21", "defender_ids": ["C029"],
		"attacker_ids": ["C290"], "def_loss": 2, "def_retreat": 0,
		"atk_loss": 0, "atk_retreat": 0, "overrun": false, "result": "D2"}
	var combat2 := {"d": d_norm, "stage": Flow.ST_DEF_LOSS, "plan": {}}
	Flow.settle_combat(g2, combat2)
	check("孤立将官常规战斗进入推进阶段", str(combat2.get("stage", "")), Flow.ST_ADVANCE)
	var adv: Dictionary = Flow.combat_decision(g2, combat2)
	check("孤立将官常规战斗生成推进待选", str(adv.get("kind", "")), Flow.K_ADVANCE)
	var ans: Dictionary = Flow.apply_answer(g2, combat2, adv, {"units": ["C290"], "paths": {}})
	check("推进待选答复成功", bool(ans.get("ok", false)), true)
	check("常规战斗推进俘获将官", g2.profile.special_units.is_pow("C029"), true)


func _test_ai_batch_fx() -> void:
	var st := GameState.new()
	st.load_work("fallschirmjaeger", "5.3", 3189)
	st.unit_state.clear()
	st.control.clear()
	st.invalidate_zoc()
	st.setup_active = false
	st.dz_active = false
	st.reinforcement_hold_pending = false
	st.active_side = "axis"
	st.phase = GameState.Phase.MOVEMENT
	st.turn = 1
	var s = SessionScript.new()
	var sr: Dictionary = s.setup_new(st, {"b": "allied"}, null,
		"fallschirmjaeger", "5.3", {"axis": "normal"})
	check("AI 批处理会话建立", bool(sr.get("ok", false)), true)
	var fake := FakeAi.new()
	fake.st = st
	s._ai["axis"] = fake
	var r: Dictionary = s.pump_ai_batch(2000, 10)
	check("AI 批处理执行 3 拍", int(r.get("steps", -1)), 3)
	var msgs: Dictionary = r.get("messages", {})
	var msg: Dictionary = msgs.get("b", {})
	var fx: Array = msg.get("fx", [])
	check("AI 批处理 fx 合并下发条数", fx.size(), 3)
	var uids: Array = []
	for raw in fx:
		if raw is Dictionary:
			uids.append(str((raw.get("payload", {}) as Dictionary).get("uid", "")))
	check("AI 批处理 fx 保持拍序", uids, ["probe_1", "probe_2", "probe_3"])


func _run() -> void:
	_test_lone_leader_flow()
	_test_ai_batch_fx()
	print("\nFJ NET PVE FLOW/FX  PASS=%d  FAIL=%d" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
