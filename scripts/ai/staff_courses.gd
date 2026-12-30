extends RefCounted

## 比较当前窗口的起始部署并试算局部交战。预览不下令、不掷骰。
const Trial = preload("res://scripts/ai/staff_wargame.gd")
const Strategy=preload("res://scripts/ai/staff_strategy.gd")
const Desk = preload("res://scripts/ai/ai_command_desk.gd")
const Supply = preload("res://scripts/ai/ai_front_supply.gd")
const Objective = preload("res://scripts/ai/staff_objective.gd")
const Attack = preload("res://scripts/ai/ai_objective_attack.gd")
const TITLES := {"direct":"正面推进","armor":"装甲突击","flank":"避敌迂回","screen":"梯次掩护","pin":"分兵牵制"}
const LIMIT := 12
var _fields := {}
var _root: GameState
var _picture := {}
var _points := []
var _protected := {}
var _blocked := {}
var _post := ""
var _failures := {}
var message := ""


static func available(s: GameState, plan: Dictionary) -> bool:
	return plan.has("goal") and not plan.goal.points.is_empty() and plan.has("intent") and not plan.intent.has("axes") \
		and s.phase in [GameState.Phase.MOVEMENT,GameState.Phase.EXPLOITATION] \
		and not s.setup_active and not s.game_over and s.bridge_pending().is_empty() \
		and s.active_side==plan.side and s.turn==plan.turn and s.phase==plan.phase and s.state_revision==plan.revision


static func _distance(h: String, points: Array) -> int:
	var d := 9999
	for p in points:
		d = mini(d,HexGrid.distance(h,p))
	return d


static func _path(s: GameState, uid: String, h: String, field: Dictionary) -> Array:
	if not field.get("dist",{}).has(h) or s.is_exit_hex(h) or s.is_enclosed_hex(h) \
			or s.stack_room_at(h,s.active_side)<=0 or not s.enemy_units_at(h,s.active_side).is_empty():
		return []
	var path := s.path_from(field,h)
	if path.is_empty() or path[0]!=s.unit_state[uid].hex or not s.path_steps_passable(uid,path):
		return []
	# path_steps_passable 已同时核对炸桥和替代工兵桥，避免只看原桥状态而拒绝可用桥跨。
	if s.profile.move_block_reason(s,uid,h)!="" or s._path_crosses_ferry(path) \
			or (s._stops_at_prepared_span(s.active_side) and s._path_crosses_prepared_span(path)):
		return []
	var stops := s._bridge_stops_for(s.active_side)
	for i in range(1,path.size()):
		if (i<path.size()-1 and stops.has(path[i])) \
				or not s._movement_stack_fits(path[i],s.stack_count(path[i],s.active_side)+1):
			return []
	return path


## 复制一支部队的落位和耗费，保留前一支的部署，重新计算下一支的可达范围。
static func _after(s: GameState, row: Dictionary) -> GameState:
	var v := Supply.preview(s,row.uid,row.to)
	v.unit_state[row.uid].mp_spent = float(s.unit_state[row.uid].get("mp_spent",0.0))+row.cost
	for k in ["overrun_units","overrun_targets","overrun_stacks"]:
		v.set(k,s.get(k).duplicate())
	return v


## 通规的补给网只会因撤出敌控区而收缩。非敌控区出发时，原有通路可直接复用。
## 专规补给、敌控区出发及需要新开通路的部署，逐支重新追溯。
static func _supply(root: GameState, s: GameState, v: GameState, row: Dictionary) -> bool:
	var side := s.active_side
	if root.profile.work_id in ["autumn-for-barbarossa","rostov-41"] and not root.is_enemy_zoc(row.origin,side):
		var net := root.supply_map(side)
		# 保守地只接受可由原网直接接通的格，不依赖尚未完成的本次推进开辟新补给线。
		return net.has(row.to) or row.to in root.supply_sources(side) or root._nb_list[row.to].any(func(n):
			return net.has(n) and root.can_enter_for_zoc("",n,row.to,side))
	return Supply.preserves(s,v,side,row.uid)


