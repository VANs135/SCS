class_name RostovProfile
extends WorkProfile

## Rostov '41 work profile (SCS 1.8).
## Only values and hooks that really differ by work live here.

const WORK_ID := "rostov-41"
const STACK_LIMIT := 3
const AIR_STRIKE_RATING_AXIS := 4
const AIR_STRIKE_RATING_SOVIET := 3
const HexGridScript = preload("res://scripts/core/hexgrid.gd")

var reconstructions: Array = []   # ROS-1.7: {id, side, turn}
## ROS-2.1 (B) 值：某方曾经"同时控制"过的多格地点（name -> true）。
var _coheld: Dictionary = {}      # side -> {location_name: true}


func _init() -> void:
	work_id = WORK_ID
	data_dir = "res://data/works/rostov/"
	map_image = "res://assets/map/rostov.png"
	load_work(data_dir)
	# 默认可开局剧本由 work.json 的 defaultScenario 给出：L2 不留剧本号。
	default_scenario_id = str(work_data.get("defaultScenario", "")) \
			if FileAccess.file_exists(data_dir + "map.json") else ""


func stacking_limit() -> int:
	return STACK_LIMIT


## 本作 PVE 一直默认玩家指挥苏军（轴心交给 AI）；INS 没有这个偏好。
func default_player_side() -> String:
	return "soviet"


func side_color(side: String) -> Color:
	if side == "axis":
		return Color(0.42, 0.44, 0.35)
	if side == "soviet":
		return Color(0.63, 0.29, 0.22)
	return super.side_color(side)


## 盘面胜利点用红/蓝识别：德军红、苏军蓝（四作统一口径）；不走单位条的低对比身份色。
func vp_color(side: String) -> Color:
	if side == "axis":
		return Color(0.78, 0.16, 0.16)
	if side == "soviet":
		return Color(0.12, 0.36, 0.78)
	return super.vp_color(side)


func side_ids() -> Array:
	return ["axis", "soviet"]


func side_name(side: String) -> String:
	if side == "axis":
		return "德军"
	if side == "soviet":
		return "苏军"
	return side


func objective_side() -> String:
	return "axis"


func default_weather() -> String:
	# ROS 1.8：开局是 Clear（全年 Clear→Mud→Clear→Freeze）；2.4 的自动 Freeze 由剧本数据给。
	return "clear"


func phase_order(side: String) -> Array:
	if side == "axis":
		return ["reinforcement", "preBarrage", "movement", "barrage",
			"combat", "exploitation", "supply", "cleanup"]
	return ["reinforcement", "movement", "barrage", "combat",
		"exploitation", "supply", "cleanup"]


func phase_label(id: String) -> String:
	match id:
		"preBarrage": return "德军炮击"
		"barrage": return "炮击"
	return super.phase_label(id)


func barrage_phases(side: String) -> Array:
	return ["preBarrage", "barrage"] if side == "axis" else ["barrage"]


func air_strike_phases(side: String) -> Array:
	return ["preBarrage", "barrage", "movement", "exploitation"] \
		if side == "axis" else ["barrage"]


func air_strike_requires_spotter(_side: String) -> bool:
	return true


func air_strike_spotter_radius(_side: String) -> int:
	return 3


func exploitation_allowed(weather_name: String) -> bool:
	# ROS 1.8: no exploitation in Mud.
	return weather_name != "mud"


func terrain_mp(tec: Dictionary, terrain: String, weather_name: String, motorized: bool = false,
		_unit_def: Dictionary = {}) -> float:
	return RostovTables.terrain_mp(tec, terrain, weather_name, motorized)


func road_mp(tec: Dictionary, kind: String, weather_name: String, motorized: bool = false) -> float:
	return RostovTables.road_mp(tec, kind, weather_name, motorized)


func combat_shift(terrain: String, tec: Dictionary) -> int:
	return RostovTables.combat_shift(terrain, tec)


func barrage_mod(terrain: String, tec: Dictionary) -> int:
	return RostovTables.barrage_mod(terrain, tec)


## ROS-1.3a: multiple terrain types use the best for defense (including
## barrage) and the worst for movement. Movement is handled by terrain_mp().
func hex_combat_shift(terrain_names: Array, tec: Dictionary) -> int:
	var best := 0
	var found := false
	for name in terrain_names:
		var shift := combat_shift(str(name), tec)
		if not found:
			best = shift
			found = true
		else:
			best = mini(best, shift)
	return best


func hex_barrage_mod(terrain_names: Array, tec: Dictionary) -> int:
	var best := 0
	var found := false
	for name in terrain_names:
		var mod := barrage_mod(str(name), tec)
		if not found:
			best = mod
			found = true
		else:
			best = maxi(best, mod)
	return best


func overrun_state(terrain: String, tec: Dictionary) -> int:
	return RostovTables.overrun_state(terrain, tec)


func overrun_approach_allowed(state, from_hx: String, target_hx: String) -> bool:
	var kind: String = state.edge_kind(from_hx, target_hx)
	for pair in [["major_river", "Major River"], ["minor_river", "Minor River"], ["sea", "Sea Hexside"]]:
		if kind.contains(pair[0]):
			return overrun_state(pair[1], state.tec) != 0
	return true


