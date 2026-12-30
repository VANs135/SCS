class_name WorkProfile
extends RefCounted

## Work-layer contract. This is NOT the SCS 1.8 rule engine.
##
## SCS 1.8 common rules live in scripts/core. Everything here is an answer that
## a printed work package (Rostov, INS, ...) supplies: side ids, phase order,
## table lookups and the work's own special-rule switches.
##
## Do not put a special-rule default in this base just because two works happen
## to share it. SCS 1.8 has no barrage, air strike, DG, weather, reconstruction
## or VP system; those are work rules and must be implemented (or explicitly
## disabled) by each work.

var work_id := ""
var name := ""
var data_dir := ""
var default_scenario_id := ""
var work_data: Dictionary = {}
## 作品自己的入场区表（A/L 字母 -> {side, hexes}），由 GameState 载入后注入。
## 没标定入场区的作品保持空表，补给钩子不要假装有源。
var entry_areas: Dictionary = {}
## 当前剧本的原始字典，由 GameState 在载入后注入。作品层可用它读取
## 固定 DZ/LZ、炮兵弹药池、剧本特殊补给等数据，不必再读一遍文件。
var scenario: Dictionary = {}
## Map texture owned by the work. Empty means the map art is not in yet, and the
## shell must refuse to open a scenario instead of inventing a board.
var map_image := ""

const IMPASSABLE := 1.0e9


func load_work(dir: String) -> bool:
	data_dir = dir
	work_data = _read_json(dir + "work.json")
	if work_data.is_empty():
		return false
	work_id = str(work_data.get("workId", work_id))
	name = str(work_data.get("name", name))
	return true


func scenario_path(scenario_id: String) -> String:
	if scenario_id == "":
		return ""
	if scenario_id.ends_with(".json"):
		return scenario_id
	return "scenario_%s.json" % scenario_id.replace(".", "_")


## Scenario hex notation is a work-layer detail. Rostov uses `col.row`
## directly; INS prints `A47.14` and its map DB uses `A.47.14` / `E_Bot.20.17`.
## The core asks the work before placing a unit, and skips an unknown id.
func normalize_hex(raw: String, _hexes: Dictionary) -> String:
	return raw


