extends SceneTree

## 同一轮收件里的拒绝不能被后续 committed 抹掉：客机的异步拒绝要留给
## app._net_poll() 转成可见提示；只有 welcome/重连可以清旧错误。

const Proto = preload("res://scripts/net/protocol.gd")
const ClientScript = preload("res://scripts/net/client_session.gd")

var pass_n := 0
var fail_n := 0


class FakeTransport:
	extends RefCounted
	var msgs: Array = []

	func send(_seat: String, _msg: Dictionary) -> Dictionary:
		return {"ok": true}

	func attach(_seat: String) -> Dictionary:
		return {"ok": true}

	func detach(_seat: String) -> void:
		pass

	func poll(_seat: String) -> Array:
		var out := msgs
		msgs = []
		return out


func check(label: String, got, want) -> void:
	if got == want:
		pass_n += 1
		print("PASS  ", label)
	else:
		fail_n += 1
		print("FAIL  ", label, " got=", got, " want=", want)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var t := FakeTransport.new()
	t.msgs = [
		{"type": Proto.T_REJECTED, "matchId": "m", "seq": 0,
			"code": Proto.ERR_ILLEGAL, "detail": "该席不能行动"},
		{"type": Proto.T_COMMITTED, "matchId": "m", "seq": 1,
			"view": {}, "events": [], "decision": {}},
	]
	var c = ClientScript.new(t, "b")
	c.seq = 0
	c.connected = true
	c.pump()
	check("拒绝后紧跟提交仍保留错误", c.last_error, "该席不能行动")
	check("提交仍推进序号", c.seq, 1)

	t.msgs = [
		{"type": Proto.T_WELCOME, "matchId": "m", "seq": 1,
			"side": "axis", "view": {}, "decision": {}},
	]
	c.pump()
	check("欢迎消息清掉旧错误", c.last_error, "")

	t.msgs = [
		{"type": Proto.T_COMMITTED, "matchId": "m", "seq": 2,
			"view": {}, "events": [], "decision": {}},
	]
	c.pump()
	check("没有拒绝时提交不产生错误", c.last_error, "")

	print("\n%d passed, %d failed" % [pass_n, fail_n])
	quit(0 if fail_n == 0 else 1)