static func check_step(s: GameState, row: Dictionary, root: GameState = null, live := false) -> Dictionary:
	var u: String = row.uid
	if not s.is_on_map(u) or s.unit_side(u)!=s.active_side or s.unit_state[u].hex!=row.origin \
			or not s._may_move_now(u) or s.movement_block_reason(u)!="" or s.is_dg(u) or s.is_oos(u):
		return {}
	var field := s.walk_field(u)
	var path := _path(s,u,row.to,field)
	if path.is_empty():
		return {}
	# 空袭后控制区可能消失。只允许经过己方已驻守格的更短捷径，目标与先头不变。
	var cost := float(field.dist[row.to])
	if path!=row.path:
		if not live or cost>=row.cost or path.size()>row.path.size():
			return {}
		for h in path:
			if h not in row.path and s.hex_units_side(h,s.active_side).is_empty():
				return {}
	if not is_equal_approx(cost,row.cost) and (not live or cost>row.cost):
		return {}
	var move := row.duplicate()
	move.cost = cost
	var after := _after(s,move)
	if not _supply(s if root==null else root,s,after,row):
		return {}
	return {"field":field,"after":after}


func _initial(s: GameState, plan: Dictionary) -> bool:
	if not available(s,plan):
		message = "当前没有可比较的机动部署，请核对行动阶段与目标。"
		return false
	_post = plan.intent.get("post",{}).get("uid","")
	if _post!="" and (not s.is_on_map(_post) or s.unit_state[_post].hex!=plan.intent.post.hex):
		message = "分遣队尚未到位，先按原令部署，再暂停比较主力方案。"
		return false
	_points = plan.goal.points.duplicate()
	if plan.goal.verb=="夺取":
		_points = Objective.pending(s,plan.goal)
	if "clear" in plan.intent.tasks and not (plan.has("resume") and plan.resume.mission.cleared):
		var front: Array = plan.intent.contacts.filter(func(h):return not s.enemy_units_at(h,s.active_side).is_empty())
		if not front.is_empty():
			_points = front
	if _points.is_empty():
		message = "目标已控制，当前应核对守备与接防。"
		return false
	_root=s
	var desk := Desk.new()
	_picture = desk.battlefield_snapshot(s)
	_protected.clear()
	_blocked.clear()
	_fields.clear()
	_failures.clear()
	for p in _picture.front.gaps.values()+_picture.front.penetrations.values():
		for h in p.wings:
			_protected[h]=true
	for h in _picture.objectives.sites:
		if _picture.objectives.sites[h].control==s.active_side:
			_protected[h]=true
	for h in plan.goal.points:
		_protected[h]=true
	for u in _picture.forces.units:
		var f: Dictionary = _picture.forces.units[u]
		var role: String = desk._planner.corridor.orders.get(u,{}).get("role","")
		if f.guard or (f.assigned and role not in ["assault","clear"]) or u==_post or u in plan.intent.get("wing",{}).get("ids",[]) or (plan.has("resume") and u in plan.resume.mission.guards):
			_blocked[u]=true
	return true


func _pool(s: GameState) -> Array:
	var rows := []
	for u in _picture.forces.units:
		var f: Dictionary = _picture.forces.units[u]
		if _blocked.has(u) or f.adjacent or f.attack<=0 or s.is_dg(u) or s.is_oos(u) or s.is_artillery(u) \
				or not s.regular_combat_unit(u) or s.is_bridging_unit(u) or not s.profile.unit_may_attack(s,u) \
				or not s._may_move_now(u) or s.movement_block_reason(u)!="" or s.is_enemy_zoc(f.hex,s.active_side):
			continue
		if _protected.has(f.hex) and not s.is_armor(u) and _picture.forces.combat.get(f.hex,[]).size()<=1:
			continue
		var d := _distance(f.hex,_points)
		if d==0:
			continue
		rows.append({"uid":u,"start":f.hex,"d":d,"power":f.attack,"armor":s.is_armor(u),
			"rank":d-0.25*minf(12,f.movement)-0.15*f.attack})
	rows.sort_custom(func(a,b):return a.rank<b.rank)
	return rows.slice(0,LIMIT)


func _candidates(s: GameState, unit: Dictionary) -> Array:
	var bids := []
	var u: String = unit.uid
	var field := s.walk_field(u)
	_fields[u]=field
	var nearby := []
	for h in field.get("dist",{}):
		var d := _distance(h,_points)
		if d>=unit.d or s.is_exit_hex(h) or s.is_enclosed_hex(h) or s.stack_room_at(h,s.active_side)<=0:
			continue
		var contact: bool = _picture.contacts.has(h) or s.is_enemy_zoc(h,s.active_side) or s._nb_list[h].any(func(n):return _picture.contacts.has(n))
		var cost: float = field.dist[h]
		nearby.append({"uid":u,"origin":unit.start,"to":h,"d":d,"gain":unit.d-d,"cost":cost,
			"armor":unit.armor,"contact":contact,"power":unit.power,"score":-d*3.0+unit.power*0.35-cost*0.12})
	nearby.sort_custom(func(a,b):return a.score>b.score)
	var open := 0
	var close := 0
	for row in nearby:
		if (row.contact and close>=4) or (not row.contact and open>=4):
			continue
		row.path = _path(s,u,row.to,field)
		if row.path.is_empty():
			continue
		if row.contact:
			close+=1
		else:
			open+=1
		row.bypass = not row.contact and row.path.size()>1+row.gain \
			and row.path.any(func(h):return _picture.contacts.keys().any(func(t):return HexGrid.distance(h,t)<=3))
		bids.append(row)
		if open>=4 and close>=4:
			break
	return bids


