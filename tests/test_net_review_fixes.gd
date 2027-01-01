extends SceneTree

## 审查修复回归：
## 1) AI 批处理多步只占一个 seq，批末落盘与日志连续；
## 2) 同一次 poll 全量视图后接补丁时 full 标记不被覆盖；
## 3) AI 失败 detail 为空时仍返回失败并给出保底文案，不静默当作正常结束。

const SessionScript = preload("res://scripts/net/match_session.gd")
const StoreScript = preload("res://scripts/net/match_store.gd")
const ClientScript = preload("res://scripts/net/client_session.gd")

var pass_n := 0
var fail_n := 0


class EmptyDetailSession:
	extends "res://scripts/net/match_session.gd"
	func _pump_ai_beat() -> Dictionary:
		return {"ok": false, "acted": false, "detail": ""}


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
	# 1) AI 多步批 + 真实存档
	var st := GameState.new()
	check("载入罗斯托夫 2.2", st.load_work("rostov-41", "2.2", 23), true)
	st.setup_active = false
	var ai_side := str(st.active_side)
	var human_side := str(st.other_side(ai_side))
	var store = StoreScript.new()
	store.setup("user://net_review_fixes", "m_%d" % int(Time.get_ticks_usec()))
	var s = SessionScript.new()
	var sr: Dictionary = s.setup_new(st, {"a": human_side}, store,
		"rostov-41", "2.2", {ai_side: "recruit"})
	check("PVE 会话建立", bool(sr.get("ok", false)), true)
	var seq0 := int(s.seq)
	var r: Dictionary = s.pump_ai_batch(1000, 32)
	check("多步批成功", bool(r.get("ok", false)), true)
	check("多步批有动作", bool(r.get("acted", false)), true)
	check("批内确实走了多步", int(r.get("steps", 0)) >= 2, true)
	check("整批只推进一次 seq", int(s.seq), seq0 + 1)
	check("批回执带本席消息", (r.get("messages", {}) as Dictionary).has("a"), true)
	var loaded: Dictionary = store.load_latest()
	check("存档落盘成功", bool(loaded.get("ok", false)), true)
	check("存档序号与裁判一致", int(loaded.get("seq", -1)), int(s.seq))
	store.close_log()

	# 2) 全量后接补丁：full 标记必须保留到界面消费
	var c = ClientScript.new(null, "a")
	c._mark_view_full()
	c._mark_view_patch({"u1": true}, [])
	var change: Dictionary = c.consume_view_change()
	check("全量后补丁不覆盖 full", bool(change.get("full", false)), true)
	c._mark_view_patch({"u1": true}, [])
	change = c.consume_view_change()
	check("界面消费后的下一补丁走增量", bool(change.get("full", true)), false)
	check("增量记录变化单位", (change.get("units", []) as Array).has("u1"), true)

	# 3) 失败 detail 为空也必须返回失败
	var st2 := GameState.new()
	st2.load_work("rostov-41", "2.2", 23)
	st2.setup_active = false
	var s2 = EmptyDetailSession.new()
	var sr2: Dictionary = s2.setup_new(st2, {"a": str(st2.other_side(str(st2.active_side)))},
		null, "rostov-41", "2.2", {str(st2.active_side): "recruit"})
	check("空 detail 会话建立", bool(sr2.get("ok", false)), true)
	var r2: Dictionary = s2.pump_ai_batch(1, 2)
	check("空 detail 返回失败", bool(r2.get("ok", true)), false)
	check("空 detail 给出保底文案", str(r2.get("detail", "")) != "", true)
	check("空 detail 标记停表", bool(s2._ai_stalled), true)

	print("\nREVIEW FIXES  pass=%d fail=%d" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
