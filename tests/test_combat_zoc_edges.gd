extends SceneTree

## SCS 2.1c / 7.2a：只能攻击自己 ZOC 内（常规移动可进入）的格。渡口、无桥海线这类
## 禁入格边不投 ZOC，因此跨过去的单位不能参战——roll_combat 也必须拒绝。
## 运行：godot --headless --path . --script tests/test_combat_zoc_edges.gd

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var s = GameState.new()
	s.load_work("it-never-snows", "5.3")
	var ally := ""
	var germ := ""
	for uid in s.unit_state:
		if not s.is_alive(uid) or s.is_artillery(uid):
			continue
		if s.unit_side(uid) == "allied" and ally == "" and s.unit_steps(uid) >= 1:
			ally = str(uid)
		elif s.unit_side(uid) == "german" and germ == "" and s.unit_steps(uid) >= 1:
			germ = str(uid)
	if ally == "" or germ == "":
		print("SKIP  找不到可用的双方单位")
		quit(0)
		return
	var blocked_edge := ""
	var hx_a := ""
	var hx_b := ""
	for h in s.hexes:
		for nb in HexGrid.neighbors(str(h)):
			if not s.hexes.has(nb):
				continue
			var k: String = s.edge_kind(str(h), nb).to_lower()
			if k.contains("ferry") or (k.contains("sea") and not k.contains("bridge")):
				blocked_edge = k
				hx_a = str(h)
				hx_b = nb
				break
		if blocked_edge != "":
			break
	if blocked_edge == "":
		print("SKIP  地图里找不到渡口/海线格边")
		quit(0)
		return
	s.unit_state[ally]["hex"] = hx_a
	s.unit_state[germ]["hex"] = hx_b
	s.invalidate_zoc()
	check("2.1c 跨禁入格边攻击不被允许", s.can_attack_from(ally, hx_b), false)
	check("2.1c 目标不在该单位的可选目标里", s.combat_targets_for(ally).has(hx_b), false)
	var d: Dictionary = s.roll_combat(hx_b, [ally])
	check("7.2a 宣布攻击被拒", bool(d.get("ok", false)), false)

	print("COMBAT ZOC EDGE  ", "PASS" if fails == 0 else "FAIL", "  fails=", fails)
	quit(0 if fails == 0 else 1)
