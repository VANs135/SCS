extends SceneTree

## AFB 联机补充兵（1.11）与 1.9b 空袭拆分：
##  - 裁判命令、本席专属视图、对手隐藏、存档恢复、结束阶段门禁；
##  - 联机 UI 不本地改状态，窗口不被 _net_after_refresh 隐藏。

const SessionScript = preload("res://scripts/net/match_session.gd")
const StoreScript = preload("res://scripts/net/match_store.gd")
const Proto = preload("res://scripts/net/protocol.gd")
const ViewMirror = preload("res://scripts/net/view_mirror.gd")
const NetAirdropScript = preload("res://scripts/net/airdrop_net.gd")

const WORK := "autumn-for-barbarossa"
const SCEN := "5.0"

var fails := 0
var pass_n := 0


class FakeClient:
	var seq := 1
	var last_error := ""
	var seat := "b"
	var side := "axis"
	var view: Dictionary = {}
	var decision: Dictionary = {}

	func poll() -> void:
		pass


class FakeGuest:
	var status := "ready"
	var seat := "b"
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
		pass_n += 1
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _cmd(s, seat: String, kind: String, payload: Dictionary) -> Dictionary:
	return s.submit(Proto.make_command(seat, Proto.new_command_id(), int(s.seq), kind, payload))


func _axis_units(st) -> Array:
	var out: Array = []
	for raw in st.unit_state.keys():
		var uid := str(raw)
		if st.is_alive(uid) and st.unit_side(uid) == "axis" \
				and str(st.unit_def(uid).get("type", "")) != "garrison":
			out.append(uid)
	out.sort()
	return out


func _run() -> void:
	check("air_dz_unplace 列入空降协议", NetAirdropScript.supports(NetAirdropScript.K_DZ_UNPLACE), true)
	var bad_pick: Dictionary = Proto.validate_payload("air_choice",
		{"choice": "", "choices": ["a", 3]})
	check("防空多选载荷类型校验", bool(bad_pick.get("ok", true)), false)
	var bad_place: Dictionary = Proto.validate_payload("repl_place",
		{"uid": "u1", "hex": "not hex!"})
	check("补充兵落格载荷校验", bool(bad_place.get("ok", true)), false)

	await _run_ui()
	_run_session()
	_run_garrison_net()

	print("\nAFB NET REPL  %s  (%d passed, %d fails)" % ["PASS" if fails == 0 else "FAIL", pass_n, fails])
	quit(0 if fails == 0 else 1)


