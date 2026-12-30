extends RefCounted

## 编制任务跨行动阶段保留。临时命令压在原令之上，到期或达成后重新检查原令。
const Objective = preload("res://scripts/ai/staff_objective.gd")
const Assault = preload("res://scripts/ai/ins_assault.gd")
const Interdiction = preload("res://scripts/ai/staff_interdiction.gd")
const NAMES := {"1abn":"英军第1空降师","82abn":"第82空降师","101abn":"第101空降师","xxx_corps":"第30军","polish":"波兰旅"}
const DIVISIONS := {"1abn":"1st British Airborne Division","82abn":"82nd US Airborne Division",
	"101abn":"101st US Airborne Division","polish":"1st Polish Airborne Brigade"}
const BRIDGES := {
	"arnhem":["A48.05","安恒公路桥"], "nijmegen":["B23.33","奈梅亨公路桥"],
	"grave":["C60.05","马斯河格拉夫桥"], "son":["E55.25","松镇桥"], "veghel":["C15.13","费赫尔桥"]}
const STYLES := {"press":"快速推进","secure":"稳步夺控","hold":"固守接应"}
const FORMATIONS := "(?i)(?:第?(?:伞兵|空降|英军|美军)?第?(?:101|一〇一|82|八十二|1|一)(?:空降|伞兵)?师|第?(?:30|三十|xxx)军|波兰旅)"
var orders := {}
var pending := {}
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


# 预约使用作品阶段表中的位置，不用枚举值推算先后。空降和结算留给玩家。
const ACTIONS := {"道路行军":"roadMarch","行军":"roadMarch","炮击":"barrage","轰炸":"barrage","移动":"movement","战斗":"combat","进击":"exploitation"}
const NEXT_TURN := "下(?:一|1)?个?回合"
const NEXT_PHASE := "下(?:一|1)?个?阶段"

static func has_timing(text: String) -> bool:
	return "阶段" in text or RegEx.create_from_string(NEXT_TURN).search(text)!=null


static func _timing(s: GameState, text: String, span: int) -> Dictionary:
	var next_turn := RegEx.create_from_string(NEXT_TURN).search(text)!=null
	var phase_hit := RegEx.create_from_string(NEXT_PHASE).search(text)
	if text.count("阶段")>1 or "下下" in text or (next_turn and _has(text,["本回合","这个回合"])):
		return {"error":"同一编制请指定一个明确的执行时间。"}
	var start := s.turn + int(next_turn)
	var phase := ""
	var seq := s.profile.phase_order("allied")
	var index := seq.find(s.phase_key())
	var named := RegEx.create_from_string("("+"|".join(ACTIONS.keys())+")阶段").search(text)
	if named!=null:
		phase = ACTIONS[named.get_string(1)]
		if seq.find(phase)<index and "本回合" in text:
			return {"error":"本次行动已过指定阶段。"}
		if not next_turn and (seq.find(phase)<index or (seq.find(phase)==index and "下" in text.left(named.get_start()).right(3))):
			start += 1
	elif phase_hit!=null:
		var available := s.phase_sequence("allied")
		for step in range(1,seq.size()+1):
			var key: String = seq[(index+step)%seq.size()]
			if key in ACTIONS.values() and GameState.PHASE_BY_ID[key] in available:
				phase = key
				start = s.turn + int(index+step>=seq.size())
				break
	elif _has(text,["本阶段","这个阶段","当前阶段"]):
		phase = s.phase_key()
	if "阶段" in text and (phase not in ACTIONS.values() or phase not in seq or (phase_hit!=null and next_turn)):
		return {"error":"请写明下一阶段，或指定道路行军、炮击、移动、战斗、进击阶段。"}
	if start>int(s.scenario.get("lastTurn",14)):
		return {"error":"指定的执行时间已超出剧本期限。"}
	if phase!="" and start==s.turn and GameState.PHASE_BY_ID[phase] not in s.phase_sequence("allied"):
		return {"error":"本次行动没有指定阶段，请另选时间。"}
	var duration := duration_of(RegEx.create_from_string(NEXT_TURN).sub(text,"",true))
	if phase!="" and "本回合" in text and not _has(text,["阶段起","阶段开始"]):
		duration = 0
		span = 0
	if duration==0:
		duration = span
	var ongoing := _has(text,["阶段起","阶段开始","回合起","回合开始","直到","直至","持续到"])
	var single := phase!="" and duration==0 and not ongoing
	if duration==0 and (single or (next_turn and not ongoing)):
		duration = 1
	var label := "第%d回合" % start
	if phase!="":
		label += s.profile.phase_label(phase)+"阶段"
	return {"since":start,"start_phase":phase,"single_phase":single,"when":label,
		"duration":duration,"expires":start+duration-1 if duration else -1,
		"deferred":start>s.turn or (phase!="" and phase!=s.phase_key())}


