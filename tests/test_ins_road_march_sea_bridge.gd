extends SceneTree

## INS 1.12b(b) / 勘误 13：道路行军走到「邻接道路所跨海线的格」才停。
## 回归：E_Top.37.25 是 T 形岔口（SE 有跨海线轻桥，SW—NE 是沿河不跨海线的公路）。
## 从西侧沿公路进入 37.25 后应能继续沿河北岸道路走到 E_Top.42.32，不能因岔口另有桥边就截断。
## 运行：godot --headless --path . --script tests/test_ins_road_march_sea_bridge.gd

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _isolated_road_march(start: String) -> Dictionary:
	var s := GameState.new()
	s.load_work("it-never-snows", "5.12")
	var uid := "INS-0227"
	for u in s.unit_state:
		if str(u) != uid:
			s.unit_state[u]["hex"] = ""
			s.unit_state[u]["alive"] = false
	s.unit_state[uid]["hex"] = start
	s.phase = GameState.Phase.ROAD_MARCH
	s.active_side = "german"
	s.turn = 1
	s.begin_phase()
	return {"state": s, "uid": uid, "field": s.walk_field(uid)}


func _run() -> void:
	var r := _isolated_road_march("E_Top.36.25")
	var s: GameState = r["state"]
	var uid: String = r["uid"]
	var wf: Dictionary = r["field"]
	var dist: Dictionary = wf.get("dist", {})
	check("Krause on road qualifies", s.road_march_blockers(uid), [])
	check("37.25 junction itself reachable", dist.has("E_Top.37.25"), true)
	check("continues past 37.25 to 38.26", dist.has("E_Top.38.26"), true)
	check("continues along river road to 39.27", dist.has("E_Top.39.27"), true)
	check("reaches river-road end 42.32", dist.has("E_Top.42.32"), true)
	check("37.25->38.26 is not a bridge crossing",
		s._road_sea_bridge_edge("E_Top.37.25", "E_Top.38.26"), false)
	check("37.25->38.25 is a bridge crossing",
		s._road_sea_bridge_edge("E_Top.37.25", "E_Top.38.25"), true)
	check("42.32->42.31 is a bridge crossing",
		s._road_sea_bridge_edge("E_Top.42.32", "E_Top.42.31"), true)

	# 起点原本在无路格时仍按 1.12a(a) 无资格道路行军。
	var r0 := _isolated_road_march("E_Bot.13.15")
	var s0: GameState = r0["state"]
	check("setup hex without road gets no road march",
		s0.road_march_blockers("INS-0227").has("no_road"), true)
	check("setup hex has empty road-march range",
		(s0.walk_field("INS-0227").get("dist", {}) as Dictionary).is_empty(), true)

	print("FAILS=", fails)
	quit(1 if fails > 0 else 0)