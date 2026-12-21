extends SceneTree

const PICKS := [
	["INS-0606", "E_Top.43.20"], # 1st British Airborne Division
	["INS-0359", "E_Top.60.27"], # 82nd US Airborne Division
	["INS-0448", "E_Top.45.21"], # 101st US Airborne Division
	["INS-0670", "E_Top.59.27"], # 1st Polish Airborne Brigade
	["INS-0529", "E_Top.53.22"], # 43rd (Wessex), XXX Corps
	["INS-0660", "E_Top.58.27"], # attached to 101st US Airborne Division
]

var fails := 0
var app
var dock
var s: GameState


func _init() -> void:
	call_deferred("_run")


func check(label: String, ok: bool) -> void:
	print("PASS  " if ok else "FAIL  ", label)
	if not ok:
		fails += 1


func _settle(frames: int = 5) -> void:
	for i in frames:
		await process_frame


func _ui() -> void:
	app = load("res://main.tscn").instantiate()
	app.work_id = "it-never-snows"
	app.scenario_id = "5.12"
	app.game_mode = "SOLO"
	app.player_side = "allied"
	app.game_seed = 1944
	root.add_child(app)
	await _settle()
	dock = app.staff_dock
	s = app.state
	s.setup_auto_all()
	s.setup_active = false
	s.unit_state.clear()
	s.due_reinforcements.clear()
	s.eliminated.clear()
	s.active_side = "allied"
	s.turn = 6
	s.phase = GameState.Phase.MOVEMENT
	s.reinforcement_hold_pending = false
	for h in s.profile.vp_map_hexes(s):
		s.set_control(str(h), "german")
	for pick in PICKS:
		if not s.hexes.has(pick[1]):
			check("test hex exists " + pick[1], false)
			continue
		s._place_unit(pick[0], pick[1], false)
	s.invalidate_zoc()
	s.begin_phase()
	app.formation_ai_delay = 0.0
	app._select_hex("", false)
	app._refresh()
	await _settle()


func _find_option(prefix: String) -> int:
	for i in dock._form_pick.item_count:
		if str(dock._form_pick.get_item_text(i)).begins_with(prefix):
			return i
	return -1


func _pick_option(index: int) -> void:
	dock._form_pick.select(index)
	dock._form_pick.item_selected.emit(index)


func _run() -> void:
	await _ui()
	if s == null:
		quit(1)
		return

	# 1) INS 编制分组：空降师/旅 + 三十军；配属装甲归空降师。
	var list: Array = s.profile.ai_formations(s, "allied")
	var labels: Array = []
	var by_id := {}
	for f in list:
		labels.append(str(f["label"]))
		by_id[str(f["id"])] = f
	check("INS allied formations list five groups in order",
		labels.slice(0, 5) == ["1 空降师", "82 空降师", "101 空降师", "波兰旅", "三十军"])
	check("attached armor grouped with 101st",
		by_id.has("101abn") and (by_id["101abn"]["unit_ids"] as Array).has("INS-0660"))
	check("43rd grouped into XXX Corps",
		by_id.has("xxx_corps") and (by_id["xxx_corps"]["unit_ids"] as Array).has("INS-0529"))

	# 2) 参谋室 UI：编制下拉 + 指派/收回按钮 + 状态行。
	check("staff dock available, card hidden", dock.visible and not dock.card.visible)
	dock.toggle()
	await _settle()
	check("staff card opens with formation row", dock.card.visible and dock._formation_row.visible)
	var opt_1abn := _find_option("1 空降师")
	var opt_xxx := _find_option("三十军")
	check("formation picker lists 1st Airborne and XXX Corps", opt_1abn >= 0 and opt_xxx >= 0)
	_pick_option(opt_1abn)
	check("assign button ready", dock._form_assign.text == "指派 AI")
	dock._form_assign.pressed.emit()
	await _settle(1)
	check("assign 1st Airborne AI", app._formation_ai_assigned("allied", "1abn"))
	check("assign button flips to reclaim", dock._form_assign.text == "收回 AI")
	check("assigned summary visible", dock._form_status.visible and "1 空降师" in dock._form_status.text)
	check("formation AI does not lock the board", not app._ai_running and not app.end_button.disabled)

	var start_1abn := str(s.unit_state["INS-0606"].hex)
	var others := {}
	for pick in PICKS.slice(1):
		others[pick[0]] = str(s.unit_state[pick[0]].hex)
	# 3) 参谋室打开期间暂停编制 AI。
	await _settle(12)
	check("paused while staff card open", str(s.unit_state["INS-0606"].hex) == start_1abn)

	# 4) 收起参谋室后 AI 自动只操作 1 空降师。
	dock.close()
	await _settle(20)
	check("1st Airborne moves after staff card closes", str(s.unit_state["INS-0606"].hex) != start_1abn)
	var untouched := true
	for uid in others:
		if str(s.unit_state[uid].hex) != str(others[uid]):
			untouched = false
	check("other formations untouched by scoped AI", untouched)
	check("player can still select another formation",
		_select_other("INS-0529", others["INS-0529"]))
	app._select_hex("", false)
	await _settle(2)

	# 5) 重新打开参谋室：指派保留，可收回；收回后不再行动。
	dock.toggle()
	await _settle()
	check("assignment survives reopening staff card",
		app._formation_ai_assigned("allied", "1abn") and dock._form_assign.text == "收回 AI")
	check("assigned summary still shown", dock._form_status.visible and "1 空降师" in dock._form_status.text)
	dock._form_assign.pressed.emit()
	await _settle(1)
	check("reclaim AI commander", not app._formation_ai_assigned("allied", "1abn")
		and dock._form_assign.text == "指派 AI")
	var after_reclaim := str(s.unit_state["INS-0606"].hex)
	check("no assigned summary after reclaim", not dock._form_status.visible)
	dock.close()
	await _settle(20)
	check("reclaimed formation no longer acts", str(s.unit_state["INS-0606"].hex) == after_reclaim)

	# 6) ROS41 / AFB 历史大编制分组。
	_test_ros_formations()
	_test_afb_formations()

	print("ALL FORMATION AI TESTS PASS" if fails == 0 else "%d FORMATION AI TESTS FAILED" % fails)
	quit(0 if fails == 0 else 1)


