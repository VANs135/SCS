extends RefCounted

## 编制任务跨行动阶段保留。临时命令压在原令之上，到期或达成后重新检查原令。
const Objective = preload("res://scripts/ai/staff_objective.gd")
const Assault = preload("res://scripts/ai/ins_assault.gd")
const NAMES := {"1abn":"英军第1空降师","82abn":"第82空降师","101abn":"第101空降师","xxx_corps":"第30军","polish":"波兰旅"}
const DIVISIONS := {"1abn":"1st British Airborne Division","82abn":"82nd US Airborne Division",
	"101abn":"101st US Airborne Division","polish":"1st Polish Airborne Brigade"}
const BRIDGES := {
	"arnhem":["A48.05","安恒公路桥"], "nijmegen":["B23.33","奈梅亨公路桥"],
	"grave":["C60.05","马斯河格拉夫桥"], "son":["E55.25","松镇桥"], "veghel":["C15.13","费赫尔桥"]}
const STYLES := {"press":"快速推进","secure":"稳步夺控","hold":"固守接应"}
const FORMATIONS := "(?i)(?:第?(?:伞兵|空降|英军|美军)?第?(?:101|一〇一|82|八十二|1|一)(?:空降|伞兵)?师|第?(?:30|三十|xxx)军|波兰旅)"
var orders := {}
var notes := []
var _alerts := []
var _map := Objective.new()
var _sig := []
var groups := {}
var _current := {}
var _own := {}


static func _fid(token: String) -> String:
	if "101" in token or "一〇一" in token:
		return "101abn"
	if "82" in token or "八十二" in token:
		return "82abn"
	if "军" in token and token.ends_with("军"):
		return "xxx_corps"
	return "polish" if token == "波兰旅" else "1abn"


static func duration_of(line: String) -> int:
	if RegEx.create_from_string("(本|这|当前|这个|这一|仅一|仅1)(个)?回合").search(line):
		return 1
	var hit := RegEx.create_from_string("([0-9]{1,2}|一|两|二|三|四|五|六|七|八|九|十)(个)?回合").search(line)
	if hit == null:
		return 0
	var count := hit.get_string(1).replace("两","二")
	return maxi(1,int(count) if count.is_valid_int() else "一二三四五六七八九十".find(count)+1)


static func _has(line: String, words: Array) -> bool:
	return words.any(func(w):return w in line)


static func _bridge(s: GameState, code: String) -> Dictionary:
	var spec: Array = BRIDGES[code]
	for b in s.bridges:
		if b.id != spec[0]:
			continue
		var points := []
		for span in b.spans:
			for h in span:
				if h not in points and Objective._inside(s,h):
					points.append(h)
		if not points.is_empty():
			return {"code":code,"label":spec[1],"points":points,"marker":b.id}
	return {}


static func _zones(s: GameState, fid: String) -> Array:
	var out := []
	var prefix := str({"1abn":"1ABN-", "82abn":"82-", "101abn":"101-", "polish":"POL"}.get(fid,"?"))
	for marker in s.dz_markers:
		if str(marker.id).begins_with(prefix) and marker.hex != "" and marker.hex not in out:
			out.append(marker.hex)
	return out


## 只接受能检查触发条件的预案，避免把“若桥被炸”误当成立刻夺桥。
func _contingency(s: GameState, fid: String, line: String) -> Dictionary:
	if not _has(line,["如果","假如","倘若","若","一旦","否则"]):
		return {}
	var pattern := "(?:如果|假如|倘若|若|一旦)(松镇桥|松桥|son桥|费赫尔桥|veghel桥|安恒桥|阿纳姆桥|格拉夫桥|奈梅亨大桥)(?:被炸毁|被炸断|被炸|炸毁|已毁|被毁|中断)[，,]?(?:则|就)?(?:留下|留|派遣|派|调|抽调)(?:一部|一支)?(?:工兵|架桥部队|桥接部队)(?:负责)?(?:修桥|修复|抢修|架桥|架设浮桥)"
	var hit := RegEx.create_from_string(pattern).search(line)
	var error := {"error":"暂不能可靠执行这项条件。可写“若松镇桥被炸则留工兵修桥”，或分开下令。"}
	if fid != "xxx_corps" or hit == null:
		return error
	var rest := line.erase(hit.get_start(),hit.get_end()-hit.get_start())
	if _has(rest,["如果","假如","倘若","若","一旦","否则"]):
		return error
	var code: String = {"松镇桥":"son","松桥":"son","son桥":"son","费赫尔桥":"veghel","veghel桥":"veghel",
		"安恒桥":"arnhem","阿纳姆桥":"arnhem","格拉夫桥":"grave","奈梅亨大桥":"nijmegen"}[hit.get_string(1)]
	var site := _bridge(s,code)
	if site.is_empty():
		return {"error":"该桥不在当前战区。"}
	return {"line":rest,"task":{"code":"repair","bridge":site.marker,"points":site.points,
		"label":"若%s被毁，留桥接部队到岸边，工程作业请示确认" % site.label}}


