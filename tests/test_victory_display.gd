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