extends RefCounted

## 优先事项影响初始部署的比较，不能改写任务、编制、期限或交战权限。
const LABELS:={"speed":"抢时间","preserve":"保存兵力","supply":"保障补给","pin":"分兵牵制","attrition":"歼敌"}
const WORDS:={
	"speed":"抢时间|争分夺秒|速度优先|以速度为先|尽快|尽早|越快越好|速战速决",
	"preserve":"保存兵力|保全兵力|减少伤亡|减少损失|少受损失|少伤亡|尽量少损失|伤亡越少越好",
	"supply":"补给优先|保障补给优先|以补给为先|补给线安全优先",
	"pin":"分兵牵制|分兵钳制|牵制侧翼|牵制敌军",
	"attrition":"歼敌优先|优先歼敌|歼敌为主|消灭敌方有生力量为主|杀伤敌军为主"
}


static func extract(raw: String) -> Dictionary:
	if raw.length()>480:return {}
	var text:=raw.strip_edges().replace(" ","").replace("　","")
	var found:=""
	for key in WORDS:
		var phrase: String="(?:以|尽量|优先考虑|优先|尽可能)?(?:"+WORDS[key]+")(?:为主|为先|优先|第一)?"
		var match_re:=RegEx.create_from_string("(?:^|[，,。；;！])"+phrase+"(?=[，,。；;！]|$)")
		var hits:=match_re.search_all(text)
		if hits.size()>1 or (not hits.is_empty() and found!=""):return {"error":"请指定比较部署时最重要的一项要求。"}
		if hits.size()==1:
			found=key
			text=match_re.sub(text,"").trim_prefix("，").trim_prefix(",").trim_prefix("。").trim_prefix("；").trim_prefix(";").trim_prefix("！")
	# 仅允许紧贴主动作的肯定副词。不能将“不要尽快”等否定句化成行动令。
	var speed:=RegEx.create_from_string("^(?:大肥鱼[，,]?)?(?:请|务必)?(?:在?(?:本阶段|当前阶段|本回合|这回合|[一二两三四五六七八九十1-9]个?回合内)[，,]?)?(?:全军)?(尽快|尽早|迅速)(?=拿下|打下|夺取|推进至|抢占|占领|攻占|攻取|收复|夺回)").search(text)
	if speed:
		if found!="" and found!="speed":return {"error":"请明确抢时间和其他要求哪项优先。"}
		found="speed"
		text=text.erase(speed.get_start(1),speed.get_string(1).length())
	if found=="":return {}
	if text=="" or RegEx.create_from_string("不许|禁止|不得|取消|如果|除非|一旦|否则").search(text):
		return {"error":"请明确主任务和行动限制，暂不执行。"}
	return {"priority":found,"text":text}


static func attach(plan: Dictionary,request: Dictionary) -> Dictionary:
	if plan.has("error"):return plan
	if not plan.has("intent") or plan.intent.has("axes") or plan.goal.points.is_empty():
		return {"error":"比较部署需要一个全军目标，请单独指定主攻方向。"}
	plan.intent.priority=request.priority
	return plan


## 分数仅用于排序。未模拟的战斗与反击不按成功或零损失计分。
static func score(f: Dictionary,priority: String) -> float:
	var r: Dictionary=f.trial
	var danger:=float(int(r.flank)*4+int(r.cut==1)*16+int(f.estimated)*2)
	if r.counter>=0:danger+=r.counter*0.10
	if r.get("pinCounter",-1)>=0:danger+=r.pinCounter*0.08
	var effort:=float(f.exposed*3)
	if r.get("ownMean",-1)>=0:effort+=r.ownMean*0.06+r.ownMax
	var progress: float=minf(f.gain,8)*0.8-f.distance*2.0
	if r.goal>=0:progress+=r.goal*0.35
	if r.take>=0:progress+=r.take*0.035
	if r.hold>=0:progress+=r.hold*0.035
	var pressure:=float(r.get("denied",0))*0.6
	match priority:
		"speed":return progress-f.distance*4.0+int(f.raid)*2.0-effort*0.10-danger*0.28
		"preserve":return progress*0.35-effort*2.0-danger+pressure
		"supply":return progress*0.5-effort*0.4-danger*2.0+pressure
		"pin":return progress+pressure+int(f.style=="pin")*35-danger-effort*0.5
		"attrition":
			if r.get("enemyMean",-1)<0:return progress*0.25-danger-effort-10.0
			return r.enemyMean*0.14+minf(r.orderGain,100)*0.04+progress*0.3-danger*0.5-effort*0.25
	return progress+pressure-effort*0.5-danger*0.7


static func rank(options: Array,priority: String) -> void:
	if options.is_empty():return
	options.sort_custom(func(a,b):return score(a.course.facts,priority)>score(b.course.facts,priority))
	if options.size()>3:options.resize(3)
	var c: Dictionary=options[0].course
	var f: Dictionary=c.facts
	var t: Dictionary=f.trial
	var label: String=LABELS.get(priority,"")
	var why:="先头尚距主攻点 %d 格"%f.distance
	if priority=="preserve":
		why="预计暂不接敌" if f.exposed==0 else "%d 支接敌，需权衡反击风险"%f.exposed
	elif priority=="supply":
		why="有限试探中未发现断补" if t.cut==0 else ("仍有断补风险" if t.cut==1 else "当前不判补给")
	elif priority=="pin":
		why="所测敌军在先头附近可达的空格净减 %d 格"%t.denied if f.style=="pin" else "未找到有效牵制部署，建议核对备选方案"
	elif priority=="attrition":
		why="首战估计平均敌损 %.2f 步、我损 %.2f 步"%[t.enemyMean/100.0,t.ownMean/100.0] if t.enemyMean>=0 else "本案尚不能估计首战损失"
	var note:=("优先%s，"%label if label!="" else "")+why+"。"
	if options.size()==1:note="仅此案通过核对。"+note
	if options.size()>1:
		var other: Dictionary=options[1].course.facts
		if f.distance!=other.distance:
			note+="比次选方案%s %d 格。"%["更近" if f.distance<other.distance else "更远",absi(f.distance-other.distance)]
		elif f.exposed!=other.exposed:
			note+="比次选方案%s %d 支接敌。"%["少" if f.exposed<other.exposed else "多",absi(f.exposed-other.exposed)]
	if t.cut==1 and priority!="supply":note+="推演发现断补风险。"
	elif t.flank:note+="需警戒侧后。"
	c.recommendation=note