func _clause(s: GameState, fid: String, line: String, duration: int) -> Dictionary:
	var tasks := []
	var contingency := _contingency(s,fid,line)
	if contingency.has("error"):
		return contingency
	line = contingency.get("line",line)
	if _has(line,["修桥","架桥","抢修","修复桥","工兵作业"]):
		return {"error":"工程作业请在地图上确认，或指定断桥后留工兵的条件。"}
	var codes := []
	var parts := RegEx.create_from_string("另(?:一|1)?部(?:队|分)?").search(line)
	var separate := ""
	if parts != null:
		separate = line.substr(parts.get_end())
		line = line.left(parts.get_start())
	if _has(line,["铁路桥","浮桥","炸桥","拆桥"]):
		return {"error":"请单独指定铁路桥、浮桥或工兵行动，避免误认公路桥。"}
	if _has(line,["安恒","阿纳姆","arnhem"]) and "桥" in line:
		codes.append("arnhem")
	if _has(line,["马斯河","格拉夫","格拉沃","grave"]):
		codes.append("grave")
	if _has(line,["奈梅亨","尼梅根","奈梅根","nijmegen"]) and "桥" in line:
		codes.append("nijmegen")
	if fid == "101abn" and _has(line,["沿线桥","沿途桥","走廊桥","沿线的桥"]):
		codes.append_array(["son","veghel"])
	else:
		if _has(line,["松镇桥","松桥","son桥"]):
			codes.append("son")
		if _has(line,["费赫尔桥","韦赫尔桥","veghel桥"]):
			codes.append("veghel")
	for code in codes:
		var task := _bridge(s,code)
		if task.is_empty():
			return {"error":"当前剧本没有可核对的%s，请检查作战区域。" % BRIDGES[code][1]}
		tasks.append(task)
	if _has(line,["着陆区","降落区","空降区","空投区"]):
		tasks.append({"code":"zone","label":"守卫着陆区","points":_zones(s,fid)})
	if _has(line,["补给线","补给畅通","护路","保障补给"]):
		if fid != "xxx_corps":
			return {"error":"请将地面补给走廊任务指派给第30军。"}
		tasks.append({"code":"supply","label":"打通补给线","points":[]})
	var sweep := fid == "xxx_corps" and _has(line,["扫清","清除","肃清","扫荡","清障","歼灭","消灭当面","打掉阻击","压制当面"])
	if sweep:
		tasks.append({"code":"clear","label":"先突袭弱点、合击当面守军","points":[],"destroy":"歼灭" in line})
	var peer := ""
	if _has(line,["待援","接应","会合","会和","汇合","会师","接通","接替"]):
		if _has(line,["82师","82空降师","八十二师"]):
			peer = "82abn"
		elif _has(line,["101师","101空降师","一〇一师"]):
			peer = "101abn"
		elif _has(line,["30军","三十军","待援"]):
			peer = "xxx_corps"
		if peer == "" or peer == fid:
			return {"error":"请明确%s要接应的友军。" % NAMES[fid]}
		tasks.append({"code":"link","label":"会合"+NAMES[peer],"peer":peer,"points":[]})
	if tasks.is_empty() or (sweep and codes.is_empty()):
		var place := _map.parse(s,line,"")
		if place.has("error") or (tasks.is_empty() and place.is_empty() and contingency.is_empty()):
			return {"error":"请为%s指定可识别的桥梁或地名。" % NAMES[fid]}
		if not place.is_empty():
			var title: String = ("再向 " + place.name + " 推进") if sweep and place.verb=="抵达" else Objective.title(place)
			tasks.append({"code":"place","label":title,"points":place.points,"place":place})
	if parts != null:
		var screen := _map.parse(s,separate,"")
		if codes.is_empty() or screen.is_empty() or screen.has("error") or not _has(separate,["迟滞","阻击","牵制","防守","警戒"]):
			return {"error":"请分别说明主力夺取的桥梁和另一部阻击的地点。"}
		tasks.append({"code":"delay","label":"分兵赴 %s 阻援" % screen.name,"points":screen.points})
	if not contingency.is_empty():
		tasks.append(contingency.task)
	var hold := _has(line,["坚守","固守","守住","防守","驻守","守卫","守桥"])
	hold = hold or parts != null or (not contingency.is_empty() and tasks.size() == 1)
	var posture := "hold" if hold else ("press" if _has(line,["快","抢占","全力","迅速","急进","大胆","冒进","趁机"]) else "secure")
	for task in tasks:
		task.situation = "pending"
		if not task.points.is_empty():
			if task.points.any(func(h):return not s.enemy_units_at(h,"allied").is_empty() or s.is_enemy_zoc(h,"allied")):
				task.situation = "threat"
			elif task.points.all(func(h):return s.control_of(h)=="allied"):
				task.situation = "held"
		if task.code == "repair":
			task.situation = "destroyed" if s.bridge_by_id(task.bridge).get("status","") == "blown" and not _rebuilt(s,s.bridge_by_id(task.bridge)) else "pending"
		elif task.has("marker") and s.bridges.any(func(b):return b.id==task.marker and b.status=="blown"):
			task.situation = "destroyed"
	return {"fid":fid,"tasks":tasks,"posture":posture,"first":0,"hold":hold,"peer":peer,
		"duration":duration,"expires":s.turn+duration-1 if duration>0 else -1,"since":s.turn}


