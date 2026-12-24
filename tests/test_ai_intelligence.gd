extends SceneTree

const Commander = preload("res://scripts/ai/ai_commander.gd")
const Campaign = preload("res://scripts/ai/staff_campaign.gd")
const Desk = preload("res://scripts/ai/ai_command_desk.gd")
const Fire = preload("res://scripts/ai/ai_fire_support.gd")
const OBJ := "E_Top.42.21"
const ORDER := "三十军向埃因霍温推进，若松镇桥被炸则留工兵修桥，其余部队扫清当面之敌"
var fails := 0


func _init() -> void:
	call_deferred("_run")


func check(label: String, ok: bool) -> void:
	print("PASS  " if ok else "FAIL  ",label)
	if not ok:
		fails += 1


func _four(wid: String, sid: String) -> void:
	var s := GameState.new()
	check("load "+wid,s.load_work(wid,sid,1944))
	s.unit_state.clear()
	var ids := []
	var side := ""
	for u in s.unit_defs:
		if s.printed_attack(u) < 1 or s.printed_defense(u) < 1 or s.is_artillery(u):
			continue
		if side == "":
			side = s.unit_side(u)
		if s.unit_side(u)==side:
			ids.append(u)
		if ids.size()==3:
			break
	ids.sort_custom(func(a,b):return s.printed_attack(a)>s.printed_attack(b))
	var h: String = s.hexes.keys().filter(func(x):return not s.is_exit_hex(x))[0]
	s._place_unit(ids[0],h,false)
	check(wid+" single exact",s.estimated_defense(h)==s.defense_strength(h))
	s._place_unit(ids[1],h,false)
	var before := s.estimated_defense(h)
	var sight := s.observed_enemies(s.other_side(side))
	s.unit_state.erase(ids[1])
	s._place_unit(ids[2],h,false)
	check(wid+" same public stack",sight.keys()==[ids[0]] and s.observed_enemies(s.other_side(side))==sight and s.estimated_defense(h)==before)
	s.airdrop_mod = null
	s.bridges_mod = null


func _state() -> GameState:
	var s := GameState.new()
	s.load_work("it-never-snows","5.12",1944)
	s.setup_auto_all()
	s.setup_active = false
	s.active_side = "allied"
	s.due_reinforcements.clear()
	s.reinforcement_hold_pending = false
	s.unit_state.clear()
	s.turn = 4
	return s


func _fog() -> void:
	var baseline := {}
	for back in ["INS-0064","INS-0102"]:
		var s := _state()
		s.phase = GameState.Phase.COMBAT
		s._place_unit("INS-0098",OBJ,false)
		s._place_unit(back,OBJ,false)
		s._place_unit("INS-0507","E_Top.42.20",false)
		s.invalidate_zoc()
		s.begin_phase()
		var before := s.rng.state
		var ai := Commander.new()
		ai.setup(s,"allied","veteran")
		ai.begin_half_turn()
		var c := Campaign.new()
		c.install(s,c.parse(s,"三十军扫清当面之敌"))
		c.refresh(s)
		ai.brain.set_unit_scope(["INS-0507"])
		ai.brain.staff_campaign = c
		ai.brain._build_plan()
		var decision: Dictionary = ai.brain.combat_choice()
		var readout := {"target":decision.get("h",""),"value":decision.get("score",0),
			"advice":Desk.new().report(s,""),"air":ai.brain._air_hex_score(OBJ),
			"fire":ai.brain._plan.duplicate(true),"estimated":s.estimated_defense(OBJ)}
		if baseline.is_empty():
			baseline = readout
		check("indistinguishable before declaration "+back,readout==baseline and readout.target==OBJ and "估计" in readout.advice)
		check("no dice in forecast "+back,s.rng.state==before)
		ai.brain.defer_moves = true
		check("declared attack cannot be cancelled "+back,ai.brain._step_combat() and s.hex_defended(OBJ))
		var actual := 6.0 if back=="INS-0064" else 11.0
		check("real defense at resolution "+back,ai.brain.pending_combat.get("defense")==actual)
		var marked := {"marked":{"INS-0098":OBJ}}
		s.unit_state.erase("INS-0098")
		s.invalidate_zoc()
		var assault = load("res://scripts/ai/ins_assault.gd")
		check("new top remains a contact "+back,assault.contact(s,["INS-0507"],marked,false)==[OBJ] and marked.marked.keys()==[back])
		print("FOG ",back," forecast ",readout.estimated," actual ",actual," decision ",readout.target)
		s.bridges_mod = null
		s.airdrop_mod = null


