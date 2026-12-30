extends RefCounted

## 只观察已批准任务。风险的寿命跟随战况，不跟随界面刷新、骰点或阶段编号。
const Supply = preload("res://scripts/ai/ai_front_supply.gd")
const Campaign = preload("res://scripts/ai/staff_campaign.gd")
const Courses = preload("res://scripts/ai/staff_courses.gd")
const Desk = preload("res://scripts/ai/ai_command_desk.gd")
const Attack = preload("res://scripts/ai/ai_objective_attack.gd")


static func _issue(kind: String, key: String, text: String, h := "", fid := "") -> Dictionary:
	return {"kind":kind,"key":kind+"|"+fid+"|"+key,"text":text,"hex":h,"fid":fid}


## 一次只请示最先要处理的问题。只有风险完全消失才解除此前的确认。
static func _first(memory: Dictionary, risks: Array) -> Dictionary:
	var live := {}
	for risk in risks:
		live[risk.key]=true
	if not live.has(memory.get("shown","")):
		memory.erase("shown")
	var accepted: Array=memory.get("accepted",[])
	memory.accepted=accepted.filter(func(key):return live.has(key))
	for risk in risks:
		if risk.key not in memory.accepted:
			return risk
	return {}


static func accept(memory: Dictionary, issue: Dictionary) -> void:
	var accepted: Array=memory.get_or_add("accepted",[])
	if issue.key not in accepted:
		accepted.append(issue.key)


static func _lost(s: GameState, memory: Dictionary, risks: Array, points: Array, fid := "") -> void:
	var held: Array=memory.get_or_add("held",[])
	# 保留曾经控制过的点。收复后 _first 会解除确认，下一次失守仍会报告。
	for h in points:
		if s.control_of(h)==s.active_side and s.enemy_units_at(h,s.active_side).is_empty():
			if h not in held:
				held.append(h)
		elif h in held:
			risks.append(_issue("lost",h,"原有阵地 "+Desk.location(h)+" 已失守。建议集中兵力夺回，其他守军留守。",h,fid))


## 编制授权只看受令部队。未入场、已离场以及有工兵桥的渡河点不作断补或断桥处理。
static func campaign(s: GameState, orders, only := "") -> Dictionary:
	var first := {}
	for fid in orders._current:
		if only!="" and fid!=only:
			continue
		var info: Dictionary=orders._current[fid]
		var o: Dictionary=orders.orders[fid].back()
		var memory: Dictionary=o.get("watch",{})
		var risks := []
		for t in o.tasks:
			if t.get("warned",false) and t.has("marker"):
				var h: String=t.points[0] if not t.points.is_empty() else ""
				risks.append(_issue("bridge",t.marker,t.label+"已毁。请决定是否继续向桥岸集结。",h,fid))
		if not info.supplied and not info.ids.is_empty():
			risks.append(_issue("supply","front","先头补给线中断。建议优先打通道路，或按原令承担风险继续推进。","",fid))
		if o.hold:
			_lost(s,memory,risks,info.guards,fid)
		if risks.is_empty() and memory.is_empty():
			continue
		o.watch=memory
		var risk := _first(memory,risks)
		if first.is_empty() and not risk.is_empty():
			first=risk
			first.text=Campaign.NAMES[fid]+"　"+first.text
	return first


static func _strength(s: GameState, g, risks: Array, finishing: bool) -> void:
	var m=g.mission
	if m.spec.has("axes") or s.phase not in [GameState.Phase.MOVEMENT,GameState.Phase.COMBAT] or m.holding or m.deploying(s):
		return
	if s.phase==GameState.Phase.MOVEMENT and (m.has("scout") or m.has("air")) and not m.attempts.has("done"):
		return
	# 接近时先头可能孤身在前。先让后续梯队集结，只在开始、结束部署和开始交战时复核。
	var stamp := [s.turn,s.phase]
	var new_window: bool=g.watch.get("strength_window",[])!=stamp
	if not new_window and not finishing and "weak||front" not in g.watch.get("accepted",[]):
		return
	g.watch.strength_window=stamp
	var weak := {}
	for h in g.remaining:
		if s.enemy_units_at(h,g.side).is_empty():
			continue
		var ids := s.attackers_for(h,g.side).filter(func(u):return u not in m.guards)
		var p := s.forecast_combat(h,ids)
		if p.is_empty():
			continue
		if not p.auto and Attack.column(s,g.side,h,p)>=2:
			# 多格目标仍有可用突破口，临战可自主调整先后。
			return
		if weak.is_empty():
			var estimate := "按堆顶估计" if s.stack_count(h,s.other_side(g.side))>1 else "按现有兵力"
			weak=_issue("weak","front",Desk.location(h)+" 当面"+estimate+"，地形修正后不足一比一。建议增援或暂缓强攻。",h)
	if not weak.is_empty():
		# 无人答复前仍须拦截。例如读档恢复时不能用已检查过的阶段标记代替授权。
		if weak.key not in g.watch.get("accepted",[]):
			g.watch.erase("strength_window")
		risks.append(weak)


