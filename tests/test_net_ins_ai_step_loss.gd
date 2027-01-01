extends SceneTree

## INS 炮击/空袭多候选减损的归属回归：
## step_pending 由 Flow.board_decision 返回时 owner 为空（step_loss_decision 约定由 session 补），
## 联机 PVE 里曾因此让 AI 侧待选 owner 为空：_pump_ai_beat 不认作 AI 待选而永远停表，
## 玩家侧也拿不到选项。修正后 target 选归候选所属方、firing 选归开火方。

const SessionScript = preload("res://scripts/net/match_session.gd")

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


func _two_allied_stack(g: GameState) -> String:
	var ids: Array = []
	for raw in g.unit_state.keys():
		var uid := str(raw)
		if g.unit_side(uid) == "allied" and g.is_alive(uid):
			ids.append(uid)
		if ids.size() >= 2:
			break
	if ids.size() < 2:
		return ""
	var hx := str((g.unit_state[ids[0]] as Dictionary).get("hex", ""))
	if hx == "":
		return ""
	g.unit_state[ids[1]]["hex"] = hx
	return hx


func _run() -> void:
	var g := GameState.new()
	check("INS 5.12 载入", g.load_work("it-never-snows", "5.12", 1944), true)
	g.setup_auto_all()
	g.setup_active = false
	var hx := _two_allied_stack(g)
	check("找到两枚同格盟军", hx != "", true)
	var s = SessionScript.new()
	var sr: Dictionary = s.setup_new(g, {"a": "german"}, null,
		"it-never-snows", "5.12", {"allied": "recruit"})
	check("联机 PVE 会话建立", bool(sr.get("ok", false)), true)
	g.active_side = "german"
	g.phase = GameState.Phase.BARRAGE
	g.begin_phase()
	s._refresh_decision()

	# target 选（黄炮兵/空中弹幕）：由目标单位所属方 AI 作答。
	var r1: Dictionary = g.barrage.begin_step_loss(g, hx, "target", "炮击", true, "german")
	var pending1: Dictionary = r1.get("pending", {})
	check("黄炮击多候选产生待选", not pending1.is_empty(), true)
	s.step_pending = {"slot": "kill", "pending": pending1, "target": hx}
	s.step_queue = []
	s._refresh_decision()
	check("step_loss 待选已生成", str(s.decision.get("kind", "")), "step_loss")
	check("target 选归属候选所属 AI 方", str(s.decision.get("owner", "")), "allied")
	var answer: Dictionary = s.pump_ai_beat()
	check("AI 能作答炮击减损", bool(answer.get("ok", false)) and bool(answer.get("acted", false)), true)
	check("AI 作答后待选清空", s.decision.is_empty() and s.step_pending.is_empty(), true)

	# firing 选（INS 75/88 炮）：由开火方人类作答，AI 不应代答。
	var r2: Dictionary = g.barrage.begin_step_loss(g, hx, "firing", "炮击", true, "german")
	var pending2: Dictionary = r2.get("pending", {})
	check("75/88 多候选产生待选", not pending2.is_empty(), true)
	s.step_pending = {"slot": "step", "pending": pending2, "target": hx}
	s.step_queue = []
	s._refresh_decision()
	check("firing 选归属开火方", str(s.decision.get("owner", "")), "german")
	var waiting: Dictionary = s.pump_ai_beat()
	check("AI 不代答人类 firing 待选", bool(waiting.get("ok", false)) and not bool(waiting.get("acted", false)), true)

	print("\nINS NET AI STEP LOSS  PASS=%d  FAIL=%d" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
