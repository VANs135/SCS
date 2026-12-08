extends SceneTree

## 通规条款登记表与覆盖编译的契约检查。
##
## 照 OCS v4.3 compiled_ruleset 的口径：登记 → 层序 → 前缀 → 可覆盖性 → 冻结。
## 这里只测编译器本身，不看任何作品文件。

const SeriesRulesScript = preload("res://scripts/core/series_rules.gd")

var fails := 0


func check(label: String, got, want) -> void:
	var ok := false
	if got is Array and want is Array:
		if got.size() == want.size():
			ok = true
			for i in range(got.size()):
				if str(got[i]) != str(want[i]):
					ok = false
					break
	else:
		ok = str(got) == str(want)
	if ok:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func work_overlay(constants: Dictionary, prefix := "INS", add := false) -> Dictionary:
	return {"layer": "work", "id": "probe", "rulePrefix": prefix, "constants": constants, "add": add}


func _init() -> void:
	var s = SeriesRulesScript.new()
	s.load_all()

	var reg: Dictionary = s.registry()
	check("registry not empty", reg.size() >= 10, true)
	var missing_rule := 0
	var missing_cap := 0
	for key in reg:
		var e: Dictionary = reg[key]
		if not str(e.get("rule", "")).begins_with("SCS 1.8"):
			missing_rule += 1
		if not e.get("overridableAt", null) is Array:
			missing_cap += 1
	check("every value cites SCS 1.8", missing_rule, 0)
	check("every value declares overridableAt", missing_cap, 0)
	check("fixed value has empty overridableAt", s.overridable_at("zoc.mpCost"), [])
	# 12.2 断补效果归作品，通规集不登记这条键。
	check("OOS is not a series value", s.registry().has("effects.oos.attack"), false)
	check("origin starts at series", s.origin("zoc.mpCost").get("layer"), "series")

	# 作品自定键：带本作条款前缀即可新增（断补效果就是这一类），出处记到 work 层。
	var ok := s.compile([work_overlay({
		"effects.oos.attack": {"value": 0.75, "rule": "INS 1.8a"},
	})])
	check("work-defined key accepted", ok, true)
	check("overlay value in effect", s.oos_attack_multiplier(), 0.75)
	check("overlay origin is work", s.origin("effects.oos.attack").get("layer"), "work")
	check("untouched value stays series", s.origin("zoc.mpCost").get("layer"), "series")

	# 通规固定值：作品无权覆盖。
	ok = s.compile([work_overlay({"zoc.mpCost": {"value": 3, "rule": "INS 2.1a"}})])
	check("fixed value rejected", ok, false)
	check("reject code", s.errors[0].get("code"), "ruleset:not-overridable")

	# 未登记键：带本作条款前缀＝专规自定键，直接收；没有本作前缀就报未知键。
	ok = s.compile([work_overlay({"house.rule": {"value": 1, "rule": "INS 9.9"}}, "")])
	check("unknown key without work prefix rejected", ok, false)
	check("unknown code", s.errors[0].get("code"), "ruleset:unknown-key")
	ok = s.compile([work_overlay({"house.rule": {"value": 1, "rule": "INS 9.9"}})])
	check("work-defined key needs no add", ok, true)
	check("work-defined value is marked", s.origin("house.rule").get("added"), true)

	# 前缀：作品的覆盖必须带自己的出处前缀。
	ok = s.compile([work_overlay({"effects.oos.defense": {"value": 0.5, "rule": "SCS 1.8 §12.2"}})])
	check("wrong prefix rejected", ok, false)
	check("prefix code", s.errors[0].get("code"), "ruleset:rule-prefix")

	# 层序：同层可叠加，但不得倒退。
	ok = s.compile([
		work_overlay({"effects.oos.defense": {"value": 0.6, "rule": "INS 1.8a"}}),
		work_overlay({"effects.oos.movement": {"value": 0.4, "rule": "INS 1.8a"}}),
	])
	check("same layer composes", ok, true)
	check("later overlay wins", s.oos_movement_multiplier(), 0.4)
	ok = s.compile([work_overlay({"effects.oos.attack": {"value": 0.5, "rule": "INS 1.8a"}}),
		{"layer": "series", "constants": {}}])
	check("layer cannot go backwards", ok, false)
	check("backwards code", s.errors[0].get("code"), "ruleset:layer-order")

	# 空登记表不得静默通过：缺 values 的文件必须当场失败。
	var empty = SeriesRulesScript.new()
	empty.data = {"version": "1.8", "zoc_mp_cost": 2}
	var ok_empty := empty.compile([])
	check("empty registry rejected", ok_empty, false)
	check("empty registry code", empty.errors[0].get("code"), "series:empty-registry")

	# 冻结：origin 给副本，改副本不影响生效值。
	s.compile([])
	var origin_copy := s.origin("zoc.mpCost")
	origin_copy["value"] = 9
	check("origin is a copy", s.zoc_mp_cost(), 2.0)
	check("phases registered", s.overridable_at("phases.standard"), [])
	# 7.1 战果写法只是解析语法，不作数值登记。
	check("resultKinds not a series value", s.registry().has("resultKinds"), false)

	if fails == 0:
		print("ALL 通规登记与覆盖编译 TESTS PASS")
		quit(0)
	else:
		print("FAILURES: ", fails)
		quit(1)
