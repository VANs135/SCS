extends SceneTree

## M3 大厅账本：房号、公开/私房、抢席、准备、开局编号与离席。
## 不启进程、不碰棋局；网络入口只把同一套结果转发给客户端。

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
	svc.now_fn = func(): return 0
	var made: Dictionary = svc.create_room("甲", "rostov-41", "2.2", "digest-A", "axis",
		"周五局", true)
	check("建房成功", bool(made.get("ok", false)), true)
	var host_room: Dictionary = made.room
	check("房号六位", str(host_room.code).length(), 6)
	check("房号保留前导零", str(host_room.code).begins_with("000"), true)
	check("房主席位", str(made.seat), "a")
	check("房主阵营", str(host_room.hostSide), "axis")
	check("对手阵营", str(host_room.guestSide), "soviet")

	var listed: Array = svc.list_rooms()
	check("公开房进列表", listed.size(), 1)
	check("列表不泄内容摘要", (listed[0] as Dictionary).has("contentDigest"), false)

	var joined: Dictionary = svc.join_room(str(host_room.code), "乙", "", "digest-A")
	check("对手入席", bool(joined.get("ok", false)), true)
	check("对手坐 b", str(joined.seat), "b")
	var guest_token := str(joined.get("token", ""))
	var host_token := str(made.get("token", ""))
	check("两席不同凭证", guest_token != host_token, true)

	var late: Dictionary = svc.join_room(str(host_room.code), "丙", "", "digest-A")
	check("第三人抢席被拒", str(late.get("code", "")), "ROOM_FULL")

	var bad_rev: Dictionary = svc.set_ready(guest_token, true, 1)
	check("旧 rev 不能准备", str(bad_rev.get("code", "")), "REV_MISMATCH")
	var rev := int((svc.get_by_code(str(host_room.code)) as Dictionary).rev)
	check("入席后 rev 前进", rev, 2)

	# 等待室换边：只有房主能提议；对手已入席时先登记提议，客席同意后才真正换边。
	check("客席先准备", bool(svc.set_ready(guest_token, true, rev).get("ok", false)), true)
	var guest_edit: Dictionary = svc.update_room(guest_token, {"hostSide": "soviet"}, rev)
	check("客席不能改配置", str(guest_edit.get("code", "")), "NOT_HOST")
	var stale_edit: Dictionary = svc.update_room(host_token, {"hostSide": "soviet"}, rev - 1)
	check("旧 rev 不能换边", str(stale_edit.get("code", "")), "REV_MISMATCH")
	var proposed: Dictionary = svc.update_room(host_token, {"hostSide": "soviet"}, rev)
	check("房主换边先成提议", bool(proposed.get("ok", false)), true)
	check("提议阶段房主仍执德", str((proposed.room as Dictionary).get("hostSide", "")), "axis")
	check("提议写入客席阵营", str((proposed.room.get("swapProposal", {}) as Dictionary).get("guestSide", "")), "axis")
	check("提议推进 rev", int((proposed.room as Dictionary).get("rev", 0)), 3)
	rev = int((proposed.room as Dictionary).get("rev", 0))
	var host_reply: Dictionary = svc.reply_side(host_token, true, rev)
	check("房主不能替客席同意", str(host_reply.get("code", "")), "NOT_GUEST")
	var accepted: Dictionary = svc.reply_side(guest_token, true, rev)
	check("客席同意换边", bool(accepted.get("ok", false)), true)
	check("换边后房主执苏", str((accepted.room as Dictionary).get("hostSide", "")), "soviet")
	check("换边后客席执德", str((accepted.room as Dictionary).get("guestSide", "")), "axis")
	check("换边后 A 席改苏", str((accepted.room.seats["a"] as Dictionary).get("side", "")), "soviet")
	check("换边后 B 席改德", str((accepted.room.seats["b"] as Dictionary).get("side", "")), "axis")
	check("换边清空准备", bool((accepted.room.seats["b"] as Dictionary).get("ready", true)), false)
	check("换边推进 rev", int((accepted.room as Dictionary).get("rev", 0)), 4)
	rev = int((accepted.room as Dictionary).get("rev", 0))

	# 客席拒绝：只撤销提议，不改变实际阵营。
	# 用“同值重配”夹带换边不能绕过客席同意。
	var re_proposed: Dictionary = svc.update_room(host_token,
		{"hostSide": "axis", "scenarioId": "2.2", "contentDigest": "digest-A"}, rev)
	check("同值重配换边仍先成提议", bool(re_proposed.get("ok", false)), true)
	check("同值重配不直接改阵营", str((re_proposed.room as Dictionary).get("hostSide", "")), "soviet")
	check("同值重配写入提议",
		str((re_proposed.room.get("swapProposal", {}) as Dictionary).get("hostSide", "")), "axis")
	check("拒绝前房主仍执苏", str((re_proposed.room as Dictionary).get("hostSide", "")), "soviet")
	check("再次提议推进 rev", int((re_proposed.room as Dictionary).get("rev", 0)), 5)
	check("换边提议未决不能开局", str(svc.start_match(host_token).get("code", "")), "SIDE_PENDING")
	rev = int((re_proposed.room as Dictionary).get("rev", 0))
	var rejected: Dictionary = svc.reply_side(guest_token, false, rev)
	check("客席拒绝换边", bool(rejected.get("ok", false)), true)
	check("拒绝后房主仍执苏", str((rejected.room as Dictionary).get("hostSide", "")), "soviet")
	check("拒绝后提议清空",
		(rejected.room.get("swapProposal", {}) as Dictionary).is_empty(), true)
	check("拒绝推进 rev", int((rejected.room as Dictionary).get("rev", 0)), 6)
	rev = int((rejected.room as Dictionary).get("rev", 0))

	# 等待室改剧本：房主提交新场景与对应内容摘要；两席改挂新摘要，
	# 旧 rev、客席越权和缺摘要都被拒，改动会清空准备并推进 rev。
	var guest_scen: Dictionary = svc.update_room(guest_token,
		{"scenarioId": "2.1", "contentDigest": "digest-B"}, rev)
	check("客席不能改剧本", str(guest_scen.get("code", "")), "NOT_HOST")
	var stale_scen: Dictionary = svc.update_room(host_token,
		{"scenarioId": "2.1", "contentDigest": "digest-B"}, rev - 1)
	check("旧 rev 不能改剧本", str(stale_scen.get("code", "")), "REV_MISMATCH")
	var bare_scen: Dictionary = svc.update_room(host_token, {"scenarioId": "2.1"}, rev)
	check("改剧本必须带内容摘要", str(bare_scen.get("code", "")), "BAD_CONFIG")
	var changed_scen: Dictionary = svc.update_room(host_token,
		{"scenarioId": "2.1", "contentDigest": "digest-B"}, rev)
	check("房主改剧本被接受", bool(changed_scen.get("ok", false)), true)
	check("剧本已改为 2.1", str((changed_scen.room as Dictionary).get("scenarioId", "")), "2.1")
	check("房间内容摘要已更新", str((changed_scen.room as Dictionary).get("contentDigest", "")), "digest-B")
	var changed_room: Dictionary = svc.rooms[str(host_room.roomId)]
	check("房主席内容摘要已更新", str((changed_room.seats["a"] as Dictionary).get("contentDigest", "")), "digest-B")
	check("客席摘要已更新", str((changed_room.seats["b"] as Dictionary).get("contentDigest", "")), "digest-B")
	check("改剧本后双席未准备", bool((changed_room.seats["a"] as Dictionary).get("ready", true)) \
		or bool((changed_room.seats["b"] as Dictionary).get("ready", true)), false)
	check("改剧本推进 rev", int((changed_room as Dictionary).get("rev", 0)), 7)
	rev = int((changed_room as Dictionary).get("rev", 0))

	# 等待室改作品：必须连同新剧本与摘要一起提交，不能只换作品留下旧剧本。
	var bare_work: Dictionary = svc.update_room(host_token, {"workId": "autumn-for-barbarossa"}, rev)
	check("改作品必须带剧本与摘要", str(bare_work.get("code", "")), "BAD_CONFIG")
	var changed_work: Dictionary = svc.update_room(host_token,
		{"workId": "autumn-for-barbarossa", "scenarioId": "5.0", "contentDigest": "digest-C"}, rev)
	check("房主改作品被接受", bool(changed_work.get("ok", false)), true)
	check("作品已改为 AFB", str((changed_work.room as Dictionary).get("workId", "")), "autumn-for-barbarossa")
	check("换作品后剧本为 5.0", str((changed_work.room as Dictionary).get("scenarioId", "")), "5.0")
	var work_room: Dictionary = svc.rooms[str(host_room.roomId)]
	check("换作品后房主席摘要更新", str((work_room.seats["a"] as Dictionary).get("contentDigest", "")), "digest-C")
	check("换作品后客席摘要更新", str((work_room.seats["b"] as Dictionary).get("contentDigest", "")), "digest-C")
	check("换作品清空准备", bool((work_room.seats["a"] as Dictionary).get("ready", true)) \
		or bool((work_room.seats["b"] as Dictionary).get("ready", true)), false)
	check("换作品推进 rev", int((work_room as Dictionary).get("rev", 0)), 8)
	rev = int((work_room as Dictionary).get("rev", 0))

	var early: Dictionary = svc.start_match(host_token)
	check("未双准备不能开局", str(early.get("code", "")), "NOT_READY")
	check("客席准备", bool(svc.set_ready(guest_token, true, rev).get("ok", false)), true)
	check("房主席准备", bool(svc.set_ready(host_token, true, rev).get("ok", false)), true)
	svc.set_online(guest_token, false)
	check("掉线不能开局", str(svc.start_match(host_token).get("code", "")), "OFFLINE")
	svc.set_online(guest_token, true)
	var started: Dictionary = svc.start_match(host_token)
	check("双准备开局", bool(started.get("ok", false)), true)
	check("分配对局编号", str(started.matchId).begins_with("m_"), true)
	var again: Dictionary = svc.start_match(host_token)
	check("重复开局同编号", str(again.matchId), str(started.matchId))
	check("重复开局标记", bool(again.get("duplicate", false)), true)
	check("开局后状态", str(svc.get_room(str(host_room.roomId)).state), "playing")
	check("开局后客席不能准备", bool(svc.set_ready(guest_token, false, rev).get("ok", false)), false)

	# 裁判拉起后，各席凭自己的凭证取自己的邀请；对手邀请不能串给房主。
	var attached: Dictionary = svc.attach_match(host_token, str(started.matchId),
		{"a": "SCS1:AAA", "b": "SCS1:BBB", "matchId": "ignored"}, 7900)
	check("房主登记裁判邀请", bool(attached.get("ok", false)), true)
	var hm: Dictionary = svc.match_for_seat(host_token)
	check("房主取到自己的邀请", str(hm.get("invite", "")), "SCS1:AAA")
	check("房主拿不到对手邀请", str(hm.get("invite", "")).contains("BBB"), false)
	check("大厅房号随对局返回", str(hm.get("matchId", "")), str(started.matchId))
	var gm: Dictionary = svc.match_for_seat(guest_token)
	check("客席取到自己的邀请", str(gm.get("invite", "")), "SCS1:BBB")
	var nonhost_attach: Dictionary = svc.attach_match(guest_token, str(started.matchId),
		{"a": "X", "b": "Y"}, 7900)
	check("客席不能登记邀请", str(nonhost_attach.get("code", "")), "NOT_HOST")
	var dumped: Dictionary = svc.export_state()
	var dumped_room: Dictionary = dumped.rooms[str(host_room.roomId)]
	check("账本不落裁判邀请", dumped_room.has("matchInvites"), false)

	var left: Dictionary = svc.leave_room(guest_token)
	check("开局后离席保留", bool(left.get("kept", false)), true)
	check("保留席位仍在线标记", bool(svc.get_room(str(host_room.roomId)).seats["b"].online), false)
	var host_left: Dictionary = svc.leave_room(host_token)
	check("开局后房主离席保留席位", bool(host_left.get("kept", false)), true)
	check("开局后房主离席不关房", str(svc.get_room(str(host_room.roomId)).state), "playing")

	# 私房：列表中不出现，凭一次性邀请才能进。
	var priv: Dictionary = svc.create_room("丁", "rostov-41", "2.2", "digest-A", "soviet",
		"私房", false)
	var priv_room: Dictionary = priv.room
	check("私房默认不进列表", svc.list_rooms().size(), 1)
	check("私房无邀请被拒", str(svc.join_room(str(priv_room.code), "戊").get("code", "")), "NEED_INVITE")
	var inv: Dictionary = svc.invite_for_host(str(priv.get("token", "")))
	check("房主生成邀请", bool(inv.get("ok", false)), true)
	var pj: Dictionary = svc.join_room(str(priv_room.code), "戊", str(inv.inviteToken), "digest-A")
	check("带邀请入私房", bool(pj.get("ok", false)), true)
	check("私房仍不进列表", svc.list_rooms().size(), 1)

	var mism: Dictionary = svc.create_room("己", "rostov-41", "2.2", "digest-A", "axis", "版本", true)
	var mr: Dictionary = mism.room
	var mj: Dictionary = svc.join_room(str(mr.code), "庚", "", "digest-B")
	check("内容不同不能入席", str(mj.get("code", "")), "PACK_MISMATCH")

	var empty_room: Dictionary = svc.create_room("辛", "rostov-41", "2.3", "digest-A", "axis", "空房", true)
	# 等待室房主离席 = 立即解散房间，不留无房主空壳。
	var empty_code := str((empty_room.room as Dictionary).code)
	var empty_left: Dictionary = svc.leave_room(str(empty_room.get("token", "")))
	check("等待室房主离席关房", bool(empty_left.get("closed", false)), true)
	check("等待室房主离席不再保留席位", bool(empty_left.get("kept", true)), false)
	check("等待室关房后状态为 closed", str(svc.get_room(str(empty_room.room.roomId)).state), "closed")
	check("等待室关房后房号立即释放", svc.get_by_code(empty_code).is_empty(), true)

	# 裁判租约：存活时保持 playing，进程消失后回等待室且保留席位与准备。
	var lease_host: Dictionary = svc.create_room("壬", "rostov-41", "2.2", "digest-A",
		"axis", "租约", true, 31)
	var lease_room: Dictionary = lease_host.room
	var lease_join: Dictionary = svc.join_room(str(lease_room.code), "癸", "", "digest-A")
	var lease_rev := int((lease_join.get("room", {}) as Dictionary).get("rev", 0))
	svc.set_ready(str(lease_host.get("token", "")), true, lease_rev)
	svc.set_ready(str(lease_join.get("token", "")), true, lease_rev)
	var lease_start: Dictionary = svc.start_match(str(lease_host.get("token", "")))
	var lease_attached: Dictionary = svc.attach_match(str(lease_host.get("token", "")),
		str(lease_start.get("matchId", "")),
		{"a": "SCS1:LEASE-A", "b": "SCS1:LEASE-B"}, 7901, 4242)
	check("租约登记成功", bool(lease_attached.get("ok", false)), true)
	check("公开房间不暴露 pid", svc.get_room(str(lease_room.roomId)).has("matchPid"), false)
	svc.is_pid_alive_fn = func(pid): return int(pid) == 4242
	var alive_scan: Dictionary = svc.refresh_leases()
	check("租约存活不改状态", int((alive_scan.get("changed", []) as Array).size()), 0)
	check("存活仍为 playing", str(svc.get_room(str(lease_room.roomId)).state), "playing")
	svc.is_pid_alive_fn = func(_pid): return false
	var dead_scan: Dictionary = svc.refresh_leases()
	check("租约失效产生变化", int((dead_scan.get("changed", []) as Array).size()), 1)
	var dead_room: Dictionary = svc.get_room(str(lease_room.roomId))
	check("租约失效回等待", str(dead_room.state), "waiting")
	check("租约失效有提示", str(dead_room.matchError) != "", true)
	check("租约失效清对局号", str(dead_room.matchId), "")
	check("租约失效保留席位准备", bool((dead_room.seats["a"] as Dictionary).get("ready", false)), true)
	check("租约失效房主离线", bool((dead_room.seats["a"] as Dictionary).get("online", true)), false)
	check("租约失效客席离线", bool((dead_room.seats["b"] as Dictionary).get("online", true)), false)
	check("租约失效不能直接重开", str(svc.start_match(str(lease_host.get("token", ""))).get("code", "")),
		"OFFLINE")
	svc.set_online(str(lease_host.get("token", "")), true)
	svc.set_online(str(lease_join.get("token", "")), true)
	var lease_retry: Dictionary = svc.start_match(str(lease_host.get("token", "")))
	check("两席重新在线后可重开", bool(lease_retry.get("ok", false)), true)

	# 大厅重启：账本导出/导入后房号、席位凭证仍可继续用。
	var idx := "user://net_tests/lobby_index.json"
	check("账本落盘", svc.save_to(idx), true)
	check("账本可覆盖写", svc.save_to(idx), true)
	var raw_index := FileAccess.get_file_as_string(idx)
	check("账本不存原席位凭证", raw_index.contains("\"token\":"), false)
	check("账本不存原续局凭证", raw_index.contains("\"resumeToken\":"), false)
	check("账本不存原邀请凭证", raw_index.contains("\"inviteToken\":"), false)
	var loaded_rooms: Dictionary = ServiceScript.load_from(idx)
	check("账本可读", loaded_rooms.has("rooms"), true)
	var svc2 = ServiceScript.new()
	svc2.import_state(loaded_rooms)
	check("重启后房号可查", str(svc2.get_by_code(str(host_room.code)).get("code", "")), str(host_room.code))
	check("重启后无租约旧局回等待",
		str(svc2.get_by_code(str(host_room.code)).get("state", "")), "waiting")
	check("重启旧局带提示",
		str(svc2.get_by_code(str(host_room.code)).get("matchError", "")) != "", true)
	var imported_room: Dictionary = svc2.get_by_code(str(host_room.code))
	check("重启后房主离线", bool((imported_room.seats["a"] as Dictionary).get("online", true)), false)
	check("重启后客席离线", bool((imported_room.seats["b"] as Dictionary).get("online", true)), false)
	check("重启旧局不能直接开局",
		str(svc2.start_match(host_token).get("code", "")), "OFFLINE")
	svc2.set_online(host_token, true)
	svc2.set_online(guest_token, true)
	check("重启后重新在线可开局",
		bool(svc2.start_match(host_token).get("ok", false)), true)

	# 大厅重启后旧局邀请：账本不存明文邀请，只存裁判邀请文件路径。
	# 裁判仍活着时，重建出来的服务从该文件重新挂回两席邀请。
	var reissue = ServiceScript.new()
	reissue.now_fn = func(): return 0
	var re_host: Dictionary = reissue.create_room("旧局主", "rostov-41", "2.2", "digest-B",
		"axis", "旧局", true, 32)
	var re_room: Dictionary = re_host.room
	var re_join: Dictionary = reissue.join_room(str(re_room.code), "旧局客", "", "digest-B")
	var re_rev := int((re_join.get("room", {}) as Dictionary).get("rev", 0))
	reissue.set_ready(str(re_host.get("token", "")), true, re_rev)
	reissue.set_ready(str(re_join.get("token", "")), true, re_rev)
	var re_start: Dictionary = reissue.start_match(str(re_host.get("token", "")))
	var re_path := "user://net_tests/lobby_reissue_invites.json"
	DirAccess.make_dir_recursive_absolute(re_path.get_base_dir())
	var rf := FileAccess.open(re_path, FileAccess.WRITE)
	rf.store_string(JSON.stringify({"a": "SCS1:REISSUE-A", "b": "SCS1:REISSUE-B",
		"matchId": str(re_start.matchId), "port": 7902}, "  "))
	rf.close()
	var re_attach: Dictionary = reissue.attach_match(str(re_host.get("token", "")),
		str(re_start.matchId), {"a": "SCS1:REISSUE-A", "b": "SCS1:REISSUE-B"},
		7902, 5555, re_path)
	check("旧局登记邀请文件路径", bool(re_attach.get("ok", false)), true)
	var re_export: Dictionary = reissue.export_state()
	check("旧局账本不写明文邀请", JSON.stringify(re_export).contains("REISSUE"), false)
	check("旧局账本保留邀请文件路径",
		str((re_export.rooms[str(re_room.roomId)] as Dictionary).get("matchInvitePath", "")), re_path)
	var re2 = ServiceScript.new()
	re2.is_pid_alive_fn = func(pid): return int(pid) == 5555
	check("存活租约导入成功", re2.import_state(re_export), true)
	check("存活旧局保持 playing", str(re2.get_by_code(str(re_room.code)).get("state", "")), "playing")
	check("存活旧局无明文邀请可读", JSON.stringify(re2.export_state()).contains("REISSUE"), false)
	var re_hm: Dictionary = re2.match_for_seat(str(re_host.get("token", "")))
	check("重启后房主重取旧邀请", str(re_hm.get("invite", "")), "SCS1:REISSUE-A")
	check("重启后客席重取旧邀请",
		str(re2.match_for_seat(str(re_join.get("token", ""))).get("invite", "")), "SCS1:REISSUE-B")
	check("重启后邀请端口恢复", int(re_hm.get("port", 0)), 7902)
	var re3 = ServiceScript.new()
	re3.is_pid_alive_fn = func(_pid): return false
	re3.import_state(re_export)
	check("裁判已退出旧局回等待", str(re3.get_by_code(str(re_room.code)).get("state", "")), "waiting")

	var priv_rev := int((svc.get_by_code(str(priv_room.code)) as Dictionary).rev)
	check("重启后原席位凭证可用",
		bool(svc2.set_ready(str(pj.get("token", "")), true, priv_rev).get("ok", false)), true)
	check("重启后房主可重发私房邀请",
		bool(svc2.invite_for_host(str(priv.get("token", ""))).get("ok", false)), true)

	# 取消换边提议：只撤提议，不应把双方已准备状态清掉。
	var cancel_host: Dictionary = svc.create_room("取消主", "rostov-41", "2.2", "digest-A",
		"axis", "取消提议", true)
	var cancel_token := str(cancel_host.get("token", ""))
	var cancel_code := str((cancel_host.room as Dictionary).get("code", ""))
	var cancel_join: Dictionary = svc.join_room(cancel_code, "取消客", "", "digest-A")
	var cancel_guest := str(cancel_join.get("token", ""))
	var cancel_rev := int((cancel_join.get("room", {}) as Dictionary).get("rev", 0))
	svc.set_ready(cancel_token, true, cancel_rev)
	svc.set_ready(cancel_guest, true, cancel_rev)
	var cancel_prop: Dictionary = svc.update_room(cancel_token, {"hostSide": "soviet"}, cancel_rev)
	check("取消测试先成提议", bool(cancel_prop.get("ok", false)), true)
	cancel_rev = int((cancel_prop.room as Dictionary).get("rev", 0))
	var cancel_done: Dictionary = svc.update_room(cancel_token, {"hostSide": "axis"}, cancel_rev)
	check("取消提议成功", bool(cancel_done.get("ok", false)), true)
	check("取消后仍执德", str((cancel_done.room as Dictionary).get("hostSide", "")), "axis")
	check("取消后提议清空",
		(cancel_done.room.get("swapProposal", {}) as Dictionary).is_empty(), true)
	check("取消不清房主准备",
		bool((cancel_done.room.seats["a"] as Dictionary).get("ready", false)), true)
	check("取消不清客席准备",
		bool((cancel_done.room.seats["b"] as Dictionary).get("ready", false)), true)

	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
