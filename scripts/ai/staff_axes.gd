extends RefCounted

## 四作分进令。模型只划分原文及标注动作，师属、范围、敌情和路线留在棋盘上判定。
const Objective=preload("res://scripts/ai/staff_objective.gd")
const Desk=preload("res://scripts/ai/ai_command_desk.gd")
const Roster=preload("res://scripts/ai/staff_formations.gd")
const Language=preload("res://scripts/ai/staff_order_language.gd")
const FreeOrder=preload("res://scripts/ai/staff_free_order.gd")
const FRONT:=["前方","当面","正面"]
const RELIEVE:="接防|换防|接替防务|接管防务|进驻守备"
const CAPTURE:="夺取|占领|攻占|拿下|打下|抢占|夺回|收复|攻取|夺占|进占|控制"
const ENCIRCLE:="合围|包围|围歼|围住|迂回包围"
const CLEAR:="清理|肃清|扫清|清除|清剿"
const REACH:="推进|挺进|前进|进军|进抵|开进|进发"
const LABELS:={"encircle":"合围","clear":"清理","advance":"挺进","capture":"夺取","relieve":"接防"}
const BAD:="请分句写明各部任务，每项指定一个方向和一种行动。"


static func handles(s: GameState, raw: String) -> bool:
	var text:=FreeOrder.numbers(Language.clean(raw))
	var ins_allied: bool=s.profile.work_id=="it-never-snows" and s.active_side=="allied"
	# 盟军的桥梁、会师、预约及军级推进已有常驻指挥流程。
	if ins_allied:
		if RegEx.create_from_string("(?i)桥|会师|会合|会和|接应|着陆|补给|撤出|下回合|下一|三十军|30军|xxx军|一部").search(text):
			return false
		if not RegEx.create_from_string(ENCIRCLE+"|清理|近卫|43步|43师|挺进").search(text):
			return false
	if RegEx.create_from_string("(?i)米乌斯|缪斯河|mius|"+ENCIRCLE+"|方向(?:挺进|推进|前进)|清理.{0,16}附近").search(text):
		return true
	if RegEx.create_from_string("(?i)[0-9]+geb|[0-9]+(?:装|步|摩|师|伞|山|团|坦)|步兵师|装甲各师|装甲部队|战斗群|[0-9]+(?:pz|fjr|mtn|inf)|维京|警卫旗队").search(text) and not RegEx.create_from_string("侦察|空袭|突袭|维持战线").search(text):
		return true
	var action:=RegEx.create_from_string(RELIEVE+"|"+REACH+"|"+CAPTURE+"|"+CLEAR)
	if not action.search(text) and not RegEx.create_from_string("[a-zA-Z]").search(text):
		return false
	if RegEx.create_from_string("(?i)[0-9]+(?:装|步|摩|坦|骑|山|师|伞|航空师|空运师|空降师|编队|pz|fj|mot|inf|rifle|tk|ll|flg)|维京|维金|wiking|警卫旗队|lah|战斗群|近卫师|近卫装甲师").search(text):
		return true
	var parts:=RegEx.create_from_string("[，,；;。]").sub(text,"|",true).split("|",false)
	if parts.size()>1 and not RegEx.create_from_string("先|然后|再|随后|接着").search(text) and Array(parts).all(func(p):return action.search(p)!=null):
		return true
	if RegEx.create_from_string("[A-Za-z]").search(text):
		var roster:=Roster.new(s)
		for p in parts:
			if roster.subject(p)!="" or roster.names.any(func(token):return token in p.to_lower()):return true
	return false


static func formation(s: GameState,u: String) -> String:
	return Roster.key(s,u)


