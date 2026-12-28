extends RefCounted

## 离线时间段命令账本（X 层）。只保管本地已校验的候选计划编号，
## 不接收具体棋步，不调用 GameState / RNG / 网络。宿主从真实己方回合边界驱动，
## 按 active_order 的授权范围执行已校验计划，实际行动收据由宿主登记。
const VERSION := 1
const STATES := ["pending", "active", "invalidated"]
const PROGRESS := ["completed", "partial", "failed", "blocked"]

var _session_id: String
var _side: String
var _first_turn: int
var _last_turn: int
var _last_own_turn := 0
var _current: Dictionary = {}
var _reports: Dictionary = {}


func _init(session_id: String = "", side: String = "", first_turn: int = 1, last_turn: int = 1) -> void:
	_session_id = session_id
	_side = side
	_first_turn = first_turn
	_last_turn = last_turn


static func _id(value: Variant) -> bool:
	return value is String and not value.strip_edges().is_empty() and value.length() <= 128


# JSON 回读数字可能为 float；只接受有界的整数值，不截断小数。
static func _whole(value: Variant) -> bool:
	if typeof(value) not in [TYPE_INT, TYPE_FLOAT]:
		return false
	return is_finite(float(value)) and float(value) >= 0.0 and float(value) <= 1000000.0 and float(value) == floor(float(value))


static func _keys(value: Dictionary, expected: Array) -> bool:
	if value.size() != expected.size():
		return false
	for key in expected:
		if not value.has(key):
			return false
	return true


func _scope_valid() -> bool:
	return _id(_session_id) and _id(_side) and _first_turn >= 1 and _last_turn >= _first_turn


static func _valid_task_ids(value: Variant) -> bool:
	if not (value is Array) or value.is_empty() or value.size() > 128:
		return false
	var seen := {}
	for task in value:
		if not _id(task) or seen.has(task):
			return false
		seen[task] = true
	return true


## 模型/固定桩只能提交 id、候选编号、开始/结束回合。任务列表来自宿主
## 按当下可见信息生成的本地候选，不从模型回复采信。review_turn=end+1；
## 本切片要求该回合仍在剧本内，终局验收另接，不暗中延长期限。
func install(request: Dictionary, candidates: Dictionary, now_turn: int, now_side: String) -> bool:
	if not _scope_valid() or now_side != _side or now_turn != _last_own_turn:
		return false
	if not _current.is_empty() or not _keys(request, ["id", "plan_id", "start_turn", "end_turn"]):
		return false
	if not _id(request.id) or not _id(request.plan_id) or _reports.has(request.id):
		return false
	if not _whole(request.start_turn) or not _whole(request.end_turn):
		return false
	var start := int(request.start_turn)
	var finish := int(request.end_turn)
	if start < now_turn or start < _first_turn or finish < start or finish >= _last_turn:
		return false
	if not candidates.has(request.plan_id) or not _valid_task_ids(candidates[request.plan_id]):
		return false
	_current = {"id": request.id, "plan_id": request.plan_id, "tasks": candidates[request.plan_id].duplicate(),
		"start_turn": start, "end_turn": finish, "review_turn": finish + 1,
		"status": "pending", "activated_turn": 0, "invalidated_reason": "", "receipts": []}
	return true


## 宿主在真实玩家半回合开始时调用；可重复调用但只有首次会返回 activate/review。
## 对手换手、阶段回调、加载时重复进入都不发第二份报告。若漏过验收边界，
## 在下一次本方回合首入口补报，并明确 actual_review_turn。
func begin_player_turn(turn: int, active_side: String) -> Dictionary:
	if not _scope_valid() or active_side != _side or turn < _first_turn or turn > _last_turn or turn < _last_own_turn:
		return {}
	_last_own_turn = turn
	if _current.is_empty():
		return {}
	if turn >= int(_current.review_turn):
		var report := _build_report(_current, turn)
		_reports[_current.id] = report
		_current = {}
		return {"event": "review", "report": report.duplicate(true)}
	if _current.status == "pending" and turn >= int(_current.start_turn):
		_current.status = "active"
		_current.activated_turn = turn
		return {"event": "activate", "order_id": _current.id}
	return {}


