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
		var payload := {"choice": choice}
		# 与本地一致：防空先点格进 aaGuns，再在炮卡窗整批开火。
		if str(pending.get("type", "")) == "aaGuns":
			payload = {"choice": "", "choices": pending.get("options", [])}
		var sent := await _submit_wait(guest, "air_choice", payload)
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


func _wait_seq(guest, before: int, timeout_ms: int = 8000) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		guest.poll()
		if guest.client != null and int(guest.client.seq) > before:
			await create_timer(0.08).timeout
			return true
		await create_timer(0.05).timeout
	return false


func _wait_app(guest, app, pred: Callable, timeout_ms: int = 8000) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		guest.poll()
		if app.state != null and bool(pred.call()):
			return true
		await create_timer(0.05).timeout
	return false


func _fj_ui_dbg(guest, app) -> Dictionary:
	var st = app.state
	return {
		"seatSide": str(guest.client.side) if guest.client != null else "",
		"localSide": str(app.local_side),
		"aiRunning": bool(app._ai_running),
		"airAaHold": bool(app._air_aa_hold),
		"endText": str(app.end_button.text) if app.end_button != null else "",
		"status": str(guest.status),
		"lastError": str(guest.client.last_error) if guest.client != null and "last_error" in guest.client else "",
		"hasState": st != null,
		"phase": int(st.phase) if st != null else -1,
		"active": str(st.active_side) if st != null else "",
		"setupActive": bool(st.setup_active) if st != null else false,
		"gameOver": bool(st.game_over) if st != null else false,
		"endNull": app.end_button == null,
		"endVisible": app.end_button.visible if app.end_button != null else false,
		"endDisabled": app.end_button.disabled if app.end_button != null else false,
		"netBusy": bool(app._net_busy),
		"interrupt": app._net_interrupt.duplicate(true) if app._net_interrupt is Dictionary else {},
	}


func _fj_ui_advance_phase(guest, app, want_phase: int, timeout_ms: int = 25000) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		guest.poll()
		if app.state != null:
			if int(app.state.phase) == want_phase:
				return true
			if bool(app.state.game_over):
				return false
			if str(guest.client.side) == str(app.state.active_side) \
					and app.end_button != null and app.end_button.visible \
					and not app.end_button.disabled:
				var before := int(guest.client.seq)
				app.end_button.pressed.emit()
				await _wait_seq(guest, before, 6000)
				continue
		await create_timer(0.05).timeout
	return false


func _fj_ui_plan(guest, app, uid: String, hx: String, choice: String) -> Dictionary:
	var planner = app._planned_air_controller()
	if planner == null:
		return {"ok": false, "error": "no air planner", "uid": uid, "hex": hx, "choice": choice}
	if not bool(planner.airdrop_select(uid)):
		return {"ok": false, "error": "roster select failed", "uid": uid, "hex": hx, "choice": choice}
	app._refresh()
	var idx := -1
	for i in app.air_plan_mode.item_count:
		if str(app.air_plan_mode.get_item_metadata(i)) == choice:
			idx = i
			break
	if idx < 0:
		return {"ok": false, "error": "choice missing: " + choice, "uid": uid, "hex": hx, "choice": choice}
	app.air_plan_mode.select(idx)
	var before := int(guest.client.seq)
	app._on_drop_hex(hx)
	if not await _wait_seq(guest, before, 8000):
		return {"ok": false, "error": "air_plan rejected: " + str(guest.client.last_error),
			"uid": uid, "hex": hx, "choice": choice}
	await create_timer(0.05).timeout
	return {"ok": true, "uid": uid, "hex": hx, "choice": choice}