func has_commands() -> bool:
	return not orders.is_empty() or not pending.is_empty()


func _activate(o: Dictionary) -> void:
	if not orders.has(o.fid) or (o.duration==0 and not o.tasks.any(func(t):return t.code=="stand")):
		orders[o.fid] = []
	orders[o.fid].append(o)


func _start_due(s: GameState) -> void:
	var seq := s.profile.phase_order("allied")
	for fid in pending.keys():
		var o: Dictionary = pending[fid]
		var delta := seq.find(s.phase_key())-seq.find(o.start_phase) if o.start_phase!="" else 0
		if s.turn<o.since or (s.turn==o.since and delta<0):
			continue
		pending.erase(fid)
		if s.turn>o.since or delta>0:
			notes.append(NAMES[fid]+"　错过"+o.when+"，预约未执行")
			continue
		o.deferred = false
		o.erase("replaces")
		_activate(o)
		s.log_event("参谋执行预约　"+NAMES[fid]+"　"+o.when)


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
	if code=="arnhem" and s.scenario.get("scenarioId")=="5.9":
		return {"code":code,"label":"安恒公路桥北侧桥头","points":[s.profile.ARNHEM_CITY_HEX],"marker":BRIDGES[code][0],"north":true}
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


const STAND := ["原地固守","原地待命","就地防御","就地固守","就地坚守","原地防御","坚守原地","原地坚守","坚守现有阵地","守住当前位置","固守现有阵地","守住现有阵地","固守原地","就地防守","原地防守","坚守阵地","固守阵地","保持阵地","就地待命","按兵不动","原地不动"]
const RESUME := ["继续推进","继续前进","沿原方向推进","按原计划推进","继续向前推进","恢复推进"]
const CLEAR := ["扫清","清除","肃清","扫荡","清障","歼灭","消灭当面","打掉阻击","压制当面","攻击当面","进攻当面","消灭眼前"]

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
	var breach := "突破" in line
	var sweep := breach or _has(line,CLEAR)
	var stand := _has(line,STAND)
	var resume := _has(line,RESUME)
	var inherited := {}
	var depth := 0
	if stand:
		var sequence := RegEx.create_from_string("(?:"+"|".join(CLEAR)+").*?(?:后|再|随即)[，,。 ]*(?:"+"|".join(STAND)+")")
		if (not sweep and "进攻" in line) or (sweep and not sequence.search(line)) or resume or not tasks.is_empty() or not contingency.is_empty() or _has(line,["推进","前往","抢占","夺取","占领","接应","会合"]):
			return {"error":"原地守备与其他行动请分开下令，并注明各自执行时间。"}

	if sweep:
		var label := "先突袭弱点、合击当面守军" if fid=="xxx_corps" else "清除本部两格内可见敌军"
		tasks.append({"code":"clear","label":"比较当面阵地，集中兵力打开一处缺口" if breach else label,
			"points":[],"destroy":"歼灭" in line,"breach":breach})
	if stand:
		tasks.append({"code":"stand","label":"清敌后就地固守" if sweep else "在执行时所在位置固守，不主动出击","points":[]})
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
	if (tasks.is_empty() or (sweep and codes.is_empty())) and not stand:
		var place := _map.parse(s,line,"")
		if place.has("error"):
			return place
		if place.is_empty() and resume:
			var stack: Array = orders.get(fid,[])
			for n in range(stack.size()-1,-1,-1):
				var prior: Dictionary = stack[n]
				if prior.expires>=0 and prior.expires<s.turn:
					continue
				var objectives: Array = prior.tasks.filter(func(t):return t.has("marker") or t.code=="place" or (t.code=="link" and fid=="xxx_corps"))
				if objectives.is_empty():
					continue
				if prior.hold or prior.tasks.any(func(t):return t.code=="delay"):
					return {"error":"原任务包含留守或分兵，请明确哪些部队可以离开阵地。"}
				inherited = prior
				depth = n+1
				peer = prior.peer
				for t in prior.tasks:
					if not tasks.any(func(job):return job.code==t.code):
						tasks.append(t.duplicate(true))
				break
			if not tasks.any(func(t):return t.code=="place" or t.has("marker") or t.code=="link"):
				return {"error":"%s没有可沿用的推进目标。请指定会合部队或要点，也可直接命令扫清当面之敌。" % NAMES[fid]}
		if tasks.is_empty() and place.is_empty() and contingency.is_empty():
			return {"error":"请说明%s的任务，例如原地固守、扫清当面之敌，或指明要夺取的目标。" % NAMES[fid]}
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
	var hold := stand or _has(line,["坚守","固守","守住","防守","驻守","守卫","守桥"])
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
	var result := {"fid":fid,"tasks":tasks,"posture":posture,"first":0,"hold":hold,"peer":peer,
		"duration":duration,"expires":s.turn+duration-1 if duration>0 else -1,"since":s.turn}
	if not inherited.is_empty():
		if not sweep and tasks.size()==inherited.tasks.size():
			result.first = inherited.first
			result.posture = inherited.posture
		if duration==0 and not has_timing(line):
			result = inherited.duplicate(true)
			result.tasks = tasks
			result.first = 0 if sweep else inherited.first
			result.resume_depth = depth
			result.resume_stack = orders[fid].duplicate(true)
	return result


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
	if (has_timing(text) or _has(text,STAND+RESUME+CLEAR+["突破"])) and not local.has("directives"):
		return out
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
			if order.get("resume_depth",0)!=base.get("resume_depth",0) or order.expires!=base.get("expires",order.expires):
				valid = false
			if order.get("when","")!=base.get("when","") or order.get("single_phase",false)!=base.get("single_phase",false):
				valid = false
			if order.duration != base.get("duration",duration_of(text)) or (base.get("hold",false) and not order.hold):
				valid = false
			if order.tasks.any(func(t):return t.get("breach",false))!=base.get("tasks",[]).any(func(t):return t.get("breach",false)):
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
	if starts.is_empty() and _has(text,STAND+RESUME+CLEAR+["突破"]):
		if orders.size()!=1:
			return {"error":"请点明受令编制，例如「82师原地固守」或「三十军扫清当面之敌」。"}
		text = NAMES[orders.keys()[0]]+text
		starts = _sources(text)
	if starts.is_empty():
		return {}
	if "sk-" in text or _has(text,["不要","不得","禁止","不许","撤销","取消","暂停","停止","别去","不攻"]):
		return {"error":"命令中有禁止或撤销指示。请先用撤令收回原任务，再明确各部任务。"}
	var prefix := text.left(starts[0].get_start())
	var span := duration_of(RegEx.create_from_string(NEXT_TURN).sub(prefix,"",true))
	var carry := ""
	var out := {}
	var correction := ""
	for i in starts.size():
		var hit = starts[i]
		var fid := _fid(hit.get_string())
		var line := text.substr(hit.get_end(),(starts[i+1].get_start() if i+1<starts.size() else text.length())-hit.get_end())
		line = carry+line
		carry = ""
		if i+1<starts.size():
			var tail := RegEx.create_from_string("[，,。；;]([^，,。；;]+)$").search(line)
			var marker := "^(?:从)?(?:"+NEXT_TURN+"|"+NEXT_PHASE+"|(?:下一个|下个|下一|下|本|当前|"+NEXT_TURN+")?(?:"+"|".join(ACTIONS.keys())+")阶段)(?:起|开始)?$"
			if tail and RegEx.create_from_string(marker).search(tail.get_string(1)):
				carry = tail.get_string(1)
				line = line.left(tail.get_start())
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
		var timing := {}
		var duration := duration_of(line)
		if has_timing(line) or (has_timing(prefix) and not _has(line,["本回合","当前回合","这个回合"])):
			timing = _timing(s,line if has_timing(line) else prefix+line,span)
			if timing.has("error"):
				return timing
			duration = timing.duration
		var order := _clause(s,fid,line,duration if duration > 0 else span)
		if order.has("error"):
			return order
		if not timing.is_empty():
			order.erase("resume_depth")
			order.erase("resume_stack")
		order.merge(timing,true)
		if order.get("deferred",false) and pending.has(fid):
			order.replaces = pending[fid].when
		out[fid] = order
	return {"title":"作战命令","directives":out,"correction":correction,"side":s.active_side,"turn":s.turn,"revision":s.state_revision,"phase":s.phase,"moves":[]}


