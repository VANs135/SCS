extends RefCounted

## 下令按当前席位单独拟案。所有实际命令只来自规则层的可达范围。
const Staff = preload("res://scripts/ai/ai_staff.gd")
const Orders = preload("res://scripts/ai/ai_staff_orders.gd")
const Planner = preload("res://scripts/ai/ai_campaign_planner.gd")
const TITLES := {"advance": "向前推进", "cover": "接防要地", "withdraw": "优先北撤", "split": "分兵推进"}
var _planner := Planner.new()
var _corridor := Orders.new()


static func location(h: String) -> String:
	var name := Staff.location(h)
	if name.length() > 1 and name[1] == "." and name[0].to_upper() in ["A","B","C","D","E","F"]:
		name = name.erase(1, 1)
	return name


func _ensure(s: GameState) -> void:
	if _planner.state != s or _planner.side != s.active_side:
		_planner = Planner.new()
		_planner.setup(s, s.active_side)
	else:
		_planner.ensure()


## 玩家有操作的阶段都给出针对当前阶段的建议；行军建议仍由下面的
## 规划器与参谋室细化。所有判断只读局面，不代玩家执行任何动作。
func _phase_advice(s: GameState, selected: String) -> String:
	if s.reinforcement_hold_pending and s.phase != GameState.Phase.REINFORCEMENT:
		return "增援尚未落位，请先在增援窗完成入场，再继续当前阶段。"
	match s.phase:
		GameState.Phase.REINFORCEMENT:
			return _advice_reinforcement(s)
		GameState.Phase.PRE_BARRAGE, GameState.Phase.BARRAGE:
			return _advice_barrage(s)
		GameState.Phase.ROAD_MARCH:
			return _advice_road_march(s, selected)
		GameState.Phase.AIR_DROP:
			return _advice_airdrop(s)
		GameState.Phase.COMBAT:
			return _advice_combat(s)
		GameState.Phase.REORGANIZATION:
			return _advice_reorganization(s)
		GameState.Phase.SUPPLY:
			return "补给阶段：补给判定已结算，查看断补给部队后结束阶段即可。"
		GameState.Phase.DG_REMOVAL, GameState.Phase.CLEANUP:
			return "该阶段由规则自动结算，确认结果后结束阶段即可。"
	return ""


func _advice_reinforcement(s: GameState) -> String:
	var parts: Array[String] = []
	var groups: Array = s.reinforcement_groups_for(s.active_side)
	if not groups.is_empty():
		var total := 0
		var optional := 0
		for g in groups:
			total += int(g.get("count", 0))
			if bool(g.get("optional", false)):
				optional += 1
		var line := "增援阶段：待入场 %d 组（%d 枚）" % [groups.size(), total]
		if optional > 0:
			line += "，其中可选 %d 组（按战果点权衡取舍）" % optional
		parts.append(line + "，建议先让主力靠拢入场区，或直接点「托管阶段」落位")
	if s.profile != null and s.profile.has_method("replacement_need_choice") \
			and bool(s.profile.replacement_need_choice(s, s.active_side)):
		var left := int(s.profile.replacement_left(s, s.active_side)) \
			if s.profile.has_method("replacement_left") else 0
		parts.append("补充兵尚有 %d 点可用，建议先补员或翻回减损部队" % maxi(1, left))
	if s.profile != null and s.profile.has_method("air_breakdown_limit") and s.barrage != null \
			and int(s.air_remaining(s.active_side)) > 0 \
			and int(s.air_split_max(s.active_side)) > 0 \
			and not bool(s.barrage.air_split_set.get(str(s.active_side), false)):
		parts.append("空军可拆分 %d 枚（点顶栏空军决定，或交托管）" % int(s.air_split_max(s.active_side)))
	if parts.is_empty():
		return "增援阶段没有待处理的地面增援，可直接结束阶段。"
	return "；".join(parts) + "。"


