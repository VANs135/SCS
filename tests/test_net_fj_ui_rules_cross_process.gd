extends SceneTree

## FJ 联机真实两进程 UI 人工点击专项：
##  - 5.3 体育场/村庄特殊伞降 + 水上飞机：轴心在真实 main.tscn 空运窗点算子/落点/结算，
##    盟军与轴心按各自 pending 在窗口/盘面点击作答，直至空降波次关闭；
##  - 5.2 条件空运：用预置存档让机场已满足解锁条件，轴心点条件空运算子与机场；
##  - 专规右键菜单：黄金装车、重组、撤离按钮、2.9 运河架桥菜单→盘面点格边，
##    均通过真实 app 的 PopupMenu 信号或撤离按钮触发裁判命令，并在两进程核对镜像。
##
## 运行：godot --headless --path . --script res://tests/test_net_fj_ui_rules_cross_process.gd

const Launcher = preload("res://scripts/net/match_launcher.gd")
const SessionScript = preload("res://scripts/net/match_session.gd")
const StoreScript = preload("res://scripts/net/match_store.gd")

const WORK := "fallschirmjaeger"
const SEATS := {"a": "axis", "b": "allied"}

var passes := 0
var fails := 0


func check(label: String, got, want) -> void:
	if got == want:
		passes += 1
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}


func _wait_file(path: String, timeout_ms: int = 20000) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		if FileAccess.file_exists(path):
			return true
		await create_timer(0.05).timeout
	return FileAccess.file_exists(path)


func _wait_pid_gone(pid: int, timeout_ms: int = 5000) -> bool:
	var deadline := Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		if not OS.is_process_running(pid):
			return true
		await create_timer(0.05).timeout
	return not OS.is_process_running(pid)


func _isolate(g: GameState) -> void:
	g.unit_state.clear()
	g.control.clear()
	g.vp_ledger["pow"] = {}
	g.vp_ledger["truckLoads"] = {}
	g.vp_ledger["truckStart"] = {}
	g.vp_ledger.erase("goldCarrier")
	g.vp_ledger["reorganized"] = {}
	g.engineer_works.clear()
	g.vp_ledger["fjFire"] = {"standing": {}, "aa": {}}
	g.vp_ledger["fjEngineer"] = {"used": 0, "pending": {}}
	g.invalidate_zoc()


func _phase(g: GameState, phase: int, side: String, turn: int) -> void:
	g.active_side = side
	g.phase = phase as GameState.Phase
	g.turn = turn
	g.begin_phase()
	g.reinforcement_choices.clear()
	g.reinforcement_hold_pending = false
	g.overstack_pending.clear()


func _preseed(save_dir: String, mid: String, scen: String, seed_v: int,
		mode: String) -> Dictionary:
	var store = StoreScript.new()
	store.setup(save_dir, mid)
	var g := GameState.new()
	if not g.load_work(WORK, scen, seed_v):
		return {"ok": false, "error": "load_work failed"}
	var info := {}
	match mode:
		"gold":
			_isolate(g)
			g._place_unit("C106", "32.18", false)
			g._place_unit("fj-gold", "32.18", false)
			_phase(g, GameState.Phase.MOVEMENT, "allied", 3)
		"reorganize":
			_isolate(g)
			g._place_unit("C024", "49.16", false)
			g._place_unit("C106", "49.16", true)
			_phase(g, GameState.Phase.REORGANIZATION, "allied", 3)
		"evacuate":
			_isolate(g)
			g._place_unit("C029", "59.17", false)
			_phase(g, GameState.Phase.MOVEMENT, "allied", 3)
			info["canEvacuate"] = bool(g.profile.can_evacuate(g, "C029"))
		"canal_bridge":
			_isolate(g)
			g._place_unit("C261", "2.31", false)
			_phase(g, GameState.Phase.MOVEMENT, "axis", 10)
			info["engineerAvailable"] = int(g.profile.engineers.available())
			info["canalOptions"] = g.profile.engineers.canal_options("C261").size()
		"conditional":
			_isolate(g)
			g.control["49.16"] = "axis"
			var fields := {}
			if g.airdrop_mod != null:
				for hx in g.airdrop_mod.fields.keys():
					fields[str(hx)] = true
			var pool: Array = []
			for raw_hx in g.hexes:
				var hx := str(raw_hx)
				if g.profile.in_play_area(hx) and not fields.has(hx):
					pool.append(hx)
			var idx := 0
			var placed := 0
			if g.airdrop_mod != null:
				for raw_uid in g.airdrop_mod.reserve.keys():
					var uid := str(raw_uid)
					var hx2 := ""
					while idx < pool.size():
						hx2 = str(pool[idx])
						idx += 1
						break
					if hx2 == "":
						continue
					g._place_unit(uid, hx2, false)
					if g.unit_state.has(uid) and str(g.unit_state[uid].get("hex", "")) != "":
						placed += 1
			info["reservePlaced"] = placed
			info["reserveTotal"] = g.airdrop_mod.reserve.size() if g.airdrop_mod != null else 0
			g.active_side = "axis"
			g.phase = GameState.Phase.AIR_DROP
			g.turn = 1
			g.begin_phase()
			g.reinforcement_choices.clear()
			g.reinforcement_hold_pending = false
			g.overstack_pending.clear()
			if g.airdrop_mod != null:
				info["unlocked"] = bool(g.vp_ledger["airlift"].get("conditionalUnlocked", false))
				var cond_ids := {}
				for entry in g.airdrop_mod.scenario.get("conditionalAirLanding", {}).get("units", []):
					cond_ids[str(entry.get("unitId", ""))] = true
				var roster_has := false
				for raw_uid in g.airdrop_mod.airdrop_roster():
					if cond_ids.has(str(raw_uid)):
						roster_has = true
						break
				info["rosterHasConditional"] = roster_has
		_:
			return {"ok": false, "error": "unknown preseed mode: " + mode}
	var session = SessionScript.new()
	var r: Dictionary = session.setup_new(g, SEATS, store, WORK, scen)
	store.release_lock()
	r["decisionEmpty"] = session.decision.is_empty()
	r["info"] = info
	return r


