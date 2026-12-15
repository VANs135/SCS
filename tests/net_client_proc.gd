extends SceneTree

## 跨进程联机客户端探针：在独立 Godot 进程里载入真实 main.tscn，
## 用邀请文件加入裁判，等待 ready 后按参数执行一条命令，再把本席序号/视图
## 写进结果文件。父测试只负责拉起进程和收结果，不在本进程内共享状态。
##
## 用法：
##   godot --headless --path . --script res://tests/net_client_proc.gd -- \
##     --invite-file=<SCS1 文本> --seat=a --work=it-never-snows --scenario=5.4 \
##     --out=<ready.json> --final=<final.json> --go=<go 文件> [--action=air_drop]

const DirectMatchScript = preload("res://scripts/net/direct_match.gd")


func _init() -> void:
	call_deferred("_run")


func _arg(name: String) -> String:
	var prefix := "--%s=" % name
	for a in OS.get_cmdline_user_args():
		var text := str(a)
		if text.begins_with(prefix):
			return text.substr(prefix.length())
	return ""


func _write(path: String, data: Dictionary) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify(data))
	f.close()


func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}


func _wait_file(path: String, timeout_ms: int = 20000) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		if FileAccess.file_exists(path):
			return true
		await create_timer(0.05).timeout
	return FileAccess.file_exists(path)


func _submit_wait(guest, kind: String, payload: Dictionary) -> Dictionary:
	var before := int(guest.client.seq)
	var sent: Dictionary = guest.submit(kind, payload)
	if not bool(sent.get("ok", false)):
		return sent
	var deadline := Time.get_ticks_msec() + 8000
	while Time.get_ticks_msec() < deadline:
		guest.poll()
		if int(guest.client.seq) > before:
			sent["seq"] = int(guest.client.seq)
			return sent
		await create_timer(0.05).timeout
	sent["ok"] = false
	sent["error"] = str(guest.client.last_error)
	return sent


func _sync_state(guest, app, timeout_ms: int = 5000) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		guest.poll()
		if app.state != null and guest.client != null:
			var view: Dictionary = guest.client.view
			if int(app.state.turn) == int(view.get("turn", -1)) \
					and int(app.state.phase) == int(view.get("phase", -1)):
				return true
		await create_timer(0.05).timeout
	return false


## FJ 的开局不是空降阶段：两席按当前行动方各自结束阶段，推到空降阶段。
## 只有 active_side 对应的进程会发 end_phase，避免两边同时提交。
func _advance_to_air_drop(guest, app) -> Dictionary:
	for _i in range(30):
		guest.poll()
		if guest.client == null:
			return {"ok": false, "error": "client missing"}
		if app.state == null:
			await create_timer(0.05).timeout
			continue
		if bool(app.state.game_over):
			return {"ok": false, "error": "game over before air drop"}
		if int(app.state.phase) == int(GameState.Phase.AIR_DROP):
			return {"ok": true, "phase": int(app.state.phase)}
		if str(app.state.active_side) == str(guest.client.side):
			var sent := await _submit_wait(guest, "end_phase", {})
			if not bool(sent.get("ok", false)):
				return {"ok": false, "error": "end_phase: " + str(sent.get("error", ""))}
			if not await _sync_state(guest, app):
				return {"ok": false, "error": "state sync after end_phase"}
		else:
			await create_timer(0.05).timeout
	return {"ok": false, "error": "air drop not reached"}


func _fj_near_aa(st, hx: String) -> bool:
	if st == null or st.profile == null:
		return false
	for gun in st.profile.fire_support.aa_units("allied"):
		var aa: Dictionary = st.unit_def(gun).get("aa", {})
		if aa.is_empty():
			continue
		if HexGrid.distance(str(st.unit_state[gun]["hex"]), hx) <= int(aa.get("range", 0)):
			return true
	return false


