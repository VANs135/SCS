extends RefCounted

## 只作参谋推演，不结算断补标志、会师或控制权。
static func judged(s: GameState, side: String) -> bool:
	return s.profile.supply_rules_ready(side) and not (s.profile.work_id=="fallschirmjaeger" and s.turn<=2)


static func trace(s: GameState, side: String, u: String) -> Dictionary:
	if s.profile.has_method("ai_supply_map"):
		return s.profile.ai_supply_map(s,side,u)
	if s.profile.work_id=="fallschirmjaeger" and s.unit_def(u).get("nation")=="uk":
		return s.profile.supply_map_for(s,"uk")
	return s.supply_map(side)


static func supplied(s: GameState, side: String, u: String) -> bool:
	if s.profile.has_unit_supply_override():
		return s.profile.unit_in_supply(s,u)
	return s.supply_map(side).has(s.unit_state[u].hex)


## 共享只读地形、桥梁与作品参数。单位位置、空间索引及补给缓存均与实盘隔离。
static func preview(s: GameState, u: String, h: String) -> GameState:
	var view := GameState.new()
	for key in ["series","profile","map","work","scenario","hexes","unit_defs","tec","crt","_nb_list","_dir_of",
			"active_side","turn","phase","weather","airdrop_mod","dz_markers","airdrop","entry_areas",
			"bridges_mod","bridges","bridge_catalog","bridge_data","engineer_works","pontoon_ready",
			"pontoon_hex","pontoon_banks","released_divisions","exit_hexes","vp_ledger"]:
		view.set(key,s.get(key))
	view.control = s.control.duplicate()
	view.control[h] = s.unit_side(u)
	view.unit_state = s.unit_state.duplicate()
	view.unit_state[u] = s.unit_state[u].duplicate()
	view.unit_state[u].hex = h
	return view


static func preserves(s: GameState, view: GameState, side: String, u: String) -> bool:
	if not judged(s,side):
		return true
	if not supplied(view,side,u):
		return false
	for v in s.unit_state:
		if v==u or not s.is_on_map(v) or s.unit_side(v)!=side:
			continue
		if supplied(s,side,v) and not supplied(view,side,v):
			return false
	return true


## 自定义补给网按断补者的实际补给源找敌控缺口。仅生成候选，能否接通由作品裁定。
static func candidates(s: GameState, side: String, lost: Array) -> Dictionary:
	var gaps := {}
	var hostile := s.zoc_hexes(s.other_side(side))
	for u in lost:
		var pos: String = s.unit_state[u].hex
		var network := trace(s,side,u)
		if network.is_empty():
			continue
		for h in hostile:
			var d := HexGrid.distance(pos,h)
			if d>6 or network.has(h) or not s.hexes.has(h) or s.is_exit_hex(h):
				continue
			if not s._nb_list[h].any(func(n):return network.has(n)):
				continue
			if s.hex_units_side(h,side).is_empty() and s.enemy_units_at(h,side).is_empty():
				gaps[h] = float(gaps.get(h,0.0))+1.0/float(maxi(1,d))
	return gaps
