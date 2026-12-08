class_name SeriesRules
extends RefCounted

## SCS 1.8 通规集：条款登记表 + 一次性覆盖编译。
##
## 登记表（data/series/scs-1.8.json 的 `values`）是唯一的数值来源：
## 每条都有 `rule`（通规条款号）与 `overridableAt`（允许覆盖到哪一层，
## 空数组 = 通规固定值，任何作品都不得改）。
##
## 编译口径照 OCS v4.3 的 compiled_ruleset：
##   1) 层的顺序只能是 series(0) → work(1) → scenario(2)，不得倒退；
##      同一层可出现多次，按出现顺序叠加（后写的覆盖先写的）；
##   2) 覆盖只能落在已登记键上，未登记键必须显式 `add`；
##   3) 覆盖的 `rule` 必须带该层自己的前缀（作品如 "INS"、"Rostov"）；
##   4) 编译即冻结，之后只读，没有运行期兜底。
##
## 这个对象只答"任何 SCS 作品都相同"的问题。作品的表（CRT、TEC、天气、
## 炮击、空降…）仍在 scripts/works/<work>。

const DEFAULT_PATH := "res://data/series/scs-1.8.json"
const LAYER_ORDER := {"series": 0, "work": 1, "scenario": 2}

var data: Dictionary = {}
var loaded := false
## 生效值：key -> {value, layer, rule, added}。只能经 value_of / origin 读，
## origin 返回副本，外部改不到已编译的值。
var _values: Dictionary = {}
var errors: Array = []
var frozen := false


func load_all(path: String = DEFAULT_PATH) -> bool:
	data = _read_json(path)
	loaded = not data.is_empty()
	if not loaded:
		push_error("SCS series data missing: " + path)
		return false
	return compile([])