static func _clause(text: String, roster: Roster) -> Dictionary:
	var body:=text.trim_prefix("请").trim_prefix("让").trim_prefix("命令").trim_prefix("派")
	var groups:=[]
	var category:=false
	while true:
		var token:=roster.subject(body)
		var role:=RegEx.create_from_string("^(装甲各师|装甲部队|装甲师|装甲集群|坦克师|步兵师|步兵各师|步兵部队|山地师)").search(body)
		if role:
			token=role.get_string()
			var pool:=roster.category(token)
			if pool.is_empty():return {"error":"当前没有在场的"+token+"，未擅自改派。"}
			category=true
			for fid in pool:
				if not groups.has(fid):groups.append(fid)
		elif token!="":
			var fid: String=roster.aliases[token]
			if fid=="":return {"error":"「"+token+"」有同号部队，请补充兵种。"}
			if fid in groups:return {"error":"同一编制被重复指定，请核对。"}
			groups.append(fid)
		else:break
		body=body.substr(token.length()).trim_prefix("、").trim_prefix("和").trim_prefix("与").trim_prefix("及")
	body=body.trim_prefix("负责").trim_prefix("立即").trim_prefix("分别").trim_prefix("向").trim_prefix("往").trim_prefix("对").trim_prefix("在").trim_suffix("就行").trim_suffix("即可")
	var separate:=RegEx.create_from_string("各部|各自|各师|分别").search(text)!=null
	var patterns:={"encircle":ENCIRCLE,"advance":REACH,"clear":CLEAR,"capture":CAPTURE,"relieve":RELIEVE}
	for action in patterns:
		var m:=RegEx.create_from_string("^(?:"+patterns[action]+")|(?:"+patterns[action]+")(?:敌军|敌人|之敌)?$").search(body)
		if not m:continue
		var place:=body.erase(m.get_start(),m.get_end()-m.get_start()).trim_prefix("向").trim_prefix("往").trim_prefix("至").trim_prefix("到")
		if action in ["encircle","clear"]:
			place=place.trim_prefix("各部").trim_prefix("各自").trim_prefix("各师")
		for suffix in ["敌军","敌人","之敌","苏军","德军","盟军","荷军","守军","的","一带","附近","周边","外围","城外","方向","地区"]:
			place=place.trim_suffix(suffix)
		if place=="" and action in ["encircle","clear"]:place="前方"
		if place=="" or RegEx.create_from_string("不|别|禁止|撤销|取消|暂停|等候|如果|一旦|否则|下回合|阶段|先|然后|再").search(place):
			return {"error":BAD}
		if separate and (groups.is_empty() or not action in ["clear","encircle"] or place not in FRONT):
			return {"error":"请点明各部各自负责的正面。"}
		return {"groups":groups,"action":action,"place":place,"category":category,"separate":separate}
	return {"error":"未能完整核对「"+text+"」。"+BAD}


static func valid(data: Dictionary) -> bool:
	if data.size()!=1 or not data.get("orders") is Array or data.orders.size() not in [1,2,3,4,5]:return false
	for item in data.orders:
		if not item is Dictionary or not item.keys().all(func(k):return k in ["text","action","verb"]) or not item.get("text") is String or item.text.is_empty() \
				or item.text.length()>480 or not item.get("action") is String or not (LABELS.has(item.action) or item.action in Language.EXTRA):
			return false
		if item.has("verb") and (not item.verb is String or item.verb.is_empty() or item.verb.length()>6 or not item.verb in item.text):
			return false
	return true


static func _distance(h: String, cells: Array) -> int:
	var d:=9999
	for cell in cells:
		d=mini(d,HexGrid.distance(h,cell))
	return d


static func _point(s: GameState, place: String, action: String) -> Dictionary:
	if s.profile.work_id=="rostov-41" and place.to_lower() in ["米乌斯河","米乌斯","缪斯河","mius","mius河"]:
		# 27.20 以上是 Krinka 支流。只借用专规已有的米乌斯河下游河段。
		var cells:=[]
		for node in s.profile.KRINKA_MIUS_EDGE_PATH:
			if node[0]=="27.20" or not cells.is_empty():
				if node[0] not in cells and Objective._inside(s,node[0]):
					cells.append(node[0])
		return {"points":cells} if action!="capture" else {}
	var coord:=Desk._coordinate(s,place)
	if coord!="" and s.hexes[coord].get("playable",true):
		return {"points":[coord]}
	var verb:="夺取" if action=="capture" else "抵达"
	var job:=Objective.new().parse(s,verb+place,"")
	if job.get("name","").to_lower()==str(Objective.ALIASES.get(place,place)).to_lower().replace("’","'"):
		return job
	return {}


