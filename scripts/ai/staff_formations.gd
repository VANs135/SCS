extends RefCounted

## 用当前阵营的算子库建立别名表。名册包含未入场编制，兵力池只收在场部队。
const Campaign=preload("res://scripts/ai/staff_campaign.gd")
const TYPES:={
	"pz":["装甲师","装甲","装师","装"], "sspz":["党卫军装甲师","SS装甲师","装甲师","装"],
	"tk":["坦克师","坦克","坦"], "mot":["摩托化师","摩步师","摩步","摩"],
	"inf":["步兵师","步师","步"], "rifle":["步兵师","步师","步","步枪师"],
	"mtn":["山地师","山地","山"], "cav":["骑兵师","骑"], "abn":["空降师","伞兵师"],
	"fjr":["伞兵团","伞团"], "fj":["伞兵团","伞团"], "pzbrgde":["装甲旅","装旅"]
}
const NAMED:={
	"wiking":["维京师","维金师","维京","维金","党卫军维京师","党卫军维金师","Wiking师"],
	"lah":["警卫旗队","警卫旗队师","LAH师"], "ss-ah":["警卫旗队","警卫旗队师"],
	"guards":["近卫装甲师","近卫师"], "43inf":["第43步兵师","43师","43步兵师","43步"],
	"7flg":["第7航空师直属部队","7Flg"], "22ll":["第22空运师直属部队","22LL"],
	"gpkil":["Kil战斗群","基尔战斗群"], "gpspui":["Spui战斗群","斯普伊战斗群"],
	"heinkekg":["海因克战斗群","海因克集群"],
	"33pz":["第33装甲团","33装甲团","33装团","33Pz"], "1inf":["1Inf"], "2inf":["2Inf"]
}
var members:={}
var aliases:={}
var names:=[]
var _division:=RegEx.create_from_string("^([0-9]+)([a-z]+)$")


static func key(s: GameState, uid: String) -> String:
	var d:=s.unit_def(uid)
	var raw:=str(d.get("formation",""))
	if s.profile.work_id=="it-never-snows" and d.side=="allied":
		var div:=str(d.get("division",""))
		if div.begins_with("attached to ") and not s.released_divisions.has(div):
			return ""
		match div:
			"Guards Armoured Division":return "guards"
			"43rd (Wessex) Infantry Division":return "43inf"
		var airborne=Campaign.DIVISIONS.find_key(div.trim_prefix("attached to "))
		return "" if airborne==null else str(airborne)
	var k:=raw.to_lower().replace(" ","").trim_suffix("-").trim_suffix("div")
	if k.begins_with("wiking"):return "wiking"
	if k.begins_with("lah"):return "lah"
	k=k.replace("motinf","mot").replace("gebmtn","mtn")
	# 旧版 ROS 存档把装甲师番号直接作为键。FJ 的纯数字团号需另设命名空间。
	if k.is_valid_int():return "fj:"+k
	if k.ends_with("pz") and k.trim_suffix("pz").is_valid_int() and k!="33pz":
		return k.trim_suffix("pz")
	return k


static func label(fid: String) -> String:
	if NAMED.has(fid):return NAMED[fid][0]
	if Campaign.NAMES.has(fid):return Campaign.NAMES[fid]
	if fid.is_valid_int():return "第"+fid+"装甲师"
	if fid.begins_with("fj:"):return fid.trim_prefix("fj:")+"编队"
	for t in TYPES:
		if fid.ends_with(t) and fid.trim_suffix(t).is_valid_int():
			return "第"+fid.trim_suffix(t)+TYPES[t][0]
	if fid.ends_with("kg"):return fid.trim_suffix("kg").capitalize()+"战斗群"
	return fid.to_upper()


func _register(fid: String, raw: String) -> bool:
	var forms: Array=NAMED.get(fid,[]).duplicate()
	var match_id:=_division.search(fid+"pz" if fid.is_valid_int() else fid)
	if Campaign.DIVISIONS.has(fid):
		forms.append(Campaign.NAMES[fid])
		if fid.ends_with("abn"):
			var n:=fid.trim_suffix("abn")
			for role in ["","空降","伞兵"]:
				forms.append_array([n+role+"师","第"+n+role+"师",role+n+"师"])
	elif forms.is_empty() and match_id and TYPES.has(match_id.get_string(2)):
		var n:=match_id.get_string(1)
		var kind:=match_id.get_string(2)
		for role in TYPES[kind]:
			forms.append_array([n+role,"第"+n+role])
		if TYPES[kind][0].ends_with("师"):
			forms.append_array([n+"师","第"+n+"师",n+kind,n+kind+"div"])
		if kind=="mtn":
			forms.append_array([n+"geb",n+"geb师",n+"gebdiv","第"+n+"geb师",n+"山地步兵师"])
		if kind=="sspz":
			forms.append_array(["党卫军第"+n+"装甲师","SS"+n+"装","SS"+n+"装甲师"])
		if kind in ["fjr","fj"]:
			forms.append("伞兵"+n+"团")
	elif fid.ends_with("kg"):
		forms.append(fid.trim_suffix("kg")+"战斗群")
	elif fid.begins_with("fj:"):
		forms.append(label(fid))
	elif forms.is_empty() and fid not in ["gren","jag","3gb","6gb","1rw","2rw"]:
		return false
	forms.append_array([raw,fid,label(fid)])
	for token in forms:
		var word:=str(token).to_lower().replace(" ","")
		if word.is_valid_int() or word.is_empty():continue
		aliases[word]=fid if aliases.get(word,fid)==fid else ""
	return true


func _init(s: GameState) -> void:
	var registered:={}
	for u in s.unit_defs:
		var d:=s.unit_def(u)
		if d.get("side")!=s.active_side:continue
		var fid:=key(s,u)
		if fid=="":continue
		var raw:=str(d.get("formation",""))
		if not registered.has(raw):
			registered[raw]=_register(fid,raw)
		if registered[raw] and s.unit_state.has(u) and s.is_on_map(u):
			members.get_or_add(fid,[]).append(u)
	names=aliases.keys()
	names.sort_custom(func(a,b):return a.length()>b.length())


## 兵种泛称选择整建制部队，不从其他师抽取个别坦克或步兵营。
func category(role: String) -> Array:
	var pool:=[]
	for fid in members:
		match role:
			"装甲部队","装甲师","坦克师","装甲各师","装甲集群":
				if fid.is_valid_int() or fid.ends_with("sspz") or fid.ends_with("tk") or fid.ends_with("pzbrgde") or fid=="33pz":
					pool.append(fid)
			"步兵师","步兵各师","步兵部队":
				if fid.ends_with("inf") or fid.ends_with("rifle"):
					pool.append(fid)
			"山地师":
				if fid.ends_with("mtn"):
					pool.append(fid)
	return pool


func subject(body: String) -> String:
	var lower:=body.to_lower()
	for token in names:
		if lower.begins_with(token):
			return token
	return ""
