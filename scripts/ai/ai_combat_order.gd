extends RefCounted

## 比较先打 A 再打 B 与相反顺序。只兑现第一战，下一次行动重新读取局面。
## 退路按守方会选择折损最小的合法路线估计。同行同边只计一次，不按枚累加。
const LIMIT := 6
var _s: GameState
var _side: String
var _ev
var _advance: Callable
var _base := {}
var _risks := {}
var _after := {}


func _route_loss(uid: String, origin: String, at: String, left: int, view: Dictionary,
		memo: Dictionary) -> int:
	if left == 0:
		return 0
	# 每步远离原格，同一条估算里到达同一格时剩余步数必定相同。
	if memo.has(at):
		return memo[at]
	var best := left * _s.series.retreat_loss_per_unfinished_hex()
	for nb in _s.retreat_next_hexes(uid, origin, at, view):
		var loss := _s.series.retreat_loss_per_zoc_hex() if view.zoc.has(nb) else 0
		if loss >= best:
			continue
		best = mini(best, loss + _route_loss(uid, origin, nb, left - 1, view, memo))
		if best == 0:
			break
	memo[at] = best
	return best


## 给部署推演复用同一套合法退路和未退足折损算法。
func retreat_cost(s: GameState, uid: String, h: String, steps: int, view: Dictionary) -> int:
	_s = s
	return _route_loss(uid,h,h,steps,view,{})


func _expected(h: String, cases: Dictionary, view: Dictionary) -> float:
	var ids := _s.combat_retreat_units(_s.visible_defenders(h, _side))
	if ids.is_empty():
		return 0.0
	var by_steps := {}
	var total := 0.0
	for key in cases:
		var steps := int(key.x)
		if not by_steps.has(steps):
			var loss := 999
			for uid in ids:
				loss = mini(loss, _route_loss(uid, h, h, steps, view, {}))
				if loss == 0:
					break
			by_steps[steps] = loss
		total += float(cases[key]) * mini(int(key.y), int(by_steps[steps]))
	return total


func _projection(first: Dictionary) -> Dictionary:
	var cache_key := str([first.h, first.ids])
	if _after.has(cache_key):
		return _after[cache_key]
	var moved := {}
	var room := _s.stack_room_at(first.h, _side)
	for u in _advance.call(first.h, first.ids):
		if room <= 0:
			break
		var start := str(_s.unit_state[u].hex)
		if not _s.can_advance_if_clear(u, start, first.h):
			continue
		if _s._stops_at_prepared_span(_side) and _s.prepared_span_at_edge(start, first.h):
			continue
		moved[u] = first.h
		room -= 1
	var out := _s.retreat_projection(_side, moved) if not moved.is_empty() else _base
	_after[cache_key] = out
	return out


func _margin(first: Dictionary, second: Dictionary) -> float:
	var cases: Dictionary = second.ex.get("retreat_cases", {})
	var chance := float(first.ex.get("advance_chance", 0.0))
	if cases.is_empty() or chance <= 0:
		return 0.0
	var key := str([second.h,second.ids])
	if not _risks.has(key):
		_risks[key] = _expected(second.h, cases, _base)
	var after := _expected(second.h, cases, _projection(first))
	return chance * (after - float(_risks[key]))


## 同一支部队只能用于一战。试算抽调后的真实参战名单及战损期望。
func _reduced(row: Dictionary, ids: Array) -> Dictionary:
	if ids == row.ids:
		return row
	if ids.is_empty():
		return {}
	var p := _s.forecast_combat(row.h,ids)
	if p.is_empty() or p.auto or int(p.roll_modifier)<int(row.modifier):
		return {}
	# 允许从表顶降到修正后 4:1，低于此值不主动再降列。
	if int(p.column)+int(p.shift)<mini(5,int(row.ex.col)):
		return {}
	var ex: Dictionary = _ev.combat_expected(row.h,ids)
	if ex.is_empty() or ex.ev<=0:
		return {}
	var reduced := row.duplicate()
	reduced.ids = ids
	reduced.ex = ex
	reduced.score = float(row.score)-float(row.ex.ev)+float(ex.ev)
	return reduced


