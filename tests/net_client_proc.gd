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


func _find_fj_order(st) -> Dictionary:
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
				var placed: Dictionary = c.placement(uid, hx,
					mode_id.trim_suffix("_reduced"), mode_id.ends_with("_reduced"))
				if bool(placed.get("ok", false)):
					return {"uid": uid, "hex": hx, "choice": mode_id}
	return {}


## FJ 跨进程：双方先推进到空降阶段；轴心安排一单并结算，盟军只等广播。
## 轴心写完 done 文件后盟军才收尾，避免一方先退出把对局暂停。
func _fj_airflow(guest, app, done_path: String) -> Dictionary:
	var advanced := await _advance_to_air_drop(guest, app)
	if not bool(advanced.get("ok", false)):
		var failed := {"ok": false, "stage": "advance", "error": str(advanced.get("error", ""))}
		_write(done_path, failed)
		return failed
	if str(guest.client.side) != "axis":
		if not await _wait_file(done_path, 20000):
			return {"ok": false, "stage": "wait_done", "error": "leader done missing"}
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
		return {"ok": follower_ok, "role": "follower",
			"leader": leader, "seq": int(guest.client.seq) if guest.client != null else -1}
	var order := _find_fj_order(app.state)
	if order.is_empty():
		var no_order := {"ok": false, "stage": "find_order", "error": "no valid air order"}
		_write(done_path, no_order)
		return no_order
	var plan := await _submit_wait(guest, "air_plan", order)
	var result := {"ok": bool(plan.get("ok", false)), "role": "leader",
		"stage": "plan", "order": order, "plan": plan}
	if not bool(plan.get("ok", false)):
		result["error"] = str(plan.get("error", ""))
		_write(done_path, result)
		return result
	var resolved := await _submit_wait(guest, "air_plan_resolve", {})
	result["stage"] = "resolve"
	result["resolve"] = resolved
	result["ok"] = bool(resolved.get("ok", false))
	result["seq"] = int(guest.client.seq)
	if not bool(resolved.get("ok", false)):
		result["error"] = str(resolved.get("error", ""))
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
			action_result = await _fj_airflow(guest, app, done_path)
		target_seq = int(guest.client.seq)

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