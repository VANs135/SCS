extends RefCounted

## P2 的整方命令。任务和持续授权只属于本次批准，独立于 INS 的常驻编制令。
const Objective = preload("res://scripts/ai/staff_objective.gd")
const Supply = preload("res://scripts/ai/ai_front_supply.gd")
const Desk = preload("res://scripts/ai/ai_command_desk.gd")
const Campaign = preload("res://scripts/ai/staff_campaign.gd")
const CAPTURE := "打下|夺取|攻占|拿下|占领|收复|夺回|攻取|抢占|夺占|进占|控制"
const WHEN := "当前阶段|本阶段|这个回合|这一回合|本回合|这回合|[一二两三四五六七八九十1-9]个?回合内"
const Courses = preload("res://scripts/ai/staff_courses.gd")
const Axes=preload("res://scripts/ai/staff_axes.gd")
var assignments:={}
var axis_distance:=0
var axis_report:=""
const Reaction=preload("res://scripts/ai/staff_reaction.gd")
var openings:=[]
var repair:={}
var course := {}
var cursor := 0
var blocked := ""
var spec := {}
var points := []
const Field=preload("res://scripts/ai/staff_field_order.gd")
var guards := []
var original := {}
var waiting := []
var holding := false
var cleared := false
var contacted := ""
var attempts := {}
var phase := ""
var status := ""


static func _match(pattern: String, text: String) -> RegExMatch:
	return RegEx.create_from_string("^(?:"+pattern+")$").search(text)


static func _front(s: GameState) -> Array:
	var result := []
	for h in s.enemy_hex_set(s.active_side):
		if not s.attackers_for(h,s.active_side).is_empty():
			result.append(h)
	return result


static func split_order(s: GameState, raw: String, model: Dictionary={}) -> Dictionary:
	var parts:=Axes.parse(s,raw,WHEN,model)
	if parts.has("error"):
		return parts
	var job:={"side":s.active_side,"verb":"分进","name":"各部任务","ids":parts.ids,"points":parts.points,"site":{}}
	var plan:=build(s,job,parts.when,["axes"],[])
	plan.intent.axes=parts.axes
	plan.title="分进令 · %d 项任务"%parts.axes.size()
	return plan