func _client_args(invite_file: String, seat: String, scen: String,
		out_path: String, final_path: String, go_path: String,
		done_path: String, action: String, op: String) -> PackedStringArray:
	var args := PackedStringArray([
		"--headless", "--path", ProjectSettings.globalize_path("res://"),
		"--script", "res://tests/net_client_proc.gd", "--",
		"--invite-file=" + invite_file, "--seat=" + seat,
		"--work=" + WORK, "--scenario=" + scen,
		"--out=" + out_path, "--final=" + final_path,
		"--go=" + go_path, "--done=" + done_path, "--action=" + action,
	])
	if op != "":
		args.append("--op=" + op)
	return args


func _run_pair(case_name: String, scen: String, seed_v: int,
		preseed_mode: String, action: String, op: String,
		timeout_ms: int = 90000) -> Dictionary:
	var root := ProjectSettings.globalize_path(
		"user://net_tests/%s_%d" % [case_name, Time.get_ticks_usec()])
	DirAccess.make_dir_recursive_absolute(root)
	var save_dir := root.path_join("saves")
	var invite_path := root.path_join("invite.json")
	var cfg_path := root.path_join("match_config.json")
	var port: int = Launcher.pick_port(8090)
	if port <= 0:
		return {"ok": false, "error": "no port"}
	var mid := "m_%s_%d" % [case_name, Time.get_ticks_msec()]
	var preseed := {}
	if preseed_mode != "":
		preseed = _preseed(save_dir, mid, scen, seed_v, preseed_mode)
		if not bool(preseed.get("ok", false)) or not bool(preseed.get("decisionEmpty", false)):
			return {"ok": false, "error": "preseed failed: " + str(preseed),
				"preseed": preseed}
	var start := {
		"workId": WORK, "scenarioId": scen, "seed": seed_v, "matchId": mid,
		"seats": SEATS,
	}
	var cfg: Dictionary = Launcher.config_for(start, port, save_dir,
		invite_path, "127.0.0.1", {"inviteRefreshSec": 1})
	if not Launcher.write_config(cfg_path, cfg):
		return {"ok": false, "error": "write config failed"}
	var match_args := PackedStringArray([
		"--headless", "--path", ProjectSettings.globalize_path("res://"),
		"--script", "res://server/match_main.gd", "--",
		"--config=" + cfg_path,
	])
	var match_pid := OS.create_process(OS.get_executable_path(), match_args)
	if match_pid <= 0:
		return {"ok": false, "error": "server spawn failed"}
	if not await _wait_file(invite_path, 20000):
		OS.kill(match_pid)
		return {"ok": false, "error": "invite missing"}
	var invites: Dictionary = _read_json(invite_path)
	var invite_a := root.path_join("invite_a.txt")
	var invite_b := root.path_join("invite_b.txt")
	var fa := FileAccess.open(invite_a, FileAccess.WRITE)
	fa.store_string(str(invites.get("a", "")))
	fa.close()
	var fb := FileAccess.open(invite_b, FileAccess.WRITE)
	fb.store_string(str(invites.get("b", "")))
	fb.close()
	var done_path := root.path_join("done.json")
	var out_a := root.path_join("ready_a.json")
	var out_b := root.path_join("ready_b.json")
	var final_a := root.path_join("final_a.json")
	var final_b := root.path_join("final_b.json")
	var go_a := root.path_join("go_a")
	var go_b := root.path_join("go_b")
	var pid_a := OS.create_process(OS.get_executable_path(),
		_client_args(invite_a, "a", scen, out_a, final_a, go_a, done_path, action, op))
	var pid_b := OS.create_process(OS.get_executable_path(),
		_client_args(invite_b, "b", scen, out_b, final_b, go_b, done_path, action, op))
	var result := {"ok": false, "preseed": preseed, "root": root}
	if pid_a <= 0 or pid_b <= 0:
		result["error"] = "client spawn failed"
	else:
		var got_a := await _wait_file(out_a, 20000)
		var got_b := await _wait_file(out_b, 20000)
		if not got_a or not got_b:
			result["error"] = "ready timeout"
		else:
			var ga := FileAccess.open(go_a, FileAccess.WRITE)
			ga.store_string("go")
			ga.close()
			var gb := FileAccess.open(go_b, FileAccess.WRITE)
			gb.store_string("go")
			gb.close()
			var done_a := await _wait_file(final_a, timeout_ms)
			var done_b := await _wait_file(final_b, timeout_ms)
			result["ready_a"] = _read_json(out_a)
			result["ready_b"] = _read_json(out_b)
			result["final_a"] = _read_json(final_a)
			result["final_b"] = _read_json(final_b)
			result["ok"] = done_a and done_b
			if not done_a or not done_b:
				result["error"] = "final timeout"
	for pid in [pid_a, pid_b]:
		if pid > 0 and OS.is_process_running(pid):
			OS.kill(pid)
	if match_pid > 0 and OS.is_process_running(match_pid):
		OS.kill(match_pid)
	result["serverGone"] = await _wait_pid_gone(match_pid, 5000)
	return result


