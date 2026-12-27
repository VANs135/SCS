extends SceneTree

## INS 2.1b：需盟军放 DZ/LZ 的剧本，玩家选德军、盟军由 AI 代打时，
## AI 必须先完成方案选择/标记落格并确认，再恢复德军初设；不能跳过 DZ 直接走回合。
## 覆盖单机 PVE（5.1 planned / 5.9–5.11 choice / 5.2–5.3 历史二选一）
## 与联机 PVE 裁判 pump_ai_beat。

var fails := 0


func check(label: String, got, want) -> void:
	if str(got) == str(want):
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var cases := [
		# [剧本, 预期已放数量, 预期最终 mode, 预期 choice, 预期 air_no_points]
		["5.1", 12, "planned", "", false],
		["5.2", 12, "historical", "", true],
		["5.3", 6, "historical", "", true],
		["5.9", 4, "planned", "free", false],
		["5.10", 4, "planned", "free", false],
	]
	for raw in cases:
		var c: Array = raw
		var sid := str(c[0])
		var app = load("res://main.tscn").instantiate()
		app.work_id = "it-never-snows"
		app.scenario_id = sid
		app.game_mode = "PVE"
		app.player_side = "german"
		app.ai_difficulty = "veteran"
		root.add_child(app)
		for i in 12:
			await process_frame
		var st = app.state
		check("%s 德军 PVE 载入" % sid, str(st.scenario.get("scenarioId", "")), sid)
		check("%s AI 已收口 DZ/LZ" % sid, bool(st.dz_active), false)
		check("%s 已放满 %d 枚" % [sid, int(c[1])], st.dz_placed_count(), int(c[1]))
		check("%s mode=%s" % [sid, str(c[2])], str(st.dz_mode), str(c[2]))
		check("%s choice=%s" % [sid, str(c[3])], str(st.dz_choice), str(c[3]))
		check("%s 免点数=%s" % [sid, str(c[4])], bool(st.air_no_points), bool(c[4]))
		if sid == "5.2" or sid == "5.3":
			var want_pol := str(st.profile.normalize_hex("A45.05", st.hexes))
			check("%s 波兰旅取首个合法格 A45.05" % sid,
				str(st.dz_marker("POL").get("hex", "")), want_pol)
		check("%s 恢复德军初设" % sid,
			bool(st.setup_active) and str(st.setup_side) == "german", true)
		check("%s 不弹 DZ 放置窗" % sid, app.dz_window.visible, false)
		check("%s 盘面标出全部 DZ/LZ" % sid, app.board.dz_marks.size(), int(c[1]))
		check("%s AI 未抢跑回合" % sid, app._ai_running, false)
		app.queue_free()
		await process_frame

	# 新兵档走 SimpleAI（不经 TacticalAI）：同样要会放 DZ。
	var r = load("res://main.tscn").instantiate()
	r.work_id = "it-never-snows"
	r.scenario_id = "5.10"
	r.game_mode = "PVE"
	r.player_side = "german"
	r.ai_difficulty = "recruit"
	root.add_child(r)
	for i in 12:
		await process_frame
	check("新兵 AI 也收口 5.10 DZ", bool(r.state.dz_active), false)
	check("新兵 AI 放满 4 枚", r.state.dz_placed_count(), 4)
	check("新兵 AI 后恢复德军初设", str(r.state.setup_side), "german")
	r.queue_free()
	await process_frame

	# 人类仍是盟军时（5.1 默认席），DZ 窗必须照常打开，AI 不替玩家放。
	var h = load("res://main.tscn").instantiate()
	h.work_id = "it-never-snows"
	h.scenario_id = "5.1"
	h.game_mode = "PVE"
	h.player_side = "allied"
	root.add_child(h)
	for i in 12:
		await process_frame
	check("人类盟军 5.1 仍待放 DZ", bool(h.state.dz_active), true)
	check("人类盟军 5.1 放置窗打开", h.dz_window.visible, true)
	check("人类盟军 5.1 尚未自动放格", h.state.dz_placed_count(), 0)
	h.queue_free()
	await process_frame

	# 5.11 德军无初设组（DZ 收口后直接轮到行动方）：在 AI 层单独验证 DZ 收口，
	# 避免真实启动后在单测里跑完整回合。
	var GameStateScript = load("res://scripts/core/game_state.gd")
	var SimpleAIScript = load("res://scripts/ai/simple_ai.gd")
	var s11 = GameStateScript.new()
	check("5.11 载入", s11.load_work("it-never-snows", "5.11", 1), true)
	var ai11 = SimpleAIScript.new()
	ai11.setup(s11, "allied")
	check("5.11 AI 处理 choice DZ", ai11.resolve_dz(), true)
	check("5.11 AI 收口 DZ", bool(s11.dz_active), false)
	check("5.11 AI 放满 4 枚", s11.dz_placed_count(), 4)
	check("5.11 AI 选自由方案", str(s11.dz_choice), "free")
	check("5.11 德军无初设组", s11._setup_groups_for_side("german").is_empty(), true)

	await _test_net_pve_dz()
	print("INS AI DZ fails=", fails)
	quit(1 if fails > 0 else 0)


func _test_net_pve_dz() -> void:
	var GameStateScript = load("res://scripts/core/game_state.gd")
	var SessionScript = load("res://scripts/net/match_session.gd")
	for raw in [["5.1", 12], ["5.9", 4]]:
		var c: Array = raw
		var sid := str(c[0])
		var st = GameStateScript.new()
		st.load_work("it-never-snows", sid, 23)
		var s = SessionScript.new()
		var r0: Dictionary = s.setup_new(st, {"a": "german"}, null,
			"it-never-snows", sid, {"allied": "recruit"})
		check("联机 PVE %s 开局" % sid, bool(r0.get("ok", false)), true)
		check("联机 PVE %s 开局等待 DZ" % sid, bool(s.state.dz_active), true)
		var b: Dictionary = s.pump_ai_beat()
		check("联机 PVE %s 裁判 AI 处理 DZ" % sid,
			bool(b.get("ok", false)) and bool(b.get("acted", false)), true)
		check("联机 PVE %s DZ 收口" % sid, bool(s.state.dz_active), false)
		check("联机 PVE %s 放满 %d 枚" % [sid, int(c[1])],
			s.state.dz_placed_count(), int(c[1]))
		check("联机 PVE %s 恢复人类初设" % sid,
			bool(s.state.setup_active) and str(s.state.setup_side) == "german", true)
		var seq1 := int(s.seq)
		var b2: Dictionary = s.pump_ai_beat()
		check("联机 PVE %s 人类初设前 AI 停表" % sid,
			bool(b2.get("ok", true)) and not bool(b2.get("acted", false))
			and int(s.seq) == seq1, true)