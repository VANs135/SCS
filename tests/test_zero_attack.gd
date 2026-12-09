extends SceneTree

## SCS 7.2e：印刷攻击力为 0 的单位可以跟随非 0 单位参战，
## 但不能单独构成一次攻击；内核不能只靠 UI/AI 过滤。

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
	s.load_work("rostov-41", "2.1")
	s.phase = GameState.Phase.COMBAT
	var arty := ""
	for uid in s.unit_state:
		if s.unit_side(str(uid)) == "axis" and s.is_alive(str(uid)) and s.is_artillery(str(uid)) \
				and s.printed_attack(str(uid)) <= 0:
			arty = str(uid)
			break
	var target := ""
	var spot := ""
	for hx in s.hexes:
		var h := str(hx)
		var us: Array = s.hex_units(h)
		if us.is_empty():
			continue
		if s.unit_side(str(us[0])) != "soviet":
			continue
		for nb in HexGrid.neighbors(h):
			if s.hexes.has(nb) and s.hex_units(nb).is_empty():
				target = h
				spot = str(nb)
				break
		if target != "":
			break
	check("found a 0-attack artillery", arty != "", true)
	check("found an enemy target with an empty neighbour", target != "", true)
	if arty == "" or target == "":
		print("ZERO ATTACK  FAIL  fails=", fails)
		quit(1)
		return
	s.unit_state[arty]["hex"] = spot
	s.unit_state[arty]["attacked"] = false
	s.invalidate_zoc()
	var pv: Dictionary = s.preview_combat(target, [arty])
	check("0-attack unit alone has no combat preview", pv.is_empty(), true)
	var d: Dictionary = s.roll_combat(target, [arty])
	check("0-attack unit alone cannot roll combat", bool(d.get("ok", true)), false)
	check("the rejection cites 7.2e", str(d.get("reason", "")).contains("7.2e"), true)
	print("ZERO ATTACK  ", "PASS" if fails == 0 else "FAIL", "  fails=", fails)
	quit(0 if fails == 0 else 1)
