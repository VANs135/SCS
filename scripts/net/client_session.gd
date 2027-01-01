extends RefCounted

## 客户端会话：连接、入席、提交、回执、重连与本席视图。
##
## 只通过传输层的 send/poll 说话，不直接持有 GameState。首版配合
## transport.gd 的 LocalJudge 做进程内双端；未来 WSS 适配器替换传输即可。
## 客户端永不自行推进 seq，也不自行结算；只信裁判下发的 committed / welcome。

const Proto = preload("res://scripts/net/protocol.gd")

var transport = null
var seat := ""
var match_id := ""
var side := ""
var seq := -1
var view := {}
var decision := {}
var connected := false
var last_error := ""
## 每次服务端拒绝/校验失败都递增：客机 UI 按它识别“又发生了一次拒绝”，
## 不能只看 last_error 文案是否变化（同一种拒绝重复发生会被吞掉）。
var error_seq := 0
var last_result := {}
## 客机公共战报同步：welcome 给全量重置，committed 只追加新增行；由 app 消费。
var logs_reset: Array = []
var logs_reset_pending := false
var logs_delta: Array = []
var events: Array = []
## 本次 committed 携带的战场特效事件（主机权威局面 fx_event），客机按 seq 去重回放。
var fx: Array = []
var commands_sent := 0
var auth := {}              # 入席凭证：token / matchId 等，由传输适配层填
var last_msg_msec := 0      # 最近一次收到任何来信的时刻（看门狗用）
var _resync_at_msec := 0
var _keep_result_on_welcome := false
var _send_depth := 0
## 收到 welcome 的次数与“被裁判按未入席拒绝”标记：客席据此用续局凭证重发 HELLO。
var welcome_count := 0
var rejoin_needed := false
## 联机协作覆盖层：不进入 view / seq / 存档，只在内存中转发，供盘面绘制光标与涂鸦。
var overlay_ops: Array = []
var overlay_snapshot: Dictionary = {}
var overlay_snapshot_pending := false
## 累计到下一次界面消费的本席视图变化：多次增量补丁在一次 poll 里合并，
## app 只需增量搬运变化的单位与已消失单位。
var _view_change_full := true
var _view_change_units := {}
var _view_change_removed := {}

## 网络抖动时 committed 可能整条丢掉：序号是唯一的判据。空闲这么久没收到
## 局面消息（PING 不算）就主动探一次；两次探测之间留出间隔，避免弱网时把裁判压垮。
const WATCHDOG_IDLE_MSEC := 15000
const WATCHDOG_RESYNC_MSEC := 8000


func _init(transport_ref, seat_id: String) -> void:
	transport = transport_ref
	seat = seat_id


## 入席并索取当前局面。重连时对同一席位再次调用即可。
func join(extra_auth: Dictionary = {}) -> Dictionary:
	for k in extra_auth.keys():
		auth[str(k)] = extra_auth[k]
	var r: Dictionary = transport.attach(seat)
	if not bool(r.get("ok", false)):
		connected = false
		last_error = str(r.get("detail", r.get("code", "连接失败")))
		return r
	connected = true
	last_msg_msec = Time.get_ticks_msec()
	# 声明支持紧凑视图与增量视图补丁：常规回执只下发变化量。
	var hello := Proto.build(Proto.T_HELLO, {
		"seat": seat, "slimView": true, "deltaView": true, "batchCommit": true})
	for k in auth.keys():
		hello[str(k)] = auth[k]
	return _send(hello)


func leave() -> void:
	transport.detach(seat)
	connected = false


## 同一席位换到一条新链路重连：保留席位与续局凭证，清掉旧序号/局面，
## 等新裁判的 welcome 重新下发。调用前应已 leave() 旧链路。
func rebind(transport_ref) -> void:
	transport = transport_ref
	connected = false
	seq = -1
	view = {}
	decision = {}
	events = []
	fx = []
	last_error = ""
	last_result = {}
	rejoin_needed = false
	logs_reset = []
	logs_reset_pending = false
	logs_delta = []
	overlay_ops = []
	overlay_snapshot = {}
	overlay_snapshot_pending = false
	_view_change_full = true
	_view_change_units.clear()
	_view_change_removed.clear()


## 界面消费视图变化：full=true 走全量 ViewMirror.apply，否则只搬运
## 自上次消费以来被补丁改动/移除的单位。
func consume_view_change() -> Dictionary:
	var out := {"full": _view_change_full, "units": _view_change_units.keys(),
		"removed": _view_change_removed.keys()}
	_view_change_full = false
	_view_change_units.clear()
	_view_change_removed.clear()
	return out


