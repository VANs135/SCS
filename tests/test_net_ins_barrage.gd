extends SceneTree

## INS 1.10/1.11/2.5 联机炮击回归（首回合发起炮击）：
##  - 首回合盘上没有盟军炮兵，能开火的就是离图炮兵(2.5)与空袭(1.11)；联机炮击载荷里
##    的空袭项是 `air_strike#rN` 伪 id，不能被协议按算子 id 字符表卡成 BAD_PAYLOAD
##    （界面会提示“联机：动作内容不合法”）；
##  - 裁判原子 barrage 要像单机 _resolve_barrage 一样把离图炮交给 offmap_fire，
##    不能拿去 declare_barrage（会被拒“单位无法炮击该目标”）；
##  - 视图带上离图炮台已射记录，客机候选与裁判一致；
##  - 联机原子炮击落账后本机炮击窗收起。
##
## 运行：godot --headless --path . --script tests/test_net_ins_barrage.gd

const SessionScript = preload("res://scripts/net/match_session.gd")
const StoreScript = preload("res://scripts/net/match_store.gd")
const Proto = preload("res://scripts/net/protocol.gd")
const Direct = preload("res://scripts/net/direct_match.gd")
const GAME_SCENE = preload("res://main.tscn")
const WORK := "it-never-snows"
const SCEN := "5.1"

var fails := 0
var _seq_tag := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


## 照 test_ui_barrage_air 的口径把 INS 5.1 直接摆到第 1 回合盟军炮击阶段：
## 跳过初设/空降/DZ，给 3 枚空袭；返回能同时用离图炮和空袭的敌格。
func _ins_barrage_setup(st) -> Dictionary:
	st.load_work(WORK, SCEN, 501)
	st.setup_active = false
	st.dz_active = false
	st.active_side = "allied"
	st.turn = 1
	st.phase = GameState.Phase.BARRAGE
	st.begin_phase()
	st.barrage.air_available["allied"] = 3
	st.barrage.air_used["allied"] = 0
	st.barrage.air_targets_used.clear()
	st.barrage.air_committed.clear()
	for raw in st.hexes:
		var h := str(raw)
		if st.enemy_units_at(h, "allied").is_empty():
			continue
		if not st.air_can_name("allied", h):
			continue
		var off: Array = st.offmap_units_for_target(h, "allied")
		if off.is_empty():
			continue
		return {"target": h, "offmap": str(off[0])}
	return {"target": "", "offmap": ""}


func _new_session() -> Dictionary:
	_seq_tag += 1
	var store = StoreScript.new()
	store.setup("user://net_ins_barrage_test", "m_%d_%d" % [int(Time.get_ticks_msec()), _seq_tag])
	var st := GameState.new()
	var info := _ins_barrage_setup(st)
	var s = SessionScript.new()
	var started: Dictionary = s.setup_new(st, {"a": "allied", "b": "german"}, store, WORK, SCEN, {})
	return {"s": s, "st": st, "ok": bool(started.get("ok", false)),
		"target": str(info.get("target", "")), "offmap": str(info.get("offmap", ""))}


func _cmd(s, seat: String, kind: String, payload: Dictionary) -> Dictionary:
	return s.submit(Proto.make_command(seat, Proto.new_command_id(), s.seq, kind, payload))


