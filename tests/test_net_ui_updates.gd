extends SceneTree

## 新一轮 UI 更新后的联机适配回归：
## - 顶栏弹药/时间/天气、胜利条件详情窗、操作说明窗在客机镜像下正常；
## - 客机 compute_vp 依赖的公开历史（Rostov entered/eliminated/_coheld、
##   FJ eliminated/exitLog）必须与裁判一致，否则新胜利条件窗会显示错比分；
## - 内容清单不把本地 .bak 备份算进摘要，差一台机器就会 PACK_MISMATCH。

const SessionScript = preload("res://scripts/net/match_session.gd")
const Manifest = preload("res://scripts/net/content_manifest.gd")
const ViewMirror = preload("res://scripts/net/view_mirror.gd")

var fails := 0
var pass_n := 0


class FakeClient:
	extends RefCounted
	var seq := 1
	var last_error := ""
	var seat := "b"
	var side := "axis"
	var view: Dictionary = {}
	var decision: Dictionary = {}

	func poll() -> void:
		pass


class FakeGuest:
	extends RefCounted
	var status := "ready"
	var seat := "b"
	var client = FakeClient.new()
	var answers: Array = []
	var submits: Array = []

	func poll() -> void:
		pass

	func submit(kind: String, payload: Dictionary) -> Dictionary:
		submits.append({"kind": kind, "payload": payload.duplicate(true)})
		return {"ok": true}

	func answer(kind: String, choice: Dictionary) -> Dictionary:
		answers.append({"kind": kind, "choice": choice.duplicate(true)})
		return {"ok": true}


func check(label: String, got, want) -> void:
	if got == want:
		pass_n += 1
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _text_of(node: Node) -> String:
	var out := ""
	for l in node.find_children("*", "Label", true, false):
		out += l.text + "\n"
	return out


func _seat_map(state) -> Dictionary:
	var sides: Array = state.profile.side_ids()
	return {"a": str(sides[0]), "b": str(sides[1])}


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_test_manifest_skips_backups()
	await _test_rostov_mirror_and_ui()
	_test_fj_mirror()
	await _test_fj_time_chip_ui()
	await _test_ins_ammo_time_ui()
	print("\nNET UI UPDATES  %s  (%d passed, %d fails)" % [
		"PASS" if fails == 0 else "FAIL", pass_n, fails])
	quit(0 if fails == 0 else 1)


func _test_manifest_skips_backups() -> void:
	var m: Dictionary = Manifest.build("fallschirmjaeger", "5.1")
	var files: Dictionary = m.get("files", {})
	var bad: Array = []
	for path in files.keys():
		if str(path).to_lower().contains(".bak"):
			bad.append(str(path))
	check("内容清单跳过 .bak 备份", bad, [])
	check("内容清单仍含 FJ 剧本", files.has("res://data/works/fj/scenario_5_1.json"), true)