static func _nearest(s: GameState, ids: Array, points: Array) -> int:
	var best:=9999
	for u in ids:
		if s.is_on_map(u) and not s.is_artillery(u):
			best=mini(best,_distance(s.unit_state[u].hex,points))
	return best


## 按师主力而非最远前出的侦察营比较方向。合围优先选用有纵深的装甲师。
static func _rank(s: GameState, ids: Array, cells: Array, encircle: bool) -> float:
	var total:=0.0
	var count:=0
	for u in ids:
		if s.is_on_map(u) and not s.is_artillery(u):
			total+=_distance(s.unit_state[u].hex,cells)
			count+=1
	if count==0:
		return INF
	var fid:=formation(s,ids[0])
	var armor:=fid.is_valid_int() or fid.ends_with("tk") or fid.ends_with("pz")
	return total/count-(4.0 if encircle and armor else 0.0)


static func _locate(s: GameState, order: Dictionary) -> bool:
	if order.place in FRONT:
		order.points=[]
		return order.action in ["encircle","clear"]
	var location:=_point(s,order.place,order.action)
	order.points=location.get("points",[])
	if order.action=="capture" and not location.get("site",{}).is_empty():
		order.site=location.site.duplicate(true)
	return not order.points.is_empty()


static func _read(s: GameState,catalog: Roster,body: String,row: Dictionary,follow:=false) -> Dictionary:
	var order:=_clause(body,catalog)
	if not order.has("error") and _locate(s,order):return order
	var free:=FreeOrder.read(s,catalog,body,row,follow)
	return free if not free.is_empty() else order


static func _compile(s: GameState, catalog: Roster, tokens: Array) -> Dictionary:
	var roots:=[]
	var prior: Dictionary={}
	var screen:=false
	var supply:=false
	for row in tokens:
		var fragment: String=FreeOrder.numbers(row.text).replace("\\","、").replace("/","、").replace("／","、")
		var trigger:=RegEx.create_from_string(Language.NEXT).search(fragment)
		var body:=fragment.substr(trigger.get_end()) if trigger else fragment
		var tag: String=row.get("action","")
		if RegEx.create_from_string(Language.SUPPLY).search(fragment):
			if supply or tag not in ["","supply"]:return {"error":Language.BAD}
			supply=true
			continue
		if trigger or screen:
			if prior.is_empty() or prior.has("follow") or prior.get("reduce",false):
				return {"error":"请为后续行动明确一项前置任务。"}
			if trigger and (("合围" in trigger.get_string() or "包围" in trigger.get_string() or "收口" in trigger.get_string()) and prior.action!="encircle" \
					or trigger.get_string() in ["夺取后","拿下后","拿下以后"] and prior.action!="capture" \
					or trigger.get_string() in ["清理完毕后","肃清后"] and prior.action!="clear"):
				return {"error":Language.BAD}
			if RegEx.create_from_string(Language.DESTROY).search(body):
				if tag not in ["","reduce"] or prior.action!="encircle" or screen:return {"error":Language.BAD}
				prior.reduce=true
				continue
			if RegEx.create_from_string(Language.SCREEN).search(body):
				if tag not in ["","screen"] or prior.action!="encircle" or screen:return {"error":Language.BAD}
				screen=true
				continue
			var armor:=body.begins_with("装甲部队") or body.begins_with("装甲主力")
			if armor:body=body.substr(4)
			var follow:=_read(s,catalog,body.trim_prefix("立即").trim_prefix("主力").trim_prefix("让他们").trim_prefix("他们").trim_prefix("继续"),row,true)
			if follow.has("error"):return follow
			if tag!="" and tag!=follow.action:return {"error":Language.BAD}
			if not follow.groups.is_empty() and follow.groups!=prior.groups or follow.action not in ["advance","capture","clear","relieve"] or follow.place in FRONT or not _locate(s,follow):
				return {"error":"后续行动须由原受令部队执行，请指明地图目标。"}
			follow.armor=armor
			follow.screen=screen
			screen=false
			prior.follow=follow
			continue
		var order:=_read(s,catalog,body,row)
		if order.has("error"):return order
		if tag!="" and tag!=order.action:return {"error":Language.BAD}
		if not _locate(s,order):
			return {"error":"无法在当前地图核对「"+order.place+"」，请核对地名或格号。"}
		if order.action=="encircle" and "围歼" in body:order.reduce=true
		roots.append(order)
		prior=order
	if roots.is_empty() or screen:return {"error":BAD}
	var clauses:=[]
	var used:=[]
	for order in roots:
		for fid in order.groups:
			if fid in used:return {"error":Roster.label(fid)+"有多项互相冲突的命令，请明确主任务。"}
			used.append(fid)
		if order.separate:
			for fid in order.groups:
				var branch: Dictionary=order.duplicate(true)
				branch.groups=[fid]
				clauses.append(branch)
		else:clauses.append(order)
	return {"clauses":clauses,"used":used,"supply_first":supply}


