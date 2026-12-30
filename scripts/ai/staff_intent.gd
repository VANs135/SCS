extends RefCounted

## 模型只能提议任务。目标格、时限、接防记录和受令单位全部留在本地。
const Goal = preload("res://scripts/ai/staff_goal.gd")
const Mission = preload("res://scripts/ai/staff_mission.gd")
const Objective = preload("res://scripts/ai/staff_objective.gd")
const Desk = preload("res://scripts/ai/ai_command_desk.gd")
const Supply = preload("res://scripts/ai/ai_front_supply.gd")
const Field=preload("res://scripts/ai/staff_field_order.gd")
const Strategy=preload("res://scripts/ai/staff_strategy.gd")
const ACTIONS := ["capture","reach","clear","continue","clarify","push"]
const EVIDENCE := {
	"scout":"侦察|侦查|探明|摸清|探探|摸底",
	"air":"空袭|空中打击|空中支援|轰炸|飞机",
	"armor":"装甲.{0,9}突袭|坦克.{0,9}突袭",
	"breakthrough":"突破|撕开|打穿",
	"line":"守线|维持战线|保持战线|稳住战线|巩固战线",
	"clear":"扫清|肃清|清除当面|清掉当面",
	"hold":"坚守|固守|守住|留守|守到|守至",
	"relief":"接防|换防|接替",
	"road":"护路|守路|看住公路|守住公路|保护公路|掩护公路|守住路口|保护补给线|守住交通线",
	"gap":"堵.{0,4}缺口|补.{0,4}缺口|填.{0,4}缺口|堵住口子|堵住漏洞|补上空档"
}
const NEXT := "继续|原令|照旧|原计划|按原|接着|照原|原目标|照常|不变"
const CAPTURE := "占|夺|拿下|打下|攻下|攻取|控制|收复|啃下|吃下|拿到手|拿到手里|拿回来|归我|插上|拿到|攻克|夺回|拔掉"
const REACH := "推进|赶往|开往|靠近|抵达|赶到|进抵|进军|到达|前往|挺进|往.{1,30}走"
const UNSAFE := "不(?!变)|别(?!的方向)|禁止|严禁|切勿|取消|撤销|撤令|停止|暂停|停下|撤退|后撤|放弃|只让|仅限|仅由|除了|除非|如果|一旦|若|否则|下回合|下一|下个|下阶段|第.{1,3}回合|待命|选中|这支|该部|这个师|这部|全师|全旅|sk-"
const SCOPED := "(?i)第?[零一二两三四五六七八九十百〇0-9]+(?:装甲|步兵|空降|坦克|伞兵)?(?:军|师|旅|团|营|连)|集团军|波兰旅|[a-zA-Z]+军|(?:空降|装甲|步兵|坦克|伞兵)(?:师|旅|团|营|连)|(?:第|该|这个|那个)(?:军|师|旅|团|营|连)|[0-9].{0,12}(?:div|rgt|bde|corps|pz)"
const LABELS := {"scout":"侦察","air":"空袭","armor":"装甲突袭","breakthrough":"另向突破","line":"步兵守线","clear":"清障","hold":"坚守","relief":"等候接防","road":"护路","gap":"补缺"}
const CHECK := "原令中的目标、受令范围、时限或限制还不明确，请分开说明。"


static func _has(pattern: String, text: String) -> bool:
	return RegEx.create_from_string(pattern).search(text)!=null


static func valid(data: Dictionary) -> bool:
	if data.size()!=4 or data.get("action") not in ACTIONS or not data.get("target") is String \
			or not data.get("limit") is String or not data.get("tasks") is Array:
		return false
	if data.target.length()>64 or data.limit.length()>16 or data.tasks.size()>EVIDENCE.size() \
			or _has("(?i)sk-|https?:|[<>\\x00-\\x1f]",data.target+data.limit):
		return false
	for t in data.tasks:
		if not t is String or (not EVIDENCE.has(t) and t not in ["north","south"]) or data.tasks.count(t)!=1:
			return false
	return true


