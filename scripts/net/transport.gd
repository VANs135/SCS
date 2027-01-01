extends RefCounted

## 传输适配层。接口只有 attach / detach / send / poll 四个动作，进程内测试、
## 好友直连（房主进程）与托管服务器共用同一套消息。
##
## 首版先交付 LocalJudge：把 MatchSession 挂在同一进程里，两个客户席位各有一个
## 收件箱。未来的 WSS 适配器只需把 send/poll 换成 WebSocketPeer，不改协议与
## 客户端会话。这里刻意不提供明文跨机传输，避免把未做证书校验的连接当成正式入口。

const Proto = preload("res://scripts/net/protocol.gd")


## 进程内裁判。session 必须是已 setup_new 的 MatchSession。
class LocalJudge:
	extends RefCounted
	var session = null
	var boxes := {}          # seat -> Array[Dictionary]
	var attached := {}       # seat -> bool

	func _init(session_ref) -> void:
		session = session_ref
		for seat in session.seats.keys():
			boxes[str(seat)] = []
			attached[str(seat)] = false

	func attach(seat: String) -> Dictionary:
		if not boxes.has(seat):
			return {"ok": false, "code": Proto.ERR_NOT_JOINED}
		attached[seat] = true
		return {"ok": true}

	func detach(seat: String) -> void:
		if attached.has(seat):
			attached[seat] = false

	func is_attached(seat: String) -> bool:
		return bool(attached.get(seat, false))

	## 客户端发来一条消息。命令与答复交给裁判，其余在本地应答。
	func send(seat: String, msg) -> Dictionary:
		if not attached.get(seat, false):
			return _reject(seat, Proto.ERR_NOT_JOINED, "席位未连接")
		var env: Dictionary = Proto.validate(msg)
		if not bool(env.get("ok", false)):
			return _reject(seat, str(env.get("error", Proto.ERR_BAD_ENVELOPE)))
		var type := str(env.get("type", ""))
		if type == Proto.T_HELLO:
			if bool((msg as Dictionary).get("slimView", false)) and session.has_method("mark_slim"):
				session.mark_slim(seat)
			if bool((msg as Dictionary).get("deltaView", false)) and session.has_method("mark_delta"):
				session.mark_delta(seat)
			return _deliver(seat, _welcome(seat))
		if type == Proto.T_PING:
			return _deliver(seat, Proto.build(Proto.T_PONG, {
				"matchId": str(session.match_id), "seq": int(session.seq)}))
		if type == Proto.T_RESYNC:
			return _deliver(seat, _welcome(seat, "resync"))
		if type == Proto.T_COMMAND or type == Proto.T_ANSWER:
			return _judge(seat, msg)
		return _reject(seat, Proto.ERR_UNKNOWN_TYPE)

	func poll(seat: String) -> Array:
		var out: Array = boxes.get(seat, [])
		boxes[seat] = []
		return out

	func _judge(seat: String, msg: Dictionary) -> Dictionary:
		var r: Dictionary = session.submit(msg)
		if bool(r.get("ok", false)):
			var messages: Dictionary = r.get("messages", {})
			for target in messages.keys():
				_deliver(str(target), messages[target])
			if not messages.has(seat):
				_deliver(seat, _welcome(seat))
			return {"ok": true, "seq": int(r.get("seq", session.seq))}
		var code := str(r.get("code", Proto.ERR_ILLEGAL))
		var rej = r.get("message", {})
		if rej is Dictionary and not (rej as Dictionary).is_empty():
			_deliver(seat, rej)
		else:
			_reject(seat, code)
		return {"ok": false, "code": code}

	func _deliver(seat: String, msg: Dictionary) -> Dictionary:
		if boxes.has(seat):
			boxes[seat].append(msg)
		return {"ok": true, "to": seat}

	func _reject(seat: String, code: String, detail: String = "") -> Dictionary:
		return _deliver(seat, Proto.make_rejected(str(session.match_id),
			int(session.seq), code, detail))

	func _welcome(seat: String, reason: String = "") -> Dictionary:
		var v: Dictionary = session.view_for(seat)
		if session.has_method("note_welcome"):
			session.note_welcome(seat, v)
		var msg := Proto.build(Proto.T_WELCOME, {
			"matchId": str(session.match_id),
			"seat": seat,
			"side": str(session.seat_side(seat)),
			"seq": int(session.seq),
			"view": v,
			"decision": session._public_decision(seat),
		})
		if reason != "":
			msg["reason"] = reason
		return msg


## 网络适配器占位：未完成 TLS 证书校验前不返回可用的跨机通道。
class WssUnavailable:
	extends RefCounted
	func attach(_seat: String) -> Dictionary:
		return {"ok": false, "code": Proto.ERR_PACK_MISMATCH,
			"detail": "WSS 适配器尚未验收"}

	func detach(_seat: String) -> void:
		pass

	func send(_seat: String, _msg) -> Dictionary:
		return {"ok": false, "code": Proto.ERR_PACK_MISMATCH}

	func poll(_seat: String) -> Array:
		return []
