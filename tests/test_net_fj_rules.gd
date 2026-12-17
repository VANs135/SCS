extends SceneTree

## FJ 联机全规则回归（裁判会话层）：
##  - PRE_BARRAGE 的空中弹幕：行动方规划、对方以 air_choice 答 AA；
##  - AIR_DROP 的 5.3 体育场/村庄特殊伞降、水上飞机；
##  - 5.2 条件空运在满足机场控制后由裁判账本解锁并经 air_plan 接受；
##  - FJ 专规动作（guard/gold/reorganize/truckIn/placeStanding/removeStanding/evacuate）
##    与 2.9 运河架桥走裁判命令，且视图镜像能还原账本与算子状态。

const SessionScript = preload("res://scripts/net/match_session.gd")
const StoreScript = preload("res://scripts/net/match_store.gd")
const Proto = preload("res://scripts/net/protocol.gd")
const Caps = preload("res://scripts/net/net_caps.gd")
const Mirror = preload("res://scripts/net/view_mirror.gd")
const NetAirdrop = preload("res://scripts/net/airdrop_net.gd")

const WORK := "fallschirmjaeger"

var pass_n := 0
var fail_n := 0
var seq_id := 0


func _init() -> void:
	call_deferred("_run")


func check(label: String, got, want) -> void:
	if got == want:
		pass_n += 1
		print("PASS  ", label)
	else:
		fail_n += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _new_session(scen: String, seed_v := 5301, guest = null) -> Object:
	seq_id += 1
	var mid := "m_fj_rules_%s_%d_%d_%d" % [scen, seed_v, seq_id, Time.get_ticks_usec()]
	var store = StoreScript.new()
	store.setup("user://net_fj_rules_test", mid)
	var g := GameState.new()
	g.load_work(WORK, scen, seed_v)
	var s = SessionScript.new()
	var guests = guest if guest != null else {"a": "axis", "b": "allied"}
	var r: Dictionary = s.setup_new(g, guests, store, WORK, scen)
	check("开盘快照写入 " + mid, bool(r.get("ok", false)), true)
	return s


func _seat(s, side: String) -> String:
	return str(s.side_seat(side))


func _cmd(s, seat: String, kind: String, payload: Dictionary) -> Dictionary:
	var r: Dictionary = s.submit(Proto.make_command(seat, Proto.new_command_id(), s.seq, kind, payload))
	if not bool(r.get("ok", false)):
		var msg: Dictionary = r.get("message", {}) if r.get("message", {}) is Dictionary else {}
		print("  [cmd ", kind, " rejected] ", r.get("code", ""), " ", msg.get("detail", ""))
	return r


func _drive_to(s, want_phase: int, max_steps := 30) -> bool:
	var steps := 0
	while int(s.state.phase) != want_phase and steps < max_steps:
		steps += 1
		if not s.decision.is_empty():
			return false
		var side := str(s.state.active_side)
		var r: Dictionary = _cmd(s, _seat(s, side), "end_phase", {})
		if not bool(r.get("ok", false)):
			print("  drive fail: ", r.get("detail", r.get("error", "")))
			return false
	return int(s.state.phase) == want_phase


func _isolate(s) -> void:
	s.state.unit_state.clear()
	s.state.control.clear()
	s.state.vp_ledger["pow"] = {}
	s.state.vp_ledger["truckLoads"] = {}
	s.state.vp_ledger["truckStart"] = {}
	s.state.vp_ledger["goldCarrier"] = ""
	s.state.vp_ledger.erase("goldCarrier")
	s.state.vp_ledger["reorganized"] = {}
	s.state.engineer_works.clear()
	s.state.vp_ledger["fjFire"] = {"standing": {}, "aa": {}}
	s.state.vp_ledger["fjEngineer"] = {"used": 0, "pending": {}}
	s.state.invalidate_zoc()