static func summary(paused: Goal) -> String:
	if paused==null:
		return ""
	var limit := "达成为止"
	if paused.until_phase:
		limit = "限当前阶段"
	elif paused.expires>=0:
		limit = "剩余%d次己方行动，含当前行动"%(paused.expires-paused._turn+1)
	if paused.mission.spec.has("axes"):
		return Mission.Axes.describe(paused.mission.spec.axes).replace("\n","；")+"·"+limit
	var labels := []
	if paused.mission.spec.has("wing"):
		labels.append("南翼留守" if paused.mission.spec.wing.side=="south" else "北翼留守")
	if paused.mission.spec.has("push"):labels.append("主力前压")
	if paused.mission.spec.has("priority"):labels.append(Strategy.LABELS[paused.mission.spec.priority])
	for t in paused.mission.spec.tasks:
		if LABELS.has(t):
			labels.append(LABELS[t])
	return "全军·"+paused.title+"·"+limit+("·"+"、".join(labels) if not labels.is_empty() else "")


static func _tasks(text: String) -> Array:
	var result := []
	for k in EVIDENCE:
		if _has(EVIDENCE[k],text):
			result.append(k)
	if "road" in result and not _has("坚守|固守|留守|守到|守至|守住(?!公路|交通线|路口)",text):
		result.erase("hold")
	return result


## 暂停不续期，不把对话历史或未批准草案当成原令。
static func _resume(s: GameState, paused: Goal, added: Array) -> Dictionary:
	if paused==null or paused.side!=s.active_side or paused.mission==null or paused.job.is_empty() \
			or paused._turn!=s.turn or (paused.until_phase and paused.started_phase!=s.phase_key()) \
			or (paused.expires>=0 and paused.expires<s.turn):
		return {"error":"没有可续行的全军原令。请重新指定主目标。"}
	if paused.mission.spec.has("axes"):
		return {"error":"调整分进任务时，请重新列明各部目标。"}
	var spec := paused.mission.spec.duplicate(true)
	for task in added:
		if task not in ["road","gap","line","breakthrough"]:
			return {"error":"这次调整涉及主攻任务，请单独重拟目标。"}
		if task not in spec.tasks:
			spec.tasks.append(task)
	var plan := Mission.build(s,paused.job.duplicate(true),"",spec.tasks,spec.contacts)
	plan.expires = paused.expires
	plan.phase_only = paused.until_phase
	plan.timing = "沿用原限" if plan.expires>=0 or plan.phase_only else ""
	plan.resume = paused
	for key in ["post","wing","push","flank_post","pin_post","priority"]:
		if spec.has(key):plan.intent[key]=spec[key]
	return plan