## 安全闸门：过期、对手回合、未生效、已失效均无授权。
## 调用者绝不能把这份任务编号当作绕过 GameState 的动作许可。
func active_order(turn: int, active_side: String) -> Dictionary:
	if _current.is_empty() or _current.status != "active" or active_side != _side or turn != _last_own_turn:
		return {}
	if turn < int(_current.start_turn) or turn > int(_current.end_turn):
		return {}
	return _current.duplicate(true)


## receipt_id 必须来自本地执行/观察记录。相同凭证不能重复记入。
## 允许任务在后续回合重新评估；最终验收使用该任务最新的实际状态。
func record_progress(order_id: String, receipt_id: String, task_id: String, status: String, detail: String,
		turn: int, active_side: String) -> bool:
	if active_order(turn, active_side).is_empty() or order_id != _current.id:
		return false
	if not _id(receipt_id) or task_id not in _current.tasks or status not in PROGRESS or detail.strip_edges().is_empty() or detail.length() > 1024:
		return false
	for old in _current.receipts:
		if old.receipt_id == receipt_id:
			return false
	_current.receipts.append({"receipt_id": receipt_id, "task_id": task_id, "status": status, "detail": detail, "turn": turn})
	return true


## 查询已登记的真实凭证供宿主去重。只读，正式报告里也保留。
func has_receipt(order_id: String, receipt_id: String) -> bool:
	var entries: Array = []
	if not _current.is_empty() and _current.id == order_id:
		entries = _current.receipts
	elif _reports.has(order_id):
		entries = _reports[order_id].get("receipts", [])
	for e in entries:
		if e is Dictionary and e.get("receipt_id") == receipt_id:
			return true
	return false


## 只停止这份长期计划，不结束玩家回合、不改盘面；正式验收仍在截止后本方开始时。
func invalidate(order_id: String, reason: String) -> bool:
	if _current.is_empty() or order_id != _current.id or _current.status == "invalidated" or reason.strip_edges().is_empty() or reason.length() > 1024:
		return false
	_current.status = "invalidated"
	_current.invalidated_reason = reason
	return true


func _build_report(order: Dictionary, turn: int) -> Dictionary:
	var outcomes := {}
	for task in order.tasks:
		outcomes[task] = {"status": "unverified", "detail": "没有本地执行证据"}
	for receipt in order.receipts:
		outcomes[receipt.task_id] = {"status": receipt.status, "detail": receipt.detail,
			"turn": receipt.turn, "receipt_id": receipt.receipt_id}
	return {"report_id": order.id, "plan_id": order.plan_id, "side": _side,
		"start_turn": order.start_turn, "end_turn": order.end_turn, "review_turn": order.review_turn,
		"actual_review_turn": turn, "activated_turn": order.activated_turn,
		"invalidated_reason": order.invalidated_reason, "outcomes": outcomes,
		"receipts": order.receipts.duplicate(true)}


func report(order_id: String) -> Dictionary:
	return _reports.get(order_id, {}).duplicate(true)


## 宿主须和真实棋局快照原子保存/恢复该数据；该模块不自行写文件。
## 已生成的报告保留，可在重新进入 UI 时读取而非重发。
func snapshot() -> Dictionary:
	return {"version": VERSION, "session_id": _session_id, "side": _side,
		"first_turn": _first_turn, "last_turn": _last_turn, "last_own_turn": _last_own_turn,
		"current": _current.duplicate(true), "reports": _reports.duplicate(true)}


