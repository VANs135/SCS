extends SceneTree

## INS 1.15 工兵作业联机回归（裁判会话 + 视图镜像）：
##  - 5.4 初设指定渡口走 engineer/setup_ferry，且未指定不能 setup_confirm；
##  - 5.7 移动阶段造/撤渡口走裁判命令，客机镜像 engineerWorks/桥/浮桥/渡口额度；
##  - 桥接单位架桥走裁判命令，结果（骰点/成败）下发本席且客机镜像成桥；
##  - 非行动方/非法格边被拒绝，状态不被改写。

const SessionScript = preload("res://scripts/net/match_session.gd")
const Proto = preload("res://scripts/net/protocol.gd")
const Mirror = preload("res://scripts/net/view_mirror.gd")

const WORK := "it-never-snows"

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _new_session(scen: String, seed_v: int) -> Object:
	var g := GameState.new()
	g.load_work(WORK, scen, seed_v)
	var s = SessionScript.new()
	var r: Dictionary = s.setup_new(g, {"a": "allied", "b": "german"}, null, WORK, scen)
	if not bool(r.get("ok", false)):
		print("  setup_new failed: ", r)
	return s


func _cmd(s, seat: String, kind: String, payload: Dictionary) -> Dictionary:
	return s.submit(Proto.make_command(seat, Proto.new_command_id(),
		int(s.seq), kind, payload))


func _client(scen: String, seed_v: int) -> GameState:
	var c := GameState.new()
	c.load_work(WORK, scen, seed_v)
	return c


func _movement_phase(s) -> void:
	var st = s.state
	st.setup_active = false
	st.dz_active = false
	st.active_side = "allied"
	st.phase = GameState.Phase.MOVEMENT
	st.begin_phase()
	st.reinforcement_choices.clear()
	st.reinforcement_hold_pending = false
	st.overstack_pending.clear()
	s.decision = {}
	s.step_pending = {}


func _found_cand(cands: Array, key: String, val: String) -> Dictionary:
	for c in cands:
		if c is Dictionary and str(c.get(key, "")) == val:
			return c
	return {}


func _run() -> void:
	_test_setup_ferry()
	_test_movement_ferry_and_bridge()
	_test_view_fields()
	print("NET INS ENGINEERS  ", "PASS" if fails == 0 else "FAIL", "  fails=", fails)
	quit(0 if fails == 0 else 1)


# ---------------------------------------------------------------- 5.4 初设渡口
func _test_setup_ferry() -> void:
	print("-- 5.4 初设指定渡口")
	var s = _new_session("5.4", 6401)
	var st = s.state
	check("5.4 开局在初设", bool(st.setup_active), true)
	check("5.4 初设先进德军", str(st.setup_side), "german")
	st.setup_auto_side("german")
	var g_ok: Dictionary = _cmd(s, "b", "setup_confirm", {})
	check("德军无渡口可确认初设", bool(g_ok.get("ok", false)), true)
	check("5.4 确认后轮到盟军初设", str(st.setup_side), "allied")
	st.setup_auto_side("allied")
	var spec: Dictionary = st.setup_engineer_ferry()
	check("5.4 有初设渡口工兵", not spec.is_empty(), true)
	var uid := str(spec.get("uid", ""))
	var cands: Array = st.profile.engineer_candidates(st, uid, "setup_ferry")
	check("5.4 有初设渡口候选", not cands.is_empty(), true)
	var target := str((cands[0] if not cands.is_empty() else {}).get("hex", ""))
	var early: Dictionary = _cmd(s, "a", "setup_confirm", {})
	check("未指定渡口不能确认盟军初设", bool(early.get("ok", true)), false)
	if not bool(early.get("ok", true)):
		var em: Dictionary = early.get("message", {}) if early.get("message", {}) is Dictionary else {}
		check("拒绝提示指向先指定渡口",
			str(early.get("detail", em.get("detail", ""))).contains("渡口"), true)
	var wrong_seat: Dictionary = _cmd(s, "b", "engineer",
		{"uid": uid, "kind": "setup_ferry", "hex": target})
	check("德军不能代盟军指定初设渡口", bool(wrong_seat.get("ok", true)), false)
	var r: Dictionary = _cmd(s, "a", "engineer",
		{"uid": uid, "kind": "setup_ferry", "hex": target})
	check("联机指定初设渡口被接受", bool(r.get("ok", false)), true)
	check("裁判记下初设渡口", st.setup_engineer_ferry_placed(), true)
	check("初设渡口工兵留在锚格", str(st.unit_state.get(uid, {}).get("hex", "")),
		str(spec.get("hex", "")))
	var msgs: Dictionary = r.get("messages", {}) if r.get("messages", {}) is Dictionary else {}
	var msg_a: Dictionary = msgs.get("a", {}) if msgs.get("a", {}) is Dictionary else {}
	var view_a: Dictionary = msg_a.get("view", {}) if msg_a.get("view", {}) is Dictionary else {}
	var last: Dictionary = view_a.get("lastEngineer", {}) if view_a.get("lastEngineer", {}) is Dictionary else {}
	check("初设渡口结果下发给本席", [str(last.get("kind", "")), str(last.get("uid", "")),
		str(last.get("side", ""))], ["setup_ferry", uid, "allied"])
	var client = _client("5.4", 6401)
	Mirror.apply(client, view_a)
	check("客机镜像初设渡口", client.setup_engineer_ferry_placed(), true)
	check("客机初设渡口仍在工程师名下",
		str(client.engineer_works[0].get("uid", "")) if not client.engineer_works.is_empty() else "",
		uid)
	var ok: Dictionary = _cmd(s, "a", "setup_confirm", {})
	check("指定渡口后盟军可确认初设", bool(ok.get("ok", false)), true)
	check("5.4 初设完成", bool(st.setup_active), false)