## 仅调用当前受令、可机动的作战部队。试走必须实际恢复断点，还要保持其他部队原有补给。
static func _repair(s: GameState, g, cut: Array) -> Dictionary:
	var gaps:=Supply.candidates(s,g.side,cut)
	if gaps.is_empty():return {}
	var bids:=[]
	for u in g.mission.assignments:
		if u in cut or u in g.mission.guards or not s.is_on_map(u) or s.is_artillery(u) or s.is_dg(u) or not s.regular_combat_unit(u) \
				or s.movement_block_reason(u)!="" or s.unit_phase_done(u) or s.is_enemy_zoc(s.unit_state[u].hex,g.side):
			continue
		var field:=s.walk_field(u)
		for h in gaps:
			if field.get("dist",{}).has(h) and s.stack_room_at(h,g.side,[u])>0:
				bids.append({"uid":u,"hex":h,"rank":float(field.dist[h])-gaps[h]*3.0+int(s.is_armor(u))})
	bids.sort_custom(func(a,b):return a.rank<b.rank)
	for bid in bids.slice(0,10):
		var view:=Supply.preview(s,bid.uid,bid.hex)
		if Supply.preserves(s,view,g.side,bid.uid) and cut.any(func(u):return Supply.supplied(view,g.side,u)):
			return bid
	return {}


static func _supply(s: GameState, g, risks: Array, finishing: bool) -> void:
	g.mission.repair={}
	if not Supply.judged(s,g.side):
		return
	var m=g.mission
	var leads: Array=m.assignments.keys() if m.spec.has("axes") else m.guards.duplicate()
	for row in m.course.get("rows",[]):
		if not row.has("relief") and row.uid not in leads:
			leads.append(row.uid)
	var sector := {}
	for h in g.job.points:
		sector[h]=true
		for cell in s._nb_list.get(h,[]):
			sector[cell]=true
	if not m.spec.has("axes") and not sector.is_empty():
		for u in s.unit_state:
			if sector.has(s.unit_state[u].get("hex","")) and s.is_on_map(u) and s.unit_side(u)==g.side and u not in leads \
					and s.regular_combat_unit(u) and not s.is_artillery(u) and s.printed_attack(u)>0:
				leads.append(u)
	var cut := []
	for u in leads:
		if s.is_on_map(u) and not Supply.supplied(s,g.side,u):
			cut.append(u)
	if not cut.is_empty():
		if not finishing and m.supply_first() and s.phase in [GameState.Phase.MOVEMENT,GameState.Phase.EXPLOITATION] and m.attempts.get("failed_repair")!=s.state_revision:
			m.repair=_repair(s,g,cut)
			if not m.repair.is_empty():return
		var u: String=cut[0]
		var h: String=s.unit_state[u].hex
		risks.append(_issue("supply","front","主攻方向有%d支部队无法追溯补给，包括%s（%s）。建议调整部署，优先护路。"%[
			cut.size(),s.unit_name(u),Desk.location(h)],h))


static func assess(s: GameState, g, finishing := false) -> Dictionary:
	if g.mission==null:
		return campaign(s,g.orders)
	var risks := []
	if g.job.verb=="夺取":
		_lost(s,g.watch,risks,g.job.points)
	_supply(s,g,risks,finishing)
	for threat in g.mission.Reaction.observe(s,g):
		var text: String="%s的 %s 附近新发现敌军（%s）。是否维持原部署？"%[threat.name,Desk.location(threat.site),Desk.location(threat.hex)]
		risks.append(_issue("flank",threat.hex,text,threat.hex))
	_strength(s,g,risks,finishing)
	return _first(g.watch,risks)


## 仅在确实可以提高修正列时，提出调一支未受命的机动部队。不会抽走要点守军。
static func reserve(s: GameState, g, h: String) -> Dictionary:
	if s.phase!=GameState.Phase.MOVEMENT or g.mission==null or not s.hexes.has(h):
		return {}
	var view := Desk.new().battlefield_snapshot(s)
	var guards: Array=g.mission.guards
	var targets := s.attackers_for(h,g.side).filter(func(u):return u not in guards)
	var best := {}
	var high := 1
	var candidates: Array=view.forces.reserve_candidates.duplicate()
	candidates.sort_custom(func(a,b):return HexGrid.distance(s.unit_state[a].hex,h)<HexGrid.distance(s.unit_state[b].hex,h))
	for u in candidates.slice(0,10):
		var origin: String=s.unit_state[u].hex
		if u in guards or u in targets or s.is_bridging_unit(u) or origin in g.job.points or not s._may_move_now(u) \
				or (view.forces.combat.get(origin,[]).size()<=1 and (view.objectives.sites.has(origin) \
				or (view.front.gaps.values()+view.front.penetrations.values()).any(func(gap):return origin in gap.wings))):
			continue
		var field := s.walk_field(u)
		for dest in s._nb_list[h]:
			var path := Courses._path(s,u,dest,field)
			if path.is_empty():
				continue
			var row := {"uid":u,"origin":origin,"to":dest,"path":path,"cost":field.dist[dest]}
			var after := Courses._after(s,row)
			if not after.can_attack_from(u,h):
				continue
			var p := after.forecast_combat(h,targets+[u])
			if p.is_empty() or p.auto:
				continue
			var col := Attack.column(after,g.side,h,p)
			if col<=high or not Supply.preserves(s,after,g.side,u):
				continue
			high=col
			best=row
			best.odds=s.column_name(mini(col,s.crt.columns.size()-2))
	return best
