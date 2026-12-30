extends RefCounted

## 只对候选部署做有限推演。使用战斗表的全部 36 种等可能骰组，不调用实战结算。
const Order = preload("res://scripts/ai/ai_combat_order.gd")
const Supply = preload("res://scripts/ai/ai_front_supply.gd")
const Objective = preload("res://scripts/ai/staff_objective.gd")
const Attack = preload("res://scripts/ai/ai_objective_attack.gd")
var _routes := Order.new()


## 保留己方与公开堆顶，隐蔽算子只贡献公开枚数和事前估计列。
static func _public_board(v: GameState, picture: Dictionary, lead: String) -> GameState:
	var s := Supply.preview(v,lead,v.unit_state[lead].hex)
	var units := {}
	for u in picture.forces.units:
		units[u] = v.unit_state[u].duplicate(true)
	for c in picture.contacts.values():
		units[c.top] = v.unit_state[c.top].duplicate(true)
	s.unit_state = units
	return s


static func _capacity(s: GameState, ids: Array) -> int:
	var n := 0
	for u in ids:
		n+=s.loss_capacity(u)
	return n


## 同格撤退共担一次折损。分兵从不同格发起进攻时，逐格计算。
func _retreat(s: GameState, ids: Array, steps: int, pressure: Dictionary) -> int:
	var losses := {}
	for u in ids:
		var h: String = s.unit_state[u].hex
		if not losses.has(h):
			losses[h]=_routes.retreat_cost(s,u,h,steps,pressure)
	var total := 0
	for n in losses.values():
		total+=n
	return total


func _fight(s: GameState, h: String, ids: Array, p: Dictionary, column: int, unknown: int,
		pressure: Dictionary, reply: Dictionary) -> Dictionary:
	var defenders := s.hex_units(h)
	var attackers := s.combat_retreat_units(ids)
	var mobile := s.combat_retreat_units(defenders)
	var a := _capacity(s,ids)
	var d := _capacity(s,defenders)+unknown
	var out := {"clear":0,"clean":0,"ownMin":a,"ownMax":0,"enemyMin":d,"enemyMax":0,"enemyTotal":0,"ownTotal":0}
	var can_leave := not mobile.is_empty() and mobile.size()==defenders.size() and mobile.all(func(u):
		return not s.retreat_next_hexes(u,h,h,pressure).is_empty())
	var retreats := {}
	var fallback := {}
	var index := clampi(column,-1,s.crt.columns.size()-2)
	for roll in range(2,13):
		var weight := 6-absi(roll-7)
		var result := "A1"
		if not p.auto and index>=0:
			var i := clampi(roll-2+int(p.roll_modifier),0,s.crt.rows.size()-1)
			result = s.crt.rows[i][s.crt.columns[index+1]]
		var r := s.parse_combat_result(result,p.alternate)
		var ar := 0 if attackers.is_empty() or r.atk_retreat==0 else int(s.profile.retreat_steps(s.weather,r.atk_retreat))
		var dr := 0 if mobile.is_empty() or r.def_retreat==0 else int(s.profile.retreat_steps(s.weather,r.def_retreat))
		if dr>0 and not retreats.has(dr):
			retreats[dr] = _retreat(s,mobile,dr,pressure)
		if ar>0 and not fallback.has(ar):
			fallback[ar] = _retreat(s,attackers,ar,reply)
		var own := mini(a,int(r.atk_loss)+int(fallback.get(ar,0)))
		var enemy := mini(d,int(r.def_loss)+int(retreats.get(dr,0)))
		out.ownMin=mini(out.ownMin,own)
		out.ownMax=maxi(out.ownMax,own)
		out.enemyMin=mini(out.enemyMin,enemy)
		out.enemyMax=maxi(out.enemyMax,enemy)
		out.enemyTotal+=weight*enemy
		out.ownTotal+=weight*own
		if (d>0 and enemy==d) or (dr>0 and can_leave):
			out.clear+=weight
			# 后续固定为无损先头，不假设受损部队依旧有足够兵力守住突破口。
			if own==0 and ar==0:
				out.clean+=weight
	return out


static func _advance(s: GameState, h: String, ids: Array, protected: Dictionary) -> Dictionary:
	var moved := {}
	var room := s.stack_room_at(h,s.active_side)
	var remaining := {}
	for u in ids:
		var start: String = s.unit_state[u].hex
		if room<=0 or not s.can_advance_if_clear(u,start,h) or (s._stops_at_prepared_span(s.active_side) and s.prepared_span_at_edge(start,h)):
			continue
		if protected.has(start):
			if not remaining.has(start):
				remaining[start]=s.hex_units_side(start,s.active_side).filter(func(x):return s.has_zoc(x) and s.regular_combat_unit(x)).size()
			if s.has_zoc(u):
				if remaining[start]<=1:
					continue
				remaining[start]-=1
		moved[u]=h
		room-=1
	return moved


