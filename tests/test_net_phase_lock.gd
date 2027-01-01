extends SceneTree

## 联机多人同方阶段锁定回归：
## 1) 2V2 同方多席：任一一席点结束阶段只锁定本席，阶段不推进；再点取消；
## 2) 锁定期间该席不能提交其他动作（ERR_LOCKED），队友不受影响；
## 3) 本方全部席位都锁定后才真正推进阶段，锁定自动清空；
## 4) 1V1 单席本方保持原行为：点一次立即推进；
## 5) 存档续局保留未完成的阶段锁定。

const StoreScript = preload("res://scripts/net/match_store.gd")
const SessionScript = preload("res://scripts/net/match_session.gd")
const Proto = preload("res://scripts/net/protocol.gd")

var fails := 0


class FakeClient:
	extends RefCounted
	var seq := 1
	var last_error := ""
	var error_seq := 0
	var welcome_count := 1
	var last_result := {}
	var seat := "a"
	var side := "soviet"
	var view: Dictionary = {}
	var decision: Dictionary = {}

	func poll() -> void:
		pass


class FakeGuest:
	extends RefCounted
	var status := "ready"
	var seat := "a"
	var error := ""
	var client = FakeClient.new()
	var submits: Array = []

	func poll() -> void:
		pass

	func submit(kind: String, payload: Dictionary) -> Dictionary:
		submits.append({"kind": kind, "payload": payload.duplicate(true)})
		return {"ok": true}

	func answer(_kind: String, _choice: Dictionary) -> Dictionary:
		return {"ok": true}


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_multi_seat_lock()
	_test_single_seat_unchanged()
	_test_setup_confirm_lock()
	_test_lock_persist_resume()
	_test_offline_seat_skip()
	await _test_app_end_button()
	print("PHASE LOCK FAILS ", fails)
	quit(1 if fails > 0 else 0)


func _test_multi_seat_lock() -> void:
	var st := GameState.new()
	st.load_work("rostov-41", "2.2", 23)
	var s = SessionScript.new()
	var seats := {"a": "soviet", "a2": "soviet", "b": "axis", "b2": "axis"}
	var setup: Dictionary = s.setup_new(st, seats, null, "rostov-41", "2.2")
	check("2V2 开局成功", bool(setup.get("ok", false)), true)
	check("开局行动方为苏军", str(s.state.active_side), "soviet")
	var start_key := [int(s.state.turn), int(s.state.phase), str(s.state.active_side)]

	# a 第一次点结束阶段：只锁定 a 自己，阶段不动。
	var seq0 := int(s.seq)
	var r1: Dictionary = s.submit(Proto.make_command("a", Proto.new_command_id(), s.seq,
		"end_phase", {}))
	check("a 点结束阶段被接受", bool(r1.get("ok", false)), true)
	check("单席锁定提交推进序号", int(s.seq), seq0 + 1)
	var now_key := [int(s.state.turn), int(s.state.phase), str(s.state.active_side)]
	check("单席锁定不推进阶段", now_key, start_key)
	var va: Dictionary = s.view_for("a")
	var va2: Dictionary = s.view_for("a2")
	var vb: Dictionary = s.view_for("b")
	check("a 本席视图已锁定", bool(va.get("phaseLocked", false)), true)
	check("a2 本席视图未锁定", bool(va2.get("phaseLocked", true)), false)
	check("对手席位不会显示已锁定", bool(vb.get("phaseLocked", true)), false)
	check("双方都看到锁定进度 need=2", int(va2.get("phaseLocks", {}).get("need", 0)), 2)
	check("双方都看到 a 已锁定", va.get("phaseLocks", {}).get("seats", []), ["a"])

	# 已锁定席位不能再提交别的命令；队友可以继续。
	var seq1 := int(s.seq)
	var blocked: Dictionary = s.submit(Proto.make_command("a", Proto.new_command_id(), s.seq,
		"undo", {}))
	check("锁定席位的其他命令被拒", bool(blocked.get("ok", true)), false)
	check("锁定席位被拒错误码", str(blocked.get("code", "")), Proto.ERR_LOCKED)
	check("被拒不推进序号", int(s.seq), seq1)

	# a 再点一次：取消锁定；阶段仍然不动。
	var r2: Dictionary = s.submit(Proto.make_command("a", Proto.new_command_id(), s.seq,
		"end_phase", {}))
	check("a 再点结束阶段取消锁定", bool(r2.get("ok", false)), true)
	check("取消锁定不推进阶段", int(s.state.phase), int(start_key[1]))
	check("取消后 a 本席视图解锁", bool(s.view_for("a").get("phaseLocked", true)), false)
	check("取消后锁定名单清空", s.view_for("a").get("phaseLocks", {}).get("seats", ["x"]), [])

	# 重新锁定后由队友 a2 点结束阶段：本方两席都锁定，阶段才推进。
	var r3: Dictionary = s.submit(Proto.make_command("a", Proto.new_command_id(), s.seq,
		"end_phase", {}))
	check("a 重新锁定被接受", bool(r3.get("ok", false)), true)
	var r4: Dictionary = s.submit(Proto.make_command("a2", Proto.new_command_id(), s.seq,
		"end_phase", {}))
	check("a2 点结束阶段被接受", bool(r4.get("ok", false)), true)
	check("a2 最后一席锁定后推进阶段", int(s.state.phase) != int(start_key[1]), true)
	check("推进后锁定名单清空", s.view_for("a2").get("phaseLocks", {}).get("seats", ["x"]), [])
	check("推进后本席视图解锁", bool(s.view_for("a").get("phaseLocked", true)), false)

	# 新阶段里先由 a2 锁定，a 再点应推进；验证锁定按席位切换而非固定顺序。
	var next_key := [int(s.state.turn), int(s.state.phase), str(s.state.active_side)]
	var r5: Dictionary = s.submit(Proto.make_command("a2", Proto.new_command_id(), s.seq,
		"end_phase", {}))
	check("新阶段 a2 锁定成功", bool(r5.get("ok", false)), true)
	var next_same := [int(s.state.turn), int(s.state.phase), str(s.state.active_side)]
	check("新阶段单席锁定不推进", next_same, next_key)
	var r6: Dictionary = s.submit(Proto.make_command("a", Proto.new_command_id(), s.seq,
		"end_phase", {}))
	check("新阶段 a 补锁成功", bool(r6.get("ok", false)), true)
	check("新阶段两席都锁后推进", [int(s.state.turn), int(s.state.phase),
		str(s.state.active_side)] != next_key, true)


