extends SceneTree

## FJ 2.3–2.7：空降/空运阶段的名册就是操作面，默认展开；
## 但和 INS 一样可以收起，收起后左侧显示「可用空降」入口。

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
	var app = load("res://main.tscn").instantiate()
	app.work_id = "fallschirmjaeger"
	app.scenario_id = "5.1"
	app.game_mode = "SOLO"
	root.add_child(app)
	await process_frame
	await process_frame
	var s = app.state
	if s == null:
		print("SKIP  没有 state")
		quit(0)
		return

	check("FJ 声明空降窗可收起", s.profile.airdrop_window_pinned(), false)
	check("FJ 声明空降连放", s.profile.airdrop_auto_advance(), true)
	s.setup_active = false
	s.active_side = "axis"
	s.phase = GameState.Phase.AIR_DROP
	s.begin_phase()
	app._refresh()

	check("空降阶段有工作可做", s.airdrop_has_work(), true)
	check("空降窗口默认展开", app.air_window.visible, true)
	check("展开时不显示可用空降按钮", app.air_open_button.visible, false)
	check("窗口有收起按钮", app.air_close_button.visible, true)
	check("收起入口在左侧", app.air_open_button.get_global_rect().position.x < app.size.x * 0.5, true)
	check("收起入口文案", app.air_open_button.text, "可用空降")
	app.air_close_button.emit_signal("pressed")
	await process_frame
	check("收起后窗口隐藏", app.air_window.visible, false)
	check("收起后显示可用空降", app.air_open_button.visible, true)
	app.air_open_button.emit_signal("pressed")
	await process_frame
	check("可用空降能再展开窗口", app.air_window.visible, true)

	# 1.8a/1.8c：先高亮可被防空的格，点格后窗口列出算子图面选炮，确认键可点。
	var air = s.airdrop_mod
	check("空降历史批次可排", air.queue_historical() > 0, true)
	# 结算前点盘面已放下的占位单位：撤回名册、重新选中、窗口展开。
	var planned_before: Dictionary = air.controls()["planned"]
	var back_hex := str(planned_before[planned_before.keys()[0]]["hex"])
	var back_uid := str(air.planned_uid_at(back_hex))
	var planned_count := planned_before.size()
	s.drop_selected = ""
	# 窗口展开时点同一格不能回手，也不能抢掉继续加投的点击。
	app._on_hex_clicked(back_hex)
	await process_frame
	check("窗口展开时点同格不回手", air.controls()["planned"].size(), planned_count)
	check("窗口展开时点同格仍保持窗口", app.air_window.visible, true)
	app.air_close_button.emit_signal("pressed")
	await process_frame
	check("回手前名册已收起", app.air_window.visible, false)
	app._on_hex_clicked(back_hex)
	await process_frame
	check("点占位单位即撤回安排", air.controls()["planned"].has(back_uid), false)
	check("回手后重新选中该单位", s.drop_selected, back_uid)
	check("回手后名册重新展开", app.air_window.visible, true)
	check("空降批次可结算", air.resolve_orders(), true)
	app._refresh()
	var aa_pending: Dictionary = air.controls()["pending"]
	check("防空先给可打格", aa_pending.get("type", ""), "aa")
	if aa_pending.get("type", "") == "aa" and not aa_pending.get("options", []).is_empty():
		var ahx := str(aa_pending["options"][0])
		check("点防空格进入选炮", air.choose_aa_hex(ahx).get("ok", false), true)
		app._refresh()
		check("防空选炮窗口打开", app.air_aa_window.visible, true)
		check("防空确认键可点", app.air_aa_fire.visible and not app.air_aa_fire.disabled, true)
		check("防空确认键在窗口可见范围内", app.air_aa_window.get_global_rect().encloses(
			app.air_aa_fire.get_global_rect()), true)
		check("防空炮列表带算子图面", app.air_aa_guns.get_child_count() > 0 \
			and app.air_aa_guns.get_child(0).find_children("*", "TextureRect", true, false).any(
				func(n): return n.texture != null), true)
		await process_frame
		await process_frame
		if app.air_aa_guns.get_child_count() > 0:
			var aa_tile: PanelContainer = app.air_aa_guns.get_child(0)
			var pos: Vector2 = aa_tile.get_global_rect().get_center()
			var screen: Vector2 = app.get_viewport().get_final_transform() * pos
			var motion := InputEventMouseMotion.new()
			motion.position = screen
			motion.global_position = screen
			root.push_input(motion, false)
			await process_frame
			var click := InputEventMouseButton.new()
			click.button_index = MOUSE_BUTTON_LEFT
			click.button_mask = MOUSE_BUTTON_MASK_LEFT
			click.pressed = true
			click.position = screen
			click.global_position = screen
			root.push_input(click, false)
			await process_frame
			var release := InputEventMouseButton.new()
			release.button_index = MOUSE_BUTTON_LEFT
			release.pressed = false
			release.position = screen
			release.global_position = screen
			root.push_input(release, false)
			await process_frame
			check("点防空炮卡能选中", app._aa_sel_uid != "", true)
			check("选中炮在盘面高亮", app.board.selected_unit == app._aa_sel_uid, true)
			check("开火键显示已选点数", app.air_aa_fire.text.contains("/4"), true)
			# 真按一次确认键，不能只验证“看起来可点”。
			var before_type := str(air.controls()["pending"].get("type", ""))
			app.air_aa_fire.emit_signal("pressed")
			await process_frame
			var after: Dictionary = air.controls()["pending"]
			check("防空开火键能实际提交", after.is_empty() or str(after.get("type", "")) != before_type, true)
			var fired_tex: Array = app.board.aa_markers.map(
				func(m): return str(m["texture"].resource_path))
			check("AA Fired 标记落到盘面顶层", fired_tex.has(
				"res://assets/markers/fj/du_AA-Fired_b.png"), true)

	# PVE：轮到德军 AI 时，德军的空降名册不能开给盟军玩家。
	app.game_mode = "PVE"
	app.player_side = "allied"
	app._refresh()
	check("AI 空降窗不露出", app.air_window.visible, false)
	check("AI 空降名册按钮不露出", app.air_open_button.visible, false)
	check("AI 空降关闭按钮不露出", app.air_close_button.visible, false)

	# 默认作品仍是可折叠的：AFB 没声明常开，不应被 FJ 的口径带跑。
	var afb := GameState.new()
	check("AFB 载入", afb.load_work("autumn-for-barbarossa", "5.0"), true)
	check("AFB 空降窗不强制常开", afb.profile.airdrop_window_pinned(), false)
	check("AFB 不启用空降连放", afb.profile.airdrop_auto_advance(), false)

	app.queue_free()
	await process_frame
	await process_frame
	print("FJ AIR WINDOW  ", "PASS" if fails == 0 else "FAIL", "  fails=", fails)
	quit(0 if fails == 0 else 1)
