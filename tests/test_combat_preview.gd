extends SceneTree

var fails := 0


func check(label: String, got, want) -> void:
	var ok: bool = got == want
	if ok:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var s := GameState.new()
	check("state loads", s.load_all(), true)
	var target := "45.08"
	var ids := s.attackers_for(target, "soviet")
	check("target has attackers", not ids.is_empty(), true)
	check("attacker is known", ids.has("C109"), true)
	var before: bool = bool(s.unit_state["C109"].get("attacked", false))
	var p: Dictionary = s.preview_combat(target, ids)
	check("preview attack", float(p.get("attack", 0.0)) > 0.0, true)
	check("preview defense", float(p.get("defense", 0.0)), s.defense_strength(target))
	check("preview odds", str(p.get("odds", "")),
		s.attack_column(float(p.get("attack", 0.0)), float(p.get("defense", 0.0)))["odds"])
	check("preview shift", int(p.get("shift", 0)), s.defender_shift(target))
	check("preview is non-mutating", bool(s.unit_state["C109"].get("attacked", false)), before)
	if fails == 0:
		print("ALL COMBAT PREVIEW TESTS PASS")
	else:
		print("FAILURES ", fails)
	quit()
