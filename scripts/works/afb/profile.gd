class_name AfbProfile
extends WorkProfile

## Autumn for Barbarossa (SCS 1.8) — special-rule profile and data service.
##
## Turn order: German Reinforcement / Movement / Combat / Exploitation / Supply;
## Soviet Reinforcement / Movement / Combat / Exploitation / Supply.  There is no
## separate barrage, cleanup or road-march phase.  DG is removed at the end of
## each player's turn, matching the printed German/Soviet DG Removal boxes.

const WORK_ID := "autumn-for-barbarossa"
const RULES_SCRIPT = preload("res://scripts/works/afb/rules.gd")
const TABLES_SCRIPT = preload("res://scripts/works/afb/tables.gd")
const HexGridScript = preload("res://scripts/core/hexgrid.gd")

var rules: AfbRules
var tables: AfbTables
var _state = null
var _turn := 1
var _dead_supply: Dictionary = {}
var _hitler_done := false
var _hitler_rolled_turn := -1   # 2.1：一回合只掷一次，重进增援阶段不得重掷
var _initialized := false


func _init() -> void:
	work_id = WORK_ID
	data_dir = "res://data/works/afb/"
	map_image = "res://assets/map/afb.png"
	rules = RULES_SCRIPT.new()
	rules.load_all()
	tables = TABLES_SCRIPT.new()
	tables.load_all()
	load_work(data_dir)
	default_scenario_id = str(work_data.get("defaultScenario", ""))


func rules_ready() -> bool:
	return rules != null and rules.clause_count() > 0


func side_ids() -> Array:
	return ["axis", "soviet"]


func side_name(side: String) -> String:
	if side == "axis":
		return "德军"
	if side == "soviet":
		return "苏军"
	return side


func side_color(side: String) -> Color:
	if side == "axis":
		return Color(0.40, 0.42, 0.38)
	if side == "soviet":
		return Color(0.62, 0.20, 0.18)
	return super.side_color(side)


## 4.0/4.1 的 VP 格：德控红、苏控蓝（盘面格边环与格心圆点同一套色）。
func vp_color(side: String) -> Color:
	if side == "axis":
		return Color(0.78, 0.16, 0.16)
	if side == "soviet":
		return Color(0.12, 0.36, 0.78)
	return super.vp_color(side)


## 4.0/4.1 只记「控制」，统计的是苏军控制的 VP。开局 30 座城都在苏军手里：
## 剧本 locations 只有 `hex` 单格没有 initialOwner，除苏军初设踩到的 9 格外
## 都没有 control 记录。`compute_vp()` 也以 `control.get(hx, "soviet")` 兜底，
## 盘面标记必须同口径，否则开局会被读成德军据守。
func default_control(_state, _hx: String) -> String:
	return "soviet"


func objective_side() -> String:
	return "soviet"


func default_weather() -> String:
	return "clear"


## AFB 1.0：每回合 6 天，规则书没有天气系统。顶栏不冒充“晴”，
## 改成回合时间尺度，点开说明本作不掷天气骰。
func time_label(_state) -> String:
	return "6日"


func time_tooltip(_state) -> String:
	return "每回合 6 天 · 本作无天气规则 · 点击查看"


func time_lines(_state) -> Array:
	return [
		"每回合 6 天 · 每格约 7 英里",
		"本作无天气规则，不掷天气骰",
		"地形按 TEC · 战斗按 CRT 结算",
	]


func setup_side_order() -> Array:
	# The German flexible `w/i` groups are the first thing the setup tool shows;
	# Soviet fixed counters are already placed from scenario.units.
	return ["axis", "soviet"]


func phase_order(side: String) -> Array:
	if side == "axis" or side == "soviet":
		return ["reinforcement", "movement", "combat", "exploitation", "supply"]
	return []


func phase_label(id: String) -> String:
	match id:
		"reinforcement": return "增援 / 空袭"
		"supply": return "补给"
	return super.phase_label(id)


func stacking_limit() -> int:
	return 3


func overstack_check_phases(_side: String = "") -> Array:
	# AFB 1.5: check only at the end of Movement and Exploitation.
	return ["movement", "exploitation"]


func overstack_effect(context: String) -> String:
	if context == "retreat":
		return "dg_defer"  # AFB 1.5: DG now; 4.0a defers destruction
	if context == "end":
		return "none"      # AFB has no turn-end overstack check
	return "destroy"


# ---------------------------------------------------------------- hex naming
func normalize_hex(raw: String, hexes: Dictionary) -> String:
	var s := raw.strip_edges().rstrip(":").strip_edges()
	if s == "" or s.to_lower() in ["null", "none", "<null>"]:
		return ""
	if hexes.has(s):
		return s
	var parts := s.split(".")
	if parts.size() == 3 and parts[1].is_valid_int() and parts[2].is_valid_int():
		var c3 := "A.%d.%d" % [int(parts[1]), int(parts[2])]
		if hexes.has(c3):
			return c3
		var c3p := "A.%d.%02d" % [int(parts[1]), int(parts[2])]
		if hexes.has(c3p):
			return c3p
	if parts.size() == 2 and parts[0].is_valid_int() and parts[1].is_valid_int():
		var c2 := "A.%d.%d" % [int(parts[0]), int(parts[1])]
		if hexes.has(c2):
			return c2
		var c2p := "A.%d.%02d" % [int(parts[0]), int(parts[1])]
		if hexes.has(c2p):
			return c2p
	return s


# ---------------------------------------------------------------- movement / TEC
func terrain_mp(_tec: Dictionary, terrain: String, _weather: String, _motorized: bool = false,
		unit_def: Dictionary = {}) -> float:
	var side := str(unit_def.get("side", "axis"))
	return tables.terrain_mp(terrain, side)


func road_mp(_tec: Dictionary, kind: String, _weather: String, _motorized: bool = false) -> float:
	# The core hands us the road kind capitalized ("Road"/"Track"/"Railroad")
	# from road_kind(); the printed TEC names are the same words, lowercased.
	var k := kind.to_lower()
	if k == "":
		return 1.0e9
	# 1.3b: a railroad is not a road, but a hexside printed "road+railroad"
	# still offers the cheaper road rate (the core already collapses it to Road).
	if k == "road" or k.contains("road+"):
		return 0.25
	if k == "track" or k == "railroad":
		return 0.5
	return 1.0e9


## 1.3a / German TEC: Swamp is "All" for the Germans, i.e. entering it uses up
## the unit's remaining MA. The printed TEC is still a value table, so the
## conversion to "remaining MA" belongs here in the work profile, not in core.
## A road/track/railroad hexside is handled by the base rule 1.3b first.
func movement_step_cost(state, uid: String, from: String, to: String) -> Variant:
	if state.unit_side(uid) != "axis":
		return null
	if state.road_kind(from, to) != "":
		return null
	# Do not bypass the base ferry/engineer/bridge/river checks. "All" only
	# replaces the hex-terrain component on a plain roadless Swamp entering.
	var edge: String = state.edge_kind(from, to).to_lower()
	if edge.contains("river") or edge.contains("lake") or edge.contains("ferry") \
			or edge.contains("bridge") or edge.contains("sea"):
		return null
	if not state.engineer_work_for(from, to).is_empty():
		return null
	if state.bridge_blocks_move(from, to):
		return null
	for terrain in state.terrain_names(to):
		if tables.is_all_mp(str(terrain), "axis"):
			var ma: float = state.effective_ma(uid)
			var spent := float((state.unit_state.get(uid, {}) as Dictionary).get("mp_spent", 0.0))
			var cost := maxf(0.0, ma - spent)
			if state.is_enemy_zoc(to, state.unit_side(uid)) \
					and (not state.profile.has_method("ignore_movement_zoc") \
					or not state.profile.ignore_movement_zoc(state, uid)):
				cost += state.series.zoc_mp_cost()
			return cost
	return null


func edge_cost(kind: String, _weather: String, unit_def: Dictionary = {}) -> float:
	if kind == "":
		return 0.0
	# The bridge is the usable crossing; the lake is underneath it. A lake
	# hexside with no bridge stays P per the TEC.
	if kind.contains("bridge"):
		return 0.0
	if kind.contains("lake"):
		return IMPASSABLE
	var side := str(unit_def.get("side", "soviet"))
	if kind.contains("major_river"):
		return 3.0 if side == "axis" else 2.0
	if kind.contains("minor_river"):
		return 2.0 if side == "axis" else 1.0
	return 0.0