func _mark_view_full() -> void:
	_view_change_full = true
	_view_change_units.clear()
	_view_change_removed.clear()


func _mark_view_patch(units: Dictionary, removed: Array) -> void:
	# 同一次 poll 里已先收到全量视图（welcome/resync/全量回退）时，
	# 后续补丁不能把 full 覆盖掉，否则界面只应用补丁会漏掉整份全量变化。
	if _view_change_full:
		return
	for raw_uid in units.keys():
		var uid := str(raw_uid)
		_view_change_units[uid] = true
		_view_change_removed.erase(uid)
	for raw in removed:
		var uid := str(raw)
		_view_change_removed[uid] = true
		_view_change_units.erase(uid)


func request_resync() -> Dictionary:
	return _send(Proto.build(Proto.T_RESYNC, {"seat": seat}))


## 发送一条协作覆盖层消息：不改 seq、不清 last_result、不触发落盘或规则校验。
func overlay(op: String, payload: Dictionary = {}) -> Dictionary:
	if not connected:
		return {"ok": false, "code": Proto.ERR_NOT_JOINED}
	var fields := {}
	for k in payload.keys():
		fields[str(k)] = payload[k]
	fields["matchId"] = match_id
	fields["seat"] = seat
	fields["op"] = op
	var r: Dictionary = transport.send(seat, Proto.build(Proto.T_OVERLAY, fields))
	if bool(r.get("ok", false)):
		# 覆盖层是单向广播、不等裁判回执；长时间画线时刷新活跃时刻，
		# 避免客机看门狗把“只发不收”误判为掉线、每 8 秒补发整份 welcome。
		last_msg_msec = Time.get_ticks_msec()
	return r


func submit(kind: String, payload: Dictionary) -> Dictionary:
	if not connected:
		return _fail(Proto.ERR_NOT_JOINED)
	if seq < 0:
		return _fail(Proto.ERR_FUTURE_SEQ, "尚未收到开局局面")
	commands_sent += 1
	var cmd := Proto.make_command(seat, Proto.new_command_id(), seq, kind, payload)
	return _send(cmd)


## 批量提交：一次发送多条普通命令（不跨决策/阶段边界，边界命令由调用方单独发）。
func submit_batch(commands: Array) -> Dictionary:
	if not connected:
		return _fail(Proto.ERR_NOT_JOINED)
	if seq < 0:
		return _fail(Proto.ERR_FUTURE_SEQ, "尚未收到开局局面")
	if commands.is_empty():
		return _fail(Proto.ERR_BAD_PAYLOAD)
	var items: Array = []
	for raw in commands:
		if not raw is Dictionary:
			return _fail(Proto.ERR_BAD_PAYLOAD)
		var c: Dictionary = raw
		items.append(Proto.make_batch_item(Proto.new_command_id(),
			str(c.get("kind", "")), c.get("payload", {})))
	commands_sent += items.size()
	var msg := Proto.make_command_batch(seat, seq, items)
	return _send(msg)


func answer(kind: String, choice: Dictionary) -> Dictionary:
	if not connected:
		return _fail(Proto.ERR_NOT_JOINED)
	if decision.is_empty():
		return _fail(Proto.ERR_BAD_DECISION, "当前没有待选")
	if not bool(decision.get("mine", false)):
		return _fail(Proto.ERR_NOT_DECIDER)
	var ans := Proto.make_answer(seat, str(decision.get("id", "")), seq, kind, choice)
	return _send(ans)


## 处理收件箱。传输层异步时由调用方周期性调用；进程内 send 也会顺手调用。
func pump() -> Array:
	var applied: Array = []
	for msg in transport.poll(seat):
		# 房主每 10 秒一次的探活 PING 不是局面消息：不能拿它刷新空闲计时，
		# 否则丢了最后一手 committed、只剩 PING 时看门狗永远不会触发。
		var mtype := str((msg as Dictionary).get("type", "")) if msg is Dictionary else ""
		if mtype != Proto.T_PING and mtype != Proto.T_OVERLAY:
			last_msg_msec = Time.get_ticks_msec()
		_apply(msg)
		applied.append(msg)
	return applied


## 序号看门狗：连接活着但长时间收不到任何来信（丢包、切后台、裁判重启），
## 就重新要一份本席局面。没有这一层，丢掉的 committed 会让盘面停在上一手。
func watchdog(now_msec: int) -> void:
	if not connected or seq < 0:
		return
	if now_msec - last_msg_msec < WATCHDOG_IDLE_MSEC:
		return
	if now_msec < _resync_at_msec:
		return
	_resync_at_msec = now_msec + WATCHDOG_RESYNC_MSEC
	last_msg_msec = now_msec
	request_resync()