func _find_fj_order(st, near_aa := false) -> Dictionary:
	if st == null or st.airdrop_mod == null:
		return {}
	var c = st.airdrop_mod
	var planned: Dictionary = c.controls().get("planned", {})
	for raw in c.airdrop_roster():
		var uid := str(raw)
		if planned.has(uid):
			continue
		var choices: Dictionary = c.airdrop_choices(uid)
		if choices.is_empty():
			continue
		for mode in choices:
			var mode_id := str(mode)
			for raw_hex in st.hexes:
				var hx := str(raw_hex)
				if near_aa and not _fj_near_aa(st, hx):
					continue
				var placed: Dictionary = c.placement(uid, hx,
					mode_id.trim_suffix("_reduced"), mode_id.ends_with("_reduced"))
				if bool(placed.get("ok", false)):
					if near_aa and str(placed.get("special", "")) != "":
						continue
					return {"uid": uid, "hex": hx, "choice": mode_id}
	return {}


func _fj_pending_owner(pending: Dictionary) -> String:
	var side := str(pending.get("side", ""))
	return side if side != "" else "axis"


func _fj_pick_choice(pending: Dictionary) -> String:
	var kind := str(pending.get("type", ""))
	if kind == "terrainLoss":
		var units: Array = pending.get("units", [])
		return str(units[0]) if not units.is_empty() else ""
	var options: Array = pending.get("options", [])
	# AA 和飘散都从裁判给的高亮格里取第一格；空数组表示放弃/中止。
	return str(options[0]) if not options.is_empty() else ""


func _fj_choice_type(pending: Dictionary) -> String:
	return str(pending.get("type", "unknown"))


## 轴心一次可以安排多单，直到没有合法算子或达到测试上限。
## use_history 为真时先让裁判按历史落点整批预排，再用普通合法格补排。
func _plan_fj_wave(guest, app, limit: int, use_history := false) -> Dictionary:
	var planned := 0
	var history_orders := 0
	var details: Array = []
	if use_history:
		var hist := await _submit_wait(guest, "air_plan_historical", {})
		if not bool(hist.get("ok", false)):
			return {"ok": false, "orders": 0, "history": 0, "filled": 0,
				"details": details,
				"error": "air_plan_historical: " + str(hist.get("error", ""))}
		var c0 = app.state.airdrop_mod if app.state != null else null
		for _h in 30:
			guest.poll()
			c0 = app.state.airdrop_mod if app.state != null else null
			if c0 != null and not (c0.controls().get("planned", {}) as Dictionary).is_empty():
				break
			await create_timer(0.05).timeout
		if c0 != null:
			history_orders = (c0.controls().get("planned", {}) as Dictionary).size()
		if history_orders <= 0:
			return {"ok": false, "orders": 0, "history": 0, "filled": 0,
				"details": details, "error": "air_plan_historical: empty"}
		planned = history_orders
	for _i in range(limit):
		var c = app.state.airdrop_mod if app.state != null else null
		if c == null or int(c.airdrop_available_points("airDrop")) <= 0:
			break
		# 首单尽量落在盟军防空火网内，后面的单再按普通合法落点铺开，
		# 这样完整波次既覆盖多单，也能把防空作答交给盟军席。
		var order := _find_fj_order(app.state, _i == 0)
		if order.is_empty() and _i == 0:
			order = _find_fj_order(app.state, false)
		if order.is_empty():
			break
		var sent := await _submit_wait(guest, "air_plan", order)
		if not bool(sent.get("ok", false)):
			return {"ok": false, "orders": planned, "history": history_orders,
				"filled": planned - history_orders, "details": details,
				"error": "air_plan: " + str(sent.get("error", ""))}
		details.append(order.duplicate(true))
		planned += 1
		for _j in 30:
			guest.poll()
			var c2 = app.state.airdrop_mod if app.state != null else null
			if c2 != null and (c2.controls().get("planned", {}) as Dictionary).has(str(order["uid"])):
				break
			await create_timer(0.05).timeout
	return {"ok": planned > 0, "orders": planned, "history": history_orders,
		"filled": planned - history_orders, "details": details,
		"error": "" if planned > 0 else "no valid air order"}


