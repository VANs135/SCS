extends RefCounted

## 模型给出原文片段和军事动作。本地保留原词、独立检查顺序及条件。
const NEXT:="^(收口以后|收口后|合围以后|拿下以后|得手以后|到位以后|到位后|完事儿后|完事后|完了以后|完成合围后|合围完成后|合围后|包围后|得手后|拿下后|夺取后|完成后|清理完毕后|肃清后|随后|接着|然后|再)"
const DESTROY:="^(?:将其|予以|就地|彻底|全部|集中兵力)?(?:歼灭|消灭|全歼|围歼|吃掉)(?:之|他们|敌人|敌军|残敌|被围之敌|包围圈内敌军|对方)?$"
const SCREEN:="^留(?:下|出)?(?:部分|一部)?步兵(?:负责)?(?:监视|看守|警戒|封锁)(?:敌军|残敌|包围圈)?$"
const SUPPLY:="^(?:(?:如果|若|一旦)?(?:补给线|补给线路|交通线|后路)(?:受到威胁|受威胁|被切断|中断|受阻|被阻断)(?:时)?[，,]?)?优先(?:恢复交通|疏通道路|打通补给线|恢复补给|保障补给)$"
const EXTRA:=["screen","supply","reduce"]
const CANON:={"relieve":"接防","advance":"挺进","encircle":"合围","capture":"夺取","clear":"肃清"}
const BAD:="拟令中的编制、动作或次序与原文不符，请核对各部任务。"


static func clean(text: String) -> String:
	return text.strip_edges().replace(" ","").replace("　","").replace("；","，").replace(";","，").replace(",","，").replace("。","，").trim_suffix("，").trim_suffix("！")


static func strip_intro(text: String, when: String) -> String:
	var raw:=RegEx.create_from_string("^(?:大肥鱼|参谋长|参谋)?[，：:]?(?:你记一下|记一下|听好|我说|麻烦你|请你)?[，：:]?").sub(text,"")
	if not raw.begins_with("你们"):raw=raw.trim_prefix("你")
	return strip_limit(raw.trim_prefix("请").trim_prefix("在"),when)


static func strip_limit(text: String, when: String) -> String:
	if when=="":return text
	var trimmed:=RegEx.create_from_string("在?"+when+"内?").sub(text,"")
	return trimmed.trim_prefix("，").trim_suffix("，")


static func split(text: String) -> Array:
	var parts:=[]
	for item in clean(text).split("，",false):
		# 条件与处置合在一起，避免把“优先恢复交通”误分给另一支部队。
		if not parts.is_empty() and item.begins_with("优先") and RegEx.create_from_string(SUPPLY).search(parts.back()+"，"+item):
			parts[-1]+="，"+item
			continue
		var pieces:=RegEx.create_from_string("(?<=.)(?=然后|随后|接着|再(?:向|往|歼灭|消灭|全歼|挺进|夺取))").sub(item,"|",true)
		parts.append_array(pieces.split("|",false))
	return parts


static func align(text: String, when: String, model: Dictionary) -> Dictionary:
	var fragments:=split(text)
	var tokens:=[]
	if model.is_empty():
		for raw in fragments:
			tokens.append({"text":raw})
	else:
		for row in model.orders:
			var original:=clean(row.text)
			if tokens.is_empty():original=strip_intro(original,when)
			if original.is_empty():return {"error":BAD}
			tokens.append({"text":original,"action":row.action,"verb":row.get("verb","")})
		# 允许模型把连续动作拆在无标点处。不得跳过任何实词或改换顺序。
		var combined:=""
		for part in tokens:combined+=part.text
		if combined.replace("，","")!=clean(text).replace("，",""):
			return {"error":BAD}
	if tokens.is_empty() or tokens.size()>(10 if model.is_empty() else 5):
		return {"error":"每道命令最多五项，请分开下令。"}
	return {"tokens":tokens}


## 模型可以指出本地词典未收录的动词，但不能替换目标、条件、否定词或兵力。
static func suggested(body: String, row: Dictionary) -> String:
	var verb: String=row.get("verb","")
	if not CANON.has(row.get("action")) or not RegEx.create_from_string("^[一-龥]{1,6}$").search(verb):
		return ""
	if body.count(verb)!=1 or RegEx.create_from_string("不|勿|别|禁|撤|退|停|待|若|如|先|再|后|等|换|只|仅|除|绕|避|放弃|取消|暂缓|师|团|军|旅|部队|营|桥|城|河|方向|附近|当面|前方|正面|阶段|回合").search(verb):
		return ""
	if body.begins_with(verb) or body.ends_with(verb):
		return body.replace(verb,CANON[row.action])
	# 模型可能只摘录动词，而把“去、前去”等口语修饰留在片段中。
	var lead:=body.left(body.find(verb))
	if lead in ["去","去给我","前去","赶去","务必","马上","尽快","先去"]:
		return body.trim_prefix(lead).replace(verb,CANON[row.action])
	return ""
