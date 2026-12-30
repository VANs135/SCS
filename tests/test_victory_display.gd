extends SceneTree

## 剧本胜负阈值展示：不得把 ±999 这类内部开区间占位直接显示给玩家。

const GS = preload("res://scripts/core/game_state.gd")
const VD = preload("res://scripts/core/victory_details.gd")
const HOME = preload("res://scripts/ui/home.gd")

var fails := 0


func check(label: String, got, want) -> void:
	var ok: bool = got == want
	if ok:
		print("PASS  ", label)
	else:
		fails += 1
		print("FAIL  ", label, "  got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _section_text(gs, title: String) -> Array:
	for sec in VD.sections(gs):
		if str(sec.get("title", "")) == title:
			return sec.get("items", [])
	return []


func _run() -> void:
	var cases := [
		{"work": "autumn-for-barbarossa", "sid": "5.0", "want": [
			"≥30 VP：苏军决定性胜利", "22 VP：历史结局（平局）", "≤14 VP：德军决定性胜利"]},
		{"work": "fallschirmjaeger", "sid": "5.3", "want": [
			"≤0 VP：荷军大胜", "1–5 VP：荷军小胜", "≥25 VP：德军大胜"]},
		{"work": "it-never-snows", "sid": "5.11", "want": [
			"≤8 VP：Major German Victory", "9–12 VP：Minor German Victory",
			"13–17 VP：Minor Allied Victory", "≥18 VP：Major Allied Victory"]},
		{"work": "rostov-41", "sid": "2.1", "want": [
			"≤2 VP：苏军决定性胜利", "3–6 VP：苏军重大胜利", "18–21 VP：德军重大胜利",
			"≥22 VP：德军决定性胜利"]},
		{"work": "rostov-41", "sid": "2.2", "want": ["≤4 VP：苏军胜利", "≥5 VP：德军胜利"]},
	]
	for c in cases:
		var gs = GS.new()
		check("%s %s loads" % [c["work"], c["sid"]], gs.load_work(c["work"], c["sid"], 12345), true)
		var all_text := ""
		for sec in VD.sections(gs):
			all_text += "\n".join(sec.get("items", [])) + "\n"
		check("%s %s details no 999" % [c["work"], c["sid"]], all_text.contains("999"), false)
		var lines: Array = _section_text(gs, "胜负阈值")
		for line in c["want"]:
			check("%s %s has %s" % [c["work"], c["sid"], line], lines.has(line), true)

	# FJ 5.3 按 VP 差值判胜，算分的每一条都要写进局内胜利条件窗与剧本页：
	# 桥/机场/炼油厂、俘获、撤离时段、交通线、荷军增援入场、德军损失。
	var fj = GS.new()
	check("fj 5.3 loads for its scoring list", fj.load_work("fallschirmjaeger", "5.3", 12345), true)
	var score: Array = _section_text(fj, "计分项")
	check("fj 5.3 lists six scoring sources", score.size(), 6)
	for want in ["合计 27", "BPM 炼油厂 36.28/37.28 +1", "俘获得分", "女王／政府撤离",
			"交通线（最多 +10）", "荷军增援入场", "德军损失"]:
		var hit: bool = score.filter(func(l): return str(l).contains(want)).size() > 0
		check("fj 5.3 scoring mentions " + want, hit, true)
	check("fj 5.3 no longer repeats the VP table", _section_text(fj, "VP 地点").is_empty(), true)
	var fj_entry: Dictionary = WorkCatalog.entry("fallschirmjaeger")
	var fj_brief: Dictionary = {}
	for s in fj_entry.get("scenarios", []):
		if str(s.get("id", "")) == "5.3":
			fj_brief = s
			break
	check("fj 5.3 picker carries the same six lines",
		(fj_brief.get("victoryScoreLines", []) as Array).size(), 6)
	# 剧本页那块只有 293×149，走紧凑版：一项一句话，且不带格号清单，否则会撑出卡片。
	var preview: Array = fj_brief.get("victoryScorePreview", [])
	check("fj 5.3 picker uses the compact preview", preview.size(), 7)
	check("fj 5.3 preview keeps the scoring total",
		preview.filter(func(l): return str(l).contains("合计 27 分")).size() > 0, true)
	check("fj 5.3 preview drops the hex list",
		preview.filter(func(l): return str(l).contains("13.19")).size(), 0)
	var longest := 0
	for l in preview:
		longest = maxi(longest, str(l).length())
	check("fj 5.3 preview lines stay short", longest <= 46, true)
	check("fj 5.1 picker keeps its bridge table only",
		(fj_entry.get("scenarios", [])[0].get("victoryScoreLines", []) as Array).size(), 0)
	check("fj 5.1 has no preview either",
		(fj_entry.get("scenarios", [])[0].get("victoryScorePreview", []) as Array).size(), 0)

	# 真按剧本页的 500×250 卡片排一遍：5.3 的计分项正文曾经撑到卡片外，这里量实际行高。
	var board := Control.new()
	board.size = Vector2(896, 896)
	var brief_host = HOME.new()
	brief_host.add_child(board)
	brief_host._scenario_brief(board, Vector2(340, 66), Vector2(500, 250), fj_brief)
	var body: Label = null
	for l in board.find_children("*", "Label", true, false):
		if str((l as Label).text).begins_with("目标格（德控即得分"):
			body = l
			break
	check("fj 5.3 picker draws a score body", body != null, true)
	if body != null:
		var need := float(body.get_line_count()) * float(body.get_line_height())
		check("fj 5.3 score body keeps its last line inside the column", need <= 149.0, true)
	# 卡片内任何 Label 都不许越过卡片底边（卡片 66..316）。
	var spill := 0
	for l in board.find_children("*", "Label", true, false):
		var lab: Label = l
		var h := float(lab.get_line_count()) * float(lab.get_line_height())
		if lab.position.y + 66.0 + h > 316.5:
			spill += 1
	check("fj 5.3 brief stays inside its card", spill, 0)
	board.queue_free()
	brief_host.free()

	var host = HOME.new()
	var ros_entry: Dictionary = WorkCatalog.entry("rostov-41")
	var ros_brief: Dictionary = {}
	for s in ros_entry.get("scenarios", []):
		if str(s.get("id", "")) == "2.1":
			ros_brief = s
			break
	check("rostov 2.1 footer bands", host._bands_text(ros_brief),
		"VP 阈值：≤2 苏军决定性胜利 · 3–6 苏军重大胜利 · 7–10 苏军小胜 · 11–13 平局 · 14–17 德军小胜 · 18–21 德军重大胜利 · ≥22 德军决定性胜利")
	var ins_brief: Dictionary = {}
	var ins_entry: Dictionary = WorkCatalog.entry("it-never-snows")
	for s in ins_entry.get("scenarios", []):
		if str(s.get("id", "")) == "5.11":
			ins_brief = s
			break
	check("ins 5.11 footer has no 999", host._bands_text(ins_brief).contains("999"), false)
	host.free()

	print("FAILS=", fails)
	quit(1 if fails > 0 else 0)
