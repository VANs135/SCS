extends SceneTree

## FJ 联机防空与本地同一条路：点红格只选格，不替玩家挑炮；
## 裁判必须回 aaGuns，让双方看到同一张炮卡窗。5.1 空降、1.8a 防空。

const SessionScript = preload("res://scripts/net/match_session.gd")
const ProtoScript = preload("res://scripts/net/protocol.gd")
const ViewMirror = preload("res://scripts/net/view_mirror.gd")

const WORK := "fallschirmjaeger"
const SID := "5.1"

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
	var st := GameState.new()
	st.load_work(WORK, SID)
	st.setup_active = false
	st.active_side = "axis"
	st.phase = GameState.Phase.AIR_DROP
	st.turn = 1
	st.begin_phase()
	var s = SessionScript.new()
	var started: Dictionary = s.setup_new(st, {"axis": "axis", "allied": "allied"},
		null, WORK, SID)
	check("5.1 会话开局", bool(started.get("ok", false)), true)
	st = s.state
	st.setup_active = false
	st.active_side = "axis"
	st.phase = GameState.Phase.AIR_DROP
	st.turn = 1
	st.begin_phase()

	# 找一单合法伞降，把 C013 挪到邻格，保证 1.8a 有可选防空炮。
	var uid := ""
	var hx := ""
	var mode := ""
	for raw in st.airdrop_mod.airdrop_roster():
		var cand := str(raw)
		for one in st.airdrop_mod.airdrop_choices(cand):
			for test_hex in st.hexes:
				if bool(st.airdrop_mod.placement(cand, str(test_hex),
						str(one).trim_suffix("_reduced"),
						str(one).ends_with("_reduced")).get("ok", false)):
					uid = cand
					hx = str(test_hex)
					mode = str(one)
					break
			if uid != "":
				break
		if uid != "":
			break
	check("找到合法伞降", uid != "", true)
	if uid == "":
		print("FJ NET AA FLOW  SKIP  fails=", fails)
		quit(1)
		return
	var near := ""
	for nb in HexGrid.neighbors(hx):
		if st.hexes.has(nb) and bool(st.hexes[nb].get("on_map", true)):
			near = nb
			break
	check("找到防空炮邻格", near != "", true)
	if near == "":
		quit(1)
		return
	st.unit_state["C013"]["hex"] = near
	st.unit_state["C013"]["dg"] = false

	var planned: Dictionary = s.submit(ProtoScript.make_command("axis",
		ProtoScript.new_command_id(), s.seq, "air_plan",
		{"uid": uid, "hex": hx, "choice": mode}))
	check("轴心安排伞降", bool(planned.get("ok", false)), true)
	var resolved: Dictionary = s.submit(ProtoScript.make_command("axis",
		ProtoScript.new_command_id(), s.seq, "air_plan_resolve", {}))
	check("轴心结算伞降", bool(resolved.get("ok", false)), true)

	var p1: Dictionary = st.airdrop_mod.controls().get("pending", {})
	check("先给可防空格", str(p1.get("type", "")), "aa")
	check("待选归属盟军", str(p1.get("side", "")), "allied")
	check("待选格正是落点", (p1.get("options", []) as Array).has(hx), true)

	# 盟军视图能收到待选；轴心视图拿不到（按席位隔离）。
	var va: Dictionary = s.view_for("allied")
	var va_pending: Dictionary = va.get("air", {}).get("ledger", {}).get("pending", {})
	check("盟军视图有防空待选", str(va_pending.get("type", "")), "aa")
	var vx: Dictionary = s.view_for("axis")
	var vx_pending: Dictionary = vx.get("air", {}).get("ledger", {}).get("pending", {})
	check("轴心视图不夹带盟军待选", vx_pending.is_empty(), true)

	# 盟军点红格：联机必须与本地一样只进入选炮，不自动挑炮。
	var alien: Dictionary = s.submit(ProtoScript.make_command("axis",
		ProtoScript.new_command_id(), s.seq, "air_choice", {"choice": hx}))
	check("轴心不能替盟军答防空", bool(alien.get("ok", true)), false)
	var pick: Dictionary = s.submit(ProtoScript.make_command("allied",
		ProtoScript.new_command_id(), s.seq, "air_choice", {"choice": hx}))
	check("盟军点格被接受", bool(pick.get("ok", false)), true)
	var p2: Dictionary = st.airdrop_mod.controls().get("pending", {})
	check("点格后进入选炮", str(p2.get("type", "")), "aaGuns")
	check("选炮格就是刚点的格", str(p2.get("hex", "")), hx)
	check("可选炮含邻格高炮", (p2.get("options", []) as Array).has("C013"), true)
	check("炮卡数据带评值", int((p2.get("guns", {}) as Dictionary).get("C013", {}).get("rating", 0)) > 0, true)

	# 客机镜像后仍能拿到同一张炮卡窗所需的数据。
	var va2: Dictionary = s.view_for("allied")
	var mirror := GameState.new()
	mirror.load_work(WORK, SID)
	ViewMirror.apply(mirror, va2)
	var mp: Dictionary = mirror.airdrop_mod.controls().get("pending", {})
	check("客机镜像进入选炮", str(mp.get("type", "")), "aaGuns")
	check("客机镜像有炮卡", (mp.get("options", []) as Array).has("C013"), true)
	check("客机镜像没有漏给对手", (s.view_for("axis").get("air", {}).get(
		"ledger", {}).get("pending", {}) as Dictionary).is_empty(), true)

	# 整批开火走 choices，裁判接受后关闭这一格。
	var fire: Dictionary = s.submit(ProtoScript.make_command("allied",
		ProtoScript.new_command_id(), s.seq, "air_choice",
		{"choice": "", "choices": ["C013"]}))
	check("盟军整批开火被接受", bool(fire.get("ok", false)), true)
	var after: Dictionary = st.airdrop_mod.controls().get("pending", {})
	check("开火后不再停在同一格选炮",
		str(after.get("type", "")) != "aaGuns" or str(after.get("hex", "")) != hx, true)

	print("FJ NET AA FLOW  ", "PASS" if fails == 0 else "FAIL", "  fails=", fails)
	quit(0 if fails == 0 else 1)