func _phase(s, phase: int, side: String, turn: int) -> void:
	s.state.active_side = side
	s.state.phase = phase as GameState.Phase
	s.state.turn = turn
	s.state.begin_phase()
	# 合成局面不走完整增援流程，清掉阶段开始附带的待选，避免挡住后续专规动作。
	s.state.reinforcement_choices.clear()
	s.state.reinforcement_hold_pending = false
	s.state.overstack_pending.clear()
	s.decision = {}
	s.step_pending = {}


func _client_for(scen: String, seed_v: int) -> GameState:
	var g := GameState.new()
	g.load_work(WORK, scen, seed_v)
	return g


func _run() -> void:
	_test_air_support()
	_test_special_paradrop_and_seaplane()
	_test_conditional_airlift()
	_test_rule_actions()
	_test_canal_engineer()
	print("FJ NET RULES  ", "PASS" if fail_n == 0 else "FAIL", "  passed=", pass_n, " failed=", fail_n)
	quit(0 if fail_n == 0 else 1)


# ---------------------------------------------------------------- 空中弹幕（PRE_BARRAGE）
func _test_air_support() -> void:
	print("-- 空中弹幕")
	var s = _new_session("5.3", 5302)
	check("推进到炮击前阶段", _drive_to(s, GameState.Phase.PRE_BARRAGE), true)
	var st = s.state
	check("行动方进入空中弹幕规划", int(st.phase), GameState.Phase.PRE_BARRAGE)
	var air = st.profile.air_support
	var l: Dictionary = air._ledger()
	var side := str(st.active_side)
	var seat := _seat(s, side)
	var enemy := str(st.other_side(side))
	var enemy_seat := _seat(s, enemy)
	var plane := ""
	for raw in l.get("reserve", {}).keys():
		plane = str(raw)
		break
	check("随机抽到空中支援机群", plane != "", true)
	check("飞机编号带空格可通过协议", bool(Proto.validate_payload("air_plan",
		{"uid": plane, "hex": "46.18", "choice": "barrage"}).get("ok", false)), true)
	# 选一个能被敌方高射炮够到的目标，逼出 air_choice 的防空待选。
	var target := ""
	var guns: Array = st.profile.fire_support.aa_units(enemy)
	if not guns.is_empty():
		target = str(st.unit_state[guns[0]]["hex"])
	else:
		for hx in st.hexes:
			if not st.enemy_units_at(str(hx), side).is_empty():
				target = str(hx)
				break
	check("找到空中弹幕目标格", target != "", true)
	# 记录裁判侧与各席视角
	var r: Dictionary = _cmd(s, seat, "air_plan", {"uid": plane, "hex": target, "choice": "barrage"})
	check("行动方提交空中弹幕被接受", bool(r.get("ok", false)), true)
	if not bool(r.get("ok", false)):
		print("  detail=", r.get("detail", ""))
	check("裁判账本记下空中弹幕订单", air._ledger().get("orders", {}).has(plane), true)
	var va: Dictionary = s.view_for(seat)
	var vd: Dictionary = s.view_for(enemy_seat)
	check("规划方视角标明空中弹幕", str(va.get("air", {}).get("planner", "")), "airSupport")
	check("规划方看到自己的订单", va.get("air", {}).get("ledger", {}).get("orders", {}).has(plane), true)
	check("对手看不到规划订单", (vd.get("air", {}).get("ledger", {}).get("orders", {}) as Dictionary).is_empty(), true)
	check("对手也标明空中弹幕", str(vd.get("air", {}).get("planner", "")), "airSupport")
	# 镜像到规划方客机
	var plan_client = _client_for("5.3", 5302)
	check("镜像空中弹幕账本", Mirror.apply(plan_client, va), true)
	check("客机规划器能看到订单", plan_client.vp_ledger["fjAirSupport"]["orders"].has(plane), true)
	var def_client = _client_for("5.3", 5302)
	Mirror.apply(def_client, vd)
	check("对手客机不泄露订单", (def_client.vp_ledger["fjAirSupport"]["orders"] as Dictionary).is_empty(), true)
	var rr: Dictionary = _cmd(s, seat, "air_plan_resolve", {})
	check("行动方结算空中弹幕被接受", bool(rr.get("ok", false)), true)
	var answered := 0
	var wrong_seat_rejected := false
	var pending_shown := false
	var guard := 0
	while guard < 30:
		guard += 1
		var pending: Dictionary = air.controls().get("pending", {})
		if pending.is_empty():
			break
		check("待选是防空且归防守方", [str(pending.get("type", "")), str(pending.get("side", ""))],
			["aa", enemy])
		var v_att: Dictionary = s.view_for(seat)
		var v_def: Dictionary = s.view_for(enemy_seat)
		check("进攻方视角不显示对方防空待选",
			(v_att.get("air", {}).get("ledger", {}).get("pending", {}) as Dictionary).is_empty(), true)
		var def_pending: Dictionary = v_def.get("air", {}).get("ledger", {}).get("pending", {})
		if not def_pending.is_empty():
			pending_shown = true
			check("防空待选带高亮选项", (def_pending.get("options", []) as Array).is_empty(), false)
		if not wrong_seat_rejected:
			var bad: Dictionary = _cmd(s, seat, "air_choice", {"choice": ""})
			check("进攻方不能代答防空", bool(bad.get("ok", false)), false)
			wrong_seat_rejected = true
		var pk: Dictionary = _cmd(s, enemy_seat, "air_choice", {"choice": ""})
		check("防守方放弃防空被接受", bool(pk.get("ok", false)), true)
		answered += 1
	check("防空待选轮到并交给防守方", answered > 0 and pending_shown, true)
	check("进攻方代答被拒绝", wrong_seat_rejected, true)
	check("空中弹幕结算关闭", str(air._ledger().get("stage", "")), "closed")
	check("结算后订单清空", (air._ledger().get("orders", {}) as Dictionary).is_empty(), true)
	var v_after: Dictionary = s.view_for(enemy_seat)
	check("结算后客机账本关闭", str(v_after.get("air", {}).get("ledger", {}).get("stage", "")), "closed")
	var end_r: Dictionary = _cmd(s, _seat(s, str(st.active_side)), "end_phase", {})
	check("空中弹幕结束后可正常结束阶段", bool(end_r.get("ok", false)), true)


