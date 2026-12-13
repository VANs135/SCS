class_name NetViewMirror
extends RefCounted

## 把裁判下发的本席 view 投影回客户端 GameState。
##
## 客户端盘面仍然用同一套 GameState / BoardView / 战斗预判；这里只搬裁判
## 已经公开的动态事实，不搬随机数、对手私有待选和命令回执。单位定义、
## 地图和作品专规由客户端自己载入，因此不会因为镜像而换一套规则。

static func apply(state, view: Dictionary) -> bool:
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
	if view.has("reinfDue"):
		state.due_reinforcements = (view.get("reinfDue", []) as Array).duplicate(true)

	var seen := {}
	var units: Dictionary = view.get("units", {})
	for raw_uid in units.keys():
		var uid := str(raw_uid)
		if not state.unit_state.has(uid):
			continue
		var src: Dictionary = units[raw_uid]
		var st: Dictionary = state.unit_state[uid]
		st["hex"] = str(src.get("hex", ""))
		st["eliminated"] = false
		for key in ["step_loss", "dg", "moved", "attacked", "disordered"]:
			if src.has(key):
				st[key] = bool(src[key])
		seen[uid] = true
	for raw_uid in state.unit_state.keys():
		if not seen.has(str(raw_uid)):
			state.unit_state[raw_uid]["eliminated"] = true

	var setup: Dictionary = view.get("setup", {})
	if not setup.is_empty():
		state.setup_active = bool(setup.get("active", state.setup_active))
		state.setup_side = str(setup.get("side", state.setup_side))
		state.setup_groups = (setup.get("groups", state.setup_groups) as Array).duplicate(true)
		state.setup_selected = int(setup.get("selected", state.setup_selected))
		state.setup_selected_unit = str(setup.get("selectedUnit", ""))
		state.setup_selected_units = (setup.get("selectedUnits", []) as Array).duplicate()
		state.setup_placed_units = int(setup.get("placed", 0))
		state.setup_side_confirmed = (setup.get("sideConfirmed", {}) as Dictionary).duplicate(true)
	state.drop_zoc_cache()
	return true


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