func _labels(list: Array) -> Array:
	var out: Array = []
	for f in list:
		out.append(str(f["label"]))
	return out


func _counts(list: Array) -> Array:
	var out: Array = []
	for f in list:
		out.append((f["unit_ids"] as Array).size())
	return out


func _by_id(list: Array) -> Dictionary:
	var out := {}
	for f in list:
		out[str(f["id"])] = f
	return out


func _test_ros_formations() -> void:
	var gs = GameState.new()
	gs.load_work("rostov-41", "2.1", 1941)
	var ax: Array = gs.profile.ai_formations(gs, "axis")
	var sv: Array = gs.profile.ai_formations(gs, "soviet")
	check("ROS axis single historical group",
		ax.size() == 1 and str(ax[0]["id"]) == "pzgroup1"
		and str(ax[0]["label"]) == "第1装甲集团军")
	check("ROS axis group covers all 65 scenario units",
		ax.size() == 1 and (ax[0]["unit_ids"] as Array).size() == 65)
	check("ROS Soviet single historical group",
		sv.size() == 1 and str(sv[0]["id"]) == "south_front"
		and str(sv[0]["label"]) == "南方面军")
	check("ROS Soviet group covers all 97 scenario units",
		sv.size() == 1 and (sv[0]["unit_ids"] as Array).size() == 97)


func _test_afb_formations() -> void:
	var gs = GameState.new()
	gs.load_work("autumn-for-barbarossa", "5.0", 1941)
	var ax: Array = gs.profile.ai_formations(gs, "axis")
	check("AFB axis historical six groups in order",
		_labels(ax) == ["第2装甲集群", "第3装甲集群", "第9集团军",
			"第4集团军", "第2集团军", "集团军群直属/后方警备"])
	check("AFB axis group sizes 25/18/13/12/3/3",
		_counts(ax) == [25,18,13,12,3,3])
	var ax_by := _by_id(ax)
	var ax_seen := {}
	for f in ax:
		for uid in f["unit_ids"]:
			ax_seen[str(uid)] = true
	check("AFB axis groups cover all 74 units once", ax_seen.size() == 74)
	check("AFB 106 Inf Div in 2nd Panzer Group",
		(ax_by["2pz"]["unit_ids"] as Array).has("C016"))
	check("AFB 19Pz in 3rd Panzer Group",
		(ax_by["3pz"]["unit_ids"] as Array).has("C063"))
	check("AFB 197 Inf Div in 4th Army",
		(ax_by["a4"]["unit_ids"] as Array).has("C021"))
	check("AFB 255 Inf Div in 2nd Army",
		(ax_by["a2"]["unit_ids"] as Array).has("C024"))
	check("AFB security divisions in rear group",
		(ax_by["rear"]["unit_ids"] as Array).has("C072")
		and (ax_by["rear"]["unit_ids"] as Array).has("C073")
		and (ax_by["rear"]["unit_ids"] as Array).has("C074"))

	var sv: Array = gs.profile.ai_formations(gs, "soviet")
	check("AFB Soviet historical three fronts in order",
		_labels(sv) == ["西方面军", "预备方面军", "布良斯克方面军"])
	check("AFB Soviet front sizes 47/38/35",
		_counts(sv) == [47,38,35])
	var sv_by := _by_id(sv)
	var sv_seen := {}
	for f in sv:
		for uid in f["unit_ids"]:
			sv_seen[str(uid)] = true
	check("AFB Soviet fronts cover all 120 units once", sv_seen.size() == 120)
	check("AFB 4 Abn Div and 108 Tk Div in Bryansk Front",
		(sv_by["bryansk"]["unit_ids"] as Array).has("C194")
		and (sv_by["bryansk"]["unit_ids"] as Array).has("C169"))
	check("AFB 100 Inf Div and 110 Tk Div in Reserve Front",
		(sv_by["reserve"]["unit_ids"] as Array).has("C088")
		and (sv_by["reserve"]["unit_ids"] as Array).has("C171"))
	check("AFB 53 Inf Div in Reserve Front",
		(sv_by["reserve"]["unit_ids"] as Array).has("C081"))
	check("AFB 127/160 Inf Div in Bryansk Front",
		(sv_by["bryansk"]["unit_ids"] as Array).has("C098")
		and (sv_by["bryansk"]["unit_ids"] as Array).has("C115"))
	check("AFB 50 Inf Div and 17 Tk Div in Western Front",
		(sv_by["west"]["unit_ids"] as Array).has("C080")
		and (sv_by["west"]["unit_ids"] as Array).has("C157"))


func _select_other(uid: String, hx: String) -> bool:
	app._select_hex(hx, false)
	return str(app.selected_unit) == uid