## TEC 的 P 图例只规定被迫穿越禁入格边时消灭。
func retreat_eliminates_unit(state, uid: String, hx: String, outward: Array) -> bool:
	for nb in outward:
		if state.edge_cost(hx, nb, state.unit_def(uid), uid) >= IMPASSABLE:
			return true
	return false


# ---------------------------------------------------------------- ROS 1.1 / 1.8
## 先手骰：每回合双方各掷 1 骰，晴天德军 +1；高者先动、差额即先手方空袭
## 标记（上限 3）；平手沿用上回合先手且都不给空袭。
func rolls_initiative() -> bool:
	return true


## ROS 1.1/1.8：晴天只有德军先手骰 +1；苏军不加。
func initiative_german_bonus(weather_name: String, side: String = "") -> int:
	if side != "" and side != "axis":
		return 0
	return 1 if weather_name == "clear" else 0


func initiative_air_max() -> int:
	return 3


## 天气：印在图下 Turn Record Chart 的格子，只有 4/8/11 回合带括号数字。
## 掷 1 骰落在段内才切换，否则维持原天气（罗斯托夫 1.8）。
func rolls_weather() -> bool:
	return true


func has_weather() -> bool:
	return true


func weather_roll_for(turn: int) -> Dictionary:
	match turn:
		4:
			return {"state": "mud", "min": 4, "max": 6}
		8:
			return {"state": "clear", "min": 4, "max": 6}
		11:
			return {"state": "freeze", "min": 4, "max": 6}
	return {}


## ROS 1.6：入场格不得被炮击/空袭瞄准。
func entry_hexes_immune() -> bool:
	return true


## ROS 1.7：德军回 A–C，苏军回 F–G。
func reconstruction_areas(side: String) -> Array:
	if side == "axis":
		return ["A", "B", "C"]
	if side == "soviet":
		return ["F", "G"]
	return []


## ROS 1.6 标记印值：德军空袭 4、苏军 3（ROSM-010 / ROSM-011）。
func air_strike_rating(side: String) -> int:
	return AIR_STRIKE_RATING_AXIS if side == "axis" else AIR_STRIKE_RATING_SOVIET


func barrage_max_per_target() -> int:
	return 3


## 罗斯托夫没有 3.3 的移区，但增援必须由玩家在阶段里自己摆进入场区。
func reinforcement_window() -> bool:
	return true


## ROS-1.5: OOS is x1/2 attack, defense, movement with no barrage/exploit/ZOC。
## 数值登记在下面的 rules_overlay 里，运行时从编译后的规则集读。


## ROS-1.2a: 堆叠只在「玩家回合结束」和「任何战斗/突袭瞬间」查。移动、
## 进击等阶段末不查，否则本可在下一阶段拆开的堆会被提前 DG 并丢 Exploit。
func overstack_check_phases(_side: String = "") -> Array:
	return ["cleanup"]


## ROS-1.8: Deep Freeze opens major rivers at +2 MP; Mud makes minor rivers
## +2 MP. Otherwise major rivers are impassable and minor rivers are +1.
func edge_cost(kind: String, weather_name: String, _unit_def: Dictionary = {}) -> float:
	if kind == "":
		return 0.0
	# Whole-hex Sea and sea hexsides are engine markers; no unit may cross.
	if kind.contains("sea"):
		return IMPASSABLE
	if kind.contains("bridge"):
		return 0.0
	if kind.contains("major_river"):
		return 2.0 if weather_name == "freeze" else IMPASSABLE
	if kind.contains("minor_river"):
		return 2.0 if weather_name == "mud" else 1.0
	return 0.0


## ROS-1.3b: attacking across a major river needs a bridge or Deep Freeze;
## crossing a minor river or an open major river halves the attack.
func can_attack_across_edge(kind: String, weather_name: String) -> bool:
	if kind.contains("sea"):
		return false
	if kind.contains("major_river"):
		return kind.contains("bridge") or weather_name == "freeze"
	return true


func attack_across_edge_multiplier(kind: String, weather_name: String) -> float:
	if kind.contains("sea"):
		return 0.0
	if kind.contains("minor_river"):
		return 0.5
	if kind.contains("major_river") \
			and (kind.contains("bridge") or weather_name == "freeze"):
		return 0.5
	return 1.0


## ROS-1.6/DG: half attack, defense, movement and barrage; no ZOC, no exploit.
func dg_attack_multiplier() -> float:
	return 0.5


func dg_defense_multiplier() -> float:
	return 0.5


func dg_movement_multiplier() -> float:
	return 0.5


func dg_barrage_multiplier() -> float:
	return 0.5


func dg_has_zoc() -> bool:
	return false


func dg_can_exploit() -> bool:
	return false


func artillery_cap(side: String, weather_name: String, roll: int) -> int:
	if weather_name == "freeze" and side == "axis":
		return int(ceil(roll / 2.0))
	if weather_name == "mud":
		return int(ceil(roll / 2.0))
	return 999


func artillery_cap_roll_needed(side: String, weather_name: String) -> bool:
	if weather_name == "freeze":
		return side == "axis"
	if weather_name == "mud":
		return true
	return false


func air_strike_limit(_side: String, weather_name: String) -> int:
	return 1 if weather_name == "mud" else 999