## 分进令续令仅取玩家当前暂停的已批准计划，不使用聊天记录或尚未获准的草案。
static func amend_axes(s: GameState, raw: String, paused: Goal) -> Dictionary:
	var text:=Mission.Axes.Language.strip_intro(Mission.Axes.Language.clean(raw),"")
	var keep:="(?:其余|其他|其它|剩下的)(?:各部|部队|人|方向)?(?:都|仍然|还是)?(?:照旧|不变|按原令|继续原任务|按原计划|照原计划)"
	var resume:=_has("^(?:主力|全军|各部|大家)?(?:继续|照旧|按原令|按原计划|照原计划|接着)(?:推进|前进|行动|执行|执行原令)?$",text)
	var change:=_has("改去|改往|改向|改为|改让|改成|改攻|转向|"+keep,text)
	if not change and not resume:return {}
	if paused==null or paused.mission==null or not paused.mission.spec.has("axes"):
		return {"error":"没有已暂停的分进令，请写明受令部队和新目标。"} if change and _has(keep,text) else {}
	if paused.side!=s.active_side or paused._turn!=s.turn or (paused.until_phase and paused.started_phase!=s.phase_key()) \
			or (paused.expires>=0 and paused.expires<s.turn):
		return {"error":"原令已过期，请重新部署。"}
	var axes: Array=paused.mission.spec.axes.duplicate(true)
	var job:=paused.job.duplicate(true)
	if change:
		var delta:=RegEx.create_from_string("^(?:"+keep+")，?|，?(?:"+keep+")$").sub(text,"",true)
		if _has("回合|阶段|期限|不|别|暂停|撤|取消|禁止|等待|一部|如果|否则|待命",delta):
			return {"error":"调整方向时保留原令期限和编制，附加条件请另行指示。"}
		var target:=RegEx.create_from_string("^(?:他们|这支部队|该部|这一路)?(?:改去|改往|改向|改攻|改为|改成|转向)").search(delta)
		if target:
			if axes.size()!=1 or axes[0].groups.size()!=1:
				return {"error":"原令有多支部队，请指明哪一路要改向。"}
			delta=Mission.Axes.Roster.label(axes[0].groups[0])+delta.substr(target.get_start()).trim_prefix("他们").trim_prefix("这支部队").trim_prefix("该部").trim_prefix("这一路")
		delta=delta.replace("改让","让").replace("改攻","夺取").replace("改为","").replace("改成","")
		if _has("改去|改往|改向|转向",delta):
			var mode:="向" if _has(Mission.Axes.REACH+"|"+Mission.Axes.CAPTURE+"|"+Mission.Axes.RELIEVE,delta) else "挺进"
			delta=RegEx.create_from_string("改去|改往|改向|转向").sub(delta,mode)
		var replacement:=Mission.Axes.parse(s,delta,Mission.WHEN)
		if replacement.has("error"):return replacement
		if replacement.axes.size()!=1 or replacement.axes[0].inferred or replacement.axes[0].get("category",false):
			return {"error":"一次请点明原令中的一路编制，其他方向将沿用原令。"}
		var adjusted: Dictionary=replacement.axes[0]
		var index:=axes.find_custom(func(a):return a.groups.size()==adjusted.groups.size() and a.groups.all(func(k):return k in adjusted.groups))
		if index<0:return {"error":"请写出原来同一路的完整编制，避免拆散协同部队。"}
		var was: Dictionary=axes[index]
		if was.has("follow") or was.get("reduce",false):
			return {"error":"该方向还有接替或歼击任务，请完整重拟，以免丢失原令。"}
		if not adjusted.ids.all(func(u):return u in was.ids):
			return {"error":"该编制有新增部队，请重新核对授权范围。"}
		adjusted.ids=was.ids.duplicate()
		adjusted.groups=was.groups.duplicate()
		if was.get("supply_first",false):adjusted.supply_first=true
		axes[index]=adjusted
		job.points=[]
		for a in axes:
			job.points.append_array(a.points)
			if a.has("follow"):job.points.append_array(a.follow.points)
	if not Mission.Axes.valid_assignment(s,job,axes):
		return {"error":"原令的编制或目标已变化，请重新拟令。"}
	var plan:=Mission.build(s,job,"",["axes"],[])
	plan.intent.axes=axes
	plan.title="分进令 · %d 项任务"%axes.size()
	plan.expires=paused.expires
	plan.phase_only=paused.until_phase
	plan.timing="沿用原限"
	if change:
		plan.amended=true
	else:
		plan.resume=paused
	return plan


static func field_order(raw: String,paused: Goal) -> Dictionary:
	var request:=Field.read(raw,Mission.WHEN)
	if request.has("tasks") and paused!=null and request.tasks.is_empty():return {}
	return request