# ---------------------------------------------------------------- 移动阶段渡口/桥
func _test_movement_ferry_and_bridge() -> void:
	print("-- 5.7 移动阶段渡口与架桥")
	var s = _new_session("5.7", 6402)
	var st = s.state
	_movement_phase(s)
	var uid := "INS-0361"
	st.engineer_works.clear()
	st._place_unit(uid, "B.21.33", false)
	st.unit_state[uid]["moved"] = false
	st.unit_state[uid]["mp_spent"] = 0.0
	st.unit_state[uid]["dg"] = false
	var cands: Array = st.profile.engineer_candidates(st, uid, "ferry")
	var found := _found_cand(cands, "middle", "B.22.33")
	check("5.7 联机有封锁格渡口候选", not found.is_empty(), true)
	check("5.7 对岸是 B.23.34", str(found.get("hex", "")), "B.23.34")
	var wrong: Dictionary = _cmd(s, "b", "engineer",
		{"uid": uid, "kind": "ferry", "hex": "B.23.34"})
	check("德军不能代发渡口命令", bool(wrong.get("ok", true)), false)
	var bad_hex: Dictionary = _cmd(s, "a", "engineer",
		{"uid": uid, "kind": "ferry", "hex": "B.22.34"})
	check("非候选对岸被裁判拒绝", bool(bad_hex.get("ok", true)), false)
	check("非法格边不建渡口", st.engineer_works.size(), 0)
	var r: Dictionary = _cmd(s, "a", "engineer",
		{"uid": uid, "kind": "ferry", "hex": "B.23.34"})
	check("联机造跨整格渡口被接受", bool(r.get("ok", false)), true)
	check("裁判记下跨整格渡口", st.engineer_works.size(), 1)
	if not st.engineer_works.is_empty():
		var w: Dictionary = st.engineer_works[0]
		check("渡口归属/锚格/两跳", [str(w.get("side", "")), str(w.get("hex", "")),
			(w.get("spans", []) as Array).size()], ["allied", "B.22.33", 2])
	check("工兵下水到锚格", str(st.unit_state.get(uid, {}).get("hex", "")), "B.22.33")
	var msgs: Dictionary = r.get("messages", {}) if r.get("messages", {}) is Dictionary else {}
	var msg_a: Dictionary = msgs.get("a", {}) if msgs.get("a", {}) is Dictionary else {}
	var view_a: Dictionary = msg_a.get("view", {}) if msg_a.get("view", {}) is Dictionary else {}
	var last: Dictionary = view_a.get("lastEngineer", {}) if view_a.get("lastEngineer", {}) is Dictionary else {}
	check("渡口结果带两岸与整格标记", [str(last.get("kind", "")),
		bool(last.get("fullHex", false)), (last.get("banks", []) as Array).size()],
		["ferry", true, 2])
	var client = _client("5.7", 6402)
	Mirror.apply(client, view_a)
	check("客机镜像渡口", client.engineer_works.size(), 1)
	check("客机本方可用跨界渡口",
		client.engineer_ferry_links("B.21.33", "allied").has("B.23.34"), true)
	check("客机敌方不能用该渡口",
		client.engineer_ferry_links("B.21.33", "german").is_empty(), true)
	# 撤渡口：客机也需要看到候选并让裁判执行
	var down: Array = st.profile.engineer_candidates(st, uid, "ferry_down")
	check("裁判有撤渡口候选", not down.is_empty(), true)
	var down_hex := str((down[0] if not down.is_empty() else {}).get("hex", ""))
	var rd: Dictionary = _cmd(s, "a", "engineer",
		{"uid": uid, "kind": "ferry_down", "hex": down_hex})
	check("联机撤渡口被接受", bool(rd.get("ok", false)), true)
	check("渡口移除", st.engineer_works.size(), 0)
	check("工兵落岸", str(st.unit_state.get(uid, {}).get("hex", "")), down_hex)
	var msgs_d: Dictionary = rd.get("messages", {}) if rd.get("messages", {}) is Dictionary else {}
	var view_d: Dictionary = ((msgs_d.get("a", {}) as Dictionary).get("view", {}) as Dictionary) \
		if msgs_d.get("a", {}) is Dictionary else {}
	Mirror.apply(client, view_d)
	check("客机镜像撤渡口", client.engineer_works.size(), 0)
	check("客机镜像工兵落岸", str(client.unit_state.get(uid, {}).get("hex", "")), down_hex)

	# 架桥：固定必成便于核对镜像；仍由裁判掷骰下发结果
	st.unit_state.clear()
	st.engineer_works.clear()
	var brg := "INS-0470"
	st._place_unit(brg, "B.21.33", false)
	st.unit_state[brg]["moved"] = false
	st.unit_state[brg]["mp_spent"] = 0.0
	st.unit_state[brg]["dg"] = false
	st.unit_state[brg].erase("bridge_try_turn")
	st.profile.rules.profile_data["engineers"]["bridgeSuccessRolls"] = [1, 6]
	st.profile.rules.profile_data.get("engineers", {})
	var bc: Array = st.profile.engineer_candidates(st, brg, "bridge")
	check("5.7 联机有架桥候选", not bc.is_empty(), true)
	var btarget := str((bc[0] if not bc.is_empty() else {}).get("hex", ""))
	var rb: Dictionary = _cmd(s, "a", "engineer",
		{"uid": brg, "kind": "bridge", "hex": btarget})
	check("联机架桥被接受", bool(rb.get("ok", false)), true)
	check("桥已建成", st.engineer_works.size(), 1)
	if not st.engineer_works.is_empty():
		check("架起的桥是桥接单位", str(st.engineer_works[0].get("kind", "")), "bridge")
	check("桥接单位寄存不占堆叠", st.unit_state.has(brg), false)
	var msgs_b: Dictionary = rb.get("messages", {}) if rb.get("messages", {}) is Dictionary else {}
	var view_b: Dictionary = ((msgs_b.get("a", {}) as Dictionary).get("view", {}) as Dictionary) \
		if msgs_b.get("a", {}) is Dictionary else {}
	var last_b: Dictionary = view_b.get("lastEngineer", {}) as Dictionary
	check("架桥结果含骰点与成功", [str(last_b.get("kind", "")),
		bool(last_b.get("built", false)), int(last_b.get("roll", 0)) >= 1 and int(last_b.get("roll", 0)) <= 6],
		["bridge", true, true])
	var client_b = _client("5.7", 6402)
	Mirror.apply(client_b, view_b)
	check("客机镜像桥", client_b.engineer_works.size(), 1)
	check("客机桥单位已从盘面撤下", client_b.is_alive(brg), false)
	if not client_b.engineer_works.is_empty():
		var ws: Array = client_b.engineer_works[0].get("spans", [])
		if not ws.is_empty():
			check("客机可查到工兵桥",
				str(client_b.engineer_work_for(str(ws[0][0]), str(ws[0][1])).get("kind", "")), "bridge")


