class_name NetViewMirror
extends RefCounted

## 把裁判下发的本席 view 投影回客户端 GameState。
##
## 客户端盘面仍然用同一套 GameState / BoardView / 战斗预判；这里只搬裁判
## 已经公开的动态事实，不搬随机数、对手私有待选和命令回执。单位定义、
## 地图和作品专规由客户端自己载入，因此不会因为镜像而换一套规则。

static func apply(state, view: Dictionary) -> bool:
	return _apply_view(state, view, [], true)


## 增量应用：只搬运自上次界面消费以来变化/移除的单位，顶层字段仍按同一口径覆盖。
static func apply_delta(state, view: Dictionary, delta: Dictionary) -> bool:
	if delta.is_empty():
		return false
	var changed = delta.get("units", [])
	var removed = delta.get("removed", [])
	return _apply_view(state, view,
		changed if changed is Array else [], false,
		removed if removed is Array else [])


static func _apply_view(state, view: Dictionary, changed_units: Array,
		full_units: bool, removed_units: Array = []) -> bool:
	if state == null or view.is_empty():
		return false
	state.turn = int(view.get("turn", state.turn))
	state.phase = int(view.get("phase", state.phase))
	state.active_side = str(view.get("activeSide", state.active_side))
	state.weather = str(view.get("weather", state.weather))
	state.game_over = bool(view.get("gameOver", state.game_over))
	state.control = (view.get("control", {}) as Dictionary).duplicate(true)
	if view.has("ammo"):
		state.ammo = (view.get("ammo", {}) as Dictionary).duplicate(true)
	if view.has("barrage") and state.barrage != null:
		state.barrage.restore(view.get("barrage", {}) as Dictionary)
	if view.has("offmap") and state.offmap != null:
		state.offmap.restore(view.get("offmap", {}) as Dictionary)
	if view.has("reinfDue"):
		state.due_reinforcements = (view.get("reinfDue", []) as Array).duplicate(true)
	var reinf = view.get("reinf", {})
	if reinf is Dictionary:
		state.reinforcement_hold_pending = bool(reinf.get("hold", false))
		state.reinforcement_choices = (reinf.get("choices", []) as Array).duplicate(true)
	else:
		state.reinforcement_hold_pending = false
		state.reinforcement_choices = []
	if view.has("air"):
		_apply_air(state, view.get("air", {}) as Dictionary)
	if view.has("work") and view.get("work") is Dictionary:
		_apply_work(state, view.get("work", {}) as Dictionary)

	var units: Dictionary = view.get("units", {})
	if full_units:
		var seen := {}
		for raw_uid in units.keys():
			var uid := str(raw_uid)
			if _apply_one_unit(state, uid, units[raw_uid]):
				seen[uid] = true
		for raw_uid in state.unit_state.keys():
			if not seen.has(str(raw_uid)):
				_mark_unit_gone(state, str(raw_uid))
	else:
		var touched := {}
		for raw_uid in changed_units:
			var uid := str(raw_uid)
			touched[uid] = true
			if units.has(uid):
				_apply_one_unit(state, uid, units[uid])
			else:
				_mark_unit_gone(state, uid)
		for raw_uid in removed_units:
			var uid := str(raw_uid)
			if not touched.has(uid):
				_mark_unit_gone(state, uid)

	var setup: Dictionary = view.get("setup", {})
	if not setup.is_empty():
		# 紧凑视图在非初设期只带 active/side：缺的键保留本机值，不把初设分组清空。
		state.setup_active = bool(setup.get("active", state.setup_active))
		state.setup_side = str(setup.get("side", state.setup_side))
		if setup.has("groups"):
			state.setup_groups = (setup.get("groups", state.setup_groups) as Array).duplicate(true)
		state.setup_selected = int(setup.get("selected", state.setup_selected))
		state.setup_selected_unit = str(setup.get("selectedUnit", state.setup_selected_unit))
		if setup.has("selectedUnits"):
			state.setup_selected_units = (setup.get("selectedUnits", []) as Array).duplicate()
		state.setup_placed_units = int(setup.get("placed", state.setup_placed_units))
		if setup.has("sideConfirmed"):
			state.setup_side_confirmed = (setup.get("sideConfirmed", {}) as Dictionary).duplicate(true)
	state.drop_zoc_cache()
	if state.get("_supply_cache") is Dictionary:
		state._supply_cache.clear()
	# 客机镜像绕过了 _set_control/_retire_unit 等写入点，必须自己推进版本号，
	# 否则按 state_revision 缓存的胜负（INS _vp_cache）与补给图不会失效。
	state.state_revision = int(state.state_revision) + 1
	return true


