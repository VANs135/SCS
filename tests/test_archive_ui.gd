extends SceneTree

## 存档入口回归（SCS）：
## - 局内存档/读档入口在右上 ≡ 菜单里，底栏按钮条不再另设「存档」「读取」键；
## - 本机 PVE：可存档时菜单出现「存档」，尚无档时无「读档」；存完再开菜单出现「读档」；
##   SOLO 同机也可存；点菜单「读档」发出 resume_save_requested；联机客机两项都没有；
## - 联机房主菜单只有「存档」（联机档在主菜单读取存档或直连页开新房）；
## - 主菜单主页有「读取存档」卡片，进入后列出本机档与联机档；
## - 点本机档直接续局进盘面；点联机档落到直连页并选中该档的作品/剧本，可点「读取联机档 →」。

const Archive = preload("res://scripts/ai/staff_archive.gd")
const NetArchive = preload("res://scripts/net/net_archive.gd")
const DirectMatchScript = preload("res://scripts/net/direct_match.gd")

const WORK := "fallschirmjaeger"
const SCEN := "5.3"
const NET_WORK := "rostov-41"
const NET_SCEN := "2.2"
const PREFIX := "user://scs-archive-ui-test-"
const NET_PREFIX := "user://scs-net-archive-ui-test-"
const EMPTY_PREFIX := "user://scs-archive-ui-empty-"
const EMPTY_NET_PREFIX := "user://scs-net-archive-ui-empty-"

var fails := 0
var archive := Archive.new()
var net_archive = NetArchive.new()


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", str(got), " want=", str(want))


func _init() -> void:
	call_deferred("_run")


func _remove_files(base: String) -> void:
	for suffix in ["", ".bak", ".tmp"]:
		if FileAccess.file_exists(base + suffix):
			DirAccess.remove_absolute(base + suffix)


func _cleanup() -> void:
	_remove_files(archive.path_for(WORK, SCEN))
	_remove_files(archive.path_for(NET_WORK, NET_SCEN))
	_remove_files(net_archive.path_for(WORK, SCEN))
	_remove_files(net_archive.path_for(NET_WORK, NET_SCEN))


func _has_label(node: Node, text: String) -> bool:
	for raw in node.find_children("*", "Label", true, false):
		if (raw as Label).text == text:
			return true
	return false


func _any_label_contains(node: Node, text: String) -> bool:
	for raw in node.find_children("*", "Label", true, false):
		if (raw as Label).text.contains(text):
			return true
	return false


func _menu_texts(app) -> Array:
	app._open_menu()
	var out: Array = []
	for i in app.menu_popup.get_item_count():
		out.append(app.menu_popup.get_item_text(i))
	app.menu_popup.hide()
	return out


func _run() -> void:
	archive.prefix = PREFIX
	net_archive.prefix = NET_PREFIX
	_cleanup()
	await _test_board_menu()
	await _test_main_menu_saves_page()
	await _test_saves_page_empty()
	await _test_net_host_menu()
	await _test_net_archive_entry()
	print("\nARCHIVE UI  %s  fails=%d" % ["PASS" if fails == 0 else "FAIL", fails])
	_cleanup()
	quit(0 if fails == 0 else 1)


func _test_board_menu() -> void:
	var app = load("res://main.tscn").instantiate()
	app.archive = archive
	app.work_id = WORK
	app.scenario_id = SCEN
	app.game_mode = "PVE"
	root.add_child(app)
	await process_frame
	await process_frame
	check("PVE 本地盘面就绪", app.state != null and not app._is_net(), true)
	app.state.setup_active = false
	app.state.dz_active = false
	app.state.active_side = app.player_side
	app.state.phase = GameState.Phase.MOVEMENT
	app.state.begin_phase()
	app.ai_side = str(app.state.profile.opponent(app.player_side))
	app._refresh()
	await process_frame

	# 底栏按钮条不再放存档 / 读取键，入口只在右上 ≡ 菜单里。
	var bar_texts: Array = []
	for raw in app.tables_button.get_parent().get_children():
		if raw is Button:
			bar_texts.append((raw as Button).text)
	check("底栏按钮条没有存档键", bar_texts.has("存档"), false)
	check("底栏按钮条没有读取键", bar_texts.has("读取"), false)
	check("底栏仍有表格键", bar_texts.has("表格"), true)

	check("可存档时菜单含存档", _menu_texts(app).has("存档"), true)
	check("尚无档时菜单不含读档", _menu_texts(app).has("读档"), false)
	app._on_menu_id(5)
	check("菜单存档写入本机档", archive.exists(WORK, SCEN), true)
	check("有档后菜单出现读档", _menu_texts(app).has("读档"), true)

	var got: Array = []
	app.resume_save_requested.connect(func(saved): got.append(saved))
	app._on_menu_id(6)
	check("菜单读档发出续局信号", got.size(), 1)
	if got.size() == 1:
		check("续局信号带有效存档", bool(got[0].get("state") is GameState), true)

	app.game_mode = "SOLO"
	check("SOLO 同机菜单也有存档", _menu_texts(app).has("存档"), true)
	app.game_mode = "PVE"

	app.net_guest = RefCounted.new()
	var online := _menu_texts(app)
	check("联机客机菜单不含存档", online.has("存档"), false)
	check("联机客机菜单不含读档", online.has("读档"), false)
	app.net_guest = null
	app.queue_free()
	await process_frame


