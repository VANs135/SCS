extends RefCounted

## 每个战役规划器持有自己的观察结果。仅轻量扫描进入行动循环。
const Screen = preload("res://scripts/ai/ai_line_screen.gd")
const Supply = preload("res://scripts/ai/ai_front_supply.gd")
var friendly := []
var enemy := {} # 仅可见堆顶 uid -> 公开枚数
var oos := []
var damaged := []
var adjacent := {}
var _detail := {}


func scan(s: GameState, side: String) -> void:
	# 作战规划保留上一帧用于比较，不能复用旧数组。
	friendly = []
	oos = []
	damaged = []
	adjacent = {}
	_detail = {}
	enemy = s.observed_enemies(side)
	for uid in s.unit_state:
		if not s.is_on_map(uid):
			continue
		if s.unit_side(uid)!=side:
			if enemy.has(uid):
				var pos: String = s.unit_state[uid].hex
				for h in s._nb_list.get(pos,[]):
					adjacent[h] = float(adjacent.get(h,0.0))+maxf(1.0,s.effective_attack(uid))
			continue
		friendly.append(uid)
		if s.is_oos(uid):
			oos.append(uid)
		if s.is_step_lost(uid):
			damaged.append(uid)


func moving_threats(s: GameState) -> Array:
	var threats := []
	for u in enemy:
		if Screen._mobile(s,u) and s.printed_attack(u)>0 and not s.is_artillery(u):
			threats.append({"uid":u,"hex":s.unit_state[u].hex,"reach":s.printed_movement(u)})
	return threats


func _forces(s: GameState, side: String, guards: Dictionary, corridor) -> Dictionary:
	var own := {}
	var units := {}
	var trace := []
	var guns := []
	var mobile := []
	var reserve := []
	var shaken := []
	var combat := {}
	var judged := Supply.judged(s,side)
	for u in friendly:
		var h: String = s.unit_state[u].hex
		own.get_or_add(h,[]).append(u)
		if s.is_dg(u):
			shaken.append(u)
		var disconnected := judged and not Supply.supplied(s,side,u)
		units[u] = {"hex":h,"class":s.unit_class(u),"division":str(s.unit_def(u).get("division","")),
			"attack":s.effective_attack(u),"defense":s.effective_defense(u),"movement":s.effective_ma(u),
			"adjacent":adjacent.has(h),"zoc":s.has_zoc(u),"guard":guards.has(u),"assigned":corridor.has_task(u)}
		if disconnected:
			trace.append(u)
		if s.is_artillery(u):
			guns.append(u)
			continue
		if not s.regular_combat_unit(u) or s.is_bridging_unit(u) or s.effective_defense(u)<=0:
			continue
		combat.get_or_add(h,[]).append(u)
		if Screen._mobile(s,u) and s.printed_attack(u)>0:
			mobile.append(u)
			if not disconnected and not s.is_dg(u) and not s.is_oos(u) and not adjacent.has(h) \
					and not guards.has(u) and not corridor.has_task(u) and not s.is_enemy_zoc(h,side) \
					and s.profile.unit_may_attack(s,u) and s.effective_ma(u)>0:
				reserve.append(u)
	return {"count":friendly.size(),"units":units,"by_hex":own,"combat":combat,"guns":guns,"mobile":mobile,
		"reserve_candidates":reserve,"damaged":damaged,"disordered":shaken,
		"supply":{"judged":judged,"marked":oos,"untraced":trace}}


func _contacts(s: GameState) -> Dictionary:
	var out := {}
	for u in enemy:
		var h: String = s.unit_state[u].hex
		out[h] = {"top":u,"count":enemy[u],"defense":s.estimated_defense(h),
			"estimated":enemy[u]>1,"disordered":s.is_dg(u),"mobile":Screen._mobile(s,u)}
	return out


