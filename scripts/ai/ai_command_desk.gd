extends RefCounted

## 下令按当前席位单独拟案。所有实际命令只来自规则层的可达范围。
const Fire = preload("res://scripts/ai/ai_fire_support.gd")
const Staff = preload("res://scripts/ai/ai_staff.gd")
const Orders = preload("res://scripts/ai/ai_staff_orders.gd")
const Objective = preload("res://scripts/ai/staff_objective.gd")
var objective := Objective.new()
const Planner = preload("res://scripts/ai/ai_campaign_planner.gd")
const TITLES := {"advance": "向前推进", "cover": "接防要地", "withdraw": "优先北撤", "split": "分兵推进"}
var _planner := Planner.new()
var _corridor := Orders.new()


static func location(h: String) -> String:
	return Staff.display_coord(h)


static func place(s: GameState, h: String) -> String:
	return Staff.place_label(s, h)


func _ensure(s: GameState) -> void:
	if _planner.state != s or _planner.side != s.active_side:
		_planner = Planner.new()
		_planner.setup(s, s.active_side)
	else:
		_planner.ensure()


func battlefield_snapshot(s: GameState) -> Dictionary:
	_ensure(s)
	return _planner.battlefield_snapshot()


static func _places(s: GameState, cells: Array) -> String:
	return "、".join(cells.slice(0,3).map(func(h):return place(s,h)))+(" 等" if cells.size()>3 else "")


func battlefield_report(s: GameState) -> String:
	var view := battlefield_snapshot(s)
	var f: Dictionary = view.forces
	var front: Dictionary = view.front
	var lines := PackedStringArray()
	var uncertain: int = view.contacts.values().filter(func(c):return c.estimated).size()
	lines.append("兵力　己方在场%d支，机动部队%d支，可考虑留作预备队%d支。发现敌军%d处，其中%d处防御力为估计值。" % [
		f.count,f.mobile.size(),f.reserve_candidates.size(),view.contacts.size(),uncertain])
	if not f.supply.judged:
		lines.append("补给　当前暂不判定。")
	else:
		var risk := []
		for u in f.supply.untraced:
			var h: String = f.units[u].hex
			if h not in risk:
				risk.append(h)
		lines.append("补给　已标断补%d支，当前追溯不通%d支%s。" % [f.supply.marked.size(),
			f.supply.untraced.size(),"，请核查"+_places(s,risk) if not risk.is_empty() else ""])
	var threats := []
	for h in view.objectives.sites:
		var site: Dictionary = view.objectives.sites[h]
		if not site.exit and site.control==view.side and site.threatened:
			threats.append(h)
	if not threats.is_empty():
		lines.append("要点　"+_places(s,threats)+" 邻敌，调走守军前请安排接防。")
	if not front.penetrations.is_empty():
		lines.append("突入　敌军已在两翼之间，见 "+_places(s,front.penetrations.keys())+"。")
	if not front.counter_candidates.is_empty():
		var h: String = front.counter_candidates.keys()[0]
		var group: Dictionary = front.counter_candidates[h]
		lines.append("反击　%s 附近有%d支部队可参战，敌防御力%s%s。" % [place(s,h),group.attackers.size(),
			"估计为" if group.estimated else "为",str(group.defense)])
	var gaps: Array = front.gaps.keys()
	gaps.sort_custom(func(a,b):return front.gaps[a].pressure>front.gaps[b].pressure)
	if not gaps.is_empty():
		var covered := "已有我方控制区掩护，仍需警戒。" if front.gaps[gaps[0]].covered else "缺少控制区掩护，建议优先补防。"
		lines.append("战线　"+place(s,gaps[0])+" 可能遭机动穿插。"+covered)
	elif front.penetrations.is_empty():
		lines.append("战线　暂未发现两翼间有明显穿插威胁。")
	var cuts := []
	for h in view.roads.corridor:
		if view.roads.corridor[h].action in ["clear","screen"]:
			cuts.append(h)
	if not cuts.is_empty():
		lines.append("走廊　请核查 "+_places(s,cuts)+"，考虑清障或派兵监视。")
	var exposed := []
	for h in view.roads.junctions:
		var j: Dictionary = view.roads.junctions[h]
		if j.occupied or (j.enemy_zoc and not j.friendly):
			exposed.append(h)
	if not exposed.is_empty():
		lines.append("交通　"+_places(s,exposed)+" 路口受敌威胁，请核对通路。")
	if not front.concentrations.is_empty():
		lines.append("集结　"+_places(s,front.concentrations)+" 兵力集中，留意侧翼。")
	return "\n".join(lines)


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
	var fire := Fire.prepare(s,s.active_side)
	var targets := 0
	for hx in s.enemy_hex_set(s.active_side):
		var h := str(hx)
		var has_gun := not (s.barrage_units_for_target(h, s.active_side) as Array).is_empty() \
			or not (s.offmap_units_for_target(h, s.active_side) as Array).is_empty()
		if not has_gun:
			continue
		targets += 1
		var d := s.estimated_defense(h) + Fire.bonus(fire,h)
		if d > best_def or (d == best_def and h < best):
			best_def = d
			best = h
	if best == "":
		return "炮击阶段：当前没有可炮击目标，可留火器待下一回合或直接结束阶段。"
	var line := "炮击可打击 %d 处目标，建议优先压制 %s（%s）" % [
		targets, place(s, best), _strength(s,best)]
	if fire.has(best):
		line += "，支援邻近部队进攻"
	var air_left := int(s.air_remaining(s.active_side))
	if air_left > 0 and not (s.air_targets(s.active_side) as Array).is_empty():
		line += "。另有 %d 次空袭可用于支援" % air_left
	return line + "。"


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