func _read_json(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var parsed = JSON.parse_string(f.get_as_text())
	return parsed if parsed is Dictionary else {}


func version() -> String:
	return str(data.get("version", ""))


# ---------------------------------------------------------------- 登记表与编译

func registry() -> Dictionary:
	return data.get("values", {})


func has_key(key: String) -> bool:
	return registry().has(key)


## 某条登记项：{value, rule, overridableAt}。
func entry(key: String) -> Dictionary:
	return registry().get(key, {})


func overridable_at(key: String) -> Array:
	return entry(key).get("overridableAt", [])


## 把作品/剧本覆盖编译进生效值。失败返回 false，errors 里有 {code, key, message}。
func compile(overlays: Array) -> bool:
	errors = []
	_values = {}
	if registry().is_empty():
		_fail("series:empty-registry", "", "通规登记表为空：文件缺 values 或格式不对")
		frozen = true
		return false
	for key: String in registry():
		var e: Dictionary = registry()[key]
		var rule := str(e.get("rule", ""))
		if not rule.begins_with("SCS 1.8"):
			_fail("series:rule-prefix", key, "通规值缺 SCS 1.8 条款出处")
			continue
		_values[key] = {"value": e.get("value"), "layer": "series", "rule": rule, "added": false}
	var previous := "series"
	for overlay_value: Variant in overlays:
		if not overlay_value is Dictionary:
			_fail("ruleset:layer", "", "覆盖层必须是对象")
			continue
		var overlay: Dictionary = overlay_value
		var layer := str(overlay.get("layer", ""))
		if not LAYER_ORDER.has(layer):
			_fail("ruleset:layer", layer, "未知的覆盖层")
			continue
		if LAYER_ORDER[layer] < LAYER_ORDER[previous]:
			_fail("ruleset:layer-order", layer, "覆盖层不得倒退")
			continue
		previous = layer
		_apply_overlay(overlay, layer)
	frozen = true
	return errors.is_empty()


func _apply_overlay(overlay: Dictionary, layer: String) -> void:
	var prefix := str(overlay.get("rulePrefix", ""))
	var constants: Dictionary = overlay.get("constants", {})
	var adding := bool(overlay.get("add", false))
	for key: String in constants:
		var e: Variant = constants[key]
		if not e is Dictionary:
			_fail("ruleset:value", key, "覆盖项必须是对象")
			continue
		var rule := str(e.get("rule", ""))
		if prefix != "" and not rule.begins_with(prefix):
			_fail("ruleset:rule-prefix", key, "覆盖的条款出处须带 %s 前缀" % prefix)
			continue
		if not _values.has(key):
			# 通规集没登记的键，只有作品层能用「本作条款前缀」自证出处后新增
			# （12.2 断补效果、作品自定口径就属于这一类）；其它一律报未知键。
			var work_defined := adding or (layer == "work" and prefix != "" and rule.begins_with(prefix))
			if not work_defined:
				_fail("ruleset:unknown-key", key, "覆盖了未登记的通规值")
				continue
			_values[key] = {"value": e.get("value"), "layer": layer, "rule": rule, "added": true}
			continue
		if not overridable_at(key).has(layer):
			_fail("ruleset:not-overridable", key, "%s 层无权覆盖该通规值" % layer)
			continue
		_values[key] = {"value": e.get("value"), "layer": layer, "rule": rule, "added": false}


func _fail(code: String, key: String, message: String) -> void:
	errors.append({"code": code, "key": key, "message": message})


## 生效值（编译后）；未登记返回 fallback。
func value_of(key: String, fallback = null):
	if _values.has(key):
		return _values[key].get("value")
	if registry().has(key):
		return registry()[key].get("value")
	return fallback


## 该值的出处与层（副本）；给 UI/调试看，判定不看它。
func origin(key: String) -> Dictionary:
	var e: Dictionary = _values.get(key, {})
	return e.duplicate(true)


## 全部生效值（副本）。
func all_values() -> Dictionary:
	return _values.duplicate(true)


# ---------------------------------------------------------------- 通规读数

func zoc_mp_cost() -> float:
	return float(value_of("zoc.mpCost", 0))


func overrun_mp_cost() -> float:
	return float(value_of("overrun.mpCost", 0))


## 6.0c：目标格地形花费超过这个数就不能突袭进去。
func overrun_max_target_terrain_mp() -> float:
	return float(value_of("overrun.maxTargetTerrainCost", 0))


func rounding() -> String:
	return str(value_of("rounding.mode", "half_up"))


func standard_phases() -> Array:
	return value_of("phases.standard", []) as Array


func zoc_requires_printed_attack() -> int:
	return int(value_of("zoc.requiresPrintedAttackAtLeast", 1))


func zoc_blocks_supply() -> bool:
	return bool(value_of("zoc.blocksSupply", true))


func retreat_loss_per_zoc_hex() -> int:
	return int(value_of("zoc.retreatLossPerHex", 1))


## 9.0b：撤退经过一个「费用没走完」的格，损失几点。
func retreat_loss_per_unfinished_hex() -> int:
	return int(value_of("combat.retreatLossPerUnfinishedHex", 1))


func overrun_prohibited_from_zoc() -> bool:
	return bool(value_of("zoc.prohibitsOverrunAtStart", true))


## 12.2 只写「游戏规则会特殊说明断补的效果」：断补口径属专规，通规集不供值。
## 作品没声明就按「无断补效果」的中性值，不替作品发明惩罚。
func oos_effect(key: String, fallback):
	return value_of("effects.oos." + key, fallback)


func oos_attack_multiplier() -> float:
	return float(oos_effect("attack", 1.0))


func oos_defense_multiplier() -> float:
	return float(oos_effect("defense", 1.0))


func oos_movement_multiplier() -> float:
	return float(oos_effect("movement", 1.0))


func oos_barrage_allowed() -> bool:
	return bool(oos_effect("barrage", true))


func oos_has_zoc() -> bool:
	return bool(oos_effect("zoc", true))


func oos_can_exploit() -> bool:
	return bool(oos_effect("exploit", true))


## SCS 7.4 标准取整：0.01–0.49 下取，0.50–0.99 上取。
## 表名未知时按 half-up，不静默改战斗列。
func round_ratio(value: float) -> int:
	match rounding():
		"floor", "down":
			return int(floor(value))
		"ceil", "up":
			return int(ceil(value))
		_:
			return int(floor(value + 0.5))
