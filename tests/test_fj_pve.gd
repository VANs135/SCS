extends SceneTree

## FJ 基础 PVE：AI 执另一方，先把手里的空中弹幕和空降打出去；
## 防空归防守方，玩家防守时由玩家点盘面，AI 防守时由 AI 自己作答。

const SimpleAIScript = preload("res://scripts/ai/simple_ai.gd")

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _pending(state: GameState) -> Dictionary:
	var mod = state.profile.air_planner(state) if state.profile != null else null
	return mod.controls().get("pending", {}) if mod != null else {}


func _answer_human_aa(state: GameState) -> int:
	var mod = state.profile.air_planner(state)
	var pending: Dictionary = mod.controls().get("pending", {})
	if str(pending.get("type", "")) != "aa":
		return 0
	mod.confirm_choice("")
	return 1


func _axis_on_map(state: GameState) -> int:
	var n := 0
	for uid in state.unit_state:
		if state.unit_side(str(uid)) == "axis" and state.is_alive(str(uid)) \
				and str(state.unit_state[uid].get("hex", "")) != "":
			n += 1
	return n


func _run() -> void:
	var catalog := WorkCatalog.entry("fallschirmjaeger")
	check("FJ scenarios offer PVE, not local-only",
		catalog["scenarios"].all(func(s): return not bool(s["localOnly"])), true)
	check("FJ sides for PVE", catalog["sides"], ["axis", "allied"])

	var s := GameState.new()
	check("5.1 loads", s.load_work("fallschirmjaeger", "5.1", 3401), true)
	s.phase = GameState.Phase.PRE_BARRAGE
	s.begin_phase()
	var ai = SimpleAIScript.new()
	ai.setup(s, "axis")
	var opening := str(ai.planner.primary_plan().id)
	var human_aa := 0
	var guard := 0
	while s.phase == GameState.Phase.PRE_BARRAGE and guard < 200:
		guard += 1
		var r: Dictionary = ai.step()
		if bool(r.get("waiting", false)):
			var p := _pending(s)
			check("AI stops for the human defender's AA", str(p.get("side", "")), "allied")
			human_aa += _answer_human_aa(s)
		elif not bool(r.get("acted", false)):
			s.end_phase()
	check("AI fired its opening air barrage", int(ai.counts["air"]) > 0, true)
	check("human defender was asked for AA", human_aa > 0, true)

	# 跳过道路行军，直到德军空降阶段。
	guard = 0
	while s.phase != GameState.Phase.AIR_DROP and guard < 20:
		guard += 1
		s.end_phase()
	check("AI reaches the air-drop phase", s.phase, GameState.Phase.AIR_DROP)
	guard = 0
	var drop_aa := 0
	while s.phase == GameState.Phase.AIR_DROP and guard < 400:
		guard += 1
		var r: Dictionary = ai.step()
		if bool(r.get("waiting", false)):
			var p := _pending(s)
			check("AI holds the drop for the human defender's AA", str(p.get("side", "")), "allied")
			drop_aa += _answer_human_aa(s)
		elif not bool(r.get("acted", false)):
			s.end_phase()
	check("AI placed the printed opening drop", s.air_done.size(), 24)
	check("AI has German units on the map", _axis_on_map(s), 24)
	var landed: Dictionary = ai.planner.plan_state().operations
	check("landed formations inherit the operation", landed.plan == opening and not landed.tasks.is_empty(), true)
	check("no orders assigned to aircraft or absent troops", landed.tasks.keys().all(func(uid):return s.is_on_map(uid) and s.unit_side(uid) == "axis"), true)
	check("AI reports air work", ai.report().contains("空袭"), true)
	check("human defender answered drop AA", drop_aa > 0, true)

	# 玩家防守：AI 防空不应开给玩家，而由 AI 自己作答并清空 pending。
	var s2 := GameState.new()
	check("5.1 loads for defender side", s2.load_work("fallschirmjaeger", "5.1", 3401), true)
	var ai2 = SimpleAIScript.new()
	ai2.setup(s2, "allied")
	s2.phase = GameState.Phase.AIR_DROP
	s2.begin_phase()
	var mod = s2.profile.air_planner(s2)
	check("player queues a drop", mod.queue_historical() > 0, true)
	check("player starts resolving", mod.resolve_orders(), true)
	var p := _pending(s2)
	check("AA is the AI defender's", str(p.get("side", "")), "allied")
	check("AI answers its own AA", bool(ai2._answer_air_pending(p, mod).get("acted", false)), true)
	while not _pending(s2).is_empty():
		var p2 := _pending(s2)
		if not bool(ai2._answer_air_pending(p2, mod).get("acted", false)):
			break
	check("AI leaves no AA pending for the player", _pending(s2), {})

	# AI 执盟军：第 3 回合的 A 区增援不能留给玩家点，也不能卡住回合。
	var s3 := GameState.new()
	check("5.1 loads for allied reinforcement", s3.load_work("fallschirmjaeger", "5.1", 3401), true)
	s3.turn = 3
	s3.active_side = "allied"
	s3.phase = GameState.Phase.REINFORCEMENT
	s3.begin_phase()
	check("allied turn 3 opens a reinforcement window", s3.reinforcement_hold_pending, true)
	var ai3 = SimpleAIScript.new()
	ai3.setup(s3, "allied")
	var r3: Dictionary = ai3.step()
	check("AI answers its reinforcement window", bool(r3.get("acted", false)), true)
	check("AI clears the reinforcement window", s3.reinforcement_hold_pending, false)
	check("AI placed the Area A group", int(s3.last_reinforcement.get("count", 0)) > 0, true)
	check("AI reports reinforcements", ai3.report().contains("增援"), true)

	if fails == 0:
		print("ALL FJ PVE TESTS PASS")
	else:
		print("FAILURES ", fails)
	quit()