## ROS-1.6: a barrage needs a friendly unit adjacent to the target; the firing
## artillery can spot for itself when the target is adjacent to it.
func barrage_requires_spotter(_side: String) -> bool:
	return true


## ROS-1.6e: every barrage aimed at one hex must be committed before the first
## one is resolved. The shell collects the guns up front, so the gate is on.
func barrage_declaration_required() -> bool:
	return true


## ROS-1.6b: German Air Strikes may interrupt a Soviet phase.
func air_strike_interrupt_side() -> String:
	return "axis"


## ROS-1.6: the work's barrage table is the SCS-style rating-2 model.
func _rating_minus_two(rating: int, roll: int, mod: int) -> Dictionary:
	var modified := roll + mod
	return {
		"modified": modified,
		"dg": modified <= rating,
		"step": modified <= rating - 2,
	}


func barrage_result(_unit_def: Dictionary, rating: int, roll: int, mod: int) -> Dictionary:
	return _rating_minus_two(rating, roll, mod)


## 1.6：炮击与空袭共用同一张 DG 表。
func barrage_table_kind() -> String:
	return "barrage"


func barrage_table_notes() -> Array:
	return [
		"每次炮击 / 空袭掷 1d6 + 地形修正 ≤ 炮击值 → 整格 DG；修正后比评值低 2 或更多 → 另掉一步（1.6）。",
		"掉步只落在满编两步单位上；炮兵的目标方选单位、空袭的射击方选单位；最后一步不会被弹幕消灭。",
		"同一次不能把多门炮的评值相加；同一格的多门炮须在第一次结算前全部声明（1.6e）。",
		"炮击需与目标相邻的友军观测（1.6）。",
		"每回合能用几次炮击另按 1.6 掷骰（泥泞 / 严寒折半），与本表判定骰无关。",
	]


func air_strike_result(_side: String, rating: int, roll: int, mod: int) -> Dictionary:
	return _rating_minus_two(rating, roll, mod)


func air_step_loss_chooser() -> String:
	return "firing"  # 1.6e


func attack_multiplier(unit_def: Dictionary, side: String, weather_name: String) -> float:
	var v := 1.0
	if weather_name == "mud" and bool(unit_def.get("motorized", false)):
		v *= 0.5
	if weather_name == "freeze" and side == "axis" \
			and str(unit_def.get("class", "")) in ["armor", "recon"]:
		v *= 0.5
	return v


func defense_multiplier(unit_def: Dictionary, side: String, weather_name: String) -> float:
	if weather_name == "freeze" and side == "axis" \
			and str(unit_def.get("class", "")) in ["armor", "recon"]:
		return 0.5
	return 1.0


func retreat_steps(weather_name: String, steps: int) -> int:
	return 1 if weather_name == "mud" and steps > 1 else steps


func count_offmap_as_loss(side: String, _entry: Dictionary) -> bool:
	return side == "axis"


## ROS-1.2a replaces SCS 4.0a's destruction with DG for overstacking.
## 1.2a 的检查时点是玩家回合结束与任何战斗/突袭瞬间，不是撤退结束本身；
## 撤退造成的超堆叠留到这些时点（或清理阶段）再 DG。
func overstack_effect(context: String) -> String:
	if context == "retreat":
		return "none"
	return "dg"


## ROS 1.2a: a stack over the limit at the end of the player turn is DG.
func overstack_check_turn_end() -> bool:
	return true


## ROS 1.2a：相位结束、以及“任何战斗或突袭瞬间”都要查堆叠，整堆 DG。
func checks_overstack_at_combat() -> bool:
	return true


## ROS-2.x: VP locations, entry/control split and German loss penalties.
## This belongs to the work, not to GameState.
## PVE AI 简报（见 docs/PVE-AI-方案-2026-12-15.md 第四、六节）：只读剧本
## 原文，把 2.1 胜利点地点摊成加权目标格；坐标与权重全部来自 locations。
func ai_brief(state, side: String) -> Dictionary:
	if state == null:
		return {}
	var vic = state.scenario.get("victory", {})
	if not (vic is Dictionary):
		return {}
	var targets: Array = []
	for loc in vic.get("locations", []):
		if not (loc is Dictionary):
			continue
		var w := maxf(1.0, float(loc.get("vp", 1)))
		if bool(loc.get("entryOnly", false)):
			w = maxf(w, 1.5)
		var label := str(loc.get("name", ""))
		for hx in loc.get("hexes", []):
			var h := str(hx)
			if state.hexes.has(h):
				targets.append({"hex": h, "weight": w, "label": label})
	var notes: Array = []
	if bool(vic.get("lossPenalty", true)):
		notes.append("装甲/炮兵损失按 2.1 扣分，避免无谓消耗")
	notes.append("胜利点地点归 %s 计分，苏军须夺占，轴心须固守" % objective_side())
	notes.append("一次性进入奖励与地点控制分分开记账；地点失守只降为 enterVp，不抹掉进入奖励")
	if str(vic.get("westPenalty", "")) == "any":
		notes.append("2.2：河西有任何苏军则德军总扣 1 分（不分补给）")
	elif bool(vic.get("lossPenalty", true)):
		notes.append("苏军滞留 Krinka/Mius 河西且有补给会逐枚扣德军 1 分")
	return {"source": "rostov", "targets": targets, "notes": notes,
		"plans": _ai_brief_plans(state.scenario, side)}


