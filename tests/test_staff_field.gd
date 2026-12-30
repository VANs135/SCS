extends "res://tests/test_staff_intent.gd"

const Archive=preload("res://scripts/ai/staff_archive.gd")
const LINE:="南翼别冒进，抽点人把后路看好，主力继续往前压"

func _ros() -> void:
	await _open("rostov-41","2.3","axis")
	var before:=[s.state_revision,s.rng.state,s.unit_state.duplicate(true)]
	check("no punctuation",Intent.field_order(LINE.replace("，",""),null)==Intent.field_order(LINE,null))
	check("clause order",Intent.field_order("派一部护路，主力继续往前压，南翼先稳住",null).get("tasks")==["road","south"])
	var local:=Intent.local(s,LINE,null)
	check("ROS direction",local.has("goal"))
	if not local.has("goal"):return
	var wing: Dictionary=local.intent.wing
	var post: Dictionary=local.intent.post
	var push: Dictionary=local.intent.push
	print("ROS ",push," rear ",post," guards ",wing.ids.size())
	check("wing on map",wing.side=="south" and wing.ids.size()>0 and wing.ids.all(func(u):return Intent.Field.north(s,s.unit_state[u].hex)<=Intent.Field.north(s,wing.edge)))
	check("independent post",post.uid not in wing.ids and post.uid!=push.lead and push.lead not in wing.ids and not s.is_armor(post.uid))
	check("behind lead",is_finite(Intent.Field.rear_cost(s,post.hex,push.from,push.hex)) and s.control_of(post.hex)==s.active_side)
	check("limited duration",local.expires==s.turn)
	check("no wing restriction changes direction",Intent.local(s,"主力继续往前压",null).goal.points!=local.goal.points)
	var data:=_order("push","",["south","road"])
	for bad in [_order("push","",["road"]),_order("push","",["north","road"]),_order("push","45.08",["south","road"]),_order("continue","",["south","road"]),_order("push","",["road","south"],"本阶段")]:
		check("reject changed intent",Intent.compile_order(s,LINE,bad,null).has("error"))
	for bad in ["主力不要往前压","十三装别动，主力继续往前压","南翼别冒进，主力继续往前压，北翼也别动","南翼别冒进，抽点人把后路看好，主力继续往前压，放弃斯大林诺"]:
		check("no extra action "+bad,Intent.compile_order(s,bad,data,null).has("error"))
	dock.input.text=LINE
	dock._interpret()
	check("review before sending",dock._review.visible and app._staff_client.sent.is_empty())
	dock._request()
	var events: Array=app._staff_client.sent
	check("minimal event",events==[{"kind":"objective","previous":""}])
	var payload:=Local.payload(events,LINE,{"history":[{"kind":"march","answer":"private"}]})
	check("no board sent",JSON.parse_string(payload.messages[1].content)=={"intent":LINE,"previous":""})
	check("web parity",Web.site_payload(events,LINE,{})=={"events":events,"intent":LINE})
	_reply(data)
	check("same local/model plan",dock._goal_button.visible and dock._plans[0].intent==local.intent and dock._plans[0].goal==local.goal)
	check("roles in preview",post.name in dock._moves.text and push.name in dock._moves.text and "南翼" in dock._moves.text)
	check("read-only",before==[s.state_revision,s.rng.state,s.unit_state] and not app._staff_auto_running)
	var g:=Goal.new()
	check("active guard",g.start(s,local) and g.check(s)=="" and wing.ids.all(func(u):return u in g.mission.guards))
	var simulated:=s.unit_state.duplicate(true)
	var arrivals:=s.unit_state.keys().filter(func(u):return u not in wing.ids and u!=post.uid and u not in push.nearby and s.is_on_map(u) and s.unit_side(u)==s.active_side and s.regular_combat_unit(u) and not s.is_artillery(u) and s.printed_attack(u)>0)
	s.unit_state[post.uid].hex=post.hex
	s.unit_state[arrivals[0]].hex=push.hex
	check("one arrival cannot complete",not g.mission.update(s,g.job,[]).is_empty())
	s.unit_state[arrivals[1]].hex=push.hex
	check("two arrivals with posted guard",g.mission.update(s,g.job,[]).is_empty())
	s.unit_state[post.uid].hex=push.from
	check("missing rear guard blocks completion",not g.mission.update(s,g.job,[]).is_empty())
	s.unit_state=simulated
	g.check(s)
	var saved:=Archive._goal(g)
	var restored:=Archive.unpack_goal(s,saved)
	check("archive retains assignments",restored!=null and restored.mission.spec==g.mission.spec)
	saved.mission.spec.wing.ids.append(post.uid)
	check("overlap rejected",Archive.unpack_goal(s,saved)==null)
	var renewed:=Intent.local(s,"主力继续",g)
	check("pause keeps conditions",renewed.get("intent",{}).get("wing")==wing and renewed.intent.push==push and renewed.intent.post==post)
	app.staff_auto_delay=0
	dock._approve_goal()
	for i in 200:
		await process_frame
		if not app._staff_auto_running or s.phase!=GameState.Phase.MOVEMENT:break
	var advanced: Array=s.unit_state.keys().filter(func(u):return s.is_on_map(u) and s.unit_side(u)==s.active_side and before[2][u].hex!="" and HexGrid.distance(s.unit_state[u].hex,push.hex)<HexGrid.distance(before[2][u].hex,push.hex) and u!=post.uid)
	print("advanced ",advanced," phase ",s.phase)
	check("main body advances",advanced.size()>=2)
	check("rear guard arrives",s.unit_state[post.uid].hex==post.hex)
	check("wing stays",wing.ids.all(func(u):return s.unit_state[u].hex==before[2][u].hex))
	check("suggested lead advances",push.lead in advanced)
	if app._staff_auto_running:dock._stop_auto()


