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
	var relative := Campaign.new()
	check("relative needs formation when ambiguous",c.parse(s,"原地固守").has("error"))
	check("relative no invented destination",relative.parse(s,"三十军继续推进").has("error"))
	check("relative no model invention",relative.model_plans(s,"三十军继续推进",["三十军向埃因霍温推进"]).is_empty())
	var march := relative.parse(s,"三十军两回合内向埃因霍温推进")
	relative.install(s,march)
	relative.refresh(s)
	var stand := relative.parse(s,"原地待命")
	check("relative inferred only active formation",stand.get("directives",{}).has("xxx_corps"))
	relative.install(s,stand)
	relative.refresh(s)
	check("relative stationary at current position",relative.task("INS-0495").get("stationary",false))
	var proceed := relative.parse(s,"扫清当面之敌后继续推进")
	check("relative keeps original destination and deadline",proceed.directives.xxx_corps.tasks[1].place.name=="Eindhoven" and proceed.directives.xxx_corps.expires==3)
	relative.install(s,proceed)
	relative.refresh(s)
	check("relative resumes without duplicate mission",relative.orders.xxx_corps.size()==1 and not relative.task("INS-0495").get("stationary",false))
	check("relative rejects stale continuation",not relative.install(s,proceed))
	var guard := relative.parse(s,"下回合82师原地固守")
	check("relative scheduled hold",guard.directives["82abn"].deferred and guard.directives["82abn"].hold)
	var sweep := relative.parse(s,"82师扫清当面之敌")
	check("relative airborne sweep",sweep.directives["82abn"].tasks[0].code=="clear")
	check("relative unresolved named destination",relative.parse(s,"三十军向未知城推进").has("error"))
	var staged := Campaign.new()
	var later := "下一阶段82师夺取奈梅亨大桥"
	var scheduled := staged.parse(s,later)
	check("schedule preview", "仅第2回合战斗阶段" in Campaign.describe(scheduled))
	staged.install(s,scheduled)
	staged.refresh(s)
	check("schedule waits without taking command",staged.orders.is_empty() and "待执行" in staged.report())
	check("schedule cannot be erased by model",staged.model_plans(s,later,["82师夺取奈梅亨大桥",later]).size()==1)
	c.install(s,scheduled)
	c.refresh(s)
	check("schedule keeps current mission",c.orders["82abn"].size()==1)
	s.phase = GameState.Phase.COMBAT
	c.refresh(s)
	staged.refresh(s)
	check("schedule activated once",c.orders["82abn"].size()==2 and staged.orders.has("82abn") and staged.pending.is_empty())
	s.phase = GameState.Phase.EXPLOITATION
	c.refresh(s)
	staged.refresh(s)
	check("schedule restores mission",c.orders["82abn"].size()==1 and not staged.has_commands())
	var next := staged.parse(s,"下一个回合82师夺取奈梅亨大桥")
	staged.install(s,next)
	s.turn = 3
	s.active_side = "german"
	staged.refresh(s)
	check("schedule waits through opponent",staged.orders.is_empty())
	s.active_side = "allied"
	s.phase = GameState.Phase.MOVEMENT
	staged.refresh(s)
	check("schedule deadline from start",staged.orders["82abn"].back().expires==3)
	s.turn = 4
	staged.refresh(s)
	check("schedule ends after requested turn",not staged.has_commands())
	s.turn = 2
	var mixed := staged.parse(s,"三十军向埃因霍温推进，下一战斗阶段82师夺取奈梅亨大桥")
	check("schedule timing per formation",not mixed.directives.xxx_corps.has("when") and mixed.directives["82abn"].single_phase)
	var long_order := staged.parse(s,"从下一个回合开始82师两回合内夺取奈梅亨大桥")
	check("schedule separates start from duration",long_order.directives["82abn"].expires==4)
	var open_order := staged.parse(s,"下回合起82师夺取奈梅亨大桥")
	check("schedule until achieved",open_order.directives["82abn"].expires==-1)
	staged.install(s,mixed)
	staged.refresh(s)
	s.phase = GameState.Phase.EXPLOITATION
	staged.refresh(s)
	check("schedule skipped combat never spills into exploitation",not staged.orders.has("82abn") and "错过" in staged.report())
	var wrap := staged.parse(s,later)
	check("schedule wraps to own road march",wrap.directives["82abn"].since==3 and wrap.directives["82abn"].start_phase=="roadMarch")
	s.turn = int(s.scenario.lastTurn)
	check("schedule rejects impossible date",staged.parse(s,later).has("error"))
	s.turn = 2
	s.phase = GameState.Phase.MOVEMENT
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
	dock.input.text = "下一阶段三十军扫清当面之敌"
	dock._draft()
	check("schedule approval preview",dock._confirm.text=="批准预约" and "战斗阶段" in dock._moves.text)
	dock._confirm.pressed.emit()
	check("schedule no early command",app.campaign.pending.has("xxx_corps") and not app._formation_ai_assigned("allied","xxx_corps"))
	dock.toggle()
	check("schedule can be recalled",dock._cancel_mission.visible and "待执行" in dock._moves.text)
	dock.input.text = "三十军取消预约"
	dock._draft()
	check("schedule cancel waits for approval",dock._confirm.text=="确认撤销预约" and app.campaign.has_commands())
	dock._confirm.pressed.emit()
	check("schedule only cancel",not app.campaign.has_commands())
	dock.toggle()
	dock.input.text = "下回合三十军向埃因霍温推进"
	dock._draft()
	dock._confirm.pressed.emit()
	dock.toggle()
	dock._revoke()
	dock._revoke()
	check("schedule recalled",not app.campaign.has_commands())
	var scheduled_hold: Dictionary = app.campaign.parse(s,"下一阶段82师固守奈梅亨大桥")
	app.campaign.install(s,scheduled_hold)
	app._sync_commands()
	s.phase = GameState.Phase.COMBAT
	app._sync_commands()
	check("schedule takes command at combat",app._formation_ai_assigned("allied","82abn"))
	s.phase = GameState.Phase.EXPLOITATION
	app._sync_commands()
	check("schedule releases at exploitation",not app._formation_ai_assigned("allied","82abn"))
	s.phase = GameState.Phase.MOVEMENT
	app.campaign.clear()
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
	dock.toggle()
	dock._shortcut("大肥鱼，现在战况怎么样？")
	check("followup situation report creates no orders",dock._plans.is_empty() and "预定增援" in dock._moves.text)
	dock._shortcut("三十军比较方案")
	check("followup comparison",dock._plans.size()==2 and dock._next.visible)
	dock._preview()
	dock._request()
	var comparison: Dictionary = app._staff_client.sent[0]
	check("followup review includes active tasks",comparison.has("review") and "repair" in comparison.review.original)
	var wire := Offline.site_payload([comparison],"三十军比较方案")
	check("followup website carries approved summary",wire.events[0]==comparison and not JSON.stringify(wire).contains("INS-0526"))
	var advice := {"orders":[{"formation":"xxx_corps","posture":"secure","first":1}],"brief":"建议先稳住沿线。"}
	if dock._http:
		dock._http.request_completed.emit(0,200,PackedStringArray(),JSON.stringify(advice).to_utf8_buffer())
	check("followup recommendation selects second plan",dock._index==1)
	dock._shortcut("按第一方案执行")
	check("followup selection remains a preview",dock._index==0 and dock.card.visible and dock._plans.size()==2 and app.campaign.orders.xxx_corps.back().posture=="secure")
	dock._confirm.pressed.emit()
	check("followup preserves sibling and engineer",app.campaign.orders.has("101abn") and app.campaign.task("INS-0526").get("sector","")=="engineering")
	var timed := Campaign.new()
	timed.install(s,timed.parse(s,"三十军两回合内向埃因霍温推进"))
	var due: int = timed.orders.xxx_corps.back().expires
	s.turn+=1
	var add := timed.followup(s,"追加护路")
	check("followup preserves absolute deadline",add.size()==1 and timed.install(s,add[0]) and timed.orders.xxx_corps.size()==1 and timed.orders.xxx_corps.back().expires==due and timed.orders.xxx_corps.back().tasks.size()==2)
	app.campaign.clear()
	app._sync_commands()
	s.turn = 3
	s.phase = GameState.Phase.MOVEMENT
	var pos: String = s.unit_state["INS-0359"].hex
	var near: String = s._nb_list[pos][0]
	s._place_unit("INS-0014",near,false)
	s.invalidate_zoc()
	var defense: Dictionary = app.campaign.parse(s,"82师扫清当面之敌后就地固守")
	app.campaign.install(s,defense)
	app._sync_commands()
	check("relative clear before stand",app.campaign.task("INS-0359").get("line",[]).has(near) and not app.campaign.task("INS-0359").get("stationary",false))
	s.unit_state["INS-0014"].hex = "E_Bot.12.15"
	s.invalidate_zoc()
	app._sync_commands()
	check("relative enemy withdrew now stationary",app.campaign.task("INS-0359").get("stationary",false))
	s.phase = GameState.Phase.COMBAT
	s.unit_state["INS-0014"].hex = near
	s.invalidate_zoc()
	app._sync_commands()
	var defender = app._formation_ai.allied["82abn"].core
	app._staff_priorities(defender)
	check("relative remains on defense when enemy returns",app.campaign.task("INS-0359").stationary and not defender.step().acted and s.unit_state["INS-0359"].hex==pos)
	s.airdrop_mod=null
	s.bridges_mod=null
	for list in [app.air_pick_list,app.air_split_list]:
		if is_instance_valid(list) and list.get_parent()==null:
			list.free()
	app.queue_free()
	await process_frame
	print("Campaign staff failures ",fails)
	quit(int(fails>0))