## 只比较两场可独立发起的普通战斗。基础损失相同，差值仅来自先推进改变的退路。
func _order(v: GameState, s: GameState, picture: Dictionary, blocked: Dictionary, protected: Dictionary,
		course: Dictionary, first: Dictionary, moved: Dictionary, base: Dictionary, reply: Dictionary) -> void:
	var t: Dictionary = course.target
	var p := s.forecast_combat(t.hex,t.ids)
	var best := 0.0
	for h in s._nb_list[t.hex]:
		if not picture.contacts.has(h):
			continue
		var ids := s.attackers_for(h,s.active_side).filter(func(u):return not blocked.has(u) and u not in t.ids)
		var other := v.forecast_combat(h,ids)
		if other.is_empty() or other.auto:
			continue
		var col := Attack.column(v,v.active_side,h,other)
		if col<2:
			continue
		var n := int(picture.contacts[h].count)-1
		var second := _fight(s,h,ids,other,col,n,base,reply)
		var forward := 0.0
		var reverse := 0.0
		if first.clean>0 and not moved.is_empty():
			var after := _fight(s,h,ids,other,col,n,s.retreat_projection(s.active_side,moved),reply)
			forward = first.clean*(after.enemyTotal-second.enemyTotal)/1296.0
		var alt := _advance(s,h,ids,protected)
		if second.clean>0 and not alt.is_empty():
			var after := _fight(s,t.hex,t.ids,p,t.column,picture.contacts[t.hex].count-1,s.retreat_projection(s.active_side,alt),reply)
			reverse = second.clean*(after.enemyTotal-first.enemyTotal)/1296.0
		var delta := forward-reverse
		if absf(delta)>best and roundi(absf(delta)*100)>0:
			best=absf(delta)
			course.order={"first":t.hex if delta>0 else h,"second":h if delta>0 else t.hex}
			course.facts.trial.orderGain=roundi(best*100)


static func _complete(s: GameState, goal: Dictionary) -> bool:
	if goal.verb=="扫清":
		return goal.points.all(func(h):return s.enemy_units_at(h,s.active_side).is_empty())
	if goal.verb=="抵达":
		return goal.points.any(func(h):return s.hex_units_side(h,s.active_side).any(func(u):return not s.is_artillery(u) and s.printed_attack(u)>0))
	return goal.verb=="夺取" and Objective.pending(s,goal).is_empty()


## 邻接的公开堆顶若立即合击，能迫使先头让出阵地的条件概率。
func _counter(s: GameState, h: String) -> int:
	var ids := []
	var side := s.other_side(s.active_side)
	for nb in s._nb_list[h]:
		for uid in s.hex_units_side(nb,side):
			if s.can_attack_from(uid,h) and s.effective_attack(uid)>0:
				ids.append(uid)
	# 受击者全为己方，防御力已知。
	var p := s.preview_combat(h,ids)
	if p.is_empty():
		return -1
	var result := _fight(s,h,ids,p,p.column+p.shift,0,s.retreat_projection(side,{}),s.retreat_projection(s.active_side,{}))
	return result.clear

