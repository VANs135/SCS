extends SceneTree

const HexGridScript = preload("res://scripts/core/hexgrid.gd")

## INS 1.12 道路行军：任意距离、只沿道路/土路、不进敌相邻格、起点不许堆叠、
## 不花 MA 且不占用随后的常规移动；DG 清理要有一次性提示。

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
	s.load_work("it-never-snows", "5.4")
	s.phase = GameState.Phase.ROAD_MARCH
	s.active_side = "allied"
	s.begin_phase()

	# 1.12b：能沿连续道路走到远超 MA 的格数
	var mover := ""
	var mover_reach := 0
	var mover_ma := 0.0
	for uid in s.unit_state:
		if s.unit_side(uid) != "allied" or not s.is_alive(uid):
			continue
		var d: Dictionary = s.walk_field(uid).get("dist", {})
		if d.size() > mover_reach:
			mover = str(uid)
			mover_reach = d.size()
			mover_ma = s.effective_ma(uid)
	check("road march finds a unit on a road", mover != "", true)
	check("road march range beats printed MA", float(mover_reach) > mover_ma + 2.0, true)

	# 1.12a：起点堆叠的单位不能道路行军
	var stacked_ok := true
	var stacked_found := false
	for uid in s.unit_state:
		if s.unit_side(uid) != "allied" or not s.is_alive(uid):
			continue
		var hx := str(s.unit_state[uid]["hex"])
		if s.hex_units_side(hx, "allied").size() < 2:
			continue
		if not s._hex_has_road(hx):
			continue
		stacked_found = true
		if not (s.walk_field(uid).get("dist", {}) as Dictionary).is_empty():
			stacked_ok = false
	check("stacked start gets no road march", stacked_ok, true)
	check("a stacked-on-road start exists in 5.4", stacked_found, true)

	# 走最远的那支：不花 MA、不算已移动、随后还能常规移动
	var dist: Dictionary = s.walk_field(mover).get("dist", {})
	var dest := ""
	var far := 0.0
	for hx in dist:
		if float(dist[hx]) > far:
			far = float(dist[hx])
			dest = str(hx)
	var mp_before := float(s.unit_state[mover].get("mp_spent", 0.0))
	check("road march lands", s.move_unit(mover, dest, dist), true)
	check("road march spends no MA", float(s.unit_state[mover].get("mp_spent", 0.0)), mp_before)
	check("road march is not a normal move", bool(s.unit_state[mover].get("moved", false)), false)
	check("road march flags the unit", bool(s.unit_state[mover].get("road_marched", false)), true)
	check("same unit gets no second road march",
		(s.walk_field(mover).get("dist", {}) as Dictionary).is_empty(), true)

	s.phase = GameState.Phase.MOVEMENT
	check("normal move still available after road march",
		(s.walk_field(mover).get("dist", {}) as Dictionary).is_empty(), false)

	# 1.12c：道路行军途中不得进入敌军相邻格
	var enemy_blocked := true
	var enemy_bad := 0
	s.phase = GameState.Phase.ROAD_MARCH
	s.active_side = "allied"
	s.begin_phase()
	for uid in s.unit_state:
		if s.unit_side(uid) != "allied" or not s.is_alive(uid):
			continue
		for hx in s.walk_field(uid).get("dist", {}):
			if str(hx) == str(s.unit_state[uid]["hex"]):
				continue
			if s.is_enemy_zoc(str(hx), "allied"):
				enemy_bad += 1
	if enemy_bad > 0:
		enemy_blocked = false
	check("road march never enters enemy ZOC", enemy_blocked, true)

	# 空降阶段警戒圈：以敌军格为中心，半径 3 含原点与 3 格，4 格不含。
	var enemy_hx := ""
	for uid in s.unit_state:
		if s.unit_side(uid) != "allied" and s.is_alive(uid):
			enemy_hx = str(s.unit_state[uid]["hex"])
			break
	var warn := s.enemy_road_march_warning_hexes("allied", 3)
	check("warning zone includes enemy hex", warn.has(enemy_hx), true)
	var far_hx := ""
	for hx in s.hexes:
		if HexGridScript.distance(str(hx), enemy_hx) != 4:
			continue
		var clear := true
		for other in s.unit_state:
			if s.unit_side(other) == "allied" or not s.is_alive(other):
				continue
			if HexGridScript.distance(str(hx), str(s.unit_state[other]["hex"])) <= 3:
				clear = false
				break
		if clear:
			far_hx = str(hx)
			break
	check("warning zone stops outside 3 hexes", warn.has(far_hx), false)

	# DG 清理给一次性提示
	var dg_unit := ""
	for uid in s.unit_state:
		if s.unit_side(uid) == "allied" and s.is_alive(uid):
			dg_unit = str(uid)
			break
	s.unit_state[dg_unit]["dg"] = true
	s.notice = ""
	s.phase = GameState.Phase.DG_REMOVAL
	s.begin_phase()
	check("DG cleanup clears the marker", bool(s.unit_state[dg_unit].get("dg", true)), false)
	check("DG cleanup reports what it did", s.notice.contains("DG"), true)

	if fails == 0:
		print("ALL ROAD MARCH TESTS PASS")
		quit(0)
	else:
		quit(1)
