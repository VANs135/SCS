extends SceneTree

## INS 1.11：空袭是“黄圈炮击”，和炮兵同阶段、同结算顺序，所以炮击窗把飞机和
## 火炮并成一张「可用炮兵\空军」列表，一枚空袭标记一项，可以一起多选、一次点名。
##  - 点敌格 → 空军项按剩余枚数一项一项列出来，和炮兵同格多选；
##  - 一次确认里 2 枚空袭就结算 2 次，剩余枚数递减；
##  - 只打空袭的格同样算“这一格的活干完了”，不能再补炮（1.10）。
## 运行：godot --headless --path . --script tests/test_ui_barrage_air.gd

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _fire_button(p) -> Button:
	for b in p.find_children("*", "Button", true, false):
		if b.name == "炮击按钮":
			return b
	return null


## 骰运好出减损时窗口会停在那儿等玩家点单位；测试里直接选第一个候选把流程走完。
func _drain_steploss(app) -> void:
	var guard := 0
	while not app._sl_choice.is_empty() and guard < 8:
		guard += 1
		var cands: Array = app._sl_choice.get("candidates", [])
		if cands.is_empty():
			break
		app._commit_steploss(str(cands[0]))


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var app = load("res://main.tscn").instantiate()
	app.game_mode = "SOLO"
	app.work_id = "it-never-snows"
	app.scenario_id = "5.1"
	root.add_child(app)
	for i in 6:
		await process_frame
	var st = app.state
	check("scenario loads", st != null, true)
	if st == null:
		print("FAILS=", fails)
		quit(1)
		return
	st.setup_active = false
	st.dz_active = false
	st.active_side = "allied"
	st.turn = 1
	st.phase = GameState.Phase.BARRAGE
	st.begin_phase()
	# 1.11：盟军这一回合手里有 3 枚空袭（骰数在增援阶段掷，这里直接给）。
	st.barrage.air_available["allied"] = 3
	st.barrage.air_used["allied"] = 0
	st.barrage.air_targets_used.clear()
	st.barrage.air_committed.clear()
	app._refresh()

	check("INS 没有拆分子", st.air_breakdown_left("allied"), 0)

	# ---- 找一格“能空袭、有敌单位、还有离图炮能打”的目标（5.1 的盘上炮首回合没有
	# 观察员，能开火的就是离图炮，正好和空袭同格）。
	var hx := ""
	var offmap_gun := ""
	for raw in st.hexes:
		var h := str(raw)
		if st.enemy_units_at(h, "allied").is_empty():
			continue
		if not st.air_can_name("allied", h):
			continue
		var off: Array = st.offmap_units_for_target(h, "allied")
		if off.is_empty():
			continue
		hx = h
		offmap_gun = str(off[0])
		break
	check("找到可炮击也可空袭的敌格", hx != "", true)
	if hx == "":
		print("FAILS=", fails)
		quit(1)
		return

	app._select_barrage_target(hx)
	check("进入炮击目标态", app.mode, "barrage_target")
	check("空军项按枚数列出", app.barrage_air_picks.size(), 3)
	check("空军项是伪 id", str(app.barrage_air_picks[0]), "air_strike#r1")
	check("空军项不污染炮兵候选", app.barrage_candidates.has("air_strike#r1"), false)
	check("离图炮在炮兵列表里", app.barrage_candidates.has(offmap_gun), true)

	# ---- 窗口：标题改口，空军和炮兵共用一个算子格
	check("列表没有单独的加入空袭开关", app.panel.find_children("*", "CheckButton", true, false).size(), 0)
	var rows: Array = app.panel.unit_rows()
	check("同类目共用一个算子格", rows.size(), app.barrage_candidates.size() + 3)
	var air_btn := _fire_button(app.panel)
	check("空手时确认键禁用", air_btn == null or air_btn.disabled, true)

	app._on_panel_unit(offmap_gun)
	app._on_panel_unit("air_strike#r1")
	app._on_panel_unit("air_strike#r2")
	check("炮和两枚空袭可以同批多选", app.barrage_picked.size(), 3)
	check("确认键数全部选中项",
		str(_fire_button(app.panel).text).contains("×3"), true)
	app._on_panel_unit("air_strike#r2")
	check("再点一次撤掉那枚空袭", app.barrage_picked.size(), 2)
	app._on_panel_unit("air_strike#r2")

	# ---- 确认：1 门离图炮 + 2 枚空袭，各结算一次
	var left_before: int = st.air_regular_left("allied")
	app._resolve_barrage()
	_drain_steploss(app)
	check("两枚空袭各打一次", left_before - st.air_regular_left("allied"), 2)
	check("炮击窗收起", app.barrage_target, "")

	# ---- 1.10：这一格已经交过火，不能再补炮
	app._select_barrage_target(hx)
	check("打过的格不再接受炮击", app.barrage_target, "")

	# ---- 只剩 1 枚时另一个可空袭格只列一项，且只带空军也能确认
	var other := ""
	for raw2 in st.hexes:
		var h2 := str(raw2)
		if h2 == hx or st.enemy_units_at(h2, "allied").is_empty():
			continue
		if st.barrage_hex_closed(h2):
			continue
		if not st.air_can_name("allied", h2):
			continue
		other = h2
		break
	check("还有别的可空袭格", other != "", true)
	if other != "":
		check("剩下的空袭枚数按项列出", app._barrage_air_options(other).size(), 1)
		app._select_barrage_target(other)
		check("可以只带空军进窗", app.barrage_air_picks.size(), 1)
		app._on_panel_unit(str(app.barrage_air_picks[0]))
		check("只选空军也能确认", _fire_button(app.panel).disabled, false)
		# 只打空袭的格不留在炮击计数里，但这一格同样算交过火
		var air_left2: int = st.air_regular_left("allied")
		app._resolve_barrage()
		_drain_steploss(app)
		check("单枚空袭照常结算", air_left2 - st.air_regular_left("allied"), 1)
		check("纯空袭的格记进已交火", st.barrage_hex_closed(other), true)
		app._select_barrage_target(other)
		check("纯空袭的格也不接受补炮", app.barrage_target, "")

	print("FAILS=", fails)
	quit(0 if fails == 0 else 1)