static func _apply_one_unit(state, uid: String, raw_src) -> bool:
	if not raw_src is Dictionary:
		return false
	if not state.unit_state.has(uid):
		# 空降、增援和从 off-map 入场的算子开局不在 unit_state 里；
		# view 只列裁判当前放上图的单位，缺失时按本机 unit_defs 补一份动态壳。
		if not state.unit_defs.has(uid):
			return false
		state.unit_state[uid] = {
			"hex": "", "step_loss": false, "dg": false, "oos": false, "mover_suit": -1,
			"mp_spent": 0.0, "moved": false, "attacked": false,
			"defended": false, "defend_exempt": false, "air_dropped_turn": -1,
			"entry_turn": -1, "reinf_turn": -1, "reinf_hex": "",
			"no_move_turn": -1, "barraged_turn": -1,
			"start_in_ezoc": false, "eliminated": false,
		}
	var src: Dictionary = raw_src
	var st: Dictionary = state.unit_state[uid]
	st["hex"] = str(src.get("hex", ""))
	st["eliminated"] = false
	# 紧凑视图只带非默认字段：这里按缺省值补齐；完整视图字段齐全，结果与逐键搬运等价。
	st["controller"] = str(src.get("controller",
		str((state.unit_defs.get(uid, {}) as Dictionary).get("side", ""))))
	st["face_back"] = bool(src.get("faceBack", src.get("face_back", false)))
	st["step_loss"] = bool(src.get("stepLost", src.get("step_loss", false)))
	st["dg"] = bool(src.get("dg", false))
	st["moved"] = bool(src.get("moved", false))
	st["attacked"] = bool(src.get("attacked", false))
	st["disordered"] = bool(src.get("disordered", false))
	st["defended"] = bool(src.get("defended", false))
	st["defend_exempt"] = bool(src.get("defendExempt", src.get("defend_exempt", false)))
	st["start_in_ezoc"] = bool(src.get("startInEzoc", src.get("start_in_ezoc", false)))
	st["exited"] = bool(src.get("exited", false))
	st["oos"] = bool(src.get("oos", false))
	st["road_marched"] = bool(src.get("roadMarched", src.get("road_marched", false)))
	st["stadium_jumper"] = bool(src.get("stadiumJumper", src.get("stadium_jumper", false)))
	st["mp_spent"] = float(src.get("mpSpent", 0.0))
	st["barraged_turn"] = int(src.get("barragedTurn", -1))
	st["air_dropped_turn"] = int(src.get("airDroppedTurn", -1))
	st["entry_turn"] = int(src.get("entryTurn", -1))
	st["reinf_turn"] = int(src.get("reinfTurn", -1))
	st["reinf_hex"] = str(src.get("reinfHex", ""))
	st["no_move_turn"] = int(src.get("noMoveTurn", -1))
	st["air_moves"] = int(src.get("airMoves", 0))
	st["mover_suit"] = int(src.get("moverSuit", -1))
	return true


static func _mark_unit_gone(state, uid: String) -> void:
	if not state.unit_state.has(uid):
		return
	var gone: Dictionary = state.unit_state[uid]
	gone["eliminated"] = true
	# 被消灭的算子不能在客机上继续占格：旧位置留着会让 ZOC、堆叠、
	# 道路行军与“本回合已移动/已攻击”等盘面判断按战斗前的局面算。
	gone["hex"] = ""
	gone["moved"] = false
	gone["attacked"] = false
	gone["defended"] = false
	gone["mp_spent"] = 0.0