func _test_rostov_mirror_and_ui() -> void:
	var st := GameState.new()
	check("ROS 2.1 载入", st.load_work("rostov-41", "2.1", 2101), true)
	var seats := _seat_map(st)
	var s = SessionScript.new()
	var started: Dictionary = s.setup_new(st, seats, null, "rostov-41", "2.1")
	check("ROS 2.1 联机开局", bool(started.get("ok", false)), true)
	if not bool(started.get("ok", false)):
		return
	var guest := GameState.new()
	check("ROS 2.1 客机载入", guest.load_work("rostov-41", "2.1", 2101), true)
	var obj_side := str(s.state.profile.objective_side()) \
		if s.state.profile.has_method("objective_side") else "axis"
	var enemy := "soviet" if obj_side == "axis" else "axis"

	# 1) 进入分（entryOnly）：裁判 set_control 会写 entered，客机必须拿到。
	var entry_loc := {}
	for loc in s.state.scenario.get("victory", {}).get("locations", []):
		if loc is Dictionary and bool(loc.get("entryOnly", false)):
			entry_loc = loc
			break
	var entry_hex := str((entry_loc.get("hexes", []) as Array)[0]) \
		if not entry_loc.is_empty() else ""
	check("ROS 2.1 有仅进入分地点", entry_hex != "", true)
	s.state.set_control(entry_hex, obj_side)
	ViewMirror.apply(guest, s.view_for("b"))
	check("客机镜像 entered", bool((guest.entered.get(obj_side, {}) as Dictionary).has(entry_hex)), true)
	check("进入分后客机与裁判同分", int(guest.compute_vp().get("vp", 0)),
		int(s.state.compute_vp().get("vp", 0)))

	# 2) 多格地点曾同时控制（_coheld）：控制后失守，应拿进入分而不是控制分。
	var multi_loc := {}
	for loc in s.state.scenario.get("victory", {}).get("locations", []):
		if loc is Dictionary and not bool(loc.get("entryOnly", false)) \
				and (loc.get("hexes", []) as Array).size() >= 2:
			multi_loc = loc
			break
	var hexes: Array = (multi_loc.get("hexes", []) as Array).duplicate()
	check("ROS 2.1 有多格 VP 地点", hexes.size() >= 2, true)
	for hx in hexes:
		s.state.set_control(str(hx), obj_side)
	ViewMirror.apply(guest, s.view_for("b"))
	check("全控时客机与裁判同分", int(guest.compute_vp().get("vp", 0)),
		int(s.state.compute_vp().get("vp", 0)))
	var held_vp := int(s.state.compute_vp().get("vp", 0))
	s.state.set_control(str(hexes[0]), enemy)
	var lost_vp := int(s.state.compute_vp().get("vp", 0))
	ViewMirror.apply(guest, s.view_for("b"))
	check("失守后裁判给进入分", lost_vp < held_vp, true)
	check("失守后客机仍拿到曾控制记录", int(guest.compute_vp().get("vp", 0)), lost_vp)

	# 3) 德军损失扣分：eliminated 也必须镜像。
	var rev_before := int(guest.state_revision)
	var vp_before_loss := int(s.state.compute_vp().get("vp", 0))
	s.state.eliminated.append({"id": "probe_armor", "side": "axis",
		"class": "armor", "steps": 2, "recon": false, "artillery": false})
	var vp_after_loss := int(s.state.compute_vp().get("vp", 0))
	ViewMirror.apply(guest, s.view_for("b"))
	check("德军装甲损失扣 1 分", vp_after_loss, vp_before_loss - 1)
	check("客机镜像 eliminated", guest.eliminated.size(), s.state.eliminated.size())
	check("损失后客机与裁判同分", int(guest.compute_vp().get("vp", 0)), vp_after_loss)
	check("镜像推进 state_revision", int(guest.state_revision) > rev_before, true)

	# 4) 联机客机打开新胜利详情窗，比分与裁判一致，操作说明不提交命令。
	var app = load("res://main.tscn").instantiate()
	var fake = FakeGuest.new()
	fake.client.seat = "b"
	fake.client.side = str(seats["b"])
	fake.client.view = s.view_for("b")
	app.work_id = "rostov-41"
	app.scenario_id = "2.1"
	app.game_mode = "NET"
	app.net_guest = fake
	root.add_child(app)
	await process_frame
	await process_frame
	await process_frame
	check("联机客机载入", app.state != null, true)
	if app.state != null:
		check("联机客机当前比分同裁判", int(app.state.compute_vp().get("vp", 0)),
			int(s.state.compute_vp().get("vp", 0)))
		app._open_victory_detail()
		await process_frame
		check("联机客机可开胜利详情窗", app.guide_window != null and app.guide_window.visible, true)
		var win_text := _text_of(app.guide_window)
		check("联机胜利详情含当前局面", win_text.contains("当前局面"), true)
		check("联机胜利详情含 VP 地点", win_text.contains("VP 地点"), true)
		app.guide_window.close()
		await process_frame
		app._open_operation_guide()
		await process_frame
		check("联机客机可开操作说明", app.guide_window.visible, true)
		check("联机操作说明含本作操作", _text_of(app.guide_window).contains("本作操作"), true)
		app.guide_window.close()
		check("说明窗不写回裁判", fake.submits.is_empty() and fake.answers.is_empty(), true)
	app.queue_free()
	await process_frame


func _test_fj_mirror() -> void:
	var st := GameState.new()
	check("FJ 5.1 载入", st.load_work("fallschirmjaeger", "5.1", 5101), true)
	var seats := _seat_map(st)
	var s = SessionScript.new()
	var started: Dictionary = s.setup_new(st, seats, null, "fallschirmjaeger", "5.1")
	check("FJ 5.1 联机开局", bool(started.get("ok", false)), true)
	if not bool(started.get("ok", false)):
		return
	var fj_uid := ""
	for raw in s.state.unit_defs.keys():
		var uid := str(raw)
		var ud: Dictionary = s.state.unit_def(uid)
		if str(ud.get("type", "")) == "fj" \
				and str(ud.get("formation", "")) in ["1FJR", "2FJR"]:
			fj_uid = uid
			break
	check("FJ 5.1 有伞兵团算子", fj_uid != "", true)
	if fj_uid != "":
		s.state.eliminated.append({"id": fj_uid, "side": "axis", "class": "inf",
			"steps": 2, "recon": false, "artillery": false})
	s.state.exit_log.append({"uid": "probe_leader", "side": "allied", "turn": 2})
	s.state.game_over = true
	var vp: Dictionary = s.state.compute_vp()
	var view: Dictionary = s.view_for("b")
	var work: Dictionary = view.get("work", {}) if view.get("work", {}) is Dictionary else {}
	check("FJ 视图带 eliminated", work.has("eliminated"), true)
	check("FJ 视图带 exitLog", work.has("exitLog"), true)
	var guest := GameState.new()
	check("FJ 5.1 客机载入", guest.load_work("fallschirmjaeger", "5.1", 5101), true)
	ViewMirror.apply(guest, view)
	check("FJ 客机镜像 eliminated", guest.eliminated.size(), s.state.eliminated.size())
	check("FJ 客机镜像 exit_log", guest.exit_log.size(), s.state.exit_log.size())
	check("FJ 终局客机与裁判同分", int(guest.compute_vp().get("vp", 0)),
		int(vp.get("vp", 0)))
	check("FJ 终局客机荷军损失分一致", int(guest.compute_vp().get("allied", 0)),
		int(vp.get("allied", 0)))


