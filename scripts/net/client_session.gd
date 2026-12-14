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
var last_result := {}
var events: Array = []
var commands_sent := 0
var auth := {}              # 入席凭证：token / matchId 等，由传输适配层填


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
	var hello := Proto.build(Proto.T_HELLO, {"seat": seat})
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
	last_error = ""
	last_result = {}


func request_resync() -> Dictionary:
	return _send(Proto.build(Proto.T_RESYNC, {"seat": seat}))


func submit(kind: String, payload: Dictionary) -> Dictionary:
	if not connected:
		return _fail(Proto.ERR_NOT_JOINED)
	if seq < 0:
		return _fail(Proto.ERR_FUTURE_SEQ, "尚未收到开局局面")
	commands_sent += 1
	var cmd := Proto.make_command(seat, Proto.new_command_id(), seq, kind, payload)
	return _send(cmd)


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
		_apply(msg)
		applied.append(msg)
	return applied


func _send(msg: Dictionary) -> Dictionary:
	last_result = {}
	var r: Dictionary = transport.send(seat, msg)
	pump()
	if last_result.is_empty():
		last_result = r.duplicate(true)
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
			view = (d.get("view", {}) as Dictionary).duplicate(true)
			decision = (d.get("decision", {}) as Dictionary).duplicate(true)
			connected = true
			last_error = ""
			match_id = str(d.get("matchId", match_id))
			var resume := str(d.get("resumeToken", ""))
			if resume != "":
				auth["token"] = resume
				auth["matchId"] = match_id
			last_result = {"ok": true, "seq": seq, "welcome": true,
				"reason": str(d.get("reason", ""))}
		Proto.T_COMMITTED:
			_apply_committed(d)
		Proto.T_REJECTED:
			last_error = str(d.get("detail", ""))
			if last_error == "":
				last_error = str(d.get("text", Proto.error_text(str(d.get("code", "")))))
			last_result = {"ok": false, "code": str(d.get("code", "")),
				"seq": int(d.get("seq", seq)), "detail": last_error}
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


func _apply_committed(d: Dictionary) -> void:
	var new_seq := int(d.get("seq", seq))
	var new_view = d.get("view", {})
	if new_view is Dictionary and not (new_view as Dictionary).is_empty():
		var want := str(d.get("viewDigest", ""))
		if want != "" and Proto.digest(new_view) != want:
			last_error = "本席局面摘要不一致，需要重新同步"
			request_resync()
			return
		view = (new_view as Dictionary).duplicate(true)
	# 只接受连续序号；重复序号按同一次提交的重复回执处理。
	var old_seq := seq
	if seq >= 0 and new_seq < seq:
		last_error = Proto.error_text(Proto.ERR_STALE_SEQ)
		last_result = {"ok": false, "code": Proto.ERR_STALE_SEQ, "seq": seq}
		return
	if seq >= 0 and new_seq > seq + 1:
		last_error = "缺少中间的提交，需要重新同步"
		request_resync()
		return
	seq = new_seq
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