func can_attack_across_edge(kind: String, _weather: String) -> bool:
	if kind.contains("bridge"):
		return true
	return not kind.contains("lake")


func attack_across_edge_multiplier(kind: String, _weather: String) -> float:
	if kind.contains("bridge"):
		return 1.0
	if kind.contains("major_river") or kind.contains("minor_river"):
		return 0.5
	return 1.0


func combat_shift(terrain: String, _tec: Dictionary) -> int:
	return tables.combat_shift(terrain)


func barrage_mod(terrain: String, _tec: Dictionary) -> int:
	return tables.barrage_mod(terrain)


func hex_combat_shift(terrain_names: Array, tec: Dictionary) -> int:
	var shift := 0
	var any := false
	for name in terrain_names:
		var v := combat_shift(str(name), tec)
		if v < shift or not any:
			shift = v
		any = true
	return shift


func hex_barrage_mod(terrain_names: Array, tec: Dictionary) -> int:
	var mod := 0
	for name in terrain_names:
		mod = maxi(mod, barrage_mod(str(name), tec))
	return mod


func overrun_state(terrain: String, _tec: Dictionary) -> int:
	var value: int = tables.overrun_state(terrain)
	return 1 if value < 0 else value


func overrun_requires_exploit() -> bool:
	return true


func overrun_from_overstack_allowed() -> bool:
	return false


func overrun_max_target_terrain_mp() -> float:
	# AFB errata 5-20/1: the TEC Overrun column replaces the base 2 MP test.
	# Do not use the base 2 MP cap; still pay terrain + 2 MP.
	return 99.0


func overrun_ignores_target_terrain_cost() -> bool:
	return false


# ---------------------------------------------------------------- DG / OOS
func dg_attack_multiplier() -> float:
	return 0.5


func dg_defense_multiplier() -> float:
	return 0.5


func dg_movement_multiplier() -> float:
	return 0.5


func dg_has_zoc() -> bool:
	return false


func dg_can_exploit() -> bool:
	return false


func rules_overlay() -> Dictionary:
	return {
		"layer": "work",
		"id": "afb",
		"rulePrefix": "AFB",
		"constants": {
			"effects.oos.attack": {"value": 0.0, "rule": "AFB 1.8 Out of Supply: may not attack"},
			"effects.oos.defense": {"value": 0.5, "rule": "AFB 1.8 defend at half strength"},
			"effects.oos.movement": {"value": 0.5, "rule": "AFB 1.8 move at half MA"},
			"effects.oos.zoc": {"value": false, "rule": "AFB 1.8 no ZOC"},
			"effects.oos.exploit": {"value": false, "rule": "AFB 1.8 no Exploitation"},
		},
	}


# ---------------------------------------------------------------- supply
func supply_rules_ready(_side: String = "") -> bool:
	return true


func supply_sources(hexes: Dictionary, side: String) -> Array:
	var out: Array = []
	for hx in hexes:
		var rec: Dictionary = hexes.get(hx, {})
		if str(rec.get("supply", "")) != side:
			continue
		if side == "soviet" and _dead_supply.has(str(hx)):
			continue
		out.append(str(hx))
	return out


func on_scenario_start(state) -> void:
	_state = state
	_turn = int(state.turn)
	_initialized = true
	_dead_supply.clear()
	_hitler_done = false
	_hitler_rolled_turn = -1
	_repl_turn = -1
	_repl_left.clear()
	_repl_fresh.clear()
	_repl_saved.clear()
	_repl_carry.clear()
	_repl_drawn.clear()
	_repl_drawn_rec.clear()
	_repl_placed.clear()


func on_turn_begin(state) -> void:
	_state = state
	_turn = int(state.turn)


## 1.8a 凡德军进入就永久关闭苏军补给源。普通移动的途经格、撤退、
## 战后推进和入场都会经过 set_control，苏军收复时只恢复控制权和 VP。
func on_control_changed(state, hx: String, side: String) -> void:
	if side == "axis" and str(state.hexes.get(hx, {}).get("supply", "")) == "soviet":
		_dead_supply[hx] = true


func on_player_turn_end(state, side: String) -> void:
	# 1.11：只有在死杯与场上减损都用不上时，剩余补充兵才允许留到以后回合。
	# 能用却没用的情况已被“结束增援阶段”的门禁挡住，所以这里剩下的就是留存额。
	if _repl_turn == int(state.turn) and int(_repl_left.get(side, 0)) > 0:
		var rest := int(_repl_left.get(side, 0))
		_repl_saved[side] = int(_repl_saved.get(side, 0)) + rest
		_repl_left[side] = 0
		state.log_event("补充兵：%d 枚本回合用不上，留待以后回合（1.11）" % rest)
	# AFB has no cleanup phase; DG Removal is the last box of each player turn.
	state.clear_dg(side)


func on_unit_eliminated(state, uid: String) -> void:
	# 1.10: destroyed Garrison units are again available for detachment, so they
	# must not stay in the Rebuild Cup (which 1.10 also bars them from using).
	var def: Dictionary = state.unit_def(uid)
	if str(def.get("type", "")) != "garrison":
		return
	for i in range(state.eliminated.size() - 1, -1, -1):
		if str((state.eliminated[i] as Dictionary).get("id", "")) == uid:
			state.eliminated.remove_at(i)
	state.log_event("%s 被消灭，回到守备队可用池（1.10）" % state.unit_name(uid))


# ---------------------------------------------------------------- garrison (1.10)
func garrison_limit() -> int:
	var g = scenario.get("garrison", {})
	return int((g as Dictionary).get("per_side", 10)) if g is Dictionary else 10


func garrison_ids(state, side: String) -> Array:
	var out: Array = []
	for uid in state.unit_defs:
		var def: Dictionary = state.unit_defs[uid]
		if str(def.get("side", "")) != side:
			continue
		if str(def.get("type", "")) != "garrison":
			continue
		out.append(str(uid))
	out.sort()
	return out


## A Garrison counter is available when it is not currently on the map. Destroyed
## Garrisons are pulled back out of the cup by on_unit_eliminated, so they count as
## available again.
func available_garrison_id(state, side: String) -> String:
	for gid in garrison_ids(state, side):
		if not state.is_alive(gid):
			return str(gid)
	return ""


func garrisons_in_play(state, side: String) -> int:
	var n := 0
	for gid in garrison_ids(state, side):
		if state.is_alive(gid):
			n += 1
	return n


func can_create_garrison(state, uid: String) -> Dictionary:
	if state == null or not state.unit_state.has(uid):
		return {"ok": false, "reason": "没有选中单位"}
	if state.phase != GameState.Phase.MOVEMENT:
		return {"ok": false, "reason": "1.10：只能在移动阶段组建守备队"}
	var side: String = state.unit_side(uid)
	if side != state.active_side:
		return {"ok": false, "reason": "不是当前行动方的单位"}
	var def: Dictionary = state.unit_def(uid)
	if str(def.get("type", "")) == "garrison":
		return {"ok": false, "reason": "守备队不能再拆出守备队"}
	var hx := str(state.unit_state[uid].get("hex", ""))
	if hx == "":
		return {"ok": false, "reason": "单位不在图上"}
	if garrisons_in_play(state, side) >= garrison_limit():
		return {"ok": false, "reason": "1.10：本方 10 枚守备队已全部在场"}
	var gid := available_garrison_id(state, side)
	if gid == "":
		return {"ok": false, "reason": "1.10：本方已无可用守备队算子"}
	if state.stack_count(hx, side) >= state._stack_limit_at(hx, side):
		return {"ok": false, "reason": "该格已达堆叠上限，放不下守备队"}
	return {"ok": true, "garrison": gid, "hex": hx}