func _test_fj_time_chip_ui() -> void:
	var st := GameState.new()
	check("FJ 5.1 时间窗载入", st.load_work("fallschirmjaeger", "5.1", 5102), true)
	var seats := _seat_map(st)
	var s = SessionScript.new()
	var started: Dictionary = s.setup_new(st, seats, null, "fallschirmjaeger", "5.1")
	check("FJ 5.1 时间窗联机开局", bool(started.get("ok", false)), true)
	if not bool(started.get("ok", false)):
		return
	s.state.turn = 5
	var app = load("res://main.tscn").instantiate()
	var fake = FakeGuest.new()
	fake.client.seat = "b"
	fake.client.side = str(seats["b"])
	fake.client.view = s.view_for("b")
	app.work_id = "fallschirmjaeger"
	app.scenario_id = "5.1"
	app.game_mode = "NET"
	app.net_guest = fake
	root.add_child(app)
	await process_frame
	await process_frame
	await process_frame
	check("FJ 联机客机载入", app.state != null, true)
	if app.state != null:
		app._refresh()
		check("FJ 客机同步回合 5", int(app.state.turn), 5)
		check("FJ 联机夜间时间文本", app._time_label(), "夜间")
		check("FJ 联机顶栏显示夜间", app.weather_label.text, "夜间")
		check("FJ 联机顶栏文字芯片可见", app.weather_label.visible, true)
	app.queue_free()
	await process_frame


func _test_ins_ammo_time_ui() -> void:
	var st := GameState.new()
	check("INS 5.4 载入", st.load_work("it-never-snows", "5.4", 5401), true)
	var seats := _seat_map(st)
	var s = SessionScript.new()
	var started: Dictionary = s.setup_new(st, seats, null, "it-never-snows", "5.4")
	check("INS 5.4 联机开局", bool(started.get("ok", false)), true)
	if not bool(started.get("ok", false)):
		return
	var german_seat := ""
	for seat in seats.keys():
		if str(seats[seat]) == "german":
			german_seat = str(seat)
	if german_seat == "":
		check("INS 5.4 有德军席位", false, true)
		return
	s.state.turn = 6
	s.state.ammo["AMMO-GER"] = 17
	var view: Dictionary = s.view_for(german_seat)
	var app = load("res://main.tscn").instantiate()
	var fake = FakeGuest.new()
	fake.client.seat = german_seat
	fake.client.side = "german"
	fake.client.view = view
	app.work_id = "it-never-snows"
	app.scenario_id = "5.4"
	app.game_mode = "NET"
	app.net_guest = fake
	root.add_child(app)
	await process_frame
	await process_frame
	await process_frame
	check("INS 联机客机载入", app.state != null, true)
	if app.state != null:
		check("INS 客机同步回合", int(app.state.turn), 6)
		check("INS 联机时间芯片文字", app._time_label(), "上午")
		check("INS 联机顶栏显示上午", app.weather_label.text, "上午")
		app.local_side = "german"
		app._refresh()
		check("INS 联机弹药 chip 可见", app.ammo_chip.visible, true)
		var chip_text := ""
		for ch in app.ammo_chip_row.get_children():
			if ch is Label:
				chip_text += str(ch.text) + " "
		check("INS 联机弹药读数同步", chip_text.contains("17"), true)
		check("INS 联机弹药提示是德军池",
			str(app.ammo_chip.tooltip_text).contains("德军全局弹药"), true)
		# 裁判再改弹药，客机镜像后顶栏同步刷新。
		s.state.ammo["AMMO-GER"] = 9
		fake.client.view = s.view_for(german_seat)
		app._net_apply_view(fake.client.view)
		app._refresh()
		chip_text = ""
		for ch in app.ammo_chip_row.get_children():
			if ch is Label:
				chip_text += str(ch.text) + " "
		check("INS 联机弹药变化后刷新", chip_text.contains("9"), true)
	app.queue_free()
	await process_frame