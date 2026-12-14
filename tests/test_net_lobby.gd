extends SceneTree

## M3 大厅网络入口：TLS/WSS 握手、建房、公开列表、双席准备、开局编号。
## 进程内跑真实 TCP/TLS/WS，不启裁判进程。

const ServiceScript = preload("res://scripts/net/lobby_service.gd")
const NetScript = preload("res://scripts/net/lobby_net.gd")
const ClientScript = preload("res://scripts/net/lobby_client.gd")

var pass_n := 0
var fail_n := 0
var net = null
var a = null
var b = null
var got_a: Array = []
var got_b: Array = []
var starter_calls := 0
var starter_mode := "success"


func _init() -> void:
	call_deferred("_run")


func check(label: String, got, want) -> void:
	if got == want:
		pass_n += 1
		print("PASS  ", label)
	else:
		fail_n += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _drive(frames: int = 1) -> void:
	for i in frames:
		if net != null:
			net.poll()
		for pair in [[a, got_a], [b, got_b]]:
			var c = pair[0]
			if c != null:
				for msg in c.poll():
					(pair[1] as Array).append(msg)
		await process_frame


func _until(cond: Callable, timeout_sec: float = 8.0) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(timeout_sec * 1000.0):
		await _drive(1)
		if bool(cond.call()):
			return true
	return false


func _find(items: Array, req_id: String) -> Dictionary:
	for m in items:
		if str((m as Dictionary).get("reqId", "")) == req_id:
			return m
	return {}