func _leader_of(final_a: Dictionary, final_b: Dictionary) -> Dictionary:
	var aa: Dictionary = final_a.get("action", {})
	var bb: Dictionary = final_b.get("action", {})
	if str(aa.get("role", "")) == "leader":
		return {"leader": aa, "follower": bb, "final": final_a}
	if str(bb.get("role", "")) == "leader":
		return {"leader": bb, "follower": aa, "final": final_b}
	return {"leader": {}, "follower": {}, "final": {}}


func _check_run_common(label: String, r: Dictionary) -> Dictionary:
	check(label + " 两进程收尾", bool(r.get("ok", false)), true)
	if not bool(r.get("ok", false)):
		print("  detail: ", r.get("error", ""), " / ", r.get("preseed", {}))
		return {}
	var ra: Dictionary = r.get("ready_a", {})
	var rb: Dictionary = r.get("ready_b", {})
	check(label + " 轴心 ready", bool(ra.get("ok", false)), true)
	check(label + " 盟军 ready", bool(rb.get("ok", false)), true)
	check(label + " 同一对局", str(ra.get("matchId", "")), str(rb.get("matchId", "")))
	check(label + " 初始 seq 一致", int(ra.get("seq", -2)), int(rb.get("seq", -1)))
	var fa: Dictionary = r.get("final_a", {})
	var fb: Dictionary = r.get("final_b", {})
	check(label + " 最终 seq 一致", int(fa.get("seq", -2)), int(fb.get("seq", -1)))
	check(label + " 裁判进程退出", bool(r.get("serverGone", false)), true)
	return {"final_a": fa, "final_b": fb, "rh": (fa.get("action", {}) as Dictionary)}


