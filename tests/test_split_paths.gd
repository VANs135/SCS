extends SceneTree

## SCS 9.0e / 10.0：同一堆叠可以撤往不同格，也可以沿不同路径推进。
## 这里只测内核契约；UI 的点选顺序在 test_combat_choice / test_combat_retreat_flow。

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
	var gs := GameState.new()
	gs.load_work("rostov-41", "2.1")
	gs.phase = GameState.Phase.COMBAT
	gs.active_side = "axis"
	var attackers := _pick_units(gs, "axis", 2)
	if attackers.size() < 2:
		check("there are two axis attackers", attackers.size(), 2)
		quit(1)
		return
	var a := str(attackers[0])
	var b := str(attackers[1])
	var pick := _find_split_target(gs, a, b)
	if pick.is_empty():
		check("there is a target with two shared advance steps", false, true)
		quit(1)
		return
	var target := str(pick["target"])
	var starts: Array = pick["routes"]
	var steps: Array = pick["routes"]
	gs.unit_state[a]["hex"] = str(starts[0])
	gs.unit_state[b]["hex"] = str(starts[1])

	# 显式路径：a 走第一格、b 走另一格；各自独立，不互相覆盖。
	gs.advance_after_combat(target, [a, b], 2, false, {
		a: [str(steps[0])],
		b: [str(steps[1])],
	})
	check("a advances to its own first step", str(gs.unit_state[a]["hex"]), str(steps[0]))
	check("b advances to its own different step", str(gs.unit_state[b]["hex"]), str(steps[1]))

	# 显式空路径：玩家只选推进到目标格，不再自动向后补格。
	gs.unit_state[a]["hex"] = str(starts[0])
	gs.unit_state[b]["hex"] = str(starts[1])
	gs.advance_after_combat(target, [a, b], 2, false, {a: [], b: []})
	check("empty path stops a on the target", str(gs.unit_state[a]["hex"]), target)
	check("empty path stops b on the target", str(gs.unit_state[b]["hex"]), target)

	# 未传路径（旧调用/AI）仍按原逻辑自动选最远可走格，避免改坏非 UI 调用。
	gs.unit_state[a]["hex"] = str(starts[0])
	gs.unit_state[b]["hex"] = str(starts[1])
	gs.advance_after_combat(target, [a, b], 2, false, {})
	check("legacy call still advances a beyond the target",
		str(gs.unit_state[a]["hex"]) != target, true)
	check("legacy call still advances b beyond the target",
		str(gs.unit_state[b]["hex"]) != target, true)

	# 9.0e：同一堆叠的两个人可以撤到不同格。
	var gs2 := GameState.new()
	gs2.load_work("rostov-41", "2.1")
	gs2.phase = GameState.Phase.COMBAT
	gs2.active_side = "soviet"
	var defenders := _pick_units(gs2, "soviet", 2, false)
	if defenders.size() < 2:
		check("there are two soviet defenders", defenders.size(), 2)
		quit(1)
		return
	var d1 := str(defenders[0])
	var d2 := str(defenders[1])
	var rtarget := ""
	for hx in gs2.hexes:
		var h := str(hx)
		if not gs2.hex_units(h).is_empty():
			continue
		gs2.unit_state[d1]["hex"] = h
		gs2.unit_state[d2]["hex"] = h
		var probe := gs2.retreat_destinations([d1], h, 1)
		if probe.size() >= 2:
			rtarget = h
			break
	if rtarget == "":
		check("there is a target with two retreat destinations", false, true)
		quit(1)
		return
	gs2.unit_state[d1]["hex"] = rtarget
	gs2.unit_state[d2]["hex"] = rtarget
	var r1 := gs2.retreat_destinations([d1], rtarget, 1)
	var r2 := gs2.retreat_destinations([d2], rtarget, 1)
	var dest1 := ""
	var dest2 := ""
	for hx in r1:
		if r2.has(hx) and dest1 == "":
			dest1 = str(hx)
		elif dest1 != "" and str(hx) != dest1:
			dest2 = str(hx)
	if dest1 == "" or dest2 == "":
		# 不同单位可从不同邻格撤；若交集只有一个，换二格落点再找。
		for hx in r1:
			if dest1 == "":
				dest1 = str(hx)
			elif str(hx) != dest1:
				dest2 = str(hx)
				break
	if dest1 == "" or dest2 == "":
		check("there are two distinct retreat destinations", false, true)
		quit(1)
		return
	gs2.retreat_group([d1, d2], rtarget, 1, "defense", {d1: dest1, d2: dest2})
	check("d1 retreats to its own hex", str(gs2.unit_state[d1]["hex"]), dest1)
	check("d2 retreats to a different hex", str(gs2.unit_state[d2]["hex"]), dest2)
	check("the retreat target is empty", gs2.hex_units(rtarget).is_empty(), true)

	quit(1 if fails > 0 else 0)


func _pick_units(gs, side: String, count: int, need_exploit: bool = true) -> Array:
	var out: Array = []
	for uid in gs.unit_state:
		if not gs.is_alive(uid) or gs.unit_side(uid) != side:
			continue
		if need_exploit and not bool(gs.unit_def(uid).get("exploit", false)):
			continue
		if gs.is_artillery(uid):
			continue
		out.append(str(uid))
		if out.size() >= count:
			break
	return out


## 找一个空目标格，至少两个空邻格能被 a、b 同时作为推进落点。
func _find_split_target(gs, a: String, b: String) -> Dictionary:
	for hx in gs.hexes:
		var h := str(hx)
		if not gs.hex_units(h).is_empty():
			continue
		if gs._stack_limit_at(h, "axis") < 2:
			continue
		var routes: Array = []
		for nb in HexGrid.neighbors(h):
			var nh := str(nb)
			if not gs.hexes.has(nh) or not gs.hex_units(nh).is_empty():
				continue
			if gs._advance_ok(a, h, nh) and gs._advance_ok(b, h, nh):
				routes.append(nh)
		if routes.size() >= 2:
			return {"target": h, "routes": routes}
	return {}