func _pairs(first: Dictionary, second: Dictionary, budget_hit: Callable) -> Array:
	var shared: Array = first.ids.filter(func(u):return u in second.ids)
	if shared.is_empty():
		return [[first,second]]
	# 单战裁掉的冗余单位在两战分配时仍然可用。
	var pool_a: Array = first.get("available",first.ids)
	var pool_b: Array = second.get("available",second.ids)
	shared = pool_a.filter(func(u):return u in pool_b)
	var pairs := []
	# 至多试算 16 种分配。更大的共用堆叠按战力排序后逐支调拨。
	shared.sort_custom(func(a,b):return _s.effective_attack(a)>_s.effective_attack(b))
	var small := shared.size()<=4
	var count := (1 << shared.size()) if small else shared.size()+1
	for mask in count:
		if budget_hit.is_valid() and budget_hit.call():
			break
		var a := pool_a.duplicate()
		var b := pool_b.duplicate()
		for i in shared.size():
			var use_first := ((mask >> i)&1)==1 if small else i<mask
			if use_first:
				b.erase(shared[i])
			else:
				a.erase(shared[i])
		var lead := _reduced(first,a)
		if lead.is_empty():
			continue
		var follow := _reduced(second,b)
		if not follow.is_empty():
			pairs.append([lead,follow])
	return pairs


func _step_cost(h: String) -> float:
	var cheapest := INF
	for uid in _s.visible_defenders(h, _side):
		if _s.loss_capacity(uid) > 0:
			cheapest = minf(cheapest, _ev.step_value(uid))
	return cheapest if cheapest < INF else 0.0


func choose(s: GameState, side: String, evaluator, candidates: Array, advance: Callable,
		budget_hit: Callable = Callable()) -> Dictionary:
	if candidates.is_empty():
		return {}
	_s = s
	_side = side
	_ev = evaluator
	_advance = advance
	_risks.clear()
	_after.clear()
	var rows := candidates.duplicate()
	rows.sort_custom(func(a, b): return a.score > b.score)
	var best: Dictionary = rows[0]
	if rows.size() < 2 or best.ex.is_empty():
		return best
	_base = s.retreat_projection(side, {})
	# 基准只计能同时执行的两战，不能把共用兵力算两次。
	var cutoff := float(best.score)
	for row in rows.slice(1):
		if not row.ids.any(func(u):return u in best.ids):
			cutoff += maxf(0.0,float(row.score))
			break
	var deadline := int(s.scenario.get("lastTurn", 0))
	var urgent := (deadline > 0 and s.turn >= deadline) and float(best.weight) > 0.0
	var top := rows.slice(0, LIMIT)
	for first in top:
		if first.ex.is_empty() or (urgent and first.h != rows[0].h):
			continue
		for second in top:
			if first.h == second.h or second.ex.is_empty() or HexGrid.distance(first.h, second.h) > 3:
				continue
			if budget_hit.is_valid() and budget_hit.call():
				return best
			for pair in _pairs(first,second,budget_hit):
				var lead: Dictionary = pair[0]
				var follow: Dictionary = pair[1]
				var extra := _margin(lead,follow)
				var saved: Array = first.get("available",first.ids).filter(func(u):return u in follow.ids)
				var split := not saved.is_empty()
				var score := float(lead.score)+float(follow.score)+extra*_step_cost(second.h)
				if first.h==rows[0].h and second.h==rows[1].h and not split and extra<0 and follow.ids.size()==second.ids.size():
					cutoff = maxf(float(rows[0].score),score)
					continue
				if score<cutoff-0.0001 or (score<=cutoff+0.0001 and not split):
					continue
				best = lead.duplicate()
				best.follow = follow.h
				best.follow_ids = follow.ids.duplicate()
				best.extra_steps = extra
				best.reserved_attackers = saved.size()
				cutoff = score
	return best