static func _field_plan(s: GameState, request: Dictionary, paused: Goal) -> Dictionary:
	if request.has("error"):return request
	if s.phase not in [GameState.Phase.MOVEMENT,GameState.Phase.EXPLOITATION]:
		return {"error":"请在移动或进击时确认主力方向。"}
	var tasks: Array=request.tasks
	var plan:={}
	if paused!=null:
		if request.limit!="" or paused.mission==null or paused.mission.spec.has("axes") or paused.job.get("verb") not in ["夺取","抵达"]:
			return {"error":"原令无法直接沿用，请点明主力目标和期限。"}
		plan=_resume(s,paused,[])
		if plan.has("error"):return plan
	var desk:=Desk.new()
	var v:=desk.battlefield_snapshot(s)
	var guard: Dictionary=plan.get("intent",{}).get("wing",{})
	if "south" in tasks or "north" in tasks:
		var side:="south" if "south" in tasks else "north"
		if not guard.is_empty() and guard.side!=side:return {"error":"原有留守方向不同，请先确认换防。"}
		if guard.is_empty():guard=Field.wing(s,v,side)
		if guard.is_empty():return {"error":"当前部署无法区分两翼，请点名留守部队。"}
	if paused==null:
		var push:=Field.direction(s,desk,v,guard)
		if push.is_empty():
			return {"error":"未找到可安全前出的主攻方向，请指定要点或原地待命。"}
		var job:={"name":push.label+"方向","verb":"抵达","points":[push.hex],"side":s.active_side,"ids":[],"site":{}}
		plan=Mission.build(s,job,request.limit if request.limit!="" else "本回合",["target"],[])
		plan.intent.push=push
	if not guard.is_empty():
		if plan.goal.points.all(func(h):return not Field.outside(s,guard.side,guard.edge,h)):
			return {"error":"主目标落在留守一翼，请明确是否调动该翼。"}
		plan.intent.wing=guard
	if "road" in tasks:
		var old: Dictionary=plan.intent.get("post",{})
		if not old.is_empty() and old.role!="road":return {"error":"分遣队已有补缺任务，请确认是否改派。"}
		if old.is_empty():
			var lead: String=plan.intent.get("push",{}).get("lead","")
			var held: Array=guard.get("ids",[]).duplicate()
			if paused!=null:held.append_array(paused.mission.guards)
			var post:={}
			var probe:=Field.scout(v,held)
			var targets: Array=plan.goal.points.duplicate()
			var weights: Dictionary=desk._planner.goal_weights()
			targets.sort_custom(func(a,b):return weights.get(a,0)>weights.get(b,0))
			for target in targets.slice(0,6):
				var first:=lead
				if first=="" or not s.is_on_map(first) or first in held:
					first=probe._lead(s,v,target,"advance")
				if first=="":continue
				post=_post(s,[target],"road",v,held+[first],s.unit_state[first].hex)
				if not post.is_empty() and post.hex not in targets:break
				post={}
			if post.is_empty():return {"error":"先头后方没有合适的路口或可用守军，请另行指定护路任务。"}
			plan.intent.post=post
			if "road" not in plan.intent.tasks:plan.intent.tasks.append("road")
	if not Field.valid(s,plan.intent):return {"error":"分遣队与留守范围冲突，请重新指定。"}
	return plan


## 短续令无需联网。使用窄语法，无法核对的部分保留给玩家确认。
static func local(s: GameState, raw: String, paused: Goal) -> Dictionary:
	var request:=Strategy.extract(raw)
	if request.has("error"):return request
	if not request.is_empty():
		var base:=_local(s,request.text,paused)
		if base.is_empty():base=Goal.draft(s,request.text)
		return Strategy.attach(base,request)
	return _local(s,raw,paused)


static func _local(s: GameState, raw: String, paused: Goal) -> Dictionary:
	var field:=field_order(raw,paused)
	if not field.is_empty():return _field_plan(s,field,paused)
	var axes:=amend_axes(s,raw,paused)
	if not axes.is_empty():return axes
	var text := raw.replace(" ","").trim_suffix("。").trim_prefix("大肥鱼").trim_prefix("，")
	if not _has("^(?:主力|全军)?(?:继续|按原令|照旧|照原计划|接着|原目标不变)",text):
		return {}
	if not _has("^(?:主力|全军)?(?:继续|按原令|照旧|照原计划|接着|原目标不变)(?:推进|进攻|执行|前进)?(?:[，,；;]?(?:另|再)?(?:抽调|抽|派出|派|留|分出|留出)?(?:一部|一支部队|一支|部分兵力)?(?:回去|去|负责)?(?:"+EVIDENCE.gap+"|"+EVIDENCE.road+"|"+EVIDENCE.line+"))?$",text):
		return {"error":"请明确主力是否按原令行动，以及分遣部队的任务。"}
	return compile_order(s,raw,{"action":"continue","target":"","tasks":_tasks(text),"limit":""},paused)


static func compile_order(s: GameState, source: String, data: Dictionary, paused: Goal) -> Dictionary:
	if not valid(data) or data.action=="clarify":
		return {"error":CHECK}
	var request:=Strategy.extract(source)
	if request.has("error"):return request
	if not request.is_empty():return Strategy.attach(_compile(s,request.text,data,paused),request)
	return _compile(s,source,data,paused)


