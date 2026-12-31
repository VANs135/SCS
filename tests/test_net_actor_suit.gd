extends SceneTree

## 联机四玩家四花色：按在座人类席位排序分配 0♠ 1♥ 2♣ 3♦；
## 某席移动算子后，该算子记录该席花色，紧凑/完整视图与客机镜像都能带出，
## 初设/结束阶段/撤回不误标。

const SessionScript = preload("res://scripts/net/match_session.gd")
const Proto = preload("res://scripts/net/protocol.gd")
const ViewMirror = preload("res://scripts/net/view_mirror.gd")

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _find_move(state, side: String, used: Array) -> Array:
	for raw in state.unit_state.keys():
		var uid := str(raw)
		if used.has(uid) or str(state.unit_side(uid)) != side or not state.is_alive(uid):
			continue
		var cur := str((state.unit_state[raw] as Dictionary).get("hex", ""))
		var reach: Dictionary = state.reachable(uid)
		for hx in reach.keys():
			if str(hx) != cur:
				return [uid, str(hx)]
	return []


func _run() -> void:
	var game := GameState.new()
	game.load_work("rostov-41", "2.2", 23)
	var seats_2v2 := {"a": "soviet", "a2": "soviet", "b": "axis", "b2": "axis"}
	var s = SessionScript.new()
	var r: Dictionary = s.setup_new(game, seats_2v2, null, "rostov-41", "2.2")
	check("2v2 开局", bool(r.get("ok", false)), true)
	check("花色分配 a=♠", s._seat_suit_index("a"), 0)
	check("花色分配 a2=♥", s._seat_suit_index("a2"), 1)
	check("花色分配 b=♣", s._seat_suit_index("b"), 2)
	check("花色分配 b2=♦", s._seat_suit_index("b2"), 3)
	check("非人类席不分配花色", s._seat_suit_index("x9"), -1)

	var pick1 := _find_move(s.state, "soviet", [])
	var pick2 := _find_move(s.state, "soviet", [str(pick1[0])] if not pick1.is_empty() else [])
	check("找到两枚可动苏军", pick1.size() == 2 and pick2.size() == 2, true)
	if pick1.size() < 2 or pick2.size() < 2:
		quit(1)
		return
	var u1 := str(pick1[0])
	var t1 := str(pick1[1])
	var u2 := str(pick2[0])
	var t2 := str(pick2[1])

	# 席位 a 动第一枚算子：标 ♠(0)；未动算子无花色。
	var out1: Dictionary = s.submit(Proto.make_command("a", Proto.new_command_id(), s.seq,
		"move", {"unitIds": [u1], "target": t1}))
	check("a 移动 u1 被接受", bool(out1.get("ok", false)), true)
	check("u1 记录 a 的花色", int(s.state.unit_state[u1].get("mover_suit", -1)), 0)
	check("未动算子无花色", int(s.state.unit_state[u2].get("mover_suit", -1)), -1)

	# 同方队友 a2 动第二枚算子：标 ♥(1)。
	var out2: Dictionary = s.submit(Proto.make_command("a2", Proto.new_command_id(), s.seq,
		"move", {"unitIds": [u2], "target": t2}))
	check("a2 移动 u2 被接受", bool(out2.get("ok", false)), true)
	check("u2 记录 a2 的花色", int(s.state.unit_state[u2].get("mover_suit", -1)), 1)

	# 视图与客机镜像：花色只给己方席位；对手视图不出现花色。
	s.mark_slim("a")
	s.mark_slim("b")
	var view_a: Dictionary = JSON.parse_string(JSON.stringify(s.view_for("a")))
	var view_b: Dictionary = JSON.parse_string(JSON.stringify(s.view_for("b")))
	var au1: Dictionary = (view_a["units"] as Dictionary).get(u1, {})
	var au2: Dictionary = (view_a["units"] as Dictionary).get(u2, {})
	check("己方紧凑视图带 u1 moverSuit=0", int(au1.get("moverSuit", -1)), 0)
	check("己方紧凑视图带 u2 moverSuit=1", int(au2.get("moverSuit", -1)), 1)
	var bu1: Dictionary = (view_b["units"] as Dictionary).get(u1, {})
	var bu2: Dictionary = (view_b["units"] as Dictionary).get(u2, {})
	check("对手紧凑视图看不到 u1 花色", bu1.has("moverSuit"), false)
	check("对手紧凑视图看不到 u2 花色", bu2.has("moverSuit"), false)
	var idle_uid := ""
	for raw in s.state.unit_state.keys():
		var uid := str(raw)
		if str(s.state.unit_side(uid)) == "soviet" and s.state.is_alive(uid) 				and uid != u1 and uid != u2:
			idle_uid = uid
			break
	if idle_uid != "":
		var vidle: Dictionary = (view_b["units"] as Dictionary).get(idle_uid, {})
		check("未动算子紧凑视图不出现 moverSuit", vidle.has("moverSuit"), false)

	var mirror_a := GameState.new()
	mirror_a.load_work("rostov-41", "2.2", 23)
	ViewMirror.apply(mirror_a, view_a)
	check("己方镜像 u1 花色", int(mirror_a.unit_state[u1].get("mover_suit", -1)), 0)
	check("己方镜像 u2 花色", int(mirror_a.unit_state[u2].get("mover_suit", -1)), 1)
	var mirror_b := GameState.new()
	mirror_b.load_work("rostov-41", "2.2", 23)
	ViewMirror.apply(mirror_b, view_b)
	check("对手镜像 u1 花色隐藏", int(mirror_b.unit_state[u1].get("mover_suit", -9)), -1)
	check("对手镜像 u2 花色隐藏", int(mirror_b.unit_state[u2].get("mover_suit", -9)), -1)
	if idle_uid != "":
		check("己方镜像未动算子花色为默认 -1", int(mirror_a.unit_state[idle_uid].get("mover_suit", -9)), -1)

	# 完整视图（未声明紧凑的旧客端）同样只给己方花色，对手视角为 -1。
	var view_full: Dictionary = s.view_for("a")
	check("己方完整视图带 moverSuit", int((view_full["units"][u1] as Dictionary).get("moverSuit", -1)), 0)
	var view_full_b: Dictionary = s.view_for("b2")
	check("对手完整视图隐藏 moverSuit", int((view_full_b["units"][u1] as Dictionary).get("moverSuit", 0)), -1)

	# 4 人同方：四席拿到四个不同花色。
	var game2 := GameState.new()
	game2.load_work("rostov-41", "2.2", 23)
	var s2 = SessionScript.new()
	s2.setup_new(game2, {"a": "soviet", "a2": "soviet", "a3": "soviet", "a4": "soviet"}, null,
		"rostov-41", "2.2")
	var got_suits: Array = []
	for seat in ["a", "a2", "a3", "a4"]:
		got_suits.append(s2._seat_suit_index(str(seat)))
	got_suits.sort()
	check("四人同方花色各不相同", got_suits, [0, 1, 2, 3])

	# 1v1：两席分别 ♠/♥。
	var game3 := GameState.new()
	game3.load_work("rostov-41", "2.2", 23)
	var s3 = SessionScript.new()
	s3.setup_new(game3, {"a": "soviet", "b": "axis"}, null, "rostov-41", "2.2")
	check("1v1 房主花色 0", s3._seat_suit_index("a"), 0)
	check("1v1 客席花色 1", s3._seat_suit_index("b"), 1)

	print("\nACTOR SUIT FAILS=", fails)
	quit(0 if fails == 0 else 1)
