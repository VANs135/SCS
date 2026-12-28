extends RefCounted

## 在主攻、接防、救援确定后，让就近的余部争取独立目标。分数只是比较依据，
## 不写入控制权或计分账本，实际收益仍由每作的规则结算。
const Supply = preload("res://scripts/ai/ai_front_supply.gd")
const Bridge = preload("res://scripts/ai/ai_fj_bridge.gd")
const Screen = preload("res://scripts/ai/ai_line_screen.gd")
const FIELD_LIMIT := 18
var orders := {}


## 只有能靠占地或完整过桥推进的目标才交给分队。INS 读当前剧本的条件，
## 不把出图口、补给起终点、损失门槛或计分档位当作可占领的地点。
static func sites(s: GameState, side: String, victory: Dictionary) -> Array:
	var out := []
	var single := {}
	for path in victory.get("paths",[]):
		var kind: String = path.kind
		if kind=="adjacent_occupied":
			# 此处按实际驻军判定。经过、曾控制或同格堆叠都不算第二格。
			if not path.met and path.side==side and path.progress.units>0 and path.progress.need==2:
				out.append({"id":path.id,"label":path.label,"kind":kind,"cells":path.hexes.slice(1),"one":true,
						"swing":0,"route":[],"weight":float(path.weight)})
			continue
		if kind not in ["vp","location","bridge","airfield","control_hexes","control_ring"]:
			continue
		var deny: bool = path.side!=side
		if bool(path.met)!=deny or path.hexes.is_empty():
			continue
		if kind=="airfield" and not path.get("aa_blockers",[]).is_empty():
			continue
		var cells: Array = path.hexes.filter(func(h):return s.control_of(h)!=side)
		if kind=="bridge":
			if path.route.size()<2:
				continue
			cells = [path.route.front(),path.route.back()]
		if cells.is_empty():
			continue
		# ROS 苏军破坏任一城格即可。INS 反制也只需打破一处已满足的全控条件。
		var one: bool = deny or kind=="bridge" or (kind=="location" and side=="soviet")
		# INS 5.6 双方各写了一条同一桥头的判胜条件。
		if kind=="control_hexes" and path.hexes.size()==1:
			if single.has(cells[0]):
				continue
			single[cells[0]]=true
		var swing := int(path.get("swing",path.get("vp",0)))
		if swing<=0 and kind not in ["control_hexes","control_ring"]:
			continue
		out.append({"id":path.id,"label":path.label,"kind":kind,"cells":cells,"one":one,"swing":swing,
				"group":path.hexes,"route":path.get("route",[]),"weight":float(path.weight)})
	return out


## 已接敌时，也识别战后推进只差一格就能改变档位的机会。桥必须完整通过，
## 不能用攻占任一桥头计算。条件式胜利不折算成分数。
static func band_targets(s: GameState, side: String, victory: Dictionary) -> Dictionary:
	var out := {}
	var gap := _next_band(victory,int(victory.get("score",0)))
	for site in sites(s,side,victory):
		if site.kind=="bridge" or site.swing<gap or (not site.one and site.cells.size()>1):
			continue
		for h in site.cells:
			out[h] = site.swing
	return out


static func _next_band(victory: Dictionary, score: int) -> int:
	var gap := 9999
	for band in victory.get("bands",[]):
		var delta := int(band.min)-score
		if delta>0:
			gap = mini(gap,delta)
	return gap


static func _open(s: GameState, side: String, h: String) -> bool:
	return s.hexes.has(h) and s.profile.in_play_area(h) and not s.is_exit_hex(h) and not s.is_full_hex_bridge(h) \
			and s.hex_units(h).is_empty() and not s.is_enemy_zoc(h,side) and s.stack_room_at(h,side)>0


static func _safe(s: GameState, side: String, u: String, h: String) -> bool:
	return not Supply.judged(s,side) or Supply.trace(s,side,u).has(h)


static func _free(s: GameState, side: String, u: String, planner, front, screen, sectors) -> bool:
	if front.exempt.has(u) or screen.posts.has(u) or screen.orders.has(u) or sectors.orders.has(u):
		return false
	if planner.is_reserved(u) or planner.operations.relief_target(u)!="" or planner.corridor.has_task(u):
		return false
	if not s.is_on_map(u) or s.unit_phase_done(u) or s.is_artillery(u) or s.is_oos(u) or s.is_dg(u):
		return false
	if s.unit_class(u) in ["ship","transport","marker","leader"] or s.effective_defense(u)<=0 or not s.has_zoc(u):
		return false
	var start: String = s.unit_state[u].hex
	# 城外两格内已经出现敌军。把同格余兵交给近战、反击和追击，不再分派远程夺点或警戒。
	if front.points.has(start) and s.enemy_hex_set(side).keys().any(func(h):return HexGrid.distance(start,h)<=2):
		return false
	return not s.is_enemy_zoc(start,side) and s.stack_room_at(start,side,[u])>0


