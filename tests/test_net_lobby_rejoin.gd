extends SceneTree

## 离房后可重进：正常离席、离线客席顶替、在线客席不抢、房主清席、僵尸房回收。
## 只跑大厅账本，不启进程也不碰棋局。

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
	svc.now_fn = func(): return 1000

	var made: Dictionary = svc.create_room("甲", "autumn-for-barbarossa", "5.0", "dig",
		"soviet", "重进测试", true)
	var code := str((made.room as Dictionary).code)
	var host_token := str(made.get("token", ""))
	var joined: Dictionary = svc.join_room(code, "乙")
	check("对手入席", bool(joined.get("ok", false)), true)
	var guest_token := str(joined.get("token", ""))

	var rid := ""
	for k in svc.rooms.keys():
		rid = str(k)
	var room: Dictionary = svc.rooms[rid]

	var left: Dictionary = svc.leave_room(guest_token)
	check("对手离席成功", bool(left.get("ok", false)), true)
	check("离席不保留席位", bool(left.get("kept", false)), false)
	check("客席已空", (room.seats["b"] as Dictionary).is_empty(), true)
	var again: Dictionary = svc.join_room(code, "乙")
	check("同一房号可再进", bool(again.get("ok", false)), true)
	check("再进坐回客席", str(again.seat), "b")
	check("再进不是顶替", bool(again.get("tookOver", false)), false)

	# 对手直接退游戏/掉线：席位还在但离线，后来者应能接管，否则房号永久卡满。
	room.seats["b"]["online"] = false
	var take: Dictionary = svc.join_room(code, "丙")
	check("离线客席可顶替", bool(take.get("ok", false)), true)
	check("顶替坐客席", str(take.seat), "b")
	check("结果标记顶替", bool(take.get("tookOver", false)), true)
	check("顶替换新凭证", str(take.get("token", "")) != str(again.get("token", "")), true)

	# 对手还在线时不许抢席。
	room.seats["b"]["online"] = true
	var denied: Dictionary = svc.join_room(code, "丁")
	check("在线客席不可抢", bool(denied.get("ok", false)), false)
	check("满房错误码", str(denied.get("code", "")), "ROOM_FULL")

	# 房主清客席：对手换机或卡死时不用重开房。
	var kick: Dictionary = svc.kick_guest(host_token)
	check("房主清客席", bool(kick.get("ok", false)), true)
	check("清席后客席为空", (room.seats["b"] as Dictionary).is_empty(), true)
	var after_kick: Dictionary = svc.join_room(code, "戊")
	check("清席后新人可进", bool(after_kick.get("ok", false)), true)
	var kick_by_guest: Dictionary = svc.kick_guest(str(after_kick.get("token", "")))
	check("客席不能清人", bool(kick_by_guest.get("ok", false)), false)
	check("客席清人错误码", str(kick_by_guest.get("code", "")), "NOT_HOST")
	check("房主席仍在", (room.seats["a"] as Dictionary).is_empty(), false)

	# 僵尸房回收：两席都离线且静默超时后关房并释放房号。
	room.seats["a"]["online"] = false
	room.seats["b"]["online"] = false
	room.updatedAt = 1000
	svc.now_fn = func(): return 2000
	var swept: Dictionary = svc.expire_idle(600, 3600)
	check("回收僵尸房", (swept.get("closed", []) as Array).size(), 1)
	check("回收后房间关闭", str(room.state), "closed")
	check("回收后房号释放", svc.by_code.has(code), false)
	check("回收后凭房号找不到", svc.get_by_code(code).is_empty(), true)

	print("%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
