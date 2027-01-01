extends SceneTree

## 联机存档回归（SCS）：
## - 联机存档只保存对局局面，不保存席位/玩家归属/AI 方/房间号/回执/阶段锁；
## - 读联机档时按当前房间重新分配席位与 AI 方，新对局号与新邀请可换不同玩家继续；
## - 读档后新玩家仍可正常移动、撤回（联机撤回只给当前行动方）；
## - 支持多人 PVE 配置（同方多席 + AI 方），缺方/席位与 AI 冲突会明确拒绝；
## - 房主局内菜单可存档，客机菜单不出现存档；损坏主档时回退 .bak 且校验版本/清单。

const DirectMatchScript = preload("res://scripts/net/direct_match.gd")
const ArchiveScript = preload("res://scripts/net/net_archive.gd")
const GameScene = preload("res://main.tscn")

const WORK := "rostov-41"
const SCEN := "2.2"
const PREFIX := "user://scs-net-archive-test-"

var fails := 0
var archive = ArchiveScript.new()


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", str(got), " want=", str(want))


func _init() -> void:
	call_deferred("_run")


func _cleanup_archive() -> void:
	var base: String = archive.path_for(WORK, SCEN)
	for suffix in ["", ".bak", ".tmp"]:
		if FileAccess.file_exists(base + suffix):
			DirAccess.remove_absolute(base + suffix)


func _occupied(state) -> Dictionary:
	var out := {}
	for uid in state.unit_state:
		if state.is_alive(str(uid)):
			out[str(state.unit_state[uid].get("hex", ""))] = true
	return out


func _find_move(state) -> Dictionary:
	var occupied := _occupied(state)
	for raw_uid in state.unit_state:
		var uid := str(raw_uid)
		if not state.is_alive(uid):
			continue
		if str(state.unit_side(uid)) != str(state.active_side):
			continue
		var origin := str(state.unit_state[uid].get("hex", ""))
		for hx in state.reachable(uid):
			var to := str(hx)
			if to == origin or occupied.has(to):
				continue
			if not state.enemy_units_at(to, str(state.active_side)).is_empty():
				continue
			return {"uid": uid, "from": origin, "to": to}
	return {}


func _pump_host(host, n: int = 6) -> void:
	for i in n:
		host.poll()
		await process_frame


func _pump_pair(host, guest, n: int = 200) -> void:
	for i in n:
		host.poll()
		guest.poll()
		await process_frame


func _run() -> void:
	archive.prefix = PREFIX
	_cleanup_archive()
	await _test_pvp_save_restore_and_undo()
	await _test_pve_config_and_validation()
	await _test_direct_ui_load()
	await _test_menu_and_backup()
	print("\nNET ARCHIVE  %s  fails=%d" % ["PASS" if fails == 0 else "FAIL", fails])
	_cleanup_archive()
	quit(0 if fails == 0 else 1)