# ---------------------------------------------------------------- 5.3 特殊伞降/水上飞机
func _test_special_paradrop_and_seaplane() -> void:
	print("-- 特殊伞降与水上飞机")
	var s = _new_session("5.3", 5303)
	check("推进到空降阶段", _drive_to(s, GameState.Phase.AIR_DROP), true)
	var st = s.state
	var c = st.airdrop_mod
	var axis_seat := _seat(s, "axis")
	var allied_seat := _seat(s, "allied")
	var scenario: Dictionary = c.scenario
	var stadium_hx := str(scenario.get("stadium", ""))
	# 找一个可落体育场的伞降排
	var stadium_uid := ""
	if stadium_hx != "":
		for raw in c.reserve:
			var p: Dictionary = c.placement(str(raw), stadium_hx, "paradrop")
			if bool(p.get("ok", false)) and str(p.get("special", "")) == "stadium":
				stadium_uid = str(raw)
				break
	check("找到体育场特殊伞降排", stadium_uid != "", true)
	var village_uid := ""
	var village_hx := ""
	for raw in c.reserve:
		var uid := str(raw)
		if uid == stadium_uid:
			continue
		for raw_hx in st.hexes:
			var hx := str(raw_hx)
			var names: Array = st.terrain_names(hx)
			if not ("Village" in names) or "Woods" in names:
				continue
			var p2: Dictionary = c.placement(uid, hx, "paradrop")
			if bool(p2.get("ok", false)) and str(p2.get("special", "")) == "village":
				village_uid = uid
				village_hx = hx
				break
		if village_uid != "":
			break
	check("找到村庄特殊伞降排", village_uid != "" and village_hx != "", true)
	var sea_uid := ""
	for raw in c.reserve:
		if str(c.reserve[raw].get("mode", "")) == "seaplane":
			sea_uid = str(raw)
			break
	var sea_hx := "31.19"
	check("找到水上飞机", sea_uid != "", true)
	# 队列：三类特殊入场一次交裁判
	if stadium_uid != "":
		var r1: Dictionary = _cmd(s, axis_seat, "air_plan",
			{"uid": stadium_uid, "hex": stadium_hx, "choice": "paradrop"})
		check("体育场伞降安排被接受", bool(r1.get("ok", false)), true)
	if village_uid != "":
		var r2: Dictionary = _cmd(s, axis_seat, "air_plan",
			{"uid": village_uid, "hex": village_hx, "choice": "paradrop"})
		check("村庄伞降安排被接受", bool(r2.get("ok", false)), true)
	if sea_uid != "":
		var r3: Dictionary = _cmd(s, axis_seat, "air_plan",
			{"uid": sea_uid, "hex": sea_hx, "choice": "seaplane"})
		check("水上飞机安排被接受", bool(r3.get("ok", false)), true)
	var orders: Dictionary = c._ledger().get("orders", {})
	check("裁判订单记下体育场特殊标记",
		str(orders.get(stadium_uid, {}).get("special", "")), "stadium")
	check("裁判订单记下村庄特殊标记",
		str(orders.get(village_uid, {}).get("special", "")), "village")
	var va: Dictionary = s.view_for(axis_seat)
	var vd: Dictionary = s.view_for(allied_seat)
	check("轴心视角有完整订单", va.get("air", {}).get("ledger", {}).get("orders", {}).has(stadium_uid), true)
	var vd_orders: Dictionary = vd.get("air", {}).get("ledger", {}).get("orders", {})
	check("盟军视角拿到公开占位订单", vd_orders.has(stadium_uid), true)
	check("公开占位订单不带特殊细节", str(vd_orders.get(stadium_uid, {}).get("special", "")), "")
	# 结算：只有伞降排需要点飘散/地形损失；特殊与水面机跳过 AA
	var res: Dictionary = _cmd(s, axis_seat, "air_plan_resolve", {})
	check("空降结算被接受", bool(res.get("ok", false)), true)
	var seen_aa := false
	var seen_special_choice := false
	var guard := 0
	while guard < 80:
		guard += 1
		var pending: Dictionary = c.controls().get("pending", {})
		if pending.is_empty():
			break
		var ptype := str(pending.get("type", ""))
		if ptype == "aa":
			seen_aa = true
		if ptype == "scatter" and str(pending.get("uid", "")) in [stadium_uid, village_uid]:
			seen_special_choice = true
		var owner := NetAirdrop._fj_pending_owner(pending)
		var choice := ""
		if ptype == "scatter":
			for raw_hx in pending.get("options", []):
				if st.enemy_units_at(str(raw_hx), "axis").is_empty() \
						and st.profile.in_play_area(str(raw_hx)):
					choice = str(raw_hx)
					break
		elif ptype == "terrainLoss":
			choice = str((pending.get("units", []) as Array)[0])
		var pr: Dictionary = _cmd(s, _seat(s, owner), "air_choice", {"choice": choice})
		check("空降待选作答被接受", bool(pr.get("ok", false)), true)
	check("特殊伞降不与水上飞机不触发防空待选", seen_aa, false)
	check("特殊伞降不进入飘散待选", seen_special_choice, false)
	check("空降流程关闭", str(c._ledger().get("stage", "")), "closed")
	if stadium_uid != "":
		check("体育场排落在体育场格", str(st.unit_state.get(stadium_uid, {}).get("hex", "")), stadium_hx)
		check("体育场排带特殊标记", bool(st.unit_state.get(stadium_uid, {}).get("stadium_jumper", false)), true)
	if village_uid != "":
		check("村庄排落在村庄格", str(st.unit_state.get(village_uid, {}).get("hex", "")), village_hx)
	if sea_uid != "":
		check("水上飞机落到部分海格", str(st.unit_state.get(sea_uid, {}).get("hex", "")), sea_hx)
	# 客机镜像能看到落盘结果
	var client_b = _client_for("5.3", 5303)
	Mirror.apply(client_b, s.view_for(allied_seat))
	if sea_uid != "":
		check("盟军客机看到水上飞机落点", str(client_b.unit_state.get(sea_uid, {}).get("hex", "")), sea_hx)
	# 轴心继续下一阶段
	var end_r: Dictionary = _cmd(s, axis_seat, "end_phase", {})
	check("特殊空降后可结束阶段", bool(end_r.get("ok", false)), true)