func _run() -> void:
	_test_protocol()
	_test_session_picks()
	_test_view_offmap()
	await _test_host_ui()
	print("\nINS NET BARRAGE %s (%d fails)" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(0 if fails == 0 else 1)


func _test_protocol() -> void:
	var hx := "E_Bot.1.9"
	check("协议收空袭伪项", bool(Proto.validate_payload("barrage",
		{"target": hx, "units": ["air_strike#r1"]}).get("ok", false)), true)
	check("协议收拆分子伪项", bool(Proto.validate_payload("barrage",
		{"target": hx, "units": ["INS-0052", "air_strike#b2"]}).get("ok", false)), true)
	check("协议收旧写法 air_strike", bool(Proto.validate_payload("barrage_begin",
		{"target": hx, "units": ["air_strike"]}).get("ok", false)), true)
	check("协议拒乱写 # 伪项", bool(Proto.validate_payload("barrage",
		{"target": hx, "units": ["air_strike#x1"]}).get("ok", false)), false)
	check("协议拒空袭号越界", bool(Proto.validate_payload("barrage",
		{"target": hx, "units": ["air_strike#r13"]}).get("ok", false)), false)
	check("协议仍拒任意分隔符 id", bool(Proto.validate_payload("barrage",
		{"target": hx, "units": ["foo#bar"]}).get("ok", false)), false)
	check("协议仍拒空列表", bool(Proto.validate_payload("barrage",
		{"target": hx, "units": []}).get("ok", false)), false)


func _test_session_picks() -> void:
	# 1) 只带空袭项：协议放行、裁判按枚结算
	var made := _new_session()
	check("开局：INS 5.1 炮击准备", bool(made.get("ok", false)) and str(made.get("target", "")) != "", true)
	if str(made.get("target", "")) == "":
		return
	var s = made["s"]
	var st = made["st"]
	var hx := str(made["target"])
	var r1: Dictionary = _cmd(s, "a", "barrage", {"target": hx, "units": ["air_strike#r1"]})
	check("联机空袭项炮击被接受", bool(r1.get("ok", false)), true)
	check("空袭余量递减", int(st.barrage.air_used.get("allied", 0)), 1)

	# 2) 只带离图炮：走 offmap_fire，不塞给 declare_barrage
	made = _new_session()
	s = made["s"]
	st = made["st"]
	hx = str(made["target"])
	var gun := str(made["offmap"])
	var r2: Dictionary = _cmd(s, "a", "barrage", {"target": hx, "units": [gun]})
	check("联机离图炮炮击被接受", bool(r2.get("ok", false)), true)
	check("离图炮记入本回合已射", int(st.offmap.fired.get(gun, 0)), 1)
	check("离图炮记入本格炮击数", int(st.barrage.counts.get(hx, 0)), 1)

	# 3) 同格一起点离图炮 + 空袭：先全部点名再逐发结算
	made = _new_session()
	s = made["s"]
	st = made["st"]
	hx = str(made["target"])
	gun = str(made["offmap"])
	var r3: Dictionary = _cmd(s, "a", "barrage", {"target": hx, "units": [gun, "air_strike#r1"]})
	check("联机离图炮+空袭同批被接受", bool(r3.get("ok", false)), true)
	check("同批：离图炮已射", int(st.offmap.fired.get(gun, 0)), 1)
	check("同批：空袭已用", int(st.barrage.air_used.get("allied", 0)), 1)
	check("同批：该格本阶段已交火", st.barrage_hex_closed(hx), true)

	# 4) 这一格不能再补炮（1.10）
	var r4: Dictionary = _cmd(s, "a", "barrage", {"target": hx, "units": [gun]})
	check("已交火格拒绝再炮击", bool(r4.get("ok", false)), false)


func _test_view_offmap() -> void:
	var made := _new_session()
	var s = made["s"]
	var st = made["st"]
	var hx := str(made["target"])
	var gun := str(made["offmap"])
	check("视图带 offmap 块", (s.view_for("a") as Dictionary).has("offmap"), true)
	var r: Dictionary = _cmd(s, "a", "barrage", {"target": hx, "units": [gun]})
	check("离图炮联机炮击成功", bool(r.get("ok", false)), true)
	var v: Dictionary = s.view_for("b")
	check("视图记录离图炮已射", int(((v.get("offmap", {}) as Dictionary).get("fired", {}) as Dictionary).get(gun, 0)), 1)
	# 客机镜像：本地 GameState 拿到已射记录后不再把该炮列为候选
	var mirror := GameState.new()
	mirror.load_work(WORK, SCEN, 501)
	mirror.setup_active = false
	mirror.dz_active = false
	mirror.active_side = "allied"
	mirror.turn = 1
	mirror.phase = GameState.Phase.BARRAGE
	mirror.begin_phase()
	check("镜像前该炮可打", mirror.offmap_units_for_target(hx, "allied").has(gun), true)
	NetViewMirror.apply(mirror, v)
	check("镜像后该炮已射", int(mirror.offmap.fired.get(gun, 0)), 1)
	check("镜像后候选不再列出该炮", mirror.offmap_units_for_target(hx, "allied").has(gun), false)


func _test_host_ui() -> void:
	_seq_tag += 1
	var made: Dictionary = Direct.create_host(WORK, SCEN, 501,
		{"a": "allied", "b": "german"}, 0, "a", "user://net_ins_barrage_test", "")
	check("房主开局", bool(made.get("ok", false)), true)
	if not bool(made.get("ok", false)):
		return
	var host = made["host"]
	var s = host.session
	var st = s.state
	st.setup_active = false
	st.dz_active = false
	st.active_side = "allied"
	st.turn = 1
	st.phase = GameState.Phase.BARRAGE
	st.begin_phase()
	st.barrage.air_available["allied"] = 3
	st.barrage.air_used["allied"] = 0
	st.barrage.air_targets_used.clear()
	st.barrage.air_committed.clear()
	var hx := ""
	var gun := ""
	for raw in st.hexes:
		var h := str(raw)
		if st.enemy_units_at(h, "allied").is_empty():
			continue
		if not st.air_can_name("allied", h):
			continue
		var off: Array = st.offmap_units_for_target(h, "allied")
		if off.is_empty():
			continue
		hx = h
		gun = str(off[0])
		break
	check("房主找到同格离图炮+空袭目标", hx != "" and gun != "", true)
	if hx == "" or gun == "":
		host.stop()
		return
	host.client.view = s.view_for("a")
	host.client.seq = s.seq
	var app = GAME_SCENE.instantiate()
	app.name = "HostApp"
	app.net_host = host
	app.game_mode = "NET"
	app.work_id = WORK
	app.scenario_id = SCEN
	root.add_child(app)
	for i in 8:
		await process_frame
		app._net_poll()
	check("房主席位是盟军", app.local_side, "allied")
	check("INS 联机走原子炮击（无 1.6b 两段窗）", app._net_barrage_window(), false)
	app._select_barrage_target(hx)
	check("点敌格进入炮击目标态", app.mode, "barrage_target")
	check("候选含离图炮", app.barrage_candidates.has(gun), true)
	check("炮击窗列出空袭项", app.barrage_air_picks.size(), 3)
	app._on_panel_unit(gun)
	app._on_panel_unit(str(app.barrage_air_picks[0]))
	check("离图炮与空袭可以同批多选", app.barrage_picked.size(), 2)
	var seq_before := int(s.seq)
	app._resolve_barrage()
	for i in 8:
		await process_frame
		app._net_poll()
	check("炮击命令落账", int(s.seq), seq_before + 1)
	check("没有“不合法”拒绝提示", app.toast_label.text.contains("不合法"), false)
	check("裁判结算了离图炮与空袭", int(st.offmap.fired.get(gun, 0)), 1)
	check("裁判扣了空袭", int(st.barrage.air_used.get("allied", 0)), 1)
	check("客机镜像同步离图炮已射", int(app.state.offmap.fired.get(gun, 0)), 1)
	check("落账后炮击窗收起", app.mode == "normal" and app.barrage_target == "", true)
	app.queue_free()
	host.stop()
	await process_frame