## Spend one step of the selected unit and put a 2-step 0-2-0 Garrison in its hex.
## The parent may keep moving afterwards; DG/OOS markings carry over (1.10).
func create_garrison(state, uid: String) -> Dictionary:
	var chk := can_create_garrison(state, uid)
	if not bool(chk.get("ok", false)):
		return chk
	state.push_undo("组建守备队")
	var gid := str(chk["garrison"])
	var hx := str(chk["hex"])
	var dg := bool(state.unit_state.get(uid, {}).get("dg", false))
	var oos := bool(state.unit_state.get(uid, {}).get("oos", false))
	state._place_unit(gid, hx, false)
	state.unit_state[gid]["dg"] = dg
	state.unit_state[gid]["oos"] = oos
	state._step_loss_unit(uid)
	state.log_event("%s 在 %s 拆出一步，组建 %s（1.10）" % [
		state.unit_name(uid), hx, state.unit_name(gid)])
	return {"ok": true, "garrison": gid, "hex": hx}


## 1.10 的守备队拆分只走盘面右键菜单，不在操作面板另放按钮。
func unit_rule_actions(state, uid: String, _target: String, _guns: Array) -> Array:
	var out: Array = []
	if uid == "":
		return out
	var chk := can_create_garrison(state, uid)
	if bool(chk.get("ok", false)):
		out.append({"id": "buildGarrison", "uid": uid, "label": "拆分守备队"})
	return out


func apply_rule_action(state, action: Dictionary) -> bool:
	if str(action.get("id", "")) != "buildGarrison":
		return false
	return bool(create_garrison(state, str(action.get("uid", ""))).get("ok", false))


func unit_may_attack(state, uid: String) -> bool:
	if str(state.unit_def(uid).get("type", "")) == "garrison":
		return false
	return true


func move_block_reason(state, uid: String, _hx: String) -> String:
	if str(state.unit_def(uid).get("type", "")) == "garrison":
		return "1.10：守备队不可移动"
	return ""


func is_reconstructable(unit_def: Dictionary) -> bool:
	# 1.10: Garrison units cannot be rebuilt with Replacements.
	return str(unit_def.get("type", "")) != "garrison"


# ---------------------------------------------------------------- replacements (1.11)
func on_phase_begin(state, side: String, phase_id: String) -> void:
	if phase_id != "reinforcement":
		return
	if side == "axis":
		apply_hitler_if_due(state)
	# 1.11: prepare the allowance and let the owning player choose how to spend
	# it.  AI turns go through apply_replacements (see the shell).
	begin_replacements(state, side)


## AFB 1.1 prints a Reinforcements phase even when there are no ground groups:
## it is where the air dice are rolled, Replacements are spent and 1.9b splits
## are declared.  The core would otherwise auto-skip the empty phase straight
## into Movement, so hold it while any of those decisions is still outstanding.
func reinforcement_hold_required(state, side: String) -> bool:
	if state.phase_key() != "reinforcement":
		return false
	# 1.11：额度还在、或死杯已经抽出来但尚未落格，都先别让内核自动跳阶段。
	if replacement_left(state, side) > 0:
		return true
	if not _repl_drawn.get(side, []).is_empty():
		return true
	return int(state.air_split_max(side)) > 0


## 1.11: each Replacement returns a unit from the Dead Pile at full strength, or
## flips a Reduced unit on the map back to full.  Returning units must land in a
## hex holding or adjacent to a friendly unit that was not just replaced, in Trace
## Supply and outside an EZOC; a Reduced unit flipped on the map only needs supply
## (an EZOC is allowed there).  Draws are random by rule, and Replacements that can
## be used must be used.
## The human flow asks this profile for the legal choices and applies the one the
## player picked; `apply_replacements` keeps the automatic path for AI turns.
var _repl_left: Dictionary = {}    # side -> replacements still to place this turn
var _repl_fresh: Dictionary = {}   # uid -> true for units just returned this turn
var _repl_saved: Dictionary = {}   # side -> replacements carried into a later turn
var _repl_carry: Dictionary = {}   # side -> part of this turn's quota that is carried
var _repl_drawn: Dictionary = {}   # side -> uids drawn from the cup, not yet placed
var _repl_drawn_rec: Dictionary = {}  # side -> {uid: dead-pile record}
var _repl_placed: Dictionary = {}  # side -> {uid: {hex, control, rec}}
var _repl_turn := -1
var _net_repl: Dictionary = {}     # 联机客机：裁判下发的补充兵视图（不自己算死杯）


## 双方均可见的历史。死杯、待放栏及补充兵选择另按席位过滤。
func public_work_state() -> Dictionary:
	return {"dead_supply": _dead_supply.duplicate(), "hitler_done": _hitler_done}


func capture_work_state() -> Dictionary:
	var snap := public_work_state()
	snap.merge({
		"repl_left": _repl_left.duplicate(true),
		"repl_fresh": _repl_fresh.duplicate(true),
		"repl_saved": _repl_saved.duplicate(true),
		"repl_carry": _repl_carry.duplicate(true),
		"repl_drawn": _repl_drawn.duplicate(true),
		"repl_drawn_rec": _repl_drawn_rec.duplicate(true),
		"repl_placed": _repl_placed.duplicate(true),
		"repl_turn": int(_repl_turn),
		"hitler_rolled_turn": int(_hitler_rolled_turn),
	})
	return snap


func restore_work_state(snap: Dictionary) -> void:
	if _state != null:
		_turn = int(_state.turn)
	_dead_supply = (snap.get("dead_supply", {}) as Dictionary).duplicate()
	if not snap.has("dead_supply") and _state != null:
		# 旧档仍有德军进入过的格，可据此恢复已经失效的苏军补给源。
		for hx in _state.entered.get("axis", {}):
			on_control_changed(_state, str(hx), "axis")
	_hitler_done = bool(snap.get("hitler_done", false))
	if not snap.has("hitler_done") and _state != null:
		# 旧版只在实际撤编完成后写这一条。仅有掷骰记录不能证明已经撤编。
		_hitler_done = _state.log_lines.any(func(line): return str(line).contains("希特勒撤编：撤走 "))
	_hitler_rolled_turn = int(snap.get("hitler_rolled_turn", -1))
	if not snap.has("hitler_rolled_turn") and _state != null:
		# 旧档无此字段：从日志认出本回合是否已经掷过，避免重进增援阶段重掷（2.1）。
		var tag := "T%d 希特勒撤编：掷" % int(_state.turn)
		if _state.log_lines.any(func(line): return str(line).begins_with(tag)):
			_hitler_rolled_turn = int(_state.turn)
	_repl_left = (snap.get("repl_left", {}) as Dictionary).duplicate(true)
	_repl_fresh = (snap.get("repl_fresh", {}) as Dictionary).duplicate(true)
	_repl_saved = (snap.get("repl_saved", {}) as Dictionary).duplicate(true)
	_repl_carry = (snap.get("repl_carry", {}) as Dictionary).duplicate(true)
	_repl_drawn = (snap.get("repl_drawn", {}) as Dictionary).duplicate(true)
	_repl_drawn_rec = (snap.get("repl_drawn_rec", {}) as Dictionary).duplicate(true)
	_repl_placed = (snap.get("repl_placed", {}) as Dictionary).duplicate(true)
	_repl_turn = int(snap.get("repl_turn", -1))
	_net_repl.clear()


## 裁判对本席下发的 1.11 交互视图。对手只收到 active=false，看不到死杯或待放栏。
func replacement_net_view(state, side: String) -> Dictionary:
	if state == null or int(state.phase) != GameState.Phase.REINFORCEMENT \
			or state.setup_active or state.dz_active or side != str(state.active_side):
		return {"active": false}
	var ch: Dictionary = replacement_choices(state, side)
	ch["active"] = true
	ch["side"] = side
	ch["needChoice"] = replacement_need_choice(state, side)
	ch["undoable"] = replacement_undoable(state, side)
	return ch


func apply_replacement_view(view: Dictionary) -> void:
	_net_repl = view.duplicate(true) if view is Dictionary else {}
	if not bool(_net_repl.get("active", false)):
		_net_repl.clear()


func _net_repl_active() -> bool:
	return not _net_repl.is_empty() and bool(_net_repl.get("active", false))


func _reset_replacements(state) -> void:
	_repl_left.clear()
	_repl_fresh.clear()
	_repl_carry.clear()
	_repl_drawn.clear()
	_repl_drawn_rec.clear()
	_repl_placed.clear()
	_repl_turn = int(state.turn)