static func parse(s: GameState, raw: String) -> Dictionary:
	if Axes.handles(s,raw):
		return split_order(s,raw)
	var text := raw.strip_edges().trim_suffix("。").trim_suffix("！").trim_prefix("大肥鱼").strip_edges()
	if not ["侦察","侦查","突袭","空袭","突破","战线","守线","接防","坚守","守住","固守","扫清","肃清","务必","打下","先攻","先夺"].any(func(w):return w in text):
		return {}
	if text.length()>480 or "sk-" in text.to_lower() or ["禁止","不得","不要","不许","暂停","取消","撤销","不准","别打","下回合","下一阶段"].any(func(w):return w in text):
		return {"error":"这道命令含限制、预约或撤销指示，未授予全军行动权。请分开指定。"}
	var timing := RegEx.create_from_string(WHEN)
	var times := timing.search_all(text)
	if times.size()>1:
		return {"error":"请为本次行动指定一个共同期限。"}
	var when := "" if times.is_empty() else str(times[0].get_string())
	if when!="":
		if not when.ends_with("内"):
			text = text.replace(when+"内",when)
		text = text.replace("在"+when,"").replace(when,"")
	var tasks := []
	var place := ""
	var scout := ""
	var verb := "夺取"
	var parts := RegEx.create_from_string("[，,。；;、]|然后|随后|接着|再用|并且|并|后(?=守|坚守|固守|由|向)").sub(text,"|",true)
	for part in parts.split("|",false):
		var line := part.strip_edges()
		for prefix in ["请","务必","全军","先","再","用","派","部队"]:
			line = line.trim_prefix(prefix).strip_edges()
		if line=="":
			continue
		var hit := _match("(?:侦察|侦查)(.+?)(?:城外|外围|周边|附近)(?:部队|守军|敌军|之敌|敌情)?",line)
		if hit:
			scout = hit.get_string(1)
			tasks.append("scout")
		elif _match("(?:空袭|空中打击)(?:削弱|压制|打击)?(?:敌军|守军|敌方部队|敌人)?",line):
			tasks.append("air")
		elif _match("(?:装甲|坦克)(?:部队|单位|兵)?(?:实施|发起|进行|打)?突袭",line):
			tasks.append("armor")
		elif _match("(?:(?:别的|其他|其它|其余)方向(?:也要|也)?(?:拿|用)?)?(?:装甲|坦克)(?:部队|单位|兵)?(?:去|实施|进行|打|负责)?突破",line):
			tasks.append("breakthrough")
		elif _match("(?:步兵(?:部队|单位)?(?:去|负责)?)?(?:维持战线(?:完整)?|保持战线(?:完整)?|守线|填补战线缺口)",line):
			tasks.append("line")
		elif _match("(?:扫清|肃清)(?:当面之敌|正面之敌|当面敌军|前方敌军)",line):
			tasks.append("clear")
		elif _match("(?:坚守|固守|守住|守备|守)?(?:直到|至|到)(?:友军|援军)?接防",line):
			tasks.append("relief")
		elif line in ["固守","坚守","守住"]:
			tasks.append("hold")
		else:
			hit = _match("("+CAPTURE+"|守住|固守|坚守|推进至|向)(.+?)(推进)?",line)
			if not hit or place!="" or (hit.get_string(1)=="向" and hit.get_string(3)==""):
				if tasks.is_empty() and parts.count("|")==0 and not "打下" in text:
					return {}
				return {"error":"尚未确认「"+line.left(50)+"」的任务或受令范围，暂不执行。"}
			place = hit.get_string(2).strip_edges()
			if hit.get_string(1) in ["向","推进至"]:
				verb = "抵达"
			tasks.append("target")
			if hit.get_string(1) in ["守住","固守","坚守"]:
				tasks.append("hold")
	if tasks.is_empty():
		return {}
	if tasks.has("air") and s.profile.work_id!="autumn-for-barbarossa":
		return {"error":"指定侦察与空袭先后的整方命令目前仅支持 AFB。"}
	if tasks.has("scout") and (tasks.count("scout")>1 or tasks.find("air")>=0 and tasks.find("air")<tasks.find("scout")) \
			or tasks.has("air") and tasks.has("armor") and tasks.find("armor")<tasks.find("air"):
		return {"error":"请按侦察、空袭、突袭的顺序下达任务。"}
	var job := {}
	var front := _front(s) if tasks.has("clear") else []
	if place!="":
		var resolver := Objective.new()
		var coord := Desk._coordinate(s,place)
		job = resolver.parse(s,verb+place,coord)
		if job.has("error") or job.is_empty() or (coord=="" and str(Objective.ALIASES.get(place,place)).to_lower()!=str(job.name).to_lower()):
			return {"error":"请核对主目标「"+place+"」的地图名称。"}
		if scout!="" and str(Objective.ALIASES.get(scout,scout)).to_lower()!=str(job.name).to_lower():
			return {"error":"侦察地点和主目标不同，请分开指定。"}
		if tasks.has("clear") and tasks.find("clear")>tasks.find("target"):
			return {"error":"清障与推进请按执行顺序分清，先写扫清当面之敌，再写推进目标。"}
	elif tasks==["clear"] and not front.is_empty():
		job = {"name":"当面之敌","verb":"扫清","points":front,"side":s.active_side,"ids":[],"site":{}}
	elif tasks.all(func(t):return t in ["line","breakthrough"]):
		job = {"name":"战线","verb":"整顿","points":[],"side":s.active_side,"ids":[],"site":{}}
	else:
		return {"error":"目前没有可确认的当面敌军。" if tasks==["clear"] else "请给主攻部队指定目标。"}
	var relief := tasks.has("relief")
	var hold := tasks.has("hold") or relief
	if hold and (verb!="夺取" or tasks.find("target")>tasks.find("relief") and relief):
		return {"error":"请先指定要夺取或守住的阵地，再写接防条件。"}
	if hold and not relief and when=="":
		return {"error":"请写明守备期限，或指定守至友军接防。"}
	if job.verb=="夺取" and not hold and Objective.pending(s,job).is_empty():
		return {"error":Objective.report(s,job)}
	if job.verb=="整顿" and when=="":
		when="本回合"
	return build(s,job,when,tasks,front)


