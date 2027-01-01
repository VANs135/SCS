extends SceneTree

## 局内菜单存档/读档回归：
## - 本机对局可安全存档时，右上角菜单才出现「存档」；存在本机存档时出现「读档」；
## - 联机模式两项都不出现；
## - 菜单存档写入的档案可被 home 继续存档入口读回，并保留盘面、回合、随机流；
## - 菜单读档发出 resume_save_requested，home 收到后用同剧本存档重建盘面。

const Archive = preload("res://scripts/ai/staff_archive.gd")

var fails := 0
var archive := Archive.new()


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _menu_texts(app) -> Array:
	app._open_menu()
	var out: Array = []
	for i in app.menu_popup.get_item_count():
		out.append(app.menu_popup.get_item_text(i))
	app.menu_popup.hide()
	return out


func _cleanup() -> void:
	for suffix in ["", ".bak", ".tmp"]:
		var path: String = archive.path_for("fallschirmjaeger", "5.3") + suffix
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)


func _run() -> void:
	_cleanup()
	archive = Archive.new()
	var app = load("res://main.tscn").instantiate()
	app.archive = archive
	app.work_id = "fallschirmjaeger"
	app.scenario_id = "5.3"
	app.game_mode = "PVE"
	root.add_child(app)
	await process_frame
	await process_frame
	check("PVE 本地盘面就绪", app.state != null and not app._is_net(), true)
	# 5.3 开局可能还在初设/空降：直接进入玩家可安全存盘的移动阶段，避免存档守卫拦截。
	app.state.setup_active = false
	app.state.dz_active = false
	app.state.active_side = app.player_side
	app.state.phase = GameState.Phase.MOVEMENT
	app.state.begin_phase()
	app.ai_side = str(app.state.profile.opponent(app.player_side))
	app._refresh()
	check("安全局面可存档", Archive.blocked(app), "")
	var before_turn := int(app.state.turn)
	var before_phase := int(app.state.phase)
	var before_side := str(app.state.active_side)
	var before_rng := str(app.state.rng.state)
	var before_hex := str((app.state.unit_state as Dictionary).keys()[0])

	# 初始菜单静态项保持原样；第一次打开时按当前局面重建。
	var texts := _menu_texts(app)
	check("本地可存档菜单含存档", texts.has("存档"), true)
	check("尚无档时菜单不含读档", texts.has("读档"), false)
	check("菜单仍含回主菜单", texts.has("回主菜单"), true)

	# 点菜单「存档」。
	app._on_menu_id(5)
	check("菜单存档写入本机档", archive.exists("fallschirmjaeger", "5.3"), true)
	var texts2 := _menu_texts(app)
	check("有档后菜单出现读档", texts2.has("读档"), true)

	# 菜单存档可被 home 同一格式读回。
	var loaded := archive.load_game("fallschirmjaeger", "5.3")
	check("菜单档可读回", loaded.has("state"), true)
	if loaded.has("state"):
		check("存档保留回合", int(loaded.state.turn), before_turn)
		check("存档保留阶段", int(loaded.state.phase), before_phase)
		check("存档保留行动方", str(loaded.state.active_side), before_side)
		check("存档保留随机流", str(loaded.state.rng.state), before_rng)
		check("存档保留单位位置", loaded.state.unit_state.has(before_hex), true)
		loaded.state.airdrop_mod = null
		loaded.state.bridges_mod = null

	# 菜单「读档」发出信号，由 home 重建盘面。
	var got: Array = []
	app.resume_save_requested.connect(func(saved): got.append(saved))
	app._on_menu_id(6)
	check("菜单读档发出续局信号", got.size(), 1)
	if got.size() == 1:
		check("读档信号带有效存档", bool(got[0].get("state") is GameState), true)

	# 联机模式：菜单不出现存档/读档。
	app.net_guest = RefCounted.new()
	var online_texts := _menu_texts(app)
	check("联机菜单不含存档", online_texts.has("存档"), false)
	check("联机菜单不含读档", online_texts.has("读档"), false)
	app.net_guest = null

	app.queue_free()
	await process_frame
	_cleanup()
	print("\nARCHIVE MENU  fails=%d" % fails)
	quit(0 if fails == 0 else 1)