func _fj_ui_handle_pending(guest, app, timeout_ms: int = 40000) -> Dictionary:
	var deadline := Time.get_ticks_msec() + timeout_ms
	var count := 0
	var by_type := {}
	while Time.get_ticks_msec() < deadline:
		guest.poll()
		if app.state == null:
			await create_timer(0.05).timeout
			continue
		var planner = app._planned_air_controller()
		if planner == null:
			await create_timer(0.05).timeout
			continue
		var info: Dictionary = planner.controls()
		var ledger: Dictionary = planner._ledger()
		var stage := str(ledger.get("stage", ""))
		var pending: Dictionary = info.get("pending", {})
		if pending.is_empty():
			if stage == "closed":
				return {"ok": true, "choices": count, "byType": by_type, "closed": true}
			await create_timer(0.05).timeout
			continue
		if _fj_pending_owner(pending) != str(guest.client.side):
			await create_timer(0.05).timeout
			continue
		var kind := _fj_choice_type(pending)
		var before := int(guest.client.seq)
		if kind == "terrainLoss":
			if app.air_list.get_child_count() <= 0:
				await create_timer(0.05).timeout
				continue
			var btn = app.air_list.get_child(0)
			if btn is Button:
				(btn as Button).pressed.emit()
		else:
			var opts: Array = pending.get("options", [])
			if kind == "aaGuns":
				if not opts.is_empty():
					app._aa_toggle_gun(str(opts[0]))
					app.air_aa_fire.pressed.emit()
			elif not opts.is_empty():
				app._on_glider_adjust_hex(str(opts[0]))
			elif kind == "aa":
				app.air_aa_pass.pressed.emit()
			else:
				app.air_plan_pass.pressed.emit()
		if not await _wait_seq(guest, before, 8000):
			return {"ok": false, "choices": count, "byType": by_type,
				"error": "air_choice rejected: " + str(guest.client.last_error),
				"stage": stage, "pendingType": kind,
				"sel": (app._aa_sel as Array).duplicate() if app.get("_aa_sel") != null else [],
				"seq": int(guest.client.seq)}
		by_type[kind] = int(by_type.get(kind, 0)) + 1
		count += 1
	return {"ok": false, "choices": count, "byType": by_type, "closed": false,
		"error": "pending timeout", "stage": "timeout"}


func _fj_ui_wait_done(guest, app, done_path: String, timeout_ms: int = 60000) -> Dictionary:
	if not await _wait_file(done_path, timeout_ms):
		return {"ok": false, "role": "follower", "error": "leader done missing"}
	var leader := _read_json(done_path)
	var want_seq := int(leader.get("seq", 0))
	var deadline := Time.get_ticks_msec() + 8000
	while Time.get_ticks_msec() < deadline:
		guest.poll()
		if guest.client == null or int(guest.client.seq) >= want_seq:
			break
		await create_timer(0.05).timeout
	await create_timer(0.08).timeout
	var follower_ok := bool(leader.get("ok", false)) and guest.client != null \
		and int(guest.client.seq) >= want_seq
	return {"ok": follower_ok, "role": "follower", "leader": leader,
		"seq": int(guest.client.seq) if guest.client != null else -1}


func _fj_landed_map(app, specs: Array) -> Dictionary:
	var out := {}
	if app.state == null:
		return out
	for sp in specs:
		var uid := str(sp)
		out[uid] = str(app.state.unit_state.get(uid, {}).get("hex", ""))
	return out


func _fj_find_special(app, kind: String, exclude: String = "") -> Dictionary:
	var st = app.state
	if st == null or st.airdrop_mod == null:
		return {}
	var planner = st.airdrop_mod
	if kind == "stadium":
		var shx := str(planner.scenario.get("stadium", ""))
		if shx == "":
			return {}
		for raw_uid in planner.airdrop_roster():
			var uid := str(raw_uid)
			if uid == exclude:
				continue
			var placed: Dictionary = planner.placement(uid, shx, "paradrop")
			if bool(placed.get("ok", false)) and str(placed.get("special", "")) == "stadium":
				return {"uid": uid, "hex": shx, "choice": "paradrop", "kind": "stadium"}
		return {}
	for raw_uid in planner.airdrop_roster():
		var uid2 := str(raw_uid)
		if uid2 == exclude:
			continue
		for raw_hex in st.hexes:
			var hx := str(raw_hex)
			if kind == "village":
				var names: Array = st.terrain_names(hx)
				if not ("Village" in names) or "Woods" in names:
					continue
			var placed2: Dictionary = planner.placement(uid2, hx, "paradrop")
			if bool(placed2.get("ok", false)) and str(placed2.get("special", "")) == kind:
				return {"uid": uid2, "hex": hx, "choice": "paradrop", "kind": kind}
	return {}


