extends RefCounted

## 只记可见的敌占格和已授权的方向。候选路径不进入存档，每次行动前重算。
const Courses=preload("res://scripts/ai/staff_courses.gd")
const Desk=preload("res://scripts/ai/ai_command_desk.gd")
const Supply=preload("res://scripts/ai/ai_front_supply.gd")
const Field=preload("res://scripts/ai/staff_field_order.gd")


static func _distance(h: String,points: Array) -> int:
	var best:=9999
	for p in points:best=mini(best,HexGrid.distance(h,p))
	return best


static func _contacts(s: GameState,side: String) -> Dictionary:
	var visible:={}
	for u in s.unit_state:
		if s.unit_side(u)==side or not s.is_on_map(u):continue
		var h: String=s.unit_state[u].hex
		if s.hexes.has(h) and not s.is_exit_hex(h):visible[h]=true
	return visible


static func _threats(s: GameState,spec: Dictionary,visible: Dictionary) -> Dictionary:
	var sites:={}
	var wing: Dictionary=spec.get("wing",{})
	for u in wing.get("ids",[]):
		if s.is_on_map(u) and s.regular_combat_unit(u):
			sites[s.unit_state[u].hex]="南翼" if wing.side=="south" else "北翼"
	if spec.has("post"):
		sites[spec.post.hex]="后路" if spec.post.role=="road" else "补防阵地"
	var threats:={}
	for h in sites:
		for n in s._nb_list.get(h,[]):
			if visible.has(n) and s.can_enter_for_zoc("",n,h,s.other_side(s.active_side)):
				threats[n]={"site":h,"name":sites[h]}
	return threats


static func enabled(g) -> bool:
	return g.mission!=null and not g.mission.spec.has("axes") and g.job.get("verb") in ["夺取","抵达"] and not g.job.points.is_empty()


static func begin(s: GameState,g) -> void:
	if not enabled(g) or g.watch.has("sector"):return
	var visible:=_contacts(s,g.side)
	g.watch.sector={"occupied":_blocked(s,g,visible),
		"existing":_threats(s,g.mission.spec,visible).keys(),"open":{}}


## 除敌军驻守格外，记录受敌控制的道路。只有控制区实际消失才算路已打开。
static func _blocked(s: GameState,g,visible: Dictionary) -> Array:
	var occupied:={}
	for h in visible:
		var d:=_distance(h,g.job.points)
		if d>6:continue
		if d<=5:occupied[h]=true
		for n in s._nb_list.get(h,[]):
			if not s.hexes.has(n) or occupied.has(n) or s.is_exit_hex(n) or not s._hex_has_road(n):continue
			if s.is_enemy_zoc(n,g.side) and _distance(n,g.job.points)<=5:occupied[n]=true
	return occupied.keys()


static func valid(s: GameState,watch: Dictionary) -> bool:
	if not watch.has("sector"):return true
	var record=watch.sector
	if not record is Dictionary or not record.get("occupied") is Array or not record.get("existing") is Array or not record.get("open") is Dictionary:return false
	for h in record.occupied+record.existing+record.open.keys():
		if not h is String or not s.hexes.has(h) or s.is_exit_hex(h):return false
	for t in record.open.values():
		if not t is int or t>s.turn:return false
	return true


## 受令时已接敌的阵位不重复请示。接触解除后再出现，作为新威胁。
static func observe(s: GameState,g) -> Array:
	if not enabled(g):return []
	begin(s,g)
	var m=g.mission
	var record: Dictionary=g.watch.sector
	var visible:=_contacts(s,g.side)
	var contacts:=_threats(s,m.spec,visible)
	record.existing=record.existing.filter(func(h):return contacts.has(h))
	m.openings.clear()
	var blocked:=_blocked(s,g,visible)
	for h in record.occupied:
		if h not in blocked:record.open[h]=s.turn
	record.occupied=blocked
	for h in record.open.keys():
		if h in blocked or s.turn>record.open[h]+1 or not s.hex_units_side(h,g.side).is_empty():
			record.open.erase(h)
			continue
		if not s.is_enemy_zoc(h,g.side) and _distance(h,g.remaining)<=5:
			m.openings.append(h)
	var fresh:=[]
	for h in contacts:
		if h not in record.existing:
			var t: Dictionary=contacts[h]
			fresh.append({"hex":h,"site":t.site,"name":t.name})
	return fresh


static func _pool(s: GameState,v: Dictionary,m,targets: Array) -> Array:
	var protected:={}
	for gap in v.front.gaps.values()+v.front.penetrations.values():
		for h in gap.wings:protected[h]=true
	var pool:=[]
	for u in v.forces.reserve_candidates:
		var f: Dictionary=v.forces.units[u]
		if u in m.guards or m.on_station(s,u) or f.hex in m.points or not s._may_move_now(u) or s.movement_block_reason(u)!="":continue
		if v.forces.combat.get(f.hex,[]).size()<=1 and (protected.has(f.hex) or v.objectives.sites.has(f.hex) or v.roads.junctions.has(f.hex)):continue
		var d:=_distance(f.hex,targets)
		if d<=f.movement+1:pool.append({"uid":u,"origin":f.hex,"distance":d})
	pool.sort_custom(func(a,b):return a.distance<b.distance)
	return pool.slice(0,8)


