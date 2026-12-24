extends RefCounted

## 大厅开局的单局裁判启动器：只生成配置、挑端口、拉起 match_main.gd。
## 大厅本身不装配 GameState；作品/席位/种子原样写进配置，由裁判进程负责。

const StoreScript = preload("res://scripts/net/match_store.gd")


static func config_for(start: Dictionary, port: int, save_dir: String,
		invite_path: String, invite_host: String = "127.0.0.1",
		extra: Dictionary = {}) -> Dictionary:
	var cfg := {
		"workId": str(start.get("workId", "")),
		"scenarioId": str(start.get("scenarioId", "")),
		"seed": int(start.get("seed", 0)),
		"matchId": str(start.get("matchId", "")),
		"port": port,
		"seats": (start.get("seats", {}) as Dictionary).duplicate(),
		"aiSides": (start.get("aiSides", {}) as Dictionary).duplicate(),
		"inviteHost": invite_host,
		"saveDir": save_dir,
		"invitePath": invite_path,
	}
	cfg.merge(extra, true)
	return cfg


static func write_config(path: String, cfg: Dictionary) -> bool:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(cfg, "  "))
	f.close()
	return true


## 从 base 起找第一个能监听的端口；找到后立刻释放，交给裁判进程。
## 探针必须绑 0.0.0.0，与 DirectHost 的监听地址一致；只探 127.0.0.1 会在
## Windows 上漏掉已被 0.0.0.0 占用的端口，第二局裁判随后会 bind 失败。
static func pick_port(base: int = 7800, tries: int = 64) -> int:
	for i in tries:
		var p := base + i
		var probe := TCPServer.new()
		if probe.listen(p, "0.0.0.0") == OK:
			probe.stop()
			return p
		probe.stop()
	return 0


static func spawn(engine_path: String, project_path: String, config_path: String) -> int:
	if engine_path == "" or config_path == "":
		return -1
	var args := ["--headless"]
	if project_path != "":
		args.append_array(["--path", project_path])
	args.append_array(["--script", "res://server/match_main.gd", "--",
		"--config=" + config_path])
	return OS.create_process(engine_path, args)


## 默认存档目录：大厅与直连共用 MatchSession 的格式，只是按 matchId 分目录。
static func save_dir(base: String) -> String:
	return base.path_join("matches")