func _advice_barrage(s: GameState) -> String:
	if s.profile != null and s.profile.has_method("air_planner"):
		var planner = s.profile.air_planner(s)
		if planner != null and planner.controls().has("planning"):
			var info: Dictionary = planner.controls()
			var pending: Dictionary = info.get("pending", {})
			if not pending.is_empty():
				return "空中弹幕待完成防空/落点选择；可点高亮格处理，或点「托管阶段」交我结算。"
			if not bool(info.get("planning", false)):
				return "空中弹幕已结算，可直接结束阶段。"
			var planned: Dictionary = info.get("planned", {})
			if planned.is_empty():
				var avail := 0
				for row in planner.airdrop_rows():
					for uid in row.get("units", []):
						if bool(planner.airdrop_can_drop(str(uid)).get("ok", false)):
							avail += 1
				if avail <= 0:
					return "空中弹幕阶段没有可出动飞机，可直接结束阶段。"
				return "空中弹幕阶段：%d 架可出动，建议把架次集中到敌守备最重的一格；托管阶段可自动编排并结算。" % avail
			return "空中弹幕已排 %d 条待结算，建议直接结算；托管阶段可代您完成防空与结算。" % planned.size()
	var best := ""
	var best_def := -1.0
	var targets := 0
	for hx in s.enemy_hex_set(s.active_side):
		var h := str(hx)
		var has_gun := not (s.barrage_units_for_target(h, s.active_side) as Array).is_empty() \
			or not (s.offmap_units_for_target(h, s.active_side) as Array).is_empty()
		if not has_gun:
			continue
		targets += 1
		var d := float(s.defense_strength(h))
		if d > best_def or (d == best_def and h < best):
			best_def = d
			best = h
	if best == "":
		return "炮击阶段：当前没有可炮击目标，可留火器待下一回合或直接结束阶段。"
	var line := "炮击阶段：可打击 %d 处目标，建议优先压制 %s（守备 %d）" % [
		targets, location(best), int(best_def)]
	var air_left := int(s.air_remaining(s.active_side))
	if air_left > 0 and not (s.air_targets(s.active_side) as Array).is_empty():
		line += "；另有 %d 次空袭可用，留给最难啃的堆叠" % air_left
	return line + "。托管阶段可按最优目标自动炮击/空袭。"


func _ready_on_map_for_side(s: GameState, side: String) -> Array:
	var out: Array = []
	for raw in s.unit_state:
		var uid := str(raw)
		if s.is_alive(uid) and s.is_on_map(uid) and s.unit_side(uid) == side:
			out.append(uid)
	return out


func _advice_road_march(s: GameState, selected: String) -> String:
	var ready: Array = []
	for uid in _ready_on_map_for_side(s, s.active_side):
		if s.movement_block_reason(str(uid)) == "":
			ready.append(str(uid))
	if ready.is_empty():
		return "道路行军阶段：没有可沿道路机动的部队，可直接结束阶段。"
	var lead := selected if ready.has(selected) else str(ready[0])
	var line := "道路行军阶段：%d 支可沿道路开进，建议先让 %s 向敌侧要点靠拢" % [ready.size(), s.unit_name(lead)]
	if s.profile != null and s.profile.has_method("road_march_enemy_distance") \
			and int(s.profile.road_march_enemy_distance()) > 0:
		line += "（距敌 %d 格内不能道路行军）" % int(s.profile.road_march_enemy_distance())
	return line + "；道路行军不能以堆叠结束。托管阶段会自动开路。"


func _air_planner_of(s: GameState):
	if s.profile != null and s.profile.has_method("air_planner"):
		return s.profile.air_planner(s)
	return null


func _advice_airdrop(s: GameState) -> String:
	var planner = _air_planner_of(s)
	if planner != null:
		var info: Dictionary = planner.controls()
		if info.has("pending"):
			var pending: Dictionary = info.get("pending", {})
			if not pending.is_empty():
				return "空降阶段：有防空/散落/落点待定，建议按高亮格处理，或点「托管阶段」交我结算。"
			if not bool(info.get("planning", false)):
				return "空降阶段：本阶段已结算，可直接结束。"
			var planned: Dictionary = info.get("planned", {})
			if not planned.is_empty():
				return "空降已排 %d 条待结算，建议直接结算；托管阶段可自动完成投放与结算。" % planned.size()
			var droppable := 0
			for row in planner.airdrop_rows():
				for uid in row.get("units", []):
					if bool(planner.airdrop_can_drop(str(uid)).get("ok", false)):
						droppable += 1
			if droppable <= 0:
				return "空降阶段：本回合没有可投放的部队，可直接结束阶段。"
			return "空降阶段：%d 枚可投放，建议按历史方案落向桥梁/渡口并避开敌防空；托管阶段可整批自动安排。" % droppable
	var pending: Dictionary = s.airdrop_pending()
	if not pending.is_empty():
		return "空降阶段：%s 的落点尚待修正，建议选靠近目标的落点；托管阶段会自动处理。" % s.unit_name(str(pending.get("uid", "")))
	if not s.airdrop_has_work():
		return "空降阶段：本回合没有可投放的部队，可直接结束阶段。"
	var ready := 0
	for row in s.airdrop_rows():
		for uid in row.get("units", []):
			if bool(s.airdrop_can_drop(str(uid)).get("ok", false)):
				ready += 1
	if ready <= 0:
		return "空降阶段：没有可执行空降的部队，可直接结束阶段。"
	return "空降阶段：%d 枚可空降，建议优先落向关键目标附近；托管阶段可逐枚自动投放。" % ready