func _test_pvp_save_restore_and_undo() -> void:
	var old_mid := "m_archive_old_%d" % int(Time.get_ticks_msec())
	var made: Dictionary = DirectMatchScript.create_host(WORK, SCEN, 23,
		{"a": "soviet", "b": "axis"}, 0, "a", "user://net_archive_test_old", old_mid)
	check("旧房主开局成功", bool(made.get("ok", false)), true)
	if not bool(made.get("ok", false)):
		return
	var old_host = made.get("host")
	await _pump_host(old_host, 6)
	var old_invite: String = old_host.invite_text("b", "127.0.0.1")
	var parsed_old: Dictionary = DirectMatchScript.parse_text(old_invite)
	check("旧邀请可解析", not parsed_old.is_empty(), true)
	var mv := _find_move(old_host.session.state)
	check("旧局找到可移动单位", not mv.is_empty(), true)
	if mv.is_empty():
		old_host.stop()
		return
	var uid := str(mv["uid"])
	var origin := str(mv["from"])
	var dest := str(mv["to"])
	var before_seq := int(old_host.session.seq)
	old_host.submit("move", {"target": dest, "unitIds": [uid]})
	for i in 30:
		await _pump_host(old_host, 1)
		if int(old_host.session.seq) == before_seq + 1:
			break
	check("旧局走一步已提交", int(old_host.session.seq), before_seq + 1)
	check("旧局单位已落到新格", str(old_host.session.state.unit_state[uid].get("hex", "")), dest)
	var before_turn := int(old_host.session.state.turn)
	var before_phase := int(old_host.session.state.phase)
	var before_side := str(old_host.session.state.active_side)
	var before_rng := str(old_host.session.state.rng.state)
	check("旧局移动写入玩家花色标记",
		(old_host.session.state.unit_state[uid] as Dictionary).has("mover_suit"), true)

	var save_err: String = archive.save_host(old_host.session)
	check("联机存档写入成功", save_err, "")
	check("联机存档文件存在", archive.exists(WORK, SCEN), true)
	var record: Dictionary = ArchiveScript._read(archive.path_for(WORK, SCEN))
	check("联机存档可读且版本正确", int(record.get("version", 0)), 1)
	var raw_snap: Dictionary = record.get("snapshot", {})
	check("存档不含席位归属", raw_snap.has("seats"), false)
	check("存档不含 AI 代打配置", raw_snap.has("aiSides"), false)
	check("存档不含旧对局号", raw_snap.has("matchId"), false)
	check("存档不含命令回执", raw_snap.has("receipts"), false)
	check("存档不含阶段锁", raw_snap.has("phaseLocks"), false)
	check("存档不含阶段锁键", raw_snap.has("phaseLockKey"), false)
	check("存档不含插入态", raw_snap.has("interrupt"), false)
	check("存档不含待选描述", raw_snap.get("decision", {"x": 1}), {})
	check("存档重置网络序号", int(raw_snap.get("seq", -1)), 0)
	var raw_units: Dictionary = (raw_snap.get("state", {}) as Dictionary).get("unit_state", {})
	check("存档剥离原局玩家花色",
		(raw_units.get(uid, {}) as Dictionary).has("mover_suit"), false)
	check("存档不含旧对局号文本", JSON.stringify(record).find(old_mid), -1)

	var loaded: Dictionary = archive.load_game(WORK, SCEN)
	check("联机存档可读回", loaded.has("error"), false)
	if loaded.has("error"):
		old_host.stop()
		return
	var new_made: Dictionary = DirectMatchScript.create_host_from_archive(loaded,
		{"a": "axis", "b": "soviet"}, {}, 0, "a", "user://net_archive_test_new", "")
	check("从联机档开新房成功", bool(new_made.get("ok", false)), true)
	if not bool(new_made.get("ok", false)):
		print("  ", new_made.get("error", ""))
		old_host.stop()
		return
	var new_host = new_made.get("host")
	var new_invite: String = new_host.invite_text("b", "127.0.0.1")
	var parsed_new: Dictionary = DirectMatchScript.parse_text(new_invite)
	check("新邀请可解析", not parsed_new.is_empty(), true)
	check("新对局号与原局不同", str(new_host.session.match_id) != old_mid, true)
	check("新邀请对局号为新房", str(parsed_new.get("matchId", "")), str(new_host.session.match_id))
	check("新邀请凭证与旧邀请不同",
		str(parsed_new.get("token", "")) != str(parsed_old.get("token", "")), true)
	check("新房本席改执另一方", str(new_host.session.seat_side("a")), "axis")
	check("新客房执苏军", str(new_host.session.seat_side("b")), "soviet")
	check("读档后网络序号归零", int(new_host.session.seq), 0)
	await _pump_host(new_host, 6)
	check("新房本机席位入席序号归零", int(new_host.client.seq), 0)
	check("读档保留回合", int(new_host.session.state.turn), before_turn)
	check("读档保留阶段", int(new_host.session.state.phase), before_phase)
	check("读档保留行动方", str(new_host.session.state.active_side), before_side)
	check("读档保留随机流", str(new_host.session.state.rng.state), before_rng)
	check("读档保留单位位置", str(new_host.session.state.unit_state[uid].get("hex", "")), dest)
	check("读档不继承旧撤回栈",
		bool(new_host.session.view_for("b").get("undo", {}).get("available", true)), false)

	# 不同玩家加入新房：客机执苏军（当前行动方），走一步并撤回。
	var guest_res: Dictionary = DirectMatchScript.join_text(new_invite)
	check("新玩家拿到邀请", bool(guest_res.get("ok", false)), true)
	if bool(guest_res.get("ok", false)):
		var guest = guest_res.get("guest")
		await _pump_pair(new_host, guest, 200)
		check("新玩家入席", guest.status, "ready")
		var mv2 := _find_move(new_host.session.state)
		check("新房找到可移动单位", not mv2.is_empty(), true)
		if not mv2.is_empty():
			var uid2 := str(mv2["uid"])
			var from2 := str(mv2["from"])
			var to2 := str(mv2["to"])
			var seq_before := int(new_host.session.seq)
			guest.submit("move", {"target": to2, "unitIds": [uid2]})
			for i in 60:
				await _pump_pair(new_host, guest, 1)
				if int(new_host.session.seq) == seq_before + 1:
					break
			check("新玩家走一步被接受", int(new_host.session.seq), seq_before + 1)
			check("客机视图可撤回自己一步",
				bool(guest.client.view.get("undo", {}).get("available", false)), true)
			check("房主不能代撤客机一步",
				bool(new_host.client.view.get("undo", {}).get("available", true)), false)
			var seq_move := int(new_host.session.seq)
			guest.submit("undo", {})
			for i in 60:
				await _pump_pair(new_host, guest, 1)
				if int(new_host.session.seq) == seq_move + 1:
					break
			check("新玩家撤回被接受", int(new_host.session.seq), seq_move + 1)
			check("撤回后单位回到原格",
				str(new_host.session.state.unit_state[uid2].get("hex", "")), from2)
			check("撤回后不可再撤",
				bool(guest.client.view.get("undo", {}).get("available", true)), false)
		guest.stop()
	old_host.stop()
	new_host.stop()