## 四作共用目标和授权边界。仅保留拟案时的风险摘要，行动时重新查规则和可见情报。
static func build(s: GameState, job: Dictionary, when: String, tasks: Array, front: Array) -> Dictionary:
	var span := Campaign.duration_of(when)
	var plan := {"goal":job,"title":Objective.title(job),"side":s.active_side,"phase":s.phase,
		"revision":s.state_revision,"turn":s.turn,"timing":when,"phase_only":"阶段" in when,
		"expires":s.turn+span-1 if span>0 else -1,"moves":[]}
	var view := Desk.new().battlefield_snapshot(s)
	var uncertain := 0
	var threatened := 0
	for h in view.contacts:
		if view.contacts[h].estimated and job.points.any(func(p):return HexGrid.distance(p,h)<=2):
			uncertain += 1
	for h in job.points:
		if view.objectives.sites.get(h,{}).get("threatened",false):
			threatened += 1
	var risk := {"unknown":uncertain,"threatened":threatened,"gaps":view.front.gaps.size(),
		"untraced":view.forces.supply.untraced.size()}
	plan.intent = {"scope":"side","tasks":tasks,"contacts":front,"risk":risk,
		"hold":"hold" in tasks or "relief" in tasks,"relief":"relief" in tasks}
	return plan


static func describe(plan: Dictionary) -> String:
	if plan.intent.has("axes"):
		return Axes.describe(plan.intent.axes)
	var tasks: Array = plan.intent.tasks
	var lines := []
	if plan.intent.has("priority"):
		lines.append("初始部署优先考虑"+Courses.Strategy.LABELS.get(plan.intent.priority,"综合态势"))
	if "clear" in tasks:
		lines.append("先清除当前接敌的 %d 处阵地"%plan.intent.contacts.size())
	if "scout" in tasks:
		lines.append("前出接敌，依据可见情报判敌")
	if "air" in tasks:
		lines.append("优先空袭主攻方向守军")
	if "armor" in tasks:
		lines.append("装甲优先突袭，条件不足转常规进攻")
	if plan.intent.has("wing"):
		var wing: Dictionary=plan.intent.wing
		lines.append("%s翼留守　以 %s 为界，含边界的 %d 支部队原地防守"%["南" if wing.side=="south" else "北",Desk.location(wing.edge),wing.ids.size()])
	if plan.intent.has("push"):
		var p: Dictionary=plan.intent.push
		lines.append("主力向 %s 靠拢（%s）"%[p.label,p.reason])
		lines.append("建议 %s 从 %s 先行，新增两支作战部队进入目标两格内即停"%[p.name,Desk.location(p.from)])
	elif "target" in tasks:
		var cells: Array = plan.goal.points
		var where := "、".join(cells.slice(0,3)) + (" 等%d处"%cells.size() if cells.size()>3 else "")
		var condition := "先头到达" if plan.goal.verb=="抵达" else "全部控制"
		if plan.goal.verb=="夺取" and plan.goal.site.get("kind","")=="bridge":
			condition = "按剧本控制整座桥"
		elif plan.goal.verb=="夺取" and plan.goal.site.get("kind","")=="airfield":
			condition = "按剧本控制机场"
		lines.append(plan.title+"（"+where+"，"+condition+"）")
	if "breakthrough" in tasks:
		lines.append("其余装甲在其他方向寻找突破口")
	if "line" in tasks:
		lines.append("步兵优先补防，保持战线")
	if plan.intent.hold:
		lines.append("控制后留守，等友军实际接防" if plan.intent.relief else "控制后坚守至指定期限")
	if plan.intent.has("post"):
		var post: Dictionary = plan.intent.post
		lines.append("%s　%s 留守 %s"%["补缺" if post.role=="gap" else "护路",post.name,post.hex])
	var risk: Dictionary = plan.intent.risk
	if risk.unknown>0:
		lines.append("附近%d处敌军堆叠，战力为估计值"%risk.unknown)
	if risk.threatened>0:
		lines.append("有%d处要点受敌威胁"%risk.threatened)
	if risk.gaps>0 and "line" in tasks:
		lines.append("战线有%d处潜在缺口"%risk.gaps)
	if risk.untraced>0:
		lines.append("有%d支部队当前补给追溯不通"%risk.untraced)
	return "\n".join(lines)


