extends SceneTree

## 从导出的 PVE 战报提取决策快照，或核对外部模型返回的 JSONL。离线运行。
const Commander = preload("res://scripts/ai/ai_commander.gd")
const Corridor = preload("res://scripts/ai/ai_corridor_plan.gd")


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() not in [2, 3]:
		_error("用法：-- 战报.log 新输出.jsonl [模型回复.jsonl]")
		return
	if FileAccess.file_exists(args[1]):
		_error("输出文件已存在，请指定新文件。")
		return
	var log_file := FileAccess.open(args[0], FileAccess.READ)
	if log_file == null:
		_error("无法打开战报。")
		return
	var frames := {}
	var started := false
	while not log_file.eof_reached():
		var line := log_file.get_line().strip_edges()
		if not started:
			started = line == "===== AI 决策记录 v1 (JSONL) ====="
			continue
		if line.is_empty():
			continue
		var frame = JSON.parse_string(line)
		if not (frame is Dictionary) or not (frame.get("request_id") is String) \
				or not (frame.get("candidates") is Array) or not frame.has("local_choice") \
				or not frame.has("state_revision") or frames.has(frame.request_id):
			_error("决策记录缺字段或请求编号重复。")
			return
		frames[frame.request_id] = frame
	if frames.is_empty():
		_error("战报没有 AI 决策快照。旧日志不能还原候选方案。")
		return
	var compare := args.size() == 3
	var replies := {}
	if compare:
		var source := FileAccess.open(args[2], FileAccess.READ)
		if source == null:
			_error("无法打开模型回复。")
			return
		while not source.eof_reached():
			var line := source.get_line().strip_edges()
			if line.is_empty():
				continue
			var reply = JSON.parse_string(line)
			if not (reply is Dictionary) or not frames.has(reply.get("request_id")) \
					or replies.has(reply.request_id) or not Commander.valid_shadow_choice(frames[reply.request_id], reply):
				_error("模型回复无效、重复或与快照不匹配。")
				return
			replies[reply.request_id] = reply
	var output := FileAccess.open(args[1], FileAccess.WRITE)
	if output == null:
		_error("无法创建输出文件。")
		return
	for id in frames:
		var frame: Dictionary = frames[id]
		if not compare:
			output.store_line(JSON.stringify(Corridor.blind_snapshot(frame)))
		else:
			var pick: String = replies.get(id, {}).get("plan_id", "")
			output.store_line(JSON.stringify({"request_id": id, "local": frame.local_choice,
				"model": pick, "alternatives": frame.candidates.size(),
				"match": pick == frame.local_choice if pick != "" else null,
				"local_outcome": frame.get("outcome", {})}))
	output.flush()
	if output.get_error() != OK:
		_error("写入输出文件失败。")
		return
	print("快照 %d，已核对回复 %d" % [frames.size(), replies.size()])
	quit()


func _error(reason: String) -> void:
	printerr(reason)
	quit(1)