func _others() -> void:
	await _open("autumn-for-barbarossa","5.0","axis")
	var plan:=Intent.local(s,"本阶段主力继续向前推进，南翼原地待命，派一部护路",null)
	check("AFB stage",plan.has("goal") and plan.phase_only and plan.intent.wing.side=="south" and plan.intent.post.uid not in plan.intent.wing.ids)
	dock.input.text=LINE
	dock._interpret()
	dock._request()
	_reply(_order("push","",["road"]))
	check("local fallback retains wing",dock._goal_button.visible and not dock._plans[0].get("interpreted",false) and dock._plans[0].intent.wing.side=="south" and not app._staff_auto_running)
	var prior:=Goal.new()
	check("original accepted",prior.start(s,Goal.draft(s,"两回合内夺取维捷布斯克")))
	var delta:=Intent.compile_order(s,LINE,_order("continue","",["road","south"]),prior)
	print("AFB amendment ",delta.get("error","")," target ",prior.job.points)
	check("resume uses approved target",delta.has("goal") and delta.goal==prior.job and delta.expires==prior.expires and delta.intent.has("wing") and delta.intent.has("post") and not delta.intent.has("push"))
	check("no new limit",Intent.local(s,"本阶段"+LINE,prior).has("error"))
	await _open("fallschirmjaeger","5.1","allied")
	check("FJ orientation",Intent.Field.north(s,"27.19")>Intent.Field.north(s,"5.28"))
	check("FJ no invented enemy",Intent.local(s,LINE,null).has("error"))
	await _open("it-never-snows","5.12","german")
	var ins:=Intent.local(s,"北翼别动，主力继续向前推进",null)
	check("INS ignores exits",ins.has("goal") and ins.intent.wing.side=="north" and not s.is_exit_hex(ins.goal.points[0]) and not s.enemy_units_at(ins.goal.points[0],s.active_side).is_empty())
	check("INS no pressure through held wing",Intent.local(s,LINE,null).has("error"))


func _run() -> void:
	create_timer(180).timeout.connect(func():quit(2))
	await _ros()
	await _others()
	app.queue_free()
	await _settle()
	print("Field failures ",fails)
	quit(int(fails>0))