func has(task: String) -> bool:
	return task in spec.tasks


func update(s: GameState, job: Dictionary, todo: Array) -> Array:
	guards.clear()
	guards.append_array(spec.get("wing",{}).get("ids",[]))
	for key in ["flank_post","pin_post"]:
		var cover: Dictionary=spec.get(key,{})
		if not cover.is_empty() and cover.turn==s.turn and s.is_on_map(cover.uid) and s.unit_state[cover.uid].hex==cover.hex:
			guards.append(cover.uid)
	status = ""
	if spec.has("push"):
		var p: Dictionary=spec.push
		var arrived:=0
		for u in s.unit_state:
			if u in guards or u==spec.get("post",{}).get("uid") or u in p.nearby or not s.is_on_map(u) or s.unit_side(u)!=job.side:continue
			if s.regular_combat_unit(u) and not s.is_artillery(u) and s.printed_attack(u)>0 and HexGrid.distance(s.unit_state[u].hex,p.hex)<=2:
				arrived+=1
		if arrived>=2:
			if not spec.has("post") or s.unit_state[spec.post.uid].hex==spec.post.hex:return []
			status="主力已到位，等待护路分队就位"
			return job.points
		status="向 %s 推进，新到位 %d/2 支"%[p.label,arrived]
		return job.points
	if spec.has("axes"):
		return Axes.update(s,self)
	if not cleared and has("clear"):
		var left: Array = spec.contacts.filter(func(h):return not s.enemy_units_at(h,job.side).is_empty())
		if not left.is_empty():
			status = "正在清除当面之敌，剩余%d处"%left.size()
			return left
		cleared = true
		s.log_event("参谋　当面清障完成")
	if job.verb=="整顿":
		status = "正在按令组织战线部署"
		return []
	if not spec.hold:
		return todo
	if holding and not todo.is_empty():
		s.log_event("参谋　阵地失守，恢复夺回任务")
	var missing := []
	waiting.clear()
	for h in points:
		if h in todo:
			original.erase(h)
			continue
		var current := s.hex_units_side(h,job.side).filter(func(u):
			return s.is_on_map(u) and s.regular_combat_unit(u) and not s.is_artillery(u) and s.effective_defense(u)>0)
		if current.is_empty():
			missing.append(h)
			original.erase(h)
			continue
		if not original.has(h):
			original[h]=current.duplicate()
		var fresh := current.filter(func(u):return u not in original[h])
		if spec.relief and fresh.is_empty():
			waiting.append(h)
		guards.append(current[0] if fresh.is_empty() else fresh[0])
	holding = todo.is_empty() and missing.is_empty()
	if not todo.is_empty():
		return todo
	if not missing.is_empty():
		status = "正在补入守军"
		return missing
	if spec.relief and waiting.is_empty():
		return []
	status = "已控制，等待友军接防，尚有%d处"%waiting.size() if spec.relief else "已控制，按令坚守"
	return waiting.duplicate()


## 只从未承担守备、未接敌的部队中挑选能直接接防的单位。
func _relieve(ai) -> bool:
	var s: GameState = ai.state
	var held: Array = ai._combat_reserved()+ai.field_front.guards.keys()+ai.line_screen.orders.keys()
	for h in waiting:
		if s.stack_room_at(h,ai.side)<=0 or s.is_exit_hex(h):
			continue
		var candidates := []
		for u in ai.planner.battlefield.friendly:
			if u in held or u in original[h] or ai.planner.is_reserved(u) or s.is_artillery(u) or not s.regular_combat_unit(u) \
					or s.is_oos(u) or s.is_dg(u) or s.effective_defense(u)<=0 or s.movement_block_reason(u)!="":
				continue
			var start: String = s.unit_state[u].hex
			if start in points or s.is_enemy_zoc(start,ai.side):
				continue
			var distance := HexGrid.distance(start,h)
			candidates.append({"uid":u,"rank":distance+4*int(s.is_armor(u))})
		candidates.sort_custom(func(a,b):return a.rank<b.rank)
		for c in candidates.slice(0,8):
			var field: Dictionary = ai._walk_cached(c.uid)
			if not field.get("dist",{}).has(h) or not Supply.preserves(s,Supply.preview(s,c.uid,h),ai.side,c.uid):
				continue
			if ai._apply_move(c.uid,h,field.dist,field):
				s.log_event("参谋　%s 到达 %s 接防"%[s.unit_name(c.uid),h])
				return true
	return false