func _ai_brief_plans(sc: Dictionary, side: String) -> Array:
	var sid := str(sc.get("scenarioId", "")) if sc is Dictionary else ""
	if sid == "2.2":
		return [
			{"id": "seven_items", "side": "axis", "historical": true,
				"label": "七项各 1 分：塔甘罗格/Krym/新切尔卡斯克/库伊贝舍沃/马洛奇斯佳科沃/斯大林诺 + 进入罗斯托夫；德净得 5 分胜"},
			{"id": "soviet_west_penalty", "side": "soviet",
				"label": "压低德军得分，并让任一苏军留在河西触发德军总扣 1 分"},
		]
	var soviet_text := "先找最短改变胜负路径：夺回一个关键城格、让河西有补给苏军滞留、增加德军装甲/炮兵计分损失"
	if sid == "2.4":
		soviet_text += "；2.4 ≤10 苏胜、11–13 平"
	return [
		{"id": "fast_rostov", "side": "axis", "historical": true,
			"label": "快进罗斯托夫拿进入奖励(+3)再争全城 15 分；比较有限夺点/全城/守终局净收益，估算守城失兵风险与撤出保留分数"},
		{"id": "full_city_hold", "side": "axis",
			"label": "完整控制罗斯托夫 5 格并守到终局（15 分）；曾同时控全城后失守仍留 5 分进入奖励"},
		{"id": "limited_points", "side": "axis",
			"label": "保周边高价值地点与已有分数，未备时不一味投入全城"},
		{"id": "soviet_counter", "side": "soviet", "label": soviet_text},
	]


## 终局投影：compute_vp 只在 game_over 计河西苏军扣分；AI 计划需要看到当前
## 已成立的河西风险，否则苏军会把“本回合已有河西部队”留到最后才发现。
func _ai_projected_vp(state) -> Dictionary:
	var base: Dictionary = compute_vp(state)
	var vp := int(base.get("vp", 0))
	var extra: Array = []
	if not state.game_over:
		var vic: Dictionary = state.scenario.get("victory", {})
		var west_model := str(vic.get("westPenalty", "perUnit"))
		var supplied_only := west_model == "perUnit"
		var west_n := soviet_west_vp_penalty(state, supplied_only)
		var west := west_n if supplied_only else (1 if west_n > 0 else 0)
		if west > 0:
			vp -= west
			extra.append("河西苏军投影 -%d" % west)
	return {"vp": vp, "base_vp": int(base.get("vp", 0)), "extra": extra}