static func _strength(s: GameState, h: String) -> String:
	if s.hex_units(h).size() > 1:
		return "守备估计约 %.1f，敌情未明" % s.estimated_defense(h)
	return "守备 %s" % str(s.estimated_defense(h))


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
		var p: Dictionary = s.forecast_combat(h, ids)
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
		return "若在 %s 发起战斗（%s），目前兵力比不足 1:1，建议继续集结。" % [place(s,best),_strength(s,best)]
	var odds := s.column_name(mini(best_col,s.crt.columns.size()-2))
	return "有 %d 处可以组织战斗，建议优先攻击 %s（%s，计入地形后约 %s）。" % [
		good, place(s,best), _strength(s,best), odds]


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
		var pos := place(s, str(s.unit_state[selected].hex))
		var target := str(ops.tasks.get(selected, {}).get("target", ""))
		var advice := "请指示行军方向。"
		if _planner.is_reserved(selected):
			advice = "建议原地警戒，等友军接防后再调动。"
		elif s.is_oos(selected):
			advice = "该部补给中断，建议先恢复联络。"
		elif target != "" and not s.is_exit_hex(target):
			advice = "建议向 %s 靠拢，策应友军。" % place(s, target)
		return "司令，%s 现在位于 %s。%s" % [s.unit_name(selected), pos, advice]
	if ops.focus == "":
		return "司令，我在听。您可以先点选一支部队，再告诉我目的地。"
	if ops.holding:
		return "司令，我建议以 %s 为防御重点，先查明哪些阵地需要接防。" % place(s, ops.focus)
	return "司令，我建议把主力指向 %s，沿途留兵掩护。您也可以指定另一处目的地。" % place(s, ops.focus)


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
static func fact(plan: Dictionary, s: GameState = null) -> Dictionary:
	var order: Dictionary = plan.moves[0]
	var fact := {"kind": "march", "aim": plan.aim, "at": location(order.from), "destination": location(order.focus),
		"count": plan.moves.size(), "caution": bool(order.get("caution", false))}
	if s != null:
		fact["at_label"] = place(s, str(order.from))
		fact["destination_label"] = place(s, str(order.focus))
	return fact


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
	var job := objective.parse(s,line,goal)
	if job.has("error"):
		return _response(job.error)
	if not job.is_empty():
		if evacuation or split or (family and not (own and (("掷弹兵" in line and "Gren" in s.unit_name(selected)) or ("爱尔兰" in line and "Irish" in s.unit_name(selected))))):
			return _response("请先点选要派出的部队，再单独指定要去的地点。")
		job.cautious = cautious
		var span := preload("res://scripts/ai/staff_campaign.gd").duration_of(line)
		job.expires = s.turn+span-1 if span > 0 else -1
		if named or family or (own and goal != ""):
			job.ids = [selected]
		return mission_plan(s,job)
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
			var aim := str(option.aim)
			if split and aim != "split" or not split and ((evacuation and aim != "withdraw") or (guard and aim != "cover")):
				continue
			var moves := []
			for m in option.moves:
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
	if guard:
		targets.assign(_planner.hold_weights().keys())
		if targets.is_empty():
			return _response("目前没有需要接防的已占要地。请指定要守备的坐标。")
	else:
		if _planner.operations.focus != "":
			targets.append(_planner.operations.focus)
		for r in _planner.operations.alternatives:
			if r.target not in targets:
				targets.append(r.target)
	var single := selected if named else ""
	var plans := []
	var used := {}
	for target in targets.slice(0, 4):
		var m := _move(s, target, single, cautious, guard)
		if m.is_empty() or used.has([m.uid, m.to]):
			continue
		used[[m.uid, m.to]] = true
		var aim := "cover" if guard or (goal == "" and _planner.operations.holding) else "advance"
		plans.append({"title": TITLES[aim] + " " + place(s, target), "aim": aim, "moves":[m], "side":s.active_side,
			"turn":s.turn, "phase":s.phase, "revision":s.state_revision})
		if plans.size() >= 3:
			break
	if plans.is_empty():
		return _response("我没有找到符合命令的安全落点，请检查部队是否已行动、需要留守或道路受阻。")
	return _response("", plans)