func plan(s: GameState, side: String, planner, front, screen, sectors, attack, queue: Array, held: Array, walk: Callable) -> void:
	orders.clear()
	if not front.active or s.phase not in [GameState.Phase.MOVEMENT,GameState.Phase.EXPLOITATION]:
		return
	var v: Dictionary = planner.victory
	var goals := sites(s,side,v)
	var nearby := {}
	var finish := {}
	var pool := []
	var focus: String = attack.focus
	# 驻军在同一地点内换防，必须能从新位置用控制区掩护原格。
	var enemies := s.observed_enemies(side)
	for goal in goals:
		if not goal.one and goal.cells.size()==1 and goal.kind in ["location","control_hexes","control_ring"]:
			var last: String = goal.cells[0]
			for h in goal.group:
				if h!=last and HexGrid.distance(h,last)==1:
					finish[h]=last
		for h in goal.cells:
			if _open(s,side,h):
				nearby.get_or_add(h,[]).append(goal)
	if nearby.is_empty():
		return
	for u in queue:
		if u in held or not _free(s,side,u,planner,front,screen,sectors):
			continue
		var start: String = s.unit_state[u].hex
		var transfer := ""
		if front.guards.has(u):
			transfer = finish.get(start,"")
			if not nearby.has(transfer) or sectors.cover.has(u) or not Screen._projects(s,u,transfer,start):
				continue
			# 邻近威胁不得撤岗。快速部队及战雾下的敌堆按更大的威胁范围判断。
			if enemies.keys().any(func(e):
				var pos: String = s.unit_state[e].hex
				var radius := 4 if enemies[e]>1 or Screen._mobile(s,e) else 2
				return mini(HexGrid.distance(pos,start),HexGrid.distance(pos,transfer))<=radius):
				continue
		# 攻城展开范围内的后续梯队继续归主攻指挥，远处另一翼可以独立取分。
		if focus!="" and HexGrid.distance(start,focus)<=5:
			continue
		var near := 9999
		for h in nearby:
			near = mini(near,HexGrid.distance(start,h))
		if near<=minf(12.0,maxf(5.0,s.effective_ma(u)*2.0)):
			pool.append({"u":u,"cost":near+0.35*s.effective_attack(u),"transfer":transfer})
	pool.sort_custom(func(a,b):return a.cost<b.cost)
	var bids := []
	for row in pool.slice(0,FIELD_LIMIT):
		var u: String = row.u
		var field: Dictionary = walk.call(u)
		for h in nearby:
			if row.transfer!="" and h!=row.transfer:
				continue
			if not field.get("dist",{}).has(h) or not _safe(s,side,u,h):
				continue
			var path := s.move_path(u,h,field)
			if path.is_empty() or (row.transfer!="" and path.size()!=2):
				continue
			for goal in nearby[h]:
				if goal.kind=="bridge" and not Bridge._crosses(s,u,path,goal.route):
					continue
				var cost := float(field.dist[h])*0.45+s.effective_attack(u)*0.35
				bids.append({"uid":u,"goal":goal,"dest":h,"path":path,"cost":cost,"transfer":row.transfer!=""})
	# 每次只承诺一枚，再扣掉行军途中已能控制的格子。整组最后一格才计满额。
	var score := int(v.get("score",0))
	var claimed := {}
	var done := {}
	# 已在目标内的驻军补齐控制不需要额外抽调野战部队。
	var limit := mini(4,1+int(pool.size()/4.0)+int(bids.any(func(b):return b.transfer)))
	while orders.size()<limit:
		var best := {}
		var value := -INF
		var gap := _next_band(v,score)
		for bid in bids:
			var goal: Dictionary = bid.goal
			if orders.has(bid.uid) or done.has(goal.id) or claimed.has(bid.dest):
				continue
			var left := 0
			var take := 0
			for cell in goal.cells:
				if not claimed.has(cell):
					left+=1
					if cell in bid.path:
						take+=1
			var complete: bool = goal.one or take==left
			var gain := int(goal.swing) if complete else 0
			var rank: float = 2.0*take/maxi(1,left)-bid.cost
			if complete:
				rank += 8.0+minf(6.0,gain if gain>0 else goal.weight)
				if gain>=gap:
					# 都足够跨档时，近且代价低的目标也能胜过远处高分城。
					rank += 8.0-0.75*minf(6.0,gain-gap)
			elif int(v.remaining_turns)<=1 and left-take>limit-orders.size()-1:
				continue
			if rank>value:
				value = rank
				best = {"uid":bid.uid,"id":goal.id,"label":goal.label,"dest":bid.dest,"gain":gain,
						"complete":complete,"path":bid.path,"transfer":bid.transfer}
		if best.is_empty():
			break
		for cell in best.path:
			claimed[cell] = true
		best.erase("path")
		if best.complete:
			done[best.id] = true
			score+=int(best.gain)
		orders[best.uid] = best


## 界面可能尚在播放移动动画。只有实际落子后，才把守备位置改到新格。
func reconcile(s: GameState, front) -> void:
	for u in orders:
		var job: Dictionary = orders[u]
		if job.transfer and front.guards.has(u) and s.is_on_map(u) and s.unit_state[u].hex==job.dest:
			front.guards[u]=job.dest
			front.points[job.dest]=true


## 前一分队可能已经经过此地，或者桥头、补给状态已变化。失效时交回普通行动。
func destination(s: GameState, side: String, u: String, victory: Dictionary, field: Dictionary) -> String:
	var job: Dictionary = orders[u]
	var h: String = job.dest
	if not _open(s,side,h) or not field.get("dist",{}).has(h) or not _safe(s,side,u,h):
		return ""
	for goal in sites(s,side,victory):
		if goal.id!=job.id or h not in goal.cells:
			continue
		if goal.kind=="bridge" and not Bridge._crosses(s,u,s.move_path(u,h,field),goal.route):
			continue
		return h
	return ""
