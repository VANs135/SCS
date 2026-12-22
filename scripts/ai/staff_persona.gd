class_name StaffPersona
extends RefCounted

## 本机与网页参谋共用同一份人设、任务约束与上下文上限。
const PATH := "res://data/ai/staff_persona.json"
const WORK_NAMES := {
	"it-never-snows": "不下雪",
	"fallschirmjaeger": "空降猎兵",
	"autumn-for-barbarossa": "巴巴罗萨之秋",
	"rostov-41": "罗斯托夫 41",
}
const SIDE_NAMES := {"allied": "盟军", "german": "德军", "soviet": "苏军", "axis": "轴心"}
const HISTORY_LABELS := {"march": "行军", "consult": "军情", "interpret": "拟令", "operation": "编组命令"}

static var _cache: Dictionary = {}


static func data() -> Dictionary:
	if not _cache.is_empty():
		return _cache
	var f := FileAccess.open(PATH, FileAccess.READ)
	if f == null:
		push_error("参谋人设缺失：%s" % PATH)
		return {}
	var parsed = JSON.parse_string(f.get_as_text())
	if not parsed is Dictionary:
		push_error("参谋人设格式错误：%s" % PATH)
		return {}
	_cache = parsed
	return _cache


static func body(task: String) -> String:
	var tasks = data().get("tasks", {})
	return str(tasks.get(task, "")) if tasks is Dictionary else ""


static func full(task: String) -> String:
	var style := str(data().get("style", ""))
	var task_text := body(task)
	if style == "":
		return task_text
	return style + "\n" + task_text if task_text != "" else style


static func history_limit() -> int:
	var cfg = data().get("context", {})
	var value := int(cfg.get("history_limit", 6)) if cfg is Dictionary else 6
	return clampi(value, 0, 12)


static func history_chars() -> int:
	var cfg = data().get("context", {})
	var value := int(cfg.get("history_chars", 1600)) if cfg is Dictionary else 1600
	return clampi(value, 0, 8000)


static func model_context(context: Dictionary) -> Dictionary:
	if context.is_empty():
		return {}
	var out := {}
	var work_id := str(context.get("work", ""))
	if work_id != "":
		out["作品"] = WORK_NAMES.get(work_id, work_id)
	var scenario := str(context.get("scenario", ""))
	if scenario != "":
		out["剧本"] = scenario
	var side := str(context.get("side", ""))
	if side != "":
		out["指挥方"] = SIDE_NAMES.get(side, side)
	var history = context.get("history", [])
	if history is Array and not history.is_empty():
		var lines := []
		for item in history:
			if not item is Dictionary:
				continue
			var kind := str(item.get("kind", ""))
			lines.append({
				"事项": HISTORY_LABELS.get(kind, "军情"),
				"指挥官意图": str(item.get("intent", "")),
				"参谋意见": str(item.get("answer", "")),
			})
		if not lines.is_empty():
			out["此前对话"] = lines
	return out