static func parse(s: GameState, raw: String, timing: String, model: Dictionary={}) -> Dictionary:
	var text:=Language.strip_intro(Language.clean(raw),"")
	if text.length()>480 or "sk-" in text.to_lower() or "|" in text:return {"error":BAD}
	if not model.is_empty() and not valid(model):return {"error":Language.BAD}
	var limits:=RegEx.create_from_string(timing).search_all(text)
	var when:="" if limits.is_empty() else str(limits[0].get_string())
	var inline_limit:=when!="" and not text.begins_with(when)
	if limits.size()>1 or (inline_limit and RegEx.create_from_string("[0-9一二三四五六七八九十]$").search(text.left(limits[0].get_start()))):
		return {"error":"请给出一个明确的行动期限。"}
	text=Language.strip_limit(text,when)
	var split:=Language.align(text,when,model)
	if split.has("error"):return split
	var catalog:=Roster.new(s)
	var tokens: Array=split.tokens
	if model.is_empty():
		# 口头停顿可把地点或受令者与动词隔开。仅合并独立的编制或地名片段。
		var i:=0
		while i+1<tokens.size():
			var part:=FreeOrder.numbers(tokens[i].text)
			if not RegEx.create_from_string(Language.NEXT).search(part) and FreeOrder.dangling(s,catalog,part):
				tokens[i].text+="，"+tokens[i+1].text
				tokens.remove_at(i+1)
			else:i+=1
	if tokens.size()>5:return {"error":"每道命令最多五项，请分开下令。"}
	var parsed:=_compile(s,catalog,tokens)
	if parsed.has("error"):return parsed
	var clauses: Array=parsed.clauses
	if inline_limit and clauses.size()>1:
		return {"error":"多路行动请将共同期限写在最前，避免误用到其他部队。"}
	var used: Array=parsed.used
	var roster:=catalog.members
	var ids:=[]
	var points:=[]
	var contacts:=s.enemy_hex_set(s.active_side).keys()
	var selected:=[]
	for i in clauses.size():
		var order: Dictionary=clauses[i]
		order.inferred=order.groups.is_empty()
		if order.inferred:
			var anchors: Array=order.points if not order.points.is_empty() else contacts
			var free:=roster.keys().filter(func(fid):return fid not in used and fid!="guards" and roster[fid].any(func(u):
				return not s.is_artillery(u) and s.printed_attack(u)>0 and s.unit_def(u).get("class")!="anti_air"))
			var scores:={}
			for fid in free:
				scores[fid]=_rank(s,roster[fid],anchors,order.action=="encircle")
			free.sort_custom(func(a,b):return scores[a]<scores[b])
			var later:=clauses.slice(i+1).filter(func(l):return l.groups.is_empty()).size()
			var available:=mini(2 if order.action=="encircle" else 1,free.size()-later)
			if available<=0:
				return {"error":"没有足够的在场编制分担各方向任务。"}
			order.groups=free.slice(0,available)
			used.append_array(order.groups)
		order.ids=[]
		for fid in order.groups:
			if not roster.has(fid) or not roster[fid].any(func(u):return not s.is_artillery(u)):
				return {"error":Roster.label(fid)+"当前不在场，未擅自改派。"}
			order.ids.append_array(roster[fid])
		ids.append_array(order.ids)
		if order.action=="encircle" or order.points.is_empty():
			var targets:=contacts.filter(func(h):return order.points.is_empty() or _distance(h,order.points)<=3)
			if targets.is_empty():
				return {"error":order.place+"一带未发现可确认的敌军，暂不调兵。"}
			if order.get("separate",false):
				var fresh:=targets.filter(func(h):return not h in selected)
				if not fresh.is_empty():targets=fresh
			var rank:={}
			for h in targets:
				rank[h]=_rank(s,order.ids,[h],false)-0.6*targets.filter(func(n):return n in s._nb_list[h]).size()
			targets.sort_custom(func(a,b):return rank[a]<rank[b])
			order.points=[targets[0]]
			selected.append(targets[0])
		points.append_array(order.points)
		if order.has("follow"):
			var follow: Dictionary=order.follow
			follow.groups=order.groups.duplicate()
			follow.ids=_successors(s,order)
			if follow.ids.is_empty() or (follow.screen and not order.ids.any(func(u):return _infantry(s,u))):
				return {"error":"当前受令部队无法按兵种分遣，请核对装甲和步兵。"}
			points.append_array(follow.points)
		if parsed.supply_first:order.supply_first=true
	return {"axes":clauses,"ids":ids,"points":points,"when":when}