# ---------------------------------------------------------------- 5.2 条件空运
func _test_conditional_airlift() -> void:
	print("-- 条件空运")
	var s = _new_session("5.2", 5304)
	check("推进到空降阶段", _drive_to(s, GameState.Phase.AIR_DROP), true)
	var st = s.state
	var c = st.airdrop_mod
	var axis_seat := _seat(s, "axis")
	var cfg: Dictionary = c.scenario.get("conditionalAirLanding", {})
	var cond_uid := ""
	var units: Array = cfg.get("units", [])
	if not units.is_empty():
		cond_uid = str(units[0].get("unitId", ""))
	var airfield := str(cfg.get("airfield", ""))
	check("读到条件空运配置", cond_uid != "" and airfield != "", true)
	check("未满足条件前条件空运名册不含该单位", c.airdrop_roster().has(cond_uid), false)
	var fallback_hx := airfield
	for raw in c.fields.keys():
		if st.enemy_units_at(str(raw), "axis").is_empty():
			fallback_hx = str(raw)
			break
	var locked: Dictionary = _cmd(s, axis_seat, "air_plan",
		{"uid": cond_uid, "hex": fallback_hx, "choice": "air_landing"})
	check("未解锁时裁判拒绝条件空运", bool(locked.get("ok", false)), false)
	# 按规则：机场德控、无敌防空射程覆盖，且原有空降部队全部到位后才释放第 72 师
	st.control[airfield] = "axis"
	for raw in st.unit_state.keys():
		var uid := str(raw)
		var d: Dictionary = st.unit_def(uid)
		if str(d.get("side", "")) == "allied" and d.get("aa") is Dictionary:
			st.unit_state[uid]["hex"] = ""
	var reserve_placed := 0
	for raw in c.reserve.keys():
		var uid := str(raw)
		if not st.is_alive(uid):
			s.state._place_unit(uid, airfield, false)
		if st.is_alive(uid) and str(st.unit_state[uid].get("hex", "")) != "":
			reserve_placed += 1
	st.invalidate_zoc()
	check("原有空降部队全部到位", reserve_placed, c.reserve.size())
	check("机场满足控制条件", c.field_controlled(airfield), true)
	c._unlock_conditional()
	check("条件空运账本标记解锁", bool(c._ledger().get("conditionalUnlocked", false)), true)
	# 找一块没有盟军的机场做空运落点
	var land_hx := ""
	for raw in c.fields.keys():
		var hx := str(raw)
		if st.enemy_units_at(hx, "axis").is_empty():
			var p2: Dictionary = c.placement(cond_uid, hx, "air_landing")
			if bool(p2.get("ok", false)):
				land_hx = hx
				break
	check("解锁后可安排条件空运", land_hx != "", true)
	# 先镜像给轴心客机，确认解锁与名册同步
	var va: Dictionary = s.view_for(axis_seat)
	var client_a = _client_for("5.2", 5304)
	Mirror.apply(client_a, va)
	check("客机账本同步条件解锁", bool(client_a.vp_ledger["airlift"].get("conditionalUnlocked", false)), true)
	check("客机名册出现条件单位", client_a.airdrop_mod.airdrop_roster().has(cond_uid), true)
	check("客机可选择条件空运方式", client_a.airdrop_mod.airdrop_choices(cond_uid).has("air_landing"), true)
	var ok_r: Dictionary = _cmd(s, axis_seat, "air_plan",
		{"uid": cond_uid, "hex": land_hx, "choice": "air_landing"})
	check("解锁后裁判接受条件空运", bool(ok_r.get("ok", false)), true)
	check("裁判账本记下条件空运订单", c._ledger().get("orders", {}).has(cond_uid), true)
	var vb: Dictionary = s.view_for(_seat(s, "allied"))
	var client_b = _client_for("5.2", 5304)
	Mirror.apply(client_b, vb)
	check("盟军客机拿到轴心条件空运的公开占位订单",
		(client_b.vp_ledger["airlift"].get("orders", {}) as Dictionary).has(cond_uid), true)
	check("公开占位订单不含空运解锁/预算细节",
		str(client_b.vp_ledger["airlift"].get("orders", {}).get(cond_uid, {}).get("choice", "")), "")