## 只在授权阶段择机组织准备行动。侦察只建立接触，不翻看敌军堆叠。
func near(h: String, radius := 2) -> bool:
	return points.any(func(p):return HexGrid.distance(h,p)<=radius)


func _approaches(ai) -> Array:
	var s: GameState = ai.state
	var rows := []
	for h in ai.planner.battlefield.enemy:
		var pos: String = s.unit_state[h].hex
		if not near(pos):
			continue
		var nearest := 9999
		for u in ai.planner.battlefield.friendly:
			if not s.is_artillery(u) and s.printed_attack(u)>0:
				nearest = mini(nearest,HexGrid.distance(pos,s.unit_state[u].hex))
		rows.append({"hex":pos,"distance":nearest,"value":nearest+int(pos in points)*2})
	rows.sort_custom(func(a,b):return a.value<b.value)
	return rows


func _scout(ai, rows: Array) -> bool:
	var s: GameState = ai.state
	for row in rows:
		if row.distance==1 and row.hex not in points:
			contacted = row.hex
			s.log_event("参谋侦察　先头已接敌 "+contacted+"，按可见情报判断")
			return false
	var pool := []
	for u in ai.planner.battlefield.friendly:
		if s.is_armor(u) or s.is_artillery(u) or s.is_bridging_unit(u) or s.effective_attack(u)<=0 or s.is_dg(u) or s.is_oos(u):
			continue
		if u in ai._combat_reserved() or ai.field_front.guards.has(u) or ai.planner.is_reserved(u) or s.movement_block_reason(u)!="":
			continue
		var h: String = s.unit_state[u].hex
		if near(h,9) and not s.is_enemy_zoc(h,ai.side):
			pool.append(u)
	pool.sort_custom(func(a,b):return s.effective_ma(a)>s.effective_ma(b))
	for u in pool.slice(0,8):
		var field: Dictionary = ai._walk_cached(u)
		var reach: Dictionary = field.get("dist",{})
		for row in rows:
			for h in s._nb_list[row.hex]:
				if not reach.has(h) or s.is_exit_hex(h) or s.is_enclosed_hex(h) or s.stack_room_at(h,ai.side)<=0:
					continue
				if h==s.unit_state[u].hex:
					continue
				var view := Supply.preview(s,u,h)
				if not view.can_attack_from(u,row.hex) or not Supply.preserves(s,view,ai.side,u):
					continue
				if ai._apply_move(u,h,reach,field):
					contacted = row.hex
					s.log_event("参谋侦察　%s 前出至 %s，观察 %s" % [s.unit_name(u),h,contacted])
					return true
	s.log_event("参谋侦察　未能派出合适部队，依据现有可见情报继续")
	return false


func _begin_phase(s: GameState) -> void:
	var stamp := "%d/%s"%[s.turn,s.phase_key()]
	if phase!=stamp:
		phase=stamp
		attempts.clear()
		contacted=""


func deploying(s: GameState) -> bool:
	return not course.is_empty() and course.turn==s.turn and course.phase==s.phase and cursor<course.rows.size()


func on_station(s: GameState, uid: String) -> bool:
	for key in ["flank_post","pin_post"]:
		var cover: Dictionary=spec.get(key,{})
		if cover.get("uid")==uid and cover.turn==s.turn and s.unit_state[uid].hex==cover.hex:return true
	var reserve: Dictionary=spec.get("reserve_post",{})
	if reserve.get("uid")==uid and reserve.turn==s.turn and reserve.phase==s.phase and s.unit_state[uid].hex==reserve.hex:
		return true
	return not course.is_empty() and course.turn==s.turn and course.phase==s.phase \
		and course.rows.any(func(m):return m.uid==uid and m.to==s.unit_state[uid].hex)


func focus(s: GameState) -> String:
	return course.target.get("hex","") if not course.is_empty() and course.turn==s.turn else ""