static func _infantry(s: GameState,u: String) -> bool:
	return s.unit_def(u).get("class")=="infantry" and not s.is_artillery(u)


static func _successors(s: GameState,a: Dictionary) -> Array:
	return a.ids.filter(func(u):return (not a.follow.armor or s.is_armor(u)) and (not a.follow.screen or not _infantry(s,u)))


static func describe(axes: Array) -> String:
	var lines:=[]
	for a in axes:
		var names: Array=a.groups.map(func(g):return Roster.label(g))
		var detail: String={"clear":"两格内","encircle":"两翼封口 "+Desk.location(a.points[0])+" 一带","advance":"半数战斗部队接近至两格","capture":"控制目标","relieve":"逐点派兵驻守"}[a.action]
		var extra:="，封口后歼击" if a.get("reduce",false) else ""
		if a.has("follow"):
			extra+="，完成后"+("留步兵监视，" if a.follow.screen else "")+("装甲部队" if a.follow.armor else "主力")+LABELS[a.follow.action]+a.follow.place
		if a.get("follow",{}).has("interpretation"):extra+="（后续按「"+a.follow.interpretation+"」理解）"
		if a.has("interpretation"):extra+="（按「"+a.interpretation+"」理解，请核对）"
		lines.append(("拟派" if a.inferred or a.get("category",false) else "")+"、".join(names)+"　"+LABELS[a.action]+a.place+"（"+detail+"）"+extra)
	if axes.any(func(a):return a.get("supply_first",false)):lines.append("补给受阻时，优先派受令部队恢复交通。")
	return "\n".join(lines)


static func valid_assignment(s: GameState, job: Dictionary, axes: Array) -> bool:
	var ids:=[]
	var points:=[]
	var used:=[]
	var catalog:=Roster.new(s)
	if axes.is_empty() or axes.size()>s.unit_defs.size() or job.get("side")!=s.active_side:
		return false
	for a in axes:
		if not a is Dictionary or not LABELS.has(a.get("action")) or not a.get("points") is Array or a.points.is_empty() \
				or not a.get("groups") is Array or not a.get("ids") is Array or a.ids.is_empty() or not a.get("place") is String \
				or not a.get("inferred") is bool or a.groups.is_empty() or not a.points.all(func(h):return h is String and s.hexes.has(h)):
			return false
		for fid in a.groups:
			if not fid is String or fid=="" or not catalog.aliases.values().has(fid) or fid in used or not a.ids.any(func(u):return s.unit_state.has(u) and formation(s,u)==fid):
				return false
			used.append(fid)
		if a.action!="encircle" and a.place not in ["前方","当面","正面"]:
			var location:=_point(s,a.place,a.action)
			if location.get("points")!=a.points or (location.get("site",{}) if a.action=="capture" else {})!=a.get("site",{}):
				return false
		elif a.points.size()!=1 or a.has("site") or a.action not in ["clear","encircle"]:
			return false
		for u in a.ids:
			if not s.unit_state.has(u) or u in ids or s.unit_side(u)!=s.active_side or formation(s,u) not in a.groups:
				return false
			ids.append(u)
		points.append_array(a.points)
		for flag in ["supply_first","released","reduce"]:
			if not a.get(flag,false) is bool:return false
		if a.get("reduce",false) and (a.action!="encircle" or a.has("follow")):return false
		if a.get("released",false) and not a.has("follow"):return false
		if a.has("follow"):
			var f=a.follow
			if not f is Dictionary or f.get("action") not in ["advance","capture","relieve","clear"] or not f.get("place") is String \
					or not f.get("armor") is bool or not f.get("screen") is bool or f.get("groups")!=a.groups or f.get("ids")!=_successors(s,a) \
					or f.ids.is_empty() or f.has("follow") or (f.screen and a.action!="encircle"):
				return false
			var loc:=_point(s,f.place,f.action)
			if not f.get("points") is Array or loc.get("points")!=f.points or (loc.get("site",{}) if f.action=="capture" else {})!=f.get("site",{}):
				return false
			points.append_array(f.points)
	return ids==job.get("ids") and points==job.get("points") and points.all(func(h):return s.hexes.has(h))