static func _sources(text: String) -> Array:
	var starts := []
	for hit in RegEx.create_from_string(FORMATIONS).search_all(text):
		var prefix := text.left(hit.get_start())
		if ["与","和","同","接应","会合","会和","接通","支援","策应","配合","等待","迎接","汇合","到达"].any(func(w):return prefix.ends_with(w)):
			continue
		starts.append(hit)
	return starts


## 模型只交草案。逐案重新解析，保留可核对的原令，未识别的地名不直接当坐标执行。
func model_plans(s: GameState, original: String, drafts: Array) -> Array:
	var out := []
	var text := original.to_lower().replace(" ","").replace("　","")
	if _has(text,["不要","不得","禁止","不许","撤销","取消","暂停","停止","别去","不攻","切勿","严禁","sk-"]):
		return out
	var local := parse(s,original)
	var sources := _sources(text)
	var requested := {}
	for match_id in sources:
		requested[_fid(match_id.get_string())] = true
	if local.has("directives"):
		requested = local.directives
	var seen := {}
	for draft in drafts:
		var plan := parse(s,draft)
		if not plan.has("directives") or requested.is_empty() or requested.size() != plan.directives.size():
			continue
		var valid := true
		for fid in plan.directives:
			var order: Dictionary = plan.directives[fid]
			if not requested.has(fid):
				valid = false
				break
			var base: Dictionary = local.get("directives",{}).get(fid,{})
			if not base.is_empty() and order.tasks.size()!=base.tasks.size():
				valid = false
			if order.duration != base.get("duration",duration_of(text)) or (base.get("hold",false) and not order.hold):
				valid = false
			for job in base.get("tasks",[]):
				if not order.tasks.any(func(t):return t.code==job.code and t.points==job.points and t.get("peer","")==job.get("peer","") and t.get("place",{}).get("verb","")==job.get("place",{}).get("verb","") and t.get("destroy",false)==job.get("destroy",false)):
					valid = false
			if _has(text,["若","如果","假如","一旦","否则"]) and (not local.has("directives") or not plan.directives.values().any(func(o):return o.tasks.any(func(t):return t.code=="repair"))):
				valid = false
		if not valid:
			continue
		if local.get("correction","") != "":
			plan.correction = local.correction
		var signature := describe(plan)
		if not seen.has(signature):
			seen[signature] = true
			plan.title = "参谋拟令"
			plan.interpreted = true
			out.append(plan)
	return out