func _test_single_seat_unchanged() -> void:
	var st := GameState.new()
	st.load_work("rostov-41", "2.2", 23)
	var s = SessionScript.new()
	var setup: Dictionary = s.setup_new(st, {"a": "soviet", "b": "axis"}, null,
		"rostov-41", "2.2")
	check("1V1 开局成功", bool(setup.get("ok", false)), true)
	var before := [int(s.state.turn), int(s.state.phase), str(s.state.active_side)]
	var r: Dictionary = s.submit(Proto.make_command("a", Proto.new_command_id(), s.seq,
		"end_phase", {}))
	check("1V1 点一次结束阶段被接受", bool(r.get("ok", false)), true)
	check("1V1 立即推进阶段", [int(s.state.turn), int(s.state.phase),
		str(s.state.active_side)] != before, true)
	var v: Dictionary = s.view_for("a")
	check("1V1 need=1", int(v.get("phaseLocks", {}).get("need", 0)), 1)
	check("1V1 锁定名单为空", v.get("phaseLocks", {}).get("seats", ["x"]), [])
	check("1V1 本席不处于锁定态", bool(v.get("phaseLocked", true)), false)


func _test_setup_confirm_lock() -> void:
	var st := GameState.new()
	st.load_work("rostov-41", "2.2", 23)
	# 构造多席同方初设态；active_side 故意设成对手方，验证初设锁定看 setup_side。
	st.setup_active = true
	st.setup_side = "soviet"
	st.setup_groups = []
	st.setup_side_confirmed = {}
	st.active_side = "axis"
	var s = SessionScript.new()
	s.setup_new(st, {"a": "soviet", "a2": "soviet", "b": "axis"}, null,
		"rostov-41", "2.2")
	var r1: Dictionary = s.submit(Proto.make_command("a", Proto.new_command_id(), s.seq,
		"setup_confirm", {}))
	check("初设确认单席锁定成功", bool(r1.get("ok", false)), true)
	check("初设单席锁定不结束初设", bool(s.state.setup_active), true)
	var va: Dictionary = s.view_for("a")
	check("初设锁定 need=2", int(va.get("phaseLocks", {}).get("need", 0)), 2)
	check("初设锁定本席视图已锁定", bool(va.get("phaseLocked", false)), true)
	check("初设锁定名单含 a", va.get("phaseLocks", {}).get("seats", []), ["a"])
	var r_cancel: Dictionary = s.submit(Proto.make_command("a", Proto.new_command_id(), s.seq,
		"setup_confirm", {}))
	check("初设再点取消锁定", bool(r_cancel.get("ok", false)), true)
	check("取消初设锁定不结束初设", bool(s.state.setup_active), true)
	check("取消后本席视图解锁", bool(s.view_for("a").get("phaseLocked", true)), false)
	var r2: Dictionary = s.submit(Proto.make_command("a", Proto.new_command_id(), s.seq,
		"setup_confirm", {}))
	check("初设 a 重新锁定成功", bool(r2.get("ok", false)), true)
	var r3: Dictionary = s.submit(Proto.make_command("a2", Proto.new_command_id(), s.seq,
		"setup_confirm", {}))
	check("初设 a2 补锁成功", bool(r3.get("ok", false)), true)
	check("初设全席锁定后结束初设", bool(s.state.setup_active), false)