## 空降动态只搬本席可见部分：INS 的 DZ/LZ 标记是双方可见的盘面信息；
## 放置/改选状态（选中、点数、滑翔机待定）仍只发给空降方。
static func _apply_air(state, air: Dictionary) -> void:
	if air.is_empty():
		return
	# FJ 的空运账本（订单、Ju-52 余量、待选）跟着视图走：
	# 轴心拿到完整订单与余量，但待选按席位过滤；盟军只拿防空待选和公开损耗。
	if air.has("ledger") and air.get("ledger") is Dictionary:
		var ledger_key := "fjAirSupport" if str(air.get("planner", "")) == "airSupport" else "airlift"
		state.vp_ledger[ledger_key] = (air.get("ledger") as Dictionary).duplicate(true)
	if air.has("airliftLost"):
		state.vp_ledger.get_or_add("airlift", {})["lost"] = int(air["airliftLost"])
	if air.has("noPoints"):
		# INS 历史方案（5.3/5.4/5.9–5.12 等）免空投点；这是公共规则状态，
		# 不镜像的话客机仍按“有空投点”显示空降名册并走错提示。
		state.air_no_points = bool(air.get("noPoints", false))
	if air.has("dzActive"):
		state.dz_active = bool(air.get("dzActive", state.dz_active))
	if air.has("dzSide"):
		state.dz_side = str(air.get("dzSide", state.dz_side))
	if air.has("dzMode"):
		state.dz_mode = str(air.get("dzMode", state.dz_mode))
	elif air.has("mode"):
		state.dz_mode = ""
		state.dz_choice = ""
	if air.has("markers"):
		state.dz_markers = (air.get("markers", []) as Array).duplicate(true)
	elif air.has("mode"):
		# 对手席的 air 块只有公开字段；不能让本机载入剧本时自带的 DZ 标记
		# 或已投送名册继续留在客机状态里，否则“只发空降方”的过滤形同虚设。
		state.dz_markers = []
	if air.has("dzAltMarker"):
		state.dz_alt_marker = str(air.get("dzAltMarker", state.dz_alt_marker))
	if air.has("dzAltOptions"):
		state.dz_alt_options = (air.get("dzAltOptions", []) as Array).duplicate()
	elif air.has("mode"):
		state.dz_alt_marker = ""
		state.dz_alt_options = []
	if air.has("dzChoice"):
		state.dz_choice = str(air.get("dzChoice", state.dz_choice))
	if air.has("dzSelected"):
		state.dz_selected = str(air.get("dzSelected", ""))
	elif air.has("mode"):
		state.dz_selected = ""
	if air.has("points"):
		state.air_points = (air.get("points", {}) as Dictionary).duplicate()
	elif air.has("mode"):
		state.air_points = {"airDrop": 0, "glider": 0}
	if air.has("spent"):
		state.air_spent = (air.get("spent", {}) as Dictionary).duplicate()
	elif air.has("mode"):
		state.air_spent = {"airDrop": 0, "glider": 0}
	if air.has("done"):
		state.air_done = (air.get("done", {}) as Dictionary).duplicate(true)
	elif air.has("mode"):
		state.air_done = {}
	if air.has("gliderPending"):
		state.air_glider_pending = (air.get("gliderPending", {}) as Dictionary).duplicate(true)
	elif air.has("mode"):
		state.air_glider_pending = {}
	if air.has("dropSelected"):
		state.drop_selected = str(air.get("dropSelected", ""))
	elif air.has("mode"):
		state.drop_selected = ""


## FJ 专规动态层：逐键合并 vp_ledger（不覆盖空运/空中弹幕视图账本），
## 并恢复工兵作业列表（运河桥进度）。
static func _apply_work(state, work: Dictionary) -> void:
	if work.is_empty():
		return
	var ledger: Dictionary = work.get("vpLedger", {})
	for key in ledger.keys():
		var value = ledger[key]
		if value is Dictionary or value is Array:
			state.vp_ledger[str(key)] = value.duplicate(true)
		else:
			state.vp_ledger[str(key)] = value
	if work.has("engineerWorks"):
		state.engineer_works = (work.get("engineerWorks", []) as Array).duplicate(true)
	if work.has("bridges"):
		state.bridges = (work.get("bridges", []) as Array).duplicate(true)
		state.invalidate_bridge_index()
	if work.has("pontoonReady"):
		state.pontoon_ready = bool(work.get("pontoonReady", false))
	if work.has("ferryCrossings"):
		state.ferry_crossings = (work.get("ferryCrossings", {}) as Dictionary).duplicate(true)
	if work.has("bridgeQueue"):
		state.bridge_queue = (work.get("bridgeQueue", []) as Array).duplicate(true)
	if work.has("entered"):
		state.entered = (work.get("entered", {}) as Dictionary).duplicate(true)
	if work.has("eliminated"):
		state.eliminated = (work.get("eliminated", []) as Array).duplicate(true)
	if work.has("exitLog"):
		state.exit_log = (work.get("exitLog", []) as Array).duplicate(true)
	if work.has("reinforcementLog"):
		state.reinforcement_log = (work.get("reinforcementLog", []) as Array).duplicate(true)
	if work.has("workState") and state.profile != null \
			and state.profile.has_method("restore_work_state"):
		state.profile.restore_work_state(work.get("workState", {}) as Dictionary)
	if work.has("replacement") and state.profile != null \
			and state.profile.has_method("apply_replacement_view"):
		state.profile.apply_replacement_view(work.get("replacement", {}) as Dictionary)


## 把本席 view 里的待选转成界面可读的标题；不负责生成答复。
static func decision_title(decision: Dictionary) -> String:
	var kind := str(decision.get("kind", ""))
	var owner := str(decision.get("owner", ""))
	var labels := {
		"combat_loss": "战斗减损",
		"retreat_hop": "撤退落点",
		"retreat_loss": "撤退折损",
		"advance": "战后推进",
		"overstack": "超堆叠",
		"bridge": "爆桥判定",
		"reinforcement": "增援入场",
		"step_loss": "炮击减损",
	}
	return "%s%s" % [labels.get(kind, kind), " · " + owner if owner != "" else ""]


## 是否应当由本席显示操作控件；非归属方只显示等待条。
static func mine(decision: Dictionary) -> bool:
	return bool(decision.get("mine", false))
