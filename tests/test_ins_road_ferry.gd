extends SceneTree

## INS 1.12a / 1.6b / 1.14：
##  - 道路军资格：断补、DG、MA Na、起点叠堆、距敌 3 格内都走不了；
##  - MA 为 Na 的单位不投 ZOC，被迫撤退直接消灭；
##  - 渡口只在常规移动阶段可用、每条渡口每回合 4 个单位（双向合计）、撤退不能借渡口。
## 运行：godot --headless --path . --script tests/test_ins_road_ferry.gd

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
	var s := GameState.new()
	check("ins state loads", s.load_work("it-never-snows", "5.4"), true)
	s.phase = GameState.Phase.ROAD_MARCH
	s.active_side = "allied"
	s.begin_phase()

	# ---- 1.6b：Na 单位不投 ZOC、撤退即消灭 -----------------------------
	var na := ""
	for uid in s.unit_state:
		if s.is_alive(uid) and s.unit_side(uid) == "allied":
			na = str(uid)
			break
	check("a unit to mark Na exists", na != "", true)
	if na != "":
		# 出厂数据里没有 Na 单位在图上，直接把这一枚标成 Na 验规则分支。
		s.unit_def(na)["movement_na"] = true
		check("Na unit has no ZOC", s.has_zoc(na), false)
		var hx := str(s.unit_state[na]["hex"])
		s._retreat_group_to([na], hx, 1, {})
		check("Na unit dies when forced to retreat", s.is_alive(na), false)

	# ---- 1.12a：资格检查 -------------------------------------------------
	var mover := ""
	var dist0 := 0
	for uid in s.unit_state:
		if not s.is_alive(uid) or s.unit_side(uid) != "allied":
			continue
		var d: Dictionary = s.walk_field(uid).get("dist", {})
		if d.size() > dist0:
			dist0 = d.size()
			mover = str(uid)
	check("some allied unit can road march", mover != "", true)
	if mover != "":
		check("road march qualifies", s.road_march_blockers(mover), [])
		s.unit_state[mover]["dg"] = true
		check("DG blocks road march", s.road_march_blockers(mover).has("dg"), true)
		s.unit_state[mover]["dg"] = false
		s.unit_state[mover]["oos"] = true
		check("OOS blocks road march", s.road_march_blockers(mover).has("oos"), true)
		s.unit_state[mover]["oos"] = false
		# 距敌 3 格：放一个敌军到 3 格内
		var start := str(s.unit_state[mover]["hex"])
		var enemy := ""
		for uid in s.unit_state:
			if s.is_alive(uid) and s.unit_side(uid) != "allied":
				enemy = str(uid)
				break
		if enemy != "":
			var old := str(s.unit_state[enemy]["hex"])
			s.unit_state[enemy]["hex"] = start
			check("enemy at distance 0 blocks", s.road_march_blockers(mover).has("too_close_to_enemy"), true)
			s.unit_state[enemy]["hex"] = old

	# ---- 1.14：渡口（新地图库为两格中心连线，不写格边 ferry） ----------
	var ferry_from := "A.18.21"
	var ferry_to := "A.20.22"
	check("ferry endpoints are two hexes apart, not adjacent",
		(s.hexes[ferry_from].get("nb", []) as Array).has(ferry_to), false)
	check("map ferry table has 13 links", s.profile._ferry_records.size(), 13)
	check("the non-adjacent pair is a ferry link",
		s.profile.is_ferry_crossing(s, ferry_from, ferry_to), true)
	if ferry_from != "" and mover != "":
		s.phase = GameState.Phase.MOVEMENT
		check("the non-adjacent ferry is an extra movement link",
			s.profile.extra_movement_links(s, mover, ferry_from).has(ferry_to), true)
		var uid := mover
		s.unit_state[uid]["hex"] = ferry_from
		check("ferry costs no MP", s.step_cost(uid, ferry_from, ferry_to), 0.0)
		s.phase = GameState.Phase.EXPLOITATION
		check("ferry is closed in exploitation", s.step_cost(uid, ferry_from, ferry_to), GameState.INF)
		s.phase = GameState.Phase.MOVEMENT
		var side := unit_side_of(s, uid)
		var use_key := s.ferry_use_key(side, ferry_from, ferry_to)
		check("map ferry has a ferry_id key", use_key.begins_with(side + "|map:"), true)
		s.ferry_crossings[use_key] = s._ferry_capacity()
		check("ferry closes at capacity", s.step_cost(uid, ferry_from, ferry_to), GameState.INF)
		# 1.14：额度按每条渡口独立计算；一条满了不影响另一条渡口。
		var ferry2_from := "A.14.30"
		var ferry2_to := "A.16.31"
		check("second map ferry has its own key",
			s.ferry_use_key(side, ferry2_from, ferry2_to) != use_key, true)
		check("another ferry is still usable after one ferry is full",
			s.step_cost(uid, ferry2_from, ferry2_to), 0.0)
		# 1.14：整堆过河要按每个单位各占一个额度算，并且额度不够时整堆不走。
		var two: Array = []
		for other in s.unit_state:
			if two.size() >= 2:
				break
			if s.is_alive(other) and s.unit_side(other) == "allied" \
					and float(s.printed_movement(other)) > 0:
				two.append(str(other))
		if two.size() == 2:
			var side2 := unit_side_of(s, two[0])
			var use2 := s.ferry_use_key(side2, ferry_from, ferry_to)
			s.ferry_crossings[use2] = s._ferry_capacity() - 1
			for u in two:
				s.unit_state[u]["hex"] = ferry_from
				s.unit_state[u]["mp_spent"] = 0.0
				s.unit_state[u]["moved"] = false
			check("stack of two cannot share one leftover ferry slot",
				s.move_stack(two.duplicate(), ferry_to), false)
			check("a refused stack does not burn the ferry slot",
				int(s.ferry_crossings.get(use2, 0)), s._ferry_capacity() - 1)
			check("one unit can still use the last slot",
				s.move_stack([two[0]], ferry_to), true)
			check("the crossing is counted", int(s.ferry_crossings.get(use2, 0)),
				s._ferry_capacity())
			check("after a ferry a unit cannot move again",
				float(s.unit_state[two[0]].get("mp_spent", 0.0)),
				float(s.effective_ma(two[0])))

	# 1.14 原文："Units cannot use a Ferry to cross if they will be overstacked on the far side."
		# 所以渡口落点是唯一一处要在移动入口就查堆叠的地方，其余格照 1.5 留到阶段末。
		var limit: int = s._stack_limit_at(ferry_to, "allied")
		var fill: Array = []
		var rover := ""
		for other in s.unit_state:
			if not s.is_alive(other) or s.unit_side(other) != "allied":
				continue
			if rover == "" and float(s.printed_movement(other)) > 0:
				rover = str(other)
				continue
			if fill.size() < limit:
				fill.append(str(other))
		if limit >= 2 and rover != "" and fill.size() == limit:
			for u in fill:
				s.unit_state[u]["hex"] = ferry_to
			s.unit_state[rover]["hex"] = ferry_from
			s.unit_state[rover]["mp_spent"] = 0.0
			s.unit_state[rover]["moved"] = false
			s.phase = GameState.Phase.MOVEMENT
			var usek := s.ferry_use_key("allied", ferry_from, ferry_to)
			s.ferry_crossings.erase(usek)
			check("ferry refused when the far bank would overstack",
				s.move_stack([rover], ferry_to), false)
			check("a refused ferry leaves the far bank as it was",
				s.stack_count(ferry_to, "allied"), limit)
			check("a refused ferry burns no slot", s.ferry_used("allied", ferry_from, ferry_to), 0)
			# 让出一格后同一枚就能过，并占掉一个额度。
			s.unit_state[fill[0]]["hex"] = ferry_from
			check("ferry allowed once the far bank has room",
				s.move_stack([rover], ferry_to), true)
			check("the crossing is counted once", s.ferry_used("allied", ferry_from, ferry_to), 1)
			check("landing hex is exactly at the limit", s.stack_count(ferry_to, "allied"), limit)
			check("no overstack to resolve after a legal ferry", s.overstack_owner_picks("allied", "phase").has(ferry_to), false)

	print("FAILS=", fails)
	quit(1 if fails > 0 else 0)


func unit_side_of(s: GameState, uid: String) -> String:
	return s.unit_side(uid)