func _test_pve_config_and_validation() -> void:
	var loaded: Dictionary = archive.load_game(WORK, SCEN)
	check("PVE 读档测试有可用联机档", loaded.has("error"), false)
	if loaded.has("error"):
		return
	# 缺方：当前房间只有一方人类且没设 AI，必须拒绝。
	var miss: Dictionary = DirectMatchScript.create_relay_host_from_archive(loaded,
		{"a": "soviet"}, {}, "a", "user://net_archive_test_pve", "", get_root(),
		"http://127.0.0.1:1", false)
	check("缺少对手方或 AI 的读档被拒", bool(miss.get("ok", true)), false)
	check("缺方提示指向缺少一方", str(miss.get("error", "")).contains("缺少"), true)
	# 同一方既有人类又有 AI：必须拒绝。
	var clash: Dictionary = DirectMatchScript.create_relay_host_from_archive(loaded,
		{"a": "soviet"}, {"soviet": "recruit"}, "a", "user://net_archive_test_pve", "",
		get_root(), "http://127.0.0.1:1", false)
	check("人类席位与 AI 同方冲突被拒", bool(clash.get("ok", true)), false)
	check("冲突提示可读", str(clash.get("error", "")).contains("AI"), true)
	# 多人 PVE：同方 a/a2 两人 + 对手方 AI。
	var pve: Dictionary = DirectMatchScript.create_relay_host_from_archive(loaded,
		{"a": "soviet", "a2": "soviet"}, {"axis": "recruit"}, "a",
		"user://net_archive_test_pve", "", get_root(), "http://127.0.0.1:1", false)
	check("多人 PVE 读档开中继房成功", bool(pve.get("ok", false)), true)
	if bool(pve.get("ok", false)):
		var pve_host = pve.get("host")
		check("PVE 同方两席保留", int(pve_host.session.seats.size()), 2)
		check("PVE 队友席位归属同方", str(pve_host.session.seat_side("a2")), "soviet")
		check("PVE AI 方按当前房间重建", str(pve_host.session.ai_sides.get("axis", "")), "recruit")
		check("PVE 读档后 AI 驱动已重建", pve_host.session._ai.has("axis"), true)
		check("PVE 新玩家邀请可发给队友", pve_host.invite_text("a2", "").begins_with("SCS1:"), true)
		check("PVE 存档里不含 AI 方配置", str(loaded.get("snapshot", {}).get("aiSides", "")), "")
		# 联机 PVE 读档后人类一方仍可正常走一步并撤回；AI 方待机不影响撤回判定。
		for i in 6:
			pve_host.client.pump()
		check("PVE 读档后本席视图可读", not pve_host.client.view.is_empty(), true)
		check("PVE 读档不继承旧撤回栈",
			bool(pve_host.client.view.get("undo", {}).get("available", true)), false)
		var pve_mv := _find_move(pve_host.session.state)
		check("PVE 读档后找到可移动单位", not pve_mv.is_empty(), true)
		if not pve_mv.is_empty():
			var pve_uid := str(pve_mv["uid"])
			var pve_from := str(pve_mv["from"])
			var pve_to := str(pve_mv["to"])
			check("PVE 移动提交被接受",
				bool(pve_host.submit("move", {"target": pve_to, "unitIds": [pve_uid]}).get("ok", false)),
				true)
			for i in 6:
				pve_host.client.pump()
			check("PVE 移动后视图可撤回",
				bool(pve_host.client.view.get("undo", {}).get("available", false)), true)
			check("PVE 撤回提交被接受",
				bool(pve_host.submit("undo", {}).get("ok", false)), true)
			for i in 6:
				pve_host.client.pump()
			check("PVE 撤回后单位回到原格",
				str(pve_host.session.state.unit_state[pve_uid].get("hex", "")), pve_from)
		pve_host.stop()