func parse(s: GameState, raw: String) -> Dictionary:
	if s.profile.work_id != "it-never-snows" or s.active_side != "allied":
		return {}
	var text := raw.to_lower().replace(" ","").replace("　","")
	var starts := _sources(text)
	if starts.is_empty():
		return {}
	if "sk-" in text or _has(text,["不要","不得","禁止","不许","撤销","取消","暂停","停止","别去","不攻"]):
		return {"error":"命令中有禁止或撤销指示。请先用撤令收回原任务，再明确各部任务。"}
	var span := duration_of(text.left(starts[0].get_start()))
	var out := {}
	var correction := ""
	for i in starts.size():
		var hit = starts[i]
		var fid := _fid(hit.get_string())
		var line := text.substr(hit.get_end(),(starts[i+1].get_start() if i+1<starts.size() else text.length())-hit.get_end())
		# 5.12 的 82 师名册只有配属装甲，不能将其当成已空降的 101 师。
		if fid == "82abn" and s.scenario.get("scenarioId") == "5.12" and _has(line,["son桥","松镇桥","松桥","best","贝斯特"]):
			if _has(line,["装甲","配属","坦克","nott"]):
				return {"error":"本战区没有第82师的空降区，配属装甲无法在此解禁参战。请另派夺桥部队。"}
			if starts.any(func(m):return _fid(m.get_string())=="101abn"):
				return {"error":"本战区没有第82师伞兵。请核对第101师的两路命令。"}
			fid = "101abn"
			correction = "本战区没有第82师伞兵。建议改派第101空降师。"
		if out.has(fid):
			return {"error":"同一编制请合并到一条命令中。"}
		var duration := duration_of(line)
		var order := _clause(s,fid,line,duration if duration > 0 else span)
		if order.has("error"):
			return order
		out[fid] = order
	return {"title":"作战命令","directives":out,"correction":correction,"side":s.active_side,"turn":s.turn,"revision":s.state_revision,"phase":s.phase,"moves":[]}


static func describe(plan: Dictionary) -> String:
	var lines := []
	if plan.get("correction","") != "":
		lines.append(plan.correction)
	for o in plan.directives.values():
		var labels: Array = o.tasks.map(func(t):return t.label)
		var first = labels.pop_at(priority_index(o,o.first))
		labels.push_front(first)
		var term := "限本回合" if o.duration == 1 else ("限%d回合" % o.duration if o.duration else ("持续固守" if o.hold and o.peer=="" else "达成即止"))
		lines.append("%s · %s · %s\n%s" % [NAMES[o.fid],term,STYLES[o.posture],"、".join(labels)])
	return "\n".join(lines)


static func priority_index(o: Dictionary, proposed: int) -> int:
	# 不能让研判把“向城推进”排到“先扫清当面之敌”之前。
	if o.tasks[proposed].code in ["place","repair"]:
		var first := (o.tasks as Array).find_custom(func(t):return t.code=="clear")
		if first >= 0:
			return first
	return proposed


static func facts(plan: Dictionary, s: GameState = null) -> Array:
	var out := []
	for o in plan.directives.values():
		out.append({"kind":"operation","formation":o.fid,"tasks":o.tasks.map(func(t):return t.code),
			"status":o.tasks.map(func(t):return t.situation),"duration":o.duration})
		if s == null:
			continue
		var field := {"present":0,"oos":0,"distance":[],"road":"na"}
		var ids := []
		for g in s.profile.ai_formations(s,"allied"):
			if g.id==o.fid:
				ids = g.unit_ids.filter(func(u):return s.is_on_map(u) and assigned_zones(s,u).is_empty())
		field.present = ids.size()
		field.oos = ids.filter(func(u):return s.is_oos(u)).size()
		for t in o.tasks:
			var near := 9999
			for u in ids:
				for h in t.points:
					near = mini(near,HexGrid.distance(s.unit_state[u].hex,h))
			field.distance.append(near if near<9000 else -1)
		if o.fid=="xxx_corps" and not ids.is_empty():
			var front: String = s.unit_state[ids[0]].hex
			for u in ids:
				var h: String = s.unit_state[u].hex
				if s.hexes[h].cx > s.hexes[front].cx:
					front = h
			if s.profile._xxx_corps_map(s,null,front).has(front):
				field.road = "open"
			else:
				var cuts: Dictionary = s.profile.ai_corridor_cuts(s,[front],o.posture=="press" or o.duration==1)
				field.road = "clear" if "clear" in cuts.values() else ("screen" if "screen" in cuts.values() else "unknown")
		out.back().field = field
	return out


func install(s: GameState, plan: Dictionary) -> bool:
	if plan.side != s.active_side or plan.turn != s.turn or plan.revision != s.state_revision or plan.phase != s.phase:
		return false
	for fid in plan.directives:
		var o: Dictionary = plan.directives[fid].duplicate(true)
		o.first = priority_index(o,o.first)
		if o.duration == 0 or not orders.has(fid):
			orders[fid] = []
		orders[fid].append(o)
	# 仅记录已批准的结构化目标，不把聊天原文或 API 信息写入战报。
	s.log_event("参谋受令　" + describe(plan).replace("\n"," / "))
	_sig = []
	return true


