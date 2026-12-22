extends SceneTree

const Commander = preload("res://scripts/ai/ai_commander.gd")
var failures := 0

func check(ok: bool, label: String) -> void:
	if not ok:
		print("FAIL ",label)
		failures += 1

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var count := 0
	var n := {"it-never-snows":12,"fallschirmjaeger":3,"rostov-41":4,"autumn-for-barbarossa":1}
	for work in n:
		for i in range(n[work]):
			var s := GameState.new()
			var sc := ("2." if work == "rostov-41" else "5.") + str(0 if work == "autumn-for-barbarossa" else i+1)
			check(s.load_work(work,sc,1944),work+sc)
			var previous := ""
			for side in s.profile.side_ids():
				var c := Commander.new()
				var rng_before := s.rng.state
				c.setup(s,side,"史实")
				var h = c.brain.planner.historical
				var tag: String = work+sc+side
				check(c.difficulty == "historical" and h.intent != previous and not h.focus.is_empty(),tag)
				check(s.rng.state == rng_before and not c.decision_history().is_empty(),tag+" trace/rng")
				previous = h.intent
				count += 1
				if work == "it-never-snows" and sc == "5.1" and side == "allied":
					check(h.targets(s,side,"INS-0506") == ["E_Top.41.20"],"XXX first objective")
					s.set_control("E_Top.41.20",side)
					check(h.targets(s,side,"INS-0506") == ["E_Top.55.25"],"XXX advances to Son")
					check("B.23.33" in h.targets(s,side,"INS-0658"),"82nd Nijmegen")
					check("E_Top.55.25" in h.targets(s,side,"INS-0668"),"101st Son")
				if work == "autumn-for-barbarossa" and side == "axis":
					s.phase = GameState.Phase.MOVEMENT
					s.active_side = side
					c.begin_half_turn()
					for j in range(4):
						if not c.brain._step_move():
							break
					check(c.decision_history().any(func(f):return f.type == "historical_move" and f.target in h.focus),"AFB actual move")
				c.setup(s,side,"veteran")
				check(c.brain.planner.historical.history.is_empty(),tag+" reset")
			s.airdrop_mod = null
			s.bridges_mod = null
	print("Historical coverage ",count," failures ",failures)
	quit(1 if failures else 0)