func _read_json(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var parsed = JSON.parse_string(f.get_as_text())
	return parsed if parsed is Dictionary else {}


# ---------------------------------------------------------------- sides
## Side ids are work data. The base has no default side; every real work
## overrides this. Rostov uses axis/soviet; INS uses allied/german.
func side_ids() -> Array:
	return []


func default_side() -> String:
	var ids := side_ids()
	return str(ids[0]) if not ids.is_empty() else ""


func opponent(side: String) -> String:
	for id in side_ids():
		if str(id) != side:
			return str(id)
	return ""


func side_name(side: String) -> String:
	return side


func objective_side() -> String:
	return ""


func default_weather() -> String:
	return ""


## Does this work actually have turning weather? Only Rostov 41 does; the other
## three keep a constant Clear, so the top chip must not pretend to show weather
## there. The chip falls back to the work's own clock label instead.
func has_weather() -> bool:
	return false


## Top-bar clock label for works without weather. Works with weather use the
## weather icon/name path and never call this.
func time_label(_state) -> String:
	return ""


## Hover text for the clock chip. Keep it one short line: the chip is a status
## light, not a rules paragraph.
func time_tooltip(_state) -> String:
	return ""


## Lines shown when the clock chip is opened. No buttons, no rules query entry.
func time_lines(_state) -> Array:
	return []


## 玩家回合开始时用于判断「天气 / 昼夜 / 时段等」是否切换的状态键。
## 默认取顶栏状态：有天气的作品取当前天气名，其余取作品时钟标签；
## 返回空串表示本作没有这类回合开始变化。
func turn_start_status_key(state) -> String:
	if state == null:
		return ""
	if has_weather():
		return str(state.weather_name())
	return str(time_label(state))


## 玩家回合开始且天气/时段与本人上一个玩家回合不同时的信息框内容。
## 返回 {title, from, to, lines?}；无需提示时返回空字典。
func turn_start_notice(state, prev_key: String) -> Dictionary:
	var cur := turn_start_status_key(state)
	if prev_key == "" or cur == "" or cur == prev_key:
		return {}
	return {"title": "天气变化" if has_weather() else "时段变化",
		"from": prev_key, "to": cur}


# ---------------------------------------------------------------- phase flow
## Set Up Notes order. The base uses the work's side order; a work whose printed
## setup says one side sets up first (INS: Germans, then Allies) overrides it.
func setup_side_order() -> Array:
	return side_ids()


## 通规集（SCS 1.8 §1.0）给的是基础四段：移动/战斗/进击/补给，增援在移动阶段
## 开头放。基类不重复这份表，返回空 = 用通规集；作品要加炮击/空降/清理这类
## 专规阶段，自己在 profile 里覆写。
func phase_order(_side: String) -> Array:
	return []


# ---------------------------------------------------------------- reinforcement entry
## 3.3 这类的「延迟入场、沿入场区平移」是作品规则，不是 SCS 1.8 基线。
## 0 = 本作没有这条规则，增援一律当回合原位入场。
func reinforcement_shift_max() -> int:
	return 0


## 3.3 平移只对哪一方成立。空串＝没有这一方（内核因此不放行任何平移）。
func reinforcement_shift_side() -> String:
	return ""


## 剧本 `reinforcementTable` 的顶层键名（印表的 "allies"/"germans"）→ 侧别 id。
## 空字典＝本作没有印表增援。键名是数据形状，属于作品，不进内核。
func reinforcement_table_sides() -> Dictionary:
	return {}


## 不允许被平移进去的入场区字母（INS 的 A 区永远是盟军的）。
func reinforcement_shift_blocked() -> Array:
	return []


## 没有 3.3 平移的作品也可以要求「增援阶段停下来自己放」：
## true = 本回合有批次就弹增援窗（不占 3.3 的顺/逆按钮）。
func reinforcement_window() -> bool:
	return false


## 有些作品（AFB）的“增援”阶段没有地面增援组，但仍要停下掷空袭骰 / 做
## 补充兵与空袭拆分。内核自动跳过增援前先问作品层，不能只看有没有入场组。
func reinforcement_hold_required(_state, _side: String) -> bool:
	return false


func phase_label(id: String) -> String:
	match id:
		"reinforcement": return "增援"
		"movement": return "移动"
		"combat": return "战斗"
		"exploitation": return "进击"
		"supply": return "补给"
		"cleanup": return "清理"
	return id


## Work special rules decide which phases are barrage/air phases. SCS 1.8 has
## neither system, so the base must not claim a default phase.
func barrage_phases(_side: String) -> Array:
	return []


func air_strike_phases(_side: String) -> Array:
	return []


## UI 行为：结算一次空袭后，独立空袭点名窗是否保持打开以便直接点下一个目标格。
## 只有 AFB 走这扇独立点名窗并开启；INS/ROS 的空袭走炮击/轰炸窗，FJ 走自己的空军阶段。
func air_pick_stays_open() -> bool:
	return false


# ---------------------------------------------------------------- common SCS 1.8 / neutral defaults
## Stacking is printed by each work (SCS 4.0), not by the series. 0 is a
## sentinel, not a playable value: `GameState.load_work()` refuses to start a
## work whose stacking limit is <= 0, so a missing override fails loudly at load
## instead of quietly destroying every stack at the end of movement.
func stacking_limit() -> int:
	return 0


func stacking_limit_for(_hex_features: Dictionary, _side: String) -> int:
	return stacking_limit()


## INS 1.13: a printed "Full Hex Bridge" is the work's terrain name. The core
## only knows the bridges engineers build; the work answers the printed ones.
func is_full_hex_bridge_hex(_hx: String, _hex_data: Dictionary) -> bool:
	return false


## INS 1.13: whether a hex is enclosed by six sea-line hexsides. This is a
## work-specific terrain rule, not a series-wide default; works without it
## (e.g. Rostov) return false.
func is_full_hex_water_hex(_hx: String, _hex_data: Dictionary) -> bool:
	return false


## SCS 4.0a: stacking is checked at the end of every phase. A work that only
## checks after Movement/Exploitation (INS 1.5) returns the phase ids it wants;
## an empty list means "every phase".
func overstack_check_phases(_side: String = "") -> Array:
	return []


## INS 1.14: how many units may use a ferry in one turn (0 = work has no ferries).
func ferry_capacity_per_turn() -> int:
	return 0


## 2.1e: a unit dropping into some terrain cannot move or road march this turn.
## `turn_no` lets a scenario waive the rule on its opening turn (INS 5.11/5.12).
func landing_no_move(_hex_features: Dictionary, _turn_no: int = 0) -> bool:
	return false


## 1.15b: does the work let engineers create temporary ferries?
func has_engineer_ferries() -> bool:
	return false


## 1.15c: die range for a Bridging unit to complete its bridge (empty = no such units).
func bridge_build_rolls() -> Array:
	return []


func exploitation_allowed(_weather: String) -> bool:
	return true


func terrain_mp(_tec: Dictionary, _terrain: String, _weather: String, _motorized: bool = false,
		_unit_def: Dictionary = {}) -> float:
	return 1.0


func road_mp(_tec: Dictionary, _kind: String, _weather: String, _motorized: bool = false) -> float:
	return 1.0


func combat_shift(_terrain: String, _tec: Dictionary) -> int:
	return 0


func barrage_mod(_terrain: String, _tec: Dictionary) -> int:
	return 0


## SCS 1.8 does not define how to combine several terrain types in one hex.
## The base only answers the unambiguous single-terrain case; a work with a
## multi-terrain rule (Rostov ROS-1.3a, INS APP9) overrides these aggregators.
func hex_combat_shift(terrain_names: Array, tec: Dictionary) -> int:
	if terrain_names.size() != 1:
		return 0
	return combat_shift(str(terrain_names[0]), tec)


func hex_barrage_mod(terrain_names: Array, tec: Dictionary) -> int:
	if terrain_names.size() != 1:
		return 0
	return barrage_mod(str(terrain_names[0]), tec)


## SCS 1.8 常备规则没有“替代结果”；作品表里带 d# 时由作品决定何时启用（INS 城市）。
func alternate_result_applies(_terrain_names: Array, _tec: Dictionary) -> bool:
	return false


## 展示用：格内地形对攻方的不利度，越大越不利。只读作品自己的表，
## 默认把战斗位移折算成“越负越不利”；表里用守方倍率的作品覆盖它（FJ 的 Dx）。
## 这是给盘面小窗看的，不参与任何战斗判定。
func terrain_attack_penalty(terrain: String, tec: Dictionary) -> float:
	return -float(combat_shift(terrain, tec))


## 展示用：该格对攻方最不利的格内地形名。并列时取列表靠后的那个
## （地图库把更具体的地形排在 Clear/Open 之后，如 [Clear, City]）。
func worst_terrain_name(terrain_names: Array, tec: Dictionary) -> String:
	var best := ""
	var best_penalty := -INF
	for name in terrain_names:
		var key := str(name)
		var penalty := terrain_attack_penalty(key, tec)
		if penalty >= best_penalty:
			best_penalty = penalty
			best = key
	return best


func overrun_state(_terrain: String, _tec: Dictionary) -> int:
	return 1


## Air/barrage values are work special rules. The base returns "no system"
## rather than pretending the Rostov/INS values are SCS 1.8 defaults.
func air_strike_rating(_side: String) -> int:
	return 0


## 1.11：空袭按「yellow coded artillery barrage」结算，但作品可排除某些地形修正
## （INS APP9 注 b：Woods 的 -1 只给炮击，空袭不扣）。
func air_strike_barrage_mod(_target_hx: String, mod: int) -> int:
	return mod


func air_strike_requires_spotter(_side: String) -> bool:
	return false


## 1.11 dice count / counter limit for the rolled allowance; 0 = not used.
func air_strike_dice(_side: String) -> int:
	return 0


## Scenario-specific divisor applied to the 1.11 roll (e.g. "divide by 2").
## 1 = no scenario override.
func air_strike_divisor(_side: String) -> int:
	return 1


## Scenario-specific side restriction ("only the German/Allied player can roll").
func air_strike_side_allowed(_side: String) -> bool:
	return true


func air_strike_max(_side: String) -> int:
	return 0


## True only for works whose air allowance is rolled each Reinforcement Phase
## (INS 1.11). The base keeps the scenario-file counts used by older works.
func air_strike_rolls_per_turn() -> bool:
	return false


func air_strike_spotter_radius(_side: String) -> int:
	return 0


func air_strike_allowed(_side: String, _hx: String) -> bool:
	return true


func barrage_max_per_target() -> int:
	return 0


func barrage_requires_spotter(_side: String) -> bool:
	return false


func barrage_declaration_required() -> bool:
	return false


## 断补攻击值不在这里：SCS 1.8 §12.2 把效果交给作品，值只有一份，走
## series_rules 的 effects.oos.*（作品层用 rules_overlay 声明）。


## DG is a work special rule. The base is neutral because a work without DG
## never sets a DG marker; a work with DG supplies its own penalties.
func dg_attack_multiplier() -> float:
	return 1.0


func dg_defense_multiplier() -> float:
	return 1.0


func dg_movement_multiplier() -> float:
	return 1.0


func dg_barrage_multiplier() -> float:
	return 1.0


func dg_has_zoc() -> bool:
	return true


func dg_can_exploit() -> bool:
	return true


func supply_sources(_hexes: Dictionary, _side: String) -> Array:
	return []


## 核心侧取补给源时带上 GameState，作品可以按剧本覆盖入场区（INS 5.12 的 L）。
## 作品不关心 state 时直接走两参数版本。
func supply_sources_with_state(hexes: Dictionary, side: String, _state) -> Array:
	return supply_sources(hexes, side)


## Can the core judge trace supply for this side yet? true = yes, judge normally;
## false = treat every unit as supplied (use it while a work has no calibrated
## entry areas/DZ, so a half-built data set does not mark the whole army OOS).
## A side can be ready while the other is not (INS: German edge entry areas are
## calibrated, Allied DZ/LZ are not).
func supply_rules_ready(_side: String = "") -> bool:
	return true


## River hexside cost. The base is weather-neutral: bridges free, minor
## rivers +1, major rivers impassable. A work with weather river rules
## overrides this instead of letting core hardcode Freeze/Mud.
func edge_cost(kind: String, _weather: String, _unit_def: Dictionary = {}) -> float:
	if kind == "":
		return 0.0
	if kind.contains("bridge"):
		return 0.0
	if kind.contains("major_river"):
		return IMPASSABLE
	if kind.contains("minor_river"):
		return 1.0
	return 0.0


## Baseline SCS has no river attack modifier: minor rivers are passable at full
## strength, major rivers need a bridge. A work with river combat rules
## overrides these two hooks instead of letting core hardcode ROS-1.3b.
func can_attack_across_edge(kind: String, _weather: String) -> bool:
	return not kind.contains("major_river") or kind.contains("bridge")


func attack_across_edge_multiplier(_kind: String, _weather: String) -> float:
	return 1.0


func is_reconstructable(_unit_def: Dictionary) -> bool:
	return false


func artillery_cap(_side: String, _weather: String, _roll: int) -> int:
	return 0


func artillery_cap_roll_needed(_side: String, _weather: String) -> bool:
	return false


func attack_multiplier(_unit_def: Dictionary, _side: String, _weather: String) -> float:
	return 1.0


func defense_multiplier(_unit_def: Dictionary, _side: String, _weather: String) -> float:
	return 1.0


func retreat_steps(_weather: String, steps: int) -> int:
	return steps


func air_strike_limit(_side: String, _weather: String) -> int:
	return 0


## SCS 1.8 has no Air Strike Breakdowns (AFB 1.9b does).  Works that split air
## strikes answer with the printed breakdown rating and the per-turn split cap;
## 0 means "this work has no breakdown counters".
func air_strike_breakdown_rating(_side: String) -> int:
	return 0


func air_breakdown_limit(_side: String) -> int:
	return 0


## SCS 1.8 has no barrage table. A work with barrage rules must override this;
## the neutral result deliberately does nothing instead of borrowing Ros-1.6.
func barrage_result(_unit_def: Dictionary, rating: int, roll: int, mod: int) -> Dictionary:
	return {"modified": roll + mod, "dg": false, "step": false}


## SCS 1.8 has no air-strike table. See barrage_result above.
func air_strike_result(_side: String, rating: int, roll: int, mod: int) -> Dictionary:
	return {"modified": roll + mod, "dg": false, "step": false}


## A work with a post-DG Kill Roll answers here. Empty means "no kill roll".
## The result is {"success":[4,5,6], "chooser":"firing"|"target"}.
func barrage_kill_rule(_unit_def: Dictionary) -> Dictionary:
	return {}


## 表格窗的「炮击 / 空袭」页：返回 "barrage"、"air"，或 "" 表示本作没有这张表。
## 表内判定一律采样本作专规的实际实现（barrage_result / air_strike_result /
## rules.barrage_hits），不在这里另写一份规则。
func barrage_table_kind() -> String:
	return ""


## 该页的表下注，按本作专规写；没有这张表就留空。
func barrage_table_notes() -> Array:
	return []


## 炮击 / 空袭页的单格判定（列 = 评值，行 = 骰点 + 修正）：返回 {"dg", "step"}。
## 基类按本作的 barrage_result / air_strike_result 采样；专规另有路径的自行覆盖。
func barrage_table_cell(kind: String, rating: int, roll: int, mod: int = 0) -> Dictionary:
	if kind == "air" and has_method("air_strike_result"):
		return air_strike_result("axis", rating, roll, mod)
	return barrage_result({}, rating, roll, mod)


func air_strike_kill_rule(_side: String) -> Dictionary:
	return {}


func air_step_loss_chooser() -> String:
	return "target"


## A barrage Kill Roll that can remove the last step. SCS 1.8 has no barrage;
## Rostov keeps the last step, INS 1.10a has no such exception.
func barrage_can_eliminate_last_step() -> bool:
	return false


## VP is a work victory rule, not SCS 1.8. The base has no objectives.
func compute_vp(_state) -> Dictionary:
	return {"vp": 0, "details": []}


## VP adjustment for eliminated units. Work-specific because SCS works count
## different loss categories. Return {"vp": int, "detail": String}.
func vp_loss_adjustment(_eliminated: Array) -> Dictionary:
	return {"vp": 0, "detail": ""}


## Scenario entries with an empty hex: Rostov lists dead-pile armor for VP.
func count_offmap_as_loss(_side: String, _entry: Dictionary) -> bool:
	return false


## 地图上印刷的回合记录轨（地图像素坐标）。没有轨的作品返回空字典。
## 返回 {x, y, cell_w, cell_h, turns}；双行轨再加 cols/rows/step_x/step_y。
## 盘面据此把回合标记与援军摆到对应格；`reinf_band=false` 时不盖格内原印刷。
func turn_track() -> Dictionary:
	return {}


func overrun_requires_exploit() -> bool:
	return false


func overrun_ignores_target_terrain_cost() -> bool:
	return false


## 6.0 突袭固定花 2MP、目标格地形花费上限 2MP 是通规数值，由通规集
## `data/series/scs-1.8.json` 提供。基类返回 -1 = 本作没有专规改写，
## 内核就按通规集回答；作品有例外（如 INS 6.0a）才覆写成实数值。
func overrun_cost_mp() -> float:
	return -1.0


func overrun_max_target_terrain_mp() -> float:
	return -1.0


## APP9 note (f) 这类“突袭进某地形时攻击力再减半”是作品地形规则，通规集没有。
## 基类 1.0 = 不额外减半；作品按目标格地形名回答。
func overrun_attack_multiplier(_terrain_names: Array, _tec: Dictionary) -> float:
	return 1.0


func overrun_allowed_in_weather(_weather_name: String) -> bool:
	return true


func overrun_from_overstack_allowed() -> bool:
	return false


## SCS 1.8 has no reconstruction system. A work that has one subscribes here;
## the core only calls the hook and never owns the die roll or delay.
func on_scenario_start(_state) -> void:
	pass


## 1.3c 控制权刚落到某方时（含移动经过、占格、初设摆位）。作品要记"曾经
## 同时控制"这类胜利条件历史时在这里记账；基类不维护任何历史。
func on_control_changed(_state, _hx: String, _side: String) -> void:
	pass


func on_turn_begin(_state) -> void:
	pass


func on_unit_eliminated(_state, _uid: String) -> void:
	pass


## SCS 1.8 has no DG cleanup. A work with DG decides when it is removed;
## core only provides the generic clear_dg() state helper.
func on_cleanup(_state, _side: String) -> void:
	pass


## SCS 4.0a: excess units are destroyed. Work special rules may replace that
## with DG (Rostov 1.2a) or make it context-dependent (INS 1.5 / retreat).
## "defer" means the retreat overstack is checked at the end of the owning
## side's next Movement Phase; "none" means this context does nothing.
func overstack_effect(context: String) -> String:
	if context == "retreat":
		return "defer"
	if context == "end":
		return "none"
	return "destroy"


## Only works whose special rules override SCS 4.0a and require a turn-end
## check (Rostov 1.2a) return true. FJ/AFB/INS must keep this false.
func overstack_check_turn_end() -> bool:
	return false


## SCS 4.0a 的堆叠检查时点是阶段结束、突袭瞬间和战后推进结束；普通战斗瞬间
## 不查超堆叠，所以基类默认 false。ROS 1.2a 额外把“任何战斗或突袭瞬间”纳入，
## 由 RostovProfile 覆写为 true；INS 1.5 只在移动/进击结束查，保持 false。
func checks_overstack_at_combat() -> bool:
	return false


# ---------------------------------------------------------------- optional hooks
## 可选增援「入场」按钮的 VP 代价文案（不含「入场 · 」前缀）。
## 默认口径：由当前行动方付出代价（如 INS 5.11 盟军 −2 VP）；FJ 这类
## 由对手得分且写正向 VP 的作品自行覆写。
func optional_reinforcement_cost_label(state, group: Dictionary) -> String:
	var cost := int(group.get("vpCost", 0))
	if cost <= 0:
		return ""
	return "%s −%d VP" % [state.side_name(str(state.active_side)), cost]


## PVE 指挥官简报。基类故意返回空：只有作品自己的剧本数据能支撑公开目标、
## 关键格与兵力备注时才覆写；外壳不得替作品臆造评估值。
func ai_brief(_state, _side: String) -> Dictionary:
	return {}


## 新 AI 方案（SCS-AI-战役意图与判胜对照）：判胜对照数据。
## 返回 {score(对该 side 越大越好), bands:[{min,max,text}], paths:[{id,label,side,
## hexes,weight,met,deadline_turn}], remaining_turns, notes}；基类故意为空。
func ai_victory(_state, _side: String) -> Dictionary:
	return {}


## 弹药池：pool key -> 起始点数；-1 表示无限。空字典表示本作不用弹药池。
func initial_ammo(_scenario_data: Dictionary) -> Dictionary:
	return {}


## 作品自定义的补给可达图。返回空字典表示沿用核心的通用 BFS。
func supply_map_for(_state, _side: String) -> Dictionary:
	return {}


## 是否按单位分别判断补给（空降师 DZ 与 XXX Corps 道路 trace 不同）。
func has_unit_supply_override() -> bool:
	return false


func unit_in_supply(_state, _uid: String) -> bool:
	return false


## 空降阶段的名册窗是否常开：作品有逐枚挑选的空降/空运计划时置真，
## 外壳不再给「空降名册」折叠按钮，也不允许关窗。
func airdrop_window_pinned() -> bool:
	return false


## 空降名册是否在落完一枚后自动选中同一排的下一枚，方便连续点图放置。
## 逐枚挑选的作品（INS/FJ）置真；整批结算的作品保持手动选。
func airdrop_auto_advance() -> bool:
	return false


## 空降散落选择的 UI 叫法；按作品原文翻译，外壳不替作品定名。
func scatter_label() -> String:
	return "散射"


## 空降散落落点（不动棋子）：{ok, landing, off_map, direction, steps}。
## UI 用它在掷骰后先把落点画出来，滑翔机再决定要不要挪一格。
func air_drop_scatter_hex(_state, _dz_hex: String, _dir_roll: int,
		_dist_roll: int) -> Dictionary:
	return {}


## 空降散落/损失执行。返回空字典表示本作不实现空降。
## adjust_dir 走方位、adjust_hex 走具体格（滑翔机「可以」再挪一格，见 INS 2.1d）。
func resolve_air_drop(_state, _uid: String, _dz_hex: String, _dir_roll: int,
		_dist_roll: int, _loss_roll: int, _is_glider: bool = false,
		_adjust_dir: String = "", _adjust_hex: String = "") -> Dictionary:
	return {}


## 2.1g：弹药点散落。距离是 2d6 求和（不是单位散落的距离骰/2）。
func air_drop_ammo_scatter(_state, _dz_hex: String, _dir_roll: int, _distance: int) -> Dictionary:
	return {}


## 2.1h：1ABN 的滑翔点第一次动用时（含投弹药点），Pilot 免费到场。
## 按标记 id 判归属；返回空字典＝本作无此规则。
func on_glider_landed(_state, _marker_id: String) -> Dictionary:
	return {}


## 2.1g：弹药点归属哪个师的弹药池（按最近友军所属师）。
func ammo_pool_for_division(_division: String) -> String:
	return ""


## 1.8a/b：这一门炮当前是否被禁止开火（INS：会师后的空降炮兵脱离 XXX 线即禁）。
func ammo_forbidden_for(_state, _uid: String) -> bool:
	return false


## 作品层可禁止单位攻击/突袭（INS 2.3：装甲营解放前不能打）。基类放行。
func unit_may_attack(_state, _uid: String) -> bool:
	return true


## 作品层可限制单位落点（INS 2.3：解放后须留在空降师 10 格内）。
## 返回空串表示允许；否则返回给玩家看的原因。
func move_block_reason(_state, _uid: String, _hx: String) -> String:
	return ""


func move_step_allowed(_state, _uid: String, _from_hx: String, _to_hx: String) -> bool:
	return true


func movement_stack_limit(_state, _hx: String) -> int:
	return -1


func on_player_turn_end(_state, _side: String) -> void:
	pass


## 剧本限定的战场范围（INS 5.9/5.10/5.11 的 Playing Area）。
## 默认整张图都在范围内；作品层按需覆盖。
func in_play_area(_hx: String) -> bool:
	return true


## 北缘自动/显式出图时，作品层可进一步限制哪些边格可撤出。
## 默认全允许；INS 按 2.2 限制在 XXX Corps 边界内。
func exit_edge_allowed(_hx: String) -> bool:
	return true


## 单位沿路径经过若干格之后的通知（INS 2.3：装甲营经过 DZ 即解放）。
func on_unit_path_entered(_state, _uid: String, _path: Array) -> void:
	pass


## 作品层可按目标格禁止攻击/突袭（INS 2.2：第 30 军不得打界外格）。
## 返回空串表示允许；否则返回原因。基类放行。
func attack_block_reason(_state, _uid: String, _hx: String) -> String:
	return ""


## 单位被迫撤退落定后的通知（INS 2.2：记下撤到界外的单位）。
func overrun_approach_allowed(_state, _from_hx: String, _target_hx: String) -> bool:
	return true


func attack_entry_allowed(state, uid: String, from_hx: String, target_hx: String) -> bool:
	return state.can_enter_for_zoc(uid, from_hx, target_hx)


func retreat_eliminates_unit(_state, _uid: String, _hex: String, _outward: Array) -> bool:
	return false


## 9.0b + 3.1e: a unit must be able to enter a hex in regular movement.  A
## printed MA of 0 cannot use the "always move one hex" rule; works whose
## special rules say otherwise override this hook.
func can_retreat_unit(state, uid: String) -> bool:
	var d: Dictionary = state.unit_def(uid)
	if bool(d.get("movement_na", false)):
		return false
	var mv: Variant = d.get("movement", 0)
	if mv is String:
		var s := str(mv).strip_edges().to_lower()
		if s == "" or s == "na" or not s.is_valid_float():
			return false
		return float(s) > 0.0
	if mv == null:
		return false
	return float(mv) > 0.0


## INS 1.14 forbids ferries in a retreat; other games allow a crossing that
## normal movement could use (FJ 1.1f), so this is a work-layer switch.
func ferry_retreat_allowed() -> bool:
	return true


func on_unit_retreated(_state, _uid: String) -> void:
	pass


# ---------------------------------------------------------------- per-turn rolls
## ROS 1.1: both players roll Initiative every turn; the higher roll moves first
## and keeps the difference as Air Strike markers. Base SCS has no such roll.
func rolls_initiative() -> bool:
	return false


## 先手骰的德军加成；`side` 为空时按"德军"处理（兼容旧调用）。
func initiative_german_bonus(_weather_name: String, _side: String = "") -> int:
	return 0


func initiative_air_max() -> int:
	return 0


## ROS 1.8: weather is rolled on the turns printed on the Turn Record Chart.
func rolls_weather() -> bool:
	return false


## {turn: {"state": "mud", "min": 4, "max": 6}}. Empty = no weather roll.
func weather_roll_for(_turn: int) -> Dictionary:
	return {}


## 看攻击方构成才决定得出来的战斗位移（如 INS APP9 note c 的全格桥位移）。
func combat_shift_for(_state, _attacker_ids: Array, _defender_hx: String) -> int:
	return 0


## 展示用：上一条 combat_shift_for 那笔位移的中文来源（战斗预判卡写成一行）。
## 基类不知道作品专规怎么规定的就返回空串，卡上只写位移数值，不臆造理由。
func combat_shift_note(_state, _attacker_ids: Array, _defender_hx: String) -> String:
	return ""


## 展示用：2d6 DRM 的中文来源（战斗预判卡写成一行）。基类没有 DRM 就返回空串。
func combat_roll_note(_state, _attacker_ids: Array, _overrun: bool) -> String:
	return ""


## 阶段开始钩子：作品在这里取「阶段开始那一刻」的快照（INS 1.8 会师用）。
func on_phase_begin(_state, _side: String, _phase_id: String) -> void:
	pass


## ROS 1.6: Entry hexes may not be targeted by Barrages or Air Strikes.
func entry_hexes_immune() -> bool:
	return false


## 1.6b: 哪一方可以在对方阶段用空袭打断。"" = 本作没有打断方（基类）。
## 侧别 id 是作品数据，所以这里返回 id 而不是布尔；ROS 返回 "axis"。
func air_strike_interrupt_side() -> String:
	return ""


## 3.2 这类“某一方可以在回合中即时决定爆桥”的规则住在作品里；"" = 本作没有。
## 外壳只按这个 id 判断该把决定交给玩家还是让 AI 代打。
func bridge_blast_side() -> String:
	return ""


## 3.2：哪一方跨 Prepared 桥端时必须先停下处理爆桥；"" = 本作没有这道门槛。
## 侧别 id 属于作品，内核只拿它和当前行动方比较，不写死任何侧别。
func prepared_span_stop_side() -> String:
	return ""


## PVE 没手选侧别时，玩家默认指挥哪一方；"" = 作品没偏好，外壳取 side_ids()[0]。
func default_player_side() -> String:
	return ""


## 侧别身份配色（单位条、面板徽标、ZOC 叠层）。外壳只认作品侧别 id，
## 颜色由作品回答；基类给中性灰，作品按自己的 id 覆写。
func side_color(_side: String) -> Color:
	return Color(0.55, 0.55, 0.55)


## 盘面胜利点圆点与格边控制环的颜色。默认跟侧别身份色；作品可单独指定
## 敌我识别色（四作统一：德军红，盟军/苏军蓝）。
func vp_color(side: String) -> Color:
	return side_color(side)


## 作品层另外要标的「与胜利条件有关的格」（不在剧本 locations / objectives 里）。
## 基类不给；FJ 这类把桥/机场单列的作品在这里补。
func vp_extra_hexes(_state) -> Array:
	return []


## 剧本全部计分项的中文清单（局内胜利条件窗用；可滚动，细节可写全）。
## 只在「按 VP 差值判胜」的剧本返回值；基类不给，作品按自己的计分表拼。
func victory_score_lines(_victory: Dictionary) -> Array:
	return []


## 同一份计分表的紧凑版（剧本选择页右栏只有一块固定高度的小框，放不下格号清单）。
## 空数组＝剧本页沿用 victory_score_lines 的全文。
func victory_score_preview(_victory: Dictionary) -> Array:
	return []


## 某胜利格此刻归谁（盘面标记与胜利读数同一口径）。基类按 SCS 1.8 的
## 「控制 = 最后进入或穿过该格的一方」取；原文另有「占据/占领」口径的作品
## 覆写本函数。空城由 `default_control()` 兜底（四作都不存在中立格）。
func vp_side(state, hx: String) -> String:
	var owner := str(state.control_of(hx))
	if owner == "":
		owner = default_control(state, hx)
	return owner


## 胜利格没有控制记录时的兜底归属（按国别/剧本初设）。基类不给。
func default_control(_state, _hx: String) -> String:
	return ""


## 1.12a(d)：道路行军起点距敌几格以内不合格。通规集没有道路行军，
## 基类 -1 = 本作没有这道门槛。
func road_march_enemy_distance() -> int:
	return -1


## 1.12b(d)：本回合空投的单位道路行军最多走几格。-1 = 不限。
func road_march_air_dropped_max_hexes() -> int:
	return -1


## ROS 1.7: reconstruction returns to A-C (German) / F-G (Soviet). Empty means
## "any entry area of that side".
func reconstruction_areas(_side: String) -> Array:
	return []


## 2.1-2.4 空降 / DZ-LZ / 投送点：作品自己返回流程对象；没有空降的作品返回 null。
## 状态容器仍在 GameState，流程与判定不留在 core。
func make_airdrop(_state):
	return null


## 1.15 / 3.2 桥标记：作品自己返回桥流程对象；没有桥标记的作品返回 null。
func make_bridges(_state):
	return null


## 2.5 离图炮兵：作品自己返回炮台池对象；没有离图炮的作品返回 null。
func make_offmap(_state):
	return null


## 空降编成的显示名：返回空串表示"按原名显示"。
func division_label(_division: String) -> String:
	return ""


## 空降名册的编成顺序：返回空数组表示"不排序"。
func division_order() -> Array:
	return []


## 编制级 AI 指挥：按大编制列出本剧本到场（含在盘、待入场、已损失）的单位。
## 基类先用 division，缺失再退 formation；编制太小（<2 枚）不列，最多 12 组。
## 返回 [{id, label, unit_ids}]，作品可按自己的编成口径覆写。
func ai_formations(state, side: String) -> Array:
	if state == null or state.unit_defs == null:
		return []
	var present := _ai_present_unit_ids(state, side)
	var buckets := {}
	var order: Array = []
	for uid in present:
		var def: Dictionary = state.unit_defs.get(uid, {})
		if def.is_empty():
			continue
		var key := ""
		var dv = def.get("division", "")
		if dv != null:
			key = str(dv).strip_edges()
		if key == "":
			var fv = def.get("formation", "")
			if fv != null:
				key = str(fv).strip_edges()
		if key == "" or key == "<null>":
			continue
		if not buckets.has(key):
			buckets[key] = []
			order.append(key)
		(buckets[key] as Array).append(str(uid))
	var out: Array = []
	for key in order:
		var ids: Array = buckets[key]
		if ids.size() < 2:
			continue
		var shown := str(division_label(str(key)))
		if shown == "":
			shown = str(key)
		out.append({"id": str(key), "label": shown, "unit_ids": ids})
	out.sort_custom(func(a, b):
		if a["unit_ids"].size() != b["unit_ids"].size():
			return a["unit_ids"].size() > b["unit_ids"].size()
		return str(a["label"]) < str(b["label"]))
	if out.size() > 12:
		out.resize(12)
	return out


## 本剧本该方实际存在的单位 id（盘上/已损失/待入场/初设清单）。
func _ai_present_unit_ids(state, side: String) -> Array:
	var seen := {}
	if state.unit_defs == null:
		return []
	for uid in state.unit_state:
		var d: Dictionary = state.unit_def(str(uid))
		if str(d.get("side", "")) == side:
			seen[str(uid)] = true
	for item in state.eliminated:
		if item is Dictionary and str(item.get("side", "")) == side:
			var eid := str(item.get("id", ""))
			if state.unit_defs.has(eid):
				seen[eid] = true
	for batch in state.due_reinforcements:
		if not (batch is Dictionary) or str(batch.get("side", "")) != side:
			continue
		for u in batch.get("units", []):
			if u is Dictionary:
				var uid := str(u.get("unitId", ""))
				if state.unit_defs.has(uid):
					seen[uid] = true
	var scenario_units = state.scenario.get("units", []) if state.scenario is Dictionary else []
	for entry in scenario_units:
		if not (entry is Dictionary):
			continue
		var uid := str(entry.get("unitId", ""))
		if not state.unit_defs.has(uid):
			continue
		var def: Dictionary = state.unit_defs.get(uid, {})
		var def_side := str(def.get("side", entry.get("side", "")))
		if def_side == side:
			seen[uid] = true
	return seen.keys()


## 1.8b 弹药池：作品给池名与显示顺序；core 只做点数记账。空数表示该方没有弹药池。
func ammo_pools(_side: String) -> Array:
	return []


## 顶栏弹药分段：{title, entries:[{text, color}], tooltip}。空数表示沿用 ammo_text。
func ammo_readout(_state, _side: String) -> Dictionary:
	return {}


## 通规条款覆盖层：{layer:"work", id, rulePrefix, constants:{key:{value, rule}}, add?}。
## 只能覆盖 series 登记表里 overridableAt 含 "work" 的键；默认不改任何通规值。
func rules_overlay() -> Dictionary:
	return {}