## 在两支最近的可见机动部队中各试一条侧后路线。只报告找到的威胁。
static func _probe(s: GameState, picture: Dictionary, lead: Dictionary, uid: String, report: Dictionary) -> void:
	var side := s.active_side
	var tip: String = s.unit_state[uid].hex
	if report.cut==0 and not Supply.supplied(s,side,uid):
		report.cut=1
	var threats := []
	for h in picture.contacts:
		var c: Dictionary = picture.contacts[h]
		if c.mobile and s.is_on_map(c.top) and s.printed_attack(c.top)>0 and not s.is_artillery(c.top):
			var d := HexGrid.distance(tip,h)
			if d<=mini(10,s.printed_movement(c.top)+2):
				threats.append({"u":c.top,"d":d})
	threats.sort_custom(func(a,b):return a.d<b.d)
	for item in threats.slice(0,2):
		var u: String = item.u
		var e := Supply.preview(s,u,s.unit_state[u].hex)
		e.phase=GameState.Phase.MOVEMENT
		e.active_side=s.unit_side(u)
		e.unit_state[u].mp_spent=0.0
		var field := e.walk_field(u)
		var holes := []
		for h in field.get("dist",{}):
			if HexGrid.distance(h,tip)>2 or HexGrid.distance(h,lead.origin)>=HexGrid.distance(tip,lead.origin) \
					or e.is_exit_hex(h) or e.is_enclosed_hex(h) or not e.hex_units(h).is_empty() \
					or e.profile.move_block_reason(e,u,h)!="" or e.stack_room_at(h,e.active_side)<=0:
				continue
			var path := e.path_from(field,h)
			if path.is_empty() or not e.path_steps_passable(u,path) or e._path_crosses_ferry(path) \
					or (e._stops_at_prepared_span(e.active_side) and e._path_crosses_prepared_span(path)):
				continue
			holes.append({"h":h,"score":int(h in lead.path)*10+int(picture.roads.junctions.has(h))*3-HexGrid.distance(tip,h)})
		if holes.is_empty():
			continue
		holes.sort_custom(func(a,b):return a.score>b.score)
		report.flank=true
		if report.cut!=0:
			break
		var after := Supply.preview(s,u,holes[0].h)
		if not Supply.supplied(after,side,uid):
			report.cut=1
			break


## 用同一支可见堆顶在两份副本上试走。只统计主力两格内原先能抵达的空格，
## 不把分遣队自身占据的格子、原出发格或未经核实的损失计作牵制收益。
static func _access(board: GameState,uid: String,lead: Dictionary,detachment: Dictionary) -> Array:
	var e:=Supply.preview(board,uid,board.unit_state[uid].hex)
	e.active_side=e.unit_side(uid)
	e.phase=GameState.Phase.MOVEMENT
	e.unit_state[uid].mp_spent=0.0
	var field:=e.walk_field(uid)
	var cells:=[]
	for h in field.get("dist",{}):
		if h in [detachment.to,detachment.origin] or HexGrid.distance(h,lead.to)>2 or not e.hex_units(h).is_empty() \
				or e.is_exit_hex(h) or e.is_enclosed_hex(h) or e.stack_room_at(h,e.active_side)<=0 or e.profile.move_block_reason(e,uid,h)!="":continue
		var path:=e.path_from(field,h)
		if path.is_empty() or not e.path_steps_passable(uid,path) or e._path_crosses_ferry(path) \
				or (e._stops_at_prepared_span(e.active_side) and e._path_crosses_prepared_span(path)):continue
		cells.append(h)
	return cells


static func pin_effect(first: GameState,both: GameState,picture: Dictionary,lead: Dictionary,detachment: Dictionary) -> Dictionary:
	if not both.has_zoc(detachment.uid) or both.is_armor(detachment.uid) or both.is_enemy_zoc(lead.to,both.active_side):return {}
	var best:={}
	for h in both._nb_list[detachment.to]:
		if not picture.contacts.has(h) or not both.can_enter_for_zoc(detachment.uid,detachment.to,h,both.active_side):continue
		var enemy: String=picture.contacts[h].top
		if both.printed_movement(enemy)<=0 or not both.regular_combat_unit(enemy) or both.is_artillery(enemy):continue
		var before:=_access(_public_board(first,picture,lead.uid),enemy,lead,detachment)
		if before.is_empty():continue
		var after:=_access(_public_board(both,picture,lead.uid),enemy,lead,detachment)
		var denied:=before.size()-after.size()
		if denied>best.get("denied",0):best={"hex":h,"denied":denied}
	return best


