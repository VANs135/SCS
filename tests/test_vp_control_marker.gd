extends SceneTree

## 批次：四作胜利条件相关格的红蓝控制环。
##  - 格集按各作自己的胜利制度取：AFB 用 victory.locations 的 `hex` 单格，
##    ROS/FJ 用 `hexes` 多格，INS 用作品层 objectives（control_hexes /
##    control_ring 才是固定格，出图/清场/补给类剧本没有固定格）。
##  - 归属逐层取：objectiveSides → 作品层 vp_side → control → default_control；
##    四作都没有中立格，取不到归属时盘面不画，不涂错色。
##  - 颜色口径四作统一：德军红（0.78,0.16,0.16）、盟军/苏军蓝（0.12,0.36,0.78）。
## 运行：godot --headless --path . --script tests/test_vp_control_marker.gd

var fails := 0
var passes := 0


func check(label: String, got, want) -> void:
	if str(got) == str(want):
		passes += 1
	else:
		fails += 1
		print("FAIL  %s  got=%s want=%s" % [label, str(got), str(want)])


func check_true(label: String, cond: bool) -> void:
	if cond:
		passes += 1
	else:
		fails += 1
		print("FAIL  %s" % label)


func _init() -> void:
	call_deferred("_run")


func _open(wid: String, sid: String) -> Object:
	var a = load("res://main.tscn").instantiate()
	a.work_id = wid
	a.scenario_id = sid
	a.game_mode = "SOLO"
	root.add_child(a)
	return a


func _settle(a) -> void:
	a.state.setup_auto_all()
	var s = a.state
	for row in s.air_schedule:
		s.air_done[str(row.get("uid", ""))] = true
	s.air_schedule.clear()
	if s.dz_active:
		s.dz_active = false
	s.dz_side = ""
	s.dz_mode = ""
	s.setup_active = false
	s.setup_side = ""
	s.active_side = str(s.profile.side_ids()[0])
	s.phase = s.PHASE_BY_ID["movement"]
	a._refresh()


func _load(wid: String, sid: String):
	print("LOAD ", wid, " ", sid)
	var a = _open(wid, sid)
	for i in range(10):
		await process_frame
	if a == null or a.state == null:
		fails += 1
		print("FAIL  load %s %s" % [wid, sid])
		quit(1)
		return null
	_settle(a)
	await process_frame
	return a


func _no_side(a) -> Array:
	var out: Array = []
	var sides: Dictionary = a.board.vp_control_sides()
	for hx in a.board.vp_hexes():
		if str(sides.get(hx, "")) == "":
			out.append(hx)
	return out


