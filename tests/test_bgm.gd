extends SceneTree
## BGM 回归：资源可加载、池归属、洗牌袋、音量映射、设置页滑条联动。

const BgmScript = preload("res://scripts/ui/bgm_player.gd")

var fails := 0
var checks := 0


func _ok(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		fails += 1
		print("  FAIL: ", msg)


func _init() -> void:
	print("== BGM ==")
	# --script 模式不建 autoload，这里只校验实例进树后静态入口能取到它。
	var autoload := root.get_node_or_null("Bgm")
	if autoload != null:
		_ok(BgmScript.instance == autoload, "autoload Bgm 实例可静态取到")
	_check_assets()
	_check_pools()
	_check_bag()
	_check_volume()
	_check_settings()
	_check_menu_slider()
	print("== %d checks, %d fail ==" % [checks, fails])
	quit(0 if fails == 0 else 1)


func _check_assets() -> void:
	var root_dir: String = BgmScript.ROOT
	for pool in ["menu", "axis", "allied", "soviet", "fj_axis", "ins_allied"]:
		var dir := DirAccess.open(root_dir + pool + "/")
		_ok(dir != null, "池目录存在: " + pool)
		if dir == null:
			continue
		var n := 0
		for raw in dir.get_files():
			var fn := str(raw)
			if fn.get_extension().to_lower() != "ogg":
				continue
			n += 1
			var path: String = root_dir + pool + "/" + fn
			var s: Resource = load(path)
			_ok(s is AudioStream and (s as AudioStream).get_length() > 1.0, "曲目可加载: " + path)
		_ok(n > 0, "池非空: " + pool)


func _check_pools() -> void:
	var cases := [
		["autumn-for-barbarossa", "axis", ["axis"]],
		["autumn-for-barbarossa", "soviet", ["soviet"]],
		["rostov-41", "axis", ["axis"]],
		["rostov-41", "soviet", ["soviet"]],
		["fallschirmjaeger", "axis", ["axis", "fj_axis"]],
		["fallschirmjaeger", "allied", ["allied"]],
		["it-never-snows", "german", ["axis"]],
		["it-never-snows", "allied", ["allied", "ins_allied"]],
		["fj", "axis", ["axis", "fj_axis"]],
		["ins", "allied", ["allied", "ins_allied"]],
		["it-never-snows", "", []],
	]
	for c in cases:
		var got: Array = BgmScript.resolve_pools(str(c[0]), str(c[1]))
		_ok(got == c[2], "池归属 %s/%s -> %s（实得 %s）" % [c[0], c[1], str(c[2]), str(got)])


func _check_bag() -> void:
	var p = BgmScript.new()
	root.add_child(p)
	p.muted = true
	p.set_pools(["axis", "fj_axis"])
	_ok(p.tracks.size() == 3, "FJ 德军池合并 3 首（实得 %d）" % p.tracks.size())
	# 两轮：每轮每首恰好一次，且换轮首曲不接刚播完的那首。
	var last_round_end := ""
	for round_i in 2:
		var got: Array = []
		for i in p.tracks.size():
			got.append(p.next_track())
		var uniq := {}
		for t in got:
			uniq[t] = true
		_ok(uniq.size() == p.tracks.size(), "第 %d 轮每首各一次" % (round_i + 1))
		if round_i == 1:
			_ok(str(got[0]) != last_round_end, "换轮首曲不重播刚播完的那首")
		last_round_end = str(got.back())
	_ok(p.current_track != "", "current_track 已记录")
	var before: String = str(p.current_track)
	p.set_pools(["axis", "fj_axis"])
	_ok(p.current_track == before, "同池切回不换曲")
	# 静态入口（app.gd / home.gd 走这几个）指向同一实例。
	BgmScript.instance = p
	BgmScript.menu()
	_ok(p.pools == ["menu"], "静态入口 menu() 切菜单池")
	BgmScript.context("fj", "axis")
	_ok(p.pools == ["axis", "fj_axis"], "静态入口 context() 按作品阵营切池")
	BgmScript.instance = null
	p.queue_free()


func _check_volume() -> void:
	var silent: float = BgmScript.SILENT_DB
	_ok(is_equal_approx(BgmScript.volume_to_db(0.0), silent), "0% 静音")
	_ok(absf(BgmScript.volume_to_db(100.0)) < 0.01, "100% 为 0dB")
	var mid: float = BgmScript.volume_to_db(50.0)
	_ok(mid < -5.0 and mid > -7.0, "50%% 约 -6dB（实得 %.2f）" % mid)


func _check_settings() -> void:
	var old_path := AppSettings.settings_path
	var old_vol := AppSettings.bgm_volume
	var old_style := AppSettings.fill_style
	AppSettings.settings_path = "user://test_bgm.cfg"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(AppSettings.settings_path))
	AppSettings.load_settings()
	_ok(AppSettings.bgm_volume == AppSettings.DEFAULT_BGM_VOLUME, "无配置文件时默认 70")
	AppSettings.set_bgm_volume(35.0)
	AppSettings.bgm_volume = 0
	AppSettings.load_settings()
	_ok(AppSettings.bgm_volume == 35, "音量写入后能读回（实得 %d）" % AppSettings.bgm_volume)
	AppSettings.set_bgm_volume(180.0)
	_ok(AppSettings.bgm_volume == 100, "音量超界被夹到 100")
	AppSettings.reset()
	_ok(AppSettings.bgm_volume == AppSettings.DEFAULT_BGM_VOLUME, "重置回默认音量")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(AppSettings.settings_path))
	AppSettings.settings_path = old_path
	AppSettings.bgm_volume = old_vol
	AppSettings.fill_style = old_style


func _check_menu_slider() -> void:
	var old_vol := AppSettings.bgm_volume
	var old_path := AppSettings.settings_path
	var tmp := "user://test_bgm_menu.cfg"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
	AppSettings.settings_path = tmp
	var home: Node = load("res://home.tscn").instantiate()
	# SceneTree 脚本模式里 add_child 不会立刻走 _ready，直接按设置页建一次界面。
	home.page = "settings"
	home._ready()
	var slider: Node = home.find_child("BgmVolumeSlider", true, false)
	_ok(slider != null, "设置页有音乐音量滑条")
	if slider != null:
		_ok(is_equal_approx(float(slider.max_value), 100.0), "滑条 0–100")
		_ok(is_equal_approx(float(slider.step), 5.0), "滑条步进 5")
		# 节点没进场景树时 Range 不派发 value_changed，这里直接按玩家拖动后的值触发。
		slider.value = 20.0
		slider.value_changed.emit(20.0)
		_ok(AppSettings.bgm_volume == 20, "拖动滑条写入设置（实得 %d）" % AppSettings.bgm_volume)
	AppSettings.bgm_volume = old_vol
	home.queue_free()
	AppSettings.settings_path = old_path