func remove(fid: String) -> void:
	orders.erase(fid)
	_current.erase(fid)
	for u in _own.keys():
		if _own[u].fid == fid:
			_own.erase(u)
	_sig = []


func clear() -> void:
	orders.clear()
	_current.clear()
	_own.clear()
	notes.clear()
	_alerts.clear()
	_sig = []


static func _nearest(start: String, points: Array) -> String:
	var best := ""
	var d := 100000
	for h in points:
		var cost := HexGrid.distance(start,h)
		if cost < d:
			d = cost
			best = h
	return best


static func _contact(s: GameState, ids: Array, other: Array) -> bool:
	var pos := {}
	for u in other:
		if s.is_on_map(u):
			pos[s.unit_state[u].hex] = true
	for u in ids:
		var h: String = s.unit_state[u].hex
		if pos.has(h) or s._nb_list.get(h,[]).any(func(n):return pos.has(n)):
			return true
	return false


func _assess(s: GameState, o: Dictionary, ids: Array) -> Dictionary:
	var open := []
	var guards := []
	var alerts := []
	var blocked := false
	var primary := []
	var missing := []
	var held := []
	var supplied := true
	var line := []
	var vanguard := {}
	var delay := []
	var repair := {}
	var front := ""
	var forward := -INF
	for uid in ids:
		var h: String = s.unit_state[uid].hex
		var x := float(s.hexes[h].get("cx",0))
		if x > forward:
			forward = x
			front = h
	for i in o.tasks.size():
		var task: Dictionary = o.tasks[i]
		var points: Array = task.points
		var todo := []
		var done := false
		match task.code:
			"zone":
				points = _zones(s,o.fid)
				todo = points.filter(func(h):return s.hex_units_side(h,"allied").is_empty())
				done = not points.is_empty() and todo.is_empty()
			"link":
				var peer: Array = groups.get(task.peer,[])
				# 1.8 由作品在移动开始时登记有补给的会师。仅相邻不应提前解除命令。
				if o.fid == "xxx_corps" or task.peer == "xxx_corps":
					var div = DIVISIONS.get(task.peer if o.fid=="xxx_corps" else o.fid,"")
					done = s.profile.capture_work_state().linked_divisions.has(div)
				else:
					done = _contact(s,ids,peer)
				if not done and not peer.is_empty() and o.fid == "xxx_corps":
					var other := peer.map(func(u):return s.unit_state[u].hex)
					todo = [_nearest(front,other)] if front != "" else []
			"supply":
				supplied = front != "" and s.profile._xxx_corps_map(s,null,front).has(front)
				done = supplied
			"clear":
				var advancing: bool = o.tasks.any(func(t):return t.code in ["link","place"] or t.has("marker"))
				line = Assault.contact(s,ids,task,advancing)
				if advancing:
					if task.get("vanguard_turn",0) != s.turn:
						task.vanguard_turn = s.turn
						task.vanguard = {}
					vanguard = task.vanguard
				todo = line
				done = not ids.is_empty() and line.is_empty()
				if not line.is_empty():
					alerts.append("当面仍有%d处敌阵" % line.size())
			"repair":
				var bridge := s.bridge_by_id(task.bridge)
				done = bridge.get("status","") != "blown" or _rebuilt(s,bridge)
				if not done:
					repair = task
					alerts.append("桥梁已毁，主力仍执行原任务")
					if not task.get("reported",false):
						task.reported = true
						_alerts.append("%s已毁，请查看参谋室，确认工程作业或调整路线。" % task.bridge)
				else:
					task.reported = false
			"delay":
				delay = points
				done = points.any(func(h):return ids.any(func(u):return s.unit_state[u].hex == h))
			"place":
				task.place.ids = ids
				todo = Objective.pending(s,task.place)
				done = todo.is_empty()
			_:
				var site := s.bridge_by_id(task.marker)
				var broken: bool = site.get("status","") == "blown" and not _rebuilt(s,site)
				if broken and not task.get("warned",false) and (o.expires < 0 or s.turn <= o.expires):
					_alerts.append("%s已毁，请查看参谋室调整部署。" % task.label)
				task.warned = broken
				todo = points.filter(func(h):return s.control_of(h)!="allied" or not s.enemy_units_at(h,"allied").is_empty())
				done = not broken and todo.is_empty()
				if broken:
					blocked = true
					alerts.append(task.label+"已毁，需工兵支援")
		if task.code == "repair" and done:
			continue
		if task.code in ["zone","place"] or task.has("marker"):
			guards.append_array(points)
		if done:
			held.append(task.label)
		else:
			missing.append(task.label)
			for h in todo:
				if h != "" and h not in open:
					open.append(h)
			if o.first == i:
				primary = todo
	var route := {}
	if front != "" and o.tasks.any(func(t):return t.code=="supply"):
		route = s.profile.ai_corridor_cuts(s,[front],o.posture=="press" or s.turn==o.expires)
		if not supplied:
			alerts.append("地面补给未通" if not route.is_empty() else "未找到可恢复的公路，请核查桥梁与离路距离")
		elif route.is_empty():
			alerts.append("补给可通，沿线孤立据点可绕行")
	if not line.is_empty():
		primary = line
	var finished: bool = missing.is_empty() and not (o.hold and o.peer == "")
	var time_label := "余%d回合" % (o.expires-s.turn+1) if o.expires>=s.turn else ("固守待援" if o.hold and o.peer!="" else "持续执行")
	return {"fid":o.fid,"posture":o.posture,"ids":ids,"targets":open,"primary":primary,"guards":guards,"line":line,"delay":delay,"repair":repair,
		"vanguard":vanguard,"advance":o.tasks.any(func(t):return t.code=="clear" and t.has("vanguard")),
		"blocked":blocked,"hold":o.hold,"done":finished,"supplied":supplied,"route":route,
		"report":"%s · %s\n%s%s" % [NAMES[o.fid], "待入场" if ids.is_empty() else time_label,
			"已达成 " + "、".join(held) + "　" if not held.is_empty() else "",
			"、".join(missing+alerts) if not missing.is_empty() or not alerts.is_empty() else ("继续固守" if not finished else "任务完成")]}


