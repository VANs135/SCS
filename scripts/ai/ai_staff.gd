extends RefCounted

## 玩家参谋只接收经本地规则确认的事实。接口预留给异步返回的表述，
## 选兵、路线、执行与确认均留在本地，不解析模型给出的命令。
const Risk = preload("res://scripts/ai/ai_corridor_risk.gd")
const STYLE := "以战地参谋口吻向指挥官简报。只用所给部队、地点、军情、建议与后果。用自然的军事用语，不提游戏机制、时间步数、计分或胜负等级。"
const FORBIDDEN := ["回合", "阶段", "小胜", "大胜", "胜利", "胜负", "分数", "计分", "玩家", "算子",
	"出图", "出板", "堆叠", "行动点", "移动力", "掷骰", "格子", "战果等级", "游戏", "剧本", "点数",
	"vp", "mp", "dg", "oos", "zoc", "turn ", "minor victory", "major victory"]


static func location(h: String) -> String:
	return h.replace("_Top.", "").replace("_Bot.", "")


static func direct_route(s: GameState, uid: String, field := {}) -> Array:
	if not s.is_on_map(uid) or s.unit_side(uid) != s.active_side or s.game_over or s.setup_active \
			or s.phase not in [GameState.Phase.MOVEMENT, GameState.Phase.EXPLOITATION] \
			or s.movement_block_reason(uid) != "" or not s.bridge_pending().is_empty():
		return []
	if field.is_empty():
		field = s.walk_field(uid)
	var costs: Dictionary = field.get("dist", {})
	var goal := ""
	for h in costs:
		if s.is_exit_hex(h) and (goal == "" or costs[h] < costs[goal]):
			goal = h
	if goal == "":
		return []
	var path := s.path_from(field, goal)
	return path if path.size() > 1 and s.path_steps_passable(uid, path) else []


static func _unit_event(s: GameState, uid: String, kind: String, path: Array = []) -> Dictionary:
	var e := {"kind": kind, "uid": uid, "unit": s.unit_name(uid),
		"at": location(s.unit_state[uid].hex), "disordered": s.is_dg(uid), "isolated": s.is_oos(uid)}
	if path.size() > 1:
		e.via = location(path[-2])
	return e


## 单击行军后可继续走。同一条路的中途停靠不提示。
## 临近截止时，另检查已经能撤离的部队是否要转入敌军炮火覆盖区。
static func diversion(s: GameState, ids: Array, target: String, marks: Dictionary,
		fields: Dictionary, finish: bool) -> Dictionary:
	if s.is_exit_hex(target) or not s.hexes.has(target):
		return {}
	var early := s.turn == int(s.scenario.lastTurn) - 1 and s.phase == GameState.Phase.EXPLOITATION
	if not early and s.turn < int(s.scenario.lastTurn):
		return {}
	for uid in ids:
		if marks.get(uid, 0) != 2 or not s.is_on_map(uid):
			continue
		if s.phase == GameState.Phase.MOVEMENT and s.unit_def(uid).get("exploit", false) \
				and not s.cannot_exploit(uid) and s.profile.exploitation_allowed(s.weather):
			continue
		var field: Dictionary = s.walk_field(uid)
		var path := direct_route(s, uid, field)
		if path.is_empty() or (not finish and path.has(target)):
			continue
		if early:
			if s.hexes[target].col > s.hexes[path[0]].col:
				continue
			for enemy in s.unit_state:
				if not s.is_on_map(enemy) or s.unit_side(enemy) == s.active_side or s.effective_barrage(enemy) <= 0:
					continue
				if HexGrid.distance(target, s.unit_state[enemy].hex) <= s.printed_range(enemy):
					var exposed := _unit_event(s, uid, "exposure", path)
					exposed.enemy = s.unit_name(enemy)
					exposed.destination = location(target)
					return exposed
			continue
		var spent := float(s.unit_state[uid].get("mp_spent", 0.0))
		var cost := float(fields.get(uid, field).get("dist", {}).get(target, 0.0))
		var left := s.effective_ma(uid) - spent - cost
		if not finish and left > 0:
			# 本作北缘路段每格至少半点。按最乐观直线估计，仍有余地就不打断。
			if s.exit_hexes.keys().any(func(h):
					return HexGrid.distance(target, h) <= ceili(left * 2) + 1):
				continue
		var e := _unit_event(s, uid, "diversion", path)
		e.destination = location(target)
		return e
	return {}


static func risks(s: GameState, watch: Dictionary) -> Dictionary:
	return Risk.assess(s, "allied", watch.empty, watch.pending)


static func risk_events(s: GameState, watch: Dictionary, risk: Dictionary) -> Array:
	var events := []
	for uid in watch.pending:
		var hx := str(s.unit_state[uid].hex)
		if risk.fire.has(hx):
			var fire := _unit_event(s, uid, "fire", direct_route(s, uid))
			fire.enemy = s.unit_name(risk.fire[hx].uid)
			events.append(fire)
			break
	if not risk.grabs.is_empty():
		var nearest := str(risk.grabs.keys()[0])
		for h in risk.grabs:
			if risk.grabs[h].distance < risk.grabs[nearest].distance:
				nearest = h
		var enemy := str(risk.grabs[nearest].uid)
		events.append({"kind": "vacancy", "hex": nearest, "at": location(nearest),
			"enemy": s.unit_name(enemy), "support": s.printed_attack(enemy) <= 0})
	return events


