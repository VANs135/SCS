extends SceneTree

## 联机初设自动铺开：命令进白名单、只有当前初设方可执行、执行后所有初设组可确认。
const SessionScript = preload("res://scripts/net/match_session.gd")
const StoreScript = preload("res://scripts/net/match_store.gd")
const Proto = preload("res://scripts/net/protocol.gd")

var fails := 0


func _init() -> void:
	call_deferred("_run")


func check(label: String, ok: bool) -> void:
	print("PASS  " if ok else "FAIL  ", label)
	if not ok:
		fails += 1


func _run() -> void:
	var mid := "m_setup_auto_%d" % int(Time.get_ticks_msec())
	var store = StoreScript.new()
	store.setup("user://net_setup_auto", mid)
	var game := GameState.new()
	check("AFB 5.0 载入", game.load_work("autumn-for-barbarossa", "5.0", 2024))
	check("剧本进入初设", bool(game.setup_active))
	check("初设先手方", str(game.setup_side) == "axis")
	var s = SessionScript.new()
	var started: Dictionary = s.setup_new(game, {"a": "soviet", "b": "axis"},
		store, "autumn-for-barbarossa", "5.0")
	check("开局成功", bool(started.get("ok", false)))

	# 非初设方（苏方）不能替轴心自动初设
	var wrong: Dictionary = s.submit(Proto.make_command("a", Proto.new_command_id(),
		s.seq, "setup_auto", {}))
	check("越席自动初设被拒", str(wrong.get("code", "")) == Proto.ERR_WRONG_SEAT)

	# 轴心自动初设：所有组消失/可确认，状态进入可确认初设
	var auto: Dictionary = s.submit(Proto.make_command("b", Proto.new_command_id(),
		s.seq, "setup_auto", {}))
	check("轴心自动初设被接受", bool(auto.get("ok", false)))
	check("自动初设后本方可确认", int(s.state.setup_remaining_groups(str(s.state.setup_side))) == 0)
	var view: Dictionary = s.view_for("b")
	check("视图仍带初设态", bool(view.get("setup", {}).get("active", false)))
	var confirm: Dictionary = s.submit(Proto.make_command("b", Proto.new_command_id(),
		s.seq, "setup_confirm", {}))
	check("自动初设后可确认", bool(confirm.get("ok", false)))

	quit(int(fails > 0))