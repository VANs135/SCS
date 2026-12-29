extends RefCounted

## 四作共用的合围计划。只评估堆顶可见的相邻敌群，不把控制区当作不可通行的墙。
const Supply = preload("res://scripts/ai/ai_front_supply.gd")
const Screen = preload("res://scripts/ai/ai_line_screen.gd")
const Objective = preload("res://scripts/ai/ai_objective_attack.gd")

var orders := {}
var guards := {}
var targets := []
var mode := ""
var focus := ""
var _phase := -1
var _issued := ""
var _checked_revision := -1
var _candidates := []


func reset() -> void:
	orders.clear()
	guards.clear()
	targets.clear()
	mode=""
	focus=""
	_phase=-1
	_issued=""
	_checked_revision=-1
	_candidates.clear()


func snapshot() -> Dictionary:
	return {"mode":mode,"focus":focus,"targets":targets.duplicate(),"guards":guards.duplicate(),"orders":orders.duplicate(true)}


## 以格而非枚数计算规模。外围需同时考虑敌军能走的格边和能追溯补给的格边。
func _groups(s: GameState, side: String) -> Array:
	var top := {}
	for u in s.observed_enemies(side):
		top[s.unit_state[u].hex]=u
	var seen := {}
	var groups := []
	var enemy := s.other_side(side)
	for root in top:
		if seen.has(root):
			continue
		var cells := [root]
		seen[root]=true
		var i := 0
		while i<cells.size():
			var h: String = cells[i]
			i+=1
			for n in s._nb_list[h]:
				if top.has(n) and not seen.has(n):
					seen[n]=true
					cells.append(n)
		if cells.size()<2 or cells.size()>6:
			continue
		var edge := {}
		var force := 0.0
		var ids := []
		for h in cells:
			var u: String = top[h]
			ids.append(u)
			force+=s.printed_attack(u)
			for n in s._nb_list[h]:
				if not top.has(n) and s.hexes.has(n) and (s.can_enter_for_zoc(u,h,n) or s.can_enter_for_zoc("",n,h,enemy)):
					edge[n]=true
		if not edge.is_empty():
			groups.append({"cells":cells,"edge":edge.keys(),"ids":ids,"force":force})
	return groups


func _covers(s: GameState, u: String, h: String, n: String) -> bool:
	return n==h or (n in s._nb_list[h] and Screen._projects(s,u,h,n))


## 留下覆盖外围所需的守军。覆盖相同时把廉价分队留下，释放同格的机动部队。
func _posts(s: GameState, side: String, ai, group: Dictionary, busy: Array) -> Dictionary:
	var candidates := {}
	var contact := false
	for n in group.edge:
		for h in [n]+s._nb_list[n]:
			for u in s.hex_units_side(h,side):
				if u in busy or ai.field_front.exempt.has(u) or ai.line_screen.posts.get(u,h)!=h:
					continue
				if not s.has_zoc(u) or s.is_dg(u) or s.is_oos(u) or not _covers(s,u,h,n):
					continue
				if not candidates.has(u) and not Supply.supplied(s,side,u):
					continue
				candidates.get_or_add(u,[]).append(n)
				if h==n:
					contact=true
	if not contact:
		return {}
	var open: Array = group.edge.duplicate()
	var pins := {}
	while not open.is_empty():
		var winner := ""
		var best := -INF
		for u in candidates:
			var covered: int = candidates[u].filter(func(n):return n in open).size()
			if covered==0:
				continue
			var rank := covered*50.0-Screen._cost(s,u)
			if rank>best:
				best=rank
				winner=u
		if winner=="":
			break
		pins[winner]=s.unit_state[winner].hex
		for n in candidates[winner]:
			open.erase(n)
	if open.size()>6 or pins.is_empty():
		return {}
	if not pins.values().any(func(h):return h in group.edge):
		for u in candidates:
			if s.unit_state[u].hex in group.edge:
				pins[u]=s.unit_state[u].hex
				break
	return {"open":open,"pins":pins}


func _isolated(s: GameState, side: String, ids: Array) -> bool:
	var enemy := s.other_side(side)
	for u in ids:
		if not s.is_on_map(u) or (s.profile.has_method("unit_supply_exempt") and s.profile.unit_supply_exempt(s,u)) or Supply.supplied(s,enemy,u):
			return false
	return true


