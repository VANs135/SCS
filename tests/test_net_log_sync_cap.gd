extends SceneTree

## 公共战报同步 200 行上限回归：
##  - state.log_lines 只保留最近 200 行，但增量同步游标必须继续推进；
##  - 第 201 行以后每次提交仍要带上新增战报；
##  - welcome（首次/重连）给最近 200 行后，游标对齐完整战报末尾；
##  - 客机应用 reset/delta 后同样只保留最近 200 行，与主机一致。

const ClientSessionScript = preload("res://scripts/net/client_session.gd")
const SessionScript = preload("res://scripts/net/match_session.gd")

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
	_test_session_incremental_after_cap()
	_test_welcome_reset_cursor()
	_test_guest_apply_trims()
	print("FAILS ", fails)
	quit(1 if fails > 0 else 0)


func _new_state():
	var st := GameState.new()
	var ok: bool = st.load_work("rostov-41", "2.2", 23)
	check("罗斯托夫 2.2 载入", ok, true)
	return st


func _test_session_incremental_after_cap() -> void:
	var st = _new_state()
	var s = SessionScript.new()
	s.state = st
	s._log_sent = st.log_lines.size()
	var missing_after_cap := 0
	var wrong_after_cap := 0
	for i in 210:
		st.log_event("第%d条" % i)
		var msgs := {"a": {}, "b": {}}
		var out: Dictionary = s._attach_logs(msgs)
		var got: Array = (out.get("a", {}) as Dictionary).get("logs", [])
		if i >= 200:
			if got.is_empty():
				missing_after_cap += 1
			elif not str(got[-1]).ends_with("第%d条" % i) or got.size() != 1:
				wrong_after_cap += 1
	check("超过 200 行后每次提交仍有新增战报", missing_after_cap, 0)
	check("超过 200 行后每条新增只发一次", wrong_after_cap, 0)
	check("主机 log_lines 仍为 200", st.log_lines.size(), 200)
	var last_got: Array = (s._attach_logs({"a": {}}).get("a", {}) as Dictionary).get("logs", [])
	check("无新战报的刷新不重复发送", last_got.is_empty(), true)


func _test_welcome_reset_cursor() -> void:
	var st = _new_state()
	var s = SessionScript.new()
	s.state = st
	s._log_sent = 0
	for i in 260:
		st.log_event("历史%d" % i)
	check("session 提供 welcome_logs", s.has_method("welcome_logs"), true)
	if not s.has_method("welcome_logs"):
		return
	var recent: Array = s.welcome_logs()
	check("welcome 给最近 200 行", recent.size(), 200)
	check("welcome 最后一行是最新战报", str(recent[-1]).ends_with("历史259"), true)
	st.log_event("重连后新行")
	var out: Dictionary = s._attach_logs({"b": {}})
	var got: Array = (out.get("b", {}) as Dictionary).get("logs", [])
	check("welcome 后只补新增一行", got.size(), 1)
	check("welcome 后新增行内容正确", str(got[0]).ends_with("重连后新行") if not got.is_empty() else false, true)


func _test_guest_apply_trims() -> void:
	var app = load("res://scripts/app.gd").new()
	app.state = GameState.new()
	var c = ClientSessionScript.new(null, "a")
	var reset: Array = []
	for i in 200:
		reset.append("旧%d" % i)
	c.logs_reset = reset
	c.logs_reset_pending = true
	c.logs_delta = ["新1", "新2"]
	app._net_apply_log_updates(c)
	check("客机消费 reset 标记", c.logs_reset_pending, false)
	check("客机消费 delta 后清空", (c.logs_delta as Array).size(), 0)
	check("客机 log_lines 不超过 200", app.state.log_lines.size(), 200)
	check("客机最后一行是新战报", str(app.state.log_lines[-1]), "新2")
	check("客机保留的是最近窗口", str(app.state.log_lines[0]), "旧2")
	app.free()