# ---------------------------------------------------------------- 专规动作
func _test_rule_actions() -> void:
	print("-- 专规动作")
	# 黄金
	var s = _new_session("5.3", 5310)
	_isolate(s)
	s.state._place_unit("C106", "32.18", false)
	s.state._place_unit("fj-gold", "32.18", false)
	_phase(s, GameState.Phase.MOVEMENT, "allied", 3)
	var b_seat := _seat(s, "allied")
	var r_gold: Dictionary = _cmd(s, b_seat, "rule_action", {"uid": "C106", "op": "gold"})
	check("联机装载黄金被裁判接受", bool(r_gold.get("ok", false)), true)
	check("裁判账本记下黄金承运人", str(s.state.vp_ledger.get("goldCarrier", "")), "C106")
	var client = _client_for("5.3", 5310)
	Mirror.apply(client, s.view_for(b_seat))
	check("客机镜像黄金承运人", str(client.vp_ledger.get("goldCarrier", "")), "C106")
	check("客机专规可判断黄金随行", client.profile.special_units.moves_gold("C106"), true)
	var r_gold_axis: Dictionary = _cmd(s, _seat(s, "axis"), "rule_action", {"uid": "C106", "op": "gold"})
	check("对手不能代发专规动作", bool(r_gold_axis.get("ok", false)), false)

	# 战俘护卫：同格另一支守备部队接管战俘
	s = _new_session("5.3", 5311)
	_isolate(s)
	s.state._place_unit("C290", "9.21", false)
	s.state._place_unit("C291", "9.21", false)
	s.state._place_unit("C029", "9.21", false)
	_phase(s, GameState.Phase.MOVEMENT, "axis", 4)
	s.state.profile.special_units.capture_in_advance("C290", "9.21")
	check("裁判状态里领袖已被俘", s.state.profile.special_units.is_pow("C029"), true)
	var a_seat := _seat(s, "axis")
	var r_guard: Dictionary = _cmd(s, a_seat, "rule_action",
		{"uid": "C291", "op": "guard", "item": "C029"})
	check("联机指派战俘护卫被接受", bool(r_guard.get("ok", false)), true)
	check("裁判战俘账本记下护卫",
		str(s.state.vp_ledger["pow"].get("C029", {}).get("guard", "")), "C291")
	client = _client_for("5.3", 5311)
	Mirror.apply(client, s.view_for(a_seat))
	check("客机镜像战俘账本", client.profile.special_units.is_pow("C029"), true)
	check("客机镜像俘虏算子翻面", bool(client.unit_state.get("C029", {}).get("face_back", false)), true)
	check("客机镜像控制方", str(client.unit_side("C029")), "axis")

	# 重组
	s = _new_session("5.3", 5312)
	_isolate(s)
	s.state._place_unit("C024", "49.16", false)
	s.state._place_unit("C106", "49.16", true)
	_phase(s, GameState.Phase.REORGANIZATION, "allied", 3)
	b_seat = _seat(s, "allied")
	var reorg_actions: Array = s.state.profile.special_units.reorganization_actions("C024")
	check("裁判状态里可重组", not reorg_actions.is_empty(), true)
	var r_reorg: Dictionary = _cmd(s, b_seat, "rule_action",
		{"uid": "C024", "op": "reorganize", "item": "C106"})
	check("联机重组被裁判接受", bool(r_reorg.get("ok", false)), true)
	check("裁判状态里部队恢复满步", s.state.is_step_lost("C106"), false)

	# 卡车上车
	s = _new_session("5.3", 5313)
	_isolate(s)
	s.state._place_unit("C220", "32.18", false)
	s.state._place_unit("C106", "32.18", false)
	_phase(s, GameState.Phase.MOVEMENT, "allied", 4)
	b_seat = _seat(s, "allied")
	var truck_acts: Array = s.state.profile.special_units.truck_actions("C220")
	check("裁判状态里可上车", not truck_acts.is_empty(), true)
	var r_truck: Dictionary = _cmd(s, b_seat, "rule_action",
		{"uid": "C220", "op": "truckIn", "item": "C106"})
	check("联机卡车上车被裁判接受", bool(r_truck.get("ok", false)), true)
	client = _client_for("5.3", 5313)
	Mirror.apply(client, s.view_for(b_seat))
	check("客机镜像卡车载员", client.profile.special_units.truck_load("C220"), ["C106"])
	var r_unload: Dictionary = _cmd(s, b_seat, "rule_action",
		{"uid": "C220", "op": "truckOut", "item": "C106"})
	check("联机卡车下车被裁判接受", bool(r_unload.get("ok", false)), true)
	check("裁判账本卸下乘员", s.state.profile.special_units.truck_load("C220"), [])

	# 持续炮击：布设（BARRAGE，盟军）与撤掉（MOVEMENT，盟军）
	s = _new_session("5.3", 5314)
	_isolate(s)
	s.state._place_unit("C044", "10.18", false)
	s.state._place_unit("C272", "10.21", false)
	s.state._place_unit("C274", "10.21", false)
	_phase(s, GameState.Phase.BARRAGE, "allied", 3)
	b_seat = _seat(s, "allied")
	var r_stand: Dictionary = _cmd(s, b_seat, "rule_action",
		{"uid": "C044", "op": "placeStanding", "item": "10.21"})
	check("联机布设持续炮击被裁判接受", bool(r_stand.get("ok", false)), true)
	check("裁判状态记下持续炮击", s.state.profile.fire_support.has_standing("10.21"), true)
	client = _client_for("5.3", 5314)
	Mirror.apply(client, s.view_for(b_seat))
	check("客机镜像持续炮击账本", client.profile.fire_support.has_standing("10.21"), true)
	_phase(s, GameState.Phase.MOVEMENT, "allied", 4)
	var r_lift: Dictionary = _cmd(s, b_seat, "rule_action", {"uid": "C044", "op": "removeStanding"})
	check("联机撤掉持续炮击被裁判接受", bool(r_lift.get("ok", false)), true)
	check("裁判状态已撤掉持续炮击", s.state.profile.fire_support.has_standing("10.21"), false)

	# 撤离
	s = _new_session("5.2", 5315)
	_isolate(s)
	s.state._place_unit("C029", "59.17", false)
	_phase(s, GameState.Phase.MOVEMENT, "allied", 3)
	b_seat = _seat(s, "allied")
	check("裁判状态满足撤离条件", s.state.profile.can_evacuate(s.state, "C029"), true)
	var r_evac: Dictionary = _cmd(s, b_seat, "rule_action", {"uid": "C029", "op": "evacuate"})
	check("联机撤离被裁判接受", bool(r_evac.get("ok", false)), true)
	check("裁判状态领袖已撤离", [str(s.state.unit_state["C029"].get("hex", "")),
		bool(s.state.unit_state["C029"].get("exited", false))], ["", true])
	client = _client_for("5.2", 5315)
	Mirror.apply(client, s.view_for(b_seat))
	check("客机镜像已撤离标记", [str(client.unit_state["C029"].get("hex", "")),
		bool(client.unit_state["C029"].get("exited", false))], ["", true])