## 双方各自只处理轮到自己作答的 air_choice，直到整波结算关闭。
func _drive_fj_choices(guest, app, timeout_ms: int) -> Dictionary:
	var deadline := Time.get_ticks_msec() + timeout_ms
	var count := 0
	var by_type := {}
	while Time.get_ticks_msec() < deadline:
		guest.poll()
		if app.state == null or app.state.airdrop_mod == null:
			await create_timer(0.05).timeout
			continue
		var c = app.state.airdrop_mod
		var l: Dictionary = c._ledger()
		var stage := str(l.get("stage", ""))
		var pending: Dictionary = l.get("pending", {})
		if pending.is_empty():
			if stage == "closed":
				return {"ok": true, "choices": count, "byType": by_type, "closed": true}
			await create_timer(0.05).timeout
			continue
		if _fj_pending_owner(pending) != str(guest.client.side):
			await create_timer(0.05).timeout
			continue
		var choice := _fj_pick_choice(pending)
		var sent := await _submit_wait(guest, "air_choice", {"choice": choice})
		if not bool(sent.get("ok", false)):
			return {"ok": false, "choices": count, "byType": by_type, "closed": false,
				"stage": stage, "error": "air_choice: " + str(sent.get("error", ""))}
		var kind := _fj_choice_type(pending)
		by_type[kind] = int(by_type.get(kind, 0)) + 1
		count += 1
	return {"ok": false, "choices": count, "byType": by_type, "closed": false,
		"stage": "timeout", "error": "air wave choice timeout"}


## FJ 跨进程完整空降波次：轴心安排多单并结算；双方按 pending.side
## 处理防空/飘散/地形损失，直到账本 stage=closed。
func _fj_airflow(guest, app, done_path: String, wave_limit: int = 6,
		use_history := false) -> Dictionary:
	var advanced := await _advance_to_air_drop(guest, app)
	if not bool(advanced.get("ok", false)):
		var failed := {"ok": false, "stage": "advance", "error": str(advanced.get("error", ""))}
		_write(done_path, failed)
		return failed
	if str(guest.client.side) != "axis":
		# 客军先处理自己的防空待选；等轴心确认整波关闭后再对齐序号收尾。
		var follower_choices := await _drive_fj_choices(guest, app, 30000)
		if not bool(follower_choices.get("ok", false)):
			var follower_failed := {"ok": false, "role": "follower",
				"stage": "choices", "result": follower_choices}
			_write(done_path + ".follower_fail", follower_failed)
			return follower_failed
		if not await _wait_file(done_path, 60000):
			return {"ok": false, "role": "follower", "stage": "wait_done",
				"error": "leader done missing", "choices": follower_choices}
		var leader := _read_json(done_path)
		var want_seq := int(leader.get("seq", 0))
		var deadline := Time.get_ticks_msec() + 8000
		while Time.get_ticks_msec() < deadline:
			guest.poll()
			if guest.client == null or int(guest.client.seq) >= want_seq:
				break
			await create_timer(0.05).timeout
		var follower_ok := bool(leader.get("ok", false)) and guest.client != null \
			and int(guest.client.seq) >= want_seq
		return {"ok": follower_ok, "role": "follower", "leader": leader,
			"choices": int(follower_choices.get("choices", 0)),
			"byType": follower_choices.get("byType", {}),
			"closed": true, "seq": int(guest.client.seq) if guest.client != null else -1}
	var wave := await _plan_fj_wave(guest, app, wave_limit, use_history)
	if not bool(wave.get("ok", false)):
		var plan_failed := {"ok": false, "role": "leader", "stage": "plan",
			"orders": int(wave.get("orders", 0)), "error": str(wave.get("error", ""))}
		_write(done_path, plan_failed)
		return plan_failed
	var resolved := await _submit_wait(guest, "air_plan_resolve", {})
	if not bool(resolved.get("ok", false)):
		var resolve_failed := {"ok": false, "role": "leader", "stage": "resolve",
			"orders": int(wave.get("orders", 0)),
			"error": "air_plan_resolve: " + str(resolved.get("error", ""))}
		_write(done_path, resolve_failed)
		return resolve_failed
	var choices := await _drive_fj_choices(guest, app, 30000)
	var result := {"ok": bool(choices.get("ok", false)), "role": "leader",
		"stage": "closed" if bool(choices.get("closed", false)) else "choices",
		"orders": int(wave.get("orders", 0)), "details": wave.get("details", []),
		"history": int(wave.get("history", 0)),
		"filled": int(wave.get("filled", 0)),
		"choices": int(choices.get("choices", 0)),
		"byType": choices.get("byType", {}),
		"closed": bool(choices.get("closed", false)),
		"seq": int(guest.client.seq)}
	if not bool(result["ok"]):
		result["error"] = str(choices.get("error", ""))
	_write(done_path, result)
	return result


