extends "res://tests/test_staff_auto.gd"

const Opponent=preload("res://scripts/ai/ai_opponent.gd")
const Commander=preload("res://scripts/ai/ai_commander.gd")

class Fake:
	extends "res://scripts/ai/deepseek_staff.gd"
	var sent:=[]
	var outcome:=HTTPRequest.RESULT_SUCCESS
	var available:=true
	var answer:={"choice":1}
	var stale: GameState
	func has_key() -> bool:
		return available
	func _resolve_key(_entered: String) -> String:
		return "fake-opponent-test"
	func _post(http: HTTPRequest, _headers: PackedStringArray, body: String) -> Error:
		sent.append(JSON.parse_string(body))
		if stale!=null:
			stale.invalidate_zoc()
		var data:={"choices":[{"finish_reason":"stop","message":{"content":JSON.stringify(answer)}}]}
		http.emit_signal.call_deferred("request_completed",outcome,200,PackedStringArray(),JSON.stringify(data).to_utf8_buffer())
		return OK


func _board(work: String, scenario: String) -> void:
	s=GameState.new()
	check("load "+work,s.load_work(work,scenario,1944))
	s.setup_auto_all()
	s.dz_active=false
	s.setup_active=false
	s.reinforcement_hold_pending=false
	s.phase=GameState.Phase.MOVEMENT


func _ai(side: String, level:="veteran"):
	s.active_side=side
	s.invalidate_zoc()
	var ai:=Commander.new()
	ai.setup(s,side,level)
	ai.begin_half_turn()
	return ai


func _works() -> void:
	for pair in [["rostov-41","2.1"],["autumn-for-barbarossa","5.0"],["fallschirmjaeger","5.1"],["it-never-snows","5.12"]]:
		_board(pair[0],pair[1])
		var offers:=0
		for side in s.profile.side_ids():
			var ai=_ai(side)
			var before:=[s.control.duplicate(true),s.unit_state.duplicate(true),s.rng.state,s.state_revision]
			var frame:=Opponent.new().prepare(ai)
			var title: String=pair[0]+" "+side
			print(title," ",frame.get("facts",{})," goals ",ai.brain.planner.goal_weights().size())
			check(title+" read only",before==[s.control,s.unit_state,s.rng.state,s.state_revision])
			if frame.is_empty():
				continue
			offers+=1
			check(title+" bounded options",frame.facts.options.size() in [2,3,4] and frame.facts.side==side)
			check(title+" private fields excluded",["uid","hex","lead","origin","orders","seed","history","control","intent","roll"].all(func(k):return not JSON.stringify(frame.facts).contains('"'+k+'"')))
			for bad in [{},{"choice":false},{"choice":0},{"choice":"1"},{"choice":1.2},{"choice":5},{"choice":1,"target":"anything"}]:
				check(title+" rejects "+str(bad),not Opponent.apply(ai,frame,bad))
			check(title+" accepts",Opponent.apply(ai,frame,{"choice":1.0}))
			var plan: Dictionary=frame.plans[0]
			var planner=ai.brain.planner
			planner.ensure()
			if plan.has("hex"):
				check(title+" affects local priorities",planner.opponent.hex==plan.hex and planner.goal_weights().get(plan.hex,0)>=6)
				if pair[0]=="rostov-41" and side=="axis":
					var lead: String=plan.lead
					var origin: String=s.unit_state[lead].hex
					for step in 140:
						if s.unit_state[lead].hex!=origin or not ai.step().get("acted",false):
							break
					check(title+" operational lead actually advances",HexGrid.distance(s.unit_state[lead].hex,plan.hex)<HexGrid.distance(origin,plan.hex))
					check(title+" no overstack",not s.has_overstack_pending(side))
					s.turn+=1
					planner.ensure()
					check(title+" does not persist into new operation",planner.opponent.is_empty())
					s.turn-=1
			s.invalidate_zoc()
			check(title+" stale reply",not Opponent.apply(ai,frame,{"choice":1}))
		check(pair[0]+" offers at least one operational choice",offers>0)
		s.airdrop_mod=null
		s.bridges_mod=null


func _fj_bridge() -> void:
	_board("fallschirmjaeger","5.1")
	s.unit_state.clear()
	s.turn=2
	s._place_unit("C231","13.17",false)
	s._place_unit("C233","13.16",false)
	var ai=_ai("axis")
	var frame:=Opponent.new().prepare(ai)
	check("FJ after landing has a choice",not frame.is_empty())
	if not frame.is_empty():
		check("FJ identifies crossing",frame.facts.options.any(func(f):return f.get("bridge",false)))
		check("FJ decision",Opponent.apply(ai,frame,{"choice":1}))
		for step in 10:
			if not ai.step().get("acted",false):
				break
		check("FJ proceeds legally",not s.has_overstack_pending("axis") and ai.counts.move>0)
	s.airdrop_mod=null
	s.bridges_mod=null