# ---------------------------------------------------------------- 运河架桥
func _test_canal_engineer() -> void:
	print("-- 运河架桥")
	var s = _new_session("5.3", 5320)
	_isolate(s)
	s.state._place_unit("C261", "2.31", false)
	_phase(s, GameState.Phase.MOVEMENT, "axis", 10)
	check("第 10 回合有运河架桥队", s.state.profile.engineers.available() >= 1, true)
	var a_seat := _seat(s, "axis")
	var cands: Array = s.state.profile.engineer_candidates(s.state, "C261", "canal_bridge")
	check("裁判有运河作业候选", cands.is_empty(), false)
	var hx := str((cands[0] if not cands.is_empty() else {}).get("hex", ""))
	var r: Dictionary = _cmd(s, a_seat, "engineer",
		{"uid": "C261", "kind": "canal_bridge", "hex": hx})
	check("联机运河架桥被裁判接受", bool(r.get("ok", false)), true)
	if not bool(r.get("ok", false)):
		print("  detail=", r.get("detail", ""))
	var pending_work: Dictionary = s.state.vp_ledger["fjEngineer"].get("pending", {})
	check("裁判状态记下架桥作业", pending_work.has("C261"), true)
	if pending_work.has("C261"):
		check("架桥作业是 2.9 运河桥", [str(pending_work["C261"].get("hex", "")),
			str(pending_work["C261"].get("to", ""))], ["2.31", hx])
	check("未完工前不写完工桥列表", s.state.engineer_works.is_empty(), true)
	var client = _client_for("5.3", 5320)
	Mirror.apply(client, s.view_for(a_seat))
	check("客机镜像工兵账本", client.vp_ledger["fjEngineer"].get("pending", {}).has("C261"), true)
	check("客机同步工兵作业账本", client.engineer_works.size(), s.state.engineer_works.size())
	# 下一回合移动阶段开工完成，客机镜像能看到完工桥
	_phase(s, GameState.Phase.MOVEMENT, "axis", 11)
	check("次回合移动阶段架桥完工", s.state.engineer_works.size(), 1)
	if not s.state.engineer_works.is_empty():
		check("完工桥类型与工兵", [str(s.state.engineer_works[0].get("kind", "")),
			str(s.state.engineer_works[0].get("uid", ""))], ["bridge", "C261"])
	client = _client_for("5.3", 5320)
	Mirror.apply(client, s.view_for(a_seat))
	check("客机镜像完工桥", client.engineer_works.size(), 1)
	if not client.engineer_works.is_empty():
		check("客机完工桥可被盘面查询", str(client.engineer_work_for("2.31", hx).get("kind", "")), "bridge")
	# 对手不能操作；非法格边被拒
	var bad_seat: Dictionary = _cmd(s, _seat(s, "allied"), "engineer",
		{"uid": "C261", "kind": "canal_bridge", "hex": hx})
	check("对手不能代发工兵命令", bool(bad_seat.get("ok", false)), false)
	s = _new_session("5.3", 5321)
	_isolate(s)
	s.state._place_unit("C261", "2.31", false)
	_phase(s, GameState.Phase.MOVEMENT, "axis", 10)
	var bad_hex: Dictionary = _cmd(s, _seat(s, "axis"), "engineer",
		{"uid": "C261", "kind": "canal_bridge", "hex": "49.16"})
	check("非候选格边被裁判拒绝", bool(bad_hex.get("ok", false)), false)
	check("非法格边不写作业", s.state.engineer_works.is_empty(), true)