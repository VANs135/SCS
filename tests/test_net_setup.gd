extends SceneTree

## 联机初设落位与确认：用 AFB 5.0 的真实 pendingSetup，先以轴心席位移动
## 3 Pz Div 的一支到相邻候选格，再确认初设；另验证越席落位被拒、确认后
## 不能再落位、存档恢复后初设状态一致。

const SessionScript = preload("res://scripts/net/match_session.gd")
const StoreScript = preload("res://scripts/net/match_store.gd")
const Proto = preload("res://scripts/net/protocol.gd")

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
		print("FAIL  ", label, "  got=", got, " want=", want)


func _run() -> void:
	var mid := "m_setup_%d" % int(Time.get_ticks_msec())
	var store = StoreScript.new()
	store.setup("user://net_setup", mid)
	var game := GameState.new()
	check("AFB 5.0 载入", game.load_work("autumn-for-barbarossa", "5.0", 2024), true)
	check("剧本进入初设", bool(game.setup_active), true)
	check("初设先手方", str(game.setup_side), "axis")

	var s = SessionScript.new()
	var started: Dictionary = s.setup_new(game, {"a": "soviet", "b": "axis"},
		store, "autumn-for-barbarossa", "5.0")
	check("初设局开局快照写入", bool(started.get("ok", false)), true)
	check("视图带初设态", bool(s.view_for("b").get("setup", {}).get("active", false)), true)

	# 客席越权先落位，必须被裁判拒绝。
	var wrong: Dictionary = s.submit(Proto.make_command("a", Proto.new_command_id(),
		s.seq, "setup_place", {"units": ["C042"], "hex": "A.7.7"}))
	check("越席落位被拒", str(wrong.get("code", "")), Proto.ERR_WRONG_SEAT)
	check("越席落位未改单位", str(s.state.unit_state["C042"].get("hex", "")), "A.7.6")

	# 轴心席位把 3 Pz Div 的一支放到相邻候选格；这是 pendingSetup 的真实范围。
	var place: Dictionary = s.submit(Proto.make_command("b", Proto.new_command_id(),
		s.seq, "setup_place", {"units": ["C042"], "hex": "A.7.7"}))
	check("轴心落位被接受", bool(place.get("ok", false)), true)
	check("落位后单位在新格", str(s.state.unit_state["C042"].get("hex", "")), "A.7.7")
	check("视图看到新格", str(s.view_for("a").get("units", {}).get("C042", {}).get("hex", "")),
		"A.7.7")

	# 确认初设后状态退出初设，后续落位失效。
	var confirm: Dictionary = s.submit(Proto.make_command("b", Proto.new_command_id(),
		s.seq, "setup_confirm", {}))
	check("轴心确认初设被接受", bool(confirm.get("ok", false)), true)
	check("确认后退出初设", bool(s.state.setup_active), false)
	var late: Dictionary = s.submit(Proto.make_command("b", Proto.new_command_id(),
		s.seq, "setup_place", {"units": ["C042"], "hex": "A.7.6"}))
	check("确认后不能再落位", str(late.get("code", "")), Proto.ERR_WRONG_SEAT)

	# 存档恢复：落位与确认都已持久化。
	var resumed: Dictionary = SessionScript.resume(store, mid)
	check("初设局可恢复", bool(resumed.get("ok", false)), true)
	if bool(resumed.get("ok", false)):
		var r = resumed["session"]
		check("恢复后退出初设", bool(r.state.setup_active), false)
		check("恢复后落位保留", str(r.state.unit_state["C042"].get("hex", "")), "A.7.7")
		check("恢复后序号一致", int(r.seq), int(s.seq))
		check("恢复后无残留待选", r.decision.is_empty(), true)

	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