func _run() -> void:
	var invite_path := _arg("invite-file")
	var out_path := _arg("out")
	var final_path := _arg("final")
	var go_path := _arg("go")
	var done_path := _arg("done")
	var seat := _arg("seat")
	var work := _arg("work")
	var scenario := _arg("scenario")
	var action := _arg("action")
	var wave_limit := int(_arg("wave-limit"))
	var use_history := _arg("use-history") == "1"
	if invite_path == "" or out_path == "" or final_path == "" or seat == "":
		print("CLIENT_FAIL missing args")
		quit(1)
		return
	if not FileAccess.file_exists(invite_path):
		print("CLIENT_FAIL invite missing")
		quit(1)
		return
	var invite_text := FileAccess.get_file_as_string(invite_path).strip_edges()
	var joined: Dictionary = DirectMatchScript.join_text(invite_text, seat)
	if not bool(joined.get("ok", false)):
		_write(out_path, {"ok": false, "error": str(joined.get("error", "join"))})
		quit(1)
		return
	var guest = joined.get("guest")
	var app = load("res://main.tscn").instantiate()
	app.work_id = work
	app.scenario_id = scenario
	app.game_mode = "NET"
	app.net_seat = seat
	app.net_guest = guest
	root.add_child(app)
	await process_frame
	await process_frame

	var deadline := Time.get_ticks_msec() + 15000
	while Time.get_ticks_msec() < deadline:
		guest.poll()
		if str(guest.status) == "ready" or str(guest.status) == "error":
			break
		await create_timer(0.05).timeout
	var ready := {
		"ok": str(guest.status) == "ready",
		"status": str(guest.status),
		"seat": str(guest.client.seat) if guest.client != null else seat,
		"side": str(guest.client.side) if guest.client != null else "",
		"seq": int(guest.client.seq) if guest.client != null else -1,
		"matchId": str(guest.client.match_id) if guest.client != null else "",
		"error": str(guest.error),
	}
	_write(out_path, ready)
	if not bool(ready["ok"]):
		guest.stop()
		quit(1)
		return

	# 等父测试确认两席都已 ready 再一起行动，避免一方先退出。
	var go_deadline := Time.get_ticks_msec() + 20000
	while Time.get_ticks_msec() < go_deadline:
		guest.poll()
		if go_path == "" or FileAccess.file_exists(go_path):
			break
		await create_timer(0.05).timeout

	var action_result := {"ok": true, "skipped": true}
	var target_seq := int(guest.client.seq) + 1
	if action == "air_drop":
		var uid := ""
		if app.state != null:
			var roster: Array = app.state.airdrop_roster()
			for raw in roster:
				var candidate := str((raw as Dictionary).get("uid", "")) \
					if raw is Dictionary else str(raw)
				if candidate != "" and bool(app.state.airdrop_can_drop(candidate).get("ok", false)):
					uid = candidate
					break
			if uid == "" and not roster.is_empty():
				var first = roster[0]
				uid = str((first as Dictionary).get("uid", "")) if first is Dictionary else str(first)
		if uid == "":
			action_result = {"ok": false, "error": "no airdrop roster"}
		else:
			var sent: Dictionary = guest.submit("air_drop", {"uid": uid})
			action_result = {"ok": bool(sent.get("ok", false)), "uid": uid,
				"error": str(sent.get("detail", ""))}
	elif action == "fj_airflow":
		if done_path == "":
			action_result = {"ok": false, "error": "missing --done"}
		else:
			action_result = await _fj_airflow(guest, app, done_path,
				wave_limit if wave_limit > 0 else 6, use_history)
		target_seq = int(guest.client.seq)
	elif action == "ins_dz":
		# INS 5.2：历史 DZ 只留波兰旅二选一；盟军席按裁判给出的高亮格
		# 提交 air_dz_place，裁判会自动铺满其余标记并离开放置步。
		var dz_deadline := Time.get_ticks_msec() + 15000
		while Time.get_ticks_msec() < dz_deadline:
			guest.poll()
			if app.state != null and bool(app.state.dz_active):
				break
			await create_timer(0.05).timeout
		if app.state == null:
			action_result = {"ok": false, "error": "state missing before DZ"}
		elif not bool(app.state.dz_active):
			action_result = {"ok": false, "error": "DZ not active",
				"mode": str(app.state.dz_mode)}
		else:
			var marker := str(app.state.dz_alt_marker)
			var dz_hex := ""
			var opts: Array = app.state.dz_alt_options
			if marker != "" and not opts.is_empty():
				dz_hex = str(opts[0])
			if marker == "":
				action_result = {"ok": false, "error": "no DZ alt marker",
					"mode": str(app.state.dz_mode)}
			elif dz_hex == "":
				action_result = {"ok": false, "error": "no DZ alt hex",
					"marker": marker}
			else:
				var dz_sent := await _submit_wait(guest, "air_dz_place",
					{"marker": marker, "hex": dz_hex})
				action_result = {"ok": bool(dz_sent.get("ok", false)),
					"marker": marker, "hex": dz_hex,
					"error": str(dz_sent.get("error", dz_sent.get("detail", "")))}
		target_seq = int(guest.client.seq) if guest.client != null else target_seq

	# 双方都等同一个 committed 序号；父测试会同时放行，所以这里等到
	# 目标序号或超时，能把“命令是否广播到另一进程”写进最终结果。
	var final_deadline := Time.get_ticks_msec() + 8000
	while Time.get_ticks_msec() < final_deadline:
		guest.poll()
		if guest.client != null and int(guest.client.seq) >= target_seq:
			break
		await create_timer(0.05).timeout
	if target_seq > int(ready["seq"]) and int(guest.client.seq) < target_seq:
		action_result["ok"] = false
		action_result["error"] = str(guest.client.last_error)

	var final := ready.duplicate(true)
	final["ok"] = bool(ready["ok"]) and str(guest.status) == "ready" \
		and bool(action_result.get("ok", true))
	final["status"] = str(guest.status)
	final["seq"] = int(guest.client.seq) if guest.client != null else -1
	final["targetSeq"] = target_seq
	final["action"] = action_result
	final["viewTurn"] = int((guest.client.view as Dictionary).get("turn", -1)) \
		if guest.client != null else -1
	final["viewPhase"] = int((guest.client.view as Dictionary).get("phase", -1)) \
		if guest.client != null else -1
	final["viewActive"] = str((guest.client.view as Dictionary).get("activeSide", "")) \
		if guest.client != null else ""
	final["error"] = str(guest.error)
	_write(final_path, final)
	guest.stop()
	app.queue_free()
	await process_frame
	quit(0 if bool(final["ok"]) else 1)