func _send(msg: Dictionary) -> Dictionary:
	# 自动补同步可能是从 _apply 里发起的嵌套发送：只有最外层才清空回执，
	# 否则刚收到的拒绝会被补同步的 welcome 顺手抹掉。
	var top := _send_depth == 0
	_send_depth += 1
	if top:
		last_result = {}
	var r: Dictionary = transport.send(seat, msg)
	pump()
	if top and last_result.is_empty():
		last_result = r.duplicate(true)
	_send_depth -= 1
	return last_result.duplicate(true)


func _apply(msg) -> void:
	if not msg is Dictionary:
		return
	var d: Dictionary = msg
	var type := str(d.get("type", ""))
	match type:
		Proto.T_WELCOME:
			side = str(d.get("side", side))
			seq = int(d.get("seq", seq))
			# welcome 的 view 是本次消息独有的字典（裁判现构 / JSON 刚解析），下游只读；
			# 与 committed 同口径不再整份 deep duplicate，补同步/重连省一次全量复制。
			view = d.get("view", {}) as Dictionary
			_mark_view_full()
			decision = (d.get("decision", {}) as Dictionary).duplicate(true)
			connected = true
			welcome_count += 1
			rejoin_needed = false
			fx = []
			match_id = str(d.get("matchId", match_id))
			var raw_overlay = d.get("overlay", {})
			overlay_snapshot = (raw_overlay as Dictionary).duplicate(true) \
				if raw_overlay is Dictionary else {}
			overlay_snapshot_pending = true
			overlay_ops = []
			if d.has("logs") and d.get("logs") is Array:
				logs_reset = (d.get("logs") as Array).duplicate()
				logs_reset_pending = true
				logs_delta = []
			var resume := str(d.get("resumeToken", ""))
			if resume != "":
				auth["token"] = resume
				auth["matchId"] = match_id
			# 补同步是自动补救，不能把刚刚那条“序号过期”的拒绝提示抹掉：
			# 玩家要看到为什么这一手没生效，再照新局面对上号。
			if _keep_result_on_welcome:
				_keep_result_on_welcome = false
			else:
				last_error = ""
				last_result = {"ok": true, "seq": seq, "welcome": true,
					"reason": str(d.get("reason", ""))}
		Proto.T_COMMITTED:
			_apply_committed(d)
		Proto.T_REJECTED:
			last_error = str(d.get("detail", ""))
			if last_error == "":
				last_error = str(d.get("text", Proto.error_text(str(d.get("code", "")))))
			error_seq += 1
			last_result = {"ok": false, "code": str(d.get("code", "")),
				"seq": int(d.get("seq", seq)), "detail": last_error}
			# 裁判已不认识这条连接（例如对端暂时离线后伪连接被清）：交回门面重发 HELLO。
			if str(d.get("code", "")) == Proto.ERR_NOT_JOINED:
				rejoin_needed = true
			# 序号过期说明这一手已经被对手推进过，自己漏了 committed：
			# 每次都立刻要全量局面，不能让上一轮节流吞掉后续的补同步。
			if str(d.get("code", "")) == Proto.ERR_STALE_SEQ:
				_keep_result_on_welcome = true
				request_resync()
		Proto.T_DECISION:
			decision = (d.get("decision", {}) as Dictionary).duplicate(true)
			seq = int(d.get("seq", seq))
			last_result = {"ok": true, "seq": seq, "decision": true}
		Proto.T_FINISHED:
			view = (d.get("view", view) as Dictionary).duplicate(true)
			last_result = {"ok": true, "seq": int(d.get("seq", seq)), "finished": true}
		Proto.T_PING:
			# 裁判探活；回 pong 但不改序号、不碰待选。
			transport.send(seat, Proto.build(Proto.T_PONG, {
				"matchId": match_id, "seq": seq}))
		Proto.T_OVERLAY:
			overlay_ops.append(d)


