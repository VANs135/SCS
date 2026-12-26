extends SceneTree

## INS 1.12a(c) Exception：剧本增援表在固定格（非字母 A–L 入场区）入场时，
## 该格就是这批部队当回合的入场格；到场堆叠可逐枚道路行军，但下一回合
## 仍在原格堆叠就不再豁免，同格原有部队也不享受豁免。

const HEX := "C.31.9"

var fails := 0
var pass_n := 0


func check(label: String, got, want) -> void:
	var ok: bool = got == want
	if ok:
		pass_n += 1
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _road_dest(gs, uid: String) -> String:
	var dist: Dictionary = gs.walk_field(uid).get("dist", {})
	var best := ""
	var far := -1.0
	for raw in dist:
		var hx := str(raw)
		if hx == HEX or str(hx).begins_with("_") or gs.is_exit_hex(hx):
			continue
		if gs.stack_count(hx, "allied") > 0:
			continue
		var d := float(dist[raw])
		if d > far:
			far = d
			best = hx
	return best


func _run() -> void:
	var gs = load("res://scripts/core/game_state.gd").new()
	gs.load_work("it-never-snows", "5.11", 0)
	gs.setup_active = false
	gs.dz_active = false
	gs.due_reinforcements = gs.due_reinforcements.filter(
		func(b): return int(b.get("turn", 1)) >= 13)
	gs.turn = 13
	gs.active_side = "allied"
	gs.phase = gs.Phase.REINFORCEMENT
	gs.begin_phase()
	check("5.11 第 13 回合给出两组可选增援", gs.reinforcement_choices.size(), 2)
	if gs.reinforcement_choices.is_empty():
		print("RESULT fails=", fails)
		quit(1)
		return

	var idx := int(gs.reinforcement_choices[0]["index"])
	check("接受第一组固定格可选增援", gs.resolve_reinforcement(idx, "enter"), true)
	var here: Array = gs.hex_units_side(HEX, "allied")
	check("9 枚增援落在固定格 C31.09", here.size(), 9)
	check("C31.09 不是字母入场区", gs.is_entry_hex(HEX), false)
	var first := str(here[0])
	check("固定格到场单位记录入场回合",
		int(gs.unit_state[first].get("entry_turn", -1)), 13)

	gs.reinforcement_choices.clear()
	gs.reinforcement_hold_pending = false
	gs.phase = gs.Phase.ROAD_MARCH
	gs.begin_phase()
	var blockers: Array = gs.road_march_blockers(first)
	check("到场堆叠不被 stacked 拦下 [" + str(blockers) + "]",
		blockers.has("stacked"), false)
	var dest := _road_dest(gs, first)
	check("到场单位有道路行军落点 [" + str(blockers) + "]", dest != "", true)
	if dest != "":
		check("第一枚可离格道路行军", gs.move_unit(first, dest, gs.walk_field(first).get("dist", {})), true)
		check("第一枚已离开固定格", str(gs.unit_state[first]["hex"]), dest)
		check("剩余 8 枚仍在固定格", gs.hex_units_side(HEX, "allied").size(), 8)
		var second := str(gs.hex_units_side(HEX, "allied")[0])
		check("第二枚仍不受 stacked 限制",
			gs.road_march_blockers(second).has("stacked"), false)
		var second_dest := _road_dest(gs, second)
		check("第二枚也能逐枚离格", second_dest != "", true)
		if second_dest != "":
			check("第二枚道路行军成功",
				gs.move_unit(second, second_dest, gs.walk_field(second).get("dist", {})), true)

	# 同格原本就在的部队不是本回合入场，不能借新到增援的例外。
	var old_uid := ""
	for raw in gs.unit_defs:
		var u := str(raw)
		if str(gs.unit_defs[u].get("side", "")) == "allied" and not gs.unit_state.has(u):
			old_uid = u
			break
	check("找到未落盘的原驻军用于对照", old_uid != "", true)
	if old_uid != "":
		gs._place_unit(old_uid, HEX, false)
		check("原有部队没有入场回合",
			int(gs.unit_state[old_uid].get("entry_turn", -1)), -1)
		check("同格原有部队仍受 stacked 限制",
			gs.road_march_blockers(old_uid).has("stacked"), true)

	# 下一回合仍在固定格的堆叠单位恢复 stacked 限制。
	gs.turn = 14
	gs.phase = gs.Phase.ROAD_MARCH
	gs.begin_phase()
	var remain := str(gs.hex_units_side(HEX, "allied")[0])
	check("下一回合固定格堆叠重新被拦",
		gs.road_march_blockers(remain).has("stacked"), true)
	check("下一回合固定格无道路行军路径",
		gs.reachable(remain).is_empty(), true)

	print("\nINS FIXED ENTRY ROAD MARCH  %s  (%d passed, %d fails)" % [
		"PASS" if fails == 0 else "FAIL", pass_n, fails])
	quit(0 if fails == 0 else 1)