## 无地名阻援只承诺本次可达的阵位，不能用当前走法代替未来战况。
func _interdict(s: GameState, raw: String) -> Array:
	if not _has(raw,["阻援","阻击增援","迟滞增援","阻击德军增援","迟滞德军增援","阻击敌军增援","迟滞敌军增援","阻击敌方增援","迟滞敌方增援"]):
		return []
	var text := RegEx.create_from_string("[，,。！!？?　 ]").sub(raw.to_lower(),"",true).trim_prefix("大肥鱼")
	var token := RegEx.create_from_string(FORMATIONS).search(text)
	var fid := ""
	if token:
		fid = _fid(token.get_string())
		text = text.erase(token.get_start(),token.get_end()-token.get_start())
	elif orders.size()==1:
		fid = orders.keys()[0]
	if not RegEx.create_from_string("^(?:本回合)?(?:请|派|抽调|抽出|分出|派出|分兵)?(?:一部|一支|少量|部分)?(?:兵力|部队|分队)?(?:去|前去|负责)?(?:阻援|(?:阻击|迟滞)(?:敌方|德军|敌军)?增援(?:部队)?)$").search(text):
		return []
	if fid=="":
		return [{"error":"请指定从哪个编制抽调部队，例如「101师抽调一部兵力迟滞德军增援」。"}]
	if s.phase!=GameState.Phase.MOVEMENT:
		return [{"error":"请在移动阶段拟定阻援方案，届时可核实哪些分队能抵达阵地。"}]
	var base: Dictionary = orders[fid].back() if orders.has(fid) else {}
	if base.get("single_phase",false) or base.get("tasks",[]).any(func(t):return t.code in ["stand","delay","repair"]):
		return [{"error":"该部已有阶段、守备、分兵或工兵任务，请先核对原令。"}]
	var ids := []
	for g in s.profile.ai_formations(s,"allied"):
		if g.id==fid:
			ids = g.unit_ids.filter(func(u):return s.is_on_map(u) and assigned_zones(s,u).is_empty())
	var focus := []
	for task in base.get("tasks",[]):
		focus.append_array(task.points)
	var available := ids.filter(func(u):return self.task(u).get("sector","")=="" and s.regular_combat_unit(u))
	if available.size()<2:
		return [{"error":"可调战斗部队不足，需给主力留下兵力。"}]
	var choices := Interdiction.propose(s,ids,available,focus)
	var plans := []
	for pick in choices:
		var o := base.duplicate(true)
		if o.is_empty():
			o = {"fid":fid,"tasks":[],"posture":"hold","first":0,"peer":"","since":s.turn}
		o.post = pick
		o.detached_only = base.is_empty()
		o.duration = 1
		o.expires = s.turn
		o.hold = base.get("hold",true)
		o.tasks.append({"code":"delay","points":[pick.point],"label":"派%s赴 %s 阻援" % [s.unit_name(pick.uid),pick.point],"situation":"pending","uid":pick.uid})
		plans.append({"title":"阻援部署","directives":{fid:o},"post_base":base.duplicate(true),"side":s.active_side,
			"phase":s.phase,"turn":s.turn,"revision":s.state_revision,"moves":[{"line":"","focus":pick.point,"path":s.move_path(pick.uid,pick.point)}]})
	return plans if not plans.is_empty() else [{"error":"未找到可达且能使可见敌军绕路的阵位，建议保留兵力。"}]