func deploy(ai) -> bool:
	var s: GameState = ai.state
	if not deploying(s):
		return false
	var row: Dictionary = course.rows[cursor]
	var test := Courses.check_step(s,row,null,true)
	var pin: bool=course.style=="pin" and cursor==1
	if pin and not test.is_empty():
		var picture:=Desk.new().battlefield_snapshot(s)
		var effect:=Courses.Trial.pin_effect(s,test.after,picture,course.rows[0],row)
		if effect.get("hex","")!=course.pin.hex or effect.get("denied",0)<course.pin.denied:
			blocked="牵制效果已经改变，请重新比较部署。"
			return true
	if test.is_empty() or not ai._apply_move(row.uid,row.to,test.field.dist,test.field):
		blocked = "所选部署的路线或补给条件已变化，请重新比较。"
		return true
	cursor+=1
	if pin:spec.pin_post={"uid":row.uid,"hex":row.to,"turn":s.turn}
	s.log_event("参谋部署　%s %s → %s"%[Courses.TITLES[course.style],s.unit_name(row.uid),row.to])
	return true


func supply_first() -> bool:
	return spec.has("axes") and spec.axes.any(func(a):return a.get("supply_first",false))


func prepare(ai) -> bool:
	var s: GameState = ai.state
	if not repair.is_empty():
		var bid:=repair
		repair={}
		var route: Dictionary=ai._walk_cached(bid.uid)
		if assignments.has(bid.uid) and route.get("dist",{}).has(bid.hex) and ai._apply_move(bid.uid,bid.hex,route.dist,route):
			s.log_event("参谋护路　%s 到达 %s 恢复交通"%[s.unit_name(bid.uid),Desk.location(bid.hex)])
		else:
			attempts.failed_repair=s.state_revision
		return true
	if spec.has("post") and s.unit_state[spec.post.uid].hex!=spec.post.hex:
		var post: Dictionary = spec.post
		var field: Dictionary = ai._walk_cached(post.uid)
		if field.get("dist",{}).has(post.hex) and ai._apply_move(post.uid,post.hex,field.dist,field):
			s.log_event("参谋分遣　%s 到达 %s %s"%[post.name,post.hex,"补缺" if post.role=="gap" else "护路"])
			return true
	elif not openings.is_empty() and Reaction.advance(ai,self):return true
	if spec.has("push") and course.is_empty() and not attempts.has("push"):
		attempts.push=true
		var p: Dictionary=spec.push
		var u: String=p.lead
		if s.is_on_map(u) and u not in guards and s.unit_state[u].hex==p.from and s._may_move_now(u) and s.movement_block_reason(u)=="":
			var walk: Dictionary=ai._walk_cached(u)
			var options: Array=walk.get("dist",{}).keys().filter(func(h):return HexGrid.distance(h,p.hex)<HexGrid.distance(p.from,p.hex) and s.hex_units_side(h,s.active_side).is_empty())
			options.sort_custom(func(a,b):return HexGrid.distance(a,p.hex)<HexGrid.distance(b,p.hex))
			for dest in options.slice(0,8):
				var path:=Courses._path(s,u,dest,walk)
				if path.is_empty():continue
				var row:={"uid":u,"origin":p.from,"to":dest,"cost":walk.dist[dest],"path":path}
				if not Courses.check_step(s,row).is_empty() and ai._apply_move(u,dest,walk.dist,walk):
					s.log_event("参谋先头　%s 自 %s 前出至 %s"%[p.name,Desk.location(p.from),Desk.location(dest)])
					return true
	if holding:
		if not spec.relief:
			return false
		_begin_phase(s)
		if attempts.has("relief"):
			return false
		if _relieve(ai):
			return true
		attempts.relief=true
		return false
	if (has("clear") and not cleared) or (not has("air") and not has("scout")):
		return false
	_begin_phase(s)
	if attempts.has("done"):
		return false
	var rows := _approaches(ai)
	if has("scout") and not attempts.has("scout"):
		attempts.scout=true
		if _scout(ai,rows):
			return true
	if not has("air") or s.air_remaining(ai.side)<=0:
		if has("air"):
			s.log_event("参谋　没有可用空袭，地面部队按实情组织攻击")
		attempts.done=true
		return false
	var targets := s.air_targets(ai.side)
	var pick := ""
	var best := -INF
	for row in rows:
		var h: String = row.hex
		if h not in targets or attempts.has(h) or row.distance>4:
			continue
		var top: Array = s.visible_defenders(h,ai.side)
		if top.is_empty() or s.is_dg(top[0]):
			continue
		var value := 4.0*int(h==contacted)+2.0*int(row.distance==1)+float(h in points)-float(row.distance)
		if h==focus(s):
			value+=5.0
		if value>best:
			pick=h
			best=value
	if pick=="":
		attempts.done=true
		return false
	attempts[pick]=true
	var named := s.declare_air_strike(ai.side,pick,1,s.air_regular_left(ai.side)==0)
	if not named.get("ok",false):
		return false
	var result := s.resolve_air_strike(ai.side,pick)
	if not result.get("ok",false):
		return false
	ai._ai_finish_barrage_result(result)
	ai.counts.air+=1
	ai.log_lines.append("空袭 "+pick)
	return true