func _fj_find_seaplane(app, exclude: String = "") -> Dictionary:
	var st = app.state
	if st == null or st.airdrop_mod == null:
		return {}
	var planner = st.airdrop_mod
	for raw_uid in planner.airdrop_roster():
		var uid := str(raw_uid)
		if uid == exclude:
			continue
		if not planner.airdrop_choices(uid).has("seaplane"):
			continue
		var hist := ""
		if planner.reserve.has(uid):
			hist = str(planner.reserve[uid].get("historicalHex", ""))
		if hist != "" and bool(planner.placement(uid, hist, "seaplane").get("ok", false)):
			return {"uid": uid, "hex": hist, "choice": "seaplane", "kind": "seaplane"}
		for raw_hex in st.hexes:
			var hx := str(raw_hex)
			if bool(planner.placement(uid, hx, "seaplane").get("ok", false)):
				return {"uid": uid, "hex": hx, "choice": "seaplane", "kind": "seaplane"}
	return {}


func _fj_ui_special(guest, app, done_path: String) -> Dictionary:
	if done_path == "":
		return {"ok": false, "error": "missing --done"}
	if not await _fj_ui_advance_phase(guest, app, GameState.Phase.AIR_DROP, 25000):
		return {"ok": false, "stage": "advance", "error": "air drop not reached",
			"dbg": _fj_ui_dbg(guest, app)}
	var me := str(guest.client.side)
	if me == "axis":
		var stadium := _fj_find_special(app, "stadium")
		var village := _fj_find_special(app, "village", str(stadium.get("uid", "")))
		var sea := _fj_find_seaplane(app, str(stadium.get("uid", "")))
		if not stadium.is_empty() and str(village.get("uid", "")) == str(stadium.get("uid", "")):
			village = {}
		if not sea.is_empty() and str(sea.get("uid", "")) != "" \
				and (str(sea.get("uid", "")) == str(stadium.get("uid", "")) \
					or str(sea.get("uid", "")) == str(village.get("uid", ""))):
			sea = _fj_find_seaplane(app, str(village.get("uid", "")))
		var fail := {"ok": false, "role": "leader", "stage": "find",
			"stadium": stadium, "village": village, "seaplane": sea,
			"error": "special target missing"}
		if stadium.is_empty() or village.is_empty() or sea.is_empty():
			_fj_ui_write_fail(done_path, fail)
			return fail
		var specs := [stadium, village, sea]
		var planned: Array = []
		for sp in specs:
			var pr: Dictionary = await _fj_ui_plan(guest, app, str(sp["uid"]),
				str(sp["hex"]), str(sp["choice"]))
			if not bool(pr.get("ok", false)):
				var pf := {"ok": false, "role": "leader", "stage": "plan",
					"planned": planned, "failed": pr, "error": str(pr.get("error", ""))}
				_fj_ui_write_fail(done_path, pf)
				return pf
			planned.append(pr)
		var before := int(guest.client.seq)
		if app.air_plan_resolve == null or not app.air_plan_resolve.visible:
			var rf := {"ok": false, "role": "leader", "stage": "resolve",
				"planned": planned, "error": "resolve button hidden"}
			_fj_ui_write_fail(done_path, rf)
			return rf
		app.air_plan_resolve.pressed.emit()
		if not await _wait_seq(guest, before, 8000):
			var rr := {"ok": false, "role": "leader", "stage": "resolve",
				"planned": planned, "error": "air_plan_resolve rejected"}
			_fj_ui_write_fail(done_path, rr)
			return rr
		var choices := await _fj_ui_handle_pending(guest, app, 45000)
		await create_timer(0.08).timeout
		var uids: Array = []
		for sp in specs:
			uids.append(str(sp["uid"]))
		var stadium_uid := str(stadium.get("uid", ""))
		var result := {
			"ok": bool(choices.get("ok", false)), "role": "leader",
			"stage": "closed" if bool(choices.get("closed", false)) else "choices",
			"planned": planned, "targets": specs.duplicate(true),
			"stadiumUid": stadium_uid,
			"stadiumJumper": bool(app.state.unit_state.get(stadium_uid, {}).get("stadium_jumper", false)),
			"landed": _fj_landed_map(app, uids),
			"choices": int(choices.get("choices", 0)),
			"byType": choices.get("byType", {}),
			"closed": bool(choices.get("closed", false)),
			"seq": int(guest.client.seq),
		}
		if not bool(result["ok"]):
			result["error"] = str(choices.get("error", ""))
		_write(done_path, result)
		return result
	# follower（盟军）：先按本方待选作答，再与轴心写下的最终序号对齐
	var follower_choices := await _fj_ui_handle_pending(guest, app, 45000)
	var sync := await _fj_ui_wait_done(guest, app, done_path, 60000)
	await create_timer(0.08).timeout
	var leader: Dictionary = sync.get("leader", {})
	var uids_f: Array = []
	for sp in leader.get("planned", []):
		uids_f.append(str(sp.get("uid", "")))
	var stadium_uid_f := str(leader.get("stadiumUid", ""))
	var result_f := {
		"ok": bool(sync.get("ok", false)) and bool(leader.get("ok", false)),
		"role": "follower",
		"leader": leader,
		"stadiumUid": stadium_uid_f,
		"stadiumJumper": bool(app.state.unit_state.get(stadium_uid_f, {}).get("stadium_jumper", false)),
		"choices": int(follower_choices.get("choices", 0)),
		"byType": follower_choices.get("byType", {}),
		"landed": _fj_landed_map(app, uids_f),
		"seq": int(guest.client.seq) if guest.client != null else -1,
	}
	if not bool(follower_choices.get("ok", false)):
		result_f["ok"] = false
		result_f["error"] = str(follower_choices.get("error", ""))
	elif not bool(sync.get("ok", false)):
		result_f["error"] = str(sync.get("error", ""))
	return result_f


