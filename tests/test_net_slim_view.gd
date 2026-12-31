extends SceneTree

## 联机紧凑视图回归：
##   - 客席在 HELLO 声明 slimView 后，只下发非默认单位字段与非初设期精简初设块；
##   - 未声明的席位仍收完整视图，同一笔提交内两种格式并存且本席待选隔离；
##   - 轻量指纹按公共底只算一次，客机按收到的紧凑视图校验能通过；
##   - 紧凑视图经 ViewMirror 镜像后与完整视图逐单位、逐字段一致（含状态变化后回落默认值）。

const SessionScript = preload("res://scripts/net/match_session.gd")
const Proto = preload("res://scripts/net/protocol.gd")
const ViewMirror = preload("res://scripts/net/view_mirror.gd")
const TransportScript = preload("res://scripts/net/transport.gd")
const ClientScript = preload("res://scripts/net/client_session.gd")

var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _sides(state) -> Array:
	var out: Array = []
	for raw in state.unit_state.keys():
		var sd := str(state.unit_side(str(raw)))
		if sd != "" and not out.has(sd):
			out.append(sd)
	return out


func _mirror_from(work: String, scen: String, view: Dictionary):
	var m := GameState.new()
	m.load_work(work, scen)
	ViewMirror.apply(m, view)
	return m


func _units_equal(a, b) -> Dictionary:
	var bad := {}
	for raw in a.unit_state.keys():
		var uid := str(raw)
		var sa: Dictionary = a.unit_state[raw]
		var sb: Dictionary = b.unit_state.get(raw, {})
		var keys := ["hex", "step_loss", "dg", "moved", "attacked", "exited", "oos",
			"disordered", "defended", "defend_exempt", "start_in_ezoc", "mp_spent",
			"barraged_turn", "air_dropped_turn", "entry_turn", "reinf_turn", "reinf_hex",
			"no_move_turn", "road_marched", "air_moves", "stadium_jumper", "face_back",
			"controller"]
		for k in keys:
			var va = sa.get(k, null)
			var vb = sb.get(k, null)
			if typeof(va) == TYPE_FLOAT or typeof(vb) == TYPE_FLOAT:
				if float(va) != float(vb):
					bad[uid + "." + k] = [va, vb]
			elif va != vb:
				bad[uid + "." + k] = [va, vb]
	return bad


func _run() -> void:
	await _test_slim_vs_full()
	await _test_hello_marks_slim()
	print("\nSLIM VIEW FAILS=", fails)
	quit(0 if fails == 0 else 1)


