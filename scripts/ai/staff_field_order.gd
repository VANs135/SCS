extends RefCounted

## 原令只给相对方向。所有部队、方位、交通节点和前进目标均取自本局观察方。
const Desk=preload("res://scripts/ai/ai_command_desk.gd")
const Opponent=preload("res://scripts/ai/ai_opponent.gd")
const Language=preload("res://scripts/ai/staff_order_language.gd")
const PUSH:="(?:让|叫)?(?:主力部队|大部队|主力|其余部队|其他部队|全军)(?:给我|照常)?(?:继续|接着|照旧)?(?:向前推进|往前推进|往前走|向前走|往前压上去|向前压上去|往前压一压|往前压|向前压|继续压|压上去|往前推|推进|前进|挺进)"
const FLANK:="(?:让|叫)?([南北])(?:翼|边|面|线|侧)(?:的?部队|这边|那边|一线)?(?:先|给我)?(?:不要冒进|别冒进|不冒进|别往前冲|别往前压|别动|不要动|不要前出|按兵不动|稳住阵脚|稳住战线|稳住|就地固守|原地待命|守住阵地|原地坚守|原地不动|就地防守)"
const ROAD:="(?:另外|再|另)?(?:抽调|抽出|分出|派出|留下|留出|抽|派|留|分)?(?:一点人|点人|一部分兵力|一支部队|部分兵力|一部|人手|些人|一队|人)?(?:去|负责|回去)?(?:把|给我)?(?:(?:后路|后方路口|交通线|补给线|退路|公路)(?:看好|守好|看住|守住|护住|盯紧)|(?:看好|看住|守住|守好|护住|保护|保障|盯住|掩护)(?:后路|后方路口|交通线|补给线|退路|公路)|护路|守路)"
const UNCLEAR:="请说明主力是否继续推进、哪一翼留守，以及是否分兵护路。"

static func read(raw: String, timing: String) -> Dictionary:
	var text:=Language.strip_intro(Language.clean(raw),"")
	if text.length()>480 or not RegEx.create_from_string(PUSH).search(text):return {}
	var limit:=RegEx.create_from_string(timing).search(text)
	var when:=limit.get_string() if limit else ""
	if when!="" and not text.begins_with(when) and "，" in text:return {"error":"请将各部的共同期限写在最前。"}
	text=Language.strip_limit(text,when)
	# 语音输入常省略标点。每次只消耗一个完整意图，余字不能被静默丢弃。
	var tasks:=[]
	var main:=false
	var phrase:=RegEx.create_from_string("^(?:("+PUSH+")|("+ROAD+")|("+FLANK+"))(?:就行|吧)?")
	var rest:=text.replace("，","")
	while rest!="":
		var hit:=phrase.search(rest)
		if not hit:
			return {"error":UNCLEAR} if RegEx.create_from_string("[南北][翼边面线侧]|后路|退路").search(text) else {}
		if hit.get_string(1)!="":
			if main:return {"error":UNCLEAR}
			main=true
		elif hit.get_string(2)!="":
			if "road" in tasks:return {"error":UNCLEAR}
			tasks.append("road")
		else:
			if "south" in tasks or "north" in tasks:return {"error":UNCLEAR}
			tasks.append("south" if "南" in hit.get_string(3) else "north")
		rest=rest.substr(hit.get_end())
	return {"tasks":tasks,"limit":when} if main else {}


static func pos(s: GameState,h: String) -> Vector2:
	var cell: Dictionary=s.hexes[h]
	return Vector2(cell.cx,cell.cy)


static func north(s: GameState,h: String) -> float:
	# INS 与 FJ 向地图右侧为北，跨图幅时必须用拼合后的中心坐标。
	return pos(s,h).x if s.profile.work_id in ["it-never-snows","fallschirmjaeger"] else -pos(s,h).y


static func wing(s: GameState,v: Dictionary,side: String) -> Dictionary:
	var cells: Array=v.forces.combat.keys()
	if cells.size()<4:return {}
	cells.sort_custom(func(a,b):return north(s,a)<north(s,b))
	if side=="north":cells.reverse()
	var edge: String=cells[ceili(cells.size()/4.0)-1]
	var ids:=[]
	# 同一纬度的部署不能任意对半分，炮兵也遵守该翼限制。
	for h in v.forces.by_hex:
		if not outside(s,side,edge,h):
			ids.append_array(v.forces.by_hex[h])
	if ids.size()>=v.forces.units.size():return {}
	return {"side":side,"edge":edge,"ids":ids}