func refresh(s: GameState) -> void:
	if orders.is_empty() or s.active_side != "allied" or s.profile.work_id != "it-never-snows":
		return
	var sig := [s.turn,s.phase,s.state_revision]
	if sig == _sig:
		return
	_sig = sig
	_current.clear()
	_own.clear()
	groups.clear()
	for group in s.profile.ai_formations(s,"allied"):
		groups[group.id] = group.unit_ids.filter(func(u):return s.is_on_map(u))
	for fid in orders.keys():
		var stack: Array = orders[fid]
		while not stack.is_empty():
			var o: Dictionary = stack.back()
			var expired: bool = o.expires >= 0 and s.turn > o.expires
			var info := _assess(s,o,groups.get(fid,[]))
			if expired or info.done:
				var result := "限时任务结束" if o.hold and o.peer=="" and info.targets.is_empty() else "命令到期，未达成"
				notes.append(NAMES[fid]+"　"+(result if expired else "任务达成")+("，恢复原令" if stack.size()>1 else ""))
				if notes.size() > 5:
					notes.pop_front()
				stack.pop_back()
				continue
			_current[fid] = info
			_assign(s,o,info)
			break
		if stack.is_empty():
			orders.erase(fid)


static func _rebuilt(s: GameState, bridge: Dictionary) -> bool:
	var spans: Array = bridge.get("spans",[])
	return not spans.is_empty() and spans.all(func(span):
		return s.engineer_work_for(span[0],span[1]).get("kind","")=="bridge")


func take_alert() -> String:
	var line := " ".join(_alerts)
	_alerts.clear()
	return line


## 只向已受令的第30军申请支援，不接管玩家手中的其他编制。
func support_offer(s: GameState) -> Dictionary:
	if s.active_side != "allied" or s.game_over or not orders.has("xxx_corps"):
		return {}
	refresh(s)
	if not _current.has("xxx_corps"):
		return {}
	var corps: Dictionary = orders.xxx_corps.back()
	if corps.tasks.any(func(t):return t.code=="repair"):
		return {}
	for fid in _current:
		if not _current[fid].blocked:
			continue
		for task in orders[fid].back().tasks:
			if not task.has("marker") or not task.get("warned",false):
				continue
			var b := s.bridge_by_id(task.marker)
			if b.get("status","")!="blown" or _rebuilt(s,b):
				continue
			var banks := _banks(s,task)
			var uid := _engineer(s,groups.get("xxx_corps",[]),banks)
			if uid != "":
				return {"uid":uid,"bridge":task.marker,"label":task.label,"points":task.points.duplicate(),
					"turn":s.turn,"phase":s.phase,"revision":s.state_revision,"fid":fid}
	return {}