## 后续口令只修改当前栈顶，不重置原目标、已跟踪敌情或临时命令的到期时间。
func followup(s: GameState, raw: String) -> Array:
	if s.active_side!="allied" or s.profile.work_id!="it-never-snows":
		return []
	var cancel := RegEx.create_from_string("^("+FORMATIONS.replace("(?i)","")+")?(?:取消|撤销|撤回)预约[。！]?$").search(raw.to_lower().replace(" ",""))
	if cancel:
		var key := _fid(cancel.get_string(1)) if cancel.get_string(1)!="" else (str(pending.keys()[0]) if pending.size()==1 else "")
		if not pending.has(key):
			return [{"error":"请点明有预约的编制，例如「三十军取消预约」。"}]
		return [{"title":"撤销预约","cancel_pending":key,"directives":{key:pending[key].duplicate(true)},
			"side":s.active_side,"turn":s.turn,"revision":s.state_revision,"phase":s.phase,"moves":[]}]
	var posts := _interdict(s,raw)
	if not posts.is_empty():
		return posts
	if orders.is_empty() or has_timing(raw):
		return []
	var text := RegEx.create_from_string("[，,。！!？?　 ]").sub(raw.to_lower(),"",true).trim_prefix("大肥鱼")
	var match_f := RegEx.create_from_string(FORMATIONS).search(text)
	var fid := ""
	if match_f!=null:
		fid = _fid(match_f.get_string())
		text = text.erase(match_f.get_start(),match_f.get_end()-match_f.get_start())
	elif orders.size()==1:
		fid = str(orders.keys()[0])
	var modes := []
	var extra := ""
	# 允许用自然语言提问。研判不替换当前作战目标。
	if text.begins_with("请研判") or text.begins_with("帮我分析") or text.begins_with("分析一下"):
		text = "比较方案"
	match text:
		"比较方案","比较两案","有什么方案","现在怎么办","有什么建议","现在战况怎么样","战况怎么样","请拟案":
			modes = ["press","secure"]
		"改为急进","改为快速推进","全速推进","加快推进","给我一个更激进的方案","主力继续北上","改为全力推进":
			modes = ["press"]
		"改为稳进","改为稳步推进","求稳","稳一点","稳步推进":
			modes = ["secure"]
		"另外保障补给线","追加护路","优先保障补给线","优先保住补给线","先保补给":
			extra = "supply"
			modes = ["secure"]
		"追加扫清当面之敌","先扫清当面之敌","先清除当面之敌":
			extra = "clear"
		_:
			if text.begins_with("追加") or text.begins_with("改为") or text.begins_with("另外"):
				return [{"error":"请单独说明调整内容，可用「三十军改为稳步推进」或「三十军追加护路」。"}]
			return []
	if not orders.has(fid):
		return [{"error":"请点明一支已有任务的部队，例如「三十军比较方案」。"}]
	var original: Dictionary = orders[fid].back()
	if original.has("post"):
		return [{"error":"阻援分队已派出，调整部署前请核对其阵位。"}]
	if original.tasks.any(func(t):return t.code=="stand") and extra=="clear":
		return []
	if original.tasks.any(func(t):return t.code=="stand"):
		return [{"error":"当前命令要求就地固守。如需转移，请下达新任务或明确继续推进。"}]
	if original.expires>=0 and s.turn>original.expires:
		return [{"error":"原令已到期，请重新下令。"}]
	if extra=="clear" and fid!="" and fid!="xxx_corps":
		return []
	if extra!="" and fid!="xxx_corps":
		return [{"error":"护路和正面清障请指派给第30军。"}]
	if original.hold and "press" in modes:
		if modes.size()==1:
			return [{"error":"原令要求固守，请先明确新的守备安排。"}]
		modes = ["hold"]
	if modes.is_empty():
		modes = [original.posture]
	var plans := []
	var comparisons := []
	for style in modes:
		var o := original.duplicate(true)
		o.posture = style
		if extra!="":
			var n: int = o.tasks.find_custom(func(t):return t.code==extra)
			if n<0:
				n = o.tasks.size()
				o.tasks.append({"code":extra,"label":"打通补给线" if extra=="supply" else "先突袭弱点、合击当面守军",
					"points":[],"situation":"pending","destroy":false})
			o.first = n
		var trial = get_script().new()
		trial.orders = {fid:[o.duplicate(true)]}
		trial.refresh(s)
		if not trial._current.has(fid):
			return [{"error":"该任务已达成，请查看进展后再下令。"}]
		var info: Dictionary = trial._current[fid]
		var covered := {}
		var stats := {"posture":style,"screen":0,"clear":0,"uncovered":0}
		for job in trial._own.values():
			if job.get("sector")=="road":
				covered[job.primary[0]] = true
				stats["screen" if job.line.is_empty() else "clear"] += 1
		stats.uncovered = info.route.size()-covered.size()
		comparisons.append(stats)
		for t in o.tasks:
			if t.code=="supply":
				t.situation = "held" if info.supplied else "threat"
			elif t.code=="clear":
				t.situation = "held" if info.line.is_empty() else "threat"
			elif t.has("marker") or t.code=="repair":
				var bridge := s.bridge_by_id(t.get("marker",t.get("bridge","")))
				if bridge.get("status")=="blown" and not _rebuilt(s,bridge):
					t.situation = "destroyed"
				else:
					t.situation = "held" if t.points.all(func(h):return s.control_of(h)=="allied") else "pending"
		var report := "护路监视%d支，清障%d支，尚有%d处未派兵。" % [stats.screen,stats.clear,stats.uncovered]
		if info.route.is_empty():
			report = "暂无护路分兵。" if info.supplied else "未能确定可恢复的通路。"
		var trade := "主力优先赶路，后方可能需要增援。" if style=="press" else "谨慎接敌，先头可能放慢。"
		if style=="hold":
			trade = "维持原守备任务。"
		plans.append({"title":STYLES[style],"directives":{fid:o},"side":s.active_side,"turn":s.turn,
			"phase":s.phase,"revision":s.state_revision,"moves":[],"base_order":original.duplicate(true),
			"summary":report+trade,"alternatives":comparisons,"contacts":info.line.size()})
	return plans