func _score(row: Dictionary, style: String) -> float:
	match style:
		"pin":
			return row.score+int(row.armor)*2.0 if not row.contact and row.d>0 else -INF
		"armor":
			return row.score+row.power*0.7-row.cost*0.6 if row.armor and row.contact else -INF
		"flank":
			return row.score+row.gain*0.5 if row.bypass else -INF
		"screen":
			return row.score+int(not row.armor)*3.0-row.cost*0.4 if not row.contact else -INF
	return row.score+int(row.contact)*3.0+row.gain*0.3


func _holds(v: GameState, origin: String) -> bool:
	if not _protected.has(origin):
		return true
	return v.hex_units_side(origin,v.active_side).any(func(u):return v.regular_combat_unit(u) and not v.is_artillery(u) and v.has_zoc(u))


func _trial(s: GameState, row: Dictionary, first: bool) -> Dictionary:
	var field: Dictionary = _fields[row.uid] if first else s.walk_field(row.uid)
	var path := _path(s,row.uid,row.to,field)
	if path.is_empty():
		return {}
	var move := row.duplicate()
	move.path = path
	move.cost = float(field.dist[row.to])
	var after := _after(s,move)
	if not _holds(after,row.origin):
		_failures.front=true
		return {}
	if not _supply(_root,s,after,move):
		_failures.supply=true
		return {}
	return {"move":move,"after":after}


## 比较接敌方向时只用预估，所有列移沿用规则层。不给未接敌方案虚构赔率。
func _contact(v: GameState, rows: Array, style: String) -> Dictionary:
	var best := {}
	var high := -INF
	for row in rows:
		for target in v._nb_list[row.to]:
			if not _picture.contacts.has(target) or not v.can_attack_from(row.uid,target):
				continue
			var ids := v.attackers_for(target,v.active_side).filter(func(u):return not _blocked.has(u))
			var raid := false
			if row.armor and style=="armor" and target in v.overrun_targets_for(row.uid):
				var group := v.overrun_attackers(row.uid,target)
				var f := v.forecast_combat(target,group,true)
				if not f.is_empty() and not group.any(func(u):return _blocked.has(u)) and Attack.column(v,v.active_side,target,f)>=4:
					ids = group
					raid = true
			if row.uid not in ids:
				continue
			var forecast := v.forecast_combat(target,ids,raid)
			if forecast.is_empty():
				continue
			var col := Attack.column(v,v.active_side,target,forecast)
			var score := int(raid)*10.0+mini(col,7)-_distance(target,_points)*2.0
			if score>high:
				high = score
				best = {"hex":target,"column":col,"odds":v.column_name(clampi(col,0,v.crt.columns.size()-2)),
					"ids":ids,"count":ids.size(),"estimated":_picture.contacts[target].estimated,"raid":raid}
	return best

