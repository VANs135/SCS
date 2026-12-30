class_name VictoryDetails
extends RefCounted

## Turns the scenario's `victory` block into the same section shape the guide
## window already renders. It is a read-only view: all judgement stays in the
## work profile, and this file only formats the printed condition plus the
## current live score.

static func sections(state) -> Array:
	var out: Array = []
	if state == null:
		return out
	var scenario: Dictionary = state.scenario if state.scenario != null else {}
	var victory = scenario.get("victory", {})
	var live: Dictionary = state.compute_vp()

	var status: Array = []
	status.append("当前：第 %d 回合 · %s" % [int(state.turn), state.side_name(state.active_side)])
	status.append("比分：" + _live_score(live))
	var objective := str(live.get("objective", ""))
	if objective != "":
		status.append("当前目标：" + objective)
	var hint := str(live.get("hint", "")).strip_edges()
	if hint != "":
		status.append(hint)
	out.append({"title": "当前局面", "items": status})

	var condition: Array = []
	var briefing := str(scenario.get("victoryBriefing", "")).strip_edges()
	if briefing != "":
		condition.append("剧本简报：" + briefing)
	_append_text(condition, scenario.get("victoryText", ""))
	if victory is String:
		condition.append(str(victory))
	elif victory is Array:
		for item in victory:
			if str(item).strip_edges() != "":
				condition.append(str(item))
	elif victory is Dictionary:
		_append_text(condition, victory.get("briefing", ""))
		var raw_text := str(victory.get("text", "")).strip_edges()
		var level_lines: Array = []
		var levels = victory.get("levels", [])
		var thresholds_raw = victory.get("thresholds", [])
		var has_thresholds: bool = thresholds_raw is Array and not thresholds_raw.is_empty()
		# 5.3 的 thresholds 已用中文档位列在下方「胜负阈值」，原文 levels 不再逐条重复。
		if levels is Array and not has_thresholds:
			level_lines = _threshold_lines(levels)
		# 同一批档位若原文 text 已经整段写出，就不再拆成逐条行重复一遍。
		if raw_text != "" and not level_lines.is_empty():
			var first = levels[0] if levels[0] is Dictionary else {}
			var first_text: String = str(first.get("text", "")) if first is Dictionary else ""
			if first_text != "" and raw_text.contains(first_text):
				level_lines = []
		_append_text(condition, raw_text)
		for line in level_lines:
			condition.append(line)
		var vside := str(victory.get("side", ""))
		if vside != "":
			condition.append("计分方：%s控制的 VP。" % state.side_name(vside))
		var rule_text := str(victory.get("rule", "")).strip_edges()
		if rule_text != "":
			condition.append("判定口径：" + rule_text)
		var default_winner := str(victory.get("defaultWinner", ""))
		if default_winner != "":
			condition.append("未达成上述条件时：%s获胜。" % state.side_name(default_winner))
		if condition.is_empty():
			if not victory.get("locations", []).is_empty():
				condition.append("按下方 VP 地点表与胜负阈值计分；控制分与进入分按地点条目结算。")
			elif not victory.get("thresholds", []).is_empty():
				condition.append("按下方胜负阈值计分；当前比分只表示进度。")
			else:
				condition.append("本剧本没有单独印出的胜利条件文本；请按当前作品的主胜利条件判定。")
	if condition.is_empty():
		condition.append("本剧本没有单独印出的胜利条件文本；请按当前作品的主胜利条件判定。")
	out.append({"title": "胜利条件", "items": condition})

	# 计分项：作品层把 4.0a–f 的每条得分来源摊成中文（目标格/俘获/撤离/交通线/
	# 增援/损失）。有这份清单时不再单列 VP 地点表，避免同一批目标说两遍。
	var score_lines: Array = []
	if state.profile != null and state.profile.has_method("victory_score_lines"):
		score_lines = state.profile.victory_score_lines(victory if victory is Dictionary else {})
	if not score_lines.is_empty():
		out.append({"title": "计分项", "items": score_lines})

	var timing: Array = []
	timing.append(str(live.get("timing", "判定时点：剧本最后一回合结束时结算；进行中的比分只表示当前进度，不提前宣布胜者。")))
	if _mentions_40(victory):
		timing.append("本剧本直接采用作品 4.0 主胜利条件，不另列 VP 地点；未达成主条件即由另一方获胜。")
	else:
		timing.append("胜负归属按上方阈值/目标逐条比对；没有阈值时按剧本原文判。")
	out.append({"title": "判定", "items": timing})

	var thresholds: Array = []
	if victory is Dictionary:
		thresholds = victory.get("thresholds", [])
		if thresholds.is_empty():
			thresholds = victory.get("levels", [])
	if not thresholds.is_empty():
		var lines: Array = _threshold_lines(thresholds)
		if not lines.is_empty():
			out.append({"title": "胜负阈值", "items": lines})

	var locations: Array = []
	if victory is Dictionary and str(victory.get("mode", "")) != "bridges" and score_lines.is_empty():
		locations = victory.get("locations", [])
	if not locations.is_empty():
		var lines: Array = []
		for loc in locations:
			if not loc is Dictionary:
				continue
			var name := str(loc.get("name", loc.get("hex", "目标格")))
			var hexes := _hex_text(loc)
			var vp := int(loc.get("vp", 0))
			var enter_vp := int(loc.get("enterVp", 0))
			var line := "%s%s：%d VP" % [name, ("（%s）" % hexes) if hexes != "" else "", vp]
			if enter_vp != 0:
				line += "，进入 %+d VP" % enter_vp
			if bool(loc.get("entryOnly", false)):
				line += "（仅进入分）"
			lines.append(line)
		if not lines.is_empty():
			out.append({"title": "VP 地点", "items": lines})

	var bridge_lines := _bridge_lines(state, victory)
	if not bridge_lines.is_empty():
		out.append({"title": "计分桥（%d 座）" % bridge_lines.size(), "items": bridge_lines})

	var objectives: Array = []
	if victory is Dictionary:
		objectives = victory.get("objectives", [])
	if not objectives.is_empty():
		var id_labels := {}
		for o in objectives:
			if o is Dictionary:
				id_labels[str(o.get("id", ""))] = str(o.get("label", o.get("id", "")))
		var lines: Array = []
		for o in objectives:
			if not o is Dictionary:
				continue
			var label := str(o.get("label", o.get("id", "目标")))
			var side := str(o.get("side", ""))
			var prefix: String = (state.side_name(side) + "：") if side != "" else ""
			var line: String = prefix + label
			var reqs: Array = o.get("requires", [])
			if not reqs.is_empty():
				var req_labels: Array = []
				for req in reqs:
					req_labels.append(str(id_labels.get(str(req), str(req))))
				line += "（需同时满足：%s）" % "、".join(req_labels)
			lines.append(line)
		if not lines.is_empty():
			out.append({"title": "剧本目标", "items": lines})

	var rule_lines: Array = []
	if victory is Dictionary:
		_append_text(rule_lines, victory.get("rulesText", ""))
	if not rule_lines.is_empty():
		out.append({"title": "判定口径", "items": rule_lines})

	return out