## 在原目标前方推进，禁止为追击而越过目标或横穿其他战区。
static func _towards(s: GameState,origin: String,dest: String,points: Array) -> bool:
	var start:=Field.pos(s,origin)
	var step:=Field.pos(s,dest)-start
	for p in points:
		var axis:=Field.pos(s,p)-start
		if step.dot(axis)>0 and step.dot(axis)<=axis.length_squared() and HexGrid.distance(origin,dest)+HexGrid.distance(dest,p)<=HexGrid.distance(origin,p)+1:
			return true
	return false


## 同一条原令内只沿目标方向穿过新空出的阵位，不沿敌军撤退方向更换主目标。
static func advance(ai,m) -> bool:
	var s: GameState=ai.state
	if m.openings.is_empty() or m.holding or m.deploying(s) or (m.has("clear") and not m.cleared) \
			or ((m.has("air") or m.has("scout")) and not m.attempts.has("done")):return false
	var stamp:=[s.turn,s.phase]
	if m.attempts.get("follow_window")==stamp:return false
	var gaps: Array=m.openings.duplicate()
	m.openings.clear()
	var scan:=[s.turn,s.phase,gaps]
	if m.attempts.get("gap_scan")==scan:return false
	m.attempts.gap_scan=scan
	var v:=Desk.new().battlefield_snapshot(s)
	var wing: Dictionary=m.spec.get("wing",{})
	var held: Array=ai._combat_reserved()+ai.field_front.guards.keys()+ai.line_screen.orders.keys()
	var bids:=[]
	for unit in _pool(s,v,m,gaps):
		var u: String=unit.uid
		if u in held or ai.planner.is_reserved(u) or ai.planner.corridor.has_task(u) or ai.planner.operations.relief_target(u)!="":continue
		var field: Dictionary=ai._walk_cached(u)
		var before:=_distance(unit.origin,m.points)
		for gap in gaps:
			if not field.get("dist",{}).has(gap) or _distance(gap,m.points)>=before or not _towards(s,unit.origin,gap,m.points):continue
			for h in [gap]+s._nb_list.get(gap,[]):
				if not field.dist.has(h) or v.forces.by_hex.has(h) or s.is_enemy_zoc(h,s.active_side):continue
				var left:=_distance(h,m.points)
				if left>_distance(gap,m.points) or left>=before or not _towards(s,unit.origin,h,m.points):continue
				var path:=Courses._path(s,u,h,field)
				if gap not in path:continue
				if not wing.is_empty() and path.any(func(cell):return not Field.outside(s,wing.side,wing.edge,cell)):continue
				bids.append({"uid":u,"origin":unit.origin,"to":h,"cost":field.dist[h],"path":path,"gap":gap,"rank":left*4+field.dist[h]})
	bids.sort_custom(func(a,b):return a.rank<b.rank)
	for row in bids.slice(0,8):
		var checked:=Courses.check_step(s,row)
		if checked.is_empty() or not Supply.preserves(s,checked.after,s.active_side,row.uid):continue
		if not ai._apply_move(row.uid,row.to,checked.field.dist,checked.field):continue
		m.attempts.follow_window=stamp
		m.attempts.follow_note="%s 通路打开，%s 由 %s 前出至 %s"%[Desk.location(row.gap),s.unit_name(row.uid),Desk.location(row.origin),Desk.location(row.to)]
		s.log_event("参谋调整　"+m.attempts.follow_note+"，主攻方向不变")
		return true
	return false


## 侧翼增援必须获批。增援位置须能掩护受威胁阵位，不得取道出图格或抽走既有守军。
static func support(s: GameState,g,h: String) -> Dictionary:
	if not enabled(g) or s.phase not in [GameState.Phase.MOVEMENT,GameState.Phase.EXPLOITATION] or g.mission.deploying(s):return {}
	if g.mission.spec.get("flank_post",{}).get("turn")==s.turn:return {}
	var contact: Dictionary=_threats(s,g.mission.spec,_contacts(s,g.side)).get(h,{})
	if contact.is_empty():return {}
	var v:=Desk.new().battlefield_snapshot(s)
	var best:={}
	for unit in _pool(s,v,g.mission,[contact.site]):
		var u: String=unit.uid
		if not v.forces.units[u].zoc or u==g.mission.spec.get("push",{}).get("lead"):continue
		var field:=s.walk_field(u)
		for dest in s._nb_list[contact.site]:
			if dest==h or v.forces.by_hex.has(dest) or dest in g.job.points or not s.can_enter_for_zoc(u,dest,contact.site,g.side):continue
			var path:=Courses._path(s,u,dest,field)
			if path.is_empty():continue
			var rank:=float(field.dist[dest])+3.0*int(s.is_enemy_zoc(dest,g.side))
			if not best.is_empty() and rank>=best.rank:continue
			var row:={"uid":u,"origin":unit.origin,"to":dest,"path":path,"cost":field.dist[dest],"rank":rank}
			if Supply.preserves(s,Courses._after(s,row),g.side,u):best=row
	return best
