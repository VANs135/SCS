extends SceneTree

const Book = preload("res://scripts/ai/ai_order_window.gd")
const Calendar = preload("res://scripts/works/ins/ai_command_calendar.gd")
var fails := 0


func _init() -> void:
	call_deferred("_run")


func check(label: String, ok: bool) -> void:
	print("PASS  " if ok else "FAIL  ", label)
	if not ok:
		fails += 1


func _run() -> void:
	var s := GameState.new()
	if not s.load_work("it-never-snows", "5.1", 1944):
		check("load real INS campaign", false)
		quit(1)
		return
	var first := int(s.scenario.get("firstTurn"))
	var last := int(s.scenario.get("lastTurn"))
	var span := Calendar.window(9, 18, "AM", 9, 19, "PM", first, last)
	check("real scenario spans review", first == 1 and last >= 6)
	check("Sep 18 AM through Sep 19 PM inclusive", span == {"start_turn": 2, "end_turn": 5, "review_turn": 6})
	check("Sep 20 AM maps to review T6", Calendar.turn_for(9,20,"AM",first,last) == 6)
	s.turn = 2
	check("same AM as INS profile", s.profile.time_label(s) == "上午")
	s.turn = 5
	check("same PM as INS profile", s.profile.time_label(s) == "下午")
	check("opening day not arbitrary AM", Calendar.turn_for(9,17,"AM",first,last) == -1)
	check("opening day explicitly accepted", Calendar.turn_for(9,17,"opening",first,last) == 1)
	check("wrong month rejected", Calendar.turn_for(10,18,"AM",first,last) == -1)
	check("reversed range rejected", Calendar.window(9,20,"AM",9,19,"PM",first,last).has("error"))
	check("cannot schedule a review outside scenario", Calendar.window(9,18,"AM",9,19,"PM",first,5).get("error") == "terminal_review_not_supported")

	# 日历映射是真实作品 profile；本测试以固定候选和模拟边界验证账本，
	# 不运行战斗、移动、LLM 或真实存档文件。真实外壳接线另测。
	var initial_units := s.unit_state.duplicate(true)
	var initial_rng := s.rng.state
	var b := Book.new("ins-fixture", "allied", first, last)
	var candidates := {"local-candidate": ["task-a", "task-b", "task-c"]}
	var request := {"id":"window-1","plan_id":"local-candidate","start_turn":2,"end_turn":5}
	check("opponent handover cannot create authorization", b.begin_player_turn(2,"german").is_empty() and not b.install(request,candidates,2,"german"))
	b.begin_player_turn(2,"allied")
	var bad := request.duplicate()
	bad["hex"] = "invented"
	check("reject raw model action fields", not b.install(bad,candidates,2,"allied"))
	bad = request.duplicate()
	bad.plan_id = "unknown"
	check("reject unknown local candidate", not b.install(bad,candidates,2,"allied"))
	bad = request.duplicate()
	bad.start_turn = 2.5
	check("reject fractional turn instead of truncation", not b.install(bad,candidates,2,"allied"))
	check("install one fixed local plan", b.install(request,candidates,2,"allied"))
	check("active only after first own boundary", b.active_order(2,"allied").is_empty())
	check("activate exactly once", b.begin_player_turn(2,"allied").get("event") == "activate")
	check("duplicate boundary does not activate", b.begin_player_turn(2,"allied").is_empty())
	check("second order cannot overlap", not b.install(request,candidates,2,"allied"))
	check("no authorized plan on opponent side", b.active_order(2,"german").is_empty())
	check("local evidence accepted", b.record_progress("window-1","receipt-1","task-a","partial","fixture progress",2,"allied"))
	check("dedup local receipt", b.has_receipt("window-1","receipt-1") and not b.record_progress("window-1","receipt-1","task-a","completed","duplicate",2,"allied"))
	check("cannot record unknown task", not b.record_progress("window-1","r-x","unknown","completed","bad",2,"allied"))
	check("opponent handover no review", b.begin_player_turn(3,"german").is_empty())
	b.begin_player_turn(3,"allied")
	check("same command on T3", b.active_order(3,"allied").get("id") == "window-1")
	b.begin_player_turn(4,"allied")
	check("T4 progress", b.record_progress("window-1","receipt-2","task-a","completed","fixture result",4,"allied"))
	var saved: Variant = JSON.parse_string(JSON.stringify(b.snapshot()))
	var resumed := Book.new("ins-fixture","allied",first,last)
	if not (saved is Dictionary) or not resumed.restore(saved):
		check("JSON roundtrip restores active command", false)
		quit(1)
		return
	check("resume T4 without reactivation", resumed.begin_player_turn(4,"allied").is_empty() and resumed.active_order(4,"allied").get("plan_id") == "local-candidate")
	check("pre-save receipt still consumed", resumed.has_receipt("window-1","receipt-2") and not resumed.record_progress("window-1","receipt-2","task-a","completed","duplicate",4,"allied"))
	check("foreign session cannot adopt order", not Book.new("other-fixture","allied",first,last).restore(saved))
	var malformed: Dictionary = saved.duplicate(true)
	malformed.current.review_turn = 7
	check("bad deadline rejected, prior state kept", not resumed.restore(malformed) and resumed.active_order(4,"allied").get("review_turn") == 6)
	check("T5 still active, no second activation", resumed.begin_player_turn(5,"allied").is_empty() and not resumed.active_order(5,"allied").is_empty())
	check("T5 actual partial evidence", resumed.record_progress("window-1","receipt-3","task-b","partial","fixture blocked progress",5,"allied"))
	check("T6 old order cannot execute before review", resumed.active_order(6,"allied").is_empty())
	check("T6 opposing start does not report", resumed.begin_player_turn(6,"german").is_empty())
	var result := resumed.begin_player_turn(6,"allied")
	check("one actual review at own T6", result.get("event") == "review")
	if result.get("event") != "review":
		quit(1)
		return
	var report: Dictionary = result.report
	check("report has actual review turn", report.actual_review_turn == 6 and report.review_turn == 6 and report.receipts.size() == 3)
	check("report distinguishes actual and missing evidence", report.outcomes["task-a"].status == "completed" and report.outcomes["task-b"].status == "partial" and report.outcomes["task-c"].status == "unverified")
	check("repeat review boundary suppressed", resumed.begin_player_turn(6,"allied").is_empty())
	var direct := Book.new("ins-fixture","allied",first,last)
	check("direct reviewed snapshot restores", direct.restore(resumed.snapshot()))
	var after_review: Variant = JSON.parse_string(JSON.stringify(resumed.snapshot()))
	var loaded := Book.new("ins-fixture","allied",first,last)
	if not (after_review is Dictionary) or not loaded.restore(after_review):
		check("restore reviewed snapshot", false)
		quit(1)
		return
	check("report available after load without emitting again", loaded.begin_player_turn(6,"allied").is_empty() and loaded.report("window-1").get("report_id") == report.report_id and loaded.has_receipt("window-1","receipt-2"))
	var fraction: Dictionary = after_review.duplicate(true)
	fraction.reports["window-1"].actual_review_turn = 6.5
	check("fractional review turn rejected, report kept", not loaded.restore(fraction) and loaded.report("window-1").get("actual_review_turn") == 6)
	var corrupt_report: Dictionary = after_review.duplicate(true)
	corrupt_report.reports["window-1"].outcomes["task-c"].status = "completed"
	check("saved report cannot fabricate completion", not loaded.restore(corrupt_report) and loaded.report("window-1").outcomes["task-c"].status == "unverified")
	check("retired ID cannot be installed again", not loaded.install({"id":"window-1","plan_id":"local-candidate","start_turn":6,"end_turn":7},candidates,6,"allied"))
	check("next command possible after review", loaded.install({"id":"window-2","plan_id":"local-candidate","start_turn":6,"end_turn":7},candidates,6,"allied"))
	loaded.begin_player_turn(6,"allied")
	check("local invalidation stops the task", loaded.invalidate("window-2","fixture invalidated") and loaded.active_order(6,"allied").is_empty())
	check("invalidation does not automatically report", loaded.begin_player_turn(7,"allied").is_empty())
	var stopped := loaded.begin_player_turn(8,"allied")
	check("invalidated order reported at deadline", stopped.get("event") == "review" and stopped.get("report",{}).get("invalidated_reason") == "fixture invalidated")
	check("no rule/board changes or RNG use by scheduler", s.unit_state == initial_units and s.rng.state == initial_rng)
	if fails > 0:
		print("FAILED ", fails)
	else:
		print("ALL PASS")
	quit(1 if fails else 0)