func begin_replacements(state, side: String) -> void:
	if _repl_turn != int(state.turn):
		_reset_replacements(state)
	if not _repl_left.has(side):
		# 1.11：存下来的补充兵在下一次本方可用的回合里并入额度；不能用时
		# 才允许留存，所以这里直接把余额全部兑出来，不做二次保留。
		var carry := int(_repl_saved.get(side, 0))
		_repl_saved[side] = 0
		_repl_carry[side] = carry
		_repl_left[side] = replacements_for_turn(side) + carry


func replacement_left(state, side: String) -> int:
	if _net_repl_active():
		return int(_net_repl.get("left", 0))
	if _repl_turn != int(state.turn):
		begin_replacements(state, side)
	return int(_repl_left.get(side, 0))


func replacement_choices(state, side: String) -> Dictionary:
	if _net_repl_active():
		return {
			"left": int(_net_repl.get("left", 0)),
			"carry": int(_net_repl.get("carry", 0)),
			"dead": (_net_repl.get("dead", []) as Array).duplicate(true),
			"reduced": (_net_repl.get("reduced", []) as Array).duplicate(true),
			"hexes": (_net_repl.get("hexes", []) as Array).duplicate(),
			"drawn": (_net_repl.get("drawn", []) as Array).duplicate(true),
			"placed": (_net_repl.get("placed", []) as Array).duplicate(true),
		}
	var dead: Array = []
	for rec in _dead_cup(state, side):
		var uid := str(rec.get("id", ""))
		dead.append({"id": uid, "name": state.unit_name(uid)})
	var reduced: Array = []
	for uid in _reduced_in_supply(state, side):
		reduced.append({"id": uid, "name": state.unit_name(uid),
			"hex": str(state.unit_state[uid].get("hex", ""))})
	var drawn: Array = []
	for uid in _repl_drawn.get(side, []):
		drawn.append({"id": str(uid), "name": state.unit_name(str(uid))})
	var placed: Array = []
	for uid in _repl_placed.get(side, {}):
		placed.append({"id": str(uid), "name": state.unit_name(str(uid)),
			"hex": str(_repl_placed[side][uid].get("hex", ""))})
	var carry := int(_repl_carry.get(side, 0)) if _repl_turn == int(state.turn) else 0
	return {
		"left": replacement_left(state, side),
		"carry": carry,
		"dead": dead,
		"reduced": reduced,
		"hexes": replacement_hexes(state, side),
		"drawn": drawn,
		"placed": placed,
	}


## True while the player still has a legal Replacement to place, so the shell
## knows to open the choice window instead of quietly skipping 1.11.
func replacement_need_choice(state, side: String) -> bool:
	if _net_repl_active():
		return bool(_net_repl.get("needChoice", false))
	if not _repl_drawn.get(side, []).is_empty():
		return true
	if replacement_left(state, side) <= 0:
		return false
	if not _dead_cup(state, side).is_empty():
		return not replacement_hexes(state, side).is_empty()
	return not _reduced_in_supply(state, side).is_empty()


## Legal landing hexes: holds/neighbours a friendly unit that was not just
## returned, is in Trace Supply, is outside an EZOC and has stacking room.
func replacement_hexes(state, side: String) -> Array:
	var supply: Dictionary = state.supply_map(side)
	var anchors: Array = []
	for uid in state.unit_state:
		if not state.is_alive(str(uid)):
			continue
		if state.unit_side(str(uid)) != side:
			continue
		if _repl_fresh.has(str(uid)):
			continue
		var hx := str(state.unit_state[uid].get("hex", ""))
		if hx != "" and not anchors.has(hx):
			anchors.append(hx)
	var pool: Array = []
	for hx in anchors:
		_add_replacement_hex(state, side, supply, hx, pool)
		for nb in HexGridScript.neighbors(hx):
			_add_replacement_hex(state, side, supply, nb, pool)
	pool.sort()
	return pool


func _add_replacement_hex(state, side: String, supply: Dictionary, hx: String,
		pool: Array) -> void:
	if not state.hexes.has(hx) or pool.has(hx):
		return
	if not supply.has(hx) or state.is_enemy_zoc(hx, side):
		return
	if state.stack_count(hx, side) >= state._stack_limit_at(hx, side):
		return
	pool.append(hx)


## 1.11 draws the needed number of units from the cup in one random batch, then
## the player places them.  Drawing removes the units from the cup immediately:
## the random result cannot be re-rolled by putting them back.
func replacement_draw_all(state, side: String) -> Dictionary:
	var left := replacement_left(state, side)
	if left <= 0:
		return {"ok": false, "reason": "本回合没有剩余的补充兵"}
	var dead := _dead_cup(state, side)
	if dead.is_empty():
		return {"ok": false, "reason": "死杯里没有可返回的单位"}
	var pool := replacement_hexes(state, side)
	if pool.is_empty():
		return {"ok": false, "reason": "1.11：没有可放置的合法格"}
	var count := mini(left, dead.size())
	var picked: Array = []
	for i in range(count):
		var idx: int = state.rng.randi_range(0, dead.size() - 1)
		picked.append((dead[idx] as Dictionary).duplicate(true))
		dead.remove_at(idx)
	if not _repl_drawn.has(side):
		_repl_drawn[side] = []
	if not _repl_drawn_rec.has(side):
		_repl_drawn_rec[side] = {}
	var ids: Array = []
	for rec in picked:
		var uid := str((rec as Dictionary).get("id", ""))
		if uid == "":
			continue
		# 抽出的算子离开死杯；没有落地前只存在于待放栏，不能再次抽到。
		for i in range(state.eliminated.size() - 1, -1, -1):
			if str((state.eliminated[i] as Dictionary).get("id", "")) == uid:
				state.eliminated.remove_at(i)
		_repl_drawn[side].append(uid)
		_repl_drawn_rec[side][uid] = rec
		ids.append(uid)
	_repl_left[side] = left - int(ids.size())
	state.log_event("补充兵：从死杯随机抽到 %d 枚，待放置（1.11）" % int(ids.size()))
	return {"ok": true, "drawn": ids, "left": int(_repl_left.get(side, 0))}


## Place one already-drawn unit.  Points were spent at draw time, so this does
## not touch the allowance; the landing hex is re-validated against the current
## board (stack room included).
func replacement_place_drawn(state, side: String, uid: String, hx: String) -> Dictionary:
	var list: Array = _repl_drawn.get(side, [])
	var idx := list.find(uid)
	if idx < 0:
		return {"ok": false, "reason": "这枚算子不在待放置栏"}
	if not replacement_hexes(state, side).has(hx):
		return {"ok": false, "reason": "1.11：该格不在补给、在 EZOC 或没有友军可依托"}
	var rec: Dictionary = (_repl_drawn_rec.get(side, {}) as Dictionary).get(uid, {})
	var prior := str(state.control.get(hx, ""))
	var prior_dead := _dead_supply.has(hx)
	var prior_entry: bool = state.entered[side].has(hx)
	# 多枚放在同格时，无论按什么次序撤销，最后一枚都恢复首次放置前的局面。
	for placed in _repl_placed.get(side, {}).values():
		if placed["hex"] == hx:
			prior = str(placed["control"])
			prior_dead = bool(placed.get("dead_supply", prior_dead))
			prior_entry = bool(placed.get("entered", prior_entry))
			break
	state._place_unit(uid, hx, false)
	list.remove_at(idx)
	(_repl_drawn_rec.get(side, {}) as Dictionary).erase(uid)
	if not _repl_placed.has(side):
		_repl_placed[side] = {}
	_repl_placed[side][uid] = {"hex": hx, "control": prior, "dead_supply": prior_dead,
		"entered": prior_entry, "rec": rec}
	_repl_fresh[uid] = true
	state.log_event("补充兵：%s 放到 %s（1.11）" % [state.unit_name(uid), hx])
	state.invalidate_zoc()
	return {"ok": true, "unit": uid, "hex": hx}


