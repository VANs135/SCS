extends SceneTree

## 终局盘面相同，先前的控制、增援和补给经历仍能改变结算。
const Session = preload("res://scripts/net/match_session.gd")
const Mirror = preload("res://scripts/net/view_mirror.gd")
var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, " got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	_rostov()
	_fj()
	_afb()
	print("VICTORY HISTORY FAILS=", fails)
	quit(1 if fails else 0)


func _load(work: String, sid: String) -> GameState:
	var s := GameState.new()
	check(work + " " + sid, s.load_work(work, sid, 1941), true)
	return s


func _mirror(s: GameState, sides: Dictionary, work: String, sid: String) -> GameState:
	var host := Session.new()
	check(sid + " 裁判会话", host.setup_new(s, sides)["ok"], true)
	var guest := _load(work, sid)
	var view: Dictionary = JSON.parse_string(JSON.stringify(host.view_for("b")))
	check(sid + " 新客户端接收完整局面", Mirror.apply(guest, view), true)
	return guest


func _rostov() -> void:
	var s := _load("rostov-41", "2.4")
	var opening: int = s.compute_vp()["vp"]
	s.push_undo("收复罗斯托夫")
	s.set_control("45.08", "soviet")
	check("2.4 失去一格后，全城从 15 降为 5，进入奖励仍保留", s.compute_vp()["vp"], opening - 10)
	check("2.4 撤回恢复全城分", s.undo() and s.compute_vp()["vp"] == opening, true)
	s.set_control("46.09", "soviet")
	# 2.4 Shakhty/Novoshakhtinsk/Sverdlovsk 开局即在苏军手里，改用三处德军地点验保底分：
	# 罗斯托夫 15→5、Novocherkassk 5→2，Taganrog/Stalino 无 enterVp 保底。
	s.set_control("54.13", "soviet")
	s.set_control("29.08", "soviet")
	s.set_control("7.29", "soviet")
	check("2.4 四处失守，仅罗斯托夫与 Novocherkassk 保留保底分", s.compute_vp()["vp"], opening - 19)
	var guest := _mirror(s, {"a": "axis", "b": "soviet"}, "rostov-41", "2.4")
	check("2.4 重连仍保留开局占领分", guest.compute_vp()["vp"], opening - 19)
	for sid in ["2.1", "2.3"]:
		s = _load("rostov-41", sid)
		var start: int = s.compute_vp()["vp"]
		s.set_control("45.08", "axis")
		s.set_control("45.08", "soviet")
		check(sid + " 只进入一格又撤出只得 3 分", s.compute_vp()["vp"], start + 3)
		for hx in ["45.08", "45.09", "46.08", "46.09", "47.09"]:
			s.set_control(hx, "axis")
		check(sid + " 全城加进入奖励", s.compute_vp()["vp"], start + 18)
		s.set_control("47.09", "soviet")
		check(sid + " 失守后不与完整控制分叠加", s.compute_vp()["vp"], start + 8)
	s = _load("rostov-41", "2.2")
	s.unit_state.clear()
	s.game_over = true
	for hx in ["42.10", "54.13", "29.24", "24.29"]:
		s.set_control(hx, "axis")
	check("2.2 四分苏胜", s.vp_summary().ends_with("苏军胜利"), true)
	s.set_control("45.09", "axis")
	check("2.2 五分德胜", s.vp_summary().ends_with("德军胜利"), true)


func _fj() -> void:
	for sid in ["5.1", "5.2"]:
		var game := _load("fallschirmjaeger", sid)
		check(sid + " 进行中不发布胜方", game.compute_vp().get("result", ""), "")
		game.game_over = true
		check(sid + " 终局才判胜", game.compute_vp().get("result", "") != "", true)
	var s := _load("fallschirmjaeger", "5.3")
	var start: int = s.compute_vp()["axis"]
	# 勘误 19，D 区增援只入场一枚就付整组代价。新客户端看不到阵亡单位的在场记录。
	s._place_unit("C105", "56.32", false)
	check("5.3 使用 D 区增援的第一枚就计 2 分", s.compute_vp()["axis"], start + 2)
	s.eliminate_unit("C105")
	check("5.3 该枚阵亡仍计 2 分", s.compute_vp()["axis"], start + 2)
	s.vp_ledger["airlift"]["lost"] = 5
	s.phase = GameState.Phase.PRE_BARRAGE
	s.begin_phase()
	var sides := {"a": "axis", "b": "allied"}
	var guest := _mirror(s, sides, "fallschirmjaeger", "5.3")
	check("5.3 空中弹幕时重连保留运输机损失分", guest.compute_vp()["allied"], 1)
	check("5.3 刚连入的客户端保留阵亡增援代价", guest.compute_vp()["axis"], start + 2)
	s.game_over = true
	s.phase = GameState.Phase.DG_REMOVAL
	guest = _mirror(s, sides, "fallschirmjaeger", "5.3")
	check("5.3 重连终局明细与裁判相同", guest.vp_summary(), s.vp_summary())