func _fire_and_relief() -> void:
	var s := _state()
	s.phase = GameState.Phase.BARRAGE
	s._place_unit("INS-0062",OBJ,false)
	s._place_unit("INS-0507","E_Top.42.20",false)
	s._place_unit("INS-0102","E_Bot.13.15",false)
	s.invalidate_zoc()
	s.begin_phase()
	var plan := Fire.prepare(s,"allied")
	check("actual attack takes precedence",plan.get(OBJ,{}).get("attackers")==["INS-0507"] and not plan.has("E_Bot.13.15"))
	var ai := Commander.new()
	ai.setup(s,"allied","veteran")
	ai.begin_half_turn()
	ai.brain._build_plan()
	check("gun plan prefers assault",ai.brain._plan.front().hx==OBJ)
	s.unit_state["INS-0062"].dg = true
	check("fresh pressure after suppression",Fire.bonus(Fire.prepare(s,"allied"),OBJ)<Fire.bonus(plan,OBJ))
	s.unit_state.clear()
	s.phase = GameState.Phase.MOVEMENT
	s.turn = int(s.scenario.lastTurn)
	for h in s.profile.vp_map_hexes(s):
		s.set_control(h,"allied")
	s._place_unit("INS-0487","E_Top.40.20",false)
	s._place_unit("INS-0102","E_Top.39.20",false)
	s.invalidate_zoc()
	s.begin_phase()
	ai.setup(s,"allied","veteran")
	ai.begin_half_turn()
	check("last counterattack keeps non-core guard",ai.reserved_units().has("INS-0487"))
	s._place_unit("INS-0448","E_Top.40.20",false)
	s.invalidate_zoc()
	check("physical relief releases guard",ai.reserved_units().has("INS-0448") and not ai.reserved_units().has("INS-0487"))
	s.bridges_mod = null
	s.airdrop_mod = null


func _contingency() -> void:
	var s := _state()
	s.phase = GameState.Phase.MOVEMENT
	s._place_unit("INS-0526","E_Top.52.23",false)
	s._place_unit("INS-0507","E_Top.38.21",false)
	s._place_unit("INS-0062","E_Top.52.24",false)
	s.invalidate_zoc()
	s.begin_phase()
	var c := Campaign.new()
	var p := c.parse(s,ORDER)
	var colloquial := "三十军，把挡路的敌军赶开"
	var proposed := c.model_plans(s,colloquial,["三十军扫清当面之敌"])
	check("model standardizes an unrecognized verb",not c.parse(s,colloquial).has("directives") and proposed.size()==1 and proposed[0].directives.xxx_corps.tasks[0].code=="clear" and c.orders.is_empty())
	check("three tasks",Campaign.facts(p)[0].tasks==["clear","place","repair"] and c.install(s,p))
	c.refresh(s)
	check("intact bridge does not divert",c.orders.has("xxx_corps") and c.task("INS-0526").get("sector","")!="engineering" and c.take_alert()=="")
	s.bridge_by_id("E55.25").status = "blown"
	s.invalidate_bridge_index()
	s.invalidate_zoc()
	c.refresh(s)
	check("only bridging unit diverted",c.task("INS-0526").get("sector","")=="engineering" and c.task("INS-0507").line.has("E_Top.52.24"))
	check("one request",c.take_alert()!="" and c.take_alert()=="")
	var alt := Campaign.new()
	var order := alt.parse(s,"三十军两回合内扫清当面之敌，夺取松镇桥")
	check("bridge order",order.has("directives") and alt.install(s,order))
	var offer := alt.support_offer(s)
	check("support requires approval",offer.get("uid")=="INS-0526" and alt.task("INS-0526").get("sector","")!="engineering")
	s.invalidate_zoc()
	check("reject stale offer",not alt.approve_support(s,offer))
	check("approve once",alt.approve_support(s,alt.support_offer(s)) and alt.support_offer(s).is_empty())
	check("preserve original deadline and assault",alt.orders.xxx_corps.size()==1 and alt.orders.xxx_corps.back().expires==s.turn+1 and alt.task("INS-0507").line.has("E_Top.52.24") and alt.task("INS-0526").get("sector","")=="engineering")
	var ai := Commander.new()
	ai.setup(s,"allied","veteran")
	ai.begin_half_turn()
	ai.brain.staff_campaign = c
	ai.brain.set_unit_scope(["INS-0526"])
	var acted: bool = ai.step().get("acted",false)
	var banks: Array = s.bridge_ends(s.bridge_by_id("E55.25"))
	check("engineer approaches without auto-building",acted and s.unit_state["INS-0526"].hex in banks and s.engineer_works.is_empty())
	check("engineer cannot be pulled into combat","INS-0526" in ai.brain._combat_reserved())
	s.invalidate_zoc()
	c.refresh(s)
	check("no alert loop",c.take_alert()=="")
	s.engineer_works.append({"kind":"bridge","spans":s.bridge_by_id("E55.25").spans,"uid":"INS-0526"})
	s.invalidate_zoc()
	c.refresh(s)
	check("reserve released on completed crossing",c.task("INS-0526").get("sector","")!="engineering")
	alt.refresh(s)
	check("rebuilt crossing no longer blocked",not alt._current.get("xxx_corps",{}).get("blocked",false) and alt.support_offer(s).is_empty())
	check("reject lost conditions",c.model_plans(s,ORDER,["三十军向埃因霍温推进，扫清当面之敌"]).is_empty())
	check("reject invented formation",c.model_plans(s,ORDER,["101师占领松镇桥"]).is_empty())
	check("reject unsupported conditions",c.parse(s,"三十军若遭遇敌人则原地驻守，否则向埃因霍温推进").has("error"))
	s.airdrop_mod = null
	s.bridges_mod = null


func _run() -> void:
	for fixture in [["it-never-snows","5.12"],["autumn-for-barbarossa","5.0"],["rostov-41","2.1"],["fallschirmjaeger","5.1"]]:
		_four(fixture[0],fixture[1])
	_fog()
	_fire_and_relief()
	_contingency()
	print("AI intelligence failures ",fails)
	quit(int(fails>0))