func _option(s: GameState, bids: Array, style: String, used: Array) -> Dictionary:
	var ranked := []
	var probes:=0
	for row in bids:
		if style=="pin" and _protected.has(row.origin) and _picture.forces.combat.get(row.origin,[]).size()==1:continue
		var weight := _score(row,style)
		if weight>-INF and row.to not in used:
			ranked.append({"weight":weight,"row":row})
	ranked.sort_custom(func(a,b):return a.weight>b.weight)
	var tried:={}
	for item in ranked.slice(0,18 if style=="pin" else 5):
		if style=="pin":
			if tried.has(item.row.to):continue
			tried[item.row.to]=true
		var v := s
		var rows := []
		var origin: String = item.row.origin
		if _protected.has(origin) and _picture.forces.combat.get(origin,[]).size()==1:
			# 先让次要部队接替阵地，原先头才能出动。
			var replacements := []
			for u in _fields:
				var from: String = s.unit_state[u].hex
				if u==item.row.uid or _protected.has(from) or not s.has_zoc(u) or s.is_armor(u) \
						or not _fields[u].dist.has(origin) or s.stack_room_at(origin,s.active_side)<=0:
					continue
				replacements.append({"uid":u,"origin":from,"to":origin,"armor":false,"contact":false,
					"relief":true,"weight":s.effective_attack(u)+_fields[u].dist[origin]})
			replacements.sort_custom(func(a,b):return a.weight<b.weight)
			for r in replacements.slice(0,3):
				var alt := _trial(s,r,true)
				if not alt.is_empty() and alt.move.cost>0:
					v = alt.after
					rows.append(alt.move)
					break
			if rows.is_empty():
				continue
		var lead := _trial(v,item.row,rows.is_empty())
		if lead.is_empty():
			continue
		rows.append(lead.move)
		var view: GameState = lead.after
		var support := []
		var pin:={}
		for r in bids:
			if r.uid==item.row.uid or r.to==item.row.to or (style in ["screen","flank"] and r.contact):
				continue
			var gap := HexGrid.distance(r.to,item.row.to)
			if style=="pin":
				if not r.contact or r.armor or not s.has_zoc(r.uid) or gap>3 or r.d==0 or not s.hex_units(r.to).is_empty():continue
				if not s._nb_list[r.to].any(func(h):return _picture.contacts.has(h)):continue
				support.append({"row":r,"weight":-r.power-gap*3+0.15*r.gain})
				continue
			if gap>2 or (style=="screen" and r.d<=item.row.d):
				continue
			var bonus := 2*int(r.armor and style=="armor")+2*int(gap==1)
			support.append({"row":r,"weight":r.score+bonus})
		support.sort_custom(func(a,b):return a.weight>b.weight)
		var screened:={}
		for partner in support:
			if style=="pin" and screened.has(partner.row.to):continue
			if screened.size()>=(4 if style=="pin" else 2):break
			screened[partner.row.to]=true
			if rows.size()>=2:
				break
			var second := _trial(view,partner.row,false)
			if second.is_empty():
				continue
			if style=="pin":
				if probes>=16:return {}
				probes+=1
				pin=Trial.pin_effect(view,second.after,_picture,lead.move,second.move)
				if pin.is_empty():continue
			rows.append(second.move)
			view = second.after
			break
		if rows.size()==1 and style in ["screen","pin"]:
			continue
		var target := {} if style=="pin" else _contact(view,rows,style)
		var exposed := rows.filter(func(r):return r.contact).size()
		if style!="pin" and exposed>0 and (target.is_empty() or target.column<2):
			_failures.odds=true
			continue
		if style=="armor" and exposed>0 and not target.get("raid",false) and target.column<4:
			continue
		if style=="armor" and exposed==0:
			continue
		var checked := Supply.judged(s,s.active_side)
		var facts := {"kind":"course","style":style,"units":rows.size(),"armor":rows.filter(func(r):return r.armor).size(),
			"distance":item.row.d,"gain":item.row.gain,"exposed":exposed,"supply":checked,
			"column":target.get("column",-1),"estimated":target.get("estimated",false),"raid":target.get("raid",false)}
		var result:={"style":style,"rows":rows,"target":target,"facts":facts,"turn":s.turn,"phase":s.phase,"board":s.get_instance_id()}
		if style=="pin":result.pin=pin
		return result
	return {}


## 每次只计算一支部队或一个方案，允许界面在两次计算之间处理关窗、改令和局面变化。
func begin(s: GameState, plan: Dictionary) -> Dictionary:
	message = ""
	if not _initial(s,plan):
		return {}
	var styles := ["armor","direct","flank","screen"] if "armor" in plan.intent.tasks else ["direct","armor","flank","screen"]
	if plan.intent.get("pin_post",{}).get("turn")!=s.turn:styles.append("pin")
	return {"plan":plan,"units":_pool(s),"styles":styles,"bids":[],"used":[],"results":[]}