func _run() -> void:
	# ================= AFB 5.0：30 个城市点，`hex` 单格也要收
	var afb = await _load("autumn-for-barbarossa", "5.0")
	var afb_hexes: Array = afb.board.vp_hexes()
	check("afb 5.0: every city point is marked", afb_hexes.size(), 30)
	check_true("afb 5.0: single-key `hex` location is collected (A.14.21)", afb_hexes.has("A.14.21"))
	check_true("afb 5.0: A.33.3 (single-key) is collected", afb_hexes.has("A.33.3"))
	check("afb 5.0: no duplicated hex", afb_hexes.count("A.14.21"), 1)
	var afb_sides: Dictionary = afb.board.vp_control_sides()
	check("afb 5.0: Vitebsk starts soviet", afb_sides.get("A.14.21", ""), "soviet")
	# 4.0/4.1 统计苏控 VP，开局 30 座城全在苏军手里（compute_vp 同样按 soviet 兜底）
	var afb_axis := 0
	for hx in afb_hexes:
		if str(afb_sides.get(hx, "")) != "soviet":
			afb_axis += 1
	check("afb 5.0: every city point starts under Soviet control", afb_axis, 0)
	check("afb 5.0: no city hex is left unmarked", _no_side(afb), [])
	check_true("afb 5.0: axis ring is red",
		afb.board._vp_color("axis").r > afb.board._vp_color("axis").b)
	check_true("afb 5.0: soviet ring is blue",
		afb.board._vp_color("soviet").b > afb.board._vp_color("soviet").r)
	check("afb 5.0: the rings leave victory_marks alone", afb.board.victory_marks.size(), 0)
	afb.queue_free()
	await process_frame

	# ================= FJ 5.1/5.2/5.3：桥与机场，开局荷军（allied）全握
	var fj51 = await _load("fallschirmjaeger", "5.1")
	var fj51_hexes: Array = fj51.board.vp_hexes()
	check("fj 5.1: 3 bridge targets + 5 airfield targets", fj51_hexes.size(), 8)
	check("fj 5.1: Dordrecht bridge starts allied",
		fj51.board.vp_control_sides().get("13.19", ""), "allied")
	check("fj 5.1: airfield group starts allied",
		fj51.board.vp_control_sides().get("5.26", ""), "allied")
	check("fj 5.1: no target is left unmarked", _no_side(fj51), [])
	check_true("fj 5.1: axis ring is red",
		fj51.board._vp_color("axis").r > fj51.board._vp_color("axis").b)
	check_true("fj 5.1: allied ring is blue",
		fj51.board._vp_color("allied").b > fj51.board._vp_color("allied").r)
	fj51.queue_free()
	await process_frame

	var fj52 = await _load("fallschirmjaeger", "5.2")
	var fj52_hexes: Array = fj52.board.vp_hexes()
	check("fj 5.2: Den Haag keeps its 3 sites plus the refinery", fj52_hexes.size(), 5)
	for hx in ["49.16", "57.04", "58.21", "36.28", "37.28"]:
		check_true("fj 5.2: site %s is marked" % hx, fj52_hexes.has(hx))
	check("fj 5.2: the refinery starts with the Dutch",
		fj52.board.vp_control_sides().get("36.28", ""), "allied")
	check("fj 5.2: no site is left unmarked", _no_side(fj52), [])
	fj52.queue_free()
	await process_frame

	var fj53 = await _load("fallschirmjaeger", "5.3")
	var fj53_hexes: Array = fj53.board.vp_hexes()
	check("fj 5.3: the campaign table takes all three smaller tables plus the refinery",
		fj53_hexes.size(), 15)
	for hx in ["13.19", "49.16", "57.04", "58.21", "30.24", "31.19", "36.28", "37.28"]:
		check_true("fj 5.3: site %s is marked" % hx, fj53_hexes.has(hx))
	check("fj 5.3: no site is left unmarked", _no_side(fj53), [])
	fj53.queue_free()
	await process_frame

	# ================= FJ 4.0a：桥两侧各占对岸时 VP 悬置，灰环不能再被控制环覆盖
	var fj_sus = await _load("fallschirmjaeger", "5.1")
	var sgs = fj_sus.state
	var ax_uid := ""
	var al_uid := ""
	for uid in sgs.unit_defs:
		var u := str(uid)
		if sgs.unit_side(u) == "axis" and ax_uid == "":
			ax_uid = u
		elif sgs.unit_side(u) == "allied" and al_uid == "":
			al_uid = u
	check_true("fj 5.1: both sides have a unit to place", ax_uid != "" and al_uid != "")
	if not sgs.unit_state.has(ax_uid):
		sgs.unit_state[ax_uid] = {}
	sgs.unit_state[ax_uid]["hex"] = "13.19"
	sgs.set_control("13.19", "axis")
	sgs.set_control("14.19", "allied")
	fj_sus._refresh()
	await process_frame
	check("fj 5.1: the suspended bridge hex reads no side in objectiveSides",
		str(fj_sus.board.objective_sides.get("13.19", "<none>")), "")
	check("fj 5.1: a suspended bridge gets no control ring",
		str(fj_sus.board.vp_control_sides().get("13.19", "<none>")), "<none>")
	fj_sus.queue_free()
	await process_frame

	# ================= INS：只有 control_hexes / control_ring 才是固定格
	var ins_zero := ["5.1", "5.2", "5.3", "5.4", "5.5", "5.10"]
	for sid in ins_zero:
		var z = await _load("it-never-snows", str(sid))
		check("ins %s: exit / clear / supply victory has no fixed hex" % sid,
			z.board.vp_hexes().size(), 0)
		z.queue_free()
		await process_frame

	var ins_expect := {
		"5.6": {"n": 1, "hex": "A.49.6", "side": "allied"},
		"5.7": {"n": 5, "hex": "A.26.5", "side": "german"},
		"5.8": {"n": 6, "hex": "C.16.15", "side": "allied"},
		"5.9": {"n": 1, "hex": "A.49.6", "side": "german"},
		"5.11": {"n": 7, "hex": "E_Top.41.20", "side": "german"},
		"5.12": {"n": 7, "hex": "E_Top.41.20", "side": "german"},
	}
	for sid in ins_expect:
		var e = ins_expect[sid]
		var ia = await _load("it-never-snows", str(sid))
		check("ins %s: marks its %d objective hex(es)" % [sid, int(e["n"])],
			ia.board.vp_hexes().size(), int(e["n"]))
		check("ins %s: %s starts %s" % [sid, e["hex"], e["side"]],
			ia.board.vp_control_sides().get(str(e["hex"]), ""), str(e["side"]))
		check("ins %s: no objective hex is left unmarked" % sid, _no_side(ia), [])
		ia.queue_free()
		await process_frame

	var ins57 = await _load("it-never-snows", "5.7")
	check_true("ins: german ring is red",
		ins57.board._vp_color("german").r > ins57.board._vp_color("german").b)
	check_true("ins: allied ring is blue",
		ins57.board._vp_color("allied").b > ins57.board._vp_color("allied").r)
	# 归属跟着 control 走：德军撤出、盟军控制后环变蓝
	ins57.state.set_control("A.26.5", "allied")
	ins57._refresh()
	await process_frame
	check("ins 5.7: control change flips the ring",
		ins57.board.vp_control_sides().get("A.26.5", ""), "allied")
	ins57.state.set_control("A.26.5", "german")
	# 「VP」开关
	ins57.show_vp = false
	ins57._refresh()
	await process_frame
	check("ins 5.7: toggle off hides the rings", ins57.board.show_vp, false)
	ins57.show_vp = true
	ins57._refresh()
	await process_frame
	check("ins 5.7: toggle on brings them back", ins57.board.show_vp, true)
	ins57.queue_free()
	await process_frame

	# ================= ROS 2.1–2.4：城市点表（29 条去重 22 格）
	# 2.4 苏军反攻：罗斯托夫与西侧归德军；Novocherkassk/Shakhty/Novoshakhtinsk/
	# Sverdlovsk 在苏军后方按 initialOwner 归苏军，共 14 红 8 蓝。
	var ros_expect := {
		"2.1": {"n": 22, "red": 0, "hex": "45.08", "side": "soviet"},
		"2.2": {"n": 9, "red": 0, "hex": "42.10", "side": "soviet"},
		"2.3": {"n": 22, "red": 9, "hex": "29.08", "side": "axis"},
		"2.4": {"n": 22, "red": 14, "hex": "45.08", "side": "axis"},
	}
	for sid in ros_expect:
		var e = ros_expect[sid]
		var ra = await _load("rostov-41", str(sid))
		var hexes: Array = ra.board.vp_hexes()
		check("ros %s: marks its %d city hex(es)" % [sid, int(e["n"])], hexes.size(), int(e["n"]))
		check("ros %s: %s starts %s" % [sid, e["hex"], e["side"]],
			ra.board.vp_control_sides().get(str(e["hex"]), ""), str(e["side"]))
		if sid == "2.4":
			for hx in ["54.13", "56.21", "57.21", "51.23", "44.31"]:
				check("ros 2.4: %s sits in the Soviet rear" % hx,
					ra.board.vp_control_sides().get(str(hx), ""), "soviet")
		check("ros %s: no city hex is left unmarked" % sid, _no_side(ra), [])
		var red := 0
		var sides: Dictionary = ra.board.vp_control_sides()
		var axis: Color = ra.board._vp_color("axis")
		for hx in hexes:
			if ra.board._vp_color(str(sides.get(hx, ""))).is_equal_approx(axis):
				red += 1
		check("ros %s: %d city hex(es) read axis red" % [sid, int(e["red"])], red, int(e["red"]))
		ra.queue_free()
		await process_frame

	var ros21 = await _load("rostov-41", "2.1")
	check_true("ros: axis ring is red",
		ros21.board._vp_color("axis").r > ros21.board._vp_color("axis").b)
	check_true("ros: soviet ring is blue",
		ros21.board._vp_color("soviet").b > ros21.board._vp_color("soviet").r)
	ros21.state.set_control("45.08", "axis")
	ros21._refresh()
	await process_frame
	check("ros 2.1: control change flips the ring",
		ros21.board.vp_control_sides().get("45.08", ""), "axis")
	ros21.queue_free()
	await process_frame

	print("VP CONTROL MARKER  passes=%d  fails=%d" % [passes, fails])
	quit(0 if fails == 0 else 1)