func _apply_committed(d: Dictionary) -> void:
	var new_seq := int(d.get("seq", seq))
	var old_seq := seq
	# 先校验序号再写本席视图：旧回执/缺口回执不能把客机 view 改成过期或超前的快照。
	if seq >= 0 and new_seq < seq:
		last_error = Proto.error_text(Proto.ERR_STALE_SEQ)
		error_seq += 1
		last_result = {"ok": false, "code": Proto.ERR_STALE_SEQ, "seq": seq}
		return
	if seq >= 0 and new_seq > seq + 1:
		# 批量事务回执携带连续序号区间 seqFrom..seqTo：只接受正好从本席下一序号接上的区间。
		var batch_from := int(d.get("seqFrom", -1))
		var batch_to := int(d.get("seqTo", -1))
		var continuous_batch: bool = batch_from == seq + 1 and batch_to == new_seq \
			and new_seq >= batch_from
		if not continuous_batch:
			last_error = "缺少中间的提交，需要重新同步"
			error_seq += 1
			request_resync()
			return
	var new_view = d.get("view", {})
	var patched_mode := false
	if (not new_view is Dictionary or (new_view as Dictionary).is_empty()) \
			and d.has("viewPatch") and d.get("viewPatch") is Dictionary:
		# 增量补丁必须严格接在上一次本席视图上；基线不符或应用后校验失败
		# 一律请求全量重同步，绝不把不确定的本席视图交给界面。
		if old_seq < 0 or (view as Dictionary).is_empty():
			last_error = "缺少增量视图基线，需要重新同步"
			error_seq += 1
			request_resync()
			return
		if int(d.get("baseSeq", -1)) != old_seq:
			last_error = "增量视图基线不连续，需要重新同步"
			error_seq += 1
			request_resync()
			return
		var patch: Dictionary = d.get("viewPatch", {}) as Dictionary
		var patched: Dictionary = (view as Dictionary).duplicate()
		var patched_units: Dictionary = {}
		var raw_old_units = view.get("units", {})
		if raw_old_units is Dictionary:
			patched_units = (raw_old_units as Dictionary).duplicate()
		var fields = patch.get("fields", {})
		if fields is Dictionary:
			for key in (fields as Dictionary).keys():
				patched[str(key)] = (fields as Dictionary)[key]
		var deleted_fields = patch.get("deletedFields", [])
		if deleted_fields is Array:
			for raw_key in (deleted_fields as Array):
				patched.erase(str(raw_key))
		var patch_units = patch.get("units", {})
		if patch_units is Dictionary:
			for raw_uid in (patch_units as Dictionary).keys():
				patched_units[str(raw_uid)] = (patch_units as Dictionary)[raw_uid]
		var removed_units = patch.get("removedUnits", [])
		if removed_units is Array:
			for raw_uid in (removed_units as Array):
				patched_units.erase(str(raw_uid))
		patched["units"] = patched_units
		patched["seq"] = new_seq
		new_view = patched
		patched_mode = true
	if new_view is Dictionary and not (new_view as Dictionary).is_empty():
		var want := str(d.get("viewDigest", ""))
		if want != "":
			if Proto.digest(new_view) != want:
				last_error = "本席局面摘要不一致，需要重新同步"
				error_seq += 1
				request_resync()
				return
		else:
			var want_stamp := str(d.get("viewStamp", ""))
			if want_stamp != "" and Proto.view_stamp(new_view) != want_stamp:
				last_error = "本席局面校验不一致，需要重新同步"
				error_seq += 1
				request_resync()
				return
		# 回执里的 view 是本次 JSON 解析/消息构造的独占字典，下游只读；
		# 不再整份 deep duplicate（INS 5.4 单份 200KB+，Web/WASM 每次复制都可观）。
		view = new_view
		if patched_mode:
			var patch2: Dictionary = d.get("viewPatch", {}) as Dictionary
			var pu = patch2.get("units", {})
			var ru = patch2.get("removedUnits", [])
			_mark_view_patch(pu if pu is Dictionary else {},
				ru if ru is Array else [])
		else:
			_mark_view_full()
	seq = new_seq
	if d.get("logsReset") is Array:
		# 撤回会缩短战报：这一笔用整份窗口替换本地战报，不再按增量追加。
		logs_reset = (d.get("logsReset") as Array).duplicate()
		logs_reset_pending = true
		logs_delta = []
	elif new_seq > old_seq and d.get("logs") is Array:
		for raw_line in (d.get("logs") as Array):
			logs_delta.append(str(raw_line))
	if new_seq > old_seq:
		if d.get("fx") is Array:
			fx = (d.get("fx") as Array).duplicate(true)
		else:
			fx = []
	# 成功提交不能抹掉同一轮里先到的拒绝：拒绝可能来自另一席推进前
	# 本席刚发出的非法命令，必须留给 UI 消费，直到下一次 welcome 或新错误。
	var ev = d.get("events", [])
	if ev is Array:
		events = (ev as Array).duplicate()
	decision = (d.get("decision", {}) as Dictionary).duplicate(true)
	last_result = {"ok": true, "seq": seq, "duplicate": new_seq == old_seq,
		"kind": "committed"}


func _fail(code: String, detail: String = "") -> Dictionary:
	last_error = detail if detail != "" else Proto.error_text(code)
	return {"ok": false, "code": code, "detail": last_error, "seq": seq}