func _corridor() -> void:
	_board("it-never-snows","5.12")
	s.unit_state.clear()
	s.active_side="allied"
	s.turn=3
	s.begin_phase()
	for h in s.profile.vp_map_hexes(s):
		s.set_control(h,"allied")
	s._place_unit("INS-0263","E_Bot.5.15",false)
	s._place_unit("INS-0495","E_Top.41.20",false)
	s._place_unit("INS-0491","E_Bot.4.14",false)
	for choice in [1,2]:
		var ai=_ai("allied")
		var initial: Dictionary=ai.brain.planner.corridor.orders.duplicate(true)
		var frame:=Opponent.new().prepare(ai)
		check("preview preserves original allocation",initial==ai.brain.planner.corridor.orders and not ai.brain.planner.corridor._timed)
		print("corridor ",frame.get("facts",{}))
		check("INS actual fork",not frame.is_empty() and frame.plans.size()==2)
		if frame.is_empty():
			continue
		check("INS allocation selected",Opponent.apply(ai,frame,{"choice":choice}))
		var b=ai.brain
		b._build_queue(b._move_targets())
		var mode: String=frame.plans[choice-1].facts.action
		check("INS changes Guards assignment "+mode,b.planner.corridor.orders["INS-0491"].role==("exit" if mode=="rush_exit" else "screen"))
	s.airdrop_mod=null
	s.bridges_mod=null


func _fog() -> void:
	_board("it-never-snows","5.12")
	s.unit_state.clear()
	s.active_side="allied"
	s.turn=3
	s.begin_phase()
	for h in s.profile.vp_map_hexes(s):
		s.set_control(h,"allied")
	s._place_unit("INS-0263","E_Bot.5.15",false)
	s._place_unit("INS-0495","E_Top.41.20",false)
	s._place_unit("INS-0491","E_Bot.4.14",false)
	var previous:={}
	for hidden in ["INS-0064","INS-0102"]:
		s._place_unit(hidden,"E_Bot.5.15",false)
		var ai=_ai("allied")
		var frame:=Opponent.new().prepare(ai)
		check("hidden unit never sent "+hidden,not frame.is_empty() and not str(frame.facts).contains(hidden))
		if not previous.is_empty():
			check("same top and count produce identical request",previous==frame.get("facts"))
		previous=frame.get("facts",{})
		s.unit_state.erase(hidden)
	s.airdrop_mod=null
	s.bridges_mod=null


func _menu() -> void:
	var home=load("res://home.tscn").instantiate()
	root.add_child(home)
	await _settle()
	home._goto("solo")
	home._choose_mode("solo","PVE")
	var box=home.page_root.find_child("ModelOpponent",true,false)
	var ev:=InputEventMouseButton.new()
	ev.button_index=MOUSE_BUTTON_LEFT
	ev.pressed=true
	box.gui_input.emit(ev)
	await _settle()
	check("menu opt in",home.model_opponent)
	home._set_ai_difficulty("historical")
	box=home.page_root.find_child("ModelOpponent",true,false)
	check("historical remains local in menu",box.get_child(0).text.ends_with("关"))
	home._set_ai_difficulty("ace")
	home._choose_side("axis")
	home.child_entered_tree.connect(func(node):
		if node.name=="Main":
			node._staff_client=Fake.new())
	home._start_game("rostov-41","2.1")
	var game=home.get_node("Main")
	check("menu opt in reaches PVE",game.model_opponent and game.ai_difficulty=="ace")
	home.queue_free()
	await _settle()


func _shell() -> void:
	await _mount_work("rostov-41","2.1","soviet")
	app.game_mode="PVE"
	s.active_side="axis"
	s.phase=GameState.Phase.MOVEMENT
	s.invalidate_zoc()
	app.ai=_ai("axis")
	app.ai_side="axis"
	app._ai_running=true
	var client:=Fake.new()
	client.set_context({"key":"hidden","work":"secret"})
	client._history=[{"secret":"袭击左翼"}]
	client._pending_intent="绝密作战计划"
	app._staff_client=client
	check("default opt out",not app._opponent_due())
	app.model_opponent=true
	for level in ["recruit","historical"]:
		app.ai=_ai("axis",level)
		check(level+" remains local",not app._opponent_due())
	app.ai=_ai("axis","ace")
	check("enabled",app._opponent_due())
	await app._opponent_decide()
	check("one request only",client.sent.size()==1 and not app._opponent_due())
	check("no commander history",not str(client.sent).contains("secret") and not str(client.sent).contains("绝密") and client._history.size()==1 and client._pending_intent=="绝密作战计划")
	check("model decision accepted",app._opponent_status=="模型已选案")
	for mode in ["timeout","extra","stale","missing"]:
		app.ai=_ai("axis")
		app._opponent_checked=[]
		client.outcome=HTTPRequest.RESULT_TIMEOUT if mode=="timeout" else HTTPRequest.RESULT_SUCCESS
		client.answer={"choice":1,"order":true} if mode=="extra" else {"choice":1}
		client.stale=s if mode=="stale" else null
		client.available=mode!="missing"
		await app._opponent_decide()
		check(mode+" local fallback",app._opponent_status.ends_with("本地指挥") and app.ai.brain.planner.opponent.is_empty() and not app._opponent_due())
	check("missing key not sent",client.sent.size()==4)
	app._ai_running=false
	# 走一遍真实 PVE 调用循环，避免仅通过直接调用选案函数的测试。
	client.available=true
	app._opponent_checked=[]
	app.ai_march_step=0.001
	app.ai=_ai("axis")
	var count:=client.sent.size()
	app._ai_turn()
	for i in 300:
		if not app._ai_running or (client.sent.size()>count and app.ai.counts.get("move",0)>0):
			break
		await process_frame
	check("PVE loop requests once then moves",client.sent.size()==count+1 and app.ai.counts.get("move",0)>0 and app._opponent_status=="模型已选案")
	app.queue_free()
	await _settle()


func _run() -> void:
	create_timer(180).timeout.connect(func():quit(2))
	_works()
	_fj_bridge()
	_corridor()
	_fog()
	await _menu()
	await _shell()
	print("Opponent failures ",fails)
	quit(int(fails>0))