static func describe(plan: Dictionary) -> String:
	var lines := []
	if plan.get("correction","") != "":
		lines.append(plan.correction)
	for o in plan.directives.values():
		var labels: Array = o.tasks.map(func(t):return t.label)
		var first = labels.pop_at(priority_index(o,o.first))
		labels.push_front(first)
		var term := "限本回合" if o.duration == 1 else ("限%d回合" % o.duration if o.duration else ("持续固守" if o.hold and o.peer=="" else "达成即止"))
		if (plan.has("base_order") or o.has("resume_depth")) and o.expires>=0:
			term = "原期限不变，余%d回合" % (o.expires-plan.turn+1)
		if o.has("resume_depth"):
			term = "沿用原目标 · "+term
		if o.get("single_phase",false):
			term = "仅"+o.when
		elif o.get("deferred",false):
			term = o.when+("执行" if o.duration==1 else "起，"+term)
		if o.get("deferred",false) and o.has("replaces"):
			term += "（替换原预约 "+o.replaces+"）"
		lines.append("%s · %s · %s\n%s" % [NAMES[o.fid],term,STYLES[o.posture],"、".join(labels)])
		if o.has("post"):
			lines.append(o.post.reason+"。"+("其余部队由您指挥。" if o.detached_only else "主力继续原任务。"))
	return "\n".join(lines)