func _fj_ui_write_fail(done_path: String, result: Dictionary) -> void:
	if not result.has("seq"):
		result["seq"] = 0
	_write(done_path, result)


func _fj_ui_conditional(guest, app, done_path: String) -> Dictionary:
	if done_path == "":
		return {"ok": false, "error": "missing --done"}
	if not await _fj_ui_advance_phase(guest, app, GameState.Phase.AIR_DROP, 15000):
		return {"ok": false, "stage": "advance", "error": "air drop not reached"}
	var me := str(guest.client.side)
	if me == "axis":
		var st = app.state
		var planner = st.airdrop_mod
		var cond_uid := ""
		var cond_ids := {}
		for entry in planner.scenario.get("conditionalAirLanding", {}).get("units", []):
			cond_ids[str(entry.get("unitId", ""))] = true
		for raw in planner.airdrop_roster():
			var uid := str(raw)
			if cond_ids.has(uid) and planner.airdrop_choices(uid).has("air_landing"):
				cond_uid = uid
				break
		var unlocked := bool((st.vp_ledger.get("airlift", {}) as Dictionary).get("conditionalUnlocked", false))
		var fail := {"ok": false, "role": "leader", "stage": "find",
			"unlocked": unlocked, "condUid": cond_uid, "error": "conditional unit missing"}
		if cond_uid == "":
			_fj_ui_write_fail(done_path, fail)
			return fail
		var land_hx := ""
		for raw_hx in planner.fields.keys():
			var hx := str(raw_hx)
			if not st.enemy_units_at(hx, "axis").is_empty():
				continue
			if bool(planner.placement(cond_uid, hx, "air_landing").get("ok", false)):
				land_hx = hx
				break
		if land_hx == "":
			fail["error"] = "no landing field"
			_fj_ui_write_fail(done_path, fail)
			return fail
		var pr: Dictionary = await _fj_ui_plan(guest, app, cond_uid, land_hx, "air_landing")
		if not bool(pr.get("ok", false)):
			var pf := {"ok": false, "role": "leader", "stage": "plan",
				"unlocked": unlocked, "condUid": cond_uid, "hex": land_hx,
				"failed": pr, "error": str(pr.get("error", ""))}
			_fj_ui_write_fail(done_path, pf)
			return pf
		var before := int(guest.client.seq)
		if app.air_plan_resolve == null or not app.air_plan_resolve.visible:
			var rf := {"ok": false, "role": "leader", "stage": "resolve",
				"unlocked": unlocked, "condUid": cond_uid, "hex": land_hx,
				"error": "resolve button hidden"}
			_fj_ui_write_fail(done_path, rf)
			return rf
		app.air_plan_resolve.pressed.emit()
		if not await _wait_seq(guest, before, 8000):
			var rr := {"ok": false, "role": "leader", "stage": "resolve",
				"unlocked": unlocked, "condUid": cond_uid, "hex": land_hx,
				"error": "air_plan_resolve rejected"}
			_fj_ui_write_fail(done_path, rr)
			return rr
		var choices := await _fj_ui_handle_pending(guest, app, 45000)
		await create_timer(0.08).timeout
		var result := {
			"ok": bool(choices.get("ok", false)), "role": "leader",
			"unlocked": unlocked, "condUid": cond_uid, "hex": land_hx,
			"landed": _fj_landed_map(app, [cond_uid]),
			"choices": int(choices.get("choices", 0)),
			"byType": choices.get("byType", {}),
			"closed": bool(choices.get("closed", false)),
			"seq": int(guest.client.seq),
		}
		if not bool(result["ok"]):
			result["error"] = str(choices.get("error", ""))
		_write(done_path, result)
		return result
	var follower_choices := await _fj_ui_handle_pending(guest, app, 45000)
	var sync := await _fj_ui_wait_done(guest, app, done_path, 60000)
	await create_timer(0.08).timeout
	var leader: Dictionary = sync.get("leader", {})
	var uid_f := str(leader.get("condUid", ""))
	var result_f := {
		"ok": bool(sync.get("ok", false)) and bool(leader.get("ok", false)),
		"role": "follower",
		"leader": leader,
		"landed": _fj_landed_map(app, [uid_f]),
		"choices": int(follower_choices.get("choices", 0)),
		"byType": follower_choices.get("byType", {}),
		"seq": int(guest.client.seq) if guest.client != null else -1,
	}
	if not bool(follower_choices.get("ok", false)):
		result_f["ok"] = false
		result_f["error"] = str(follower_choices.get("error", ""))
	elif not bool(sync.get("ok", false)):
		result_f["error"] = str(sync.get("error", ""))
	return result_f


