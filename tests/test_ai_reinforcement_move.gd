extends SceneTree

## INS 5.12。用实战第二回合的 B 区增援检查 PVE 的落点选择。
const Commander = preload("res://scripts/ai/ai_commander.gd")
var s := GameState.new()
var ai := Commander.new()
var failures := 0


func _init() -> void:
	call_deferred("_run")


func check(label: String, ok: bool) -> void:
	print("PASS  " if ok else "FAIL  ", label)
	if not ok:
		failures += 1


func _reset(side: String, turn: int) -> void:
	s.unit_state.clear()
	s.invalidate_zoc()
	s.active_side = side
	s.turn = turn
	s.due_reinforcements = s.table_reinforcement_batches().filter(
		func(b): return b.side == side and int(b.turn) == turn)
	ai.setup(s, side)
	ai.begin_half_turn()
	ai.defer_moves = false


func _play(phase: int) -> void:
	s.phase = phase
	s.begin_phase()
	for i in 100:
		if s.phase != phase or not ai.step().get("acted", false):
			return
		if not ai.pending_move.is_empty():
			var move := ai.pending_move
			ai.pending_move = {}
			if not s.move_unit(move.uid, move.to):
				check("deferred destination is legal", false)
				return
	check("phase terminates", false)


func _run() -> void:
	if not s.load_work("it-never-snows", "5.12", 1944):
		quit(1)
		return
	s.set_undo_enabled(false)
	s.setup_active = false
	_reset("german", 2)
	var front := "E_Bot.5.15"
	s._place_unit("INS-0486", front, false)
	_play(GameState.Phase.REINFORCEMENT)
	var entry := "E_Top.1.35"
	var b_area: Array = s.entry_area_hexes("B")
	var in_b := 0
	for hx in b_area:
		in_b += s.stack_count(str(hx), "german")
	check("all 26 reinforcements enter B", in_b == 26)
	ai.defer_moves = true
	_play(GameState.Phase.ROAD_MARCH)
	_play(GameState.Phase.MOVEMENT)
	var advanced := 0
	# 新战役计划下，5.12 德军增援按判胜对照去守 E41.20 周边（阻止盟军达成胜利条件），
	# 不再以任意孤军处作为“前线”参照。
	var objective := "E_Top.41.20"
	for uid in s.unit_state:
		if s.unit_side(uid) == "german" and HexGrid.distance(s.unit_state[uid].hex, objective) < HexGrid.distance(entry, objective):
			advanced += 1
	check("all 26 moved toward the 5.12 German objective", advanced == 26)
	check("no phase-end casualties offered", s.overstack_owner_picks("german").is_empty())
	s.end_phase()
	check("no overstack prompt or elimination", not s.has_overstack_pending() and s.eliminated.is_empty())

	# 已经贴敌，所有合法落点至多持平时，也要把超额单位疏散出去。
	_reset("german", 2)
	s._place_unit("INS-0486", "E_Top.2.35", false)
	for unit in s.due_reinforcements[0].units.slice(0, 6):
		s._place_unit(unit.unitId, entry, false)
	_play(GameState.Phase.MOVEMENT)
	check("adjacent troops can disperse sideways", s.stack_count(entry, "german") <= 4
		and s.overstack_owner_picks("german").is_empty())

	# 入口 A 允许临时堆叠；道路行军须逐枚让路，随后还可以正常移动。
	_reset("allied", 1)
	for uid in ["INS-0498", "INS-0499"]:
		s._place_unit(uid, "E_Bot.1.13", false)
		s.unit_state[uid].entry_turn = 1
	_play(GameState.Phase.ROAD_MARCH)
	var a: Dictionary = s.unit_state["INS-0498"]
	var b: Dictionary = s.unit_state["INS-0499"]
	check("without enemies both march toward the objective", a.get("road_marched", false)
		and b.get("road_marched", false) and a.hex != b.hex)
	check("road march leaves normal movement intact", a.mp_spent == 0 and b.mp_spent == 0)
	var before_moves := int(ai.counts.move)
	var ring: Array = ai.brain._move_targets()
	var settled := true
	for uid in ["INS-0498", "INS-0499"]:
		if not ring.has(str(s.unit_state[uid].hex)):
			settled = false
	if settled:
		# 老兵会把两枚直接送上目标环；放一枚回入口，验证进击阶段确实另起队列。
		s.unit_state["INS-0498"].hex = "E_Bot.1.13"
		s.invalidate_zoc()
	_play(GameState.Phase.MOVEMENT)
	check("normal movement has a fresh queue", int(ai.counts.move) > before_moves)

	# 在同一入场区提供多个合法落点。保护入口选择逻辑，不依赖字典遍历顺序。
	_reset("german", 3)
	var batch: Dictionary = s.due_reinforcements[0]
	var n: int = batch.units.size()
	var lead: String = batch.units[0].unitId
	s._place_unit("INS-0486", front, false)
	var original: Dictionary = s.scenario.get("entryAreaHexes", {})
	s.scenario.entryAreaHexes = {"L": [entry, "E_Top.5.21", front]}
	_play(GameState.Phase.REINFORCEMENT)
	check("prefer the near open entry and respect enemy occupancy",
		s.stack_count("E_Top.5.21", "german") == n and s.stack_count(front, "german") == 0)
	# 用同批援军和两个仅剩部分容量的入口验证分批部署。
	_reset("german",3)
	var wave: Array = s.due_reinforcements[0].units.map(func(row):return row.unitId)
	var near := "E_Top.5.21"
	s.scenario.entryAreaHexes = {"L":[entry,near]}
	var extras := []
	for u in s.unit_defs:
		if u not in wave and s.unit_side(u)=="german":
			extras.append(u)
			if extras.size()==6:
				break
	for h in [entry,near]:
		for j in 2:
			s._place_unit(extras.pop_back(),h,false)
	s.invalidate_zoc()
	check("wave must split",wave.size()>2 and wave.size()<=4)
	check("first partial placement",ai.brain._deploy_group(0))
	check("remaining placement",ai.brain._deploy_group(0))
	check("split respects room",wave.all(func(u):return s.is_on_map(u)) and s.overstack_owner_picks("german").is_empty())
	s.scenario.entryAreaHexes = original

	# 第 107 旅两批都留在入口，验证大批增援先上路，再在移动阶段展开。
	_reset("german", 4)
	s.due_reinforcements = s.table_reinforcement_batches().filter(
		func(b): return b.side == "german" and int(b.turn) in [3, 4])
	s._place_unit("INS-0486", "E_Top.41.20", false)
	_play(GameState.Phase.REINFORCEMENT)
	var start: String = s.unit_state[lead].hex
	var l_area: Array = s.entry_area_hexes("L")
	var in_l := 0
	for hx in l_area:
		in_l += s.stack_count(str(hx), "german")
	check("107 Pz Bde enters with 14 units", in_l == 14)
	_play(GameState.Phase.ROAD_MARCH)
	var left_l := 0
	for hx in l_area:
		left_l += s.stack_count(str(hx), "german")
	check("107 Pz Bde uses road march", left_l < 14)
	_play(GameState.Phase.MOVEMENT)
	left_l = 0
	for hx in l_area:
		left_l += s.stack_count(str(hx), "german")
	check("107 Pz Bde clears the entry without overstack", left_l == 0
		and s.overstack_owner_picks("german").is_empty())
	# 两个 INS 模块持有局面引用，结束独立测试时解除循环引用。
	s.airdrop_mod = null
	s.bridges_mod = null
	quit(1 if failures else 0)