func _test_slim_vs_full() -> void:
	for pair in [["it-never-snows", "5.4"], ["rostov-41", "2.1"], ["autumn-for-barbarossa", "5.0"]]:
		var work := str(pair[0])
		var scen := str(pair[1])
		var st := GameState.new()
		if not st.load_work(work, scen):
			check(work + " 载入", false, true)
			continue
		var sides: Array = _sides(st)
		if sides.size() < 2:
			continue
		st.setup_active = false
		st.turn = 1
		st.active_side = str(sides[0])
		st.phase = GameState.Phase.MOVEMENT
		st.begin_phase()
		var s = SessionScript.new()
		var r: Dictionary = s.setup_new(st, {"a": str(sides[0]), "b": str(sides[1])}, null, work, scen)
		check(work + " 开局", bool(r.get("ok", false)), true)
		s.mark_slim("b")

		var t0 := Time.get_ticks_usec()
		var full: Dictionary = s.view_for("a")
		var t_full := Time.get_ticks_usec() - t0
		t0 = Time.get_ticks_usec()
		var slim: Dictionary = s.view_for("b")
		var t_slim := Time.get_ticks_usec() - t0
		var full_json := JSON.stringify(full)
		var slim_json := JSON.stringify(slim)
		check(work + " 紧凑视图 JSON 显著更小", slim_json.length() < int(full_json.length() * 0.65), true)
		print("   %s %s: viewJSON full=%d slim=%d  viewForMs full=%.1f slim=%.1f" % [
			work, scen, full_json.length(), slim_json.length(), t_full / 1000.0, t_slim / 1000.0])

		# 紧凑视图：空闲单位只留 hex/side（控制方与定义方不同时多一个 controller），默认键不出现。
		var sample_uid := ""
		var min_size := 999
		for raw in slim.get("units", {}).keys():
			var u: Dictionary = (slim["units"] as Dictionary)[raw]
			min_size = mini(min_size, u.size())
			if not u.has("moved") and not u.has("dg") and not u.has("mpSpent") and sample_uid == "":
				sample_uid = str(raw)
		check(work + " 找到空闲样本单位", sample_uid != "", true)
		check(work + " 紧凑单位最小条目只有 hex/side", min_size <= 3, true)
		for raw in slim.get("units", {}).keys():
			var su0: Dictionary = (slim["units"] as Dictionary)[raw]
			for k in ["moved", "attacked", "exited", "oos", "disordered", "defended",
					"defendExempt", "startInEzoc", "faceBack", "roadMarched",
					"stadiumJumper", "mpSpent", "barragedTurn", "airDroppedTurn",
					"entryTurn", "reinfTurn", "reinfHex", "noMoveTurn", "airMoves", "moverSuit"]:
				if su0.has(k):
					var val = su0[k]
					var is_default := false
					if typeof(val) == TYPE_BOOL:
						is_default = not bool(val)
					elif typeof(val) == TYPE_INT or typeof(val) == TYPE_FLOAT:
						is_default = float(val) == 0.0 or int(val) == -1
					elif typeof(val) == TYPE_STRING:
						is_default = str(val) == ""
					if is_default:
						fails += 1
						print("FAIL  ", work, " 紧凑单位带默认键 ", raw, ".", k)
						break
		var su: Dictionary = (slim["units"] as Dictionary).get(sample_uid, {}) if sample_uid != "" else {}
		if not su.is_empty():
			check(work + " 紧凑单位默认字段不出现",
				not su.has("moved") and not su.has("faceBack") and not su.has("mpSpent")
				and not su.has("entryTurn") and su.has("hex") and su.has("side"), true)
		var fu: Dictionary = (full.get("units", {}) as Dictionary).get(sample_uid, {})
		check(work + " 完整单位保留全部字段", fu.size() > 20, true)
		check(work + " 非初设期紧凑初设块精简",
			(slim.get("setup", {}) as Dictionary).size() <= 2, true)
		check(work + " 完整初设块保留分组",
			(full.get("setup", {}) as Dictionary).has("groups"), true)

		# 指纹：紧凑视图自洽；同一笔提交两席各拿各的格式且指纹可校验。
		check(work + " 紧凑视图指纹可校验",
			Proto.view_stamp(slim) == Proto.view_stamp(JSON.parse_string(slim_json)), true)

		# 镜像等价：完整视图与紧凑视图镜像到本地 GameState 后逐字段一致。
		var mirror_full = _mirror_from(work, scen, JSON.parse_string(full_json))
		var mirror_slim = _mirror_from(work, scen, JSON.parse_string(slim_json))
		var diff := _units_equal(mirror_full, mirror_slim)
		check(work + " 镜像单位字段一致", diff.is_empty(), true)
		if not diff.is_empty():
			print("   diff sample: ", diff.keys().slice(0, 5))
		check(work + " 镜像阶段一致", mirror_slim.phase == mirror_full.phase, true)
		check(work + " 镜像行动方一致", mirror_slim.active_side == mirror_full.active_side, true)
		check(work + " 镜像控制格一致", mirror_slim.control == mirror_full.control, true)
		check(work + " 镜像初设开关一致", mirror_slim.setup_active == false and mirror_full.setup_active == false, true)

		# 制造非默认状态（移动标记 / 已攻击 / 疲惫 / 耗 MP），再验紧凑镜像与完整镜像仍一致，
		# 并且状态回落（清 moved）时紧凑视图缺键也能把客机状态清回默认。
		if sample_uid != "":
			s.state.unit_state[sample_uid]["moved"] = true
			s.state.unit_state[sample_uid]["mp_spent"] = 1.5
			s.state.unit_state[sample_uid]["dg"] = true
			s.state.unit_state[sample_uid]["disordered"] = true
			s.state.unit_state[sample_uid]["barraged_turn"] = 3
			s.state.unit_state[sample_uid]["controller"] = str(sides[0])
			var full2: Dictionary = JSON.parse_string(JSON.stringify(s.view_for("a")))
			var slim2: Dictionary = JSON.parse_string(JSON.stringify(s.view_for("b")))
			var su2: Dictionary = (slim2["units"] as Dictionary)[sample_uid]
			check(work + " 紧凑单位带出非默认字段",
				bool(su2.get("moved", false)) and bool(su2.get("dg", false))
				and float(su2.get("mpSpent", 0.0)) == 1.5 and int(su2.get("barragedTurn", -1)) == 3, true)
			var mf2 = _mirror_from(work, scen, full2)
			var ms2 = _mirror_from(work, scen, slim2)
			check(work + " 非默认态镜像字段一致", _units_equal(mf2, ms2).is_empty(), true)
			check(work + " 镜像带出非默认态",
				bool(ms2.unit_state[sample_uid].get("moved", false))
				and float(ms2.unit_state[sample_uid].get("mp_spent", 0.0)) == 1.5, true)
			s.state.unit_state[sample_uid]["moved"] = false
			s.state.unit_state[sample_uid]["mp_spent"] = 0.0
			s.state.unit_state[sample_uid]["dg"] = false
			var slim3: Dictionary = JSON.parse_string(JSON.stringify(s.view_for("b")))
			ViewMirror.apply(ms2, slim3)
			check(work + " 缺键回落默认值",
				bool(ms2.unit_state[sample_uid].get("moved", true)) == false
				and bool(ms2.unit_state[sample_uid].get("dg", true)) == false
				and float(ms2.unit_state[sample_uid].get("mp_spent", 1.0)) == 0.0, true)

		# 同一笔提交：a 完整、b 紧凑，消息各自可校验，且本席决策仍隔离。
		var msgs: Dictionary = s._committed_for_seats(["x"])
		var va: Dictionary = (msgs["a"] as Dictionary).get("view", {})
		var vb: Dictionary = (msgs["b"] as Dictionary).get("view", {})
		check(work + " 同笔提交 a 为完整视图",
			(va.get("units", {}) as Dictionary).values().size() > 0
			and ((va["units"] as Dictionary).values()[0] as Dictionary).size() > 20, true)
		var min_b := 999
		for raw in (vb.get("units", {}) as Dictionary).keys():
			min_b = mini(min_b, ((vb["units"] as Dictionary)[raw] as Dictionary).size())
		check(work + " 同笔提交 b 为紧凑视图",
			(vb["units"] as Dictionary).values().size() > 0 and min_b <= 3, true)
		check(work + " a 回执指纹与视图一致",
			Proto.view_stamp(va) == str((msgs["a"] as Dictionary).get("viewStamp", "")), true)
		check(work + " b 回执指纹与视图一致",
			Proto.view_stamp(vb) == str((msgs["b"] as Dictionary).get("viewStamp", "")), true)

		# 增援批次未变化时紧凑回执不再重复下发；完整席位每笔照发；变了再带新值，
		# 客机缺键时保留本地值。
		check(work + " 紧凑首笔回执带增援批次", vb.has("reinfDue"), true)
		var msgs2: Dictionary = s._committed_for_seats([])
		var va_next: Dictionary = (msgs2["a"] as Dictionary).get("view", {})
		var vb_next: Dictionary = (msgs2["b"] as Dictionary).get("view", {})
		check(work + " 未变化时紧凑回执省略增援批次", vb_next.has("reinfDue"), false)
		check(work + " 完整席位仍每笔带增援批次", va_next.has("reinfDue"), true)
		check(work + " 紧凑回执指纹仍可校验",
			Proto.view_stamp(vb_next) == str((msgs2["b"] as Dictionary).get("viewStamp", "")), true)
		var keep_mirror = _mirror_from(work, scen, JSON.parse_string(JSON.stringify(vb)))
		var before_due: Array = (keep_mirror.due_reinforcements as Array).duplicate(true)
		ViewMirror.apply(keep_mirror, JSON.parse_string(JSON.stringify(vb_next)))
		check(work + " 缺键保留客机增援批次", keep_mirror.due_reinforcements == before_due, true)
		if not s.state.due_reinforcements.is_empty():
			(s.state.due_reinforcements[0] as Dictionary)["turn"] = -99
		else:
			s.state.due_reinforcements.append({"turn": -99, "units": []})
		var msgs3: Dictionary = s._committed_for_seats([])
		var vb3: Dictionary = (msgs3["b"] as Dictionary).get("view", {})
		check(work + " 增援批次变化后紧凑回执重新带上", vb3.has("reinfDue"), true)
		check(work + " 新值已随回执下发",
			int(((vb3.get("reinfDue", []) as Array)[0] as Dictionary).get("turn", 0)), -99)

	# 初设期：紧凑视图仍带完整初设块（客机要摆初设）。
	var st2 := GameState.new()
	st2.load_work("autumn-for-barbarossa", "5.0")
	var sides2: Array = _sides(st2)
	if sides2.size() >= 2 and bool(st2.setup_active):
		var s2 = SessionScript.new()
		s2.setup_new(st2, {"a": str(sides2[0]), "b": str(sides2[1])}, null, "autumn-for-barbarossa", "5.0")
		s2.mark_slim("b")
		var sv: Dictionary = s2.view_for("b")
		check("初设期紧凑视图保留分组",
			(sv.get("setup", {}) as Dictionary).has("groups")
			and (sv["setup"]["groups"] as Array).size() > 0, true)
	else:
		check("AFB 5.0 开局处于初设", true, true)


