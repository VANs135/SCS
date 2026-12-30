extends RefCounted

## PVE 对手的战役选案。仅 facts 离开本机，模型无法指定格、算子、路径或规则动作。
const Courses = preload("res://scripts/ai/staff_courses.gd")
const Attack = preload("res://scripts/ai/ai_objective_attack.gd")
const TIMEOUT := 10.0
const WORKS := {"it-never-snows":"INS","autumn-for-barbarossa":"AFB","fallschirmjaeger":"FJ","rostov-41":"ROS"}
const MODES := ["split_and_advance","restore_corridor","rush_exit"]
var _fields := {}
var _protected := {}


static func stamp(s: GameState) -> Array:
	return [s.get_instance_id(),s.turn,s.active_side,s.phase,s.state_revision]


static func eligible(ai) -> bool:
	var s: GameState=ai.state
	return s!=null and s.active_side==ai.side and ai.difficulty in ["veteran","ace"] and not s.game_over \
		and not s.setup_active and not s.dz_active and s.phase==GameState.Phase.MOVEMENT and not s.reinforcement_hold_pending \
		and s.bridge_pending().is_empty() and not s.has_overstack_pending(ai.side) and s.profile.work_id in WORKS


static func _facts(action: String) -> Dictionary:
	return {"action":action,"value":0,"distance":0,"support":0,"enemy":0,"uncertain":false,
		"urgent":false,"commit":0,"delayed":0}


## 指定撤出的剧本沿用本地纵队分配器，不允许向普通要点改派必撤单位。
func _corridor(planner) -> Array:
	# 试算不能提前覆盖实战分工，否则即使超时也会改变本地指挥。
	var c=preload("res://scripts/ai/ai_corridor_plan.gd").new()
	var guards: Dictionary=planner.reserves.duplicate(true)
	c._relays=planner.corridor._relays.duplicate()
	c.rebuild(planner.state,planner.side,planner.primary,planner._paths_meta,guards)
	c.update_timing(guards)
	var out := []
	for proposal in c._candidates:
		var f:=_facts(proposal.plan_id)
		f.commit=proposal.commitments
		f.delayed=proposal.delayed.size()
		f.missing=c._ring.filter(func(h):return c._s.control_of(h)!=c._side or c._contact.has(h)).size()
		f.late=proposal.delayed.filter(func(u):return c._urgent(u)).size()
		f.urgent=c._deadline-c._s.turn<=1 or f.late>0
		f.support=proposal.screens.size()
		f.enemy=c.cuts.values().filter(func(role):return role!="cover").size()
		f.uncertain=proposal.attack_ratios.keys().any(func(h):return c._s.stack_count(h,c._s.other_side(c._side))>1)
		out.append({"facts":f,"objective":c._objective})
	return out


## 路线只用于证明有机动空间。最终落点仍由本地战术层依实时控制区和堆叠重算。
func _lead(s: GameState, v: Dictionary, target: String, kind: String) -> String:
	var units := []
	for u in v.forces.units:
		var a: Dictionary=v.forces.units[u]
		if a.guard or a.assigned or a.attack<=0 or a.adjacent or a.movement<=0 or a.hex==target \
				or u in v.forces.supply.untraced or u in v.forces.supply.marked or u in v.forces.disordered \
				or not s.regular_combat_unit(u) or s.is_artillery(u) or s.is_bridging_unit(u) or s.is_enemy_zoc(a.hex,v.side) \
				or (_protected.has(a.hex) and v.forces.combat.get(a.hex,[]).size()<=1):
			continue
		var d:=HexGrid.distance(a.hex,target)
		units.append({"u":u,"d":d,"score":d-minf(12.0,a.movement)*0.25-int(u in v.forces.reserve_candidates)})
	units.sort_custom(func(a,b):return a.score<b.score)
	for item in units.slice(0,5):
		var u: String=item.u
		if not s._may_move_now(u) or s.movement_block_reason(u)!="":
			continue
		if not _fields.has(u):
			if _fields.size()>=12:
				continue
			_fields[u]=s.walk_field(u)
		var field: Dictionary=_fields[u]
		var best := []
		for cell in field.get("dist",{}):
			var d:=HexGrid.distance(cell,target)
			# 堵口必须能到位，增援反击必须能接敌，避免把远方预备队算入眼前战斗。
			if (kind=="seal" and d!=0) or (kind=="counter" and d!=1):
				continue
			if d<item.d and not v.forces.combat.has(cell) and not s.is_exit_hex(cell):
				best.append({"h":cell,"d":d})
		best.sort_custom(func(a,b):return a.d<b.d)
		for pos in best.slice(0,4):
			var path:=Courses._path(s,u,pos.h,field)
			if path.is_empty():
				continue
			var row:={"uid":u,"origin":v.forces.units[u].hex,"to":pos.h,"cost":field.dist[pos.h]}
			var after:=Courses._after(s,row)
			if kind=="counter" and not after.can_attack_from(u,target):
				continue
			if Courses._supply(s,s,after,row):
				return u
	return ""