func advance(work: Dictionary) -> bool:
	if work.is_empty():
		return true
	if not available(_root,work.plan):
		work.results.clear()
		message = "局面已变化，请重新拟案。"
		return true
	if not work.units.is_empty():
		work.bids.append_array(_candidates(_root,work.units.pop_front()))
		return false
	if work.has("trial_index"):
		var plan: Dictionary = work.results[work.trial_index]
		var v := _root
		for row in plan.course.rows:
			v = _after(v,row)
		Trial.new().run(v,_picture,_blocked,_protected,plan)
		work.trial_index+=1
		if work.trial_index<work.results.size():return false
		if work.plan.intent.has("priority") or "armor" not in work.plan.intent.tasks:
			Strategy.rank(work.results,work.plan.intent.get("priority",""))
		return true
	var style: String=work.styles.pop_front()
	var option := _option(_root,work.bids,style,[] if style=="pin" else work.used)
	if not option.is_empty():
		# 同一组落位只算一案，不能调换先后顺序充数。
		var cells: Array = option.rows.map(func(r):return r.to)
		if not work.results.any(func(p):return p.course.rows.size()==cells.size() and p.course.rows.all(func(r):return r.to in cells)):
			work.used.append(option.rows[1 if option.rows[0].has("relief") else 0].to)
			var copy: Dictionary = work.plan.duplicate(true)
			copy.course = option
			work.results.append(copy)
	if not work.styles.is_empty() and (work.results.size()<3 or work.plan.intent.has("priority") or "armor" not in work.plan.intent.tasks):
		return false
	if not work.results.is_empty():
		work.trial_index = 0
		return false
	message = "未找到可推进且能保留守备的合法部署。"
	if _failures.has("supply"):
		message += "有路线会影响补给。"
	if _failures.has("odds"):
		message += "接敌方案兵力不足。"
	return true


func generate(s: GameState, plan: Dictionary) -> Array:
	var work := begin(s,plan)
	while not advance(work):
		pass
	return work.get("results",[])


static func verify(s: GameState, plan: Dictionary) -> bool:
	if not available(s,plan) or plan.course.board!=s.get_instance_id() or plan.course.turn!=s.turn or plan.course.phase!=s.phase:
		return false
	var checker := new()
	if not checker._initial(s,plan):
		return false
	var pool := checker._pool(s).map(func(row):return row.uid)
	var v := s
	var first: GameState
	if plan.course.rows.size() not in [1,2] or not TITLES.has(plan.course.style):
		return false
	for r in plan.course.rows:
		if r.uid not in pool or checker._blocked.has(r.uid):
			return false
		pool.erase(r.uid)
		var test := check_step(v,r,s)
		if test.is_empty() or not checker._holds(test.after,r.origin):
			return false
		v=test.after
		if first==null:first=v
	if plan.course.style=="pin":
		var rows: Array=plan.course.rows
		return rows.size()==2 and plan.course.target.is_empty() and plan.course.has("pin") and not plan.course.pin.is_empty() \
			and Trial.pin_effect(first,v,checker._picture,rows[0],rows[1])==plan.course.pin
	return not plan.course.has("pin") and checker._contact(v,plan.course.rows,plan.course.style)==plan.course.target


static func summary(course: Dictionary) -> String:
	var f: Dictionary = course.facts
	var line := "%s　调动%d支，装甲%d支，先头推进%d格，尚距%d格。"%[TITLES[course.style],f.units,f.armor,f.gain,f.distance]
	line += "补给可维持。" if f.supply else "当前不判补给。"
	if course.style=="pin":
		line+="一部前出，一部牵制，不安排主动强攻。"
	elif f.exposed==0:
		line+="预计暂不接敌。"
	else:
		var target: Dictionary = course.target
		line+="%d支接敌，%s可用%d支，修正后%s%s。"%[f.exposed,"突袭" if f.raid else "合击",target.count,"估计" if f.estimated else "",target.odds]
	return line+Trial.summary(f)


static func describe(s: GameState, course: Dictionary) -> String:
	var lines := [summary(course)]
	for m in course.rows:
		lines.append("%s%s　%s → %s（消耗%.1f）"%["接防 " if m.has("relief") else "",s.unit_name(m.uid),Desk.location(m.origin),Desk.location(m.to),m.cost])
	if course.has("pin"):
		lines.append("%s 牵制 %s 的敌军，守至本次己方行动结束。"%[s.unit_name(course.rows[1].uid),Desk.location(course.pin.hex)])
	if not course.target.is_empty():
		var action := "拟攻击 " if course.facts.get("trial",{}).get("take",0)>=0 else "拟接敌 "
		lines.append(action+Desk.location(course.target.hex)+"，临战复核。")
	if course.has("order"):
		lines.append("若两处均可交战，先攻%s，再攻%s，预计比倒序多造成%.2f步退却折损。"%[
			Desk.location(course.order.first),Desk.location(course.order.second),course.facts.trial.orderGain/100.0])
	return "\n".join(lines)