func _front(s: GameState, side: String, forces: Dictionary, contacts: Dictionary) -> Dictionary:
	var spans := {}
	var threats := moving_threats(s)
	var gaps := {}
	var penetrations := {}
	var counters := {}
	var crowded := []
	var zoc := s.zoc_hexes(side)
	for h in forces.combat:
		if forces.combat[h].size()>=3:
			crowded.append(h)
		for n in s._nb_list.get(h,[]):
			if s.hexes.has(n) and not s.is_exit_hex(n) and not forces.by_hex.has(n):
				spans.get_or_add(n,[]).append(h)
	for h in spans:
		var pair := Screen._span(s,h,spans[h],forces.combat)
		if pair.is_empty():
			continue
		if contacts.has(h):
			penetrations[h] = {"wings":pair,"covered":zoc.has(h)}
			if side==s.active_side:
				var group := s.attackers_for(h,side)
				if not group.is_empty():
					counters[h] = {"attackers":group,"defense":contacts[h].defense,"estimated":contacts[h].estimated}
			continue
		if s.is_enclosed_hex(h):
			continue
		var risk := Screen.gap_danger(s,h,pair,forces.combat,threats)
		if risk>0:
			gaps[h] = {"wings":pair,"covered":zoc.has(h),"pressure":risk}
	return {"gaps":gaps,"penetrations":penetrations,"counter_candidates":counters,"concentrations":crowded}


func _objectives(s: GameState, side: String, paths: Array, points: Array, forces: Dictionary, contacts: Dictionary) -> Dictionary:
	var routes := []
	var sites := {}
	var cells := {}
	for h in points:
		cells[h] = true
	for p in paths:
		var path := {}
		for k in ["id","side","kind","met","deadline_turn","hexes","route","exit_path","requires","ongoing","weight","win"]:
			if p.has(k):
				path[k] = p[k]
		if p.get("side")==side and p.get("progress") is Dictionary:
			var progress := {}
			for k in ["done","total","latest_turn","awarded"]:
				if typeof(p.progress.get(k)) in [TYPE_INT,TYPE_FLOAT,TYPE_BOOL]:
					progress[k] = p.progress[k]
			path.progress = progress
		routes.append(path)
		for h in p.get("hexes",[]):
			cells[h] = true
		for h in p.get("route",[]):
			cells[h] = true
	for h in cells:
		if s.hexes.has(h):
			sites[h] = {"control":s.control_of(h),"exit":s.is_exit_hex(h),"friendly":forces.by_hex.get(h,[]).size(),
				"enemy":contacts.has(h),"threatened":adjacent.has(h),"ordered":h in points}
	return {"paths":routes,"sites":sites}


static func _inside(s: GameState, h: String) -> bool:
	return s.hexes.has(h) and not s.is_exit_hex(h) and s.hexes[h].get("on_map",true) \
		and s.hexes[h].get("playable",true) and (not s.profile.has_method("in_play_area") or s.profile.in_play_area(h))


func _roads(s: GameState, side: String, forces: Dictionary, contacts: Dictionary, sites: Dictionary, corridor) -> Dictionary:
	var area := {}
	for h in forces.by_hex.keys()+contacts.keys()+sites.keys():
		area[h] = true
		for n in s._nb_list.get(h,[]):
			area[n] = true
	var junctions := {}
	for h in area:
		if not _inside(s,h) or not s._hex_has_road(h):
			continue
		var count := 0
		for n in s._nb_list.get(h,[]):
			if _inside(s,n) and s.road_kind(h,n) in ["Highway","Road","Track"] and not s.bridge_blocks_move(h,n):
				count+=1
		if count>=3:
			junctions[h] = {"connections":count,"occupied":contacts.has(h),"enemy_zoc":s.is_enemy_zoc(h,side),
				"friendly":forces.by_hex.has(h)}
	return {"junctions":junctions,"corridor":corridor.roads if corridor.active else {}}


## 只有在显式查询时才做逐单位追溯与地形检查。外部调用方拿到独立的值。
func snapshot(s: GameState, side: String, victory: Dictionary, guards: Dictionary, corridor, points: Array) -> Dictionary:
	if _detail.is_empty():
		var forces := _forces(s,side,guards,corridor)
		var contacts := _contacts(s)
		var goals := _objectives(s,side,victory.get("paths",[]),points,forces,contacts)
		_detail = {"schema":1,"work":s.profile.work_id,"scenario":s.scenario.get("scenarioId",""),
			"side":side,"active":s.active_side,"turn":s.turn,"phase":s.phase_key(),"revision":s.state_revision,
			"weather":s.weather,"remaining_turns":victory.get("remaining_turns",-1),
			"forces":forces,"contacts":contacts,"objectives":goals,"front":_front(s,side,forces,contacts),
			"roads":_roads(s,side,forces,contacts,goals.sites,corridor)}
	return _detail.duplicate(true)