static func outside(s: GameState,side: String,edge: String,h: String) -> bool:
	return north(s,h)>north(s,edge) if side=="south" else north(s,h)<north(s,edge)


static func valid(s: GameState,spec: Dictionary) -> bool:
	if spec.has("push"):
		var p=spec.push
		if not p is Dictionary or not s.hexes.has(p.get("hex")) or not s.unit_state.has(p.get("lead")) \
				or s.unit_side(p.lead)!=s.active_side or not s.hexes.has(p.get("from")) or not p.get("label") is String \
				or not p.get("reason") is String or not p.get("name") is String or not p.get("nearby") is Array \
				or not p.nearby.all(func(u):return s.unit_state.has(u) and s.unit_side(u)==s.active_side) or spec.has("axes"):return false
	var guard=spec.get("wing")
	if guard==null:return not spec.has("wing")
	if not guard is Dictionary or guard.get("side") not in ["south","north"] or not s.hexes.has(guard.get("edge")) \
			or not guard.get("ids") is Array or guard.ids.is_empty() or spec.has("axes"):
		return false
	for u in guard.ids:
		if not s.unit_state.has(u) or s.unit_side(u)!=s.active_side or u==spec.get("post",{}).get("uid"):return false
	return true


static func scout(v: Dictionary,held: Array) -> Opponent:
	var probe:=Opponent.new()
	for h in v.objectives.sites:probe._protected[h]=true
	for gap in v.front.gaps.values()+v.front.penetrations.values():
		for h in gap.wings:probe._protected[h]=true
	for u in held:
		if v.forces.units.has(u):v.forces.units[u].guard=true
	return probe


static func direction(s: GameState,desk: Desk,v: Dictionary,guard: Dictionary) -> Dictionary:
	if desk._planner.corridor.active:return {}
	var probe:=scout(v,guard.get("ids",[]))
	var goals: Dictionary=desk._planner.goal_weights()
	var main: Array=v.forces.units.values().filter(func(a):return not a.guard and not a.assigned and a.attack>0)
	var bids:=[]
	for h in goals.keys()+v.contacts.keys():
		if not s.hexes.has(h) or s.is_exit_hex(h) or s.is_enclosed_hex(h) or not s.hexes[h].get("playable",true) \
				or (s.profile.has_method("in_play_area") and not s.profile.in_play_area(h)) \
				or (s.control_of(h)==s.active_side and not v.contacts.has(h)):continue
		if not guard.is_empty() and not outside(s,guard.side,guard.edge,h):continue
		if goals.has(h) and v.contacts.has(h) and bids.any(func(b):return b.h==h):continue
		var d:=999
		var near:=0
		for f in main:
			var dist:=HexGrid.distance(h,f.hex)
			d=mini(d,dist)
			if dist<=6:near+=1
		if d>12 and not goals.has(h):continue
		bids.append({"h":h,"rank":(5.0+float(goals[h]) if goals.has(h) else 0.0)+minf(near,8)*0.25-d*0.32})
	bids.sort_custom(func(a,b):return a.rank>b.rank)
	for b in bids.slice(0,12):
		var u:=probe._lead(s,v,b.h,"advance")
		if u=="":continue
		var origin: String=v.forces.units[u].hex
		if HexGrid.distance(origin,b.h)<3:continue
		var nearby: Array=v.forces.units.keys().filter(func(id):return HexGrid.distance(v.forces.units[id].hex,b.h)<=2)
		if not v.forces.units.keys().any(func(id):return id!=u and id not in nearby and not v.forces.units[id].guard \
				and not v.forces.units[id].assigned and s.regular_combat_unit(id) and not s.is_artillery(id) \
				and s.printed_attack(id)>0 and not s.is_dg(id) and not s.is_oos(id)):continue
		return {"hex":b.h,"lead":u,"name":s.unit_name(u),"from":origin,"label":Desk.place(s,b.h),"nearby":nearby,
			"reason":"剧本要点" if goals.has(b.h) else "前方已发现敌军"}
	return {}


## 路口要在先头后方且接近其前进轴线。用道路连接数、离轴距离和纵深排序。
static func rear_cost(s: GameState,h: String,origin: String,target: String) -> float:
	var forward:=pos(s,target)-pos(s,origin)
	if forward.is_zero_approx():return INF
	var offset:=pos(s,h)-pos(s,origin)
	var depth:=-offset.dot(forward.normalized())
	if depth<0 or HexGrid.distance(h,origin)>10:return INF
	var width:=absf(offset.cross(forward.normalized()))
	if width>maxf(300.0,depth*0.9):return INF
	return (width+absf(depth-300.0)*0.4)/100.0
