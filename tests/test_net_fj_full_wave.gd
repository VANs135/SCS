extends SceneTree

const SessionScript = preload("res://scripts/net/match_session.gd")
const Proto = preload("res://scripts/net/protocol.gd")
const WORK := "fallschirmjaeger"

var passes := 0
var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		passes += 1
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _find_order(st) -> Dictionary:
	var c = st.airdrop_mod
	var planned: Dictionary = c.controls().get("planned", {})
	for raw in c.airdrop_roster():
		var uid := str(raw)
		if planned.has(uid):
			continue
		var choices: Dictionary = c.airdrop_choices(uid)
		for mode in choices:
			for raw_hex in st.hexes:
				var hx := str(raw_hex)
				var placed: Dictionary = c.placement(uid, hx,
					str(mode).trim_suffix("_reduced"), str(mode).ends_with("_reduced"))
				if bool(placed.get("ok", false)):
					return {"uid": uid, "hex": hx, "choice": str(mode)}
	return {}


func _pick(pending: Dictionary) -> String:
	if str(pending.get("type", "")) == "terrainLoss":
		var units: Array = pending.get("units", [])
		return str(units[0]) if not units.is_empty() else ""
	var options: Array = pending.get("options", [])
	return str(options[0]) if not options.is_empty() else ""


func _submit(s, side: String, kind: String, payload: Dictionary) -> Dictionary:
	return s.submit(Proto.make_command(side, Proto.new_command_id(), s.seq, kind, payload))


func _run_scenario(scen: String) -> void:
	var st := GameState.new()
	check("%s 载入" % scen, st.load_work(WORK, scen,
		{"5.1": 5101, "5.2": 5201, "5.3": 5301}.get(scen, 0)), true)
	st.setup_active = false
	st.active_side = "axis"
	st.phase = GameState.Phase.AIR_DROP
	st.turn = 1
	st.begin_phase()
	var initial := int(st.airdrop_mod._ledger().get("remaining", 0))
	check("%s 初始 Ju-52 点数" % scen, initial > 0, true)

	var s = SessionScript.new()
	var started: Dictionary = s.setup_new(st, {"axis": "axis", "allied": "allied"},
		null, WORK, scen)
	check("%s 会话开局" % scen, bool(started.get("ok", false)), true)
	var c = s.state.airdrop_mod

	var hist := _submit(s, "axis", "air_plan_historical", {})
	check("%s 历史落点排单" % scen, bool(hist.get("ok", false)), true)
	var historical_count: int = (c.controls().get("planned", {}) as Dictionary).size()
	check("%s 历史落点预排" % scen, historical_count > 0, true)
	var extra := 0
	while int(c.airdrop_available_points("airDrop")) > 0:
		var order := _find_order(s.state)
		if order.is_empty():
			break
		var planned := _submit(s, "axis", "air_plan", order)
		if not bool(planned.get("ok", false)):
			check("%s 补排空运" % scen, false, true)
			return
		extra += 1
	check("%s 点数排空" % scen, int(c.airdrop_available_points("airDrop")), 0)
	var planned_count: int = (c.controls().get("planned", {}) as Dictionary).size()
	check("%s 波次有订单" % scen, planned_count > 0, true)

	var resolved := _submit(s, "axis", "air_plan_resolve", {})
	check("%s 整波结算" % scen, bool(resolved.get("ok", false)), true)

	var choices := 0
	var by_type := {}
	for _i in range(500):
		var pending: Dictionary = c.controls().get("pending", {})
		if pending.is_empty():
			break
		var owner := str(pending.get("side", ""))
		if owner == "":
			owner = "axis"
		var payload := {"choice": _pick(pending)}
		# 防空与本地一致：先点格选格，再在炮卡窗里整批开火。
		if str(pending.get("type", "")) == "aaGuns":
			payload = {"choice": "", "choices": pending.get("options", [])}
		var chosen := _submit(s, owner, "air_choice", payload)
		if not bool(chosen.get("ok", false)):
			check("%s 待选作答" % scen, false, true)
			return
		var kind := str(pending.get("type", "unknown"))
		by_type[kind] = int(by_type.get(kind, 0)) + 1
		choices += 1
	print("  ", scen, " initial=", initial, " historical=", historical_count,
		" extra=", extra, " choices=", choices, " byType=", by_type)
	check("%s 波次关闭" % scen, str(c._ledger().get("stage", "")), "closed")
	check("%s 无残留待选" % scen, (c.controls().get("pending", {}) as Dictionary).is_empty(), true)
	check("%s 已飞点数等于初始" % scen, int(c._ledger().get("flown", 0)), initial)
	check("%s 至少一次待选" % scen, choices > 0, true)
	check("%s 波次含防空待选" % scen, int(by_type.get("aa", 0)) > 0, true)
	check("%s 波次含飘散待选" % scen, int(by_type.get("scatter", 0)) > 0, true)


func _run() -> void:
	for scen in ["5.1", "5.2", "5.3"]:
		_run_scenario(scen)
	print("\n%d passed, %d failed" % [passes, fails])
	quit(0 if fails == 0 else 1)


func _init() -> void:
	call_deferred("_run")