func _test_lock_persist_resume() -> void:
	var mid := "m_lock_%d" % (int(Time.get_unix_time_from_system() * 1000.0) % 1000000)
	var store = StoreScript.new()
	store.setup("user://net_tests", mid)
	var st := GameState.new()
	st.load_work("rostov-41", "2.2", 23)
	var s = SessionScript.new()
	var setup: Dictionary = s.setup_new(st, {"a": "soviet", "a2": "soviet", "b": "axis"},
		store, "rostov-41", "2.2")
	check("续局测试开局成功", bool(setup.get("ok", false)), true)
	var r: Dictionary = s.submit(Proto.make_command("a", Proto.new_command_id(), s.seq,
		"end_phase", {}))
	check("续局前 a 锁定成功", bool(r.get("ok", false)), true)
	var restored: Dictionary = SessionScript.resume(store, mid)
	check("续局恢复成功", bool(restored.get("ok", false)), true)
	var s2 = restored.get("session")
	check("续局保留 a 的锁定", bool(s2.view_for("a").get("phaseLocked", false)), true)
	check("续局保留未完成的锁定名单",
		s2.view_for("a2").get("phaseLocks", {}).get("seats", []), ["a"])
	var before := [int(s2.state.turn), int(s2.state.phase), str(s2.state.active_side)]
	var r2: Dictionary = s2.submit(Proto.make_command("a2", Proto.new_command_id(), s2.seq,
		"end_phase", {}))
	check("续局后 a2 补锁成功", bool(r2.get("ok", false)), true)
	check("续局后补锁推进阶段", [int(s2.state.turn), int(s2.state.phase),
		str(s2.state.active_side)] != before, true)


func _test_offline_seat_skip() -> void:
	# 2V2：一名同方队友掉线过宽限后不再要求其点击，剩下一名在线玩家点一次直接推进。
	var st1 := GameState.new()
	st1.load_work("rostov-41", "2.2", 23)
	var s1 = SessionScript.new()
	s1.setup_new(st1, {"a": "soviet", "a2": "soviet", "b": "axis"}, null,
		"rostov-41", "2.2")
	var before1 := [int(s1.state.turn), int(s1.state.phase), str(s1.state.active_side)]
	s1.set_seat_offline("a2", true)
	check("掉线后需锁人数降为 1", int(s1.view_for("a").get("phaseLocks", {}).get("need", 0)), 1)
	var r1: Dictionary = s1.submit(Proto.make_command("a", Proto.new_command_id(), s1.seq,
		"end_phase", {}))
	check("仅剩一席在线的同方直接推进", [int(s1.state.turn), int(s1.state.phase),
		str(s1.state.active_side)] != before1, true)
	check("直接推进后无残留锁定", s1.view_for("a").get("phaseLocks", {}).get("seats", ["x"]), [])

	# 3 人同方：一人掉线，余下两席都锁定才推进；掉线席重连后重新计入人数。
	var st2 := GameState.new()
	st2.load_work("rostov-41", "2.2", 23)
	var s2 = SessionScript.new()
	s2.setup_new(st2, {"a": "soviet", "a2": "soviet", "a3": "soviet", "b": "axis"},
		null, "rostov-41", "2.2")
	var before2 := [int(s2.state.turn), int(s2.state.phase), str(s2.state.active_side)]
	s2.set_seat_offline("a2", true)
	check("3 人方掉线一席后 need=2", int(s2.view_for("a").get("phaseLocks", {}).get("need", 0)), 2)
	var r2: Dictionary = s2.submit(Proto.make_command("a", Proto.new_command_id(), s2.seq,
		"end_phase", {}))
	check("在线第一席锁定成功", bool(r2.get("ok", false)), true)
	check("在线还差一席时阶段不动", [int(s2.state.turn), int(s2.state.phase),
		str(s2.state.active_side)], before2)
	# 掉线席重连：人数恢复 3，a 仍需等 a2/a3 都锁定。
	s2.set_seat_offline("a2", false)
	check("掉线席重连后 need 恢复 3", int(s2.view_for("a").get("phaseLocks", {}).get("need", 0)), 3)
	var r3: Dictionary = s2.submit(Proto.make_command("a3", Proto.new_command_id(), s2.seq,
		"end_phase", {}))
	check("重连后在线第二席锁定成功", bool(r3.get("ok", false)), true)
	check("重连后还缺 a2 时阶段不动", [int(s2.state.turn), int(s2.state.phase),
		str(s2.state.active_side)], before2)
	var r4: Dictionary = s2.submit(Proto.make_command("a2", Proto.new_command_id(), s2.seq,
		"end_phase", {}))
	check("掉线席重连补锁成功", bool(r4.get("ok", false)), true)
	check("全员锁定后推进", [int(s2.state.turn), int(s2.state.phase),
		str(s2.state.active_side)] != before2, true)