## 判胜对照（新 AI 方案）：把 2.x 的 VP 分档、地点目标与剩余回合交给 AI，
## 地点分/进入奖励分开，另给 2.1/2.3/2.4 的快进/全城/守终局/有限目标胜法。
func ai_victory(state, side: String) -> Dictionary:
	if state == null:
		return {}
	var vp_out: Dictionary = compute_vp(state)
	var vp := int(vp_out.get("vp", 0))
	var proj := _ai_projected_vp(state)
	var proj_vp := int(proj.get("vp", vp))
	var score := proj_vp if side == "axis" else -proj_vp
	var vic = state.scenario.get("victory", {})
	var bands: Array = []
	var raw: Array = vic.get("thresholds", []) if vic is Dictionary else []
	var prev: int = -999
	for t in raw:
		if not (t is Dictionary):
			continue
		var hi := int(t.get("max", 999))
		var text := str(t.get("text", ""))
		if side == "axis":
			bands.append({"min": prev, "max": hi, "text": text})
		else:
			bands.append({"min": -hi, "max": -prev, "text": text})
		prev = hi + 1
	if side != "axis":
		bands.sort_custom(func(a, b): return int(a["min"]) < int(b["min"]))
	var paths: Array = []
	if vic is Dictionary:
		var objective := objective_side()
		for loc in vic.get("locations", []):
			if not (loc is Dictionary):
				continue
			var hexes: Array = []
			var held_count := 0
			for hx in loc.get("hexes", []):
				var h := str(hx)
				if state.hexes.has(h):
					hexes.append(h)
					if str(state.control_of(h)) == objective:
						held_count += 1
			if hexes.is_empty():
				continue
			var loc_name := str(loc.get("name", ""))
			var entry_only := bool(loc.get("entryOnly", false))
			var entered: bool = bool(state.entered.get(objective, {}).get(hexes[0], false))
			if entry_only:
				for hx in hexes:
					if bool(state.entered.get(objective, {}).get(str(hx), false)):
						entered = true
						break
			var met_full := (held_count >= hexes.size()) if not entry_only else entered
			var met := met_full if side == "axis" else not met_full
			# (B) 已经保留的分不能再赚一次。反夺时也只能打掉满分与保留分之差。
			var retained := str(loc.get("initialOwner",""))==objective or bool(_coheld.get(objective,{}).get(loc_name,false))
			var swing := int(loc.get("vp",0))
			if not entry_only and (met_full or retained):
				swing -= int(loc.get("enterVp",0))
			var path := {"id": "loc:" + loc_name, "label": loc_name, "side": side,
				"hexes": hexes, "weight": maxf(1.0, float(loc.get("vp", 1))),
				"vp": int(loc.get("vp", 0)), "enter_vp": int(loc.get("enterVp", 0)),
				"entry_only": entry_only, "held": held_count >= hexes.size(), "swing": swing,
				"initial_owner": str(loc.get("initialOwner", "")),
				"met": met, "kind": "entry_only" if entry_only else "location",
				"progress": {"held_hexes": held_count, "total_hexes": hexes.size(),
					"entered": entered}}
			paths.append(path)
		# 河西苏军扣分作为威胁路径，供苏军保留、德军驱赶。
		var west_model := str(vic.get("westPenalty", "perUnit"))
		var supplied_only := west_model == "perUnit"
		var west_n := soviet_west_vp_penalty(state, supplied_only)
		var west_hexes: Array = []
		for uid in state.unit_state:
			if state.is_alive(uid) and state.unit_side(uid) == "soviet":
				var uh := str(state.unit_state[uid].get("hex", ""))
				if uh != "" and state.hexes.has(uh) and is_west_of_krinka_mius(state, uh):
					west_hexes.append(uh)
		if west_model != "" or west_n > 0 or bool(vic.get("lossPenalty", true)):
			paths.append({"id": "west_penalty", "label": "苏军滞留河西扣分",
				"side": "soviet" if side == "soviet" else "axis",
				"hexes": west_hexes, "weight": 1.0,
				"met": (west_n > 0) if side == "soviet" else (west_n == 0),
				"kind": "west_penalty", "progress": {"west_units": west_n, "model": west_model}})
		var last_turn: int = int(state.scenario.get("lastTurn", state.turn)) if state.scenario is Dictionary else int(state.turn)
		var win_plans: Array = []
		var sid := str(state.scenario.get("scenarioId", "")) if state.scenario is Dictionary else ""
		if sid in ["2.1", "2.3", "2.4"]:
			win_plans = [
				{"id": "fast_enter", "owner": "axis", "side": "axis",
					"label": "快进罗斯托夫拿一次性进入奖励，再视代价决定是否争全城",
					"mode": "all", "requires": ["loc:进入罗斯托夫"], "tier": 1,
					"latest_turn": last_turn, "historical": true},
				{"id": "full_city", "owner": "axis", "side": "axis",
					"label": "完整控制罗斯托夫并守到终局（地点分 15，进入奖励保留）",
					"mode": "all", "requires": ["loc:Rostov"], "tier": 3,
					"latest_turn": last_turn},
				{"id": "hold_lead", "owner": "axis", "side": "axis",
					"label": "守住已有地点分到终局，估算守城失兵风险后可撤出保分",
					"mode": "score", "tier": 2, "latest_turn": last_turn},
				{"id": "soviet_shortest", "owner": "soviet", "side": "soviet",
					"label": "最短改变胜负路径：反夺一个关键城格、保留河西有补给苏军、打击德军装甲/炮兵",
					"mode": "score", "tier": 2, "latest_turn": last_turn},
			]
		else:
			win_plans = [
				{"id": "seven_items", "owner": "axis", "side": "axis",
					"label": "七项各地 1 分，德净得 5 分胜", "mode": "score",
					"tier": 2, "latest_turn": last_turn, "historical": true},
				{"id": "soviet_west", "owner": "soviet", "side": "soviet",
					"label": "压低德军分并在河西保留任一苏军触发总扣 1 分", "mode": "score",
					"tier": 2, "latest_turn": last_turn},
			]
		var remaining := maxi(0, last_turn - int(state.turn) + 1)
		return {"source": "rostov", "side": side, "score": score, "vp": vp,
			"projected_vp": proj_vp, "projected": proj,
			"west_penalty_now": west_n, "west_penalty_model": west_model,
			"bands": bands, "paths": paths, "win_plans": win_plans,
			"remaining_turns": remaining, "last_turn": last_turn,
			"notes": ["罗斯托夫按轴心净分查档；苏军尽量压低轴心分",
				"进入奖励一次性保留，地点失守只降为 enterVp"]}
	var last_turn2: int = int(state.scenario.get("lastTurn", state.turn)) if state.scenario is Dictionary else int(state.turn)
	return {"source": "rostov", "side": side, "score": score, "vp": vp,
		"projected_vp": proj_vp, "bands": bands, "paths": paths, "win_plans": [],
		"remaining_turns": maxi(0, last_turn2 - int(state.turn) + 1),
		"notes": ["罗斯托夫按轴心净分查档；苏军尽量压低轴心分"]}