func _advice_combat(s: GameState) -> String:
	var best := ""
	var best_col := -1
	var best_ids: Array = []
	var good := 0
	for hx in s.enemy_hex_set(s.active_side):
		var h := str(hx)
		var ids: Array = s.attackers_for(h, s.active_side)
		if ids.is_empty():
			continue
		var p: Dictionary = s.preview_combat(h, ids)
		if p.is_empty():
			continue
		var col := int(p.get("column", -1)) + int(p.get("shift", 0))
		if col >= 2:
			good += 1
		if col > best_col or (col == best_col and h < best):
			best_col = col
			best = h
			best_ids = ids
	if best == "":
		return "战斗阶段：当前没有可发起的攻击，可直接结束阶段。"
	if best_col < 2:
		return "战斗阶段：可攻击 %s，但最佳胜算列仅 %d（不足 1:1），建议继续集结或直接结束阶段。" % [
			location(best), best_col]
	return "战斗阶段：可发起 %d 处有利攻击（≥1:1），建议优先攻击 %s（胜算列 %d、守备 %d）；托管阶段可按胜算自动结算。" % [
		good, location(best), best_col, int(s.defense_strength(best))]


func _advice_reorganization(s: GameState) -> String:
	if s.profile == null or not s.profile.has_method("unit_rule_actions"):
		return "重整部队阶段：当前没有可执行的重整，可直接结束阶段。"
	var actions: Array = []
	for raw in _ready_on_map_for_side(s, s.active_side):
		var uid := str(raw)
		for action in s.profile.unit_rule_actions(s, uid, "", []):
			if str(action.get("id", "")) in ["reorganize", "adHoc", "adHocSplit"]:
				actions.append("%s（%s）" % [s.unit_name(uid), str(action.get("label", "重整"))])
	if actions.is_empty():
		return "重整部队阶段：当前没有可执行的重整，可直接结束阶段。"
	return "重整部队阶段：可执行 %d 项整补（%s）；建议先恢复关键部队，托管阶段会直接结束此阶段。" % [
		actions.size(), "、".join(actions.slice(0, 3)) + ("…" if actions.size() > 3 else "")]


func report(s: GameState, selected: String) -> String:
	if s.setup_active:
		return "司令，部队还在集结。部署完毕后，我再为您安排进军路线。"
	if s.game_over:
		return "战事已经结束。您可以从顶栏查阅战况。"
	var own := selected != "" and s.is_on_map(selected) and s.unit_side(selected) == s.active_side
	var phase_advice := _phase_advice(s, selected)
	if phase_advice != "":
		return "司令，" + phase_advice
	if Orders.available(s):
		var marks: Dictionary = s.profile.victory_counter_marks(s)
		var watch: Dictionary = s.profile.victory_watch(s, marks)
		var events := Staff.consultation(s, watch, selected)
		if own:
			for event in events:
				if event.get("uid") == selected:
					return "司令，" + Staff.reply(event)
		elif not events.is_empty():
			return "司令，" + Staff.reply(events[0])
	_ensure(s)
	var ops = _planner.operations
	if own:
		var pos := location(s.unit_state[selected].hex)
		var target := str(ops.tasks.get(selected, {}).get("target", ""))
		var advice := "请指示行军方向。"
		if _planner.is_reserved(selected):
			advice = "建议原地警戒，等友军接防后再调动。"
		elif s.is_oos(selected):
			advice = "该部补给中断，建议先恢复联络。"
		elif target != "" and not s.is_exit_hex(target):
			advice = "建议向 %s 靠拢，策应友军。" % location(target)
		return "司令，%s 现在位于 %s。%s" % [s.unit_name(selected), pos, advice]
	if ops.focus == "":
		return "司令，我在听。您可以先点选一支部队，再告诉我目的地。"
	if ops.holding:
		return "司令，我建议以 %s 为防御重点，先查明哪些阵地需要接防。" % location(ops.focus)
	return "司令，我建议把主力指向 %s，沿途留兵掩护。您也可以指定另一处目的地。" % location(ops.focus)


