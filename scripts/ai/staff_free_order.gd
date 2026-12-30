extends RefCounted

## 先从原句找出编制和地图目标，再解释剩余措辞。模型不能提供棋盘坐标或补造番号。
const Objective=preload("res://scripts/ai/staff_objective.gd")
const Roster=preload("res://scripts/ai/staff_formations.gd")
const Language=preload("res://scripts/ai/staff_order_language.gd")
const NUMERAL:="[零〇一二两三四五六七八九十百]+"
const KIND:="装甲师|装甲旅|装甲|装师|装旅|装|步兵师|步师|步|山地师|山地|山|摩托化师|摩步师|摩步|摩|坦克师|坦克|坦|骑兵师|伞兵团|伞团|空降师|geb师?|pz(?:div)?|fjr|师"
const ROLES:="装甲各师|装甲部队|装甲师|装甲集群|坦克师|步兵师|步兵各师|步兵部队|山地师"
const FRONT:="各部前方|各自前方|各师前方|各自当面|正前方|眼前|面前|迎面|跟前|正面|前方|当面"
const DENY:="不|别|勿|禁|撤|放弃|取消|等候|待命|暂缓|暂停|停止|先别|避免|绕开|回避|除外|除了|仅限|一部|部分|分出|如果|一旦|否则|除非|假如|是否|能否|下一|下回合|阶段|改令|回头|[?？]"
const TERMS:={
	"relieve":"接替防务|接管防务|进驻守备|接防|换防|接手防务|接下防务",
	"encircle":"迂回包围|合围|包围|围歼|围起来|围住|包起来|包个饺子|包饺子|围上",
	"capture":"拿下来|打下来|给拿下|夺下来|抢下来|占下来|夺取|拿下|抢占|攻占|占领|攻取|夺回|打下|收复|进占|夺占|控制",
	"advance":"靠一靠|继续前进|靠过去|开过去|赶过去|直奔|开往|赶往|前往|推进|挺进|进抵|前进|开进|进军|进发|靠拢|靠近|压过去|走|赶去",
	"clear":"清干净|清理掉|清理|肃清|扫清|清除|清剿|扫干净|清掉"
}
const FILL:="你们|他们|过去|前去|去给我|帮我|给我把|由你们|这边的|那边的|那个方向|这个方向|这股子|眼前的|当面的|那一带|这一带|这两个师|这两支部队|这个地方|这个点|这座城|你记一下|听好了|我想让|我希望|我需要|给我|麻烦|拜托|我说|交给|就交|由|负责|至于|安排|让|命令|请|派|叫|带上|和|跟|与|及|还有|一块儿|一起|一同|联合|联手|配合|马上|立刻|立即|尽快|务必|抓紧|赶紧|全力|直接|优先|继续|这边|那边|那里|那儿|这儿|附近|周边|一带|外围|方向|这一股|这股|那股|这批|那个|这里|一线|一块|共同|分别|各自|各部|各师|这帮|那些|这些|对面|敌军|敌人|之敌|苏军|德军|盟军|荷军|守军|部队|主力|行动|就行|即可|好了|的话|向着|朝着|往|朝|向|去|到|至|来|把|将|给|对|从|在|的|那|这|先|就|则|都|了|吧|啊|呢|着|嘛|[，、：:]"


static func _number(word: String) -> String:
	var value:=0
	var digit:=-1
	for ch in word.replace("〇","零").replace("两","二"):
		if ch in ["百","十"]:
			value+=maxi(1,digit)*(100 if ch=="百" else 10)
			digit=-1
		else:
			digit=maxi(0,digit)*10+"零一二三四五六七八九".find(ch)
	if word.count("十")>1 or word.count("百")>1:return word
	var n:=value+maxi(0,digit)
	return str(n) if n in range(1,1000) else word


static func numbers(text: String) -> String:
	var normalized:=text
	var hits:=RegEx.create_from_string("(?i)"+NUMERAL+"(?=(?:[、和与跟及]第?(?:"+NUMERAL+"|[0-9]+))*(?:"+KIND+"))").search_all(normalized)
	hits.reverse()
	for hit in hits:
		normalized=normalized.erase(hit.get_start(),hit.get_string().length()).insert(hit.get_start(),_number(hit.get_string()))
	# “十三、十四装”共用末尾兵种。不得把格号或时限当番号。
	var pairs:=RegEx.create_from_string("(?i)(?<![0-9.])((?:第?[0-9]+[、和与跟及])+)(第?[0-9]+)("+KIND+")").search_all(normalized)
	pairs.reverse()
	for pair in pairs:
		var units:=[]
		for hit in RegEx.create_from_string("第?[0-9]+").search_all(pair.get_string(1)+pair.get_string(2)):
			units.append(hit.get_string()+pair.get_string(3))
		normalized=normalized.erase(pair.get_start(),pair.get_string().length()).insert(pair.get_start(),"、".join(units))
	return normalized