func approve_support(s: GameState, offer: Dictionary) -> bool:
	if offer.is_empty() or offer != support_offer(s):
		return false
	var label := "派%s支援%s架桥" % [s.unit_name(offer.uid),offer.label]
	# 换掉栈顶对象，让指挥器识别改令并刷新本阶段的行动队列。
	var revised: Dictionary = orders.xxx_corps.back().duplicate(true)
	orders.xxx_corps[-1] = revised
	revised.tasks.append({"code":"repair","bridge":offer.bridge,"label":label,
		"points":offer.points.duplicate(),"engineer":offer.uid,"reported":true,"situation":"destroyed"})
	s.log_event("参谋改案　"+label+"，主力继续原任务")
	_sig = []
	refresh(s)
	return true


static func _banks(s: GameState, task: Dictionary) -> Array:
	return task.points.filter(func(h):return not s.bridge_hex_blown(h) and s.enemy_units_at(h,"allied").is_empty())


static func _engineer(s: GameState, ready: Array, banks: Array) -> String:
	var uid := ""
	var distance := 999
	for u in ready:
		if not s.is_bridging_unit(u) or not s.ferry_owned_by(u).is_empty() or not assigned_zones(s,u).is_empty():
			continue
		for bank in banks:
			var d := HexGrid.distance(s.unit_state[u].hex,bank)
			if d < distance:
				uid = u
				distance = d
	return uid


func _reserve_engineer(s: GameState, info: Dictionary, ready: Array) -> void:
	var task: Dictionary = info.repair
	if task.is_empty():
		return
	var banks := _banks(s,task)
	var uid: String = task.get("engineer","")
	if uid not in ready or not s.ferry_owned_by(uid).is_empty():
		uid = _engineer(s,ready,banks)
	if uid == "" or banks.is_empty():
		info.report += "。暂缺桥接部队或可用桥岸，请协调支援。"
		return
	task.engineer = uid
	ready.erase(uid)
	var post := info.duplicate()
	post.line = []
	post.vanguard = {}
	post.primary = banks
	post.targets = banks
	post.guards = banks
	post.sector = "engineering"
	post.advance = false
	post.hold = true
	post.posture = "hold"
	_own[uid] = post
	info.report += "。%s 负责靠岸，请确认架桥地点或改道。" % s.unit_name(uid)


## 分兵名单按首次分派固定，避免每走一步就让两路交换任务。新到部队补足约半数。
func _road_detail(s: GameState, info: Dictionary, ready: Array) -> void:
	# 路径从先头回溯至补给源，先处理靠近补给源的缺口。
	var gaps: Array = info.route.keys()
	gaps.reverse()
	for h in gaps:
		var role: String = info.route[h]
		var combat := role=="clear"
		var ranked := []
		for u in ready:
			var pos: String = s.unit_state[u].hex
			if role=="cover" and pos!=h:
				continue
			if s.is_artillery(u) or s.is_bridging_unit(u) or (pos in info.guards and pos!=h):
				continue
			var dist := HexGrid.distance(pos,h)
			if combat and (not s.profile.unit_may_attack(s,u) or s.unit_state[u].get("attacked",false) or s.effective_attack(u)<=0):
				continue
			if dist > (1 if combat else 0) and s.movement_block_reason(u)!="":
				continue
			var cost := float(dist)*2 + s.effective_attack(u)*(-0.5 if combat else 0.75)
			if role=="screen" and dist<=s.effective_ma(u)*2 and s.phase in [GameState.Phase.MOVEMENT,GameState.Phase.EXPLOITATION] and s.walk_field(u).get("dist",{}).has(h):
				cost -= 100.0
			ranked.append({"uid":u,"cost":cost})
		ranked.sort_custom(func(a,b):return a.cost<b.cost)
		var needed := (clampf(4.0-s.defender_shift(h),1.0,5.0)-0.5)*s.estimated_defense(h) if combat else 0.0
		var sent := 0
		for row in ranked:
			# 急进时不让唯一能继续推进的先头部队折返，已在路口的守备仍需留下。
			if role!="cover" and info.posture=="press" and not info.targets.is_empty() \
					and ready.filter(func(u):return not s.is_artillery(u) and not s.is_bridging_unit(u)).size()<=1 \
					and float(s.hexes[s.unit_state[row.uid].hex].cx)>float(s.hexes[h].cx):
				break
			var uid: String = row.uid
			var job := info.duplicate()
			job.merge({"sector":"road","line":[h] if combat else [],"guards":[h],"targets":[h],
				"primary":[h],"hold":not combat,"advance":false,"vanguard":{}},true)
			_own[uid] = job
			ready.erase(uid)
			sent += 1
			needed -= s.effective_attack(uid)
			if needed<=0 or sent>=4:
				break
		var action: String = {"cover":"留守","screen":"监视","clear":"清障"}[role]
		info.report += "。%s %s，%s" % [action,h,("派出%d支" % sent) if sent else "暂无可调部队"]