func _fj_ui_open_menu(app, hx: String, uid: String) -> void:
	app._select_hex(hx, true, [uid])
	app._refresh()
	app._refresh_work_rule_menu()
	app._open_rule_popup(Vector2(120, 120))


func _fj_ui_menu_snapshot(app, op: String) -> Dictionary:
	var st = app.state
	if st == null:
		return {}
	match op:
		"gold":
			return {
				"goldCarrier": str(st.vp_ledger.get("goldCarrier", "")),
				"movesGold": bool(st.profile.special_units.moves_gold("C106")),
			}
		"reorganize":
			return {"c106StepLost": bool(st.is_step_lost("C106"))}
		"evacuate":
			return {
				"c029Hex": str(st.unit_state.get("C029", {}).get("hex", "")),
				"c029Exited": bool(st.unit_state.get("C029", {}).get("exited", false)),
			}
		"canal_bridge":
			var pend: Dictionary = (st.vp_ledger.get("fjEngineer", {}) as Dictionary).get("pending", {})
			return {
				"engineerPending": pend.has("C261"),
				"engineerFrom": str((pend.get("C261", {}) as Dictionary).get("hex", "")),
				"engineerTo": str((pend.get("C261", {}) as Dictionary).get("to", "")),
				"workCount": st.engineer_works.size(),
			}
	return {}