## 每次按当前控制、敌情与通路重算。后续只使用批准名单里的部队。
func mission_plan(s: GameState, job: Dictionary) -> Dictionary:
	if not Orders.can_march(s) or job.side != s.active_side:
		return _response("请在该部可以调动时再下令。")
	var todo := Objective.pending(s,job)
	if todo.is_empty():
		return _response(Objective.report(s,job))
	_ensure(s)
	var pool := []
	var assigned: bool = not job.ids.is_empty()
	for uid in job.ids if assigned else s.unit_state.keys():
		if not Orders._ready_unit(s,uid):
			continue
		if not assigned and (_planner.is_reserved(uid) or s.is_artillery(uid) or _planner.corridor.is_column(uid) \
				or s.unit_class(uid) in ["leader","marker","ship"]):
			continue
		var start := str(s.unit_state[uid].hex)
		var dist := 10000
		for h in todo:
			dist = mini(dist,HexGrid.distance(start,h))
		if dist == 0 or dist >= 9000:
			continue
		var rank := dist - 0.16 * minf(s.effective_ma(uid),12.0)
		if job.verb == "夺取":
			rank -= 0.17 * minf(8.0,s.printed_attack(uid))
		pool.append({"uid":uid,"rank":rank,"start":start})
	pool.sort_custom(func(a,b):return a.rank < b.rank)
	var limit := 3 if job.verb == "夺取" else 1
	var moves := []
	var slots := {}
	var assigned_to := {}
	var contact := false
	for row in pool.slice(0, 10):
		var uid := str(row.uid)
		var targets := todo.duplicate()
		targets.sort_custom(func(a,b):
			var da := HexGrid.distance(row.start,a) + (4 if assigned_to.has(a) else 0)
			var db := HexGrid.distance(row.start,b) + (4 if assigned_to.has(b) else 0)
			return da < db)
		var field := s.walk_field(uid)
		for h in targets.slice(0,5):
			if not s.enemy_units_at(h,job.side).is_empty() and HexGrid.distance(row.start,h) <= 1:
				contact = true
				break
			var m := _move(s,h,uid,job.cautious,job.verb == "驻守",slots,field)
			if m.is_empty():
				continue
			moves.append(m)
			slots[m.to] = int(slots.get(m.to,0)) + 1
			assigned_to[h] = true
			break
		if moves.size() == limit:
			break
	if moves.is_empty():
		if contact:
			return _response("司令，%s 附近已经接敌。请先组织攻击，待敌军撤离后再进占。" % job.name)
		return _response("司令，暂时没有通往 %s 的可用路线或可调部队。" % job.name)
	var plan_job := job.duplicate(true)
	if not assigned:
		plan_job.ids = moves.map(func(m):return m.uid)
	var aim := "cover" if job.verb == "驻守" else "advance"
	var plan := {"title":Objective.title(job),"aim":aim,"mission":plan_job,"moves":moves,
		"side":s.active_side,"turn":s.turn,"phase":s.phase,"revision":s.state_revision}
	return _response("",[plan])


func _move(s: GameState, goal: String, single: String, cautious: bool, guard: bool, slots := {}, known_field := {}) -> Dictionary:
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
		var field := s.walk_field(uid) if known_field.is_empty() else known_field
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
			if score <= best or s.stack_room_at(h, s.active_side) <= int(slots.get(h,0)):
				continue
			var path := s.path_from(field, h)
			if path.size() < 2 or not s.path_steps_passable(uid, path):
				continue
			best = score
			order = {"uid":uid, "from":start, "to":h, "focus":h, "path":path, "goal":goal, "caution":hostile,
				"from_label":place(s, start), "focus_label":place(s, h),
				"line":"%s　%s → %s" % [s.unit_name(uid), place(s, start), place(s, h)]}
	return order