## Before the phase ends, a just-placed unit can go back to the drawn tray and
## be placed again.  It never goes back into the cup, so the random draw stands.
func replacement_return_drawn(state, side: String, uid: String) -> Dictionary:
	var info: Dictionary = (_repl_placed.get(side, {}) as Dictionary).get(uid, {})
	if info.is_empty():
		return {"ok": false, "reason": "这枚算子不是本回合刚放下的"}
	var hx := str(info.get("hex", ""))
	state.unit_state.erase(uid)
	var rec: Dictionary = (info.get("rec", {}) as Dictionary).duplicate(true)
	if rec.is_empty():
		rec = {"id": uid, "side": side, "name": state.unit_name(uid)}
	(_repl_placed.get(side, {}) as Dictionary).erase(uid)
	if not _repl_drawn.has(side):
		_repl_drawn[side] = []
	if not _repl_drawn_rec.has(side):
		_repl_drawn_rec[side] = {}
	_repl_drawn[side].append(uid)
	_repl_drawn_rec[side][uid] = rec
	_repl_fresh.erase(uid)
	var still_held := false
	for other in state.unit_state:
		if state.is_alive(str(other)) and str(state.unit_state[other].get("hex", "")) == hx:
			still_held = true
			break
	if not still_held:
		if not bool(info.get("dead_supply", true)):
			_dead_supply.erase(hx)
		if not bool(info.get("entered", true)):
			state.entered[side].erase(hx)
		var prior := str(info.get("control", ""))
		if prior == "":
			state.control.erase(hx)
		else:
			state.control[hx] = prior
	state.log_event("补充兵：%s 从 %s 回栏重放（1.11）" % [state.unit_name(uid), hx])
	state.invalidate_zoc()
	return {"ok": true, "unit": uid}


func replacement_is_drawn(_state, side: String, uid: String) -> bool:
	if _net_repl_active():
		for rec in _net_repl.get("drawn", []):
			if str((rec as Dictionary).get("id", "")) == uid:
				return true
		return false
	return (_repl_drawn.get(side, []) as Array).has(uid)


func replacement_is_placed(_state, side: String, uid: String) -> bool:
	if _net_repl_active():
		for rec in _net_repl.get("placed", []):
			if str((rec as Dictionary).get("id", "")) == uid:
				return true
		return false
	return (_repl_placed.get(side, {}) as Dictionary).has(uid)


## 本回合刚补满、还能点一次撤回的算子（刚放下待放栏的不算，点它走回栏重放）。
func replacement_undoable(state, side: String) -> Array:
	if _net_repl_active():
		return (_net_repl.get("undoable", []) as Array).duplicate()
	var out: Array = []
	for raw in _repl_fresh.keys():
		var uid := str(raw)
		if (_repl_placed.get(side, {}) as Dictionary).has(uid):
			continue
		if state == null or not state.is_alive(uid) or state.unit_side(uid) != side:
			continue
		if bool(state.unit_state[uid].get("step_loss", false)):
			continue
		out.append(uid)
	return out


## Draw one unit from the Dead Pile at random and put it on the chosen hex.
func replacement_draw(state, side: String, hx: String) -> Dictionary:
	if replacement_left(state, side) <= 0:
		return {"ok": false, "reason": "本回合没有剩余的补充兵"}
	if not replacement_hexes(state, side).has(hx):
		return {"ok": false, "reason": "1.11：该格不在补给、在 EZOC 或没有友军可依托"}
	var dead := _dead_cup(state, side)
	if dead.is_empty():
		return {"ok": false, "reason": "死杯里没有可返回的单位"}
	var pick: Dictionary = dead[state.rng.randi_range(0, dead.size() - 1)]
	var uid := str(pick.get("id", ""))
	state.push_undo("补充兵")
	state._place_unit(uid, hx, false)
	_repl_fresh[uid] = true
	_repl_left[side] = int(_repl_left.get(side, 1)) - 1
	state.log_event("补充兵：%s 从死杯回到 %s（1.11）" % [state.unit_name(uid), hx])
	state.invalidate_zoc()
	return {"ok": true, "unit": uid, "hex": hx, "left": int(_repl_left.get(side, 0))}


## Flip one Reduced unit on the map back to full strength; it must trace supply
## but may sit in an EZOC (1.11).
func replacement_flip(state, side: String, uid: String) -> Dictionary:
	if replacement_left(state, side) <= 0:
		return {"ok": false, "reason": "本回合没有剩余的补充兵"}
	if not _reduced_in_supply(state, side).has(uid):
		return {"ok": false, "reason": "1.11：该单位不在补给或没有减损"}
	state.push_undo("补充兵")
	state.unit_state[uid]["step_loss"] = false
	_repl_fresh[uid] = true
	_repl_left[side] = int(_repl_left.get(side, 1)) - 1
	state.log_event("补充兵：%s 在 %s 补满（1.11）" % [
		state.unit_name(uid), str(state.unit_state[uid].get("hex", ""))])
	state.invalidate_zoc()
	return {"ok": true, "unit": uid, "left": int(_repl_left.get(side, 0))}


## 盘面上再点一次刚补满的算子：撤销这次 flip，把点数退回本回合额度。
## `_repl_fresh` 是 1.11 的“本回合刚返回/刚补满”集合，撤销后必须一并移除，
## 否则这枚算子会被误当成不能作为死杯落点依托的 fresh unit。
func replacement_undo_flip(state, side: String, uid: String) -> Dictionary:
	if (_repl_placed.get(side, {}) as Dictionary).has(uid):
		return {"ok": false, "reason": "刚放下的算子请回栏重放，不能按补满撤销"}
	if not _repl_fresh.has(uid):
		return {"ok": false, "reason": "这枚算子不是本回合刚补满的"}
	if not state.is_alive(uid) or state.unit_side(uid) != side:
		return {"ok": false, "reason": "该算子不在本方位图上"}
	if bool(state.unit_state[uid].get("step_loss", false)):
		return {"ok": false, "reason": "该算子已经是减损面"}
	state.unit_state[uid]["step_loss"] = true
	_repl_fresh.erase(uid)
	_repl_left[side] = int(_repl_left.get(side, 0)) + 1
	state.log_event("补充兵：撤销 %s 的补满（1.11）" % state.unit_name(uid))
	state.invalidate_zoc()
	return {"ok": true, "unit": uid, "left": int(_repl_left.get(side, 0))}


## Automatic path (AI side, or a headless game): random cup draw, else a random
## Reduced unit.  Same legality checks as the player flow.
func apply_replacements(state, side: String) -> Dictionary:
	begin_replacements(state, side)
	var used := 0
	var placed: Array = []
	var flipped: Array = []
	while replacement_left(state, side) > 0:
		var dead := _dead_cup(state, side)
		if not dead.is_empty():
			var pool := replacement_hexes(state, side)
			if pool.is_empty():
				break
			var hx := str(pool[state.rng.randi_range(0, pool.size() - 1)])
			var r := replacement_draw(state, side, hx)
			if not bool(r.get("ok", false)):
				break
			placed.append(str(r.get("unit", "")))
			used += 1
			continue
		var reduced := _reduced_in_supply(state, side)
		if reduced.is_empty():
			break
		var pick: String = reduced[state.rng.randi_range(0, reduced.size() - 1)]
		var r2 := replacement_flip(state, side, pick)
		if not bool(r2.get("ok", false)):
			break
		flipped.append(pick)
		used += 1
	return {"ok": true, "used": used, "left": replacement_left(state, side),
		"placed": placed, "flipped": flipped}


func _dead_cup(state, side: String) -> Array:
	var out: Array = []
	for rec in state.eliminated:
		if str((rec as Dictionary).get("side", "")) != side:
			continue
		var uid := str(rec.get("id", ""))
		if uid == "" or str(state.unit_def(uid).get("type", "")) == "garrison":
			continue
		if state.unit_state.has(uid) and state.is_alive(uid):
			continue
		out.append(rec)
	return out


func _reduced_in_supply(state, side: String) -> Array:
	var supply: Dictionary = state.supply_map(side)
	var out: Array = []
	for uid in state.unit_state:
		if not state.is_alive(str(uid)):
			continue
		if state.unit_side(str(uid)) != side:
			continue
		if str(state.unit_def(str(uid)).get("type", "")) == "garrison":
			continue
		if not bool(state.unit_state[uid].get("step_loss", false)):
			continue
		var hx := str(state.unit_state[uid].get("hex", ""))
		if hx != "" and supply.has(hx):
			out.append(str(uid))
	out.sort()
	return out