func _run_ui() -> void:
	var app = load("res://main.tscn").instantiate()
	var fake = FakeGuest.new()
	app.work_id = WORK
	app.scenario_id = SCEN
	app.game_mode = "NET"
	app.net_guest = fake
	root.add_child(app)
	await process_frame
	await process_frame
	var st = app.state
	if st == null or st.profile == null:
		check("AFB UI 载入", false, true)
		app.queue_free()
		return
	st.setup_active = false
	st.active_side = "axis"
	st.phase = GameState.Phase.REINFORCEMENT
	st.turn = 1
	st.begin_phase()
	app.local_side = "axis"
	var units := _axis_units(st)
	if units.size() < 4:
		check("AFB 有足够算子做 UI 夹具", false, true)
		app.queue_free()
		return
	var u_undo := str(units[0])
	var u_placed := str(units[1])
	var u_red := str(units[2])
	var u_drawn := str(units[3])
	var hx_place := str(st.unit_state[u_red].get("hex", ""))
	var view := {
		"active": true, "side": "axis", "left": 2, "carry": 0,
		"dead": [{"id": str(units[4]) if units.size() > 4 else u_drawn, "name": "阵亡"}],
		"reduced": [{"id": u_red, "name": st.unit_name(u_red), "hex": hx_place}],
		"hexes": [hx_place],
		"drawn": [{"id": u_drawn, "name": st.unit_name(u_drawn)}],
		"placed": [{"id": u_placed, "name": st.unit_name(u_placed), "hex": hx_place}],
		"undoable": [u_undo],
		"needChoice": true,
	}
	st.profile.apply_replacement_view(view)
	app._refresh()
	check("联机补充兵窗打开", app.repl_window.visible, true)
	check("联机补充兵窗不被刷新隐藏", app.repl_window.visible, true)
	check("刚补满算子可撤销", app._repl_unit_can_toggle(u_undo), true)
	check("刚放下算子可回栏", app._repl_unit_can_toggle(u_placed), true)
	check("受损算子可补满", app._repl_unit_can_toggle(u_red), true)

	app._repl_draw_all()
	var sent: Dictionary = fake.submits[-1] if not fake.submits.is_empty() else {}
	check("抽死杯走 repl_draw", str(sent.get("kind", "")), "repl_draw")

	app._repl_drawn_sel.clear()
	app._repl_place_selected(hx_place)
	sent = fake.submits[-1]
	check("落格走 repl_place", str(sent.get("kind", "")), "repl_place")
	check("落格带待放 uid", str(sent.get("payload", {}).get("uid", "")), u_drawn)
	check("落格带目标格", str(sent.get("payload", {}).get("hex", "")), hx_place)
	check("客机落格不改本机窗口数据",
		bool(st.profile.replacement_is_drawn(st, "axis", u_drawn)), true)

	app._repl_flip(u_undo)
	sent = fake.submits[-1]
	check("点刚补满走 repl_undo_flip", str(sent.get("kind", "")), "repl_undo_flip")
	app._repl_flip(u_placed)
	sent = fake.submits[-1]
	check("点刚放下走 repl_return", str(sent.get("kind", "")), "repl_return")
	app._repl_flip(u_red)
	sent = fake.submits[-1]
	check("点受损走 repl_flip", str(sent.get("kind", "")), "repl_flip")

	# 1.9b 空袭拆分局：打开拆分窗后刷新不应被联机收口隐藏。
	st.barrage.air_available["axis"] = 6
	st.barrage.air_used["axis"] = 0
	st.barrage.air_split["axis"] = 0
	st.barrage.air_split_set.erase("axis")
	check("AFB 有待拆分空袭", app._air_split_pending_side(), "axis")
	app._toggle_air_split_window()
	check("联机拆分窗打开", app.air_pick_window.visible, true)
	app._refresh()
	check("刷新后联机拆分窗仍打开", app.air_pick_window.visible, true)
	app._pick_air_split(0)
	sent = fake.submits[-1]
	check("选零拆分走 air_split", str(sent.get("kind", "")), "air_split")
	check("零拆分带 count 0", int(sent.get("payload", {}).get("count", -1)), 0)

	app.queue_free()
	await process_frame
	await process_frame


func _run_garrison_net() -> void:
	var st := GameState.new()
	check("AFB 守备队夹具载入", st.load_work(WORK, SCEN, 5151), true)
	st.setup_active = false
	st.active_side = "axis"
	st.phase = GameState.Phase.MOVEMENT
	st.turn = 2
	st.profile.on_turn_begin(st)
	st.begin_phase()
	var target := ""
	var gid_expect := ""
	for uid in _axis_units(st):
		var chk: Dictionary = st.profile.can_create_garrison(st, str(uid))
		if bool(chk.get("ok", false)):
			target = str(uid)
			gid_expect = str(chk.get("garrison", ""))
			break
	check("找到可拆分守备队的单位", target != "", true)
	if target == "":
		return
	var before: Dictionary = (st.unit_state[target] as Dictionary).duplicate(true)
	var s = SessionScript.new()
	check("守备队会话开局", bool(s.setup_new(st, {"a": "soviet", "b": "axis"}, null,
		WORK, SCEN).get("ok", false)), true)
	var wrong: Dictionary = _cmd(s, "a", "rule_action", {"uid": target, "op": "buildGarrison"})
	check("对手不能拆分守备队", str(wrong.get("code", "")), Proto.ERR_WRONG_SEAT)
	var res: Dictionary = _cmd(s, "b", "rule_action", {"uid": target, "op": "buildGarrison"})
	check("裁判接受 AFB 拆分守备队", bool(res.get("ok", false)), true)
	check("守备队算子落到盘面", gid_expect != "" and st.unit_state.has(gid_expect), true)
	check("母单位掉一步", int(st.unit_state[target].get("step_loss", 0)) > int(before.get("step_loss", 0))
		or int(st.profile.garrisons_in_play(st, "axis")) > 0, true)
	var bad: Dictionary = _cmd(s, "b", "rule_action", {"uid": target, "op": "notAnOp"})
	check("未知专规动作被协议挡下", str(bad.get("code", "")), Proto.ERR_BAD_PAYLOAD)