func compute_vp(state) -> Dictionary:
	var vp := 0
	var details: Array = []
	var victory_cfg: Dictionary = state.scenario.get("victory", {})
	var objective := objective_side()
	var locs: Array = victory_cfg.get("locations", [])
	for loc in locs:
		var side := str(loc.get("side", objective))
		var side_entered: Dictionary = state.entered.get(side, {})
		if bool(loc.get("entryOnly", false)):
			# "Enter Rostov at any point": paid once for entering, never for control.
			for hx in loc.get("hexes", []):
				if side_entered.has(hx):
					var entry_vp := int(loc.get("vp", 0))
					if entry_vp > 0:
						details.append("%s +%d" % [loc.get("name", "?"), entry_vp])
						vp += entry_vp
					break
			continue
		var held := true
		for hx in loc.get("hexes", []):
			if state.control_of(hx) != side:
				held = false
		var award := 0
		if held:
			award = int(loc.get("vp", 0))
		elif str(loc.get("initialOwner", "")) == side \
				or bool(_coheld.get(side, {}).get(str(loc.get("name", "")), false)):
			# 2.1 的 (B) 分要求曾同时控制全地点。开局整组归属在首次易手前就已成立。
			award = int(loc.get("enterVp", 0))
		if award != 0:
			details.append("%s +%d" % [loc.get("name", "?"), award])
			vp += award
	# 2.1/2.3/2.4 罚德军装甲/炮兵损失；2.2 没有这条（剧本数据 lossPenalty=false）。
	if bool(victory_cfg.get("lossPenalty", true)):
		var loss: Dictionary = vp_loss_adjustment(state.eliminated)
		var loss_vp := int(loss.get("vp", 0))
		if loss_vp != 0:
			vp += loss_vp
			var detail := str(loss.get("detail", ""))
			if detail != "":
				details.append(detail)
	# 2.1: -1 per supplied Soviet west of the rivers; 2.2: a flat -1 if any (不分补给)。
	if bool(state.game_over):
		var west_model := str(victory_cfg.get("westPenalty", "perUnit"))
		var supplied_only := west_model == "perUnit"
		var west_n := soviet_west_vp_penalty(state, supplied_only)
		var west := west_n if supplied_only else (1 if west_n > 0 else 0)
		if west > 0:
			vp -= west
			details.append("苏军滞留 Krinka/Mius 河西 -%d" % west)
	return {"vp": vp, "details": details}


func vp_loss_adjustment(eliminated: Array) -> Dictionary:
	# German losses: full armor -1 each; every 2 artillery -1 (round up).
	var armor := 0
	var arty := 0
	for e in eliminated:
		if str(e.get("side", "")) != "axis":
			continue
		if str(e.get("class", "")) == "armor" and not bool(e.get("recon", false)) \
				and int(e.get("steps", 1)) >= 2:
			armor += 1
		elif bool(e.get("artillery", false)):
			arty += 1
	var loss := armor + int(ceil(arty / 2.0))
	return {"vp": -loss, "detail": ("德军损失 -%d" % loss) if loss > 0 else ""}


## ROS-2.2/R7：Krinka–Mius 河道，沿格边界顶点（角按屏幕坐标：E=0°、SE=60°、
## SW=120°、W=180°、NW=240°、NE=300°，y 向下）。
## 顶点链由 map.json 的 minor_river 格边经最短路抽出，缺口沿格边界补齐，
## 不自造跨格连线（生成脚本 _工作文件\kr_edge_path2.py、kr_edge_export.py）。
## 起点 14.32 东北（Krinka 源），经 27.20 三江口（Krinka 汇入 Mius），
## 终点 27.10 东北（入 Taganrog 湾）。
const KRINKA_MIUS_EDGE_PATH := [
	["15.33", "W"],
	["15.33", "SW"],
	["15.32", "W"],
	["15.32", "SW"],
	["15.32", "SE"],
	["16.31", "SW"],
	["15.31", "SE"],
	["16.30", "SW"],
	["15.30", "SE"],
	["16.29", "SW"],
	["17.29", "W"],
	["17.29", "SW"],
	["17.28", "W"],
	["17.28", "SW"],
	["17.28", "SE"],
	["18.27", "SW"],
	["19.27", "W"],
	["19.27", "SW"],
	["19.26", "W"],
	["19.26", "SW"],
	["19.26", "SE"],
	["20.25", "SW"],
	["21.25", "W"],
	["21.24", "NW"],
	["22.24", "W"],
	["22.24", "SW"],
	["23.24", "W"],
	["23.24", "SW"],
	["23.24", "SE"],
	["24.23", "SW"],
	["25.23", "W"],
	["25.23", "SW"],
	["25.22", "W"],
	["25.22", "SW"],
	["25.22", "SE"],
	["26.21", "SW"],
	["27.21", "W"],
	["27.21", "SW"],
	["27.20", "W"],
	["27.20", "SW"],
	["27.20", "SE"],
	["28.19", "SW"],
	["27.19", "SE"],
	["28.18", "SW"],
	["27.18", "SE"],
	["28.17", "SW"],
	["27.17", "SE"],
	["28.16", "SW"],
	["27.16", "SE"],
	["28.15", "SW"],
	["28.14", "W"],
	["28.14", "SW"],
	["27.14", "SE"],
	["28.13", "SW"],
	["27.13", "SE"],
	["28.12", "SW"],
	["27.12", "SE"],
	["28.11", "SW"],
	["27.11", "SE"],
]

const KRINKA_MIUS_R := 59.7   # map.json meta.size_R
const KRINKA_MIUS_CORNER_DEG := {
	"E": 0.0, "SE": 60.0, "SW": 120.0, "W": 180.0, "NW": 240.0, "NE": 300.0,
}