static func priority_index(o: Dictionary, proposed: int) -> int:
	# 不能让研判把“向城推进”排到“先扫清当面之敌”之前。
	if o.tasks[proposed].code in ["place","repair","stand"]:
		var first := (o.tasks as Array).find_custom(func(t):return t.code=="clear")
		if first >= 0:
			return first
	return proposed


static func _arriving(s: GameState, fid: String) -> int:
	var incoming := {}
	for batch in s.due_reinforcements:
		if batch.get("side")!="allied" or batch.get("done",false) or batch.get("optional",false) or int(batch.get("turn",0))!=s.turn+1:
			continue
		for row in batch.get("units",[]):
			var uid := str(row.get("unitId",""))
			if not s.unit_defs.has(uid) or s.unit_state.has(uid):
				continue
			var div := str(s.unit_def(uid).get("division","")).trim_prefix("attached to ")
			var group := "xxx_corps"
			for key in DIVISIONS:
				if div==DIVISIONS[key]:
					group = key
			if group==fid:
				incoming[uid] = true
	return incoming.size()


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
		if plan.has("base_order"):
			var item: Dictionary = out.back()
			item.duration = maxi(0,o.expires-s.turn+1) if o.expires>=0 else 0
			item.review = {"current":plan.base_order.posture,"options":plan.alternatives.duplicate(true),
				"contacts":plan.contacts,"damaged":ids.filter(func(u):return s.is_step_lost(u)).size(),
				"original":plan.base_order.tasks.map(func(t):return t.code)}
			item.review.incoming = _arriving(s,o.fid)
			var attack := 0.0
			for u in ids:
				if s.regular_combat_unit(u) and s.profile.unit_may_attack(s,u) and not s.unit_state[u].get("attacked",false):
					attack += s.effective_attack(u)
			item.review.attack = attack
			for t in o.tasks:
				if t.code=="place" and RegEx.create_from_string("^[a-zA-Z0-9 .'-]{1,48}$").search(t.place.name):
					item.review.place = t.place.name
	return out


func install(s: GameState, plan: Dictionary) -> bool:
	if plan.side != s.active_side or plan.turn != s.turn or plan.revision != s.state_revision or plan.phase != s.phase:
		return false
	if plan.has("cancel_pending"):
		var key: String = plan.cancel_pending
		if pending.get(key)!=plan.directives.get(key) or not pending.has(key):
			return false
		pending.erase(key)
		s.log_event("参谋撤销预约　"+NAMES[key])
		return true
	for op in plan.directives.values():
		if plan.has("post_base"):
			var active: Dictionary = orders[op.fid].back() if orders.has(op.fid) else {}
			if active!=plan.post_base or not s.is_on_map(op.post.uid) or not s.reachable(op.post.uid).has(op.post.point):
				return false
		if op.has("resume_stack") and orders.get(op.fid,[])!=op.resume_stack:
			return false
	for fid in plan.directives:
		var o: Dictionary = plan.directives[fid].duplicate(true)
		o.erase("watch")
		o.first = priority_index(o,o.first)
		if plan.has("base_order"):
			if not orders.has(fid) or orders[fid].back()!=plan.base_order:
				return false
			orders[fid][-1] = o
			continue
		if o.has("resume_depth"):
			o.erase("resume_stack")
			orders[fid].resize(o.resume_depth-1)
			o.erase("resume_depth")
			orders[fid].append(o)
		elif o.get("deferred",false):
			pending[fid] = o
		else:
			_activate(o)
	# 仅记录已批准的结构化目标，不把聊天原文或 API 信息写入战报。
	s.log_event("参谋受令　" + describe(plan).replace("\n"," / "))
	_sig = []
	return true


