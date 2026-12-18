extends SceneTree

## INS 1.8a / SCS 12.1a：XXX Corps 补给线过桥口径
##  - 完好桥、友军占桥：可过；
##  - Prepared Bridge：不可过（即使桥在友军手里）；
##  - 敌军占桥：不可过；
##  - 控制标记本身不是补给阻断项，桥格 EZOC 才阻断。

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


func _refresh(s) -> void:
	s.invalidate_zoc()
	if s.get("_supply_cache") is Dictionary:
		(s.get("_supply_cache") as Dictionary).clear()


func _run() -> void:
	var s := GameState.new()
	check("5.7 loads", s.load_work("it-never-snows", "5.7"), true)
	_clear_units(s)
	_refresh(s)

	# 5.7 的 B.23.33 是完好的奈梅亨公路桥，B.23.34 是北岸。
	check("intact B23.33 edge is open to XXX",
		s.profile._xxx_supply_edge_blocked(s, "B.23.33", "B.23.34"), false)
	check("XXX reaches the north bank over the intact bridge",
		s.profile._xxx_trace_to(s, "B.23.34"), true)

	# 友军占桥：仍可过。5.7 的 B.23.33 没有桥标记记录，状态由地图决定。
	var ally := _first_unit(s, "allied")
	check("an Allied unit exists", ally != "", true)
	if ally != "":
		s.unit_state[ally]["hex"] = "B.23.33"
		_refresh(s)
		check("friendly-occupied intact bridge stays open",
			s.profile._xxx_trace_to(s, "B.23.34"), true)

	# 敌军占桥：断。
	if ally != "":
		s.unit_state[ally]["hex"] = ""
	var german := _first_unit(s, "german")
	check("a German unit exists", german != "", true)
	if german != "":
		s.unit_state[german]["hex"] = "B.23.33"
		_refresh(s)
		check("enemy-occupied bridge is closed",
			s.profile._xxx_trace_to(s, "B.23.34"), false)
		s.unit_state[german]["hex"] = ""

	# 5.7 的 B.22.34 是 Prepared 铁路桥；1.8a 对 XXX 军一律禁止。
	check("prepared B22.34 is closed to XXX",
		s.profile._xxx_supply_edge_blocked(s, "B.22.34", "B.23.35"), true)

	print("XXX-SUPPLY-BRIDGE FAILS=", fails)
	quit(1 if fails > 0 else 0)
