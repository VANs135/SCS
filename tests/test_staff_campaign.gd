extends SceneTree

const Campaign = preload("res://scripts/ai/staff_campaign.gd")
const Service = preload("res://scripts/ai/deepseek_staff.gd")
const Desk = preload("res://scripts/ai/ai_command_desk.gd")
const FULL := "大肥鱼你记一下，伞兵1师抢占安恒桥，建立桥头堡，坚定守住桥头堡与着陆区，固守待援，82师抢占马斯河桥梁、夺取奈梅亨大桥，101师夺取沿线桥梁并接应30军地面部队，三十军扫清前方德军，确保补给线畅通，与82师会和。"
var app
var s: GameState
var fails := 0


class Offline extends "res://scripts/ai/web_staff.gd":
	var sent := []

	func send(_http: HTTPRequest, _entered: String, _intent: String, events: Array) -> String:
		sent = events
		return ""


func _init() -> void:
	call_deferred("_run")


func check(label: String, ok: bool) -> void:
	print("PASS  " if ok else "FAIL  ",label)
	if not ok:
		fails += 1


func _run() -> void:
	app = load("res://main.tscn").instantiate()
	app._staff_client = Offline.new()
	app.work_id = "it-never-snows"
	app.scenario_id = "5.1"
	app.game_mode = "SOLO"
	app.player_side = "allied"
	app.game_seed = 1944
	root.add_child(app)
	for i in 6:
		await process_frame
	s = app.state
	s.setup_auto_all()
	s.dz_place_historical()
	s.dz_confirm()
	s.dz_active = false
	s.setup_active = false
	s.unit_state.clear()
	s.due_reinforcements.clear()
	s.active_side = "allied"
	s.turn = 2
	s.phase = GameState.Phase.MOVEMENT
	s.reinforcement_hold_pending = false
	s._place_unit("INS-0606","A.46.12",false)
	s._place_unit("INS-0448","E_Top.50.23",false)
	s._place_unit("INS-0359","C.56.6",false)
	s._place_unit("INS-0495","E_Bot.1.13",false)
	s.invalidate_zoc()
	s.begin_phase()
	app.formation_ai_delay = 0.0
	app._select_hex("",false)
	app._refresh()
	var c := Campaign.new()
	var before := s.unit_state.duplicate(true)
	var p := c.parse(s,FULL)
	check("all four assignments, embedded references do not split orders",p.get("directives",{}).size()==4)
	if not p.has("directives"):
		quit(1)
		return
	check("Arnhem road bridge and both banks", "A.49.6" in p.directives["1abn"].tasks[0].points and "A.47.6" in p.directives["1abn"].tasks[0].points)
	check("correct task mapping",p.directives["82abn"].tasks[0].code=="grave" and p.directives["82abn"].tasks[1].code=="nijmegen" and p.directives.xxx_corps.peer=="82abn")
	check("march and holding are separate",p.directives["1abn"].hold and p.directives["1abn"].peer=="xxx_corps")
	var facts := Campaign.facts(p)
	var choices := []
	for e in facts:
		choices.append({"formation":e.formation,"first":2,"posture":"secure"})
	var reply := {"orders":choices,"brief":"先夺桥，确保接应。"}
	check("structured model response",Service.checked_advice(reply,facts).orders==choices)
	choices[1].first=99
	check("no new targets",Service.checked_advice(reply,facts).has("error"))
	choices[1].first=2
	choices[1].formation="1abn"
	check("duplicate formation rejected",Service.checked_advice(reply,facts).has("error"))
	choices[1].formation="82abn"
	reply.brief="这个回合能小胜"
	check("no gaming terms",Service.checked_advice(reply,facts).fallback)
	check("explicit confirmation only",before==s.unit_state and c.orders.is_empty())
	check("long orders accepted",c.install(s,p))
	c.refresh(s)
	check("orders persist until achieved",c.orders.size()==4)
	var one := c.parse(s,"本回合82师夺取奈梅亨大桥")
	c.install(s,one)
	c.refresh(s)
	check("one-turn override",c.orders["82abn"].size()==2 and c.orders["82abn"].back().expires==s.turn)
	s.turn+=1
	c.refresh(s)
	check("restore previous after expiry",c.orders["82abn"].size()==1 and c.orders["82abn"][0].tasks.size()==2)
	var two := c.parse(s,"82师两回合内抢占马斯河桥梁")
	c.install(s,two)
	c.refresh(s)
	check("two-turn deadline inclusive",c.orders["82abn"].back().expires==s.turn+1)
	for h in two.directives["82abn"].tasks[0].points:
		s.set_control(h,"allied")
	s.invalidate_zoc()
	c.refresh(s)
	check("achievement ends override without waiting for expiry",c.orders["82abn"].size()==1)
	for h in p.directives["82abn"].tasks[1].points:
		s.set_control(h,"allied")
	s.invalidate_zoc()
	c.refresh(s)
	check("both bridges finish airborne objective",not c.orders.has("82abn"))
	for h in two.directives["82abn"].tasks[0].points:
		s.set_control(h,"german")
	s.invalidate_zoc()
	check("expired preview rejected",not c.install(s,p))
	var obj := Desk.new()
	check("named objectives use actual map",obj.objective.parse(s,"前往安恒","").points.size()>10)
	check("ambiguous two-city order rejected",obj.objective.parse(s,"前往安恒再到奈梅亨","").has("error"))
	app._refresh()
	var dock = app.staff_dock
	dock.toggle()
	var raw := "三十军向埃因霍温推进，若松镇桥被炸则留工兵修桥，其余部队扫清当面之敌"
	dock.input.text = raw
	dock._interpret_button.pressed.emit()
	check("interpret needs consent",dock._review.visible and app._staff_client.sent.is_empty() and not dock._busy)
	dock._request()
	check("only interpretation requested",app._staff_client.sent==[{"kind":"interpret"}])
	var drafts := {"drafts":[raw,raw.replace("推进","全力推进")]}
	if dock._http:
		dock._http.request_completed.emit(0,200,PackedStringArray(),JSON.stringify(drafts).to_utf8_buffer())
	check("model options are proposals only",dock._plans.size()==2 and dock._next.visible and app.campaign.orders.is_empty())
	dock._cycle()
	check("selected proposal retains guard and objective",dock._index==1 and "松镇桥" in dock._moves.text and "Eindhoven" in dock._moves.text and "快速推进" in dock._moves.text)
	check("cannot alter deadline",c.model_plans(s,"三十军本回合向埃因霍温推进",["三十军向埃因霍温推进"]).is_empty())
	check("model cannot override prohibition",c.model_plans(s,"三十军不得向埃因霍温推进",["三十军向埃因霍温推进"]).is_empty())
	var sent := Service.payload([{"kind":"interpret"}],raw)
	check("desktop sends original intent",JSON.parse_string(sent.messages[1].content)=={"intent":raw})
	check("interpret prompt declares JSON output", "json" in str(sent.messages[0].content).to_lower())
	check("no direct actions accepted",Service.checked_advice({"drafts":[raw],"move":"E42.21"},[{"kind":"interpret"}]).has("error"))
	dock._shortcut(FULL)
	check("dialogue order is a preview",dock._plans.size()==1 and dock._plans[0].has("directives") and app._formation_ai.is_empty())
	dock._preview()
	dock._request()
	check("review sends all four directives",app._staff_client.sent.size()==4 and dock._busy)
	check("review carries only aggregate field data",app._staff_client.sent.all(func(e):
		return e.field.size()==4 and e.field.distance.size()==e.tasks.size() and e.field.present>=e.field.oos))
	check("review discloses distances","在场" in dock._moves.text and "断补" in dock._moves.text)
	reply.brief="先夺桥，确保接应。"
	if dock._http:
		dock._http.request_completed.emit(0,200,PackedStringArray(),JSON.stringify(reply).to_utf8_buffer())
	check("review changes priority only in preview",dock._plans[0].directives["82abn"].first==1 and app.campaign.orders.is_empty())
	dock._confirm.pressed.emit()
	check("formation command installed",app._formation_ai_assigned("allied","1abn") and app._formation_ai_assigned("allied","82abn"))
	check("approved priority is active",app.campaign.orders.get("82abn",[{}]).back().get("first")==1)
	for i in 30:
		await process_frame
	check("units act without per-hex clicks",s.unit_state["INS-0359"].hex!="C.56.6" or s.unit_state["INS-0606"].hex!="A.46.12")
	check("never changes phase",s.phase==GameState.Phase.MOVEMENT and s.active_side=="allied")
	check("no overstack",s.overstack_owner_picks("allied").is_empty())
	dock.toggle()
	dock._revoke()
	dock._revoke()
	check("recall",app.campaign.orders.is_empty() and not app._formation_ai_assigned("allied","82abn"))
	var waiting := Campaign.new()
	var cover := waiting.parse(s,"第1空降师固守安恒桥，固守待援。82师本回合夺取马斯河桥。")
	waiting.install(s,cover)
	for h in cover.directives["1abn"].tasks[0].points:
		s.set_control(h,"allied")
	for h in cover.directives["82abn"].tasks[0].points:
		s.set_control(h,"german")
	s.invalidate_zoc()
	waiting.refresh(s)
	check("capturing a bridge alone does not end the relief order",waiting.orders.size()==2)
	s.active_side="german"
	s.turn+=1
	waiting.refresh(s)
	check("opponent cannot resolve allied directives",waiting.orders.size()==2)
	s.active_side="allied"
	waiting.refresh(s)
	check("individual deadlines do not expire sibling directives",waiting.orders.keys()==["1abn"])
	s.profile.restore_work_state({"linked_divisions":{"1st British Airborne Division":true}})
	s.invalidate_zoc()
	waiting.refresh(s)
	check("relief order ends when both the bridge and rule 1.8 contact are secured",waiting.orders.is_empty())
	waiting.install(s,waiting.parse(s,"第1空降师固守安恒桥"))
	waiting.refresh(s)
	check("unconditional guard continues despite bridge control",waiting.orders.has("1abn"))
	dock.close()
	s._place_unit("INS-0526","E_Top.52.23",false)
	s._place_unit("INS-0507","E_Top.38.21",false)
	s.bridge_by_id("E55.25").status="blown"
	s.invalidate_bridge_index()
	s.invalidate_zoc()
	var diversion: Dictionary = app.campaign.parse(s,"101师夺取松镇桥。三十军向埃因霍温推进。")
	check("cross formation order",app.campaign.install(s,diversion))
	app._sync_commands()
	dock.toggle()
	check("dock proposes cross formation support",dock._support_button.is_visible_in_tree() and "松镇桥" in dock.response.text)
	dock._support_button.pressed.emit()
	check("approved engineering only",app.campaign.task("INS-0526").get("sector","")=="engineering" and s.engineer_works.is_empty() and not dock.card.visible)
	s.airdrop_mod=null
	s.bridges_mod=null
	for list in [app.air_pick_list,app.air_split_list]:
		if is_instance_valid(list) and list.get_parent()==null:
			list.free()
	app.queue_free()
	await process_frame
	print("Campaign staff failures ",fails)
	quit(int(fails>0))
