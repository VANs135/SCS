extends SceneTree

## 大厅看门狗：已经进过大堂（拿到 hello）之后 WS 断开，必须自动重连并回原席，
## 而不是像早先那样停在“已断开大厅”等玩家手点。首连阶段失败仍走首连配额。

var fails := 0
var client_script = load("res://scripts/net/lobby_client.gd")


func check(label: String, got, want) -> void:
	var ok: bool = got == want
	if ok:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _fake_client(err: String):
	var c = client_script.new()
	c.last_error = err
	return c


func _run() -> void:
	var home = load("res://home.tscn").instantiate()
	root.add_child(home)
	await process_frame

	# 1) 进过大堂后掉线：进重连配额、保席位、挂回房。
	home.page = "main"
	home.lobby_server_welcomed = true
	home.lobby_token = "tok-1"
	home.lobby_room_data = {"code": "ABC123", "state": "waiting", "rev": 3}
	home.lobby_client = _fake_client("连接被对端关闭")
	home._lobby_poll()
	check("掉线后进入自动重连", home.lobby_reconnect_wanted, true)
	check("掉线后保留席位凭证", home.lobby_token, "tok-1")
	check("掉线后挂上自动回房", home.lobby_rejoin_pending, true)
	check("掉线后关掉半成品连接", home.lobby_client, null)
	check("掉线后退避已排期", home.lobby_retry_at_ms > 0, true)
	check("重连计数从 1 起", home.lobby_reconnect_attempt, 1)
	check("掉线后房号仍留着", str(home.lobby_room_data.get("code", "")), "ABC123")

	# 2) 重连失败再次进配额：计数递增、退避加长但封顶。
	home.lobby_client = _fake_client("连接被对端关闭")
	home._lobby_poll()
	check("第二次重连计数", home.lobby_reconnect_attempt, 2)
	check("重连后仍挂回房", home.lobby_rejoin_pending, true)

	# 3) 重连配额用尽：停下并给明确提示，不再无限重连。
	home.lobby_server_welcomed = true
	home.lobby_reconnect_attempt = 200
	home.lobby_client = _fake_client("连接被对端关闭")
	home._lobby_poll()
	check("配额用尽后退出重连", home.lobby_reconnect_wanted, false)
	check("配额用尽后给出提示", home.lobby_server_status.begins_with("大厅："), true)

	# 4) 首连阶段（从没 welcomed 过）失败不许吃重连配额。
	home.lobby_reconnect_wanted = false
	home.lobby_reconnect_attempt = 0
	home.lobby_server_welcomed = false
	home.lobby_connect_auto_retry = false
	home.lobby_client = _fake_client("连接失败")
	home._lobby_poll()
	check("首连失败不进重连配额", home.lobby_reconnect_wanted, false)
	check("首连失败不动重连计数", home.lobby_reconnect_attempt, 0)

	# 5) 重连同样轮换入口：上游隧道重启会换域名，钉死原地址只会空打。
	home._lobby_load_default_server()
	var e_first: Dictionary = home._lobby_pick_entry(1)
	var e_second: Dictionary = home._lobby_pick_entry(4)
	check("主入口与备用入口不同",
		str(e_first.get("host", "")) != str(e_second.get("host", "")), true)

	print("")
	if fails == 0:
		print("ALL PASS")
	else:
		print("FAILS ", fails)
	quit(1 if fails > 0 else 0)
