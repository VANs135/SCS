extends SceneTree

## 内置大厅多入口：主入口（Cloudflare 隧道）+ 备用入口（固定 IP 直连）的解析、轮换与判定。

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
	var a = load("res://home.tscn").instantiate()
	root.add_child(a)
	await process_frame

	check("主入口已载入", not a.lobby_default_server.is_empty(), true)
	check("主入口是隧道域名",
		str(a.lobby_default_server.get("host", "")).ends_with(".trycloudflare.com"), true)
	check("主入口端口 443", int(a.lobby_default_server.get("port", 0)), 443)
	check("主入口信任链非空",
		str(a.lobby_default_server.get("cert", "")).begins_with("-----BEGIN CERTIFICATE-----"), true)
	check("备用入口至少一条", a.lobby_default_fallbacks.size() >= 1, true)

	var fb: Dictionary = a.lobby_default_fallbacks[0]
	check("备用入口主机",
		str(fb.get("host", "")), "216-144-231-134.sslip.io")
	check("备用入口自带固定 PEM",
		str(fb.get("cert", "")).begins_with("-----BEGIN CERTIFICATE-----"), true)

	# 轮换：每条入口连打 3 次，之后换下一条，用尽回主入口。
	var per: int = a.LOBBY_ENTRY_ATTEMPTS_PER_ENTRY
	check("轮换粒度", per, 3)
	check("第1次走主入口",
		str(a._lobby_pick_entry(1).get("host", "")),
		str(a.lobby_default_server.get("host", "")))
	check("第3次仍走主入口",
		str(a._lobby_pick_entry(per).get("host", "")),
		str(a.lobby_default_server.get("host", "")))
	check("第4次轮到备用",
		str(a._lobby_pick_entry(per + 1).get("host", "")), str(fb.get("host", "")))
	check("主备用尽回主入口",
		str(a._lobby_pick_entry(per * 2 + 1).get("host", "")),
		str(a.lobby_default_server.get("host", "")))

	check("主入口属于内置入口",
		a._lobby_is_builtin_entry(str(a.lobby_default_server.get("host", "")), 443), true)
	check("备用入口属于内置入口",
		a._lobby_is_builtin_entry(str(fb.get("host", "")), int(fb.get("port", 443))), true)
	check("外部地址不属于内置入口",
		a._lobby_is_builtin_entry("192.0.2.10", 8443), false)

	# 空 PEM 的入口也要能解析：公有 CA 入口没有可固定的自签证书。
	var parsed: Dictionary = a._lobby_parse_server_entry(
		{"host": "example.invalid", "port": 443, "certPem": ""}, "探针")
	check("空证书入口可解析", parsed.is_empty(), false)
	check("空证书入口保留地址", str(parsed.get("host", "")), "example.invalid")
	check("空证书入口证书为空", str(parsed.get("cert", "")), "")
	check("缺地址入口被拒",
		a._lobby_parse_server_entry({"host": "", "port": 443}, "x").is_empty(), true)
	check("缺端口入口被拒",
		a._lobby_parse_server_entry({"host": "h", "port": 0}, "x").is_empty(), true)

	print("FAILS ", fails)
	quit(1 if fails > 0 else 0)
