extends SceneTree

## 网页中继局断线恢复验收：客机/房主短暂切后台（超过服务端 8 秒在线窗口）
## 后必须能自动续上，不能把对局判死；空闲时也不能周期性补发整份 welcome。
##
## 需要本地先起一个中继服务：
##   PORT=8787 node web/relay_server.mjs
## 可用环境变量 SCS_RELAY_ORIGIN 覆盖地址（默认 http://127.0.0.1:8787）。

const DirectScript = preload("res://scripts/net/direct_match.gd")
const RelayClientScript = preload("res://scripts/net/relay_client.gd")


class CountingLink:
	extends RefCounted
	var inner
	var welcomes := 0
	var last_error: String:
		get:
			return inner.last_error
	var opened: bool:
		get:
			return inner.opened
	var peer_gone_ms: int:
		get:
			return inner.peer_gone_ms
		set(v):
			inner.peer_gone_ms = v
	func _init(tree_node):
		inner = RelayClientScript.new(tree_node)
	func connect_invite(invite, seat_id):
		return inner.connect_invite(invite, seat_id)
	func attach(s):
		return inner.attach(s)
	func detach(s):
		inner.detach(s)
	func send(s, msg):
		return inner.send(s, msg)
	func poll(s):
		var out = inner.poll(s)
		for m in out:
			if m is Dictionary and str(m.get("type", "")) == "welcome":
				welcomes += 1
		return out
	func is_open():
		return inner.is_open()
	func close():
		inner.close()


var pass_n := 0
var fail_n := 0
var made: Array = []


func _init() -> void:
	call_deferred("_run")


func check(label: String, got, want) -> void:
	if got == want:
		pass_n += 1
		print("PASS  ", label)
	else:
		fail_n += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _factory(tree_node: Node) -> CountingLink:
	var c := CountingLink.new(tree_node)
	made.append(c)
	return c


func _drive(host, guest, secs: float, guest_on: bool = true, host_on: bool = true) -> void:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(secs * 1000.0):
		var now := Time.get_ticks_msec()
		if host_on and host != null:
			host.poll()
			host.client.watchdog(now)
		if guest_on and guest != null:
			guest.poll()
			guest.client.watchdog(now)
		await process_frame


func _until(host, guest, cond: Callable, timeout_sec: float = 10.0) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(timeout_sec * 1000.0):
		await _drive(host, guest, 0.02)
		if bool(cond.call()):
			return true
	return false


func _to_guest_turn(host, guest) -> void:
	for i in 14:
		if str(host.session.state.active_side) == "axis":
			break
		host.client.last_result = {}
		host.submit("end_phase", {})
		await _drive(host, guest, 0.35)


func _new_match(tag: String) -> Array:
	var origin := "http://127.0.0.1:8787"
	var env_origin := OS.get_environment("SCS_RELAY_ORIGIN")
	if env_origin != "":
		origin = env_origin
	var dir := "user://net_matches_relay_resume_test"
	var mid := "m_%s_%d" % [tag, int(Time.get_ticks_msec())]
	var r: Dictionary = DirectScript.create_relay_host("rostov-41", "2.2", 23,
		{"a": "soviet", "b": "axis"}, "a", dir, mid, get_root(), origin)
	var host = r.get("host")
	var text: String = host.invite_text("b", "")
	made.clear()
	var jr: Dictionary = DirectScript.join_text(text, "", "", {},
		func(): return _factory(get_root()), get_root())
	return [host, jr.get("guest"), text]