func _valid_saved_order(o: Dictionary, last_seen: int) -> bool:
	if o.is_empty():
		return true
	if not _keys(o, ["id", "plan_id", "tasks", "start_turn", "end_turn", "review_turn", "status", "activated_turn", "invalidated_reason", "receipts"]):
		return false
	if not _id(o.id) or not _id(o.plan_id) or not _valid_task_ids(o.tasks) or o.status not in STATES:
		return false
	for key in ["start_turn", "end_turn", "review_turn", "activated_turn"]:
		if not _whole(o[key]):
			return false
	if int(o.start_turn) < _first_turn or int(o.end_turn) < int(o.start_turn) or int(o.end_turn) >= _last_turn or int(o.review_turn) != int(o.end_turn) + 1:
		return false
	if int(o.activated_turn) != 0 and (int(o.activated_turn) < int(o.start_turn) or int(o.activated_turn) > mini(int(o.end_turn), last_seen)):
		return false
	if (o.status == "active" and int(o.activated_turn) == 0) or (o.status == "pending" and int(o.activated_turn) != 0):
		return false
	if not (o.invalidated_reason is String) or o.invalidated_reason.length() > 1024 or (o.status == "invalidated") != (not o.invalidated_reason.strip_edges().is_empty()):
		return false
	if not (o.receipts is Array):
		return false
	var seen := {}
	var prior := int(o.activated_turn)
	for e in o.receipts:
		if not (e is Dictionary) or not _keys(e, ["receipt_id", "task_id", "status", "detail", "turn"]):
			return false
		if not _id(e.receipt_id) or seen.has(e.receipt_id) or e.task_id not in o.tasks or e.status not in PROGRESS:
			return false
		if not (e.detail is String) or e.detail.strip_edges().is_empty() or e.detail.length() > 1024 or not _whole(e.turn):
			return false
		if int(o.activated_turn) == 0 or int(e.turn) < prior or int(e.turn) > mini(last_seen, int(o.end_turn)):
			return false
		seen[e.receipt_id] = true
		prior = int(e.turn)
	return true


func _valid_saved_report(id: String, value: Dictionary, last_seen: int) -> bool:
	if not _keys(value, ["report_id", "plan_id", "side", "start_turn", "end_turn", "review_turn", "actual_review_turn", "activated_turn", "invalidated_reason", "outcomes", "receipts"]):
		return false
	if value.report_id != id or value.side != _side or not (value.outcomes is Dictionary) or not (value.invalidated_reason is String):
		return false
	if not _whole(value.actual_review_turn) or not _whole(value.review_turn):
		return false
	var reviewed := int(value.actual_review_turn)
	if reviewed < int(value.review_turn) or reviewed > last_seen:
		return false
	# 从实际收据重新生成摘要，拒绝无依据的完成状态或损坏的凭证。
	var prior := {"id": id, "plan_id": value.plan_id, "tasks": value.outcomes.keys(),
		"start_turn": value.start_turn, "end_turn": value.end_turn, "review_turn": value.review_turn,
		"activated_turn": value.activated_turn, "invalidated_reason": value.invalidated_reason,
		"status": "invalidated" if not value.invalidated_reason.is_empty() else ("active" if value.activated_turn != 0 else "pending"),
		"receipts": value.receipts}
	# JSON.parse_string 会把数字回读为 float；这里只将已验证的整数回合
	# 规范化。仍严格核对其余证据字段，不能据此放过伪造的任务结果。
	var normalized := value.duplicate(true)
	normalized["actual_review_turn"] = reviewed
	return _valid_saved_order(prior, reviewed) and _build_report(prior, reviewed) == normalized


## 恢复失败不覆盖已有账本。旧档没有该字段时由宿主新建空账本，
## 不从盘面猜测旧命令或自动重新请求模型。
func restore(data: Dictionary) -> bool:
	if not _scope_valid() or not _keys(data, ["version", "session_id", "side", "first_turn", "last_turn", "last_own_turn", "current", "reports"]):
		return false
	if data.version != VERSION or data.session_id != _session_id or data.side != _side or data.first_turn != _first_turn or data.last_turn != _last_turn:
		return false
	if not _whole(data.last_own_turn) or (int(data.last_own_turn) != 0 and (int(data.last_own_turn) < _first_turn or int(data.last_own_turn) > _last_turn)):
		return false
	if not (data.current is Dictionary) or not (data.reports is Dictionary):
		return false
	if not _valid_saved_order(data.current, int(data.last_own_turn)):
		return false
	for id in data.reports:
		var value = data.reports[id]
		if not _id(id) or not (value is Dictionary) or not _valid_saved_report(str(id), value, int(data.last_own_turn)):
			return false
	if not data.current.is_empty() and (data.reports.has(data.current.id) or int(data.last_own_turn) < _first_turn or int(data.last_own_turn) >= int(data.current.review_turn)):
		return false
	_current = data.current.duplicate(true)
	_reports = data.reports.duplicate(true)
	_last_own_turn = int(data.last_own_turn)
	return true
