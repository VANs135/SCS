extends SceneTree

## M3 裁判启动器：配置字段、存档目录、可用端口与落盘。

const Launcher = preload("res://scripts/net/match_launcher.gd")
const ServiceScript = preload("res://scripts/net/lobby_service.gd")

var pass_n := 0
var fail_n := 0


func check(label: String, got, want) -> void:
	if got == want:
		pass_n += 1
		print("PASS  ", label)
	else:
		fail_n += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	var svc = ServiceScript.new()
	var made: Dictionary = svc.create_room("甲", "rostov-41", "2.2", "digest-A",
		"axis", "启动器", true, 23)
	var joined: Dictionary = svc.join_room(str(made.room.code), "乙", "", "digest-A")
	svc.set_ready(str(made.get("token", "")), true, int(joined.room.rev))
	svc.set_ready(str(joined.get("token", "")), true, int(joined.room.rev))
	var started: Dictionary = svc.start_match(str(made.get("token", "")))
	check("先开局", bool(started.get("ok", false)), true)
	check("开局带种子", int(started.get("seed", 0)), 23)
	check("开局带两席阵营", str((started.get("seats", {}) as Dictionary).get("a", "")), "axis")
	check("开局带剧本", str(started.get("scenarioId", "")), "2.2")

	var port := Launcher.pick_port(7900)
	check("挑到可用端口", port > 0, true)
	var free := Launcher.pick_port(7900)
	check("空闲端口有效", free > 0, true)
	var blocker := TCPServer.new()
	var held := blocker.listen(free, "0.0.0.0")
	check("测试端口可被 0.0.0.0 占用", held == OK, true)
	var next := Launcher.pick_port(7900)
	check("跳过已被 0.0.0.0 占用的端口", next != free, true)
	blocker.stop()
	var cfg: Dictionary = Launcher.config_for(started, port,
		Launcher.save_dir("user://net_tests/lobby"), "user://net_tests/lobby/invite.json")
	check("配置带对局编号", str(cfg.get("matchId", "")), str(started.matchId))
	check("配置带端口", int(cfg.get("port", 0)), port)
	check("配置席位", str((cfg.get("seats", {}) as Dictionary).get("b", "")), "soviet")

	var path := "user://net_tests/launcher/match_config.json"
	check("配置落盘", Launcher.write_config(path, cfg), true)
	var f := FileAccess.open(path, FileAccess.READ)
	var back = JSON.parse_string(f.get_as_text()) if f != null else null
	if f != null:
		f.close()
	check("读回同一对局", str((back as Dictionary).get("matchId", "")), str(started.matchId))

	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