func _test_direct_ui_load() -> void:
	var home = load("res://home.tscn").instantiate()
	root.add_child(home)
	await process_frame
	home.work_id = WORK
	home.selected_scenario = SCEN
	home.net_direct_port = 0
	home.net_lan_host = "127.0.0.1"
	home._goto("net_direct")
	await process_frame
	var empty_archive = ArchiveScript.new()
	empty_archive.prefix = "user://scs-net-archive-empty-"
	home.net_archive = empty_archive
	home._render()
	await process_frame
	check("无联机档时直连页不出现读档按钮",
		home.find_child("DirectLoadArchive", true, false) == null, true)
	home.net_archive = archive
	home._render()
	await process_frame
	check("有联机档时直连页出现读档按钮",
		home.find_child("DirectLoadArchive", true, false) != null, true)
	home._resume_direct_archive()
	await process_frame
	check("直连页读联机档开局成功", home.net_host != null, true)
	if home.net_host != null:
		check("直连读档按当前作品剧本载入", str(home.net_host.session.work_id), WORK)
		check("直连读档按当前剧本载入", str(home.net_host.session.scenario_id), SCEN)
		check("直连读档按当前阵营重建席位", int(home.net_host.session.seats.size()), 2)
		check("直连读档生成新邀请", home.net_invite.begins_with("SCS1:"), true)
		check("直连读档标记已使用存档",
			home.net_host_archive_sig.begins_with("archive_direct|"), true)
		home._close_direct()
	home.queue_free()
	await process_frame


func _test_menu_and_backup() -> void:
	# 先重建一个有效房主，验证菜单存档入口。
	var loaded: Dictionary = archive.load_game(WORK, SCEN)
	if loaded.has("error"):
		return
	var made: Dictionary = DirectMatchScript.create_host_from_archive(loaded,
		{"a": "soviet", "b": "axis"}, {}, 0, "a", "user://net_archive_test_menu", "")
	check("菜单测试房主启动", bool(made.get("ok", false)), true)
	if not bool(made.get("ok", false)):
		return
	var host = made.get("host")
	var app = GameScene.instantiate()
	app.net_host = host
	app.game_mode = "NET"
	app.work_id = WORK
	app.scenario_id = SCEN
	app.net_archive = archive
	root.add_child(app)
	for i in 3:
		await process_frame
	app._open_menu()
	var texts: Array = []
	for i in app.menu_popup.get_item_count():
		texts.append(app.menu_popup.get_item_text(i))
	app.menu_popup.hide()
	check("联机房主菜单出现存档", texts.has("存档"), true)
	check("联机菜单不出现读档", texts.has("读档"), false)
	_cleanup_archive()
	app._on_menu_id(5)
	check("菜单存档对房主生效", archive.exists(WORK, SCEN), true)
	app.queue_free()
	await process_frame
	host.stop()

	# 再存一次生成 .bak；破坏主档后应回退备份。
	var loaded2: Dictionary = archive.load_game(WORK, SCEN)
	var made2: Dictionary = DirectMatchScript.create_host_from_archive(loaded2,
		{"a": "soviet", "b": "axis"}, {}, 0, "a", "user://net_archive_test_bak", "")
	if bool(made2.get("ok", false)):
		var host2 = made2.get("host")
		await _pump_host(host2, 4)
		check("第二份联机档保存成功", archive.save_host(host2.session), "")
		host2.stop()
	var path: String = archive.path_for(WORK, SCEN)
	check("存在备份档", FileAccess.file_exists(path + ".bak"), true)
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f != null:
		f.store_string("damaged")
		f.close()
	var restored: Dictionary = archive.load_game(WORK, SCEN)
	check("主档损坏时回退备份", restored.has("error"), false)
	check("回退备份有标记", bool(restored.get("backup", false)), true)
	var rec: Dictionary = ArchiveScript._read(path + ".bak")
	var bad: Dictionary = rec.duplicate(true)
	bad["manifest"] = "tampered"
	check("清单不符的联机档被拒", ArchiveScript.validate_record(bad, WORK, SCEN).has("error"), true)
	bad = rec.duplicate(true)
	bad["version"] = 999
	check("版本不符的联机档被拒", ArchiveScript.validate_record(bad, WORK, SCEN).has("error"), true)
	var snap_bad: Dictionary = rec.duplicate(true)
	if snap_bad.get("snapshot") is Dictionary:
		snap_bad.snapshot["seats"] = {"a": "soviet"}
	check("带席位归属的联机档被拒", ArchiveScript.validate_record(snap_bad, WORK, SCEN).has("error"), true)
