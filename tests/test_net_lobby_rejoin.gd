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
	check("离席保留席位", bool(left.get("kept", false)), true)
	check("离席后客席仍在", (room.seats["b"] as Dictionary).is_empty(), false)
	check("离席后客席离线", bool((room.seats["b"] as Dictionary).get("online", true)), false)
	var back: Dictionary = svc.rejoin_room(guest_token)
	check("凭原凭证回到原席", bool(back.get("ok", false)), true)
	check("回房坐回客席", str(back.get("seat", "")), "b")
	check("回房后在线", bool((room.seats["b"] as Dictionary).get("online", false)), true)
	var again: Dictionary = svc.rejoin_room(guest_token)
	check("同一凭证可重复回房", bool(again.get("ok", false)), true)

	# 席位被清掉后原凭证不能再回：必须重新加入。
	svc.kick_guest(host_token)
	var stale: Dictionary = svc.rejoin_room(guest_token)
	check("清席后原凭证失效", bool(stale.get("ok", false)), false)
	check("失效错误码", str(stale.get("code", "")), "NOT_JOINED")
	var again2: Dictionary = svc.join_room(code, "乙")
	check("同一房号可再进", bool(again2.get("ok", false)), true)
	check("再进坐回客席", str(again2.seat), "b")
	check("再进不是顶替", bool(again2.get("tookOver", false)), false)

	# 对手直接退游戏/掉线：席位还在但离线，后来者应能接管，否则房号永久卡满。
	room.seats["b"]["online"] = false
	var take: Dictionary = svc.join_room(code, "丙")
	check("离线客席可顶替", bool(take.get("ok", false)), true)
	check("顶替坐客席", str(take.seat), "b")
	check("结果标记顶替", bool(take.get("tookOver", false)), true)
	check("顶替换新凭证", str(take.get("token", "")) != str(again2.get("token", "")), true)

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

	# 僵尸房回收：两席都离线且最后一个离开的人已走够时间，才关房并释放房号。
	room.seats["a"]["online"] = false
	room.seats["b"]["online"] = false
	room.seats["a"]["leftAt"] = 1000
	room.seats["b"]["leftAt"] = 1000
	room.updatedAt = 1000
	var clock := [1089]
	svc.now_fn = func(): return clock[0]
	var too_soon: Dictionary = svc.expire_idle(90, 3600)
	check("空房未到时限不回收", (too_soon.get("closed", []) as Array).size(), 0)
	clock[0] = 1601
	var swept: Dictionary = svc.expire_idle(600, 3600)
	check("到时限回收空房", (swept.get("closed", []) as Array).size(), 1)
	check("回收后房间关闭", str(room.state), "closed")
	check("回收后房号释放", svc.by_code.has(code), false)
	check("回收后凭房号找不到", svc.get_by_code(code).is_empty(), true)

	# 等待室房主离开 = 立即解散房间：不留无房主空壳，房号马上释放。
	var clock2 := [5000]
	var svc2 = ServiceScript.new()
	svc2.now_fn = func(): return clock2[0]
	var made2: Dictionary = svc2.create_room("甲", "autumn-for-barbarossa", "5.0", "dig",
		"soviet", "房主离房关房", true)
	var rid2 := str((made2.room as Dictionary).roomId)
	var code2 := str((made2.room as Dictionary).code)
	var room2: Dictionary = svc2.rooms[rid2]
	var host_token2 := str(made2.get("token", ""))
	var guest_join2: Dictionary = svc2.join_room(code2, "乙")
	var guest_token2 := str(guest_join2.get("token", ""))
	check("关房用例客席已入席", bool(guest_join2.get("ok", false)), true)
	var closed_left: Dictionary = svc2.leave_room(host_token2)
	check("等待室房主离房即关房", bool(closed_left.get("closed", false)), true)
	check("房主离房不再保留席位", bool(closed_left.get("kept", true)), false)
	check("关房后房间状态为 closed", str(room2.state), "closed")
	check("关房后房号立即释放", svc2.by_code.has(code2), false)
	check("关房后公开列表不再显示", svc2.list_rooms().size(), 0)
	check("关房后房主凭证不能回房", str(svc2.rejoin_room(host_token2).get("code", "")),
		"ROOM_CLOSED")
	check("关房后客席凭证也不能回房", str(svc2.rejoin_room(guest_token2).get("code", "")),
		"ROOM_CLOSED")
	check("关房后新房号加入报房号不存在", str(svc2.join_room(code2, "丙").get("code", "")),
		"NO_ROOM")
	clock2[0] = 5091
	check("已关房不会再次被回收", (svc2.expire_idle().get("closed", []) as Array).size(), 0)

	print("%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
