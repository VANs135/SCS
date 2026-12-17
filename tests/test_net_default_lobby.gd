extends SceneTree

## 联机大厅“连接服务器”：内置默认公网大厅配置 + 一键自动连接并进入服务器大厅。

const ServiceScript = preload("res://scripts/net/lobby_service.gd")
const NetScript = preload("res://scripts/net/lobby_net.gd")

var fails := 0


class FakeLobbyClient:
	var opened := false
	var last_error := ""
	var last_rtt_ms := -1

	func poll() -> Array:
		return []

	func close() -> void:
		opened = false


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
	check("已载入内置默认大厅", not a.lobby_default_server.is_empty(), true)
	# 主入口走 Cloudflare 隧道（公网可达），证书用公有 CA 链；备用入口才是固定 IP 直连。
	check("默认大厅地址为隧道域名",
		a.lobby_server_host.ends_with(".trycloudflare.com"), true)
	check("默认大厅端口 443", a.lobby_server_port, "443")
	check("默认大厅带信任链 PEM", a.lobby_server_cert.begins_with("-----BEGIN CERTIFICATE-----"), true)
	check("内置备用入口为固定 IP 直连", a.lobby_default_fallbacks.size() >= 1, true)
	check("备用入口主机为 sslip 域名",
		str((a.lobby_default_fallbacks[0] as Dictionary).get("host", "")),
		"216-144-231-134.sslip.io")

	# 先起本地测试大厅，再把“内置官方大厅”替换成本地地址，验证进入统一联机大厅即自动连接。
	var svc = ServiceScript.new()
	var net = NetScript.new()
	var started: Dictionary = net.start(svc, 0)
	check("本地测试大厅启动", bool(started.get("ok", false)), true)
	if not bool(started.get("ok", false)):
		quit(1)
		return
	var port := int(started.get("port", 0))
	var cert := str(started.get("certPem", ""))
	a.lobby_default_server = {"name": "测试官方大厅", "host": "127.0.0.1",
		"port": port, "cert": cert, "cn": "SCS Lobby"}
	# 备用入口是真实公网地址，测试里清掉，避免轮换时连出去。
	a.lobby_default_fallbacks = []

	a._goto("lobby")
	await process_frame
	check("进入合并后的联机大厅页", a.page, "lobby")
	check("大厅页显示重连/刷新按钮",
		a.find_child("LobbyReconnectBtn", true, false) != null, true)
	var addr_label := a.find_child("LobbyServerAddress", true, false) as Label
	check("服务器地址自动填写", addr_label != null and addr_label.text == "127.0.0.1:%d" % port, true)
	check("大厅页不再有手工证书输入",
		a.page_root.find_children("*", "TextEdit", true, false).is_empty(), true)
	check("进入大厅即自动开始连接", a.lobby_client != null, true)
	check("开始连接后恢复process轮询", a.is_processing(), true)
	for i in 180:
		net.poll()
		await process_frame
		if a.lobby_client != null and a.lobby_server_welcomed \
				and a.lobby_server_status.begins_with("公开房"):
			break
	check("自动完成 TLS/WSS 连接",
		bool(a.lobby_client.opened if a.lobby_client != null else false), true)
	check("自动 hello 并取得公开房列表", a.lobby_server_status.begins_with("公开房"), true)

	var first_client = a.lobby_client
	a.lobby_connect_ms = 12345
	a._lobby_connect_default()
	check("已连接时重复进入/刷新不重建连接", is_same(a.lobby_client, first_client), true)
	check("重复进入不复位连接状态", a.lobby_connect_ms, 12345)

	# 旧 net_server 页名保留为兼容别名，渲染同一统一大厅页面。
	a._goto("net_server")
	await process_frame
	check("net_server 兼容别名渲染统一大厅",
		a.find_child("LobbyReconnectBtn", true, false) != null, true)
	a._goto("lobby")

	a._lobby_disconnect()
	check("断开后清空客户端", a.lobby_client == null, true)
	a._lobby_reconnect_default()
	check("重新连接重新创建客户端", a.lobby_client != null, true)
	for i in 180:
		net.poll()
		await process_frame
		if a.lobby_server_welcomed and a.lobby_server_status.begins_with("公开房"):
			break
	check("重新连接后恢复大厅", a.lobby_server_welcomed, true)
	a._lobby_disconnect()

	# 模拟首次握手断线：默认连接应自动重试并重建客户端。
	a.lobby_connect_auto_retry = true
	a.lobby_connect_attempt = 1
	var fake = FakeLobbyClient.new()
	fake.last_error = "模拟断线"
	a.lobby_client = fake
	a._lobby_poll()
	check("连接中断自动重试第2次", a.lobby_connect_attempt, 2)
	check("重试后创建新客户端", is_same(a.lobby_client, fake), false)
	check("重试状态显示尝试次数",
		a.lobby_server_status.contains("第 2/%d 次尝试" % a.LOBBY_CONNECT_MAX_ATTEMPTS), true)
	# 重试是退避后重开的（首轮间隔 700ms×次数），必须等真实时间过去，不能只数帧。
	for i in 240:
		net.poll()
		await create_timer(0.05).timeout
		if a.lobby_server_welcomed and a.lobby_server_status.begins_with("公开房"):
			break
	check("自动重试后连接成功", a.lobby_server_welcomed, true)
	check("连接成功后清理重试状态", a.lobby_connect_auto_retry, false)
	a._lobby_disconnect()
	net.stop()
	print("FAILS ", fails)
	quit(1 if fails > 0 else 0)