## 联机房主：菜单只有「存档」，没有「读档」（联机档在主菜单读取存档或直连页开新房）。
func _test_net_host_menu() -> void:
	var made: Dictionary = DirectMatchScript.create_host(NET_WORK, NET_SCEN, 23,
		{"a": "soviet", "b": "axis"}, 0, "a", "user://archive_ui_net_host_btn", "")
	check("联机按钮测试房开局", bool(made.get("ok", false)), true)
	if not bool(made.get("ok", false)):
		return
	var host = made.get("host")
	var app = load("res://main.tscn").instantiate()
	app.net_host = host
	app.net_archive = net_archive
	app.game_mode = "NET"
	app.work_id = NET_WORK
	app.scenario_id = NET_SCEN
	root.add_child(app)
	for i in 4:
		await process_frame
	check("联机房主菜单有存档", _menu_texts(app).has("存档"), true)
	check("联机房主菜单无读档", _menu_texts(app).has("读档"), false)
	_remove_files(net_archive.path_for(NET_WORK, NET_SCEN))
	app._on_menu_id(5)
	check("联机房主菜单存档写入联机档",
		net_archive.exists(NET_WORK, NET_SCEN), true)
	app.queue_free()
	await process_frame
	host.stop()


func _test_main_menu_saves_page() -> void:
	var home = load("res://home.tscn").instantiate()
	home.archive = archive
	home.net_archive = net_archive
	root.add_child(home)
	await process_frame
	check("主菜单停在主页", home.page, "main")
	check("主菜单有读取存档卡片", _has_label(home.page_root, "读取存档"), true)
	check("主菜单存档卡片显示份数", _has_label(home.page_root, "已存 1 份 · 单机续局 / 联机开房"), true)
	home._goto("saves")
	await process_frame
	check("存档页打开", home.page, "saves")
	var entries: Array = home._archive_entries()
	check("存档页列出本机档", entries.size(), 1)
	if entries.size() != 1:
		home.queue_free()
		await process_frame
		return
	check("本机档类型", str(entries[0].get("kind", "")), "local")
	check("本机档作品", str(entries[0].get("work", "")), WORK)
	check("本机档剧本", str(entries[0].get("scenario", "")), SCEN)
	check("本机档带回合数", int(entries[0].get("turn", 0)) >= 1, true)
	home._load_archive_entry(entries[0])
	await process_frame
	await process_frame
	check("点本机档直接续局进盘面", home.get_node_or_null("Main") != null, true)
	home.queue_free()
	await process_frame


## 空存档页：提示要指向右上 ≡ 菜单（不再提底栏）；份数与列表同源，损坏档两边都算「无档」。
func _test_saves_page_empty() -> void:
	var empty_archive = Archive.new()
	empty_archive.prefix = EMPTY_PREFIX
	var empty_net = NetArchive.new()
	empty_net.prefix = EMPTY_NET_PREFIX
	_remove_files(empty_archive.path_for(WORK, SCEN))
	_remove_files(empty_net.path_for(WORK, SCEN))
	var home = load("res://home.tscn").instantiate()
	home.archive = empty_archive
	home.net_archive = empty_net
	root.add_child(home)
	await process_frame
	check("无档时主菜单卡片写暂无存档", _has_label(home.page_root, "暂无存档 · 查看存档列表"), true)
	home._goto("saves")
	await process_frame
	check("无档时提示指向右上菜单",
		_has_label(home.page_root, "还没有存档：局内右上 ≡ 菜单点「存档」保存当前对局。"), true)
	check("无档时提示不再提底栏", _any_label_contains(home.page_root, "底栏"), false)
	# 放一个只有 32 字节摘要头的截断档：文件在但读不出记录，主菜单份数与存档页列表都得判「无档」。
	var path: String = empty_archive.path_for(WORK, SCEN)
	var stub := FileAccess.open(path, FileAccess.WRITE)
	if stub != null:
		stub.store_buffer("0123456789abcdef0123456789abcdef".to_utf8_buffer())
		stub.close()
	check("截断档 exists 为真", empty_archive.exists(WORK, SCEN), true)
	check("截断档读不出记录", empty_archive.info(WORK, SCEN).is_empty(), true)
	check("截断档不算份数", home._archive_entries().size(), 0)
	home._goto("main")
	await process_frame
	check("有截断档时主菜单仍写暂无存档", _has_label(home.page_root, "暂无存档 · 查看存档列表"), true)
	_remove_files(path)
	home.queue_free()
	await process_frame


func _test_net_archive_entry() -> void:
	var made: Dictionary = DirectMatchScript.create_host(NET_WORK, NET_SCEN, 23,
		{"a": "soviet", "b": "axis"}, 0, "a", "user://archive_ui_net_host", "")
	check("联机测试房开局", bool(made.get("ok", false)), true)
	if not bool(made.get("ok", false)):
		return
	var host = made.get("host")
	for i in 4:
		host.poll()
		await process_frame
	check("联机存档写入", net_archive.save_host(host.session), "")
	host.stop()

	var home = load("res://home.tscn").instantiate()
	home.archive = archive
	home.net_archive = net_archive
	home.net_direct_port = 0
	home.net_lan_host = "127.0.0.1"
	root.add_child(home)
	await process_frame
	home._goto("saves")
	await process_frame
	var entries: Array = home._archive_entries()
	var net_entry := {}
	for raw in entries:
		var e: Dictionary = raw
		if str(e.get("kind", "")) == "net":
			net_entry = e
			break
	check("存档页列出联机档", not net_entry.is_empty(), true)
	if net_entry.is_empty():
		home.queue_free()
		await process_frame
		return
	home._load_archive_entry(net_entry)
	await process_frame
	check("点联机档落到直连页", home.page, "net_direct")
	check("直连页选中存档作品", home.work_id, NET_WORK)
	check("直连页选中存档剧本", home.selected_scenario, NET_SCEN)
	check("直连页出现读取联机档按钮",
		home.find_child("DirectLoadArchive", true, false) != null, true)
	home.queue_free()
	await process_frame