static func _compile(s: GameState, source: String, data: Dictionary, paused: Goal) -> Dictionary:
	var field:=field_order(source,paused)
	if not field.is_empty() or data.action=="push":
		if not field.has("tasks") or data.action!=("push" if paused==null else "continue") or data.target!="" \
				or field.limit!=data.limit or field.tasks.size()!=data.tasks.size() or not field.tasks.all(func(t):return t in data.tasks):
			return {"error":"拟令与主力方向、侧翼或护路要求不一致，请核对原令。"}
		return _field_plan(s,field,paused)
	var raw := source.strip_edges().replace(" ","").replace("　","")
	if raw=="" or raw.length()>480 or _has(UNSAFE,raw.to_lower()) or _has(SCOPED,raw):
		return {"error":CHECK}
	var times := RegEx.create_from_string(Mission.WHEN).search_all(raw)
	var limit := "" if times.is_empty() else str(times[0].get_string())
	if times.size()>1 or limit!=data.limit or _has("回合|阶段|明天|以后",raw.replace(limit,"")):
		return {"error":"请核对行动期限，预约或多个时限请分开下达。"}
	var tasks := _tasks(raw)
	if tasks.size()!=data.tasks.size() or not tasks.all(func(t):return t in data.tasks):
		return {"error":"拟令增减了原令中的协同任务，请重新拟案。"}
	# 模型不能颠倒原文中的准备顺序，或把进攻后的清障挪到进攻前。
	var last := -1
	for task in ["scout","air","armor"]:
		if task not in tasks:
			continue
		var offset := RegEx.create_from_string(EVIDENCE[task]).search(raw).get_start()
		if offset<last:
			return {"error":"行动先后与可执行的火力准备顺序不符，请分别下令。"}
		last = offset
	if "breakthrough" in tasks and not _has("装甲|坦克",raw):
		return {"error":"请明确是否派装甲部队另向突破。"}
	if "gap" in tasks and "road" in tasks:
		return {"error":"请指定分遣队优先护路还是补缺。"}
	var plan := {}
	if data.action=="continue":
		if data.target!="" or not _has(NEXT,raw) or limit!="" or _has(CAPTURE+"|改为|转向|改守|改攻|转攻",raw.replace("守住公路","").replace("守住路口","")):
			return {"error":CHECK}
		var named := Objective.new().parse(s,"夺取"+source,"")
		if not named.has("error") or _has("[0-9]+[.][0-9]+",raw):
			return {"error":"续令含地点，请另拟完整目标。"}
		plan = _resume(s,paused,tasks)
	elif data.action=="clear":
		if data.target!="" or tasks!=["clear"] or not _has("当面|正面|前方",raw) or _has(CAPTURE+"|"+REACH,raw) \
				or not Objective.new().parse(s,"夺取"+source,"").has("error") or _has("[0-9]+[.][0-9]+",raw):
			return {"error":CHECK}
		plan = Goal.draft(s,limit+"扫清当面之敌")
	else:
		var place: String = data.target.strip_edges()
		if place=="" or not place in source or _has(NEXT,raw):
			return {"error":CHECK}
		var capture: bool = data.action=="capture"
		if not _has(CAPTURE if capture else REACH,raw):
			return {"error":CHECK}
		if not capture and _has(CAPTURE,raw):
			return {"error":CHECK}
		var main := RegEx.create_from_string(CAPTURE if capture else REACH).search(raw)
		if "clear" in tasks and RegEx.create_from_string(EVIDENCE.clear).search(raw).get_start()>main.get_start():
			return {"error":"清障次序不明，请分别指定清障和推进任务。"}
		if last>main.get_start() and _has("然后|再用|之后|随后",raw.substr(main.get_start(),last-main.get_start())):
			return {"error":"请先指定准备行动，再下达主攻任务。"}
		var coord := Desk._coordinate(s,place)
		var named := Objective.new().parse(s,("夺取" if capture else "抵达")+source,coord)
		if named.is_empty() or named.has("error") or _has("[0-9]+[.][0-9]+",raw.replace(place,"")):
			return {"error":"无法核对唯一主目标，请分开指定地点。"}
		var canonical := limit+("打下" if capture else "推进至")+place
		if "clear" in tasks:
			canonical = "先扫清当面之敌，"+canonical
		if "armor" in tasks:
			canonical = "装甲突袭，"+canonical
		if "air" in tasks:
			canonical = "空袭，"+canonical
		if "scout" in tasks:
			canonical = "侦察"+place+"外围，"+canonical
		if "breakthrough" in tasks:
			canonical += "，装甲突破"
		if "line" in tasks:
			canonical += "，步兵守线"
		if "relief" in tasks:
			canonical += "，坚守至友军接防"
		elif "hold" in tasks:
			canonical += "，固守"
		plan = Goal.draft(s,canonical)
		if not plan.has("goal") or plan.goal.points!=named.points:
			return {"error":plan.get("error",CHECK)}
	if not plan.has("goal"):
		return {"error":plan.get("error",CHECK)}
	if "gap" in tasks or "road" in tasks:
		var role := "gap" if "gap" in tasks else "road"
		if plan.intent.has("post") and plan.intent.post.role!=role:
			return {"error":"原分遣队已有任务，请先确认是否重新部署。"}
		if not plan.intent.has("post"):
			var post := _post(s,plan.goal.points,role,{},plan.intent.get("wing",{}).get("ids",[]))
			if post.is_empty():
				return {"error":"没有能安全补入缺口的适当部队，请检查战线或另下命令。" if role=="gap" else "主攻方向附近未找到可由次要部队守住的路口，请指定其他任务。"}
			plan.intent.post = post
		if role not in plan.intent.tasks:
			plan.intent.tasks.append(role)
	return plan