func remove(fid: String) -> void:
	orders.erase(fid)
	pending.erase(fid)
	_current.erase(fid)
	for u in _own.keys():
		if _own[u].fid == fid:
			_own.erase(u)
	_sig = []


func clear() -> void:
	orders.clear()
	pending.clear()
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
	var all_ids := ids
	if o.has("post") and not o.detached_only:
		ids = ids.filter(func(u):return u!=o.post.uid)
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
			"stand":
				done = not ids.is_empty() and line.is_empty()
				if done:
					task.holding = true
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
				if front!="" and not supplied and not task.get("cut_reported",false) and (o.expires<0 or s.turn<=o.expires):
					_alerts.append("第30军先头补给未通，可在参谋室输入“三十军比较方案”。")
				task.cut_reported = not supplied and front!=""
				done = supplied
			"clear":
				var advancing: bool = o.tasks.any(func(t):return t.code in ["link","place"] or t.has("marker"))
				var local_front: bool = o.fid!="xxx_corps"
				var contact_ids := ids.filter(func(u):return assigned_zones(s,u).is_empty()) if local_front else ids
				if not o.tasks.any(func(t):return t.get("holding",false)):
					line = Assault.contact(s,contact_ids,task,advancing and not task.get("breach",false),local_front)
				var contacted := not line.is_empty()
				if task.get("breach",false) and contacted:
					var stamp := [s.turn,s.phase]
					if task.get("stamp",[])!=stamp or task.get("focus","") not in line:
						task.stamp = stamp
						task.focus = Assault.choose_breach(s,contact_ids,line)
					if task.focus!="":
						line = [task.focus]
						task.marked = {}
						for enemy in s.visible_defenders(task.focus,"allied"):
							task.marked[enemy] = task.focus
						alerts.append("主攻 "+task.focus)
					else:
						alerts.append("暂未找到可集结兵力的突破口")
						line = []
				if advancing:
					if task.get("vanguard_turn",0) != s.turn:
						task.vanguard_turn = s.turn
						task.vanguard = {}
					vanguard = task.vanguard
				todo = line
				done = not ids.is_empty() and line.is_empty()
				if task.get("breach",false):
					if not line.is_empty():
						task.selected = true
					elif contacted or not task.get("selected",false):
						done = false
						if not contacted:
							task.erase("marked")
							task.erase("search")
							alerts.append("尚未接敌，等待发现突破口")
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
				if task.has("uid"):
					done = s.is_on_map(task.uid) and s.unit_state[task.uid].hex==points[0]
					if not s.is_on_map(task.uid):
						alerts.append("阻援分队已离场，未另调兵力")
				else:
					delay = points
					done = points.any(func(h):return ids.any(func(u):return s.unit_state[u].hex == h))
			"place":
				task.place.ids = ids
				todo = Objective.pending(s,task.place)
				done = todo.is_empty()
			_:
				var site := s.bridge_by_id(task.marker)
				var broken: bool = not task.get("north",false) and site.get("status","") == "blown" and not _rebuilt(s,site)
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
	var finished: bool = missing.is_empty() and not o.has("post") and not (o.hold and o.peer == "")
	var time_label := "余%d回合" % (o.expires-s.turn+1) if o.expires>=s.turn else ("固守待援" if o.hold and o.peer!="" else "持续执行")
	if o.get("single_phase",false):
		time_label = "仅限"+o.when
	return {"fid":o.fid,"posture":o.posture,"ids":all_ids,"targets":open,"primary":primary,"guards":guards,"line":line,"delay":delay,"repair":repair,
		"vanguard":vanguard,"advance":o.tasks.any(func(t):return t.code=="clear" and t.has("vanguard")),
		"breach":o.tasks.any(func(t):return t.get("breach",false)),
		"blocked":blocked,"hold":o.hold,"done":finished,"supplied":supplied,"route":route,
		"secured":missing.is_empty() and o.hold and o.expires<0 and not o.get("single_phase",false),
		"report":"%s · %s\n%s%s" % [NAMES[o.fid], "待入场" if ids.is_empty() else time_label,
			"已达成 " + "、".join(held) + "　" if not held.is_empty() else "",
			"、".join(missing+alerts) if not missing.is_empty() or not alerts.is_empty() else ("继续固守" if not finished else "任务完成")]}


func refresh(s: GameState) -> void:
	if not has_commands() or s.active_side != "allied" or s.profile.work_id != "it-never-snows":
		return
	var sig := [s.turn,s.phase,s.state_revision]
	if sig == _sig:
		return
	_sig = sig
	_start_due(s)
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
			if o.get("single_phase",false) and o.start_phase!=s.phase_key():
				expired = true
			var info := {} if expired else _assess(s,o,groups.get(fid,[]))
			if expired or info.done:
				var result := "限时任务结束" if o.has("post") or (o.hold and o.peer=="") else "命令到期，未达成"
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


