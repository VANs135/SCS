extends RefCounted

## 地形名的中文显示，只服务界面；规则判定一律用地形原文，不读这张表。
## 收录四作地图与 TEC 里出现过的地形名，未收录的原样返回，避免界面出现空白。

const ZH := {
	"Open": "开阔地",
	"Clear": "开阔地",
	"Village": "村庄",
	"Village or Fort": "村镇",
	"City": "城市",
	"Woods": "树林",
	"Light Woods": "疏林",
	"Heavy Woods": "密林",
	"Forest": "森林",
	"Orchard": "果园",
	"Dunes": "沙丘",
	"Marsh": "湿地",
	"Swamp": "沼泽",
	"Hills": "丘陵",
	"Polder": "圩田",
	"Water": "水域",
	"Sea": "海面",
	"Full-Hex Bridge": "全格桥",
	"Full Hex Bridge": "全格桥",
	"Hexside Bridge": "格边桥",
	"Road": "道路",
	"Highway": "干线公路",
	"Canal": "运河",
	"Primary or Secondary Road": "主要或次要道路",
	"Track": "小径",
	"Railroad": "铁路",
	"River": "河流",
	"Minor River": "次要河流",
	"Major River": "主要河流",
	"Major River/Sea": "主要河流／海",
	"Sea Hexside": "海面格边",
	"Lake Hexside": "湖面格边",
	"Sea Line": "海线",
	"Ferry": "渡口",
	"River Ferry": "河上渡口",
	"other Ferry": "其他渡口",
	"Field Works": "野战工事",
	"Fort": "要塞",
	"Prohib. Hexside": "禁止通行的格边",
	"Dutch Supply": "荷兰补给点",
	"Piers, Buildings": "码头／建筑",
	"Airfield": "机场",
	"Border": "边界",
	"Entry Area": "入场区",
}

## 没有任何地形修正时，气泡地形行统一写这个词。
const NEUTRAL := "开阔地"


static func zh(name: String) -> String:
	var key := name.strip_edges()
	if key == "":
		return ""
	return str(ZH.get(key, key))


## 该地形是否就是“无修正”的底地形（Open / Clear）。
static func is_neutral(name: String) -> bool:
	return name.strip_edges() in ["Open", "Clear"]