func _sector(s: GameState, v: Dictionary, bid: Dictionary) -> Dictionary:
	var h: String=bid.h
	var f:=_facts(bid.kind)
	f.value=clampi(roundi(bid.score*10),1,999)
	f.urgent=bid.urgent
	f.junction=v.roads.junctions.has(h)
	f.bridge=v.objectives.paths.any(func(p):return p.get("kind")=="bridge" and (h in p.get("route",[]) or h in p.get("hexes",[])))
	var distance:=999
	for cell in v.forces.combat:
		var d:=HexGrid.distance(cell,h)
		distance=mini(distance,d)
		if d<=3:
			f.support+=v.forces.combat[cell].size()
	for cell in v.contacts:
		if HexGrid.distance(cell,h)<=3:
			f.enemy+=v.contacts[cell].count
			f.uncertain=f.uncertain or v.contacts[cell].estimated
	var lead:=_lead(s,v,h,bid.kind)
	if lead=="":
		if bid.kind=="hold" or not v.contacts.has(h):
			return {}
		var ids:=s.attackers_for(h,v.side).filter(func(u):return not v.forces.units[u].guard and not v.forces.units[u].assigned)
		var p:=s.forecast_combat(h,ids)
		if p.is_empty() or p.auto or Attack.column(s,v.side,h,p)<2:
			return {}
	else:
		distance=HexGrid.distance(v.forces.units[lead].hex,h)
		f.commit=1
	f.distance=mini(999,distance)
	return {"facts":f,"hex":h,"lead":lead}


func _directions(s: GameState, v: Dictionary, planner) -> Array:
	_fields.clear()
	_protected.clear()
	for h in v.objectives.sites:
		_protected[h]=true
	for gap in v.front.gaps.values()+v.front.penetrations.values():
		for h in gap.wings:
			_protected[h]=true
	var bids := []
	for h in planner.goal_weights():
		if not s.hexes.has(h) or s.is_exit_hex(h) or (s.control_of(h)==v.side and not v.contacts.has(h)):
			continue
		bids.append({"h":h,"kind":"advance","score":planner.goal_weights()[h],"urgent":h in planner.emergency_hexes})
	for h in planner.hold_weights():
		if s.control_of(h)==v.side and not v.contacts.has(h) and (v.objectives.sites.get(h,{}).get("threatened",false) or not v.forces.combat.has(h)):
			bids.append({"h":h,"kind":"hold","score":planner.hold_weights()[h],"urgent":v.forces.combat.has(h)})
	for h in v.front.gaps:
		bids.append({"h":h,"kind":"seal","score":minf(6.0,v.front.gaps[h].pressure),"urgent":not v.front.gaps[h].covered})
	for h in v.front.counter_candidates:
		bids.append({"h":h,"kind":"counter","score":5.0,"urgent":true})
	bids.sort_custom(func(a,b):return a.score+int(a.urgent)*2>b.score+int(b.urgent)*2)
	# 每类优先取一个方向，避免一座多格城市挤掉守线和反击。
	var out := []
	var kinds := {}
	var attempted := {}
	var checks := 0
	for pass_id in 2:
		for bid in bids:
			if attempted.has(bid.h) or (pass_id==0 and kinds.has(bid.kind)) or out.any(func(x):return HexGrid.distance(x.hex,bid.h)<=2):
				continue
			attempted[bid.h]=true
			var plan:=_sector(s,v,bid)
			checks+=1
			if not plan.is_empty():
				out.append(plan)
				kinds[bid.kind]=true
			if out.size()>=3 or checks>=10:
				break
		if out.size()>=3 or checks>=10:
			break
	if not out.is_empty():
		out.append({"facts":_facts("local")})
	_fields.clear()
	return out


func prepare(ai) -> Dictionary:
	if not eligible(ai):
		return {}
	var s: GameState=ai.state
	var v: Dictionary=ai.battlefield_snapshot()
	if v.is_empty() or v.side!=ai.side:
		return {}
	var planner=ai.brain.planner
	var plans:=_corridor(planner) if planner.corridor.active else _directions(s,v,planner)
	if plans.size()<2:
		return {}
	var facts:={"kind":"opponent","work":WORKS[v.work],"side":v.side,"left":clampi(v.remaining_turns,-1,999),
		"cut":v.forces.supply.untraced.size(),"gaps":v.front.gaps.size(),"reserve":v.forces.reserve_candidates.size(),
		"options":plans.map(func(x):return x.facts.duplicate())}
	return {"stamp":stamp(s),"plans":plans,"facts":facts}


static func choice(data: Dictionary, count: int) -> int:
	var n=data.get("choice")
	if data.size()!=1 or typeof(n) not in [TYPE_INT,TYPE_FLOAT] or not is_finite(n) or n<1 or n>count or int(n)!=n:
		return -1
	return int(n)-1


static func apply(ai, frame: Dictionary, reply: Dictionary) -> bool:
	if frame.is_empty() or not eligible(ai) or frame.stamp!=stamp(ai.state):
		return false
	var i:=choice(reply,frame.plans.size())
	if i<0:
		return false
	var plan: Dictionary=frame.plans[i]
	var action: String=plan.facts.action
	var planner=ai.brain.planner
	if action in MODES:
		if not planner.corridor.active or plan.objective!=planner.corridor._objective:
			return false
		planner.corridor.preference={"id":action,"turn":ai.state.turn,"objective":plan.objective}
	elif action!="local":
		planner.opponent={"action":action,"turn":ai.state.turn,"hex":plan.hex,"lead":plan.lead}
	ai.brain.refresh_plan()
	return true