static func _mentions(line: String, words: Array) -> bool:
	return words.any(func(w):return w in line)


static func _grid_key(raw: String) -> String:
	var grid := location(raw).to_upper()
	var prefix := grid.left(1) if not grid.left(1).is_valid_int() else ""
	var xy := grid.trim_prefix(prefix).split(".")
	if xy.size() != 2 or not xy[0].is_valid_int() or not xy[1].is_valid_int():
		return ""
	return "%s%d.%d" % [prefix, int(xy[0]), int(xy[1])]


static func _coordinate(s: GameState, raw: String) -> String:
	var key := _grid_key(raw)
	if key == "":
		return ""
	for h in s.hexes:
		if _grid_key(h) == key and not s.is_exit_hex(h) and s.hexes[h].get("on_map", true) \
				and (not s.profile.has_method("in_play_area") or s.profile.in_play_area(h)):
			return h
	return ""


static func _response(note: String, plans := []) -> Dictionary:
	return {"reply": note, "plans": plans}


## 保留对话里的自然用语。模型看到的是各案首支部队的行军方向，不接收执行权限。
static func fact(plan: Dictionary) -> Dictionary:
	var order: Dictionary = plan.moves[0]
	return {"kind": "march", "aim": plan.aim, "at": location(order.from), "destination": location(order.focus),
		"count": plan.moves.size(), "caution": bool(order.get("caution", false))}


func draft(s: GameState, selected: String, command: String) -> Dictionary:
	var line := command.strip_edges()
	if line == "" or _mentions(line, ["军情", "形势", "战况", "汇报"]):
		return _response(report(s, selected))
	if "sk-" in line.to_lower():
		return _response("请勿在命令中填写密钥。")
	if not Orders.can_march(s):
		return _response(report(s, selected))
	if _mentions(line, ["不要", "不得", "不许", "禁止", "不能", "别动", "原地", "按兵", "取消", "撤销", "停止", "撤回", "留守", "不动", "不撤", "暂缓", "暂停", "别去"]):
		return _response("明白，我会撤下当前方案，各部暂不调动。如需另派部队，请点选该部并指定目的地。")
	if _mentions(line, ["炮击", "空袭", "攻击", "强攻", "突袭", "开火"]):
		return _response("火力和交战由您亲自指挥。需要我先安排部队向目标靠拢时，请指定地点。")
	var hits := RegEx.create_from_string("(?i)(?<![a-z0-9])(?:[a-f]\\.?)?[0-9]{1,2}\\.[0-9]{1,2}(?![0-9])").search_all(line)
	if hits.size() > 1:
		return _response("请一次指定一个目的地。您可以先在地图上选中出发部队。")
	var goal := ""
	if not hits.is_empty():
		goal = _coordinate(s, hits[0].get_string())
		if goal == "":
			return _response("我没有找到这处目标，请核对地图上的坐标。")
	elif RegEx.create_from_string("[0-9]").search(line) != null:
		return _response("我没能确认指定的部队或地点，请在地图上点选该部，再输入目的地。")
	var named := _mentions(line, ["该部", "这支", "选中", "本部"])
	var own := selected != "" and s.is_on_map(selected) and s.unit_side(selected) == s.active_side
	if named and not own:
		return _response("请先点选要调动的己方部队。")
	var evacuation := _mentions(line, ["北撤", "撤出", "撤离", "撤退", "北上"])
	var guard := _mentions(line, ["接防", "守住", "守备", "防守", "掩护", "增援", "护路", "固守"])
	var split := _mentions(line, ["分兵", "兼顾"]) or (evacuation and guard)
	var cautious := _mentions(line, ["稳", "谨慎", "避开", "保全"])
	var advance := _mentions(line, ["推进", "前进", "进军", "主攻"])
	var family := _mentions(line, ["掷弹兵", "爱尔兰"])
	var eligible := func(uid: String):
		if named and uid != selected:
			return false
		if family:
			var unit := s.unit_name(uid)
			return ("掷弹兵" in line and "Gren" in unit) or ("爱尔兰" in line and "Irish" in unit)
		return true
	if family and (not Orders.available(s) or (goal != "" and (not own or not eligible.call(selected)))):
		return _response("请先在地图上点选该部，再指定行军目的地。")
	if goal == "" and not evacuation and not guard and not split \
			and not advance and not _mentions(line, ["拟案", "方案", "建议"]):
		return _response("我还没弄清您的意图。请指定地点，或让我拟一份推进、接防方案。")
	if goal == "" and Orders.available(s) and (not advance or evacuation or split or guard or family):
		var options := _corridor.propose(s, {"uid": selected if own else ""}, eligible)
		var picked := []
		for option in options:
			var aim := str({"优先北撤":"withdraw", "接防与护路":"cover", "分兵推进":"split"}[option.title])
			if split and aim != "split" or not split and ((evacuation and aim != "withdraw") or (guard and aim != "cover")):
				continue
			var moves := []
			for m in option.moves:
				m.caution = not s.is_exit_hex(m.to) and s.is_enemy_zoc(m.to, s.active_side)
				if not cautious or not m.caution:
					moves.append(m)
			if moves.is_empty() or (split and not (moves.any(func(m):return m.role == "exit") and moves.any(func(m):return m.role != "exit"))):
				continue
			option.moves = moves
			option.ids = moves.map(func(m):return m.uid)
			option.aim = aim
			picked.append(option)
		if not picked.is_empty():
			return _response("", picked)
		if evacuation or split or named or family:
			return _response("当前没有符合命令的行军路线。建议先检查道路和接防兵力。")
	if evacuation or split:
		return _response("我无法确认这条撤离或分兵命令的路线。请先指定一个集结地点。")
	_ensure(s)
	var targets := []
	if goal != "":
		targets.append(goal)
	elif guard:
		targets.assign(_planner.hold_weights().keys())
		if targets.is_empty():
			return _response("目前没有需要接防的已占要地。请指定要守备的坐标。")
	else:
		if _planner.operations.focus != "":
			targets.append(_planner.operations.focus)
		for r in _planner.operations.alternatives:
			if r.target not in targets:
				targets.append(r.target)
	var single := selected if named or (own and goal != "") else ""
	var plans := []
	var used := {}
	for target in targets.slice(0, 4):
		var m := _move(s, target, single, cautious, guard)
		if m.is_empty() or used.has([m.uid, m.to]):
			continue
		used[[m.uid, m.to]] = true
		var aim := "cover" if guard or (goal == "" and _planner.operations.holding) else "advance"
		plans.append({"title": TITLES[aim] + " " + location(target), "aim": aim, "moves":[m], "side":s.active_side,
			"turn":s.turn, "phase":s.phase, "revision":s.state_revision})
		if plans.size() >= 3:
			break
	if plans.is_empty():
		return _response("我没有找到符合命令的安全落点，请检查部队是否已行动、需要留守或道路受阻。")
	return _response("", plans)