func _afb() -> void:
	var s := _load("autumn-for-barbarossa", "5.0")
	var p = s.profile
	var hx := "A.42.0"
	check("AFB 苏军初始控制 40 分", s.compute_vp()["vp"], 40)
	s.unit_state.clear()
	s._place_unit("C001", "A.42.1", false)
	s.invalidate_zoc()
	s.push_undo("占领补给源")
	s.advance_after_combat(hx, ["C001"])
	check("AFB 德军战后推进进入补给源", s.unit_state["C001"]["hex"], hx)
	check("AFB 进入日兹德拉扣 1 分", s.compute_vp()["vp"], 39)
	s.eliminate_unit("C001")
	s.set_control(hx, "soviet")
	check("AFB 苏军夺回后恢复胜利点", s.compute_vp()["vp"], 40)
	check("AFB 苏军夺回后补给源仍失效", p.supply_sources(s.hexes, "soviet").has(hx), false)
	var guest := _mirror(s, {"a": "axis", "b": "soviet"}, "autumn-for-barbarossa", "5.0")
	check("AFB 重连保留失效补给源", guest.profile.supply_sources(guest.hexes, "soviet").has(hx), false)
	var legacy := s._capture_state()
	legacy["work_state"].erase("dead_supply")
	guest._restore_state(legacy)
	check("AFB 旧档从德军进入记录恢复补给源失效", not guest.supply_sources("soviet").has(hx), true)
	check("AFB 可撤回占领", s.undo(), true)
	check("AFB 撤回至德军进入前补给源恢复", p.supply_sources(s.hexes, "soviet").has(hx), true)
	# 放置两枚补员后按原顺序撤销，最后一枚应恢复该格的原控制方和补给能力。
	p._repl_drawn["axis"] = ["C002", "C003"]
	s.set_control(hx, "soviet")
	for uid in ["C002", "C003"]:
		check(uid + " 可放在友军相邻的补给源", p.replacement_place_drawn(s, "axis", uid, hx)["ok"], true)
	check("德军补员入场关闭补给源", s.supply_sources("soviet").has(hx), false)
	check("首枚退回待放栏", p.replacement_return_drawn(s, "axis", "C002")["ok"], true)
	check("仍有德军在场时不恢复补给源", s.supply_sources("soviet").has(hx), false)
	check("末枚退回待放栏", p.replacement_return_drawn(s, "axis", "C003")["ok"], true)
	check("补员全部撤销后恢复原控制方", s.control_of(hx), "soviet")
	check("补员全部撤销后恢复原补给源", s.supply_sources("soviet").has(hx), true)
	check("撤销的补员不留下德军进入记录", s.entered["axis"].has(hx), false)
	s.set_control("A.25.13", "axis")
	check("AFB 斯摩棱斯克第一格独立计分", s.compute_vp()["vp"], 39)
	s.set_control("A.25.14", "axis")
	check("AFB 斯摩棱斯克两格共 3 分", s.compute_vp()["vp"], 37)
	s.set_control("A.25.13", "soviet")
	check("AFB 只夺回第一格", s.compute_vp()["vp"], 38)
	s.game_over = true
	var remaining := 40
	var levels := {30: "苏军决定性胜利", 29: "苏军重大胜利", 27: "苏军重大胜利", 26: "苏军小胜",
		23: "苏军小胜", 22: "历史结局（平局）", 21: "德军小胜", 18: "德军小胜", 17: "德军重大胜利",
		15: "德军重大胜利", 14: "德军决定性胜利"}
	s.control.clear()
	var locs: Array = s.scenario["victory"]["locations"]
	for points in [2, 1]:
		for loc in locs:
			if points == 2 and remaining == 30:
				break
			if int(loc["vp"]) != points:
				continue
			s.set_control(loc["hex"], "axis")
			remaining -= points
			if levels.has(remaining):
				check("AFB %d 分" % remaining, s.vp_summary().ends_with(levels[remaining]), true)
				levels.erase(remaining)
	check("AFB 胜级边界全部覆盖", levels.size(), 0)