func _fj_ui_menu(guest, app, done_path: String, op: String) -> Dictionary:
	if done_path == "":
		return {"ok": false, "error": "missing --done"}
	await _wait_app(guest, app, func():
		return app.state != null and guest.client != null \
			and int(app.state.turn) == int((guest.client.view as Dictionary).get("turn", -1)) \
			and int(app.state.phase) == int((guest.client.view as Dictionary).get("phase", -1)), 5000)
	var me := str(guest.client.side)
	var active := str(app.state.active_side) if app.state != null else ""
	if me != active:
		var sync := await _fj_ui_wait_done(guest, app, done_path, 40000)
		await create_timer(0.08).timeout
		var leader_l: Dictionary = sync.get("leader", {})
		var result_f := {
			"ok": bool(sync.get("ok", false)) and bool(leader_l.get("ok", false)),
			"role": "follower",
			"leader": leader_l,
			"op": op,
			"clicked": leader_l.get("clicked", {}),
			"state": _fj_ui_menu_snapshot(app, op),
			"seq": int(guest.client.seq) if guest.client != null else -1,
		}
		if not bool(sync.get("ok", false)):
			result_f["error"] = str(sync.get("error", ""))
		return result_f
	var clicked := {}
	var ux := ""
	var before := int(guest.client.seq)
	match op:
		"gold":
			_fj_ui_open_menu(app, "32.18", "C106")
			var idx_g := -1
			for i in app._work_rule_actions.size():
				if str(app._work_rule_actions[i].get("id", "")) == "gold":
					idx_g = i
					break
			if idx_g < 0:
				var fg := {"ok": false, "role": "leader", "op": op,
					"actions": app._work_rule_actions.duplicate(true), "error": "gold menu item missing"}
				_fj_ui_write_fail(done_path, fg)
				return fg
			clicked = app._work_rule_actions[idx_g].duplicate(true)
			app.rule_popup.emit_signal("id_pressed", idx_g)
		"reorganize":
			_fj_ui_open_menu(app, "49.16", "C024")
			var idx_r := -1
			for i in app._work_rule_actions.size():
				var a: Dictionary = app._work_rule_actions[i]
				if str(a.get("id", "")) == "reorganize" and str(a.get("item", "")) == "C106":
					idx_r = i
					break
			if idx_r < 0:
				var fr := {"ok": false, "role": "leader", "op": op,
					"actions": app._work_rule_actions.duplicate(true), "error": "reorganize menu item missing"}
				_fj_ui_write_fail(done_path, fr)
				return fr
			clicked = app._work_rule_actions[idx_r].duplicate(true)
			app.rule_popup.emit_signal("id_pressed", idx_r)
		"evacuate":
			app._select_hex("59.17", true, ["C029"])
			app._refresh()
			if app.evacuate_button == null or not app.evacuate_button.visible:
				var fe := {"ok": false, "role": "leader", "op": op,
					"error": "evacuate button hidden", "selected": str(app.selected_unit)}
				_fj_ui_write_fail(done_path, fe)
				return fe
			clicked = {"id": "evacuate", "uid": "C029", "label": "撤离选中算子"}
			app.evacuate_button.pressed.emit()
		"canal_bridge":
			_fj_ui_open_menu(app, "2.31", "C261")
			var idx_c := -1
			for i in app._work_rule_actions.size():
				var ac: Dictionary = app._work_rule_actions[i]
				if str(ac.get("engineerKind", "")) == "canal_bridge":
					idx_c = i
					break
			if idx_c < 0:
				var fc := {"ok": false, "role": "leader", "op": op,
					"actions": app._work_rule_actions.duplicate(true), "error": "canal menu item missing"}
				_fj_ui_write_fail(done_path, fc)
				return fc
			clicked = app._work_rule_actions[idx_c].duplicate(true)
			app.rule_popup.emit_signal("id_pressed", idx_c)
			if not bool(app._eng_mode) or app._eng_cands.is_empty():
				var fce := {"ok": false, "role": "leader", "op": op,
					"clicked": clicked, "error": "canal engineer mode not entered"}
				_fj_ui_write_fail(done_path, fce)
				return fce
			ux = str(app._eng_cands[0].get("hex", ""))
			clicked["hex"] = ux
			before = int(guest.client.seq)
			app._on_hex_clicked(ux)
		_:
			return {"ok": false, "role": "leader", "op": op, "error": "unknown menu op"}
	if not await _wait_seq(guest, before, 8000):
		var fr2 := {"ok": false, "role": "leader", "op": op, "clicked": clicked,
			"error": "ui menu action rejected: " + str(guest.client.last_error)}
		_fj_ui_write_fail(done_path, fr2)
		return fr2
	await create_timer(0.08).timeout
	var result := {
		"ok": true, "role": "leader", "op": op, "clicked": clicked,
		"state": _fj_ui_menu_snapshot(app, op),
		"seq": int(guest.client.seq),
	}
	if op == "canal_bridge":
		result["engModeAfter"] = bool(app._eng_mode)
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
	var menu_op := _arg("op")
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
	# 先等客机入席拿到本席阵营，再开 app：真实大厅也是 net_guest 就绪后才实例化盘面，
	# app._ready 依赖 net_guest.client.side 固定 local_side / player_side。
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
	if not bool(ready["ok"]):
		_write(out_path, ready)
		guest.stop()
		quit(1)
		return
	var app = load("res://main.tscn").instantiate()
	app.work_id = work
	app.scenario_id = scenario
	app.game_mode = "NET"
	app.net_seat = seat
	app.net_guest = guest
	root.add_child(app)
	await process_frame
	await process_frame
	_write(out_path, ready)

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
	elif action == "fj_ui_special":
		if done_path == "":
			action_result = {"ok": false, "error": "missing --done"}
		else:
			action_result = await _fj_ui_special(guest, app, done_path)
		target_seq = int(guest.client.seq)
	elif action == "fj_ui_conditional":
		if done_path == "":
			action_result = {"ok": false, "error": "missing --done"}
		else:
			action_result = await _fj_ui_conditional(guest, app, done_path)
		target_seq = int(guest.client.seq)
	elif action == "fj_ui_menu":
		if done_path == "":
			action_result = {"ok": false, "error": "missing --done"}
		else:
			action_result = await _fj_ui_menu(guest, app, done_path, menu_op)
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