func _test_app_end_button() -> void:
	var st := GameState.new()
	st.load_work("rostov-41", "2.2", 23)
	var s = SessionScript.new()
	s.setup_new(st, {"a": "soviet", "a2": "soviet", "b": "axis", "b2": "axis"},
		null, "rostov-41", "2.2")
	s.submit(Proto.make_command("a", Proto.new_command_id(), s.seq, "end_phase", {}))
	var app = load("res://main.tscn").instantiate()
	app.work_id = "rostov-41"
	app.scenario_id = "2.2"
	app.game_mode = "NET"
	var fake = FakeGuest.new()
	fake.client.seq = int(s.seq)
	fake.client.view = s.view_for("a").duplicate(true)
	app.net_guest = fake
	root.add_child(app)
	await process_frame
	await process_frame
	app._net_phase_locks = {"seats": ["a"], "need": 2}
	app._net_my_phase_locked = true
	app._sync_end_button_state()
	check("锁定后按钮改为取消提示", app.end_button.text.contains("已锁定 1/2"), true)
	check("锁定后按钮仍可再点取消", app.end_button.disabled, false)
	check("锁定后按钮提示全部锁定才推进", app.end_button.tooltip_text.contains("2 人"), true)
	# 锁定席位的其他提交在本机直接拦住，不再发往裁判。
	fake.submits.clear()
	var ok: bool = app._net_submit("move", {"target": "A1", "unitIds": ["u1"]})
	check("锁定后其他提交被本机拦住", ok, false)
	check("被拦住的提交不发给裁判", fake.submits.size(), 0)
	# 未锁定时回到普通阶段按钮。
	app._net_my_phase_locked = false
	app._net_end_pending_seq = -1
	app._sync_end_button_state()
	check("未锁定时不显示已锁定", app.end_button.text.contains("已锁定"), false)
	check("未锁定时按钮仍为阶段名", app.end_button.text.contains("结束"), true)
	# 客机连点防护：提交后在途期间按钮进入“确认中”，第二笔不再发出。
	fake.submits.clear()
	check("未锁定提交结束阶段成功", app._net_submit("end_phase", {}), true)
	check("提交后进入确认中", app.end_button.text.contains("确认中"), true)
	check("确认中按钮禁用", app.end_button.disabled, true)
	check("确认中重复点击被忽略", app._net_submit("end_phase", {}), false)
	check("只发出一笔结束阶段", fake.submits.size(), 1)
	# 模拟裁判回包：序号推进 + 本席视图锁定。
	fake.client.seq = 2
	fake.client.view["phaseLocks"] = {"seats": ["a"], "need": 2}
	fake.client.view["phaseLocked"] = true
	app._net_poll()
	app._sync_end_button_state()
	check("回包后清除在途状态并显示已锁定", app.end_button.text.contains("已锁定 1/2"), true)
	app.queue_free()
	await process_frame