func _assign(s: GameState, o: Dictionary, info: Dictionary) -> void:
	# 2.3 配属装甲在解禁前先去本师空降区，不计入已能夺桥、阻援的兵力。
	var ready := []
	for uid in info.ids:
		var dz := assigned_zones(s,uid)
		if dz.is_empty():
			ready.append(uid)
			continue
		var link := info.duplicate()
		link.targets = dz
		link.primary = dz
		link.guards = []
		link.sector = "rendezvous"
		link.hold = false
		_own[uid] = link
	_reserve_engineer(s,info,ready)
	_road_detail(s,info,ready)
	if info.delay.is_empty():
		for uid in ready:
			_own[uid] = info
		return
	var point: String = info.delay[0]
	var screen: Array = o.get("screen",[]).filter(func(u):return u in ready)
	var rest: Array = ready.filter(func(u):return u not in screen)
	rest.sort_custom(func(a,b):return HexGrid.distance(s.unit_state[a].hex,point) < HexGrid.distance(s.unit_state[b].hex,point))
	while screen.size() > (ready.size() >> 1):
		screen.pop_back()
	while screen.size() < (ready.size() >> 1):
		screen.append(rest.pop_front())
	o.screen = screen
	var guard := info.duplicate()
	guard.sector = "delay"
	guard.posture = "hold"
	guard.primary = [point]
	guard.guards = [point]
	for h in HexGrid.neighbors(point):
		if Objective._inside(s,h) and not s.is_exit_hex(h):
			guard.guards.append(h)
	guard.targets = [] if screen.any(func(u):return s.unit_state[u].hex==point) else [point]
	info.targets = info.targets.filter(func(h):return h not in info.delay)
	info.primary = info.primary.filter(func(h):return h not in info.delay)
	for uid in ready:
		_own[uid] = guard if uid in screen else info


static func assigned_zones(s: GameState, uid: String) -> Array:
	var d := s.unit_def(uid)
	if not "assigned_to_us_airborne" in d.get("capabilities",[]) or s.released_divisions.has(d.division):
		return []
	return s.profile._division_dz_hexes(s,d.division).keys().filter(func(h):return Objective._inside(s,h))


func report() -> String:
	var lines := notes.slice(-2)
	for info in _current.values():
		lines.append(info.report)
	return "\n".join(lines)


func task(uid: String) -> Dictionary:
	return _own.get(uid,{})


## 先守已取得的关键地，再按距离、主攻次序和各路拥挤程度分派其余兵力。
static func target(s: GameState, uid: String, info: Dictionary, occupied: Dictionary) -> String:
	var start: String = s.unit_state[uid].hex
	if start in info.guards and (info.get("sector","") == "engineering" or int(occupied.get(start,0)) <= 1):
		return start
	var pool: Array = info.line.duplicate() if not info.line.is_empty() else info.targets.duplicate()
	if info.hold or pool.is_empty():
		for h in info.guards:
			if not occupied.has(h) and not pool.has(h):
				pool.append(h)
	var best := start
	var score := INF
	for h in pool:
		var d := float(HexGrid.distance(start,h))
		if h in info.primary:
			d -= 2.0
		if not s.enemy_units_at(h,"allied").is_empty():
			d -= 1.0
		d += 3.0 * int(occupied.get(h,0))
		if d < score:
			score = d
			best = h
	return best


func weight(s: GameState, h: String, ids: Array) -> float:
	var seen := {}
	for uid in ids:
		var info: Dictionary = _own.get(uid,{})
		var sector: String = info.get("fid","") + info.get("sector","")
		if info.is_empty() or seen.has(sector) or info.get("sector","") == "engineering":
			continue
		seen[sector] = true
		if h in info.line:
			return 6.0
		if info.vanguard.has(h):
			return 5.0
		if h in info.primary:
			return 4.0
		if h in info.targets or h in info.guards:
			return 3.0
		if info.targets.any(func(t):return HexGrid.distance(t,h)<=1):
			return 1.5
	return 0.0
