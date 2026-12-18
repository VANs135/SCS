extends SceneTree

## INS 3.2：盟军必须先到桥端触发爆桥判定，不能在判定前一步跨过 Prepared 桥。
## 5.12 的 Son 桥（E55.25）是普通格边桥，桥跨 E_Top.55.24 <-> E_Top.54.24。
## 旧实现先让单位过河、再弹爆桥窗，德军一炸就出现「已过河但断补」；
## 现在桥跨在 Prepared 面时对盟军关闭，判定成 hold 后才放行。

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, " got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _clear_units(s) -> void:
	for uid in s.unit_state:
		s.unit_state[uid]["hex"] = ""


func _first_unit(s, side: String) -> String:
	for uid in s.unit_state:
		if s.is_alive(uid) and s.unit_side(uid) == side:
			return str(uid)
	return ""


func _reset_move(s, uid: String, hx: String) -> void:
	s.unit_state[uid]["hex"] = hx
	s.unit_state[uid]["moved"] = false
	s.unit_state[uid]["mp_spent"] = 0.0
	s.invalidate_zoc()
	if s.get("_supply_cache") is Dictionary:
		(s.get("_supply_cache") as Dictionary).clear()


func _bridge(s, id: String) -> Dictionary:
	for b in s.bridges:
		if str(b.get("id", "")) == id:
			return b
	return {}


func _run() -> void:
	var s := GameState.new()
	check("5.12 loads", s.load_work("it-never-snows", "5.12"), true)
	_clear_units(s)
	# 5.12 的盟军都在 pendingSetup 里，测试直接借一个算子定义落位。
	s.phase = GameState.Phase.MOVEMENT
	s.active_side = "allied"
	s.begin_phase()
	var ally := "INS-0359"
	check("an Allied definition exists", s.unit_defs.has(ally), true)
	s.unit_state[ally] = {"hex": "E_Top.55.24", "controller": "allied",
		"moved": false, "mp_spent": 0.0}

	var son := _bridge(s, "E55.25")
	check("Son bridge is present", son.is_empty(), false)
	check("Son starts Prepared", str(son.get("status", "")), "prepared")

	check("an Allied unit exists", ally != "", true)
	if ally == "":
		print("XXX-PREPARED-CROSS FAILS=", fails)
		quit(1)
		return

	# 1) Prepared：盟军不能从南岸一步跨到北岸，且应弹出爆桥判定。
	_reset_move(s, ally, "E_Top.55.24")
	check("Allied cannot cross a Prepared span",
		s.move_unit(ally, "E_Top.54.24"), false)
	var pending: Dictionary = s.bridge_pending()
	check("crossing queues the Son demolition decision",
		str(pending.get("name", "")), "Son")
	check("the unit stays on the south bank",
		str(s.unit_state[ally].get("hex", "")), "E_Top.55.24")

	# 2) 德军不爆破：桥标记移除，盟军可以过，过桥后 XXX 补给接通。
	var r: Dictionary = s.resolve_bridge_decision("E55.25", false)
	check("hold resolves", bool(r.get("ok", false)), true)
	check("held bridge is no longer Prepared",
		str((_bridge(s, "E55.25") as Dictionary).get("status", "")), "gone")
	_reset_move(s, ally, "E_Top.55.24")
	check("Allied crosses after hold",
		s.move_unit(ally, "E_Top.54.24"), true)
	check("XXX supply reaches the east bank after hold",
		s.profile._xxx_trace_to(s, "E_Top.56.27"), true)

	# 3) 德军可以照常走自己的 Prepared 桥，不受 3.2 限制。
	var german := "INS-0069"
	check("a mobile German unit exists",
		s.unit_defs.has(german) and s.effective_ma(german) > 0.0, true)
	if german != "":
		var s2 := GameState.new()
		s2.load_work("it-never-snows", "5.12")
		_clear_units(s2)
		s2.phase = GameState.Phase.MOVEMENT
		s2.active_side = "german"
		s2.begin_phase()
		s2.unit_state[german] = {"hex": "E_Top.55.24", "controller": "german",
			"moved": false, "mp_spent": 0.0}
		check("German may cross its own Prepared span",
			s2.move_unit(german, "E_Top.54.24"), true)

	print("XXX-PREPARED-CROSS FAILS=", fails)
	quit(1 if fails > 0 else 0)