func _run() -> void:
	var svc = ServiceScript.new()
	svc.now_fn = func(): return 100
	net = NetScript.new()
	net.starter = func(_started):
		starter_calls += 1
		if starter_mode == "fail":
			return {"ok": false, "error": "模拟裁判进程未起"}
		if starter_mode == "empty":
			return {"port": 1, "invites": {}}
		return {"port": 1, "invites": {"a": "invite-a", "b": "invite-b"}}
	var hr: Dictionary = net.start(svc, 0)
	check("大厅监听", bool(hr.get("ok", false)), true)
	check("大厅证书", str(net.cert_pem).begins_with("-----BEGIN CERTIFICATE-----"), true)
	var pem := str(net.cert_pem)

	a = ClientScript.new()
	check("甲连接", bool(a.open_lobby("127.0.0.1", int(net.port), pem).get("ok", false)), true)
	await _until(func(): return a.opened)
	var ha: String = a.hello()
	check("甲 hello", await _until(func(): return not _find(got_a, ha).is_empty()), true)
	var hres := _find(got_a, ha)
	check("hello 返回房间数组", (hres.get("rooms", []) is Array), true)
	check("hello 往返时间可读", a.last_rtt_ms >= 0, true)
	var pg: String = a.ping()
	check("ping 有回包", await _until(func(): return not _find(got_a, pg).is_empty()), true)
	check("ping 更新往返时间", a.last_rtt_ms >= 0, true)

	var cr: String = a.create_room("甲", "rostov-41", "2.2", "digest-A", "axis", "网厅局", true)
	check("建房有回包", await _until(func(): return not _find(got_a, cr).is_empty()), true)
	var cres := _find(got_a, cr)
	check("建房成功", bool(cres.get("ok", false)), true)
	var code := str((cres.get("room", {}) as Dictionary).get("code", ""))
	var host_token := str(cres.get("token", ""))

	var lr: String = a.list_rooms()
	check("列出房间", await _until(func(): return not _find(got_a, lr).is_empty()), true)
	check("列表有一间", (_find(got_a, lr).get("rooms", []) as Array).size(), 1)

	b = ClientScript.new()
	check("乙连接", bool(b.open_lobby("127.0.0.1", int(net.port), pem).get("ok", false)), true)
	await _until(func(): return b.opened)
	b.hello()
	await _drive(2)
	var jr: String = b.join_room(code, "乙", "", "digest-A")
	check("乙入席有回包", await _until(func(): return not _find(got_b, jr).is_empty()), true)
	var jres := _find(got_b, jr)
	check("乙入席成功", bool(jres.get("ok", false)), true)
	var guest_token := str(jres.get("token", ""))
	var rev := int((jres.get("room", {}) as Dictionary).get("rev", -1))
	check("入席 rev=2", rev, 2)

	var badrev: String = b.set_ready(guest_token, true, 1)
	check("旧 rev 准备被拒", await _until(func(): return not _find(got_b, badrev).is_empty()), true)
	check("旧 rev 错误码", str(_find(got_b, badrev).get("code", "")), "REV_MISMATCH")

	var r1: String = b.set_ready(guest_token, true, rev)
	var r2: String = a.set_ready(host_token, true, rev)
	await _until(func(): return not _find(got_b, r1).is_empty() and not _find(got_a, r2).is_empty())
	var st: String = a.start_match(host_token)
	check("开局有回包", await _until(func(): return not _find(got_a, st).is_empty()), true)
	var sres := _find(got_a, st)
	check("双准备开局", bool(sres.get("ok", false)), true)
	check("分配对局编号", str(sres.get("matchId", "")).begins_with("m_"), true)
	check("第一次开局拉起一次裁判", starter_calls, 1)
	var st2: String = a.start_match(host_token)
	check("重复开局有回包", await _until(func(): return not _find(got_a, st2).is_empty()), true)
	var sres2 := _find(got_a, st2)
	check("重复开局同编号", str(sres2.get("matchId", "")), str(sres.get("matchId", "")))
	check("重复开局标记", bool(sres2.get("duplicate", false)), true)
	check("重复开局不再拉起裁判", starter_calls, 1)

	# 裁判启动失败/无邀请时必须能回滚到等待室并重试。
	var aborted: Dictionary = svc.abort_start(host_token, str(sres.get("matchId", "")))
	check("开局可回滚", bool(aborted.get("ok", false)), true)
	check("回滚后房间回到等待", str((aborted.get("room", {}) as Dictionary).get("state", "")), "waiting")
	starter_mode = "fail"
	var fail_req: String = a.start_match(host_token)
	check("失败开局有回包", await _until(func(): return not _find(got_a, fail_req).is_empty()), true)
	var fres := _find(got_a, fail_req)
	check("失败开局不报成功", bool(fres.get("ok", false)), false)
	check("失败开局错误码", str(fres.get("code", "")), "START_FAILED")
	check("失败开局回滚房间", str((fres.get("room", {}) as Dictionary).get("state", "")), "waiting")
	starter_mode = "success"
	var retry_req: String = a.start_match(host_token)
	check("回滚后可重试开局", await _until(func(): return not _find(got_a, retry_req).is_empty()), true)
	var retry_res := _find(got_a, retry_req)
	check("重试重新拉起裁判", starter_calls, 3)
	check("重试产生新对局编号", bool(retry_res.get("ok", false)), true)
	check("重试编号不同于首局", str(retry_res.get("matchId", "")) != str(sres.get("matchId", "")), true)

	# 启动器返回空邀请也必须有明确失败，而不是把房间卡在 playing。
	var aborted2: Dictionary = svc.abort_start(host_token, str(retry_res.get("matchId", "")))
	check("第二局可回滚", bool(aborted2.get("ok", false)), true)
	starter_mode = "empty"
	var empty_req: String = a.start_match(host_token)
	check("空邀请有回包", await _until(func(): return not _find(got_a, empty_req).is_empty()), true)
	var eres := _find(got_a, empty_req)
	check("空邀请开局失败", bool(eres.get("ok", false)), false)
	check("空邀请错误码", str(eres.get("code", "")), "START_FAILED")
	check("空邀请回滚房间", str((eres.get("room", {}) as Dictionary).get("state", "")), "waiting")
	starter_mode = "success"

	var private_room: String = a.create_room("甲", "rostov-41", "2.3", "digest-A", "axis", "私房", false)
	await _until(func(): return not _find(got_a, private_room).is_empty())
	var pr := _find(got_a, private_room)
	var pcode := str((pr.get("room", {}) as Dictionary).get("code", ""))
	var lr2: String = a.list_rooms()
	await _until(func(): return not _find(got_a, lr2).is_empty())
	check("私房不进公开列表", (_find(got_a, lr2).get("rooms", []) as Array).size(), 1)
	var noinv: String = b.join_room(pcode, "乙")
	await _until(func(): return not _find(got_b, noinv).is_empty())
	check("私房无邀请被拒", str(_find(got_b, noinv).get("code", "")), "NEED_INVITE")

	# 大厅连接断开必须同步席位离线；否则房主会在客机离开后仍看到在线。
	var guest_peer = null
	for peer in net.peers:
		if str((peer as Dictionary).get("seatToken", "")) == guest_token:
			guest_peer = peer
	check("大厅连接绑定客席", guest_peer != null, true)
	if guest_peer != null:
		net._drop(guest_peer)
		await _drive(2)
		check("客席大厅断线后离线",
			bool((svc.get_by_code(code).get("seats", {}) as Dictionary).get("b", {}).get("online", true)),
			false)

	print("\n%d passed, %d failed" % [pass_n, fail_n])
	if net != null:
		net.stop()
	if a != null:
		a.close()
	if b != null:
		b.close()
	quit(0 if fail_n == 0 else 1)