var _krinka_mius_px: Array = []
var _krinka_west_cache: Dictionary = {}


func _krinka_mius_line(hexes: Dictionary) -> Array:
	if not _krinka_mius_px.is_empty():
		return _krinka_mius_px
	for item in KRINKA_MIUS_EDGE_PATH:
		var h: Dictionary = hexes.get(str(item[0]), {})
		if h.is_empty():
			continue
		var rad := deg_to_rad(float(KRINKA_MIUS_CORNER_DEG.get(str(item[1]), 0.0)))
		_krinka_mius_px.append(Vector2(
			float(h["cx"]) + KRINKA_MIUS_R * cos(rad),
			float(h["cy"]) + KRINKA_MIUS_R * sin(rad)))
	return _krinka_mius_px


## 规则原文 "west of the Krinka and Mius rivers (south of xx.30)"：
## 边界就是河道折线本身（按格心判侧，不跨格直连）；xx.30 是地图印的横线，
## 本图行号越大越靠北，所以"南 of xx.30" = row 1..30（WEST_BOUNDARY_ROW）。
const WEST_BOUNDARY_ROW := 30


func is_west_of_krinka_mius(state, hx: String) -> bool:
	var p := HexGridScript.parse_key(hx)
	if p.y > WEST_BOUNDARY_ROW or p.y < 1:
		return false
	if _krinka_west_cache.has(hx):
		return bool(_krinka_west_cache[hx])
	var h: Dictionary = state.hexes.get(hx, {})
	if h.is_empty():
		return false
	var line := _krinka_mius_line(state.hexes)
	if line.size() < 2:
		return false
	var pt := Vector2(float(h["cx"]), float(h["cy"]))
	var best_d := INF
	var best_cross := 0.0
	for i in range(line.size() - 1):
		var a: Vector2 = line[i]
		var b: Vector2 = line[i + 1]
		var ab := b - a
		var l2 := ab.length_squared()
		var t := 0.0 if l2 <= 0.0 else clampf((pt - a).dot(ab) / l2, 0.0, 1.0)
		var d := pt.distance_to(a + ab * t)
		if d < best_d:
			best_d = d
			best_cross = ab.x * (pt.y - a.y) - ab.y * (pt.x - a.x)
	var west := best_cross >= -0.001
	_krinka_west_cache[hx] = west
	return west


## 河西滞留罚：2.1/2.3/2.4 是“每支有补给的苏军 -1”，2.2 是“只要有苏军就 -1”
## （原文 2.2 不带 supplied 限定）。supplied_only=false 用于 2.2。
func soviet_west_vp_penalty(state, supplied_only: bool = true) -> int:
	var n := 0
	for uid in state.unit_state:
		if not state.is_alive(uid) or state.unit_side(uid) != "soviet":
			continue
		if supplied_only and bool(state.unit_state[uid].get("oos", false)):
			continue
		if is_west_of_krinka_mius(state, str(state.unit_state[uid].get("hex", ""))):
			n += 1
	return n


func supply_sources(hexes: Dictionary, side: String) -> Array:
	var out: Array = []
	# ROS 1.5a/1.5b：补给源就是印刷的入场区（德军 A–C，苏军 D–H）。
	# entry_areas 由 GameState 在读入 entry_areas.json 后灌进来；没有数据时
	# 才退回按图边几何近似。
	var have_areas := false
	for letter in entry_areas:
		var area: Dictionary = entry_areas.get(letter, {})
		if str(area.get("side", "")) != side:
			continue
		have_areas = true
		for hx in area.get("hexes", []):
			if hexes.has(hx) and not out.has(hx):
				out.append(hx)
	if have_areas:
		return out
	for hx in hexes:
		var p := HexGridScript.parse_key(hx)
		if side == "axis" and is_axis_supply_edge(p.x, p.y):
			out.append(hx)
		elif side == "soviet" and is_soviet_supply_edge(p.x, p.y):
			out.append(hx)
	return out


func is_axis_supply_edge(col: int, row: int) -> bool:
	return (col <= 2 and row >= 20) or (row >= 34 and col <= 8)


func is_soviet_supply_edge(col: int, row: int) -> bool:
	return (col >= 61 and row <= 20) or (row <= 2 and col >= 40)


## ROS 没有改写 6.0c 的 2MP 上限：-1 = 读通规集，不在作品层抄第二个 2.0。
func overrun_max_target_terrain_mp() -> float:
	return -1.0


func overrun_allowed_in_weather(weather_name: String) -> bool:
	return weather_name != "mud"  # ROS 1.8: no overrun in Mud


func is_reconstructable(unit_def: Dictionary) -> bool:
	# ROS-1.7：只有"框里有步兵十字"、MA <= 5 的非摩托化步兵能重建。
	# 工兵(Pio)、反坦克炮(AT Btn)、机枪(MG Bn) 都没有步兵十字，不算。
	var kind := str(unit_def.get("type", "")).to_lower()
	var label := str(unit_def.get("name", "")).to_lower()
	if kind == "pio" or kind.begins_with("at") or kind.begins_with("mg"):
		return false
	if label.contains("pio") or label.contains("at btn") or label.contains("mg bn"):
		return false
	return str(unit_def.get("class", "")) == "infantry" \
		and not bool(unit_def.get("motorized", false)) \
		and int(unit_def.get("movement", 0)) <= 5 \
		and not bool(unit_def.get("artillery", false)) \
		and str(unit_def.get("class", "")) != "artillery"