func _run_session() -> void:
	var st := GameState.new()
	check("AFB 5.0 载入", st.load_work(WORK, SCEN, 4242), true)
	st.setup_active = false
	st.active_side = "axis"
	st.phase = GameState.Phase.REINFORCEMENT
	st.turn = 2
	st.profile.on_turn_begin(st)
	st.begin_phase()
	st.barrage.air_available["axis"] = 6
	st.barrage.air_used["axis"] = 0
	st.barrage.air_split["axis"] = 0
	st.barrage.air_split_set.erase("axis")

	var units := _axis_units(st)
	# 造一个减损单位和一个死杯单位（都在补给内/可进死杯）。
	var supply: Dictionary = st.supply_map("axis")
	var flip_uid := ""
	for uid in units:
		if supply.has(str(st.unit_state[uid].get("hex", ""))):
			flip_uid = str(uid)
			break
	check("找到可在补给内补满的德军", flip_uid != "", true)
	if flip_uid != "":
		st.unit_state[flip_uid]["step_loss"] = true
	var dead_uid := ""
	var pool_units := _axis_units(st)
	for i in range(pool_units.size() - 1, -1, -1):
		var cand := str(pool_units[i])
		if cand == flip_uid:
			continue
		st.eliminate_unit(cand)
		dead_uid = cand
		break
	check("死杯已有阵亡单位", dead_uid != "", true)

	var mid := "m_afb_repl_%d" % int(Time.get_ticks_msec())
	var store = StoreScript.new()
	store.setup("user://net_afb_repl", mid)
	var s = SessionScript.new()
	var started: Dictionary = s.setup_new(st, {"a": "soviet", "b": "axis"}, store, WORK, SCEN)
	check("补充兵会话开局", bool(started.get("ok", false)), true)
	if not bool(started.get("ok", false)):
		return

	var view_b: Dictionary = s.view_for("b")
	var rep_b: Dictionary = view_b.get("work", {}).get("replacement", {})
	check("轴心席收到补充兵视图", bool(rep_b.get("active", false)), true)
	check("补充兵视图带待选提示", bool(rep_b.get("needChoice", false)), true)
	check("补充兵视图有死杯列表", (rep_b.get("dead", []) as Array).size() > 0, true)
	check("补充兵视图有合法落格", (rep_b.get("hexes", []) as Array).size() > 0, true)
	var view_a: Dictionary = s.view_for("a")
	var rep_a: Dictionary = view_a.get("work", {}).get("replacement", {})
	check("对手补充兵视图关闭", bool(rep_a.get("active", true)), false)
	check("对手看不到死杯列表", rep_a.has("dead"), false)

	# 结束阶段门禁：拆分与补充兵没做完不能走。
	var early: Dictionary = _cmd(s, "b", "end_phase", {})
	check("未决定拆分/补充兵不能结束阶段", bool(early.get("ok", true)), false)
	check("拒绝码为规则拒绝", str(early.get("code", "")), Proto.ERR_ILLEGAL)
	var split: Dictionary = _cmd(s, "b", "air_split", {"count": 0})
	check("裁判接受零拆分", bool(split.get("ok", false)), true)
	check("拆分写入裁判状态", bool(st.barrage.air_split_set.get("axis", false)), true)
	var still_early: Dictionary = _cmd(s, "b", "end_phase", {})
	check("补充兵未清仍不能结束阶段", bool(still_early.get("ok", true)), false)

	var flip: Dictionary = _cmd(s, "b", "repl_flip", {"uid": flip_uid})
	check("裁判接受补满受损单位", bool(flip.get("ok", false)), true)
	check("受损单位已翻回满编", not bool(st.unit_state[flip_uid].get("step_loss", true)), true)
	var rep_b4: Dictionary = s.view_for("b").get("work", {}).get("replacement", {})
	check("视图可撤销刚补满", (rep_b4.get("undoable", []) as Array).has(flip_uid), true)
	var undo: Dictionary = _cmd(s, "b", "repl_undo_flip", {"uid": flip_uid})
	check("裁判接受撤销补满", bool(undo.get("ok", false)), true)
	check("撤销后回到减损面", bool(st.unit_state[flip_uid].get("step_loss", false)), true)
	check("撤销后退回额度", int(st.profile.replacement_left(st, "axis")), 1)

	var draw: Dictionary = _cmd(s, "b", "repl_draw", {})
	check("裁判接受抽死杯", bool(draw.get("ok", false)), true)
	var ch: Dictionary = st.profile.replacement_choices(st, "axis")
	check("抽取后进入待放栏", (ch.get("drawn", []) as Array).size() > 0, true)
	var drew_uid := str((ch.get("drawn", []) as Array)[0].get("id", "")) \
		if not (ch.get("drawn", []) as Array).is_empty() else ""
	var place_hex := str((ch["hexes"] as Array)[0])
	var wrong: Dictionary = _cmd(s, "a", "repl_place", {"uid": drew_uid, "hex": place_hex})
	check("对手不能替放补充兵", str(wrong.get("code", "")), Proto.ERR_WRONG_SEAT)
	var place: Dictionary = _cmd(s, "b", "repl_place", {"uid": drew_uid, "hex": place_hex})
	check("裁判接受放置待放算子", bool(place.get("ok", false)), true)
	check("算子落到盘面", st.unit_state.has(drew_uid) and st.is_alive(drew_uid), true)
	var rep_b2: Dictionary = s.view_for("b").get("work", {}).get("replacement", {})
	var placed_ids: Array = []
	for rec in rep_b2.get("placed", []):
		placed_ids.append(str((rec as Dictionary).get("id", "")))
	check("视图 placed 反映新落格", placed_ids.has(drew_uid), true)
	var ret: Dictionary = _cmd(s, "b", "repl_return", {"uid": drew_uid})
	check("裁判接受回栏重放", bool(ret.get("ok", false)), true)
	check("回栏后算子离开盘面", not st.unit_state.has(drew_uid), true)
	var rep_b3: Dictionary = s.view_for("b").get("work", {}).get("replacement", {})
	var drawn_ids: Array = []
	for rec in rep_b3.get("drawn", []):
		drawn_ids.append(str((rec as Dictionary).get("id", "")))
	check("视图 drawn 反映回栏", drawn_ids.has(drew_uid), true)
	# 刚放下不能按补满撤销（规则口径与本地一致）。
	check("回栏后可再次放置", bool(_cmd(s, "b", "repl_place",
		{"uid": drew_uid, "hex": place_hex}).get("ok", false)), true)
	var bad_undo: Dictionary = _cmd(s, "b", "repl_undo_flip", {"uid": drew_uid})
	check("刚落下的算子不能按补满撤销", bool(bad_undo.get("ok", true)), false)
	check("回栏重放仍保留已放记录", bool(st.profile.replacement_is_placed(st, "axis", drew_uid)), true)

	# 留一个未完成的抽取状态并存档，再恢复：补充兵临时状态/视图必须原样回来。
	if not bool(st.profile.replacement_is_drawn(st, "axis", drew_uid)):
		var ret2: Dictionary = _cmd(s, "b", "repl_return", {"uid": drew_uid})
		check("再回栏准备恢复测试", bool(ret2.get("ok", false)), true)
	var before_draw: Dictionary = st.profile.replacement_choices(st, "axis")
	var loaded: Dictionary = store.load_latest()
	check("补充兵存档已落盘", bool(loaded.get("ok", false)), true)
	var again: Dictionary = SessionScript.resume(store, mid)
	check("补充兵对局可恢复", bool(again.get("ok", false)), true)
	if bool(again.get("ok", false)):
		var s2 = again.get("session")
		var after: Dictionary = s2.state.profile.replacement_choices(s2.state, "axis")
		check("恢复后补充兵额度一致", int(after.get("left", -1)), int(before_draw.get("left", -2)))
		check("恢复后待放栏一致", after.get("drawn", []), before_draw.get("drawn", []))
		check("恢复后已放清单一致", after.get("placed", []), before_draw.get("placed", []))
		check("恢复后仍不能跳过补充兵", bool(_cmd(s2, "b", "end_phase", {}).get("ok", true)), false)
		var rep2: Dictionary = s2.view_for("b").get("work", {}).get("replacement", {})
		check("恢复后本席视图仍带补充兵", bool(rep2.get("active", false)), true)
		# 跨端镜像：客机拿到裁判视图后可用同一份补充兵 UI 数据。
		var guest := GameState.new()
		guest.load_work(WORK, SCEN, 4242)
		ViewMirror.apply(guest, s2.view_for("b"))
		var gch: Dictionary = guest.profile.replacement_choices(guest, "axis")
		check("客机镜像补充兵额度", int(gch.get("left", -1)), int(before_draw.get("left", -2)))
		check("客机镜像待放栏数量", (gch.get("drawn", []) as Array).size(),
			(before_draw.get("drawn", []) as Array).size())