## 供玩家主动咨询。仅使用能向当前指挥官展示的军情，先看点名部队。
static func consultation(s: GameState, watch: Dictionary, selected: String) -> Array:
	var events := risk_events(s, watch, risks(s, watch))
	var pool: Array = watch.pending.duplicate()
	if watch.lost <= watch.limit:
		pool.append_array(watch.other)
	if selected in pool:
		pool.erase(selected)
		pool.push_front(selected)
	if not pool.is_empty():
		var uid := str(pool[0])
		if not events.any(func(e): return e.get("uid") == uid):
			var path := direct_route(s, uid)
			events.append(_unit_event(s, uid, "column" if path.is_empty() else "withdraw", path))
	if not watch.missing.is_empty():
		var h := str(watch.missing[0])
		events.append({"kind": "missing", "hex": h, "at": location(h), "count": watch.missing.size()})
	elif not events.any(func(e): return e.kind == "vacancy"):
		var h := str(watch.empty[0] if not watch.empty.is_empty() else watch.ring[0])
		events.append({"kind": "guard", "hex": h, "at": location(h), "empty": h in watch.empty})
	return events


static func closing_events(s: GameState, watch: Dictionary) -> Array:
	var last := int(s.scenario.lastTurn)
	if s.turn < last - 1 or (s.turn < last and s.phase != GameState.Phase.EXPLOITATION):
		return []
	var events := []
	if s.turn == last:
		var pending: Array = watch.pending.duplicate()
		if watch.lost <= watch.limit:
			pending.append_array(watch.other)
		for uid in pending:
			var path := direct_route(s, uid)
			if not path.is_empty():
				events.append(_unit_event(s, uid, "withdraw", path))
				# 急报只列少量优先项，其余在完整名单查看。
				if events.size() >= 3:
					break
		if not watch.missing.is_empty():
			var h := str(watch.missing[0])
			events.append({"kind": "missing", "hex": h, "at": location(h), "count": watch.missing.size()})
	for e in risk_events(s, watch, risks(s, watch)):
		if e.kind == "fire" and events.any(func(a): return a.get("uid", "") == e.uid):
			continue
		events.append(e)
	return events


static func _local(e: Dictionary) -> String:
	match e.kind:
		"march":
			var task := str({"withdraw":"向北撤离", "cover":"接防", "split":"分兵策应", "advance":"推进"}.get(e.aim, "推进"))
			var direction := "建议先调 %s 的部队向 %s %s。" % [e.at, e.destination, task]
			if e.aim == "withdraw":
				direction = "建议让 %s 的部队先向 %s 北撤。" % [e.at, e.destination]
				if e.at == e.destination:
					direction = "建议让驻守 %s 的部队就地向北撤离。" % e.at
			elif e.aim == "split":
				direction = "建议分兵策应，先让 %s 的部队向 %s 行进。" % [e.at, e.destination]
			return "司令，" + direction + ("该地邻近敌军，请安排掩护。" if e.caution else "")
		"diversion", "withdraw":
			var condition := "，队形混乱" if e.disordered else ""
			if e.isolated:
				condition += "，补给中断"
			var line := "%s 仍在 %s%s。该部可经 %s 向北撤离。" % [e.unit, e.at, condition, e.via]
			if e.kind == "diversion":
				return line + "若按原令前往 %s，恐将错过撤离时机。建议让该部单独北上。" % e.destination
			return line + "请尽快下达撤离命令。"
		"exposure":
			return "%s 位于 %s，可经 %s 向北撤离。%s 在敌军 %s 的火力覆盖下，若在那里停留，恐怕会耽误撤离。建议让该部单独北上。" % [e.unit, e.at, e.via, e.destination, e.enemy]
		"fire":
			var advice := "建议立即经 %s 向北撤离。" % e.via if e.has("via") else "请掩护该部，避免再受打击。"
			return "%s 在 %s，处于敌军 %s 火力覆盖下。" % [e.unit, e.at, e.enemy] + advice
		"vacancy":
			var note := "虽缺乏突击能力，" if e.support else ""
			return "%s 目前由我军控制，但无人驻守。敌军 %s %s可能趁隙进入，建议派分队接防。" % [e.at, e.enemy, note]
		"missing":
			return "我军尚未控制 %s%s。请优先派部队夺取该地。" % [e.at, " 等 %d 处要地" % e.count if e.count > 1 else ""]
		"column":
			return "%s 仍在 %s。建议先查明北上通路，安排掩护，防止该部掉队。" % [e.unit, e.at]
		"guard":
			return "%s 仍由我军控制。" % e.at + ("目前无人驻守，建议派分队警戒。" if e.empty else "建议保持警戒，待友军接防后再调走守军。")
	return ""


## 外部模型可提交一句简报。拒绝混入规则术语、额外段落或遗漏关键事实的文本。
static func reply(event: Dictionary, candidate := "") -> String:
	var line := candidate.strip_edges()
	var compact := line.to_lower().replace(" ", "").replace("　", "")
	if line == "" or line.length() > 180 or "\n" in line or "\r" in line or "sk-" in compact:
		return _local(event)
	if event.kind == "march" and RegEx.create_from_string("已(经)?(执行|下令|调动|派遣|出发|到达|抵达|命令|批准)|https?://").search(compact):
		return _local(event)
	for token in FORBIDDEN:
		if token.strip_edges() in compact:
			return _local(event)
	for key in ["at", "unit", "via", "destination", "enemy"]:
		if event.has(key) and str(event[key]) not in line:
			return _local(event)
	var coords := RegEx.create_from_string("(?i)[a-f]?\\d{1,2}\\.\\d{1,2}")
	for found in coords.search_all(line):
		if found.get_string() not in [event.get("at"), event.get("via"), event.get("destination")]:
			return _local(event)
	return line