func run(v: GameState, picture: Dictionary, blocked: Dictionary, protected: Dictionary, plan: Dictionary) -> void:
	var course: Dictionary = plan.course
	var t: Dictionary = course.target
	var lead: Dictionary = course.rows[1 if course.rows[0].has("relief") else 0]
	var uid: String = lead.uid
	var s := _public_board(v,picture,uid)
	course.erase("order")
	var report := {"take":-1,"hold":-1,"goal":-1,"counter":-1,"ownMin":0,"ownMax":0,"enemyMin":0,"enemyMax":0,
		"flank":false,"cut":0 if course.facts.supply else -1,"orderGain":0}
	report.ownMean=-1
	report.enemyMean=-1
	if course.has("pin"):
		report.denied=course.pin.denied
		var risk:=_counter(s,course.rows[1].to)
		report.pinCounter=roundi(risk*100.0/36.0) if risk>=0 else -1
	course.facts.trial=report
	var reached := _satisfied(s,plan)
	if reached:
		report.goal=100
	var clean := 0
	# 限本阶段的移动令和进击末尾不能预支下一次普通战斗。接敌仍需评估敌方反应。
	var phases := v.phase_sequence(v.active_side)
	var battle: bool = not plan.get("phase_only",false) and phases.has(v.phase) and phases.find(GameState.Phase.COMBAT)>phases.find(v.phase)
	if not t.is_empty() and (t.raid or battle):
		var base := s.retreat_projection(s.active_side,{})
		var reply := s.retreat_projection(s.other_side(s.active_side),{})
		var p := s.forecast_combat(t.hex,t.ids,t.raid)
		var fight := _fight(s,t.hex,t.ids,p,t.column,picture.contacts[t.hex].count-1,base,reply)
		for k in ["ownMin","ownMax","enemyMin","enemyMax"]:
			report[k]=fight[k]
		report.ownMean=roundi(fight.ownTotal*100.0/36.0)
		report.enemyMean=roundi(fight.enemyTotal*100.0/36.0)
		var moved := _advance(s,t.hex,t.ids,protected)
		if not t.raid and s.phase==GameState.Phase.MOVEMENT:
			_order(v,s,picture,blocked,protected,course,fight,moved,base,reply)
		clean=0 if moved.is_empty() else fight.clean
		report.take=roundi(clean*100.0/36.0)
		if clean>0:
			# 守军退出局部战斗，暂不假定其撤退到哪一格或马上回身参战。
			s.unit_state.erase(picture.contacts[t.hex].top)
			for u in moved:
				s.unit_state[u].hex=t.hex
			s.control[t.hex]=s.active_side
			s.invalidate_zoc()
			if not moved.has(uid):
				uid=moved.keys()[0]
			if not reached and _satisfied(s,plan):
				report.goal=report.take
	var counter := _counter(s,s.unit_state[uid].hex)
	if counter>=0:
		report.counter=roundi(counter*100.0/36.0)
	if clean>0 and counter>=0:
		report.hold=roundi(clean*(36-counter)*100.0/1296.0)
	_probe(s,picture,lead,uid,report)


static func _satisfied(s: GameState,plan: Dictionary) -> bool:
	var intent: Dictionary=plan.get("intent",{})
	if not intent.has("push"):return _complete(s,plan.goal)
	var p: Dictionary=intent.push
	var arrivals:=0
	for u in s.unit_state:
		if u in p.nearby or u in intent.get("wing",{}).get("ids",[]) or u==intent.get("post",{}).get("uid"):continue
		if s.is_on_map(u) and s.unit_side(u)==s.active_side and s.regular_combat_unit(u) and not s.is_artillery(u) \
				and s.printed_attack(u)>0 and HexGrid.distance(s.unit_state[u].hex,p.hex)<=2:arrivals+=1
	return arrivals>=2


static func summary(f: Dictionary) -> String:
	if not f.has("trial"):
		return ""
	var r: Dictionary = f.trial
	var lines := []
	if r.take>=0:
		var own := str(r.ownMin) if r.ownMin==r.ownMax else "%d–%d"%[r.ownMin,r.ownMax]
		var enemy := str(r.enemyMin) if r.enemyMin==r.enemyMax else "%d–%d"%[r.enemyMin,r.enemyMax]
		lines.append("首战估计我损失%s步、敌损失%s步，无损进占接敌格约%d%%。"%[own,enemy,r.take])
		if r.get("ownMean",-1)>=0:
			lines.append("按骰点概率加权，平均我损 %.2f 步、敌损 %.2f 步。"%[r.ownMean/100.0,r.enemyMean/100.0])
	elif r.has("denied"):
		lines.append("牵制后，所测敌军在先头两格内可达的空格净减 %d 格。"%r.denied)
		if r.pinCounter>=0:lines.append("若邻敌立即合击，牵制部队失守约%d%%。"%r.pinCounter)
	elif f.exposed>0:
		lines.append("本次机动仅估接敌，不计后续合击。")
	if r.counter>=0:
		lines.append("若邻敌立即合击，先头失守约%d%%。"%r.counter)
		if r.hold>=0:
			lines.append("无损进占并守住约%d%%。"%r.hold)
	if r.flank:
		lines.append("敌有路可绕至侧后。")
	if r.cut==1:
		lines.append("推演中先头可能断补。")
	lines.append("只估局部，原目标尚待推进。" if r.goal<0 else "此步达到目标条件约%d%%，后续守备另计。"%r.goal)
	return "\n"+"".join(lines)