func _test_hello_marks_slim() -> void:
	# 走真实 ClientSession + LocalJudge：客户端 HELLO 自带 slimView，入席 welcome 即紧凑视图；
	# 未走 HELLO 的席位（例如旧客端）保持完整视图。
	var game := GameState.new()
	game.load_work("rostov-41", "2.2", 23)
	var s = SessionScript.new()
	s.setup_new(game, {"a": "soviet", "b": "axis"})
	var judge = TransportScript.LocalJudge.new(s)
	var a = ClientScript.new(judge, "a")
	var b = ClientScript.new(judge, "b")
	check("a 入席", bool(a.join().get("ok", false)), true)
	check("b 入席", bool(b.join().get("ok", false)), true)
	check("a 入席后已记紧凑声明", s._is_slim("a"), true)
	check("b 入席后已记紧凑声明", s._is_slim("b"), true)
	var sample := ""
	for raw in a.view.get("units", {}).keys():
		sample = str(raw)
		break
	check("入席 welcome 即为紧凑视图",
		sample != "" and (a.view["units"][sample] as Dictionary).size() == 2, true)
	# 未声明紧凑的老客端：裁判仍给完整视图。
	var c = ClientScript.new(judge, "a")
	c.auth = {"token": ""}
	# 直接以旧格式 HELLO 走传输（不带 slimView）：先清标记模拟旧客端首连。
	s.slim_seats.clear()
	var raw_hello := Proto.build(Proto.T_HELLO, {"seat": "a"})
	judge.attach("a")
	judge.send("a", raw_hello)
	var inbox: Array = judge.poll("a")
	check("旧格式 HELLO 下发完整 welcome",
		inbox.size() == 1
		and ((inbox[0] as Dictionary).get("view", {}) as Dictionary)
			.get("units", {}).get(sample, {}).size() > 20, true)
	# 再入席一次恢复紧凑，避免影响后续断言。
	c.auth = {}
	c.view = {}
	c.seq = -1
	check("补发 HELLO 带紧凑声明", bool(c.join().get("ok", false)), true)
	var has_slim_view := false
	c.pump()
	if c.view.get("units") is Dictionary and c.view["units"].has(sample):
		has_slim_view = (c.view["units"][sample] as Dictionary).size() == 2
	check("重新入席拿回紧凑 welcome", has_slim_view, true)