## 仅数地面通路。被敌占据的邻格不能仅凭我方控制区算作封口。
static func _open(s: GameState, cells: Array) -> Array:
	var open:=[]
	var zoc:=s.zoc_hexes(s.active_side)
	var enemy:=s.other_side(s.active_side)
	for h in cells:
		for n in s._nb_list[h]:
			if n in cells or n in open or not s.can_enter_for_zoc("",h,n,enemy) or not s.hex_units_side(n,s.active_side).is_empty():
				continue
			if not zoc.has(n) or not s.enemy_units_at(n,s.active_side).is_empty():
				open.append(n)
	return open


static func _bind(m, s: GameState, a: Dictionary, cells: Array, open: Array, action: String) -> void:
	for u in a.ids:
		if u in m.guards or not s.is_on_map(u):continue
		var wing: int=a.groups.find(formation(s,u))%2 if a.groups.size()>1 else a.ids.find(u)%2
		var route: Array=a.site.path if a.get("site",{}).get("kind")=="bridge" else []
		m.assignments[u]={"action":action,"seal":action=="encircle" and a.get("reduce",false),"cells":cells,"wing":wing,"center":a.points[0],"open":open,"route":route}


static func _branch(s: GameState,m,a: Dictionary) -> Dictionary:
	var live: Array=a.ids.filter(func(u):return s.is_on_map(u) and not s.is_artillery(u))
	var cells: Array=a.points
	var done:=false
	var open:=[]
	var note: String=a.place
	var action: String=a.action
	match action:
		"advance":
			var near:=live.filter(func(u):return _distance(s.unit_state[u].hex,cells)<=2).size()
			done=not live.is_empty() and near*2>=live.size()
			note+="主力已接近" if done else "已接近%d/%d支"%[near,live.size()]
			m.axis_distance+=live.size()-near
		"capture":
			cells=Objective.pending(s,{"points":cells,"verb":"夺取","side":s.active_side,"site":a.get("site",{})})
			done=cells.is_empty()
			note+="已控制" if done else "尚未控制"
		"relieve":
			if cells.any(func(h):return not s.enemy_units_at(h,s.active_side).is_empty()):
				return {"error":note+"有敌军占据，无法直接接防，请重新指示。"}
			var missing: Array=[]
			for h in cells:
				var guards:=live.filter(func(u):return s.unit_state[u].hex==h and s.effective_defense(u)>0)
				if guards.is_empty():missing.append(h)
				else:m.guards.append(guards[0])
			cells=missing
			done=cells.is_empty()
			note+="已接防" if done else "尚有%d处待接防"%cells.size()
		"clear":
			var foes:=s.enemy_hex_set(s.active_side).keys().filter(func(h):return _distance(h,a.points)<=2)
			done=foes.is_empty() and _nearest(s,live,cells)<=2
			if not foes.is_empty():cells=foes
			note+="附近已肃清" if done else "尚在清理"
		"encircle":
			var center: String=a.points[0]
			note=Desk.location(center)+"一带"
			cells=s.enemy_hex_set(s.active_side).keys().filter(func(h):return HexGrid.distance(h,center)<=2)
			open=_open(s,cells)
			done=cells.is_empty() or (open.is_empty() and _nearest(s,live,cells)<=1)
			if cells.is_empty():
				note+="未见余敌"
			elif not done:
				note+="尚有%d处通路"%open.size()
				m.axis_distance+=open.size()
			elif a.get("reduce",false):
				# 只在封口后转入歼击。外围重新出现缺口时先恢复合围。
				done=false
				action="reduce"
				note+="已封锁，转入歼击"
			elif a.get("follow",{}).get("screen",false):
				var watch:=live.filter(func(u):return _infantry(s,u))
				if watch.is_empty():return {"error":note+"已无步兵可接替监视，请重新部署。"}
				if _nearest(s,watch,cells)>1:
					done=false
					action="screen"
					note+="待步兵接替监视"
					m.guards.append_array(a.ids.filter(func(u):return u not in watch))
				else:note+="步兵已接替监视"
			else:note+="外围已封锁"
	if done:return {"done":true,"note":note,"cells":[]}
	if live.is_empty():return {"error":note+"方向已无受令作战部队，请重新部署。"}
	m.axis_distance+=_nearest(s,live,cells)
	_bind(m,s,a,cells,open,action)
	return {"done":false,"note":note,"cells":cells}


