extends SceneTree

## 联机炮击/空袭多笔减损待选队列回归：
## 同格先前的击杀/减损待选可能把后面待选里的候选算子消灭；刷新待选必须
## 过滤已阵亡候选，全部阵亡的旧待选直接跳过，不能把死候选抛给 AI/玩家
## 导致 Flow 拒绝作答而卡死。
##
## 运行：godot --headless --path . --script tests/test_net_step_loss_prune.gd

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


func _run() -> void:
	var game := GameState.new()
	check("罗斯托夫 2.2 载入", game.load_work("rostov-41", "2.2", 23), true)
	game.setup_active = false
	game.phase = GameState.Phase.COMBAT
	game.active_side = "axis"
	var alive_ids: Array = []
	for raw in game.unit_state:
		var uid := str(raw)
		if game.is_alive(uid):
			alive_ids.append(uid)
		if alive_ids.size() >= 2:
			break
	check("找到两枚可用算子", alive_ids.size() >= 2, true)
	if alive_ids.size() < 2:
		_finish()
		return
	var dead_uid := str(alive_ids[0])
	var live_uid := str(alive_ids[1])
	game.unit_state[dead_uid]["eliminated"] = true
	game.unit_state[dead_uid]["hex"] = ""
	var session = SessionScript.new()
	var sr: Dictionary = session.setup_new(game, {"a": "soviet", "b": "axis"})
	check("联机开局", bool(sr.get("ok", false)), true)
	session.step_pending = {
		"slot": "step",
		"target": "x",
		"pending": {"hx": "x", "chooser": "target", "label": "炮击",
			"candidates": [dead_uid, live_uid]},
	}
	session.step_queue = [{
		"slot": "step",
		"target": "y",
		"pending": {"hx": "y", "chooser": "target", "label": "炮击",
			"candidates": [dead_uid, dead_uid]},
	}]
	session._refresh_decision()
	var units: Array = (session.decision.get("options", {}) as Dictionary).get("units", [])
	check("待选只保留存活候选", units.size(), 1)
	check("存活候选是正确算子",
		str((units[0] as Dictionary).get("uid", "")) if not units.is_empty() else "", live_uid)

	# 若当前唯一候选也阵亡，当前与后续全失效队列都自动跳过，不再抛死待选。
	game.unit_state[live_uid]["eliminated"] = true
	game.unit_state[live_uid]["hex"] = ""
	session._refresh_decision()
	check("全部候选阵亡时不抛待选", session.decision.is_empty(), true)
	check("失效队列已清空", session.step_pending.is_empty() and session.step_queue.is_empty(), true)
	_finish()


func _finish() -> void:
	print("STEP LOSS PRUNE  PASS=%d  FAIL=%d" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