static func _edge(text: String,start: int,size: int) -> bool:
	var before:=text[start-1] if start>0 else ""
	var after:=text[start+size] if start+size<text.length() else ""
	return not RegEx.create_from_string("[a-zA-Z0-9.]").search(before+after)


static func _subjects(roster: Roster, text: String) -> Dictionary:
	var ids:=[]
	var rest:=""
	var i:=0
	var category:=false
	var role_re:=RegEx.create_from_string("^("+ROLES+")")
	while i<text.length():
		var tail:=text.substr(i)
		var token:=roster.subject(tail)
		var role:=role_re.search(tail)
		if role:
			token=role.get_string()
		if token=="" or not _edge(text,i,token.length()):
			rest+=text[i]
			i+=1
			continue
		var group: Array=roster.category(token) if role else [roster.aliases[token]]
		if group.is_empty() or "" in group or group.any(func(id):return id in ids):return {}
		ids.append_array(group)
		category=category or role!=null
		i+=token.length()
		rest+="，"
	return {"groups":ids,"rest":rest,"category":category}


static func _location(s: GameState,text: String) -> Dictionary:
	var index:=Objective.new()
	index._index(s)
	var names:=Objective.ALIASES.keys()
	for key in index._places:
		names.append(index._places[key].name)
	if s.profile.work_id=="rostov-41":names.append_array(["米乌斯河","缪斯河","米乌斯","Mius"])
	var coords:=RegEx.create_from_string("(?i)(?:[a-f]\\.?)?[0-9]{1,3}\\.[0-9]{1,3}").search_all(text)
	for coord in coords:names.append(coord.get_string())
	names.sort_custom(func(a,b):return a.length()>b.length())
	for name in names:
		var word: String=name.replace(" ","")
		var pos:=text.findn(word)
		if pos<0 or not _edge(text,pos,word.length()):continue
		return {"place":name,"rest":text.erase(pos,word.length()).insert(pos,"，")}
	var front:=RegEx.create_from_string(FRONT).search(text)
	if front:return {"place":"前方","rest":text.erase(front.get_start(),front.get_string().length())}
	return {}


static func _trim(text: String) -> String:
	# 分段只从边缘剥离修饰，保留未识别的实词供核验。
	return RegEx.create_from_string("^(?:"+FILL+")+|(?:"+FILL+")+$").sub(text,"",true)


static func dangling(s: GameState, roster: Roster, fragment: String) -> bool:
	var subject:=_subjects(roster,fragment)
	if subject.is_empty():return false
	if not subject.groups.is_empty() and _trim(subject.rest)=="":return true
	var loc:=_location(s,subject.rest)
	return not loc.is_empty() and _trim(loc.rest)==""


static func read(s: GameState, roster: Roster, body: String, row: Dictionary, follow: bool) -> Dictionary:
	if RegEx.create_from_string(DENY).search(body):return {}
	var subject:=_subjects(roster,body)
	if subject.is_empty() or (not follow and subject.groups.is_empty()):return {}
	var loc:=_location(s,subject.rest)
	if loc.is_empty():return {}
	var rest: String=loc.rest
	var action:=""
	var verb:=""
	for k in TERMS:
		var hit:=RegEx.create_from_string(TERMS[k]).search(rest)
		if not hit:continue
		if action!="":return {}
		action=k
		verb=hit.get_string()
	var inferred:=false
	if action=="" and Language.CANON.has(row.get("action")):
		action=row.action
		verb=row.get("verb","")
		if verb=="":verb=_trim(rest)
		if Language.suggested(verb,{"action":action,"verb":verb})=="":return {}
		inferred=true
	if action=="" or verb=="" or rest.count(verb)!=1 or _trim(rest.replace(verb,"，"))!="":return {}
	if loc.place=="前方" and action not in ["clear","encircle"]:return {}
	var separate:=RegEx.create_from_string("各部|各自|各师|分别").search(body)!=null
	if separate and (loc.place!="前方" or subject.groups.is_empty()):return {}
	var result:={"groups":subject.groups,"category":subject.category,"action":action,"place":loc.place,"separate":separate}
	if inferred:result.interpretation=verb
	return result
