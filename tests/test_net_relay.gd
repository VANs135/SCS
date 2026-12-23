extends SceneTree

## 网页中继联机验收：站点只转发 JSON 文本，房主浏览器裁定；
## 传输层接口与桌面直连一致，ClientSession / DirectHost 协议不改。
##
## 需要本地先起一个中继服务：
##   PORT=8787 node web/relay_server.mjs
## 可用环境变量 SCS_RELAY_ORIGIN 覆盖地址（默认 http://127.0.0.1:8787）。

const DirectScript = preload("res://scripts/net/direct_match.gd")

var pass_n := 0
var fail_n := 0
var host = null
var guest = null
var origin := "http://127.0.0.1:8787"


func _init() -> void:
	call_deferred("_run")


func check(label: String, got, want) -> void:
	if got == want:
		pass_n += 1
		print("PASS  ", label)
	else:
		fail_n += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _drive(n: int = 1) -> void:
	for i in n:
		if host != null:
			host.poll()
		if guest != null:
			guest.poll()
		await process_frame


func _until(cond: Callable, timeout_sec: float = 10.0) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < int(timeout_sec * 1000.0):
		await _drive(1)
		if bool(cond.call()):
			return true
	return false


func _run() -> void:
	var env_origin := OS.get_environment("SCS_RELAY_ORIGIN")
	if env_origin != "":
		origin = env_origin
	var dir := "user://net_matches_relay_test"
	var mid := "m_relay_%d" % int(Time.get_ticks_msec())
	var r: Dictionary = DirectScript.create_relay_host("rostov-41", "2.2", 23,
		{"a": "soviet", "b": "axis"}, "a", dir, mid, get_root(), origin)
	check("中继开房", bool(r.get("ok", false)), true)
	if not bool(r.get("ok", false)):
		print("  ", r.get("error", ""))
		_finish()
		return
	host = r.get("host")
	check("房主席位", str(r.get("side", "")), "soviet")
	check("房主客户端已入席", int(host.client.seq), 0)

	var text: String = host.invite_text("b", "")
	check("邀请带前缀", text.begins_with("SCS1:"), true)
	var inv: Dictionary = DirectScript.decode_invite(text)
	check("邀请类型", str(inv.get("kind", "")), "scs-direct-invite")
	check("邀请席位", str(inv.get("seat", "")), "b")
	check("邀请带中继房间", str(inv.get("room", "")) != "", true)
	check("邀请带中继地址", str(inv.get("relayOrigin", "")), origin)

	var jr: Dictionary = DirectScript.join_text(text, "", "", {}, Callable(), get_root())
	check("客机开始加入", bool(jr.get("ok", false)), true)
	guest = jr.get("guest")
	var ready := await _until(func(): return guest.status == "ready" and int(host.client.seq) == 0)
	check("客机就绪", ready, true)
	check("客机席位", str(guest.client.side), "axis")
	check("客机序号", int(guest.client.seq), 0)
	check("欢迎下发续局凭证", guest.resume_token != "", true)
	check("房主看到对手在线", host.host.is_seat_online("b"), true)

	# 长轮询：空闲时双方各挂起一条轮询请求，消息到达由站点立即唤醒；桌面端开启 gzip 解压。
	await _drive(6)
	check("房主长轮询保持挂起", bool(host.host._relay_polling), true)
	check("客机长轮询保持挂起", bool(guest.link._polling), true)
	check("桌面中继开启 gzip 解压", bool(guest.link._poll_http.accept_gzip), true)

	# 同席位续局重连：第二次 HELLO 到达时中继伪连接不能被自身关闭，welcome 必须照常下发。
	var again: Dictionary = DirectScript.join_text(text, "", guest.resume_token, {}, Callable(), get_root())
	check("客机续局重连开始", bool(again.get("ok", false)), true)
	var guest2 = again.get("guest")
	var ready2 := false
	var t2 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t2 < 6000 and guest2 != null:
		host.poll()
		guest.poll()
		guest2.poll()
		await process_frame
		if guest2.status == "ready":
			ready2 = true
			break
	check("同席位重复 HELLO 仍能入席", ready2, true)
	if guest2 != null:
		guest2.stop()

	# 错误的中继凭证：中继回 403，客机门面必须进入错误态并给出原因。
	var bad_inv: Dictionary = inv.duplicate(true)
	bad_inv["relayKey"] = "wrongkey000000000000"
	var bad_text := "SCS1:" + Marshalls.utf8_to_base64(JSON.stringify(bad_inv))
	var bad_join: Dictionary = DirectScript.join_text(bad_text, "", "", {}, Callable(), get_root())
	var bad = bad_join.get("guest")
	var bad_error := false
	var bad_t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - bad_t0 < 6000 and bad != null:
		if host != null:
			host.poll()
		bad.poll()
		if bad.status == "error":
			bad_error = true
			break
		await process_frame
	check("错误凭证进入错误态", bad_error, true)
	if bad != null:
		bad.stop()

	host.client.last_result = {}
	host.submit("end_phase", {})
	var advanced := await _until(func(): return int(host.client.seq) == 1 and int(guest.client.seq) == 1)
	check("房主操作经裁判", int(host.client.seq), 1)
	check("客机同步", advanced, true)
	check("客机仍固定德军视角", str(guest.client.side), "axis")

	# 客机提交也要经中继回到房主裁定，并同步回本席（只在轮到客机行动时验证）。
	if str(host.session.state.active_side) == "axis":
		host.client.last_result = {}
		guest.client.last_result = {}
		guest.submit("end_phase", {})
		var guest_ok := await _until(func(): return int(host.client.seq) == 2 and int(guest.client.seq) == 2)
		check("客机操作经中继到房主", guest_ok, true)
	else:
		print("SKIP  客机 end_phase（当前行动方为 ", str(host.session.state.active_side), "）")

	# 房主突然不再轮询（如切后台/直接关页，没有 /relay/close）：客机应按离线时长判定房主离开，
	# 不能因为服务端状态不变时回 204 就永远数不到离线次数；网页中继局允许带续局凭证自动重连。
	if guest.link != null:
		guest.link.peer_gone_ms = 300
	host.host._relay_dead = true
	var host_gone := await _until(func(): return guest.status in ["reconnecting", "connecting", "joining", "error"], 14.0)
	check("房主停止轮询后客机检测到房主离开", host_gone, true)
	check("客机提示房主已离开", guest.error.contains("房主已离开"), true)

	guest.stop()
	host.stop()
	await _drive(2)
	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)


func _finish() -> void:
	if guest != null:
		guest.stop()
	if host != null:
		host.stop()
	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