## 只挑一支可立即到位的次要部队。排除已接敌、原有专职、离图、断补和缺口两翼唯一守军。
static func _post(s: GameState, points: Array, role: String, picture: Dictionary={}, held: Array=[], rear_from: String="") -> Dictionary:
	if s.phase not in [GameState.Phase.MOVEMENT,GameState.Phase.EXPLOITATION] or points.is_empty():
		return {}
	var view := Desk.new().battlefield_snapshot(s) if picture.is_empty() else picture
	var candidates := []
	var sites: Dictionary = view.front.gaps if role=="gap" else view.roads.junctions
	for h in sites:
		if h in points or h in view.contacts or s.is_exit_hex(h) or s.is_enclosed_hex(h):
			continue
		var distance := 9999
		for p in points:
			distance = mini(distance,HexGrid.distance(h,p))
		if rear_from!="":
			distance=ceili(minf(99.0,Field.rear_cost(s,h,rear_from,points[0])))
		if role=="road" and (distance>10 or s.control_of(h)!=s.active_side or s.is_enemy_zoc(h,s.active_side)):
			continue
		var value := distance-float(sites[h].get("pressure",0.0))-float(sites[h].get("connections",0))*0.5
		candidates.append({"h":h,"cost":value})
	candidates.sort_custom(func(a,b):return a.cost<b.cost)
	var bids := []
	var routes := {}
	for site in candidates.slice(0,16):
		var h: String = site.h
		for u in view.forces.units:
			var f: Dictionary = view.forces.units[u]
			if u in held or (rear_from!="" and u in view.forces.supply.untraced):continue
			if f.hex in points or f.guard or f.assigned or f.adjacent or not f.zoc or f.defense<=0 or s.is_armor(u) \
					or not s.regular_combat_unit(u) or s.is_artillery(u) or s.is_bridging_unit(u) or s.is_dg(u) or s.is_oos(u) \
					or s.is_enemy_zoc(f.hex,s.active_side) or not s.profile.unit_may_attack(s,u):
				continue
			var dist := HexGrid.distance(f.hex,h)
			if dist>4 or (dist>0 and (s.stack_room_at(h,s.active_side)<=0 or s.movement_block_reason(u)!="")):
				continue
			if dist>0 and view.forces.by_hex[f.hex].size()==1 and (view.objectives.sites.has(f.hex) \
					or view.front.gaps.values().any(func(g):return f.hex in g.wings)):
				continue
			if dist>0:
				if not routes.has(u):
					routes[u] = s.walk_field(u).get("dist",{})
				if not routes[u].has(h):
					continue
			bids.append({"uid":u,"hex":h,"rank":site.cost+dist*2+f.attack+int(u in view.forces.mobile)*4})
	bids.sort_custom(func(a,b):return a.rank<b.rank)
	for bid in bids.slice(0,8):
		if s.unit_state[bid.uid].hex==bid.hex or Supply.preserves(s,Supply.preview(s,bid.uid,bid.hex),s.active_side,bid.uid):
			return {"role":role,"uid":bid.uid,"name":s.unit_name(bid.uid),"hex":bid.hex}
	return {}