func _run() -> void:
	# ---------------------------------------------------------- 1) 5.3 特殊伞降 + 水上飞机
	print("-- 5.3 特殊伞降与水上飞机（真实两进程 UI）")
	var r1: Dictionary = await _run_pair("fj53_special_ui", "5.3", 5301,
		"", "fj_ui_special", "", 120000)
	var c1: Dictionary = _check_run_common("5.3特殊", r1)
	if not c1.is_empty():
		var la: Dictionary = _leader_of(c1.final_a, c1.final_b)
		var leader: Dictionary = la.leader
		var follower: Dictionary = la.follower
		check("5.3 轴心 UI 安排 3 单特殊目标", (leader.get("planned", []) as Array).size(), 3)
		check("5.3 空降波次关闭", bool(leader.get("closed", false)), true)
		check("5.3 轴心进程成功", bool(leader.get("ok", false)), true)
		check("5.3 盟军进程成功", bool(follower.get("ok", false)), true)
		var landed_l: Dictionary = leader.get("landed", {})
		var landed_f: Dictionary = follower.get("landed", {})
		var kinds: Array = []
		for sp in leader.get("targets", []):
			var uid := str(sp.get("uid", ""))
			var hx := str(sp.get("hex", ""))
			kinds.append(str(sp.get("kind", "")))
			check("5.3 %s 落在点击格" % uid, str(landed_l.get(uid, "")), hx)
		check("5.3 三类特殊目标各一", kinds, ["stadium", "village", "seaplane"])
		check("5.3 体育场排带 stadium_jumper", bool(leader.get("stadiumJumper", false)), true)
		check("5.3 盟军端也带 stadium_jumper", bool(follower.get("stadiumJumper", false)), true)
		check("5.3 双端落点镜像一致", landed_f, landed_l)

	# ---------------------------------------------------------- 2) 5.2 条件空运
	print("-- 5.2 条件空运（真实两进程 UI）")
	var r2: Dictionary = await _run_pair("fj52_cond_ui", "5.2", 5304,
		"conditional", "fj_ui_conditional", "", 120000)
	var pre2: Dictionary = r2.get("preseed", {})
	var info2: Dictionary = pre2.get("info", {})
	check("5.2 预置原有空降部队到位", int(info2.get("reservePlaced", -1)),
		int(info2.get("reserveTotal", -2)))
	check("5.2 预置条件空运已解锁", bool(info2.get("unlocked", false)), true)
	check("5.2 预置名册含条件单位", bool(info2.get("rosterHasConditional", false)), true)
	var c2: Dictionary = _check_run_common("5.2条件", r2)
	if not c2.is_empty():
		var lb: Dictionary = _leader_of(c2.final_a, c2.final_b)
		var leader2: Dictionary = lb.leader
		var follower2: Dictionary = lb.follower
		var cond_uid := str(leader2.get("condUid", ""))
		var land_hx := str(leader2.get("hex", ""))
		var landed2: Dictionary = leader2.get("landed", {})
		var landed2f: Dictionary = follower2.get("landed", {})
		check("5.2 轴心点中条件单位", cond_uid != "", true)
		check("5.2 轴心点中机场格", land_hx != "", true)
		check("5.2 轴心进程成功", bool(leader2.get("ok", false)), true)
		check("5.2 盟军进程成功", bool(follower2.get("ok", false)), true)
		check("5.2 条件单位落到点击机场", str(landed2.get(cond_uid, "")), land_hx)
		check("5.2 双端条件单位落点一致", landed2f, landed2)

	# ---------------------------------------------------------- 3) 专规右键菜单：黄金
	print("-- 5.3 右键菜单：黄金装载（真实两进程 UI）")
	var r3: Dictionary = await _run_pair("fj53_gold_menu_ui", "5.3", 5310,
		"gold", "fj_ui_menu", "gold", 60000)
	var c3: Dictionary = _check_run_common("5.3黄金", r3)
	if not c3.is_empty():
		var lg: Dictionary = _leader_of(c3.final_a, c3.final_b)
		var lead_g: Dictionary = lg.leader
		var follow_g: Dictionary = lg.follower
		check("5.3 黄金菜单点击成功", bool(lead_g.get("ok", false)), true)
		check("5.3 黄金菜单项为 gold", str(lead_g.get("clicked", {}).get("id", "")), "gold")
		check("5.3 黄金轴心端镜像", str(lead_g.get("state", {}).get("goldCarrier", "")), "C106")
		check("5.3 黄金轴心端移动判定", bool(lead_g.get("state", {}).get("movesGold", false)), true)
		check("5.3 黄金盟军端镜像", str(follow_g.get("state", {}).get("goldCarrier", "")), "C106")
		check("5.3 黄金盟军端移动判定", bool(follow_g.get("state", {}).get("movesGold", false)), true)

	# ---------------------------------------------------------- 4) 专规右键菜单：重组
	print("-- 5.3 右键菜单：重组（真实两进程 UI）")
	var r4: Dictionary = await _run_pair("fj53_reorg_menu_ui", "5.3", 5312,
		"reorganize", "fj_ui_menu", "reorganize", 60000)
	var c4: Dictionary = _check_run_common("5.3重组", r4)
	if not c4.is_empty():
		var lr: Dictionary = _leader_of(c4.final_a, c4.final_b)
		var lead_r: Dictionary = lr.leader
		var follow_r: Dictionary = lr.follower
		var click_r: Dictionary = lead_r.get("clicked", {})
		check("5.3 重组菜单点击成功", bool(lead_r.get("ok", false)), true)
		check("5.3 重组菜单项带 uid/item", [str(click_r.get("id", "")),
			str(click_r.get("uid", "")), str(click_r.get("item", ""))],
			["reorganize", "C024", "C106"])
		check("5.3 重组后 C106 满步", bool(lead_r.get("state", {}).get("c106StepLost", true)), false)
		check("5.3 重组盟军端镜像满步",
			bool(follow_r.get("state", {}).get("c106StepLost", true)), false)

	# ---------------------------------------------------------- 5) 撤离按钮
	print("-- 5.2 撤离按钮（真实两进程 UI）")
	var r5: Dictionary = await _run_pair("fj52_evac_ui", "5.2", 5315,
		"evacuate", "fj_ui_menu", "evacuate", 60000)
	var pre5: Dictionary = r5.get("preseed", {})
	check("5.2 预置满足撤离条件",
		bool(pre5.get("info", {}).get("canEvacuate", false)), true)
	var c5: Dictionary = _check_run_common("5.2撤离", r5)
	if not c5.is_empty():
		var le: Dictionary = _leader_of(c5.final_a, c5.final_b)
		var lead_e: Dictionary = le.leader
		var follow_e: Dictionary = le.follower
		check("5.2 撤离按钮点击成功", bool(lead_e.get("ok", false)), true)
		check("5.2 撤离按钮项", str(lead_e.get("clicked", {}).get("id", "")), "evacuate")
		check("5.2 撤离后轴心端已离场",
			[str(lead_e.get("state", {}).get("c029Hex", "x")),
				bool(lead_e.get("state", {}).get("c029Exited", false))], ["", true])
		check("5.2 撤离后盟军端已离场",
			[str(follow_e.get("state", {}).get("c029Hex", "x")),
				bool(follow_e.get("state", {}).get("c029Exited", false))], ["", true])

	# ---------------------------------------------------------- 6) 运河架桥菜单 -> 点格边
	print("-- 5.3 右键菜单：运河架桥→点格边（真实两进程 UI）")
	var r6: Dictionary = await _run_pair("fj53_canal_menu_ui", "5.3", 5320,
		"canal_bridge", "fj_ui_menu", "canal_bridge", 60000)
	var pre6: Dictionary = r6.get("preseed", {})
	check("5.3 预置有架桥队", int(pre6.get("info", {}).get("engineerAvailable", 0)) >= 1, true)
	check("5.3 预置有运河候选边", int(pre6.get("info", {}).get("canalOptions", 0)) >= 1, true)
	var c6: Dictionary = _check_run_common("5.3架桥", r6)
	if not c6.is_empty():
		var lc: Dictionary = _leader_of(c6.final_a, c6.final_b)
		var lead_c: Dictionary = lc.leader
		var follow_c: Dictionary = lc.follower
		var click_c: Dictionary = lead_c.get("clicked", {})
		var edge_hx := str(click_c.get("hex", ""))
		check("5.3 运河架桥菜单点击成功", bool(lead_c.get("ok", false)), true)
		check("5.3 菜单进入工兵态并点边",
			[str(click_c.get("engineerKind", "")), edge_hx != ""],
			["canal_bridge", true])
		check("5.3 点边后退出工兵态", bool(lead_c.get("engModeAfter", true)), false)
		check("5.3 轴心端记下架桥作业",
			[bool(lead_c.get("state", {}).get("engineerPending", false)),
				str(lead_c.get("state", {}).get("engineerFrom", "")),
				str(lead_c.get("state", {}).get("engineerTo", ""))],
			[true, "2.31", edge_hx])
		check("5.3 盟军端镜像架桥作业",
			[bool(follow_c.get("state", {}).get("engineerPending", false)),
				str(follow_c.get("state", {}).get("engineerFrom", "")),
				str(follow_c.get("state", {}).get("engineerTo", ""))],
			[true, "2.31", edge_hx])

	print("\n%d passed, %d failed" % [passes, fails])
	quit(0 if fails == 0 else 1)