# ---------------------------------------------------------------- Hitler withdrawal (2.1)
## 2.1 with errata 5-20/3: the roll belongs to the German Reinforcements phase,
## starting on turn 6, and turn 8 is automatic.  When it fires, every Exploit
## capable German unit leaves the map; eight keepers (2x 9-5-10, 3x 2-5-10,
## 3x 3-5-10) come back at full strength onto hexes adjacent to a German unit
## that is still on the map.  The landing hex may be in an EZOC and need not
## trace supply.  Exploit units left in the Dead Cup stay there (2.1b).
const HITLER_KEEPERS := [["9-5-10", 2], ["2-5-10", 3], ["3-5-10", 3]]


func apply_hitler_if_due(state) -> Dictionary:
	if _hitler_done:
		return {"ok": true, "fired": false, "reason": "已发生过"}
	var detail := hitler_trigger("axis")
	if detail.is_empty():
		return {"ok": true, "fired": false, "reason": "本回合不掷骰"}
	var trigger := str(detail.get("trigger", ""))
	var fires := false
	if trigger.begins_with("自动"):
		fires = true
		state.log_event("希特勒撤编：第 %d 回合自动发生（2.1）" % state.turn)
	else:
		# 2.1 一回合只掷一次：阶段被重新进入（回退阶段、在此时点读档）不得重掷。
		if _hitler_rolled_turn == int(state.turn):
			return {"ok": true, "fired": false, "reason": "本回合已掷过"}
		var need := _hitler_need(trigger)
		var roll: int = state.roll_d6()
		_hitler_rolled_turn = int(state.turn)
		fires = need > 0 and roll <= need
		state.log_event("希特勒撤编：掷 %d，需 ≤ %d → %s（2.1）" % [
			roll, need, "发生" if fires else "不发生"])
	if not fires:
		return {"ok": true, "fired": false, "reason": trigger}
	return apply_hitler_withdrawal(state)


func _hitler_need(trigger: String) -> int:
	var re := RegEx.create_from_string("1d6\\s*≤\\s*(\\d)")
	var m: RegExMatch = re.search(trigger)
	return int(m.get_string(1)) if m != null else 0


func apply_hitler_withdrawal(state) -> Dictionary:
	if _hitler_done:
		return {"ok": true, "fired": false, "reason": "已发生过"}
	_hitler_done = true
	var removed: Array = []
	var adjacent := {}
	for uid in state.unit_state:
		if not state.is_alive(str(uid)):
			continue
		# 2.1a 只管地图上的单位；未落格的单位不参与撤编。
		if not state.is_on_map(str(uid)):
			continue
		if state.unit_side(str(uid)) != "axis":
			continue
		if bool(state.unit_def(str(uid)).get("exploit", false)):
			removed.append(str(uid))
		else:
			# 2.1a 只依托撤编后仍留在地图上的单位。刚返回的单位不能继续向外延伸。
			for nb in state._nb_list.get(state.unit_state[uid]["hex"], []):
				adjacent[nb] = true
	# 2.1b 只从这次撤编的单位中选出留用部队，原来的死杯保持不动。
	for uid in removed:
		state.unit_state.erase(uid)
	var returned: Array = []
	for row in HITLER_KEEPERS:
		var stats := str(row[0])
		var need := int(row[1])
		while need > 0:
			var pick := _keeper_from_withdrawn(state, removed, stats)
			if pick == "":
				break
			# 2.1a 要求这 8 枚全部返回：先找有堆叠余量的格，堆满时按 1.5 超堆叠放置。
			var hx := _keeper_hex(state, adjacent, pick, false)
			if hx == "":
				hx = _keeper_hex(state, adjacent, pick, true)
			if hx == "":
				state.log_event("希特勒撤编：无合法相邻格，缺少 %s 的返回（2.1a）" % stats)
				break
			state._place_unit(pick, hx, false)
			returned.append(pick)
			need -= 1
	state.log_event("希特勒撤编：撤走 %d 个可进击单位，返回 %d 个满编单位（2.1a）" % [
		removed.size(), returned.size()])
	state.invalidate_zoc()
	# The withdrawal is a one-time, game-shaping event; do not allow it to be
	# rolled back halfway through the replay stack.
	state.lock_undo()
	return {"ok": true, "fired": true, "removed": removed, "returned": returned}


func _keeper_from_withdrawn(state, removed: Array, stats: String) -> String:
	var pool: Array = []
	for uid in removed:
		if state.is_alive(uid):
			continue
		var d: Dictionary = state.unit_def(uid)
		if "%d-%d-%d" % [int(d.get("attack", 0)), int(d.get("defense", 0)),
				int(d.get("movement", 0))] != stats:
			continue
		pool.append(uid)
	if pool.is_empty():
		return ""
	return str(pool[state.rng.randi_range(0, pool.size() - 1)])


## Any hex adjacent to a German unit still on the map after the removal; EZOC and
## supply are both irrelevant here. 只有“格内有敌军”和地形不可通行是硬限制；
## 堆叠余量优先满足，堆满时按 1.5 允许超堆叠，保证 2.1a 的 8 枚足额返回。
func _keeper_hex(state, adjacent: Dictionary, uid: String, allow_overstack: bool) -> String:
	var pool: Array = []
	for nb in adjacent:
		if not state.enemy_units_at(nb, "axis").is_empty() or state.terrain_mp_for(uid, nb) >= IMPASSABLE:
			continue
		if allow_overstack or state.stack_count(nb, "axis") < state._stack_limit_at(nb, "axis"):
			pool.append(nb)
	if pool.is_empty():
		return ""
	pool.sort()
	return str(pool[state.rng.randi_range(0, pool.size() - 1)])


# ---------------------------------------------------------------- air strike
func air_strike_phases(side: String) -> Array:
	if side == "axis":
		return ["movement", "exploitation"]
	if side == "soviet":
		return ["movement"]
	return []


func air_strike_rating(side: String) -> int:
	var ratings: Dictionary = tables.air.get("ratings", {})
	var row: Dictionary = ratings.get(side, {})
	return int(row.get("air_strike", 0))


func air_strike_dice(side: String) -> int:
	var row := _turn_row(_turn)
	if not row.is_empty():
		var air := str((row.get("air", {}) as Dictionary).get(side, "None"))
		if air == "Two Dice":
			return 2
		if air == "One Die":
			return 1
		return 0
	# Data fallback for a scenario without a turn row.
	if side == "axis":
		return 2 if _turn <= 6 else 1
	return 0 if _turn <= 4 else 1


func _turn_row(turn_no: int) -> Dictionary:
	var rows = scenario.get("turns", [])
	if rows is Array:
		for row in rows:
			if row is Dictionary and int(row.get("turn", 0)) == turn_no:
				return row
	return {}


## AFB 1.11: one or more Replacements are printed on each turn's Orders of
## Arrival; they must be used that turn if any dead or Reduced unit can take one.
func replacements_for_turn(side: String) -> int:
	var row := _turn_row(_turn)
	if row.is_empty():
		return 0
	return int((row.get("replacements", {}) as Dictionary).get(side, 0))


## AFB 2.1 (errata 5-20/3): German Reinforcements from turn 6 roll 1d6, and on
## turn 8 it happens automatically.  Returns {} when there is nothing to roll.
func hitler_trigger(side: String) -> Dictionary:
	var row := _turn_row(_turn)
	if row.is_empty():
		return {}
	var detail = (row.get("hitler", {}) as Dictionary).get(side, {})
	return detail if detail is Dictionary else {}


func air_strike_max(side: String) -> int:
	# 1.9: the allowance is the sum of the rolled dice, so the hard ceiling is
	# 12 for the Germans (2d6) and 6 for the Soviets (1d6 from Turn 5).
	if side == "axis":
		return 12
	if side == "soviet":
		return 6
	return 0


## AFB 地图右侧印刷的 Turn Record Chart：10 个单列格，格内已印回合号与
## 该回合的援军/撤编信息，所以不能再盖 parchment 条带，只走金色当前格框
## 与回合标记。几何取 afb.png 原图像素（1 格 = 4239..4589，共 10 格）。
func turn_track() -> Dictionary:
	return {
		"x": 4239.0,
		"y": 1185.0,
		"cell_w": 350.0,
		"cell_h": 139.0,
		"step_y": 150.1,
		"turns": 10,
		"cols": 1,
		"rows": 10,
		"reinf_band": false,
		"marker_size": 40.0,
		"marker_dx": -34.0,
		"marker_dy": 0.0,
	}