static func _live_score(live: Dictionary) -> String:
	if live.has("objective"):
		return str(live["objective"])
	if live.has("bridgeGoal"):
		return "德控桥 %d/%d" % [int(live.get("bridges", 0)), int(live.get("bridgeGoal", 0))]
	if live.has("vp"):
		var vp := int(live.get("vp", 0))
		var max_vp := int(live.get("max", 0))
		var text := ("★ %d/%d" % [vp, max_vp]) if max_vp > 0 else ("★ %d" % vp)
		var result := str(live.get("result", ""))
		if result != "":
			text += " · " + result
		elif live.has("summary"):
			text += " · " + str(live["summary"])
		return text
	return "进行中"


static func _mentions_40(victory) -> bool:
	if victory is String:
		return str(victory).contains("4.0")
	if victory is Array:
		for item in victory:
			if str(item).contains("4.0"):
				return true
	return false


static func _bridge_lines(state, victory) -> Array:
	if not (victory is Dictionary) or str(victory.get("mode", "")) != "bridges":
		return []
	var wv := _work_victory(state)
	var raw = wv.get("locations", {})
	if not raw is Dictionary:
		return []
	var lines: Array = []
	var seen := {}
	var ids = victory.get("locationIds", [])
	if ids is Array:
		for id in ids:
			var loc = raw.get(str(id), null)
			if loc is Dictionary:
				seen[str(id)] = true
				lines.append(_loc_line(loc))
	# 5.1 的「四桥」里 Rotterdam 不在 locationIds 里，但它在 4.0 的 bridge 表内；
	# 只补 bridge 类条目，不把机场/炼油厂混进计分桥清单。
	for id in raw:
		if seen.has(str(id)):
			continue
		var loc = raw[id]
		if loc is Dictionary and str(loc.get("kind", "")) == "bridge":
			lines.append(_loc_line(loc))
			seen[str(id)] = true
	return lines


static func _loc_line(loc: Dictionary) -> String:
	var name := str(loc.get("name", loc.get("hex", "目标格")))
	var hexes := _hex_text(loc)
	var vp := int(loc.get("vp", 0))
	return "%s%s：%d VP" % [name, ("（%s）" % hexes) if hexes != "" else "", vp]


static func _work_victory(state) -> Dictionary:
	if state == null or state.profile == null:
		return {}
	var path := str(state.profile.data_dir) + "victory.json"
	if path == "" or not FileAccess.file_exists(path):
		return {}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var parsed = JSON.parse_string(f.get_as_text())
	return parsed if parsed is Dictionary else {}


static func _threshold_lines(raw: Array) -> Array:
	var lines: Array = []
	var dicts: Array = []
	for item in raw:
		if item is Dictionary:
			dicts.append(item)
		elif item != null and str(item).strip_edges() != "":
			lines.append(str(item).strip_edges())
	if dicts.is_empty():
		return lines
	for item in WorkCatalog.threshold_bands(dicts):
		var band: Dictionary = item
		var text := str(band.get("text", ""))
		var has_min: bool = band.has("min")
		var has_max: bool = band.has("max")
		if has_min and has_max:
			var lo := int(band["min"])
			var hi := int(band["max"])
			if lo == hi:
				lines.append("%d VP：%s" % [lo, text])
			else:
				lines.append("%d–%d VP：%s" % [lo, hi, text])
		elif has_min:
			lines.append("≥%d VP：%s" % [int(band["min"]), text])
		elif has_max:
			lines.append("≤%d VP：%s" % [int(band["max"]), text])
		else:
			lines.append(text)
	return lines


static func _hex_text(loc: Dictionary) -> String:
	var single := str(loc.get("hex", ""))
	if single != "":
		return single
	var hexes = loc.get("hexes", [])
	if not hexes is Array:
		return ""
	return " / ".join(PackedStringArray(hexes))


static func _append_text(lines: Array, value) -> void:
	if value == null:
		return
	if value is String:
		var s := str(value).strip_edges()
		if s != "":
			lines.append(s)
	elif value is Array:
		for v in value:
			_append_text(lines, v)