## 为下一次突袭选择发起格。副本先扣除接近费用，真正宣攻仍在下一步重新审核。
func stage_armor(ai, held: Array, threshold: int) -> bool:
	if holding or (has("clear") and not cleared) or (not has("armor") and not has("breakthrough")):
		return false
	var s: GameState = ai.state
	_begin_phase(s)
	var main := has("armor") and not attempts.has("main")
	var flank := has("breakthrough") and not attempts.has("flank")
	if not main and not flank:
		return false
	var bids := []
	for u in ai.planner.battlefield.friendly:
		if not s.is_armor(u) or u in held or ai.planner.is_reserved(u) or s.is_oos(u) or s.is_dg(u) \
				or s.overrun_units.has(u) or s.movement_block_reason(u)!="":
			continue
		var start: String = s.unit_state[u].hex
		var primary := near(start,7)
		if (primary and not main) or (not primary and not flank):
			continue
		var field: Dictionary = ai._walk_cached(u)
		var reach: Dictionary = field.get("dist",{})
		var budget := s.effective_ma(u)-float(s.unit_state[u].get("mp_spent",0.0))-s.overrun_cost()
		for h in reach:
			if h==start or reach[h]>budget or s.is_exit_hex(h) or s.stack_room_at(h,ai.side)<=0 or s.is_enclosed_hex(h):
				continue
			if not ai.planner.battlefield.adjacent.has(h):
				continue
			var view := Supply.preview(s,u,h)
			view.unit_state[u].mp_spent = float(s.unit_state[u].get("mp_spent",0.0))+reach[h]
			view.overrun_units = s.overrun_units.duplicate()
			view.overrun_targets = s.overrun_targets.duplicate()
			view.overrun_stacks = s.overrun_stacks.duplicate()
			for target in view.overrun_targets_for(u):
				if near(target)!=primary or (ai.ring.mode=="contain" and target in ai.ring.targets):
					continue
				var force := view.overrun_attackers(u,target)
				if force.any(func(v):return v in held or ai.planner.is_reserved(v)):
					continue
				var forecast := view.forecast_combat(target,force,true)
				var col := int(forecast.get("column",-1))+int(forecast.get("shift",0))
				if col<threshold:
					continue
				var score := 20.0*int(primary)+2.0*int(target==contacted)+minf(col,7.0)-0.25*float(reach[h])
				bids.append({"uid":u,"hex":h,"target":target,"primary":primary,"score":score})
	bids.sort_custom(func(a,b):return a.score>b.score)
	for bid in bids.slice(0,8):
		if not Supply.preserves(s,Supply.preview(s,bid.uid,bid.hex),ai.side,bid.uid):
			continue
		var route: Dictionary = ai._walk_cached(bid.uid)
		if ai._apply_move(bid.uid,bid.hex,route.dist,route):
			attempts["main" if bid.primary else "flank"]=true
			ai._committed[bid.uid]=bid.target
			s.log_event("参谋　%s调入 %s，准备突袭 %s"%[s.unit_name(bid.uid),bid.hex,bid.target])
			return true
	if main:
		s.log_event("参谋　主攻方向未找到合适的装甲突袭发起格，继续组织地面进攻")
	attempts.main=true
	attempts.flank=true
	return false