## The rolled allowance is the real cap: 1.9 lets a side roll one or two dice and
## that total is everything it gets for the turn, so 12 is only a hard ceiling.
func air_strike_limit(_side: String, _weather: String) -> int:
	return air_strike_max(_side)


## 1.9b: breakdown halves have their own printed rating (German 2 / Soviet 1).
func air_strike_breakdown_rating(side: String) -> int:
	var ratings: Dictionary = tables.air.get("ratings", {})
	var row: Dictionary = ratings.get(side, {})
	return int(row.get("breakdown", 0))


## 1.9b: at most 6 German / 4 Soviet breakdowns per turn (Air Strike Table).
func air_breakdown_limit(side: String) -> int:
	var row: Dictionary = tables.air.get("breakdown_limit_per_turn", {})
	return int(row.get(side, 0))


func air_strike_rolls_per_turn() -> bool:
	return true


## AFB 1.9 操作优化：空袭结算后点名窗不自动收起，可继续点下一个目标格；
## 只有玩家点面板 × 或本方空袭用完时才关闭。
func air_pick_stays_open() -> bool:
	return true


func air_strike_result(_side: String, rating: int, roll: int, mod: int) -> Dictionary:
	var modified := roll + mod
	return {"modified": modified, "dg": modified <= rating, "step": false}


func air_strike_kill_rule(_side: String) -> Dictionary:
	# 1.9a: each unit in the hex rolls separately; 5-6 loses one step.
	return {"success": [5, 6], "chooser": "target", "per_unit": true}


func air_step_loss_chooser() -> String:
	return "target"


func air_strike_barrage_mod(_target_hx: String, mod: int) -> int:
	return mod


## AFB 1.9：本作只有空袭这一种弹幕，炮兵不作炮击结算，所以表格窗出「空袭表」。
func barrage_table_kind() -> String:
	return "air"


func barrage_table_notes() -> Array:
	return [
		"每次空袭对目标格掷 1 次 1d6 + 地形修正 ≤ 空袭值 → 整格 DG；再对格内每枚单位各掷 1 次击杀骰（1.9a）。",
		"击杀骰 5–6 掉一步、1–4 无效果；命中哪枚由那枚自己的骰决定，玩家不选（1.9a）。",
		"印值：德军空袭 4 / 拆分 2，苏军空袭 3 / 拆分 1；拆分子同表判定（1.9b）。",
		"地形修正：城市 +1、密林 +1，其余 0（与地形效果表「炮击」列同源）。",
		"本作没有炮兵炮击表；每回合可用几次空袭另按 1.11 掷骰，那不是本表的判定骰。",
	]


# ---------------------------------------------------------------- retreats
## AFB 1.10: Garrison units cannot move, but they defend and retreat normally.
func can_retreat_unit(state, uid: String) -> bool:
	if state.unit_class(uid) == "garrison":
		return true
	return super.can_retreat_unit(state, uid)


## Both AFB TECs print P for lake hexsides: a unit forced to retreat through
## one is destroyed, not merely given a 9.0b step loss.
func retreat_eliminates_unit(state, uid: String, hx: String, outward: Array) -> bool:
	for nb in outward:
		var kind: String = state.edge_kind(hx, str(nb)).to_lower()
		# 湖上桥若已被炸断，`edge_cost` 仍会因桥 token 返回 0；但格边实际已是
		# 不可穿越的湖面，仍按 TEC 的 P 处理。
		if kind.contains("lake") and state.bridge_blocks_move(hx, str(nb)):
			return true
		if state.edge_cost(hx, str(nb), state.unit_def(uid), uid) >= IMPASSABLE:
			return true
	return false


# ---------------------------------------------------------------- victory
## PVE AI 简报（见 docs/PVE-AI-方案-2026-12-15.md 第四、六节）：VP 格来自
## 剧本 victory.locations，缺省回落到作品胜利表；权重取每格 vp。
func ai_brief(state, side: String) -> Dictionary:
	if state == null:
		return {}
	var locations: Array = []
	var vic = state.scenario.get("victory", {})
	if vic is Dictionary and vic.get("locations", []) is Array:
		locations = vic.get("locations", [])
	if locations.is_empty():
		locations = tables.victory_locations()
	var targets: Array = []
	var seen := {}
	for loc in locations:
		if not (loc is Dictionary):
			continue
		var h := str(loc.get("hex", ""))
		if h == "" or seen.has(h) or not state.hexes.has(h):
			continue
		seen[h] = true
		var w := maxf(1.0, float(loc.get("vp", 1)))
		targets.append({"hex": h, "weight": w,
			"label": str(loc.get("name", h))})
	var notes: Array = [
		"苏军控制的 VP 格才计分，%s 方须争夺并守住这些格" % side,
		"苏军控制 40 分制：苏剩 22 分平、≤21 德军胜、≥23 苏胜；斯摩棱斯克两格分记 1+2 分",
		"德军历史突击为开局候选；预计苏军剩 22 分时先比较夺稳 1 分 vs 冒险争 3 分导致其他地点失守",
		"1.8a：苏军可夺回 VP，但德军进入过的苏补给源永久失效；日兹德拉 A.42.0、尤赫诺夫 A.46.9 兼 VP 与补给源",
	]
	return {"source": "afb", "targets": targets, "notes": notes,
		"plans": _ai_brief_plans(side)}


func _ai_brief_plans(side: String) -> Array:
	return [
		{"id": "historical_assault", "side": "axis", "historical": true,
			"label": "开局历史突击（斯摩棱斯克/日兹德拉方向），按 40 分制压到苏军 ≤21 分"},
		{"id": "safe_vs_risk", "side": "axis",
			"label": "末回合预计苏军剩 22 分时比较：夺稳 1 分转为德胜 vs 冒险争 3 分但其他地点失守"},
		{"id": "soviet_hold_23", "side": "soviet",
			"label": "保 23 分以上：保留机动兵力夺回薄弱目标；即使主城丢失，其他目标仍可能拉回 23 分"},
		{"id": "soviet_supply_recover", "side": "soviet",
			"label": "反攻夺回失地恢复 1 分；被德军进入过的补给源永久失效，需另寻补给源；撤编与阵亡池分开计（2.1）"},
	]


## 判胜对照（新 AI 方案）：AFB 按苏军控制分查档（越少德军越好）。
## score 统一成该 side 越大越好；路径带 supply_dead 以表达 1.8a 永久失补给。
func ai_victory(state, side: String) -> Dictionary:
	if state == null:
		return {}
	var vp := int(compute_vp(state).get("vp", 0))
	var score := vp if side == "soviet" else -vp
	var vic = state.scenario.get("victory", {})
	var raw: Array = vic.get("thresholds", []) if vic is Dictionary else []
	var bands: Array = []
	for t in raw:
		if not (t is Dictionary):
			continue
		var lo := int(t.get("min", -999))
		var hi := int(t.get("max", 999))
		if side == "soviet":
			bands.append({"min": lo, "max": hi, "text": str(t.get("text", ""))})
		else:
			bands.append({"min": -hi, "max": -lo, "text": str(t.get("text", ""))})
	bands.sort_custom(func(a, b): return int(a["min"]) < int(b["min"]))
	var paths: Array = []
	var locs: Array = []
	if vic is Dictionary and vic.get("locations", []) is Array:
		locs = vic.get("locations", [])
	if locs.is_empty():
		locs = tables.victory_locations()
	var live_sources := supply_sources(state.hexes, "soviet")
	for loc in locs:
		if not (loc is Dictionary):
			continue
		var h := str(loc.get("hex", ""))
		if h == "" or not state.hexes.has(h):
			continue
		var held := str(state.control_of(h)) == "soviet"
		var is_source := str(state.hexes[h].get("supply", "")) == "soviet"
		var dead := _dead_supply.has(h)
		var path := {"id": "vp:" + str(loc.get("name", h)) + ":" + h,
			"label": str(loc.get("name", h)), "side": side,
			"hexes": [h], "weight": maxf(1.0, float(loc.get("vp", 1))),
			"vp": int(loc.get("vp", 0)), "kind": "vp",
			"supply_source": is_source, "supply_dead": dead,
			"met": held if side == "soviet" else not held,
			"progress": {"held": held, "vp": int(loc.get("vp", 0)),
				"supply": is_source, "supply_dead": dead,
				"live_sources": live_sources.size()}}
		paths.append(path)
	var last_turn: int = int(state.scenario.get("lastTurn", state.turn)) if state.scenario is Dictionary else int(state.turn)
	var win_plans: Array = [
		{"id": "score_40", "owner": side, "side": side,
			"label": "苏军控制分查档：苏剩 ≤21 德胜、22 平、≥23 苏胜；按格分别计分",
			"mode": "score", "tier": 2, "latest_turn": last_turn,
			"risk_22_vs_23": true},
		{"id": "historical_assault", "owner": "axis", "side": "axis",
			"label": "开局历史突击为候选；末回合预计苏 22 时比较夺稳 1 分（平→德胜）与冒险争 3 分",
			"mode": "score", "tier": 0, "latest_turn": last_turn, "historical": true},
	]
	return {"source": "afb", "side": side, "score": score, "vp": vp,
		"bands": bands, "paths": paths, "win_plans": win_plans,
		"soviet_supply_sources": live_sources,
		"dead_supply": _dead_supply.keys(),
		"remaining_turns": maxi(0, last_turn - int(state.turn) + 1),
		"last_turn": last_turn,
		"notes": ["22 分平局；苏军守 23 分以上，德军压到 21 分以下",
			"1.8a：德军进入过的苏补给源永久失效；苏收复只恢复控制/VP"]}