func _move(s: GameState, goal: String, single: String, cautious: bool, guard: bool) -> Dictionary:
	var pool := []
	for u in [single] if single != "" else s.unit_state.keys():
		if not Orders._ready_unit(s, u) or (single == "" and (_planner.is_reserved(u) or s.is_artillery(u) or _planner.corridor.is_column(u))):
			continue
		var start := str(s.unit_state[u].hex)
		var dist := HexGrid.distance(start, goal)
		if dist <= 0 or dist >= 9000:
			continue
		var rank := float(dist) - minf(s.effective_ma(u), 12.0) * 0.15
		if _planner.operations.preference(u, goal) > 1.0:
			rank -= 2.0
		pool.append({"uid":u, "rank":rank})
	pool.sort_custom(func(a,b):return a.rank < b.rank)
	var best := -INF
	var order := {}
	for row in pool.slice(0, 6):
		var uid := str(row.uid)
		var start := str(s.unit_state[uid].hex)
		var field := s.walk_field(uid)
		var reach: Dictionary = field.get("dist", {})
		var d := HexGrid.distance(start, goal)
		for h in reach:
			if h == start or s.is_exit_hex(h) or s.is_enclosed_hex(h) or HexGrid.distance(h, goal) >= d:
				continue
			var hostile := s.is_enemy_zoc(h, s.active_side)
			if (cautious and hostile) or s.profile.move_block_reason(s, uid, h) != "":
				continue
			var score := -8.0 * HexGrid.distance(h, goal) - float(reach[h]) * 0.1 - (3.0 if hostile else 0.0)
			if guard:
				score += minf(6.0, s.effective_defense(uid)) * 0.25
			if score <= best or s.stack_room_at(h, s.active_side) <= 0:
				continue
			var path := s.path_from(field, h)
			if path.size() < 2 or not s.path_steps_passable(uid, path):
				continue
			best = score
			order = {"uid":uid, "from":start, "to":h, "focus":h, "path":path, "goal":goal, "caution":hostile,
				"line":"%s　%s → %s" % [s.unit_name(uid), location(start), location(h)]}
	return order