static func update(s: GameState, m) -> Array:
	m.assignments.clear()
	m.axis_distance=0
	var pending:=[]
	var lines:=[]
	var reports:=[]
	for a in m.spec.axes:
		var result: Dictionary={}
		if not a.get("released",false):
			result=_branch(s,m,a)
			if result.get("done",false) and a.has("follow"):
				a.released=true
				m.guards=m.guards.filter(func(u):return u not in a.ids)
				s.log_event("参谋转令　"+result.note+"，转向"+a.follow.place)
		var active: Dictionary=a
		if a.get("released",false):
			active=a.follow
			m.guards.append_array(a.ids.filter(func(u):return u not in active.ids))
			result=_branch(s,m,active)
		if result.has("error"):
			m.status=result.error
			m.assignments.clear()
			return []
		reports.append(result.note)
		if result.done:
			for u in active.ids:
				if not u in m.guards:m.guards.append(u)
		else:
			lines.append(result.note)
			pending.append_array(result.cells)
	m.axis_report="，".join(reports)
	m.status="" if pending.is_empty() else "执行中　"+"、".join(lines)
	return pending


static func attack_allowed(s: GameState, m, uid: String, target: String) -> bool:
	if not m.assignments.has(uid):
		return false
	var job: Dictionary=m.assignments[uid]
	if job.action in ["screen","relieve"] or job.get("seal",false):return false
	if job.action=="reduce":return target in job.cells
	var d:=_distance(target,job.cells)
	return d<=1 or (job.action in ["advance","capture","clear"] and d<_distance(s.unit_state[uid].hex,job.cells))


static func directive(s: GameState, m, uid: String) -> Dictionary:
	if not m.assignments.has(uid):
		return {}
	var job: Dictionary=m.assignments[uid]
	var targets: Array=job.cells
	var flank:=[]
	if not job.route.is_empty() and s.unit_state[uid].hex in job.route:
		var cross:=str(s.profile.ai_cross_goal(s,uid,job.route))
		if cross!="":targets=[cross]
	if job.action=="encircle":
		var center: String=job.center
		var open: Array=job.open
		# 两翼分进。填满本翼后从外侧封另一翼，避免全部向堆顶聚集。
		var side: int=job.wing
		var y: int=s.hexes[center].row
		flank=open.filter(func(h):return (s.hexes[h].row>y)==(side==1))
		if flank.is_empty():
			flank=open
		if not flank.is_empty():
			targets=flank
	return {"primary":targets,"targets":targets,"guards":[],"line":[],"hold":false,"axis_route":job.route,
		"posture":"press","supplied":true,"flank":flank}


static func cover(s: GameState,u: String,h: String,flank: Array) -> int:
	var count:=0
	for cell in flank:
		if h==cell or (cell in s._nb_list[h] and preload("res://scripts/ai/ai_line_screen.gd")._projects(s,u,h,cell)):
			count+=1
	return count
