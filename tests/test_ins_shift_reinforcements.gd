extends SceneTree

## INS 3.3：德军增援入场区平移。入场区按印图字母 A→L 沿地图边缘顺时针排成一圈；
## 每延迟一回合可以把整组平移一区，最多三区，且绝不能移进 A 区。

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


func _open(sid: String):
	var gs = load("res://scripts/core/game_state.gd").new()
	gs.load_work("it-never-snows", sid, 11)
	return gs


func _german_turn(gs) -> void:
	gs.turn = 1
	gs.active_side = "german"
	gs.phase = gs.Phase.REINFORCEMENT
	gs.begin_phase()


func _german_on_map(gs) -> int:
	var n := 0
	for uid in gs.unit_state:
		if str(gs.unit_side(uid)) == "german":
			n += 1
	return n


func _run() -> void:
	var gs = _open("5.2")
	check("作品口径：最多平移区数", gs.profile.reinforcement_shift_max(), 3)
	check("作品口径：禁入区", gs.profile.reinforcement_shift_blocked(), ["A"])

	# 环序与印字一致：A→L 沿地图边缘顺时针。
	var ring: Array = gs.entry_area_ring()
	check("入场区环序", "/".join(ring), "A/B/C/D/E/F/G/H/I/J/K/L")
	check("环序大小", ring.size(), 12)

	check("A 顺时针一区", gs.shift_area("A", 1), "B")
	check("A 逆时针一区", gs.shift_area("A", -1), "L")
	check("H 顺时针一区", gs.shift_area("H", 1), "I")
	check("K 顺时针一区", gs.shift_area("K", 1), "L")
	check("L 顺时针越过 A 区被挡", gs.shift_area("L", 1), "")
	check("B 逆时针越过 A 区被挡", gs.shift_area("B", -1), "")
	check("未知区不动", gs.shift_area("Z", 1), "")

	# 多格入场区整组一起移，任一移不动就整组不动。
	check("C/D 顺时针", "/".join(gs.shift_areas(["C", "D"], 1)), "D/E")
	check("C 逆时针", "/".join(gs.shift_areas(["C"], -1)), "B")
	check("E/D 逆时针", "/".join(gs.shift_areas(["E", "D"], -1)), "D/C")
	check("D 逆时针一区", "/".join(gs.shift_areas(["D"], -1)), "C")
	check("B 逆时针碰 A 区", gs.shift_areas(["B"], -1), [])

	# 5.2 德军第 1 回合：开阶段时先问，不落地。
	var base := _german_on_map(gs)
	_german_turn(gs)
	check("5.2 德军第 1 回合停在增援阶段", gs.phase, gs.Phase.REINFORCEMENT)
	check("5.2 德军第 1 回合有可平移组", gs.reinforcement_hold_pending, true)
	var choices: Array = gs.reinforcement_choices.duplicate()
	check("5.2 可平移组数大于 0", choices.size() > 0, true)
	check("5.2 开阶段时德军还没入场", _german_on_map(gs) - base, 0)
	check("盟军没有可平移组", gs.reinforcement_choices_for("allied").size(), 0)

	var first: Dictionary = choices[0]
	var idx := int(first.get("index", -1))
	var from_areas: Array = first.get("areas", []).duplicate(true)
	check("顺/逆目标都不为空", not (first.get("cw", []) as Array).is_empty() \
		or not (first.get("ccw", []) as Array).is_empty(), true)

	# 延迟一区：本回合不入场、回合数 +1、挂在地图外给对面看。
	check("延迟一区成功", gs.resolve_reinforcement(idx, "ccw"), true)
	var moved: Dictionary = gs.due_reinforcements[idx]
	check("延迟后回合", int(moved.get("turn", 0)), 2)
	check("延迟后平移计数", int(moved.get("shift", 0)), 1)
	check("延迟后标记 held", bool(moved.get("held", false)), true)
	check("延迟后仍不入场", _german_on_map(gs) - base, 0)
	var marks: Array = gs.held_reinforcement_marks()
	check("地图外待入组数", marks.size(), 1)
	check("待入组区号变了", str(marks[0].get("area", "")) != "/".join(from_areas), true)
	check("待入组有外缘锚格", str(marks[0].get("hex", "")) != "", true)

	# 满三区后不能再移，只能入场。移过之后只能沿同方向继续。
	gs.turn = 2
	var again: Array = gs.reinforcement_choices_for("german")
	var listed2: Dictionary = {}
	for c in again:
		if int(c.get("index", -1)) == idx:
			listed2 = c
	check("第 2 回合还能继续移一区", not listed2.is_empty(), true)
	check("只留同方向", (listed2.get("cw", []) as Array).is_empty(), true)
	check("同方向仍可移", (listed2.get("ccw", ["x"]) as Array).is_empty(), false)
	check("回头被拒", gs.resolve_reinforcement(idx, "cw"), false)
	gs.resolve_reinforcement(idx, "ccw")
	gs.turn = 3
	gs.resolve_reinforcement(idx, "ccw")
	var capped: Dictionary = gs.due_reinforcements[idx]
	check("平移满三区", int(capped.get("shift", 0)), 3)
	var still: Array = gs.reinforcement_choices_for("german")
	var listed := false
	for c in still:
		if int(c.get("index", -1)) == idx:
			listed = true
	check("满三区后不再列出", listed, false)
	check("满三区后不能移", gs.resolve_reinforcement(idx, "cw"), false)

	# 收尾：没决定的当场入场，阶段照常向前走。满三区的那组已排到第 4 回合，
	# 仍挂在地图外等它自己那回合。
	gs.finish_reinforcement_decisions()
	check("收尾后不再挂决策", gs.reinforcement_hold_pending, false)
	check("收尾后阶段跳走", gs.phase != gs.Phase.REINFORCEMENT, true)
	check("收尾后只剩延后那组在外", gs.held_reinforcement_marks().size(), 1)
	check("延后那组排到第 4 回合", int(gs.due_reinforcements[idx].get("turn", 0)), 4)
	var arrived := _german_on_map(gs) - base
	check("收尾后德军已入场", arrived > 0, true)
	check("收尾后没有卡住的批次", gs.pending_reinforcements.size(), 0)

	# 直接点结束也应视作「全部入场」，不留悬空阶段。
	var gs2 = _open("5.2")
	var base2 := _german_on_map(gs2)
	_german_turn(gs2)
	check("第二局也停在增援阶段", gs2.reinforcement_hold_pending, true)
	gs2.end_phase()
	check("点结束即全部入场", gs2.phase != gs2.Phase.REINFORCEMENT, true)
	check("点结束后德军在场", _german_on_map(gs2) - base2 > 0, true)

	# 玩家自己挑入场格：一区多格全给出来，选中后按格放。
	var gs4 = _open("5.2")
	var base4 := _german_on_map(gs4)
	_german_turn(gs4)
	var g: Dictionary = {}
	for c in gs4.reinforcement_groups_for("german"):
		if "/".join(c.get("areas", [])) == "J":
			g = c
	check("找到 J 区那组", not g.is_empty(), true)
	var jx: Array = gs4.reinforcement_entry_hexes(int(g.get("index", -1)))
	check("J 区四个入场格", jx.size(), 4)
	check("J 区含 B25.1", jx.has("B.25.1"), true)
	var jidx := int(g.get("index", -1))
	var ids: Array = []
	for u in gs4.due_reinforcements[jidx].get("units", []):
		ids.append(str(u.get("unitId", "")))
	check("J 区五个单位", ids.size(), 5)
	check("不在本组的单位不能放", bool(gs4.can_place_reinforcement(
		jidx, "B.25.1", "INS-9999").get("ok", true)), false)
	check("不在入场区的格不能放", bool(gs4.can_place_reinforcement(
		jidx, "A.1.1", ids[0]).get("ok", true)), false)
	check("空选择不放", bool(gs4.place_reinforcement_units(jidx, "B.25.1", []).get("ok", true)), false)

	# 先放两个到 B.25.1，另外三个换一格放：同区多格分开摆。
	var two: Array = ids.slice(0, 2)
	var r1: Dictionary = gs4.place_reinforcement_units(jidx, "B.25.1", two)
	check("先放两个成功", bool(r1.get("ok", false)), true)
	check("场上多了两个", _german_on_map(gs4) - base4, 2)
	check("这组还剩三个", (gs4.due_reinforcements[jidx].get("units", []) as Array).size(), 3)
	check("部分进场计数", int(gs4.due_reinforcements[jidx].get("entered", 0)), 2)
	check("部分进场后不许再平移", gs4.resolve_reinforcement(jidx, "ccw"), false)
	var mid: Dictionary = {}
	for c in gs4.reinforcement_groups_for("german"):
		if int(c.get("index", -1)) == jidx:
			mid = c
	check("部分进场的组仍在窗口里", not mid.is_empty(), true)
	check("部分进场后不带平移选项", (mid.get("ccw", []) as Array).is_empty(), true)
	var rest: Array = []
	for u in gs4.due_reinforcements[jidx].get("units", []):
		rest.append(str(u.get("unitId", "")))
	var r2: Dictionary = gs4.place_reinforcement_units(jidx, "B.27.1", rest)
	check("剩下的换一格也放得下", bool(r2.get("ok", false)), true)
	check("整组放完就出队", (gs4.reinforcement_groups_for("german").filter(
		func(c): return "/".join(c.get("areas", [])) == "J").size()), 0)

	# B.25.1 上确认堆叠与格归属。
	var at_25 := 0
	for uid in gs4.unit_state:
		if str(gs4.unit_state[uid].get("hex", "")) == "B.25.1" \
				and str(gs4.unit_side(uid)) == "german":
			at_25 += 1
	check("B.25.1 落了两个", at_25, 2)

	# 只放一半就点确认：剩下的当场补进同一格，阶段照常向前走。
	var gs5 = _open("5.2")
	var base5 := _german_on_map(gs5)
	_german_turn(gs5)
	var j5 := -1
	for c in gs5.reinforcement_groups_for("german"):
		if "/".join(c.get("areas", [])) == "J":
			j5 = int(c.get("index", -1))
	var ids5: Array = []
	for u in gs5.due_reinforcements[j5].get("units", []):
		ids5.append(str(u.get("unitId", "")))
	gs5.place_reinforcement_units(j5, "B.31.1", ids5.slice(0, 1))
	check("半放后仍在决策", gs5.reinforcement_hold_pending, true)
	gs5.finish_reinforcement_decisions()
	var j5_left := 0
	for c in gs5.reinforcement_groups_for("german"):
		if "/".join(c.get("areas", [])) == "J":
			j5_left += 1
	check("确认后 J 组清空", j5_left, 0)
	check("确认后五个全到", _german_on_map(gs5) - base5 >= 5, true)
	check("确认后阶段跳走", gs5.phase != gs5.Phase.REINFORCEMENT, true)
	check("确认后没有外挂", gs5.held_reinforcement_marks().size(), 0)

	# 5.12 只打 Map E：B/L 的邻区都在图外，不能把德军增援平移出战场。
	var gs12 = _open("5.12")
	check("5.12 B 区有多个入场格", gs12.entry_area_hexes("B").size() > 1, true)
	check("5.12 L 区有多个入场格", gs12.entry_area_hexes("L").size() > 1, true)
	check("5.12 B 不能顺移到图外 C", gs12.shift_area("B", 1), "")
	check("5.12 L 不能逆移到图外 K", gs12.shift_area("L", -1), "")

	# 罗斯托夫没有 3.3：默认实现不提供平移。
	var gs3 = load("res://scripts/core/game_state.gd").new()
	gs3.load_work("rostov-41", "2.1", 11)
	check("罗斯托夫不平移", gs3.profile.reinforcement_shift_max(), 0)

	print("FAILS ", fails)
	quit(1 if fails > 0 else 0)