func _decide(s: GameState, side: String, ai, group: Dictionary, pins: Dictionary) -> void:
	guards=pins.duplicate()
	targets=group.cells.duplicate()
	var goals: Dictionary = ai.planner.goal_weights()
	var critical := false
	var best := -INF
	for h in targets:
		var key: bool = goals.has(h) or h in ai.planner.emergency_hexes or ai.objective_attack.focus==h \
				or s._nb_list[h].any(func(n):return ai.field_front.points.has(n) and not s.hex_units_side(n,side).is_empty())
		critical=critical or key
		var ids := s.attackers_for(h,side).filter(func(u):return u not in ai.staff_reserved and u not in ai.fj_bridge.guards)
		var p := s.forecast_combat(h,ids)
		if p.is_empty():
			continue
		var rank := 4.0*float(key)+Objective.column(s,side,h,p)
		if rank>best:
			best=rank
			focus=h
	# 有更远的战役目标时监视低威胁残部。威胁要点或仍有可观反冲击力时优先组织进攻。
	mode="reduce" if critical or group.force>=2.0*targets.size() or goals.is_empty() else "contain"
	if mode=="contain":
		focus=""
		for h in targets:
			ai.line_screen.counters.erase(h)
	for u in guards:
		ai.field_front.guards[u]=guards[u]
	var message := "%s %s" % ["合围监视" if mode=="contain" else "合围歼击","、".join(targets)]
	if message not in ai.log_lines:
		ai.log_lines.append(message)


func prepare(s: GameState, side: String, ai) -> void:
	if _phase==s.phase:
		# 战斗、突袭和退却都可能打开缺口，不能继续按已封闭的态势压低目标优先级。
		if mode in ["contain","reduce"] and _checked_revision!=s.state_revision:
			_checked_revision=s.state_revision
			if not guards.keys().all(func(u):return s.is_on_map(u) and s.unit_state[u].hex==guards[u] and s.has_zoc(u)) \
					or targets.any(func(h):return s.enemy_units_at(h,side).is_empty() or Supply.supplied(s,s.other_side(side),s.visible_defenders(h,side)[0])):
				cancel()
		return
	reset()
	_phase=s.phase
	if s.phase not in [GameState.Phase.MOVEMENT,GameState.Phase.BARRAGE,GameState.Phase.COMBAT,GameState.Phase.EXPLOITATION] \
			or not Supply.judged(s,side) or not Supply.judged(s,s.other_side(side)) or ai.planner.corridor.active:
		return
	var busy: Array = ai.staff_reserved+ai.fj_bridge.guards
	for group in _groups(s,side):
		var post := _posts(s,side,ai,group,busy)
		if post.is_empty():
			continue
		if post.open.is_empty():
			if _isolated(s,side,group.ids):
				_decide(s,side,ai,group,post.pins)
				return
			continue
		if s.phase in [GameState.Phase.MOVEMENT,GameState.Phase.EXPLOITATION]:
			group.reduce=group.force>=2.0*group.cells.size() or group.cells.any(func(h):return ai.planner.goal_weights().has(h))
			group.rank=group.force+group.cells.size()-post.open.size()+4*int(group.reduce)
			_candidates.append(group)
	_candidates.sort_custom(func(a,b):return a.rank>b.rank)


func _bids(s: GameState, side: String, ai, free: Array, post: Dictionary, group: Dictionary, walk: Callable, fields: Dictionary) -> Array:
	var sites := {}
	for n in post.open:
		for h in [n]+s._nb_list[n]:
			if not sites.has(h) and ai.breakthrough._can_post(s,side,h):
				sites[h]=true
	var bids := []
	for u in free:
		if post.pins.has(u) or not Screen._mobile(s,u):
			continue
		var start: String = s.unit_state[u].hex
		for h in sites:
			if HexGrid.distance(start,h)>5:
				continue
			var cover: Array = post.open.filter(func(n):return _covers(s,u,h,n))
			if cover.is_empty() or not post.pins.keys().any(func(v):return ai.front_sectors._linked(s,u,h,v,post.pins[v])):
				continue
			if not fields.has(u) and fields.size()<8:
				fields[u]=walk.call(u).get("dist",{})
			if not fields.get(u,{}).has(h):
				continue
			var cost := float(fields[u][h])+float(s.is_enemy_zoc(h,side))
			# 需要歼击时优先接敌，但仍须留在支点掩护下，避免钻入多个敌堆之间。
			if group.reduce and s.phase==GameState.Phase.MOVEMENT:
				var neighbors: Array = s._nb_list[h].filter(func(k):return k in group.cells)
				if neighbors.size()==1 and s.profile.attack_entry_allowed(s,u,h,neighbors[0]) \
						and s.profile.can_attack_across_edge(s.edge_kind(h,neighbors[0]),s.weather):
					cost-=3.0
			bids.append({"uid":u,"hex":h,"cover":cover,"cost":cost})
	bids.sort_custom(func(a,b):return a.cost<b.cost)
	return bids.slice(0,48)