func _run() -> void:
	# A. 客机暂停 10 秒（超过服务端 8 秒在线窗口）后恢复
	var m: Array = _new_match("pause")
	var host = m[0]
	var guest = m[1]
	await _until(host, guest, func(): return guest.status == "ready" and host.host.is_seat_online("b"), 8.0)
	await _to_guest_turn(host, guest)
	await _drive(host, guest, 10.0, false, true)
	check("客机暂停期间服务端报离线", bool(host.host._relay_guest_online), false)
	check("客机暂停期间房主席位保留", host.host.is_seat_online("b"), true)
	host.client.last_result = {}
	var hr: Dictionary = host.submit("end_phase", {})
	check("客机暂停期间房主不被 PAUSED", str(hr.get("code", "")) != "PAUSED", true)
	await _drive(host, guest, 3.0, true, true)
	check("客机恢复后仍 ready", guest.status, "ready")
	check("客机恢复后无入席错误", guest.client.last_error, "")
	check("房主重新看到客机在线", await _until(host, guest,
		func(): return bool(host.host._relay_guest_online), 5.0), true)
	guest.client.last_result = {}
	var before := int(host.client.seq)
	guest.submit("end_phase", {})
	check("客机恢复后操作同步", await _until(host, guest,
		func(): return int(host.client.seq) == before + 1 and int(guest.client.seq) == before + 1, 6.0), true)
	guest.stop()
	host.stop()
	await _drive(null, null, 0.1)

	# B. 房主暂停 10 秒后恢复，客机自动重连入席
	m = _new_match("hpause")
	host = m[0]
	guest = m[1]
	await _until(host, guest, func(): return guest.status == "ready" and host.host.is_seat_online("b"), 8.0)
	await _to_guest_turn(host, guest)
	if guest.link != null:
		guest.link.peer_gone_ms = 300
	host.host._relay_dead = true
	await _drive(host, guest, 10.0, true, false)
	check("房主暂停后客机进入重连", guest.status in ["reconnecting", "connecting", "joining"], true)
	check("客机提示房主离开", guest.error.contains("房主已离开"), true)
	host.host._relay_dead = false
	check("房主恢复后客机自动入席", await _until(host, guest,
		func(): return guest.status == "ready" and guest.error == "", 12.0), true)
	guest.client.last_error = ""
	guest.submit("end_phase", {})
	check("客机重连后操作同步", await _until(host, guest,
		func(): return int(host.client.seq) == int(guest.client.seq) and int(guest.client.seq) >= 1, 6.0), true)
	guest.stop()
	host.stop()
	await _drive(null, null, 0.1)

	# C. 空闲 12 秒不应周期性收到整份 welcome（旧 4 秒看门狗会触发 3 次）
	m = _new_match("idle")
	host = m[0]
	guest = m[1]
	await _until(host, guest, func(): return guest.status == "ready" and host.host.is_seat_online("b"), 8.0)
	var link = made[0]
	link.welcomes = 0
	await _drive(host, guest, 12.0, true, true)
	check("空闲 12 秒不补发整份 welcome", link.welcomes, 0)
	check("空闲期保持 ready", guest.status, "ready")
	guest.stop()
	host.stop()
	await _drive(null, null, 0.1)

	# D. 客机退出后凭续局凭证重入同一中继房
	m = _new_match("rejoin")
	host = m[0]
	guest = m[1]
	var invite_text: String = m[2]
	await _until(host, guest, func(): return guest.status == "ready" and host.host.is_seat_online("b"), 8.0)
	await _to_guest_turn(host, guest)
	var resume: String = str(guest.resume_token)
	guest.stop()
	await _drive(host, null, 1.0, false, true)
	check("客机退出后房主席位保留", host.host.is_seat_online("b"), true)
	made.clear()
	var jr2: Dictionary = DirectScript.join_text(invite_text, "", resume, {},
		func(): return _factory(get_root()), get_root())
	var guest2 = jr2.get("guest")
	check("续局客机创建", bool(jr2.get("ok", false)), true)
	check("续局客机入席就绪", await _until(host, guest2,
		func(): return guest2.status == "ready" and guest2.error == "", 8.0), true)
	guest2.client.last_result = {}
	var before2 := int(host.client.seq)
	guest2.submit("end_phase", {})
	check("续局后操作同步", await _until(host, guest2,
		func(): return int(host.client.seq) == before2 + 1 and int(guest2.client.seq) == before2 + 1, 6.0), true)
	guest2.stop()
	host.stop()
	await _drive(null, null, 0.1)

	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
