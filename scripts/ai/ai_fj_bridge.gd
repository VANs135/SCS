extends RefCounted

## FJ 5.1，荷军后手。先找不必掷骰就能破坏四桥全控的走法。
var routes := []
var guards := []
var secured := false
var last := false
var _searched := []

func reset() -> void:
	routes.clear()
	guards.clear()
	secured = false
	last = false
	_searched.clear()


func update(s: GameState, side: String, victory: Dictionary) -> void:
	routes.clear()
	guards.clear()
	secured = false
	last = false
	if side!="allied" or s.profile.work_id!="fallschirmjaeger" or s.scenario.get("scenarioId")!="5.1":
		return
	last = s.turn==int(s.scenario.lastTurn)
	for p in victory.get("paths",[]):
		if p.get("kind")!="bridge" or p.get("side")!=side:
			continue
		var route: Array = p.route
		if not p.met:
			routes.append(route)
			continue
		secured = true
		# 格边桥两岸对峙只是暂停计分，抽走最后一枚将恢复德军控制。
		if route.size()!=2 or s.vp_ledger.get("bridgeControl",{}).get("|".join(route))!="axis":
			continue
		for h in route:
			var bank := s.hex_units_side(h,side)
			if not bank.is_empty():
				bank.sort_custom(func(a,b):return s.effective_defense(a)>s.effective_defense(b))
				guards.append(bank[0])


static func _crosses(s: GameState, u: String, path: Array, route: Array) -> bool:
	var entry: int = s.vp_ledger.get("bridgeApproaches",{}).get(u,{}).get("|".join(route),-1)
	for i in range(1,path.size()):
		var a := route.find(path[i-1])
		var b := route.find(path[i])
		if a<0 or b<0 or absi(a-b)!=1:
			entry = -1
		elif route.size()==2:
			return true
		elif a==0 or a==route.size()-1:
			entry = a
		elif entry>=0 and b!=entry:
			return true
	return false


## 只为能通过战后推进改变胜负的攻击承担额外风险。
func decisive(s: GameState, target: String, ids: Array) -> bool:
	if not last or secured:
		return false
	for route in routes:
		if target!=route.front() and target!=route.back():
			continue
		var far: String = route.back() if target==route.front() else route.front()
		for u in ids:
			var start: String = s.unit_state[u].hex
			if not s.can_advance_if_clear(u,start,target):
				continue
			if route.size()==2 and not s.enemy_units_at(far,"allied").is_empty():
				return true
			if _crosses(s,u,[start,target],route):
				return true
	return false


func rescue(s: GameState, field: Callable, reserved: Array) -> Dictionary:
	if secured or routes.is_empty():
		return {}
	var stamp := [s.turn,s.phase,s.enemy_hex_set("allied"),s.vp_ledger.get("bridgeApproaches",{}).duplicate(true)]
	if _searched==stamp:
		return {}
	_searched = stamp
	var best := {}
	for u in s.unit_state:
		if not s.is_on_map(u) or s.unit_side(u)!="allied" or u in reserved or s.unit_phase_done(u):
			continue
		if not s.regular_combat_unit(u) or s.is_artillery(u) or s.unit_class(u) in ["ship","marker","leader","transport"]:
			continue
		var start: String = s.unit_state[u].hex
		for route in routes:
			for end in [route.front(),route.back()]:
				if start==end or not s.enemy_units_at(end,"allied").is_empty() or s.stack_room_at(end,"allied")<=0:
					continue
				var f: Dictionary = field.call(u)
				if not f.get("dist",{}).has(end):
					continue
				var far: String = route.back() if end==route.front() else route.front()
				var block: bool = route.size()==2 and not s.enemy_units_at(far,"allied").is_empty()
				if not block and not _crosses(s,u,s.move_path(u,end,f),route):
					continue
				var score := (0.0 if block else 12.0) + s.effective_defense(u) - float(f.dist[end])*0.3
				if score>best.get("score",-INF):
					best = {"uid":u,"dest":end,"score":score,"block":block}
	return best
