extends RefCounted

## 5.12 的胜利窗。行动回调只携带单位 ID 或地点，点击时再按当前局面查找。
const Staff = preload("res://scripts/ai/ai_staff.gd")
const WARN := Color("#ff9981")
const GOLD := Color("#ffcf71")
const SAFE := Color("#97dbc1")
const MUTED := Color("#ddc7a8")


static func chip(w: Dictionary) -> String:
	return "核心撤出 %d/%d · 控制 %d/%d · 损失 %d/%d" % [
		w.core_done, w.core, w.held, w.ring.size(), w.lost, w.limit]


static func hint(w: Dictionary) -> String:
	return "红底星标  爱尔兰与掷弹兵近卫已撤 %d/%d，待入场 %d\n" % [w.core_done, w.core, w.core_waiting] \
		+ "金星  其余近卫。全师已撤 %d/%d，损失 %d，上限 %d\n" % [w.done, w.total, w.lost, w.limit] \
		+ "E41.20 及周边已控制 %d/%d，空防 %d。点击定位部队和要地。" % [w.held, w.ring.size(), w.empty.size()]


static func _units(s: GameState, ids: Array, locate: Callable, risk: Dictionary, tint: Color) -> Array:
	var buttons := []
	for uid in ids:
		var h := str(s.unit_state[uid].hex)
		var text := "%s  ·  %s" % [s.unit_name(uid), Staff.location(h)]
		if s.is_dg(uid):
			text += "  混乱"
		if s.is_oos(uid):
			text += "  断补"
		if risk.get("fire", {}).has(h):
			text += "  敌火"
		buttons.append({"text": text, "tint": tint, "callback": locate.bind(uid, "")})
	return buttons


static func sections(s: GameState, w: Dictionary, locate: Callable, staff_on: bool) -> Array:
	var risk := Staff.risks(s, w) if staff_on else {}
	var summary := "近卫全师已撤 %d/%d，损失 %d，上限 %d。" % [w.done, w.total, w.lost, w.limit]
	if w.lost > w.limit:
		summary += "损失已超限，两项目标均无法达成。"
	else:
		summary += "两档均须控制全部要地。大胜需从北缘撤出全部幸存近卫，小胜需撤出幸存的爱尔兰与掷弹兵近卫。"
	var intro := "红底星标是爱尔兰和掷弹兵近卫，金星是其余近卫。堆叠优先显示红底星标。点选番号或地点即可定位。"
	var out := [{"title": "盟军任务  ·  剧本结束时判定", "items": [summary, intro]}]
	var head := "核心部队  ·  已撤 %d/%d  ·  在图 %d  ·  待入场 %d" % [w.core_done, w.core, w.pending.size(), w.core_waiting]
	out.append({"title": head, "actions": _units(s, w.pending, locate, risk, WARN)})
	var points := []
	for h in w.missing + w.empty + w.ring.filter(func(p): return p not in w.missing and p not in w.empty):
		var status := "驻守"
		var tint := SAFE
		if h in w.missing:
			status = "未控制"
			tint = WARN
		elif h in w.empty:
			status = "空防 · 敌近" if risk.get("grabs", {}).has(h) else "空防"
			tint = GOLD
		points.append({"text": Staff.location(h) + "  " + status, "tint": tint, "callback": locate.bind("", h)})
	out.append({"title": "E41.20 及周边  ·  控制 %d/%d  ·  空防仍算控制" % [w.held, w.ring.size()], "actions": points})
	if staff_on:
		var reports := []
		for e in Staff.risk_events(s, w, risk):
			reports.append(Staff.reply(e))
		if not reports.is_empty():
			out.append({"title": "参谋简报", "items": reports})
	out.append({"title": "其余近卫  ·  在图 %d  ·  待入场 %d" % [w.other.size(), w.waiting - w.core_waiting],
		"actions": _units(s, w.other, locate, risk, GOLD)})
	out.append({"title": "北撤路线", "items": ["第 30 军须沿边界内的道路和地形北上。北缘撤离口位于 E62.17 至 E62.33。",
		"己方机动时点选部队，青线显示该部目前可单独走完的撤离路线。没有青线时，请先核对剩余路程和部队状态。"]})
	return out


static func alert(events: Array, locate: Callable, proceed: Callable, is_move: bool) -> Array:
	var actions := []
	var lines := []
	for e in events:
		lines.append(Staff.reply(e))
		var uid := str(e.get("uid", ""))
		var label := "查看 " + str(e.get("unit", e.at))
		actions.append({"text": label, "callback": locate.bind(uid, str(e.get("hex", ""))), "tint": SAFE})
	actions.append({"text": "仍按原令行军" if is_move else "确认结束", "tint": MUTED, "callback": proceed})
	return [{"items": lines, "actions": actions}]