func on_scenario_start(_state) -> void:
	reconstructions.clear()
	_coheld.clear()


## 裁判存档/恢复与联机 workState 都需要保留“可重建名单”和
## “某方曾同时控制过的多格地点”；这些不是通用单位字段，不进 _capture_state。
func capture_work_state() -> Dictionary:
	return {
		"reconstructions": reconstructions.duplicate(true),
		"coheld": _coheld.duplicate(true),
	}


func restore_work_state(snap: Dictionary) -> void:
	reconstructions = (snap.get("reconstructions", []) as Array).duplicate(true)
	_coheld = (snap.get("coheld", {}) as Dictionary).duplicate(true)


## 1.3c 控制变化时记一笔：某方是否曾"同时"控制整座多格地点（2.1 的 (B) 值）。
func on_control_changed(state, hx: String, side: String) -> void:
	if side == "" or state == null:
		return
	var locs: Array = state.scenario.get("victory", {}).get("locations", [])
	for loc in locs:
		if bool(loc.get("entryOnly", false)):
			continue
		var hexes: Array = loc.get("hexes", [])
		if not hexes.has(hx):
			continue
		var all := true
		for h in hexes:
			if state.control_of(str(h)) != side:
				all = false
				break
		if not all:
			continue
		var bucket: Dictionary = _coheld.get(side, {})
		bucket[str(loc.get("name", ""))] = true
		_coheld[side] = bucket


func on_unit_eliminated(state, uid: String) -> void:
	if not is_reconstructable(state.unit_def(uid)):
		return
	var roll: int = state.roll_d6()
	if roll <= 3:
		reconstructions.append({"id": uid, "side": state.unit_side(uid), "turn": state.turn + roll})
		state.log_event("%s 可重建：骰 %d，将于第 %d 回合回到入场区" % [
			state.unit_name(uid), roll, state.turn + roll])
	else:
		state.log_event("%s 永久消灭（重建骰 %d）" % [state.unit_name(uid), roll])


## ROS-1.4: 清理阶段移除 DG，但超堆叠堆上的 DG 保留，未标 DG 的超堆叠堆补上。
func on_cleanup(state, side: String) -> void:
	for uid in state.unit_state:
		if not state.is_on_map(uid) or state.unit_side(uid) != side:
			continue
		var hx := str(state.unit_state[uid]["hex"])
		var over: bool = state.stack_count(hx, side) > state._stack_limit_at(hx, side)
		state.unit_state[uid]["dg"] = over
	state.invalidate_zoc()


func on_turn_begin(state) -> void:
	var pending: Array = []
	for r in reconstructions:
		if int(r.get("turn", 999)) > state.turn:
			pending.append(r)
			continue
		var uid := str(r.get("id", ""))
		var side := str(r.get("side", ""))
		var hx: String = state.place_returning_unit(uid, side, reconstruction_areas(side))
		if hx == "":
			pending.append(r)
	reconstructions = pending


## 罗斯托夫地图左下角印刷的 Turn Record Chart：14 格，格子内沿约 173.2×282 地图像素。
## 只写几何，回合数/援军由盘面按当前剧本填。
func turn_track() -> Dictionary:
	return {"x": 12.0, "y": 3299.0, "cell_w": 173.2, "cell_h": 282.0, "turns": 14}

## ROS-1.5 断补效果（SCS 1.8 §12.2 由作品规定）：×1/2 攻防移、无炮击/无
## Exploit/无 ZOC。数值只登记在这里，运行时从编译后的规则集读。
func rules_overlay() -> Dictionary:
	return {
		"layer": "work",
		"id": "rostov",
		"rulePrefix": "ROS",
		"constants": {
			"effects.oos.attack": {"value": 0.5, "rule": "ROS 1.5 x1/2 Attack Strength"},
			"effects.oos.defense": {"value": 0.5, "rule": "ROS 1.5 x1/2 Defense Strength"},
			"effects.oos.movement": {"value": 0.5, "rule": "ROS 1.5 x1/2 Movement Allowance"},
			"effects.oos.zoc": {"value": false, "rule": "ROS 1.5 no ZOC"},
			"effects.oos.exploit": {"value": false, "rule": "ROS 1.5 no Exploit capability"},
			"effects.oos.barrage": {"value": false, "rule": "ROS 1.5 no Barrage capability"},
		},
	}


## 编制 AI 分组按历史上级战役军团：轴心全部为克莱斯特第1装甲集团军
## （1941-10-06 由第1装甲集群改称），苏军全部为南方面军。
func ai_formations(state, side: String) -> Array:
	if state == null or state.unit_defs == null:
		return []
	var ids := _ai_present_unit_ids(state, side)
	if ids.is_empty():
		return []
	if side == "axis":
		return [{"id": "pzgroup1", "label": "第1装甲集团军", "unit_ids": ids}]
	if side == "soviet":
		return [{"id": "south_front", "label": "南方面军", "unit_ids": ids}]
	return super.ai_formations(state, side)