# ---------------------------------------------------------------- 视图动态字段
func _test_view_fields() -> void:
	print("-- INS 视图动态字段")
	var s = _new_session("5.7", 6403)
	var st = s.state
	_movement_phase(s)
	var bidx := -1
	for i in st.bridges.size():
		if str(st.bridges[i].get("id", "")) == "B22.34":
			bidx = i
			break
	check("5.7 有 B22.34 桥", bidx >= 0, true)
	if bidx >= 0:
		st.bridges[bidx]["status"] = "blown"
	st.pontoon_ready = true
	st.ferry_crossings = {"allied|map:demo": 2, "german|map:demo": 1}
	st.bridge_queue = ["B22.34"]
	var view: Dictionary = s.view_for("a")
	var work: Dictionary = view.get("work", {})
	check("视图包含爆桥状态", str((work.get("bridges", []) as Array)[bidx].get("status", "")) \
		if bidx >= 0 else "", "blown")
	check("视图包含浮桥就位", bool(work.get("pontoonReady", false)), true)
	check("视图包含渡口已用次数", work.get("ferryCrossings", {}), {"allied|map:demo": 2, "german|map:demo": 1})
	check("视图包含桥决策队列", (work.get("bridgeQueue", []) as Array).has("B22.34"), true)
	var client = _client("5.7", 6403)
	Mirror.apply(client, view)
	check("客机镜像爆桥", str(client.bridges[bidx].get("status", "")) if bidx >= 0 else "", "blown")
	check("客机镜像 B22.34 不再是全格桥", client.is_full_hex_bridge("B22.34"), false)
	check("客机镜像浮桥就位", client.pontoon_ready, true)
	check("客机镜像渡口次数", client.ferry_crossings, {"allied|map:demo": 2, "german|map:demo": 1})
	check("客机镜像桥决策队列", client.bridge_queue.has("B22.34"), true)
	check("客机可读到浮桥岸格边", str(client.edge_kind("B.22.34", "B.21.34")).length() > 0, true)