func compute_vp(state) -> Dictionary:
	var locations: Array = []
	var vic = state.scenario.get("victory", {}) if state != null else {}
	if vic is Dictionary and vic.get("locations", []) is Array:
		locations = vic.get("locations", [])
	if locations.is_empty():
		locations = tables.victory_locations()
	var vp := 0
	var details: Array = []
	for loc in locations:
		if not loc is Dictionary:
			continue
		var hx := str(loc.get("hex", ""))
		if hx == "" or not state.hexes.has(hx):
			continue
		var owner := str(state.control.get(hx, "soviet"))
		if owner == "soviet":
			var points := int(loc.get("vp", 0))
			vp += points
			if points > 0:
				details.append("%s %d" % [str(loc.get("name", hx)), points])
	return {"vp": vp, "details": details}


## 编制 AI 分组按 1941 年斯摩棱斯克战役期间的历史上级军团：
## 德军按装甲集群/集团军，苏军按方面军。转隶单位归主要作战阶段隶属；
## 后方警备师合为集团军群直属组。
const AFB_AI_AXIS_FORM_GROUP := {
	"3 Pz Div": "2pz", "4 Pz Div": "2pz", "10 Pz Div": "2pz",
	"17 Pz Div": "2pz", "18 Pz Div": "2pz",
	"10 Mot Div": "2pz", "29 Mot Div": "2pz", "1 Cav Div": "2pz",
	"Deutld Inf Rgt": "2pz", "Fuher Inf Rgt": "2pz",
	"11 SS Inf Rgt": "2pz", "GD Inf Rgt": "2pz",
	"7 Pz Div": "3pz", "12 Pz Div": "3pz", "19Pz": "3pz",
	"20 Pz Div": "3pz", "14 Mot": "3pz", "53 Inf Rgt": "3pz",
	"18 Mot Div": "3pz", "20 Mot Div": "3pz",
	"86 Inf Div": "a9", "206 Inf Div": "a9", "900 Inf Bde": "a9",
}

const AFB_AI_AXIS_NAME_GROUP := {
	"106|inf": "2pz",
	"5|inf": "a9", "6|inf": "a9", "8|inf": "a9", "26|inf": "a9",
	"28|inf": "a9", "35|inf": "a9", "87|inf": "a9", "129|inf": "a9",
	"161|inf": "a9", "162|inf": "a9",
	"7|inf": "a4", "15|inf": "a4", "23|inf": "a4", "34|inf": "a4",
	"78|inf": "a4", "137|inf": "a4", "197|inf": "a4", "252|inf": "a4",
	"258|inf": "a4", "263|inf": "a4", "268|inf": "a4", "292|inf": "a4",
	"17|inf": "a2", "31|inf": "a2", "255|inf": "a2",
	"221|sec": "rear", "286|sec": "rear", "403|sec": "rear",
}

const AFB_AI_SOV_GROUPS := {
	"west": {
		"inf": [17, 18, 38, 46, 50, 64, 73, 89, 91, 108, 126, 129,
			134, 144, 152, 153, 158, 161, 162, 166, 174, 178, 179, 186,
			214, 229, 233, 242, 243, 244, 246, 250, 251],
		"mot": [1, 220],
		"tk": [13, 14, 17, 18, 48, 51, 57, 101, 107],
		"cav": [45, 50, 53],
	},
	"reserve": {
		"inf": [19, 53, 100, 107, 119, 120, 133, 145, 149, 211, 217,
			222, 247, 248, 249, 303, 309],
		"mot": [103, 106, 221],
		"tk": [102, 104, 105, 109, 110],
		"mil": [1, 2, 4, 5, 6, 7, 8, 9, 13, 17, 18, 21],
		"mtn": [194],
	},
	"bryansk": {
		"inf": [55, 61, 102, 110, 117, 121, 127, 132, 137, 143, 148,
			151, 154, 155, 160, 167, 172, 187, 269, 278, 279, 280, 282, 287],
		"mot": [219],
		"tk": [50, 55, 108],
		"cav": [4, 21, 32, 43, 47, 52],
		"abn": [4],
	},
}

const AFB_AI_AXIS_SPECS := [
	["2pz", "第2装甲集群"],
	["3pz", "第3装甲集群"],
	["a9", "第9集团军"],
	["a4", "第4集团军"],
	["a2", "第2集团军"],
	["rear", "集团军群直属/后方警备"],
]

const AFB_AI_SOV_SPECS := [
	["west", "西方面军"],
	["reserve", "预备方面军"],
	["bryansk", "布良斯克方面军"],
]


func _afb_ai_sov_lookup() -> Dictionary:
	var out := {}
	for fid in AFB_AI_SOV_GROUPS:
		var by_type: Dictionary = AFB_AI_SOV_GROUPS[fid]
		for typ in by_type:
			for num in by_type[typ]:
				out["%s|%s" % [str(num), str(typ)]] = str(fid)
	return out


func _afb_ai_pack(buckets: Dictionary, specs: Array) -> Array:
	var out: Array = []
	for spec in specs:
		var ids: Array = buckets.get(spec[0], [])
		if ids.is_empty():
			continue
		out.append({"id": spec[0], "label": spec[1], "unit_ids": ids})
	return out


func ai_formations(state, side: String) -> Array:
	if state == null or state.unit_defs == null:
		return []
	var present := _ai_present_unit_ids(state, side)
	if side == "soviet":
		var buckets := {"west": [], "reserve": [], "bryansk": []}
		var lookup := _afb_ai_sov_lookup()
		for raw in present:
			var uid := str(raw)
			var d: Dictionary = state.unit_defs.get(uid, {})
			if d.is_empty():
				continue
			var nm := str(d.get("name", "")).strip_edges()
			var first := nm.split(" ", false)[0] if nm != "" else ""
			var key := "%s|%s" % [first, str(d.get("type", "")).strip_edges()]
			var fid := str(lookup.get(key, ""))
			if fid != "":
				(buckets[fid] as Array).append(uid)
		return _afb_ai_pack(buckets, AFB_AI_SOV_SPECS)
	if side == "axis":
		var buckets := {"2pz": [], "3pz": [], "a9": [], "a4": [], "a2": [], "rear": []}
		for raw in present:
			var uid := str(raw)
			var d: Dictionary = state.unit_defs.get(uid, {})
			if d.is_empty():
				continue
			var fv = d.get("formation", "")
			var fkey := str(fv).strip_edges() if fv != null else ""
			var fid := str(AFB_AI_AXIS_FORM_GROUP.get(fkey, ""))
			if fid == "":
				var key := "%s|%s" % [
					str(d.get("name", "")).strip_edges(),
					str(d.get("type", "")).strip_edges(),
				]
				fid = str(AFB_AI_AXIS_NAME_GROUP.get(key, ""))
			if fid != "":
				(buckets[fid] as Array).append(uid)
		return _afb_ai_pack(buckets, AFB_AI_AXIS_SPECS)
	return super.ai_formations(state, side)