## 一翼能独立封口就不派第二翼。双翼必须占不同方向，各自补上另一翼控制不到的格。
func _options(bids: Array, open: Array) -> Array:
	var options := []
	for i in bids.size():
		var a: Dictionary = bids[i]
		if a.cover.size()==open.size():
			options.append({"moves":[a],"cost":a.cost})
			continue
		for j in range(i):
			var b: Dictionary = bids[j]
			if a.uid==b.uid or b.cover.size()==open.size() or HexGrid.distance(a.hex,b.hex)<3:
				continue
			if open.all(func(n):return n in a.cover or n in b.cover):
				options.append({"moves":[b,a],"cost":a.cost+b.cost+20.0})
	options.sort_custom(func(a,b):return a.cost<b.cost)
	return options


func _verified(s: GameState, side: String, group: Dictionary, moves: Array) -> bool:
	var view := s
	for job in moves:
		var next := Supply.preview(view,job.uid,job.hex)
		if not Supply.preserves(view,next,side,job.uid):
			return false
		view=next
	return _isolated(view,side,group.ids)


func plan(s: GameState, side: String, ai, queue: Array, held: Array, walk: Callable) -> void:
	if _candidates.is_empty() or mode!="" or not ai.field_front.active or ai.planner.corridor.active:
		return
	var fields := {}
	var checks := 0
	for group in _candidates.slice(0,3):
		# 原本为防止该敌群穿插而待机的预备队，可前出到同一防区的封口位置。
		var local: Array = ai.front_sectors.sectors.filter(func(row):return row.role=="reserve" and row.enemy in group.cells).map(func(row):return row.unit)
		var pool: Array = ai.breakthrough._pool(s,side,ai,queue,held.filter(func(u):return u not in local))
		var post := _posts(s,side,ai,group,held.filter(func(u):return ai.line_screen.posts.get(u,"")!=s.unit_state.get(u,{}).get("hex","")))
		if post.is_empty() or post.open.is_empty() or _isolated(s,side,group.ids):
			continue
		var bids := _bids(s,side,ai,pool,post,group,walk,fields)
		for option in _options(bids,post.open):
			if checks>=3:
				return
			checks+=1
			if not _verified(s,side,group,option.moves):
				continue
			_checked_revision=s.state_revision
			targets=group.cells.duplicate()
			mode="closing"
			guards=post.pins.duplicate()
			for u in guards:
				ai.field_front.guards[u]=guards[u]
			for job in option.moves:
				if job.uid in local:
					ai.front_sectors.cancel(job.uid)
				orders[job.uid]=job
			return


func valid(s: GameState, side: String, ai, u: String) -> bool:
	var job: Dictionary = orders[u]
	if not ai.breakthrough._can_post(s,side,job.hex) or s.is_dg(u) or s.is_oos(u) or s.unit_phase_done(u):
		return false
	if not guards.keys().all(func(v):return s.is_on_map(v) and s.unit_state[v].hex==guards[v] and s.has_zoc(v)):
		return false
	var ids := []
	for h in targets:
		var top := s.visible_defenders(h,side)
		if top.is_empty():
			return false
		ids.append(top[0])
	var pending := []
	for v in orders:
		if not s.is_on_map(v):
			return false
		if s.unit_state[v].hex!=orders[v].hex:
			if s.unit_phase_done(v) or s.is_oos(v) or s.is_dg(v) or not ai.breakthrough._can_post(s,side,orders[v].hex) \
					or not ai._walk_cached(v).get("dist",{}).has(orders[v].hex):
				return false
			pending.append(orders[v])
	return _checked_revision==s.state_revision or _verified(s,side,{"ids":ids},pending)


func issued(u: String) -> void:
	_issued=u


func cancel() -> void:
	_issued=""
	orders.clear()
	guards.clear()
	mode=""
	focus=""
	targets.clear()


## 动画交回后只按真实落子认定闭合。先手取消时后手不能独自出击。
func reconcile(s: GameState, side: String, ai, before_step := false) -> void:
	if _issued=="" or mode!="closing":
		return
	var u := _issued
	if not s.is_on_map(u) or s.unit_state[u].hex!=orders[u].hex:
		if before_step:
			cancel()
		return
	_issued=""
	guards[u]=orders[u].hex
	ai.field_front.guards[u]=orders[u].hex
	if not orders.keys().all(func(v):return guards.has(v)):
		return
	for group in _groups(s,side):
		if group.cells.size()!=targets.size() or not group.cells.all(func(h):return h in targets):
			continue
		var post := _posts(s,side,ai,group,ai.staff_reserved+ai.fj_bridge.guards)
		if not post.is_empty() and post.open.is_empty() and _isolated(s,side,group.ids):
			_decide(s,side,ai,group,post.pins)
			return
	cancel()