## 5.9 只守北端。桥头和相邻北岸各留一支，避免追击掏空阵地。
func _north_guard(s: GameState, info: Dictionary, ready: Array) -> void:
	var anchor: String = s.profile.ARNHEM_CITY_HEX
	var ring := Array(HexGrid.neighbors(anchor)).filter(func(h):return Objective._inside(s,h) and s.profile.hex_north_of_rhine(h) and not s.is_exit_hex(h) and not s.is_full_hex_water(h))
	var posts := [anchor]
	var choices := ready.filter(func(u):return s.regular_combat_unit(u) and not s.is_artillery(u))
	var pair := ""
	var best := INF
	for n in ring:
		if not s.enemy_units_at(n,"allied").is_empty():
			continue
		if not s.hex_units_side(n,"allied").is_empty():
			pair = n
			break
		for u in choices:
			var d := HexGrid.distance(s.unit_state[u].hex,n)
			if d<best and s.stack_room_at(n,"allied")>0:
				best = d
				pair = n
	if pair!="":
		posts.append(pair)
	for h in posts:
		if choices.is_empty() or not s.enemy_units_at(h,"allied").is_empty():
			continue
		var onsite := choices.filter(func(u):return s.unit_state[u].hex==h)
		if onsite.is_empty() and not s.hex_units_side(h,"allied").is_empty():
			continue
		var pool := choices.filter(func(u):return s.unit_state[u].hex not in posts and s.unit_state[u].hex not in info.guards) if onsite.is_empty() else onsite
		if pool.is_empty():
			continue
		pool.sort_custom(func(a,b):return HexGrid.distance(s.unit_state[a].hex,h)<HexGrid.distance(s.unit_state[b].hex,h))
		var uid: String = pool[0]
		var guard := info.duplicate()
		guard.sector = "bridge_guard"
		guard.line = []
		guard.advance = false
		guard.targets = [h]
		guard.guards = [h]
		guard.primary = [h]
		_own[uid] = guard
		ready.erase(uid)
		choices.erase(uid)
	info.report += "。守北桥头 "+anchor+("，相邻支撑点 "+pair if pair!="" else "，邻格受阻")
	if not s.hex_units_side(anchor,"allied").is_empty() and info.line.is_empty():
		info.defensive = true
		info.fire_cover = posts.duplicate()
		info.fire_cover.append_array(info.guards)


func _assign(s: GameState, o: Dictionary, info: Dictionary) -> void:
	if o.tasks.any(func(t):return t.code=="stand" and t.get("holding",false)):
		info.stationary = true
		for u in info.ids:
			_own[u] = info
		return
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
	if o.has("post"):
		var pick: Dictionary = o.post
		if pick.uid in ready:
			ready.erase(pick.uid)
			var sent := info.duplicate()
			sent.sector = "interdict"
			sent.line = []
			sent.advance = false
			sent.vanguard = {}
			sent.targets = [pick.point]
			sent.guards = [pick.point]
			sent.primary = [pick.point]
			sent.hold = true
			_own[pick.uid] = sent
		if o.detached_only:
			return
	if o.hold and o.tasks.any(func(t):return t.get("north",false)):
		_north_guard(s,info,ready)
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
	if not pending.is_empty():
		lines.append("待执行\n"+describe({"directives":pending})+"\n可输入「"+NAMES[pending.keys()[0]].trim_prefix("英军")+"取消预约」")
	for info in _current.values():
		lines.append(info.report)
	return "\n".join(lines)


func task(uid: String) -> Dictionary:
	return _own.get(uid,{})


## 先守已取得的关键地，再按距离、主攻次序和各路拥挤程度分派其余兵力。
static func target(s: GameState, uid: String, info: Dictionary, occupied: Dictionary) -> String:
	var start: String = s.unit_state[uid].hex
	if start in info.guards and (info.get("sector","") in ["engineering","bridge_guard"] or int(occupied.get(start,0)) <= 1):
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
		if not s.enemy_units_at(h,s.unit_side(uid)).is_empty():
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
		if info.get("defensive",false) and info.fire_cover.any(func(p):return HexGrid.distance(h,p)<=1):
			return 4.0
		if info.vanguard.has(h):
			return 5.0
		if h in info.primary:
			return 4.0
		if h in info.targets or h in info.guards:
			return 3.0
		if info.targets.any(func(t):return HexGrid.distance(t,h)<=1):
			return 1.5
	return 0.0
